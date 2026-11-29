// MARK: - 分页懒装配记账（可断言纯逻辑）

/// 分页懒装配登记表 — 「这一页建过没有、要不要新建」的唯一判据
///
/// 存在理由：面板六个分页原先在 `MenuPanelView.init` 里一次全建（约 2800 个 layer-backed
/// 视图、14214 条约束常驻，启动三分钟 footprint 140 MB 的主体）。改成「首次切到才建」之后，
/// 判定必须是一处可与 AppKit 脱钩断言的逻辑，而不是散在视图里的 `if let` 猜：
/// 这里只记「哪些页已装配、每页装配了几次」，TestRunner 直接断言
/// 未切页前为空、切页后非空、重复切页不重建。
public struct PaneAssemblyLedger<Key: Hashable> {

    /// 已装配的分页
    private var assembledKeys: Set<Key> = []
    /// 每个分页被真正创建的次数（正常恒为 1；大于 1 说明同一页被重复建了）
    private var assemblyCounts: [Key: Int] = [:]

    public init() {}

    /// 该分页是否已装配
    public func isAssembled(_ key: Key) -> Bool { assembledKeys.contains(key) }

    /// 已装配的分页数
    public var assembledCount: Int { assembledKeys.count }

    /// 该分页被创建过几次（未装配 = 0）
    public func assemblyCount(for key: Key) -> Int { assemblyCounts[key] ?? 0 }

    /// 请求装配某分页 —— 返回 true 表示首次装配（调用方需新建实例并进视图树），
    /// 返回 false 表示已装配（调用方必须复用旧实例：不重建、不重复加约束）
    @discardableResult
    public mutating func requestAssembly(_ key: Key) -> Bool {
        guard assembledKeys.insert(key).inserted else { return false }
        assemblyCounts[key, default: 0] += 1
        return true
    }

    /// 释放某分页 —— 从「已装配」里移除（装配次数保留，供内存策略观测重建了几次）
    ///
    /// 释放的是「既不是当前页也不常驻」的页（口径见 `keptKeys`）：内存优先，
    /// 下次切回按首次装配路径重建，装配回调与首屏数据都会重新走一遍。
    /// 释放后再 requestAssembly 必须返回 true。
    public mutating func release(_ key: Key) {
        assembledKeys.remove(key)
    }
}

// MARK: - 保留与释放集合（装配容器 AssemblablePaneHost 与测试共用）

extension PaneAssemblyLedger {

    /// 保留集合 —— 当前页 ∪ 常驻页 ∪ 显式豁免
    ///
    /// 当前页**默认恒在**保留集合里（切页口径），不靠调用方自己记得传：切页时若把当前页也释放，
    /// 而切换分页的入口又因为「分页没变」早退，就会停在整页空白（真机实测过一轮，重启才恢复）。
    /// 唯一允许放弃当前页的是「收起」这种明确口径（`keepingCurrent = false`）：那时面板不再示人，
    /// 下次 `show` 一定重装配被释放过的当前页并补首屏数据。
    /// 常驻是「与当前页无关也要留住」的页（面板 = 网络页，设置 = 空集）。
    /// - Parameter keepingCurrent: true = 当前页永远不释放（切页）；false = 收起口径，只留常驻。
    public static func keptKeys(current: Key?,
                                resident: Set<Key>,
                                keeping extra: Set<Key> = [],
                                keepingCurrent: Bool = true) -> Set<Key> {
        var kept = resident.union(extra)
        if keepingCurrent, let current { kept.insert(current) }
        return kept
    }

    /// 待释放的页 —— 已装配 − 保留集合（默认当前页恒不在结果里）
    ///
    /// - Parameter current: 当前页（nil = 没有当前页）。
    /// - Parameter keepingCurrent: false 时当前页进入释放集合（收起面板：只留常驻页）。
    /// 未装配的 key 永远不在结果里：未知 key 不会让调用方去释放不存在的东西。
    public func keysToRelease(current: Key?,
                              resident: Set<Key>,
                              keeping extra: Set<Key> = [],
                              keepingCurrent: Bool = true) -> Set<Key> {
        assembledKeys.subtracting(Self.keptKeys(current: current,
                                                resident: resident,
                                                keeping: extra,
                                                keepingCurrent: keepingCurrent))
    }
}
