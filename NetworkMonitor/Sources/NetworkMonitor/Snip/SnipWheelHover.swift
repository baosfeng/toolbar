import AppKit
import NetworkMonitorCore
import NetworkMonitorUI

// MARK: - 悬停命中与高亮（指针定向的可见反馈）

/// 指针现在停在哪条标注上、停稳了没有、该给谁描边
///
/// 为什么独立成族：指针定向把滚轮的作用对象从「当前工具」换成了「指针命中」，
/// 「命中状态与过闸时机」由此成为这套交互的核心，与覆盖层的绘制 / 选区 / 键盘是三件事。
/// 混在一个族里，最容易被写错的那部分（什么时候重置计时）会被淹没在几百行鼠标代码中：
/// 记早了会误调、记晚了会觉得「滚轮要等一下才生效」。
/// 判定口径与滚轮分流同源（都走 `SnipWheelTargetResolver`），不会「高亮这条、改那条」。
extension SnipOverlayView {

    /// 重新判定「指针现在停在哪条标注上」，给悬停高亮与滚轮接管共用
    ///
    /// 只在命中「换了一条」时重置计时：同一条上继续微动不该清零闸门，
    /// 否则手抖一下就要重新等 150ms，用户会觉得滚轮时灵时不灵。
    /// - Parameter point: 判定命中的本地点坐标；nil = 沿用 `pointer`（mouseMoved 写好的那个）。
    ///   滚轮路径必须传事件自己的位置：`pointer` 只在 mouseMoved 里更新，而滚轮到达比
    ///   mouseMoved 更及时，用旧值会出现「光标已经移到图形上、第一格滚轮却按上一条算」。
    /// - Returns: 当前归属（分流直接用这个结果，避免两次解析出不同答案）
    @discardableResult
    func updateHoveredWheelTarget(at point: CGPoint? = nil) -> SnipWheelTarget {
        // 文字输入框在场时：不碰任何标注（指针此刻是在框上，描边会误指），
        // 但滚轮仍要能调**正在写的这条**的字号 —— 用户在框里敲字时顺手滚一下调大小
        // 是最自然的动作，此前这里一刀切成 .none，等于写字时滚轮完全失灵。
        // 尺寸输入框（改选区宽高）不受影响：那是另一个语义，保持放行。
        if textEditor != nil {
            clearHoveredWheelTarget()
            return .toolDefault
        }
        guard !hasActiveTextInput else {
            clearHoveredWheelTarget()
            return .none
        }
        let target = SnipWheelTargetResolver.resolve(point: point ?? pointer,
                                                    annotations: annotationStack.annotations)
        guard let index = target.annotationIndex else {
            clearHoveredWheelTarget()
            return target
        }
        guard index != hoveredWheelIndex else { return target }
        hoveredWheelIndex = index
        hoveredWheelSince = ProcessInfo.processInfo.systemUptime
        needsDisplay = true
        return target
    }

    /// 清掉悬停命中（离开标注 / 进入编辑态 / 图层变化后调用）
    func clearHoveredWheelTarget() {
        guard hoveredWheelIndex != nil else { return }
        hoveredWheelIndex = nil
        hoveredWheelSince = nil
        needsDisplay = true
    }

    /// 当前该画描边、该被滚轮接管的那条标注下标
    ///
    /// 过闸判定在 NetworkMonitorUI 的纯函数里（`SnipWheelHoverGate`），这里只喂时钟：
    /// 「停多久才算数」是手感口径，必须能被 TestRunner 直接断言，不能藏在视图里。
    var activeWheelIndex: Int? {
        SnipWheelHoverHighlight.index(hoveredIndex: hoveredWheelIndex,
                                      activatedAt: hoveredWheelSince,
                                      now: ProcessInfo.processInfo.systemUptime)
    }

    // MARK: - 滚轮接管

