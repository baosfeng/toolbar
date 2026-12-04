import CoreGraphics
import NetworkMonitorCore

// MARK: - 标注包围盒与四角把手（纯几何，可单测）

/// 一条标注在屏幕上「看得见的范围」
///
/// 为什么必须与命中测试同源：文字标注的 start / end 是同一个落点，包围盒宽高都是 0，
/// 直接拿 boundingRect 当把手框只会得到一个压住第一个字的小方块。
/// 这里改用渲染器自己量的 textSize（与 SnipAnnotationRenderer.hitTest 同一份），
/// 于是「框住的范围」「点得中的范围」「把手所在的位置」三者不会各算一套。
public enum SnipAnnotationBounds {

    /// 选中描边相对包围盒的外扩量（点）
    ///
    /// 描边贴边走会压掉图形自己的颜色与线宽，外扩 2pt 后线条落在图形之外；
    /// 把手也长在这个外扩框的角上，绘制与命中共用同一个框。
    public static let outlineInset: CGFloat = 2

    /// 标注自身的包围盒（文字按真实排版尺寸）
    public static func box(for annotation: SnipAnnotation) -> CGRect {
        if annotation.kind == .text, !annotation.text.isEmpty {
            let size = SnipAnnotationRenderer.textSize(annotation.text, fontSize: annotation.fontSize)
            return CGRect(origin: annotation.start,
                          size: CGSize(width: max(size.width, 4), height: max(size.height, 4)))
        }
        return annotation.boundingRect
    }

    /// 选中描边与四角把手所在的框（比包围盒外扩 outlineInset）
    public static func outline(for annotation: SnipAnnotation) -> CGRect {
        box(for: annotation).insetBy(dx: -outlineInset, dy: -outlineInset)
    }
}

// MARK: - 四角把手

/// 标注选中态的四颗角把手
///
/// 只做四角、不做四边：四边把手在截图场景里是负收益 —— 用户要「只改宽度」时
/// 拖角已足够（⇧ + 滚轮另有单轴缩放），而八颗把手挤在一条 20pt 高的文字框上会连成一片。
public enum SnipAnnotationResizeHandle: String, Equatable, Sendable, CaseIterable {
    case topLeft
    case topRight
    case bottomLeft
    case bottomRight

    /// 归一化位置：0 = 左 / 上，1 = 右 / 下
    public var unitPoint: CGPoint {
        switch self {
        case .topLeft: return CGPoint(x: 0, y: 0)
        case .topRight: return CGPoint(x: 1, y: 0)
        case .bottomLeft: return CGPoint(x: 0, y: 1)
        case .bottomRight: return CGPoint(x: 1, y: 1)
        }
    }

    /// 对角那颗把手 —— 缩放时它钉住不动（对角锚点不变式）
    public var opposite: SnipAnnotationResizeHandle {
        switch self {
        case .topLeft: return .bottomRight
        case .topRight: return .bottomLeft
        case .bottomLeft: return .topRight
        case .bottomRight: return .topLeft
        }
    }

    /// 画出来的方块边长（点）
    public static let grip: CGFloat = 5

    /// 命中区的首选边长（点）：比画出来的大一圈，5pt 的方块直接点几乎点不中
    public static let preferredHitSize: CGFloat = 14

    /// 命中区的下限（点）：再小就真的点不着了
    public static let minimumHitSize: CGFloat = 6

    /// 给定包围盒下的命中区边长
    ///
    /// 固定 14pt 在小图上是灾难：一颗 24pt 的序号圆、一行 16pt 高的文字，
    /// 四颗 14pt 的把手会盖满整个内部，「按住内部拖动整条」就再也点不中。
    /// 因此命中区按较短边收缩 —— 保证中间始终留得下一条可抓的带。
    public static func hitSize(in box: CGRect) -> CGFloat {
        let shorter = min(abs(box.width), abs(box.height))
        return min(max(shorter * 0.35, minimumHitSize), preferredHitSize)
    }
}

// MARK: - 把手几何（绘制与命中共用一份）

public enum SnipAnnotationHandleGeometry {

    /// 四个把手的中心点；顺序固定为 SnipAnnotationResizeHandle.allCases
    public static func centers(in box: CGRect)
        -> [(handle: SnipAnnotationResizeHandle, point: CGPoint)] {
        SnipAnnotationResizeHandle.allCases.map { ($0, point(of: $0, in: box)) }
    }

    /// 某个把手在框上的位置
    public static func point(of handle: SnipAnnotationResizeHandle, in box: CGRect) -> CGPoint {
        CGPoint(x: box.minX + box.width * handle.unitPoint.x,
                y: box.minY + box.height * handle.unitPoint.y)
    }

    /// 命中哪颗把手；没命中返回 nil
    ///
    /// 四个角的命中区在小框上可能互相重叠（框比两倍命中区还窄时），
    /// 此时按 allCases 的声明顺序取第一个 —— 必须是确定的，否则同一个点
    /// 每次判定可能落到不同角上，缩放方向会随机翻。
    public static func handle(at point: CGPoint, in box: CGRect)
        -> SnipAnnotationResizeHandle? {
        let half = SnipAnnotationResizeHandle.hitSize(in: box) / 2
        for (handle, center) in centers(in: box)
        where abs(point.x - center.x) <= half && abs(point.y - center.y) <= half {
            return handle
        }
        return nil
    }

    /// 拖动某颗把手后的新框：对角那颗把手钉在原地
    ///
    /// 拖过对角线（方向反了）时按最小边长顶住，不让框翻面 —— 翻面后 start / end
    /// 互换，再拖回来图形会镜像，用户会以为「拖了一下图形变形了」。
    public static func resized(_ box: CGRect,
                               handle: SnipAnnotationResizeHandle,
                               to point: CGPoint,
                               minimum: CGFloat) -> CGRect {
        let anchor = self.point(of: handle.opposite, in: box)
        // 拖动的把手在右边 ⇒ 锚点在左边；在下面 ⇒ 锚点在上面
        let handleOnRight = handle.unitPoint.x == 1
        let handleOnBottom = handle.unitPoint.y == 1
        let limited = max(minimum, 0)

        let minX: CGFloat
        let maxX: CGFloat
        if handleOnRight {
            minX = anchor.x
            maxX = anchor.x + max(point.x - anchor.x, limited)
        } else {
            maxX = anchor.x
            minX = anchor.x - max(anchor.x - point.x, limited)
        }

        let minY: CGFloat
        let maxY: CGFloat
        if handleOnBottom {
            minY = anchor.y
            maxY = anchor.y + max(point.y - anchor.y, limited)
        } else {
            maxY = anchor.y
            minY = anchor.y - max(anchor.y - point.y, limited)
        }

        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}
