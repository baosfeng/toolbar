import CoreGraphics
import Foundation
import NetworkMonitorCore
import NetworkMonitorUI

// MARK: - 额度柱图口径与范围对齐

/// 刻度 / 网格档位 / 悬停文案 + 首帧范围对齐的断言
///
/// 柱体几何（柱宽上限、居中、最小柱高、命中）已收进图表基础层，断言在 ChartMathTests；
/// 这里只锁额度页自己的读数口径：刻度档位随高度降级、刻度文案、悬停粒度、首帧范围对齐。
/// 这几块改造前埋在可执行 target 的视图里，一条都断言不了（30d 柱宽被均分到 1pt、
/// 7d 悬停恒写「时」、首帧 range 不一致导致空图，全靠肉眼发现）。
func runBillingChartGeometryTests() {
    print("\n🧪 Testing BillingChartGeometry...")
    tickAndScaleTests()
    captionTests()
    rangeAlignmentTests()
    print("✅ BillingChartGeometry works")
}

// MARK: - 刻度与网格档位

private func tickAndScaleTests() {
    // 大图 4 条网格 + 4 档刻度；矮图（二级页 44pt）只留 2 条网格、不画刻度栏
    assertEqual(BillingChartGeometry.gridFractions(forHeight: 76).count, 4, "76pt 大图 4 条网格")
    assertEqual(BillingChartGeometry.gridFractions(forHeight: 44), [0.5, 1.0],
                "44pt 小图降级为 2 条网格")
    assertEqual(BillingChartGeometry.showsScale(forHeight: BillingChartGeometry.scaleMinHeight),
                true, "阈值处仍按大图（≥ 阈值）")
    assertEqual(BillingChartGeometry.showsScale(forHeight: 44), false, "44pt 小图不画刻度栏")

    // 刻度声明与网格同源：档位一致、文案 = 该档刻度值
    let ticks = BillingChartGeometry.axisTicks(peak: 1_204, metric: .requests, forHeight: 76)
    assertEqual(ticks.map { $0.fraction }, BillingChartGeometry.gridFractions, "刻度档位 = 网格档位")
    assertEqual(ticks.last?.text ?? "",
                BillingChartGeometry.tickLabel(peak: 1_204, fraction: 1, metric: .requests),
                "顶档文案 = 峰值刻度")
    assertEqual(BillingChartGeometry.axisTicks(peak: 1_204, metric: .requests, forHeight: 44).isEmpty,
                true, "矮图不给刻度（刻度栏宽度归零）")

    // 刻度值与柱高同一基准：峰值档 = peak、中点档 = peak / 2
    assertEqual(BillingChartGeometry.tickValue(peak: 1_204, fraction: 1), 1_204, "峰值刻度 = 峰值")
    assertEqual(BillingChartGeometry.tickValue(peak: 1_204, fraction: 0.5), 602, "中点刻度 = 峰值一半")
    assertEqual(BillingChartGeometry.tickValue(peak: 1_204, fraction: -1), 0, "越界档位夹到 0")
    assertContains(BillingChartGeometry.tickLabel(peak: 1_204, fraction: 1, metric: .requests), "1.2",
                   "请求数峰值按数值单位缩写（1.2K）")
}

// MARK: - 悬停文案

private func captionTests() {
    let point = BillingChartAggregate.ChartPoint(label: "16", value: 1_204, isCurrent: true)
    assertEqual(BillingChartGeometry.caption(point, granularity: .hour, metric: .requests),
                "16 时 · 1,204", "24h 粒度写「时」")
    assertEqual(BillingChartGeometry.caption(point, granularity: .day, metric: .requests),
                "16 日 · 1,204", "7d / 30d 粒度写「日」（改造前恒写「时」）")
    assertEqual(BillingChartGeometry.captionUnit(for: .hour), "时", "小时粒度单位")
    assertEqual(BillingChartGeometry.captionUnit(for: .day), "日", "天粒度单位")

    let spend = BillingChartAggregate.ChartPoint(label: "16", value: 0.42, isCurrent: false)
    assertEqual(BillingChartGeometry.caption(spend, granularity: .day, metric: .spend),
                "16 日 · $0.42", "金额型悬停给美元符号")
}

// MARK: - 首帧范围对齐

private func rangeAlignmentTests() {
    // 现场根因：页级 7d、Open Design 默认 24h → 首帧必须把它拉到 7d
    let openDesign = BillingRangeAlignment.Candidate(
        id: "open-design", supportsUsage: true,
        supportedRanges: [.last24Hours, .last7Days], currentRange: .last24Hours)
    assertEqual(BillingRangeAlignment.idsNeedingAlignment([openDesign], pageRange: .last7Days),
                ["open-design"], "页级 7d 时把停在 24h 的 provider 拉过来")

    // 已经对齐的不再重复出网
    let aligned = BillingRangeAlignment.Candidate(
        id: "ollama", supportsUsage: true,
        supportedRanges: BillingRange.allCases, currentRange: .last7Days)
    assertEqual(BillingRangeAlignment.idsNeedingAlignment([aligned], pageRange: .last7Days),
                [], "已对齐的 provider 不重复通知（否则每次刷新多打一次请求）")

    // 不支持的档不通知（切过去必然 400）
    assertEqual(BillingRangeAlignment.idsNeedingAlignment([openDesign], pageRange: .last30Days),
                [], "provider 不支持的档不发请求")

    // 纯余额型没有用量请求可发
    let balanceOnly = BillingRangeAlignment.Candidate(
        id: "deepseek", supportsUsage: false,
        supportedRanges: BillingRange.allCases, currentRange: .last24Hours)
    assertEqual(BillingRangeAlignment.idsNeedingAlignment([balanceOnly], pageRange: .last7Days),
                [], "纯余额型不参与用量范围对齐")

    // 多家混排：只挑该通知的，且保持注册顺序
    let mixed = [aligned, balanceOnly, openDesign]
    assertEqual(BillingRangeAlignment.idsNeedingAlignment(mixed, pageRange: .last7Days),
                ["open-design"], "混排里只挑需要对齐的那家")
}
