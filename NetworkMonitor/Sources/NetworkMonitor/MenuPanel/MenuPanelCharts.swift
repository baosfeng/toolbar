import AppKit
import NetworkMonitorDesign

// MARK: - 近 6 日流量柱状图

/// 近 N 日下行流量柱状图 — 业务只给语义数据，绘制交给 `ChartView`
///
/// 结构（自上而下）：数值（9pt 等宽）→ 柱体（圆角 2pt，今天用强调色）→ 日期（9pt 等宽）。
/// 两条标签带的高度把「文字行 + 与柱体的间隙」一次给清（12 + 4 / 6 + 12），
/// 与改前手绘的落点一致；柱体区高度由调用方按版式预算给（网络页 40pt、其余默认 56pt）。
///
/// 绘制本身已收口到 `ChartView`：归一化、最小可见高度、悬停命中与气泡、位图缓存都在基础层，
/// 这里只把「语义数据 + 主题色」翻译成一份 `ChartSpec`。
final class MenuPanelBarsView: NSView {

    /// 单根柱子
    struct Bar: Equatable {
        /// 日期短标签（如 "10/16"）
        let label: String
        /// 数值（字节）
        let value: UInt64
        /// 数值文案（已格式化，如 "5.6 GB"）
        let valueText: String
        /// 是否今天（强调色高亮）
        let isToday: Bool
        /// 悬停提示文案（如 "22:00–23:00 · 302 次"）；nil 时回退到 valueText
        let detail: String?

        init(label: String, value: UInt64, valueText: String, isToday: Bool, detail: String? = nil) {
            self.label = label
            self.value = value
            self.valueText = valueText
            self.isToday = isToday
            self.detail = detail
        }
    }

    /// 柱数据（时间正序：最左最早、最右今天）
    var bars: [Bar] = [] {
        didSet {
            guard bars != oldValue else { return }
            applySpec()
        }
    }

    /// 柱与柱之间的间距（默认 8pt；额度页 25/31 桶时调小到 3pt 保证柱宽可读）
    var columnGap: CGFloat = 8 {
        didSet {
            guard columnGap != oldValue else { return }
            applySpec()
        }
    }

    /// 数值行高度（9pt 等宽字体的行高）
    private static let valueRowHeight: CGFloat = 12
    /// 日期行高度
    private static let labelRowHeight: CGFloat = 12
    /// 数值行与柱体之间的间隙
    private static let topGap: CGFloat = 4
    /// 柱体与日期行之间的间隙
    private static let bottomGap: CGFloat = 6
    /// 单柱最大宽度（只有 1-2 天数据时不把整行撑满）
    private static let maxColumnWidth: CGFloat = 44
    /// 有数据就看得见的最小柱高
    private static let minBarHeight: CGFloat = 2
    /// 柱体区默认最大高度（额度页 / Token 页用满高）
    private static let defaultBarAreaHeight: CGFloat = 56

    /// 柱体上方的标签带高度（数值行 + 间隙）
    private static var topBandHeight: CGFloat { valueRowHeight + topGap }
    /// 柱体下方的标签带高度（间隙 + 日期行）
    private static var bottomBandHeight: CGFloat { bottomGap + labelRowHeight }

    /// 本实例的柱体区高度
    ///
    /// 网络页补齐页头行与页脚状态带后，一屏只余约 388pt，柱图必须比额度页矮一档
    /// 才不触发外框滚动；高度因此做成实例参数，默认值保持原有 56pt。
    private let barAreaHeight: CGFloat

    /// 图表内核（几何 / 缓存 / 悬停气泡都在它内部，见 docs/设计/基础设施-图表.md）
    private let chart = ChartView()

