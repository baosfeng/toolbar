import AppKit
import NetworkMonitorCore
import NetworkMonitorUI

// MARK: - 输入框编辑态（文字 / 尺寸共用）

/// 文字输入框的创建、落字与取消
///
/// 从 SnipOverlayView+Annotation 拆出来，与「编辑态信号」放在同一份文件里：
/// 用户报的「点文字工具 → 敲键盘看不到字、退格删不掉」正是这两件事没接上造成的。
/// 编辑态的生产侧（输入框装上 / 卸下）与消费侧（系统层按键通道）必须一起读，改一处就看得见另一处。
extension SnipOverlayView {

    // MARK: - 文字输入

    /// 在点击位置弹出输入框，回车落字
    ///
    /// - Parameter editing: 传入已存在的标注下标时进入「改文字」而不是「新建」。
    ///   文字标注写错一个字只能删了重画是这个工具最常被抱怨的点之一。
    ///
    /// 已有输入框时不是直接返回：早期那一行 `guard textEditor == nil else { return }`
    /// 让整块画布同一时刻只剩一个可输入位置（用户口径「无法输入多个文字框框」）。
    /// 现在的语义是「点新位置 = 先提交当前框，再在新位置建框」，判定在
    /// SnipTextEditingIntent 里（本入口之外没有第二条建框路径，键盘与自动化同样覆盖）。
    func beginTextEditing(at point: CGPoint, editing index: Int? = nil) {
        // 提交旧框可能删掉一条标注，后面的目标下标要跟着前移，因此这里用可变副本
        var targetIndex = index
        switch SnipTextEditingIntent.begin(hasEditor: textEditor != nil,
                                          requestedIndex: index,
                                          currentIndex: textEditingIndex) {
        case .keepCurrent:
            // 正在编辑的就是这一条：原框不动，避免把光标与选区重置一遍
            return
        case .commitThenBegin:
            // 落字一路走 commitTextEditing：空内容丢弃、改文字清空即删除都在那里，
            // 它同时把 textEditingIndex 复位成 nil，所以第二个框不会串成「改第一框」
            let countBefore = annotationStack.annotations.count
            let editingIndexBefore = textEditingIndex
            // 组合态下不落字（拼音还没上屏）：这一下先还给输入法，
            // 否则旧框被卸下、正在打的那句正文一起没了，用户再点新位置只能重写
            guard commitTextEditing() else { return }
            // 清空内容 = 删掉这一条时，排在它后面的目标下标会整体前移一位
            let removedIndex = annotationStack.annotations.count < countBefore ? editingIndexBefore : nil
            targetIndex = SnipTextEditingIntent.shiftedIndex(targetIndex, removing: removedIndex)
        case .beginNow:
            break
        }
        textEditingAnchor = point
        textEditingIndex = targetIndex
        let field = SizeEditorField(frame: CGRect(x: point.x, y: point.y, width: 220, height: 24))
        if let index = targetIndex, annotationStack.annotations.indices.contains(index) {
            field.stringValue = annotationStack.annotations[index].text
        } else {
            field.stringValue = ""
        }
        field.placeholderString = "输入文字，回车确认"
        // 输入框字号跟落字字号一致：13pt 的小框里写 40pt 的大字，
        // 用户在输入时看到的是「很小的字」，落字后突然变大，很难预判排版
        field.font = .systemFont(ofSize: min(max(textInputFontSize, 12), 24))
        field.bezelStyle = .roundedBezel
        field.focusRingType = .none
        field.target = self
        // NSControl.action 的 ObjC 契约是「无返回值」，而落字要能拒绝（组合态）并让调用方
        // 知道结果，所以内部实现返回 Bool、这里挂一个 void 包装。
        field.action = #selector(commitTextEditingFromField)
        // Esc = **落字**，不是丢弃（与回车同一出口）。Flameshot / kImageAnnotator / ShareX
        // 三家一致：Esc 是「结束这次输入」，不是「撤销这段输入」。中文用户按 Esc 想收输入法，
        // 早期实现直接 removeFromSuperview，一整段话当场丢失 —— 这是本工具最贵的一次误触。
        // 真正想中止整次截图，用户会按第二次 Esc（那时输入框已卸下，Esc 回到覆盖层）。
        field.onLandingKey = { [weak self] in _ = self?.commitTextEditing() }
        // 在框里滚轮 = 调这条文字的字号：编辑态下滚轮事件被 field editor 吃掉，
        // 不在这里接住就冒不到覆盖层，表现为「一边打字一边滚轮毫无反应」。
        field.onScroll = { [weak self] event in self?.handleTextEditorScroll(event) }
        addSubview(field)
        replaceTextEditor(field)
        window?.makeFirstResponder(field)
        field.selectText(nil)
        needsDisplay = true
    }

