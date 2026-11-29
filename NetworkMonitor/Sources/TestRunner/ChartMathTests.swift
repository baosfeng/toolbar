import CoreGraphics
import NetworkMonitorUI

// MARK: - 图表几何（ChartMath）

/// ChartMath 断言 —— 清洗 / 归一化 / 点位 / 柱布局 / 命中
///
/// 这些口径原先散在各页的 draw 里（各写一遍「空数据留白」「最小可见高度」），
/// 收进 ChartMath 后在这里统一钉死边界。
func runChartMathTests() {
    print("\n🧪 Testing ChartMath...")

    // 1. 清洗：截断到最近 limit 点、非有限值归零、负值归零
    assertEqual(ChartMath.sanitized([1, 2, 3, 4, 5], limit: 3), [3, 4, 5], "只保留最近 limit 点")
    assertEqual(ChartMath.sanitized([1, .nan, .infinity, -2], limit: 60), [1, 0, 0, 0], "NaN/∞/负值归零")
    assertEqual(ChartMath.sanitized([1], limit: 60), [1], "单点原样保留")
    assertEqual(ChartMath.sanitized([], limit: 60), [], "空序列不变")

    // 2. 归一化：nil 自适应、0 上限全零、越界钳制
    assertEqual(ChartMath.ratios([2, 4], maximum: nil), [0.5, 1.0], "maximum=nil 按序列最大值自适应")
    assertEqual(ChartMath.ratios([5, 10], maximum: 0), [0, 0], "上限为 0 时不除零")
    assertEqual(ChartMath.ratios([5, 10], maximum: 5), [1.0, 1.0], "超出上限钳到 1")
    assertEqual(ChartMath.ratios([-3], maximum: 10), [0], "负值比率钳到 0")

    // 3. 折线点位：少于 2 点返回空；flipped 下 ratio 1 在上边
    let rect = CGRect(x: 0, y: 0, width: 100, height: 50)
    assertEqual(ChartMath.linePoints([1], in: rect, maximum: nil).count, 0, "单点不画折线")
    let points = ChartMath.linePoints([0, 10], in: rect, maximum: 10)
    assertEqual(points.count, 2, "两点一条线")
    assertEqual(points[0], CGPoint(x: 0, y: 50), "ratio 0 在下边")
    assertEqual(points[1], CGPoint(x: 100, y: 0), "ratio 1 在上边")

    // 4. 面积多边形：首尾贴底边闭合
    let area = ChartMath.areaPoints([0, 10], in: rect, maximum: 10)
    assertEqual(area.count, 4, "两点面积 = 底边起 + 两点 + 底边收")
    assertEqual(area.first, CGPoint(x: 0, y: 50), "面积起点在底边")
    assertEqual(area.last, CGPoint(x: 100, y: 50), "面积终点在底边")

    // 5. 叠加带：两条序列必须同长，否则不画（避免错位成假曲线）
    assertEqual(ChartMath.bandPoints(lower: [0, 0], upper: [1], in: rect, maximum: 1).count, 0,
                "长度不等时退化为不画")
    assertEqual(ChartMath.bandPoints(lower: [0, 0], upper: [1, 1], in: rect, maximum: 1).count, 4,
                "等长时上沿 + 下沿闭合")

    // 6. 柱布局：整组居中、宽度受上限约束、有数据就有最小可见高度
    let barRect = CGRect(x: 0, y: 0, width: 100, height: 40)
    let bars = ChartMath.barRects(values: [0, 10], in: barRect, maximum: 10,
                                  gap: 8, maxWidth: 44)
    assertEqual(bars.count, 2, "两根柱")
    assertEqual(bars[0].height, 2, "零值柱保留最小可见高度")
    assertEqual(bars[1].height, 40, "满值柱占满高度")
    let groupWidth = bars[0].width * 2 + 8
    assertEqual(abs(bars[0].minX - (100 - groupWidth) / 2) < 0.01, true, "整组水平居中")
    assertEqual(bars[0].width <= 44, true, "柱宽不超过上限")

    // 7. 命中：落在柱间距里也能判定到相邻柱
    let hit = ChartMath.barIndex(at: CGPoint(x: bars[0].midX, y: 20), values: [0, 10],
                                 in: barRect, maximum: 10, gap: 8, maxWidth: 44)
    assertEqual(hit, 0, "柱中心命中第 0 根")
    let inside = ChartMath.barIndex(at: CGPoint(x: bars[1].midX, y: 20), values: [0, 10],
                                    in: barRect, maximum: 10, gap: 8, maxWidth: 44)
    assertEqual(inside, 1, "第二根柱中心命中第 1 根")
    let outside = ChartMath.barIndex(at: CGPoint(x: barRect.minX - 10, y: 20), values: [0, 10],
                                     in: barRect, maximum: 10, gap: 8, maxWidth: 44)
    assertEqual(outside == nil, true, "柱组外不命中")

    print("✅ ChartMath 图表几何 works")
}
