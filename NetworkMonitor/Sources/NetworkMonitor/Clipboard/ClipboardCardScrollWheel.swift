import AppKit
import NetworkMonitorUI

// MARK: - 卡片行的鼠标滚轮 → 横向翻卡

/// 卡片流的滚轮通路 —— 从 `ClipboardCardFlowView` 族整体独立成族
///
/// 为什么单独一个文件（而不是继续塞进 `+ScrollFollow`）：同族门禁按类名前缀聚合行数且只允许变小，
/// 滚轮是新领域（事件路由 + 折算 + 夹紧），落进新族才不撑大既有族；
/// 与 `ClipboardCardDrag` 当初独立成族的理由一致。
///
/// 事件路由是这段代码的主体（折算本身只有十几行）。卡片区是四层结构：
///
///     ClipboardCardFlowView → NSScrollView → NSClipView → 容器 → 卡片 × N
///
/// AppKit 的滚轮从**最内层命中视图**起算、再沿 nextResponder 上冒。卡片没重写 `scrollWheel`，
/// 默认实现会把它冒给父视图（容器）；容器若也不接，事件就撞上内层 NSScrollView ——
/// 这一行只有横向内容、纵向零余量，它判定「没得滚」后直接消费掉，
/// 卡片流里的折算一次都执行不到（这就是「鼠标怎么滚都不动」）。
/// 因此容器与滚动视图两处都必须把事件转回卡片流，口径只保留一份。
extension ClipboardCardFlowView {

    /// 两处转发接线（`buildScrollView` 调用一次）
    ///
    /// 卡片不需要单独接线：它不重写 `scrollWheel`，默认实现沿响应链冒到容器为止。
    func wireScrollWheelToCardFlow() {
        // 卡片之间的空隙与上下留白落在容器上
        cardsContainer.onScrollWheel = { [weak self] event in
            self?.scrollWheel(with: event)
        }
        // 卡片区被滚动视图铺满：落在滚动条 / 边缘区域时命中的是它，兜底转回
        scrollView.onScrollWheel = { [weak self] event in
            self?.scrollWheel(with: event)
        }
    }

    /// 滚轮 / 触控板折算成「横向翻卡片」
    ///
    /// 纵横向都接（取绝对值大的分量，口径见 `ClipboardCardScrollMath`）；
    /// 一次事件里自己把偏移夹紧到可滚范围内，到两端就停住、不回绕。
    override func scrollWheel(with event: NSEvent) {
        let clip = scrollView.contentView
        let maxX = max(0, cardsContainer.frame.width - clip.bounds.width)
        guard maxX > 0 else { return super.scrollWheel(with: event) }
        let delta = ClipboardCardScrollMath.horizontalDelta(
            scrollingDeltaX: event.scrollingDeltaX,
            scrollingDeltaY: event.scrollingDeltaY,
            isPrecise: event.hasPreciseScrollingDeltas)
        guard delta != 0 else { return super.scrollWheel(with: event) }
        // 方向与系统一致：delta 为正（滚轮向上 / 双指上推）= 内容向左走、看到更靠后的条目
        var origin = clip.bounds.origin
        origin.x = ClipboardCardScrollMath.clampedOffset(origin.x + delta,
                                                          contentWidth: cardsContainer.frame.width,
                                                          viewportWidth: clip.bounds.width)
        clip.scroll(to: origin)
        scrollView.reflectScrolledClipView(clip)
    }
}
