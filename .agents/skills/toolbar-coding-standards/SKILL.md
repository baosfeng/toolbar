---
name: toolbar-coding-standards
description: 本项目（toolbar / 一览）专属规范：架构分层与依赖方向、文件与门禁阈值、构建测试命令、测试·提交·文档纪律；写代码、提交、改文档前必加载
---

# 项目规范（一览 / NetworkMonitor）

仓库根的专属 playbook。**写或改本项目任何代码、提交、改文档之前先读完本文件。**

全局 skill 管通用方法，本文件管**本项目的阈值、落点与例外**；两边都涉及同一件事时，以本文件的项目口径为准：

| 通用方法 | 用哪个全局 skill |
|---|---|
| 定界三栏、五回合、代码形状、克制清单 | `writing-code` |
| 测什么、9 项交付门禁、防复发 | `quality-gates` |
| 文件/函数超限的拆解阶梯 | `splitting-large-files` |
| 符号搜索、调用方、否定结论 | `codebase-memory` |
| 该不该加日志/重试/校验 | `crafting-code` |
| 原型与视觉 | `open-design` / `critiquing-ui` |

规范更新一律写进本文件，**不另建独立规范文档**（改完按 `writing-skills` 盲测）。

## 一、项目速览

Swift 6.3（`swiftLanguageModes: [.v6]`），SwiftPM **十三**目标：

| 目标 | 职责与边界 |
|---|---|
| `NetworkMonitorCore` | 库。领域协议、数据库、统计、模型、事件分发、格式化。**不 import AppKit** |
| `NetworkMonitorUI` | 库。展示纯逻辑（Hero 派生、单位排版、键位解析、`HotKeyCombo`），让 TestRunner 能直接断言 UI 口径。不 import AppKit；链接 Carbon 只取键码常量 |
| `NetworkMonitorDesign` | 库，允许 AppKit。设计系统：卡片令牌 / 页头页脚骨架 / 主题转译 / 动效令牌 / 自绘组件库。**访问级一律 `package`**——包内共享库没有外部消费者，将来真拆包时改回 `public` 是一次显式操作 |
| `NetworkMonitorFeatureBilling` | 库。额度服务层：provider / 状态管理器 / 快照 / 提醒。**不 import AppKit** |
| `NetworkMonitorFeatureFeedback` | 库，允许 AppKit（NSSound / NSHapticFeedbackManager）。音效端口 / 触觉映射 / 成对出口 `ClipboardFeedback` |
| `NetworkMonitorFeatureDiagnostics` | 库，允许 AppKit（NSEvent 本地监听）。主线程看门狗 + 心跳现场 |
| `NetworkMonitorFeatureSystemMetrics` | 库，链接 IOKit / CoreWLAN。CPU / GPU / 内存 / 磁盘 / 温度 / 电池 / 进程 / Wi-Fi 采样器 + 5 秒慢节拍。**不 import AppKit** |
| `NetworkMonitorFeatureClipboard` | 库，允许 AppKit（NSPasteboard / NSRunningApplication，按需链接 ApplicationServices）。采集 / 粘贴 / 粘贴栈 / 图片落盘与回收 / 缩略图解码 / OCR 调度 |
| `NetworkMonitorFeatureSnip` | 库，允许 AppKit / CoreGraphics / Vision / ScreenCaptureKit。抓屏三档降级 / 写盘 / 写剪贴板（1MB 预算选档）/ OCR / 热键注册表 / 偏好键。覆盖层、工具条、贴图窗 UI 与前台协调仍在 App |
| `NetworkMonitorFeatureSmoothScroll` | 库，允许 AppKit / CoreGraphics。可选模块「鼠标滚轮平滑」：`.cgSessionEventTap` + 帧驱动，fail-open 四道闸 |
| `NetworkMonitor` | 可执行。UI、事件分发、监控实现（AppKit 仅限本目标 + Design / Feedback / Diagnostics / Clipboard / Snip） |
| `TestRunner` | 可执行。手写断言测试（本机无 Xcode SDK，不用 XCTest） |
| `nmcli` | 可执行。UI 自动化验收 CLI，用法见 `docs/开发指南/UI-自动化-CLI.md` |

