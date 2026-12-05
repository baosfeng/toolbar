---
name: toolbar-coding-standards
description: 本项目（toolbar / 一览）专属编码规范：架构原则、文件组织、测试与提交纪律，写代码前必加载
---

# 项目编码规范（一览 / NetworkMonitor）

本项目（仓库根目录）专属编码规范 playbook。**在编写或修改本项目任何 Swift 代码之前，必须先加载本 skill 并遵循全部原则。** 本规范由架构审查（2026-08）固化，违反任一强制原则的代码应被拒绝。

## 项目速览

- Swift 6.3（swiftLanguageModes: [.v6]），SwiftPM **十三**目标：
  - `NetworkMonitorCore`（库，**禁止 import AppKit**）— 领域协议、数据库、统计、模型、事件分发、格式化
  - `NetworkMonitorUI`（库，不 import AppKit；链接 Carbon 只取键码常量）— 只放展示纯逻辑（Hero 派生、单位排版、键位解析、组合键展示 `HotKeyCombo`），让 TestRunner 能直接断言 UI 口径而不必 import 可执行 target
  - `NetworkMonitorDesign`（库，允许 AppKit）— 设计系统：卡片令牌 / 页头页脚骨架 / 主题转译 / 动效令牌 / 自绘组件库。**访问级一律用 `package`（同包内可见），不用 `public`**——它是包内共享库、没有外部消费者；`package` 让「谁能看见」由编译器表达，将来真拆包时改回 `public` 是一次显式操作
  - `NetworkMonitorFeatureBilling`（库，**禁止 import AppKit**）— 额度服务层：provider 实现 / 状态管理器 / 快照 / 提醒；让 TestRunner 能直接断言额度业务逻辑
  - `NetworkMonitorFeatureFeedback`（库，**允许 AppKit**：NSSound / NSHapticFeedbackManager）— 操作反馈层：音效端口 / 触觉映射 / 成对出口 `ClipboardFeedback`；只依赖 Core，让 TestRunner 直接断言 cue 转发与档位映射
  - `NetworkMonitorFeatureDiagnostics`（库，**允许 AppKit**：NSEvent 本地监听）— 诊断层：主线程看门狗 + 心跳现场 `MainThreadHeartbeat`；只依赖 Core（复用 `MainThreadWatchdogPolicy`），停顿判定可被 TestRunner 直接断言
  - `NetworkMonitorFeatureSystemMetrics`（库，**禁止 import AppKit**，链接 IOKit / CoreWLAN）— 系统监控服务层：CPU / GPU / 内存 / 磁盘 / 温度 / 电池 / 进程 / Wi-Fi 链路采样器 + `SystemMonitor` 调度与 5 秒慢节拍；只依赖 Core（logger 由调用方注入、不设默认值），差分口径可被 TestRunner 直接断言
  - `NetworkMonitorFeatureClipboard`（库，**允许 AppKit**：NSPasteboard / NSRunningApplication，按需链接 ApplicationServices）— 剪贴板服务层：采集 / 粘贴（含合成 ⌘V）/ 粘贴栈 / 图片落盘与回收 / 缩略图解码 / OCR 调度；只依赖 Core（logger 与偏好、缩略图缓存都走端口注入），采集准入与粘贴栈状态机可被 TestRunner 直接断言
  - `NetworkMonitorFeatureSnip`（库，**允许 AppKit / CoreGraphics / Vision / ScreenCaptureKit**）— 截图服务层：抓屏三档降级 / 写盘 / 写剪贴板（1MB 预算选档）/ OCR / 多命令热键注册表 / 截图热键偏好 / 偏好键；依赖 Core + UI（体积预算与键位口径在 UI），logger 与 storage 由调用方注入。**覆盖层 / 工具条 / 贴图窗 UI 与 NSApp 前台协调仍留在 App**
  - `NetworkMonitorFeatureSmoothScroll`（库，**允许 AppKit / CoreGraphics**）— 可选模块「鼠标滚轮平滑」：`.cgSessionEventTap` 接管 + 帧驱动，`fail-open` 四道闸；只依赖 Core（曲线与拆分口径在 Core）
  - `NetworkMonitor`（可执行）— UI、事件分发、监控实现（AppKit 仅限允许名单：本目标 + Design / Feedback / Diagnostics / Clipboard / Snip）
  - `TestRunner`（可执行）— 手写断言测试（本机无 Xcode SDK，不用 XCTest）
  - `nmcli`（可执行）— UI 自动化 CLI：给菜单栏 app 做程序化验收，用法见 `docs/开发指南/UI-自动化-CLI.md`
