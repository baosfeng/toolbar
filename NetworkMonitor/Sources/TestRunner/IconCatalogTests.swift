import AppKit
import NetworkMonitorDesign

// MARK: - 图标唯一入口（缓存行为）

/// IconCatalog 断言 —— 同输入复用同一张图、超限清空、可主动清空
///
/// 这是「新业务接入不需要考虑缓存」的底线证据：只要调用 IconCatalog，
/// 同一枚 symbol 就不会被重复解析成 SVG 对象。
func runIconCatalogTests() {
    print("\n🧪 Testing IconCatalog...")
    IconCatalog.removeAll()

    // 1. 同输入命中缓存：返回同一 NSImage 对象（不是等价对象）
    let first = IconCatalog.image("star.fill")
    let again = IconCatalog.image("star.fill")
    assertNotNil(first, "能取到 star.fill")
    assertEqual(first === again, true, "同 symbol 第二次取命中缓存对象")

    // 2. 读屏描述不同 → 分开缓存（同一个图被多个控件复用时描述不串台）
    let described = IconCatalog.image("star.fill", accessibilityDescription: "收藏")
    assertEqual(first === described, false, "不同读屏描述不共用缓存条目")

    // 3. 带字号 / palette 着色各自入缓存，且重复取命中
    let sized = IconCatalog.image("star.fill", pointSize: 12)
    let sizedAgain = IconCatalog.image("star.fill", pointSize: 12)
    assertNotNil(sized, "带字号能取到")
    assertEqual(sized === sizedAgain, true, "同字号第二次取命中缓存对象")
    assertEqual(sized === first, false, "带字号与原始符号不是同一张图")

    let blue = IconCatalog.palette("star.fill", pointSize: 12, color: .systemBlue)
    let blueAgain = IconCatalog.palette("star.fill", pointSize: 12, color: .systemBlue)
    assertNotNil(blue, "palette 着色能取到")
    assertEqual(blue === blueAgain, true, "同色第二次取命中缓存对象")
    assertEqual(blue === sized, false, "palette 着色与无着色不是同一张图")

    // 4. 超过上限整体清空（不清空会随 symbol × 字号无限增长）
    IconCatalog.removeAll()
    for size in 1...(IconCatalog.cacheLimit + 8) {
        _ = IconCatalog.image("bolt.fill", pointSize: CGFloat(size))
    }
    assertEqual(IconCatalog.cachedImageCount < IconCatalog.cacheLimit, true,
                "超过上限后整体清空，缓存总数不会无限增长")

    // 5. 主动清空
    IconCatalog.removeAll()
    assertEqual(IconCatalog.cachedImageCount, 0, "removeAll 后缓存为空")

    print("✅ IconCatalog 图标唯一入口 works")
}
