import Foundation

// MARK: - 控件 target 持有守卫

/// 一次「临时 target」命中：文件 + 行号 + 被临时化的类型
struct WeakTargetHit: Equatable {
    let path: String
    let line: Int
    let createdType: String

    var readable: String { "\(path):\(line)  \(createdType) 只赋给局部变量，未交给任何人持有" }
}

/// 控件 target 持有守卫：拦住「卡片只在工厂方法里存成局部变量」这类静默失效
///
/// 为什么值得一条源码守卫：`NSButton.target` 是**弱引用**。卡片对象一旦随方法返回释放，
/// 按钮的 action 名还在、界面无异常、也**没有任何日志**，点下去就是毫无反应。
///
/// 实测复现（改造前）：设置页「系统权限」页把五行权限卡写成 `buildContent` 里的局部变量，
/// 卡片在方法返回时释放 → 五行的「授权 / 打开系统设置 / 在 Finder 中显示」集体失效，
/// 而 action 名、按钮外观、界面文案全部正常 —— 用户口径「点权限不会自动跳转」正是它。
/// 隔离验证（同一台机器）：临时 target 的按钮 `target == nil`；把实例存成属性后
/// `target != nil` 且能收到事件。
///
/// 判据（刻意保守，宁漏不误）：
/// 1. 该类型是**普通类**（非 NSView / NSObject 等自带持有链的基类）；
/// 2. 该类型在自己的文件里用 `target: self` 给按钮接过线（说明它会被当作 target）；
/// 3. 某处 `let x = 该类型(...)` 之后，没有任何一行把 `x` 存进属性（`= x`），
///    也没有 `return x` 把它交给容器。
enum WeakTargetGuard {

    /// 自带持有链的基类 —— 这些子类由视图层级 / NSObject 运行时保活，不在守卫范围
    static let selfOwningBases = [
        "NSView", "NSObject", "NSPanel", "NSWindow", "NSStackView", "NSControl",
        "NSButton", "NSTextField", "NSImageView", "NSBox", "NSVisualEffectView",
        "NSScrollView", "NSTableCellView", "NSViewController",
    ]

    /// 一行声明 → (类名, 基类名或空)；不是类声明返回 nil
    static func classDeclaration(_ line: String) -> (name: String, base: String)? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        let body = trimmed.replacingOccurrences(of: "final ", with: "")
        guard let classRange = body.range(of: "class ") else { return nil }
        let rest = String(body[classRange.upperBound...])
        guard let brace = rest.firstIndex(of: "{") else { return nil }
        let head = String(rest[..<brace]).trimmingCharacters(in: .whitespaces)
        let parts = head.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        let name = parts[0].trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty,
              name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" })
        else { return nil }
        let base = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : ""
        return (name, base)
    }

    /// 需要被调用方持有的类型全集
    ///
    /// 跨文件统计：类型在自己文件里接线（`target: self`），用它的地方可能是另一个文件。
    static func typesNeedingRetention(sources: [String: String]) -> Set<String> {
        var result: Set<String> = []
        for (_, text) in sources {
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            guard lines.contains(where: { $0.contains("target: self") }) else { continue }
            for line in lines {
                guard let decl = classDeclaration(line) else { continue }
                guard !selfOwningBases.contains(decl.base) else { continue }
                result.insert(decl.name)
            }
        }
        return result
    }

    /// 判定一批源码里的「临时 target」（结果按文件 + 行号排序）
    static func hits(in sources: [String: String]) -> [WeakTargetHit] {
        let needsRetention = typesNeedingRetention(sources: sources)
        var result: [WeakTargetHit] = []
        for (path, text) in sources {
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            for (index, line) in lines.enumerated() {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard trimmed.hasPrefix("let "),
                      let eq = trimmed.range(of: " = ")
                else { continue }
                let name = String(trimmed[trimmed.index(trimmed.startIndex, offsetBy: 4)..<eq.lowerBound])
                    .trimmingCharacters(in: .whitespaces)
                let rhs = String(trimmed[eq.upperBound...])
                guard let paren = rhs.firstIndex(of: "(") else { continue }
                let type = String(rhs[..<paren]).trimmingCharacters(in: .whitespaces)
                guard needsRetention.contains(type) else { continue }
                // 持有判据：任意一行以「= 变量名」结尾（存进属性），或 return 该变量（交给容器）
                let retained = lines.contains { $0.trimmingCharacters(in: .whitespaces).hasSuffix("= \(name)") }
                let returned = lines.contains { line in
                    guard line.contains("return") else { return false }
                    return line.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "_" })
                        .contains(Substring(name))
                }
                guard !retained, !returned else { continue }
                result.append(WeakTargetHit(path: path, line: index + 1, createdType: type))
            }
        }
        return result.sorted { ($0.path, $0.line) < ($1.path, $1.line) }
    }

    /// 真实源码树扫描（排除 TestRunner：它的字符串夹具会骗过扫描器）
    static func scanProductSources() -> [WeakTargetHit]? {
        guard let root = PermissionSourceGuard.sourceRoot() else { return nil }
        let sources = PermissionSourceGuard.loadSources(root: root)
            .filter { !$0.key.hasPrefix("TestRunner/") }
        return WeakTargetGuard.hits(in: sources)
    }
}

