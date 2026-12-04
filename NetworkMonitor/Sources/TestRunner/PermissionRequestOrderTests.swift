import Foundation

// MARK: - 授权顺序守卫

/// 授权流程的**顺序**守卫：先同步请求、再跳转系统设置
///
/// 为什么值得一条源码守卫：这个顺序错了**编译通过、功能测试也发现不了**，
/// 只有真机上「用户已经进了系统设置、系统框才弹出来并悬留」才看得见。
/// 本仓上一轮就是把 request 写进 `DispatchQueue.main.async` 且排在 `openSettings` 之后，
/// 用户口径「我把权限设置了之后，之前的提示弹窗还在」正是它。
///
/// 判据只查两件最容易写反的事：
/// 1. `request(_:)` 的方法体里，`performRequest` 必须出现在 `openSettings` 之前；
/// 2. 方法体里不许出现 `async`（把请求延后一拍就等于排到用户操作之后）。
enum PermissionRequestOrderGuard {

    /// 从整段源码里截出 `func request(` 的方法体（按大括号配平）
    ///
    /// - Returns: nil = 找不到该函数（改名或搬走时由调用方判失败）
    static func requestBody(in text: String) -> String? {
        guard let start = text.range(of: "func request(_ kind: SystemPermissionKind)") else { return nil }
        var depth = 0
        var started = false
        var body = ""
        for ch in text[start.lowerBound...] {
            if ch == "{" {
                depth += 1
                started = true
                if depth == 1 { continue }
            } else if ch == "}" {
                depth -= 1
                if started && depth == 0 { return body }
            }
            if started { body.append(ch) }
        }
        return nil
    }

    /// 判定方法体是否符合「先请求后跳转」
    ///
    /// - Returns: nil = 合规；否则返回失败原因
    static func violation(inRequestBody body: String) -> String? {
        // 注释里的词不算：按行砍掉 `//` 之后的内容再判（与 PermissionSourceGuard 同一口径）
        let code = body
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> String in
                guard let slash = line.range(of: "//") else { return String(line) }
                return String(line[line.startIndex..<slash.lowerBound])
            }
            .joined(separator: "\n")
        guard let requestAt = code.range(of: "performRequest(")?.lowerBound else {
            return "request(_:) 里没有调用 performRequest —— 请求根本没发出去"
        }
        guard let openAt = code.range(of: "openSettings(for:")?.lowerBound else {
            return nil
        }
        guard requestAt < openAt else {
            return "openSettings 出现在 performRequest 之前 —— 用户先看到面板，系统框随后才弹并悬留在屏幕上"
        }
        if code.contains("async") {
            return "request(_:) 里用了 async —— 请求被延后一拍，等于排到用户操作之后"
        }
        return nil
    }
}


// MARK: - 授权顺序守卫用例

/// 顺序守卫的三条用例：真实源码树 + 两种典型写错
func runPermissionRequestOrderTests() {
    print("\n🧪 Testing 授权顺序（先请求后跳转）...")

    // 1. 真实源码：当前实现必须合规
    guard let root = PermissionSourceGuard.sourceRoot() else {
        print("❌ 找不到源码树，无法校验授权顺序")
        exit(1)
    }
    let sources = PermissionSourceGuard.loadSources(root: root)
    let candidates = ["NetworkMonitor/Permissions/SystemPermissionCenter+Request.swift",
                      "NetworkMonitor/Permissions/SystemPermissionCenter.swift"]
    guard let path = candidates.first(where: { sources[$0] != nil }) else {
        print("❌ 找不到 request(_:) 所在的文件（它被改名或搬走了？）")
        exit(1)
    }
    guard let body = PermissionRequestOrderGuard.requestBody(in: sources[path]!) else {
        print("❌ \(path) 里找不到 func request(_ kind: SystemPermissionKind)")
        exit(1)
    }
    if let problem = PermissionRequestOrderGuard.violation(inRequestBody: body) {
        print("❌ 授权顺序不合规（\(path)）：\(problem)")
        exit(1)
    }

    // 2. 反例：先跳转后请求（上一轮的真实现）
    let wrongOrder = """
    func request(_ kind: SystemPermissionKind) {
        openSettings(for: kind)
        DispatchQueue.main.async { self.performRequest(kind) }
    }
    """
    assertEqual(PermissionRequestOrderGuard.violation(inRequestBody: wrongOrder) != nil, true,
                "先跳转后请求必须判失败")

    // 3. 反例：顺序对了但异步化（框会在用户离开之后才弹）
    let asyncOrder = """
    func request(_ kind: SystemPermissionKind) {
        DispatchQueue.main.async { self.performRequest(kind) }
        openSettings(for: kind)
    }
    """
    assertEqual(PermissionRequestOrderGuard.violation(inRequestBody: asyncOrder) != nil, true,
                "request 被 async 延后必须判失败")

    // 4. 正例：先同步请求、再跳转
    let goodOrder = """
    func request(_ kind: SystemPermissionKind) {
        performRequest(kind)
        openSettings(for: kind)
    }
    """
    assertEqual(PermissionRequestOrderGuard.violation(inRequestBody: goodOrder), nil, "正确顺序通过")

    print("✅ 授权顺序（先请求后跳转）works")
}