- 构建：`cd NetworkMonitor && swift build --disable-sandbox --build-system native`（本机只有 Command Line Tools，默认后端初始化即失败，统一追加该参数）
- 测试：`cd NetworkMonitor && swift run --disable-sandbox --build-system native TestRunner`（须显示「🎉 所有测试通过！」）
- 打包：`cd NetworkMonitor && ./Scripts/build-app.sh`（部署到 /Applications 并自动启动）；
  发版预览用 `UNIVERSAL=1 MAKE_DMG=1 ./Scripts/build-app.sh release`（universal 包 + `dist/Yilan-<版本>.dmg`；
  单机预览只出这一个包，正式发版由 CI 再补两个单架构 dmg）

## 必读文档（操作前）

- 改代码 → 本 skill（规范权威来源）+ `docs/开发指南/构建与测试.md`
- 改文档 → `docs/开发指南/文档规范.md`
- 提交 → `docs/开发指南/提交规范.md`
- 查代码 → 必须用 codebase-memory MCP 知识图谱，禁止直接 grep/glob/lsp
- **加一类新东西（分页 / 设置页 / provider / 通知事件 / 菜单栏指标 / 探针）→ `docs/开发指南/扩展点清单.md`**：逐项列出必改的 file:line、必补测试、必更新文档
- 规范更新 → 一律写入本 skill，**禁止另建独立规范文档**

## 架构分层与依赖方向

```
main.swift → AppDelegate → AppCoordinator（组合根，唯一允许 new 具体类的地方）
  → 启动装配：AppComposition + AssembleStage（声明式 18 个 stage，按 requires 拓扑排序；见下）
  → MenuBarManager（UI，构造器注入协议）
  → 数据层：DatabaseService + 剪贴板仓储（ClipboardRepository / ClipboardOCRRepository / ClipboardBoardRepository）组合为 AppDatabase；Token 索引走独立的 HarnessTokenRepository
     写路径唯一出口 DatabaseTransaction；建表 / 迁移登记在 MigrationRegistry
  → 变化广播：AppEvents（写偏好 / 落库后发，UI 订阅即刷新）
  → 通知出口：NotificationServicing（App 层封装 UNUserNotificationCenter，Core 不依赖 UserNotifications）
  → HTTP 出口：NetworkMonitorCore/Infrastructure/HTTP/（Endpoint + HTTPTransport，App 层不再自带 HTTP 封装）
```

**启动装配是声明式的，不是手写顺序**：`AppCoordinator.start()` 只建 `AppComposition`，阶段在
`AppAssemblyStages.swift` / `AppAssemblyStages+Features.swift` 里逐条声明
（`AssembleStage(name:requires:run:teardown:)`，现 18 个），执行顺序由 `AssembleTopology` 拓扑排序给出，
重名 / 缺依赖 / 成环 = 启动即失败并 log.error；停止按启动顺序逆序调 teardown。
加一个子系统 = 新增一条 stage 声明 + 在自己的 requires 里写清依赖，不改既有阶段。

依赖方向：`NetworkMonitor → NetworkMonitorCore`，Core 绝不反向依赖。协议全部定义在 `Sources/NetworkMonitorCore/Domain/Protocols/`。

