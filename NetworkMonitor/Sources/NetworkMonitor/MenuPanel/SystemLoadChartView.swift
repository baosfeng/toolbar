import AppKit
import NetworkMonitorCore
import NetworkMonitorDesign
import NetworkMonitorUI

// MARK: - 负载三线

/// 负载三线折线 — 1 / 5 / 15 分钟均值 + 核数参考虚线（近 60 秒）
///
/// **量程不是固定 0–100%**：负载是就绪队列长度（可以远超核数），纵轴上限按
/// `cap = max(核数 × 1.2, 峰值 × 1.15)` 现算；核数参考线按 `核数 / cap` 的真实比例画，
/// 所以「三线越过虚线」直接读作「有进程在排队」，而不是靠刻度猜。
///
/// 绘制由 `ChartView` 承载（`ChartSpec(kind: .lines)`，三条 `Series` 按 15m → 5m → 1m
/// 叠放，后者压在最上层）：自绘首屏压力卡用的是同一份声明
/// （`SystemChartDrawing.loadSpec`），两边不会画出两种三线图。
final class SystemLoadChartView: NSView {

    /// 1 分钟序列（主序列，最粗实线）
    var shortValues: [Double] = [] {
        didSet {
            guard shortValues != oldValue else { return }
            applySpec()
        }
    }

    /// 5 分钟序列
    var mediumValues: [Double] = [] {
        didSet {
            guard mediumValues != oldValue else { return }
            applySpec()
        }
    }

    /// 15 分钟序列（虚线细）
    var longValues: [Double] = [] {
        didSet {
            guard longValues != oldValue else { return }
            applySpec()
        }
    }

    /// 逻辑核数（参考虚线的真实位置；0 表示不画参考线）
    var coreCount: Int = 0 {
        didSet {
            guard coreCount != oldValue else { return }
            applySpec()
        }
    }

    /// 纵轴上限（由调用方按 cap 公式现算；≤0 时按峰值兜底）
    var axisMaximum: Double = 0 {
        didSet {
            guard axisMaximum != oldValue else { return }
            applySpec()
        }
    }

    /// 图表内核（几何 / 缓存 / 动画都在它内部）
    private let chart = ChartView()

    init(height: CGFloat = 34) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        // 固定高度 + 纵向抗拉伸：压力卡是纵向 stack，默认会把图表拉满剩余空间，
        // 三条线被摊到整行高后贴在底边（实测图上「三线挤成一条」就是这个原因）
        let fixed = heightAnchor.constraint(equalToConstant: height)
        fixed.priority = .required
        fixed.isActive = true
        setContentHuggingPriority(.defaultHigh, for: .vertical)
        setContentCompressionResistancePriority(.required, for: .vertical)
        setAccessibilityRole(.image)
        setAccessibilityLabel("近 60 秒系统负载三线")
        installChart()
        applySpec()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    /// 内核四周各让 1pt（线贴边不裁半个像素，与卡片侧同一口径）
    private func installChart() {
        let inset = SystemChartDrawing.loadPlotInset
        chart.translatesAutoresizingMaskIntoConstraints = false
        addSubview(chart)
        NSLayoutConstraint.activate([
            chart.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
            chart.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),
            chart.topAnchor.constraint(equalTo: topAnchor, constant: inset),
            chart.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -inset),
        ])
    }

    /// 把三序列 + 核数翻译成声明（线色 / 线宽 / 虚线都在声明里）
    private func applySpec() {
        chart.spec = SystemChartDrawing.loadSpec(short: shortValues,
                                                 medium: mediumValues,
                                                 long: longValues,
                                                 coreCount: coreCount,
                                                 axisMaximum: axisMaximum,
                                                 shortColor: SystemPaneStyle.loadShort,
                                                 mediumColor: SystemPaneStyle.loadMedium,
                                                 longColor: SystemPaneStyle.loadLong,
                                                 referenceColor: SystemPaneStyle.loadCoreReference,
                                                 trackColor: SystemPalette.track)
    }

    /// 量程口径（供卡头 toolTip 与测试共用）：`max(核数 × 1.2, 峰值 × 1.15)`
    ///
    /// 下限用核数保证「低负载时不要把噪声放大成满画布」，上限用峰值让三条线用满高度。
    static func axisMaximum(coreCount: Int, peak: Double) -> Double {
        SystemCardLayout.loadAxisMaximum(coreCount: coreCount, peak: peak)
    }
}
