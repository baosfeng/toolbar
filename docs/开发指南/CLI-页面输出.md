# CLI 页面输出（nmcli page）

> **何时阅读：** 要给运行中的「一览」截图取证 / 验收某个页面（菜单面板分页、设置分类、剪贴板历史浮层），或要**离屏**把某一页画成 PNG（不弹面板、不抢前台、可脚本反复跑）时。

## 三个动作，三种代价

| 动作 | 做什么 | 打扰用户 | 需要屏幕录制 | 与真机的差别 |
|------|--------|----------|--------------|--------------|
| `page open` | 只把页面打开，不出图 | 会（面板掉下来 / 设置窗口跳前台） | — | — |
| `page shot` | 打开真窗口 → `screencapture` 抓窗口 | 会（同上） | 需要 | 一致；rectFallback 时多出窗口外背景 |
| `page render` | app 内部把页面排版后 `cacheDisplay` 画成 PNG | 不会（不建可见窗口、不抢前台） | 不需要 | 缺窗口装饰与玻璃模糊，见文末边界表 |

三者都作用于**已经在运行的进程**：不重启、不退出、不读环境变量、不改用户偏好。`render` 不是「退回探针」的降级路线，而是在真进程里离屏——不 exit、不改偏好、出真页面 + 真实数据。

## 命令表

```bash
nmcli page list                                                       # 目标清单 + 每个目标能否离屏
nmcli page open clipboard                                             # 只打开，不产出文件
nmcli page shot --out /tmp/clip.png --target clipboard                # 真窗口 + screencapture
nmcli page shot --out /tmp/now.png                                    # 默认 target=current：只截当前已可见页面
nmcli page render --out /tmp/token.png --target menu.token            # 离屏出图（默认 target=menu）
nmcli page render --out /tmp/capture.png --target settings.capture --scale 1 --appearance light
```

`page list` 第一行是注释，表头 `target / render / page`，脚本按第 2 列（`yes` / `-`）筛可用目标。

## 选项

| 选项 | shot | render | 含义 |
|------|------|--------|------|
| `--out <file>` | 必填 | 必填 | PNG 落盘路径；目录不存在会自动建。`render` 下相对路径由 nmcli 先转成绝对路径再投给 app（两个进程工作目录不同），输出行打印的也是这份绝对路径 |
| `--target <target>` | 缺省 `current` | 缺省 `menu` | 目标页面，见下节 |
| `--scale <1\|2>` | — | 缺省 2 | 像素倍率；取其它值直接报错，不静默降级 |
| `--appearance <light\|dark>` | — | 缺省跟随系统（输出写 `auto`） | 离屏强制外观；大小写不敏感，空串等价未指定 |
| `--timeout <ms>` | 缺省 5000 | 缺省 5000 | 等 app 回执的上限；`render` 多一次排版 + 编码 + 落盘，页面大时可放宽 |

## 目标

| target | 页面 | render |
|--------|------|--------|
| `current` | 不切换，直接输出当前最上层可见窗口 | ✗（用 `page shot`） |
| `clipboard` | 屏幕底部的剪贴板历史浮层 | ✗（用 `page shot`） |
| `menu` | 菜单面板（保持运行中面板的当前分页） | ✓ |
| `menu.network` / `.transfer` / `.credits` / `.token` / `.system` | 菜单面板指定分页 | ✓ |
| `settings` | 统一设置窗口；render 下落 `general`（每次新建临时窗口，不读你手上那扇窗的分类） | ✓ |
| `settings.<分类>` | `general` / `appearance` / `providers` / `clipboard` / `capture` / `transfer` / `notifications` / `token` / `permissions` / `system` / `about` | ✓ |

带点的 id 必须命中白名单：`menu.nope` 直接报错，不退化成「保持当前分页」——否则出一张看着正常、其实是别页的图，拿它当基线后面所有对比都作废。`current` 与 `clipboard` 不支持离屏的原因不同：前者本身就是「用户眼前那个窗口」，没有可离屏的页面语义；后者取值（可见性判定、贴底定位、卡片窗口化）都挂在真实 NSPanel 上，宁可报错也不出一张「看着像但不是」的图。

## 输出行

成功时 stdout 只有一行：`<路径> <宽>x<高> <字节>B [render <倍率>x/<外观>]`

```
/tmp/nm-token.png 640x1040 259080B [render 2x/auto]
```

- 路径是**绝对路径**：同一份既投给 app 也打印在这里，脚本直接从这一列取输出位置
- 倍率与外观在方括号里：`2x/auto` = 2 倍图 + 跟随系统；`1x/light` / `1x/dark` 是显式档
- 宽高是**像素数** = 点尺寸 × 倍率。菜单面板宽 320pt、高度按当前页内容算并夹在 180…520pt（实测 286～520pt）；设置页恒 760×540pt，2x 即 1520×1080
- `shot` 仍是 `[<mode>]`，mode 为 `window` 或 `rectFallback`（后者追加 `(via rect fallback)`）；`render` 没有 mode 概念

