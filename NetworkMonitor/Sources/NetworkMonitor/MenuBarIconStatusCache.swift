import AppKit

// MARK: - 状态栏自绘图像缓存

/// 状态栏自绘图像的「签名 → 图像」缓存
///
/// 为什么单独成类：这段状态不属于菜单栏管理的核心职责（采样 / 定时器 / 面板），
/// 而 MenuBarManager 主文件已顶到单文件门禁，缓存挪出来主文件只留一行持有。
///
/// 不缓存的代价：1 秒节拍下每秒新建一张 NSImage + 每个图标指标一枚 SF Symbol attachment，
/// 临时对象回到 malloc 池后不被主动归还（CoreSVG / CGImage 缓存也不清），
/// 表现为「什么都没干、内存随运行时长慢慢涨」。
@MainActor
final class MenuBarIconStatusCache {

    private var cachedKey: String?
    private var cachedImage: NSImage?

    /// 取图像：签名命中直接复用，否则调用 build 重建并记住（build 返回 nil 也记住，避免反复尝试）
    func image(for key: String, build: () -> NSImage?) -> NSImage? {
        if key == cachedKey { return cachedImage }
        let built = build()
        cachedKey = key
        cachedImage = built
        return built
    }
}
