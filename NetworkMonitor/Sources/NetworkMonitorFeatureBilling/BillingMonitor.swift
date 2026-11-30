import Foundation
import NetworkMonitorCore

// MARK: - 计费状态管理器

/// 额度页状态管理器 — 为每个已注册 provider 维护独立状态并并发拉取
///
/// 设计要点：
/// - 一次展示全部 provider：`states` 与注册表同序，UI 不再需要切换 provider
/// - 只依赖 Core 的计费契约（provider 注册表 / provider 协议 / 凭据存储协议），不触碰任何 UI
/// - 住在 `NetworkMonitorFeatureBilling`（不 import AppKit）：额度业务规则因此能被 TestRunner 直接断言
/// - `onUpdate` 在主线程回调最新快照，面板只负责渲染
/// - 每 provider 独立代次：切换某块的范围不会作废其它 provider 的在途请求
/// - 自动刷新 60 秒节流（`force` 跳过）；429 按 `Retry-After` 全局退避
/// - 未配置凭据的 provider 不发网络请求，快照标记为未配置态
@MainActor
public final class BillingMonitor {

    // MARK: - 依赖

    public let registry: BillingProviderRegistry
    // 放宽为 internal：`BillingMonitor+Fetching` 的刷新调度扩展需要读取凭据
    public let credentialStore: any BillingCredentialStore
    /// provider 启用偏好（停用者不查询、不出现在额度页，凭据保留）
    let preferences: BillingProviderPreferences
    /// 额度阈值提醒（可选；测试/未装配时为 nil）
    // 放宽为 internal：`BillingMonitor+Apply` 的成功回调要发提醒
    let alertService: (any BillingAlerting)?
    let logger: LoggingService
    /// 实例列表存储（设置页增删改实例）
    let instances: BillingInstanceStore
    /// provider 类型工厂（kindID → 新实例；组合根注入，Core 不认识具体类）
    let providerFactory: (@MainActor (String) -> (any BillingProvider)?)?

    // MARK: - 状态

    /// 全部 provider 的展示状态（与注册顺序一致）
    // 以下状态放宽为 internal：供 `BillingMonitor+Fetching` 的调度扩展读写
    public internal(set) var states: [ProviderState]
    /// 每 provider 的请求代次 — 只作废旧 provider 的在途结果，互不干扰
    var generations: [String: Int] = [:]
    /// 每 provider 上次发起刷新的时刻（各自节流基准，provider 间隔不同）
    public internal(set) var lastAttempts: [String: Date] = [:]
    /// 限流退避截止时间（429 后按 Retry-After 设置，全局生效）
    // 放宽为 internal：`BillingMonitor+Apply` 的合并逻辑要写退避截止时间
    var retryNotBefore: Date?
    /// 屏幕锁定 / 休眠时暂停后台刷新（不调接口，也不发提醒）
    // 放宽为 internal：`BillingMonitorSnapshot` 的快照要带出暂停态供面板显示
    public internal(set) var isPaused = false
    /// 暂停期间是否已回报过快照（避免每秒重复 emit 触发布局）
    private var didReportWhilePaused = false

    /// 自动刷新最小间隔（全局下限；provider 可要求更长，见 BillingRefreshScheduler）
    static let refreshInterval: TimeInterval = BillingRefreshScheduler.minimumInterval
    /// provider 未返回 Retry-After 时的默认退避时长
    static let defaultRetryDelay: TimeInterval = 60

    // MARK: - 回调

    /// 快照更新回调（主线程）
    public var onUpdate: ((Snapshot) -> Void)?

    // MARK: - 初始化

    public init(registry: BillingProviderRegistry,
         credentialStore: any BillingCredentialStore,
         alertService: (any BillingAlerting)? = nil,
         preferences: BillingProviderPreferences = BillingProviderPreferences(),
         instances: BillingInstanceStore = BillingInstanceStore(),
         providerFactory: (@MainActor (String) -> (any BillingProvider)?)? = nil,
         logger: LoggingService = AppContext.shared.logger) {
        self.registry = registry
        self.credentialStore = credentialStore
        self.alertService = alertService
        self.preferences = preferences
        self.instances = instances
        self.providerFactory = providerFactory
        self.logger = logger
        self.states = registry.registrations
            .filter { preferences.isEnabled($0.instance.id) }
            .map { Self.makeState(for: $0.provider, instance: $0.instance,
                                  credentialStore: credentialStore) }
        if states.isEmpty {
            logger.warning("计费 provider 全部停用或注册表为空：额度页将显示空态")
        }
    }

