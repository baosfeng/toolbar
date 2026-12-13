import Foundation
import NetworkMonitorUI

// MARK: - 菜单栏自绘图像签名（缓存判据）
//
// 守两条边界：
// 1. 同一组输入必须同签名 —— 否则状态栏每秒重建图像（17 个 SF Symbol attachment 堆在 malloc 池里）；
// 2. 任一影响像素的输入变化必须换签名 —— 否则数字变了图不刷新。

func runMenuBarIconStatusKeyTests() {
    testIconStatusKeyStable()
    testIconStatusKeyChanges()
    testIconStatusKeyOrderInsensitiveCollections()
}

private func iconKey(segments: [MenuBarIconStatusKey.Segment],
                     icons: [String] = ["cpu", "memory"],
                     prefix: String = "",
                     separator: String = " ",
                     style: String = "full",
                     labels: [String: String] = [:],
                     symbols: [String: String] = [:]) -> String {
    MenuBarIconStatusKey.make(segments: segments,
                              iconMetricIDs: icons,
                              prefix: prefix,
                              separator: separator,
                              labelStyle: style,
                              customLabels: labels,
                              symbols: symbols)
}

private func testIconStatusKeyStable() {
    let segments = [MenuBarIconStatusKey.Segment(metricID: "cpu", text: "36%")]
    assertEqual(iconKey(segments: segments), iconKey(segments: segments),
                "同一组输入必须得到同一签名（否则缓存永远失效）")
    assertEqual(iconKey(segments: []), iconKey(segments: []), "空段也要稳定")
}

private func testIconStatusKeyChanges() {
    let base = iconKey(segments: [MenuBarIconStatusKey.Segment(metricID: "cpu", text: "36%")])
    let valueChanged = iconKey(segments: [MenuBarIconStatusKey.Segment(metricID: "cpu", text: "37%")])
    assertEqual(base == valueChanged, false, "数值变化必须换签名")

    let prefixChanged = iconKey(segments: [MenuBarIconStatusKey.Segment(metricID: "cpu", text: "36%")],
                                prefix: "⏸")
    assertEqual(base == prefixChanged, false, "暂停 / 告警前缀变化必须换签名")

    let separatorChanged = iconKey(segments: [MenuBarIconStatusKey.Segment(metricID: "cpu", text: "36%")],
                                   separator: " · ")
    assertEqual(base == separatorChanged, false, "分隔符变化必须换签名")

    let styleChanged = iconKey(segments: [MenuBarIconStatusKey.Segment(metricID: "cpu", text: "36%")],
                               style: "short")
    assertEqual(base == styleChanged, false, "标签风格变化必须换签名")

    let labelChanged = iconKey(segments: [MenuBarIconStatusKey.Segment(metricID: "cpu", text: "36%")],
                               labels: ["cpu": "处理器"])
    assertEqual(base == labelChanged, false, "自定义标签变化必须换签名")

    // 状态型图标：文本不变、符号变（如 100% 充满 → 插电）也必须重建，否则菜单栏停在旧图
    let symbolChanged = iconKey(segments: [MenuBarIconStatusKey.Segment(metricID: "battery", text: "BAT 100%")],
                                symbols: ["battery": "battery.75"])
    let symbolCharging = iconKey(segments: [MenuBarIconStatusKey.Segment(metricID: "battery", text: "BAT 100%")],
                                 symbols: ["battery": "battery.100.bolt"])
    assertEqual(symbolChanged == symbolCharging, false, "状态符号变化必须换签名")

    // 段顺序决定像素顺序：顺序变了必须重建
    let two = [MenuBarIconStatusKey.Segment(metricID: "cpu", text: "36%"),
               MenuBarIconStatusKey.Segment(metricID: "memory", text: "61%")]
    let reversed = Array(two.reversed())
    assertEqual(iconKey(segments: two) == iconKey(segments: reversed), false,
                "段顺序变化必须换签名")
}

private func testIconStatusKeyOrderInsensitiveCollections() {
    // Set 遍历顺序不稳定：图标集合换个顺序必须同签名，否则缓存每帧失效
    let segments = [MenuBarIconStatusKey.Segment(metricID: "cpu", text: "36%")]
    assertEqual(iconKey(segments: segments, icons: ["cpu", "memory"]),
                iconKey(segments: segments, icons: ["memory", "cpu"]),
                "图标集合顺序不影响签名")

    // 字典同理
    assertEqual(iconKey(segments: segments, labels: ["cpu": "处理", "memory": "内存"]),
                iconKey(segments: segments, labels: ["memory": "内存", "cpu": "处理"]),
                "自定义标签字典顺序不影响签名")

    // 符号表同理
    assertEqual(iconKey(segments: segments, symbols: ["cpu": "cpu", "memory": "memorychip"]),
                iconKey(segments: segments, symbols: ["memory": "memorychip", "cpu": "cpu"]),
                "符号字典顺序不影响签名")
}
