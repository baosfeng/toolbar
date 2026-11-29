import AppKit
import NetworkMonitorDesign
import NetworkMonitorUI

// MARK: - 图表共用口径

/// 单核占用 — P 核在前、E 核在后，`isPerformance` 决定柱体 / 热力格配色
struct SystemCoreUsage: Equatable {
    /// 悬停气泡 / 热力格里显示的核号（如 "P1" / "E3"）
    let label: String
    /// 利用率 0...1
    let usage: Double
    /// 是否性能核（P 核）
    let isPerformance: Bool
}

/// 堆叠条的一段 —— 自绘卡片与 `SystemStackedBarView` 共用（视图侧用 typealias 保持同名）
struct SystemBarSegment: Equatable {
    /// 分段数值（与 total 同单位）
    let value: Double
    /// 分段颜色（语义色；传 .clear 表示该段留空）
    let color: NSColor
}

/// 图表共用 —— 采样清洗，以及「语义数据 + 主题色 → `ChartSpec`」的翻译
///
/// 本文件不拼 `NSBezierPath`：几何全来自 `ChartMath` + `ChartRenderer`，
/// 视图（经 `ChartView`）与自绘卡片拿的是同一份声明，不会画出两种图。
enum SystemChartDrawing {

    /// 采样窗口（与 1 秒采样 / 60 秒窗口一致）
    static let sampleLimit = 60

    /// 负载三线四周内缩（改造前 `insetBy(dx: 1, dy: 1)` 同口径；`.lines` 没有 plotInset 字段）
    /// 面积图不走这里：基础层的 `Style.plotInset` 已对 `.area` 生效，业务侧再加让位会内缩两次。

    static let loadPlotInset: CGFloat = 1

    /// 清洗采样：只保留最近 `sampleLimit` 个点，非有限值归零
    static func sanitized(_ values: [Double], limit: Int = sampleLimit) -> [Double] {
        values.suffix(max(2, limit)).map { $0.isFinite ? max(0, $0) : 0 }
    }

    // MARK: - 声明（语义数据 + 主题色 → ChartSpec）

    /// 迷你折线声明：同族纵向渐变面积 + 折线（空数据时由基础层贴一条轨道线）
    static func sparklineSpec(values: [Double], lineColor: NSColor,
                              fixedMaximum: Double?, fillsArea: Bool,
                              trackColor: NSColor) -> ChartSpec {
        var spec = ChartSpec(kind: .sparkline,
                             values: values,
                             maximum: fixedMaximum,
                             style: .init(line: lineColor,
                                          fill: fillsArea ? lineColor : nil,
                                          track: trackColor,
                                          lineWidth: 1.5,
                                          plotInset: 1))
        spec.sampleLimit = sampleLimit
        return spec
    }

    /// 面积图声明：叠加模式纵轴固定 0…1（带厚 = 真实占比），单序列自适应取峰值保形状
    ///
    /// 自适应纵轴会把 2% 的系统态在 20% 总量下画成 10% 画布高（看着占三分之一、卡面却写 15%），
    /// 图在说谎；百分比与画布高度必须一一对应，故叠加模式钉死 1.0。
    ///
    /// 改造前口径：参考线 0.25/0.5/0.75 实线 0.5pt（走 axis 声明）、折线 2pt、内缩 1pt、
    /// 叠加模式渐变比单序列更浓（0.30 → 0.03 而非 0.28 → 0.02）。
    static func areaSpec(values: [Double], overlayValues: [Double],
                         lineColor: NSColor, overlayColor: NSColor,
                         fixedMaximum: Double?, gridColor: NSColor) -> ChartSpec {
        // 两条序列等长才叠加：长度不等时基础层不画带，宁可少画也不错位成假曲线
        let isOverlay = !values.isEmpty && overlayValues.count == values.count
        var spec = ChartSpec(kind: .area,
                             values: values,
                             overlayValues: isOverlay ? overlayValues : [],
                             maximum: fixedMaximum ?? (isOverlay ? 1 : nil),
                             axis: ChartSpec.Axis(gridFractions: [0.25, 0.5, 0.75],
                                                  gridDash: [], gridWidth: 0.5),
                             style: .init(line: lineColor,
                                          fill: lineColor,
                                          overlay: isOverlay ? overlayColor : nil,
                                          grid: gridColor,
                                          lineWidth: 2,
                                          plotInset: 1,
                                          fillTopAlpha: isOverlay ? 0.30 : 0.28,
                                          fillBottomAlpha: isOverlay ? 0.03 : 0.02))
        spec.sampleLimit = sampleLimit
        return spec
    }

