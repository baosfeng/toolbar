import AppKit
import NetworkMonitorCore
import NetworkMonitorUI

// MARK: - 菜单栏显示偏好

// 菜单栏指标枚举与其默认上屏顺序已下沉到 Core（`MenuBarMetric`）：
// 默认顺序要被 TestRunner 直接断言，可执行 target 无法被测试 target 引入。

/// 菜单栏密度 —— rawValue 只用于持久化，下拉里一律显示 title
enum MenuBarDensity: String, CaseIterable {
    case compact, comfortable, relaxed

    var title: String {
        switch self {
        case .compact: return "紧凑"
        case .comfortable: return "舒适"
        case .relaxed: return "宽松"
        }
    }
}

/// 菜单栏布局 —— rawValue 只用于持久化，下拉里一律显示 title
enum MenuBarLayout: String, CaseIterable {
    case singleLine, twoLine, card

    var title: String {
        switch self {
        case .singleLine: return "单行"
        case .twoLine: return "两行"
        case .card: return "卡片"
        }
    }
}
enum MenuBarUnitStyle: String, CaseIterable {
    case short, full, custom

    /// 下拉标题：custom 档没有自定义单位表（按 short 回落），标题里直接写明，
    /// 避免用户选了「自定义」却看不出任何变化
    var title: String {
        switch self {
        case .short: return "紧凑"
        case .full: return "全称"
        case .custom: return "自定义（暂等同紧凑）"
        }
    }
}

/// 菜单栏显示偏好（KeyValueStorage）
///
/// 两组键分工：`menuBar.metrics` 决定「显示哪些指标」，`settings.order.menuBar.metrics`
/// 决定「按什么顺序上屏」。顺序缺键时回落到 `MenuBarMetric.defaultOrder`（= 接入排序前的渲染顺序），
/// 读路径不回写，老用户升级后外观不变。
final class MenuBarDisplayPreferences {
    private let storage: any KeyValueStorage
    init(storage: any KeyValueStorage = AppContext.shared.storage) { self.storage = storage }

    private enum Key {
        static let metrics = "menuBar.metrics"
        static let density = "menuBar.density"
        static let layout = "menuBar.layout"
        static let unit = "menuBar.unitStyle"
        static let labelStyle = "menuBar.labelStyle"
        static let customLabels = "menuBar.customLabels"
        static let iconMetrics = "menuBar.metricIcons"
        static let interval = "menuBar.refreshInterval"
        static let template = "menuBar.template"
        static let alertsEnabled = "menuBar.alertsEnabled"
        static let cpuAlert = "menuBar.cpuAlert"
        static let memoryAlert = "menuBar.memoryAlert"
    }

    var enabledMetrics: Set<MenuBarMetric> {
        get {
            guard let raw = storage.string(forKey: Key.metrics), !raw.isEmpty else {
                return Set(MenuBarMetric.allCases.filter { $0.defaultEnabled })
            }
            let values = raw.split(separator: ",").map(String.init)
            let set = Set(values.compactMap { MenuBarMetric(rawValue: $0) })
            return set.isEmpty ? Set(MenuBarMetric.allCases.filter { $0.defaultEnabled }) : set
        }
        set {
            storage.set(newValue.map(\.rawValue).joined(separator: ","), forKey: Key.metrics)
        }
    }

    func setMetric(_ metric: MenuBarMetric, enabled: Bool) {
        var set = enabledMetrics
        if enabled { set.insert(metric) } else { set.remove(metric) }
        if set.isEmpty { set.insert(.downSpeed) }
        enabledMetrics = set
    }

    // MARK: - 指标顺序

    /// 菜单栏上屏顺序；缺键 / 空串回落 `MenuBarMetric.defaultOrder`
    var metricOrder: [MenuBarMetric] {
        get {
            SettingsOrderStore.order(forKey: SettingsOrderKey.menuBarMetrics,
                                      known: MenuBarMetric.stableIDs,
                                      defaultOrder: MenuBarMetric.defaultOrderIDs,
                                      storage: storage)
                .compactMap(MenuBarMetric.init(rawValue:))
        }
        set {
            // 统一过一遍整理：调用方传进来的顺序可能缺项或含未知 id
            let ids = SettingsOrderCoding.normalize(newValue.map(\.rawValue),
                                                    known: MenuBarMetric.stableIDs,
                                                    defaultOrder: MenuBarMetric.defaultOrderIDs)
            SettingsOrderStore.save(ids, forKey: SettingsOrderKey.menuBarMetrics, storage: storage)
        }
    }

