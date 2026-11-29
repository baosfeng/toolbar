import AppKit
import NetworkMonitorCore
import NetworkMonitorDesign
import NetworkMonitorUI

// MARK: - Token 主图（三段堆叠柱 / 请求数柱 / 双折线对比 + 累计虚线）
//
// 小图表（走势 / 迷你柱 / 命中率环 / 分布条）见 TokenMiniChartViews.swift。

/// 主图：三段堆叠柱 / 请求数柱 / 本周期 vs 上一周期双折线 + 累计虚线
///
/// 口径：柱高按当前序列的单桶峰值归一（堆叠取 total、请求数取 request）；对比态不画柱，
/// 只画两条折线（实线本周期、虚线对照）；每列可点开二级页（点击按整列命中）。
///
/// 绘制已收口到 `ChartView`（`NetworkMonitorDesign`）：归一化、堆叠分段、左侧刻度与网格、
/// 悬停描边、位图缓存与点选都在基础层（见 docs/设计/基础设施-图表.md）；本类只把
/// 「语义数据 + 主题色」翻译成一份 `ChartSpec`，对外 API 与改前逐项同名。
final class TokenBarsView: NSView {

    /// 柱形态
    enum Shape {
        case stack
        case request
        case pair
    }

    var onSelect: ((Int) -> Void)? {
        didSet {
            chart.onSelectIndex = onSelect
            // 「可点选」是声明的一部分（光标形状也读它），回调换了要重装一次
            applySpec()
        }
    }

    /// 桶序列（时间正序：最早在前）
    var buckets: [TokenBucket] = []
    private var previous: [TokenBucket] = []
    private var cumulative: [Double] = []
    private var shape: Shape = .stack
    private var showsCumulative = false
    /// 对比态按哪个指标画（请求数 / 三段总量）
    private var pairMetric: TokenMetric = .request
    /// 显式归一化基准（nil = 用本序列峰值；二级页跨序列对比时传入）
    private var scaleMax: Int?
    /// 是否画左侧刻度（0 / 中值 / 峰值）与 4 条水平网格虚线（用量屏主图开；二级页小图不开）
    private var showsScale = false
    /// 桶是否为小时桶（今日 24 桶 = true；按天 = false）—— 只影响悬停文案里的「小时 / 天」
    var isHourBuckets = true
    /// 最近一次经 `applyHover` 强制的悬停列（nil = 没有）
    ///
    /// 常规悬停（鼠标移动 / 系统 toolTip / 描边）已由 `ChartView` 内部的追踪区接管；
    /// 这里保留同名写入口给 DEBUG 取证（强制悬停截图）用，避免取证链路与绘制各改一份状态、
    /// 出现「截图上亮的是第 2 根、toolTip 写第 3 根」。
    var hoveredIndex: Int?

    /// 刻度栏最小宽度（窄刻度不白占宽度）
    static let minScaleGutter: CGFloat = 22

    /// 图表内核（柱 / 折线 / 刻度 / 悬停 / 点选都在它内部，业务不自己 draw）
    private let chart = ChartView()

