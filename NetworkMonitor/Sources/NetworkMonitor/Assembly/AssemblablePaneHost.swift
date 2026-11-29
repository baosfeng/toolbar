import AppKit
import NetworkMonitorUI

// MARK: - 装配容器（声明造页 → 只留当前 → 释放归还内存）

/// 可装配页容器 —— 面板页与设置页共用的「声明造页 → 只留当前 → 释放归还内存」
///
/// 抽出来之前，面板与设置页各自手写同一套机械动作：首次切到才建、切页留谁、
/// 收起释放到只剩谁、释放后重建要重挂回调。新浮层（详情页 / 历史浮层）接入时这套动作
/// 要再抄一遍，而抄错的表现很安静：切过去是空的（页建了但没挂首屏回调）、
/// 内存只涨不降（该释放的页没释放）。这里把三个判据收口到一处：
///
/// 1. **装不装**：只有 `register` 声明过的 key 才有页；未声明的 key 调用 `show` 返回 nil，
///    并且不动别的页（不崩、不误删）。`show` 每次都走装配路径，**不是**「key 与上次不同才装」
///    —— 被外部释放过的当前页，任何一次 `show` 都会重新装配并回调 `didShow`。
/// 2. **留谁**：保留集合 = 当前页 ∪ 常驻页（纯逻辑 `PaneAssemblyLedger.keptKeys`，
///    TestRunner 直接断言）。当前页恒在保留集合里，调用方忘了传也保护它。
/// 3. **何时还内存**：`releaseAll(except:keepingCurrent:)` 释放到只剩常驻页（+ 当前页），
///    并让 malloc 把空闲页还给系统；收起时传 `keepingCurrent: false` 只留常驻页。
///
/// 容器只管「页在不在、该释放谁」；宿主差异由 `mount` 闭包注入：面板进 `paneStack`
/// 且按分页序占位，设置页进内容容器且撑满四边。因此业务接入一个新浮层 =
/// 一次 `register` + 一次 `show`，不再手写释放逻辑。
@MainActor
final class AssemblablePaneHost<Key: Hashable> {

    /// 一页的声明 —— 怎么造 + 装好后回调一次
    ///
    /// `didShow` 在「首次装配」「释放后重建」「被外部摘出视图树后重新挂回」三种情况都会回调：
    /// 业务在这里重挂动作回调、补首屏数据，重建出来的页才不会点不动 / 是空的
    /// （上一轮内存修复的既有行为，不能退化）。
    private struct Declaration {
        let make: () -> NSView
        let didShow: (NSView) -> Void
    }

    /// 与当前页无关的常驻页（面板 = 网络页；设置 = 空集）
    ///
    /// 切页与收起都保留 常驻 ∪ 当前页；当前页的保护不靠这个集合，见 `PaneAssemblyLedger.keptKeys`。
    var residentKeys: Set<Key>

    /// 进树动作 —— 插入容器、加约束、排序、显隐、挂该页私有回调
    ///
    /// 容器保证「进树发生在登记之后、出树发生在释放之前」，宿主差异全在这一个闭包里。
    var mount: ((Key, NSView) -> Void)?
    /// 出树动作 —— 缺省只 `removeFromSuperview`（会连带解掉该页与宿主的约束）
    var unmount: ((NSView) -> Void)?

    /// 已装配的页 —— 只含此刻真实持有实例的页
    private(set) var panes: [Key: NSView] = [:]
    /// 装配记账（纯逻辑）——「建过没有 / 重建了几次」的判据，TestRunner 直接断言
    private(set) var ledger = PaneAssemblyLedger<Key>()
    /// 当前页（由 `show` 推进；释放路径从不释放它，收起后下次打开直接看得见）
    private(set) var currentKey: Key?

    private var declarations: [Key: Declaration] = [:]

    /// - Parameter residentKeys: 与当前页无关的常驻页（面板传网络页，设置传空集）
    init(residentKeys: Set<Key> = []) {
        self.residentKeys = residentKeys
    }

    // MARK: - 声明

    /// 登记一页 —— 面板 / 设置页按各自的注册表逐条调用，之后 `show` 才知道造什么
    func register(_ key: Key,
                  make: @escaping () -> NSView,
                  didShow: @escaping (NSView) -> Void = { _ in }) {
        declarations[key] = Declaration(make: make, didShow: didShow)
    }

    /// 该页此刻是否持有实例
    func isAssembled(_ key: Key) -> Bool { panes[key] != nil }

    /// 取已装配的页 —— 不触发装配（数据转发 / 快照据此跳过未装配页）
    func pane(for key: Key) -> NSView? { panes[key] }

