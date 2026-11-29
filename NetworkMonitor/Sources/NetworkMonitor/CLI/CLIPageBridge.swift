import AppKit
import NetworkMonitorCore
import NetworkMonitorUI

// MARK: - CLI 页面命令接收端

/// 运行中的 app 监听 CLI 页面命令，按动作分派：打开页面 / 交给 nmcli 截图 / app 内离屏出图
///
/// 与旧探针通道的区别（这是本文件存在的全部理由）：
/// - 探针：带 `NM_*` 环境变量另起一个进程 → 离屏渲染 → `exit(0)`。用户正在用的那个进程帮不上忙，
///   取证必须先把 app 杀掉再重开，跑完还少一个实例。
/// - 本通道：对**已在运行**的进程投一条分布式通知，按动作处理完原地返回；不读环境变量、不退出、不改偏好。
///
/// 两个动作的副作用差别很大，所以动作随命令一起下发（`CLIPageAction`）：
/// - `shot`：真的把页面打开（面板弹出来 / 设置窗口跳前台），由 nmcli 用 screencapture 抓窗口；
/// - `render`：**不弹任何窗口**，把页面画成位图落盘，回执像素尺寸与字节数。
///
/// 失败也必须回执：只回成功的话，调用方拿不到原因、只能干等到超时，
/// 而超时文案会误导成「app 没在跑 / 版本太旧」。
@MainActor
final class CLIPageBridge {

    static let shared = CLIPageBridge()

    private var observer: NSObjectProtocol?
    /// 弱引用：桥的生命周期跟进程一致，但不应把协调器钉住
    private weak var coordinator: AppCoordinator?

    private init() {}