功能层一律「`NetworkMonitorFeature* → NetworkMonitorCore`」，不反向依赖 App；需要 App 侧能力时立协议端口、由 App 适配（如 `BillingAlertSoundPlaying` → `NotificationSoundPlayer`）。
日志这类基础能力由调用方显式注入（`logger: any LoggingService` 不设默认值，功能层里不出现 `AppContext.shared`）。
**拆出功能 target 的判据**：这段逻辑要能被 TestRunner 直接断言，而不只是 App 自己编译得过。

## 二、操作前必读

| 要做的事 | 读什么 |
|---|---|
| 写 / 改 Swift 代码 | 本文件 |
| 加一类新东西（分页 / 设置页 / provider / 通知事件 / 菜单栏指标 / 探针） | `docs/开发指南/扩展点清单.md`——逐项列必改的 file:line、必补测试、必更新文档 |
| 查符号、调用方、调用链，或要下「没这个函数」的结论 | `codebase-memory`（用它的 CLI 查，见该 skill 的命令表）；grep 只用于正文字符串与中文内容 |
| 构建 / 测试 / 打包 / 门禁 | §七 |
| 提交 | §九 |
| 创建、修改、删除文档 | §十 |
| UI 类需求 | 先用 `open-design` 出原型，拍板后再实现 |
| 编译报错或运行时异常 | `docs/踩坑/README.md`（按功能域组织的全量清单） |

## 三、架构分层与依赖方向

```
main.swift → AppDelegate → AppCoordinator（组合根，唯一允许 new 具体类的地方）
  → 启动装配：AppComposition + AssembleStage（声明式 18 个 stage，按 requires 拓扑排序）
  → MenuBarManager（UI，构造器注入协议）
  → 数据层：DatabaseService + 剪贴板仓储（ClipboardRepository / ClipboardOCRRepository / ClipboardBoardRepository）组合为 AppDatabase；Token 索引走独立的 HarnessTokenRepository
     写路径唯一出口 DatabaseTransaction；建表 / 迁移登记在 MigrationRegistry
  → 变化广播：AppEvents（写偏好 / 落库后发，UI 订阅即刷新）
  → 通知出口：NotificationServicing（App 层封装 UNUserNotificationCenter，Core 不依赖 UserNotifications）
  → HTTP 出口：NetworkMonitorCore/Infrastructure/HTTP/（Endpoint + HTTPTransport，App 层不自带 HTTP 封装）
```

**启动装配是声明式的，不是手写顺序**：`AppCoordinator.start()` 只建 `AppComposition`，阶段在
`AppAssemblyStages.swift` / `AppAssemblyStages+Features.swift` 里逐条声明
（`AssembleStage(name:requires:run:teardown:)`，现 18 个），执行顺序由 `AssembleTopology` 拓扑排序给出，
重名 / 缺依赖 / 成环 = 启动即失败并 `log.error`；停止按启动顺序逆序调 teardown。加一个子系统 = 新增一条 stage 声明，不改既有阶段。

依赖方向：`NetworkMonitor → NetworkMonitorCore`，Core 绝不反向依赖。协议全部定义在 `Sources/NetworkMonitorCore/Domain/Protocols/`。

## 四、强制原则（Code Review 硬门槛）

### 1. 依赖倒置
- 调用方只依赖协议：`any DatabaseService`、`any AppDatabase`，不依赖 `DatabaseManager` 等具体类
- `AppCoordinator` 是唯一组合根；组件一律构造器注入，不在内部自行取 `DatabaseManager()` / `UserDefaults.standard`

### 2. 接口隔离
- 一个协议一个领域；新领域新建协议文件，不往 `DatabaseService` 等现有协议塞方法
- 数据库协议：`DatabaseService`（连接/query/close）+ 剪贴板仓储 `ClipboardRepository` / `ClipboardOCRRepository` / `ClipboardBoardRepository`，组合别名 `AppDatabase`；Token 索引走 `HarnessTokenRepository`，不进 `AppDatabase`

