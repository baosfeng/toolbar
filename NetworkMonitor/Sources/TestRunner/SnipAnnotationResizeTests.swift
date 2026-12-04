import CoreGraphics
import Foundation
import NetworkMonitorCore
import NetworkMonitorUI

// MARK: - 把手缩放几何

/// 拖四角把手缩放一条标注的几何口径：
/// 1. **对角锚点钉住不动**（拖右下角时左上角一毫不动）—— 这套缩放唯一的不变式
/// 2. 从右下往左上画的矩形拉大时不翻面
/// 3. 文字只改字号、不改包围盒（几何缩放不会让字变大）
/// 4. 缩到极限仍保留最小边长，不会拖成 0 宽后点不中
///
/// 与 SnipAnnotationDragTests 分开：那边测「命中谁」，这边测「缩完长什么样」，
/// 合起来会撞单文件 500 行 / 15 KiB 门禁。
func runSnipAnnotationResizeGeometryTests() {
    print("🧪 Testing 把手缩放几何...")

    // MARK: 缩放：对角把手钉住不动（不变式）
    let origin = CGRect(x: 100, y: 100, width: 100, height: 60)
    for handle in SnipAnnotationResizeHandle.allCases {
        let anchorBefore = SnipAnnotationHandleGeometry.point(of: handle.opposite, in: origin)
        let next = SnipAnnotationHandleGeometry.resized(origin,
                                                        handle: handle,
                                                        to: CGPoint(x: 260, y: 220),
                                                        minimum: 2)
        let anchorAfter = SnipAnnotationHandleGeometry.point(of: handle.opposite, in: next)
        assertCloseToResize(anchorAfter.x, anchorBefore.x, 0.01,
                          "拖 \(handle.rawValue) 时对角把手横向不动")
        assertCloseToResize(anchorAfter.y, anchorBefore.y, 0.01,
                          "拖 \(handle.rawValue) 时对角把手纵向不动")
    }
    // 具体一侧：拖右下角 → 左上角固定
    let grown = SnipAnnotationHandleGeometry.resized(origin,
                                                    handle: .bottomRight,
                                                    to: CGPoint(x: 300, y: 260),
                                                    minimum: 2)
    assertCloseToResize(grown.minX, 100, 0.01, "拖右下角：左边界不动")
    assertCloseToResize(grown.minY, 100, 0.01, "拖右下角：上边界不动")
    assertCloseToResize(grown.maxX, 300, 0.01, "拖右下角：右边界跟着走")
    // 拖过对角线：不翻面，被最小边长顶住
    let flipped = SnipAnnotationHandleGeometry.resized(origin,
                                                       handle: .bottomRight,
                                                       to: CGPoint(x: 10, y: 10),
                                                       minimum: 6)
    assertEqual(flipped.width >= 6, true, "拖过对角线仍保持最小宽度，不翻面")
    assertEqual(flipped.height >= 6, true, "拖过对角线仍保持最小高度，不翻面")
    assertCloseToResize(flipped.minX, 100, 0.01, "顶住时锚点仍钉在左上角")

    // MARK: 缩放：图形按归一化映射改控制点（从右下往左上画的也不翻面）
    let backward = SnipAnnotation(kind: .rectangle,
                                  start: CGPoint(x: 200, y: 160),
                                  end: CGPoint(x: 100, y: 100))
    let (scaledBackward, backwardChanged) = SnipAnnotationResizer.resized(backward,
                                                                          handle: .bottomRight,
                                                                          to: CGPoint(x: 300, y: 260))
    assertEqual(backwardChanged, true, "拖右下角缩放生效")
    assertEqual(scaledBackward.boundingRect.width > backward.boundingRect.width, true,
                "反着画的矩形拉大后包围盒变宽（没有翻面）")
    assertCloseToResize(SnipAnnotationBounds.box(for: scaledBackward).minX,
                      SnipAnnotationBounds.box(for: backward).minX, 0.01,
                      "反着画的矩形：左上角仍钉住")
    // 原地不动时 changed 为 false（不产生空撤销步）
    let backwardBox = SnipAnnotationBounds.outline(for: backward)
    let (sameRect, sameChanged) = SnipAnnotationResizer.resized(backward,
                                                                handle: .bottomRight,
                                                                to: CGPoint(x: backwardBox.maxX,
                                                                            y: backwardBox.maxY))
    assertEqual(sameChanged, false, "把手没动就报告「没变」（否则每次点击都吃一步撤销）")
    assertEqual(SnipAnnotationBounds.box(for: sameRect), SnipAnnotationBounds.box(for: backward),
                "没变时几何一毫不动")

    // MARK: 缩放：文字只改字号
    let brushText = SnipAnnotation(kind: .text,
                                   start: CGPoint(x: 100, y: 100),
                                   end: CGPoint(x: 100, y: 100),
                                   text: "文字",
                                   style: SnipAnnotationStyle(text: SnipTextStyle(fontSize: 20)))
    let brushBox = SnipAnnotationBounds.outline(for: brushText)
    let (biggerText, textChanged) = SnipAnnotationResizer.resized(brushText,
                                                                  handle: .bottomRight,
                                                                  to: CGPoint(x: brushBox.maxX,
                                                                              y: brushBox.maxY + brushBox.height))
    assertEqual(textChanged, true, "拖文字把手生效")
    assertEqual(biggerText.fontSize > brushText.fontSize, true,
                "文字缩放改的是字号（几何缩包围盒不会让字变大）")
    assertEqual(biggerText.text, brushText.text, "缩放不改文字内容")
    // 字号被夹进合法区间
    let hugeText = SnipAnnotationResizer.resized(brushText,
                                                 handle: .bottomRight,
                                                 to: CGPoint(x: brushBox.maxX, y: brushBox.maxY + 100_000)).annotation
    assertEqual(hugeText.fontSize <= SnipTextStyle.fontSizeRange.upperBound, true,
                "无限拉大时字号被夹在上限内")

    // MARK: 最小边长：缩到 0 也不让它消失
    let movable = SnipAnnotation(kind: .rectangle,
                                 start: CGPoint(x: 100, y: 100),
                                 end: CGPoint(x: 150, y: 150))
    let (floorRect, _) = SnipAnnotationResizer.resized(movable,
                                                       handle: .bottomRight,
                                                       to: CGPoint(x: -10_000, y: -10_000))
    assertEqual(floorRect.boundingRect.width >= SnipAnnotationResizer.minimumSide, true,
                "缩到极限仍保留最小宽度（否则拖成 0 就点不中了）")
    assertEqual(floorRect.boundingRect.height >= SnipAnnotationResizer.minimumSide, true,
                "缩到极限仍保留最小高度")

    print("✅ 把手缩放几何测试通过")
}

// MARK: - 浮点断言

private func assertCloseToResize(_ actual: CGFloat,
                                 _ expected: CGFloat,
                                 _ tolerance: CGFloat,
                                 _ message: String = "",
                                 file: String = #file,
                                 line: Int = #line) {
    let ok = abs(actual - expected) <= tolerance
    assertEqual(ok, true,
                message + "（expected \(expected) ± \(tolerance)，got \(actual)）",
                file: file,
                line: line)
}