    // MARK: - 刷新

    /// 全量刷新：所有已配置 provider 的余额 + 用量并发拉取
    ///
    /// - Parameter force: 跳过 60 秒节流与限流退避（打开面板、保存凭据时使用）
    public func refresh(force: Bool = false) {
        // 锁屏 / 休眠期间不调接口（解锁后 resume() 会强制刷新一次）
        guard !isPaused else {
            // 暂停期间仍回报一次快照：否则重启后若长期处于暂停态，额度页会整页空白
            guard !didReportWhilePaused else { return }
            didReportWhilePaused = true
            emit()
            return
        }
        didReportWhilePaused = false
        guard !states.isEmpty else {
            emit()
            return
        }
        let now = Date()
        if !force, let retryNotBefore, now < retryNotBefore { return }
        guard states.contains(where: { $0.isConfigured }) else {
            // 全部未配置：只回报未配置态，不发请求
            emit()
            return
        }
        let targets = collectFetchTargets(now: now, force: force)
        guard !targets.isEmpty else { return }
        startLoad(targets)
    }

    /// 切换某个 provider 的用量范围 — 只重拉该 provider 的用量，余额沿用
    public func selectRange(_ range: BillingRange, providerID: String) {
        guard let index = states.firstIndex(where: { $0.descriptor.id == providerID }),
              // provider 不支持的窗口（如服务端只给 7 天）不切换，避免必然 400 的请求
              states[index].descriptor.supportedRanges.contains(range),
              states[index].range != range else { return }
        states[index].range = range

        guard states[index].isConfigured,
              let provider = registry.provider(id: providerID),
              provider.supportsUsage,
              let credential = credentialStore.credential(for: providerID) else {
            // 该 provider 只查额度、不提供用量明细：只更新选中范围，不发请求
            emit()
            return
        }
        let now = Date()
        if let retryNotBefore, now < retryNotBefore {
            // 退避期内只更新范围选择，不发起请求
            emit()
            return
        }
        let generation = nextGeneration(for: providerID)
        states[index].isLoading = true
        states[index].errorMessage = nil
        lastAttempts[providerID] = now
        emit()

        Task { @MainActor [weak self] in
            let outcome = await Self.fetchUsage(provider: provider, range: range, credential: credential)
            guard let self, self.currentGeneration(for: providerID) == generation,
                  let index = self.states.firstIndex(where: { $0.descriptor.id == providerID }) else { return }
            self.states[index].isLoading = false
            switch outcome {
            case .success(let value):
                self.states[index].usage = value
                self.states[index].lastUpdated = Date()
                self.states[index].errorMessage = nil
            case .failure(let error):
                self.handle(failure: error, providerID: providerID)
            }
            self.emit()
        }
    }

    // MARK: - 屏幕活动

    /// 屏幕锁定 / 休眠：暂停后台刷新
    ///
    /// 暂停态要立即回报一次快照（面板据此显示「已暂停」）：只把 isPaused 置位而不 emit，
    /// 界面会停在「查询中」或旧时间戳，用户看到的就是「额度没用了」却说不出原因。
    public func pause() {
        guard !isPaused else { return }
        isPaused = true
        logger.info("计费刷新暂停：屏幕锁定 / 休眠")
        didReportWhilePaused = true
        emit()
    }

    /// 解锁 / 唤醒：恢复并立即刷新一次
    public func resume() {
        guard isPaused else { return }
        isPaused = false
        logger.info("计费刷新恢复：屏幕可用")
        didReportWhilePaused = false
        emit()
        refresh(force: true)
    }

    // MARK: - 凭据

