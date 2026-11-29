import AppKit
import NetworkMonitorUI

// MARK: - 图表绘制

/// 图表绘制实现 —— 几何全部来自 ChartMath，这里只负责把点连成路径并上色
///
/// 坐标系约定：调用方（ChartView）在 flipped 上下文里绘制，y 越小越靠上，
/// 因此 ChartMath 的点位可以直接连（ratio 1 → 上边）。
///
/// 分层：本文件只做「一种图怎么画」，不做缓存、不做动画、不读主题 ——
/// 缓存与动画在 ChartView，颜色与字体由业务经 ChartSpec.Style 传进来；
/// 刻度 / 柱标签 / 悬停气泡属于「图的注记」，在 ChartAnnotations。
@MainActor
package enum ChartRenderer {

    /// 画一张图（kind 决定形态；数据已由调用方清洗）
    package static func draw(kind: ChartSpec.Kind,
                             values: [Double],
                             overlay: [Double],
                             in rect: NSRect,
                             maximum: Double?,
                             highlightIndex: Int?,
                             barGap: CGFloat,
                             barMaxWidth: CGFloat,
                             style: ChartSpec.Style) {
        var spec = ChartSpec(kind: kind,
                             values: values,
                             overlayValues: overlay,
                             maximum: maximum,
                             highlightIndex: highlightIndex,
                             barGap: barGap,
                             barMaxWidth: barMaxWidth,
                             style: style,
                             animation: 0)
        spec.sampleLimit = max(2, values.count)
        draw(spec: spec, values: values, overlay: overlay, in: rect, gutter: 0, hoveredIndex: nil)
    }

    /// 按完整声明画一张图
    package static func draw(spec: ChartSpec,
                             values: [Double],
                             overlay: [Double],
                             in rect: NSRect,
                             gutter: CGFloat,
                             hoveredIndex: Int?) {
        let plot = ChartMath.plotRect(in: rect,
                                      gutter: gutter,
                                      topRow: spec.labels?.topHeight ?? 0,
                                      bottomRow: spec.labels?.bottomHeight ?? 0)
        guard plot.width > 0, plot.height > 0 else { return }
        switch spec.kind {
        case .sparkline:
            drawSparkline(spec: spec, values: values, in: rect)
        case .area:
            drawArea(spec: spec, values: values, overlay: overlay, in: rect)
        case .bars, .lines:
            ChartAnnotations.drawAxis(spec: spec, in: plot)
            if spec.kind == .bars {
                drawBaseline(spec: spec, in: plot)
                drawBars(spec: spec, values: values, in: plot, hoveredIndex: hoveredIndex)
            }
            drawLines(spec: spec, values: values, in: plot)
            ChartAnnotations.drawLabels(spec: spec, values: values, in: plot, hoveredIndex: hoveredIndex)
            ChartAnnotations.drawHover(spec: spec, values: values, in: plot, hoveredIndex: hoveredIndex)
        }
    }

    // MARK: 迷你折线

    private static func drawSparkline(spec: ChartSpec, values: [Double], in rect: NSRect) {
        // 空数据：补一条底线，避免「空图看着像坏了」
        guard values.count >= 2 else {
            if let track = spec.style.track {
                track.setFill()
                CGRect(x: rect.minX, y: rect.maxY - 1, width: rect.width, height: 1).fill()
            }
            return
        }
        // 内缩：线宽 1.5 时贴边不裁掉半个像素
        let inner = rect.insetBy(dx: spec.style.plotInset, dy: spec.style.plotInset)
        guard inner.width > 0, inner.height > 0 else { return }
        let points = ChartMath.linePoints(values, in: inner, maximum: spec.maximum,
                                          zeroRatio: spec.zeroRatio)
        guard points.count >= 2 else { return }
        if let fill = spec.style.fill {
            fillArea(ChartMath.areaPoints(values, in: inner, maximum: spec.maximum,
                                          zeroRatio: spec.zeroRatio),
                     fill: fill, rect: inner, gradient: true)
        }
        stroke(points, color: spec.style.line, width: spec.style.lineWidth, dash: [])
    }

    // MARK: 面积

    private static func drawArea(spec: ChartSpec, values: [Double], overlay: [Double], in rect: NSRect) {
        // 参考线走同一套 axis 声明（档位 / 实虚 / 线宽都由业务给）：面积图的 0.25·0.5·0.75 三条实线
        // 与柱图网格是同一件事，不再各画一份
        if spec.axis != nil {
            ChartAnnotations.drawAxis(spec: spec, in: rect)
        }
        // 上下内缩 1pt：面积与折线贴边时半个像素不被裁（与改造前 insetBy(dy:) 同口径）
        let inset = spec.style.plotInset
        let inner = CGRect(x: rect.minX, y: rect.minY + inset,
                           width: rect.width, height: max(0, rect.height - inset * 2))
        guard inner.height > 0 else { return }
        let area = ChartMath.areaPoints(values, in: inner, maximum: spec.maximum)
        if let fill = spec.style.fill {
            fillArea(area, fill: fill, rect: inner, gradient: true,
                     topAlpha: spec.style.fillTopAlpha, bottomAlpha: spec.style.fillBottomAlpha)
        }
        // 叠加带：上沿 = values、下沿 = values - overlay（CPU 系统态叠在用户态之上）
        if overlay.count == values.count, !overlay.isEmpty {
            let lower = zip(values, overlay).map { max(0, $0 - $1) }
            let band = ChartMath.bandPoints(lower: lower, upper: values, in: inner, maximum: spec.maximum)
            fillArea(band, fill: spec.style.overlay ?? .clear, rect: inner)
        }
        let points = ChartMath.linePoints(values, in: inner, maximum: spec.maximum)
        guard points.count >= 2 else { return }
        stroke(points, color: spec.style.line, width: spec.style.lineWidth, dash: [])
    }

    /// 面积填充：渐变档沿用面板既有口径（顶部 0.28 → 底部 0.02，自上而下淡出），否则纯色
    ///
    /// 用 CG 渐变而不是 NSGradient.draw(in:angle:)：后者在 flipped 上下文里方向随实现细节，
    /// 同一份代码在两张卡上可能一正一反；这里显式给起止点，方向由调用方的坐标系决定。
    private static func fillArea(_ points: [CGPoint], fill: NSColor, rect: NSRect,
                                 gradient: Bool = false,
                                 topAlpha: CGFloat = 0.28,
                                 bottomAlpha: CGFloat = 0.02) {
        guard points.count >= 3 else { return }
        let path = polygon(points)
        guard gradient,
              let context = NSGraphicsContext.current?.cgContext,
              let base = fill.usingColorSpace(.sRGB) else {
            fill.setFill()
            path.fill()
            return
        }
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let colors = [base.withAlphaComponent(topAlpha).cgColor,
                      base.withAlphaComponent(bottomAlpha).cgColor] as CFArray
        guard let gradientFill = CGGradient(colorsSpace: space, colors: colors,
                                            locations: [0, 1]) else {
            fill.setFill()
            path.fill()
            return
        }
        context.saveGState()
        path.addClip()
        context.drawLinearGradient(gradientFill,
                                   start: CGPoint(x: rect.minX, y: rect.minY),
                                   end: CGPoint(x: rect.minX, y: rect.maxY),
                                   options: [])
        context.restoreGState()
    }

    private static func polygon(_ points: [CGPoint]) -> NSBezierPath {
        let path = NSBezierPath()
        guard let first = points.first else { return path }
        path.move(to: first)
        for point in points.dropFirst() { path.line(to: point) }
        path.close()
        return path
    }

    /// 折线：可选虚线（空数组 = 实线）；端点与拐角一律圆角，柱图上的细线才不毛糙
    private static func stroke(_ points: [CGPoint], color: NSColor,
                               width: CGFloat, dash: [CGFloat]) {
        guard let first = points.first, points.count >= 2 else { return }
        let path = NSBezierPath()
        path.lineJoinStyle = .round
        path.lineCapStyle = .round
        path.move(to: first)
        for point in points.dropFirst() { path.line(to: point) }
        path.lineWidth = width
        if !dash.isEmpty {
            path.setLineDash(dash, count: dash.count, phase: 0)
        }
        color.setStroke()
        path.stroke()
    }

    // MARK: 柱

    private static func drawBars(spec: ChartSpec, values: [Double], in plot: NSRect,
                                 hoveredIndex: Int?) {
        let rects = ChartMath.barRects(values: values, in: plot, maximum: spec.maximum,
                                       gap: spec.barGap, maxWidth: spec.barMaxWidth,
                                       minVisible: spec.barMinHeight,
                                       minWidth: spec.barMinWidth,
                                       hidesZero: spec.hidesZeroBars)
        for (index, rect) in rects.enumerated() {
            let column = CGRect(x: rect.minX, y: plot.minY,
                                width: rect.width, height: plot.height)
            let alpha = dimAlpha(spec, index: index, hovered: hoveredIndex)
            if !spec.stacks.isEmpty, index < spec.stacks.count {
                drawStack(spec: spec, parts: spec.stacks[index], in: column,
                          maximum: spec.maximum, alpha: alpha)
                continue
            }
            if let track = spec.style.barTrack {
                fillRounded(column, radius: spec.style.barCorner, color: track)
            }
            guard rect.height > 0 else { continue }
            let color = barColor(spec, index: index, hovered: hoveredIndex)
            fillRounded(rect, radius: spec.style.barCorner,
                        color: dimmed(color, alpha: alpha))
        }
    }

    /// 堆叠柱：先铺圆角轨道，再自下而上叠分段（分段直角，叠在圆角轨道里）
    private static func drawStack(spec: ChartSpec, parts: [Double], in column: NSRect,
                                  maximum: Double?, alpha: CGFloat) {
        if let track = spec.style.barTrack {
            fillRounded(column, radius: spec.style.barCorner, color: track)
        }
        let rects = ChartMath.stackRects(segments: [parts], in: column, maximum: maximum)
        guard let segments = rects.first else { return }
        for (index, segment) in segments.enumerated() {
            guard segment.height > 0 else { continue }
            let color = index < spec.stackColors.count ? spec.stackColors[index] : spec.style.bar
            fillRounded(segment, radius: 0, color: dimmed(color, alpha: alpha))
        }
    }

    /// 压暗：在柱子自身透明度上再乘一档
    ///
    /// 不能直接 withAlphaComponent(alpha)：柱色本身带透明度（网络页普通柱是 24% 前景色），
    /// 那样会被重置成完全不透明，一排柱子直接变实色。
    private static func dimmed(_ color: NSColor, alpha: CGFloat) -> NSColor {
        alpha >= 1 ? color : color.withAlphaComponent(color.alphaComponent * alpha)
    }

    private static func fillRounded(_ rect: CGRect, radius: CGFloat, color: NSColor) {
        guard rect.width > 0, rect.height > 0 else { return }
        color.setFill()
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
    }

    /// 单柱颜色：悬停气泡态用高亮色，否则逐柱色优先、再看高亮下标、最后回落普通柱色
    private static func barColor(_ spec: ChartSpec, index: Int, hovered: Int?) -> NSColor {
        if case .bubble = spec.hover?.visual, index == hovered {
            return spec.style.barHighlight
        }
        if let colors = spec.barColors, index < colors.count {
            return colors[index]
        }
        return index == spec.highlightIndex ? spec.style.barHighlight : spec.style.bar
    }

    /// 压暗悬停：只有「当前桶或悬停列」满色，其余按 restingAlpha
    private static func dimAlpha(_ spec: ChartSpec, index: Int, hovered: Int?) -> CGFloat {
        guard case .dim(let resting) = spec.hover?.visual else { return 1 }
        return index == spec.highlightIndex || index == hovered ? 1 : resting
    }

    // MARK: 附加折线

    private static func drawLines(spec: ChartSpec, values: [Double], in plot: NSRect) {
        guard !spec.lines.isEmpty else { return }
        let shared = ChartMath.seriesMaximum(spec.lines.map { $0.values },
                                             fallback: spec.maximum ?? values.max())
        for line in spec.lines {
            let inner = CGRect(x: plot.minX, y: plot.minY + line.inset,
                               width: plot.width, height: max(0, plot.height - line.inset * 2))
            let maximum = line.maximum ?? shared
            // 列中心折线按「列宽 + 间隙」步长排，才与柱中心严格对齐（24 桶时差约 2pt）
            let points = line.centered
                ? ChartMath.centeredLinePoints(line.values, in: inner, maximum: maximum, gap: spec.barGap)
                : ChartMath.linePoints(line.values, in: inner, maximum: maximum)
            stroke(points, color: line.color, width: line.lineWidth, dash: line.dash)
        }
    }

    // MARK: 基线与面积网格

    /// 基线（1pt 实线）—— 没有它柱就是悬空的色块，这正是「不像柱状图」的主因
    private static func drawBaseline(spec: ChartSpec, in plot: NSRect) {
        guard let baseline = spec.style.baseline else { return }
        baseline.setFill()
        CGRect(x: plot.minX, y: plot.maxY - spec.style.baselineHeight,
               width: plot.width, height: spec.style.baselineHeight).fill()
    }

}
