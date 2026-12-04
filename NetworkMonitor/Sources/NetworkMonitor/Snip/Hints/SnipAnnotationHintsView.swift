import AppKit
import NetworkMonitorCore
import NetworkMonitorUI

// MARK: - 标注操作提示（首次进标注态）

/// 第一次进标注态时在选区上方浮一条提示，3 秒后自动淡出
///
/// 为什么需要：滚轮改成「指针定向」之后，它的语义从「调当前工具的参数」
/// 变成了「调指针停在的那条标注」—— 这是本轮最大的一处行为变化，而它没有任何可见入口：
/// 用户不会自己发现「把鼠标放到方框上滚就能把它放大」。
/// Snipaste 的做法是放大镜里常驻操作提示，我们放大镜已经很挤，
/// 改成「首次进标注态提示一次、看过就不再打扰」。
///
/// 只在第一次显示（偏好键 `snip.annotation.hintsShown`）：每次截图都弹会变成噪音。
@MainActor
final class SnipAnnotationHintsView: NSView {

    /// 提示内容（三段：滚轮 / 修饰键 / 精确输入）
    static let lines = [
    "滚轮 = 调指针下的那个  ·  方框缩放 / 文字字号 / 箭头长短",
    "⌥ 精调  ·  ⌘ 快调  ·  ⇧ 等比↔自由  ·  ⌃ 透明度",
    "空白处滚轮 = 调下一笔  ·  触控板双指捏合同效  ·  双击数值复位"
    ]

    /// 内边距与行距
    private static let padding = CGSize(width: 12, height: 9)
    private static let lineGap: CGFloat = 3

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityRole(.group)
        setAccessibilityLabel("标注操作提示" + SnipAnnotationHintsView.lines.joined(separator: "；"))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("不支持从 nib 创建")
    }

    /// 按文案算尺寸（调用方据此摆放）
    static func size() -> CGSize {
        let width = lines.map { ($0 as NSString).size(withAttributes: attributes).width }.max() ?? 0
        let lineHeight = ("国" as NSString).size(withAttributes: attributes).height
        let height = lineHeight * CGFloat(lines.count) + lineGap * CGFloat(lines.count - 1)
        return CGSize(width: ceil(width) + padding.width * 2,
                      height: ceil(height) + padding.height * 2)
    }

    private static let attributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 11, weight: .regular),
        .foregroundColor: NSColor.white.withAlphaComponent(0.92)
    ]

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8)
        NSColor.black.withAlphaComponent(0.72).setFill()
        path.fill()
        let lineHeight = ("国" as NSString).size(withAttributes: Self.attributes).height
        var y = Self.padding.height
        for line in Self.lines {
            (line as NSString).draw(at: CGPoint(x: Self.padding.width, y: y),
                                    withAttributes: Self.attributes)
            y += lineHeight + Self.lineGap
        }
    }
}
