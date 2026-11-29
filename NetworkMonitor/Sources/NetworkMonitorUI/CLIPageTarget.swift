import Foundation

// MARK: - CLI 页面输出通道

/// `nmcli page` 的目标页面标识
///
/// app 侧（收到命令后打开页面）与 nmcli 侧（发命令）认同一套字符串；解析放在不依赖 AppKit
/// 的展示逻辑层，TestRunner 可以直接断言，不必起真机。
///
/// 为什么不用环境变量：旧的一批 `NM_*` 探针要在启动时另起一个进程、渲染完 `exit(0)`，
/// 既影响用户当前使用，也只能在 app 未运行时跑。这里的通道是**对运行中的 app 发命令**，
/// 打开页面后原地输出，不重启、不退出、不改用户偏好。
public enum CLIPageTarget: Equatable, Sendable {
    /// 统一设置窗口；sectionID 为 nil 表示当前 / 默认分类
    case settings(sectionID: String?)
    /// 屏幕底部的剪贴板历史浮层
    case clipboard
    /// 菜单面板；tabID 为 nil 表示保持当前分页
    case menu(tabID: String?)
    /// 不切换任何页面，只输出当前已可见的页面
    case current
}

// MARK: - 动作

/// `nmcli page` 的动作 —— 同一个目标可以「打开」「截可见窗口」「离屏画一张」
///
/// 动作必须随命令一起下发：只发 target 时 app 无从知道自己该不该建窗口。
/// 三个动作的副作用差别很大，混在一起就会出现「只想离屏出图、结果把用户的面板弹出来」。
public enum CLIPageAction: String, Sendable, CaseIterable {
    /// 只打开页面，不产出文件
    case open
    /// 打开页面后由 nmcli 用 screencapture 截**真实窗口**
    case shot
    /// app 内把页面画成 PNG（不建可见窗口、不抢前台），nmcli 只收结果
    case render
}

// MARK: - 离屏渲染的外观与倍率

/// 离屏渲染的外观档 —— nil 表示跟随系统当前外观
public enum CLIPageAppearance: String, Sendable, CaseIterable {
    case light
    case dark
}

/// 离屏渲染的产出参数（纯值，可在 TestRunner 里断言边界）
///
/// 为什么倍率只有 1 / 2：1 与真实窗口像素一一对应，便于逐像素比对；
/// 2 是 Retina 观感档。再高的倍率在 320pt 宽的面板上没有任何信息增量，只是把文件放大。
public struct CLIPageRenderOptions: Equatable, Sendable {

    /// 默认倍率（Retina 观感，与真机截图在视觉上接近）
    public static let defaultScale = 2
    /// 允许的倍率区间
    public static let scaleRange: ClosedRange<Int> = 1...2

    /// 像素倍率（1 或 2）
    public var scale: Int
    /// 强制外观（nil = 跟随系统）
    public var appearance: CLIPageAppearance?

    public init(scale: Int = CLIPageRenderOptions.defaultScale, appearance: CLIPageAppearance? = nil) {
        self.scale = min(max(scale, Self.scaleRange.lowerBound), Self.scaleRange.upperBound)
        self.appearance = appearance
    }

    /// 解析命令行参数；任一取值非法返回 nil（不静默降级成默认值）
    ///
    /// 静默降级在这里特别危险：调用方以为出了 2x 图、实际拿到 1x，
    /// 尺寸对不上时读图的人会先怀疑布局出问题。
    public static func parse(scale: Int?, appearance: String?) -> CLIPageRenderOptions? {
        var resolvedScale = defaultScale
        if let scale {
            guard scaleRange.contains(scale) else { return nil }
            resolvedScale = scale
        }
        var resolvedAppearance: CLIPageAppearance?
        if let appearance, !appearance.isEmpty {
            guard let parsed = CLIPageAppearance(rawValue: appearance.lowercased()) else { return nil }
            resolvedAppearance = parsed
        }
        return CLIPageRenderOptions(scale: resolvedScale, appearance: resolvedAppearance)
    }

    /// 输出文件名后缀提示（写进回执，读图的人不必去猜这张是几倍图）
    public var describe: String {
        let appearanceText = appearance?.rawValue ?? "auto"
        return "\(scale)x/\(appearanceText)"
    }
}

extension CLIPageTarget {

    /// 命令里的字符串形式（与 `parse` 互补）
    public var rawValue: String {
        switch self {
        case .current: return "current"
        case .clipboard: return "clipboard"
        case .menu(let tabID): return tabID.map { "menu.\($0)" } ?? "menu"
        case .settings(let sectionID): return sectionID.map { "settings.\($0)" } ?? "settings"
        }
    }

