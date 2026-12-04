import CoreGraphics
import Foundation
import NetworkMonitorCore
import NetworkMonitorUI

// MARK: - 连续调整（滚轮 / 捏合）的撤销粒度
//
// 这条测试守的是「分组撤销」这件事本身。它此前**整条通路是死代码**：
// `SnipNumericController.replaceAnnotationWithGroup` 只有声明与读取、没有任何赋值处，
// 于是滚轮每格都走普通 replace → 每格记一步历史。
// 「滚 5 格撤销 5 次」这种断言如果不写，编译器不会报错、界面看起来也一切正常，
// 只有用户按 ⌘Z 一次画面几乎没动时才会察觉。
func runSnipGroupedUndoTests() {
    print("🧪 Testing 连续调整的分组撤销...")

    let base = SnipAnnotation(kind: .rectangle,
                              start: CGPoint(x: 10, y: 10),
                              end: CGPoint(x: 110, y: 110))
    /// 第 n 格的「变大一格」：宽度 100 + n*20，便于直接读回判定退了几格
    func resized(_ n: Int) -> SnipAnnotation {
        SnipAnnotation(kind: .rectangle,
                       start: base.start,
                       end: CGPoint(x: base.start.x + 100 + CGFloat(n) * 20, y: base.end.y))
    }

    // MARK: 同一分组连续写 5 次 = 一步
    var grouped = SnipAnnotationStack()
    grouped.add(base)
    let group = SnipScrollGrouping.group(kind: "scale", index: 0, gesture: 1)
    for step in 1...5 {
        grouped.replaceGrouped(at: 0, with: resized(step), group: group)
    }
    assertEqual(grouped.annotations[0].boundingRect.width, 200, "滚 5 格后宽度 200")
    grouped.undo()
    assertEqual(grouped.annotations[0].boundingRect.width, 100,
                "撤销 1 次回到最初（5 格合并成一步，而不是退一格到 180）")
    grouped.redo()
    assertEqual(grouped.annotations[0].boundingRect.width, 200, "重做一次回到滚完的样子（中间帧不留痕）")
    grouped.undo()
    assertEqual(grouped.annotations[0].boundingRect.width, 100, "再撤销一次仍是整段退回")
    grouped.undo()
    assertEqual(grouped.annotations.isEmpty, true,
                "第二下撤销才回到「什么也没画」（整段滚轮一共只占一步）")

    // MARK: 反例：逐格普通 replace 会让撤销栈暴涨（这就是改前的形态）
    var perStep = SnipAnnotationStack()
    perStep.add(base)
    for step in 1...5 {
        perStep.replace(at: 0, with: resized(step))
    }
    perStep.undo()
    assertEqual(perStep.annotations[0].boundingRect.width, 180,
                "反例：每格记一步时撤销 1 次只退一格（改前就是这个行为）")

    // MARK: 「滚 5 格要按几次 ⌘Z 才回到原点」—— 改前 5 次 / 改后 1 次
    func undoPresses(_ total: Int, grouped: Bool) -> Int {
        var stack = SnipAnnotationStack()
        stack.add(base)
        for step in 1...total {
            if grouped {
                stack.replaceGrouped(at: 0, with: resized(step),
                                     group: SnipScrollGrouping.group(kind: "scale", index: 0, gesture: 1))
            } else {
                stack.replace(at: 0, with: resized(step))
            }
        }
        var presses = 0
        while stack.canUndo {
            stack.undo()
            presses += 1
            // 回到「只剩最初那一条、且宽度仍是原始的 100」即停
            if stack.annotations.count == 1, stack.annotations[0].boundingRect.width == 100 { break }
        }
        return presses
    }
    assertEqual(undoPresses(5, grouped: false), 5, "改前：滚 5 格要按 5 次撤销才回到原点")
    assertEqual(undoPresses(5, grouped: true), 1, "改后：滚 5 格只要按 1 次撤销就回到原点")
    assertEqual(undoPresses(30, grouped: false), 30, "改前：滚 30 格 = 30 步撤销（这就是要修的形态）")
    assertEqual(undoPresses(30, grouped: true), 1, "改后：滚 30 格仍只是一步")

    // MARK: 换分组 = 新的一步
    var twoGroups = SnipAnnotationStack()
    twoGroups.add(base)
    for step in 1...3 {
        twoGroups.replaceGrouped(at: 0, with: resized(step),
                                 group: SnipScrollGrouping.group(kind: "scale", index: 0, gesture: 1))
    }
    for step in 4...5 {
        twoGroups.replaceGrouped(at: 0, with: resized(step),
                                 group: SnipScrollGrouping.group(kind: "scale", index: 0, gesture: 2))
    }
    twoGroups.undo()
    assertEqual(twoGroups.annotations[0].boundingRect.width, 160,
                "松手再滚是新的一段：撤销退回第一段结束时的宽度")
    twoGroups.undo()
    assertEqual(twoGroups.annotations[0].boundingRect.width, 100, "再撤销一次回到最初")

    // MARK: 换对象 / 换旋钮同样是新的一步
    var otherTarget = SnipAnnotationStack()
    otherTarget.add(base)
    otherTarget.add(SnipAnnotation(kind: .rectangle,
                                   start: CGPoint(x: 200, y: 10),
                                   end: CGPoint(x: 300, y: 110)))
    otherTarget.replaceGrouped(at: 0, with: resized(1),
                               group: SnipScrollGrouping.group(kind: "scale", index: 0, gesture: 1))
    otherTarget.replaceGrouped(at: 0, with: resized(2),
                               group: SnipScrollGrouping.group(kind: "scale", index: 0, gesture: 1))
    let otherMoved = SnipAnnotation(kind: .rectangle,
                                    start: CGPoint(x: 200, y: 10),
                                    end: CGPoint(x: 340, y: 110))
    otherTarget.replaceGrouped(at: 1, with: otherMoved,
                               group: SnipScrollGrouping.group(kind: "scale", index: 1, gesture: 1))
    otherTarget.undo()
    assertEqual(otherTarget.annotations[1].boundingRect.width, 100,
                "换标注就是新的一步：撤销只退回第二条")
    assertEqual(otherTarget.annotations[0].boundingRect.width, 140,
                "第一条的前两格没有被并进第二条那一步")

    // MARK: 撤销之后继续滚，不并进被撤销的那一组
    var afterUndo = SnipAnnotationStack()
    afterUndo.add(base)
    let wheel = SnipScrollGrouping.group(kind: "font", index: 0, gesture: 7)
    afterUndo.replaceGrouped(at: 0, with: resized(1), group: wheel)
    afterUndo.replaceGrouped(at: 0, with: resized(2), group: wheel)
    afterUndo.undo()
    assertEqual(afterUndo.annotations[0].boundingRect.width, 100, "撤销回到最初")
    afterUndo.replaceGrouped(at: 0, with: resized(3), group: wheel)
    afterUndo.undo()
    assertEqual(afterUndo.annotations[0].boundingRect.width, 100,
                "撤销后的下一次调整是新的一步（不会并进被撤销的那组）")

    // MARK: 越界下标不改动、不记步
    var outOfRange = SnipAnnotationStack()
    outOfRange.add(base)
    outOfRange.replaceGrouped(at: 9, with: resized(1), group: "wheel:scale:9#1")
    assertEqual(outOfRange.annotations.count, 1, "越界下标不新增标注")

    // MARK: 手势边界判定（阶段 + 空闲间隔）
    assertEqual(SnipScrollGrouping.continuesGesture(lastActivity: nil, now: 10,
                                                    phaseEnded: false, hasMomentum: false),
                false, "第一次滚轮不算接续")
    assertEqual(SnipScrollGrouping.continuesGesture(lastActivity: 10, now: 10.3,
                                                    phaseEnded: false, hasMomentum: false),
                true, "密集滚轮属于同一次调整")
    assertEqual(SnipScrollGrouping.continuesGesture(lastActivity: 10, now: 11.5,
                                                    phaseEnded: false, hasMomentum: false),
                false, "停下超过 0.8s 再滚就是新的一次")
    assertEqual(SnipScrollGrouping.continuesGesture(lastActivity: 10, now: 10.1,
                                                    phaseEnded: true, hasMomentum: false),
                false, "手势结束事件本身不算接续")
    assertEqual(SnipScrollGrouping.continuesGesture(lastActivity: 10, now: 10.1,
                                                    phaseEnded: false, hasMomentum: true),
                false, "惯性阶段不算接续")

    var session = SnipNumericSession()
    let first = session.beginGesture(now: 100, phaseEnded: false, hasMomentum: false)
    let same = session.beginGesture(now: 100.2, phaseEnded: false, hasMomentum: false)
    assertEqual(first, same, "同一段手势的代号不变")
    let next = session.beginGesture(now: 105, phaseEnded: false, hasMomentum: false)
    assertEqual(next > first, true, "停手之后再滚，代号前进（新的一组）")
    let afterEnd = session.beginGesture(now: 105.1, phaseEnded: true, hasMomentum: false)
    assertEqual(afterEnd > next, true, "手势结束立刻开新组")
    session.resetScroll()
    let afterReset = session.beginGesture(now: 105.2, phaseEnded: false, hasMomentum: false)
    assertEqual(afterReset > afterEnd, true, "换旋钮后第一格是新的一组")

    // 分组标识包含「旋钮 + 下标 + 手势代号」三段，任一段变化都落新组
    assertEqual(SnipScrollGrouping.group(kind: "scale", index: 0, gesture: 1)
                == SnipScrollGrouping.group(kind: "scale", index: 0, gesture: 2), false,
                "手势代号不同 → 不同分组")
    assertEqual(SnipScrollGrouping.group(kind: "scale", index: 0, gesture: 1)
                == SnipScrollGrouping.group(kind: "font", index: 0, gesture: 1), false,
                "旋钮不同 → 不同分组")

    // MARK: 接线守卫：分组闭包必须真的被赋值
    //
    // 这一段是本轮最该存在的断言。上面的纯逻辑测试全绿也拦不住这次的 bug ——
    // 栈和路由都是对的，错的是「没人给控制器装分组闭包」，于是它永远走普通 replace。
    // 纯函数测不到「信号有没有被接上」，只能读源码判。
    runGroupedUndoWiringGuard()

    print("✅ 连续调整的分组撤销测试通过")
}

