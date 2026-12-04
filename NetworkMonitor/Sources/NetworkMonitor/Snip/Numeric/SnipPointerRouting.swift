import AppKit
import NetworkMonitorCore
import NetworkMonitorUI

// MARK: - 滚轮分流：按指针命中决定调谁

/// 滚轮落到「哪一条标注」上的完整实现 —— 一次手势从归属解析到写回标注的全流程
///
/// 为什么独立成一个族而不是继续挂在 SnipNumericController 下：
/// 控制器原本管的是「这支笔的旋钮」（线宽 / 字号 / 透明度 / 马赛克 / 模糊），
/// 而这里管的是「已经画好的那一条怎么改」—— 两者的生命周期完全不同：
/// 前者落偏好、影响下一笔；后者只改当前标注、不进偏好、可撤销。
/// 混在一个族里会让「调这支笔」与「调这一条」的语义边界越来越模糊。
///
/// 为什么整套语义要由指针决定，而不是沿用「当前工具 / 有没有选中」：
/// `activeTool` 描述的是**下一笔怎么画**，滚轮要回答的是**眼前这条已经画好的怎么改**。
/// 两者在真实操作里几乎总是错位的 —— 用户拿着箭头工具画完一个矩形，回头想把矩形调大，
/// 此时鼠标正停在矩形上；按「当前工具」解释滚轮，被改掉的是箭头线宽，矩形纹丝不动。
/// 用户看到的现象是「滚轮失灵」，实际是改错了对象。改成指针定向后，
/// 这类抱怨的根因被消除：调谁由鼠标位置直接回答，不必先选中再猜。
extension SnipNumericController {

    /// 滚轮统一入口：返回 true 表示已消费
    ///
    /// - Parameter pinned: 覆盖层已经过闸确认「指针稳稳停在这条上」的归属（nil = 没停住）。
    ///   闸门（150ms 稳定悬停）依赖视图里的时间戳，控制器不重复实现一份；
    ///   传进来时直接按它分流，不传时按当前指针现算（键盘 / 自动化路径用）。
    ///
    /// 优先级从高到低，与用户心智一致（越专用、越不容易误触的越优先）：
    /// 1. ⌃ —— 透明度。它是全画布通用的临时旋钮，与「指针放在哪」无关，故置顶。
    /// 2. 命中某条标注 —— 缩放 / 字号 / 马赛克粒度 / 模糊强度。
    /// 3. 画布空白 —— 回落成「调当前工具的默认值」（维护下一笔），没工具就调放大镜倍数。
    func dispatchScroll(_ event: NSEvent, target pinned: SnipWheelTarget? = nil) -> Bool {
        let steps = session.scrollStepper.feed(delta: scrollDelta(of: event),
                                               hasPreciseDeltas: event.hasPreciseScrollingDeltas,
                                               isMomentum: event.momentumPhase != [])
        // 手势边界要在「有没有步数」之前登记：惯性尾 / 手势结束事件本身可能不推进任何一步，
        // 但它正是「这一段到此为止」的信号，漏掉它会让松手后紧接着的下一格并进上一组。
        _ = session.beginGesture(now: event.timestamp,
                                 phaseEnded: event.phase.contains(.ended) || event.phase.contains(.cancelled),
                                 hasMomentum: event.momentumPhase != [])
        guard steps != 0 else { return false }
        let intent = SnipNumericIntent.resolve(
            command: event.modifierFlags.contains(.command),
            option: event.modifierFlags.contains(.option))
        if event.modifierFlags.contains(.control) {
            return adjust(.opacity, steps: steps, intent: .coarse)
        }
        let target = pinned ?? SnipWheelTargetResolver.resolve(point: pointerLocation(),
                                                              annotations: allAnnotations())
        switch target {
        case .scaleAnnotation(let index):
            selectForWheel(index)
            return scaleAnnotation(at: index,
                                   steps: steps,
                                   freeform: event.modifierFlags.contains(.shift))
        case .fontSize(let index):
            selectForWheel(index)
            return adjustAnnotationFont(at: index, steps: steps, intent: intent)
        case .mosaicBlock(let index):
            selectForWheel(index)
            return adjustAnnotationEffect(at: index, param: .mosaicBlock, steps: steps, intent: intent)
        case .blurRadius(let index):
            selectForWheel(index)
            return adjustAnnotationEffect(at: index, param: .blurRadius, steps: steps, intent: intent)
        case .toolDefault:
            // 空白处调「这支笔」：画下一笔前先调粗细，是老用户已有的肌肉记忆。
            // 但「这支笔」在文字工具下指的是**字号**而不是线宽（`SnipWheelToolParam`）——
            // 用户点空白准备写字时滚轮加粗的是边框，字一个点都没变，是这个 bug 的现场。
            if let param = canvasParam {
                return adjust(param, steps: steps, intent: intent)
            }
            return adjust(.magnifierZoom, steps: steps, intent: intent)
        case .none:
            return false
        }
    }