    init(barAreaHeight: CGFloat = defaultBarAreaHeight) {
        self.barAreaHeight = barAreaHeight
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Self.topBandHeight + barAreaHeight
                                    + Self.bottomBandHeight),
        ])
        setAccessibilityRole(.group)
        setAccessibilityLabel("近 6 日下行流量")
        installChart()
        applySpec()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    /// 内核铺满本视图（高度由本视图的约束决定）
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

    /// 把「柱数据 + 主题色」翻译成声明（今天 75% 强调色，悬停柱由气泡态取满色强调）
    private func applySpec() {
        guard !bars.isEmpty else {
            chart.spec = .empty
            return
        }
        chart.spec = ChartSpec(
            kind: .bars,
            values: bars.map { Double($0.value) },
            highlightIndex: bars.firstIndex(where: \.isToday),
            barColors: bars.map {
                $0.isToday ? MenuPanelStyle.accentColor.withAlphaComponent(0.75) : MenuPanelStyle.barColor
            },
            labels: ChartSpec.Labels(top: bars.map(\.valueText),
                                     bottom: bars.map(\.label),
                                     topHeight: Self.topBandHeight,
                                     bottomHeight: Self.bottomBandHeight),
            hover: ChartSpec.Hover(
                tooltips: bars.map { $0.detail ?? $0.valueText },
                visual: .bubble(background: MenuPanelStyle.dynamicLabel(alpha: 0.92),
                                text: .windowBackgroundColor),
                usesSystemToolTip: false
            ),
            barGap: columnGap,
            barMaxWidth: Self.maxColumnWidth,
            barMinHeight: Self.minBarHeight,
            style: .init(line: MenuPanelStyle.accentColor,
                         bar: MenuPanelStyle.barColor,
                         barHighlight: MenuPanelStyle.accentColor,
                         barCorner: 2,
                         labelFont: MenuPanelStyle.smallValueFont,
                         labelColor: .tertiaryLabelColor,
                         labelHighlight: MenuPanelStyle.accentColor),
            animation: 0
        )
    }
}

// MARK: - 速率迷你折线（sparkline）

/// 速率趋势迷你折线 — 60 个 1 秒采样点；绘制交给 `ChartView` 的 `.sparkline`
///
/// 内缩 1.5pt（线宽 1.5 时贴边不裁掉半个像素）；全 0 序列贴中线，
/// 否则折线贴在底部看不见 —— 两条口径都由 `ChartSpec` 声明。
final class MenuPanelSparklineView: NSView {

    /// 采样值（越靠后越新）
    var values: [Double] = [] {
        didSet {
            guard values != oldValue else { return }
            applySpec()
        }
    }

    /// 折线颜色（下行绿 / 上行橙）
    var lineColor: NSColor = MenuPanelStyle.downColor {
        didSet { applySpec() }
    }

    /// 折线宽度（固定 1.5pt）与内缩（1.5pt：贴边不裁掉半个像素）
    private static let lineWidth: CGFloat = 1.5
    private static let plotInset: CGFloat = 1.5
    /// 全 0 序列贴的比率（中线），避免折线贴在底部看不见
    private static let zeroRatio: CGFloat = 0.5

    /// 图表内核
    private let chart = ChartView()

    /// 折线高度（宽度由外部约束给）
    ///
    /// 改前宽度写死 84pt、外面靠弹性 spacer 撑开，两条折线各占一小段、中间留下大块空白；
    /// 现在宽度由外部约束给（整行剩余宽），高度也由调用方按版式预算给，
    /// 口径见 NetworkMonitorUI 的 NetworkHeroLayout。
    init(lineColor: NSColor, height: CGFloat = 20) {
        self.lineColor = lineColor
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        // 横向可拉伸：整行宽度里文本列之外的部分全归折线
        setContentHuggingPriority(.defaultLow, for: .horizontal)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: height),
        ])
        setAccessibilityRole(.image)
        setAccessibilityLabel("速率趋势")
        installChart()
        applySpec()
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

    /// 把「采样序列 + 语义色」翻译成声明
    private func applySpec() {
        chart.spec = ChartSpec(kind: .sparkline,
                               values: values,
                               zeroRatio: Self.zeroRatio,
                               style: .init(line: lineColor,
                                            lineWidth: Self.lineWidth,
                                            plotInset: Self.plotInset))
    }
}
