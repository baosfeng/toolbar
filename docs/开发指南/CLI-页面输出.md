# CLI 页面输出（nmcli page）

> **何时阅读：** 要给运行中的「一览」截图取证 / 验收某个页面（菜单面板分页、设置分类、剪贴板历史浮层），或者要**离屏**把某一页画成 PNG（不弹面板、不抢前台、可脚本反复跑）时。

## 三个动作，三种代价

| 动作 | 做什么 | 打扰用户 | 需要屏幕录制权限 | 出图与真机的差别 |
|------|--------|----------|------------------|------------------|
| `page open` | 只把页面打开，不出图 | 会（面板掉下来 / 设置窗口跳前台） | — | — |
| `page shot` | 打开真窗口 → `screencapture` 抓窗口 | 会（同上） | 需要 | 与真机一致；走 rectFallback 时会多出窗口外的背景 |
| `page render` | app 内部把页面排版后 `cacheDisplay` 画成 PNG | 不会（不建可见窗口、不抢前台） | 不需要 | 缺窗口装饰与玻璃模糊，见「限制与已知行为」 |

三者都作用于**已经在运行的进程**：不重启、不退出、不读环境变量、不改用户偏好。

## 它替代了什么

改造前这类取证靠一批 `NM_*` 环境变量探针：另起一个 app 实例 → 离屏渲染 → `exit(0)`。
问题是它**只能在一个没人用的实例里跑**：

- 用户手上那个进程帮不上忙，取证必须先杀掉它（或另起一份实例争同一个数据库与全局热键）；
- 跑完少一个进程，脚本里还得再拉起来；
- 出的是「构造函数拼出来的页面」，不是用户眼前的真页面，布局与数据都可能对不上。

现在这条通道对运行中的进程发一条命令，按动作处理完原地返回。`render` 不是「退回探针」的降级路线，
而是**在真进程里离屏**：不 exit、不改偏好、出的仍是真页面 + 真实数据，只是没有窗口装饰与玻璃合成。

## 命令表

```bash
nmcli page list                                                       # 目标清单 + 每个目标能否离屏
nmcli page open clipboard                                             # 只打开，不产出文件
nmcli page shot --out /tmp/clip.png --target clipboard                # 真窗口 + screencapture
nmcli page shot --out /tmp/now.png                                    # 默认 target=current：只截当前已可见页面
nmcli page render --out /tmp/token.png --target menu.token            # 离屏出图（默认 target=menu）
nmcli page render --out /tmp/capture.png --target settings.capture --scale 1 --appearance light
```

`page list` 第一行是注释，表头 `target / render / page`，当前只有前两列有值（`render` 列为 `yes` / `-`），脚本按第 2 列筛可用目标即可：

```
# current 只输出当前已可见页面，不切换；render 列 = 能否离屏出图
target	render	page
menu.token	yes
clipboard	-
```

## 选项

| 选项 | shot | render | 含义 |
|------|------|--------|------|
| `--out <file>` | 必填 | 必填 | PNG 落盘路径；目录不存在会自动建（多级也建）。`render` 下相对路径由 nmcli 先按自己的当前目录转成绝对路径再投给 app（app 是另一个进程，工作目录不同），输出行打印的也是这份绝对路径 |
| `--target <target>` | 缺省 `current` | 缺省 `menu` | 目标页面，见下节 |
| `--scale <1\|2>` | — | 缺省 2 | 像素倍率；取其它值直接报错，不静默降级 |
| `--appearance <light\|dark>` | — | 缺省跟随系统（输出行写 `auto`） | 离屏强制外观；大小写不敏感，空串等价于未指定 |
| `--timeout <ms>` | 缺省 5000 | 缺省 5000 | 等 app 回执的上限。`render` 比 `shot` 多一次排版 + 编码 + 落盘，页面大时可放宽 |

## 目标

