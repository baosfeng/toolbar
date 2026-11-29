import AppKit
import NetworkMonitorUI

// MARK: - 图表注记（刻度 / 柱标签 / 悬停视觉）

/// 图上的「注记」层 —— 左侧刻度与网格、柱顶柱底标签、悬停描边与气泡
///
/// 为什么与 ChartRenderer 分开：这三个都是「相对数据的位置画文字 / 描边」，
/// 与路径和上色是两件事；且它们统一依赖 ChartMath.barRects 的列布局，
/// 合在一个文件里会把柱体绘制与命中口径混在一起（单文件体积也会超限）。
@MainActor
package enum ChartAnnotations {

    // MARK: 刻度与网格

    static func drawAxis(spec: ChartSpec, in plot: NSRect) {
        guard let axis = spec.axis else { return }
        if let grid = spec.style.grid, !axis.gridFractions.isEmpty {
            let path = NSBezierPath()
            for fraction in axis.gridFractions {
                let y = ChartMath.axisTickY(fraction: fraction, in: plot)
                path.move(to: NSPoint(x: plot.minX, y: y))
                path.line(to: NSPoint(x: plot.maxX, y: y))
            }
            path.lineWidth = axis.gridWidth
            if !axis.gridDash.isEmpty {
                path.setLineDash(axis.gridDash, count: axis.gridDash.count, phase: 0)
            }
            grid.setStroke()
            path.stroke()
        }
        guard !axis.ticks.isEmpty, let color = spec.style.axisText else { return }
        let font = axisFont(spec)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        for tick in axis.ticks where !tick.text.isEmpty {
            let text = tick.text as NSString
            let size = text.size(withAttributes: attributes)
            // 上下都夹进绘图区：顶档越出会压住卡头那行说明；右对齐贴绘图区左边
            let centered = ChartMath.axisTickY(fraction: tick.fraction, in: plot) - size.height / 2
            let y = min(max(0, centered), max(0, plot.maxY - size.height - 1.5))
            let x = max(0, plot.minX - 4 - size.width)
            text.draw(at: NSPoint(x: x, y: y), withAttributes: attributes)
        }
    }

    // MARK: 柱顶 / 柱底标签

    static func drawLabels(spec: ChartSpec, values: [Double], in plot: NSRect, hoveredIndex: Int?) {
        guard let labels = spec.labels else { return }
        guard !labels.top.isEmpty || !labels.bottom.isEmpty else { return }
        let font = spec.style.labelFont ?? .monospacedDigitSystemFont(ofSize: 9, weight: .regular)
        let topBase = labels.topColor ?? spec.style.labelColor ?? .tertiaryLabelColor
        let bottomBase = labels.bottomColor ?? spec.style.labelColor ?? .secondaryLabelColor
        let highlight = spec.style.labelHighlight ?? .controlAccentColor
        let rects = columns(spec: spec, values: values, in: plot)
        let topHeight = labels.topHeight
        let bottomHeight = labels.bottomHeight
        let topY = max(0, plot.minY - topHeight)
        let textHeight = measuredHeight(font)

        for (index, rect) in rects.enumerated() {
            let isHot = index == hoveredIndex || index == spec.highlightIndex
            let topAttributes: [NSAttributedString.Key: Any] = [
                .font: font, .foregroundColor: isHot ? highlight : topBase,
            ]
            let bottomAttributes: [NSAttributedString.Key: Any] = [
                .font: font, .foregroundColor: isHot ? highlight : bottomBase,
            ]
            if index < labels.top.count, !labels.top[index].isEmpty {
                drawCentered(labels.top[index], attributes: topAttributes,
                             centerX: rect.midX, top: topY, boundsWidth: plot.width)
            }
            if index < labels.bottom.count, !labels.bottom[index].isEmpty {
                let top = plot.maxY + max(0, (bottomHeight - textHeight) / 2)
                drawCentered(labels.bottom[index], attributes: bottomAttributes,
                             centerX: rect.midX, top: top, boundsWidth: plot.width)
            }
        }
    }

    // MARK: 悬停视觉

    static func drawHover(spec: ChartSpec, values: [Double], in plot: NSRect, hoveredIndex: Int?) {
        guard let hoveredIndex, hoveredIndex >= 0, hoveredIndex < values.count,
              let hover = spec.hover else { return }
        switch hover.visual {
        case .none, .dim:
            return
        case .outline(let color):
            let column = columnRect(spec: spec, values: values, index: hoveredIndex, in: plot)
            guard column.width > 0 else { return }
            // 只用一个视觉信号——不叠色、不改透明度，主题换了也不用重调
            color.setStroke()
            let outline = NSBezierPath(roundedRect: column.insetBy(dx: 0.5, dy: 0.5),
                                       xRadius: 2, yRadius: 2)
            outline.lineWidth = 1
            outline.stroke()
        case .bubble(let background, let textColor):
            guard hoveredIndex < hover.tooltips.count else { return }
            let text = hover.tooltips[hoveredIndex]
            guard !text.isEmpty else { return }
            let bar = barRect(spec: spec, values: values, index: hoveredIndex, in: plot)
            guard bar.width > 0 else { return }
            drawBubble(text, background: background, textColor: textColor,
                       centerX: bar.midX, above: bar.minY, boundsWidth: plot.width,
                       font: spec.style.labelFont)
        }
    }

    // MARK: 共用

    /// 整列矩形（悬停描边用：零值柱也要能悬停到，否则「鼠标放上去没反应」）
    private static func columnRect(spec: ChartSpec, values: [Double], index: Int, in plot: NSRect) -> NSRect {
        let rects = columns(spec: spec, values: values, in: plot)
        guard index < rects.count else { return .zero }
        let rect = rects[index]
        return NSRect(x: rect.minX, y: plot.minY,
                      width: rect.width, height: plot.height)
    }

    /// 实际柱体矩形（悬停气泡贴在柱顶上方，不能贴在绘图区顶端）
    private static func barRect(spec: ChartSpec, values: [Double], index: Int, in plot: NSRect) -> NSRect {
        let rects = columns(spec: spec, values: values, in: plot)
        guard index < rects.count else { return .zero }
        return rects[index]
    }

    private static func columns(spec: ChartSpec, values: [Double], in plot: NSRect) -> [NSRect] {
        ChartMath.barRects(values: values, in: plot, maximum: spec.maximum,
                           gap: spec.barGap, maxWidth: spec.barMaxWidth,
                           minVisible: spec.barMinHeight,
                           minWidth: spec.barMinWidth,
                           hidesZero: spec.hidesZeroBars)
    }

    private static func axisFont(_ spec: ChartSpec) -> NSFont {
        spec.style.axisFont ?? .monospacedDigitSystemFont(ofSize: 9, weight: .regular)
    }

    private static func drawCentered(_ text: String, attributes: [NSAttributedString.Key: Any],
                                     centerX: CGFloat, top: CGFloat, boundsWidth: CGFloat) {
        let string = text as NSString
        let size = string.size(withAttributes: attributes)
        // 贴边钳制：最右桶的文案不会被画布裁掉
        let x = min(max(0, centerX - size.width / 2), max(0, boundsWidth - size.width))
        string.draw(at: NSPoint(x: x, y: top), withAttributes: attributes)
    }

    /// 悬停气泡：深色底 + 反色文字，贴边自动钳制，画在最上层
    private static func drawBubble(_ text: String, background: NSColor, textColor: NSColor?,
                                   centerX: CGFloat, above barTop: CGFloat,
                                   boundsWidth: CGFloat, font: NSFont?) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font ?? .monospacedDigitSystemFont(ofSize: 9, weight: .regular),
            .foregroundColor: textColor ?? .windowBackgroundColor,
        ]
        let size = (text as NSString).size(withAttributes: attributes)
        let padding: CGFloat = 4
        let width = size.width + padding * 2
        let height = size.height + 2
        let x = min(max(0, centerX - width / 2), max(0, boundsWidth - width))
        let y = max(0, barTop - height - 4)
        let rect = NSRect(x: x, y: y, width: width, height: height)
        background.setFill()
        NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4).fill()
        (text as NSString).draw(at: NSPoint(x: rect.minX + padding, y: rect.minY + 1),
                                withAttributes: attributes)
    }

    private static func measuredHeight(_ font: NSFont) -> CGFloat {
        ("0" as NSString).size(withAttributes: [.font: font]).height
    }
}
