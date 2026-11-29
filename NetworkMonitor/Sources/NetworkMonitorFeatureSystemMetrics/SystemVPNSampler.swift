import Darwin
import NetworkMonitorCore

// MARK: - VPN / utun 采样

/// utun 接口扫描 —— 把 getifaddrs 的原始事实收敛成 Core 可判定的最小集合
///
/// 坑位（本机实测）：系统常驻 utun0…3（iCloud Private Relay / 系统代理）**全部存在**，
/// 只有 fe80:: link-local 地址。若按「存在 utun 就算 VPN 已连接」，状态会永久显示已连接。
/// 因此判定必须要求可路由地址（纯判据在 Core 的 VPNLinkSnapshot.detect）。
///
/// 成本 <0.01 ms，随 5 秒慢节拍采集；不做 DNS / 路由表读取，避免引入额外权限与延迟。
enum SystemVPNSampler {

    /// 采样一次 VPN 链路状态
    ///
    /// getifaddrs 失败时返回 nil（采样失败，面板显示「—」）；
    /// 成功但没有命中接口时返回空快照（确实未连接，面板显示「未连接」）。
    static func snapshot() -> VPNLinkSnapshot? {
        guard let facts = interfaceFacts() else { return nil }
        return VPNLinkSnapshot.detect(facts)
    }

    // MARK: 接口遍历

    /// 收集 utun* 接口的 UP/RUNNING 与可路由地址事实
    ///
    /// 同一接口会出现在多条 getifaddrs 记录里（AF_LINK + AF_INET + AF_INET6），
    /// 必须按接口名聚合：任一条带可路由地址即算有地址。
    private static func interfaceFacts() -> [VPNInterfaceFacts]? {
        var addressList: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&addressList) == 0 else { return nil }
        defer { freeifaddrs(addressList) }

        var aggregated: [String: (running: Bool, routable: Bool)] = [:]
        var pointer = addressList
        while let current = pointer {
            let name = String(cString: current.pointee.ifa_name)
            if name.hasPrefix("utun") {
                let flags = Int32(current.pointee.ifa_flags)
                let isUp = (flags & IFF_UP) != 0 && (flags & IFF_RUNNING) != 0
                var entry = aggregated[name] ?? (running: false, routable: false)
                entry.running = entry.running || isUp
                if let address = current.pointee.ifa_addr {
                    entry.routable = entry.routable || hasRoutableAddress(address)
                }
                aggregated[name] = entry
            }
            pointer = current.pointee.ifa_next
        }

        return aggregated.map { name, entry in
            VPNInterfaceFacts(name: name,
                              isRunning: entry.running,
                              hasRoutableAddress: entry.routable)
        }
    }

    /// 该地址是否可路由（排除 link-local）
    ///
    /// - IPv4：排除 169.254.0.0/16（link-local），其余（含 198.18 / 10.x 的 TUN 地址）算可路由；
    /// - IPv6：排除 fe80::/10（link-local），ULA fd00::/8 与全局地址算可路由；
    /// - 其余地址族（AF_LINK 等）不参与判定。
    private static func hasRoutableAddress(_ address: UnsafeMutablePointer<sockaddr>) -> Bool {
        switch Int32(address.pointee.sa_family) {
        case AF_INET:
            let bytes = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                withUnsafeBytes(of: $0.pointee.sin_addr) { Array($0) }
            }
            guard bytes.count >= 2 else { return false }
            return !(bytes[0] == 169 && bytes[1] == 254)
        case AF_INET6:
            let bytes = address.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) {
                withUnsafeBytes(of: $0.pointee.sin6_addr) { Array($0) }
            }
            guard bytes.count >= 2 else { return false }
            // fe80::/10：首字节 0xFE，次字节高两位为 10
            return !(bytes[0] == 0xFE && (bytes[1] & 0xC0) == 0x80)
        default:
            return false
        }
    }
}