    /// 滚轮：唯一入口交给指针定向后的分流（见 SnipPointerRouting）
    ///
    /// 闸门在这里而不是在控制器里：判断「停稳了没有」需要视图持有的时间戳，
    /// 而控制器刻意不碰视图状态（它只接闭包）。因此由视图给结论、
    /// 控制器只管「按这个归属去改」。
    override func scrollWheel(with event: NSEvent) {
        // 总开关关掉时整条通路放行，不只跳过数值调整：
        // 半开半关会让人分不清「滚轮在这个界面到底能不能用」
        guard scrollAdjustEnabled else {
            super.scrollWheel(with: event)
            return
        }
        // 滚轮到达前把「指针停在哪条上」按当前位置再判一次：mouseMoved 的节流比滚轮稀，
        // 靠它一个人更新会让「指针已经停稳、滚轮却仍按上一条算」的情形偶发出现。
        // 这里只刷新命中下标（同一条上不重置计时），闸门仍由 activeWheelIndex 把关。
        let target = updateHoveredWheelTarget(at: localPoint(of: event))
        // **命中即接管，不再要求先停稳 150ms。**
        //
        // 改前这里是 `pinned = 命中 && 已停稳`，未停稳就传 nil，于是滚轮落到「画布空白」档 ——
        // 用户「把鼠标移到一个方框上立刻滚」，这一格滚的是下一笔的默认值，方框纹丝不动。
        // 这几乎是人人的操作顺序（看到要改的东西→停手→滚），而停手到滚手之间常常不到 150ms，
        // 表现就是「滚轮时灵时不灵」「完全没反应」。
        //
        // 150ms 闸门保留，但只用来决定**要不要画那圈预告描边**（划过时不闪一片蓝框），
        // 不再否决滚轮本身：用户已经明确滚了，这就是最强的意图表达。
        if numeric.dispatchScroll(event, target: target) { return }
        super.scrollWheel(with: event)
    }

    /// 触控板捏合：与滚轮共用同一条指针定向通路，只换输入归一化
    ///
    /// 为什么必须单独接线：触控板的双指手势走两条完全不同的 AppKit 入口 ——
    /// 双指**滑动**报 `scrollWheel`，双指**捏合**报 `magnify`。
    /// 此前只覆写了前者，于是「拖着触控板划」能调、捏合却毫无反应，
    /// 用户看到的就是「触控板没法放大缩小」。两者必须是同一套语义，
    /// 否则同一个「调大一点」的念头在两种手势下落到不同对象上。
    override func magnify(with event: NSEvent) {
        // 总开关关掉时整条通路放行：与 scrollWheel 同一判据，
        // 半开半关会让人分不清「手势在这个界面到底能不能用」
        guard scrollAdjustEnabled else {
            super.magnify(with: event)
            return
        }
        // 命中判定用事件自带位置而不是 pointer：捏合到达时 mouseMoved 常常还没补上一次，
        // 用旧坐标会出现「手已经捏在图形上，改的却是空白处的默认值」
        let target = updateHoveredWheelTarget(at: localPoint(of: event))
        let pinned = target.annotationIndex != nil && target.annotationIndex == activeWheelIndex
        if numeric.dispatchMagnify(event, target: pinned ? target : nil) { return }
        super.magnify(with: event)
    }

    // MARK: - 悬停描边

    /// 悬停高亮：指针停住的那条标注描一圈蓝虚线
    ///
    /// 为什么是虚线：选区边框是实线，实线那圈永远属于「我要截哪块」；
    /// 描边若也是实线，用户会以为「这条被选中了」——它却不响应 Del、也不参与导出范围。
    /// 外扩 3pt 而非贴边：贴边会压掉图形自己的颜色与线宽，看不清「马上要改的东西长什么样」。
    func drawWheelHighlight(in context: CGContext) {
        guard let index = activeWheelIndex,
              annotationStack.annotations.indices.contains(index) else { return }
        // 这条已经是选中态时不画：选中描边（强调色实线 + 四角把手）已经把「就是这条」
        // 说清楚了，再叠一圈虚线只会让边界糊成两条线、看着像没对齐。
        // 悬停高亮的职责是「预告滚轮会落在谁身上」，而选中态已经是更强的同一信息。
        guard index != selectedAnnotationIndex else { return }
        let box = annotationStack.annotations[index].boundingRect.insetBy(dx: -3, dy: -3)
        context.saveGState()
        context.setStrokeColor(NSColor.systemBlue.cgColor)
        context.setLineWidth(2)
        context.setLineDash(phase: 0, lengths: [4, 3])
        context.stroke(box)
        context.restoreGState()
    }
}
