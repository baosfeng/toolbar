import CoreGraphics
import Foundation
import NetworkMonitorCore

// MARK: - 滚轮归属：这一次滚轮该调什么

/// 一次滚轮作用的对象
///
/// 为什么归属要由指针决定，而不是由当前工具决定：
/// 当前工具描述的是**下一笔怎么画**，而滚轮要回答的是**眼前这个已经画好的东西怎么改**。
/// 两件事在真实操作里几乎总是错位的 —— 用户拿着箭头工具画完一个矩形后想把它调大，
/// 此时鼠标正停在那个矩形上；若按「当前工具」解释滚轮，被改掉的是箭头线宽，
/// 矩形纹丝不动。用户看到的现象是「滚轮失灵」，实际是改错了对象。
///
/// 因此归属交给指针：鼠标停在谁身上，滚轮就调谁；只有停在空白处，
/// 才回落成「调当前工具的默认值」—— 这也符合「空白处的滚轮服务于下一次落笔」的直觉。
///
/// 纯值类型：不碰 NSEvent / AppKit（`NetworkMonitorUI` 不允许 import AppKit），
/// 覆盖层只负责把指针坐标交进来，TestRunner 可以直接断言这张映射表。
public enum SnipWheelTarget: Equatable, Sendable {

    /// 缩放第 `index` 条标注的整体几何（矩形 / 椭圆 / 箭头 / 画笔等有包围盒的图元）
    case scaleAnnotation(index: Int)
    /// 调第 `index` 条文字标注的字号
    case fontSize(index: Int)
    /// 调第 `index` 条马赛克标注的块边长
    case mosaicBlock(index: Int)
    /// 调第 `index` 条模糊标注的半径
    case blurRadius(index: Int)
    /// 画布空白：调当前工具的默认值（下一笔的粗细 / 字号 / 强度）
    case toolDefault
    /// 不消费这一次滚轮（整次滚轮让给上下文，例如文字输入中交给输入框）
    case none

    /// 命中的标注下标；画布级结果（`toolDefault` / `none`）没有下标
    public var annotationIndex: Int? {
        switch self {
        case .scaleAnnotation(let index), .fontSize(let index),
             .mosaicBlock(let index), .blurRadius(let index):
            return index
        case .toolDefault, .none:
            return nil
        }
    }

    /// 是否落到画布本身，而不是某一条已画的标注
    public var isCanvasLevel: Bool {
        annotationIndex == nil
    }
}

// MARK: - 画布空白处的归属

/// 没命中任何标注时，这一次滚轮算谁的
///
/// 交给调用方决定，是因为「空白处该不该消费滚轮」取决于上下文而不是几何：
/// 正常绘制态下滚轮调当前工具默认值；文字输入框聚焦、或覆盖层处于只读预览时，
/// 滚轮该原样放过（`none`），否则用户滚动滚轮想翻看内容却把下一笔的字号改了。
public enum SnipWheelCanvasPolicy: Equatable, Sendable {

    /// 调当前工具的默认值（缺省）
    case adjustToolDefault
    /// 不消费，让滚轮去做别的事
    case ignore
}

// MARK: - 文字工具：空白处该调哪一根旋钮

/// 拿着文字工具时，画布空白处的滚轮调字号还是调线宽

/// 为什么需要单独一条判据：`activeParam` 是「按工具查表」得到的，文字工具确实映射到字号，
/// 但那条路只在**已经画好一条文字、指针停在它上面**时才走到。用户点一下空白准备写字时，
/// 指针不在任何标注上 → 归属是 `toolDefault` → 走的是「调这支笔」的通用回落，
/// 而通用回落的第一项永远是线宽。于是「我在写文字，滚轮却在加粗边框」。

/// 口径与工具条一致（`SnipBarNumericInteraction.param`）：文字工具下「粗细」那颗按钮
/// 代表的就是字号。两处必须同源，否则工具条上调字号、画布上却调线宽。
public enum SnipWheelToolParam {