    // MARK: - 装配 / 切页

    /// 确保某页已装配且在视图树里 —— 未装配才建，已装配原样返回（不重建、不重复加约束）
    ///
    /// 不释放任何页、也不推进当前页：`activePane` 这类「顺手取一下」的路径走这里。
    /// 两条防御：
    /// - 页被别人直接 `removeFromSuperview` 摘出树（没走容器）时，重新挂回去并补回调；
    /// - 容器里没有声明的 key 返回 nil（调用方据此走自己的兜底，不崩）。
    @discardableResult
    func ensure(_ key: Key) -> NSView? {
        guard let declaration = declarations[key] else { return nil }
        if let existing = panes[key] {
            if existing.superview == nil {
                mount?(key, existing)
                declaration.didShow(existing)
            }
            return existing
        }
        let pane = declaration.make()
        panes[key] = pane
        ledger.requestAssembly(key)
        mount?(key, pane)
        declaration.didShow(pane)
        return pane
    }

    /// 切到某页 —— 装配（或重建）→ 回调 `didShow` → 释放不在「当前 ∪ 常驻」里的页
    ///
    /// 每次都走装配路径，不按「key 是否变化」早退：当前页被释放过后，下一次 `show`
    /// 必须把它重新造出来并补首屏数据，否则表现为「点同一个分页没有任何反应、整块空白」。
    ///
    /// - Parameter rebuild: true = 即使该页已装配也拆掉重来（设置页每次切分类都重建：
    ///   页内输入全是「保存即持久化」，重建不会丢数据，反而避免多页同时观察外部状态）
    @discardableResult
    func show(_ key: Key, rebuild: Bool = false) -> NSView? {
        // 未声明的 key：一个状态都不动（不崩、不误删别的页、也不把当前页指到不存在的 key）
        guard declarations[key] != nil else { return nil }
        currentKey = key
        if rebuild { release(key) }
        guard let pane = ensure(key) else { return nil }
        release(keys: ledger.keysToRelease(current: currentKey, resident: residentKeys))
        return pane
    }

    // MARK: - 释放

    /// 释放到只剩「常驻页（+ 当前页）」—— 面板 / 设置窗口收起时调用，并把空闲页还给系统
    ///
    /// 保留集合由 `PaneAssemblyLedger.keptKeys` 算。`keepingCurrent` 决定当前页的去留：
    /// - true（默认，切页路径）：当前页永远留着 —— 释放了就会出现「当前分页 = 系统页、
    ///   视图树里只有网络页」的空白屏，而 `select` 又因为分页没变早退不重建（真机实测过）。
    /// - false（收起路径，面板用）：连当前页一起交还，只留 `residentKeys`。安全前提是
    ///   `show` 保证被释放过的当前页下次一定重装配 + 回调 `didShow` 补首屏数据。
    ///
    /// - Parameters:
    ///   - extraKept: 额外保留（调用方要临时留住某页时用它，而不是改常驻集合）
    ///   - keepingCurrent: false = 收起口径（当前页也释放）
    func releaseAll(except extraKept: Set<Key> = [], keepingCurrent: Bool = true) {
        release(keys: ledger.keysToRelease(current: currentKey,
                                           resident: residentKeys,
                                           keeping: extraKept,
                                           keepingCurrent: keepingCurrent))
        // 释放后的空闲页留在 malloc 池里不会自动还回去（实测关面板后 footprint 不降）；
        // 关面板 / 关窗是低频动作，这里付一次压力释放的成本。
        MemoryReclaimer.releaseFreePages()
    }

    /// 整棵拆掉（连当前页一起释放）—— 窗口关闭 / 容器弃用，之后不需要再保护任何一页
    ///
    /// 与 `releaseAll` 的分工：`releaseAll` 保护当前页（下次打开要直接看见它），
    /// 这里是「这棵树以后不用了」，把页全部交还给系统。
    func releaseEverything() {
        release(keys: Set(panes.keys))
        currentKey = nil
        MemoryReclaimer.releaseFreePages()
    }

    /// 释放单页 —— 下次 `show` 走「首次装配」路径（重新挂回调 + 补首屏数据）
    func release(_ key: Key) { release(keys: [key]) }

    /// 先取后删：释放会改 `panes`，边遍历边改会崩
    private func release(keys: Set<Key>) {
        for key in keys {
            guard let pane = panes.removeValue(forKey: key) else { continue }
            if let unmount { unmount(pane) } else { pane.removeFromSuperview() }
            ledger.release(key)
        }
    }
}
