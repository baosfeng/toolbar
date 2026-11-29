import AppKit
import NetworkMonitorDesign

// MARK: - 迷你折线

/// 单序列迷你折线 — 高度固定、宽度由外部撑满；`fixedMaximum` 让并列图表共用纵轴
///
/// 折线下方是**同族纵向渐变**（顶部浓、底部透明）：面积让「高低」一眼可读，
/// 渐变把色相数量压住（定稿 B 手法），不再用整块 20% 平涂。
///
/// 绘制本身已收口到 `ChartView`（`NetworkMonitorDesign`）：归一化、路径、位图缓存与
/// 数据变化的过渡动画都在基础层，这里只把「语义色 + 数据」翻译成一份 `ChartSpec`
/// （声明由 `SystemChartDrawing.sparklineSpec` 出，自绘卡片用的是同一份）。
final class SystemSparklineView: NSView {

    /// 采样值（越靠后越新）
    var values: [Double] = [] {
        didSet {
            guard values != oldValue else { return }
            applySpec()
        }
    }

    /// 折线色（语义色，深浅色自适应）
    var lineColor: NSColor = SystemPalette.cpu {
        didSet { applySpec() }
    }

    /// 固定纵轴上限（nil = 取自身最大值）
    var fixedMaximum: Double? {
        didSet { applySpec() }
    }

    /// 是否在折线下方填充同族渐变面积
    private let fillsArea: Bool

    /// 图表内核（几何 / 缓存 / 动画都在它内部，见 docs/设计/基础设施-图表.md）
    private let chart = ChartView()

    /// - Parameter lineColor: nil 时取 CPU 族主色（默认参数在非隔离上下文求值，
    ///   不能直接写 `SystemPalette.cpu`，否则 Swift 6 报「main actor-isolated 属性」错误）
    init(lineColor: NSColor? = nil, height: CGFloat = 12, fillsArea: Bool = true) {
        self.lineColor = lineColor ?? SystemPalette.cpu
        self.fillsArea = fillsArea
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: height).isActive = true
        setAccessibilityRole(.image)
        setAccessibilityLabel("趋势曲线")
        installChart()
        applySpec()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    /// 内核铺满本视图（高度由外部约束决定）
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

    /// 把「数据 + 语义色」翻译成声明（业务不关心路径、缓存、动画）
    private func applySpec() {
        chart.spec = SystemChartDrawing.sparklineSpec(values: values,
                                                      lineColor: lineColor,
                                                      fixedMaximum: fixedMaximum,
                                                      fillsArea: fillsArea,
                                                      trackColor: SystemPalette.track)
    }
}

// MARK: - 面积图

/// 60 秒面积图 — 三条参考线 + 同族渐变面积 + 折线（高低一眼可读，不写坐标）
///
/// 两种画法：
/// - 单序列（默认）：`values` 一条渐变面积 + 折线；
/// - 叠加序列（`overlayValues` 与 `values` 等长时）：`values` 仍是总占用（带顶线），
///   底层为「总量 − 叠加量」的渐变面积，其上为叠加量构成的实心带 —— 即 CPU 用户态 / 系统态。
///
/// **叠加模式纵轴固定 0…1，单序列模式才自适应**：带的厚度就是「系统态真实占比」这一语义，
/// 自适应纵轴会把 2% 的系统态在 20% 总量下画成 10% 画布高（看着占三分之一、卡面却写 15%），
/// 图在说谎。百分比与画布高度必须一一对应。单序列只看形状，自适应无害，维持原样。
///
/// 绘制由 `ChartView` 承载（与自绘首屏卡片的 `SystemChartDrawing.drawAreaChart` 同一份声明）：
/// 改造前这里自己 `draw`，是全仓第二套面积图几何。
final class SystemAreaChartView: NSView {

    /// 采样值（通常即 CPU 总利用率）
    var values: [Double] = [] {
        didSet {
            guard values != oldValue else { return }
            applySpec()
        }
    }

    /// 叠加层序列（通常即 CPU 系统态占比）；与 `values` 等长才叠加，否则忽略
    var overlayValues: [Double] = [] {
        didSet {
            guard overlayValues != oldValue else { return }
            applySpec()
        }
    }

    /// 叠加层颜色（系统态带用同族第二个蓝）
    var overlayColor: NSColor = SystemPalette.cpuSecondary {
        didSet { applySpec() }
    }

    var lineColor: NSColor = SystemPalette.cpu {
        didSet { applySpec() }
    }

    /// 固定纵轴上限（GPU 详情页固定 0–10% 量程时用；nil = 自适应 / 叠加模式固定 1）
    var fixedMaximum: Double? {
        didSet { applySpec() }
    }

    /// 图表内核（几何 / 缓存 / 动画都在它内部）
    private let chart = ChartView()

    init(height: CGFloat = 44) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: height).isActive = true
        setAccessibilityRole(.image)
        setAccessibilityLabel("利用率面积趋势")
        installChart()
        applySpec()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    /// 内核铺满本视图，上下各让 1pt（2pt 折线贴边会被裁半个像素，与卡片侧同一口径）
    private func installChart() {
        let inset = SystemChartDrawing.areaPlotInset
        chart.translatesAutoresizingMaskIntoConstraints = false
        addSubview(chart)
        NSLayoutConstraint.activate([
            chart.leadingAnchor.constraint(equalTo: leadingAnchor),
            chart.trailingAnchor.constraint(equalTo: trailingAnchor),
            chart.topAnchor.constraint(equalTo: topAnchor, constant: inset),
            chart.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -inset),
        ])
    }

    /// 把「数据 + 语义色」翻译成声明（叠加模式固定 0…1 的纵轴口径在声明里）
    private func applySpec() {
        chart.spec = SystemChartDrawing.areaSpec(values: values,
                                                 overlayValues: overlayValues,
                                                 lineColor: lineColor,
                                                 overlayColor: overlayColor,
                                                 fixedMaximum: fixedMaximum,
                                                 gridColor: SystemPalette.grid)
    }
}
