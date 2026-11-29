import Foundation
import NetworkMonitorUI

// MARK: - CLI 页面目标解析
//
// 这些用例守的是「错的目标必须报错，不能静默落到一个看起来正常的页面」：
// 猜错 target 会输出一张图，读图的人以为验收过了，实际看的是别的页。
// 离屏渲染（page render）把这个问题放大成「基线图是错的页，后面所有对比都作废」，
// 所以白名单校验必须在这里判死，而不是等 app 侧静默保持当前分页。

func runCLIPageTargetTests() {
    print("🧪 Testing CLI page target parsing...")

    assertEqual(CLIPageTarget.parse("current"), .current, "current 原样识别")
    assertEqual(CLIPageTarget.parse(""), .current, "空串按 current 处理")
    assertEqual(CLIPageTarget.parse("   "), .current, "纯空白按 current 处理")
    assertEqual(CLIPageTarget.parse("clipboard"), .clipboard, "剪贴板浮层")
    assertEqual(CLIPageTarget.parse("clipboard-panel"), .clipboard, "剪贴板浮层别名")
    assertEqual(CLIPageTarget.parse("menu"), .menu(tabID: nil), "菜单面板不指定分页")
    assertEqual(CLIPageTarget.parse("menu.token"), .menu(tabID: "token"), "菜单面板指定分页")
    assertEqual(CLIPageTarget.parse("MENU.Token"), .menu(tabID: "token"), "大小写不敏感")
    assertEqual(CLIPageTarget.parse("settings"), .settings(sectionID: nil), "设置窗口默认分类")
    assertEqual(CLIPageTarget.parse("settings.clipboard"), .settings(sectionID: "clipboard"), "设置窗口指定分类")
    assertEqual(CLIPageTarget.parse("nope"), nil, "不认识的写法必须报错，不许猜")

    // 白名单：带点的 id 落在表外就必须报错。
    // 改前 menu.nope 会解析成功、app 侧静默保持当前分页 —— 调用方拿到一张别的分页的图
    assertEqual(CLIPageTarget.parse("menu.nope"), nil, "未知分页 id 必须报错，不许退化成「保持当前分页」")
    assertEqual(CLIPageTarget.parse("settings.nope"), nil, "未知设置分类必须报错")
    assertEqual(CLIPageTarget.parse("menu."), .menu(tabID: nil), "只写 menu. 退化为菜单面板本身")
    assertEqual(CLIPageTarget.parse("settings."), .settings(sectionID: nil), "只写 settings. 退化为设置窗口本身")

    // rawValue 与 parse 必须互为逆运算：nmcli 侧打日志 / 回执都用 rawValue
    let roundTrip: [CLIPageTarget] = [.current, .clipboard, .menu(tabID: nil),
                                      .menu(tabID: "token"), .settings(sectionID: nil),
                                      .settings(sectionID: "clipboard")]
    for target in roundTrip {
        assertEqual(CLIPageTarget.parse(target.rawValue), target, "rawValue 往返：" + target.rawValue)
    }

    assertEqual(CLIPageTarget.current.needsOpening, false, "current 不该触发打开页面")
    assertEqual(CLIPageTarget.clipboard.needsOpening, true, "剪贴板浮层需要先打开")

    // 离屏渲染的能力位：只有「页面本身就是自洽视图树」的两类支持
    assertEqual(CLIPageTarget.menu(tabID: "token").supportsOffscreenRender, true, "菜单面板可离屏")
    assertEqual(CLIPageTarget.settings(sectionID: "token").supportsOffscreenRender, true, "设置页可离屏")
    assertEqual(CLIPageTarget.current.supportsOffscreenRender, false, "current 是「眼前那个窗口」，不能离屏")
    assertEqual(CLIPageTarget.clipboard.supportsOffscreenRender, false, "剪贴板浮层取值挂在真实 NSPanel 上，不能离屏")

    // 常量表必须覆盖 App 层会用到的那几个 id（漂移时这里先红）
    assertContains(CLIPageChannel.knownMenuTabIDs.joined(separator: ","), "token", "菜单分页表含 token")
    assertContains(CLIPageChannel.knownSettingsSectionIDs.joined(separator: ","), "clipboard",
                   "设置分类表含 clipboard")

    runCLIPageRenderOptionTests()
    runCLIPageChannelKeyTests()
}

