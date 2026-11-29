import AppKit
import NetworkMonitorCore
import NetworkMonitorFeatureBilling
import NetworkMonitorFeatureClipboard
import NetworkMonitorUI

// MARK: - Menu Bar Manager

/// 菜单栏 UI 总控制器 — 状态栏网速显示 + 下拉面板生命周期
///
/// 状态栏只显示 ↑↓ 网速（`StatusBarView`）；点击按钮展开 `MenuPanelController` 的
/// NSPopover 自定义面板（网络 / 传送 / 额度 / Token / 系统五页），不再使用 NSMenu。
@MainActor
final class MenuBarManager: NSObject {

    /// 放宽为 internal：DEBUG 取证扩展（MenuBarManager+Evidence）要读状态栏按钮文本，
    /// 状态栏文本组装拆在 MenuBarManager+StatusTitle.swift
    let statusItem: NSStatusItem
    /// 放宽为 internal：状态栏文本组装拆在 MenuBarManager+StatusTitle.swift
    let monitor: any NetworkMonitoringService
    // 放宽为 internal：采样节流拆在 MenuBarManager+Sampling.swift（读两个服务 + 面板可见性）
    let processMonitor: any ProcessNetworkMonitoringService
    private let trafficTracker: any TrafficTrackingService
    // 放宽为 internal：采样节流要读 panel.isShown；DEBUG 取证与测量扩展要直接驱动面板
    let panel: MenuPanelController
    /// 状态栏自绘图像缓存（见 MenuBarIconStatusCache：只有影响像素的输入变化才重建）
    let iconStatusCache = MenuBarIconStatusCache()
    // 放宽为 internal：显示偏好扩展（+DisplayPreferences）切档后要打生效日志
    let logger: LoggingService
    /// 系统指标采样服务（nil = 未装配；采样频率跟随偏好周期）
    // 放宽为 internal：采样节流扩展要读它
    let systemMonitor: (any SystemMonitoringService)?
    private let systemPreferences: SystemMonitorPreferences?
    /// 放宽为 internal：显示偏好订阅与渲染都拆在 MenuBarManager+DisplayPreferences.swift
    let displayPreferences: MenuBarDisplayPreferences
    /// 注入的键值存储（菜单栏偏好与面板分页偏好共用同一份，测试 / 取证可写隔离 suite）
    let storage: any KeyValueStorage
    /// 设置页「数值单位」偏好 —— 计数类指标（流量 / Token）的量级口径
    // 放宽为 internal：状态栏片段组装的单位分派在 MenuBarManager+StatusTitle.swift
    let numberUnitPreferences: NumberUnitPreferences
    // 放宽为 internal：菜单栏 Token 指标的补拉判据拆在 MenuBarManager+TokenRefresh.swift
    let harnessUsage: (any HarnessUsageServicing)?
    /// 上次为菜单栏 Token 指标补拉增量索引的时刻（nil = 本轮启动后还没拉过）
    var lastTokenPullAt: Date?
    /// 外观偏好（主题 / 玻璃 / 渲染档）— 与菜单栏偏好共用同一份存储实例
    let appearancePreferences: AppearancePreferences
    /// 系统指标采样周期（秒）— 由渲染档给出（原为只读偏好值，现随档位变）
    // 放宽为 internal：渲染档切换在 +DisplayPreferences 扩展里改写它；
    // 采样节流扩展（+Sampling）要读它
    var systemSampleInterval: TimeInterval
    // 放宽为 internal：采样节流扩展（MenuBarManager+Sampling）要读写这两个时刻
    var lastSystemPoll: Date = .distantPast
    /// 上次发起进程网速采样的时间（收起时降频用）
    var lastProcessPoll: Date = .distantPast
    private var timer: Timer?
    /// 当前定时器周期（秒）— 恢复默认值后需按偏好重建，故单独记账
    // 放宽为 internal：定时器重建与偏好订阅拆在 MenuBarManager+DisplayPreferences.swift
    var timerInterval: TimeInterval = 0
    /// 菜单栏显示偏好变更观察者（注册与移除都在 +DisplayPreferences 扩展文件）
    ///
    /// 两个事件（显示偏好 / 数值单位）走同一条重渲染入口，所以是数组而不是单个。
    nonisolated(unsafe) var displayPreferencesObservers: [NSObjectProtocol] = []

    /// 剪贴板采集服务（暂停 / 恢复的唯一真源；菜单项标题与状态栏前缀都读它）
    let clipboardCapture: (any ClipboardCaptureService)?
    /// 剪贴板历史面板入口（由组合根装配）
    var onOpenClipboardHistory: (() -> Void)?
    /// 统一设置窗口入口（由组合根装配；参数 nil = 默认页）
    var onOpenSettings: ((SettingsSection?) -> Void)?

    // MARK: - 初始化

