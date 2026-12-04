import CoreGraphics
import NetworkMonitorCore

// MARK: - 鼠标命中的优先级表

/// 一次按下到底该落到谁身上
///
/// 顺序就是优先级，值小的先赢。这张表是「用户明确指着标注时不该被选区抢走」的
/// 唯一真源：判定方按这个顺序逐个问，测试也按这个顺序断言，不会两处各写一套。
///
/// 为什么标注要排在选区前面：选区把手是「划到哪儿」的粗粒度控制，
/// 而标注把手 / 标注内部是「我已经指着这一条了」的明确意图，后者永远更具体。
public enum SnipMouseHitKind: Int, Equatable, Sendable, Comparable {
    /// 选中标注的四角把手 —— 最具体，缩放的唯一入口
    case annotationHandle = 0
    /// 已画标注的内部 —— 拖动整条平移
    case annotationBody = 1
    /// 截图选区的八颗把手 —— 改截图范围
    case selectionHandle = 2
    /// 选区内部 —— 平移截图范围
    case selectionBody = 3
    /// 空白处 —— 起一块新选区
    case newSelection = 4

    public static func < (lhs: SnipMouseHitKind, rhs: SnipMouseHitKind) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

// MARK: - 拖动目标

/// 一次标注拖动要作用的对象
public enum SnipAnnotationDragTarget: Equatable, Sendable {
    /// 拖第 index 条标注的某颗角把手：按对角锚点缩放
    case resize(index: Int, handle: SnipAnnotationResizeHandle)
    /// 拖第 index 条标注的内部：整条平移
    case move(index: Int)

    public var index: Int {
        switch self {
        case .resize(let index, _), .move(let index): return index
        }
    }

    /// 这属于优先级表里的哪一档
    public var hitKind: SnipMouseHitKind {
        switch self {
        case .resize: return .annotationHandle
        case .move: return .annotationBody
        }
    }
}

// MARK: - 标注命中

/// 指针落点 → 该动哪条标注
///
/// 与滚轮的 SnipWheelTargetResolver 分工不同：滚轮回答「调哪个参数」，
/// 这里回答「拖哪个几何」。两者都从图层顺序倒着找，保证「看着的那条就是动的那条」。
public enum SnipAnnotationHitResolver {

    /// 命中容差（点）—— 与滚轮 / 橡皮擦同一口径
    public static let defaultTolerance: CGFloat = 8

    /// 先判选中标注的把手
    ///
    /// 只有「已经选中」的那一条才有把手：没选中的标注不画把手，也就不该能拖到把手，
    /// 否则会出现「看不见却能拖」的隐形命中区（选区把手的老毛病）。
    public static func resizeTarget(at point: CGPoint,
                                    annotations: [SnipAnnotation],
                                    selectedIndex: Int?) -> SnipAnnotationDragTarget? {
        guard let index = selectedIndex,
              annotations.indices.contains(index) else { return nil }
        let box = SnipAnnotationBounds.outline(for: annotations[index])
        guard let handle = SnipAnnotationHandleGeometry.handle(at: point, in: box) else { return nil }
        return .resize(index: index, handle: handle)
    }

    /// 再判标注内部（从上层往下找）
    ///
    /// - Parameter eligible: 这一条是否允许被「拖动」；缺省全允许。
    ///   闭包收 index 而不只是 kind：文字工具下「点未选中的文字 = 进编辑、拖已选中的文字 = 移动」
    ///   这条两段式判据必须能看见下标，只给 kind 是判不出来的。
    ///   工具态下由调用方传「只认同类型」，与 selectSameKindAnnotationIfHit 的既有语义一致：
    ///   拿着矩形工具点箭头不该把箭头拖走，那是「在这儿画个新矩形」的手势。
    public static func bodyTarget(at point: CGPoint,
                                  annotations: [SnipAnnotation],
                                  tolerance: CGFloat = SnipAnnotationHitResolver.defaultTolerance,
                                  eligible: (Int, SnipAnnotation) -> Bool = { _, _ in true }) -> SnipAnnotationDragTarget? {
        for index in annotations.indices.reversed() where eligible(index, annotations[index]) {
            if SnipAnnotationRenderer.hitTest(annotations[index], point: point, tolerance: tolerance) {
                return .move(index: index)
            }
        }
        return nil
    }

