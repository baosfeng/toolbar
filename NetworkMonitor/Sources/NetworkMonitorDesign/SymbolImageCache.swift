import AppKit

// MARK: - SF Symbol 图像缓存

/// SF Symbol 解析结果缓存 —— 同一 (symbol, 字号, 字重) 组合只解析一次
///
/// 为什么必须缓存：`NSImage(systemSymbolName:)` 每次调用都会重新解析一遍 SVG，
/// 实测每枚 symbol 约产生 60 个 CoreSVG 对象（SVGAttribute / SVGPathCommand），
/// 且这些对象常驻不释放。菜单栏每秒重绘一次（网速数值每秒都在变，内容签名挡不住），
/// 1 小时就能累积 20–40 MB；设置页每次重新打开也会把侧栏与行首图标全部重解析一遍。
/// 缓存后每秒重绘只是复用同一枚解码结果，进程内 SVG 对象不再随时间增长。
///
/// 线程：NSImage 的创建与读取统一放主线程（菜单栏渲染与视图装配都在 MainActor）。
@MainActor
public enum SymbolImageCache {

    /// 已解析的 symbol 图像；数量级是「symbol 种类 × 字号档」，几十个，无需淘汰
    private static var images: [String: NSImage] = [:]

    /// 未套字号 / 颜色的原始 symbol（调用方把配置设在 imageView / button 上）
    private static var baseImages: [String: NSImage] = [:]

    /// 取一枚未配置的原始 symbol（尺寸与颜色由视图侧的 `symbolConfiguration` 决定）
    public static func symbol(_ name: String) -> NSImage? {
        if let cached = baseImages[name] { return cached }
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return nil }
        baseImages[name] = image
        return image
    }

    /// 取一枚 symbol 图像（缺失即解析并缓存）
    /// - Parameters:
    ///   - symbol: SF Symbol 名（`MenuBarMetric.symbolName` 一类）
    ///   - pointSize: 字号（菜单栏用状态栏字号减 1）
    ///   - weight: 字重，默认 medium
    public static func image(named symbol: String,
                             pointSize: CGFloat,
                             weight: NSFont.Weight = .medium) -> NSImage? {
        let key = "\(symbol)|\(pointSize)|\(weight.rawValue)"
        if let cached = images[key] { return cached }
        let configuration = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        guard let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration) else { return nil }
        images[key] = image
        return image
    }
}