// MARK: - 接线守卫（读源码）

/// `replaceAnnotationWithGroup` 必须同时有「声明 / 读取 / 赋值」三处
///
/// 判据照抄 `SnipKeyboardWiringGuard` 的思路：这个 bug 的形态是「声明了、读了、没人赋值」，
/// 编译器与纯逻辑测试都不会报，只有按 ⌘Z 的人会发现。
private func runGroupedUndoWiringGuard() {
    guard let root = SnipKeyboardWiringGuard.sourceRoot() else {
        print("❌ 找不到源码根 Sources/NetworkMonitor（#filePath 反推失败）")
        TestAssertions.recordFailure("分组撤销接线守卫：找不到源码根")
        return
    }
    let wiringPath = root.appendingPathComponent("Snip/Numeric/SnipNumericWiring.swift")
    let routingPath = root.appendingPathComponent("Snip/Numeric/SnipPointerRouting.swift")
    let stackPath = root.deletingLastPathComponent()
        .appendingPathComponent("NetworkMonitorCore/Domain/Models/SnipAnnotationStack.swift")
    guard let wiring = try? String(contentsOf: wiringPath, encoding: .utf8),
          let routing = try? String(contentsOf: routingPath, encoding: .utf8),
          let stack = try? String(contentsOf: stackPath, encoding: .utf8) else {
        print("❌ 读不到分组撤销相关源码（wiring / routing / stack）")
        TestAssertions.recordFailure("分组撤销接线守卫：读不到源码")
        return
    }
    assertContains(wiring, "replaceAnnotationWithGroup: {",
                   "覆盖层必须给控制器装分组写入闭包（缺了就是「每格记一步历史」的死代码形态）")
    assertContains(wiring, "replaceGrouped(at: index", "分组闭包要落到栈的分组合并写入")
    assertContains(routing, "replaceAnnotationWithGroup", "路由要读这条闭包（分组分支不能恒为空）")
    assertContains(routing, "SnipScrollGrouping.group(", "分组 id 由纯函数拼，不要在路由里手写字符串")
    assertContains(stack, "public mutating func replaceGrouped(", "栈要提供分组合并写入")
}
