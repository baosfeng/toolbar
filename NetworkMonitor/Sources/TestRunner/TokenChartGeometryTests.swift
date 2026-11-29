import Foundation
import NetworkMonitorUI

// MARK: - Token 主图刻度几何

/// 主图左侧刻度：4 条网格档位 + 0 / 中值 / 峰值三档文案（缩写跟随设置页「数值单位」）
func runTokenChartGeometryTests() {
    print("🧪 Testing Token 主图刻度（网格档位 / 三档位置 / 缩写文案）...")

    assertEqual(TokenChartGeometry.gridFractions, [0.25, 0.5, 0.75, 1.0], "4 条网格档位（改前口径）")
    // 改前刻度栏宽 = 最宽标签 + 5；基础层默认间隙 4，业务必须显式传 5 才不窄 1pt
    assertEqual(TokenChartGeometry.gutterPadding, 5, "刻度文字与绘图区间隙沿用改前的 5pt")

    let ticks = TokenChartGeometry.ticks(scale: 1000)
    assertEqual(ticks.count, 3, "三档刻度")
    assertEqual(ticks.map { $0.fraction }, [0, 0.5, 1], "位置自下而上：0 / 一半 / 顶端")
    assertEqual(ticks.map { $0.text }, ["0", "500", "1K"], "文案走缩写口径")

    // 奇数基准：中值下取整（与改前 `scale / 2` 的整数除法逐条一致）
    assertEqual(TokenChartGeometry.ticks(scale: 999).map { $0.text }, ["0", "499", "999"],
                "奇数基准中值下取整")
    // 非法基准（0）：夹到 1，避免归一化基准异常时整列刻度消失
    assertEqual(TokenChartGeometry.ticks(scale: 0).map { $0.text }, ["0", "0", "1"], "基准 0 夹到 1")

    print("✅ Token 主图刻度 works")
}
