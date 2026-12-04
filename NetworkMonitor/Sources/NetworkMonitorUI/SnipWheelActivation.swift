import CoreGraphics
import Foundation
import NetworkMonitorCore

// MARK: - 悬停激活闸门：命中后多久才允许滚轮接管

/// 指针停到一条标注上之后，要「稳住」多久滚轮才真的去调它

/// 为什么需要这道闸：指针定向把「调谁」交给了鼠标位置，而鼠标在真实操作里一直在动 ——
/// 从画布一侧划到另一侧时会顺路扫过好几条标注。若一扫到就接管，用户想调的那条还没停稳，
/// 途中掠过的先被改了；触控板的惯性滚动更糟：手指离开后事件还在持续，落点早已不是起点。
/// 要求「停住一小会儿」之后才接管，等价于要求用户先表达「我就是要调这个」。
///
/// 150ms 的取法：快速划过一条 100pt 宽的标注约 100…200ms，取上沿即滤掉路过；
/// 而用户刻意停留找目标时通常远超这个量级，不会觉得「要等一下才生效」。
///
/// 纯值类型：不读时钟、不碰 AppKit —— 调用方把「现在几点」传进来，TestRunner 可以直接断言
/// 「刚划过 / 稳住 100ms / 稳住 200ms」三档行为。
public enum SnipWheelHoverGate {

    /// 接管前的稳定时长（秒）
    public static let dwell: TimeInterval = 0.15

    /// 命中已稳定的标注了吗
    ///
    /// - Parameters:
    ///   - hoveredIndex: 当前悬停命中的标注下标（nil = 没命中任何标注）
    ///   - activatedAt: 该下标开始稳定悬停的时刻（nil = 刚命中，还没记）
    ///   - now: 当前时刻
    /// - Returns: 只有「命中了某条标注」且「已稳住满 dwell」才为 true
    public static func isActivated(hoveredIndex: Int?,
                                   activatedAt: TimeInterval?,
                                   now: TimeInterval) -> Bool {
        guard hoveredIndex != nil, let activatedAt else { return false }
        // 时钟回拨 / 第一次记时间用了未来值时按「没稳住」处理：宁可多等一帧，
        // 也不要在指针还在飞的时候把图形改掉（那一下是撤销不回来的手感事故）
        guard now >= activatedAt else { return false }
        return now - activatedAt >= dwell
    }
}

// MARK: - 有没有「一条已画的标注」可调

/// 悬停高亮该不该画的判据
///
/// 只有真的画过东西才有「指针停上去会调它」这回事；空画布上不留描边，
/// 否则鼠标一动就有一圈蓝框跟着跑，像在选什么却什么都没选。
public enum SnipWheelHoverHighlight {

    /// 该高亮（且滚轮该接管）的标注下标：命中且已稳定过闸，否则 nil
    ///
    /// 高亮与接管共用这一个判据是刻意的：若描边先亮、滚轮却还不生效，用户会认为「它选中了但不听话」；
    /// 若滚轮已经生效、描边还没出现，用户永远不知道刚才改的是哪一条。两者必须同时发生。
    public static func index(hoveredIndex: Int?,
                             activatedAt: TimeInterval?,
                             now: TimeInterval) -> Int? {
        SnipWheelHoverGate.isActivated(hoveredIndex: hoveredIndex,
                                       activatedAt: activatedAt,
                                       now: now) ? hoveredIndex : nil
    }
}

// MARK: - ⇧ 的语义：等比 / 自由

/// 滚轮缩放的轴向偏好 → 缩放器的轴向
///
/// ⇧ 在本轮从「要不要缩放」卸任（缩放改由指针命中决定，裸滚轮就够），
/// 空出来接管「等比 / 自由」：按住 ⇧ = 只改一条轴。判断集中在纯函数里，
/// 覆盖层只负责把修饰键交进来，避免「哪个键管哪条轴」散落两处后各说各话。
public enum SnipWheelScaleAxis {

    /// 无修饰 = 等比；按住 ⇧ = 自由（按指针相对包围盒中心的位置定主轴）
    ///
    /// 自由缩放的主轴为什么取「指针离开中心更远的那条」：用户把鼠标压在矩形的右边想拉宽，
    /// 指针的横向偏移就明显大于纵向，这一下自然该改宽而不是改高；压在上下边同理。
    /// 指针正压在中心（两轴偏移相等）时回落横向 —— 它不是唯一正确解，
    /// 但必须是**确定**的一个，否则同一手势在浮点误差下会随机改宽或改高。
    public static func resolve(freeform: Bool,
                               annotation: SnipAnnotation,
                               pointer: CGPoint) -> SnipAnnotationScaler.ScaleAxis {
        guard freeform else { return .both }
        let rect = annotation.boundingRect
        let dx = abs(pointer.x - rect.midX)
        let dy = abs(pointer.y - rect.midY)
        return dy > dx ? .vertical : .horizontal
    }
}
