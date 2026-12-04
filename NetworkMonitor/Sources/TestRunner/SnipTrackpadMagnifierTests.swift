import CoreGraphics
import Foundation
import NetworkMonitorCore
import NetworkMonitorUI

// MARK: - 触控板捏合 / 手势缩放

/// 覆盖用户报的「触控板没法放大缩小」：
/// 1. 捏合归一化 —— 一次手势累计的 magnification 要折成可用的步数，且正负对称、不漂移
/// 2. 手势结束清余量 —— 下一次捏合从 0 起算，不把上次的零头带进来
/// 3. 贴图窗捏合判据 —— 与滚轮同一套闸（拖动中 / 惯性 / 手势结束都不响应）
/// 4. 缩放器步数钳制 —— 猛地一捏不会一帧撞到 20 倍上限
func runSnipTrackpadMagnifierTests() {
    print("🧪 Testing 触控板捏合（归一化 / 手势闸 / 步数钳制）...")

    // MARK: 1) 一次轻捏就该走一步
    var light = SnipTrackpadMagnifier()
    assertEqual(light.feed(magnification: 0.05, isGestureEnded: false), 0,
                "累计 0.05（不足一档 0.07）：先不消费")
    assertEqual(light.feed(magnification: 0.05, isGestureEnded: false), 1,
                "累计 0.10：满一档走 1 步（零头留下）")
    assertEqual(light.feed(magnification: 0.02, isGestureEnded: false), 0,
                "剩下的 0.03 不够一档：不消费")
    assertEqual(light.feed(magnification: 0.04, isGestureEnded: false), 1,
                "攒到 0.07 再走一步：余量跨事件保留")

    // MARK: 2) 正负对称：放大 N 格再缩小 N 格，累计量回到起点
    var symmetric = SnipTrackpadMagnifier()
    var up = 0
    for _ in 0..<6 { up += symmetric.feed(magnification: 0.07, isGestureEnded: false) }
    var down = 0
    for _ in 0..<6 { down += symmetric.feed(magnification: -0.07, isGestureEnded: false) }
    assertEqual(up, 6, "正方向推进 6 步")
    assertEqual(down, -6, "反方向推进 -6 步（严格对称，不漂移）")
    assertEqual(symmetric.feed(magnification: 0.07, isGestureEnded: false), 1,
                "来回捏完仍是一档一步：余量没有残留漂移")

    // MARK: 3) 一次手势结束就清余量
    var gesture = SnipTrackpadMagnifier()
    _ = gesture.feed(magnification: 0.05, isGestureEnded: false)
    assertEqual(gesture.feed(magnification: 0, isGestureEnded: true), 0, "手势结束不消费")
    assertEqual(gesture.feed(magnification: 0.05, isGestureEnded: false), 0,
                "结束已清余量：下一次捏合的 0.05 不该接着上次的 0.05 凑成一档")

    // MARK: 4) 惯性标记（捏合不该有，有就是别的设备混进来的）
    var momentum = SnipTrackpadMagnifier()
    assertEqual(momentum.feed(magnification: 0.5, isGestureEnded: false, hasMomentum: true), 0,
                "带惯性阶段的事件一律不消费")
    assertEqual(momentum.feed(magnification: 0.5, isGestureEnded: false), 7,
                "惯性事件也把余量清了：之后一次 0.5 恰好 7 步（0.5 / 0.07 取整）")

    // MARK: 5) 单次事件封顶
    var burst = SnipTrackpadMagnifier()
    assertEqual(burst.feed(magnification: 10, isGestureEnded: false), SnipTrackpadMagnifier.maximumSteps,
                "猛地一捏封顶 8 步，不会一帧撞到缩放上限")
    assertEqual(SnipTrackpadMagnifier.stepRatio, SnipAnnotationScaler.stepRatio,
                "归一化档位与缩放器步进同源（7%），不会两处各写一个数")

    // MARK: 6) 贴图窗捏合判据：与滚轮同一套闸
    assertEqual(scaleFactor_z(PinScrollAdjustment.pinchIntent(
        magnification: 0.2, isGestureEnded: false, hasMomentum: false,
        isControlPressed: false, isDragging: false)) ?? 0,
                CGFloat(exp(0.2)), "裸捏合 = e^0.2 ≈ ×1.22（指数因子，正负互为倒数）")
    assertEqual(scaleFactor_z(PinScrollAdjustment.pinchIntent(
        magnification: -0.2, isGestureEnded: false, hasMomentum: false,
        isControlPressed: false, isDragging: false)) ?? 0,
                CGFloat(exp(-0.2)), "反向捏合 = e^-0.2，与 +0.2 严格互为倒数")
    assertEqual(alphaDelta_z(PinScrollAdjustment.pinchIntent(
        magnification: 0.2, isGestureEnded: false, hasMomentum: false,
        isControlPressed: true, isDragging: false)) ?? 0,
                PinScrollAdjustment.pinchAlphaPerUnit * 0.2, "⌃ + 捏合调透明度（加法量纲）")
    assertEqual(PinScrollAdjustment.pinchIntent(magnification: 0.2, isGestureEnded: false,
                                                hasMomentum: false,
                                                isControlPressed: false, isDragging: true),
                .ignore, "拖动中不响应捏合（否则「一边拖一边变大」）")
    assertEqual(PinScrollAdjustment.pinchIntent(magnification: 0.2, isGestureEnded: false,
                                                hasMomentum: true,
                                                isControlPressed: false, isDragging: false),
                .ignore, "惯性阶段不响应捏合")
    assertEqual(PinScrollAdjustment.pinchIntent(magnification: 0.2, isGestureEnded: true,
                                                hasMomentum: false,
                                                isControlPressed: false, isDragging: false),
                .ignore, "手势结束事件没有有效倍数：不响应")
    assertEqual(PinScrollAdjustment.pinchIntent(magnification: 0, isGestureEnded: false,
                                                hasMomentum: false,
                                                isControlPressed: false, isDragging: false),
                .ignore, "零位移不响应")

    // 来回捏的乘法对称性：×1.2 再 ×0.8 回到原尺寸（容差内），加法增量在两端会漂
    var scale: CGFloat = 3
    scale = PinScrollAdjustment.scale(from: scale, factor: CGFloat(exp(0.4)))
    scale = PinScrollAdjustment.scale(from: scale, factor: CGFloat(exp(-0.4)))
    assertEqual(abs(scale - 3) < 0.0001, true, "捏大再捏小回到原尺寸，不累积放大")


    print("✅ 触控板捏合测试通过")
}

// MARK: - 意图解包（Intent 带关联值，浮点末位误差会让直接比较假红）

private func scaleFactor_z(_ intent: PinScrollAdjustment.Intent) -> CGFloat? {
    guard case .scale(let factor) = intent else { return nil }
    return factor
}

private func alphaDelta_z(_ intent: PinScrollAdjustment.Intent) -> CGFloat? {
    guard case .alpha(let delta) = intent else { return nil }
    return delta
}
