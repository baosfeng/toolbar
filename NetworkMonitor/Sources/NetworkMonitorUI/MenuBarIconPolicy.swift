import Foundation
import NetworkMonitorCore

// MARK: - 「哪些指标用图标前缀」的偏好编码

/// `menuBar.metricIcons` 的编解码口径 —— 缺键与空串语义不同，必须分开编码
///
/// **缺键 = 全部**：设置页「菜单栏指标」每行行首都画该指标的图标，菜单栏前缀理应是同一枚。
/// 默认全文字会让「GPU 那行有显示器图标、菜单栏却写 GPU 30%」看起来像没生效。
/// **空串 = 全部取消**：不能用「删键」表示全关，否则读回时又会回落成全部。
public enum MenuBarIconPolicy {

    /// 解码：nil（缺键）→ 全部；空串 → 空集；其余按稳定 id 解析（未知 id 丢弃）
    public static func decode(_ raw: String?, all: [MenuBarMetric]) -> Set<MenuBarMetric> {
        guard let raw else { return Set(all) }
        return Set(raw.split(separator: ",").compactMap { MenuBarMetric(rawValue: String($0)) })
    }

    /// 编码：全部 → nil（删键 = 默认）；其余 → 逗号串；空集编码成空串而不是 nil
    public static func encode(_ set: Set<MenuBarMetric>, all: [MenuBarMetric]) -> String? {
        if Set(all).isSubset(of: set) { return nil }
        return set.map(\.rawValue).sorted().joined(separator: ",")
    }
}
