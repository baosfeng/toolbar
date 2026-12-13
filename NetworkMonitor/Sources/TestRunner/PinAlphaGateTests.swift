import Foundation
import NetworkMonitorUI

// MARK: - 贴图透明度准入闸（移动后冷却）

/// `PinAlphaGate` 的完整契约
///
/// 守的是用户反馈的第二版描述：「移动之后，图片越来越淡」——拖动链路一个 alpha 都不写，
/// 真正会把它调小的是 ⌃+滚轮 / ⌃+捏合；闸门必须按「窗口刚动过」判，而不是按「我们收到过 mouseDown」判，
/// 否则系统级拖动（三指拖移 / 拖到别的 App 上松手）下闸门整段失效。
func runPinAlphaGateTests() {
    print("🧪 Testing pin alpha gate...")

    let now: TimeInterval = 1000

    // 1) 拖动会话中：无论多久前动过，一律拒绝（与 PinScrollAdjustment 的拖动闸同口径）
    assertEqual(PinAlphaGate.allowsAlphaChange(now: now, lastMoveAt: nil, isDragging: true), false,
                "拖动会话中拒绝改透明度（哪怕本窗还没记录过移动）")
    assertEqual(PinAlphaGate.allowsAlphaChange(now: now, lastMoveAt: now - 10, isDragging: true), false,
                "拖动会话中拒绝改透明度（早已过冷却也一样）")

    // 2) 没移动过：放行（建窗后直接 ⌃+滚轮要能马上用）
    assertEqual(PinAlphaGate.allowsAlphaChange(now: now, lastMoveAt: nil, isDragging: false), true,
                "没有任何移动记录时放行")

    // 3) 刚移动过：冷却期内拒绝——这就是「拖完顺手一滚就变淡」的现场
    assertEqual(PinAlphaGate.allowsAlphaChange(now: now, lastMoveAt: now - 0.05, isDragging: false), false,
                "移动后 0.05s：拒绝")
    assertEqual(PinAlphaGate.allowsAlphaChange(now: now, lastMoveAt: now - 0.39, isDragging: false), false,
                "移动后 0.39s：仍拒绝")

    // 4) 冷却边界：恰好等于冷却时长即放行（>= 而非 >）
    assertEqual(PinAlphaGate.allowsAlphaChange(now: now, lastMoveAt: now - PinAlphaGate.moveCooldown,
                                               isDragging: false), true,
                "恰好 0.4s：放行（边界取 >= + 1e-9 容差，避免大数相减的浮点误差吞掉边界那次）")
    assertEqual(PinAlphaGate.allowsAlphaChange(now: now, lastMoveAt: now - 0.41, isDragging: false), true,
                "超过冷却：放行")

    // 5) 时钟异常（lastMoveAt 在未来）不能把闸门永久锁死：按「已过冷却」处理
    assertEqual(PinAlphaGate.allowsAlphaChange(now: now, lastMoveAt: now + 5, isDragging: false), false,
                "未来时间戳仍视为刚移动（拒绝），不会放行也不会崩")

    assertEqual(PinAlphaGate.moveCooldown, 0.4, "冷却时长 0.4s（只拦透明度，不拦缩放）")
}
