import AppKit
import ApplicationServices
import NetworkMonitorCore
import NetworkMonitorUI

// MARK: - 权限中心的请求与深链

/// 五类权限的「请求」与「跳系统设置」—— 从 `SystemPermissionCenter` 按职责拆出
///
/// 拆出来的理由只有一条：主文件同时装着读取、签名比对、快照发布与请求/深链，
/// 加上「先请求后跳转」那段必须写清楚的因果注释后撞了单文件字节门禁。
/// 这里放的是**带副作用的那一半**（调系统 API、开 URL），读取与判据仍在主文件。
///
/// 放宽为 extension 而不是搬走属性：这些方法要读 `snapshot` / `logger` /
/// `captureService` / `notifications`，它们都是主文件里的私有成员。
extension SystemPermissionCenter {

    // MARK: 请求（只在用户显式点击时调用）

    /// 请求某一类权限：**先让系统登记本应用（并处理它自己的提示框），再跳转系统设置**
    ///
    /// 这条顺序是「授权后提示框还挂着」的正面修法，也是「应用默认不在清单里」的解法。
    /// 两条因果都写在方法体的注释里，核心是：首次 request 会**同步**弹一次系统框
    /// 并把应用以「关」的状态写进清单，之后再调就是静默 no-op —— 所以框必须与用户的
    /// 这次点击同步发生，不能延后到用户已经在面板里之后（那样它就会悬留在屏幕上，
    /// 而应用侧没有句柄能把它关掉）。
    func request(_ kind: SystemPermissionKind) {
        // 顺序：**先请求（同步），再跳转** —— 不能反过来，也不能异步化
        //
        // 官方头文件（CGWindow.h）对 CGRequestScreenCaptureAccess 的原话：
        //   "prompting the user for permission if it has not yet been determined.
        //    A previously denied process is not re-prompted."
        // 即：首次调用 → tccd 立刻把本应用以「关」的状态写进清单并弹一次系统框；
        // 之后再调 → 静默 no-op，不弹框。
        //
        // 所以「应用不在清单里」与「默认不选、只要拨开关」这两个诉求本来就该由
        // 「第一次点授权时调一次 request」满足 —— **应用保持关着正是 TCC 的默认值**
        // （实测本机清单里 com.Snipaste / com.tencent.xinWeChat 都是条目存在、auth_value=0）。
        //
        // 旧实现把它放进 DispatchQueue.main.async 且排在 openSettings 之后，于是：
        // 用户已经跳进系统设置、甚至已经勾完了，那个系统框才弹出来，然后**悬留在屏幕上**
        // （框是 tccd 的进程画的，应用侧拿不到句柄、也关不掉 —— 用户口径
        // 「我把权限设置了之后，之前的提示弹窗还在」）。
        // 改回同步：框先出现，用户对框做出选择（含「拒绝」，那正是我们要的「在列表里但关着」），
        // 框随这次交互消失，之后我们才把用户送进面板。
        let grantedBefore = snapshot.state(for: kind).isGranted
        performRequest(kind)
        openSettings(for: kind)
        logger.info("已请求权限：\(kind.title)（先发起系统请求，再跳转系统设置；请求前已授权=\(grantedBefore)）")
        refresh()
    }

    /// 真正调系统请求 API 的分支（顺序由 request 统一决定，这里只管「调什么」）
    private func performRequest(_ kind: SystemPermissionKind) {
        switch kind {
        case .accessibility:
            // prompt: true 弹一次系统提示，同时把本应用登记进该清单
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        case .screenCapture:
            // 首次调用让应用出现在「录屏与系统录音」清单（开关默认关），并弹一次系统框；
            // 之后静默 no-op。用户勾选后必须重启进程，TCC 才重新给屏幕内容
            _ = captureService.requestAuthorization()
        case .clipboard:
            // 剪贴板访问行为没有「请求」接口，只能让用户去系统设置改
            break
        case .notification:
            // requestAuthorization 是异步的，结果经 onAuthorizationChanged 回调回到中心
            notifications.requestAuthorization()
        case .loginItem:
            // 登录项不在「请求」语义里：注册失败要回滚偏好，见 setLoginItemEnabled
            setLoginItemEnabled(true)
        }
    }

    // MARK: 深链（唯一出口）

    /// 打开「系统设置」里对应的面板 —— 全仓唯一一处 `x-apple.systempreferences:` 字面量
    ///
    /// 三类隐私面板接在「隐私与安全性」之后（`?<锚点>`）；
    /// 通知与登录项是独立的设置扩展面板 id（实测 `/System/Library/ExtensionKit/Extensions/`
    /// 下的 LoginItems.appex / NotificationsSettings.appex，bundle id 与本表一致）。
    func openSettings(for kind: SystemPermissionKind) {
        let scheme = "x-apple.systempreferences:com.apple.preference.security"
        let urlString = kind.anchorsPrivacyPane
            ? "\(scheme)?\(kind.settingsAnchor)"
            : "x-apple.systempreferences:\(kind.settingsAnchor)"
        guard let url = URL(string: urlString) else {
            logger.warning("系统设置深链无法构造：\(kind.settingsAnchor)")
            return
        }
        // 返回值必须检查：`open` 返回 false 表示 LaunchServices 拒收这条 URL。
        // 旧实现把它 @discardableResult 扔掉，于是「点了没反应」在日志里一片空白，
        // 排查只能靠猜 —— 这是「无法自动跳转」长期定位不到的直接原因。
        guard NSWorkspace.shared.open(url) else {
            logger.error("系统设置跳转被拒（\(kind.settingsAnchor)）："
                         + "本应用可能未在 LaunchServices 登记，或系统设置被策略禁用")
            return
        }
        // 注意：这里**不能**调 NSApp.activate。实测（macOS 27）深链本身就会把系统设置
        // 带到前台，紧接着激活本应用反而会把前台抢回来 —— 观感就是「跳了一下又弹回自己」，
        // 与「点授权没跳转」是同一个用户结论。跳转成功时前台该归系统设置。
        logger.info("已打开系统设置：\(kind.title) → \(kind.settingsAnchor)")
    }
}
