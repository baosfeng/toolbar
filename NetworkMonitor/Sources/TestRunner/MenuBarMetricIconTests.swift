import AppKit
import Foundation
import NetworkMonitorCore
import NetworkMonitorUI

// MARK: - 菜单栏指标图标（回归：每项必有、两两不同、系统可解析）

/// 这 17 枚符号出现在三处：设置页「菜单栏指标」行首、逐项自定义弹窗行首、
/// 勾选「图标」后菜单栏的前缀。缺一个只是「这行少了图标」，撞车则是
/// 「两个指标长得一样」——都不报错、只靠肉眼发现，所以在测试里钉死。
func runMenuBarMetricIconTests() {
    print("🧪 Testing 菜单栏指标图标...")

    var seen: [String: MenuBarMetric] = [:]
    for metric in MenuBarMetric.allCases {
        let symbol = metric.symbolName
        assertEqual(!symbol.isEmpty, true, "\(metric.rawValue) 有图标符号")
        if let other = seen[symbol] {
            assertEqual("\(metric.rawValue) 与 \(other.rawValue) 撞了同一个符号：\(symbol)", "",
                        "\(metric.rawValue) 的符号未被其它指标占用")
        }
        seen[symbol] = metric
        assertEqual(NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil,
                    true, "\(metric.rawValue) 的符号可解析：\(symbol)")
    }
    assertEqual(seen.count, MenuBarMetric.allCases.count, "符号数与指标数一致（无重复、无缺省）")
    // 加一项指标时这里会红：顺手同步 AGENTS.md 的「17 项」与扩展点清单第 5 节
    assertEqual(MenuBarMetric.allCases.count, 17, "菜单栏指标仍是 17 项")

    // MARK: 偏好编码（设置页行首图标与菜单栏前缀同源的前提）
    //
    // 缺键必须等于「全部」：否则设置页每行都有图标、菜单栏却回到文字，看起来像没生效。
    // 空串必须等于「全部取消」：全关若也删键，读回就会回落成全部。
    let all = MenuBarMetric.allCases
    assertEqual(MenuBarIconPolicy.decode(nil, all: all) == Set(all), true, "缺键 = 全部用图标")
    assertEqual(MenuBarIconPolicy.decode("", all: all).isEmpty, true, "空串 = 全部取消，不回落成全部")
    assertEqual(MenuBarIconPolicy.decode("cpu,gpu", all: all) == [.cpu, .gpu], true, "逗号串按稳定 id 解析")
    assertEqual(MenuBarIconPolicy.decode("cpu,不存在", all: all) == [.cpu], true, "未知 id 丢弃")
    assertEqual(MenuBarIconPolicy.encode(Set(all), all: all) == nil, true, "全部 → nil（删键回默认）")
    assertEqual(MenuBarIconPolicy.encode([], all: all), "", "全关 → 空串（保留键）")
    assertEqual(MenuBarIconPolicy.encode([.cpu], all: all), "cpu", "部分项 → 逗号串")
    for sample in [Set(all), Set<MenuBarMetric>(), [.cpu, .tokenToday]] {
        assertEqual(MenuBarIconPolicy.decode(MenuBarIconPolicy.encode(sample, all: all), all: all) == sample,
                    true, "编码再解码回到原值（\(sample.count) 项）")
    }

    // MARK: 状态型图标（电量 / Wi-Fi）按实时读数换符号
    //
    // 用户报的「电量与实际对不上」：分类符号曾恒为 battery.75，电量 100% 也画半满电池。
    // 现在菜单栏走 `MenuBarIconSymbolResolver`，分类符号只留给设置页行首。
    assertEqual(MenuBarMetric.battery.symbolName, "battery.100", "电量分类符号用满格，不再暗示 75%")
    assertEqual(MenuBarIconSymbolResolver.batterySymbol(nil), "battery.100", "电量不可得回落中性满格")
    assertEqual(MenuBarIconSymbolResolver.batterySymbol(BatterySnapshot(percentage: 1.0)), "battery.100", "100% → 满格")
    assertEqual(MenuBarIconSymbolResolver.batterySymbol(BatterySnapshot(percentage: 0.80)), "battery.75", "80% → 75 档")
    assertEqual(MenuBarIconSymbolResolver.batterySymbol(BatterySnapshot(percentage: 0.50)), "battery.50", "50% → 50 档")
    assertEqual(MenuBarIconSymbolResolver.batterySymbol(BatterySnapshot(percentage: 0.20)), "battery.25", "20% → 25 档")
    assertEqual(MenuBarIconSymbolResolver.batterySymbol(BatterySnapshot(percentage: 0.05)), "battery.0", "5% → 空电池")
    assertEqual(MenuBarIconSymbolResolver.batterySymbol(BatterySnapshot(percentage: 1.0, isCharging: true)),
                "battery.100.bolt", "充电 → 闪电电池")
    assertEqual(MenuBarIconSymbolResolver.wifiSymbol(nil), "wifi.slash", "无链路 → 斜杠 Wi-Fi")
    assertEqual(MenuBarIconSymbolResolver.wifiSymbol(WiFiLinkSnapshot(rssiDBm: -85)),
                "wifi.exclamationmark", "弱信号 → 感叹号")
    assertEqual(MenuBarIconSymbolResolver.wifiSymbol(WiFiLinkSnapshot(rssiDBm: -55)), "wifi", "正常信号 → wifi")
    for symbol in ["battery.0", "battery.25", "battery.50", "battery.75", "battery.100",
                   "battery.100.bolt", "wifi.slash", "wifi.exclamationmark"] {
        assertEqual(NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil,
                    true, "符号可解析：\(symbol)")
    }
}