    /// 完整解析：把手优先于内部
    public static func target(at point: CGPoint,
                              annotations: [SnipAnnotation],
                              selectedIndex: Int?,
                              tolerance: CGFloat = SnipAnnotationHitResolver.defaultTolerance,
                              eligible: (Int, SnipAnnotation) -> Bool = { _, _ in true }) -> SnipAnnotationDragTarget? {
        if let handle = resizeTarget(at: point, annotations: annotations, selectedIndex: selectedIndex) {
            return handle
        }
        return bodyTarget(at: point, annotations: annotations, tolerance: tolerance, eligible: eligible)
    }
}

// MARK: - 平移

/// 把一条标注整体平移（并夹在可视范围内）
public enum SnipAnnotationMover {

    /// 起步阈值（点）—— 抄 Flameshot 的 MOUSE_DISTANCE_TO_START_MOVING
    ///
    /// 没有它，「点一下选中」会被手抖的 1pt 位移变成「拖动 1pt」，而拖动会吃掉一步撤销、
    /// 也会让原本只想选中的用户以为图形歪了。3pt 足以吃掉触控板抖动，又远小于真实拖拽位移。
    public static let dragThreshold: CGFloat = 3

    /// 位移是否已经够格算「拖动」
    public static func dragStarted(from origin: CGPoint, to point: CGPoint,
                                   threshold: CGFloat = SnipAnnotationMover.dragThreshold) -> Bool {
        let dx = point.x - origin.x
        let dy = point.y - origin.y
        return (dx * dx + dy * dy).squareRoot() >= threshold
    }

    /// 整体平移一条标注；points 必须一起移，否则轨迹类图元会断开
    public static func moved(_ annotation: SnipAnnotation, by delta: CGSize) -> SnipAnnotation {
        var result = annotation
        result.start = offset(annotation.start, by: delta)
        result.end = offset(annotation.end, by: delta)
        result.points = annotation.points.map { offset($0, by: delta) }
        return result
    }

    /// 把平移量夹到「包围盒整体仍在 bounds 内」
    ///
    /// 夹的是**位移量**而不是坐标：按坐标夹会把已经画到选区外的标注瞬间吸回边界，
    /// 用户看到的是「一按就跳」。而夹位移等于「顶到边就不再跟着走」，手感是墙。
    /// 标注本身比 bounds 还大时不夹（怎么夹都会越界，硬夹会把它拽变形）。
    public static func clampedDelta(_ delta: CGSize,
                                    for annotation: SnipAnnotation,
                                    within bounds: CGRect) -> CGSize {
        guard bounds.width > 0, bounds.height > 0 else { return delta }
        let box = SnipAnnotationBounds.box(for: annotation)
        guard box.width <= bounds.width, box.height <= bounds.height else { return delta }
        let dx = min(max(delta.width, bounds.minX - box.minX), bounds.maxX - box.maxX)
        let dy = min(max(delta.height, bounds.minY - box.minY), bounds.maxY - box.maxY)
        return CGSize(width: dx, height: dy)
    }

    private static func offset(_ point: CGPoint, by delta: CGSize) -> CGPoint {
        CGPoint(x: point.x + delta.width, y: point.y + delta.height)
    }
}

// MARK: - 把手缩放

/// 拖四角把手改一条标注的几何
///
/// 口径两条：
/// 1. **对角锚点钉住** —— 拖右下角时左上角一毫不动，用户才能做「往里收一点」这种精确动作；
/// 2. **文字只改字号** —— 文字标注的包围盒由排版决定，按框缩放不会让字变大，
///    只会把绘制锚点挪走（那是 Bug 不是缩放）。所以文字按高度比缩放字号，并保持左 / 上锚点。
public enum SnipAnnotationResizer {

