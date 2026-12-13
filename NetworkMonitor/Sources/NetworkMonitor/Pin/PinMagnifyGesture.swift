import AppKit
import NetworkMonitorCore
import NetworkMonitorUI

// MARK: - 贴图窗的触控板捏合（缩放 / 透明度）

/// 独立成族（而不是 PinWindow+Magnify 的第 N 个扩展）：捏合与滚轮是**两条不同的 AppKit 入口**
/// （双指滑动报 `scrollWheel`、双指捏合报 `magnify`），此前只覆写了前者，
/// 贴图窗上「用触控板放大缩小」完全没有反应。
///
/// 判据与滚轮共用同一套闸（`PinScrollAdjustment.pinchIntent`：拖动中 / 惯性 / 手势结束都不响应），
/// 这里只负责把 NSEvent 映射一次再落副作用 —— 与 `PinWindow+Scroll` 的写法逐行同构，
/// 两条手势的偏差不该来自「谁多写了一个 if」。
extension PinWindow {

    /// 捏合：裸捏合缩放、⌃ + 捏合调透明度
    ///
    /// 缩放锚点取鼠标位置，与滚轮口径一致：光标底下那个内容点捏完仍在原处。
    /// 键盘 +/- 与缩略图开关仍走窗口中心（见 `setScale(_:anchor:)`）。
    override func magnify(with event: NSEvent) {
        let intent = PinScrollAdjustment.pinchIntent(
            magnification: event.magnification,
            isGestureEnded: event.phase.contains(.ended) || event.phase.contains(.cancelled),
            hasMomentum: !event.momentumPhase.isEmpty,
            isControlPressed: event.modifierFlags.contains(.control),
            isDragging: isDraggingWindow)
        switch intent {
        case .ignore:
            // 惯性 / 拖动中 / 手势结束 / 零倍数：不改任何数值，也不把事件往下传
            // （贴图窗内没有可缩放容器，传出去只会让惯性帧继续跑）
            return
        case .alpha(let delta):
            // 移动后冷却：与滚轮同一道闸（PinAlphaGate），两条手势不能一条有闸一条没有
            guard allowsGestureAlphaChange else {
                AppContext.shared.logger.debug("贴图移动后冷却中，本次 ⌃+捏合不改透明度（delta=\(delta)）")
                return
            }
            setAlpha(PinScrollAdjustment.alpha(from: alphaValue, delta: delta), source: "⌃+捏合")
        case .scale(let factor):
            setScale(PinScrollAdjustment.scale(from: currentScale, factor: factor),
                     anchor: NSEvent.mouseLocation)
        }
    }
}
