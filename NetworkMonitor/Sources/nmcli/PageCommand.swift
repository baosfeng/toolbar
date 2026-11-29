import AppKit
import Foundation
import NetworkMonitorUI

// MARK: - 页面输出命令（nmcli page）

/// `nmcli page` —— 让运行中的 app 打开 / 截取 / 离屏渲染指定页面
///
/// 与旧 `NM_*` 探针的区别（这决定了它为什么是新命令而不是保留探针）：
/// - 探针：带环境变量另起一个实例 → 离屏渲染 → `exit(0)`。取证必须先杀掉用户正在用的 app，
///   跑完还少一个进程；而且只能出「构造函数拼出来的假页面」，出不了用户眼前的真页面。
/// - 本命令：给已在运行的实例投一条分布式通知 → app 按动作处理 → 回执 → 收工。
///   全程不重启、不退出、不改偏好，跑完 app 继续正常用。
enum PageCommand {

    /// 发命令后等回执的上限（毫秒）
    static let defaultTimeoutMilliseconds = 5000

    static func run(_ args: Args) throws {
        let action = try args.positional(0, "action")
        switch action {
        case "list":
            listTargets()
        case "open":
            let raw = try args.positional(1, "target")
            let target = try parseTarget(raw)
            let receipt = try send(.open, target: target, timeoutMilliseconds: try timeout(args))
            Out.line("opened " + receipt.target + " window=" + String(receipt.windowNumber))
        case "shot":
            try shot(args)
        case "render":
            try render(args)
        default:
            throw CLIError("未知 page 动作「" + action + "」（可用：list / open / shot / render）")
        }
    }

    // MARK: 动作

    /// 列出可用目标 —— 让调用方不必去源码里翻字符串；同时标出每个目标能不能离屏渲染
    static func listTargets() {
        Out.line("# current 只输出当前已可见页面，不切换；render 列 = 能否离屏出图（- = 不支持）")
        Out.line("target\trender")
        describe("current")
        for id in CLIPageChannel.knownMenuTabIDs {
            describe("menu." + id)
        }
        describe("menu")
        for id in CLIPageChannel.knownSettingsSectionIDs {
            describe("settings." + id)
        }
        describe("settings")
        describe("clipboard")
    }

    private static func describe(_ raw: String) {
        guard let target = CLIPageTarget.parse(raw) else { return }
        Out.line(raw + "\t" + (target.supportsOffscreenRender ? "yes" : "-"))
    }

    /// 打开目标页面并截图落盘（真窗口 + screencapture）
    static func shot(_ args: Args) throws {
        guard let out = args.string("out") else { throw CLIError("缺少 --out <file>") }
        let raw = args.string("target") ?? "current"
        let target = try parseTarget(raw)
        let timeout = try timeout(args)

        let windowNumber: Int
        if target.needsOpening {
            windowNumber = try send(.shot, target: target, timeoutMilliseconds: timeout).windowNumber
        } else {
            windowNumber = try currentVisibleWindowNumber()
        }
        guard windowNumber > 0 else {
            throw CLIError("目标页面没有可用窗口（" + target.rawValue + "）")
        }
        try waitUntilStable(windowNumber: windowNumber)
        // 窗口尺寸稳定 ≠ 画面对齐：面板与卡片有 0.18~0.35s 的进场动效（淡入 + 位移 + 卡片错峰），
        // 尺寸在第一帧就定了，此时截图会拍到半透明的卡片（表现为「某几张卡卡头颜色发灰」）。
        // 这里固定再等一档动效时长，让取证图落到静止态。
        usleep(500_000)
        let result = try Capture.shot(.window(windowNumber), to: out)
        Out.line(result.describe)
    }

    /// 离屏渲染一个页面（app 内画位图，不弹窗口、不抢前台）
    ///
    /// 与 `shot` 的分工：
    /// - `shot`：要**用户眼前真实窗口**的样子（含 popover 阴影 / 圆角 / 玻璃模糊）→ 必须开窗口；
    /// - `render`：只看页面内容本身，且**不能打扰用户** → 全程不起可见窗口。
    static func render(_ args: Args) throws {
        guard let out = args.string("out") else { throw CLIError("缺少 --out <file>") }
        let raw = args.string("target") ?? "menu"
        let target = try parseTarget(raw)
        guard target.supportsOffscreenRender else {
            throw CLIError("目标「" + target.rawValue + "」不支持离屏渲染（可用：menu[.<分页>] / settings[.<分类>]；"
                           + "current 与 clipboard 请用 page shot）")
        }
        let scale = try args.int("scale")
        let appearance = args.string("appearance")
        guard let options = CLIPageRenderOptions.parse(scale: scale, appearance: appearance) else {
            throw CLIError("参数非法：--scale 只能是 1 / 2，--appearance 只能是 light / dark")
        }
        // 落盘路径在本地先转绝对路径：app 是另一个进程、工作目录不同，
        // 相对路径会被写到别的目录去；输出行也用这一份，避免「图存哪了」要靠猜。
        let outputPath = absolutePath(out)
        var payload: [String: Any] = [
            CLIPageChannel.keyOutputPath: outputPath,
            CLIPageChannel.keyScale: options.scale,
        ]
        if let appearance = options.appearance {
            payload[CLIPageChannel.keyAppearance] = appearance.rawValue
        }
        let receipt = try send(.render, target: target, timeoutMilliseconds: try timeout(args), extra: payload)
        // 路径用本地这份（回执里的路径字段是同一份，这里不依赖它）
        Out.line(outputPath + " " + String(receipt.pixelWidth) + "x" + String(receipt.pixelHeight)
                 + " " + String(receipt.bytes) + "B [render " + options.describe + "]")
    }