// MARK: - 离屏渲染参数

/// 参数解析守的是「非法取值必须报错，不许静默降级成默认值」
///
/// 静默降级在这里特别危险：调用方以为出了 2x 图、实际拿到 1x，尺寸对不上时
/// 读图的人会先怀疑布局出问题，去查一堆无关的代码。
func runCLIPageRenderOptionTests() {
    print("🧪 Testing CLI page render options...")

    assertEqual(CLIPageRenderOptions.parse(scale: nil, appearance: nil), CLIPageRenderOptions(),
                "缺省 = 2x / 跟随系统外观")
    assertEqual(CLIPageRenderOptions.parse(scale: 1, appearance: "light"),
                CLIPageRenderOptions(scale: 1, appearance: .light), "1x + 浅色")
    assertEqual(CLIPageRenderOptions.parse(scale: 2, appearance: "DARK"),
                CLIPageRenderOptions(scale: 2, appearance: .dark), "外观大小写不敏感")
    assertEqual(CLIPageRenderOptions.parse(scale: 1, appearance: ""),
                CLIPageRenderOptions(scale: 1, appearance: nil), "空串等价于未指定外观")

    assertEqual(CLIPageRenderOptions.parse(scale: 0, appearance: nil), nil, "0 倍非法")
    assertEqual(CLIPageRenderOptions.parse(scale: 3, appearance: nil), nil, "3 倍非法（区间 1...2）")
    assertEqual(CLIPageRenderOptions.parse(scale: nil, appearance: "sepia"), nil, "未知外观档必须报错")

    // 直接构造时按区间夹紧：命令行那条路已经判死了，这里守的是别的调用方
    assertEqual(CLIPageRenderOptions(scale: 9).scale, 2, "构造时超出上限夹到 2")
    assertEqual(CLIPageRenderOptions(scale: -1).scale, 1, "构造时低于上限夹到 1")

    assertEqual(CLIPageRenderOptions(scale: 2, appearance: .dark).describe, "2x/dark", "回执描述带上倍率与外观")
    assertEqual(CLIPageRenderOptions(scale: 1, appearance: nil).describe, "1x/auto", "未指定外观写 auto")
}

// MARK: - 通道常量

/// 通道键的唯一性 —— 两个键撞名会让回执互相覆盖，症状是「有时对有时错」
func runCLIPageChannelKeyTests() {
    print("🧪 Testing CLI page channel keys...")

    let keys = [CLIPageChannel.keyTarget, CLIPageChannel.keyAction, CLIPageChannel.keyRequest,
                CLIPageChannel.keyWindowNumber, CLIPageChannel.keyOutputPath,
                CLIPageChannel.keyScale, CLIPageChannel.keyAppearance,
                CLIPageChannel.keyPixelWidth, CLIPageChannel.keyPixelHeight,
                CLIPageChannel.keyBytes, CLIPageChannel.keyError]
    assertEqual(Set(keys).count, keys.count, "通道 userInfo 的键必须两两不同")
    assertEqual(CLIPageChannel.commandName != CLIPageChannel.receiptName, true, "命令与回执不能同名")

    // 动作的字符串形态是跨进程契约：改名会让新旧包互相听不懂
    assertEqual(CLIPageAction.allCases.map(\.rawValue), ["open", "shot", "render"], "动作字符串冻结")

    // 分页 / 分类表与 App 层枚举同源（漂移时这里先红）
    assertEqual(CLIPageChannel.knownMenuTabIDs, PanelTabCatalog.stableIDs,
                "菜单分页表必须与 PanelTabCatalog.stableIDs 全等（含顺序）")
}