    /// 移动一个指标（-1 上移 / +1 下移），越界时不动
    func moveMetric(_ metric: MenuBarMetric, offset: Int) {
        let current = metricOrder.map(\.rawValue)
        let moved = SettingsOrderStore.moved(current, id: metric.rawValue, offset: offset)
        guard moved != current else { return }
        SettingsOrderStore.save(moved, forKey: SettingsOrderKey.menuBarMetrics, storage: storage)
    }

    /// 恢复默认顺序：删键后回落 `MenuBarMetric.defaultOrder`
    func resetMetricOrder() {
        SettingsOrderStore.reset(forKey: SettingsOrderKey.menuBarMetrics, storage: storage)
    }

    /// 是否已被用户改过顺序（设置页「恢复默认」按钮的可用态判据）
    var hasCustomMetricOrder: Bool {
        guard let raw = storage.string(forKey: SettingsOrderKey.menuBarMetrics) else { return false }
        return !raw.isEmpty
    }

    var density: MenuBarDensity {
        get { MenuBarDensity(rawValue: storage.string(forKey: Key.density) ?? "") ?? .compact }
        set { storage.set(newValue.rawValue, forKey: Key.density) }
    }
    var layout: MenuBarLayout {
        get { MenuBarLayout(rawValue: storage.string(forKey: Key.layout) ?? "") ?? .singleLine }
        set { storage.set(newValue.rawValue, forKey: Key.layout) }
    }
    var unitStyle: MenuBarUnitStyle {
        get { MenuBarUnitStyle(rawValue: storage.string(forKey: Key.unit) ?? "") ?? .short }
        set { storage.set(newValue.rawValue, forKey: Key.unit) }
    }

    // MARK: - 标签（前缀）

    /// 前缀档；**缺键 = full**，等于接入本偏好之前的硬编码前缀，老用户外观零变化
    var labelStyle: MenuBarLabelStyle {
        get { MenuBarLabelStyle(rawValue: storage.string(forKey: Key.labelStyle) ?? "") ?? .full }
        set { storage.set(newValue.rawValue, forKey: Key.labelStyle) }
    }

