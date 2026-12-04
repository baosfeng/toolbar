import CoreGraphics
import Foundation

// MARK: - 触控板捏合 → 步数

/// 触控板「双指捏合」的归一化 —— 与滚轮共用同一套「走几步」语义
///
/// 为什么不能复用 `SnipScrollStepper`：它按「点」累加位移、每 8pt 才算一步，
/// 而捏合给的是**无量纲的放大倍数**（`NSEvent.magnification`，一次完整手势约 0.2…1.5）。
/// 两者量纲不同，混用会让「捏一下」要么纹丝不动、要么直接到顶。
///
/// 口径：
/// - 累积放大倍数，每满 `stepRatio`（7%，与缩放器同一档）走 1 步，零头留到下一次；
/// - 正负严格对称（放大 0.14 与缩小 0.14 都是 2 步），来回捏不漂移；
/// - 单次事件最多 8 步，防止「猛地一捏」瞬间撞到上下限；
/// - 手势结束 / 取消时清余量 —— 下一次捏合从 0 起算，不把上次的零头带进来。
///
/// 为什么不读惯性：捏合没有惯性阶段。收到惯性标记说明是别的设备混进来的事件，
/// 消费它会把「捏完松手」变成「继续放大」，与滚轮侧「惯性尾不消费」同一条口径。
///
/// 纯值类型：不碰 AppKit，阶段由调用方映射成两个 Bool 传进来，TestRunner 可直接断言。
public struct SnipTrackpadMagnifier: Equatable, Sendable {

    /// 消费一步所需的累计放大倍数 —— 与 `SnipAnnotationScaler.stepRatio` 同档
    public static let stepRatio: CGFloat = 0.07

    /// 单次事件最多推进几步
    public static let maximumSteps = 8

    /// 已累计但未消费的放大倍数（跨事件保留）
    private var accumulated: CGFloat = 0

    public init() {}

    /// 喂一个捏合事件，返回应当推进的步数
    ///
    /// - Parameters:
    ///   - magnification: `NSEvent.magnification`（正 = 放大，负 = 缩小）
    ///   - isGestureEnded: 手势已结束 / 取消（`phase` 为 ended 或 cancelled）
    ///   - hasMomentum: 事件带惯性阶段（捏合不该有，有就是别的设备混进来的）
    /// - Returns: 正 = 放大，负 = 缩小，0 = 这次事件不消费
    public mutating func feed(magnification: CGFloat,
                              isGestureEnded: Bool,
                              hasMomentum: Bool = false) -> Int {
        guard !hasMomentum else {
            accumulated = 0
            return 0
        }
        // 结束 / 取消事件本身没有有效倍数，清掉余量就走
        if isGestureEnded {
            accumulated = 0
            return 0
        }
        guard magnification.isFinite, magnification != 0 else { return 0 }
        accumulated += magnification
        guard abs(accumulated) >= Self.stepRatio else { return 0 }
        let steps = (accumulated / Self.stepRatio).rounded(.towardZero)
        accumulated -= steps * Self.stepRatio
        let limit = CGFloat(Self.maximumSteps)
        let capped = min(max(steps, -limit), limit)
        if capped != steps {
            accumulated = 0
        }
        return Int(capped)
    }

    /// 清空余量（换对象 / 换工具时调，避免上一根旋钮的零头影响下一个）
    public mutating func reset() {
        accumulated = 0
    }
}
