import Foundation

// MARK: - 方向键移动口径（纯逻辑）

/// 条目焦点的键盘步进 —— 只在两端停住，不环绕
///
/// 改造前是环绕的（末条再按 → 回第 0 条、首条再按 ← → 跳末条）：
/// 用户看的是「一条横向卡片行」，下一页该是空的、首张再往左也没有东西，
/// 环绕会让「已经到头了」这件事不可见 —— 用户以为按键丢了。
/// 口径因此固定为：到达两端返回 nil，由调用方给一句「已到最后一条」的提示。
public enum ClipboardSelectionStep {

    /// 方向键移动后的目标下标
    ///
    /// - Parameters:
    ///   - current: 当前焦点下标（负数 = 尚无焦点）
    ///   - delta: 步长（+1 下一条 / -1 上一条）
    ///   - count: 当前可见条目总数
    /// - Returns: 目标下标；已在端点或没有条目时返回 nil
    public static func next(from current: Int, delta: Int, count: Int) -> Int? {
        guard count > 0, delta != 0 else { return nil }
        // 尚无焦点：往后落第一条、往前落最后一条（首次按方向键就该有条目被选中）
        guard current >= 0 else { return delta > 0 ? 0 : count - 1 }
        let target = current + delta
        guard target >= 0, target < count else { return nil }
        return target
    }
}
