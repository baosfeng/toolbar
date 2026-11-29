import AppKit
import NetworkMonitorCore
import NetworkMonitorDesign
import NetworkMonitorUI

// MARK: - 额度柱图（基线 + 柱 + 水平网格 + 左侧峰值刻度）

/// 跨 provider 汇总柱图 —— 自基线向上生长的实心柱，4 条水平网格 + 左侧刻度
///
/// 几何口径在 NetworkMonitorUI 的 `BillingChartGeometry`（刻度文案 / 网格档位 / 悬停文案），
/// 绘制与悬停收口到设计系统的 `ChartView`：本文件只把「图表点 + 指标语义色」翻译成 `ChartSpec`。
///
/// 三条读数口径不变（依据见 docs 调研 6.3）：
/// - 只有一条基线、没有满高轨道，柱从基线长上来，读法与其他柱状图一致；
/// - 4 条网格 + 左侧刻度（峰值 / 3 档中点），刻度与柱高共用同一个归一化基准；
/// - 当前柱靠不透明度区分（其余 0.72、当前与悬停 1.0），颜色只取指标语义色。
@MainActor
final class BillingChartBarsView: NSView {

    private var points: [BillingChartAggregate.ChartPoint] = []
    private var metric: BillingChartAggregate.Metric = .requests
    private var granularity: BillingGranularity = .day
    private var fillColor: NSColor = PaneCardStyle.uncachedColor

    /// 图表内核（归一化 / 网格 / 刻度 / 悬停 / 位图缓存都在它内部）
    private let chart = ChartView()

    /// 刻度栏最小宽度（窄刻度不白占宽度；量宽由 ChartView 按最长标签算）
    private static let minimumGutter: CGFloat = 20

    /// 非当前柱的不透明度 —— 只差一层，够分辨又不刺眼
    static let restingAlpha: CGFloat = 0.72
    /// 空态时柱区高度（与 BillingChartsSectionView.barHeight 同源，保留 intrinsic 兜底）
    static let defaultHeight: CGFloat = BillingChartsSectionView.barHeight

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        setAccessibilityRole(.group)
        setAccessibilityLabel("用量柱状图")
        installChart()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    /// 内核铺满本视图
    private func installChart() {
        chart.translatesAutoresizingMaskIntoConstraints = false
        addSubview(chart)
        NSLayoutConstraint.activate([
            chart.leadingAnchor.constraint(equalTo: leadingAnchor),
            chart.trailingAnchor.constraint(equalTo: trailingAnchor),
            chart.topAnchor.constraint(equalTo: topAnchor),
            chart.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    /// 一帧数据
    ///
    /// - Parameters:
    ///   - points: 图表点（已按页级范围合并）
    ///   - metric: 请求数 / 金额（决定刻度与悬停文案的写法）
    ///   - granularity: 目标粒度（决定悬停写「时」还是「日」）
    ///   - fillColor: 柱色（跟随指标语义色，当前柱不再另取强调色）
    func update(points: [BillingChartAggregate.ChartPoint],
                metric: BillingChartAggregate.Metric,
                granularity: BillingGranularity,
                fillColor: NSColor) {
        self.points = points
        self.metric = metric
        self.granularity = granularity
        self.fillColor = fillColor
        updateAccessibility()
        applySpec()
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: Self.defaultHeight)
    }

    /// 刻度档位与刻度栏取决于本视图高度，布局完成后重译一次（同一声明不会重复绘制）
    override func layout() {
        super.layout()
        applySpec()
    }

    // MARK: - 声明翻译

    /// 归一化基准 = 单桶峰值（与刻度同一基准）
    private var peak: Double { max(points.map(\.value).max() ?? 0, 0) }

    /// 把「图表点 + 指标语义色」翻译成声明
    ///
    /// 网格档位始终按高度取（二级页 44pt 小图保留 2 条网格），刻度只在够高时给：
    /// 矮图的刻度栏会压住柱子，故 `axisTicks` 在阈值以下返回空、刻度栏宽度归零。
    private func applySpec() {
        guard !points.isEmpty else {
            chart.spec = .empty
            return
        }
        let ticks = BillingChartGeometry.axisTicks(peak: peak, metric: metric,
                                                   forHeight: bounds.height)
        chart.spec = ChartSpec(
            kind: .bars,
            values: points.map(\.value),
            highlightIndex: points.firstIndex(where: \.isCurrent),
            axis: ChartSpec.Axis(
                gridFractions: BillingChartGeometry.gridFractions(forHeight: bounds.height),
                ticks: ticks.map { ChartSpec.Axis.Tick(fraction: $0.fraction, text: $0.text) },
                minimumGutter: Self.minimumGutter
            ),
            hover: ChartSpec.Hover(
                tooltips: points.map { Self.caption($0, granularity: granularity, metric: metric) },
                visual: .dim(restingAlpha: Self.restingAlpha)
            ),
            barGap: BillingChartGeometry.gap,
            barMaxWidth: BillingChartGeometry.maxBarWidth,
            barMinWidth: BillingChartGeometry.minBarWidth,
            barMinHeight: BillingChartGeometry.minBarHeight,
            hidesZeroBars: true,
            style: .init(line: fillColor,
                         grid: PaneCardStyle.gridLine,
                         bar: fillColor,
                         barHighlight: fillColor,
                         barCorner: BillingChartGeometry.barRadius,
                         baseline: PaneCardStyle.ghostColor,
                         baselineHeight: BillingChartGeometry.baselineHeight,
                         axisText: PaneCardStyle.tertiaryText,
                         axisFont: PaneCardStyle.axisFont),
            animation: 0
        )
    }

    // MARK: - 悬停文案与读屏

    /// 单根柱的悬停文案（标签 + 粒度单位 + 数值），口径在 `BillingChartGeometry.caption`
    static func caption(_ point: BillingChartAggregate.ChartPoint,
                        granularity: BillingGranularity,
                        metric: BillingChartAggregate.Metric) -> String {
        BillingChartGeometry.caption(point, granularity: granularity, metric: metric)
    }

    private func updateAccessibility() {
        guard !points.isEmpty else {
            setAccessibilityLabel("用量柱状图，暂无数据")
            return
        }
        let unit = BillingChartGeometry.captionUnit(for: granularity)
        let peakPoint = points.max { $0.value < $1.value }
        let detail = peakPoint.map {
            "峰值 " + BillingChartGeometry.caption($0, granularity: granularity, metric: metric)
        } ?? ""
        setAccessibilityLabel("用量柱状图，" + detail + (detail.isEmpty ? "" : "，" + unit + "粒度"))
    }
}
