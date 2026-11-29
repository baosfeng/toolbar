import AppKit
import NetworkMonitorUI

// MARK: - 图表视图

/// 声明式图表视图 —— 业务只赋值 spec，绘制 / 缓存 / 过渡动画 / 悬停 / 点选都在这里
///
/// 五条内建能力（业务不需要知道）：
/// 1. 签名去重：spec 与上一次相同就完全不重绘（面板每秒 tick 时多数帧数据未变）；
/// 2. 位图缓存：尺寸、声明与悬停列都没变时直接贴上一次渲染好的图，不重建路径；
/// 3. 过渡动画：数据变化时从旧值逐帧插值，时长跟随 MotionKit（减弱动态效果时归零）；
/// 4. 悬停：追踪区 + 柱命中 + 三种视觉（描边 / 压暗 / 气泡）+ 系统 toolTip；
/// 5. 点选：整列命中后回调业务（Token 主图点柱开二级页）。
@MainActor
package final class ChartView: NSView {

    /// 图表声明（赋值即更新；相同值不触发重绘）
    package var spec: ChartSpec = .empty {
        didSet { specDidChange(from: oldValue) }
    }

    /// 点击某一列时回调（仅在 spec.selectable 为真时生效）
    package var onSelectIndex: ((Int) -> Void)?

    /// 左侧刻度栏宽度（外部轴标签行 / 图例要对齐绘图区时读它）
    package var axisGutter: CGFloat { measuredGutter(for: spec) }

    /// 绘图区（本视图坐标系；业务做外部对齐或快照取证时可用）
    package var plotArea: NSRect { layout(in: bounds).plot }

    /// 当前正在绘制的值（动画插值过程中与 spec.values 不同）
    private var displayValues: [Double] = []
    private var displayOverlay: [Double] = []
    private var animation: (timer: Timer, from: [Double], to: [Double],
                            fromOverlay: [Double], toOverlay: [Double],
                            startedAt: TimeInterval, duration: TimeInterval)?

    /// 上一次渲染缓存（同 spec / 同尺寸 / 同悬停列时直接复用位图）
    private var cachedImage: NSImage?
    private var cachedSpec: ChartSpec?
    private var cachedSize: CGSize = .zero
    private var cachedHovered: Int?

    /// 当前悬停列（nil = 未悬停）
    private var hoveredIndex: Int?
    private var trackingAreaRef: NSTrackingArea?

    package init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        setAccessibilityRole(.image)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    package override var isFlipped: Bool { true }

    // MARK: - 数据变化

    private func specDidChange(from old: ChartSpec) {
        guard spec != old else { return }
        if let hoveredIndex, hoveredIndex >= spec.values.count {
            updateHover(nil)
        }
        updateTrackingAreas()
        let values = ChartMath.sanitized(spec.values, limit: spec.sampleLimit)
        let overlay = ChartMath.sanitized(spec.overlayValues, limit: spec.sampleLimit)
        // 堆叠柱不插值：柱高动而分段不动会画出一根「错位的柱」，比跳变更糟
        let animated = spec.stacks.isEmpty && spec.animation > 0 && MotionKit.isEnabled
            && !displayValues.isEmpty && values.count == displayValues.count
        guard animated else {
            stopAnimation()
            displayValues = values
            displayOverlay = overlay
            needsDisplay = true
            return
        }
        startAnimation(to: values, overlay: overlay, duration: spec.animation)
    }

    // MARK: - 过渡动画

    private func startAnimation(to values: [Double], overlay: [Double], duration: TimeInterval) {
        stopAnimation()
        let from = displayValues
        let fromOverlay = displayOverlay
        let start = ProcessInfo.processInfo.systemUptime
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.stepAnimation(now: ProcessInfo.processInfo.systemUptime)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        animation = (timer, from, values, fromOverlay, overlay, start, duration)
        stepAnimation(now: start)
    }

    private func stepAnimation(now: TimeInterval) {
        guard let animation else { return }
        let progress = animation.duration > 0
            ? min(1, max(0, (now - animation.startedAt) / animation.duration))
            : 1
        // 三次缓出：起步快、收尾稳，与 MotionKit 的入场曲线同族
        let eased = 1 - pow(1 - progress, 3)
        displayValues = zip(animation.from, animation.to).map { from, to in
            from + (to - from) * Double(eased)
        }
        displayOverlay = zip(animation.fromOverlay, animation.toOverlay).map { from, to in
            from + (to - from) * Double(eased)
        }
        cachedSpec = nil  // 动画中不复用缓存
        needsDisplay = true
        if progress >= 1 { stopAnimation() }
    }

    private func stopAnimation() {
        animation?.timer.invalidate()
        animation = nil
    }

    // MARK: - 布局

    private struct Layout {
        var plot: NSRect
        var gutter: CGFloat
    }

    private func layout(in rect: NSRect) -> Layout {
        let gutter = measuredGutter(for: spec)
        let plot = ChartMath.plotRect(in: rect,
                                      gutter: gutter,
                                      topRow: spec.labels?.topHeight ?? 0,
                                      bottomRow: spec.labels?.bottomHeight ?? 0)
        return Layout(plot: plot, gutter: gutter)
    }

    /// 刻度栏宽度 = 最长刻度标签宽 + 与绘图区的间隙 4pt + 1pt 余量
    ///
    /// 量文字必须在视图层（UI 库不 import AppKit），「画哪几个值」仍由纯函数给。
    private func measuredGutter(for spec: ChartSpec) -> CGFloat {
        guard let axis = spec.axis, !axis.ticks.isEmpty else { return 0 }
        let font = spec.style.axisFont ?? NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .regular)
        let attributes: [NSAttributedString.Key: Any] = [.font: font]
        let widest = axis.ticks
            .map { ($0.text as NSString).size(withAttributes: attributes).width }
            .max() ?? 0
        return max(axis.minimumGutter, (widest + axis.gutterPadding).rounded(.up))
    }

    // MARK: - 绘制

    package override func draw(_ dirtyRect: NSRect) {
        // 空数据也要画：sparkline 的 track 底线由渲染层补（「空图看着像坏了」是既有口径）
        guard bounds.width > 0, bounds.height > 0 else { return }
        // 同声明 / 同尺寸 / 同悬停列：直接贴缓存位图（面板每秒 tick 时命中率很高）
        if let image = cachedImage, cachedSpec == spec,
           cachedSize == bounds.size, cachedHovered == hoveredIndex {
            image.draw(in: bounds)
            return
        }
        let image = renderImage()
        cachedImage = image
        cachedSpec = spec
        cachedSize = bounds.size
        cachedHovered = hoveredIndex
        image?.draw(in: bounds)
    }

    private func renderImage() -> NSImage? {
        let image = NSImage(size: bounds.size)
        image.lockFocusFlipped(true)
        defer { image.unlockFocus() }
        ChartRenderer.draw(spec: spec,
                           values: displayValues,
                           overlay: displayOverlay,
                           in: bounds,
                           gutter: layout(in: bounds).gutter,
                           hoveredIndex: hoveredIndex)
        return image
    }

    // MARK: - 悬停

    package override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef {
            removeTrackingArea(trackingAreaRef)
            self.trackingAreaRef = nil
        }
        guard spec.hover != nil else { return }
        let area = NSTrackingArea(rect: bounds,
                                  options: [.mouseEnteredAndExited, .mouseMoved,
                                            .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingAreaRef = area
    }

    package override func mouseMoved(with event: NSEvent) {
        guard spec.hover != nil else { return }
        let point = convert(event.locationInWindow, from: nil)
        let plot = layout(in: bounds).plot
        guard plot.contains(point) else {
            updateHover(nil)
            return
        }
        let index = ChartMath.barIndex(at: point,
                                       values: spec.values,
                                       in: plot,
                                       maximum: spec.maximum,
                                       gap: spec.barGap,
                                       maxWidth: spec.barMaxWidth,
                                       minWidth: spec.barMinWidth,
                                       hidesZero: spec.hidesZeroBars)
        updateHover(index)
    }

    package override func mouseExited(with event: NSEvent) {
        updateHover(nil)
    }

    /// 设悬停列 + 对应 toolTip；列没变就不重画（鼠标在同一列里移动是高频事件）
    ///
    /// 与绘制共用同一份悬停状态：两处各自改会出现「截图上亮的是第 2 根、toolTip 写第 3 根」。
    package func updateHover(_ index: Int?) {
        let clamped: Int? = index.flatMap { $0 >= 0 && $0 < spec.values.count ? $0 : nil }
        guard clamped != hoveredIndex else { return }
        hoveredIndex = clamped
        if spec.hover?.usesSystemToolTip == true,
           let clamped, let tooltips = spec.hover?.tooltips,
           clamped < tooltips.count, !tooltips[clamped].isEmpty {
            toolTip = tooltips[clamped]
        } else {
            toolTip = nil
        }
        needsDisplay = true
    }

    // MARK: - 点选

    package override func mouseUp(with event: NSEvent) {
        guard spec.selectable, let onSelectIndex, !spec.values.isEmpty else { return }
        let point = convert(event.locationInWindow, from: nil)
        let plot = layout(in: bounds).plot
        guard let index = ChartMath.columnIndex(x: point.x, in: plot, count: spec.values.count) else { return }
        onSelectIndex(index)
    }

    package override func resetCursorRects() {
        super.resetCursorRects()
        if spec.selectable, onSelectIndex != nil {
            addCursorRect(bounds, cursor: .pointingHand)
        }
    }
}
