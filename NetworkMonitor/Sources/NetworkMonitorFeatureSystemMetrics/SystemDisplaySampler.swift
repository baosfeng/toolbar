import CoreGraphics
import NetworkMonitorCore

// MARK: - 屏幕状态采样

/// 主屏状态采样 —— CGDisplayIsActive / isAsleep / isOnline + 当前显示模式
///
/// 实测成本约 0.14 ms（三个布尔 0.042 ms + 显示模式 0.10 ms），随 5 秒慢节拍采集。
///
/// **只读主屏**（CGMainDisplayID）：状态带那一行表达的是「这台机器现在亮不亮」，
/// 多屏逐个枚举会把口径变成「哪一块屏」，与一行读数不符；分辨率/刷新率同理取主屏。
/// 无显示器的无头环境（CGMainDisplayID 返回 0）返回 nil，由面板显示「—」。
enum SystemDisplaySampler {

    /// 采样一次主屏状态
    ///
    /// - Returns: nil 表示拿不到有效显示 ID（无头 / 远程会话）；否则三个布尔一定有效，
    ///   分辨率与刷新率可以单独缺失（显示模式查询失败不影响亮灭判定）。
    static func snapshot() -> SystemDisplaySnapshot? {
        let displayID = CGMainDisplayID()
        guard displayID != 0 else { return nil }

        // CGDisplayCopyDisplayMode 失败时返回 nil：只丢分辨率，不丢亮灭三态
        let mode = CGDisplayCopyDisplayMode(displayID)
        let refreshRate: Double? = {
            guard let rate = mode?.refreshRate, rate.isFinite, rate > 0 else { return nil }
            return rate
        }()

        return SystemDisplaySnapshot(
            // CGDisplay* 返回 boolean_t（Int32），不能直接当 Bool 用
            isActive: CGDisplayIsActive(displayID) != 0,
            isAsleep: CGDisplayIsAsleep(displayID) != 0,
            isOnline: CGDisplayIsOnline(displayID) != 0,
            pixelWidth: mode.map(\.pixelWidth),
            pixelHeight: mode.map(\.pixelHeight),
            pointWidth: mode.map(\.width),
            pointHeight: mode.map(\.height),
            refreshRateHz: refreshRate
        )
    }
}