    /// 解析命令字符串
    ///
    /// 空串按 `current` 处理（只输出当前页面）；不认识的写法返回 nil，由调用方报错，
    /// 不做「猜一个最像的页面」——猜错会输出一张看起来正常、其实不是目标页的图。
    ///
    /// 带点的 id 必须命中白名单：改造前 `menu.nope` 会被解析成功、app 侧静默保持当前分页，
    /// 于是调用方拿到一张**别的分页**的图还以为验收过了。离屏渲染把这个问题放大成
    /// 「基线图是错的页，后面所有对比都作废」，所以在这里就判死。
    public static func parse(_ raw: String) -> CLIPageTarget? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !text.isEmpty else { return .current }
        switch text {
        case "current":
            return .current
        case "clipboard", "clipboard-panel":
            return .clipboard
        case "menu":
            return .menu(tabID: nil)
        case "settings":
            return .settings(sectionID: nil)
        default:
            break
        }
        if text.hasPrefix("menu.") {
            let id = String(text.dropFirst("menu.".count))
            guard !id.isEmpty else { return .menu(tabID: nil) }
            guard CLIPageChannel.knownMenuTabIDs.contains(id) else { return nil }
            return .menu(tabID: id)
        }
        if text.hasPrefix("settings.") {
            let id = String(text.dropFirst("settings.".count))
            guard !id.isEmpty else { return .settings(sectionID: nil) }
            guard CLIPageChannel.knownSettingsSectionIDs.contains(id) else { return nil }
            return .settings(sectionID: id)
        }
        return nil
    }

    /// 该目标对应的页面是否需要「先打开再截图」
    public var needsOpening: Bool {
        switch self {
        case .current: return false
        case .settings, .clipboard, .menu: return true
        }
    }

    /// 能否离屏渲染（app 内画成 PNG，不开窗、不抢前台）
    ///
    /// - `current`：本身就是「用户眼前的那个窗口」，没有可离屏的页面语义；
    /// - `clipboard`：浮层的取值都挂在真实 NSPanel 上（可见性判定、定位与卡片窗口化），
    ///   离屏重建出来的是另一种东西，宁可报错也不出一张「看着像但不是」的图；
    /// - `menu` / `settings`：页面本身就是自洽的视图树，离屏与真实只差窗口装饰。
    public var supportsOffscreenRender: Bool {
        switch self {
        case .menu, .settings: return true
        case .current, .clipboard: return false
        }
    }
}

/// CLI 页面通道的跨进程约定 —— app 与 nmcli 各持同一份常量，改名只改这里
public enum CLIPageChannel {
    /// 命令通知名（app 侧监听、nmcli 侧投递）
    public static let commandName = "com.bsfeng.yilan.cli.page"
    /// userInfo：目标页面字符串（`CLIPageTarget.rawValue`）
    public static let keyTarget = "target"
    /// userInfo：动作字符串（`CLIPageAction.rawValue`；缺省按 shot 处理，兼容旧调用）
    public static let keyAction = "action"
    /// 回执通知名（app 打开页面后投递，nmcli 侧据此得知窗口已就位）
    public static let receiptName = "com.bsfeng.yilan.cli.page.done"
    /// userInfo：调用方生成的请求标识（回执里原样带回，便于并发调用对账）
    public static let keyRequest = "request"
    /// userInfo：目标窗口的 windowNumber（回执专用；CGWindowList / screencapture -l 都认它）
    public static let keyWindowNumber = "window"
    /// userInfo：离屏渲染的落盘路径（render 动作专用，由 nmcli 指定）
    public static let keyOutputPath = "output"
    /// userInfo / 回执：像素倍率（1 或 2）
    public static let keyScale = "scale"
    /// userInfo / 回执：强制外观（light / dark；缺省跟随系统）
    public static let keyAppearance = "appearance"
    /// 回执：离屏产物的像素宽 / 高 / 字节数
    public static let keyPixelWidth = "pixelWidth"
    public static let keyPixelHeight = "pixelHeight"
    public static let keyBytes = "bytes"
    /// 回执：失败原因（有值即失败 —— 失败也必须回执，否则调用方只能等超时）
    public static let keyError = "error"

    /// 菜单面板分页的稳定 id —— 与 App 层 `MenuPanelTab.stableID` 同源
    ///
    /// nmcli 是独立可执行 target，看不到 App 层的枚举，只能共持一份字符串表；
    /// 两边不一致时 `nmcli page open menu.<id>` 会退化成「保持当前分页」，不会崩。
    public static let knownMenuTabIDs = ["network", "transfer", "credits", "token", "system"]

    /// 设置窗口分类 —— 与 App 层 `SettingsSection.rawValue` 同源
    public static let knownSettingsSectionIDs = [
        "general", "appearance", "providers", "clipboard", "capture",
        "transfer", "notifications", "token", "permissions", "system", "about"
    ]
}
