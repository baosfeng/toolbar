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

    // 8. 绘图区让位：左侧刻度栏 + 上下标签行
    let box = CGRect(x: 0, y: 0, width: 200, height: 100)
    assertEqual(ChartMath.plotRect(in: box, gutter: 20, topRow: 16, bottomRow: 18),
                CGRect(x: 20, y: 16, width: 180, height: 66), "绘图区让出刻度栏与标签行")
    assertEqual(ChartMath.plotRect(in: box, gutter: -5, topRow: -1, bottomRow: -1), box,
                "负边距钳到 0")

    // 9. 全 0 序列：按显式比率贴中线（网络速率），否则贴底线
    assertEqual(ChartMath.ratios([0, 0], maximum: nil, zeroRatio: 0.5), [0.5, 0.5], "全 0 贴中线")
    assertEqual(ChartMath.ratios([0, 0], maximum: nil), [0, 0], "未指定时贴底线")

    // 10. 列中心折线：点落在每列正中（柱图折线不能与柱边错位）
    let centered = ChartMath.centeredLinePoints([0, 10], in: rect, maximum: 10)
    assertEqual(centered, [CGPoint(x: 25, y: 50), CGPoint(x: 75, y: 0)], "点落在列中心")
    assertEqual(ChartMath.centeredLinePoints([1], in: rect, maximum: 10).count, 1, "单列也出点")

    // 11. 堆叠分段：自下而上按值切段，共用归一化基准
    let stacks = ChartMath.stackRects(segments: [[2, 8], [10, 0]], in: barRect, maximum: 10)
    assertEqual(stacks.count, 2, "两根柱")
    assertEqual(stacks[0][0], CGRect(x: 0, y: 32, width: 100, height: 8), "第一段在下、高 8")
    assertEqual(stacks[0][1], CGRect(x: 0, y: 0, width: 100, height: 32), "第二段叠在上面")
    assertEqual(stacks[1][1].height, 0, "零值段高度为 0")
    assertEqual(ChartMath.stackRects(segments: [[1]], in: barRect, maximum: 0).first?.first?.height, 0,
                "上限为 0 时不除零")

    // 12. 多序列共用上限：对照态两条线必须同尺度
    assertEqual(ChartMath.seriesMaximum([[1, 2], [3]], fallback: nil), 3, "取所有序列峰值")
    assertEqual(ChartMath.seriesMaximum([[1, 2], [3]], fallback: 5), 5, "显式上限优先")
    assertEqual(ChartMath.seriesMaximum([[]], fallback: nil) == nil, true, "空序列无上限")

    // 13. 刻度纵坐标：flipped 下 fraction 0 在底、1 在顶，越界钳制
    assertEqual(ChartMath.axisTickY(fraction: 0, in: barRect), 40, "0 在基线")
    assertEqual(ChartMath.axisTickY(fraction: 1, in: barRect), 0, "1 在顶端")
    assertEqual(ChartMath.axisTickY(fraction: 0.5, in: barRect), 20, "0.5 在中线")
    assertEqual(ChartMath.axisTickY(fraction: 3, in: barRect), 0, "越界钳到顶端")

    // 14. 整列命中（点击选列）：点边界判给左列、出界返回 nil
    assertEqual(ChartMath.columnIndex(x: 0, in: barRect, count: 4), 0, "最左点 = 第 0 列")
    assertEqual(ChartMath.columnIndex(x: 40, in: barRect, count: 4), 1, "40pt 落在第 1 列")
    assertEqual(ChartMath.columnIndex(x: 100, in: barRect, count: 4), 3, "右边界钳到最后一列")
    assertEqual(ChartMath.columnIndex(x: -1, in: barRect, count: 4) == nil, true, "出界不命中")
    assertEqual(ChartMath.columnIndex(x: 50, in: barRect, count: 0) == nil, true, "零列不命中")

    // 15. 柱宽下限与零值不画（额度柱图口径）
    let dense = ChartMath.barRects(values: [0, 10], in: barRect, maximum: 10,
                                   gap: 2, maxWidth: 32, minWidth: 3, hidesZero: true)
    assertEqual(dense[0].height, 0, "零值柱不画")
    assertEqual(dense[1].width, 32, "宽裕时取上限")
    let narrow = ChartMath.barRects(values: Array(repeating: 1.0, count: 10),
                                    in: CGRect(x: 0, y: 0, width: 20, height: 40),
                                    maximum: nil, gap: 2, maxWidth: 32, minWidth: 3)
    assertEqual(narrow[0].width, 3, "挤不下时柱宽不低于下限")

    // 16. 额度柱图口径：7 根封顶不成胖方块、10 根均分填满（24h / 7d / 30d 三档柱数不同）
    let billingPlot = CGRect(x: 0, y: 0, width: 260, height: 76)
    let weekBars = ChartMath.barRects(values: Array(repeating: 10.0, count: 7), in: billingPlot,
                                      maximum: 10, gap: 2, maxWidth: 32, minWidth: 3, hidesZero: true)
    assertEqual(weekBars[0].width, 32, "7 根封顶在 32pt（均分 35.4pt 会成胖方块）")
    let weekSpan = weekBars[6].maxX - weekBars[0].minX
    assertEqual(abs(weekBars[0].minX - (billingPlot.width - weekSpan) / 2) < 0.001, true,
                "封顶后整组水平居中")
    let dayBars = ChartMath.barRects(values: Array(repeating: 10.0, count: 8), in: billingPlot,
                                     maximum: 10, gap: 2, maxWidth: 32, minWidth: 3, hidesZero: true)
    assertEqual(abs(dayBars[0].width - 30.75) < 0.001, true,
                "24h 8 根按可用宽均分（30.75pt，未触发上限）")
    assertEqual(abs(dayBars[7].maxX - billingPlot.maxX) < 0.001, true, "24h 8 根横向填满绘图区")
    let monthBars = ChartMath.barRects(values: Array(repeating: 10.0, count: 10), in: billingPlot,
                                       maximum: 10, gap: 2, maxWidth: 32, minWidth: 3, hidesZero: true)
    assertEqual(abs(monthBars[0].width - 24.2) < 0.001, true, "10 根按可用宽均分（24.2pt 仍可分辨）")
    assertEqual(abs(monthBars[9].maxX - billingPlot.maxX) < 0.001, true, "10 根横向填满绘图区")

    print("✅ ChartMath 图表几何 works")
}