### 3. 单一职责
- 单文件 >500 行 / 15 KiB（15360 字节）必须拆；存量超标文件不追溯整改，改到它时顺带治理
  - 全局 `writing-code` 的 400 行与 `quality-gates` 的门禁 5 是通用经验值，本项目硬门禁是 **500 行 / 15360 字节**（`check-file-size.sh`）；两边数字不一样时按本文件，不用 400 / 240–280 的施工预算
- 拆分范式：主类文件（连接/迁移/建表）+ `类名+协议名.swift` 扩展文件（`extension DatabaseManager: HookEventRepository`）；conformance 声明在扩展文件，跨文件访问成员时 private 放宽为 internal 并注释原因
- 门禁：`bash NetworkMonitor/Scripts/check-file-size.sh`
- 同族合计门禁：`bash NetworkMonitor/Scripts/check-file-families.sh`（按类名前缀聚合行数，只允许变小）——单文件门禁能被「拆成一堆恰好不超限的文件」绕过（如 18 文件 2761 行），这条堵它；族合计降下来后 `--update` 收紧基线
- 拆分阶梯（先锁行为 → 测试 → 模块 → 函数 → 语句）与等价证据三档见 `splitting-large-files`

### 4. 扩展点（协议 SPI + 注册表）
逐项 file:line 清单在 `docs/开发指南/扩展点清单.md`，六类速记：

- 新增**额度 provider** = 实现 `BillingProvider`（Core 协议）+ 在 `AppAssemblyStages+Features.swift` 的 `billingKinds` 登记；UI 自动出现，不改面板代码
- 新增**通知事件** = `NotificationEvent` 加 case + 补 5 个 switch + `NotificationCue` 补 cue；设置卡片用现成的 `SettingsNotificationEventCard`，事件跟着功能页走
- 新增**面板分页** = 一条 `PaneModuleDescriptor`（`PaneModuleCatalog`）+ 枚举 case 编号 + `stableIDs` + `PaneModule.makeModule(for:)` 一条分支（makePane / configure / firstDisplay 三闭包）；**只加分支、不改既有分支**，标题 / 图标 / 快照后缀 / 取证键全从描述符读
- 新增**设置分类** = 一条 `SettingsSectionDescriptor`（`SettingsSectionCatalog`）+ 枚举 case + `SettingsSectionID` + `SettingsSidebarLayout.groups`（与描述符 group 一致）+ `AppCoordinator+Settings` 一条 `register`
- 新增**测试套件** = 在 `Sources/TestRunner/TestSuites+<域>.swift` 的域函数里加一行调用（`main.swift` 不再改，只剩 40 行域调度；漏登记由 `TestSuiteRegistrationTests` 判红）
- 两类 id 一旦写出就进偏好键，**发布后不可改名**；漏登记的代价是分段条少一段 / 快照互相覆盖，靠 `ModuleRegistryTests` 的注册表自洽断言兜住
- 扩展一律「新增文件 + 一处注册」，不在分发核心加 if 链

### 5. 基础设施注入
- `KeyValueStorage` 是偏好唯一入口（`AppContext.shared.storage` 或注入），不直读 `UserDefaults.standard`
- **凭据类内容走 `SecretStorage`**：默认实现 `EncryptedSecretStore`（AES-GCM 密文落偏好，密钥 = 机器 UUID + 0600 随机密钥文件），测试注入 `InMemorySecretStorage`。钥匙串不做默认——自签名身份每次重建都变，ACL 弹框会阻塞主线程
- 汇率等可配置项走注入存储（`CurrencyConfig.shared` + `storageOverride`），测试用隔离 suite，不污染全局

### 6. 事件驱动
数据落库后 `AppEvents.postHookDataChanged()`；UI 订阅后立即刷新并重置节流计时，不只靠长轮询。

### 7. 日志
统一 `LoggingService`（error / warning / info / debug），`print` 只允许出现在 `ConsoleLogger` 内部；组件注入 `logger: LoggingService = AppContext.shared.logger`。

### 8. 清理判据必须有界
清理 / 移除类判据一律用有界区间（`[base, base + span)`）并显式声明跨度，判定收敛到一个纯函数供调用方与测试共用。
「`tag >= 阈值`」这种「阈值以上全部」的写法会静默误删别的模块新增的高位值（无编译错误、无异常，界面入口直接消失），见 `docs/踩坑/构建/菜单项清理误删无关条目.md`。