    /// 保存指定 provider 的凭据并立即刷新（空串等同于清除）
    ///
    /// **写入不以「当前有状态」为前提**：`states` 只装已启用的实例（默认全关），
    /// 「先填凭据、再开开关」是正常顺序，此时该实例在 `states` 里还没有条目。
    /// 旧写法把写入放在 `states` 命中之后，未启用实例填的凭据会被静默丢弃，
    /// 表现为「Key 填了、行内仍显示未配置、开关还是灰的」。
    public func saveCredential(_ key: String, providerID: String) {
        credentialStore.setCredential(key, for: providerID)
        guard let index = states.firstIndex(where: { $0.descriptor.id == providerID }) else {
            lastAttempts[providerID] = nil
            retryNotBefore = nil
            emit()
            return
        }
        let configured = credentialStore.credential(for: providerID) != nil
        states[index].isConfigured = configured
        states[index].errorMessage = nil
        if !configured {
            states[index].balance = nil
            states[index].usage = nil
            states[index].lastUpdated = nil
        }
        lastAttempts[providerID] = nil
        retryNotBefore = nil
        emit()
        refresh(force: true)
    }

    /// 清除指定 provider 的凭据（回到未配置态，不发请求）
    ///
    /// 与 `saveCredential` 同一条口径：先落存储，再看有没有状态条目。
    /// 停用中的实例同样要能被清除，否则界面上点了「清除」而密文还留在盘上。
    public func clearCredential(providerID: String) {
        credentialStore.setCredential(nil, for: providerID)
        guard let index = states.firstIndex(where: { $0.descriptor.id == providerID }) else {
            lastAttempts[providerID] = nil
            _ = nextGeneration(for: providerID)
            logger.info("已清除计费凭据：\(providerID)")
            emit()
            return
        }
        states[index].isConfigured = false
        states[index].balance = nil
        states[index].usage = nil
        states[index].lastUpdated = nil
        states[index].errorMessage = nil
        states[index].isLoading = false
        lastAttempts[providerID] = nil
        _ = nextGeneration(for: providerID)
        logger.info("已清除计费凭据：\(providerID)")
        emit()
    }

    // MARK: - 请求

    /// 对到期 provider 并发发起「余额 +（可选）用量」请求
    ///
    /// 用量只在 `supportsUsage` 为真时发起：只查额度的 provider（如 OpenCode Go）没有用量接口，
    /// 发出去只会拿到 4xx 并被记成错误文案，UI 也会误显示「暂无用量」。
    private func startLoad(_ targets: [FetchTarget]) {
        emit()
        Task { @MainActor [weak self] in
            let results = await withTaskGroup(of: ProviderFetchResult.self,
                                              returning: [ProviderFetchResult].self) { group in
                for target in targets {
                    group.addTask {
                        async let balance = BillingMonitor.fetchBalance(provider: target.provider,
                                                                        credential: target.credential)
                        guard target.provider.supportsUsage else {
                            return ProviderFetchResult(id: target.id, balance: await balance, usage: nil)
                        }
                        async let usage = BillingMonitor.fetchUsage(provider: target.provider,
                                                                    range: target.range,
                                                                    credential: target.credential)
                        return ProviderFetchResult(id: target.id, balance: await balance, usage: await usage)
                    }
                }
                var collected: [ProviderFetchResult] = []
                for await result in group { collected.append(result) }
                return collected
            }
            guard let self else { return }
            self.apply(results: results, targets: targets)
            self.emit()
        }
    }

    // MARK: - 代次

    /// 递增并返回指定 provider 的请求代次
    // 放宽为 internal：调度扩展组装 FetchTarget 时也要递增代次
    func nextGeneration(for providerID: String) -> Int {
        let next = (generations[providerID] ?? 0) + 1
        generations[providerID] = next
        return next
    }

    /// 当前代次（回调时校验结果是否过期）
    private func currentGeneration(for providerID: String) -> Int {
        generations[providerID] ?? 0
    }

    // MARK: - 回调

    /// 回调最新快照 —— 回调前按 Core 的可见性规则过滤（未配置者不占位）
    // 放宽为 internal：BillingMonitor+Providers 的启用开关扩展要发快照
    func emit() {
        onUpdate?(Snapshot.make(from: states, enabledProviderCount: states.count,
                                 isPaused: isPaused))
    }
}