    /// 触控板捏合统一入口：返回 true 表示已消费
    ///
    /// 为什么必须单独一条入口、而不是把捏合折算成「滚轮」再喂给 `dispatchScroll`：
    /// 触控板的双指手势有两种 —— 滑动报 `scrollWheel`（进 dispatchScroll），
    /// 捏合报 `magnify`。此前只接了前者，于是「拖着触控板划」能调、「两指捏合」毫无反应，
    /// 用户看到的就是「触控板没法放大缩小」。
    ///
    /// 两者**共用同一份分流**（谁被改、按什么优先级、画布空白怎么回落），
    /// 只换输入归一化：滚轮按点位移累计（`SnipScrollStepper`），
    /// 捏合按放大倍数累计（`SnipTrackpadMagnifier`）。
    ///
    /// 为什么不给捏合单独一套回落：用户的心智是「同一个调大一点的动作，
    /// 换块手势板也该落到同一个东西上」，两条输入的差异只该在「滚了多远算一格」。
    ///
    /// - Parameters:
    ///   - event: `NSEvent`（取 magnification 与手势阶段）
    ///   - pinned: 覆盖层过闸确认「指针稳稳停在这条上」的归属（nil = 没停住）
    func dispatchMagnify(_ event: NSEvent, target pinned: SnipWheelTarget? = nil) -> Bool {
        let ended = event.phase.contains(.ended) || event.phase.contains(.cancelled)
        let steps = session.magnifier.feed(magnification: event.magnification,
                                           isGestureEnded: ended,
                                           hasMomentum: !event.momentumPhase.isEmpty)
        // 与滚轮同一条口径：手势结束事件也要登记，否则「捏一次 → 松手 → 再捏」
        // 两段会并成一组，撤销一次退回两次前进之前
        _ = session.beginGesture(now: event.timestamp,
                                 phaseEnded: ended,
                                 hasMomentum: !event.momentumPhase.isEmpty)
        guard steps != 0 else { return false }
        let intent = SnipNumericIntent.resolve(
            command: event.modifierFlags.contains(.command),
            option: event.modifierFlags.contains(.option))
        if event.modifierFlags.contains(.control) {
            return adjust(.opacity, steps: steps, intent: .coarse)
        }
        let target = pinned ?? SnipWheelTargetResolver.resolve(point: pointerLocation(),
                                                              annotations: allAnnotations())
        switch target {
        case .scaleAnnotation(let index):
            // 捏合天然是「朝指针收放」：锚点固定取指针，不提供「以中心缩放」的分支，
            // 否则同一个手势在鼠标压左边与压右边时方向感相反
            return scaleAnnotation(at: index,
                                   steps: steps,
                                   freeform: event.modifierFlags.contains(.shift))
        case .fontSize(let index):
            return adjustAnnotationFont(at: index, steps: steps, intent: intent)
        case .mosaicBlock(let index):
            return adjustAnnotationEffect(at: index, param: .mosaicBlock, steps: steps, intent: intent)
        case .blurRadius(let index):
            return adjustAnnotationEffect(at: index, param: .blurRadius, steps: steps, intent: intent)
        case .toolDefault:
            // 与滚轮同一条回落：空白处调「这支笔」的默认值，没工具就调放大镜倍数
            if let param = canvasParam {
                return adjust(param, steps: steps, intent: intent)
            }
            return adjust(.magnifierZoom, steps: steps, intent: intent)
        case .none:
            return false
        }
    }

    /// 写回一条标注，并带上「连续调整」分组标识
    ///
    /// 滚一格写一格是对的（要立刻看得见），但撤销不能一格一步：
    /// 想退回原来的大小要按三十次 ⌘Z，体验上等同于不可撤销。
    /// 分组 id =「哪一类调整 + 哪一条 + 哪一段手势」：换对象、换旋钮、松手再滚都落新的一步，
    /// 因此这里不需要任何「手势结束」收尾调用（少一处该调没调，就少一种合并失效）。
    private func writeAnnotation(_ annotation: SnipAnnotation, at index: Int, kind: String) {
        let group = SnipScrollGrouping.group(kind: kind, index: index, gesture: session.gestureSerial)
        if let grouped = replaceAnnotationWithGroup {
            grouped(index, annotation, group)
        } else {
            replaceAnnotation(index, annotation)
        }
    }