    /// 当前工具下「粗细」这根旋钮实际对应哪个参数
    ///
    /// - Parameter tool: 当前工具（nil = 还没选工具，走线宽）
    /// - Returns: 文字 → 字号；马赛克 / 模糊各自那一项；其余 → 线宽
    public static func primary(for tool: SnipTool?) -> SnipNumericParam? {
        guard let tool else { return nil }
        switch tool {
        case .text: return .fontSize
        case .mosaic: return .mosaicBlock
        case .blur: return .blurRadius
        default: return .lineWidth
        }
    }
}

// MARK: - 指针 → 滚轮归属

/// 把「指针坐标 + 已画标注」翻译成「这一次滚轮该调什么」
///
/// 判定分两层，顺序固定：
/// 1. **先按种类**：文字 → 马赛克 → 模糊 → 其它图形。同类之间的先后没有意义，
///    但异类之间有意义：一小段文字常常正好压在一个矩形上，若按图层顺序先命中矩形，
///    这段文字就永远调不到字号（它总在某个图形的包围盒里）。
/// 2. **同种类内按图层顺序倒着找**：后画的在上层，命中上层那条才是用户看着的那条。
///
/// 命中判定直接复用 `SnipAnnotationRenderer.hitTest`（与橡皮擦同一套口径），
/// 避免出现「擦得掉却调不动」这种两套几何各算各的割裂。
public enum SnipWheelTargetResolver {

    /// 命中容差（点）—— 与 `SnipAnnotationRenderer.hitTest` 的缺省值保持一致
    public static let defaultTolerance: CGFloat = 8

    /// 解析一次滚轮的归属
    ///
    /// - Parameters:
    ///   - point: 指针在本地点坐标（左上原点，与标注坐标同一坐标系）
    ///   - annotations: 已画标注，顺序即图层顺序（下标越大越靠上）
    ///   - tolerance: 命中容差（点）；给触控板这类抖动大的设备可以放大
    ///   - canvas: 没命中任何标注时的归属（见 `SnipWheelCanvasPolicy`）
    public static func resolve(point: CGPoint,
                               annotations: [SnipAnnotation],
                               tolerance: CGFloat = SnipWheelTargetResolver.defaultTolerance,
                               canvas: SnipWheelCanvasPolicy = .adjustToolDefault) -> SnipWheelTarget {
        if let index = topmostHit(point: point,
                                  annotations: annotations,
                                  tolerance: tolerance,
                                  kinds: { $0 == .text }) {
            return .fontSize(index: index)
        }
        if let index = topmostHit(point: point,
                                  annotations: annotations,
                                  tolerance: tolerance,
                                  kinds: { $0 == .mosaic }) {
            return .mosaicBlock(index: index)
        }
        if let index = topmostHit(point: point,
                                  annotations: annotations,
                                  tolerance: tolerance,
                                  kinds: { $0 == .blur }) {
            return .blurRadius(index: index)
        }
        if let index = topmostHit(point: point,
                                  annotations: annotations,
                                  tolerance: tolerance,
                                  kinds: Self.isScalable) {
            return .scaleAnnotation(index: index)
        }
        switch canvas {
        case .adjustToolDefault: return .toolDefault
        case .ignore: return .none
        }
    }

    /// 可整体缩放的图形 —— 显式白名单，不写「前三级剩下的都算」
    ///
    /// 白名单的好处是新增标注种类时**编译期就能发现**（switch 不再穷尽），
    /// 而不是让新种类被静默归进「整体缩放」——那类降级不会报错，只会让滚轮调错东西。
    private static func isScalable(_ kind: SnipAnnotationKind) -> Bool {
        switch kind {
        case .rectangle, .ellipse, .line, .polyline, .arrow, .freehand, .number:
            return true
        case .text, .mosaic, .blur:
            return false
        }
    }

    /// 在指定种类里从上层往下找第一个命中的标注下标
    private static func topmostHit(point: CGPoint,
                                   annotations: [SnipAnnotation],
                                   tolerance: CGFloat,
                                   kinds: (SnipAnnotationKind) -> Bool) -> Int? {
        for index in annotations.indices.reversed() where kinds(annotations[index].kind) {
            if SnipAnnotationRenderer.hitTest(annotations[index], point: point, tolerance: tolerance) {
                return index
            }
        }
        return nil
    }
}