功能层同理：额度服务层 `NetworkMonitorFeatureBilling → NetworkMonitorCore`、系统监控服务层
`NetworkMonitorFeatureSystemMetrics → NetworkMonitorCore`、剪贴板服务层
`NetworkMonitorFeatureClipboard → NetworkMonitorCore`（都不反向依赖 App），
需要 App 侧能力时立协议端口、由 App 适配（如兜底提示音 `BillingAlertSoundPlaying` → `NotificationSoundPlayer`）；
反过来，日志这类基础能力一律由调用方显式注入（`logger: any LoggingService` 不设默认值，
功能层里不出现 `AppContext.shared`）。
拆出功能 target 的判据：这段逻辑要能被 TestRunner 直接断言，而不只是 App 自己编译得过。

## 强制原则（Code Review 硬门槛）

### 1. 依赖倒置（DIP）
- 调用方只依赖协议：`any DatabaseService`、`any AppDatabase`，禁止依赖 `DatabaseManager` 等具体类
- `AppCoordinator` 是唯一组合根；组件一律构造器注入，禁止内部 `DatabaseManager()` / `UserDefaults.standard` 等自行获取

### 2. 接口隔离（ISP）
- 一个协议一个领域；新领域新建协议文件，禁止往 `DatabaseService` 等现有协议塞方法
- 数据库协议：`DatabaseService`（连接/query/close）+ 剪贴板仓储 `ClipboardRepository` / `ClipboardOCRRepository` / `ClipboardBoardRepository`，组合别名 `AppDatabase`；Token 索引走独立 `HarnessTokenRepository`，不进 `AppDatabase`

### 3. 单一职责（SRP）
- 单文件 >500 行 / 15 KiB（15360 字节）必须拆分；存量超标文件不追溯整改，仅在改动该文件时顺带治理
- 拆分范式：主类文件（连接/迁移/建表）+ `类名+协议名.swift` 扩展文件（`extension DatabaseManager: HookEventRepository`）
  - 门禁：`bash NetworkMonitor/Scripts/check-file-size.sh`
  - 同族合计门禁：`bash NetworkMonitor/Scripts/check-file-families.sh`（按类名前缀聚合行数，只允许变小）
    ——单文件门禁能被「拆成一堆恰好不超限的文件」绕过（如 18 文件 2761 行），这条堵它；
    族合计降下来后用 `--update` 收紧基线，增长属合理时先重划再 update
- conformance 声明在扩展文件；跨文件访问成员时 private 放宽为 internal 并注释原因

### 4. 扩展点（协议 SPI + 注册表，逐项清单见 `docs/开发指南/扩展点清单.md`）
- 新增**额度 provider** = 实现 `BillingProvider`（Core 协议）+ 在组合根装配阶段 `AppAssemblyStages+Features.swift` 的 `billingKinds` 注册；UI 自动出现在额度页，不改面板代码
- 新增**通知事件** = `NotificationEvent` 加 case + 补 5 个 switch + `NotificationCue` 补 cue；设置卡片用现成的 `SettingsNotificationEventCard`，事件跟着功能页走
- 新增**面板分页** = 一条 `PaneModuleDescriptor`（`NetworkMonitorUI/PaneModuleDescriptor.swift` 的 `PaneModuleCatalog`）+ 枚举 case 编号 + `stableIDs` + `PaneModule.makeModule(for:)` 一条分支（造页 / configure / firstDisplay 三闭包）；**只加分支、不改既有分支**，标题 / 图标 / 快照后缀 / 取证键全从描述符读
- 新增**设置分类** = 一条 `SettingsSectionDescriptor`（`NetworkMonitorUI/SettingsSectionDescriptor.swift` 的 `SettingsSectionCatalog`）+ 枚举 case + `SettingsSectionID` + `SettingsSidebarLayout.groups`（与描述符 group 一致）+ `AppCoordinator+Settings` 一条 `register`
- 两类 id 一旦写出就进偏好键，**发布后不可改名**；漏登记的代价是分段条少一段 / 快照互相覆盖，靠 `ModuleRegistryTests` 的注册表自洽断言兜住
- 新增**测试套件** = 在 `Sources/TestRunner/TestSuites+<域>.swift` 的域函数里加一行调用（`main.swift` 不再改，只剩 40 行域调度；漏登记由 `TestSuiteRegistrationTests` 判红）
- 扩展一律「新增文件 + 一处注册」，**不在分发核心加 if 链**
- 旧规范里写的 `ReasonixHookMonitor → HookEventDispatcher → HookEventHandler` 已在代码中不存在（`grep -rin 'reasonix' Sources/` 零命中），不要再引用

