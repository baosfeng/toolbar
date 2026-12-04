import CoreGraphics
import Foundation

// MARK: - 一次截图里数值调整的会话状态

/// 覆盖层里与数值调整相关的可变状态（滚轮余量 / 放大镜倍数 / 正在输入哪个参数）
///
/// 收成一个值类型而不是三个独立属性：它们同生同灭（一次截图一份），
/// 且都不该进偏好。放在 UI target 才能被 TestRunner 直接断言复位口径。
public struct SnipNumericSession: Equatable, Sendable {

    /// 滚轮余量累加器 —— 触控板与鼠标滚轮共用的归一化（见 SnipScrollStepper）
    public var scrollStepper = SnipScrollStepper()

    /// 触控板捏合的余量累加器（见 SnipTrackpadMagnifier）
    ///
    /// 与 `scrollStepper` 分开两份：两者量纲不同（点位移 vs 无量纲倍数），
    /// 共用一份会让「先滚两下再捏一下」把滚轮的零头算进捏合里。
    public var magnifier = SnipTrackpadMagnifier()

    /// 放大镜倍数（2–16×）；选区阶段滚轮可调
    ///
    /// 不落偏好：它是一次性的「看清这段像素」的辅助，不是用户的长期偏好。
    public var magnifierZoom: CGFloat = SnipNumericParam.magnifierZoom.defaultValue

    /// 连续调整的手势代号：每开始一段新的滚轮 / 捏合 +1
    ///
    /// 分组撤销靠它把「这一段手势」与「上一段」分开：滚轮是逐格写入，
    /// 若只按「哪一条 + 哪根旋钮」分组，用户松手停顿一会儿接着滚会并进上一组，
    /// 撤销一次直接跳回「第一次滚之前」，比他预期的步子大。
    /// 边界判定在 `SnipScrollGrouping.continuesGesture`（阶段 + 空闲间隔）。
    public var gestureSerial = 0

    /// 上一次滚轮 / 捏合的时间（systemUptime 秒；nil = 还没滚过）
    public var lastGestureActivity: TimeInterval?

    /// 正在输入哪个数值（nil = 没有数值输入框）
    ///
    /// 输入框本身不挂业务状态：同一个 SizeEditorField 被尺寸输入与数值输入复用，
    /// 若把参数存在 field 上，两条链路会互相污染。
    public var editingParam: SnipNumericParam?

    public init() {}

    /// 换工具 / 换参数时清掉余量，避免上一根旋钮的累计影响下一根
    public mutating func resetScroll() {
        scrollStepper.reset()
        magnifier.reset()
        // 换旋钮就开始新的一段：否则新旋钮的第一格会并进旧旋钮那一组
        lastGestureActivity = nil
        gestureSerial += 1
    }

    /// 登记一次滚轮 / 捏合事件，必要时开一段新手势；返回本次写入所属的分组代号
    ///
    /// 边界判定交给纯函数（`SnipScrollGrouping`），这里只做状态推进：
    /// 视图 / 控制器都不必自己判断「这两格算不算同一次」。
    public mutating func beginGesture(now: TimeInterval,
                                      phaseEnded: Bool,
                                      hasMomentum: Bool) -> Int {
        if !SnipScrollGrouping.continuesGesture(lastActivity: lastGestureActivity,
                                                now: now,
                                                phaseEnded: phaseEnded,
                                                hasMomentum: hasMomentum) {
            gestureSerial += 1
        }
        lastGestureActivity = now
        return gestureSerial
    }
}
