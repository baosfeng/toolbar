import CoreGraphics
import Foundation

// MARK: - 已绘图形的整体缩放（⇧ + 滚轮）

/// 把一条已绘标注按比例从锚点缩放 —— Snipaste v2.11「Shift + 滚轮缩放选中的矩形/椭圆」
///
/// 只缩放几何（start / end / points），不动样式与文字内容：字号缩放是另一根旋钮（fontScale），
/// 两者叠在一起会让「调大一点」变成「又变大又变粗」，用户再也退不回原样。
///
/// **步进是乘法而不是加法**：一格放大 7% = 乘 1.07，而不是加 0.07。加法在两端都会露馅 ——
/// 放大时大图每格的绝对增量远大于小图（800pt 的对象一格涨 56pt，滚两格就顶出屏幕）；
/// 缩小时小图几格就归零（20pt 的对象按「一格 -8%」滚 12 格只剩 0.8pt，只能整条丢弃）。
/// 乘法让每一格的**相对**变化恒定：小图一格是肉眼可辨的一小步，大图一格不会飞出去；
/// 且 1.07 的倒数就是 1 / 1.07，+N 格再 -N 格精确回到原位，没有任何累积漂移。
///
/// 缩放下限按最短边 2pt 卡住：再小就点不中、也看不见，等于删掉了一条标注却还能撤销回来。
public enum SnipAnnotationScaler {

    /// 缩放轴向 —— 缺省等比，按住 ⇧ 时切成「自由缩放」（只改一条轴）
    ///
    /// 为什么需要它：等比缩放改不了「把这条矩形拉宽一点」这种需求，用户只能删掉重画；
    /// 而自由缩放不能当默认 —— 大多数人要的是「原样变大」，一不小心把图形压扁了很难调回来。
    /// 所以默认 `both`，按住 ⇧ 才是单轴：⇧ 此前是「缩放选中图形」的总开关，指针定向之后
    /// 它从「要不要缩放」上卸任（缩放已经是裸滚轮的事），空出来正好接管「等比 / 自由」这一档。
    public enum ScaleAxis: Equatable, Sendable {
        /// 两轴同比（缺省）
        case both
        /// 只改宽度，高度原样
        case horizontal
        /// 只改高度，宽度原样
        case vertical
    }

    /// 单次滚轮对应的缩放比例
    ///
    /// 7% 一档（乘法）：从 100% 到 200% 约 11 格，与「滚轮调线宽」的手感同一量级；
    /// 减一档是 ÷1.07（≈ 93.5%）而不是 -7%，所以正负两个方向天然对称、来回滚不漂移。
    public static let stepRatio: CGFloat = 0.07

    /// 最小边长（点）
    public static let minimumSide: CGFloat = 2

    /// 最大放大倍数（相对原始尺寸）—— 防止滚过头把图形撑到屏幕外找不回来
    public static let maximumScale: CGFloat = 20


    /// 按「滚了几格」缩放一条标注；返回新标注与是否真的变了
    ///
    /// 参与缩放的图元：矩形 / 椭圆 / 直线 / 折线 / 箭头 / 画笔 / 马赛克 / 模糊 / 序号。
    /// 折线与画笔按点逐点缩放（每一点绕同一锚点做同一个变换，形状不变），
    /// 序号缩放 start / end 即等于把圆底连同数字一起放大 —— 数字字号由半径推导，
    /// 见 `SnipAnnotationRenderer.drawNumber`。
    ///
    /// 文字（.text）不参与几何缩放：它的包围盒只由起止点决定，缩放包围盒不会让字变大，
    /// 只会把绘制锚点挪走。字大改字号（fontScale / style.text.fontSize），那是另一根旋钮。
    ///
    /// - Parameters:
    ///   - annotation: 原标注
    ///   - steps: 正 = 放大，负 = 缩小；0 原样返回
    ///   - anchor: 缩放锚点；nil（缺省）= 包围盒中心，传指针位置则图形朝指针处收放
    ///   - axis: 缩放轴向；缺省 `both` 等比（既有调用方零改动），⇧ 场景传单轴
    public static func scaled(_ annotation: SnipAnnotation,
                              steps: Int,
                              anchor: CGPoint? = nil,
                              axis: ScaleAxis = .both) -> (annotation: SnipAnnotation, changed: Bool) {
        guard steps != 0 else { return (annotation, false) }
        // 文字只认字号：几何缩放在它身上不产生可感知效果（理由见上面的文档注释）
        guard annotation.kind != .text else { return (annotation, false) }
        let rect = annotation.boundingRect
        // 零宽或零高的图元（水平 / 垂直的直线与箭头）没有可等比缩放的面：
        // 那条线只是长度变了，而长度该由端点或线宽来调。保留这条兜底，
        // 同时避免按宽度 / 高度反算倍率时出现除以 0。
        // 单轴缩放时只判参与缩放的那条轴：一条水平直线按住 ⇧ 左右拉仍然是合理操作。
        guard scaleEligible(rect, axis: axis) else { return (annotation, false) }
        // 乘法步进：steps 为负时是乘 1 / 1.07 的幂，与正方向严格对称
        let factor = CGFloat(pow(Double(1 + stepRatio), Double(steps)))
        let next = resized(annotation, factor: factor, anchor: anchor, axis: axis)
        // 上下限只判参与的轴：等比时与旧行为逐字相同，单轴时另一条轴不受牵连
        guard withinLimits(original: rect, next: next.boundingRect, axis: axis) else {
            return (annotation, false)
        }
        return (next, true)
    }

