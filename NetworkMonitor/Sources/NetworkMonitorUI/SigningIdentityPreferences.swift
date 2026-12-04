import Foundation
import NetworkMonitorCore

// MARK: - 签名身份的历史记录

/// 上次启动的签名身份 —— 存在偏好里，下一次启动才有「上一次是什么」可比
///
/// 为什么落在 UI 层：判据（`SigningIdentityChange.detect`）与口径（`SigningIdentityNotice`）
/// 都在这里，持久化跟着它们走，App 层只注入 `KeyValueStorage` 并负责读系统 API。
/// 键名一口价写死在 `Key` 里，缺键 = 首启动 = 不提示（老用户外观零变化）。
public final class SigningIdentityPreferences: @unchecked Sendable {

    private enum Key {
        /// 上次记录的签名身份（`certificate:<hex>` / `adhoc:<hex>`）
        static let lastFingerprint = "permissions.lastSigningFingerprint"
        /// 写那条记录时的判据版本（缺键 = 旧版写的，口径可能有缺陷）
        static let judgeVersion = "permissions.signingJudgeVersion"
    }

    /// 判据版本：读取口径变化时递增，旧记录一律当「没有历史」
    ///
    /// 为什么要有它：修复前的 SigningIdentityReader 用 flags: [] 读签名信息，
    /// 而 kSecCodeInfoCertificates 只随 kSecCSSigningInformation 出现 ——
    /// 于是**每一个证书签名的包都被记成 adhoc**（本机实测：存储里是
    /// adhoc:cea5ebf2…，而 codesign -dv 显示 Authority=NetworkMonitor Local Signing）。
    ///
    /// 修复后第一次启动会读到 certificate，与那条错记录一比就是「两种形态互换」，
    /// 又是一条「签名已变化，请重新确认」的假警报 —— 正好砸在同一批用户头上。
    /// 版本号让那段错历史直接作废：只记录、不比较。
    ///
    /// 为什么不用「按形态组合特判」（比如「旧 adhoc + 新证书就吞掉」）：
    /// 真实地从 ad-hoc 换成证书签名时**也应该提示**，那种特判会把真警报一起吞掉。
    private static let judgeVersion = "2"

    private let storage: any KeyValueStorage

    /// 历史记录是用哪一版判据口径写的（nil = 旧版 / 没写过）
    private var storedJudgeVersion: String? {
        storage.string(forKey: Key.judgeVersion)
    }

    public init(storage: any KeyValueStorage) {
        self.storage = storage
    }

    /// 上次记录的签名身份（缺键 / 脏数据都返回 nil = 按首启动处理）
    public var lastIdentity: SigningIdentity? {
        guard let raw = storage.string(forKey: Key.lastFingerprint), !raw.isEmpty else { return nil }
        return SigningIdentity(fingerprint: raw)
    }

    /// 记下本次启动的签名身份
    ///
    /// 只在「读完系统 API 拿到真值」之后调用：拿不到真值就不该覆盖历史，
    /// 否则一次读失败会把历史抹成 nil，下次启动变成「首启动」，真变化被吞掉。
    public func record(_ identity: SigningIdentity) {
        storage.set(identity.fingerprint, forKey: Key.lastFingerprint)
        // 版本号与指纹同一次写入：分开写的话中途失败会留下「新指纹 + 旧版本」，
        // 下一次启动又拿它当真历史比一遍
        storage.set(Self.judgeVersion, forKey: Key.judgeVersion)
    }

    /// 读出历史 → 与当前比对 → 落盘当前值，返回提示带口径（nil = 不提示）
    ///
    /// 顺序不可换：必须先读历史再覆盖，否则永远比的是「自己」。
    /// 首启动（无历史）只记录不提示 —— 老用户刚装上这一版时权限是好的，
    /// 不该被一条「签名变了」的提示带吓到。
    @discardableResult
    public func reconcile(current: SigningIdentity) -> SigningIdentityNotice? {
        // **先读后写**：record() 会顺手写版本号，写在前面再读就永远读到自己刚写的那一版，
        // 「旧记录作废」判据恒为真、一次都拦不住（本条由回归测试抓出）。
        let previous = lastIdentity
        let previousVersion = storedJudgeVersion
        record(current)
        // 旧口径写下的记录不参与比较（版本号缺省 = 旧版写的）
        let trustedPrevious = previousVersion == Self.judgeVersion ? previous : nil
        let change = SigningIdentityChange.detect(previous: trustedPrevious, current: current)
        guard let change else { return nil }
        return SigningIdentityNotice(identity: current, change: change)
    }

    /// 清掉历史（仅测试与「重置偏好」类入口使用）
    public func reset() {
        storage.removeObject(forKey: Key.lastFingerprint)
        // 版本号一起清：留着它而指纹没了会变成「有版本的首次启动」，
        // 语义上没错但会让「重置」看起来没清干净
        storage.removeObject(forKey: Key.judgeVersion)
    }
}