### 5. 基础设施注入
- 禁止直读 `UserDefaults.standard`；用 `KeyValueStorage`（`AppContext.shared.storage` 或注入）
- **凭据类内容禁止明文进 `KeyValueStorage`**：成对走 `SecretStorage`——默认实现是 `EncryptedSecretStore`（AES-GCM 密文落偏好，密钥 = 机器 UUID + 0600 随机密钥文件），测试注入 `InMemorySecretStorage`；不要用钥匙串做默认（自签名身份每次重建都变，ACL 弹框会阻塞主线程）
- 汇率等可配置项走注入存储（`CurrencyConfig.shared` + `storageOverride`），测试用隔离 suite 不得污染全局

### 6. 事件驱动
- 数据落库后 `AppEvents.postHookDataChanged()`；UI 订阅后立即刷新并重置节流计时，禁止只靠长轮询

### 7. 日志
- 禁止 `print`（`ConsoleLogger` 内部除外）；统一 `LoggingService`：error / warning / info / debug
- 组件注入 `logger: LoggingService = AppContext.shared.logger`

### 8. 清理判据必须有界
- 清理 / 移除类判据禁止「`tag >= 阈值`」这种「阈值以上全部」的无界扫描：tag / ID 是跨模块共享的扁平命名空间，别的模块新增高位值后会被静默误删（无编译错误、无异常，界面入口直接消失）
- 共享 tag / ID 一律按有界区间 `[base, base + span)` 分配并显式声明跨度，判定收敛到一个纯函数供调用方与测试共用

## 编码风格

### 命名约定

| 类别 | 规范 | 示例 |
|------|------|------|
| 类名 | PascalCase | `NetworkSpeedMonitor`, `MenuBarManager` |
| 方法名 | camelCase | `poll()`, `formatSpeedShort()` |
| 变量名 | camelCase | `downloadSpeed`, `totalRx` |
| 常量 | camelCase | `formatter`, `statusItem` |
| 枚举 case | camelCase | `.decimal`, `.useAll` |

### 代码风格

- 4 空格缩进、K&R 大括号、`private` 优先、UI 类 `@MainActor`、类 `final`、`// MARK: -` 分段
- 注释**必须中文**；标识符/关键字保留原文；禁止中英文混杂、无意义注释、注释掉的代码
- 使用 `let` 优先于 `var`；单表达式函数省略 `return`；`defer` 处理资源清理；`guard let` / `if let` 处理可选值

### 推荐语法特性（Swift 6.3）

- Swift 6 并发：`@MainActor`、`Sendable` 协议、`any` 存在类型
- `nonisolated deinit`、增强泛型（`some`/`any`）、Raw strings、`///` 文档注释
- 不确定语法是否可用时，先查在线权威文档确认，再写入代码

## UI 组件（自绘组件库）

新增面板 UI 一律优先用自绘组件库，只有少数控件保留 AppKit 原生实现。

