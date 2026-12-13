# 踩坑记录

> ⚠️ **何时阅读：** 当你在开发、构建或运行过程中遇到异常时，请在对应功能域中查找是否有类似问题的记录和解决方案。
>
> **本文是全量清单的唯一出处**：踩坑按功能域组织，每篇一个文件；`docs/索引.md` 只指向本文，不再逐条列举。

## swift-并发

- [Swift 6 @unchecked Sendable 标记需求](swift-并发/unchecked-sendable.md) — 类遵循 `Sendable` 却含 `var` 可变存储属性、线程安全靠串行队列保证时编译器无法验证，须标 `@unchecked Sendable`
- [@MainActor 类适配协议需要 @preconcurrency](swift-并发/preconcurrency-mainactor.md) — `@MainActor` 类适配非 isolated 协议报 `ConformanceIsolation`，在协议名前加 `@preconcurrency` 降级为运行时检查
- [@Sendable 闭包标志位用锁盒承载](swift-并发/@Sendable闭包标志位用锁盒.md) — `@Sendable` 闭包里的可变标志位改用 `OSAllocatedUnfairLock` 锁盒；隔离诊断优先 `nonisolated` / `MainActor.assumeIsolated`，后者是运行时断言，只用于有 AppKit 文档依据的主线程回调
- [os_log_with_type 宏在 Swift 中不可用](swift-并发/os_log_swift_api.md) — C 函数式宏在 Swift 中不可用，改用原生 `os_log(_:log:_:)` 并 `import OSLog`

## 接口

- [Open Design 额度接口鉴权与聚合](接口/open-design-额度接口-鉴权与聚合.md) — 只认 Cookie 不认 Bearer；用量窗口只有最近 7 天（超窗/终点在未来都报 invalid_workspace_usage_time_range）；汇总读顶层 summary/totalCount，翻页与逐桶请求都不可行

## 构建

- [swift build 会话初始化失败（本机无 Xcode）](构建/swift-build-会话初始化失败.md) — 本机无 Xcode 时默认后端初始化失败，构建需加 `--build-system native`
- [bash 变量后紧跟中文标点导致 unbound variable](构建/bash-变量后紧跟中文标点.md) — `set -u` 下变量后接全角标点会报 unbound variable，并造成隐蔽假绿
- [release 构建暴露 DEBUG 块方法](构建/release构建暴露DEBUG块方法.md) — debug 绿 release 红：生产方法被写进 `#if DEBUG`，发版打包才暴露
- [生产日志不可观测](构建/生产日志不可观测.md) — LaunchServices 启动的 .app 丢弃 stdout，默认 ConsoleLogger 导致生产零日志；需在组合根注入 OSLogLogger
- [菜单项清理误删无关条目](构建/菜单项清理误删无关条目.md) — 按「tag >= 阈值」无界扫描清理菜单项会误删其他模块的高位 tag 入口；须改用有界区间 [base, base+span)
- [Swift 扩展不能有存储属性](构建/Swift扩展不能有存储属性.md) — 按门禁拆文件时，存储属性与 override 方法必须留在主类，跨文件成员需放宽为 internal
- [发布说明在 GitHub 上「点不动」还挂了个假贡献者](构建/发布说明在GitHub上点不动.md) — compare 链接拼了镜像远端的 owner（在 GitHub 上是 404）、短 hash 不是链接、提交标题里的 `@Sendable` 被当成用户提及挂进 Contributors；回归脚本 `Scripts/test-release-notes.sh`
- [Intel runner 打包超时被取消](构建/Intel-runner打包超时被取消.md) — 一半矩阵 success、另一半 `cancelled` 且耗时正好顶到 `timeout-minutes`，是 runner 侧被掐断而非代码失败；`cancelled` 的 job 取不到日志属正常，用 job 清单 + steps 时间戳取证，处置是 `rerun-failed-jobs` 而不是重打 tag
- [SQLite 绑定传 nil 不复制内容](构建/sqlite绑定传nil不复制内容.md) — destructor 传 nil 等于 `SQLITE_STATIC`，`(value as NSString).utf8String` 释放即悬空；统一走 `TRANSIENT`
- [打包脚本按名字杀进程连坐](构建/打包脚本按名字杀进程连坐.md) — `pgrep -f APP_NAME` 会命中无关进程，多行 PID 传给 `kill` 整条报错被 `|| true` 吞掉，旧实例存活、新版本静默不生效