## 五、编码风格

命名用业务词、注释只写「读者读不出来的判断」这两条通用判据见 `writing-code` 第三节；本项目在它之上只加 Swift 的具体约定：

- 4 空格缩进、K&R 大括号、`private` 优先、UI 类 `@MainActor`、类 `final`、`// MARK: -` 分段
- 类型 PascalCase，方法 / 变量 / 常量 / 枚举 case camelCase；注释用中文，标识符与关键字保留原文
- `let` 优先于 `var`；单表达式函数省略 `return`；`defer` 处理资源清理；`guard let` / `if let` 处理可选值
- Swift 6 并发：`@MainActor`、`Sendable` 协议、`any` 存在类型、`nonisolated deinit`、Raw strings、`///` 文档注释；不确定语法是否可用时先查在线权威文档再写

## 六、UI 组件（自绘组件库）

新增面板 UI 优先用自绘组件库，少数控件保留 AppKit 原生实现。

| 场景 | 用什么 |
|---|---|
| 指标行 / 列表行 / 占比行 | `DrawnRowList` + `DrawnRowSpec`（单行式） |
| 两行式行（名称 + 值 + 占比 + 副文本 + 微条） | 同一组件：`DrawnRowSpec(detail:secondary:showsSwatch:)` |
| 带行前图标（进程榜） | 同一组件：`iconSize` + `rowIcon` + `iconTint` |
| 额度格（大数值 + 单位 + 条 + 角标） | `DrawnBillingCell`（口径在 `BillingCellLayout`） |
| 卡片分组（卡头 + 行） | `DrawnCard` |
| 进度条 / 圆点 / 圆角底 / 分隔线 | `DrawnInk` |
| 文字尺寸与绘制 | `DrawnTextRun`（尺寸走 `DrawnTextMeasurer` 缓存） |
| 文字输入框、滚动容器、弹窗、菜单 | 保留 AppKit（`NSSearchField` / `NSScrollView` / `NSPopover` / `NSMenu`） |
| SF Symbol 图标 | `IconCatalog`（唯一入口，自带缓存；直接 `NSImage(systemSymbolName:)` 每次重新解析 SVG，每枚约 60 个 CoreSVG 对象常驻不释放，架构守卫第 4 类判据会拦） |
| 趋势线 / 面积图 / 柱状图 | `ChartView` + `ChartSpec`（业务只给数据与语义色，归一化、空数据底线、位图缓存与过渡动画在基础层） |

规矩：

- **一行 = 零视图**：行由 `DrawnRowList` 一次 `draw` 画完，不为每行建 NSView / NSTextField（实测行 70 KB → 13 KB、400 行 38→15 MiB）
- 视觉令牌只取 `PaneCardStyle`（几何 / 字号 / 颜色）；自绘代码里不写色值、字号字面量，换主题才不用改组件
- 宽度分配算 `DrawnRowLayout.metrics`，不在 `draw` 里另写一套（已有 TestRunner 断言）
- 自绘的可交互元素在 `accessibilityChildren()` 里上报 role / label / frame，可点击的实现 `accessibilityPerformPress`
- 纯口径（分级 / 行数 / 拼接规则）抽到 `NetworkMonitorUI` 里的 enum 再让视图引用，视图里不写让测试够不着的真值
- 自绘视图默认非 flipped：自上而下排版时 `override var isFlipped: Bool { true }`，否则内容从底部长上来
- 大小字号混排（19pt 数值 + 9.5pt 单位）用 `DrawnTextRun.draw(baselineAt:)` 共基线
- 分页的装配与释放由容器负责，页面不写 `removeFromSuperview`
- 新增组件配 `NM_DRAWN_PROBE` 离屏样例（`Debug/DrawnUIProbe.swift`）与纯逻辑断言

设计说明与实测数据见 [自绘组件库](../../../docs/设计/自绘组件库.md)、[图标入口与内存纪律](../../../docs/设计/基础设施-图标与内存.md)。

## 七、构建、测试与门禁

命令一律在**仓库根**执行（`NetworkMonitor/` 前缀是仓库根相对路径）。

