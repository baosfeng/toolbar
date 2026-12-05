import Foundation
import NetworkMonitorCore
import NetworkMonitorUI

// MARK: - 系统页首屏补齐判据

/// 回归：系统页「有时候整个是空的」
///
/// 链路：面板打开 → `systemMonitor.poll()` → 紧接着渲染（此刻快照还是上一帧，冷启动更是没有）
/// → CPU / GPU 显示「—」→ 要等 5 秒闸门才出数字。用户看到的就是「打开系统面板一片 —」。
///
/// 采样服务现在在回写快照后发 `AppEvents.systemMetricsChanged`，面板据此补一帧；
/// 「要不要补」由这里的纯判据决定：只在「展开 + 刚拿到关键数据 + 上次渲染还没有」时补，
/// 避免每拍都重排五张卡。
func runSystemFirstFrameFillTests() {
    print("\n🧪 Testing 系统页首屏补齐判据（采样事件驱动）...")
    testFirstFrameFill()
    testEventName()
    print("✅ 系统页首屏补齐判据 works")
}

// MARK: - 判据

private func testFirstFrameFill() {
    // 冷启动：展开、采样刚到、上次渲染还是空的 → 必须补一帧
    assertEqual(PanelRefreshPolicy.shouldFillSystemFirstFrame(panelVisible: true,
                                                              hasPrimaryData: true,
                                                              lastRenderHadPrimaryData: false),
                true, "刚拿到关键数据且上次是空 → 立刻补渲染")

    // 已经有数据了：不补（5 秒闸门照常管，避免每拍重排五卡）
    assertEqual(PanelRefreshPolicy.shouldFillSystemFirstFrame(panelVisible: true,
                                                              hasPrimaryData: true,
                                                              lastRenderHadPrimaryData: true),
                false, "已有数据 → 不额外补渲染（节拍仍归 5 秒闸门）")

    // 本帧仍无关键数据：不补（补了也只是把「—」重画一遍）
    assertEqual(PanelRefreshPolicy.shouldFillSystemFirstFrame(panelVisible: true,
                                                              hasPrimaryData: false,
                                                              lastRenderHadPrimaryData: false),
                false, "本帧仍无数据 → 不补")

    // 面板收起：不补（没有观众，下次展开 refreshAll 会补）
    assertEqual(PanelRefreshPolicy.shouldFillSystemFirstFrame(panelVisible: false,
                                                              hasPrimaryData: true,
                                                              lastRenderHadPrimaryData: false),
                false, "面板收起 → 不补（展开时再渲染）")

    // 慢节拍那一帧：即便 CPU 已有数据也要补一次 —— 进程榜 / 电池 / Wi-Fi / 温度比 CPU 晚到位
    assertEqual(PanelRefreshPolicy.shouldFillSystemFirstFrame(panelVisible: true,
                                                              hasPrimaryData: true,
                                                              lastRenderHadPrimaryData: true,
                                                              isSlowSampleArrival: true),
                true, "慢节拍到达 → 无条件补渲染（进程榜等慢档指标只有这一帧才有）")
    assertEqual(PanelRefreshPolicy.shouldFillSystemFirstFrame(panelVisible: false,
                                                              hasPrimaryData: true,
                                                              lastRenderHadPrimaryData: true,
                                                              isSlowSampleArrival: true),
                false, "面板收起时慢节拍也不补（没有观众）")
}

// MARK: - 事件名

private func testEventName() {
    // 事件名一旦写出就是跨模块契约（服务层发、面板订阅），改名会让两者静默失联
    assertEqual(AppEvents.systemMetricsChanged.rawValue, "AppEvents.systemMetricsChanged",
                "系统指标新样本事件名（服务层与面板共用的唯一契约）")
    // 慢节拍标记走 userInfo，键名同样是跨模块契约
    // 通知在主线程同步派发：在闭包里直接断言，不需要等待
    let seen = SlowSampleSink()
    let token = NotificationCenter.default.addObserver(forName: AppEvents.systemMetricsChanged,
                                                       object: nil, queue: nil) { note in
        seen.values.append(note.userInfo?[AppEvents.systemMetricsSlowSampleKey] as? Bool)
    }
    AppEvents.postSystemMetricsChanged(isSlowSample: true)
    AppEvents.postSystemMetricsChanged(isSlowSample: false)
    NotificationCenter.default.removeObserver(token)
    assertEqual(seen.values, [true, false], "事件携带本帧是否慢节拍（进程榜等慢档指标据此补齐）")
}

// MARK: - 测试用盒子

/// `NotificationCenter.addObserver` 的回调在 Swift 6 里是 `@Sendable`，
/// 直接在闭包里改局部 `var` 会报「mutation of captured var 'seen' in concurrently-executing code」。
/// 实际派发是同步的（`AppEvents.postSystemMetricsChanged` 在调用线程上投递），
/// 这里用显式 `@unchecked Sendable` 的盒子承接，与 TestRunner 其它用例口径一致。
private final class SlowSampleSink: @unchecked Sendable {
    var values: [Bool?] = []
}