    /// 装配（组合根启动末尾调用一次；重复调用无副作用）
    func start(coordinator: AppCoordinator) {
        self.coordinator = coordinator
        guard observer == nil else { return }
        observer = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name(CLIPageChannel.commandName),
            object: nil,
            queue: .main
        ) { [weak self] notification in
            // 通知回调不保证在主线程语义上：先把 userInfo 收成一份纯值命令再跳回主线程。
            // 直接捕获 userInfo（[AnyHashable: Any]）会跨隔离域带一个非 Sendable 字典。
            guard let command = CLIPageCommand(userInfo: notification.userInfo) else { return }
            Task { @MainActor in self?.handle(command) }
        }
    }

    /// 一条命令的纯值形态 —— 跨隔离域传进主线程用的载体
    struct CLIPageCommand {
        let target: String
        let request: String?
        let action: CLIPageAction
        let outputPath: String?
        let scale: Int?
        let appearance: String?

        init?(userInfo: [AnyHashable: Any]?) {
            guard let userInfo else { return nil }
            target = userInfo[CLIPageChannel.keyTarget] as? String ?? "current"
            request = userInfo[CLIPageChannel.keyRequest] as? String
            // 动作缺省按 shot 处理：旧版 nmcli 只发 target，语义就是「打开后我来截」
            action = (userInfo[CLIPageChannel.keyAction] as? String)
                .flatMap(CLIPageAction.init(rawValue:)) ?? .shot
            outputPath = userInfo[CLIPageChannel.keyOutputPath] as? String
            scale = Self.intValue(userInfo[CLIPageChannel.keyScale])
            appearance = userInfo[CLIPageChannel.keyAppearance] as? String
        }

        /// 分布式通知的 userInfo 传 Int 时可能被桥接成 NSNumber / String，两种都认
        static func intValue(_ raw: Any?) -> Int? {
            if let value = raw as? Int { return value }
            if let value = raw as? NSNumber { return value.intValue }
            if let value = raw as? String { return Int(value) }
            return nil
        }
    }

    /// 处理一条命令
    private func handle(_ command: CLIPageCommand) {
        guard let coordinator else { return }
        guard let target = CLIPageTarget.parse(command.target) else {
            postFailure(target: command.target, request: command.request,
                        message: "未知页面「" + command.target + "」")
            return
        }
        switch command.action {
        case .render:
            performRender(target: target, command: command, coordinator: coordinator)
        case .open, .shot:
            performOpen(target: target, action: command.action,
                        request: command.request, coordinator: coordinator)
        }
    }

    // MARK: - 打开（open / shot）

    private func performOpen(target: CLIPageTarget, action: CLIPageAction,
                             request: String?, coordinator: AppCoordinator) {
        var windowNumber = 0
        switch target {
        case .current:
            windowNumber = coordinator.menuBarManager?.panel.popover.contentViewController?.view.window?.windowNumber ?? 0
        case .clipboard:
            coordinator.clipboardPanel?.show()
            // 剪贴板面板的 window 是控制器私有持有，这里按类型在 app 窗口表里找，
            // 不给控制器新增只读属性（同族行数门禁只允许变小，不为一个取证入口增长生产类）
            windowNumber = NSApp.windows.first { $0 is ClipboardPanel && $0.isVisible }?.windowNumber ?? 0
        case .menu(let tabID):
            coordinator.menuBarManager?.showPanelForCLIPage(tabID: tabID)
            windowNumber = coordinator.menuBarManager?.panel.popover.contentViewController?.view.window?.windowNumber ?? 0
        case .settings(let sectionID):
            let section = sectionID.flatMap { SettingsSection(rawValue: $0) }
            coordinator.showSettings(section: section)
            windowNumber = coordinator.settingsWindow?.window.windowNumber ?? 0
        }
        postReceipt(target: target, request: request,
                    payload: [CLIPageChannel.keyWindowNumber: windowNumber])
        coordinator.logger.debug("CLI 页面命令：" + action.rawValue + " " + target.rawValue
                                 + "（window=" + String(windowNumber) + "）")
    }

    // MARK: - 离屏渲染（render）

    /// 离屏出图 —— 全程不打开任何窗口
    ///
    /// 参数解析与边界校验都在 `CLIPageRenderOptions.parse`（可被 TestRunner 断言）；
    /// 这里只负责把"渲染"这件事接到组合根上，并把结果 / 失败原因回执给 nmcli。
    private func performRender(target: CLIPageTarget, command: CLIPageCommand,
                               coordinator: AppCoordinator) {
        let request = command.request
        guard let path = command.outputPath, !path.isEmpty else {
            postFailure(target: target.rawValue, request: request, message: "render 缺少落盘路径")
            return
        }
        guard let options = CLIPageRenderOptions.parse(scale: command.scale,
                                                       appearance: command.appearance) else {
            postFailure(target: target.rawValue, request: request,
                        message: "渲染参数非法（scale 只能是 1 或 2，appearance 只能是 light / dark）")
            return
        }
        do {
            let result = try OffscreenPageRenderer.render(target: target, options: options,
                                                          path: path, coordinator: coordinator)
            postReceipt(target: target, request: request, payload: [
                CLIPageChannel.keyPixelWidth: result.pixelWidth,
                CLIPageChannel.keyPixelHeight: result.pixelHeight,
                CLIPageChannel.keyBytes: result.bytes,
                CLIPageChannel.keyScale: options.scale,
            ])
            coordinator.logger.debug("CLI 离屏渲染：" + target.rawValue + " → " + result.path
                                     + "（" + String(result.pixelWidth) + "x" + String(result.pixelHeight)
                                     + "，" + options.describe + "）")
        } catch {
            let message = (error as? OffscreenPageRenderer.Failure)?.description
                ?? error.localizedDescription
            postFailure(target: target.rawValue, request: request, message: message)
            coordinator.logger.warning("CLI 离屏渲染失败：" + target.rawValue + " — " + message)
        }
    }

    // MARK: - 回执

    /// 成功回执 —— 带上目标已就位的证据（窗口号 / 像素尺寸 / 字节数等，由动作决定）
    private func postReceipt(target: CLIPageTarget, request: String?, payload: [String: Any]) {
        var userInfo: [String: Any] = [
            CLIPageChannel.keyTarget: target.rawValue,
            CLIPageChannel.keyRequest: request ?? "",
        ]
        for (key, value) in payload { userInfo[key] = value }
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name(CLIPageChannel.receiptName),
            object: nil,
            userInfo: userInfo,
            deliverImmediately: true
        )
    }

    /// 失败回执 —— 必须发，否则调用方分不清「命令没送到」与「送到了一个办不成的命令」
    private func postFailure(target: String, request: String?, message: String) {
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name(CLIPageChannel.receiptName),
            object: nil,
            userInfo: [
                CLIPageChannel.keyTarget: target,
                CLIPageChannel.keyRequest: request ?? "",
                CLIPageChannel.keyError: message,
            ],
            deliverImmediately: true
        )
    }
}