| 场景 | 用什么 |
|------|--------|
| 指标行 / 列表行 / 占比行 | `DrawnRowList` + `DrawnRowSpec`（单行式） |
| 两行式行（名称 + 值 + 占比 + 副文本 + 微条） | 同一组件：`DrawnRowSpec(detail:secondary:showsSwatch:)` |
| 带行前图标（进程榜） | 同一组件：`iconSize` + `rowIcon` + `iconTint` |
| 额度格（大数值 + 单位 + 条 + 角标） | `DrawnBillingCell`（业务组件，口径在 `BillingCellLayout`） |
| 卡片分组（卡头 + 行） | `DrawnCard` |
| 进度条 / 圆点 / 圆角底 / 分隔线 | `DrawnInk` |
| 文字尺寸与绘制 | `DrawnTextRun`（尺寸走 `DrawnTextMeasurer` 缓存，不要自己调 `size()`） |
| 文字输入框、滚动容器、弹窗、菜单 | 保留 AppKit（`NSSearchField` / `NSScrollView` / `NSPopover` / `NSMenu`） |
| SF Symbol 图标（原始 / 带字号 / palette 着色 / 模板上色） | `IconCatalog`（唯一入口，自带缓存） |
| 趋势线 / 面积图 / 柱状图 | `ChartView` + `ChartSpec`（业务只给数据与语义色，缓存与过渡动画内建） |

规矩：
- **一行 = 零视图**。不要为每一行再建 NSView / NSTextField，行由 `DrawnRowList` 一次 `draw` 画完。
- 视觉令牌只取 `PaneCardStyle`（几何 / 字号 / 颜色），自绘代码里**不写色值、不写字号字面量**，换主题才不用改组件。
- 自绘的可交互元素**必须**在 `accessibilityChildren()` 里上报元素（role / label / frame），可点击的还要实现 `accessibilityPerformPress`。
- 宽度分配算 `DrawnRowLayout.metrics`，不要在 draw 里再写一套；它已有 TestRunner 断言。
- 新增组件要配 `NM_DRAWN_PROBE` 的离屏样例（`Debug/DrawnUIProbe.swift`）与纯逻辑断言。
- 纯口径（分级 / 行数 / 拼接规则）抽到 `NetworkMonitorUI` 里的 enum 再让视图引用，不要在视图里写真值让测试够不着。
- 自绘视图默认非 flipped：自上而下排版时必须 `override var isFlipped: Bool { true }`，否则内容会从底部长上来。
- 大小字号混排（19pt 数值 + 9.5pt 单位）用 `DrawnTextRun.draw(baselineAt:)` 共基线，不要各画各的居中。
- 图标只从 `IconCatalog.*` 取：直接 `NSImage(systemSymbolName:)` 每次都会重新解析 SVG（每枚约 60 个 CoreSVG 对象常驻不释放），架构守卫第 4 类判据会拦。分页的装配与释放同样由容器负责，页面不写 `removeFromSuperview`。
- 图表走 `ChartView`（`ChartSpec` 声明 + `ChartMath` 几何），不要在页面里重写 `draw` 画折线/柱：归一化、空数据底线、位图缓存与过渡动画都在基础层。

设计说明与实测数据见 [自绘组件库](../../../docs/设计/自绘组件库.md)、
[UI 基础层：图标入口与内存纪律](../../../docs/设计/基础设施-图标与内存.md)。

## 测试纪律

- **新增代码必须配测试**：新建 `Sources/TestRunner/<域>Tests.swift`（入口函数名 `run*Tests`），在 `Sources/TestRunner/TestSuites+<域>.swift` 的域函数里加一行调用（**main.swift 不再改**：40 行 = 探针入口 + 8 个域函数 + `finish()`），覆盖正常/边界/异常
- 断言失败**累计**、跑完由 `TestAssertions.finish()` 统一 `exit(1)`：一次能看到全部 ❌；`guard … else { exit(1) }` 这类前置条件失败仍然即停
- 数据库测试用 `db.initializeInMemory()`；协议可 mock（如 `RecordingHandler` 测 dispatcher）
- 提交前必须 `swift run --disable-sandbox --build-system native TestRunner` 全绿
- **改完先过语法自检再整包构建**：`bash NetworkMonitor/Scripts/syntax-check.sh`（默认扫工作区改过的 .swift，单文件约 0.2s）。历史 402 次构建失败里 64 次是纯语法错（多括号 / 一行两条语句 / 字符串没闭合），整包构建要连带重编依赖 target，`swiftc -parse` 在 0.2s 就能拦下
- **新建 worktree / 分支目录开工前先预热构建缓存**：`bash NetworkMonitor/Scripts/warm-build-cache.sh`（把主仓 `.build` 经 APFS clone 复制过去，918MB 约 1~2s；冷构建 76.5s → 预热后增量 2.5s）。多个 worktree 并行时不做这一步，几个 `swift build` 互相抢 CPU 会把单次等待拉到十几分钟

