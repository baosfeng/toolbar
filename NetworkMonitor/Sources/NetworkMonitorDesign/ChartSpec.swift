import AppKit

// MARK: - 图表声明

/// 一张图表的完整声明 —— 业务只给数据与语义样式，不关心路径、缓存、动画与悬停
///
/// 为什么这样切：原先四个页面各写一套 NSView.draw（网络柱图 / 系统折线 / 系统面积 /
/// Token 柱图 / 额度柱图），「空数据留白」「最小可见高度」「NaN 归零」「悬停命中」逐页分叉，
/// 且每次 values 变化都整视图重绘。收进 ChartView 之后：几何与归一化走 ChartMath
/// （有断言），缓存 / 过渡动画 / 悬停 / 点选由视图内建。
///
/// v2 补齐的是「柱图真正的需求」：堆叠分段、附加折线（对照 / 累计）、左侧刻度与网格、
/// 柱顶柱底两行标签、三种悬停视觉（描边 / 压暗 / 气泡）、点击选列。
package struct ChartSpec: Equatable {

    /// 图表形态
    package enum Kind: Equatable {
        /// 单线小趋势（可带面积填充）
        case sparkline
        /// 面积图（可带叠加带：下沿 + 上沿）
        case area
        /// 柱状图（可堆叠、可带附加折线、可带刻度与标签）
        case bars
        /// 只有折线（点落在列中心），用于对照态 / 多序列趋势
        case lines
    }

    /// 语义样式 —— 颜色与字体由业务取主题令牌传进来，图表本身不认识主题
    package struct Style: Equatable {
        /// 主折线色
        package var line: NSColor
        /// 面积填充色（nil = 不填充）
        package var fill: NSColor?
        /// 叠加带色（.area 的 overlay 序列）
        package var overlay: NSColor?
        /// 网格线色（nil = 不画网格）
        package var grid: NSColor?
        /// 空数据时补的一条底线（没有数据也要看得出「这里是一张图」）
        package var track: NSColor?
        /// 普通柱色
        package var bar: NSColor
        /// 高亮柱色（今天 / 当前桶 / 悬停气泡态）
        package var barHighlight: NSColor
        /// 柱顶圆角（0 = 直角，叠在圆角轨道里时用）
        package var barCorner: CGFloat
        /// 折线宽度
        package var lineWidth: CGFloat
        /// 折线内缩（线宽 1.5 时贴边不裁掉半个像素）
        package var plotInset: CGFloat
        /// 柱底轨道（先铺一条满高圆角轨道，柱叠在上面）
        package var barTrack: NSColor?
        /// 基线色（nil = 不画基线；「从基线长上来」是柱图的读法基础）
        package var baseline: NSColor?
        /// 基线厚度
        package var baselineHeight: CGFloat
        /// 刻度文字色
        package var axisText: NSColor?
        /// 刻度字体
        package var axisFont: NSFont?
        /// 柱顶 / 柱底标签字体
        package var labelFont: NSFont?
        /// 柱顶 / 柱底标签色
        package var labelColor: NSColor?
        /// 柱顶 / 柱底标签高亮色（今天 / 悬停）
        package var labelHighlight: NSColor?
        /// 面积渐变起点透明度（顶部浓）
        package var fillTopAlpha: CGFloat
        /// 面积渐变终点透明度（底部透明）
        package var fillBottomAlpha: CGFloat

        package init(line: NSColor,
                     fill: NSColor? = nil,
                     overlay: NSColor? = nil,
                     grid: NSColor? = nil,
                     track: NSColor? = nil,
                     bar: NSColor = .tertiaryLabelColor,
                     barHighlight: NSColor = .controlAccentColor,
                     barCorner: CGFloat = 2,
                     lineWidth: CGFloat = 1,
                     plotInset: CGFloat = 1,
                     barTrack: NSColor? = nil,
                     baseline: NSColor? = nil,
                     baselineHeight: CGFloat = 1,
                     axisText: NSColor? = nil,
                     axisFont: NSFont? = nil,
                     labelFont: NSFont? = nil,
                     labelColor: NSColor? = nil,
                     labelHighlight: NSColor? = nil,
                     fillTopAlpha: CGFloat = 0.28,
                     fillBottomAlpha: CGFloat = 0.02) {
            self.line = line
            self.fill = fill
            self.overlay = overlay
            self.grid = grid
            self.track = track
            self.bar = bar
            self.barHighlight = barHighlight
            self.barCorner = barCorner
            self.lineWidth = lineWidth
            self.plotInset = plotInset
            self.barTrack = barTrack
            self.baseline = baseline
            self.baselineHeight = baselineHeight
            self.axisText = axisText
            self.axisFont = axisFont
            self.labelFont = labelFont
            self.labelColor = labelColor
            self.labelHighlight = labelHighlight
            self.fillTopAlpha = fillTopAlpha
            self.fillBottomAlpha = fillBottomAlpha
        }
    }

    /// 左侧刻度 —— 网格档位与标签文案都由业务按口径算好传进来
    ///
    /// 为什么文案不进基础层：刻度写「1.2万」「$0.42」还是「14 时」是业务口径
    /// （BillingChartGeometry.tickLabel / TokenFormatting.abbreviated），
    /// 量文字宽度则需要 AppKit 字体，所以文案在业务、量宽与绘制在基础层。
    package struct Axis: Equatable {
        /// 刻度标签（位置 + 文案，自下而上）
        package struct Tick: Equatable {
            /// 纵向位置：0 = 基线、1 = 顶端
            package var fraction: CGFloat
            package var text: String

            package init(fraction: CGFloat, text: String) {
                self.fraction = fraction
                self.text = text
            }
        }

        /// 网格线档位（可为空 = 只画刻度不画网格）
        package var gridFractions: [CGFloat]
        package var ticks: [Tick]
        /// 刻度栏最小宽度（窄刻度不白占宽度）
        package var minimumGutter: CGFloat
        /// 刻度文字与绘图区之间的间隙（Token 页 5pt / 额度页 4pt，沿用各自旧口径）
        package var gutterPadding: CGFloat
        /// 网格虚线（空数组 = 实线；面积图的参考线是实线 0.5pt）
        package var gridDash: [CGFloat]
        /// 网格线宽
        package var gridWidth: CGFloat

        package init(gridFractions: [CGFloat] = [],
                     ticks: [Tick] = [],
                     minimumGutter: CGFloat = 20,
                     gutterPadding: CGFloat = 4,
                     gridDash: [CGFloat] = [2, 3],
                     gridWidth: CGFloat = 1) {
            self.gridFractions = gridFractions
            self.ticks = ticks
            self.minimumGutter = minimumGutter
            self.gutterPadding = gutterPadding
            self.gridDash = gridDash
            self.gridWidth = gridWidth
        }
    }

    /// 柱顶 / 柱底两行标签（近 6 日流量柱图：数值在上、日期在下）
    ///
    /// 高度里含文字与柱体之间的间隙：topHeight = 文字行 + 间隙，bottomHeight 同理。
    package struct Labels: Equatable {
        /// 柱顶文案（与柱一一对应；空串 = 这一列不画）
        package var top: [String]
        /// 柱底文案
        package var bottom: [String]
        /// 柱体上方的标签带高度（0 = 不占位）
        package var topHeight: CGFloat
        /// 柱体下方的标签带高度
        package var bottomHeight: CGFloat
        /// 柱顶文案色（nil = 用 style.labelColor）
        package var topColor: NSColor?
        /// 柱底文案色（nil = 用 style.labelColor；网络页日期行是二级色）
        package var bottomColor: NSColor?

        package init(top: [String] = [],
                     bottom: [String] = [],
                     topHeight: CGFloat = 0,
                     bottomHeight: CGFloat = 0,
                     topColor: NSColor? = nil,
                     bottomColor: NSColor? = nil) {
            self.top = top
            self.bottom = bottom
            self.topHeight = topHeight
            self.bottomHeight = bottomHeight
            self.topColor = topColor
            self.bottomColor = bottomColor
        }
    }

    /// 悬停行为 —— 命中哪一列、画什么视觉、挂不挂系统 toolTip
    package struct Hover: Equatable {

        /// 悬停视觉（三种形态是三个页面的既有口径，不做二次发明）
        package enum Visual: Equatable {
            /// 不画任何悬停视觉
            case none
            /// 在该列描一道边（Token 主图：柱色不动，只加轮廓）
            case outline(NSColor)
            /// 未悬停的柱压暗（额度柱图：当前与悬停满色，其余 0.72）
            case dim(restingAlpha: CGFloat)
            /// 柱顶浮一个气泡（近 6 日流量柱图）
            case bubble(background: NSColor, text: NSColor?)
        }

        /// 每列悬停文案（与柱一一对应；空串 = 这一列不提示）
        package var tooltips: [String]
        package var visual: Visual
        /// 是否同时把文案挂到系统 toolTip（气泡态自己画，不重复挂）
        package var usesSystemToolTip: Bool

        package init(tooltips: [String] = [],
                     visual: Visual = .none,
                     usesSystemToolTip: Bool = true) {
            self.tooltips = tooltips
            self.visual = visual
            self.usesSystemToolTip = usesSystemToolTip
        }
    }

    /// 一条附加折线（对照周期 / 累计虚线 / 负载多序列）
    package struct Series: Equatable {
        package var values: [Double]
        package var color: NSColor
        package var lineWidth: CGFloat
        /// 虚线（空数组 = 实线）
        package var dash: [CGFloat]
        /// 点是否落在列中心（柱图上的折线 = true；面积 / 迷你折线 = false）
        package var centered: Bool
        /// 上下内缩（避免线宽贴边被裁）
        package var inset: CGFloat
        /// 该序列自己的归一化上限（nil = 与主轴共用；累计虚线用自身峰值是既有口径）
        package var maximum: Double?

        package init(values: [Double],
                     color: NSColor,
                     lineWidth: CGFloat = 1,
                     dash: [CGFloat] = [],
                     centered: Bool = true,
                     inset: CGFloat = 0,
                     maximum: Double? = nil) {
            self.values = values
            self.color = color
            self.lineWidth = lineWidth
            self.dash = dash
            self.centered = centered
            self.inset = inset
            self.maximum = maximum
        }
    }

    // MARK: 数据与形态

    package var kind: Kind
    /// 主序列（时间正序：最早在前；内部按 ChartMath.sanitized 截断清洗）
    package var values: [Double]
    /// 叠加序列（仅 .area 用：与 values 同长时画成带）
    package var overlayValues: [Double]
    /// 纵轴上限（nil = 按当前序列自适应）
    package var maximum: Double?
    /// 高亮下标（今天 / 当前桶；nil = 不高亮）
    package var highlightIndex: Int?
    /// 附加折线（对照 / 累计 / 多序列）
    package var lines: [Series]
    /// 堆叠分段（与 values 一一对应，每根柱自下而上的分段值；空 = 单色柱）
    package var stacks: [[Double]]
    /// 堆叠分段颜色（自下而上，缺项回落 style.bar）
    package var stackColors: [NSColor]
    /// 逐柱颜色（nil = 用 style.bar / style.barHighlight）
    package var barColors: [NSColor]?
    /// 左侧刻度（nil = 不画刻度栏与网格）
    package var axis: Axis?
    /// 柱顶 / 柱底标签（nil = 不占位）
    package var labels: Labels?
    /// 悬停行为（nil = 不响应悬停）
    package var hover: Hover?

    // MARK: 几何与交互

    /// 柱间距
    package var barGap: CGFloat
    /// 单柱最大宽度（只有一两根柱时不撑满整行）
    package var barMaxWidth: CGFloat
    /// 单柱最小宽度（桶数多时仍要能分辨）
    package var barMinWidth: CGFloat
    /// 有数据就看得见的最小柱高
    package var barMinHeight: CGFloat
    /// 值为 0 的柱是否画最小可见高度（额度柱图口径：0 就不画）
    package var hidesZeroBars: Bool
    /// 可点击选列（onSelectIndex 生效）
    package var selectable: Bool
    /// 全 0 序列贴的比率（网络速率折线贴中线 0.5；nil = 贴底线）
    package var zeroRatio: CGFloat?
    /// 数据变化的过渡时长（0 = 直接跳变；减弱动态效果 / 有堆叠时自动归零）
    package var animation: TimeInterval
    /// 采样窗口上限
    package var sampleLimit: Int

    package var style: Style

    /// 空声明 —— 视图先建后赋值是常态（Auto Layout 装配期就会 draw 一次空帧）
    package static var empty: ChartSpec {
        ChartSpec(kind: .sparkline, values: [], style: .init(line: .clear))
    }

    package init(kind: Kind,
                 values: [Double],
                 overlayValues: [Double] = [],
                 maximum: Double? = nil,
                 highlightIndex: Int? = nil,
                 lines: [Series] = [],
                 stacks: [[Double]] = [],
                 stackColors: [NSColor] = [],
                 barColors: [NSColor]? = nil,
                 axis: Axis? = nil,
                 labels: Labels? = nil,
                 hover: Hover? = nil,
                 barGap: CGFloat = 8,
                 barMaxWidth: CGFloat = 44,
                 barMinWidth: CGFloat = 0,
                 barMinHeight: CGFloat = 2,
                 hidesZeroBars: Bool = false,
                 selectable: Bool = false,
                 zeroRatio: CGFloat? = nil,
                 style: Style,
                 animation: TimeInterval = 0.18,
                 sampleLimit: Int = 60) {
        self.kind = kind
        self.values = values
        self.overlayValues = overlayValues
        self.maximum = maximum
        self.highlightIndex = highlightIndex
        self.lines = lines
        self.stacks = stacks
        self.stackColors = stackColors
        self.barColors = barColors
        self.axis = axis
        self.labels = labels
        self.hover = hover
        self.barGap = barGap
        self.barMaxWidth = barMaxWidth
        self.barMinWidth = barMinWidth
        self.barMinHeight = barMinHeight
        self.hidesZeroBars = hidesZeroBars
        self.selectable = selectable
        self.zeroRatio = zeroRatio
        self.style = style
        self.animation = animation
        self.sampleLimit = sampleLimit
    }
}
