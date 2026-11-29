import AppKit
import NetworkMonitorCore
import NetworkMonitorUI

// MARK: - 取证刷新（离屏渲染前把「当前已有数据」同步推到视图）
//
// 文件按**概念**命名而不是挂在 MenuPanelController 族下：这是「取证」这一个独立关注点
// （谁需要一帧可读的现场数据），不是控制器自身的职责延伸；同族门禁因此不该把它算进去。

/// 取证刷新 —— 给 `nmcli page render` 用：不打开面板，也要让页面拿到最新一帧数据
///
/// 为什么不直接调 `refreshAll()`：那条路会强制向额度 provider 发一轮网络请求、
/// 并把 Token 快照的读库丢到后台队列，**都是异步的**；离屏渲染在同一拍里就要取图，
/// 拿到的是「上一帧」或空态。这里只把**内存里已有的快照**同步推一遍：
/// - 速率 / 流量 / 进程：采样器自己的当前值，同步可读；
/// - 系统：`systemMonitor.snapshot` 是最近一次采样结果；
/// - 额度：`billingMonitor.states` 是最近一次拉取结果（不触发新请求）；
/// - Token：`harnessUsage.snapshot()` 是加锁的内存快照（不读库、不排队）。
///
/// 因此离屏图上的数字 = **执行这一刻 app 手里真实的数据**，而不是构造出来的假数据。
extension MenuPanelController {

    /// 把当前所有内存快照同步推到各分页视图（不建窗口、不发请求、不读库）
    func refreshForEvidence() {
        beginContentBatch()
        defer { endContentBatch() }
        sampleHistory()
        content.updateSpeeds(down: max(monitor.downloadSpeed, 0),
                             up: max(monitor.uploadSpeed, 0),
                             downHistory: downHistory,
                             upHistory: upHistory)
        content.updateTraffic(todayRx: trafficTracker.todayRx,
                              todayTx: trafficTracker.todayTx,
                              dailyBars: MenuPanelMetrics.recentDays(entries: trafficTracker.weekEntries, limit: 6))
        content.updateProcesses(processMonitor.processSpeeds)
        content.launchAtStartupEnabled = isLaunchAtStartupSaved
        systemMonitor?.poll()
        renderSystem()
        transferController?.refreshNow()
        renderBillingSnapshot()
        if let harnessUsage {
            content.updateToken(harnessUsage.snapshot(), notifySize: false)
        }
        lastMidRefresh = Date()
    }
}
