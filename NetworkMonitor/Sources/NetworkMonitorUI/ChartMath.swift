import CoreGraphics
import Foundation

// MARK: - 图表几何（纯逻辑，可被 TestRunner 直接断言）

/// 图表绘制口径 —— 所有图表的采样清洗、归一化、点位、柱布局与命中都收在这一处
///
/// 为什么单独成层：每个页面原先各写一套（网络柱图、系统折线、系统面积、Token 柱图、
/// 额度柱图…），于是「最小可见高度」「空数据留白」「NaN 归零」这些口径逐页分叉。
/// 这里只做纯计算（不碰 AppKit、不画图），业务与 ChartView 共用同一份。
public enum ChartMath {

    /// 清洗采样：只保留最近 limit 点、非有限值归零、负值归零
    ///
    /// - Parameters:
    ///   - values: 原始序列（时间正序：最早在前）
    ///   - limit: 最多保留的点数（至少 2，避免退化成单点）
    public static func sanitized(_ values: [Double], limit: Int = 60) -> [Double] {
        values.suffix(max(2, limit)).map { $0.isFinite ? max(0, $0) : 0 }
    }

    /// 归一化比率（0…1）：maximum 为 nil 或非正时按当前序列最大值自适应
    ///
    /// - Parameter zeroRatio: 全 0 序列贴的比率（网络速率折线贴中线 0.5；nil = 贴底线 0）
    public static func ratios(_ values: [Double],
                              maximum: Double?,
                              zeroRatio: CGFloat? = nil) -> [CGFloat] {
        let scale = maximum ?? values.max() ?? 0
        guard scale > 0 else { return values.map { _ in min(1, max(0, zeroRatio ?? 0)) } }
        return values.map { CGFloat(min(1, max(0, $0 / scale))) }
    }

    /// 绘图区（flipped 坐标系）：左侧让出刻度栏、上下让出标签行
    ///
    /// 柱顶数值行 / 柱底日期行 / 左侧刻度栏都是「图的边距」，必须由同一处算出，
    /// 否则柱、折线、悬停命中各算一套，鼠标会落在「看着在这根柱上、实际判给隔壁」。
    public static func plotRect(in rect: CGRect,
                                gutter: CGFloat,
                                topRow: CGFloat,
                                bottomRow: CGFloat) -> CGRect {
        let left = max(0, gutter)
        let top = max(0, topRow)
        let bottom = max(0, bottomRow)
        return CGRect(x: rect.minX + left,
                      y: rect.minY + top,
                      width: max(0, rect.width - left),
                      height: max(0, rect.height - top - bottom))
    }

    /// 折线点位（flipped 坐标系：ratio 1 在上边，ratio 0 在下边）
    public static func linePoints(_ values: [Double],
                                  in rect: CGRect,
                                  maximum: Double?,
                                  zeroRatio: CGFloat? = nil) -> [CGPoint] {
        guard values.count >= 2, rect.width > 0, rect.height > 0 else { return [] }
        let step = rect.width / CGFloat(values.count - 1)
        return ratios(values, maximum: maximum, zeroRatio: zeroRatio).enumerated().map { index, ratio in
            CGPoint(x: rect.minX + CGFloat(index) * step,
                    y: rect.minY + rect.height * (1 - ratio))
        }
    }

    /// 列中心折线点位 —— 柱图上的折线必须落在每根柱正中，不与柱边错位
    ///
    /// - Parameter gap: 柱间距。列中心 = (列宽 + 间距) 的步长，列宽 = (总宽 − 间隙 × (n−1)) ÷ n；
    ///   gap 为 0 时退化成「整宽均分」，与逐列居中的口径一致。
    public static func centeredLinePoints(_ values: [Double],
                                          in rect: CGRect,
                                          maximum: Double?,
                                          zeroRatio: CGFloat? = nil,
                                          gap: CGFloat = 0) -> [CGPoint] {
        guard !values.isEmpty, rect.width > 0, rect.height > 0 else { return [] }
        let step = (rect.width + max(0, gap)) / CGFloat(values.count)
        return ratios(values, maximum: maximum, zeroRatio: zeroRatio).enumerated().map { index, ratio in
            CGPoint(x: rect.minX + (CGFloat(index) + 0.5) * step,
                    y: rect.minY + rect.height * (1 - ratio))
        }
    }

    /// 面积多边形（折线 + 底边闭合；少于 2 点返回空）
    public static func areaPoints(_ values: [Double],
                                  in rect: CGRect,
                                  maximum: Double?,
                                  zeroRatio: CGFloat? = nil) -> [CGPoint] {
        let points = linePoints(values, in: rect, maximum: maximum, zeroRatio: zeroRatio)
        guard let first = points.first, let last = points.last else { return [] }
        return [CGPoint(x: first.x, y: rect.maxY)]
            + points
            + [CGPoint(x: last.x, y: rect.maxY)]
    }

