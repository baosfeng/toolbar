import Foundation
import NetworkMonitorCore
import NetworkMonitorUI

// MARK: - 装配阶段（设置窗口）

/// 设置窗口装配 —— 从 `AppAssemblyStages+Features` 拆出（主文件撞 15 KiB 门禁）
///
/// 阶段本身仍是一处声明、一处执行体：顺序由 `AppAssemblyPlan` 的 requires 拓扑排序决定。
extension AppCoordinator {

    /// 6d. 统一设置窗口（十一个分类页；额度页直接用上一步的 billingMonitor）
    ///
    /// 只登记工厂、不建窗口：窗口首次打开时才实例化（关闭后释放）——
    /// 启动即建会为一个「可能整天不开」的窗口长期付一整棵视图树的内存。
    var settingsStage: AssembleStage {
        AssembleStage(name: AppAssemblyPlan.settings,
                      requires: [AppAssemblyPlan.billing, AppAssemblyPlan.updateCheck],
                      run: { env in
                          guard env.coordinator.billingMonitor != nil else {
                              throw AppAssemblyError.missingService(stage: AppAssemblyPlan.settings,
                                                                    detail: "额度状态管理器未装配")
                          }
                          env.coordinator.settingsWindowFactory = { [weak coordinator = env.coordinator] in
                              guard let coordinator, let billingMonitor = coordinator.billingMonitor else {
                                  return nil
                              }
                              return coordinator.makeSettingsWindow(billingMonitor: billingMonitor)
                          }
                      })
    }
}
