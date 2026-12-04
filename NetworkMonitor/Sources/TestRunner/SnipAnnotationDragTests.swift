import CoreGraphics
import Foundation
import NetworkMonitorCore
import NetworkMonitorUI

// MARK: - 标注拖动与把手缩放

/// 覆盖「选中一条已画好的标注后拖动它什么都不发生」这条根因修复：
/// 1. 命中优先级 —— 标注把手 > 标注内部 > 选区把手 > 新建选区
/// 2. 平移 —— 位移量被夹在选区内、轨迹类点集跟着走、防误拖阈值
/// 3. 缩放 —— 对角把手钉住不动（不变式）、文字只改字号
func runSnipAnnotationDragTests() {
    print("🧪 Testing 标注拖动与把手缩放...")

    // MARK: 包围盒：文字按真实排版尺寸，不是 0×0
    let text = SnipAnnotation(kind: .text,
                              start: CGPoint(x: 100, y: 100),
                              end: CGPoint(x: 100, y: 100),
                              text: "文字标注",
                              style: SnipAnnotationStyle(text: SnipTextStyle(fontSize: 20)))
    let textBox = SnipAnnotationBounds.box(for: text)
    assertEqual(textBox.width > 10, true, "文字包围盒取真实排版宽度（旧实现是 0 宽）")
    assertEqual(textBox.height > 10, true, "文字包围盒取真实排版高度")
    assertCloseToDrag(textBox.origin.x, 100, 0.01, "文字包围盒原点仍是落点")
    // 描边外扩：把手长在外扩框上
    let outline = SnipAnnotationBounds.outline(for: text)
    assertCloseToDrag(outline.minX, textBox.minX - 2, 0.01, "描边框外扩 2pt")
    assertCloseToDrag(outline.maxY, textBox.maxY + 2, 0.01, "描边框上下同样外扩")

    let rect = SnipAnnotation(kind: .rectangle,
                              start: CGPoint(x: 100, y: 100),
                              end: CGPoint(x: 200, y: 160))
    assertEqual(SnipAnnotationBounds.box(for: rect), rect.boundingRect, "图形包围盒就是起止点归一化")

    // MARK: 把手命中：画出来的 5pt 方块，命中区必须更大
    let box = SnipAnnotationBounds.outline(for: rect)
    assertCloseToDrag(box.minX, 98, 0.01, "矩形描边框左边界")
    assertEqual(SnipAnnotationResizeHandle.grip < SnipAnnotationResizeHandle.preferredHitSize, true,
                "命中区必须比画出来的方块大（5pt 方块直接点几乎点不中）")
    // 大框：命中区取首选 14pt
    let bigBox = CGRect(x: 0, y: 0, width: 200, height: 200)
    assertCloseToDrag(SnipAnnotationResizeHandle.hitSize(in: bigBox), 14, 0.01, "大框命中区 14pt")
    // 小框：命中区按较短边收缩，保证中间留得下可抓的带
    let tinyBox = CGRect(x: 0, y: 0, width: 20, height: 20)
    assertEqual(SnipAnnotationResizeHandle.hitSize(in: tinyBox) < 14, true,
                "小框命中区收缩（否则四颗把手盖满整个内部，拖不动整条）")
    assertEqual(SnipAnnotationResizeHandle.hitSize(in: tinyBox) >= SnipAnnotationResizeHandle.minimumHitSize,
                true, "收缩也有下限，不能小到点不着")

    assertEqual(SnipAnnotationHandleGeometry.handle(at: CGPoint(x: box.minX, y: box.minY), in: box),
                .topLeft, "左上角命中 topLeft")
    assertEqual(SnipAnnotationHandleGeometry.handle(at: CGPoint(x: box.maxX, y: box.maxY), in: box),
                .bottomRight, "右下角命中 bottomRight")
    assertEqual(SnipAnnotationHandleGeometry.handle(at: CGPoint(x: box.midX, y: box.midY), in: box),
                nil, "正中不是把手（那是「拖整条」的地盘）")
    // 边中点不算把手：只做四角，不做四边
    assertEqual(SnipAnnotationHandleGeometry.handle(at: CGPoint(x: box.midX, y: box.minY), in: box),
                nil, "上边中点不是把手（只做四角）")
    // 对角关系必须成对闭合
    for handle in SnipAnnotationResizeHandle.allCases {
        assertEqual(handle.opposite.opposite, handle, "对角关系的二次取反回到自身：" + handle.rawValue)
        assertEqual(handle.opposite != handle, true, "对角不是自己")
    }

    // MARK: 命中优先级 —— 标注把手 > 标注内部 > 选区把手
    let annotations = [rect]
    // 未选中时不存在标注把手：没画出来的东西不该能拖到
    assertEqual(SnipAnnotationHitResolver.resizeTarget(at: CGPoint(x: box.minX, y: box.minY),
                                                       annotations: annotations,
                                                       selectedIndex: nil),
                nil, "没选中就没有把手命中区（不留隐形命中区）")
    assertEqual(SnipAnnotationHitResolver.resizeTarget(at: CGPoint(x: box.minX, y: box.minY),
                                                       annotations: annotations,
                                                       selectedIndex: 0),
                .resize(index: 0, handle: .topLeft), "选中后把手命中")
    // 内部 → 平移
    assertEqual(SnipAnnotationHitResolver.bodyTarget(at: CGPoint(x: 150, y: 130), annotations: annotations),
                .move(index: 0), "标注内部命中 → 平移")
    // 完整的 target 解析：把手优先于内部（角点同时在两者判定范围内）
    assertEqual(SnipAnnotationHitResolver.target(at: CGPoint(x: box.minX, y: box.minY),
                                                 annotations: annotations,
                                                 selectedIndex: 0),
                .resize(index: 0, handle: .topLeft), "完整解析里把手优先于内部")
    // 优先级表的偏序必须真的成立
    assertEqual(SnipMouseHitKind.annotationHandle < SnipMouseHitKind.annotationBody, true,
                "标注把手 > 标注内部")
    assertEqual(SnipMouseHitKind.annotationBody < SnipMouseHitKind.selectionHandle, true,
                "标注内部 > 选区把手（用户明确指着标注时不该被选区抢走）")
    assertEqual(SnipMouseHitKind.selectionHandle < SnipMouseHitKind.selectionBody, true,
                "选区把手 > 选区内部")
    assertEqual(SnipMouseHitKind.selectionBody < SnipMouseHitKind.newSelection, true,
                "选区内部 > 新建选区")
    // 拖动目标的 hitKind 与表一致，两处不会各写一套
    assertEqual(SnipAnnotationDragTarget.move(index: 3).hitKind, .annotationBody, "move 属于标注内部档")
    assertEqual(SnipAnnotationDragTarget.resize(index: 3, handle: .topRight).hitKind,
                .annotationHandle, "resize 属于标注把手档")

    // MARK: 图层顺序：重叠处取上层
    let lower = SnipAnnotation(kind: .rectangle,
                               start: CGPoint(x: 100, y: 100),
                               end: CGPoint(x: 300, y: 300))
    let upper = SnipAnnotation(kind: .rectangle,
                               start: CGPoint(x: 150, y: 150),
                               end: CGPoint(x: 200, y: 200))
    assertEqual(SnipAnnotationHitResolver.bodyTarget(at: CGPoint(x: 170, y: 170),
                                                     annotations: [lower, upper]),
                .move(index: 1), "重叠处拖到的是后画的那条")

    // MARK: 可拖集合：eligible 收 index，能表达「只拖已选中的那条」
    assertEqual(SnipAnnotationHitResolver.bodyTarget(at: CGPoint(x: 100, y: 100),
                                                     annotations: [text],
                                                     eligible: { index, _ in index == 0 }),
                .move(index: 0), "eligible 收 index")
    assertEqual(SnipAnnotationHitResolver.bodyTarget(at: CGPoint(x: 100, y: 100),
                                                     annotations: [text],
                                                     eligible: { _, _ in false }),
                nil, "eligible 拒绝时即使几何命中也不返回")

    // MARK: 防误拖阈值
    assertEqual(SnipAnnotationMover.dragStarted(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 1, y: 1)),
                false, "手抖 1.4pt 不算拖动")
    assertEqual(SnipAnnotationMover.dragStarted(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 3, y: 0)),
                true, "位移 3pt 起步（抄 Flameshot 的 MOUSE_DISTANCE_TO_START_MOVING）")
    assertEqual(SnipAnnotationMover.dragStarted(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 0, y: 0)),
                false, "原地不动不算拖动")

    // MARK: 平移：start / end / points 一起走
    let stroke = SnipAnnotation(kind: .freehand,
                                start: CGPoint(x: 0, y: 0),
                                end: CGPoint(x: 10, y: 10),
                                points: [CGPoint(x: 0, y: 0), CGPoint(x: 5, y: 5), CGPoint(x: 10, y: 10)])
    let movedStroke = SnipAnnotationMover.moved(stroke, by: CGSize(width: 20, height: -10))
    assertCloseToDrag(movedStroke.points[0].x, 20, 0.01, "轨迹首点跟着平移")
    assertCloseToDrag(movedStroke.points[1].y, -5, 0.01, "轨迹中点跟着平移")
    assertEqual(movedStroke.points.count, stroke.points.count, "平移不改点数")
    assertCloseToDrag(movedStroke.boundingRect.width, 10, 0.01, "平移不改形状")

    // MARK: 平移夹在选区内
    let selection = CGRect(x: 0, y: 0, width: 400, height: 300)
    let movable = SnipAnnotation(kind: .rectangle,
                                 start: CGPoint(x: 100, y: 100),
                                 end: CGPoint(x: 150, y: 150))
    let clampedRight = SnipAnnotationMover.clampedDelta(CGSize(width: 1000, height: 1000),
                                                        for: movable, within: selection)
    assertCloseToDrag(clampedRight.width, 250, 0.01, "往右最多再走 250pt（150 → 400）")
    assertCloseToDrag(clampedRight.height, 150, 0.01, "往下最多再走 150pt（150 → 300）")
    let clampedLeft = SnipAnnotationMover.clampedDelta(CGSize(width: -1000, height: -1000),
                                                       for: movable, within: selection)
    assertCloseToDrag(clampedLeft.width, -100, 0.01, "往左最多再走 100pt（100 → 0）")
    assertCloseToDrag(clampedLeft.height, -100, 0.01, "往上最多再走 100pt（100 → 0）")
    // 标注比选区还大时不夹（硬夹会把它拽变形）
    let oversized = SnipAnnotation(kind: .rectangle,
                                   start: CGPoint(x: -50, y: -50),
                                   end: CGPoint(x: 500, y: 500))
    assertEqual(SnipAnnotationMover.clampedDelta(CGSize(width: 30, height: 30),
                                                 for: oversized, within: selection),
                CGSize(width: 30, height: 30), "比选区大的标注不夹位移")
    // 空选区不做夹取
    assertEqual(SnipAnnotationMover.clampedDelta(CGSize(width: 7, height: 7),
                                                 for: movable, within: .zero),
                CGSize(width: 7, height: 7), "零尺寸 bounds 时原样返回")

    print("✅ 标注拖动测试通过")
}

// MARK: - 浮点断言

/// 按容差比较 CGFloat —— 缩放与平移是浮点运算，相等判断必须带容差
func assertCloseToDrag(_ actual: CGFloat,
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

// MARK: - 本族统一入口

/// 「拖动已有标注」三块口径的统一入口：命中 / 平移、把手缩放几何、撤销粒度。
///
/// 为什么合并成一个入口而不是在 TestSuites 里登记三行：登记文件的同族合计已贴基线，
/// 每加一行都要还一行。这三块本来就是同一个手势的三面，共用一个入口也更难漏登记。
func runSnipAnnotationDragSuite() {
    runSnipAnnotationDragTests()
    runSnipAnnotationResizeGeometryTests()
    runSnipAnnotationDragHistoryTests()
}