    /// 负载三线声明：15m 细虚线 / 5m 中实线 / 1m 粗实线（后者压在最上层）+ 核数参考虚线
    ///
    /// 参考虚线借 `axis.gridFractions` 的一条水平网格线；无数据时中线画成灰网格线兜底。
    static func loadSpec(short: [Double], medium: [Double], long: [Double],
                         coreCount: Int, axisMaximum: Double,
                         shortColor: NSColor, mediumColor: NSColor, longColor: NSColor,
                         referenceColor: NSColor, trackColor: NSColor) -> ChartSpec {
        let maximum = resolvedLoadMaximum(axisMaximum: axisMaximum,
                                          series: [short, medium, long])
        let hasData = short.count >= 2 || medium.count >= 2 || long.count >= 2
        let showsReference = hasData && coreCount > 0
        let fractions: [CGFloat] = hasData
            ? (showsReference ? [min(1, CGFloat(Double(coreCount) / maximum))] : [])
            : [0.5]
        let grid: NSColor? = hasData ? (showsReference ? referenceColor : nil) : trackColor
        return ChartSpec(kind: .lines,
                         values: [],
                         maximum: maximum,
                         lines: [
                            ChartSpec.Series(values: long, color: longColor,
                                             lineWidth: 1, dash: [3, 2], centered: false),
                            ChartSpec.Series(values: medium, color: mediumColor,
                                             lineWidth: 1.3, centered: false),
                            ChartSpec.Series(values: short, color: shortColor,
                                             lineWidth: 1.6, centered: false),
                         ],
                         axis: ChartSpec.Axis(gridFractions: fractions, ticks: [],
                                              minimumGutter: 0),
                         style: .init(line: .clear, grid: grid))
    }

    /// 负载纵轴上限：调用方给了就用，没给按三序列峰值兜底（避免 0 除法）
    static func resolvedLoadMaximum(axisMaximum: Double, series: [[Double]]) -> Double {
        if axisMaximum.isFinite, axisMaximum > 0 { return axisMaximum }
        let peak = series.flatMap { $0 }.filter { $0.isFinite }.max() ?? 0
        return max(peak, 0.000_001)
    }

    // MARK: - 绘制（AppKit 视图与自绘卡片同源）
    //
    // 首屏五卡整卡自绘后，图上内容（面积图 / 迷你折线 / 负载三线）仍须与二级详情页
    // 同名视图逐像素一致，故绘制只留一份：都走 `render`。

    /// 迷你折线：同族纵向渐变面积 + 折线（无数据时贴一条轨道线，避免整格空白）
    @MainActor
    static func drawSparkline(values: [Double], in rect: CGRect, lineColor: NSColor,
                              fixedMaximum: Double?, fillsArea: Bool, trackColor: NSColor) {
        let spec = sparklineSpec(values: values, lineColor: lineColor,
                                 fixedMaximum: fixedMaximum, fillsArea: fillsArea,
                                 trackColor: trackColor)
        render(spec, values: values, overlay: [], in: rect)
    }

    /// 面积图：三条参考线 + 同族渐变面积 + 折线；双序列时下层为「总量 − 叠加量」的带
    @MainActor
    static func drawAreaChart(values: [Double], overlayValues: [Double], in rect: CGRect,
                              lineColor: NSColor, overlayColor: NSColor,
                              fixedMaximum: Double?, gridColor: NSColor) {
        let spec = areaSpec(values: values, overlayValues: overlayValues,
                            lineColor: lineColor, overlayColor: overlayColor,
                            fixedMaximum: fixedMaximum, gridColor: gridColor)
        render(spec, values: values, overlay: overlayValues, in: rect)
    }

    /// 负载三线
    @MainActor
    static func drawLoadChart(short: [Double], medium: [Double], long: [Double],
                              coreCount: Int, axisMaximum: Double, in rect: CGRect,
                              shortColor: NSColor, mediumColor: NSColor, longColor: NSColor,
                              referenceColor: NSColor, trackColor: NSColor) {
        let spec = loadSpec(short: short, medium: medium, long: long,
                            coreCount: coreCount, axisMaximum: axisMaximum,
                            shortColor: shortColor, mediumColor: mediumColor,
                            longColor: longColor, referenceColor: referenceColor,
                            trackColor: trackColor)
        render(spec, values: [], overlay: [],
               in: rect.insetBy(dx: loadPlotInset, dy: loadPlotInset))
    }

    /// 叠加带填充 —— 下沿 `lower`、上沿 `upper` 之间实心填充
    ///
    /// 基础层的「带」只有一种表达（上沿 = 总量、下沿 = 总量 − 叠加值），故把下沿换算成
    /// 差值，几何仍由 `ChartMath.bandPoints` 统一算。
    @MainActor
    static func fillBand(lower: [Double], upper: [Double], in rect: CGRect,
                         maximum: Double, color: NSColor) {
        guard lower.count >= 2, lower.count == upper.count else { return }
        let band = zip(upper, lower).map { max(0, $0 - $1) }
        var spec = ChartSpec(kind: .area,
                             values: upper,
                             overlayValues: band,
                             maximum: maximum,
                             style: .init(line: .clear, overlay: color))
        spec.sampleLimit = max(2, upper.count)
        render(spec, values: upper, overlay: band, in: rect)
    }

