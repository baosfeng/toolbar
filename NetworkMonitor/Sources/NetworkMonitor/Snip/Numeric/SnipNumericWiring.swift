import AppKit
import NetworkMonitorCore
import NetworkMonitorUI

// MARK: - 数值控制器的装配

/// 把覆盖层的状态接到数值控制器上（控制器不反向持有视图类型，只拿闭包）
///
/// 十个闭包都指向 self：控制器是覆盖层的 `lazy var`，生命周期一致，
/// 因此用 unowned 而不是 weak —— weak 会让每次滚轮多一次解包，
/// 而这里不存在「控制器比视图活得久」的可能（它是视图的属性）。
extension SnipOverlayView {

    /// 装配数值控制器（首次访问 `numeric` 时执行一次）
    func makeNumericController() -> SnipNumericController {
        SnipNumericController(
            readStyle: { [unowned self] in self.currentStyle },
            commitStyle: { [unowned self] style in self.toolBarDidChangeStyle(style) },
            selectedIndex: { [unowned self] in self.selectedAnnotationIndex },
            annotationAt: { [unowned self] index in
                self.annotationStack.annotations.indices.contains(index)
                    ? self.annotationStack.annotations[index] : nil
            },
            // 指针定向要一次看到整张标注表：命中判定要按「同类之间取上层」挑
            // （一小段文字常常正压在一个矩形上），只有整表才判得出来
            allAnnotations: { [unowned self] in self.annotationStack.annotations },
            replaceAnnotation: { [unowned self] index, annotation in
                guard self.annotationStack.annotations.indices.contains(index) else { return }
                self.annotationStack.replace(at: index, with: annotation)
                self.needsDisplay = true
            },
            activeTool: { [unowned self] in self.activeTool },
            hasSelection: { [unowned self] in self.state.phase == .selected },
            pointerLocation: { [unowned self] in self.pointer },
            viewBounds: { [unowned self] in self.bounds },
            hostView: { [unowned self] in self },
            syncTextEditorFont: { [unowned self] size in self.applyTextEditorFont(size) },
            selectForWheel: { [unowned self] index in
                // 指针定向改了谁，就把它切成选中态：否则用户只知道「有东西变大了」，
                // 不知道是哪条、也没法接着按 Del / ⌘R —— 选中态是二次编辑唯一的入口。
                guard self.selectedAnnotationIndex != index else { return }
                self.selectedAnnotationIndex = index
                self.needsDisplay = true
            },
            // 连续调整的写入：同一分组只记一步历史（见 SnipAnnotationStack.replaceGrouped）
            //
            // 这条闭包此前**只有声明与读取、没有任何赋值处**，于是 `SnipPointerRouting` 的
            // 分组分支永远走 else → 每格滚轮都记一步历史：滚 30 格 = 30 步撤销，
            // 想退回原大小要按 30 次 ⌘Z，滚满 100 步深度还会把更早的历史挤掉。
            // 「调错了只能删掉重画」这个老抱怨有一半就是它造成的。
            replaceAnnotationWithGroup: { [unowned self] index, annotation, group in
                guard self.annotationStack.annotations.indices.contains(index) else { return }
                self.annotationStack.replaceGrouped(at: index, with: annotation, group: group ?? indexGroupFallback(index))
                self.needsDisplay = true
            })
    }

    /// 调用方没给分组标识时的兜底：按「这一条」分组，仍然比逐格记历史好
    ///
    /// 正常路径（滚轮 / 捏合）一定会给标识（`SnipScrollGrouping.group`），
    /// 这里兜的是将来新增的调用点忘了带标识 —— 那时退化成「同一条标注重叠成一步」，
    /// 而不是退化成「每写一次记一步」。
    private func indexGroupFallback(_ index: Int) -> String {
        SnipScrollGrouping.group(kind: "ungrouped", index: index, gesture: 0)
    }
}
