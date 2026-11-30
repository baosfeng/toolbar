import Foundation

// MARK: - 套件登记：Billing 域
//
// 覆盖：provider / 窗口 / 提醒 / 多实例
//
// 本域全部测试入口的**唯一登记处**：新增本域测试文件时只在这里加一行调用，
// 不必改 main.swift（它只剩域调度、不再随测试增长，不会贴到 500 行门禁线）。
// 顺序即执行顺序；行尾注释是该套件覆盖的口径。忘了登记不会编译报错，
// 但 TestSuiteRegistrationTests 会把「定义了却没人调用」的套件判红。
//
// @MainActor 与改造前的顶层代码保持同等隔离语义：main.swift 的顶层语句在 Swift 6 下
// 就是 MainActor，个别套件（runClipboardPanelMockTests）本身是 @MainActor。

@MainActor
func runBillingSuites() {
    runBillingTimeFormatTests()
    runBillingNotificationMappingTests()
    runBillingHeroLogicTests()
    runBillingEmptyStateLogicTests()
    runBillingPercentDisplayTests()
    runBillingTests()
    runBillingVisibilityTests()
    runBillingFeatureBoundaryTests()
    runBillingInstanceTests()
    runBillingProviderPreferenceTests()
    runBillingCredentialWriteOrderTests()
    runProviderRowStatusAndWindowInventoryTests()
    runBillingRecoveredWindowTests()
    runBillingAlertTests()
    runBillingExhaustionTests()
    runBillingRecoveryTests()
    runOpenDesignBillingTests()
    runOpenDesignUsageTests()
    runOpencodeGoBillingTests()
    runOpencodeGoWindowFieldTests()
    runBillingProviderDecodingTests()
    runBillingBalanceProviderDecodingTests()
    runBillingRefreshGateTests()
    runBillingCellLayoutTests()
    runBillingUnavailableValueTests()
    runBillingAggregateTests()
    runBillingChartAggregateTests()
    runBillingChartGeometryTests()
}
