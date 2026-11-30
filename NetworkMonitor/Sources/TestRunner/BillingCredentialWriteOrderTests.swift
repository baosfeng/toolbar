import Foundation
import NetworkMonitorCore
import NetworkMonitorFeatureBilling

// MARK: - 额度凭据写入顺序（未启用实例也要能存）

/// 回归：额度 provider 默认关闭，`BillingMonitor.states` 只装已启用实例。
/// 旧实现把 `credentialStore.setCredential` 放在「状态表命中」之后，
/// 于是「额度 Provider 设置页先填 Key、再打开开关」这一正常顺序里，
/// 凭据被静默丢弃：行内仍显示未配置、开关保持置灰，看起来就是「无法添加监控」。
///
/// 本套件只断言存储层结果与状态表结果，不发起网络请求（`refresh` 走的是真实 provider，
/// 但 `focus.fetchUsage` / `fetchBalance` 这里不关心——写入路径本身是同步的）。
@MainActor
func runBillingCredentialWriteOrderTests() {
    print("\n🧪 Testing 额度凭据写入顺序（停用中的实例也能落盘）...")
    testStoppedInstanceCredentialPersists()
    testEnabledInstanceCredentialUpdatesState()
    testClearWhileStopped()
    print("✅ 额度凭据写入顺序 works")
}

// MARK: - 停用中的实例

@MainActor
private func testStoppedInstanceCredentialPersists() {
    let storage = InMemoryStorage()
    let credentials = PreferencesBillingCredentialStore(storage: storage,
                                                        secrets: InMemorySecretStorage(),
                                                        environment: [:])
    let preferences = BillingProviderPreferences(storage: storage)
    let registry = BillingProviderRegistry()
    registry.register(InstanceStubProvider(id: "deepseek", displayName: "DeepSeek"),
                      instance: BillingInstanceID.defaultInstance(kindID: "deepseek", title: "DeepSeek"))
    let monitor = BillingMonitor(registry: registry,
                                 credentialStore: credentials,
                                 preferences: preferences,
                                 logger: RecordingLogger())

    // 默认关闭：该实例此刻根本不在状态表里（这正是缺陷的触发条件）
    assertEqual(monitor.states.isEmpty, true, "默认关闭时状态表为空")
    assertEqual(credentials.credentialResolution(for: "deepseek").isConfigured, false,
                "填入之前未配置")

    monitor.saveCredential("sk-deepseek-test", providerID: "deepseek")

    assertEqual(credentials.credentialResolution(for: "deepseek").isConfigured, true,
                "停用中的实例保存凭据后必须真的落盘（旧实现在这里静默丢弃）")
    assertEqual(monitor.states.isEmpty, true, "未打开开关前不凭空造状态条目")

    // 打开开关 = 正常顺序的后半段：状态按存储重新判定，凭据仍在
    monitor.setProviderEnabled(true, providerID: "deepseek")
    assertEqual(monitor.states.count, 1, "打开开关后状态表出现该实例")
    assertEqual(monitor.states.first?.isConfigured, true,
                "打开开关后按凭据存储判定为已配置（不是回到未配置）")
    assertEqual(BillingVisibilityRule.isVisibleInCredits(isConfigured: true, isEnabled: true), true,
                "已配置 + 已启用 → 额度页可见")
}

// MARK: - 已启用的实例

@MainActor
private func testEnabledInstanceCredentialUpdatesState() {
    let storage = InMemoryStorage()
    let credentials = PreferencesBillingCredentialStore(storage: storage,
                                                        secrets: InMemorySecretStorage(),
                                                        environment: [:])
    let preferences = BillingProviderPreferences(storage: storage)
    preferences.setEnabled(true, for: "deepseek")
    let registry = BillingProviderRegistry()
    registry.register(InstanceStubProvider(id: "deepseek", displayName: "DeepSeek"),
                      instance: BillingInstanceID.defaultInstance(kindID: "deepseek", title: "DeepSeek"))
    let monitor = BillingMonitor(registry: registry,
                                 credentialStore: credentials,
                                 preferences: preferences,
                                 logger: RecordingLogger())
    assertEqual(monitor.states.count, 1, "已启用实例进入状态表")

    monitor.saveCredential("sk-deepseek-test", providerID: "deepseek")
    assertEqual(monitor.states.first?.isConfigured, true, "已启用实例保存后状态就地更新为已配置")

    // 清除同样不受状态表影响：密文必须真的消失
    monitor.clearCredential(providerID: "deepseek")
    assertEqual(credentials.credentialResolution(for: "deepseek").isConfigured, false,
                "清除后存储里不留凭据")
    assertEqual(monitor.states.first?.isConfigured, false, "清除后状态回到未配置")
}

// MARK: - 清除在停用态下同样生效（与保存共用一条写入路径）

@MainActor
func testClearWhileStopped() {
    let storage = InMemoryStorage()
    let credentials = PreferencesBillingCredentialStore(storage: storage,
                                                        secrets: InMemorySecretStorage(),
                                                        environment: [:])
    credentials.setCredential("sk-old", for: "deepseek")
    let preferences = BillingProviderPreferences(storage: storage)
    let registry = BillingProviderRegistry()
    registry.register(InstanceStubProvider(id: "deepseek", displayName: "DeepSeek"),
                      instance: BillingInstanceID.defaultInstance(kindID: "deepseek", title: "DeepSeek"))
    let monitor = BillingMonitor(registry: registry,
                                 credentialStore: credentials,
                                 preferences: preferences,
                                 logger: RecordingLogger())
    monitor.clearCredential(providerID: "deepseek")
    assertEqual(credentials.credentialResolution(for: "deepseek").isConfigured, false,
                "停用中的实例清除凭据也必须真的删掉密文")
}