/// 控件 target 持有守卫 —— 纯判定矩阵 + 真实源码树扫描
func runWeakTargetRetentionTests() {
    print("\n🧪 Testing 控件 target 持有守卫（卡片不能只存局部变量）...")

    // 用 target: self 接线的普通类：实例必须有人持有
    let ephemeralCard = [
        "final class SystemPermissionCard {",
        "    func attach() {",
        "        let card = SystemPermissionCard()",
        "        _ = NSButton(title: \"x\", target: self, action: nil)",
        "    }",
        "}",
    ].joined(separator: "\n")
    assertEqual(WeakTargetGuard.hits(in: ["A.swift": ephemeralCard]).count, 1,
                "局部变量卡片 → 判红")

    let retainedCard = [
        "final class SystemPermissionCard {",
        "    func attach() {",
        "        let card = SystemPermissionCard()",
        "        _ = NSButton(title: \"x\", target: self, action: nil)",
        "        permissionCard = card",
        "    }",
        "}",
    ].joined(separator: "\n")
    assertEqual(WeakTargetGuard.hits(in: ["B.swift": retainedCard]), [],
                "回存到属性 → 放行")

    let returnedPane = [
        "final class SomePane {",
        "    func build() {",
        "        let pane = SomePane()",
        "        _ = NSButton(title: \"x\", target: self, action: nil)",
        "        return pane",
        "    }",
        "}",
    ].joined(separator: "\n")
    assertEqual(WeakTargetGuard.hits(in: ["C.swift": returnedPane]), [],
                "return 交给容器 → 放行")

    let viewClass = [
        "final class SomeCard: NSView {",
        "    func attach() {",
        "        let card = SomeCard()",
        "        _ = NSButton(title: \"x\", target: self, action: nil)",
        "    }",
        "}",
    ].joined(separator: "\n")
    assertEqual(WeakTargetGuard.hits(in: ["D.swift": viewClass]), [],
                "NSView 子类由父视图持有，不在守卫范围")

    let noWiring = [
        "final class PlainBuilder {",
        "    func build() {",
        "        let helper = PlainBuilder()",
        "        _ = helper",
        "    }",
        "}",
    ].joined(separator: "\n")
    assertEqual(WeakTargetGuard.hits(in: ["E.swift": noWiring]), [],
                "不用 self 接 target 的类型不受约束")

    // 真实源码树
    guard let hits = WeakTargetGuard.scanProductSources() else {
        print("❌ 找不到源码根 Sources（#filePath 反推失败）")
        exit(1)
    }
    if hits.isEmpty {
        print("✅ 卡片实例都由页面持有（源码树扫描完毕）")
    } else {
        print("❌ 发现 \(hits.count) 处「只存局部变量却会被当作按钮 target」：")
        for hit in hits { print("   • \(hit.readable)") }
        print("   改法：存成页面属性（NSButton.target 是弱引用，局部变量随方法返回释放后按钮变哑）")
        exit(1)
    }
}