| target | 页面 | render 支持 |
|--------|------|-------------|
| `current` | 不切换，直接输出当前最上层可见窗口 | ✗（改用 `page shot`） |
| `clipboard` | 屏幕底部的剪贴板历史浮层 | ✗（改用 `page shot`） |
| `menu` | 菜单面板（保持运行中面板的当前分页） | ✓ |
| `menu.network` / `menu.transfer` / `menu.credits` / `menu.token` / `menu.system` | 菜单面板指定分页 | ✓ |
| `settings` | 统一设置窗口；`render` 下落 `general`（每次新建临时窗口，不读你手上那扇窗的当前分类） | ✓ |
| `settings.<分类>` | 设置窗口指定分类（`general` / `appearance` / `providers` / `clipboard` / `capture` / `transfer` / `notifications` / `token` / `permissions` / `system` / `about`） | ✓ |

带点的 id 必须命中白名单：`menu.nope` 直接报错，不退化成「保持当前分页」——
否则出一张看着正常、其实是别页的图，拿它当基线后面所有对比都作废。

`current` 与 `clipboard` 不支持离屏的原因不同：
`current` 本身就是「用户眼前那个窗口」，没有可离屏的页面语义；
`clipboard` 浮层的取值（可见性判定、贴底定位、卡片窗口化）都挂在真实 NSPanel 上，
离屏重建出来的是另一种东西，宁可报错也不出一张「看着像但不是」的图。

## 输出行

成功时 stdout 只有一行：

```
<路径> <宽>x<高> <字节>B [render <倍率>x/<外观>]
```

实测样例（`nmcli page render --out /tmp/nm-token.png --target menu.token`）：

```
/tmp/nm-token.png 640x1040 259080B [render 2x/auto]
```

- **路径列是绝对路径**：nmcli 投命令前先把 `--out` 转成绝对路径（相对路径按 nmcli 自己的当前目录算），同一份路径既投给 app 也打印在这里，所以脚本可以直接从这一列取输出位置。
- 倍率与外观在方括号里：`2x/auto` 表示 2 倍图、跟随系统外观；`1x/light` / `1x/dark` 是显式指定档。
- 宽高是**像素数** = 点尺寸 × 倍率。菜单面板宽 320pt、高度按当前页内容算并夹在 180…520pt（实测 286～520pt）；
  设置页恒 760×540pt，2x 即 1520×1080。
- `shot` 仍是 `<路径> <宽>x<高> <字节>B [<mode>]`，mode 为 `window` 或 `rectFallback`；后者追加 `(via rect fallback)`——
  系统不让按窗口抓，图里会多出面板阴影外的背景（见 `Sources/nmcli/Capture.swift:103-106`）。`render` 没有 mode 概念，也不走 rect fallback。

失败时不打印这一行，错误打到 stderr 并 exit 1：

| 情形 | 输出 |
|------|------|
| 目标不支持离屏 | `错误：目标「current」不支持离屏渲染（可用：menu[.<分页>] / settings[.<分类>]；current 与 clipboard 请用 page shot）` |
| 目标落在白名单外 | `错误：未知页面「menu.nope」（nmcli page list 看可用目标）` |
| 倍率 / 外观取值非法 | `错误：参数非法：--scale 只能是 1 / 2，--appearance 只能是 light / dark` |
| 倍率不是整数 | `错误：选项 --scale 需要整数，收到「abc」` |
| 缺 `--out` | `错误：缺少 --out <file>` |
| app 侧失败（写盘失败等） | `错误：app 侧渲染失败：写盘失败：…` —— app 一定回执错误，nmcli 不会干等超时 |

只有「app 没在跑 / 包太旧不认这条命令」才落成超时文案（`错误：等回执超时（5000ms）…`）。

## 链路

**shot（真窗口）**

