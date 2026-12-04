import CoreGraphics
import Foundation
import NetworkMonitorCore
import NetworkMonitorUI

// MARK: - 文字标注

private func makeWhiteCanvas(size: Int, draw: (CGContext) -> Void) -> CGImage? {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
    var pixels = [UInt8](repeating: 255, count: size * size * 4)
    return pixels.withUnsafeMutableBytes { raw -> CGImage? in
        guard let context = CGContext(data: raw.baseAddress,
                                      width: size,
                                      height: size,
                                      bitsPerComponent: 8,
                                      bytesPerRow: size * 4,
                                      space: colorSpace,
                                      bitmapInfo: bitmapInfo) else {
            return nil
        }
        context.translateBy(x: 0, y: CGFloat(size))
        context.scaleBy(x: 1, y: -1)
        draw(context)
        return context.makeImage()
    }
}

func runSnipTextTests() {
    print("🧪 Testing Snip text annotation...")

    // 尺寸测量
    let size = SnipAnnotationRenderer.textSize("测试ABC", fontSize: 18)
    assertEqual(size.width > 0, true, "文字宽度大于 0")
    assertEqual(size.height > 10, true, "文字高度合理")

    // 空文字视为退化
    let empty = SnipAnnotation(kind: .text, start: .zero, end: .zero, text: "   ")
    assertEqual(empty.isDegenerate(), true, "空白文字被丢弃")
    let normal = SnipAnnotation(kind: .text, start: .zero, end: .zero, text: "Hi")
    assertEqual(normal.isDegenerate(), false, "有内容不丢弃")

    // 字号随线宽联动
    var style = SnipAnnotationStyle(color: .black, lineWidth: 2)
    style.lineWidth = 2
    let small = SnipAnnotation(kind: .text, start: .zero, end: .zero, text: "A", style: style)
    style.lineWidth = 8
    let large = SnipAnnotation(kind: .text, start: .zero, end: .zero, text: "A", style: style)
    assertEqual(large.fontSize > small.fontSize, true, "线宽越大字号越大")

    // 渲染：白底画黑字，文字区域应有墨
    let text = SnipAnnotation(kind: .text,
                              start: CGPoint(x: 10, y: 10),
                              end: .zero,
                              text: "HI",
                              style: SnipAnnotationStyle(color: .black, lineWidth: 4))
    guard let image = makeWhiteCanvas(size: 100, draw: { context in
        SnipAnnotationRenderer.draw([text], in: context)
    }), let sampler = SnipPixelSampler(image: image) else { return }

    var darkPixels = 0
    for x in 8..<60 {
        for y in 8..<40 {
            if let color = sampler.color(atPixel: CGPoint(x: x, y: y)) {
                let average = (Int(color.red) + Int(color.green) + Int(color.blue)) / 3
                if average < 128 { darkPixels += 1 }
            }
        }
    }
    assertEqual(darkPixels > 20, true, "文字被渲染出墨点")

    // 命中测试：文字框内命中，远处不命中
    assertEqual(SnipAnnotationRenderer.hitTest(text, point: CGPoint(x: 15, y: 20)), true, "文字框内命中")
    assertEqual(SnipAnnotationRenderer.hitTest(text, point: CGPoint(x: 90, y: 90)), false, "文字框外不命中")

    // 字号缩放
    var scaled = SnipAnnotation(kind: .text,
                                start: .zero,
                                end: .zero,
                                text: "A",
                                style: SnipAnnotationStyle(lineWidth: 4))
    let baseFontSize = scaled.fontSize
    // 字号只跟 style 走（fontScale 那层死字段已删）：改字号是改基准值本身
    scaled.style.text.fontSize = baseFontSize * 2
    assertEqual(scaled.fontSize, baseFontSize * 2, "改基准字号即生效，没有第二层乘数")

    // 旋转后仍能渲染出墨
    var rotated = SnipAnnotation(kind: .text,
                                 start: CGPoint(x: 30, y: 30),
                                 end: .zero,
                                 text: "HI",
                                 style: SnipAnnotationStyle(color: .black, lineWidth: 4))
    rotated.rotation = .pi / 4
    guard let rotatedImage = makeWhiteCanvas(size: 100, draw: { context in
        SnipAnnotationRenderer.draw([rotated], in: context)
    }), let rotatedSampler = SnipPixelSampler(image: rotatedImage) else { return }
    var rotatedDark = 0
    for x in 20..<90 {
        for y in 20..<90 {
            if let color = rotatedSampler.color(atPixel: CGPoint(x: x, y: y)),
               (Int(color.red) + Int(color.green) + Int(color.blue)) / 3 < 128 {
                rotatedDark += 1
            }
        }
    }
    assertEqual(rotatedDark > 10, true, "旋转后的文字仍被渲染")

    // 局部擦除：最近点定位
    let trail = [CGPoint(x: 0, y: 0), CGPoint(x: 20, y: 20), CGPoint(x: 40, y: 0)]
    assertEqual(SnipAnnotationRenderer.nearestPointIndex(in: trail, to: CGPoint(x: 21, y: 19), tolerance: 5),
                1, "命中轨迹中间点")
    assertEqual(SnipAnnotationRenderer.nearestPointIndex(in: trail, to: CGPoint(x: 200, y: 200), tolerance: 5) == nil,
                true, "远处不命中轨迹")

    // 局部擦除：替换后点数减少
    var erasureStack = SnipAnnotationStack()
    var trailAnnotation = SnipAnnotation(kind: .polyline,
                                         start: CGPoint(x: 0, y: 0),
                                         end: CGPoint(x: 40, y: 0),
                                         points: trail)
    erasureStack.add(trailAnnotation)
    trailAnnotation.points.removeSubrange(0..<2)
    trailAnnotation.start = trailAnnotation.points[0]
    erasureStack.replace(at: 0, with: trailAnnotation)
    assertEqual(erasureStack.annotations[0].points.count, 1, "局部擦除后轨迹点减少")
    assertEqual(erasureStack.annotations[0].start, CGPoint(x: 40, y: 0), "起点跟随剩余轨迹")

    // 文字框接力：画布上只能输入一个文字框的回归
    // 根因是 beginTextEditing 的 `guard textEditor == nil else { return }`：输入框已存在时
    // 既不提交旧框也不建新框。判定收在 SnipTextEditingIntent（UI 纯函数），界面层只按结果执行，
    // 所以键盘 / 自动化路径与鼠标点击走的是同一份裁决。
    typealias Begin = SnipTextEditingIntent.Begin
    assertEqual(SnipTextEditingIntent.begin(hasEditor: false, requestedIndex: nil, currentIndex: nil),
                Begin.beginNow, "无输入框时直接建框")
    assertEqual(SnipTextEditingIntent.begin(hasEditor: true, requestedIndex: nil, currentIndex: nil),
                Begin.commitThenBegin, "已有输入框时点新位置先提交旧框再建新框（原来被 guard 直接挡掉）")
    assertEqual(SnipTextEditingIntent.begin(hasEditor: true, requestedIndex: nil, currentIndex: 3),
                Begin.commitThenBegin, "改文字中又去空白处点一下：先提交旧框再新建")
    assertEqual(SnipTextEditingIntent.begin(hasEditor: true, requestedIndex: 2, currentIndex: nil),
                Begin.commitThenBegin, "空白新建中转而改已有文字：先提交再改")
    assertEqual(SnipTextEditingIntent.begin(hasEditor: true, requestedIndex: 5, currentIndex: 2),
                Begin.commitThenBegin, "改一条文字时点另一条：先提交前一条，不串成还在改前一条")
    assertEqual(SnipTextEditingIntent.begin(hasEditor: true, requestedIndex: 4, currentIndex: 4),
                Begin.keepCurrent, "重复点正在编辑的同一条：原框不动")

    // 提交时「清空内容 = 删掉该条」会让后面的目标下标前移一位
    assertEqual(SnipTextEditingIntent.shiftedIndex(5, removing: 2), 4,
                "删掉排在前面的那条：目标下标整体前移一位")
    assertEqual(SnipTextEditingIntent.shiftedIndex(2, removing: 5), 2,
                "删掉排在后面的那条：目标下标不动")
    assertEqual(SnipTextEditingIntent.shiftedIndex(3, removing: 3), 3,
                "删掉的就是目标本身（不会发生，仍保守返回原值）")
    assertEqual(SnipTextEditingIntent.shiftedIndex(2, removing: nil), 2,
                "提交没有删任何东西：下标原样")
    assertEqual(SnipTextEditingIntent.shiftedIndex(nil, removing: 4) == nil, true,
                "空白处新建：没有目标下标可修正")

    runTextKeyboardSemanticsGuard()
}