失败时不打印这一行，错误打到 stderr 并 exit 1：目标不支持离屏 / 未知页面 / 倍率外观非法 / 缺 `--out` / app 侧失败，都各自给明确文案。**只有「app 没在跑 / 包太旧不认这条命令」才落成超时文案**（`错误：等回执超时（5000ms）…`）。

## 链路

- **shot**：nmcli 投分布式通知 `com.bsfeng.yilan.cli.page` → app 侧 `CLIPageBridge` 打开页面并算出 windowNumber → 回执 → nmcli 等窗口尺寸连续两次采样一致（面板有开合动画）→ `screencapture -l<id>`
- **render**：同一条通知带 `action=render` 与 `output/scale/appearance` → app 把 userInfo 收成纯值 `CLIPageCommand` → 跳主线程三路分派（open / shot / render），render 直接进 `OffscreenPageRenderer`，**不经过任何打开页面的路径** → 逐块 `cacheDisplay` 拼 PNG 落盘 → 回执带 `pixelWidth/pixelHeight/bytes/scale`，失败带 `error` → nmcli 打印输出行
- **render 的两个画布**：菜单面板复用运行中的真 `MenuPanelView`（走真实切页路径，顺带装配该页、挂首屏数据；`refreshForEvidence` 只推 app 手里已有的数据，不发网络请求、不读库排队；按真实宽度与自然高排两次版）；设置页每次用组合根同一份工厂闭包临时造窗，按「侧栏 + 当前页可见部分」两块拼成整张，排完立刻关闭——用户手上的窗口一个像素都不动
- render 全程不调 `screencapture`、不 `orderFront` 任何窗口，**因此不需要屏幕录制权限**

## 限制与已知行为

**三个动作都适用**

- **目标 app 必须在运行**：nmcli 从不替你启动实例（两份实例会争同一个数据库与全局热键）
- **只输出 UI，不输出数据**：要断言数值口径请用 TestRunner 的纯函数测试
- **同名多实例按运行中列表的第一个命中**：`page` 子命令没有 `--app`，多开时先关到只剩一个

**shot 专属**

- 需要屏幕录制权限（由发起 nmcli 的终端持有）
- 菜单面板可能走 `rectFallback`：`screencapture -l` 对 layer=25 的 popover 实测会失败
- 截图前静置 500ms（`PageCommand.shot`）：窗口尺寸稳定 ≠ 画面对齐，进场动效（淡入 + 位移 + 卡片错峰）在尺寸定下来的第一帧还没跑完，此时拍到的是半透明卡片。要更快出图用 `nmcli shot --window <id>` 自己控时机

**render 专属边界（读完图再判断，别当它和真机一致）**

| 边界 | 读图时怎么判断 |
|------|----------------|
| 玻璃材质的模糊由窗口服务器合成，离屏只剩近似底色 | 不用 render 图判模糊强弱、材质深浅；材质结论看 `page shot` + 结构自证 |
| 没有 popover 的阴影 / 圆角 / 顶部 beak（系统窗口负责） | 与 `page shot` 差「一圈」是预期；像素差时先裁掉边缘 |
| `NSSwitch` 的 on/off 在位图里不可辨 | 判开关状态配文本（副标题 / 偏好真值），或改用 `page shot` |
| 图上是执行这一刻 app 手里的真实数据 | 含时钟 / 速率的页不能逐像素对比 |
| 设置页按窗口可见高度出图（540pt） | 超一屏要滚动才看得到，不是「整页长图」 |
| 自绘位图走 `DrawnUnflip` 翻正，与真实窗口同一路径 | 整张图颠倒时先查渲染器而不是产品绘制 |
| 不播进场动效，直接把起始态拍到终态 | 出图即静止态；但也不能用它验收动效 |
| `menu.<分页>` 走真实切页路径 | 渲染期间会切过去，**结束后自动切回你原本停留的分页**，可当只读用 |

## 加新目标 / 读旧文档

加一类新窗口时的改动清单（目标枚举、白名单表、能力位、分派、画布、测试）见 [扩展点清单](扩展点清单.md) 第 6 节；本文只维护目标表与选项表。

历史文档里出现的 `NM_*` 探针（`NM_SNAPSHOT_*` / `NM_SHOW_PANEL` / `NM_EVIDENCE_*` / `NM_PANEL_PIN_*` / `NM_SNIP_*` / `NM_DRAWN_*` / `NM_TOKEN_*` / `NM_WATCHDOG_*` / `NM_UPDATE_*`）**已全部删除**，今天设这些环境变量没有任何反应，新代码一律走 `nmcli page`。

旧的 `NM_SNAPSHOT_FREEZE`（冻结时钟 + 固定 fixture 做逐像素回归）也随探针移除。`page render` 给了它当年的基座（真实页面 + 固定尺寸 + 固定外观 + 固定倍率），但**没有**冻结时钟与 fixture：图上数据是执行这一刻的真值，含时钟或速率的页两次渲染必然不同。逐像素对比只适用于「结构稳定、数据不动」的页，且要先接受玻璃近似色与缺失的窗口装饰；真要回归数值口径，仍优先写 TestRunner 的纯函数断言。
