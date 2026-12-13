import AppKit
import NetworkMonitorCore
import NetworkMonitorUI

// MARK: - 贴图窗的缩放与透明度（滚轮 / 键位 / 中键共用出口）

/// 从 PinWindow.swift 拆出：主文件只保留窗口自身的核心职责
/// （建窗 / 键盘 / 变换 / 棋盘底 / 右键菜单）。
///
/// 收口理由（用户报的 bug）：「我移动贴图的时候，贴图的透明度还会发生变化，越来越透明了」。
/// 与透明度有关的三条路径原先散在主文件里（滚轮、键位 ⌃+ / ⌃-、中键重置），
/// 每条各写一份钳制区间，于是拖动时被带出的滚轮事件没人拦得住。
/// 现在三条路径共用 setAlpha，判据（拖动 / 惯性 / 移动后冷却）全在
/// NetworkMonitorUI 的 PinScrollAdjustment 与 PinAlphaGate。
extension PinWindow {

    // MARK: - 滚轮：缩放 / 透明度

    /// 拖动会话开始 / 结束（PinContentView 调用；跨文件访问故放宽为 internal）
    func setDraggingWindow(_ dragging: Bool) {
        isDraggingWindow = dragging
    }

    /// 此刻是否允许手势改透明度
    ///
    /// 判据分两层：拖动会话中一律不许（`PinScrollAdjustment.intent` 也拦），
    /// **窗口刚被移动过也不许**（`PinAlphaGate`）——后者专门覆盖系统级拖动：
    /// 那时 PinContentView 根本收不到 mouseDown，拖动会话闸形同虚设，
    /// 而手指顺手滚动 / 捏合照样落在窗口上，⌃ 一并在按就会把透明度越调越低。
    var allowsGestureAlphaChange: Bool {
        PinAlphaGate.allowsAlphaChange(now: Date.timeIntervalSinceReferenceDate,
                                       lastMoveAt: lastMoveAt,
                                       isDragging: isDraggingWindow)
    }

    /// 滚轮：裸滚轮缩放、⌃ + 滚轮调透明度
    ///
    /// 判据全在 PinScrollAdjustment（惯性放行 / 拖动中忽略 / 按设备取步长），
    /// 这里只把 NSEvent 的阶段映射一次再落副作用 —— 改前直接读 scrollingDeltaY × 0.03，
    /// 触控板轻轻一划（deltaY≈30）透明度就归零，是「越来越透明」的根因。
    override func scrollWheel(with event: NSEvent) {
        // 自愈：mouseUp 丢过（拖到别的 App 上松手）会让拖动闸永久为 true，滚轮从此全失效
        if isDraggingWindow, NSEvent.pressedMouseButtons == 0 {
            setDraggingWindow(false)
        }
        let intent = PinScrollAdjustment.intent(
            scrollingDeltaY: event.scrollingDeltaY,
            phase: PinScrollAdjustment.Phase(rawPhaseBits: event.phase.rawValue),
            momentumPhase: PinScrollAdjustment.Phase(rawPhaseBits: event.momentumPhase.rawValue),
            hasPreciseScrollingDeltas: event.hasPreciseScrollingDeltas,
            isControlPressed: event.modifierFlags.contains(.control),
            isDragging: isDraggingWindow)
        switch intent {
        case .ignore:
            // 惯性 / 拖动中 / 零位移：不改任何数值。
            // 不转给 super：贴图窗内没有可滚动容器，转出去只会让惯性帧继续往下传
            return
        case .alpha(let delta):
            guard allowsGestureAlphaChange else {
                AppContext.shared.logger.debug("贴图移动后冷却中，本次 ⌃+滚轮不改透明度（delta=\(delta)）")
                return
            }
            setAlpha(PinScrollAdjustment.alpha(from: alphaValue, delta: delta), source: "⌃+滚轮")
        case .scale(let factor):
            // 以鼠标为锚缩放（Snipaste 口径）：光标底下那个内容点缩放后保持不动
            setScale(PinScrollAdjustment.scale(from: currentScale, factor: factor),
                     anchor: NSEvent.mouseLocation)
        }
    }

    // MARK: - 缩放

    /// 缩放贴图
    ///
    /// - Parameter anchor: 屏幕坐标锚点；传 nil 表示以窗口中心为锚，
    ///   键盘 + / - 与缩略图开关走这条，行为与「以中心缩放」的旧实现逐点一致。
    ///   滚轮传鼠标位置，锚点下的内容点缩放前后落在同一处。
    func setScale(_ scale: CGFloat, anchor: CGPoint? = nil) {
        let clamped = PinScrollAdjustment.clampScale(scale)
        guard abs(clamped - currentScale) > 0.0001 else { return }
        currentScale = clamped
        applySize(CGSize(width: baseSize.width * clamped, height: baseSize.height * clamped),
                  anchor: anchor)
    }

    // MARK: - 透明度

    /// 设置透明度（钳制区间在 PinScrollAdjustment，全仓只定义一处）
    ///
    /// `source` 必填：这条日志是「越来越淡」反馈的唯一现场证据——
    /// 之前透明度被改是静默的，用户与我们都拿不到「谁改的、改了多少」。
    func setAlpha(_ alpha: CGFloat, source: String) {
        let clamped = PinScrollAdjustment.clampAlpha(alpha)
        // 无变化不写、也不打日志：手势每帧都会进来，重复值会把手势证据刷没
        guard abs(clamped - alphaValue) > 0.0005 else { return }
        AppContext.shared.logger.info(
            "贴图透明度 \(Self.alphaText(alphaValue)) → \(Self.alphaText(clamped))（\(source)）")
        alphaValue = clamped
    }

    /// 按增量调透明度（键位 ⌃+ / ⌃- 走这条）
    func adjustAlpha(by delta: CGFloat) {
        setAlpha(alphaValue + delta, source: "键位 ⌃+ / ⌃-")
    }

    /// 透明度两位小数（日志口径：对照反馈值时要能一眼看出 0.85 → 0.12 这种累积）
    private static func alphaText(_ value: CGFloat) -> String {
        String(format: "%.2f", Double(value))
    }
}