| 动作 | 命令 |
|---|---|
| 编译 | `cd NetworkMonitor && swift build --disable-sandbox --build-system native` |
| 测试（须显示「🎉 所有测试通过！」） | `cd NetworkMonitor && swift run --disable-sandbox --build-system native TestRunner` |
| 单文件语法自检（约 0.2s/文件） | `bash NetworkMonitor/Scripts/syntax-check.sh` |
| 打包部署（杀旧进程 → 复制到 /Applications → 启动） | `cd NetworkMonitor && ./Scripts/build-app.sh`（加 `release` 出 release 包） |
| 只出包不部署 / 指定架构 | `cd NetworkMonitor && SKIP_INSTALL=1 ./Scripts/build-app.sh release`、`ARCH=arm64 SKIP_INSTALL=1 ...` |
| 本地发版预览（universal + dmg） | `cd NetworkMonitor && UNIVERSAL=1 MAKE_DMG=1 ./Scripts/build-app.sh release` |
| 大文件门禁（500 行 / 15360 字节） | `bash NetworkMonitor/Scripts/check-file-size.sh` |
| 同族合计门禁（`--report` 只打印各族合计） | `bash NetworkMonitor/Scripts/check-file-families.sh` |
| 新 worktree 预热构建缓存（幂等） | `bash NetworkMonitor/Scripts/warm-build-cache.sh /path/to/worktree` |
| 更新清单（`update.json`）本地自检 | `cd NetworkMonitor && python3 Scripts/make-update-manifest.py --self-check` |

**改完到通过的标准顺序**（历史 399 个会话里构建/测试/门禁等待合计约 46h，这四步把大头砍掉了）：

1. `syntax-check.sh`——先拦纯语法错（历史 402 次构建失败里 64 次是纯语法错），整包构建要连带重编依赖 target
2. `TestRunner` 全量测试
3. 两个门禁脚本（合计 <1s）
4. 新 worktree / 分支目录**开工前**预热缓存：`.build` 是目录级的，从零构建 76.5s；多 agent 并行各开一个时几个 `swift build` 抢 CPU，单次等待会涨到十几分钟

本机环境：**只装了 Command Line Tools，没有 Xcode.app**，默认 swiftbuild / XCBuild 后端在 session 初始化阶段就失败（`SessionFailedError ... Unknown error parsing property list`）。所以本机一律追加 `--build-system native`；该参数已被官方标记 deprecated，构建时多一条 deprecation 警告可忽略。这与代码回归无关，遇到时不要回滚改动。详见 `docs/踩坑/构建/swift-build-会话初始化失败.md`。

CI 与发版跑 Swift 6.3（`macos-26` / `macos-26-intel` 镜像自带 Xcode 26.6），本机是 6.4：**6.4-only 语法进主分支会让 CI 红**（如 SE-0521 的 `some Rocket?`、SE-0522 的 `@diagnose`），本机 pre-commit 全绿 ≠ CI 绿。工具链对照表与切到 6.4 的判据见 `docs/开发指南/构建与测试.md`。

## 八、测试纪律

- 新建 `Sources/TestRunner/<域>Tests.swift`，入口函数名 `run*Tests`，在 `Sources/TestRunner/TestSuites+<域>.swift` 的域函数里加一行调用；域 = Core / Clipboard / Snip / Billing / Token / Pane / System / Transfer，选不准就选最接近的（只影响执行顺序分组）
- 断言失败**累计**，套件跑完由 `TestAssertions.finish()` 统一 `exit(1)`，一次能看到全部 ❌；`guard … else { exit(1) }` 这类前置条件失败仍然即停
- 退出码：全绿 `exit(0)` 且打印「🎉 所有测试通过！」，有失败 `exit(1)`
- 数据库测试用 `db.initializeInMemory()`（内存 SQLite）；协议可 mock（如 `RecordingHandler` 测 dispatcher）
- 测什么、覆盖率口径、防复发的反向验证一律走 `quality-gates`（本项目的执行方式是 TestRunner，不是 XCTest）
- 本项目的覆盖面：Core 工具函数、DatabaseManager（建表/迁移/upsert）、剪贴板仓储与搜索、额度 provider、互传协议与传输、货币时区配置