1. nmcli 生成 request id，投分布式通知 `com.bsfeng.yilan.cli.page`（`target` / `request` / `action`）；
2. app 侧 `CLIPageBridge`（`Sources/NetworkMonitor/CLI/`）按 action 走打开路径：打开页面、算出 windowNumber；
3. app 回执 `com.bsfeng.yilan.cli.page.done`，带 **windowNumber**；
4. nmcli 等窗口尺寸连续两次采样一致（面板有开合动画），再 `screencapture -l<id>`。

**render（进程内离屏）**

1. nmcli 投同一条通知，userInfo 带 `target` / `request` / **`action=render`** / `output`（绝对路径）/ `scale` / `appearance`；
2. app 侧 `CLIPageBridge` 先把 userInfo 收成纯值 `CLIPageCommand`，再跳主线程按 action 三路分派
   （open / shot / render）。`render` 直接进 `OffscreenPageRenderer`，**不经过任何打开页面的路径**；
3. 菜单面板复用运行中的真 `MenuPanelView`：先切到目标分页（走真实切页路径，顺带装配该页、挂首屏数据），
   再补一帧内存快照（`refreshForEvidence`：只推 app 手里已有的数据，不发网络请求、不读库排队），
   然后按面板真实宽度与自然高排两次版；
   设置页每次临时造一扇设置窗口（用组合根同一份工厂闭包 `settingsWindowFactory`），
   按「侧栏 + 当前页可见部分」两块 `cacheDisplay` 拼成整张，排完立刻关闭，用户手上的窗口一个像素都不动；
4. 逐块 `cacheDisplay(in:to:)` → 拼 PNG → 落盘；回执带 `pixelWidth` / `pixelHeight` / `bytes` / `scale`，失败带 `error`；
5. nmcli 打印输出行。

render 全程不调 `screencapture`、不 `orderFront` 任何窗口，**因此不需要屏幕录制权限**。

## 限制与已知行为

**三个动作都适用**

- **目标 app 必须在运行**：nmcli 从不替你启动实例（两份实例会争同一个数据库与全局热键）。
- **只输出 UI，不输出数据**：要断言数值口径请用 TestRunner 里的纯函数测试，别把图当数据源。
- **同名多实例时按运行中列表命中的第一个实例**：`page` 子命令没有 `--app`，多开时应先关到只剩一个（否则可能对一个你不在看的实例发命令）。

**shot 专属**

- **需要屏幕录制权限**：由发起 nmcli 的终端持有；`nmcli shot` 自检可先验证。
- **菜单面板可能走 `rectFallback`**：`screencapture -l` 对 layer=25 的 popover 实测会失败，此时按 `CGWindowList` 现查 bounds 矩形截图。
- **截图前会静置 500ms**（`PageCommand.shot`）：窗口尺寸稳定不等于画面对齐 —— 面板与卡片的进场动效（淡入 + 位移 + 卡片错峰）
  在尺寸定下来的第一帧还没跑完，此时拍到的卡片是半透明的（表现为「某几张卡的卡头颜色发灰」）。要更快出图用 `nmcli shot --window <id>` 自己控制时机。

**render 专属边界（读完图再判断，别拿它当「和真机一致」）**

