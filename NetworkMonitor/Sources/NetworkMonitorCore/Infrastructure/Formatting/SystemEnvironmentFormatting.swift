import Foundation

// MARK: - 系统环境信息格式化（屏幕 / VPN / 开机时长 / 磁盘健康）

/// 第二批扩展指标的展示口径 —— 全部为纯函数，供面板与 TestRunner 共用
///
/// 这些字段都来自「静态或低频环境信息」，不参与曲线，只做单行文案。
/// 统一在这里拼装的原因：面板与 toolTip 两处都要用同一句口径，
/// 各写一遍必然分叉（例如「—」与「不可得」混用）。
public enum SystemEnvironmentFormatting {

    /// 不可得占位符（与面板其余指标同一记号）
    public static let placeholder = "—"

    // MARK: 开机时长

    /// 开机时长：3天4小时 / 4小时12分 / 12分 / 45秒
    ///
    /// 只保留两级单位：秒级细节对「已运行多久」没有信息量，多一段反而挤占宽度。
    /// 负数 / NaN / 无穷一律按不可得处理（系统时钟被改过时 systemUptime 仍是单调的，
    /// 但防御性判据不能省）。
    public static func uptimeText(_ seconds: Double?) -> String {
        guard let seconds, seconds.isFinite, seconds >= 0 else { return placeholder }
        let total = Int(seconds)
        let days = total / 86400
        let hours = (total % 86400) / 3600
        let minutes = (total % 3600) / 60
        if days > 0 { return "\(days)天\(hours)小时" }
        if hours > 0 { return "\(hours)小时\(minutes)分" }
        if minutes > 0 { return "\(minutes)分" }
        return "\(total)秒"
    }

    // MARK: 屏幕

    /// 屏幕状态：亮 / 灭 / 休眠 / 离线 / —
    ///
    /// 判定顺序是先「在线」再「休眠」：离线时 asleep / active 的读数没有意义，
    /// 先判休眠会把「外接屏被拔掉」说成「休眠」。
    public static func displayStateText(_ snapshot: SystemDisplaySnapshot?) -> String {
        guard let snapshot else { return placeholder }
        if !snapshot.isOnline { return "离线" }
        if snapshot.isAsleep { return "休眠" }
        return snapshot.isActive ? "亮" : "灭"
    }

    /// 分辨率与刷新率：3024×1964 · 120Hz；两项都不可得时为 nil（调用方不拼这段）
    public static func displayDetailText(_ snapshot: SystemDisplaySnapshot?) -> String? {
        guard let snapshot else { return nil }
        var parts: [String] = []
        if let width = snapshot.pixelWidth, let height = snapshot.pixelHeight,
           width > 0, height > 0 {
            parts.append("\(width)×\(height)")
        }
        if let rate = snapshot.refreshRateHz, rate.isFinite, rate > 0 {
            // 120.0 → 120Hz；59.94 保留两位（ProMotion / 外接屏会出现小数）
            let rounded = rate.rounded()
            if abs(rate - rounded) < 0.01 {
                parts.append("\(Int(rounded))Hz")
            } else {
                parts.append(String(format: "%.2fHz", rate))
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    // MARK: VPN

    /// VPN 状态：已连接 / 未连接 / —
    ///
    /// nil 与「未连接」是两种事实：前者是采样失败（显示「—」），
    /// 后者是确实没有承载流量的 utun 接口。
    public static func vpnStateText(_ snapshot: VPNLinkSnapshot?) -> String {
        guard let snapshot else { return placeholder }
        return snapshot.isConnected ? "已连接" : "未连接"
    }

    // MARK: 磁盘健康（静态）

    /// 磁盘型号 + SMART 能力 + NAND 状态：APPLE SSD AP1024R · SMART 就绪 · NAND Ready
    ///
    /// 三项全部不可得时返回 nil：这一行不出现，而不是留一行「—」（磁盘详情页的
    /// 其余读数仍然完整，多一行空占位没有信息量）。
    /// **只能表达静态事实**：本机拿不到健康度百分比（无 DesignCapacity），
    /// 也不做「SMART 就绪」到「磁盘健康」的推断。
    public static func diskHealthText(model: String?,
                                      smartCapable: Bool?,
                                      nandStatus: String?) -> String? {
        var parts: [String] = []
        if let model, !model.isEmpty { parts.append(model) }
        if let smartCapable {
            parts.append(smartCapable ? "SMART 就绪" : "SMART 不可用")
        }
        if let nandStatus, !nandStatus.isEmpty { parts.append("NAND \(nandStatus)") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
