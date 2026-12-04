import Foundation

// MARK: - 文字框接力（已有输入框时再建框，纯逻辑可单测）

/// 「要在某个位置开一个文字输入框」时，已经开着的那个框该怎么处置
///
/// 用户报的「无法输入多个文字框框，只能在一个文字框框输入」根因就在这里：
/// `beginTextEditing` 早期第一行是 `guard textEditor == nil else { return }`，
/// 输入框已存在时既不动旧框、也不建新框，整块画布同一时刻只剩一个可输入位置。
/// Snipaste / Flameshot 的语义是「点新位置 = 先提交当前框，再在新位置建框」；
/// 落字必须复用 `commitTextEditing()`（空内容丢弃 / 改文字清空即删除都在那里），
/// 自己再写一份落字逻辑迟早与它漂移。
public enum SnipTextEditingIntent {

    /// 这一次「开框」请求该怎么执行
    public enum Begin: Equatable {
        /// 当前没有输入框：直接建
        case beginNow
        /// 有输入框且目标不同：先落字，再在新位置建框
        case commitThenBegin
        /// 正在编辑的就是同一个目标：原框保持不动（否则同一次点击会把光标与选区重置一遍）
        case keepCurrent
    }

    /// 判定一次开框请求
    ///
    /// - Parameters:
    ///   - hasEditor: 当前是否已存在文字输入框
    ///   - requestedIndex: 这次要编辑的标注下标；nil = 在空白处新建
    ///   - currentIndex: 已有输入框正在编辑的标注下标；nil = 那个框也是在空白处新建
    public static func begin(hasEditor: Bool,
                             requestedIndex: Int?,
                             currentIndex: Int?) -> Begin {
        guard hasEditor else { return .beginNow }
        // 只有「改同一条已有文字」才算同一目标：两边都是 nil 是两次不同的「空白处新建」，
        // 落点可能不同，必须走「提交旧框 + 在新落点建框」
        if let requestedIndex, requestedIndex == currentIndex {
            return .keepCurrent
        }
        return .commitThenBegin
    }

    /// 提交旧框后，这次要编辑的标注下标该不该跟着前移
    ///
    /// 既有语义里「改文字时把内容清空 = 删掉这条文字」，提交时真会少掉一条标注。
    /// 若删掉的那条排在本次目标之前，后面所有下标整体前移一位——不修正就会把
    /// 「改 B」落到 B 的下一条上（用户看到的是改了不该改的那条）。
    ///
    /// - Parameters:
    ///   - requestedIndex: 本次要编辑的标注下标；nil = 空白处新建，无需修正
    ///   - removedIndex: 提交时被删掉的标注下标；没删任何东西传 nil
    public static func shiftedIndex(_ requestedIndex: Int?, removing removedIndex: Int?) -> Int? {
        guard let requestedIndex, let removedIndex, requestedIndex > removedIndex else {
            return requestedIndex
        }
        return requestedIndex - 1
    }
}
