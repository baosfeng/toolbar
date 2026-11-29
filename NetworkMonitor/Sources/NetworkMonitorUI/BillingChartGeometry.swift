import CoreGraphics
import Foundation
import NetworkMonitorCore

// MARK: - 额度柱图口径（纯逻辑，可单测）

/// 柱图读数口径 —— 刻度档位 / 刻度文案 / 悬停粒度
///
/// 存在理由：刻度写哪几档、写什么值、悬停写「时」还是「日」都是「读数口径」，
/// 留在视图里（App 是可执行 target）就一条都断言不了。柱体几何（柱宽 / 居中 / 最小柱高 / 命中）
/// 已在图表基础层 `ChartMath.barRects`，本文件只保留额度页自己的口径。
///
/// 坐标系：全部按 flipped（原点左上、y 向下）给，与 ChartView / ChartMath 一致。
public enum BillingChartGeometry {

    /// 柱宽上限 —— 根数少的档（24h 8 根 / 7d 7 根）全宽均分会得到 30pt+ 的胖柱
    ///
    /// 卡内绘图区实测约 256pt：7 根均分 34.9pt（太胖，近方形）、10 根均分 24.2pt（合适）。
    /// 上限取 32 而不是 26：26 时 7 根只占 194pt、两侧各留 31pt 空白，整块图缩成中间一坨；
    /// 32 时两侧各留 10pt，既限制胖柱又保持占满。封顶后余量均分到两端（居中）。
    public static let maxBarWidth: CGFloat = 32
    /// 柱宽下限 —— 30d 10 根在窄宽下仍要能分辨
    public static let minBarWidth: CGFloat = 3
    /// 柱间距（与 Token 页同档）
    public static let gap: CGFloat = 2
    /// 最小柱高 —— 值很小但不为零时也要看得见（否则读作这一段没有用量）
    public static let minBarHeight: CGFloat = 2
    /// 柱顶圆角
    public static let barRadius: CGFloat = 2
    /// 基线厚度（1pt 实线，压在柱底；柱浮在轨道上没有基线正是「不像柱状图」的主因）
    public static let baselineHeight: CGFloat = 1

    /// 水平网格档位（自基线起算，1.0 = 峰值）
    ///
    /// 4 条而不是 3 条：柱区抬到 76pt 后间隔约 19pt，既不糊成一片也能读出中间量。
    public static let gridFractions: [CGFloat] = [0.25, 0.5, 0.75, 1.0]

    /// 画 4 条网格 + 左侧刻度所需的最小高度
    ///
    /// 二级页柱区只有 44pt：4 条网格加 4 个刻度标签会糊成一片、标签还会压住柱子，
    /// 因此小图降级为「基线 + 2 条网格 + 不画刻度栏」。
    public static let scaleMinHeight: CGFloat = 60

    /// 是否画左侧刻度栏（矮图不画：44pt 的二级页柱区里刻度会压住柱子）
    public static func showsScale(forHeight height: CGFloat) -> Bool {
        height >= scaleMinHeight
    }

    /// 按绘图高度取网格档位（大图 4 条、小图 2 条）
    public static func gridFractions(forHeight height: CGFloat) -> [CGFloat] {
        showsScale(forHeight: height) ? gridFractions : [0.5, 1.0]
    }

    /// 刻度声明（位置 + 文案，自下而上）—— 与网格档位同源，矮图返回空（刻度栏宽度随之归零）
    public static func axisTicks(peak: Double,
                                 metric: BillingChartAggregate.Metric,
                                 forHeight height: CGFloat) -> [(fraction: CGFloat, text: String)] {
        guard showsScale(forHeight: height) else { return [] }
        return gridFractions(forHeight: height).map {
            (fraction: $0, text: tickLabel(peak: peak, fraction: $0, metric: metric))
        }
    }

    /// 刻度值（与柱高同一归一化基准，不另算一套）
    public static func tickValue(peak: Double, fraction: CGFloat) -> Double {
        max(peak, 0) * Double(min(max(fraction, 0), 1))
    }

    /// 刻度文案（请求数跟随设置页「数值单位」K/M/B 或 万/亿；金额保留两位）
    ///
    /// 金额不缩写：$0.42 缩成 $0.4 会让刻度读起来像整数。
    public static func tickLabel(peak: Double, fraction: CGFloat,
                                 metric: BillingChartAggregate.Metric) -> String {
        let value = tickValue(peak: peak, fraction: fraction)
        switch metric {
        case .requests: return NumberUnits.scale(value).text
        case .spend: return "$" + GroupedNumberFormatting.exact(value, maxFractionDigits: 2)
        }
    }

    /// 悬停 / 读屏的粒度单位 —— 24h 按小时、7d / 30d 按天
    ///
    /// 改造前 caption 恒写「时」，7d 的「16 时 · 1,204」是错的（16 是日不是时）。
    public static func captionUnit(for granularity: BillingGranularity) -> String {
        granularity == .hour ? "时" : "日"
    }

    /// 单根柱的悬停文案：「14 时 · 1,204」/「16 日 · 1,204」
    public static func caption(_ point: BillingChartAggregate.ChartPoint,
                               granularity: BillingGranularity,
                               metric: BillingChartAggregate.Metric) -> String {
        let unit = captionUnit(for: granularity)
        let text: String
        switch metric {
        case .requests:
            text = GroupedNumberFormatting.integer(Int(point.value.rounded()))
        case .spend:
            text = "$" + GroupedNumberFormatting.exact(point.value, maxFractionDigits: 2)
        }
        return point.label + " " + unit + " · " + text
    }
}
