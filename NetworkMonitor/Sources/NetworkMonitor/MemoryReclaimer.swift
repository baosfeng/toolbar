import Darwin
import Foundation

// MARK: - 内存归还

/// 主动归还空闲页 —— 重视图树析构后让 footprint 真的降下来
///
/// AppKit / SwiftUI 释放的对象回到 malloc 的空闲池，池不会自动把整页还给系统，
/// 活动监视器看到的 footprint 因此长期停在高水位（实测：关掉设置窗口后对象已析构、
/// SettingsWindow 实例数为 0，footprint 仍停在 116MB）。系统只在内存压力下才回收，
/// 这里在「一整棵大视图树刚释放」的明确时机主动触发一次。
///
/// 成本：一次 zone 遍历（毫秒级），只发生在关窗 / 卸载页面时，不进定时器、不进绘制路径。
enum MemoryReclaimer {

    /// 让所有 malloc zone 归还可回收的空闲页
    ///
    /// 传 nil zone = 处理全部 zone；goal 0 = 尽可能归还（不设目标值）。
    /// 返回值是实际归还字节数，这里不关心。
    static func releaseFreePages() {
        _ = malloc_zone_pressure_relief(nil, 0)
    }
}
