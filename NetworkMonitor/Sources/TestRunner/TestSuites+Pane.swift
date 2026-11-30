import Foundation

// MARK: - 套件登记：Pane 域
//
// 覆盖：分页装配 / 自绘层 / 主题 / 面板高度
//
// 本域全部测试入口的**唯一登记处**：新增本域测试文件时只在这里加一行调用，
// 不必改 main.swift（它只剩域调度、不再随测试增长，不会贴到 500 行门禁线）。
// 顺序即执行顺序；行尾注释是该套件覆盖的口径。忘了登记不会编译报错，
// 但 TestSuiteRegistrationTests 会把「定义了却没人调用」的套件判红。
//
// @MainActor 与改造前的顶层代码保持同等隔离语义：原先 main.swift 的顶层语句
// 在 Swift 6 下就是 MainActor，个别套件（runClipboardPanelMockTests）本身是
// @MainActor，域函数不标就会报 actor 隔离错误。

@MainActor
func runPaneSuites() {
    runSettingsDirectoryTests()
    runMenuPanelMetricsTests()
    runPaneValueFormattingTests()
    runNetworkHeroLayoutTests()  // 网络页 Hero：折线吃满整行宽度（改前写死 84pt + 中间空白）
    runPaneCardLayoutTests()
    runPaneValueSizingTests()
    runMenuBarDisplayTests()
    // 菜单栏 17 项前缀（完整 / 短标签 / 逐项自定义）与计数类单位分派
    runMenuBarLabelTests()
    runSettingsOrderTests()
    runPaneHeightBudgetTests()
    runPaneAssemblyTests()
    runDrawnRowLayoutTests()
    runDrawnInteractionTests()
    runDrawnUnflipTests()
    runDrawnSurfaceMathTests()
    runPanelTabCatalogTests()  // 分页
    // 分页 / 设置分类的组装式装配（Descriptor + Registry：正常 / 重复 / 缺项 / 顺序）
    runPaneModuleRegistryTests()
    runSettingsSectionRegistryTests()
    runThemeContrastTests()
    runRenderTierTests()
    runRenderTierGlassTests()
    runRenderTierGateTests()
    // 面板 tick 的三层判定（额度 / 可见层 / 中频）与 5 秒系统页闸门
    runPanelRefreshPolicyTests()
    // 系统页首屏补齐：采样事件到达且上次渲染还是空时立刻补一帧（否则要等 5 秒）
    runSystemFirstFrameFillTests()
    // 高度重算的两道闸门（签名 / 三档节流 / force 穿透）
    runPanelContentSizingTests()
    runPanelAnchorTests()  // 面板锚点贴状态项中心（beak 恒在窗口中心），不随按钮宽度漂移
    runAppearancePreferencesTests()
    runSettingsThemeTests()
    runSettingsRowIconMapTests()  // 设置行图标白名单：符号名逐条可解析、未登记不猜
    runMenuBarIconStatusKeyTests()  // 自绘图像签名：同输入同签名、任一像素输入变化必换签名
    runIconCatalogTests()  // 图标唯一入口：同输入复用同一张图、超限清空（新业务不必考虑缓存）
    runChartMathTests()  // 图表几何：清洗 / 归一化 / 点位 / 柱布局 / 命中（ChartView 与业务共用）
    runMenuBarIconLabelTests()  // 菜单栏图标化：只替换前缀、数值保留、前缀对不上不换
    runMenuBarMetricIconTests()  // 17 项图标：每项必有、两两不同、系统可解析（设置页与菜单栏同源）
    runCLIPageTargetTests()  // nmcli page 的目标解析（错目标必须报错，不许猜一个页面输出假证据）
}