## 运行时

- [系统通知音效目录与音频解码](运行时/系统通知音效目录与音频解码.md) — `UNNotificationSound(named:)` 只认 bundle 与 `~/Library/Sounds`（不认子目录），须装副本并按前缀有界清理；`AVAudioFile` 读完再 read 抛 -39 eofErr；`NSSound(contentsOf:)` 的 name 为 nil；通知授权弹窗必须人手点
- [监控数据长时间运行后失效](运行时/监控数据长时间运行后失效.md) — 额度页整页空白 = 暂停态短路（无对外连接）；今日流量恒 0 = 累计回退后基准失配
- [像素取色偏移](运行时/像素取色偏移.md) — 重绘取色三连坑：色彩空间转换、字节序、行序；马赛克缩小时插值选错会退化成纯黑/纯白
- [设置窗弱引用即释放](运行时/设置窗弱引用即释放.md) — `weak` 捕获局部变量、无强引用持有者时窗口创建即销毁，表现是「show() 无任何反应」
- [nettop 进程流量漏记](运行时/nettop-进程流量漏记.md) — 重复传 `-m` 只保留最后一个（实际退化为仅 UDP），TCP 进程全部缺席；用 `-J bytes_in,bytes_out` 固定列数
- [进程 CPU 百分比时基换算](运行时/进程CPU百分比时基换算.md) — `pti_total_user/system` 单位是 mach ticks 不是纳秒，timebase=125/3 时按 ns 换算会小 41.67 倍（3 线程自旋误算 7.2% vs 正确 298.0%）
- [IOReport 读取崩溃](运行时/IOReport读取崩溃.md) — 三处 SIGSEGV 用法（nil callback 建 dict、unsafeBitCast 取通道元素、按 ChannelGetFormat 分派）与唯一稳定写法
- [竖直栈默认散开空白](运行时/竖直栈默认散开空白.md) — `NSStackView` 默认 `.gravityAreas`，容器比内容高时把余量均分到区间之间；显式 `.fill` + 尾部弹性空白
- [截图覆盖层拿不到键盘与首帧绘制](运行时/截图覆盖层拿不到键盘与首帧绘制.md) — 菜单栏 App 抢不到系统前台 → Esc / 回车时灵时不灵；首帧无 NSGraphicsContext 直接 return 导致永久留白；抓屏期间重复按热键叠层
- [截图覆盖层把整个键盘扣住](运行时/截图覆盖层把整个键盘扣住.md) — CGEventTap「装着就吞一切」使 ⌘Tab / ⌘Q / ⌘空格 失效、文字标注打不进字；拦截须走白名单 + 编辑态放行 + ⌘ 组合优先
- [截图工具条按钮被前序分支挡住](运行时/截图工具条按钮被前序分支挡住.md) — 裸字母键位分支先吃掉 ⌘S / ⌘A；工具条宽度与布局两份累加式导致右侧多 17pt 空白；保存链路没走合成导致标注丢失
- [截图坐标偏移与闪屏](运行时/截图坐标偏移与闪屏.md) — `CGDisplayPixelsWide` 在 macOS 27 的 2x 屏返回点数，缩放比退化成 1 使选区偏到左上；抢前台先于抓屏会闪一下，并把自家 popover 截成背景
- [截图时 Dock 出现应用图标](运行时/截图时Dock出现应用图标.md) — 抢键盘靠切 `.regular` 的代价是 Dock 里闪出本应用；改用 `.nonactivatingPanel` + `canBecomeKey`，全程 `accessory`。另含「最近应用区里的历史残留」：`recent-apps` 记的是 LaunchServices 启动史，与 `LSUIElement` 无关、不会自动消失
- [截图窗口识别粒度](运行时/截图窗口识别粒度.md) — 只取 layer 0 会漏掉菜单栏 / 程序坞 / 状态栏项，排除自家进程会漏掉自家 popover；改层级白名单 + 自家进程按覆盖层分级 + 程序坞贴边带
- [截图复制了却不在剪贴板历史里](运行时/截图复制进不了剪贴板历史.md) — 裸 NSImage 只写未压缩 TIFF（全屏 22.7MB）→ 超过采集单图上限 20MB 且被静默丢弃；改 PNG 优先写入 + 超限落占位记录
- [系统文件面板打开时截图框选没反应](运行时/系统文件面板打开时截图框选没反应.md) — app-modal 期间 AppKit 只把鼠标派给模态窗口（键盘照常给 key window），所以覆盖层看得见、⌘A 能用、鼠标拖拽全被吞；抓屏前先结束模态
- [设置项写了不生效](运行时/设置项写了不生效.md) — 存储实例不同源 / 只在 init 读一次 / 偏好没有消费方 / 用 `code > 0` 判存在性（A 键 keyCode 就是 0）四类同源故障
- [抓屏路径崩溃](运行时/抓屏路径崩溃.md) — `captureImage(in:)` 桥接到 Swift 是非可选 `CGImage`，锁屏等场景系统返回 nil 会直接断言崩溃且崩在系统回调线程；保留抓屏路径的唯一标准是 Swift 签名可选
- [忽略鼠标事件的浮层自己收不到滚轮](运行时/忽略鼠标事件的浮层自己收不到滚轮.md) — 历史问题：现场（剪贴板全文浮层）已删除、问题随之消失；保留成因——`ignoresMouseEvents = true` 的窗口收不到任何鼠标事件，内部滚动只能由父视图转发并按返回值决定是否消费
- [卡片行滚轮被内层滚动视图吃掉](运行时/卡片行滚轮被内层滚动视图吃掉.md) — 卡片是整卡自绘，滚轮从最内层命中视图往上冒，先撞上纵向零余量的内层 NSScrollView 被消费，外层折算永远轮不到；绕法是三层命中的落点都转交同一份折算，顺带把方向键改成两端停住不环绕；附合成滚轮取证的三项必要条件（location / phase / 全局 tap）
- [flipped 上下文里的位图绘制要翻正](运行时/flipped上下文里的位图绘制要翻正.md) — flipped 视图里位图不补偿坐标、文字却会自行翻正，所以翻正只挡位图不整段翻；绕法是 `DrawnUnflip` + `DrawnInk.withUnflippedIfNeeded`，验证靠离屏取样比对上下缘像素
- [离屏快照里 NSImage 会上下颠倒](运行时/离屏快照里NSImage会上下颠倒.md) — flipped 视图 + `NSImage.draw` 默认 `respectFlipped: false`，`cacheDisplay` 抓图会暴露翻转；先怀疑抓图路径，别改产品绘制（`nmcli page render` 是同一路径）
- [离屏快照看不出开关状态](运行时/离屏快照看不出开关状态.md) — `NSSwitch` 的 on/off 在离屏渲染里不可辨（须落文本状态）、首次进页不灌状态、条宽与摆放两份算法导致分叉；`nmcli page render` 走同一类离屏路径，开关态同样要配文本
- [离屏快照里投影要靠像素差自证](运行时/离屏快照里投影要靠像素差自证.md) — 投影看不见有三种成因（裸图层无填充内容 / 宿主 `masksToBounds` 裁切 / 单图暗像素阈值假阴性）；判据是「有阴影 vs 无阴影」两图逐像素做差
- [毛玻璃材质离屏不可辨](运行时/毛玻璃材质离屏不可辨.md) — `NSVisualEffectView` 的模糊由窗口服务器合成，`cacheDisplay` 只给近似底色（浅 255→228）；判据是结构自证（材质 / 圆角 / 内缩 / 层级 / hitTest）+ 真机确认
- [面板随菜单栏宽度漂移](运行时/面板随菜单栏宽度漂移.md) — 横向：状态项宽度随网速文字每秒变化，NSPopover 按锚点重排使面板 x 漂 26pt；纵向：保持底边不动、顶边随内容高度跑（切 tab 顶边跳 33…229）。两条都靠「展开时冻结锚点 + didMove/didResize 自愈」才恒定
- [面板展开先居中再跳位](运行时/面板展开先居中再跳位.md) — 横向纠正与纵向共用了「动画结束才允许改」的闸门：前 240ms 停在 popover 自己摆的位置（x=955），随后一帧跳到目标位置。横向改为 show 后立刻钉，纵向仍等动画结束后取稳定顶边
- [面板顶端三角只在窗口中心](运行时/面板顶端三角只在窗口中心.md) — 系统 beak 恒画在窗口水平中心（实测差 0.1px），`shouldHideAnchor` / `_maskImage` / 自绘叠加都藏不掉；右对齐状态项右边缘会让三角偏指左半截（偏 82pt），故横向改为「以状态项中心居中」，锚点仍是 1pt 窄矩形让窗口中心 = `bounds.midX`
- [菜单面板内存常驻](运行时/菜单面板内存常驻.md) — 140 MiB footprint 不是泄漏而是「六分页启动即全建 + 预热真 show 一次」；含口径区分（活动监视器内存列 vs ps RSS）、footprint/heap 归因步骤与懒装配改造前后数字
- [面板未响应：数据库单队列 + 主线程同步读](运行时/面板未响应-数据库单队列与主线程同步读.md) — 单条 DB 串行队列同时服务后台全表聚合（0.2–1.0 s）与主线程同步读 → 排队 2 s 被判未响应；改法是读写分队列（READONLY 连接 + WAL 立即可见）、主线程异步读 + 请求序号闸门、聚合降频，外加三处埋点
- [系统页打开时一片「—」](运行时/系统页打开时一片空白横线.md) — 采样异步、渲染同步：面板 poll() 后立刻渲染拿到上一帧（冷启动时是 nil），之后只有 5 秒闸门会再推；改法是采样回写快照后发 `AppEvents.systemMetricsChanged`，面板按 `shouldFillSystemFirstFrame` 补一帧
- [设置页的死开关](运行时/设置页的死开关.md) — 菜单栏「间隔」与系统页「采样周期」被渲染档抢走方向盘却仍留在 UI 上，「超限告警」三个偏好键从没有控件写过。判据：设置页每一行都要能回答「我写的键，谁在读」
- [凭据加密存储](运行时/凭据加密存储.md) — AES-GCM 密文本地存储，密钥 = 机器 UUID + 0600 随机密钥文件；历史明文读取时就地加密，换机器则失效
- [自签名 App 读钥匙串会卡死](运行时/自签名App读钥匙串卡死.md) — 签名身份每次重建都变 → ACL 弹框阻塞主线程；启用钥匙串的前置条件是 designated requirement 不含 cdhash
- [OSLog 的 public 字段全本机可读](运行时/OSLog的public字段全本机可读.md) — 日志写路径 / PIN / 凭据等于广播，进日志前必须过 `LogRedaction`
- [停用态实例保存凭据被丢弃](运行时/停用态实例保存凭据被丢弃.md) — 额度 provider 默认关闭、`states` 只装已启用实例，旧 `saveCredential` 先拦状态表命中再写存储 → 「先填 Key 再开开关」时凭据被静默丢弃（表现：填了 Key 仍显示未配置、开关置灰）；绕法是先落存储再按有无状态分流
- [贴图「移动之后越来越淡」](运行时/贴图移动后变淡.md) — 拖动链路一个 alpha 都不写（实测反复移动 60 次窗口 alpha 与像素逐位不变）；真正调低的是 ⌃+滚轮 / ⌃+捏合，而旧闸门只认自家的 mouseDown，系统级拖动（三指拖移 / 拖到别的 App 松手）整段失效；绕法是 `didMove` 观测 + 移动后 0.4s 只拦透明度 + 带来源的透明度日志
- [系统无 zstd 解码能力](运行时/系统无zstd解码能力.md) — macOS 没有 zstd 解码路径（Compression framework 无该算法 id、无系统 libzstd、libarchive 只是外部程序转发）的实测矩阵；现行做法是随包携带 libzstd 用 dlopen 流式解码（多帧拼接自动续帧），可执行文件降为备选

---

> 遇到问题时先搜索对应域下的条目文件；新增踩坑按域放进对应目录并在本文登记一行。
