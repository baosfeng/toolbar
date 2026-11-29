import Foundation
import NetworkMonitorCore

// MARK: - 环境信息展示口径（屏幕 / VPN / 开机时长 / 磁盘静态健康）
//
// 这批指标都是「静态或低频环境信息」，不参与曲线，只在状态带、链路条与详情页脚注出现。
// 守两条纪律：
// 1. **不可得必须是 nil / 「—」，不是 0**：屏幕三态读不到、VPN 扫描失败、SMART 缺失都走这条；
// 2. **本机实测形态要能被判成「未连接」**：系统常驻 utun0…3 只有 link-local 地址，
//    若按接口存在判定，VPN 会永久显示已连接（见第二批指标调研的 utun 结论）。

func runSystemEnvironmentFormattingTests() {
    testVPNDetection()
    testVPNStateText()
    testDisplayState()
    testDisplayDetail()
    testUptimeText()
    testDiskHealthText()
}

// MARK: - VPN 判定

private func testVPNDetection() {
    // 本机实测形态：常驻 utun0…3 只有 link-local；en0 可路由但不是 VPN 载体
    let idle = [
        VPNInterfaceFacts(name: "utun0", isRunning: true, hasRoutableAddress: false),
        VPNInterfaceFacts(name: "utun1", isRunning: true, hasRoutableAddress: false),
        VPNInterfaceFacts(name: "utun2", isRunning: true, hasRoutableAddress: false),
        VPNInterfaceFacts(name: "utun3", isRunning: true, hasRoutableAddress: false),
        VPNInterfaceFacts(name: "en0", isRunning: true, hasRoutableAddress: true),
    ]
    assertEqual(VPNLinkSnapshot.detect(idle).isConnected, false,
                "常驻 utun 只有 link-local + 物理网卡可路由 → 未连接")
    assertEqual(VPNLinkSnapshot.detect([]).isConnected, false, "没有任何 utun → 未连接")

    let connected = idle + [VPNInterfaceFacts(name: "utun5", isRunning: true,
                                              hasRoutableAddress: true)]
    let snapshot = VPNLinkSnapshot.detect(connected)
    assertEqual(snapshot.isConnected, true, "utun 带可路由地址 → 已连接")
    assertEqual(snapshot.activeInterfaces, ["utun5"], "只命中承载流量的接口")
    assertEqual(snapshot.interfaceCount, 1, "命中数量")

    // 有地址但接口没起来（残留配置）不算连接
    let down = [VPNInterfaceFacts(name: "utun8", isRunning: false, hasRoutableAddress: true)]
    assertEqual(VPNLinkSnapshot.detect(down).isConnected, false, "未 RUNNING 的 utun 不算连接")

    // 排序稳定：输入顺序不同，快照必须一致（否则每帧都触发重绘）
    let reversed = [VPNInterfaceFacts(name: "utun9", isRunning: true, hasRoutableAddress: true),
                    VPNInterfaceFacts(name: "utun5", isRunning: true, hasRoutableAddress: true)]
    assertEqual(VPNLinkSnapshot.detect(reversed).activeInterfaces, ["utun5", "utun9"],
                "多接口按名排序，与输入顺序无关")
}

private func testVPNStateText() {
    assertEqual(SystemEnvironmentFormatting.vpnStateText(nil), "—",
                "扫描失败 → 占位，不能显示成「未连接」")
    assertEqual(SystemEnvironmentFormatting.vpnStateText(VPNLinkSnapshot(activeInterfaces: [])),
                "未连接")
    assertEqual(SystemEnvironmentFormatting.vpnStateText(
        VPNLinkSnapshot(activeInterfaces: ["utun5"])), "已连接")
}

// MARK: - 屏幕状态

