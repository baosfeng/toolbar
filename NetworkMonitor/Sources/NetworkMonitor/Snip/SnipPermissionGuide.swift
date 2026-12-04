import AppKit
import NetworkMonitorCore
import NetworkMonitorDesign
import NetworkMonitorUI

// MARK: - 屏幕录制权限引导

/// 缺屏幕录制权限时的可操作引导 —— 非模态小窗，权限一到位就自己消失
///
/// 为什么不用 `NSAlert.runModal()`：模态弹窗把 App 卡在自己的事件循环里，用户去系统设置
/// 勾完权限、切回来时窗口**还挂在屏幕上**，必须再点一次「稍后」才消失。
///
/// 关闭有四条路，全部收敛到 `SnipPermissionPanel.dismiss(reason:)`。
/// 深链与 preflight 不在本文件：URL 只在 `SystemPermissionCenter.openSettings(for:)` 拼一次，
/// 授权判定只走注入的 `SystemPermissionProviding`（与设置页同一份读数）。
@MainActor
enum SnipPermissionGuide {

    /// 权限协议的弱绑定（组合根在启动装配时登记一次）——
    /// 由引导自己持有、而不是让 `SnipController` 多存字段：截图编排只管「缺权限时叫一声」。
    private static weak var boundPermissions: (any SystemPermissionProviding)?

    /// 当前在屏的引导窗 —— 防重复的唯一真源（再触发只提到最前，不叠第二个）
    private static var current: SnipPermissionPanel?

    /// 登记权限协议（组合根启动时调用一次）
    static func bind(permissions: any SystemPermissionProviding) {
        boundPermissions = permissions
    }

    /// 缺权限时弹引导；协议还没绑定时只记日志（不静默失败，也不自拼深链）
    static func presentIfNeeded(logger: LoggingService) {
        guard let permissions = boundPermissions else {
            logger.warning("缺少屏幕录制权限，且权限中心尚未装配：本次不弹引导")
            return
        }
        present(permissions: permissions, logger: logger)
    }

    /// 弹出引导（非模态，立即返回）
    static func present(permissions: any SystemPermissionProviding,
                        logger: LoggingService) {
        // 已授权就不该再弹：可能是刚在系统设置勾完、快照已回填才按下的截图热键
        guard !permissions.snapshot.state(for: .screenCapture).isGranted else {
            logger.info("屏幕录制权限已授权：不再弹引导")
            return
        }
        // 防重复：同一个窗口在屏时只提到最前，否则连按热键会在屏上叠出一摞一样的引导
        if let panel = current, panel.isVisible {
            panel.bringToFront()
            logger.info("权限引导已在屏：提到最前，不叠第二个")
            return
        }
        current = nil
        logger.warning("缺少屏幕录制权限，弹出非模态引导")
        let panel = SnipPermissionPanel(permissions: permissions, logger: logger)
        current = panel
        panel.show()
    }

    /// 窗口收尾后清引用（关窗逻辑在窗口身上，这里只管登记关系）
    static func didClose(_ panel: SnipPermissionPanel) {
        if current === panel { current = nil }
    }
}

// MARK: - 引导窗口

/// 引导小窗：`.nonactivatingPanel` + floating 层级，全程不切激活策略
///
/// 菜单栏 App 是 `.accessory`，借出 `.regular` 会在 Dock 闪出图标（`SnipForegroundPolicy` 的口径）；
/// `.nonactivatingPanel` + `canBecomeKey` 自己就能成为 key window，Esc 与回车不必靠 App 变前台。
@MainActor
final class SnipPermissionPanel: NSPanel, NSWindowDelegate {

    /// 几何口径 —— 单处可调，避免散落魔法数
    private enum Layout {
        static let width: CGFloat = 420
        static let inset: CGFloat = 18
        static let gap: CGFloat = 10
        static let corner: CGFloat = 12
        static let titleHeight: CGFloat = 17
        static let statusHeight: CGFloat = 14
        static let buttonGap: CGFloat = 8
        static let buttonHeight: CGFloat = 24
    }

