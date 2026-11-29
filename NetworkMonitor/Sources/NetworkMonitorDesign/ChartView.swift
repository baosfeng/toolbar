import AppKit
import NetworkMonitorUI

// MARK: - 图表声明

/// 一张图表的完整声明 —— 业务只给数据与语义样式，不关心路径、缓存与动画
///
/// 为什么这样切：原先每个页面各写一套 `NSView.draw`（网络柱图 / 系统折线 / 系统面积 /
/// Token 柱图 / 额度柱图），"空数据留白""最小可见高度""NaN 归零"逐页分叉，
/// 且每次 `values` 变化都整视图重绘。收进 `ChartView` 之后：
/// 归一化与几何走 `ChartMath`（有断言），缓存与过渡动画由视图内建。
public struct ChartSpec: Equatable {

    /// 图表形态
    public enum Kind: Equatable {
        /// 单线小趋势（可带面积填充）
        case sparkline
        /// 面积图（可带叠加带：下沿 + 上沿）
        case area
        /// 柱状图（可高亮其中一根）
        case bars
    }

    /// 语义样式 —— 颜色由业务取主题令牌传进来，图表本身不认识主题
    public struct Style: Equatable {
        public var line: NSColor
        public var fill: NSColor?
        public var overlay: NSColor?
        public var grid: NSColor?
        /// 空数据时补的一条底线（没有数据也要看得出「这里是一张图」）
        public var track: NSColor?
        public var bar: NSColor
        public var barHighlight: NSColor
        public var barCorner: CGFloat
        public var lineWidth: CGFloat

        public init(line: NSColor,
                    fill: NSColor? = nil,
                    overlay: NSColor? = nil,
                    grid: NSColor? = nil,
                    track: NSColor? = nil,
                    bar: NSColor = .tertiaryLabelColor,
                    barHighlight: NSColor = .controlAccentColor,
                    barCorner: CGFloat = 2,
                    lineWidth: CGFloat = 1) {
            self.line = line
            self.fill = fill
            self.overlay = overlay
            self.grid = grid
            self.track = track
            self.bar = bar
            self.barHighlight = barHighlight
            self.barCorner = barCorner
            self.lineWidth = lineWidth
        }
    }

    public var kind: Kind
    /// 主序列（时间正序：最早在前；内部按 `ChartMath.sanitized` 截断清洗）
    public var values: [Double]
    /// 叠加序列（仅 `.area` 用：与 values 同长时画成带）
    public var overlayValues: [Double]
    /// 纵轴上限（nil = 按当前序列自适应）
    public var maximum: Double?
    /// 高亮下标（.bars 用：今天 / 当前桶）
    public var highlightIndex: Int?
    /// 柱间距（.bars 用）
    public var barGap: CGFloat
    /// 单柱最大宽度（.bars 用，只有一两根柱时不撑满整行）
    public var barMaxWidth: CGFloat
    public var style: Style
    /// 数据变化的过渡时长（0 = 直接跳变；减弱动态效果时自动归零）
    public var animation: TimeInterval
    /// 采样窗口上限
    public var sampleLimit: Int

    public init(kind: Kind,
                values: [Double],
                overlayValues: [Double] = [],
                maximum: Double? = nil,
                highlightIndex: Int? = nil,
                barGap: CGFloat = 8,
                barMaxWidth: CGFloat = 44,
                style: Style,
                animation: TimeInterval = 0.18,
                sampleLimit: Int = 60) {
        self.kind = kind
        self.values = values
        self.overlayValues = overlayValues
        self.maximum = maximum
        self.highlightIndex = highlightIndex
        self.barGap = barGap
        self.barMaxWidth = barMaxWidth
        self.style = style
        self.animation = animation
        self.sampleLimit = sampleLimit
    }
}

// MARK: - 图表视图

/// 声明式图表视图 —— 业务只赋值 `spec`，绘制 / 缓存 / 过渡动画都在这里
///
/// 三条内建能力（业务不需要知道）：
/// 1. **签名去重**：`spec` 与上一次相同就完全不重绘（面板每秒 tick 时多数帧数据未变）；
/// 2. **位图缓存**：尺寸与声明都没变时直接贴上一次渲染好的图，不重建路径；
/// 3. **过渡动画**：数据变化时从旧值逐帧插值到新值，时长跟随 `MotionKit`（减弱动态效果时归零）。
@MainActor
public final class ChartView: NSView {

    /// 图表声明（赋值即更新；相同值不触发重绘）
    ///
    /// 默认值是空 sparkline：视图先建后赋值是常态（Auto Layout 装配期就会 draw 一次空帧），
    /// 空数据在 draw 里直接 return，不会画出脏像素。
    public var spec: ChartSpec = ChartSpec(kind: .sparkline,
                                           values: [],
                                           style: .init(line: .clear)) {
        didSet { specDidChange(from: oldValue) }
    }

    /// 当前正在绘制的值（动画插值过程中与 spec.values 不同）
    private var displayValues: [Double] = []
    private var displayOverlay: [Double] = []
    private var animation: (timer: Timer, from: [Double], to: [Double],
                            fromOverlay: [Double], toOverlay: [Double],
                            startedAt: TimeInterval, duration: TimeInterval)?

    /// 上一次渲染缓存（同 spec 同尺寸时直接复用位图）
    private var cachedImage: NSImage?
    private var cachedSpec: ChartSpec?
    private var cachedSize: CGSize = .zero

    public init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        setAccessibilityRole(.image)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    public override var isFlipped: Bool { true }

    // MARK: - 数据变化

    private func specDidChange(from old: ChartSpec) {
        guard spec != old else { return }
        let values = ChartMath.sanitized(spec.values, limit: spec.sampleLimit)
        let overlay = ChartMath.sanitized(spec.overlayValues, limit: spec.sampleLimit)
        let animated = spec.animation > 0 && MotionKit.isEnabled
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
        if let spec = cachedSpec, spec == self.spec { return }
        cachedSpec = nil
    }

    // MARK: - 绘制

    public override func draw(_ dirtyRect: NSRect) {
        // 空数据也要画：sparkline 的 track 底线由渲染层补（「空图看着像坏了」是既有口径）
        guard bounds.width > 0, bounds.height > 0 else { return }
        // 同声明同尺寸：直接贴缓存位图（面板每秒 tick 时命中率很高）
        if let image = cachedImage, cachedSpec == spec, cachedSize == bounds.size {
            image.draw(in: bounds)
            return
        }
        let image = renderImage(in: bounds)
        cachedImage = image
        cachedSpec = spec
        cachedSize = bounds.size
        image?.draw(in: bounds)
    }

    private func renderImage(in rect: NSRect) -> NSImage? {
        let image = NSImage(size: rect.size)
        image.lockFocusFlipped(true)
        defer { image.unlockFocus() }
        ChartRenderer.draw(kind: spec.kind,
                           values: displayValues,
                           overlay: displayOverlay,
                           in: rect,
                           maximum: spec.maximum,
                           highlightIndex: spec.highlightIndex,
                           barGap: spec.barGap,
                           barMaxWidth: spec.barMaxWidth,
                           style: spec.style)
        return image
    }
}
