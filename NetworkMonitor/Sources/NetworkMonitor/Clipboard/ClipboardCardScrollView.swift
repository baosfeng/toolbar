import AppKit

// MARK: - 卡片行的滚动容器

/// 卡片行的滚动容器 —— 只负责把滚轮交回卡片流，自己不做任何滚动算术
///
/// 为什么必须由它接手：卡片区被这张 NSScrollView 铺满，鼠标停在任何位置
/// （卡片上、卡片间隙、上下留白）命中的最终都是它内部的 NSClipView。
/// 纵向滚轮到达 NSScrollView 时，它只看纵向余量 —— 这一行只有横向内容、纵向零余量，
/// 于是判定「没得滚」并把事件吃掉，卡片流里的折算逻辑永远收不到事件。
///
/// 折算与夹紧仍然只有一份：在 `ClipboardCardFlowView+ScrollFollow`（口径在 ClipboardCardScrollMath）。
@MainActor
final class ClipboardCardScrollView: NSScrollView {

    /// 滚轮转发出入口（由卡片流接线）
    var onScrollWheel: ((NSEvent) -> Void)?

    override func scrollWheel(with event: NSEvent) {
        guard let onScrollWheel else { return super.scrollWheel(with: event) }
        onScrollWheel(event)
    }
}