// MARK: - 文字键盘语义守卫（Esc 落字 / 输入法组合态）

/// 读源码钉住两条键盘语义，并直接跑一遍组合态判定口径
///
/// 为什么要有这一段：Esc 丢弃文字与「组合态回车提前落字」都不是编译错误，
/// 也不是纯逻辑测试能覆盖的（它们发生在 AppKit 的响应链上）——
/// 只能靠「这几行代码还在不在」把形态钉住，再配纯函数覆盖可测的那部分。
private func runTextKeyboardSemanticsGuard() {
    typealias Outcome = SnipTextKeySemantics.Outcome
    assertEqual(SnipTextKeySemantics.outcome(keyCode: 36, composing: true), Outcome.deferToInputMethod,
                "输入法组合中按回车 = 归输入法（选字），不落字")
    assertEqual(SnipTextKeySemantics.outcome(keyCode: 53, composing: true), Outcome.deferToInputMethod,
                "输入法组合中按 Esc = 归输入法（取消这次组合），既不落字也不取消编辑")
    assertEqual(SnipTextKeySemantics.outcome(keyCode: 36, composing: false), Outcome.land,
                "非组合态回车 = 落字")
    assertEqual(SnipTextKeySemantics.outcome(keyCode: 53, composing: false), Outcome.land,
                "非组合态 Esc = 落字（三家对标工具一致，不是丢弃）")
    assertEqual(SnipTextKeySemantics.outcome(keyCode: 11, composing: false), Outcome.passThrough,
                "其它键照常交给输入框")

    guard let root = SnipKeyboardWiringGuard.sourceRoot() else {
        print("❌ 找不到源码根 Sources/NetworkMonitor（#filePath 反推失败）")
        TestAssertions.recordFailure("文字键盘语义守卫：找不到源码根")
        return
    }
    let fieldPath = root.appendingPathComponent("Snip/SnipSizeEditorField.swift")
    let editingPath = root.appendingPathComponent("Snip/SnipTextEditing.swift")
    guard let field = try? String(contentsOf: fieldPath, encoding: .utf8),
          let editing = try? String(contentsOf: editingPath, encoding: .utf8) else {
        print("❌ 读不到文字输入相关源码（SnipSizeEditorField / SnipTextEditing）")
        TestAssertions.recordFailure("文字键盘语义守卫：读不到源码")
        return
    }
    // 文字框的 Esc 必须走落字：改回「直接卸下」即判红
    assertContains(editing, "field.onLandingKey = { [weak self] in _ = self?.commitTextEditing() }",
                   "文字框的 Esc 必须落字（与回车同一出口）")
    assertNotContains(editing, "textEditor?.removeFromSuperview()",
                      "文字框不再有「直接卸下丢弃」的路径")
    // 组合态闸门
    assertContains(field, "hasMarkedText()", "组合态判据取 field editor 的 hasMarkedText()")
    assertContains(field, "SnipTextKeySemantics.outcome(keyCode: keyCode, composing: isComposing)",
                   "三条路径共用一份判据：组合中 Esc 让给输入法（不能冒到覆盖层取消整次截图）")
    assertContains(field, "doCommandBy commandSelector: Selector",
                   "覆写 doCommandBy：组合中拦回车，避免「回车选字」被当成「回车落字」")
}