    /// 参与缩放的轴是否真有跨度可缩（零宽的线没有水平面可缩）
    private static func scaleEligible(_ rect: CGRect, axis: ScaleAxis) -> Bool {
        switch axis {
        case .both: return rect.width > 0 && rect.height > 0
        case .horizontal: return rect.width > 0
        case .vertical: return rect.height > 0
        }
    }

    /// 上下限：下限防止「一滚归零 = 悄悄删掉一条标注」，上限防止撑出屏幕找不回来
    ///
    /// 只判参与缩放的那条轴 —— 单轴缩放时另一条轴本来就不动，拿它去卡上限会让
    /// 「厚而扁的矩形横向拉宽」在某一维先撞线后整条拒绝，表现为滚了没反应。
    private static func withinLimits(original: CGRect, next: CGRect, axis: ScaleAxis) -> Bool {
        if axis != .vertical {
            guard next.width >= minimumSide,
                  next.width <= original.width * maximumScale else { return false }
        }
        if axis != .horizontal {
            guard next.height >= minimumSide,
                  next.height <= original.height * maximumScale else { return false }
        }
        return true
    }

    /// 以锚点为中心缩放（轴向由 `axis` 决定，缺省等比）
    ///
    /// 锚点缺省取包围盒中心：用户选中一条箭头后滚轮，直觉是「它原地变大」；
    /// 若以左上角为锚，图形会一边变大一边往右下跑。传了指针位置时改以指针为锚，
    /// 手感变成「朝指针方向顶」—— 鼠标压在哪一角，那一角就不动，另一侧撑开。
    ///
    /// 单轴时另一条轴的分量原样返回：若把它也乘上 factor，用户按住 ⇧ 想「只拉宽」，
    /// 结果高度跟着长，⇧ 就只是换了个倍率而已，没提供任何新能力。
    public static func resized(_ annotation: SnipAnnotation,
                               factor: CGFloat,
                               anchor: CGPoint? = nil,
                               axis: ScaleAxis = .both) -> SnipAnnotation {
        guard factor > 0, factor != 1 else { return annotation }
        let center = anchor ?? CGPoint(x: annotation.boundingRect.midX,
                                       y: annotation.boundingRect.midY)
        let dx = axis == .vertical ? 1 : factor
        let dy = axis == .horizontal ? 1 : factor
        var result = annotation
        result.start = scaled(annotation.start, around: center, factorX: dx, factorY: dy)
        result.end = scaled(annotation.end, around: center, factorX: dx, factorY: dy)
        result.points = annotation.points.map {
            scaled($0, around: center, factorX: dx, factorY: dy)
        }
        return result
    }

    private static func scaled(_ point: CGPoint,
                               around center: CGPoint,
                               factorX: CGFloat,
                               factorY: CGFloat) -> CGPoint {
        CGPoint(x: center.x + (point.x - center.x) * factorX,
                y: center.y + (point.y - center.y) * factorY)
    }
}
