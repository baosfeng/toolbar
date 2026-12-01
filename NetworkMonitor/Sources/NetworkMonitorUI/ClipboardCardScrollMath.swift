import CoreGraphics

// MARK: - 卡片流滚动手感口径（纯逻辑）

/// 卡片流横向滚动的算术 —— 纯函数，不含 AppKit，供滚动接线与 TestRunner 共用
///
/// 为什么单独收口：滚轮事件在面板里会经过「卡片 → 内容容器 → clipView → NSScrollView」四级，
/// 折算与夹紧若各写一份，改一处手感就会与另一处打架（历史上纵向滚轮被 NSScrollView 吞掉，
/// 就是因为折算逻辑挂在了它上游的外层视图上）。
public enum ClipboardCardScrollMath {

    /// 机械滚轮一格折算的横向位移（pt）
    ///
    /// 精确设备（触控板 / 妙控鼠标）的 delta 已是点，直接使用；
    /// 传统滚轮一行只有 ±1…±3，乘 10 才有「一格挪一截卡片」的手感。
    public static let wheelLineStep: CGFloat = 10

    /// 一次滚动事件折算出的横向位移（正值 = 滚轮向上 / 手势往左，与 NSEvent 同号）
    ///
    /// 纵向与横向手势都收：面板只有一条横向卡片行，用户滚上下与滑左右是同一个意图。
    /// 取绝对值大的那个分量 —— 斜向手势下两个分量同时非零，相加会让速度翻倍。
    public static func horizontalDelta(scrollingDeltaX: CGFloat,
                                       scrollingDeltaY: CGFloat,
                                       isPrecise: Bool) -> CGFloat {
        let raw = abs(scrollingDeltaX) > abs(scrollingDeltaY) ? scrollingDeltaX : scrollingDeltaY
        guard raw.isFinite, raw != 0 else { return 0 }
        return isPrecise ? raw : raw * wheelLineStep
    }

    /// 横向偏移夹紧到 `[0, contentWidth - viewportWidth]`
    ///
    /// 内容比可视区窄时恒为 0：没有可滚余量就不该积累偏移，否则下一次内容变长会从半截开始。
    public static func clampedOffset(_ x: CGFloat,
                                     contentWidth: CGFloat,
                                     viewportWidth: CGFloat) -> CGFloat {
        guard x.isFinite, contentWidth.isFinite, viewportWidth.isFinite else { return 0 }
        let maxX = max(0, contentWidth - viewportWidth)
        return min(max(0, x), maxX)
    }

    /// 可视区当前显示的第一条条目下标（按内容偏移算）
    ///
    /// - Parameters:
    ///   - offsetX: 内容横向偏移（clipView.bounds.origin.x）
    ///   - insetX: 卡片流左右内边距
    ///   - cardWidth: 单张卡片宽度
    ///   - spacing: 卡片间距
    public static func firstVisibleIndex(offsetX: CGFloat,
                                         insetX: CGFloat,
                                         cardWidth: CGFloat,
                                         spacing: CGFloat) -> Int {
        let span = cardWidth + spacing
        guard span > 0, offsetX.isFinite else { return 0 }
        return max(0, Int(floor(max(0, offsetX - insetX) / span)))
    }
}