private func testDisplayState() {
    let lit = SystemDisplaySnapshot(isActive: true, isAsleep: false, isOnline: true)
    assertEqual(lit.isLit, true, "三态同时成立才算亮")
    assertEqual(SystemEnvironmentFormatting.displayStateText(lit), "亮")

    assertEqual(SystemDisplaySnapshot(isActive: false, isAsleep: false, isOnline: true).isLit,
                false, "在线但未激活不算亮")
    assertEqual(SystemDisplaySnapshot(isActive: true, isAsleep: true, isOnline: true).isLit,
                false, "休眠不算亮")
    assertEqual(SystemDisplaySnapshot(isActive: true, isAsleep: false, isOnline: false).isLit,
                false, "离线不算亮")

    assertEqual(SystemEnvironmentFormatting.displayStateText(
        SystemDisplaySnapshot(isActive: true, isAsleep: true, isOnline: true)), "休眠")
    assertEqual(SystemEnvironmentFormatting.displayStateText(
        SystemDisplaySnapshot(isActive: true, isAsleep: true, isOnline: false)), "离线",
        "离线优先于休眠：外接屏拔掉不能说成休眠")
    assertEqual(SystemEnvironmentFormatting.displayStateText(
        SystemDisplaySnapshot(isActive: false, isAsleep: false, isOnline: true)), "灭")
    assertEqual(SystemEnvironmentFormatting.displayStateText(nil), "—")
}

private func testDisplayDetail() {
    let full = SystemDisplaySnapshot(isActive: true, isAsleep: false, isOnline: true,
                                     pixelWidth: 3024, pixelHeight: 1964,
                                     pointWidth: 1512, pointHeight: 982,
                                     refreshRateHz: 120)
    assertEqual(SystemEnvironmentFormatting.displayDetailText(full), "3024×1964 · 120Hz")

    let fractional = SystemDisplaySnapshot(isActive: true, isAsleep: false, isOnline: true,
                                           pixelWidth: 1920, pixelHeight: 1080,
                                           refreshRateHz: 59.94)
    assertEqual(SystemEnvironmentFormatting.displayDetailText(fractional), "1920×1080 · 59.94Hz",
                "非整数刷新率保留两位")

    let noMode = SystemDisplaySnapshot(isActive: true, isAsleep: false, isOnline: true)
    assertEqual(SystemEnvironmentFormatting.displayDetailText(noMode), nil as String?,
                "显示模式不可得 → nil（调用方不拼这段，不写「—」）")
    assertEqual(SystemEnvironmentFormatting.displayDetailText(nil), nil as String?)
}

// MARK: - 开机时长

private func testUptimeText() {
    assertEqual(SystemEnvironmentFormatting.uptimeText(nil), "—")
    assertEqual(SystemEnvironmentFormatting.uptimeText(0), "0秒")
    assertEqual(SystemEnvironmentFormatting.uptimeText(45), "45秒")
    assertEqual(SystemEnvironmentFormatting.uptimeText(90), "1分", "分钟级向下取整")
    assertEqual(SystemEnvironmentFormatting.uptimeText(3661), "1小时1分")
    assertEqual(SystemEnvironmentFormatting.uptimeText(Double(3 * 86400 + 4 * 3600 + 59)),
                "3天4小时", "只保留两级单位")
    assertEqual(SystemEnvironmentFormatting.uptimeText(-1), "—", "负值按不可得")
    assertEqual(SystemEnvironmentFormatting.uptimeText(.nan), "—", "NaN 按不可得")
}

// MARK: - 磁盘静态健康

private func testDiskHealthText() {
    assertEqual(SystemEnvironmentFormatting.diskHealthText(model: nil, smartCapable: nil,
                                                           nandStatus: nil), nil as String?,
                "三项全空 → nil（不留空占位行）")
    assertEqual(SystemEnvironmentFormatting.diskHealthText(model: "APPLE SSD AP1024R",
                                                           smartCapable: true,
                                                           nandStatus: "Ready"),
                "APPLE SSD AP1024R · SMART 就绪 · NAND Ready")
    assertEqual(SystemEnvironmentFormatting.diskHealthText(model: "", smartCapable: false,
                                                           nandStatus: nil),
                "SMART 不可用", "空型号不占位")
}
