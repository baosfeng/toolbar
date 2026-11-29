import AppKit

// MARK: - 面板分页进树动作（装配容器与面板之间的适配）

/// 分页「进树」在面板里到底做什么 —— 按职责从 `MenuPanelView+Panes.swift` 拆出
///
/// 装配容器（`AssemblablePaneHost`）只管「页在不在、该释放谁」；「从哪个位置入栈、
/// 宽度怎么撑、系统页回调什么时候挂」是面板独有的差异，统一收在这里；
/// 「声明造页 / 确保装配 / 切页释放」仍留在 `MenuPanelView+Panes.swift`。
extension MenuPanelView {

    // MARK: - 装配声明

    /// 按分页注册表注册每一页：造页闭包 + 「装好就挂动作回调」
    ///
    /// 注册表里没有的分页在开发期 assertionFailure、release 下装一个空页（面板仍可用），
    /// 与改造前 `ensurePaneLoaded` 的兜底等价。
    func registerPaneDeclarations() {
        paneHost.mount = { [weak self] tab, pane in
            self?.mountPane(pane, for: tab)
        }
        for tab in MenuPanelTab.allCases {
            let module = paneModules.module(for: tab)
            paneHost.register(tab,
                              make: {
                                  guard let module else {
                                      assertionFailure("分页 \(tab.stableID) 未在 PaneModuleRegistry 注册")
                                      return MenuPanelPaneView()
                                  }
                                  return module.makePane()
                              },
                              didShow: { [weak self] pane in
                                  guard let pane = pane as? MenuPanelPaneView else { return }
                                  self?.onPaneAssembled?(tab, pane)
                              })
        }
    }

    // MARK: - 进树动作

    /// 把新页装进 `paneStack`（面板的宿主差异）
    ///
    /// 显隐 → 按分页声明序入栈 → 宽度约束 → 系统页回调 → 解析布局。
    /// 按分页序占位：分页条与数字键口径同序，隐藏页的相对位置因此保持稳定；
    /// 各页都撑满面板内容宽度（NSStackView 的 leading 对齐不会自动拉伸子视图）；
    /// 首次进树先解析一次布局：紧随其后的高度计算只布局当前页子树，
    /// 未解析宽度的新页会把 popover 高度算偏（表现为切页瞬间高度跳一下）。
    private func mountPane(_ pane: NSView, for tab: MenuPanelTab) {
        guard let pane = pane as? MenuPanelPaneView else { return }
        pane.isHidden = tab != currentTab
        paneStack.insertArrangedSubview(pane, at: min(stackIndex(for: tab),
                                                     paneStack.arrangedSubviews.count))
        pane.widthAnchor.constraint(equalTo: paneStack.widthAnchor).isActive = true
        // 装的就是当前页：控制器据此补一次该页全量刷新，避免切过去是空的
        if tab == currentTab { didAssembleCurrentPane = true }
        if tab == .system { bindSystemPaneCallbacks(on: pane) }
        layoutSubtreeIfNeeded()
    }

    /// 新页应插入的下标 —— 已装配的页按 `MenuPanelTab` 声明顺序占位
    private func stackIndex(for tab: MenuPanelTab) -> Int {
        let order = MenuPanelTab.allCases
        guard let rank = order.firstIndex(of: tab) else { return paneStack.arrangedSubviews.count }
        return order.prefix(rank).filter { paneHost.isAssembled($0) }.count
    }

    /// 系统页回调绑定（进出详情 → 高度重算 / 滚回顶部 / 焦点还给卡片）
    ///
    /// 懒装配后不能在 init 里挂：那会立刻把系统页建出来。改为该页首次进树时挂一次。
    private func bindSystemPaneCallbacks(on pane: MenuPanelPaneView) {
        guard let system = pane as? SystemPaneView else { return }
        system.onContentHeightChange = { [weak self] in
            guard let self else { return }
            // 二级详情是结构变化：立即重算，避免高度滞后于翻页
            self.delegate?.menuPanelViewDidChangeHeight(self)
        }
        system.onRequestScrollToTop = { [weak self] in
            self?.scrollToTop()
        }
        system.onRestoreCardFocus = { [weak self] card in
            self?.focus(card: card)
        }
    }
}
