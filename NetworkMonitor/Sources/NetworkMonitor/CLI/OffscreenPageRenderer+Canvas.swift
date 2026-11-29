import AppKit
import NetworkMonitorCore
import NetworkMonitorDesign
import NetworkMonitorUI

// MARK: - 离屏画布：造页（菜单面板 / 设置页）

/// 造画布 —— 两类页面各一条：菜单面板复用运行中的真面板，设置页临时造窗口
///
/// 共同点：**都不进入可见窗口列表**。设置页借窗口只为让 NSScrollView 排出正确几何，
/// 排完立刻把视图摘出来（窗口路径的取图接口对从未显示过的窗口返回空白）。
extension OffscreenPageRenderer {

    // MARK: 菜单面板

    /// 造面板画布：**复用正在跑的那个 MenuPanelView**
    ///
    /// 为什么不新造一个 MenuPanelView：面板的视图树是「懒装配 + 数据推送」驱动的，
    /// 新造的空面板没有做过一次 refreshAll，出来是一屏「—」，比没有图更糟。
    static func makeMenuCanvas(tabID: String?,
                               coordinator: AppCoordinator) throws -> Canvas {
        guard let panel = coordinator.menuBarManager?.panel else {
            throw Failure.emptyPage("菜单面板尚未装配（组合根还没建 MenuBarManager）")
        }
        let content = panel.content
        // 切页是有副作用的：render 之后运行中的面板会停在这一页。
        // 记下原来那一页，渲染完切回去 —— 用户下次点开面板看到的还是他自己走之前的那页。
        let previousTab = content.currentTab
        // 切到目标分页：走真实切页路径 → 装配该页 + 挂动作 + 补首屏数据
        if let tabID {
            guard let tab = MenuPanelTab.allCases.first(where: { $0.stableID == tabID }) else {
                throw Failure.unsupportedTarget("菜单面板没有「" + tabID + "」这一页（nmcli page list 看可用目标）")
            }
            content.select(tab: tab)
        }
        // 首屏数据：用户的真面板可能久未刷新（收起态只记账不渲染），
        // 这里补一帧「打开面板时会做的那套刷新」，否则离屏图上的数字停在上一次打开时。
        panel.refreshForEvidence()
        // 排版：先按上限高度算一遍自然高，再按自然高重排一次（与真机打开时的两步一致）
        content.translatesAutoresizingMaskIntoConstraints = true
        content.frame = NSRect(x: 0, y: 0, width: MenuPanelStyle.panelWidth, height: MenuPanelStyle.maxHeight)
        content.layoutSubtreeIfNeeded()
        let height = min(max(content.desiredContentHeight, 180), MenuPanelStyle.maxHeight)
        content.frame = NSRect(x: 0, y: 0, width: MenuPanelStyle.panelWidth, height: height)
        content.layoutSubtreeIfNeeded()
        // 还原布局模式：面板在窗口里走 auto layout，离屏期间临时切成 frame 布局，
        // 不还原会让下次真正展开时的伸缩行为变样（而且很难查）。
        return Canvas(view: content, size: NSSize(width: MenuPanelStyle.panelWidth, height: height),
                      finish: {
            content.translatesAutoresizingMaskIntoConstraints = false
            content.needsLayout = true
            // 还原用户原本停留的分页（面板此刻是收起的，切回去不会闪）
            if content.currentTab != previousTab {
                content.select(tab: previousTab)
            }
        })
    }

    // MARK: 设置窗口

    /// 造设置页画布
    ///
    /// 每次临时新建一个设置窗口（即使已经有一个开着）：窗口只用来承载视图树并让它排对版式，
    /// 排完立刻销毁，用户手上的窗口一个像素都不动。
    static func makeSettingsCanvas(sectionID: String?,
                                   coordinator: AppCoordinator) throws -> Canvas {
        let section = sectionID.flatMap { SettingsSection(rawValue: $0) }
        if sectionID != nil, section == nil {
            throw Failure.unsupportedTarget("设置没有「" + (sectionID ?? "") + "」这一分类")
        }
        guard let factory = coordinator.settingsWindowFactory, let window = factory() else {
            throw Failure.emptyPage("设置窗口工厂未就绪（额度状态管理器还没装配完）")
        }
        // 窗口必须活到落盘之后：close() 会拆掉 contentView（windowWillClose 里 releaseEverything），
        // 提前关掉会让正在抓的视图树中途断掉。关窗动作挂在 finish 上，而不是 defer。
        var canvas = try settingsCanvas(window: window, section: section ?? .general)
        canvas.appendFinish {
            window.close()
            MemoryReclaimer.releaseFreePages()
        }
        return canvas
    }

    /// 设置页的离屏合成 —— 「侧栏 + 当前页」两块抓，按真实几何拼
    ///
    /// 为什么不是抓窗口根视图（这是实测踩出来的形状）：
    /// - 内容区在 NSScrollView 里，**从未显示过的窗口**抓根视图时滚动内容不参与绘制，
    ///   出来只有侧栏、右边整块空白；
    /// - 直接抓当前页（SettingsPaneView）却是完整的 —— 它自己就是一棵普通视图树。
    ///
    /// 画布取窗口的可见尺寸（540pt），与用户真正看到的设置窗口一一对应；
    /// 超出一屏的部分本来也要滚动才看得到，不做「整页长图」（那会与真实观感脱钩）。
    private static func settingsCanvas(window: SettingsWindow,
                                       section: SettingsSection) throws -> Canvas {
        window.select(section)
        guard let root = window.rootView, let pane = window.currentPane else {
            throw Failure.emptyPage("设置窗口的「" + section.rawValue + "」页未装配")
        }
        let shell = window.window
        shell.setContentSize(SettingsTheme.windowSize)
        shell.contentView = root
        shell.layoutIfNeeded()
        root.layoutSubtreeIfNeeded()
        let canvasSize = SettingsTheme.windowSize
        // 内容区在窗口里的可视高度：上下各让出内边距
        let visibleHeight = max(1, canvasSize.height - SettingsTheme.contentInset * 2)
        var pieces: [Canvas.Piece] = []
        if let sidebar = root.subviews.first(where: { $0 !== window.contentScroll }) {
            pieces.append(Canvas.Piece(view: sidebar, sourceRect: sidebar.bounds,
                                       destination: NSRect(x: 0, y: 0,
                                                           width: SettingsTheme.sidebarWidth,
                                                           height: canvasSize.height)))
        }
        let paneWidth = max(1, min(pane.bounds.width, canvasSize.width - SettingsTheme.sidebarWidth))
        let visiblePaneHeight = min(visibleHeight, max(1, pane.bounds.height))
        // 取哪一段由视图自身的坐标系决定：设置页的层级是非 flipped（原点在左下），
        // 「顶部」= maxY − 高；flipped 的视图才从 0 开始。抓错方向会拍成「从页面中段开始」。
        let sourceY = pane.isFlipped ? 0 : max(0, pane.bounds.maxY - visiblePaneHeight)
        pieces.append(Canvas.Piece(
            view: pane,
            sourceRect: NSRect(x: 0, y: sourceY, width: paneWidth, height: visiblePaneHeight),
            destination: NSRect(x: SettingsTheme.sidebarWidth + SettingsTheme.contentInset,
                                y: SettingsTheme.contentInset,
                                width: paneWidth,
                                height: visiblePaneHeight)))
        return Canvas(pieces: pieces, size: canvasSize, finish: { shell.contentView = nil })
    }
}
