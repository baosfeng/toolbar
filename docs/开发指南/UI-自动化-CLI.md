# UI 自动化 CLI（nmcli）

> **何时阅读：** 要给菜单栏 app 做程序化验收（点开面板、切页、悬停、截图、断言）时先看这里。

## 它是什么

本仓自研的 UI 自动化命令行（target 与产物都叫 `nmcli`），只依赖系统框架（AppKit / ApplicationServices / CoreGraphics / ImageIO），零第三方依赖。

菜单栏 app 没法用常规手段验收：它是 `LSUIElement`，没有可切换主窗口；交互面板是 `.nonactivatingPanel`，**不在 AX 的 `AXWindows` 里**，只有 `CGWindowListCopyWindowInfo(.optionAll)` 能拿到 id / layer / alpha / bounds；状态项 x 还随速率文字宽度实时变化，写死坐标必然失效。

## 与 cua 的边界

| 维度 | nmcli | cua |
|------|-------|-----|
| 目标进程 | `NSWorkspace.runningApplications` 按 pid 直连，**从不新起实例** | `getApp(一览)` 每次调用都可能再拉起一个实例（实测一次搞出 9 个进程） |
| 面板窗口 | `CGWindowListCopyWindowInfo`，能拿到 layer 25 的 `NSPanel` | 走 AX 窗口树，拿不到非激活面板 |
| 用途 | 可重复、可脚本化、可进 CI 的验收 | 人工临时观察 |

验收菜单栏 app 用 nmcli；需要「看一眼屏幕」才用 cua，且不对菜单栏 app 调 `getApp`。

## 权限

| 能力 | 授权 | 授权对象 |
|------|------|---------|
| 读 AX 树 / 命中测试 / `AXPress` | 辅助功能 | 发起 nmcli 的终端（或父进程链上被授权的 app） |
| 截图 / `CGWindowList` 读窗口 | 屏幕录制 | 同上 |
| 合成鼠标 / 键盘事件 | 输入监控（可只授辅助功能） | 同上 |

子进程继承父进程的 TCC 授权，终端授权过即可直接用。自检：

```bash
nmcli ax 一览 --depth 2        # 有输出 = 辅助功能就绪
nmcli shot --out /tmp/t.png    # 打印像素尺寸 = 屏幕录制就绪
```

授权改动在进程启动时读取，改完要重启终端进程。

## 命令表

```text
nmcli apps                                          运行中的 app（pid / bundleId / 名字 / 窗口数）
nmcli windows <app> [--layer N]                     窗口列表（含 NSPanel；CGWindowList 口径）
nmcli ax <app> [--depth N] [--max-nodes N]          dump AX 树（role / title / desc / bounds / actions）
nmcli at <x> <y>                                    坐标命中测试：该点最上层 AX 元素
nmcli find <app> [--role R] [--title T] [--desc D] [--value V] [--index N]
nmcli click <app> [--role R] [--title T] [--desc D] [--index N]
nmcli click-at <x> <y>                              裸坐标点击
nmcli hover <x> <y> [--hold 450]                    移动光标并保持 N 毫秒
nmcli scroll <x> <y> [--dy 40] [--dx 0] [--ticks 8] 在坐标处合成滚轮（验收滚动手感）
nmcli type <text>                                   键入文本
nmcli key <combo> [--app <app>]                     如 cmd+w / esc / enter / opt+cmd+v
nmcli shot --out <file> [--window <id>] [--rect x,y,w,h] [--app <app> --layer N]
nmcli wait <ms>
nmcli wait-window <app> --layer 25 --timeout 2000 [--gone]
nmcli menubar <app>                                 菜单栏状态项（title / 实时 bounds / actions）
nmcli run "<step>; <step>; …"                       一串步骤跑完
nmcli scenario panel-tour --out-dir <dir>           预置剧本：面板巡览全套证据
```

`<app>` 接受 pid / bundleId / 本地化名 / 可执行名，**只匹配运行中进程**，匹配不到直接报错，不会替你启动。

- **点击口径**：`click` 优先级是 **AXPress → 坐标中心**。菜单栏状态项能接受 `kAXPressAction` 并真的打开面板；自绘元素往往没有 `AXPress`，这时才按它上报的 bounds 中心点。输出里写清走的是哪条路。
- **截图口径**：`shot` 默认 `screencapture -l<windowid>`；对拿不到图窗的窗口自动回退到 CGWindowList 现查 bounds 的矩形截图，并标 `[rectFallback]`——矩形口径会多截到阴影外的背景。

## 场景预设

```bash
nmcli scenario panel-tour --out-dir /tmp/nmcli-verify/
```

