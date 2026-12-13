import Foundation

// MARK: - 贴图透明度调整的准入闸（纯逻辑，可单测）

/// 「这一次滚动 / 捏合能不能改透明度」——判据只有一份
///
/// 为什么在 `PinScrollAdjustment` 之外再立一道闸：滚轮换算管的是「这一格算多少」，
/// 这里管的是「这一次根本就不该算」。用户反馈的是**移动之后**图变淡，而
/// `PinContentView` 的拖动闸（`PinWindow.isDraggingWindow`）只在**我们自己收到 mouseDown** 时成立——
/// 系统级拖动（触控板三指拖移 / 辅助功能拖移 / 拖到别的 App 上松手）根本不投递 mouseDown，
/// 此时滚动 / 捏合事件照样落在窗口上，`⌃` 一并在按就成了「移动完顺手一滚，图变淡了」。
/// 因此判据改成「窗口最近真的动过没有」（`NSWindow.didMoveNotification`），不关心是谁在拖。
public enum PinAlphaGate {

    /// 窗口移动后的冷却时长（秒）
    ///
    /// 取 0.4s：人手「拖完再滚」的间隔多在 0.2s 内，0.4s 足以盖住；
    /// 真想调透明度的人等半拍再滚一格即可。**只拦透明度、不拦缩放**——
    /// 缩放是滚轮的主语义，拦掉才是真坏了。
    public static let moveCooldown: TimeInterval = 0.4

    /// 本次手势是否允许改透明度
    ///
    /// - Parameters:
    ///   - now: 当前时间（`Date.timeIntervalSinceReferenceDate` 口径）
    ///   - lastMoveAt: 窗口最近一次移动的时间；nil = 本窗还没移动过
    ///   - isDragging: 是否处于按住拖动的会话中（自家 mouseDown 置位的那一份）
    public static func allowsAlphaChange(now: TimeInterval,
                                         lastMoveAt: TimeInterval?,
                                         isDragging: Bool) -> Bool {
        if isDragging { return false }
        guard let lastMoveAt else { return true }
        // 容差 1e-9 秒：`now - lastMoveAt` 是两个大数相减，恰好落在边界时会丢精度
        // （实测 1000 - 999.6 = 0.3999999999999545），差这一点点就被判成「仍在冷却」
        return now - lastMoveAt >= moveCooldown - 1e-9
    }
}
