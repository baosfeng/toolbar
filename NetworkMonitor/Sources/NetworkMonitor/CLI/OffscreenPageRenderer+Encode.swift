import AppKit
import NetworkMonitorCore
import NetworkMonitorDesign
import NetworkMonitorUI

// MARK: - 离屏合成：逐块抓图 → 拼一张 PNG

/// 位图合成 —— 画布 → PNG
///
/// 三步：定外观 → 把每块视图各自的动效起始态拍到终态 → 逐块 cacheDisplay 贴进同一张图。
/// 每一块必须**显式设成当前绘制上下文**再抓：分层视图（自绘卡片 / NSScrollView 内容）
/// 在没有当前上下文时抓出来是空白，普通视图恰好没事 —— 这正是「面板出图、设置页空白」的成因。
extension OffscreenPageRenderer {

    /// 排版结果 → PNG 落盘
    static func encode(canvas: Canvas, options: CLIPageRenderOptions, path: String) throws -> Result {
        defer { canvas.finish() }
        let scale = CGFloat(options.scale)
        let width = max(1, Int((canvas.size.width * scale).rounded()))
        let height = max(1, Int((canvas.size.height * scale).rounded()))
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                         pixelsWide: width,
                                         pixelsHigh: height,
                                         bitsPerSample: 8,
                                         samplesPerPixel: 4,
                                         hasAlpha: true,
                                         isPlanar: false,
                                         colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0,
                                         bitsPerPixel: 0) else {
            throw Failure.bitmapFailed
        }
        rep.size = canvas.size
        // 外观必须挂在**视图树自己**上：离屏没有可见窗口，NSApp.effectiveAppearance
        // 是系统外观，而不是调用方要的那一档。
        let appearanceName = options.appearance.map { $0 == .dark ? NSAppearance.Name.darkAqua : .aqua }
            ?? NSApp.effectiveAppearance.name
        let appearance = NSAppearance(named: appearanceName)
        guard let context = NSGraphicsContext(bitmapImageRep: rep) else {
            throw Failure.bitmapFailed
        }
        for piece in canvas.pieces {
            piece.view.appearance = appearance
            // 进场动效的起始态是「透明 + 上移 8pt」：离屏没有 runloop 推进 CAAnimation，
            // 不还原就会抓到一整块透明的页面（实测：侧栏在原地、内容区全空）。
            // 必须在布局**之前**还原：错峰淡入把视图 alpha 置 0 的同时也挂了 transform。
            settleAnimations(in: piece.view)
        }
        for piece in canvas.pieces { piece.view.layoutSubtreeIfNeeded() }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        // 透明区域兜底：先给位图铺一层面板底，避免「白字压透明」。
        // 页底本身由各自的 backdrop 画，这层只在视图没铺满时兜底。
        context.cgContext.setFillColor(backgroundColor(for: appearanceName).cgColor)
        // NSGraphicsContext(bitmapImageRep:) 的用户空间已经是 rep.size（points）：
        // 位图像素比它大多少由 rep 的 size 与像素数之比决定，**不要**再手动乘倍率，
        // 否则所有块会被放大一倍并顶出画布（实测侧栏被放到 335pt 宽）。
        context.cgContext.fill(CGRect(origin: .zero, size: canvas.size))
        for piece in canvas.pieces {
            piece.view.displayIfNeeded()
            // destination 是按「左上原点」写的：换算到 CG 的左下原点再贴
            draw(piece: piece, in: context.cgContext, canvasHeight: canvas.size.height)
        }
        NSGraphicsContext.restoreGraphicsState()
        guard let data = rep.representation(using: .png, properties: [:]) else {
            throw Failure.encodeFailed
        }
        let url = URL(fileURLWithPath: path)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } catch {
            throw Failure.writeFailed(error.localizedDescription)
        }
        // 位图与（设置页那次）临时视图树都是大块内存：渲染完让 malloc 把空闲页还给系统，
        // 否则连续取证几轮 footprint 会往上堆一截，看起来像泄漏（实测波动 102–126 MB）。
        MemoryReclaimer.releaseFreePages()
        return Result(path: path, pixelWidth: width, pixelHeight: height, bytes: data.count)
    }

    /// 把一块视图的 sourceRect 画到画布上的 destination
    ///
    /// 用 cacheDisplay 而不是直接调 draw：视图树的绘制入口在视图自己身上
    /// （自绘卡片、ChartView、DrawnUI 都只覆盖 draw），直接调 draw 会绕过各自的
    /// 状态与动画处理。逐块抓成位图再贴，才能保证每一块都按它自己的逻辑渲染。
    private static func draw(piece: Canvas.Piece, in context: CGContext, canvasHeight: CGFloat) {
        let source = piece.sourceRect
        let pixelWidth = max(1, Int(source.width.rounded()))
        let pixelHeight = max(1, Int(source.height.rounded()))
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                         pixelsWide: pixelWidth,
                                         pixelsHigh: pixelHeight,
                                         bitsPerSample: 8,
                                         samplesPerPixel: 4,
                                         hasAlpha: true,
                                         isPlanar: false,
                                         colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0,
                                         bitsPerPixel: 0) else { return }
        rep.size = source.size
        guard let pieceContext = NSGraphicsContext(bitmapImageRep: rep) else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = pieceContext
        piece.view.cacheDisplay(in: source, to: rep)
        NSGraphicsContext.restoreGraphicsState()
        guard let image = rep.cgImage else { return }
        context.draw(image, in: flipY(piece.destination, canvasHeight: canvasHeight))
    }

    /// 画布坐标（左上原点）→ CG 用户空间（左下原点）的纵向换算
    private static func flipY(_ rect: NSRect, canvasHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: canvasHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    /// 把整棵子树的「进场动效起始态」拍到终态
    ///
    /// MotionKit.fadeIn 的做法是先把视图置成 alpha 0 + 上移 8pt，再交给 CAAnimation 过渡。
    /// 离屏渲染没有 runloop 跑动画，采到的就是那个起始态。这里递归还原：
    /// alpha → 1、layer 变换 → 单位矩阵，并摘掉在途动画。
    private static func settleAnimations(in view: NSView) {
        view.alphaValue = 1
        if let layer = view.layer {
            layer.removeAllAnimations()
            layer.transform = CATransform3DIdentity
        }
        for subview in view.subviews { settleAnimations(in: subview) }
    }

    /// 位图底色（透明区域的兜底）—— 用主题 surface，按本次渲染的外观解析
    ///
    /// 不能直接取 ThemeStyle.color(.surface)：那是动态色，只有在「绘制时的当前外观」
    /// 下才解析成正确的深浅档；离屏路径没有窗口，必须显式把外观压进绘制上下文。
    private static func backgroundColor(for appearance: NSAppearance.Name) -> NSColor {
        let resolved = NSAppearance(named: appearance) ?? NSApp.effectiveAppearance
        var color = NSColor.windowBackgroundColor
        resolved.performAsCurrentDrawingAppearance {
            color = ThemeStyle.color(.surface)
        }
        return color
    }
}
