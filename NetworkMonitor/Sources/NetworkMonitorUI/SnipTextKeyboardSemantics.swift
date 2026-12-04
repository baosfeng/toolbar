import Foundation

// MARK: - 文字输入框的落字键语义（回车 / Esc / 输入法组合态）

/// 一次「落字键」该怎么处理 —— 三家对标工具的一致口径，也是本项目的单点真源
///
/// 为什么抽到 UI target：真机上这三条路径（`cancelOperation` / `doCommandBy` / `action`）
/// 互相咬合、且要靠输入法现场才能触发，单元测试构造不出来；
/// 但「组合中归输入法、非组合态落字」这个裁决本身可以穷举，抽出来才测得到。
/// `SizeEditorField` 的三条实际路径都调这里，口径只此一份。
public enum SnipTextKeySemantics {

    /// 一次落字键的处理结果
    public enum Outcome: Equatable {
        /// 归输入法处理（选字 / 取消组合）：不落字、也不结束编辑
        case deferToInputMethod
        /// 落字（提交内容并卸下输入框）
        case land
        /// 不是落字键，照常交给输入框
        case passThrough
    }

    /// Return 的 keyCode（`NSEvent.keyCode`）
    public static let returnKeyCode: UInt16 = 36
    /// Esc 的 keyCode
    public static let escapeKeyCode: UInt16 = 53

    /// 判定一次按键
    ///
    /// 关键的一条是 `deferToInputMethod`：中文输入法里「回车选字」与「回车落字」是同一个键，
    /// 组合中（拼音还没上屏）必须归输入法 —— 否则拼音刚选完第一个字、整段文字就被提交，
    /// 输入框被收走，后面的话再也打不进去。Esc 同理：组合中的 Esc 是「取消这次组合」，
    /// 既不该丢弃已输入内容，也不该冒到覆盖层把整次截图取消掉。
    public static func outcome(keyCode: UInt16, composing: Bool) -> Outcome {
        guard keyCode == returnKeyCode || keyCode == escapeKeyCode else { return .passThrough }
        return composing ? .deferToInputMethod : .land
    }
}