一条命令依次完成：幂等开面板 → 5 个 tab 各截一张 → 系统页 CPU 卡二级详情 → 返回 → 分页条核对（5 段、无「剪贴板」段）→ 关面板 → 开设置窗口 → 「关于」页 → 截图 → 关窗口。产物 10 张 PNG + `summary.json`（每步 ok / 耗时 / 明细 / 尺寸 / 截图 mode）。

要点：**切 tab 用坐标点击**，坐标按现查的面板 bounds 换算（左右各 25pt、纵向 35pt），段数从 AX 一级按钮现读（`visibleTabNames`）再等分——用户在设置里隐藏或重排分页后仍点得准；切页成功后校验 AX 的 `value=已选中`（网络与 Token 页高度都是 331，看高度不算数）；面板开合动画的中间态是 254×243 / 310×297，**必须等连续两次采样一致**再算坐标。

## nmcli run：把一串操作合并成一条命令

```bash
nmcli run 'set out=/tmp/nmcli-run; wait 200; click 一览 --role AXMenuBarItem --index 0; wait-window 一览 --layer 25 --timeout 2000; assert window 一览 --layer 25; shot --out $(out)/open.png --app 一览 --layer 25'
```

- 步骤以分号分隔，双引号内的分号不切；变量用 `set k=v` 定义、`$(k)` 插值（**用圆括号**，花括号会被 shell 提前展开成空串，shell 里请用单引号包住整串）
- 断言三种：`assert window <app> --layer 25 [--gone]` / `assert element <app> --role … --title …` / `assert pixels <a.png> vs <b.png> --max-diff 0.01`
- 每步打印 `[n] step -> ok/fail (耗时)`，**失败即停**，任一失败整体 exit 1
- 可调用的步骤：`set / wait / wait-window / assert / click / click-at / hover / scroll / type / key / shot / at / find / menubar / windows / apps`

## 已知坑（实测）

| 现象 | 原因 | 绕法 |
|------|------|------|
| `AXPress` 之后「等不到面板」 | 状态项的 AXPress 是 **toggle**，开着再按是关掉 | `openPanel` 先查现况，已可见直接复用 |
| 点了 tab 却没切页 | AX 里 tab 按钮坐标恒为脏值（y=954）；纵向取 20pt 落在高亮带外 | 坐标按面板 bounds 现查换算，纵向 35pt；切完读 `value=已选中` |
| 收起了却仍说「还在」 | 收起后系统把窗口留在列表里，标成 `onscreen=true alpha=0 1x1` | 可见性判据统一为「onscreen && alpha>0.5 && 宽高≥2」 |
| 截图报 `could not create image from window` | `screencapture -l` 对部分窗口拿不到图 | 自动回退矩形截图并标 `rectFallback` |
| 刚打开就截图，图里半张面板 | 开合动画中间态 | 等「可见性不变 + 尺寸连续两次一致」 |
| `nmcli key` 按了没反应 | 合成键盘只送给前台进程 | 加 `--app 一览`（先激活再按），或改用 `click` 走 AXPress |
| AX 里找不到面板内容 | `NSPanel` 不在 `AXWindows` 里，从 app 根不可达 | nmcli 内部在面板 bounds 上命中测试再沿父链爬到 `AXPopover`，作为额外根遍历 |
| `nmcli scroll` 没反应 | 合成滚轮三项缺一不可：设 `location`、带 phase 序列（began/changed/ended）、走全局 tap | 已固化在 `Actions.scroll`；判据是滚前滚后两次截图做像素差（AX 层看不到偏移） |

## 平台与能力限制

- 只能跑在 macOS；需要真实登录会话（锁屏 / 无头 CI 里没有窗口服务器）
- 自绘面板里没有 AX 元素的区域（tab 条、卡片行内部）只能坐标点击，坐标按版式事实换算，版式改了就跟着改 `PanelGeometry`
- 菜单面板**没有剪贴板分页**：历史只在独立的剪贴板浮层（`⌘⌥V` 唤起，另一个 `NSPanel`）里，要单独脚本覆盖
- 合成键盘能否触发 Carbon 全局热键取决于前台进程的输入上下文；实测对 `⌥⌘V` / `⌃⇧S` 没有反应，需要时用 AX 或坐标点击驱动
- 同名多实例不自动处理：`scenario` 只在 stderr 打一行警告（列出全部 pid），要精确指定就把 pid 当 `app` 传；nmcli 从不杀进程

## 相关

→ 按页面取证 / 离屏渲染：[CLI 页面输出](CLI-页面输出.md)
→ 加新目标（新窗口类型）时的改动清单：[扩展点清单](扩展点清单.md) 第 6 节
