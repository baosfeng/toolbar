import CoreGraphics
import Foundation
import NetworkMonitorCore
import NetworkMonitorUI

// MARK: - 标注整体缩放（乘法步进 / 锚点 / 各类图元准入）

/// 覆盖「⇧ + 滚轮缩放选中的图形」这套数学：
/// 1. 步进是乘法（一格 ×1.07）而不是加法 —— 正负严格对称、来回滚不漂移
/// 2. 准入按图元显式判定：文字只认字号，其余（含箭头 / 序号 / 画笔 / 折线）都走几何
/// 3. 上下限双保险 —— 小图不会一滚归零，大图撑不出屏幕
func runSnipAnnotationScalerTests() {
    print("🧪 Testing 标注整体缩放（乘法步进 / 锚点 / 图元准入）...")

    assertCloseTo(SnipAnnotationScaler.stepRatio, 0.07, 0.0001, "步进比例是 7%")
    assertCloseTo(SnipAnnotationScaler.minimumSide, 2, 0.0001, "最小边长 2pt")
    assertCloseTo(SnipAnnotationScaler.maximumScale, 20, 0.0001, "最大放大 20 倍")

    // MARK: 乘法步进：一格是 ×1.07，不是 +7pt
    let rect = SnipAnnotation(kind: .rectangle,
                              start: CGPoint(x: 100, y: 100),
                              end: CGPoint(x: 200, y: 200))
    let (bigger, biggerChanged) = SnipAnnotationScaler.scaled(rect, steps: 1)
    assertEqual(biggerChanged, true, "放大生效")
    assertCloseTo(bigger.boundingRect.width, 107, 0.01, "一格 = 100 × 1.07，增量与尺寸成正比")
    assertCloseTo(bigger.boundingRect.midX, 150, 0.01, "缺省锚点是包围盒中心：横向不跑")
    assertCloseTo(bigger.boundingRect.midY, 150, 0.01, "缺省锚点是包围盒中心：纵向不跑")

    // MARK: 乘法对称性：+1 再 -1 回到原尺寸（容差 0.5pt）
    let (backFromOne, _) = SnipAnnotationScaler.scaled(bigger, steps: -1)
    assertCloseTo(backFromOne.boundingRect.width, rect.boundingRect.width, 0.5,
                  "+1 再 -1 回到 100（÷1.07 而不是 -7%，所以不漂移）")
    var roundTrip = rect
    for _ in 0..<5 { roundTrip = SnipAnnotationScaler.scaled(roundTrip, steps: 1).annotation }
    for _ in 0..<5 { roundTrip = SnipAnnotationScaler.scaled(roundTrip, steps: -1).annotation }
    assertCloseTo(roundTrip.boundingRect.width, rect.boundingRect.width, 0.5,
                  "连滚 5 格再退回 5 格仍在 0.5pt 内（乘法无累积漂移）")

    // MARK: 小图形：缩 3 格既不归零、也不变成 0 宽
    let tiny = SnipAnnotation(kind: .ellipse,
                              start: CGPoint(x: 10, y: 10),
                              end: CGPoint(x: 30, y: 30))
    let (tinyShrunk, tinyChanged) = SnipAnnotationScaler.scaled(tiny, steps: -3)
    assertEqual(tinyChanged, true, "20pt 的小图形缩 3 格仍生效")
    assertEqual(tinyShrunk.boundingRect.width > 0, true, "缩完仍是正宽度，没归零")
    assertCloseTo(tinyShrunk.boundingRect.width, 20 / 1.225043, 0.05, "20 × 1.07⁻³ ≈ 16.3pt")
    let (tinyFloor, tinyFloorChanged) = SnipAnnotationScaler.scaled(tiny, steps: -40)
    assertEqual(tinyFloorChanged, false, "缩到最小边长以下时拒绝，而不是缩成 0")
    assertCloseTo(tinyFloor.boundingRect.width, 20, 0.01, "拒绝时原标注一毫不动")

    // MARK: 大图形：缩 3 格仍远大于最小边长
    let huge = SnipAnnotation(kind: .rectangle,
                              start: CGPoint(x: 0, y: 0),
                              end: CGPoint(x: 800, y: 600))
    let (hugeShrunk, hugeChanged) = SnipAnnotationScaler.scaled(huge, steps: -3)
    assertEqual(hugeChanged, true, "800×600 缩 3 格生效")
    assertEqual(hugeShrunk.boundingRect.width > SnipAnnotationScaler.minimumSide, true,
                "大图缩 3 格仍大于最小边长")
    assertCloseTo(hugeShrunk.boundingRect.width, 800 / 1.225043, 0.05, "800 × 1.07⁻³ ≈ 653pt")
    // 上限：越过 maximumScale 后不再放大，避免撑出屏幕找不回来
    let (overLimit, overLimitChanged) = SnipAnnotationScaler.scaled(huge, steps: 100)
    assertEqual(overLimitChanged, false, "超过 20 倍上限时拒绝继续放大")
    assertCloseTo(overLimit.boundingRect.width, 800, 0.01, "拒绝时原标注一毫不动")

    // MARK: 画笔轨迹：现在可以整体缩放（每一点绕同一锚点变换，形状不变）
    let stroke = SnipAnnotation(kind: .freehand,
                                start: CGPoint(x: 0, y: 0),
                                end: CGPoint(x: 100, y: 100),
                                points: [CGPoint(x: 0, y: 0),
                                         CGPoint(x: 50, y: 100),
                                         CGPoint(x: 100, y: 0)])
    let (strokeBigger, strokeChanged) = SnipAnnotationScaler.scaled(stroke, steps: 2)
    assertEqual(strokeChanged, true, "画笔轨迹参与整体缩放")
    assertEqual(strokeBigger.points.count, stroke.points.count, "缩放不改点数")
    assertCloseTo(strokeBigger.points[1].x, 50, 0.01, "中心线上的点横向不动")
    assertCloseTo(strokeBigger.points[1].y, 107.245, 0.01, "纵向按同一倍率外扩（50 + 50 × 1.07²）")
    let strokeAspect = strokeBigger.boundingRect.height / strokeBigger.boundingRect.width
    assertCloseTo(strokeAspect, 1, 0.001, "等比缩放：宽高比不变")

    // MARK: 折线与直线同样参与（轨迹类不再被一刀切排除）
    let polyline = SnipAnnotation(kind: .polyline,
                                  start: CGPoint(x: 0, y: 0),
                                  end: CGPoint(x: 40, y: 40),
                                  points: [CGPoint(x: 0, y: 0), CGPoint(x: 40, y: 0), CGPoint(x: 40, y: 40)])
    assertEqual(SnipAnnotationScaler.scaled(polyline, steps: 1).changed, true, "折线参与整体缩放")
    let line = SnipAnnotation(kind: .line,
                              start: CGPoint(x: 0, y: 0),
                              end: CGPoint(x: 60, y: 20))
    assertEqual(SnipAnnotationScaler.scaled(line, steps: 1).changed, true, "直线参与整体缩放")
    // 零高 / 零宽的线没有可等比缩放的面，保留兜底
    let flatLine = SnipAnnotation(kind: .line,
                                  start: CGPoint(x: 0, y: 0),
                                  end: CGPoint(x: 60, y: 0))
    assertEqual(SnipAnnotationScaler.scaled(flatLine, steps: 1).changed, false,
                "零高直线没有可缩放的面，原样返回")

    // MARK: 箭头与序号：几何缩放（箭头大小跟着箭头轮廓变）
    let arrow = SnipAnnotation(kind: .arrow,
                               start: CGPoint(x: 0, y: 0),
                               end: CGPoint(x: 120, y: 60))
    let (arrowBigger, arrowChanged) = SnipAnnotationScaler.scaled(arrow, steps: 1)
    assertEqual(arrowChanged, true, "箭头参与整体缩放")
    assertCloseTo(arrowBigger.boundingRect.width, 128.4, 0.05, "箭头包围盒按 1.07 放大")
    // 序号：包围盒由 start/end 决定，缩包围盒 = 圆底与数字一起变（字号由半径推导）
    let number = SnipAnnotation(kind: .number,
                                start: CGPoint(x: 90, y: 90),
                                end: CGPoint(x: 110, y: 110),
                                text: "1")
    let (numberBigger, numberChanged) = SnipAnnotationScaler.scaled(number, steps: 1)
    assertEqual(numberChanged, true, "序号参与整体缩放")
    assertCloseTo(numberBigger.boundingRect.width, 21.4, 0.05, "序号直径按 1.07 放大")
    assertCloseTo(numberBigger.boundingRect.midX, 100, 0.01, "序号圆心不动")
    assertEqual(numberBigger.text, "1", "缩放不改编号")

    // MARK: 文字：不参与几何缩放（字大改字号，不是挪包围盒）
    let text = SnipAnnotation(kind: .text,
                              start: CGPoint(x: 10, y: 10),
                              end: CGPoint(x: 10, y: 10),
                              text: "标注")
    let (textSame, textChanged) = SnipAnnotationScaler.scaled(text, steps: 3)
    assertEqual(textChanged, false, "文字不参与几何缩放")
    assertEqual(textSame.start, text.start, "文字绘制锚点不动")
    assertCloseTo(textSame.fontSize, text.fontSize, 0.001, "字号由 fontScale / 样式控制，几何缩放不碰它")

    // MARK: 锚点：传指针位置时以指针为锚
    let anchored = SnipAnnotationScaler.scaled(rect,
                                               steps: 1,
                                               anchor: CGPoint(x: 100, y: 100)).annotation
    assertCloseTo(anchored.start.x, 100, 0.01, "锚点横向不动")
    assertCloseTo(anchored.start.y, 100, 0.01, "锚点纵向不动")
    assertCloseTo(anchored.end.x, 207, 0.02, "另一侧撑开 7%")
    assertCloseTo(anchored.boundingRect.width, 107, 0.02, "以指针为锚时尺寸同样是 ×1.07")
    // 缺省锚点仍是中心（与传 nil 等价）
    let nilAnchored = SnipAnnotationScaler.scaled(rect, steps: 1, anchor: nil).annotation
    assertCloseTo(nilAnchored.boundingRect.midX, bigger.boundingRect.midX, 0.01,
                  "anchor 传 nil 与不传的行为一致")

    // MARK: 轴向：⇧ = 自由缩放（只改一条轴，另一条原样）
    // 若另一条轴也跟着乘，⇧ 就只是改倍率快慢，没给用户新能力。
    let horizontal = SnipAnnotationScaler.scaled(rect, steps: 1, axis: .horizontal).annotation
    assertCloseTo(horizontal.boundingRect.width, 107, 0.02, "横向：宽度 ×1.07")
    assertCloseTo(horizontal.boundingRect.height, 100, 0.01, "横向：高度一毫不动")
    let vertical = SnipAnnotationScaler.scaled(rect, steps: 1, axis: .vertical).annotation
    assertCloseTo(vertical.boundingRect.height, 107, 0.02, "纵向：高度 ×1.07")
    assertCloseTo(vertical.boundingRect.width, 100, 0.01, "纵向：宽度一毫不动")
    // 缺省 .both 必须与改造前一致，否则既有调用方行为静默改变
    let bothAxis = SnipAnnotationScaler.scaled(rect, steps: 1, axis: .both).annotation
    assertCloseTo(bothAxis.boundingRect.width, 107, 0.02, "缺省 both：宽度 ×1.07")
    assertCloseTo(bothAxis.boundingRect.height, 107, 0.02, "缺省 both：高度同比")
    // 单轴只判参与轴的上下限：零高直线横向仍能拉长，纵向没有可缩的面
    assertEqual(SnipAnnotationScaler.scaled(flatLine, steps: 1, axis: .horizontal).changed, true, "零高线横向可缩")
    assertEqual(SnipAnnotationScaler.scaled(flatLine, steps: 1, axis: .vertical).changed, false, "零高线纵向不可缩")

    // MARK: 0 步等于不动
    assertEqual(SnipAnnotationScaler.scaled(rect, steps: 0).changed, false, "0 步不变")

    // 轴向与闸门的纯逻辑单测同住本文件：它们是同一套「滚轮调图形」的手感口径，
    // 分开放会让「⇧ 到底是等比还是自由」「闸门多久」两处各写一遍、各自漂移。
    runSnipWheelActivationTests()

    print("✅ 标注整体缩放测试通过")
}

