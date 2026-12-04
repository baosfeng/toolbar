import AppKit
import NetworkMonitorCore
import NetworkMonitorUI

// MARK: - 拖动已有标注（平移 + 把手缩放）
//
// 文件名没有沿用 SnipOverlayView+* 前缀：同族合计门禁按类名前缀聚合，
// SnipOverlayView 族已贴着基线上限，再挂一个 +AnnotationDrag 会直接把门禁顶红。

/// 按住一条已经画好的标注拖，是贴纸类工具最基础的手势 —— 拖内部整条平移，
/// 拖四角把手按对角锚点缩放。
///
/// 为什么必须单独一族文件：这套状态机有「按下暂存 → 过阈值才开始算拖动 → 每帧只写瞬态 →
/// 松手才落一步历史」四段，与「画新图形」的草稿状态机形状完全不同。
/// 混进 +Annotation 会让「为什么拖了没反应」这个问题的三个可疑点（命中、阈值、撤销）再次糊在一起。
///
/// 撤销粒度：整段拖拽 = **一步**。做法是按下后第一次真正移动时调一次
/// annotationStack.beginInteractiveEdit() 记下起始快照，之后每帧走 replaceTransiently
/// （不记历史），松手什么都不记 —— 栈里最后一项恰好是拖动前的样子，
/// 撤销一次回拖动前、重做一次回拖动后，不会再出现「拖 60 帧 = 60 步撤销」。
extension SnipOverlayView {

    /// 按下时暂存的拖动目标；nil = 这一次按下与标注拖拽无关
    ///
    /// Swift 扩展不能加存储属性，真正的字段挂在主类上（SnipOverlayView.annotationDragSession），
    /// 这里只做转发，读起来仍像「拖动自己的一份状态」。
    var pendingAnnotationDrag: SnipAnnotationDragSession? {
        get { annotationDragSession }
        set { annotationDragSession = newValue }
    }

    // MARK: - 按下

    /// 按下时解析「这一下是不是要拖标注」，并暂存拖动会话
    ///
    /// 命中优先级（见 SnipMouseHitKind）：标注把手 > 标注内部 > 选区把手 > 新选区。
    /// 这里只负责前两档，后两档交给调用方原有的 state 状态机 —— 所以返回 false 时
    /// 调用方必须继续往后续分支走，不能直接当成「已处理」。
    ///
    /// - Returns: true 表示这一下归标注拖拽处理
    @discardableResult
    func beginAnnotationDrag(at point: CGPoint, clickCount: Int) -> Bool {
        guard state.phase == .selected,
              let selection = state.selection,
              selection.contains(point) else { return false }
        // 文字输入框在场时，画布上的按下要先落字（与既有的收笔 / 点别处流程一致），
        // 不能同时开始拖另一条标注，否则这一下既提交又拖动，用户看到图形莫名跳一格
        guard !hasActiveTextInput else { return false }
        // 折线草稿还在（等回车提交）时，点击是「再接一段」，不能被拖走
        guard draftAnnotation == nil else { return false }
        guard let target = SnipAnnotationHitResolver.target(at: point,
                                                            annotations: annotationStack.annotations,
                                                            selectedIndex: selectedAnnotationIndex,
                                                            eligible: dragEligibleAnnotation) else {
            return false
        }
        // 双击已选中的文字 = 改内容，不是拖它。单击仍然可以拖（这是本轮补上的能力）。
        if clickCount >= 2, case .move(let index) = target,
           annotationStack.annotations.indices.contains(index),
           annotationStack.annotations[index].kind == .text {
            return false
        }
        pendingAnnotationDrag = SnipAnnotationDragSession(target: target,
                                                          origin: point,
                                                          started: false)
        // 这一下归标注拖拽，就不该再被「松手时位移小 → 判成单击选窗」抢走：
        // 那套判据读的是按下时暂存的窗口，这里把它清掉
        pressPoint = nil
        pressedWindow = nil
        // 已选中的就是它 → 保持选中；点到另一条 → 选中它，把「我现在动的是谁」说到位
        selectedAnnotationIndex = target.index
        needsDisplay = true
        return true
    }

    /// 当前这次按下允许拖动哪些标注
    ///
    /// - 没有工具态（只是操作选区）：整条标注都可以拖 —— 这时用户手里没有「下一笔」的概念，
    ///   任何看得见的图形都可以挪。
    /// - 有工具态：只认同类型，与「点中同类型图形即选中」的既有语义一致。
    ///   但文字例外且分两段：**已选中的文字**允许拖（这样才能挪位置），
    ///   未选中的文字让给「点一下进编辑」—— 否则文字一旦落字就再也挪不动。
    private func dragEligibleAnnotation(_ index: Int, _ annotation: SnipAnnotation) -> Bool {
        // 轨迹类（画笔 / 折线）无论何时都让给绘制：命中带宽，点一下就被拖走会让「接着上一笔继续画」
        // 变得不可能（与 selectSameKindAnnotationIfHit 同一条判据）
        guard !annotation.kind.isStroke else { return false }
        // 动作型工具（橡皮擦 / 识别文字）从不拖标注：它们指哪儿打哪儿，
        // 若这一刻开始拖动，橡皮擦就变成了移动工具（用户会以为「擦不掉还把它挪跑了」）
        guard activeTool?.isActionTool != true else { return false }
        guard let tool = activeTool, let kind = tool.annotationKind else { return true }
        if kind != annotation.kind { return false }
        if annotation.kind == .text { return index == selectedAnnotationIndex }
        return true
    }

