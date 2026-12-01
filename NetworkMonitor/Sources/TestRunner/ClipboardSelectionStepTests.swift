import Foundation
import NetworkMonitorUI

// MARK: - 方向键移动口径（两端停住 / 不环绕）

/// 焦点步进的口径守卫
///
/// 背景：改造前末条再按 → 回第 0 条、首条再按 ← 跳末条。用户的体感是「按键丢了 / 面板跳回开头」，
/// 而不是「循环到另一端」。现在到端点返回 nil，由控制器给一句提示。
func runClipboardSelectionStepTests() {
    print("🧪 Testing clipboard selection step...")

    assertEqual(ClipboardSelectionStep.next(from: 0, delta: 1, count: 5), 1, "中间位置正常前进")
    assertEqual(ClipboardSelectionStep.next(from: 4, delta: 1, count: 5), nil,
                "最后一条再往右停住，不回绕到第一条")
    assertEqual(ClipboardSelectionStep.next(from: 0, delta: -1, count: 5), nil,
                "第一条再往左停住，不跳到最后一条")
    assertEqual(ClipboardSelectionStep.next(from: 2, delta: -1, count: 5), 1, "反向移动正常")

    // 无焦点时的首按：往后落第一条、往前落最后一条
    assertEqual(ClipboardSelectionStep.next(from: -1, delta: 1, count: 5), 0, "无焦点时按 → 落第一条")
    assertEqual(ClipboardSelectionStep.next(from: -1, delta: -1, count: 5), 4, "无焦点时按 ← 落最后一条")

    // 边界输入
    assertEqual(ClipboardSelectionStep.next(from: 0, delta: 1, count: 0), nil, "没有条目时不动")
    assertEqual(ClipboardSelectionStep.next(from: 0, delta: 0, count: 5), nil, "步长为 0 不动")
    assertEqual(ClipboardSelectionStep.next(from: 3, delta: 1, count: 4), nil, "唯一条目之后停住")

    print("✅ Clipboard 方向键步进 works")
}
