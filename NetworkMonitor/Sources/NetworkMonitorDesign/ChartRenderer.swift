import AppKit
import NetworkMonitorUI

// MARK: - 图表绘制

/// 图表绘制实现 —— 几何全部来自 `ChartMath`，这里只负责把点连成路径并上色
///
/// 坐标系约定：调用方（`ChartView`）在 flipped 上下文里绘制，y 越小越靠上，
/// 因此 `ChartMath` 的点位可以直接连（ratio 1 → 上边）。
@MainActor
public enum ChartRenderer {

    /// 画一张图（kind 决定形态；数据已由调用方清洗）
    public static func draw(kind: ChartSpec.Kind,
                            values: [Double],
                            overlay: [Double],
                            in rect: NSRect,
                            maximum: Double?,
                            highlightIndex: Int?,
                            barGap: CGFloat,
                            barMaxWidth: CGFloat,
                            style: ChartSpec.Style) {
        switch kind {
        case .sparkline:
            drawSparkline(values: values, in: rect, maximum: maximum, style: style)
        case .area:
            drawArea(values: values, overlay: overlay, in: rect, maximum: maximum, style: style)
        case .bars:
            drawBars(values: values, in: rect, maximum: maximum,
                     highlightIndex: highlightIndex,
                     barGap: barGap, barMaxWidth: barMaxWidth, style: style)
        }
    }

    // MARK: 折线 / 面积

    private static func drawSparkline(values: [Double], in rect: NSRect,
                                      maximum: Double?, style: ChartSpec.Style) {
        // 空数据：补一条底线，避免「空图看着像坏了」
        guard values.count >= 2 else {
            if let track = style.track {
                track.setFill()
                CGRect(x: rect.minX, y: rect.maxY - 1, width: rect.width, height: 1).fill()
            }
            return
        }
        // 内缩 1pt：线宽 1.5 时贴边不裁掉半个像素
        let inner = rect.insetBy(dx: 1, dy: 1)
        guard inner.width > 0, inner.height > 0 else { return }
        let points = ChartMath.linePoints(values, in: inner, maximum: maximum)
        guard points.count >= 2 else { return }
        if let fill = style.fill {
            fillArea(ChartMath.areaPoints(values, in: inner, maximum: maximum),
                     fill: fill, rect: inner, gradient: true)
        }
        let path = NSBezierPath()
        path.lineJoinStyle = .round
        path.lineCapStyle = .round
        path.move(to: points[0])
        for point in points.dropFirst() { path.line(to: point) }
        path.lineWidth = style.lineWidth
        style.line.setStroke()
        path.stroke()
    }

    private static func drawArea(values: [Double], overlay: [Double], in rect: NSRect,
                                 maximum: Double?, style: ChartSpec.Style) {
        drawGrid(in: rect, color: style.grid)
        let area = ChartMath.areaPoints(values, in: rect, maximum: maximum)
        if let fill = style.fill {
            fillArea(area, fill: fill, rect: rect, gradient: true)
        }
        // 叠加带：上沿 = values、下沿 = values - overlay（CPU 系统态叠在用户态之上）
        if overlay.count == values.count, !overlay.isEmpty {
            let lower = zip(values, overlay).map { max(0, $0 - $1) }
            let band = ChartMath.bandPoints(lower: lower, upper: values, in: rect, maximum: maximum)
            fillArea(band, fill: style.overlay ?? .clear, rect: rect)
        }
        let points = ChartMath.linePoints(values, in: rect, maximum: maximum)
        guard points.count >= 2 else { return }
        let path = NSBezierPath()
        path.lineJoinStyle = .round
        path.lineCapStyle = .round
        path.move(to: points[0])
        for point in points.dropFirst() { path.line(to: point) }
        path.lineWidth = style.lineWidth
        style.line.setStroke()
        path.stroke()
    }

    /// 面积填充：渐变档沿用面板既有口径（顶部 0.28 → 底部 0.02，自上而下淡出），否则纯色
    ///
    /// 用 CG 渐变而不是 `NSGradient.draw(in:angle:)`：后者在 flipped 上下文里方向随实现细节，
    /// 同一份代码在两张卡上可能一正一反；这里显式给起止点，方向由调用方的坐标系决定。
    private static func fillArea(_ points: [CGPoint], fill: NSColor, rect: NSRect,
                                 gradient: Bool = false) {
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
        let colors = [base.withAlphaComponent(0.28).cgColor,
                      base.withAlphaComponent(0.02).cgColor] as CFArray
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

    // MARK: 柱

    private static func drawBars(values: [Double], in rect: NSRect, maximum: Double?,
                                 highlightIndex: Int?,
                                 barGap: CGFloat, barMaxWidth: CGFloat,
                                 style: ChartSpec.Style) {
        let rects = ChartMath.barRects(values: values, in: rect, maximum: maximum,
                                       gap: barGap, maxWidth: barMaxWidth)
        for (index, bar) in rects.enumerated() {
            let color = index == highlightIndex ? style.barHighlight : style.bar
            color.setFill()
            NSBezierPath(roundedRect: bar,
                         xRadius: style.barCorner,
                         yRadius: style.barCorner).fill()
        }
    }

    // MARK: 网格

    /// 三条水平参考线（上 / 中 / 下边的内缩线，只在面积图用）
    private static func drawGrid(in rect: NSRect, color: NSColor?) {
        guard let color else { return }
        color.setStroke()
        for ratio in [0.0, 0.5, 1.0] {
            let y = rect.minY + rect.height * CGFloat(ratio)
            let line = NSBezierPath()
            line.move(to: CGPoint(x: rect.minX, y: y))
            line.line(to: CGPoint(x: rect.maxX, y: y))
            line.lineWidth = 0.5
            line.setLineDash([2, 3], count: 2, phase: 0)
            line.stroke()
        }
    }
}
