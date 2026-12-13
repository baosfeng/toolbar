import AppKit
import NetworkMonitorCore
import NetworkMonitorUI

// MARK: - 状态栏两种呈现路径（图标自绘 / 纯文本）

/// 从 `MenuBarManager.update()` 拆出（主文件撞 15 KiB 门禁）。
///
/// 两条路径互斥且必须成对：图标路径给 button 设 image 并清空 title，
/// 文本路径先摘掉 image —— 少写一半就会出现「切成文本后还挂着一张旧图」。
extension MenuBarManager {

    /// 有指标勾了「图标」时走自绘整条；返回 true 表示本次渲染已接管
    ///
    /// 为什么必须整条自绘：状态项按钮只有一枚图 + 一段字，
    /// 「↓10K [图表]7.01亿」这种中间一段是图标的混排只能画进同一张 template 图。
    /// 两行布局暂不做图标化（分行与自绘高度耦合，收益远小于风险）。
    func applyIconStatusIfNeeded(enabled: Set<MenuBarMetric>,
                                 alertPrefix: String,
                                 pausePrefix: String,
                                 separator: String,
                                 layout: MenuBarDisplayLogic.Layout,
                                 todayTraffic: UInt64,
                                 weekTraffic: UInt64) -> Bool {
        let iconMetrics = displayPreferences.iconMetrics
        guard !iconMetrics.isEmpty, layout == .singleLine else { return false }
        let snapshot = systemMonitor?.snapshot
        let segments = makeStatusSegments(enabled: enabled,
                                          snapshot: snapshot,
                                          todayTraffic: todayTraffic,
                                          weekTraffic: weekTraffic,
                                          tokenTotals: harnessUsage?.snapshot().totals)
        // 状态型指标（电量 / Wi-Fi）按实时读数换符号：电量 100% 不能画半满电池
        var symbols: [MenuBarMetric: String] = [:]
        for metric in iconMetrics {
            symbols[metric] = MenuBarIconSymbolResolver.symbol(for: metric, snapshot: snapshot)
        }
        // 内容签名不变就复用上一张图：状态栏每秒刷新，但多数帧数值不变（CPU 36% 不会每帧变）
        let key = Self.iconStatusKey(segments: segments,
                                     iconMetrics: iconMetrics,
                                     prefix: alertPrefix + pausePrefix,
                                     separator: separator,
                                     labelStyle: displayPreferences.labelStyle,
                                     customLabels: displayPreferences.customLabels,
                                     symbols: symbols)
        let image = iconStatusCache.image(for: key) {
            MenuBarStatusRenderer.image(segments: segments,
                                        iconMetrics: iconMetrics,
                                        prefix: alertPrefix + pausePrefix,
                                        separator: separator,
                                        labelStyle: displayPreferences.labelStyle,
                                        customLabels: displayPreferences.customLabels,
                                        symbols: symbols)
        }
        guard let image else { return false }
        let button = statusItem.button
        if button?.image !== image {
            button?.image = image
            button?.imagePosition = .imageOnly
            button?.attributedTitle = NSAttributedString(string: "")
        }
        return true
    }

    /// 自绘状态栏图像的输入签名 —— 任一影响像素的输入变化才重建
    private static func iconStatusKey(segments: [MenuBarStatusRenderer.Segment],
                                     iconMetrics: Set<MenuBarMetric>,
                                     prefix: String,
                                     separator: String,
                                     labelStyle: MenuBarLabelStyle,
                                     customLabels: [String: String],
                                     symbols: [MenuBarMetric: String]) -> String {
        // 签名口径下沉到 UI 库（纯函数可测）：集合 / 字典的排序规则在那里统一，
        // 这里只做 App 侧类型到纯值的转换。
        MenuBarIconStatusKey.make(
            segments: segments.map {
                MenuBarIconStatusKey.Segment(metricID: $0.metric.rawValue, text: $0.text)
            },
            iconMetricIDs: iconMetrics.map(\.rawValue),
            prefix: prefix,
            separator: separator,
            labelStyle: labelStyle.rawValue,
            customLabels: customLabels,
            symbols: Dictionary(uniqueKeysWithValues: symbols.map { ($0.key.rawValue, $0.value) }))
    }

    /// 纯文本路径：先摘掉自绘图标，再写 attributedTitle
    func applyTextStatus(parts: [String],
                         alertPrefix: String,
                         pausePrefix: String,
                         layout: MenuBarDisplayLogic.Layout,
                         separator: String) {
        let button = statusItem.button
        if button?.image != nil {
            button?.image = nil
            button?.imagePosition = .noImage
        }
        let body = MenuBarDisplayLogic.statusTitle(parts: parts, layout: layout, separator: separator)
        let text = alertPrefix + pausePrefix + body
        if button?.attributedTitle.string != text {
            button?.attributedTitle = NSAttributedString(string: text)
        }
    }
}
