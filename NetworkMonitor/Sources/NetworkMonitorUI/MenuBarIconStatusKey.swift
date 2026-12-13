import Foundation

// MARK: - 菜单栏自绘图像签名

/// 状态栏自绘图像的输入签名 —— 「要不要重建这张图」的唯一判据
///
/// 两条边界都必须守住：
/// - 漏掉某个影响像素的输入 → 数字变了但图不刷新（看得见的错）；
/// - 多算不影响像素的输入（如时间戳）→ 每秒重建，SF Symbol attachment 堆在 malloc 池里
///   （看不见的错：内存随运行时长缓慢上涨）。
///
/// 纯函数放 UI 库，TestRunner 能直接断言这两条边界。
public enum MenuBarIconStatusKey {

    /// 一段指标 — 与渲染层同形（指标 id + 已格式化文本）
    public struct Segment: Equatable, Sendable {
        public let metricID: String
        public let text: String

        public init(metricID: String, text: String) {
            self.metricID = metricID
            self.text = text
        }
    }

    /// 拼签名
    ///
    /// 集合与字典一律**排序后再拼**：Set / Dictionary 的遍历顺序不稳定，
    /// 不排序会让同一组图标每帧得到不同签名，缓存直接失效。
    public static func make(segments: [Segment],
                            iconMetricIDs: [String],
                            prefix: String,
                            separator: String,
                            labelStyle: String,
                            customLabels: [String: String],
                            symbols: [String: String] = [:]) -> String {
        var parts: [String] = []
        parts.reserveCapacity(segments.count + 6)
        for segment in segments {
            parts.append(segment.metricID + "=" + segment.text)
        }
        parts.append("icons:" + iconMetricIDs.sorted().joined(separator: ","))
        // 状态型图标（电量 / Wi-Fi）会随实时读数换符号：同一段文本、换一枚符号
        // （如 100% 充满 → 插电）也必须重建，否则菜单栏会停在上一张图。
        let symbolKeys = symbols.keys.sorted().map { $0 + "=" + (symbols[$0] ?? "") }
        parts.append("symbols:" + symbolKeys.joined(separator: ","))
        parts.append("prefix:" + prefix)
        parts.append("sep:" + separator)
        parts.append("style:" + labelStyle)
        let labels = customLabels.keys.sorted().map { $0 + "=" + (customLabels[$0] ?? "") }
        parts.append("labels:" + labels.joined(separator: ","))
        return parts.joined(separator: "|")
    }
}