    private let permissions: any SystemPermissionProviding
    private let logger: LoggingService
    /// 行内实时状态（订阅后更新，让用户看到当场变化）
    private let statusLabel = NSTextField(labelWithString: "")
    /// 快照订阅 token（收尾必须退订）
    private var observerToken: UUID?
    /// 应用失活观察者（切走去授权那一刻）
    private var deactivationObserver: NSObjectProtocol?
    /// 四条关闭路径可能同时命中，重复 close 会丢 AppKit 告警
    private var isDismissing = false

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(permissions: any SystemPermissionProviding, logger: LoggingService) {
        self.permissions = permissions
        self.logger = logger
        let entry = permissions.snapshot.entry(for: .screenCapture)
        let body = Self.bodyText(entry: entry, appPath: permissions.appPath)
        let bodyHeight = Self.textHeight(body, font: Self.bodyFont,
                                         width: Layout.width - Layout.inset * 2)
        let height = Layout.inset * 2 + Layout.titleHeight + Layout.gap + bodyHeight
            + Layout.gap + Layout.statusHeight + Layout.gap + Layout.buttonHeight
        super.init(contentRect: NSRect(x: 0, y: 0, width: Layout.width, height: height),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        // .floating 就够：screenSaver 层级留给截图覆盖层，别跟它抢
        level = .floating
        isFloatingPanel = true
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        // NSWindow 默认 close 时释放自己，而 `SnipPermissionGuide.current` 仍持引用，
        // 第二次触发就是 use-after-free（`SnipHintWindow` 踩过同一个坑）
        isReleasedWhenClosed = false
        delegate = self
        buildContent(entry: entry, body: body, bodyHeight: bodyHeight)
        centerOnActiveScreen()
    }

    isolated deinit {
        // 兜底：正常路径由 dismiss 退订
        if let token = observerToken { permissions.removeObserver(token) }
        if let observer = deactivationObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    // MARK: 上屏与提最前

    /// 上屏：先抢前台，再订阅快照
    ///
    /// 订阅放在上屏之后：`addObserver` 会立刻回调一次当前快照，若先订阅，
    /// 那次回调会在窗口还没露面时就把自己关掉（看起来像「没弹」）。
    func show() {
        // 走 SnipForegroundPolicy 的口径：只 activate，不切激活策略（切了 Dock 就出图标）
        SnipForegroundPolicy.claimForeground()
        makeKeyAndOrderFront(nil)
        observerToken = permissions.addObserver { [weak self] snapshot in
            self?.apply(snapshot)
        }
        deactivationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main) { [weak self] _ in
                Task { @MainActor in self?.dismiss(reason: "应用失去焦点（用户切走去授权）") }
            }
    }

    /// 已有一个在屏时的再触发：只提最前（不新建）
    func bringToFront() {
        centerOnActiveScreen()
        orderFrontRegardless()
        makeKey()
    }

    // MARK: 快照 → 关窗

    /// 快照变化：更新状态行，授权到位就自己走
    private func apply(_ snapshot: SystemPermissionSnapshot) {
        let entry = snapshot.entry(for: .screenCapture)
        statusLabel.stringValue = "当前状态：\(entry.label)"
        guard entry.state.isGranted else { return }
        // 延后一拍再关：这次回调是在权限链遍历订阅者的循环里发出的，
        // 当场退订会改动正在遍历的字典；交给下一轮主线程就避开这个重叠
        Task { @MainActor [weak self] in self?.dismiss(reason: "屏幕录制已授权") }
    }

    // MARK: 关闭（唯一收尾路径）

    func dismiss(reason: String) {
        guard !isDismissing else { return }
        isDismissing = true
        logger.info("权限引导关闭：\(reason)")
        if let token = observerToken {
            observerToken = nil
            permissions.removeObserver(token)
        }
        if let observer = deactivationObserver {
            deactivationObserver = nil
            NotificationCenter.default.removeObserver(observer)
        }
        orderOut(nil)
        close()
        SnipPermissionGuide.didClose(self)
    }

    /// Esc 与「稍后」同路径
    override func cancelOperation(_ sender: Any?) {
        dismiss(reason: "按 Esc")
    }

    /// 失焦只关「人离开了本应用」：应用仍在前台时多半是自己别的窗口拿了焦点，
    /// 那一刻用户还在本应用里，收掉反而是打断
    func windowDidResignKey(_ notification: Notification) {
        guard !NSApp.isActive else { return }
        dismiss(reason: "窗口失焦")
    }

    // MARK: 按钮

    @objc private func grantTapped() {
        guard !isDismissing else { return }
        logger.info("权限引导：点「授权」，先登记再跳转系统设置")
        // request 内部是「先同步请求（把应用写进清单并弹一次系统框）→ 再跳设置」，
        // 两步都不在本文件 —— 深链与系统 API 的唯一出口是权限中心
        permissions.request(.screenCapture)
        // 引导随即收掉：floating 面板会浮在系统设置窗口之上，正是「弹窗还挂着」那个观感
        dismiss(reason: "已请求授权并跳转系统设置")
    }

    @objc private func revealTapped() {
        guard !isDismissing else { return }
        logger.info("权限引导：在 Finder 中显示应用包")
        permissions.revealAppInFinder()
        dismiss(reason: "已在 Finder 中显示")
    }

    @objc private func laterTapped() {
        dismiss(reason: "用户点稍后")
    }

    // MARK: 定位

    /// 放在鼠标所在屏幕的视觉中心略偏上：用户刚按完截图热键，视线还在那儿
    private func centerOnActiveScreen() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        setFrameOrigin(NSPoint(x: visible.midX - frame.width / 2,
                               y: visible.midY - frame.height / 2 + 60))
    }
}

