import AppKit
import NetworkMonitorCore
import NetworkMonitorUI

// MARK: - 选中态描边（二次编辑的可见反馈）

/// 点中的那条标注描一圈，让「我现在改的是谁」看得见
///
/// 为什么必须有：`selectedAnnotationIndex` 此前在绘制侧零消费 —— 用户点中一个方框，
/// 屏幕上没有任何变化，于是不知道自己选中了什么，也无从判断 Del 会删掉谁、⌘R 会转谁。
/// 二次编辑全靠盲操作，用户口径就是「操作性问题还有很多」。
///
/// 与悬停高亮的区分（两者可能同时出现在同一条上）：
/// - **悬停**蓝虚线 + 外扩 3pt：它是「滚轮马上会作用于这条」的预告，会自己消失；
/// - **选中**强调色实线 + 外扩 1pt + 四角把手：它是「你已经明确指了这条」的状态，
///   一直留到你点别处。实线不会被误认成选区边框 —— 选区那圈是屏幕坐标的大方框、没有把手，
///   而选中描边贴着标注自己的包围盒走。
extension SnipOverlayView {

    /// 选中描边 + 四角把手
    ///
    /// 框与把手位置全部来自 NetworkMonitorUI 的 SnipAnnotationBounds / SnipAnnotationHandleGeometry：
    /// 绘制与命中必须读同一份几何，否则会重演「选区把手画在这儿、却要拖那儿才动」的老毛病
    /// （标注把手此前完全没有命中处理，正是这条纪律缺失的直接后果）。
    func drawSelectionHighlight(in context: CGContext) {
        guard let index = selectedAnnotationIndex,
              annotationStack.annotations.indices.contains(index) else { return }
        let box = SnipAnnotationBounds.outline(for: annotationStack.annotations[index])
        guard box.width > 0 || box.height > 0 else { return }
        context.saveGState()
        context.setStrokeColor(NSColor.controlAccentColor.cgColor)
        context.setLineWidth(2)
        context.stroke(box)
        // 四角把手：与「只有边框」区分开，明确表达「这条处于选中态、不是悬停态」
        let grip = SnipAnnotationResizeHandle.grip
        context.setFillColor(NSColor.controlAccentColor.cgColor)
        for (_, center) in SnipAnnotationHandleGeometry.centers(in: box) {
            context.fill(CGRect(x: center.x - grip / 2, y: center.y - grip / 2,
                                width: grip, height: grip))
        }
        context.restoreGState()
    }
}
