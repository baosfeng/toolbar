import CoreGraphics
import Foundation
import NetworkMonitorCore
import NetworkMonitorUI

// MARK: - 滚轮归属：指针 → 该调什么

/// 覆盖「滚轮改错对象」的根因修复：归属由指针命中决定，而不是由当前工具决定。
///
/// 断言口径三条：
/// 1. 停在谁身上就调谁，同类重叠时取后画的那条（图层顺序）；
/// 2. 文字 / 马赛克 / 模糊各调自己的旋钮，其余图形走整体缩放；
/// 3. 空白处回落画布策略（默认调当前工具默认值，也可声明不消费）。
func runSnipWheelTargetTests() {
    print("🧪 Testing snip wheel target resolve...")

    typealias Resolver = SnipWheelTargetResolver
    typealias Target = SnipWheelTarget

    // MARK: 空列表 / 空白处 → 画布级
    assertEqual(Resolver.resolve(point: CGPoint(x: 10, y: 10), annotations: []),
                .toolDefault, "空列表回落画布（调当前工具默认值）")

    let rect = SnipAnnotation(kind: .rectangle,
                              start: CGPoint(x: 100, y: 100),
                              end: CGPoint(x: 200, y: 200))
    assertEqual(Resolver.resolve(point: CGPoint(x: 900, y: 900), annotations: [rect]),
                .toolDefault, "点在标注包围盒外的空白 → 画布级")
    assertEqual(Resolver.resolve(point: CGPoint(x: 10, y: 10), annotations: [rect], canvas: .ignore),
                Target.none, "画布策略为 ignore 时不消费这一次滚轮")

    // MARK: 命中普通图形 → 整体缩放
    assertEqual(Resolver.resolve(point: CGPoint(x: 150, y: 150), annotations: [rect]),
                .scaleAnnotation(index: 0), "点在矩形内 → 缩放第 0 条")
    assertEqual(Resolver.resolve(point: CGPoint(x: 205, y: 150), annotations: [rect]),
                .scaleAnnotation(index: 0), "贴着边但仍在容差内也算命中")
    assertEqual(Resolver.resolve(point: CGPoint(x: 230, y: 150), annotations: [rect]),
                .toolDefault, "超出容差即算空白")
    assertEqual(Resolver.resolve(point: CGPoint(x: 150, y: 150), annotations: [rect], tolerance: 0),
                .scaleAnnotation(index: 0), "容差 0 不影响真正落在包围盒内的点")

    // MARK: 图层顺序：两条重叠取后画的那条
    let smallRect = SnipAnnotation(kind: .rectangle,
                                   start: CGPoint(x: 120, y: 120),
                                   end: CGPoint(x: 180, y: 180))
    assertEqual(Resolver.resolve(point: CGPoint(x: 150, y: 150), annotations: [rect, smallRect]),
                .scaleAnnotation(index: 1), "重叠处取后画的（index 更大）那条")
    assertEqual(Resolver.resolve(point: CGPoint(x: 190, y: 150), annotations: [rect, smallRect]),
                .scaleAnnotation(index: 0), "只压到大矩形的地方仍归第 0 条")

    // MARK: 文字 → 字号（先于几何缩放）
    let text = SnipAnnotation(kind: .text,
                              start: CGPoint(x: 300, y: 300),
                              end: CGPoint(x: 300, y: 300),
                              text: "文字",
                              style: SnipAnnotationStyle(text: SnipTextStyle(fontSize: 20)))
    assertEqual(Resolver.resolve(point: CGPoint(x: 305, y: 305), annotations: [text]),
                .fontSize(index: 0), "点在文字上 → 调字号")
    assertEqual(Resolver.resolve(point: CGPoint(x: 305, y: 400), annotations: [text]),
                .toolDefault, "文字包围盒下方算空白")
    // 一小段文字常常压在某个图形的包围盒内：此时必须仍归文字，否则字号永远调不到
    let bigRect = SnipAnnotation(kind: .rectangle,
                                 start: CGPoint(x: 100, y: 100),
                                 end: CGPoint(x: 600, y: 600))
    assertEqual(Resolver.resolve(point: CGPoint(x: 305, y: 305), annotations: [text, bigRect]),
                .fontSize(index: 0), "文字压在图形上时仍归文字（否则字号永远调不到）")

    // MARK: 马赛克 / 模糊 → 各自的强度旋钮
    let mosaic = SnipAnnotation(kind: .mosaic,
                                start: CGPoint(x: 700, y: 700),
                                end: CGPoint(x: 800, y: 800))
    assertEqual(Resolver.resolve(point: CGPoint(x: 750, y: 750), annotations: [mosaic]),
                .mosaicBlock(index: 0), "点在马赛克上 → 调块边长")

    let blur = SnipAnnotation(kind: .blur,
                              start: CGPoint(x: 700, y: 100),
                              end: CGPoint(x: 800, y: 200))
    assertEqual(Resolver.resolve(point: CGPoint(x: 750, y: 150), annotations: [blur]),
                .blurRadius(index: 0), "点在模糊上 → 调模糊半径")

    let mosaicOverlapping = SnipAnnotation(kind: .mosaic,
                                           start: CGPoint(x: 700, y: 100),
                                           end: CGPoint(x: 800, y: 200))
    assertEqual(Resolver.resolve(point: CGPoint(x: 750, y: 150), annotations: [blur, mosaicOverlapping]),
                .mosaicBlock(index: 1), "马赛克与模糊重叠时先认马赛克（各自旋钮分开）")

    // MARK: 其它图形种类也能落到缩放
    let arrow = SnipAnnotation(kind: .arrow,
                               start: CGPoint(x: 400, y: 400),
                               end: CGPoint(x: 500, y: 400))
    assertEqual(Resolver.resolve(point: CGPoint(x: 450, y: 400), annotations: [arrow]),
                .scaleAnnotation(index: 0), "点在箭头上 → 整体缩放")
    let freehand = SnipAnnotation(kind: .freehand,
                                  start: CGPoint(x: 400, y: 600),
                                  end: CGPoint(x: 500, y: 600),
                                  points: [CGPoint(x: 400, y: 600),
                                           CGPoint(x: 450, y: 600),
                                           CGPoint(x: 500, y: 600)])
    assertEqual(Resolver.resolve(point: CGPoint(x: 450, y: 600), annotations: [freehand]),
                .scaleAnnotation(index: 0), "点在画笔画迹上 → 整体缩放")

    // MARK: 便捷属性
    assertEqual(Target.scaleAnnotation(index: 3).annotationIndex, 3, "缩放目标带下标")
    assertEqual(Target.fontSize(index: 2).annotationIndex, 2, "字号目标带下标")
    assertEqual(Target.mosaicBlock(index: 1).annotationIndex, 1, "马赛克目标带下标")
    assertEqual(Target.blurRadius(index: 0).annotationIndex, 0, "模糊目标带下标")
    assertEqual(Target.toolDefault.annotationIndex, nil, "画布级目标没有下标")
    assertEqual(Target.none.annotationIndex, nil, "不消费没有下标")
    assertEqual(Target.toolDefault.isCanvasLevel, true, "toolDefault 是画布级")
    assertEqual(Target.scaleAnnotation(index: 0).isCanvasLevel, false, "标注级不是画布级")


    // MARK: 文字工具：空白处的滚轮必须调字号，不能调线宽
    // 用户口径：「我在输入文字的时候，放大的依然是线框」——
    // 根因是空白处回落走的是「这支笔」的通用第一项（线宽），而不是工具主旋钮。
    assertEqual(SnipWheelToolParam.primary(for: .text), .fontSize, "文字工具的主旋钮是字号")
    assertEqual(SnipWheelToolParam.primary(for: .mosaic), .mosaicBlock, "马赛克工具调粒度")
    assertEqual(SnipWheelToolParam.primary(for: .blur), .blurRadius, "模糊工具调强度")
    assertEqual(SnipWheelToolParam.primary(for: .rectangle), .lineWidth, "矩形工具调线宽")
    assertEqual(SnipWheelToolParam.primary(for: .arrow), .lineWidth, "箭头工具调线宽")
    assertEqual(SnipWheelToolParam.primary(for: nil), nil, "还没选工具：没有主旋钮（回落放大镜）")

    print("✅ 滚轮归属测试通过")
}