    /// 文字输入框里滚轮 = 调字号（正在写的那条也跟着改）
    ///
    /// 只认裸滚轮与 ⌥ / ⌘：⌃（透明度）、⇧（自由缩放）在「写字」这个上下文里没有对应物，
    /// 静默忽略比落到别的旋钮上安全 —— 用户写字时最不想的就是字号没变、别的东西变了。
    func handleTextEditorScroll(_ event: NSEvent) {
        guard scrollAdjustEnabled, !event.modifierFlags.contains(.control) else { return }
        let steps = numeric.session.scrollStepper.feed(
            delta: numeric.scrollDelta(of: event),
            hasPreciseDeltas: event.hasPreciseScrollingDeltas,
            isMomentum: event.momentumPhase != [])
        // 与覆盖层上的滚轮走同一条手势边界判定：文字框里的滚轮同样是「一次调整 = 一步撤销」
        _ = numeric.session.beginGesture(now: event.timestamp,
                                         phaseEnded: event.phase.contains(.ended) || event.phase.contains(.cancelled),
                                         hasMomentum: event.momentumPhase != [])
        guard steps != 0 else { return }
        let intent = SnipNumericIntent.resolve(
            command: event.modifierFlags.contains(.command),
            option: event.modifierFlags.contains(.option))
        guard numeric.adjust(.fontSize, steps: steps, intent: intent) else { return }
        // 正在改的那条已有文字也要跟着变，否则框里预览大了、原来那条没动。
        // 走分组写入：一格一步历史的话，边打字边滚轮滚十格就是十步撤销。
        if let index = textEditingIndex, annotationStack.annotations.indices.contains(index) {
            var annotation = annotationStack.annotations[index]
            annotation.style.text.fontSize = currentStyle.text.fontSize
            let group = SnipScrollGrouping.group(kind: "textEditorFont",
                                                 index: index,
                                                 gesture: numeric.session.gestureSerial)
            if let grouped = numeric.replaceAnnotationWithGroup {
                grouped(index, annotation, group)
            } else {
                annotationStack.replace(at: index, with: annotation)
            }
            needsDisplay = true
        }
    }

    /// 输入框里用的字号：跟当前笔的落字字号走，但夹到一个能编辑的区间
    private var textInputFontSize: CGFloat {
        currentStyle.text.fontSize ?? max(currentStyle.lineWidth * 5, 14)
    }

    /// 把新字号同步进输入框（滚轮 / 快捷键调字号时由控制器回调）
    ///
    /// 夹到 12…24 的理由与建框时同一条：40pt 的字塞进 24pt 高的框里会截断，
    /// 但输入框该让用户**预览到变化趋势**，所以小字放不下也照比例放大到上沿。
    func applyTextEditorFont(_ size: CGFloat) {
        textEditor?.font = .systemFont(ofSize: min(max(size, 12), 24))
    }

    /// 输入框回车 / Esc 的入口（ObjC action 契约：无返回值）
    @objc private func commitTextEditingFromField() {
        commitTextEditing()
    }

    /// 落字（回车 / Esc / 点别处 / 右键收笔四条路共用这一份实现）
    ///
    /// 输入法组合中不落字：此时 `stringValue` 里还没有选中的汉字，
    /// 提交等于把「正在打的那句话」扔掉，还顺手把输入框收走让用户没法接着打。
    /// 返回 false 表示这次请求作废，调用方不必再做后续动作。
    @objc @discardableResult
    func commitTextEditing() -> Bool {
        guard let field = textEditor else { return false }
        guard !field.isComposing else {
            // 吃下这一下但不落字：输入法的组合还开着，等用户选完字再按一次回车
            return false
        }
        let content = field.stringValue
        let editingIndex = textEditingIndex
        textEditingIndex = nil
        field.removeFromSuperview()
        replaceTextEditor(nil)
        window?.makeFirstResponder(self)
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            // 改成空 = 删掉这条文字（改文字时把内容清空是一种自然的「删掉」表达）
            if let editingIndex, annotationStack.annotations.indices.contains(editingIndex) {
                annotationStack.remove(at: editingIndex)
                selectedAnnotationIndex = nil
            }
            needsDisplay = true
            return true
        }
        if let editingIndex, annotationStack.annotations.indices.contains(editingIndex) {
            // 改文字：保留原有位置、缩放与旋转，只换内容
            var annotation = annotationStack.annotations[editingIndex]
            annotation.text = trimmed
            annotationStack.replace(at: editingIndex, with: annotation)
        } else {
            let annotation = SnipAnnotation(kind: .text,
                                            start: textEditingAnchor,
                                            end: textEditingAnchor,
                                            text: trimmed,
                                            style: currentStyle)
            annotationStack.add(annotation)
        }
        needsDisplay = true
        return true
    }


}

// MARK: - 编排层接线

extension SnipController {

    /// 输入框（文字 / 尺寸）开始或结束编辑：同步给系统层按键通道
    ///
    /// 多屏时键盘事件本来就只归首屏，因此这里不再区分是哪一屏的输入框。
    func overlayView(_ view: SnipOverlayView, didChangeTextEditing isEditing: Bool) {
        setKeyboardEditing(isEditing)
    }

    /// 输入框开始 / 结束编辑时把编辑态同步给系统层按键通道
    ///
    /// 这是 SnipKeyboardGate 的唯一写入点，由 SnipOverlayView 的编辑态收口处驱动。
    /// 为什么不是「收到键之后再同步」：吞键发生在编辑态被感知之前，任何滞后一拍的写法
    /// 都会让第一个键（往往正是拼音的声母）落在闸门之外。
    func setKeyboardEditing(_ editing: Bool) {
        keyboardBridge?.setEditing(editing)
        logger.debug("截图键盘通道：输入框编辑态 → " + (editing ? "放行" : "接管"))
    }
}
