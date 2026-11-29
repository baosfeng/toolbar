import Foundation

// MARK: - VPN / utun 链路快照

/// 一个 utun 接口的判定事实（采样器产出，纯函数消费）
///
/// 只带「判定需要的最小事实」：接口名、是否 UP+RUNNING、是否配了可路由地址。
/// 不把 sockaddr 之类的系统结构带进 Core，判定逻辑才能被 TestRunner 直接断言。
public struct VPNInterfaceFacts: Sendable, Equatable {
    /// 接口名（如 utun3）
    public let name: String
    /// 是否 UP 且 RUNNING
    public let isRunning: Bool
    /// 是否拥有可路由地址（非 link-local IPv4 / IPv6）
    public let hasRoutableAddress: Bool

    public init(name: String, isRunning: Bool, hasRoutableAddress: Bool) {
        self.name = name
        self.isRunning = isRunning
        self.hasRoutableAddress = hasRoutableAddress
    }
}

/// VPN 链路快照 —— 哪些 utun 接口真正承载了 VPN 流量
///
/// **必须带可路由地址才算连上**：本机实测常驻 utun0…3 全是系统服务
/// （iCloud Private Relay / 系统代理），只有 fe80:: link-local 地址，
/// 把它们算成「VPN 已连接」会让状态永久显示已连接。TUN 模式的代理
/// （Clash / Surge）与 WireGuard 都会下发 198.18 / 10.x / fd00 之类的地址，
/// 因此「UP + 可路由地址」是能区分两者的最小判据。
public struct VPNLinkSnapshot: Sendable, Equatable {

    /// 命中的接口名（已排序，便于稳定比较与展示）
    public let activeInterfaces: [String]

    public init(activeInterfaces: [String]) {
        self.activeInterfaces = activeInterfaces
    }

    /// 是否至少有一个接口在承载 VPN 流量
    public var isConnected: Bool { !activeInterfaces.isEmpty }

    /// 命中接口数量
    public var interfaceCount: Int { activeInterfaces.count }

    /// 由接口事实判定快照（纯函数）
    ///
    /// - 只认 utun* 前缀：其余 ppp / ipsec 接口在 macOS 上不是 VPN 的常规载体；
    /// - 必须同时 isRunning 与 hasRoutableAddress，缺一不算；
    /// - 结果排序，保证同一网络状态下快照可比较（避免每帧都触发重绘）。
    public static func detect(_ facts: [VPNInterfaceFacts]) -> VPNLinkSnapshot {
        let active = facts
            .filter { $0.name.hasPrefix("utun") && $0.isRunning && $0.hasRoutableAddress }
            .map(\.name)
            .sorted()
        return VPNLinkSnapshot(activeInterfaces: active)
    }
}