| 边界 | 读图时怎么判断 |
|------|----------------|
| 玻璃材质（`NSGlassEffectView` / `NSVisualEffectView`）的模糊由窗口服务器合成，离屏只剩近似底色 | 不要用 render 图判模糊强弱、材质深浅或品牌底色；材质类结论看 `page shot` + 结构自证 |
| 没有 popover 的阴影 / 圆角 / 顶部 beak（那些由系统窗口负责） | render 图与 `page shot` 差「一圈」是预期；两图做像素差时先裁掉边缘 |
| `NSSwitch` 的 on/off 在位图里不可辨 | 判开关状态要配文本（设置页行副标题 / 偏好真值），或改用 `page shot` |
| 图上是**执行这一刻 app 手里的真实数据**（同步推一帧，不触发网络请求、不读库排队） | 数值与「刚刚打开面板」一致，但不是某个固定 fixture；含时钟 / 速率的页不能逐像素对比 |
| 设置页按**窗口可见高度**出图（540pt） | 超出一屏的内容要滚动才看得到，它不是「整页长图」 |
| 页面内的自绘位图（剪贴板缩略图这类）走 `DrawnUnflip` 翻正，与真实窗口同一条路径 | 若整张图上下颠倒，先查渲染器而不是产品绘制（见 [踩坑：离屏快照里 NSImage 会上下颠倒](../踩坑/运行时/离屏快照里NSImage会上下颠倒.md)） |
| 不播进场动效，而是把起始态（透明 + 上移 8pt）直接拍到终态 | 出图即静止态、不用等 500ms；但也不能用它验收动效 |
| `menu.<分页>` 走真实切页路径 | 渲染期间会切到该页，**渲染结束自动切回你原本停留的分页**（面板此刻收起，切回不闪）；因此可以把它当成「只读」使用 |
| 高度按当前页内容算（夹在 180…520pt） | 不同分页出图高度不同（实测 286～520pt）是内容差异，不是缩放问题 |

## 加一个新页面

1. `NetworkMonitorUI/CLIPageTarget.swift:13`：`CLIPageTarget` 加 case——**只有新增一类窗口（如独立浮层）才加**，
   菜单分页与设置分类已由 `menu.<tab>` / `settings.<分类>` 覆盖；
2. 同一文件 `:196` `knownMenuTabIDs` / `:199` `knownSettingsSectionIDs`：让 `nmcli page list` 能列出来
   （与 App 层枚举同源，改枚举时一起改）；
3. 同一文件 `:157` `supportsOffscreenRender`：**新目标必须同时声明 render 能力位**。判据是「页面本身就是自洽的视图树」——
   依赖真实窗口 show 之后才有几何 / 数据的类型，给 `false` 并让 CLI 直接报错，比出一张「看着像但不是」的图好；
4. `Sources/NetworkMonitor/CLI/CLIPageBridge.swift:78` `handle(_:)` 按 action 分派：`open` / `shot` 走 `performOpen`
   （打开页面 + 算 windowNumber，独立窗口按类型从 `NSApp.windows` 找可见窗口，不给控制器加只读属性）；
   `render` 走 `OffscreenPageRenderer`——**两条路径别合并**，render 一旦走到打开页面就抢前台了；
5. 渲染器：菜单类页面复用真视图，设置类页面用组合根工厂闭包临时造窗口再拼块（`OffscreenPageRenderer+Canvas.swift`）。
   新窗口类型在这里加一条造画布分支；页面若靠 `isPanelVisible` 之类闸门才推数据，离屏路径要显式放过，否则出空页；
6. `NetworkMonitor/Sources/TestRunner/CLIPageTargetTests.swift` 补`parse` 的白名单用例、`CLIPageAction` 字符串、
   能力位与 `CLIPageChannel` 键唯一性（纯逻辑，不需要起真机）；确认 `TestSuites+Pane.swift` 已登记；
7. 文档：本文的目标表 / 选项表，以及 [扩展点清单](扩展点清单.md) 第 6 节。

## 读旧文档时撞见的 `NM_*` 探针（对照表）

`docs/设计/`、`docs/调研/`、`docs/踩坑/` 里的历史记录常写「用 NM_XXX 取证」。那批探针**已全部删除**
（`Sources/NetworkMonitor/Debug/` 整目录 + 各 `+Snapshot` / `+Evidence` / `*Probe` 扩展 + `SnapshotClock`），
今天再设这些环境变量不会有任何反应；新代码里也优先走 `nmcli page` 这条通道。
（源码里仍零散留着「DEBUG 快照扩展」之类注释，属历史遗留，`render` 不复用那套代码。）

