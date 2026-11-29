import AppKit
import NetworkMonitorUI

// MARK: - 图标唯一入口（SF Symbol / 模板图）

/// 全项目取图标的**唯一入口** —— 业务侧不需要关心缓存
///
/// 为什么必须收口：`NSImage(systemSymbolName:)` 每次调用都重新解析一遍 SVG，
/// 实测每枚 symbol 约产生 60 个 CoreSVG 对象且常驻不释放。菜单栏每秒重绘（网速每秒变，
/// 1.5 小时累积 20–40 MB）、设置页每次打开（每次 +4302 个 SVG 对象）都踩在这上面。
///
/// 收口方式：`Scripts/check-arch-guards.sh` 的第 4 类判据扫描 `Sources/`，
/// 除本文件外出现 `NSImage(systemSymbolName:` 即判红 —— 新业务想绕开缓存直接过不了门禁，
/// 因此「接入时不需要考虑」由门禁保证，而不是靠记性。
///
/// 线程：取图可在任意线程调用（自绘路径在非主线程绘制），缓存用锁保护；
/// NSImage 的解析本身线程安全，锁只覆盖字典读写。
///
/// 缓存上限：符号种类是几十量级，超限整体清空（不做 LRU），清空后下一帧重新解析。
public enum IconCatalog {

    /// 每类缓存的上限（无配置 / 带配置各一份）
    public static let cacheLimit = 96

    private static let lock = NSLock()

    /// 原始符号（尺寸与颜色由视图侧的 symbolConfiguration / tint 决定）
    nonisolated(unsafe) private static var plainCache: [String: NSImage] = [:]
    /// 带配置（字号 / 字重 / palette 颜色）的符号
    nonisolated(unsafe) private static var configuredCache: [String: NSImage] = [:]
    /// 模板图上色结果（按图标对象身份 + 着色描述）
    nonisolated(unsafe) private static var tintCache: [TintKey: NSImage] = [:]

    private struct TintKey: Hashable {
        let image: ObjectIdentifier
        let tint: String
    }

    // MARK: 取图

    /// 原始符号（不烧字号 / 颜色；配置由 imageView / button 侧决定）
    ///
    /// - Parameters:
    ///   - name: SF Symbol 名
    ///   - accessibilityDescription: 读屏描述（不同描述分开缓存，避免串台）
    public static func image(_ name: String, accessibilityDescription: String? = nil) -> NSImage? {
        let key = name + "|" + (accessibilityDescription ?? "")
        lock.lock()
        defer { lock.unlock() }
        if let hit = plainCache[key] { return hit }
        guard let image = NSImage(systemSymbolName: name,
                                  accessibilityDescription: accessibilityDescription) else { return nil }
        if plainCache.count >= cacheLimit { plainCache.removeAll(keepingCapacity: true) }
        plainCache[key] = image
        return image
    }

    /// 带字号 / 字重的符号（配置烧进图里）
    public static func image(_ name: String,
                             pointSize: CGFloat,
                             weight: NSFont.Weight = .medium) -> NSImage? {
        let key = DrawnSymbolCacheKey.symbol(name: name,
                                             pointSize: pointSize,
                                             colorDescription: "weight\(weight.rawValue)")
        lock.lock()
        defer { lock.unlock() }
        if let hit = configuredCache[key] { return hit }
        guard let base = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return nil }
        let configuration = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        let configured = base.withSymbolConfiguration(configuration) ?? base
        if configuredCache.count >= cacheLimit { configuredCache.removeAll(keepingCapacity: true) }
        configuredCache[key] = configured
        return configured
    }

    /// palette 着色的符号（palette 只在绘制时按外观解析，所以键里带颜色描述）
    public static func palette(_ name: String,
                               pointSize: CGFloat,
                               weight: NSFont.Weight = .regular,
                               color: NSColor) -> NSImage? {
        let key = DrawnSymbolCacheKey.symbol(name: name,
                                             pointSize: pointSize,
                                             colorDescription: color.description + "|w\(weight.rawValue)")
        lock.lock()
        defer { lock.unlock() }
        if let hit = configuredCache[key] { return hit }
        guard let base = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return nil }
        let configuration = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        let configured = base.withSymbolConfiguration(configuration) ?? base
        if configuredCache.count >= cacheLimit { configuredCache.removeAll(keepingCapacity: true) }
        configuredCache[key] = configured
        return configured
    }

    /// 模板图按 tint 上色（非模板图原样返回）
    public static func tinted(_ image: NSImage, tint: NSColor?) -> NSImage? {
        guard image.isTemplate, let tint else { return image }
        let key = TintKey(image: ObjectIdentifier(image), tint: tint.description)
        lock.lock()
        defer { lock.unlock() }
        if let hit = tintCache[key] { return hit }
        let tinted = NSImage(size: image.size, flipped: false) { rect in
            image.draw(in: rect)
            tint.set()
            rect.fill(using: .sourceAtop)
            return true
        }
        if tintCache.count >= cacheLimit { tintCache.removeAll(keepingCapacity: true) }
        tintCache[key] = tinted
        return tinted
    }

    // MARK: 诊断

    /// 已缓存图像总数（测试与内存诊断用）
    public static var cachedImageCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return plainCache.count + configuredCache.count + tintCache.count
    }

    /// 清空全部缓存（测试用；运行期不需要主动清）
    public static func removeAll() {
        lock.lock()
        defer { lock.unlock() }
        plainCache.removeAll(keepingCapacity: true)
        configuredCache.removeAll(keepingCapacity: true)
        tintCache.removeAll(keepingCapacity: true)
    }
}
