import Foundation

// MARK: - 滚轮连续调整的分组

/// 一次「滚轮 / 捏合」手势的边界判定，以及连续调整用的分组标识
///
/// 为什么需要它：滚轮调字号是一格一次写入，逐格记历史会让撤销栈暴涨 ——
/// 滚 30 格 = 30 步，想退回原大小要按 30 次 ⌘Z，滚满 100 步还把更早的历史挤掉。
/// 但「哪些格属于同一次调整」不能只看写入次数：用户松手停顿两秒再滚，
/// 心智上是两次动作，希望撤销一次回到「第一次调完」的样子。
///
/// 判定用两个信号，缺一不可：
/// 1. 手势阶段 —— 触控板捏合会报 phase / momentumPhase，结束就是结束；
/// 2. 空闲间隔 —— 普通鼠标滚轮不带 phase，只能靠「两格之间隔了多久」判断。
///
/// 纯值口径放在这里（UI target）而不是视图里：能被 TestRunner 直接断言，
/// 也避免「滚轮与捏合各写一套边界」后彼此漂移。
public enum SnipScrollGrouping {

    /// 两格之间超过这个间隔就算「新的一次调整」
    ///
    /// 0.8s 的口径：慢滚的人两格之间约 0.3～0.5s，仍算同一次；
    /// 停下来看一眼再滚（>1s）则落新的一步，符合「这是我第二次调」的直觉。
    public static let idleGap: TimeInterval = 0.8

    /// 这一次事件是否还属于上一段手势
    ///
    /// - Parameters:
    ///   - lastActivity: 上一次滚轮 / 捏合的时间（nil = 还没有过）
    ///   - now: 本次事件时间
    ///   - phaseEnded: 事件阶段是 ended / cancelled
    ///   - hasMomentum: 事件带惯性阶段（松手后的滑行）
    public static func continuesGesture(lastActivity: TimeInterval?,
                                        now: TimeInterval,
                                        phaseEnded: Bool,
                                        hasMomentum: Bool) -> Bool {
        // 手势已结束 / 进入惯性：这一段到此为止，下一格无论多快都是新的一组
        guard !phaseEnded, !hasMomentum else { return false }
        guard let lastActivity else { return false }
        return now - lastActivity <= idleGap
    }

    /// 连续调整的分组标识：同一次手势里改同一条的同一类旋钮 = 同一个分组
    ///
    /// 三段都参与标识，所以「换标注」「换旋钮」「换一段手势」都会自然落到新的一步上，
    /// 不需要任何显式的「分组结束」收尾调用 —— 少一处该调没调的收尾，就少一种合并失效。
    public static func group(kind: String, index: Int, gesture: Int) -> String {
        "wheel:" + kind + ":" + String(index) + "#" + String(gesture)
    }
}
