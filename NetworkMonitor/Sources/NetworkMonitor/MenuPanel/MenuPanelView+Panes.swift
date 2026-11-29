import AppKit
import NetworkMonitorCore
import NetworkMonitorUI

// MARK: - 面板根视图 · 分页懒装配

/// 分页懒装配 —— 从 `MenuPanelView.swift` 拆出（主文件贴近单文件 15 KiB 上限）
///
/// 六个分页原先在 init 里一次全建并全部进 `paneStack`（约 2800 个 layer-backed 视图、
/// 14214 条约束常驻，是启动后 footprint 的大头）。改造后「首次切到才建、切走即释放、
/// 收起只留常驻与当前页」这套机械动作全部由 `AssemblablePaneHost` 承担：
/// 本文件只剩「声明造页 / 确保装配 / 切页与释放」三件事，进树细节在同目录的
/// `MenuPanelPaneMounting.swift`。对外仍暴露原来的具体类型属性与 `paneIfLoaded`，
/// 既有调用点写法不变；「装配过没有」的判据在容器里（逻辑记账 TestRunner 直接断言）。
extension MenuPanelView {

    // MARK: - 只读入口

    /// 指定分页已装配则返回实例，未装配返回 nil（数据转发 / 键盘 / 偏好逻辑据此跳过）
    func paneIfLoaded(_ tab: MenuPanelTab) -> MenuPanelPaneView? {
        paneHost.pane(for: tab) as? MenuPanelPaneView
    }

    // 以下具体类型入口供数据转发、键盘与分页偏好扩展读取（跨文件访问故为 internal）

    /// 已装配的网络页
    var networkPaneIfLoaded: NetworkPaneView? { paneIfLoaded(.network) as? NetworkPaneView }
    /// 已装配的额度页
    var billingPaneIfLoaded: BillingPaneView? { paneIfLoaded(.credits) as? BillingPaneView }
    /// 已装配的 Token 页
    var tokenPaneIfLoaded: TokenPaneView? { paneIfLoaded(.token) as? TokenPaneView }
    /// 已装配的系统页
    var systemPaneIfLoaded: SystemPaneView? { paneIfLoaded(.system) as? SystemPaneView }

    // MARK: - 各分页（首次读到才建）

    /// 网络页
    var networkPane: NetworkPaneView { typedPane(.network) }
    /// 传送页
    var transferPane: TransferPaneView { typedPane(.transfer) }
    /// 额度页
    var billingPane: BillingPaneView { typedPane(.credits) }
    /// Token 页
    var tokenPane: TokenPaneView { typedPane(.token) }
    /// 系统页
    var systemPane: SystemPaneView { typedPane(.system) }

    /// 取指定具体类型的页（未装配先装配）—— 造页闭包按分页登记，类型不符属装配错误
    private func typedPane<T: MenuPanelPaneView>(_ tab: MenuPanelTab) -> T {
        let pane = ensurePaneLoaded(tab)
        guard let typed = pane as? T else {
            assertionFailure("分页 \(tab.stableID) 的装配件类型与调用方预期不一致")
            return pane as! T
        }
        return typed
    }

    // MARK: - 装配

    /// 确保某分页已装配（切页与取证路径显式调用；已装配则原样返回，不重建）
    @discardableResult
    func ensurePaneLoaded(_ tab: MenuPanelTab) -> MenuPanelPaneView {
        if let pane = paneHost.ensure(tab) as? MenuPanelPaneView { return pane }
        // 容器里没有这一页的声明：开发期立刻暴露，release 下给一个空页让面板仍可用
        assertionFailure("分页 \(tab.stableID) 没有装配声明")
        return MenuPanelPaneView()
    }

    // MARK: - 当前页

    /// 应用当前分页：先装配当前页，再释放其余已装配页（内存优先）
    ///
    /// 为什么释放而不是只隐藏：实测切过一遍后五页全常驻（+43 MB），而同一时刻用户只看得到一页。
    /// 下次切回按首次装配路径重建（与首次切页同成本，实测约 100 ms），
    /// 装配回调会重新挂、首屏数据会重新补。保留谁由容器算：当前页 + 常驻（网络页）。
    // 放宽为 internal：分页偏好事件驱动切页后要重应用，见 MenuPanelView+TabPreferences.swift
    func applyTab() {
        // 本次切页是否首次装配：先清零，本方法内装配成功才置 true（控制器据此补首屏数据）
        didAssembleCurrentPane = false
        // 容器保证当前页一定在树里（被释放过也会重新装配 + 回调补首屏数据）
        paneHost.show(currentTab)
        // 保留页里只有当前页可见：常驻的网络页在别的分页时也得收起来
        for (tab, pane) in paneHost.panes { pane.isHidden = tab != currentTab }
        tabBar.selected = currentTab
    }

    /// 释放除常驻页与指定分页外的所有已装配页（收起时用）
    ///
    /// 判据在容器里（已装配 − 保留集合），并顺带让 malloc 把空闲页还给系统。
    /// - Parameter keepingCurrent: 面板收起传 false（只留常驻页，当前页也交还）；
    ///   默认 true 时当前页恒受保护。收起放掉当前页是安全的：`show` 保证它下次一定重装配。
    func releasePanes(except kept: Set<MenuPanelTab>, keepingCurrent: Bool = true) {
        paneHost.releaseAll(except: kept, keepingCurrent: keepingCurrent)
    }

    /// 当前可见分页（键盘遍历、高度计算都用它；调用时一定已装配）
    // 放宽为 internal：键盘扩展（MenuPanelView+Keyboard）与高度计算跨文件使用
    var activePane: MenuPanelPaneView { ensurePaneLoaded(currentTab) }
}
