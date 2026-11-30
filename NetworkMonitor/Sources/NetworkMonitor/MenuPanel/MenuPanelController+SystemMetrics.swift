import AppKit
import NetworkMonitorCore

// MARK: - 菜单面板（系统页刷新，拆出 MenuPanelController.swift）

/// 系统页刷新链路 — 采样推进、60 点历史累积与 5 秒节流渲染
///
/// 采样服务由组合根注入（`any SystemMonitoringService`），面板只调 `poll()` 与读 `snapshot`，
/// 不感知具体采样实现；未装配时全部降级为空态（显示「—」）。
extension MenuPanelController {

    /// 面板展开期间每拍推进系统指标历史（1 秒一个点）
    ///
    /// 历史只在面板展开期间累积：收起后曲线会出现断档，但避免后台长期占内存。
    /// 渲染节流不在这里：本轮要不要调 `renderSystem()` 由 `PanelRefreshPolicy` 的
    /// 5 秒闸门给出，这里只负责记账。
    func appendSystemHistory() {
        if let snapshot = systemMonitor?.snapshot {
            systemHistory.append(snapshot)
        }
    }

    /// 面板打开 / 切到系统页时的刷新（先采一帧由调用方决定，这里只渲染）
    func refreshSystem() {
        lastSystemRefresh = Date()
        renderSystem()
    }

    /// 把快照与历史推进到面板视图
    ///
    /// 历史按序列压缩：某一帧缺该项（如首帧 CPU 为 nil）就跳过该点，不影响其余序列。
    func renderSystem() {
        let snapshot = systemMonitor?.snapshot
        // 首屏补齐判据的输入：本帧是否已有关键数据（CPU / GPU 任一）
        lastSystemRenderHadData = snapshot.map { $0.cpu != nil || $0.gpu != nil } ?? false
        content.updateSystem(snapshot, notifySize: popover.isShown)
        // 网络页的 Wi-Fi 链路条与系统页同源：同一份快照、同一 5 秒节拍，
        // 不另起采样器（否则两处 RSSI 会各读各的）
        content.updateWiFiLink(snapshot?.wifi)
        // VPN 与 Wi-Fi 同源同节拍：都挂在系统快照上，不另起采样器
        content.updateVPNLink(snapshot?.vpn)
        // 懒装配：系统页还没进过视图树时不必推历史与卡显隐（历史在控制器里持续累积，不丢）。
        // 切到系统页会先装配该页，再由 menuPanelViewDidSelectTab 拉一次全量补上。
        guard let systemPane = content.systemPaneIfLoaded else { return }
        // 两处必须同时改：这里少补一位，对应曲线就永远拿不到点（不显示、也不报错）
        let diskBusy = historyValues { $0.disk?.busyFraction }
        systemPane.updateHistories(
            cpu: historyValues { $0.cpu?.totalUsage },
            cpuSystem: historyValues { $0.cpu?.systemUsage },
            gpu: historyValues { $0.gpu?.utilization },
            memory: historyValues { snapshot in
                guard let memory = snapshot.memory, memory.total > 0 else { return nil }
                return Double(memory.used) / Double(memory.total)
            },
            // 内存详情页的三段堆叠趋势：传占比（0...1），三段之和 = 已用占比、不含 inactive
            memoryWired: historyValues { snapshot in
                guard let memory = snapshot.memory, memory.total > 0 else { return nil }
                return Double(memory.wired) / Double(memory.total)
            },
            memoryActive: historyValues { snapshot in
                guard let memory = snapshot.memory, memory.total > 0 else { return nil }
                return Double(memory.active) / Double(memory.total)
            },
            memoryCompressed: historyValues { snapshot in
                guard let memory = snapshot.memory, memory.total > 0 else { return nil }
                return Double(memory.compressed) / Double(memory.total)
            },
            diskRead: historyValues { $0.disk?.readBytesPerSecond },
            diskWrite: historyValues { $0.disk?.writeBytesPerSecond },
            loadShort: historyValues { $0.load?.load1 },
            loadMedium: historyValues { $0.load?.load5 },
            loadLong: historyValues { $0.load?.load15 }
        )
        systemPane.updateDiskBusyTip(busyPeakPercent: diskBusy.max().map {
            Int(($0 * 100).rounded())
        })
        // 温度段显隐由设置页开关驱动（v4 起温度卡已下线，开关语义变成
        // 「底部状态带里的温度是否显示」；偏好默认开启，取不到按 nil 降级）
        if let systemPreferences {
            systemPane.setShowsThermalCard(systemPreferences.isPanelItemVisible(.thermal))
            // 详情页「采样」行跟随真实偏好，不硬编码 1 秒
            systemPane.updateSampleInterval(systemPreferences.sampleInterval)
        }
    }

    /// 历史中按取值闭包压缩出的序列（缺失项跳过）
    private func historyValues(_ extract: (SystemMetricsSnapshot) -> Double?) -> [Double] {
        systemHistory.values.compactMap(extract)
    }
}
