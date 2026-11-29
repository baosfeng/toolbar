import CoreGraphics
import Foundation

// MARK: - 图表几何（纯逻辑，可被 TestRunner 直接断言）

/// 图表绘制口径 —— 所有图表的采样清洗、归一化、点位与柱布局都收在这一处
///
/// 为什么单独成层：每个页面原先各写一套（网络柱图、系统折线、系统面积、Token 柱图、
/// 额度柱图…），于是「最小可见高度」「空数据留白」「NaN 归零」这些口径逐页分叉。
/// 这里只做纯计算（不碰 AppKit、不画图），业务与 `ChartView` 共用同一份。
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
    public static func ratios(_ values: [Double], maximum: Double?) -> [CGFloat] {
        let scale = maximum ?? values.max() ?? 0
        guard scale > 0 else { return values.map { _ in 0 } }
        return values.map { CGFloat(min(1, max(0, $0 / scale))) }
    }

    /// 折线点位（flipped 坐标系：ratio 1 在上边，ratio 0 在下边）
    public static func linePoints(_ values: [Double], in rect: CGRect, maximum: Double?) -> [CGPoint] {
        guard values.count >= 2, rect.width > 0, rect.height > 0 else { return [] }
        let step = rect.width / CGFloat(values.count - 1)
        return ratios(values, maximum: maximum).enumerated().map { index, ratio in
            CGPoint(x: rect.minX + CGFloat(index) * step,
                    y: rect.minY + rect.height * (1 - ratio))
        }
    }

    /// 面积多边形（折线 + 底边闭合；少于 2 点返回空）
    public static func areaPoints(_ values: [Double], in rect: CGRect, maximum: Double?) -> [CGPoint] {
        let points = linePoints(values, in: rect, maximum: maximum)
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

    /// 柱布局：宽度按可用空间均分并受 maxWidth 限制，整组水平居中
    ///
    /// - Returns: 每根柱的矩形；柱高按各值归一化，最低 minVisible（有数据就看得见）
    public static func barRects(values: [Double],
                                in rect: CGRect,
                                maximum: Double?,
                                gap: CGFloat,
                                maxWidth: CGFloat,
                                minVisible: CGFloat = 2) -> [CGRect] {
        guard !values.isEmpty, rect.width > 0 else { return [] }
        let count = CGFloat(values.count)
        let usableGap = max(0, gap)
        let available = max(1, (rect.width - usableGap * (count - 1)) / count)
        let width = min(maxWidth, available)
        let groupWidth = width * count + usableGap * (count - 1)
        let leftInset = max(0, rect.minX + (rect.width - groupWidth) / 2)
        let ratios = self.ratios(values, maximum: maximum)
        return values.enumerated().map { index, _ in
            let height = max(minVisible, rect.height * ratios[index])
            return CGRect(x: leftInset + CGFloat(index) * (width + usableGap),
                          y: rect.maxY - height,
                          width: width,
                          height: height)
        }
    }

    /// 单柱命中测试：点在 rect 内时返回柱下标（悬停高亮与气泡共用）
    public static func barIndex(at point: CGPoint, values: [Double],
                                in rect: CGRect, maximum: Double?,
                                gap: CGFloat, maxWidth: CGFloat) -> Int? {
        let rects = barRects(values: values, in: rect, maximum: maximum,
                             gap: gap, maxWidth: maxWidth)
        return rects.firstIndex { rect in
            point.x >= rect.minX - gap / 2 && point.x <= rect.maxX + gap / 2
        }
    }
}