    /// 叠加带点位：下沿 lower、上沿 upper，闭合成带（两条序列必须同长）
    public static func bandPoints(lower: [Double], upper: [Double],
                                  in rect: CGRect, maximum: Double?) -> [CGPoint] {
        guard lower.count >= 2, lower.count == upper.count else { return [] }
        let upperPoints = linePoints(upper, in: rect, maximum: maximum)
        let lowerPoints = linePoints(lower, in: rect, maximum: maximum)
        guard !upperPoints.isEmpty, !lowerPoints.isEmpty else { return [] }
        return upperPoints + lowerPoints.reversed()
    }

    /// 柱布局：宽度按可用空间均分并受 maxWidth / minWidth 限制，整组水平居中
    ///
    /// - Parameters:
    ///   - minVisible: 有数据就看得见的最小柱高
    ///   - minWidth: 桶数多时的柱宽下限（额度柱图 30 天 10 根仍要能分辨）
    ///   - hidesZero: 值为 0 的柱是否直接不画（额度柱图：0 就不画；网络页：留 2pt）
    /// - Returns: 每根柱的矩形；柱高按各值归一化，最低 minVisible
    public static func barRects(values: [Double],
                                in rect: CGRect,
                                maximum: Double?,
                                gap: CGFloat,
                                maxWidth: CGFloat,
                                minVisible: CGFloat = 2,
                                minWidth: CGFloat = 0,
                                hidesZero: Bool = false) -> [CGRect] {
        guard !values.isEmpty, rect.width > 0 else { return [] }
        let count = CGFloat(values.count)
        let usableGap = max(0, gap)
        let available = max(1, (rect.width - usableGap * (count - 1)) / count)
        let width = min(maxWidth, max(minWidth, available))
        let groupWidth = width * count + usableGap * (count - 1)
        let leftInset = max(0, rect.minX + (rect.width - groupWidth) / 2)
        let ratios = self.ratios(values, maximum: maximum)
        return values.enumerated().map { index, _ in
            let height = hidesZero && values[index] <= 0
                ? 0
                : max(minVisible, rect.height * ratios[index])
            return CGRect(x: leftInset + CGFloat(index) * (width + usableGap),
                          y: rect.maxY - height,
                          width: width,
                          height: height)
        }
    }

    /// 堆叠分段矩形：每根柱自下而上按值切段，共用同一个归一化基准
    ///
    /// 返回值的形状与 segments 一致（每根柱一段数组，自下而上），
    /// 段高为 0 的段也会返回（调用方跳过即可），总高 = 各段之和。
    public static func stackRects(segments: [[Double]],
                                  in rect: CGRect,
                                  maximum: Double?) -> [[CGRect]] {
        guard !segments.isEmpty, rect.width > 0, rect.height > 0 else { return [] }
        let scale = maximum ?? segments.flatMap { $0 }.max() ?? 0
        guard scale > 0 else {
            return segments.map { $0.map { _ in .zero } }
        }
        return segments.map { parts in
            var bottom = rect.maxY
            return parts.map { value in
                let ratio = CGFloat(min(1, max(0, value / scale)))
                let height = rect.height * ratio
                let segment = CGRect(x: rect.minX, y: bottom - height,
                                     width: rect.width, height: height)
                bottom -= height
                return segment
            }
        }
    }

    /// 多序列共用上限：显式上限优先，否则取所有序列峰值（对照态两条线必须同尺度）
    public static func seriesMaximum(_ series: [[Double]], fallback: Double? = nil) -> Double? {
        if let fallback { return fallback }
        return series.compactMap { $0.max() }.max()
    }

    /// 刻度 / 网格线纵坐标（flipped：fraction 0 在基线、1 在顶端）
    public static func axisTickY(fraction: CGFloat, in rect: CGRect) -> CGFloat {
        rect.maxY - rect.height * min(1, max(0, fraction))
    }

    /// 单柱命中测试：点在柱（含两侧半个间隙）内时返回柱下标（悬停高亮与气泡共用）
    public static func barIndex(at point: CGPoint,
                                values: [Double],
                                in rect: CGRect,
                                maximum: Double?,
                                gap: CGFloat,
                                maxWidth: CGFloat,
                                minWidth: CGFloat = 0,
                                hidesZero: Bool = false) -> Int? {
        let rects = barRects(values: values, in: rect, maximum: maximum,
                             gap: gap, maxWidth: maxWidth,
                             minWidth: minWidth, hidesZero: hidesZero)
        return rects.firstIndex { rect in
            point.x >= rect.minX - gap / 2 && point.x <= rect.maxX + gap / 2
        }
    }

    /// 整列命中（点击选列：列宽含间隙，点在列边界上判给左列）
    ///
    /// 与「柱体命中」分开：柱体命中用于悬停（按柱宽 + 半个间隙），
    /// 点击选列要覆盖整列，否则点柱子旁边的空白处会没反应。
    public static func columnIndex(x: CGFloat, in rect: CGRect, count: Int) -> Int? {
        guard count > 0, rect.width > 0, x >= rect.minX, x <= rect.maxX else { return nil }
        let ratio = min(0.9999, max(0, (x - rect.minX) / rect.width))
        return min(count - 1, Int(ratio * CGFloat(count)))
    }
}