// MARK: - 内容装配

private extension SnipPermissionPanel {

    /// 字号取面板令牌（与详情页同一档，别在弹窗里另立一套）
    static var titleFont: NSFont { .systemFont(ofSize: 13, weight: .semibold) }
    static var bodyFont: NSFont { PaneCardStyle.bodyFont }
    static var buttonFont: NSFont { PaneCardStyle.bodyFont }

    /// 正文：现状 + 点授权会发生什么 + 在列表里怎么找到本应用
    static func bodyText(entry: SystemPermissionEntry, appPath: String) -> String {
        """
        \(entry.detail)

        点「授权」会把 \(AppIdentity.displayName) 登记进「\(SystemPermissionKind.screenCapture.settingsPaneName)」的清单并弹一次系统提示；
        勾上开关后需重启应用才生效。

        \(entry.manualAddGuide(appPath: appPath))
        """
    }

    /// 换行高度单点口径：先按宽度量出需要几行，再向上取整
    static func textHeight(_ text: String, font: NSFont, width: CGFloat) -> CGFloat {
        let rect = (text as NSString).boundingRect(
            with: NSSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font])
        // +2：不同字号的 leading 取整会差半行，留余量避免末行被截
        return ceil(rect.height) + 2
    }

    func label(_ text: String, font: NSFont, color: NSColor, frame: NSRect) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = font
        field.textColor = color
        field.frame = frame
        return field
    }

    func button(_ title: String, action: Selector, isPrimary: Bool = false) -> NSButton {
        let item = NSButton(title: title, target: self, action: action)
        item.bezelStyle = .rounded
        item.controlSize = .regular
        item.font = Self.buttonFont
        // 回车走主按钮：用户的目标动作是「授权」，不是「稍后」
        if isPrimary { item.keyEquivalent = "\r" }
        item.sizeToFit()
        // 高度锁到布局预留的那一档：sizeToFit 会随系统字号浮动，放任它就会压到状态行上
        item.frame.size.height = Layout.buttonHeight
        return item
    }

    /// 从顶边往下排（NSView 原点在左下，故 y 递减）
    func buildContent(entry: SystemPermissionEntry, body: String, bodyHeight: CGFloat) {
        let contentWidth = Layout.width - Layout.inset * 2
        let backdrop = NSVisualEffectView(frame: NSRect(origin: .zero, size: frame.size))
        backdrop.material = .hudWindow
        backdrop.blendingMode = .behindWindow
        backdrop.state = .active
        backdrop.wantsLayer = true
        backdrop.layer?.cornerRadius = Layout.corner
        backdrop.layer?.masksToBounds = true

        var y = frame.height - Layout.inset - Layout.titleHeight
        backdrop.addSubview(label("需要「\(entry.title)」权限", font: Self.titleFont,
                                  color: PaneCardStyle.primaryText,
                                  frame: NSRect(x: Layout.inset, y: y, width: contentWidth,
                                                height: Layout.titleHeight)))

        y -= Layout.gap + bodyHeight
        let bodyView = NSTextField(wrappingLabelWithString: body)
        bodyView.font = Self.bodyFont
        bodyView.textColor = PaneCardStyle.secondaryText
        bodyView.frame = NSRect(x: Layout.inset, y: y, width: contentWidth, height: bodyHeight)
        backdrop.addSubview(bodyView)

        y -= Layout.gap + Layout.statusHeight
        statusLabel.font = PaneCardStyle.rowNameFont
        statusLabel.textColor = PaneCardStyle.tertiaryText
        statusLabel.stringValue = "当前状态：\(entry.label)"
        statusLabel.frame = NSRect(x: Layout.inset, y: y, width: contentWidth,
                                   height: Layout.statusHeight)
        backdrop.addSubview(statusLabel)

        // 按钮行靠右，主按钮在最右（macOS 对话框次序）
        let buttons = [button("稍后", action: #selector(laterTapped)),
                       button("在 Finder 中显示", action: #selector(revealTapped)),
                       button("授权", action: #selector(grantTapped), isPrimary: true)]
        var x = Layout.width - Layout.inset
        for item in buttons.reversed() {
            x -= item.frame.width
            item.setFrameOrigin(NSPoint(x: x, y: Layout.inset))
            backdrop.addSubview(item)
            x -= Layout.buttonGap
        }
        contentView = backdrop
    }
}