    init(networkMonitor: any NetworkMonitoringService,
         processMonitor: any ProcessNetworkMonitoringService,
         trafficTracker: any TrafficTrackingService,
         clipboardRepository: any ClipboardRepository,
         captureService: (any ClipboardCaptureService)? = nil,
         paster: ClipboardPaster,
         transferController: TransferController? = nil,
         billingMonitor: BillingMonitor? = nil,
         harnessUsage: (any HarnessUsageServicing)? = nil,
         systemMonitor: (any SystemMonitoringService)? = nil,
         systemPreferences: SystemMonitorPreferences? = nil,
         storage: any KeyValueStorage = MenuBarManager.preferredStorage(),
         logger: LoggingService = AppContext.shared.logger) {
        self.monitor = networkMonitor
        self.processMonitor = processMonitor
        self.trafficTracker = trafficTracker
        self.systemMonitor = systemMonitor
        self.systemPreferences = systemPreferences
        self.storage = storage
        self.clipboardCapture = captureService
        self.displayPreferences = MenuBarDisplayPreferences(storage: storage)
        self.numberUnitPreferences = NumberUnitPreferences(storage: storage)
        self.harnessUsage = harnessUsage
        let appearance = AppearancePreferences(storage: storage)
        self.appearancePreferences = appearance
        // 采样周期以渲染档为准（设置页的系统页下拉标注为「由渲染档接管」）
        self.systemSampleInterval = appearance.renderProfile.sampleInterval
        self.logger = logger
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.panel = MenuPanelController(networkMonitor: networkMonitor,
                                         processMonitor: processMonitor,
                                         trafficTracker: trafficTracker,
                                         repository: clipboardRepository,
                                         paster: paster,
                                         transferController: transferController,
                                         billingMonitor: billingMonitor,
                                         harnessUsage: harnessUsage,
                                         systemMonitor: systemMonitor,
                                         systemPreferences: systemPreferences,
                                         storage: storage,
                                         logger: logger)
        super.init()

        configureStatusItem()
        panel.onOpenClipboardHistory = { [weak self] in self?.onOpenClipboardHistory?() }
        panel.onOpenSettings = { [weak self] section in self?.onOpenSettings?(section) }
        setupTimer(interval: appearance.renderProfile.tickInterval)
        observeDisplayPreferenceChanges()
    }

    /// 菜单栏偏好存储：默认走全局注入（`AppContext.shared.storage`）
    static func preferredStorage() -> any KeyValueStorage {
        AppContext.shared.storage
    }

    nonisolated deinit {
        for observer in displayPreferencesObservers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    // MARK: - 状态栏配置

    /// 状态栏按钮：左键点击切换面板（不挂 NSMenu，点击外部由 popover 的 transient 行为收起）
    private func configureStatusItem() {
        guard let button = statusItem.button else {
            logger.error("状态栏按钮不可用，面板无法唤起")
            return
        }
        button.target = self
        button.action = #selector(handleStatusButton)
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.imagePosition = .noImage
    }

    @objc private func handleStatusButton() {
        // 左键：打开/关闭面板；右键：弹出右键菜单（设置等）
        if NSApp.currentEvent?.type == .rightMouseUp {
            showStatusItemMenu()
        } else {
            togglePanel()
        }
    }

    /// 状态栏右键菜单：每次弹出现建（暂停 / 恢复标题必须反映当前状态，缓存会显示过期文案）
    private func showStatusItemMenu() {
        guard let button = statusItem.button else { return }
        MenuBarPauseMenu.make(target: self).popUp(positioning: nil,
                                                   at: NSPoint(x: 0, y: button.bounds.height),
                                                   in: button)
    }

    @objc func openSettingsFromMenu() {
        onOpenSettings?(nil)
    }

    /// 菜单栏右键菜单「剪贴板历史…」：打开独立浮层（与全局快捷键同一条路径）
    @objc func openClipboardHistoryFromMenu() {
        onOpenClipboardHistory?()
    }

    /// 菜单栏「暂停 / 恢复采集」：切换后立即重画状态栏（⏸ 前缀与菜单标题同源）
    @objc func toggleClipboardPause() {
        guard let capture = clipboardCapture else { return }
        logger.info("菜单栏切换剪贴板采集：isPaused=\(capture.togglePause())")
        update()
    }

    /// 展开 / 收起面板（状态栏点击与 DEBUG 取证扩展共用这一条路径，故放宽为 internal）
    @objc func togglePanel() {
        guard let button = statusItem.button else { return }
        panel.toggle(relativeTo: PanelAnchor.rect(for: button.bounds), of: button)
    }

    // MARK: - 预热

    /// 启动后预热一次面板（把首次打开的一次性窗口 / 布局开销提前付掉）
    ///
    /// 延后 1.2 秒：等定时器、首轮采样、Token 索引启动稳定，避免和启动路径抢主线程。
    func schedulePrewarm() {
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            self?.prewarmPanel()
        }
    }