    /// 左侧刻度栏宽度 —— 按当前刻度的最长标签现算（横轴刻度行读同一个值，柱与刻度才对得齐）
    var scaleGutter: CGFloat { chart.axisGutter }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        setAccessibilityRole(.group)
        setAccessibilityLabel("柱图")
        setAccessibilityHelp("点击任一柱可打开该时段详情")
        installChart()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    /// 内核铺满本视图（宽高由外层约束决定）
    private func installChart() {
        // 读屏文案只挂在业务视图上（一处文案一条通道），内核不再上报一个无名 image 元素
        chart.setAccessibilityElement(false)
        addSubview(chart)
        NSLayoutConstraint.activate([
            chart.leadingAnchor.constraint(equalTo: leadingAnchor),
            chart.trailingAnchor.constraint(equalTo: trailingAnchor),
            chart.topAnchor.constraint(equalTo: topAnchor),
            chart.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    func update(buckets: [TokenBucket],
                previous: [TokenBucket] = [],
                cumulative: [Double] = [],
                shape: Shape,
                showsCumulative: Bool,
                pairMetric: TokenMetric = .request,
                scaleMax: Int? = nil,
                showsScale: Bool = false,
                isHourBuckets: Bool = true,
                accessibility: String) {
        self.buckets = buckets
        self.isHourBuckets = isHourBuckets
        self.previous = previous
        self.cumulative = cumulative
        self.shape = shape
        self.showsCumulative = showsCumulative
        self.pairMetric = pairMetric
        self.scaleMax = scaleMax
        self.showsScale = showsScale
        setAccessibilityLabel(accessibility)
        // 数据换了：旧列号可能越界，先清掉悬停态再重装声明（不清会画出不存在的提亮列）
        hoveredIndex = nil
        chart.updateHover(nil)
        applySpec()
    }

    /// 绘图区：开了左侧刻度就右移刻度栏宽度（柱、折线、累计虚线共用同一块）
    var plotRect: NSRect {
        let gutter = scaleGutter
        guard gutter > 0 else { return bounds }
        return NSRect(x: bounds.minX + gutter, y: bounds.minY,
                      width: max(1, bounds.width - gutter), height: bounds.height)
    }

    /// 对比值（仅对比态用）：请求数取 request，三段取总 tok
    private func pairValue(_ bucket: TokenBucket) -> Int {
        pairMetric == .request ? bucket.request : bucket.total
    }

    /// 对比态本周期线色（请求数用 requestColor、三段总量用 uncachedColor）
    ///
    /// 图例取色走这里，保证「图例色块 = 折线颜色」。
    var lineColor: NSColor {
        pairMetric == .request ? TokenPaneStyle.requestColor : TokenPaneStyle.uncachedColor
    }

    // MARK: - 声明组装（语义数据 + 主题色 → ChartSpec）

    /// 把这一批数据翻译成一份声明（内核只管画，不懂 Token 口径）
    private func applySpec() {
        guard !buckets.isEmpty else {
            chart.spec = .empty
            return
        }
        let scale = resolvedScale()
        var spec = ChartSpec(kind: kind,
                             values: barValues,
                             maximum: Double(scale),
                             lines: lineSeries(),
                             stacks: stackSegments,
                             stackColors: stackPalette,
                             axis: showsScale ? axisSpec(scale: scale) : nil,
                             hover: hoverSpec,
                             barGap: 2,
                             barMaxWidth: .infinity,
                             selectable: onSelect != nil,
                             style: chartStyle)
        // 堆叠柱不插值：柱高动而分段不动会画出一根「错位的柱」，基础层同口径，这里显式归零
        if !spec.stacks.isEmpty { spec.animation = 0 }
        chart.spec = spec
    }

    /// 图表形态：堆叠 / 请求数都是柱，对比态只画两条折线
    private var kind: ChartSpec.Kind {
        shape == .pair ? .lines : .bars
    }

    /// 主序列：决定列宽、列命中与悬停列号（与柱高 / 折线共用同一个值口径）
    private var barValues: [Double] {
        buckets.map { Double(barValue($0)) }
    }

    /// 堆叠分段（自下而上：缓存读 → 未缓存 → 输出）
    ///
    /// 请求数态也走单段堆叠：基础层的「柱圆角」与「轨道圆角」共用一个字段（`style.barCorner`），
    /// 单段堆叠（分段直角 + 轨道圆角）才能保住改前的「请求柱直角叠在圆角轨道上」。
    private var stackSegments: [[Double]] {
        switch shape {
        case .stack:
            return buckets.map { [Double($0.cache), Double($0.uncached), Double($0.output)] }
        case .request:
            return buckets.map { [Double($0.request)] }
        case .pair:
            return []
        }
    }

    /// 堆叠分段颜色（自下而上，与分段一一对应）
    private var stackPalette: [NSColor] {
        switch shape {
        case .stack:
            return [TokenPaneStyle.cacheStackFill, TokenPaneStyle.uncachedColor,
                    TokenPaneStyle.outputColor]
        case .request:
            return [TokenPaneStyle.requestColor]
        case .pair:
            return []
        }
    }

    /// 附加折线：对比态两条（本周期实线 / 上期虚线，共用同一归一化基准）+ 累计虚线
    private func lineSeries() -> [ChartSpec.Series] {
        var series: [ChartSpec.Series] = []
        if shape == .pair {
            // 上期虚线先画（在下层），本期实线压在上面：与改前层级一致，重合时不遮住实线
            series.append(ChartSpec.Series(values: previousValues,
                                           color: TokenPaneStyle.ghostColor.withAlphaComponent(0.9),
                                           lineWidth: 1.2, dash: [3, 2.4], centered: true,
                                           inset: TokenPaneStyle.pairLineInset))
            series.append(ChartSpec.Series(values: barValues, color: lineColor,
                                           lineWidth: 1.6, centered: true,
                                           inset: TokenPaneStyle.pairLineInset))
        }
        if let cumulativeSeries { series.append(cumulativeSeries) }
        return series
    }

    /// 上期序列（与本期等长；缺桶补 0，与改前逐列取值的口径一致）
    private var previousValues: [Double] {
        buckets.indices.map { index in
            index < previous.count ? Double(pairValue(previous[index])) : 0
        }
    }

    /// 累计虚线：按自身峰值归一（累计值远大于单桶，共用主轴会被压成贴底一条）
    private var cumulativeSeries: ChartSpec.Series? {
        guard showsCumulative, cumulative.count == buckets.count,
              let peak = cumulative.last, peak > 0 else { return nil }
        return ChartSpec.Series(values: cumulative,
                                color: TokenPaneStyle.secondaryText.withAlphaComponent(0.5),
                                lineWidth: 1.1, dash: [2.4, 2.2], centered: true,
                                maximum: peak)
    }

    /// 语义色：柱 / 轨道 / 网格 / 刻度都取 Token 主题令牌，基础层不认识主题
    private var chartStyle: ChartSpec.Style {
        ChartSpec.Style(line: lineColor,
                        grid: showsScale ? TokenPaneStyle.gridLine : nil,
                        bar: TokenPaneStyle.requestColor,
                        barCorner: 2,
                        barTrack: shape == .pair ? nil : TokenPaneStyle.trackColor,
                        axisText: showsScale ? TokenPaneStyle.tertiaryText : nil,
                        axisFont: TokenPaneStyle.axisFont)
    }

    /// 左侧刻度：4 条网格虚线 + 0 / 中值 / 峰值三档（位置与文案口径在 `TokenChartGeometry`）
    private func axisSpec(scale: Int) -> ChartSpec.Axis {
        ChartSpec.Axis(gridFractions: TokenChartGeometry.gridFractions,
                       ticks: TokenChartGeometry.ticks(scale: scale).map {
                           ChartSpec.Axis.Tick(fraction: $0.fraction, text: $0.text)
                       },
                       minimumGutter: TokenBarsView.minScaleGutter,
                       gutterPadding: TokenChartGeometry.gutterPadding)
    }

    /// 悬停：整列命中后描一道边（柱色不动、不叠色），系统 toolTip 与描边同一列
    private var hoverSpec: ChartSpec.Hover {
        ChartSpec.Hover(tooltips: buckets.enumerated().map { index, bucket in
                            TokenHoverTips.bucketTip(bucket, index: index,
                                                     count: buckets.count, isHour: isHourBuckets)
                        },
                        visual: .outline(TokenPaneStyle.accentText.withAlphaComponent(0.55)),
                        usesSystemToolTip: true)
    }

    // MARK: - 归一化与单桶值

    /// 单桶绘图值：堆叠态 = 三段之和（total）、请求数态 = 请求数、对比态 = 对比指标
    ///
    /// 与柱高 / 折线的画法同源：柱高按这个值归一，不能再另算一套口径。
    private func barValue(_ bucket: TokenBucket) -> Int {
        switch shape {
        case .stack: return bucket.total
        case .request: return bucket.request
        case .pair: return pairValue(bucket)
        }
    }

    /// 柱态归一基准 = 单桶峰值（不是序列求和：求和会把 24 根柱压成一个量级的零头）
    private func columnPeak(_ list: [TokenBucket]) -> Int {
        list.reduce(0) { Swift.max($0, barValue($1)) }
    }

    /// 实际归一化基准 = 显式 scaleMax，否则按形态取基准
    ///
    /// 柱态（堆叠 / 请求数）取单桶峰值；对比态取两条序列的峰值（原型 cmpA / cmpB 的 scCmp）。
    private func resolvedScale() -> Int {
        let base: Int
        switch shape {
        case .stack, .request: base = max(columnPeak(buckets), 1)
        case .pair: base = max(seriesPeak(buckets), seriesPeak(previous), 1)
        }
        return max(scaleMax ?? base, 1)
    }

    /// 折线态归一基准：序列峰值
    private func seriesPeak(_ list: [TokenBucket]) -> Int {
        list.reduce(0) { Swift.max($0, pairValue($1)) }
    }

    // MARK: - 交互（强制悬停通道）

    /// 设悬停列 —— 常规悬停由内核的追踪区自己处理，这里只保留同名写入口
    func applyHover(_ index: Int?) {
        let clamped: Int? = index.flatMap { $0 >= 0 && $0 < buckets.count ? $0 : nil }
        guard clamped != hoveredIndex else { return }
        hoveredIndex = clamped
        chart.updateHover(clamped)
    }
}
