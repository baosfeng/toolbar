import AppKit
import Foundation
import NetworkMonitorCore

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
}
