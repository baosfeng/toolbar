import AppKit
import NetworkMonitorUI

// MARK: - 输入框（尺寸 / 文字共用）

/// 覆盖层里的单行输入框 — 回车 / Esc 都交给使用方决定「落字」还是「取消」
///
/// Esc 走的是 cancelOperation(_:) 而不是 keyDown：AppKit 会先把 Esc 当作「取消」链路，
/// 只有覆写 cancelOperation 才能在输入框里真的拦到它。keyDown 里再按 keyCode 53 判一次，
/// 是为了兜住从 CGEventTap 兜底路径构造出来的事件（那条路径不经过取消链路）。
/// 从 SnipOverlayView 拆出（主文件贴近单文件 15 KiB 门禁）。
///
/// **同一个键在两个使用方那里含义不同**：文字框的回车 / Esc 都是「落字」，
/// 尺寸框的回车是「应用」、Esc 是「取消」（改错了尺寸按 Esc 应当什么都不发生）。
/// 所以本类只负责「非组合态才发键」，具体是落字还是取消由使用方挂进来的动作决定。
///
/// 输入法组合态（拼音还没选字上屏）单独开了三道闸 —— 见 `isComposing`：
/// 组合中按回车是「选字」不是「落字」，按 Esc 是「取消这次组合」不是「结束编辑」。
/// 缺了这三道闸，中文用户打完一段拼音按回车选字，整段文字会提前落成标注、
/// 输入框被收走，剩下的拼音再也打不进去。
@MainActor
final class SizeEditorField: NSTextField, NSTextFieldDelegate {

    /// 非组合态按下回车 / Esc 时要执行的动作
    ///
    /// 文字框挂「落字」（`commitTextEditing`），尺寸框挂「取消 / 应用」。
    /// 组合态根本不会调到这里 —— 那一键归输入法。
    var onLandingKey: (() -> Void)?

    /// 滚轮回调（文字输入框用：在里面滚轮要能调正在写的这条字号）
    ///
    /// 为什么必须在这里截：编辑态下键盘焦点在 field editor（NSTextView）上，
    /// 它包在一个 NSScrollView 里，滚轮事件在那里就被吃掉了，
    /// 根本冒不到覆盖层 —— 表现就是「我一边打字一边滚轮，什么都没发生」。
    var onScroll: ((NSEvent) -> Void)?

    /// 输入法是否正处在组合态
    ///
    /// 判据取 field editor（真正接收键盘的 NSTextView）的 `hasMarkedText()`：
    /// 组合中的拼音是「带标记的临时文本」，还没上屏，此刻任何「结束编辑」都会把它扔掉。
    /// 不拿 `stringValue` 判空 —— 组合中的临时文本本来就可能不进 stringValue。
    var isComposing: Bool {
        (currentEditor() as? NSTextView)?.hasMarkedText() ?? false
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        // 自己当自己的 delegate：只为拦组合态下的回车，其余命令原样交回 NSTextField，
        // 于是 `field.action` 那条既有提交链路完全不变。
        delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("不支持从 nib 创建")
    }

    override func cancelOperation(_ sender: Any?) {
        // 组合中：这一下是给输入法的（取消这次组合），既不落字也不取消编辑。
        // 不能调 super —— 那会让 Esc 沿响应链冒到覆盖层，把整次截图一起取消。
        guard landing(SnipTextKeySemantics.escapeKeyCode) else { return }
        onLandingKey?()
    }

    override func scrollWheel(with event: NSEvent) {
        guard let onScroll else { return super.scrollWheel(with: event) }
        onScroll(event)
    }

    override func keyDown(with event: NSEvent) {
        // CGEventTap 兜底路径构造出来的按键不经过取消链路，这里补一道
        if event.keyCode == SnipTextKeySemantics.escapeKeyCode {
            guard landing(event.keyCode) else { return }
            onLandingKey?()
            return
        }
        super.keyDown(with: event)
    }

    // MARK: - 组合态闸门

    /// 这一下按键是否该由本框处理（false = 归输入法，什么都不做）
    ///
    /// 裁决交给 UI 层的纯函数（`SnipTextKeySemantics`）：组合中归输入法、
    /// 非组合态的落字键归本框。三条实际路径共用这一份判据。
    private func landing(_ keyCode: UInt16) -> Bool {
        SnipTextKeySemantics.outcome(keyCode: keyCode, composing: isComposing) == .land
    }

    /// 输入框里的一条编辑命令：组合态下回车 / Esc 都不结束编辑
    ///
    /// 返回 true = 已吞掉（这一下归输入法），false = 交回 NSTextField 的默认处理
    /// （默认处理里才包含「发送 action → 提交」）。
    /// 为什么回车也要拦：`field.action` 挂在 NSTextField 的默认回车链路上，
    /// 而中文输入法「回车选字」在部分输入法 / 部分时序下仍会漏到这条链路上，
    /// 一旦漏过来就是「拼音刚选完第一个字，整段文字就被提交、输入框没了」。
    /// 不逐一列举命令选择子，而是拿「组合态 + 是不是落字键」判：
    /// 这样换一套输入法、换一个键的键码都不会让闸门漏掉。
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard textView.hasMarkedText() else { return false }
        switch commandSelector {
        case #selector(NSResponder.insertNewline(_:)),
             #selector(NSResponder.cancelOperation(_:)):
            return true
        default:
            return false
        }
    }
}