// MARK: - 滚轮激活闸门与 ⇧ 轴向判定

/// 覆盖「指针定向」的两块纯口径：
/// 1. 悬停闸门 —— 划过不改、稳住 150ms 才接管（否则途中掠过的标注先被改掉）
/// 2. ⇧ 轴向 —— 自由缩放按指针相对包围盒中心的偏移定主轴，且必须确定（不许随浮点抖动）
func runSnipWheelActivationTests() {
    // 闸门：刚命中 / 未满 150ms / 刚满 / 远超
    let gate = SnipWheelHoverGate.self
    assertEqual(gate.isActivated(hoveredIndex: 2, activatedAt: nil, now: 100), false, "刚命中还没记时刻：不接管")
    assertEqual(gate.isActivated(hoveredIndex: 2, activatedAt: 10, now: 10.1), false, "停 100ms 还不够")
    assertEqual(gate.isActivated(hoveredIndex: 2, activatedAt: 10, now: 10.15), true, "满 150ms 开始接管")
    assertEqual(gate.isActivated(hoveredIndex: 2, activatedAt: 10, now: 30), true, "稳住更久当然接管")
    assertEqual(gate.isActivated(hoveredIndex: nil, activatedAt: 10, now: 30), false, "没命中任何标注：不通过")
    assertEqual(SnipWheelHoverGate.isActivated(hoveredIndex: 1, activatedAt: 20, now: 15), false,
                "时钟回拨按未稳住处理（宁可不调，也不在指针飞的时候改图形）")
    assertEqual(SnipWheelHoverGate.dwell, 0.15, "闸门 150ms")

    // 高亮：只在命中且过闸时画，画布级结果（toolDefault / none）不留描边
    assertEqual(SnipWheelHoverHighlight.index(hoveredIndex: 3, activatedAt: 0, now: 1), 3,
                "命中且过闸：高亮该下标")
    assertEqual(SnipWheelHoverHighlight.index(hoveredIndex: 3, activatedAt: 10, now: 10.05), nil,
                "虽然命中了但还没稳住：不画描边（否则鼠标一扫满屏蓝框）")
    assertEqual(SnipWheelHoverHighlight.index(hoveredIndex: nil, activatedAt: 0, now: 1), nil,
                "空白画布：没有可高亮的对象")
    // 高亮与接管必须是同一判据，否则会出现「亮了却不听话」或「悄悄改了别处」
    assertEqual(SnipWheelHoverHighlight.index(hoveredIndex: 3, activatedAt: 10, now: 10.15),
                SnipWheelHoverGate.isActivated(hoveredIndex: 3, activatedAt: 10, now: 10.15) ? 3 : nil,
                "高亮判据与滚轮接管判据同源")

    // ⇧ 轴向：不按 ⇧ 一律等比，不看不问
    let rectForAxis = SnipAnnotation(kind: .rectangle,
                                     start: CGPoint(x: 100, y: 100),
                                     end: CGPoint(x: 300, y: 200))
    assertEqual(SnipWheelScaleAxis.resolve(freeform: false,
                                           annotation: rectForAxis,
                                           pointer: CGPoint(x: 295, y: 195)),
                .both, "不按 ⇧：等比，指针位置不参与")
    // 按 ⇧：指针离中心更远的轴就是主轴
    assertEqual(SnipWheelScaleAxis.resolve(freeform: true,
                                           annotation: rectForAxis,
                                           pointer: CGPoint(x: 295, y: 150)),
                .horizontal, "指针压右边：横向放大")
    assertEqual(SnipWheelScaleAxis.resolve(freeform: true,
                                           annotation: rectForAxis,
                                           pointer: CGPoint(x: 200, y: 195)),
                .vertical, "指针压上下边：纵向放大")
    assertEqual(SnipWheelScaleAxis.resolve(freeform: true,
                                           annotation: rectForAxis,
                                           pointer: CGPoint(x: 200, y: 150)),
                .horizontal, "正好在中心：回落横向（必须是确定的一个，否则手势会随机变大方向）")
}

// MARK: - 浮点断言（点坐标天然带误差，不能直接 ==）

/// 按容差比较 CGFloat —— 缩放是浮点乘法，相等判断必须带容差，否则测试自己就是假红
private func assertCloseTo(_ actual: CGFloat,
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