    /// 逐项自定义前缀（metric rawValue → 用户填的文本；磁盘 I/O 的写片段用
    /// `MenuBarLabelResolver.diskWriteKey`）。
    ///
    /// 存成一个 `key=value` 逗号串而不是 JSON：偏好键只有十来项、值都是单行短文本，
    /// 逗号串在 `defaults read` 里可读可改，也避免 JSON 编解码失败时整块丢光。
    /// 空值等于「没填」——写的时候就把空值剔掉，读的时候再剔除一次（手改过的偏好兜底）。
    var customLabels: [String: String] {
        get {
            guard let raw = storage.string(forKey: Key.customLabels), !raw.isEmpty else { return [:] }
            var result: [String: String] = [:]
            for pair in raw.split(separator: ",") {
                let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                guard parts.count == 2 else { continue }
                let key = parts[0].trimmingCharacters(in: .whitespaces)
                let value = parts[1].trimmingCharacters(in: .whitespaces)
                guard !key.isEmpty, !value.isEmpty else { continue }
                result[key] = value
            }
            return result
        }
        set {
            let pairs = newValue
                .filter { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                .sorted { $0.key < $1.key }
                .map { $0.key + "=" + $0.value }
            if pairs.isEmpty {
                storage.removeObject(forKey: Key.customLabels)
            } else {
                storage.set(pairs.joined(separator: ","), forKey: Key.customLabels)
            }
        }
    }

    /// 写单项自定义前缀（空串 = 删除该项，回落档位默认）
    func setCustomLabel(_ text: String, for metric: MenuBarMetric) {
        setCustomLabel(text, forKey: metric.rawValue)
    }

    /// 写磁盘 I/O 的「写」片段自定义前缀
    func setDiskWriteLabel(_ text: String) {
        setCustomLabel(text, forKey: MenuBarLabelResolver.diskWriteKey)
    }

    // MARK: - 逐项图标

    /// 用图标代替标签前缀的指标集合（偏好键 menuBar.metricIcons，逗号分隔的稳定 id）
    ///
    /// **缺键 = 全部**：设置页每行行首都画该指标的图标，菜单栏前缀就该是同一枚；
    /// 默认全文字会让「设置页有显示器图标、菜单栏写 GPU 30%」看起来像没生效。
    /// 显式空串 = 全部取消（与缺键区分，编码口径见 MenuBarIconPolicy）。
    /// 未知 id 直接丢弃（删掉一个指标后旧键残留不会炸）。
    var iconMetrics: Set<MenuBarMetric> {
        get {
            MenuBarIconPolicy.decode(storage.string(forKey: Key.iconMetrics), all: MenuBarMetric.allCases)
        }
        set {
            if let encoded = MenuBarIconPolicy.encode(newValue, all: MenuBarMetric.allCases) {
                storage.set(encoded, forKey: Key.iconMetrics)
            } else {
                storage.removeObject(forKey: Key.iconMetrics)
            }
        }
    }

    /// 切换某一项的「用图标」状态
    func setIcon(_ enabled: Bool, for metric: MenuBarMetric) {
        var current = iconMetrics
        if enabled {
            current.insert(metric)
        } else {
            current.remove(metric)
        }
        iconMetrics = current
    }

    /// 是否有任何一项走图标（状态栏渲染据此决定要不要走自绘路径）
    var hasIconMetrics: Bool { !iconMetrics.isEmpty }

    /// 某一项当前的自定义值（空 = 未自定义）
    func customLabel(for metric: MenuBarMetric) -> String {
        customLabels[metric.rawValue] ?? ""
    }

    /// 磁盘 I/O「写」片段的自定义值
    var diskWriteLabel: String { customLabels[MenuBarLabelResolver.diskWriteKey] ?? "" }

    /// 是否有任何一项被自定义过（设置页「恢复默认」按钮的可用态判据）
    var hasCustomLabels: Bool { !customLabels.isEmpty }

    /// 清空全部自定义前缀（恢复默认）
    func resetCustomLabels() {
        storage.removeObject(forKey: Key.customLabels)
    }

    private func setCustomLabel(_ text: String, forKey key: String) {
        var current = customLabels
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            current.removeValue(forKey: key)
        } else {
            current[key] = trimmed
        }
        customLabels = current
    }
    var refreshInterval: TimeInterval {
        get {
            let v = storage.double(forKey: Key.interval)
            return v > 0 ? min(max(v, 1), 10) : 1
        }
        set { storage.set(min(max(newValue, 1), 10), forKey: Key.interval) }
    }
    var template: String {
        get { storage.string(forKey: Key.template) ?? "minimal" }
        set { storage.set(newValue, forKey: Key.template) }
    }

    var alertsEnabled: Bool {
        get { storage.object(forKey: Key.alertsEnabled) == nil ? false : storage.bool(forKey: Key.alertsEnabled) }
        set { storage.set(newValue, forKey: Key.alertsEnabled) }
    }
    var cpuAlertThreshold: Double {
        get {
            let v = storage.double(forKey: Key.cpuAlert)
            return v > 0 ? v : 0.8
        }
        set { storage.set(newValue, forKey: Key.cpuAlert) }
    }
    var memoryAlertThreshold: Double {
        get {
            let v = storage.double(forKey: Key.memoryAlert)
            return v > 0 ? v : 0.85
        }
        set { storage.set(newValue, forKey: Key.memoryAlert) }
    }

    /// 快捷模板：只改「显示哪些」，不改顺序（顺序是用户自己的排布，模板不覆盖）
    func applyTemplate(_ name: String) {
        let set: Set<MenuBarMetric>
        switch name {
        case "performance": set = [.downSpeed, .upSpeed, .cpu, .memory, .memoryPressure]
        case "token": set = [.downSpeed, .upSpeed, .tokenToday, .tokenCacheHit]
        case "network": set = [.upSpeed, .downSpeed, .todayTraffic, .weekTraffic]
        case "full": set = Set(MenuBarMetric.allCases)
        default: set = Set(MenuBarMetric.allCases.filter { $0.defaultEnabled })
        }
        enabledMetrics = set
        template = name
    }
}