| 已删除 | 当时做什么 | 现在用什么 |
|--------|-----------|-----------|
| `NM_SNAPSHOT_DIR` + `NM_SNAPSHOT_FREEZE` / `NM_SNAPSHOT_SYSTEM_MODE` / `NM_SNAPSHOT_WIFI_MODE` / `NM_SNAPSHOT_CLIPBOARD_*` | 离屏渲染菜单面板 / 设置页各页成 PNG；`FREEZE` 冻结时钟让两次跑逐字节一致 | 要真页面 → `page shot --target menu.<tab>` / `settings.<分类>`；要**离屏、无遮挡、可脚本反复跑** → `page render`。冻结时钟这条语义仍无对应通道（见下节） |
| `NM_SHOW_PANEL` / `NM_EVIDENCE_TAB` / `NM_FORCE_APPEARANCE` / `NM_FORCE_EMPTY` | 让 app 自己展开 popover 停在指定分页、强制浅深或空态，供 `screencapture` 抓真实窗口 | 开页面与回执窗口号已由通道负责；浅深在 `render` 下用 `--appearance`，在 `shot` 下仍由系统外观决定 |
| `NM_DISPLAY_EVIDENCE` / `NM_EVIDENCE_SUITE` | 逐项写偏好验证「设置真的生效」，偏好写隔离 suite 不污染用户 | 已删除；偏好热生效的回归走 TestRunner 的纯逻辑断言（如 `SettingsOrderTests`） |
| `NM_PANEL_PIN_PROBE` / `NM_PANEL_PIN_TRACE` / `NM_MEASURE_PANEL_OPEN` | 逐帧打印面板 frame、量展开宽度 | 已删除；真窗口几何由 `Sources/nmcli/PanelGeometry.swift` 直接读真实窗口 |
| `NM_SNIP_TOOLBAR_SNAPSHOT_DIR` / `NM_SNIP_OVERLAY_SNAPSHOT_DIR` / `NM_SNIP_CROP_PROBE` / `NM_SNIP_VISIBLE_PROBE` / `NM_SNIP_DOCK_PROBE` / `NM_SNIP_*_DEMO` | 截图工具条与覆盖层的离屏渲染、裁剪像素逐点比对、Dock 条目自证 | 已删除；截图链路要开覆盖层，`nmcli page` 不覆盖它，改真机手测 + `TestRunner/SnipGeometryTests.swift` 等纯函数断言 |
| `NM_DRAWN_PROBE` / `NM_DRAWN_INTERACTION_PROBE` / `NM_CLIPBOARD_CARD_PROBE` | 自绘组件的离屏样例图与交互自证 | 样例图改走 `page render`（`settings.<分类>` / `menu.<分页>` 里就能拍到自绘卡片）；交互自证仍用 `nmcli click` / `nmcli hover` + `nmcli shot` |
| `NM_TOKEN_AUTOINDEX_PROBE` / `NM_WATCHDOG_STALL_MS` / `NM_UPDATE_PROBE` / `NM_UPDATE_PROBE_URL` | 打印自动索引轮次、人为卡主线程、造更新状态并出关于页快照 | 已删除；手动跑索引走设置页「Token 用量 → 按来源重新扫描」，更新链路自证走 TestRunner 的 `UpdateInstallSandbox` |

## 与「快照冻结」的关系

旧的 `NM_SNAPSHOT_FREEZE`（冻结时钟 + 固定 fixture 做逐像素回归）已随探针一并移除。

`page render` 提供的是它当年想要的**基座**：同一份真实页面 + 固定尺寸（面板 320pt / 设置页 760×540pt）+ 固定外观（`--appearance`）+ 固定倍率（`--scale`）。

但它**没有**冻结时钟与 fixture：图上数据是执行这一刻 app 手里的真值，含时钟或速率的页（网络、系统、Token 今日）
两次渲染必然不同。所以逐像素对比的适用范围是「结构稳定、数据不动的页」，且要先接受玻璃近似色与缺失的窗口装饰；
真要回归数值口径，仍优先写 TestRunner 的纯函数断言，别拿 render 图当基准图。