    /// 预热面板（内部保证只做一次、已展开时跳过）
    func prewarmPanel() {
        guard let button = statusItem.button else { return }
        panel.prewarmPanelIfNeeded(relativeTo: PanelAnchor.rect(for: button.bounds), of: button)
    }

    // MARK: - 定时器

    /// 启动 / 重建状态栏刷新定时器（周期来自渲染帧率档：标准 1s / 极致 0.5s / 省电 2s）
    ///
    /// 同一个 Timer 同时驱动状态栏标题与面板 `tick()`，所以档位只需要改这一处周期，
    /// 状态栏与面板的节拍天然一致（改造前周期来自「间隔」偏好，与档位是两套旋钮）。
    ///
    /// 重建前先停掉旧定时器并从 RunLoop 移除：否则同一时刻会有两个定时器各跑一份 update，
    /// 旧的那个永远不会被释放。
    func setupTimer(interval: TimeInterval) {
        let period = MenuBarDisplayLogic.clampedRefreshInterval(interval)
        // invalidate 会同时把定时器从所有 RunLoop 模式中摘除，不会残留两份节拍
        timer?.invalidate()
        let t = Timer(timeInterval: period, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.update()
            }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        timerInterval = period

        // 立即更新一次，避免启动后一个周期内状态栏是空白
        update()
    }

    /// 按刷新周期刷新：网速（状态栏）+ 进程采样 + 面板展开时的分层刷新
    // 放宽为 internal：MenuBarManager+DisplayPreferences.swift 在偏好变更后立即重渲染
    @objc func update() {
        monitor.poll()
        let enabled = displayPreferences.enabledMetrics
        // 本周流量要读近 7 日日志，只在启用该指标时才算（不白跑存储读取）
        let weekTraffic = enabled.contains(.weekTraffic)
            ? trafficTracker.weekEntries.reduce(UInt64(0)) { $0 + $1.rx + $1.tx }
            : 0
        let parts = makeStatusParts(enabled: enabled,
                                    snapshot: systemMonitor?.snapshot,
                                    todayTraffic: trafficTracker.todayRx + trafficTracker.todayTx,
                                    weekTraffic: weekTraffic,
                                    tokenTotals: harnessUsage?.snapshot().totals)
        let separator: String
        switch displayPreferences.density {
        case .compact: separator = "  "
        case .comfortable: separator = "   "
        case .relaxed: separator = "  ·  "
        }
        var alertPrefix = ""
        if displayPreferences.alertsEnabled {
            let cpu = systemMonitor?.snapshot?.cpu?.totalUsage ?? 0
            let memPct = systemMonitor?.snapshot?.memory.map { m in m.total > 0 ? Double(m.used) / Double(m.total) : 0 } ?? 0
            if (enabled.contains(.cpu) && cpu >= displayPreferences.cpuAlertThreshold) ||
               (enabled.contains(.memory) && memPct >= displayPreferences.memoryAlertThreshold) {
                alertPrefix = "⚠️ "
            }
        }
        // 布局偏好：单行 / 两行（card 在菜单栏高度受限时按两行呈现）
        let layout = MenuBarDisplayLogic.layout(fromRawValue: displayPreferences.layout.rawValue)
        // 暂停态给一个可辨识的前缀（图标改动成本高：状态栏文本是唯一稳定的呈现面）
        let pausePrefix = ClipboardPauseLogic.statusPrefix(isPaused: clipboardCapture?.isPaused ?? false)
        // 图标路径优先（实现在 MenuBarIconStatus.swift），接管了就直接收尾
        if applyIconStatusIfNeeded(enabled: enabled,
                                   alertPrefix: alertPrefix,
                                   pausePrefix: pausePrefix,
                                   separator: separator,
                                   layout: layout,
                                   todayTraffic: trafficTracker.todayRx + trafficTracker.todayTx,
                                   weekTraffic: weekTraffic) {
            finishUpdateTick()
            return
        }
        applyTextStatus(parts: parts, alertPrefix: alertPrefix, pausePrefix: pausePrefix,
                        layout: layout, separator: separator)
        finishUpdateTick()
    }

    /// update() 的收尾（两条渲染路径共用）：采样节拍 / Token 索引 / 面板 tick
    private func finishUpdateTick() {
        // 采样节拍跟随面板可见性（实现见 MenuBarManager+Sampling.swift）
        let now = Date()
        pollSamplingIfNeeded(now: now)
        // 菜单栏显示着 Token 指标时自行补拉增量索引（判据见 MenuBarManager+TokenRefresh.swift）
        pullTokenIfNeeded(now: now)
        // 面板自身按 1 秒 / 5 秒分层刷新（内部按时间差节流，收起时直接返回），与状态栏刷新周期无关
        panel.tick()
    }
}