    /// 最小边长（点）：与滚轮缩放的下限同源，防止拖成 0 宽后点不中
    public static let minimumSide: CGFloat = 2

    /// 拖把手缩放一条标注
    ///
    /// 计算分两步，顺序不能换：先在**外扩框**上算新框（把手长在外扩框上，用户抓的就是那儿），
    /// 再把它收回 2pt 得到标注自己的新包围盒。若直接拿外扩框当映射参照系，
    /// 标注的真实角点会偏离锚点整整一个外扩量（实测拖右下角时左上角跑掉 1.88pt）——
    /// 「对角锚点钉住不动」这条不变式会被这条 2pt 的偏移悄悄破坏。
    public static func resized(_ annotation: SnipAnnotation,
                               handle: SnipAnnotationResizeHandle,
                               to point: CGPoint,
                               minimum: CGFloat = SnipAnnotationResizer.minimumSide) -> (annotation: SnipAnnotation, changed: Bool) {
        let outline = SnipAnnotationBounds.outline(for: annotation)
        let nextOutline = SnipAnnotationHandleGeometry.resized(outline,
                                                              handle: handle,
                                                              to: point,
                                                              minimum: minimum + SnipAnnotationBounds.outlineInset * 2)
        let oldBox = SnipAnnotationBounds.box(for: annotation)
        let newBox = nextOutline.insetBy(dx: SnipAnnotationBounds.outlineInset,
                                         dy: SnipAnnotationBounds.outlineInset)
        if annotation.kind == .text {
            return textScaled(annotation, from: oldBox, to: newBox)
        }
        let nextAnnotation = remapped(annotation, from: oldBox, to: newBox)
        return (nextAnnotation, nextAnnotation != annotation)
    }

    /// 把标注的每个控制点按「旧框 → 新框」的归一化坐标映射
    ///
    /// 用归一化映射而不是直接改 start / end：start 与 end 可能是任意一对对角，
    /// 逐轴独立改会让「从右下往左上画的矩形」在缩放时翻面。
    private static func remapped(_ annotation: SnipAnnotation,
                                 from oldBox: CGRect,
                                 to newBox: CGRect) -> SnipAnnotation {
        func map(_ point: CGPoint) -> CGPoint {
            let u = oldBox.width > 0 ? (point.x - oldBox.minX) / oldBox.width : 0.5
            let v = oldBox.height > 0 ? (point.y - oldBox.minY) / oldBox.height : 0.5
            return CGPoint(x: newBox.minX + u * newBox.width,
                           y: newBox.minY + v * newBox.height)
        }
        var result = annotation
        result.start = map(annotation.start)
        result.end = map(annotation.end)
        result.points = annotation.points.map(map)
        return result
    }

    /// 文字：按高度比缩放字号，并把排版锚点贴回新框的左上角
    ///
    /// 旋转过的文字不改锚点：它的绘制锚点与旋转基准绑在一起，挪动会让文字绕错点转。
    private static func textScaled(_ annotation: SnipAnnotation,
                                   from oldBox: CGRect,
                                   to newBox: CGRect) -> (annotation: SnipAnnotation, changed: Bool) {
        guard oldBox.height > 0, newBox.height > 0 else { return (annotation, false) }
        let ratio = newBox.height / oldBox.height
        let target = SnipTextStyle.clampFontSize(annotation.fontSize * ratio)
        guard abs(target - annotation.fontSize) > 0.01 else { return (annotation, false) }
        var result = annotation
        result.style.text.fontSize = target
        if annotation.rotation == 0 {
            result.start = newBox.origin
        }
        return (result, true)
    }
}