## 提交纪律

- 每功能一提交，中文信息：`<type>: <中文描述>`（type: feat/fix/docs/refactor/test/chore）
- 提交前必须 ask 工具经用户确认（会话级豁免一次后自动授权）
- 提交顺序：测试 → 编译 → 打包（如需）→ 提交

## 异常处理规范

- 禁止直接抛出 `Error`/字符串作为异常，必须定义明确异常类型（如 `BillingError` / `AppAssemblyError`）
- 异常按领域划分，禁止跨模块混用；禁止吞没异常（catch 后必须 `logger.error` 或重新抛出）
- 不过度细化异常类型，用错误描述区分场景

## 版本号管理

- 语义化版本 `主.次.修订`；**唯一真源是 `NetworkMonitor/version.env`**（`VERSION` / `BUILD`）：
  `build-app.sh` 把两个值注入 Info.plist，`release.sh` 改这个文件，CI 的 `Version matches tag`
  也读它。不要再去 plist 模板里写字面量，也不要手改 `AGENTS.md` 的版本行（它是派生台账，
  由 `release.sh` 同步）
- 小改动（bug 修复/文档）→ 修订号 +1；新功能 → 次版本 +1；破坏性变更 → 主版本 +1
- 发版流程：全部测试通过 → `Scripts/release.sh <版本>`（门禁 → CI 闸门 → bump → 提交 → 打 tag
  → 跟 Release → 核对五个资产：三个 dmg + SHA256SUMS / update.json）
- 产物是**三个 `.dmg`**：universal（给手动下载，用户零判断）+ arm64 / x86_64 单架构（供自动更新器
  按清单 `platforms` 表分流，各约省一半体积）。三份都由 `Scripts/make-dmg.sh` 打，
  **挂载后包名一律是不带架构后缀的「一览.app」**（不再发 zip：zip 解压出来的包名会带架构后缀）
- 发版矩阵先各出单架构包再合并，zstd / libzstd 这类 Homebrew 二进制必须在各自架构的机器上打出来
  才能双架构。改清单结构时记住向后兼容：`asset` 字段只增不减，旧更新器只认它

## 代码查询规范

- 代码查询/符号搜索/调用关系分析**必须使用 codebase-memory MCP 知识图谱**（`search_graph` / `trace_path` / `get_code_snippet` / `get_architecture`），禁止直接 grep/glob/lsp 做符号搜索
- 原始工具仅限：文件读写（read_file/edit_file）、编译诊断（lsp_diagnostics）、构建测试验证（bash）
- 知识图谱未索引时先 `index_repository`；显著代码结构变更后建议重新索引

## 自查清单（写完代码逐项过）

- [ ] 依赖协议而非具体实现？
- [ ] 未往旧协议塞新方法？
- [ ] 文件未超 500 行 / 15 KiB（15360 字节）？
- [ ] 事件处理走 Handler 注册？
- [ ] 未直读 UserDefaults、未用 print？
- [ ] 数据变更发了 AppEvents？
- [ ] 新增代码配了测试且全绿？
- [ ] 注释全中文、命名规范（PascalCase/camelCase）？
- [ ] 语法特性与 Swift 6.3 匹配？