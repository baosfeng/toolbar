import Foundation
import NetworkMonitorUI

// MARK: - 面板分页懒装配记账（从 main.swift 拆出）

/// 分页懒装配记账断言 —— 纯逻辑层（不依赖 AppKit，容器 `AssemblablePaneHost` 直接调这些判据）
///
/// 1. 冷启动只装配当前分页，其余分页为空；
/// 2. 首次切到某页才装配该页；
/// 3. 重复切页不重建（每页装配次数恒为 1）；
/// 4. 保留集合 = 当前页 ∪ 常驻页；切页口径下当前页恒受保护，收起口径（keepingCurrent: false）
///    才允许连当前页一起释放（收起后只剩常驻页）；
/// 5. 释放判据 = 已装配 − 保留集合，未知 key 不崩、也不会被当成保留页。
func runPaneAssemblyTests() {
    print("\n🧪 Testing PaneAssemblyLedger...")
    do {
        var ledger = PaneAssemblyLedger<String>()
        var created: [String] = []
        // 模拟面板：只有首次装配才「建页」，已装配则复用
        func visit(_ tab: String) {
            if ledger.requestAssembly(tab) { created.append(tab) }
        }

        // 1. 冷启动：只装配首屏，其余五页为空
        visit("network")
        assertEqual(created, ["network"], "冷启动只装配当前分页")
        assertEqual(ledger.assembledCount, 1, "已装配分页数为 1")
        assertEqual(ledger.isAssembled("network"), true, "当前分页已装配")
        assertEqual(ledger.isAssembled("system"), false, "未切到的系统页为空")
        assertEqual(ledger.isAssembled("token"), false, "未切到的 Token 页为空")

        // 2. 首次切到才装配
        visit("system")
        assertEqual(created, ["network", "system"], "首次切到才装配该页")
        assertEqual(ledger.isAssembled("system"), true, "切页后非空")
        assertEqual(ledger.assemblyCount(for: "system"), 1, "首次装配计一次")

        // 3. 切走再切回：不重建、不重复加约束
        visit("network")
        visit("system")
        visit("network")
        assertEqual(created, ["network", "system"], "重复切页不重复创建")
        assertEqual(ledger.assemblyCount(for: "network"), 1, "重复切页后网络页装配次数仍为 1")
        assertEqual(ledger.assemblyCount(for: "system"), 1, "重复切页后系统页装配次数仍为 1")
        assertEqual(ledger.assembledCount, 2, "已装配分页数不因重复切页增加")

        // 4. 六页都切过之后：全部装配，且每页只建一次
        for tab in ["network", "clipboard", "transfer", "credits", "token", "system"] { visit(tab) }
        assertEqual(ledger.assembledCount, 6, "六页都切过之后全部已装配")
        assertEqual(created.count, 6, "每页只创建一次")
        assertEqual(ledger.assemblyCount(for: "credits"), 1, "额度页只创建一次")

        // 5. 未装配页的装配次数为 0（数据转发据此判空跳过），首次请求返回 true
        var fresh = PaneAssemblyLedger<Int>()
        assertEqual(fresh.assembledCount, 0, "新建记账表为空")
        assertEqual(fresh.assemblyCount(for: 3), 0, "未装配分页装配次数为 0")
        assertEqual(fresh.requestAssembly(3), true, "首次请求返回 true（调用方需新建）")
        assertEqual(fresh.requestAssembly(3), false, "再次请求返回 false（调用方复用旧实例）")

        // 6. 释放后再装配：必须重新走「首次」路径，否则重建的页拿不到动作回调与首屏数据
        var recycle = PaneAssemblyLedger<String>()
        assertEqual(recycle.requestAssembly("token"), true, "首次装配返回 true")
        recycle.release("token")
        assertEqual(recycle.isAssembled("token"), false, "释放后不再算已装配")
        assertEqual(recycle.requestAssembly("token"), true, "释放后再装配仍返回 true（重建走首次路径）")
        assertEqual(recycle.assemblyCount(for: "token"), 2, "重建次数可观测（内存策略据此判断是否重建）")

        // 7. 保留集合 = 当前页 ∪ 常驻页（容器切页与收起的共用判据）
        assertEqual(PaneAssemblyLedger<String>.keptKeys(current: "system", resident: ["network"]),
                    ["network", "system"],
                    "当前页与常驻页都保留")
        assertEqual(PaneAssemblyLedger<String>.keptKeys(current: nil, resident: ["network"]),
                    ["network"],
                    "没有当前页时只留常驻")
        assertEqual(PaneAssemblyLedger<String>.keptKeys(current: "general", resident: []),
                    ["general"],
                    "设置页没有常驻分类：只保留当前分类")
        // 真机踩过：当前页被收起释放 → 下次打开「当前分页已选中、内容却整块空白」。
        assertEqual(PaneAssemblyLedger<String>.keptKeys(current: "system", resident: []),
                    ["system"],
                    "常驻为空也必须保住当前页（调用方忘传也不释放它）")
        // 收起口径（keepingCurrent: false）：当前页不再受保护，只留常驻页
        assertEqual(PaneAssemblyLedger<String>.keptKeys(current: "system", resident: ["network"],
                                                        keepingCurrent: false),
                    ["network"],
                    "收起口径只留常驻页（当前页也交还）")

        // 8. 释放判据 = 已装配 − 保留集合；当前页恒不在结果里
        var retention = PaneAssemblyLedger<String>()
        for tab in ["network", "system", "token"] { retention.requestAssembly(tab) }
        assertEqual(retention.keysToRelease(current: "system", resident: ["network"]),
                    ["token"],
                    "切页只释放既不是当前页也不常驻的页")
        assertEqual(retention.keysToRelease(current: "system", resident: []),
                    ["network", "token"],
                    "没有常驻集合时当前页仍受保护")
        assertEqual(retention.keysToRelease(current: "system", resident: ["network"],
                                            keeping: ["token"]),
                    [],
                    "显式豁免的页不释放")
        assertEqual(retention.keysToRelease(current: "system", resident: ["network"],
                                            keepingCurrent: false),
                    ["system", "token"],
                    "收起口径下当前页进入释放集合（收起后只剩常驻页）")
        assertEqual(retention.keysToRelease(current: "system", resident: [],
                                            keepingCurrent: false),
                    ["network", "system", "token"],
                    "常驻为空且不保当前页时全部释放")
        assertEqual(retention.keysToRelease(current: nil, resident: ["network"]),
                    ["system", "token"],
                    "显式传 nil 才是「只留常驻」口径")
        assertEqual(retention.isAssembled("ghost"), false, "未知 key 视为未装配（不崩）")
        retention.release("ghost")
        assertEqual(retention.assembledCount, 3, "释放未知 key 不影响已装配集合")
        assertEqual(retention.keysToRelease(current: "ghost", resident: []),
                    ["network", "system", "token"],
                    "未知当前页不会把任何一页当成保留页")
        retention.release("system")
        assertEqual(retention.isAssembled("system"), false, "释放后不再算已装配")
        assertEqual(retention.requestAssembly("system"), true, "释放后重建走首次路径")

        // 9. 重复 show 同一页不重建（容器据此复用实例，不重复加约束）
        var repeatShow = PaneAssemblyLedger<Int>()
        assertEqual(repeatShow.requestAssembly(7), true, "首次装配返回 true")
        assertEqual(repeatShow.requestAssembly(7), false, "重复 show 同一页不重建")
        assertEqual(repeatShow.assemblyCount(for: 7), 1, "同一页只创建一次")

        print("✅ PaneAssemblyLedger 分页懒装配记账 works")
    }
}
