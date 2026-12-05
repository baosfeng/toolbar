import AppKit
import NetworkMonitorCore
import NetworkMonitorDesign
import NetworkMonitorFeatureBilling
import NetworkMonitorUI

// MARK: - 离屏页面渲染（app 内画 PNG，不建可见窗口）

/// 离屏渲染入口 —— 「把这一页长什么样」不用把页面弹到用户眼前
///
/// 为什么另起一条路（而不是继续用 nmcli page shot）：
/// shot 走的是「打开真窗口 → screencapture 抓屏」，代价是**必须抢一次前台**：
/// 面板会从菜单栏掉下来、设置窗口会跳到最前，用户正在打字时非常讨厌。
/// 这里全程只做三件事：造视图树 → 按真实宽度排版 → 逐块 cacheDisplay 拼成一张位图。
/// 没有一个窗口被 order front，菜单栏、焦点、前台 App 都不受影响。
///
/// 与旧的 NM_* 探针的区别：那条路要**另起一个 app 实例**（先杀掉用户手上的）、
/// 渲染完 exit(0)；这里是**对运行中的进程**执行一次，跑完继续正常用。
///
/// 已知边界（读图的人必须先知道，否则会把「离屏」当「真机」）：
/// - 玻璃材质：NSGlassEffectView / NSVisualEffectView 的模糊由窗口服务器合成，
///   离屏只留近似底色，看不出模糊强弱；
/// - popover 装饰：阴影、圆角、顶部 beak 由系统窗口负责，离屏图里没有；
/// - 开关类控件：NSSwitch 的 on/off 在离屏位图里不可辨，要判状态得同时落文本；
/// - 数据是「执行这一刻 app 手里的真实快照」（同步推一帧，不发请求、不读库排队）。
@MainActor
enum OffscreenPageRenderer {

    /// 渲染结果
    struct Result {
        let path: String
        let pixelWidth: Int
        let pixelHeight: Int
        let bytes: Int
    }

    /// 渲染失败原因 —— 每一种都对应读图人的一个误解，文案直接写会发生什么
    enum Failure: Error, CustomStringConvertible {
        case unsupportedTarget(String)
        case emptyPage(String)
        case bitmapFailed
        case encodeFailed
        case writeFailed(String)

        var description: String {
            switch self {
            case .unsupportedTarget(let detail):
                return detail
            case .emptyPage(let detail):
                return detail
            case .bitmapFailed:
                return "位图创建失败（尺寸可能为 0）"
            case .encodeFailed:
                return "PNG 编码失败"
            case .writeFailed(let detail):
                return "写盘失败：" + detail
            }
        }
    }

    /// 渲染一个页面并落盘
    ///
    /// - Parameters:
    ///   - target: 目标页面（只有 menu / settings 支持离屏）
    ///   - options: 倍率与外观
    ///   - path: 落盘路径（目录不存在会自动建）
    ///   - coordinator: 组合根（提供面板 / 设置页工厂与数据源）
    static func render(target: CLIPageTarget,
                       options: CLIPageRenderOptions,
                       path: String,
                       coordinator: AppCoordinator) throws -> Result {
        guard target.supportsOffscreenRender else {
            throw Failure.unsupportedTarget(
                "目标「" + target.rawValue + "」不支持离屏渲染："
                + "current 是「用户眼前那个窗口」、clipboard 浮层的取值挂在真实 NSPanel 上。"
                + "这两者请用 nmcli page shot。")
        }
        let canvas: Canvas
        switch target {
        case .menu(let tabID):
            canvas = try makeMenuCanvas(tabID: tabID, coordinator: coordinator)
        case .settings(let sectionID):
            canvas = try makeSettingsCanvas(sectionID: sectionID, coordinator: coordinator)
        case .current, .clipboard:
            throw Failure.unsupportedTarget("目标「" + target.rawValue + "」不支持离屏渲染")
        }
        return try encode(canvas: canvas, options: options, path: path)
    }
}

// MARK: - 画布

/// 待渲染的画布 —— 若干块视图 + 落图尺寸 + 归还动作
///
/// 为什么是「若干块」而不是「一个视图」：设置页的内容区在 NSScrollView 里，
/// 从未显示过的窗口抓根视图时滚动内容不参与绘制（实测只剩侧栏），
/// 而单独抓当前页是完整的。分块抓、按真实几何拼，比去驱动一个假窗口可靠。
struct OffscreenCanvas {

    /// 一块待抓的视图
    struct Piece {
        let view: NSView
        /// 取自视图自身坐标系的哪一块（通常就是 bounds）
        let sourceRect: NSRect
        /// 落到画布上的位置（画布坐标系，原点左上）
        let destination: NSRect
    }

    let pieces: [Piece]
    let size: NSSize
    /// 渲染结束后的归还动作（恢复布局模式 / 摘回借用过的视图 / 关掉临时窗口）
    var finish: () -> Void

    init(pieces: [Piece], size: NSSize, finish: @escaping () -> Void) {
        self.pieces = pieces
        self.size = size
        self.finish = finish
    }

    /// 单块画布（菜单面板用）
    ///
    /// `@MainActor`：构造时要读 `NSView.bounds`，而 bounds 是主线程隔离的属性；
    /// 少了这一行增量构建会报「main actor-isolated property 'bounds' can not be
    /// referenced from a nonisolated context」，CI 的告警判据直接判红。
    @MainActor
    init(view: NSView, size: NSSize, finish: @escaping () -> Void) {
        self.init(pieces: [Piece(view: view, sourceRect: view.bounds,
                                 destination: NSRect(origin: .zero, size: size))],
                  size: size, finish: finish)
    }

    /// 追加一段归还动作（多处借了东西时按「后借先还」追加）
    mutating func appendFinish(_ extra: @escaping () -> Void) {
        let previous = finish
        finish = {
            previous()
            extra()
        }
    }
}

extension OffscreenPageRenderer {
    typealias Canvas = OffscreenCanvas
}
