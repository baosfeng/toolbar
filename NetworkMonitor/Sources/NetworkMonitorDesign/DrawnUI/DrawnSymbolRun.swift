import AppKit
import NetworkMonitorUI

// MARK: - 符号绘制 + 缓存

/// SF Symbol 与模板图的绘制 —— 两种画法 + 两处缓存集中在这一处
///
/// 面板里有两种符号用法，之前各写各的：
/// - **行前图标**：外部给图（进程图标 / 模板占位图），等比缩放进方框、模板图按 tint 上色（原 `DrawnRowList+Icon`）；
/// - **符号图**：SF Symbol 按 palette 着色，按自身点尺寸居中（原剪贴板卡片的 `drawSymbol`，每次绘制都重建一张图）。
///
/// 缓存键说明：palette 着色图在**绘制时**才按当前外观解析（实测同一张配置图在浅 / 深外观下绘制结果不同），
/// 因此键只需 (符号名, 点尺寸, 颜色描述)，跨外观复用不会串色；模板图上色的结果按图标对象 + 着色缓存。
@MainActor
package enum DrawnSymbolRun {

    // MARK: 取图
    //
    // 缓存实现统一在 `IconCatalog`（全项目唯一图标入口）：自绘路径与视图路径
    // 各存一份会让同一枚 symbol 被解析两次、两份缓存各自占内存。


    /// 按 pointSize + palette 着色生成 SF Symbol（带缓存）
    ///
    /// - Parameters:
    ///   - name: 符号名
    ///   - color: 着色（写进 palette，绘制时按当前外观解析）
    ///   - pointSize: 点尺寸
    package static func symbol(named name: String, color: NSColor, pointSize: CGFloat) -> NSImage? {
        IconCatalog.palette(name, pointSize: pointSize, color: color)
    }

    /// 模板图按 tint 上色（缓存已收敛到 IconCatalog；非模板图原样返回）
    static func tinted(_ image: NSImage, tint: NSColor?) -> NSImage {
        IconCatalog.tinted(image, tint: tint) ?? image
    }

    // MARK: 绘制

    /// 等比缩放进方框并居中（行前图标）：模板图先按 tint 上色
    ///
    /// 自绘不走 `NSImageView.contentTintColor`，模板图原样画出来是纯黑块，故这里必须上色。
    static func drawFitted(_ image: NSImage, in rect: CGRect, tint: NSColor? = nil) {
        guard rect.width > 0, rect.height > 0 else { return }
        let shown = tinted(image, tint: tint)
        let scale = min(rect.width / max(shown.size.width, 1),
                        rect.height / max(shown.size.height, 1))
        let drawRect = CGRect(x: rect.midX - shown.size.width * scale / 2,
                              y: rect.midY - shown.size.height * scale / 2,
                              width: shown.size.width * scale,
                              height: shown.size.height * scale)
        shown.draw(in: drawRect,
                   from: .zero,
                   operation: .sourceOver,
                   fraction: 1,
                   respectFlipped: true,
                   hints: [.interpolation: NSImageInterpolation.high])
    }

    /// 按自身点尺寸居中绘制（符号图）
    ///
    /// 不缩放：符号图自带留白，放大铺满方框会让字形偏粗一档（改造前 `NSImageView`
    /// 的 `.scaleProportionallyUpOrDown` 在 12pt 符号上也是 1:1，实测星形 9×9）。
    package static func drawNative(_ image: NSImage, in rect: CGRect) {
        guard rect.width > 0, rect.height > 0 else { return }
        let size = image.size
        image.draw(in: CGRect(x: rect.midX - size.width / 2,
                              y: rect.midY - size.height / 2,
                              width: size.width,
                              height: size.height))
    }
}