## 九、提交纪律

- 提交信息 `<type>: <中文描述>`；type 取 feat（新功能）/ fix（修错）/ docs（文档）/ refactor（重构不改行为）/ test（测试）/ chore（构建配置杂项）
- **文档先行**：功能开发前先写设计 / 接口说明，确认后再编码
- **每功能一提交**：一个独立功能（含测试）验证通过后立即单独提交，不攒批；重构与功能分两次提交
- 提交前顺序：语法自检 → 编译 → 测试 → 门禁 → 打包（如需）→ 提交
- 提交与推送前经用户确认一次，同一会话内确认过后续提交视为已授权
- 计划 / 任务类临时文档不提交

## 十、文档纪律

- 文档一律中文；文件与目录名也用中文，统一放 `docs/`，目录层级 ≤2 层
- 每篇只聚焦一个主题，用相对路径互相引用；**每篇至少被索引或其他文档引用一次**（不产生孤立文档）
- 新增文档同步更新 `docs/索引.md`；计划 / 任务类临时文档完成后立即删除，不提交
- **规范类内容写进本 skill，不写进 `docs/`**（编码 / 异常 / 版本号 / 代码查询 / 提交 / 文档规范都在这里，单点维护）
- 踩坑按功能域组织在 `docs/踩坑/` 下，每个条目一个文件；相同 `file:line` 或相同标题视为同一问题，合并而不是另开一篇；新增条目同步登记进 `docs/踩坑/README.md`（全量清单的唯一出处）
- **AGENTS.md 是每会话自动注入的入口，保持精简**，内容与 `docs/索引.md` 一致；`docs/` 下功能模块的目录名是固定映射，无重大重构不改基线结构

## 十一、异常处理

- 异常一律是明确类型（`BillingError` / `AppAssemblyError`），不用裸 `Error` 或字符串
- 异常按领域划分，不跨模块混用；catch 之后要么 `logger.error` 要么重新抛出，不吞没
- 类型不过度细化，用错误描述区分场景

## 十二、版本号与发版

- 语义化版本 `主.次.修订`；**唯一真源是 `NetworkMonitor/version.env`**（`VERSION` / `BUILD`）：`build-app.sh` 把两个值注入 Info.plist，`release.sh` 改这个文件，CI 的 `Version matches tag` 也读它。不在 plist 模板里写字面量，也不手改 `AGENTS.md` 的版本行（它是派生台账，由 `release.sh` 同步）
- 小改动（bug 修复 / 文档）→ 修订号 +1；新功能 → 次版本 +1；破坏性变更 → 主版本 +1
- 发版流程：测试全绿 → `Scripts/release.sh <版本>`（门禁 → CI 闸门 → bump → 提交 → 打 tag → 跟 Release → 核对五个资产）→ 确认三个 dmg + SHA256SUMS.txt + update.json 都在
- 产物是**三个 dmg**：universal（给手动下载，用户零判断）+ arm64 / x86_64 单架构（供自动更新器按清单 `platforms` 表分流，各约省一半体积）。三份都由 `Scripts/make-dmg.sh` 打，挂载后包名一律是不带架构后缀的「一览.app」
- 发版矩阵先各出单架构包再合并：zstd / libzstd 是 Homebrew 单架构二进制，必须在各自架构的机器上打出来才能双架构。改清单结构时记住向后兼容：`asset` 字段只增不减，旧更新器只认它

## 十三、自查清单（写完代码逐项过）

- [ ] 依赖协议而非具体实现，组合根只有 `AppCoordinator`
- [ ] 未往旧协议塞新方法
- [ ] 文件未超 500 行 / 15360 字节，两个门禁脚本已跑过
- [ ] 新一类东西按 `docs/开发指南/扩展点清单.md` 逐项改完，注册表测试过了
- [ ] 数据变更发了 `AppEvents`，偏好走 `KeyValueStorage`，凭据走 `SecretStorage`
- [ ] 日志走 `LoggingService`，异常是明确类型且不吞没
- [ ] 新增代码配了测试且 TestRunner 全绿
- [ ] 注释全中文、命名用业务词
- [ ] 语法特性与 Swift 6.3 匹配