    /// 单条折线（落点按时间轴均分，不按列中心）
    @MainActor
    static func strokeLine(values: [Double], in rect: CGRect, maximum: Double,
                           color: NSColor, width: CGFloat) {
        guard values.count >= 2 else { return }
        var spec = ChartSpec(kind: .lines,
                             values: [],
                             maximum: maximum,
                             lines: [ChartSpec.Series(values: values, color: color,
                                                      lineWidth: width, centered: false)],
                             style: .init(line: color))
        spec.sampleLimit = max(2, values.count)
        render(spec, values: [], overlay: [], in: rect)
    }

    /// 唯一绘制出口：清洗采样后交给 `ChartRenderer`（视图与卡片共用这一条路径）
    @MainActor
    private static func render(_ spec: ChartSpec, values: [Double],
                               overlay: [Double], in rect: CGRect) {
        guard rect.width > 0, rect.height > 0 else { return }
        ChartRenderer.draw(spec: spec,
                           values: ChartMath.sanitized(values, limit: spec.sampleLimit),
                           overlay: ChartMath.sanitized(overlay, limit: spec.sampleLimit),
                           in: rect, gutter: 0, hoveredIndex: nil)
    }

    /// 堆叠条：轨道底 + 按 total 归一的各段（段间留缝）+ 压力态内描边
    ///
    /// 改造前这段代码在 `SystemStackedBarView.draw` 里，且裁切没做 save/restore；
    /// 抽出来给卡片复用时必须成对（否则会把后续内容一起裁掉），视觉结果不变。
    @MainActor
    static func drawStackedBar(segments: [SystemBarSegment], total: Double,
                               pressureStroke: NSColor?, gapColor: NSColor, in rect: CGRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.addPath(DrawnInk.roundedPath(rect, radius: 2))
        ctx.clip()
        SystemPalette.track.setFill()
        rect.fill()

        let visible = segments.filter { $0.value.isFinite && $0.value > 0 }
        if total > 0, total.isFinite, !visible.isEmpty {
            let widths = SystemCardLayout.segmentWidths(values: visible.map { $0.value },
                                                       total: total, width: rect.width)
            var x = rect.minX
            for (index, segment) in visible.enumerated() {
                let width = widths[index]
                segment.color.setFill()
                CGRect(x: x, y: rect.minY, width: width, height: rect.height).fill()
                // 段间缝：在边界处压一条卡底色细线（首段左侧与末段右侧不画）
                if index < visible.count - 1 {
                    gapColor.setFill()
                    CGRect(x: x + width - Self.segmentGap, y: rect.minY,
                           width: Self.segmentGap, height: rect.height).fill()
                }
                x += width
            }
        }
        if let pressureStroke {
            let inner = rect.insetBy(dx: 0.5, dy: 0.5)
            let path = NSBezierPath(roundedRect: inner, xRadius: 2, yRadius: 2)
            path.lineWidth = 1
            pressureStroke.setStroke()
            path.stroke()
        }
        ctx.restoreGState()
    }

    /// 段间缝隙宽度
    static let segmentGap: CGFloat = 0.5

    /// 压力等级 → 堆叠条描边色（正常 / 未知不描边，语义与卡头圆点一致）
    @MainActor
    static func pressureStrokeColor(_ level: SystemPressureDotView.Level) -> NSColor? {
        switch level {
        case .warning: return SystemPalette.warn
        case .critical: return SystemPalette.danger
        case .normal, .unknown: return nil
        }
    }

    /// 悬停气泡：深底 + 反色文字，横向贴边钳制（纵向由调用方给定）
    @MainActor
    static func drawTooltip(_ text: String, centerX: CGFloat, topY: CGFloat, within bounds: NSRect) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: MenuPanelStyle.smallValueFont,
            .foregroundColor: NSColor.windowBackgroundColor,
        ]
        let size = (text as NSString).size(withAttributes: attributes)
        let padding: CGFloat = 4
        let width = size.width + padding * 2
        let height = size.height + 2
        let x = min(max(bounds.minX, centerX - width / 2), max(bounds.minX, bounds.maxX - width))
        let y = min(max(bounds.minY, topY), max(bounds.minY, bounds.maxY - height))
        let rect = NSRect(x: x, y: y, width: width, height: height)
        MenuPanelStyle.dynamicLabel(alpha: 0.92).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4).fill()
        (text as NSString).draw(at: NSPoint(x: rect.minX + padding, y: rect.minY + 1),
                                withAttributes: attributes)
    }
}
