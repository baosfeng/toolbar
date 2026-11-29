import Foundation

// MARK: - 屏幕状态快照

/// 主屏状态 —— 亮 / 灭 / 休眠 / 离线 + 分辨率与刷新率
///
/// 用 CGDisplayIsActive / CGDisplayIsAsleep / CGDisplayIsOnline 三个布尔直接表达，
/// 不做「亮屏 = 一定在用机」的推断：锁屏时屏幕仍亮着，用户是否在用机由 App 层另行判断。
/// 三个布尔全部来自系统，**不猜测**：读不到时采样器返回 nil，由调用方显示「—」。
public struct SystemDisplaySnapshot: Sendable, Equatable {

    /// 显示器是否处于活跃状态（CGDisplayIsActive）
    public let isActive: Bool
    /// 显示器是否休眠（CGDisplayIsAsleep）
    public let isAsleep: Bool
    /// 显示器是否在线（CGDisplayIsOnline）
    public let isOnline: Bool
    /// 物理像素宽（CGDisplayMode.pixelWidth）；不可得为 nil
    public let pixelWidth: Int?
    /// 物理像素高（CGDisplayMode.pixelHeight）；不可得为 nil
    public let pixelHeight: Int?
    /// 逻辑点数宽（CGDisplayMode.width）；不可得为 nil
    public let pointWidth: Int?
    /// 逻辑点数高（CGDisplayMode.height）；不可得为 nil
    public let pointHeight: Int?
    /// 刷新率（Hz）；不可得或非正值为 nil
    public let refreshRateHz: Double?

    public init(isActive: Bool,
                isAsleep: Bool,
                isOnline: Bool,
                pixelWidth: Int? = nil,
                pixelHeight: Int? = nil,
                pointWidth: Int? = nil,
                pointHeight: Int? = nil,
                refreshRateHz: Double? = nil) {
        self.isActive = isActive
        self.isAsleep = isAsleep
        self.isOnline = isOnline
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.pointWidth = pointWidth
        self.pointHeight = pointHeight
        self.refreshRateHz = refreshRateHz
    }

    /// 屏幕当前是否亮着 —— 在线、未休眠且活跃三态同时成立
    ///
    /// 任一条不成立都算「没亮」：只在线但休眠 = 黑屏，活跃但离线是自相矛盾的降级态。
    public var isLit: Bool {
        isOnline && !isAsleep && isActive
    }
}
