import Foundation
import NetworkMonitorUI

// MARK: - 卡片流滚动手感（滚轮折算 / 夹紧 / 可视起点）

/// 滚轮折算与夹紧的口径守卫
///
/// 背景：改造前卡片流对滚轮是「只认纵向、且要纵向分量更大」，横向手势与卡片上的滚动
/// 全被外层 NSScrollView 吞掉，用户看到的是一整片历史「怎么滚都不动」。
/// 折算与夹紧下沉成纯函数后，边界（到顶 / 到底 / 无可滚余量）可以直接断言。
func runClipboardCardScrollMathTests() {
    print("🧪 Testing clipboard card scroll math...")

    // 精确设备（触控板）：delta 已是点，原样使用
    assertEqual(ClipboardCardScrollMath.horizontalDelta(scrollingDeltaX: 0, scrollingDeltaY: 12,
                                                         isPrecise: true), 12,
                "触控板纵向 delta 原样折算成横向位移")
    assertEqual(ClipboardCardScrollMath.horizontalDelta(scrollingDeltaX: -8, scrollingDeltaY: 3,
                                                         isPrecise: true), -8,
                "两轴都有分量时取绝对值大的那个（不叠加速度）")
    // 传统滚轮：一行 ±1…±3，乘 10 才有一截手感
    assertEqual(ClipboardCardScrollMath.horizontalDelta(scrollingDeltaX: 0, scrollingDeltaY: 3,
                                                         isPrecise: false), 30,
                "机械滚轮一行按 10pt 折算")
    assertEqual(ClipboardCardScrollMath.horizontalDelta(scrollingDeltaX: 0, scrollingDeltaY: 0,
                                                         isPrecise: false), 0,
                "无位移的滚轮事件不产生位移")

    // 夹紧：到顶停在 0、到底停在最大偏移、内容不比视口宽时恒为 0
    assertEqual(ClipboardCardScrollMath.clampedOffset(-40, contentWidth: 1200, viewportWidth: 600), 0,
                "往左滚到头停在 0（不再回绕）")
    assertEqual(ClipboardCardScrollMath.clampedOffset(9_999, contentWidth: 1200, viewportWidth: 600), 600,
                "往右滚到底停在 contentWidth - viewportWidth")
    assertEqual(ClipboardCardScrollMath.clampedOffset(120, contentWidth: 480, viewportWidth: 600), 0,
                "内容不比视口宽时没有可滚余量")
    assertEqual(ClipboardCardScrollMath.clampedOffset(120, contentWidth: 0, viewportWidth: 0), 0,
                "尺寸还没算出来时不积累偏移")

    // 可视起点：按内容偏移换算当前第一张卡的下标
    assertEqual(ClipboardCardScrollMath.firstVisibleIndex(offsetX: 0, insetX: 10,
                                                          cardWidth: 227, spacing: 12), 0,
                "未滚动时第一张可见")
    assertEqual(ClipboardCardScrollMath.firstVisibleIndex(offsetX: 249, insetX: 10,
                                                          cardWidth: 227, spacing: 12), 1,
                "滚过「左内边距 + 一张卡宽 + 间距」后第二张成为第一可见")
    assertEqual(ClipboardCardScrollMath.firstVisibleIndex(offsetX: 5, insetX: 10,
                                                          cardWidth: 227, spacing: 12), 0,
                "偏移还没越过左内边距时仍算第一张")

    print("✅ Clipboard 卡片流滚动手感 works")
}
