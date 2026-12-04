// MARK: - 标注撤销栈

/// 标注集合与撤销重做栈 — 纯值类型，便于单测
///
/// 撤销的单位是**一次操作**，不是一次数组写入：新增、删除、以及「改了一条的内容 / 样式」
/// 都各记一步。改前只有 `add` 进栈，于是调字号 / 缩放图形 / 擦除都无法回退 ——
/// 用户口径是「调错了只能删掉重画」，那等于把这些旋钮都做成了不可撤销的高风险操作。
///
/// 记录方式用「整表快照」而不是「反向操作」：标注数量在截图场景里是几十条量级，
/// 快照的代价可以忽略，而反向操作要为每种改动各写一份逆运算（缩放要算倒数、擦除要还原轨迹），
/// 那是这个功能里最容易写错也最难测的部分。
public struct SnipAnnotationStack: Equatable, Sendable {

    public private(set) var annotations: [SnipAnnotation] = []
    /// 可重做的状态（每条是一次「整表快照」，与 undo 对称）
    public private(set) var redoable: [SnipAnnotation] = []
    /// 撤销历史：每项是**这一步之前**的整表状态
    private var history: [[SnipAnnotation]] = []

    /// 历史深度上限
    ///
    /// 100 步远大于一次截图的真实操作数（实测典型 10～30 条标注、每条约 1～3 次微调），
    /// 又不至于让「长时间挂着覆盖层」把内存撑起来。超出后丢最旧的一步。
    public static let maximumHistory = 100

    public init() {}

    public var isEmpty: Bool { annotations.isEmpty }
    public var canUndo: Bool { !history.isEmpty }
    public var canRedo: Bool { !redoable.isEmpty }

    /// 当前「连续调整」的分组标识（nil = 没有正在合并的连续调整）
    ///
    /// 放在栈里而不是调用方：撤销粒度是栈的属性，分组状态跟着它同生同灭。
    /// 任何一次「新的一步」（新增 / 删除 / 单次替换 / 撤销 / 重做）都会把它清回 nil，
    /// 于是「滚完一轮又加了一条标注、接着滚」不会并进上一组。
    private var activeGroup: String?

    /// 记一步历史（所有会改 annotations 的操作都要先调它）
    ///
    /// - Parameter keepingGroup: 本次步骤属于哪个连续调整分组；传 nil 表示这之后不再合并。
    private mutating func recordStep(keepingGroup group: String? = nil) {
        activeGroup = group
        history.append(annotations)
        if history.count > Self.maximumHistory {
            history.removeFirst(history.count - Self.maximumHistory)
        }
        redoable.removeAll()
    }

    /// 新增一条标注，新操作会清空重做栈
    public mutating func add(_ annotation: SnipAnnotation) {
        recordStep()
        annotations.append(annotation)
    }

    /// 撤销上一次操作（新增 / 删除 / 修改都算一步）
    public mutating func undo() {
        // 撤销之后继续滚轮不能并进「被撤销的那一组」：用户眼里的下一下是新动作
        activeGroup = nil
        guard let previous = history.popLast() else { return }
        // 重做栈按「被撤销的那一版」压入：undo 再 redo 必须回到同一份内容
        redoable = annotations
        annotations = previous
    }

    /// 重做刚撤销的一步
    public mutating func redo() {
        activeGroup = nil
        guard !redoable.isEmpty else { return }
        history.append(annotations)
        annotations = redoable
        redoable = []
    }

    /// 清空全部（不可撤销）
    public mutating func clear() {
        annotations.removeAll()
        redoable.removeAll()
        history.removeAll()
        activeGroup = nil
    }

    /// 移除某一条（橡皮擦按整条删除时使用）
    public mutating func remove(at index: Int) {
        guard annotations.indices.contains(index) else { return }
        recordStep()
        annotations.remove(at: index)
    }

    /// 原地替换某一条（改内容 / 改样式 / 缩放 / 擦除后回写）
    ///
    /// 这是一步**可撤销的修改**：此前它会清空重做栈却不记历史，
    /// 于是「滚轮调字号」这类高频操作一旦调错就永久损失原值。
    public mutating func replace(at index: Int, with annotation: SnipAnnotation) {
        guard annotations.indices.contains(index) else { return }
        recordStep()
        annotations[index] = annotation
    }

    /// 原地替换但不记历史（拖拽过程中的连续预览用）
    ///
    /// 拖拽会每帧调一次，逐帧记历史会把 100 步深度瞬间吃光，撤销一下就退一帧。
    /// 调用方约定：`beginInteractiveEdit()` 记一步，过程中走这里，松手后再调一次
    /// 普通版的 `replace` 之外的收尾（见覆盖层的拖拽实现）。
    public mutating func replaceTransiently(at index: Int, with annotation: SnipAnnotation) {
        guard annotations.indices.contains(index) else { return }
        annotations[index] = annotation
    }

    /// 原地替换某一条，并把「同一分组」的连续写入合并成**一步**撤销
    ///
    /// 滚轮调字号 / 缩放图形是一格一次写入，逐格记历史会让撤销栈暴涨：滚 30 格 = 30 步，
    /// 想退回原大小要按 30 次 ⌘Z，滚满 100 步还会把更早的历史挤掉。
    /// 分组标识由调用方给（`wheel:<旋钮>:<下标>#<手势代号>`）：换对象、换旋钮、换一段手势
    /// 都会自然落到新的一步上，因此这里不需要额外的「手势结束」收尾调用。
    ///
    /// 与「`beginInteractiveEdit()` + `replaceTransiently`」是同一套合并语义的两种写法：
    /// 拖拽是「开始前记一次、随之全瞬态」，滚轮是「按分组首格记一次、同组后续全瞬态」。
    public mutating func replaceGrouped(at index: Int, with annotation: SnipAnnotation, group: String) {
        guard annotations.indices.contains(index) else { return }
        if activeGroup != group {
            // 换组 = 新的一步：记下「这一步之前」的整表快照
            recordStep(keepingGroup: group)
        }
        annotations[index] = annotation
    }

    /// 把「接下来的一连串瞬态修改」合并成一步历史（拖拽开始时调一次）
    public mutating func beginInteractiveEdit() {
        recordStep()
    }
}
