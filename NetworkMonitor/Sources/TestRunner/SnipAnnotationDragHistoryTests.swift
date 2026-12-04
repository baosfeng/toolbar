import CoreGraphics
import Foundation
import NetworkMonitorCore
import NetworkMonitorUI

// MARK: - 拖动撤销粒度

/// 整段拖拽必须只占**一步**撤销。
///
/// 覆盖层是「按下过阈值 → beginInteractiveEdit 记一次 → 每帧 replaceTransiently → 松手不记」。
/// 若松手时再补一次 replace，栈里会多一份与画面相同的快照，
/// 用户看到的是「按一次 ⌘Z 画面不动、要按两次才回去」。
///
/// 独立成文件而不是并进 SnipAnnotationDragTests：两者回答的问题不同
/// （几何对不对 vs 历史栈对不对），合起来会撞单文件 500 行 / 15 KiB 门禁。
func runSnipAnnotationDragHistoryTests() {
    print("🧪 Testing 标注拖动的撤销粒度...")

    // MARK: 撤销粒度：整段拖拽 = 一步
    //
    // 覆盖层的拖拽是「按下过阈值时 beginInteractiveEdit 记一次 → 每帧 replaceTransiently
    // → 松手什么都不记」。若松手时再补一次 replace，栈里会多出一份与画面相同的快照，
    // 表现为「按一次 ⌘Z 画面不动、要按两次才回去」。
    var stack = SnipAnnotationStack()
    let target = SnipAnnotation(kind: .rectangle,
                                start: CGPoint(x: 10, y: 10),
                                end: CGPoint(x: 60, y: 40))
    stack.add(target)
    let addedHistory = stack.canUndo
    assertEqual(addedHistory, true, "新增一条后有可撤销步")
    stack.beginInteractiveEdit()
    // 模拟拖 10 帧
    for step in 1...10 {
        let moved = SnipAnnotationMover.moved(target, by: CGSize(width: CGFloat(step), height: 0))
        stack.replaceTransiently(at: 0, with: moved)
    }
    assertCloseToDrag(stack.annotations[0].boundingRect.minX, 20, 0.01, "拖完停在 +10")
    stack.undo()
    assertCloseToDrag(stack.annotations[0].boundingRect.minX, 10, 0.01,
                      "按一次撤销就回到拖动前（整段拖拽只占一步）")
    stack.redo()
    assertCloseToDrag(stack.annotations[0].boundingRect.minX, 20, 0.01,
                      "重做回到拖动后，中间帧不留痕")
    // 对照：若松手时错误地补一次普通 replace，撤销一次会「画面不动」
    var wrongStack = stack
    wrongStack.replace(at: 0, with: wrongStack.annotations[0])
    wrongStack.undo()
    assertCloseToDrag(wrongStack.annotations[0].boundingRect.minX, 20, 0.01,
                      "反例：松手补 replace 后撤销一次画面不动（确认这就是要避免的形态）")

    print("✅ 标注拖动撤销粒度测试通过")
}