    // MARK: 跨进程命令

    /// 一条回执
    struct Receipt {
        let target: String
        let windowNumber: Int
        let path: String
        let pixelWidth: Int
        let pixelHeight: Int
        let bytes: Int
        let error: String?
    }

    /// 投命令并等回执
    ///
    /// - Parameters:
    ///   - action: 动作（打开 / 截图 / 离屏渲染）
    ///   - target: 目标页面
    ///   - extra: 动作专属的附加字段（render 的落盘路径 / 倍率 / 外观）
    static func send(_ action: CLIPageAction, target: CLIPageTarget,
                     timeoutMilliseconds: Int, extra: [String: Any] = [:]) throws -> Receipt {
        // 目标 app 必须先跑着：nmcli 从不替你启动实例（起两份实例会争同一个数据库与热键）
        _ = try AppTarget.resolve(defaultAppName)
        let request = UUID().uuidString
        let box = ReceiptBox()
        let center = DistributedNotificationCenter.default()
        let observer = center.addObserver(
            forName: Notification.Name(CLIPageChannel.receiptName),
            object: nil,
            queue: nil
        ) { notification in
            guard let info = notification.userInfo,
                  (info[CLIPageChannel.keyRequest] as? String) == request else { return }
            box.value = info
        }
        defer { center.removeObserver(observer) }

        var userInfo: [String: Any] = [
            CLIPageChannel.keyTarget: target.rawValue,
            CLIPageChannel.keyRequest: request,
            CLIPageChannel.keyAction: action.rawValue,
        ]
        for (key, value) in extra { userInfo[key] = value }
        center.postNotificationName(
            Notification.Name(CLIPageChannel.commandName),
            object: nil,
            userInfo: userInfo,
            deliverImmediately: true
        )

        let deadline = Date().addingTimeInterval(Double(max(100, timeoutMilliseconds)) / 1000)
        while box.value == nil && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }
        guard let info = box.value else {
            // 区分「app 没跑」与「app 版本老旧不认这条命令」：前者是用法问题，后者要升级包
            throw CLIError("等回执超时（" + String(timeoutMilliseconds) + "ms）："
                           + "确认「" + defaultAppName + "」在运行，且这个包是带头 CLI 页面通道的构建")
        }
        if let message = info[CLIPageChannel.keyError] as? String, !message.isEmpty {
            throw CLIError("app 侧渲染失败：" + message)
        }
        return Receipt(target: info[CLIPageChannel.keyTarget] as? String ?? target.rawValue,
                       windowNumber: intValue(info[CLIPageChannel.keyWindowNumber]) ?? 0,
                       path: info[CLIPageChannel.keyOutputPath] as? String ?? "",
                       pixelWidth: intValue(info[CLIPageChannel.keyPixelWidth]) ?? 0,
                       pixelHeight: intValue(info[CLIPageChannel.keyPixelHeight]) ?? 0,
                       bytes: intValue(info[CLIPageChannel.keyBytes]) ?? 0,
                       error: info[CLIPageChannel.keyError] as? String)
    }

    /// 回执盒子 —— 分布式通知回调在别的线程，主线程靠它取结果
    private final class ReceiptBox: @unchecked Sendable {
        var value: [AnyHashable: Any]?
    }

    private static func intValue(_ raw: Any?) -> Int? {
        if let value = raw as? Int { return value }
        if let value = raw as? NSNumber { return value.intValue }
        if let value = raw as? String { return Int(value) }
        return nil
    }

    /// 落盘路径转绝对路径：app 是另一个进程，工作目录不同，相对路径会写到别处去
    private static func absolutePath(_ raw: String) -> String {
        (raw as NSString).isAbsolutePath ? raw : FileManager.default.currentDirectoryPath + "/" + raw
    }

    // MARK: 窗口与稳定判定

    /// 「当前页面」= 目标 app 眼下最上层的可见窗口（菜单面板 layer 25 / 设置窗口 layer 0）
    static func currentVisibleWindowNumber() throws -> Int {
        let target = try AppTarget.resolve(defaultAppName)
        // 取「真正看得见」的窗口里图层最高的那个：菜单面板 / 剪贴板浮层在 layer 25，
        // 设置窗口在 layer 0，所以面板开着时永远优先输出面板
        return WindowList.visibleWindows(of: target.pid)
            .max { $0.layer < $1.layer }?.id ?? 0
    }

    /// 等窗口尺寸连续两次采样一致 —— 面板有开合动画，动画中间态截出来是半张
    static func waitUntilStable(windowNumber: Int, attempts: Int = 40) throws {
        var previous: CGRect?
        for _ in 0..<attempts {
            let bounds = WindowList.all().first(where: { $0.id == windowNumber })?.bounds
            if let bounds, bounds.width >= 2, bounds == previous { return }
            previous = bounds
            usleep(50_000)
        }
        throw CLIError("窗口 " + String(windowNumber) + " 尺寸一直不稳定（面板动画没停？）")
    }

    // MARK: 解析辅助

    /// 目标 app 的默认名（与 AppIdentity.displayName 同源；`--app` 可覆盖）
    static var defaultAppName: String { "一览" }

    static func parseTarget(_ raw: String) throws -> CLIPageTarget {
        guard let target = CLIPageTarget.parse(raw) else {
            throw CLIError("未知页面「" + raw + "」（nmcli page list 看可用目标）")
        }
        return target
    }

    static func timeout(_ args: Args) throws -> Int {
        try args.int("timeout") ?? defaultTimeoutMilliseconds
    }
}