    // MARK: - 拖动

    /// 拖拽：按拖动会话处理平移 / 缩放
    ///
    /// - Returns: true 表示这一次拖拽已被标注拖拽消费
    @discardableResult
    func continueAnnotationDrag(to point: CGPoint, lockingAspect: Bool) -> Bool {
        guard var session = pendingAnnotationDrag else { return false }
        guard annotationStack.annotations.indices.contains(session.target.index) else {
            pendingAnnotationDrag = nil
            return false
        }
        // 防误拖：位移没到阈值就还只是「按下」，不产生任何几何变化
        // （抄 Flameshot 的 MOUSE_DISTANCE_TO_START_MOVING，否则手抖 1pt 就把图形挪歪）
        if !session.started {
            guard SnipAnnotationMover.dragStarted(from: session.origin, to: point) else { return true }
            session.started = true
            session.anchorAnnotation = annotationStack.annotations[session.target.index]
            // 整段拖拽合并成一步撤销：只在这里记一次起始快照
            annotationStack.beginInteractiveEdit()
            pendingAnnotationDrag = session
        }
        guard let anchor = session.anchorAnnotation else { return true }
        let updated: SnipAnnotation
        switch session.target {
        case .move:
            var delta = CGSize(width: point.x - session.origin.x, height: point.y - session.origin.y)
            if let selection = state.selection {
                delta = SnipAnnotationMover.clampedDelta(delta, for: anchor, within: selection)
            }
            updated = SnipAnnotationMover.moved(anchor, by: delta)
        case .resize(_, let handle):
            var clamped = point
            if let selection = state.selection {
                clamped = CGPoint(x: min(max(point.x, selection.minX), selection.maxX),
                                  y: min(max(point.y, selection.minY), selection.maxY))
            }
            // lockingAspect（⇧）在这条通路上不改变轴向：把手本身就带着方向，
            // 「等比 / 自由」是滚轮缩放那一档的语言。留着这个参数是为了让 mouseDragged
            // 的两个调用点同形，将来要加约束时不必改签名。
            updated = SnipAnnotationResizer.resized(anchor, handle: handle, to: clamped).annotation
        }
        annotationStack.replaceTransiently(at: session.target.index, with: updated)
        needsDisplay = true
        return true
    }

    // MARK: - 松手

    /// 松手：结束拖动会话
    ///
    /// **松手时不再记历史步**：`beginInteractiveEdit()` 已经把「拖动前」压进栈、
    /// 中途每帧走的 `replaceTransiently` 不记历史，栈里最后一项恰好就是拖动前 ——
    /// 撤销一次回拖动前、重做一次回拖动后，正好一步。若在这里再调一次 `replace`，
    /// 会压进一份与画面完全相同的快照，于是「撤销一下画面不动、要撤两次才回去」
    /// （这正是任务描述里那类「撤销看起来没反应」的形态）。
    ///
    /// - Returns: true 表示这一次松手属于标注拖拽（调用方不要再把它当成选区松手 / 单击选窗）
    /// - Parameter point: 松手位置；没真正拖起来时用它把这一个「点击」交回原本的点击语义
    @discardableResult
    func endAnnotationDrag(at point: CGPoint) -> Bool {
        guard let session = pendingAnnotationDrag else { return false }
        pendingAnnotationDrag = nil
        needsDisplay = true
        // 没越过防误拖阈值 = 这一下是「单击」，不是拖动。必须把点击语义补回来，
        // 否则「点一下已选中的文字进二次编辑」会被这条拖拽通路悄悄吃掉 ——
        // 文字从此点不开、只能拖动，等于把一个老能力换成了新能力。
        //
        // 只补「拖到标注内部」这一档：把手上的单击不该再走一遍绘制分支
        // （那条路对小图形有可能落到「新建一条」，凭空多出一个图形）。
        if !session.started, session.target.hitKind == .annotationBody {
            _ = handleAnnotationMouseDown(at: point)
        }
        return true
    }

    /// 中途取消（Esc / 右键收笔）：回到按下前的样子
    func cancelAnnotationDrag() {
        guard let session = pendingAnnotationDrag,
              session.started,
              let anchor = session.anchorAnnotation else {
            pendingAnnotationDrag = nil
            return
        }
        if annotationStack.annotations.indices.contains(session.target.index) {
            annotationStack.replaceTransiently(at: session.target.index, with: anchor)
        }
        pendingAnnotationDrag = nil
        needsDisplay = true
    }
}

// MARK: - 拖动会话

/// 一次标注拖拽的状态
struct SnipAnnotationDragSession {
    /// 拖的是谁、怎么拖
    let target: SnipAnnotationDragTarget
    /// 按下时的落点 —— 平移量从它算起，不逐帧累加（逐帧累加会积累浮点漂移）
    let origin: CGPoint
    /// 是否已越过防误拖阈值（越过之前不产生任何几何变化、也不记撤销）
    var started: Bool
    /// 按下瞬间那条标注的样子 —— 拖动每帧都以它为基准重算，避免误差累积
    var anchorAnnotation: SnipAnnotation?
}