    /// 缩放一条已绘图形（指针为锚，⇧ = 自由缩放）
    ///
    /// 锚点取指针位置而不是包围盒中心：鼠标压在哪一角，那一角就不动、另一侧撑开，
    /// 这是「把这块放大一点」最符合直觉的手感；以中心为锚会让图形朝四周均匀膨胀，
    /// 原本贴着某个目标的边反而跑掉了。
    ///
    /// ⇧ 的语义在本轮从「要不要缩放」改成「等比还是自由」：缩放本身已经是裸滚轮，
    /// 不需要再用修饰键开门；把 ⇧ 空出来接管轴向，用户不必记新的组合键。
    @discardableResult
    func scaleAnnotation(at index: Int, steps: Int, freeform: Bool) -> Bool {
        guard let current = annotationAt(index) else { return false }
        let pointer = pointerLocation()
        let axis = SnipWheelScaleAxis.resolve(freeform: freeform,
                                              annotation: current,
                                              pointer: pointer)
        let (next, changed) = SnipAnnotationScaler.scaled(current,
                                                          steps: steps,
                                                          anchor: pointer,
                                                          axis: axis)
        guard changed else { return false }
        writeAnnotation(next, at: index, kind: "scale")
        // 缩放没有对应的单一数值：借用「线宽」这一项显示缩放后的宽度，用户关心的是「变多大」
        showHUD(.lineWidth, intent: .coarse, overrideValue: next.boundingRect.width)
        return true
    }

    /// 改第 index 条文字标注的字号；返回是否真的变了
    ///
    /// 文字：改它的基准字号（fontScale 是另一层临时缩放，这里不动它，
    /// 否则连续滚轮会把两层叠在一起，用户再也回不到原大小）。
    /// 与「工具条 / 键盘调字号」共用 `SnipNumericStepper`，三处手感一致。
    @discardableResult
    func adjustAnnotationFont(at index: Int, steps: Int, intent: SnipNumericIntent) -> Bool {
        guard var annotation = annotationAt(index), annotation.kind == .text else { return false }
        let param = SnipNumericParam.fontSize
        let current = annotation.style.text.fontSize ?? max(annotation.style.lineWidth * 5, 14)
        let next = SnipNumericStepper.step(current, param: param, steps: steps, intent: intent)
        guard abs(next - param.quantized(current)) > 0.0001 else { return false }
        annotation.style.text.fontSize = next
        writeAnnotation(annotation, at: index, kind: "font")
        // 同时写回「这支笔」：用户调大一条文字之后，下一个字理应从同样大小开始。
        // 只改那一条等于每次都要重新调一遍字号 —— 这正是「没有记住上次大小」的现场。
        // commitStyle 是覆盖层唯一的样式写出口，走它会一并落偏好（下次截图仍生效）。
        rememberFontSize(next)
        showHUD(param, intent: intent)
        return true
    }

    /// 把字号写回「这支笔」并同步输入框
    ///
    /// 单独抽出来是因为两条路径都要它：改已有文字标注、以及在文字输入框里滚轮。
    /// 若两处各写一遍，迟早一处记住、另一处忘掉。
    func rememberFontSize(_ size: CGFloat) {
        var style = readStyle()
        guard style.text.fontSize != size else { return }
        style.text.fontSize = SnipTextStyle.clampFontSize(size)
        commitStyle(style)
        syncTextEditorFont?(style.text.fontSize ?? size)
    }

    /// 改第 index 条像素效果标注的强度（马赛克粒度 / 模糊半径）；返回是否真的变了
    ///
    /// 值带在标注自己的 `style.effect` 上，而不是改全局的「这支笔」：
    /// 已经打好的马赛克不该因为现在调粗一档就整张变样（与落笔时定死强度的既有口径一致）。
    @discardableResult
    func adjustAnnotationEffect(at index: Int,
                                param: SnipNumericParam,
                                steps: Int,
                                intent: SnipNumericIntent) -> Bool {
        guard var annotation = annotationAt(index) else { return false }
        let current = param == .mosaicBlock
            ? annotation.style.effect.mosaicBlock
            : annotation.style.effect.blurRadius
        let next = SnipNumericStepper.step(current, param: param, steps: steps, intent: intent)
        guard abs(next - param.quantized(current)) > 0.0001 else { return false }
        switch param {
        case .mosaicBlock: annotation.style.effect.mosaicBlock = SnipEffectStyle.clampMosaic(next)
        case .blurRadius: annotation.style.effect.blurRadius = SnipEffectStyle.clampBlur(next)
        default: return false
        }
        writeAnnotation(annotation, at: index, kind: "effect")
        showHUD(param, intent: intent)
        return true
    }
}
