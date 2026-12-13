import Foundation
import NetworkMonitorCore

// MARK: - 菜单栏状态型指标图标

/// 状态型指标的**实时**符号 —— 电量 / Wi-Fi
///
/// 为什么不能只用 `MenuBarMetric.symbolName`：那是「分类符号」，固定不变。
/// 电量恒画 `battery.75` 时，100% 也显示半满电池，用户看到的图标与实际电量对不上；
/// Wi-Fi 同理，弱信号与满格画同一枚。这里按实时读数换符号。
///
/// 设置页行首没有实时数据，仍用分类符号 `MenuBarMetric.symbolName`；
/// 两者同名同族，只是「菜单栏跟随状态、设置页作为分类标识」。
public enum MenuBarIconSymbolResolver {

    /// 菜单栏自绘路径应画的符号
    public static func symbol(for metric: MenuBarMetric, snapshot: SystemMetricsSnapshot?) -> String {
        switch metric {
        case .battery: return batterySymbol(snapshot?.battery)
        case .wifi: return wifiSymbol(snapshot?.wifi)
        default: return metric.symbolName
        }
    }

    /// 电量 → SF Symbol：五档 + 充电专用符号
    ///
    /// 分档取电池图标本身的语义：0 / 25 / 50 / 75 / 100。充电时一律 `battery.100.bolt`
    /// （系统菜单栏同语义：插电就画带闪电的电池，不按电量分档）。
    /// 电量不可得（台式机 / 读取失败）回落 `battery.100`：中性分类符号，不谎报低电量。
    public static func batterySymbol(_ battery: BatterySnapshot?) -> String {
        guard let battery, let level = battery.percentage else { return "battery.100" }
        if battery.isCharging == true { return "battery.100.bolt" }
        switch level {
        case ..<0.125: return "battery.0"
        case ..<0.375: return "battery.25"
        case ..<0.625: return "battery.50"
        case ..<0.875: return "battery.75"
        default: return "battery.100"
        }
    }

    /// Wi-Fi → SF Symbol：未连接 / 弱信号要看得出来
    ///
    /// SF Symbols 没有「几格信号」的离散符号，只有 wifi / wifi.exclamationmark / wifi.slash：
    /// - 无链路（未连接 / 关闭 / 无接口）= `wifi.slash`；
    /// - RSSI ≤ -80 dBm = 弱信号 `wifi.exclamationmark`；
    /// - 其余 = `wifi`。
    public static func wifiSymbol(_ wifi: WiFiLinkSnapshot?) -> String {
        guard let wifi else { return "wifi.slash" }
        return wifi.rssiDBm <= -80 ? "wifi.exclamationmark" : "wifi"
    }
}