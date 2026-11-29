import CoreGraphics
import Foundation
import NetworkMonitorCore

// MARK: - Token 主图刻度几何（纯逻辑，可单测）

/// 主图左侧刻度口径 —— 网格档位与三档刻度文案
///
/// 存在理由：刻度的位置档位（4 条网格 / 0 / 中值 / 峰值）与文案（缩写跟设置页「数值单位」）
/// 都是读数口径，留在 App 可执行 target 里的视图上就一条都断言不了。抽成纯函数后
/// TestRunner 能直接验「三档是 0 / 一半 / 基准值」「奇数基准下取整」「文案走缩写」。
///
/// 与柱高同一归一化基准：刻度值 = 归一化基准按比例缩放，视图不能另算一套。
/// 量文字宽仍回视图层（UI 库不 import AppKit），这里只给「画哪几个值、写什么字」。
public enum TokenChartGeometry {

    /// 一档刻度：纵向位置（0 = 基线、1 = 顶端）+ 已格式化文案
    public struct Tick: Equatable {
        public let fraction: CGFloat
        public let text: String

        public init(fraction: CGFloat, text: String) {
            self.fraction = fraction
            self.text = text
        }
    }

    /// 刻度文字与绘图区之间的间隙
    ///
    /// 改前刻度栏宽 = 最长刻度标签宽 + 5（再与最小宽度取大）。基础层这个间隙默认 4pt，
    /// 由业务显式传值；这里传 5 才与改前逐 pt 对齐（否则刻度栏窄 1pt、轴标签行与柱子差 1pt）。
    public static let gutterPadding: CGFloat = 5

    /// 水平网格档位（自基线起算，1.0 = 峰值）
    ///
    /// 4 条与改前逐条一致：柱区约 92pt，间隔约 23pt，既不糊成一片也能读出中间量。
    public static let gridFractions: [CGFloat] = [0.25, 0.5, 0.75, 1.0]

    /// 三档刻度：0 / 中值 / 峰值（= 归一化基准）
    ///
    /// 中值走整数除法（奇数基准下取整），与改造前三档刻度的口径逐条一致；
    /// 基准夹到 ≥ 1，避免归一化基准异常时整列刻度和柱子一起消失。
    public static func ticks(scale: Int) -> [Tick] {
        let peak = max(scale, 1)
        return [Tick(fraction: 0, text: TokenFormatting.abbreviated(0)),
                Tick(fraction: 0.5, text: TokenFormatting.abbreviated(Double(peak / 2))),
                Tick(fraction: 1, text: TokenFormatting.abbreviated(Double(peak)))]
    }
}
