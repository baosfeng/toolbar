import AppKit
import NetworkMonitorDesign

// MARK: - 设置分类进树动作（装配容器与设置窗口之间的适配）

/// 分类「进树」在设置窗口里到底做什么 —— 按职责从 `SettingsWindow.swift` 拆出
///
/// 装配容器（`AssemblablePaneHost`）只管「页在不在、该释放谁」；「撑满内容区四边、
/// 装好后刷新首屏并播入场动画」是设置页独有的差异，统一收在这里；
/// 窗口容器与切页入口仍在 `SettingsWindow.swift`。
extension SettingsWindow {

    /// 按分类注册表逐条注册：造页闭包 + 「装好就刷新首屏并播入场动画」
    ///
    /// 注册表里没登记的分类由 `select` 先挡住（记 warning 并保留上一页）；
    /// 这里闭包仍给占位页兜底：依赖恰好在这一刻不可用也不让整窗变白。
    func registerPanes() {
        paneHost.mount = { [weak self] _, pane in
            self?.mountPane(pane)
        }
        for section in SettingsSection.allCases {
            paneHost.register(section,
                              make: { [weak self] in
                                  guard let pane = self?.modules.makePane(for: section) else {
                                      return SettingsUnavailablePane(
                                          section: section,
                                          message: "该页暂时无法创建，请重开设置。")
                                  }
                                  return pane
                              },
                              didShow: { [weak self] pane in
                                  self?.didShowPane(pane)
                              })
        }
    }

    /// 进树动作（设置页的宿主差异）：页撑满内容区四边
    private func mountPane(_ pane: NSView) {
        pane.translatesAutoresizingMaskIntoConstraints = false
        contentContainer.addSubview(pane)
        NSLayoutConstraint.activate([
            pane.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor,
                                          constant: SettingsTheme.contentInset),
            pane.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor,
                                           constant: -SettingsTheme.contentInset),
            pane.topAnchor.constraint(equalTo: contentContainer.topAnchor,
                                      constant: SettingsTheme.contentInset),
            pane.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor,
                                         constant: -SettingsTheme.contentInset),
        ])
    }

    /// 装好后刷新外部状态并播入场动画 —— 首次装配与重建都走这里
    ///
    /// 入场过渡：页头与卡片逐张淡入 + 上移（跟随「减弱动态效果」与渲染档，见 MotionKit）。
    /// 不做过渡时整块内容硬切，11 个分类之间切换会显得很「表格」。
    private func didShowPane(_ pane: NSView) {
        guard let pane = pane as? SettingsPaneView else { return }
        pane.refresh()
        pane.page.animateEntrance()
    }
}
