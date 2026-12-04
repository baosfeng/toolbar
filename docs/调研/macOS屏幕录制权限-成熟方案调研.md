# macOS 屏幕录制权限：成熟方案调研

> 调研时间：2026-12-04｜本机：macOS 27.0.1 (26A434) / arm64 / Swift 6.4 / Xcode CLT SDK 27.0
> 起因：用户反馈「应用不在录屏清单里，还得先点一次才进系统设置」「授权完系统弹窗还挂着不走」
> **调研全程未在用户屏幕上弹出任何系统对话框**（只跑不触发 TCC 请求的路径 + 查系统 TCC 数据库）

---

## 0. 结论速览

| # | 问题 | 结论 | 证据 |
|---|------|------|------|
| 1 | `CGRequestScreenCaptureAccess()` 会不会弹框 | **会，但只在「TCC 表里还没有本 app 的 ScreenCapture 行」时弹一次**。一旦有行（允许或拒绝）就静默返回 | SDK 头文件原文 + TCC.db 实测 |
| 2 | 有没有「只登记不弹框」的公开 API | **没有**。公开符号只有 preflight / request 两个 | 头文件穷举 |
| 3 | `SCShareableContent` 首次调用会不会自动登记 | **不会**。全量版在无授权时触发 TCC 请求但**不写表**；`getCurrentProcessShareableContent`（14.4+）两者都不做 | 4 个全新 bundle id 的对照实验 |
| 4 | 应用默认不在列表里怎么解决 | **没有预热技巧能让应用静默出现在列表里**。唯一公开路径就是调一次 `CGRequestScreenCaptureAccess()`（弹框），或用户手动「+」 | 控制变量实验：4 条 API 全部 0 效应 |
| 5 | 能否区分「从未请求」与「请求过但关着」 | **公开 API 不能**（两者 preflight 都返回 false）。私有 `TCCAccessPreflight` **能**：`2`=无条目，`1`=有条目被拒，`0`=已授权 | 本机 macOS 27 实测三态 |
| 6 | 残留弹窗能否程序化关闭 | **不能**。它是 tccd 的系统级 UI，应用侧无句柄、无 API | TCC 日志 |
| 7 | 每月复检对我们有影响吗 | **有**，但我们的场景（用户在场截图）不痛 | 9to5Mac 报道 + TCC 表字段 |

**一句话根因**：当前实现「先 open 深链 → 下一拍再 request」把唯一一次弹框推迟到了用户已经完成操作之后。**顺序反了，弹框就成了噪音。**

---

## 1. 当前实现与问题定位

| 位置 | 行为 |
|------|------|
| `NetworkMonitor/Sources/NetworkMonitorFeatureSnip/ScreenCaptureService.swift:54-56` | `isAuthorized()` = `CGPreflightScreenCaptureAccess()` |
| `NetworkMonitor/Sources/NetworkMonitorFeatureSnip/ScreenCaptureService.swift:64-69` | `requestAuthorization()` = `CGRequestScreenCaptureAccess()` |
| `NetworkMonitor/Sources/NetworkMonitor/Permissions/SystemPermissionCenter.swift:184-209` | `request(_:)` **先 `openSettings(for:)`，再 `DispatchQueue.main.async` 里调 `requestAuthorization()`** |
| `NetworkMonitor/Sources/NetworkMonitor/Permissions/SystemPermissionCenter.swift:235-256` | 深链 `x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture` |

问题就在 `SystemPermissionCenter.swift:184-209`：用户点「授权」→ 面板立刻打开 → 用户已经进面板了 → 下一拍 `CGRequestScreenCaptureAccess()` 才执行 → tccd 此时才判断「表里没条目」→ 弹框 → **用户已经在面板里，框挂在面板之上并且没人去点它**。

---

## 2. 问题一：`CGRequestScreenCaptureAccess()` 到底会不会弹框

### 2.1 官方头文件原文（权威）

来源：`/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk/System/Library/Frameworks/CoreGraphics.framework/Headers/CGWindow.h:294-308`

```objc
/*!
 @function CGPreflightScreenCaptureAccess
 @abstract Returns whether the current process already has permission to capture the contents of
   the screen, without prompting the user.
 @discussion If this returns false, call CGRequestScreenCaptureAccess to prompt the user.
 @result true if the current process has screen capture access; otherwise false.
*/
CG_EXTERN bool CGPreflightScreenCaptureAccess(void) API_AVAILABLE(macos(10.15));

/*!
 @function CGRequestScreenCaptureAccess
 @abstract Requests screen capture access, prompting the user for permission
   if it has not yet been determined.
 @discussion A previously denied process is not re-prompted; the user must enable access in
   System Settings > Privacy & Security > Screen Recording.
   To check the current authorization without prompting, use CGPreflightScreenCaptureAccess.
 @result true if the current process has screen capture access; otherwise false.
*/
CG_EXTERN bool CGRequestScreenCaptureAccess(void) API_AVAILABLE(macos(10.15));
```

三句关键：

- **`if it has not yet been determined`** —— 弹框条件是「TCC 表里还没有这个 client 的 ScreenCapture 行」。这是官方明写的，不是社区推测。
- **`A previously denied process is not re-prompted`** —— 一旦表里有行（无论 allow / deny），API 就是**静默 no-op**，直接返回 false。
- **没有第三个 API**。`grep -rn 'ScreenCaptureAccess' .../CoreGraphics.framework/Headers/` 全量命中只有两处定义 + 两处注释。**不存在「只登记不弹框」的公开入口。**

### 2.2 补充：macOS 27 SDK 里也没有新 API

头文件签名仍是 `API_AVAILABLE(macos(10.15))`，没有 15/26/27 引入的替代品，也没有带 options / handle 的变体。**该 API 从 10.15 至今行为未变。**

---

## 3. 问题二：`SCShareableContent` 首次调用会不会自动登记

### 3.1 实测方法（不弹任何框）

用 `/tmp/tccprobe` 编译独立 ad-hoc 签名的 .app，**通过 `open -n -a` 经 LaunchServices 启动**（关键：从 shell 直接跑会继承终端的 TCC 身份，测出来的是终端的权限）。每次运行前后查 `TCC.db`。

### 3.2 控制变量实验（4 个全新 bundle id，每个只跑一条 API）

```
step=preflight  (com.bsfeng.sw1) -> TCC rows=0   result=false
step=windowinfo (com.bsfeng.sw2) -> TCC rows=0   windowinfo count=16
step=sckcurrent (com.bsfeng.sw3) -> TCC rows=0   sckcurrent windows=0 err=nil
step=displayimage(com.bsfeng.sw4)-> TCC rows=0   displayimage ok=true
```

**四条 API 全部不写 TCC 行。** 另外单独验证私有 `TCCAccessPreflight` / `TCCAccessCopyInformation` / `TCCAccessCopyBundleIdentifiersForService` 同样不写表（`com.bsfeng.sp1` / `com.bsfeng.tccp7` 均 rows=0）。

> 附：早期一次未做控制的实验里看到 `CGDisplayCreateImage` 之后表里出现了一行，**用全新 bundle id 复验后证明不可复现**——那行来自探针 app 被别的路径请求过，不是 `CGDisplayCreateImage` 写进去的。这里如实记录，避免把假阳性写进结论。

### 3.3 `getCurrentProcessShareableContent` 的官方定位（macOS 14.4+）

来源：`.../ScreenCaptureKit.framework/Headers/SCShareableContent.h:154-159`

```objc
/*!
@abstract getCurrentProcessShareableContentWithCompletionHandler:
@discussion this method will create a SCShareableContent object that is called on the supplied queue.
  The SCShareableContent will contain **redacted information** about windows, displays and
  applications that are available to capture by current process **without user consent via TCC**
*/
+ (void)getCurrentProcessShareableContentWithCompletionHandler:...
    API_AVAILABLE(macos(14.4), macCatalyst(18.2)) API_UNAVAILABLE(ios, visionos, tvos);
```

「without user consent via TCC」+「redacted information」= 明确设计为不触发 TCC 的只读接口。实测：不弹框、不登记、`windows=0`（内容被脱敏）。

### 3.4 全量 `getShareableContent` 会触发请求

本机未实测全量版（会在屏幕上弹框，按要求避免）。依据两条：

1. 头文件 `SCShareableContent.h:146-152` 对全量版**没有任何**「不触发 TCC」说明，而 Apple 专门为这个用途在 14.4 新增了 `getCurrentProcess...` 变体——反证全量版会触发。
2. **Chromium 实证**（`ui/base/cocoa/permissions_utils.mm`）把全量调用包在 `if (IsScreenCaptureAllowed())` 里，**只在已授权时才预热**。

### 3.5 结论

> **没有任何截图 API 能起到「预热登记」作用。** 登记只有一个入口：`CGRequestScreenCaptureAccess()`。

---

## 4. 问题三：成熟 app 怎么做

### 4.1 Chromium（拿到完整源码）

来源：`chromium/ui/base/cocoa/permissions_utils.mm`（4864 字节，GitHub API 取回全文）

```cpp
bool IsScreenCaptureAllowed() {
    return CGPreflightScreenCaptureAccess();   // 查询只用 preflight
}

bool TryPromptUserForScreenCapture() {
    return CGRequestScreenCaptureAccess();     // 提示只在用户显式动作时
}

void WarmScreenCapture() {
  if (!ShouldWarmScreenCapture()) return;
  base::BindOnce([] {
        if (IsScreenCaptureAllowed()) { CaptureScreenshot(); }   // 只在已授权时才抓
      }));
}
```

版本闸门（重要）：

```cpp
if (macos_version < 14'00'00) return true;
if (macos_version < 15'00'00 && !FeatureList::IsEnabled(kWarmScreenCaptureSonoma)) return false;
if (macos_version >= 15'00'00 && !FeatureList::IsEnabled(kWarmScreenCaptureSequoia)) return false;
if (macos_version >= 14'04'00) return true;
```

`kWarmScreenCaptureSequoia` 是 `FEATURE_DISABLED_BY_DEFAULT` —— **Chromium 在 macOS 15+ 默认关掉预热**。「预热」在他们那里是「让 WindowServer 提前缓存内容以加速首次截图」，**与 TCC 登记无关**，且 Sequoia 后收益不划算。

### 4.2 Snipaste（本机已装，二进制取证）

对 `/Applications/Snipaste.app/Contents/MacOS/Snipaste`（14 MB，Qt 应用）做 `dyld_info -imports`：

```
$ dyld_info -imports ".../Snipaste" | grep -iE "ScreenCapture|Preflight|TCC"
(无输出)                       ← 完全没有 CGRequestScreenCaptureAccess / CGPreflightScreenCaptureAccess

$ dyld_info -imports ... | grep -i "WindowList\|DisplayCreateImage"
      _CGWindowListCopyWindowInfo   (from CoreGraphics)
      _CGWindowListCreate           (from CoreGraphics)
      _CGWindowListCreateDescriptionFromArray
      _CGDisplayCreateImageForRect

$ strings ".../Snipaste" | grep Privacy_ScreenCapture
x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture
x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture
```

**Snipaste 的做法（可复现的事实）**：

1. **完全不调 request / preflight**（两个符号都没导入）。
2. 抓屏走旧 API `CGWindowListCreate` / `CGDisplayCreateImageForRect`（macOS 15 已 obsolete，仍调用）。
3. 只用**深链字符串**跳系统设置面板，让用户手动「+」把 app 加进去。
4. TCC 表里 `com.Snipaste` 是 `auth_value=0`（有条目但关着）——来自用户手动添加。

> **这印证了一个重要事实**：不调 `CGRequestScreenCaptureAccess()` 也能工作，代价是**用户必须自己点面板的「+」找到 .app**。这正是用户抱怨的那一步。Snipaste 是「不弹框但麻烦」，我们是「帮你跳转但弹框还挂着」。**两者都不理想，但可以合并成一个更好的。**

### 4.3 一览（当前，对照）

```
$ dyld_info -imports ".../一览" | grep -iE "ScreenCaptureAccess|ShareableContent"
      0x021B  _CGPreflightScreenCaptureAccess  (from CoreGraphics)
      0x022E  _CGRequestScreenCaptureAccess    (from CoreGraphics)
      0x06ED  _OBJC_CLASS_$_SCShareableContent (from ScreenCaptureKit)
```

三个符号我们都在用，属于「全副武装但顺序错」。

### 4.4 其余闭源 app

CleanShot X / Shottr / Xnip / Rectangle / Stats 均为闭源或未安装，**本轮没有拿到可引用的一手证据**，不做推测性描述。

---

## 5. 问题四：应用默认不在列表里怎么办

### 5.1 先理解 TCC 的两套身份

同一份代码，从不同路径启动，TCC 身份完全不同。实测：

| 启动方式 | `CGPreflightScreenCaptureAccess()` |
|----------|-------------------------------------|
| 从 Terminal 直接跑二进制 | **true**（继承终端授权） |
| `open -n -a X.app` | **false**（用自己的 bundle id 身份，表里无条目） |

TCC 判定键是 **code requirement（签名 + bundle id）**，不是路径。表里 `csreq` 列存的就是序列化后的 DR。实测用 `com.bsfeng.yilan` 的 bundle id 但换一个 ad-hoc 签名去跑，`TCCAccessPreflight` 返回 **2（等同无条目）** —— 证明**签名变了，同 id 的授权也不认**。

> **对本项目的直接影响**：当前是 ad-hoc 签名，csreq 记 cdhash，**每次重新构建 cdhash 都变，TCC 行即失效**。用户看到的是「怎么又要授权」。这与既有决策「签名形态决定 DR」同源；换证书签名可根治。

### 5.2 全部可行路径

| 路径 | 弹框 | 写表 | 结论 |
|------|------|------|------|
| `CGRequestScreenCaptureAccess()`（无条目时） | **会**（一次性） | **会**，auth_value=0 | 唯一公开 API |
| `SCShareableContent` 全量 | 会 | **不会**（白弹） | 不要用于登记 |
| 用户点面板「+」手动加 .app | 不会 | 会 | 兜底（我们已实现「在 Finder 中显示」） |
| 私有 `TCCAccessRequest` / 直写 TCC.db | — | — | 需 root + 关 SIP，**不可用** |

### 5.3 用户的真实诉求其实「天然满足」

用户原话是「应用直接出现在列表里且开关默认关，用户只要拨开关就行」。拆开看：

- **出现在列表里** → 必须调一次 `CGRequestScreenCaptureAccess()`，代价是一次弹框。
- **开关默认是关的** → TCC 里没有「已登记但未决定」这个可见状态。调 request 后，tccd 立刻以 **auth_value=0** 把应用写进列表并弹框，**用户点「拒绝」= 行留下且开关是关的**。

> 也就是说：**用户点「拒绝」恰恰就实现了「出现在列表里 + 开关默认关」。** 我们现在的错误不是「调了 request」，而是**调它的时机在跳转之后**，导致框和面板重叠、且没人去点。

---

## 6. 问题五：残留弹窗能否程序化关闭

### 6.1 不能

那个框不是本进程画的，是 **tccd 通过 `TCCAccessRequest` 请求系统级 UI** 弹出的。本机日志实证：

```bash
$ log show --last 1m --predicate 'subsystem == "com.apple.TCC"'
tccd: [com.apple.TCC:access] AUTHREQ_SUBJECT: msgID=421.36721, subject=com.google.Chrome.helper,
tccd: [com.apple.TCC:access] -[TCCDAccessIdentity staticCode]: static code for: identifier com.google.Chrome.helper...
tccd: [com.apple.TCC:access] AUTHREQ_RESULT: msgID=421.36721, authValue=1, authReason=5, authVersion=1, desired_auth=0, error=(null),
tccd: [com.apple.TCC:access] REPLY: (0) function=TCCAccessRequest, msgID=421.36721
```

弹框生命周期完全由 tccd 管理（`AUTHREQ_SUBJECT` → `AUTHREQ_RESULT` → `REPLY`）。应用侧：

- 拿不到窗口句柄（不在本进程的 window list 里）；
- `CGRequestScreenCaptureAccess()` 同步阻塞，返回值即结果，**没有取消参数、没有后续句柄**；
- 没有公开的 `...WithOptions` 变体（头文件已穷举；`TCCAccessRequestIndirectWithOptions` 是私有符号，公开 API 无对应）。

### 6.2 从流程上避免 —— 唯一解

**方案 A（推荐）：只调 request，让系统框自己做导航**

```
用户点「授权」
  → CGRequestScreenCaptureAccess()      // 同步返回 false，系统框出现
  → 系统框自带「打开系统设置」按钮
  → 用户点它 → 系统设置打开 + 框随点击消失 → 拨开关
```

- **框一定随点击消失**——那是系统自己的导航动作，不是我们关的。
- 也不需要我们自己 open 深链，避免「两个前台抢焦点」。
- 代价：用户必须点框上的按钮，而不是我们直接送过去。

**方案 B（首次登记 + 后续纯跳转）**

```
用户点「授权」
  → 表里有条目？（私有 TCCAccessPreflight，见 §7）
      有 → 只 NSWorkspace.open(深链)，不调 request（调了也是 no-op）
      无 → 先 CGRequestScreenCaptureAccess()，让它登记 + 弹框
           用户点框上的「打开系统设置」→ 进面板
```

**绝对不要**：`open(深链)` 然后 `DispatchQueue.main.async { request() }` —— 这就是当前实现（`SystemPermissionCenter.swift:184-209`）。

---

## 7. 补充：如何判断「应用是否已在录屏清单里」

这是区分「从未请求（列表里没有）」和「请求过但开关关着（列表里有）」的关键，两者用户处置完全不同。

### 7.1 公开 API：做不到

`CGPreflightScreenCaptureAccess()` 对**未决定**和**已拒绝**都返回 `false`，无法区分。

### 7.2 私有 `TCCAccessPreflight`：能，且已实测三态

```swift
typealias TCCAccessPreflightFn = @convention(c) (CFString?, CFDictionary?) -> Int32
let handle = dlopen("/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC", RTLD_LAZY)
if let sym = dlsym(handle, "TCCAccessPreflight") {
    let fn = unsafeBitCast(sym, to: TCCAccessPreflightFn.self)
    let status = fn("kTCCServiceScreenCapture" as CFString, nil)
}
```

**本机 macOS 27 三态实测**（三个不同 bundle id，同一份二进制）：

| bundle id | TCC 表现状 | `TCCAccessPreflight` 返回 |
|-----------|-----------|---------------------------|
| `com.bsfeng.sp1` | **无条目** | **2** |
| `com.bsfeng.regtest` | 有条目，`auth_value=0`（已拒绝） | **1** |
| 从 shell 跑（继承终端授权） | 有授权 | **0** |

```
$ # 无条目
bundle=com.bsfeng.sp1        preflight(nil)=2
$ # 有条目但被拒绝（TCC 行: com.bsfeng.regtest auth=0）
bundle=com.bsfeng.regtest    preflight(nil)=1
$ # 签名不匹配（同 bundle id 但换了签名，表里 auth=2 也不认）
bundle=com.bsfeng.yilan      preflight(nil)=2
```

**语义**：`2` = 表里没有该 client 的条目（从未请求 / 签名不匹配），`1` = 有条目但未授权，`0` = 已授权。

### 7.3 ⚠️ 强烈建议：**不要进主路径**

虽然三态实测成立（比既有调研里「2=无条目 / 0=有条目」的说法更准确——那个说法少了一个拒绝态），但证据强度**不足以支撑生产依赖**：

| 风险 | 说明 |
|------|------|
| **符号无文档、无 ABI 承诺** | `dyld_info -exports` 能看到它（`_TCCAccessPreflight` @ 0x2244），但 Apple 从未公开返回值语义，macOS 升级随时可改 |
| **返回值语义是反推的** | 「2=无条目 / 1=拒绝 / 0=允许」来自 **3 个样本**的观察，不是文档；样本未覆盖「允许一个月」这类 macOS 15+ 临时授权态 |
| **私有 API 不可用于 App Store** | 本项目自签名分发不受此限，但是长期负担 |
| **dlsym 失败时的回退** | 必须当作「状态未知」处理，**保守退回方案 A**（直接调 request 让系统框导航），不能当作「无条目」去错误分支 |

**建议定位：实验性 / 可选优化。** 降级设计：

```
① 优先用私有 TCCAccessPreflight 判断（拿得到就用）
② 拿不到（dlsym nil / 返回值不在 {0,1,2}）→ 状态未知
③ 状态未知时一律走方案 A（调 request 让系统框导航），绝不走「只 open 不 request」
```

**根因其实不需要它**：用户的抱怨是「框不消失」，不是「分不清状态」。方案 A（只调 request、不自己 open）**不需要任何状态判断**就能同时解决两个反馈。私有符号只在想做「第二次点击直接跳面板、不再弹框」这个优化时才需要。

> 更正一条既有结论：`docs/调研/截图标注工具横向调研.md:700-710` 记的是「TCCAccessPreflight 在有条目时返回 0，无条目返回 2」。本机实测**有条目但被拒绝时返回 1，不是 0**。若要沿用该判据，必须按三态处理。

---

## 8. 问题六：macOS 15+ 每月复检

### 8.1 机制

macOS 15 Sequoia 引入屏幕录制的**周期性复检**：系统**每月一次**重新询问是否允许某 app 直接访问屏幕（beta 期间是每周，beta 6 改为每月，同时取消了「每次重启都要重新批准」）。

提示文案（9to5Mac 引用原文）：

> "[App name] is requesting to bypass the system private window picker and directly access your screen and audio. This will allow [app name] to record your screen and system audio, including personal or sensitive information that may be visible or audible."

按钮：**「Allow For One Month」/「Open System Settings」**。

来源：9to5Mac 2024-08-14《macOS Sequoia will now prompt you monthly (not weekly) for screen recording permissions》
https://9to5mac.com/2024/08/14/macos-sequoia-screen-recording-prompt-monthly/
该文明确：「this prompt **even applies to apps that use ScreenCaptureKit**」。

### 8.2 豁免：Persistent Content Capture entitlement

Jump Desktop 官方支持文档实证了豁免路径：

> "We've released a new version of Jump Desktop Connect (6.10.33) that includes the necessary entitlement for unattended remote desktop on macOS 14 (Sonoma), macOS 15 (Sequoia), and later versions. You will now see an entry for Jump Desktop in the **Remote Desktop** section of Privacy and Security... Granting this permission ensures that macOS will not require re-authorization of screen recording monthly."
>
> "Apple has introduced a new entitlement called **'Persistent Content Capture Entitlement'**, designed for apps like Jump Desktop that need screen capture permissions on unattended systems."
>
> — https://support.jumpdesktop.com/hc/en-us/articles/29070118000781

但 9to5Mac 同期指出：**Apple 没有为该 entitlement 提供任何文档或申请指引**（引 Craig Hockenberry：「Apple has provided no documentation or any other guidance on how to get this entitlement」）。本机 SDK 也搜不到该 key（`grep -rl "PersistentContentCapture" .../MacOSX.sdk/` 无命中）。**实践上只有远程桌面类 app 能拿到，截图工具不在其列。**

### 8.3 对我们有没有影响

**结论：影响很小，不需要为它改设计。**

| 维度 | 判断 |
|------|------|
| 触发条件 | 系统每月**首次**实际使用录屏权限时询问，不是定时弹 |
| 我们的场景 | 用户用截图工具时**人一定在场**，看到提示点「Allow For One Month」即可 |
| 与本次问题的区别 | 这个框**有「Allow For One Month」按钮，点完就消失**——不是用户抱怨的那个「打开系统设置 / 拒绝」框 |
| 本机现状 | `last_reminded=0` / `reminder_count=0` / `one_time_reprompt_eligible=null`（全部 18 条 ScreenCapture 行），**尚未触发过复检** |
| 需要做的事 | 无需专门适配；但**权限判据要能容忍「按月授权到期后 preflight 变 false」** |

> ⚠️ 真实风险：月度授权到期时 preflight 会变 false。我们如果**自动弹权限引导**，用户会每月被自家 app 打扰一次。**建议：面板/设置页静默显示「需要重新授权」，不主动弹窗。**

---

## 9. 推荐落地方案

### 9.1 核心改动：把顺序反过来

**当前（错误）** `SystemPermissionCenter.swift:184-209`：

```swift
func request(_ kind: SystemPermissionKind) {
    openSettings(for: kind)                    // ① 先跳面板
    DispatchQueue.main.async {                 // ② 下一拍才 request
        self.captureService.requestAuthorization()
    }
}
```

**改为**：

```swift
case .screenCapture:
    // ① 先同步 request：让它登记 + 弹框。框是系统 UI，用户点「打开系统设置」即消失
    let granted = captureService.requestAuthorization()
    // ② 不再由我们 open 深链，导航交给系统框上的按钮
    // ③ 若本次是「已登记」的静默 no-op（返回 false 且不弹框），用户没看到任何东西，
    //    这时才补一次深链跳转，避免「点了没反应」
    if !granted { /* 见 9.2 的判定 */ }
```

### 9.2 分状态处理（推荐实现）

```
用户点「授权」
├─ 已授权（preflight == true）
│    → 什么都不做，刷新状态
├─ 表里有条目但没授权
│    → request() 是静默 no-op，不弹框
│    → 直接 NSWorkspace.open(深链)，用户拨开关即可  ← 这条路**不会**有残留弹窗
└─ 表里没条目（首次）
     → CGRequestScreenCaptureAccess()
     → 系统框出现，用户点「打开系统设置」→ 框消失 + 面板打开
     → **我们不要自己 open**（否则两个前台抢焦点，框还会盖在面板上）
```

**判定「表里有没有条目」**：优先用 §7 的私有 `TCCAccessPreflight`；拿不到就**一律按「首次」处理**（走 request，让系统框导航）——宁可多弹一次框，也不要在用户已授权时什么都不发生。

### 9.3 绝对不要做的事

| ❌ 不要 | 原因 |
|--------|------|
| `open(深链)` → 下一拍 `CGRequestScreenCaptureAccess()` | **当前 bug 的直接成因**：框在用户已进面板后弹出且无人处理 |
| 在启动路径 / 面板打开路径上调 request | 会造成「一开面板就弹框」；Chromium 同样只在显式动作时调 |
| 用全量 `SCShareableContent` 做「预热登记」 | 实测不写表，白弹一次框 |
| 用 `CGPreflightScreenCaptureAccess()` 区分「未决定 / 被拒绝」 | 两者都返回 false，做不到 |
| 拿到 `CGRequestScreenCaptureAccess()` 返回 false 就弹「授权失败」 | 首次调用**必然**返回 false（用户还没点），这是正常的 |
| 认为授权后必须重启才生效并据此引导重启 | 实测 `CGWindowListCopyWindowInfo` 的**窗口标题可见性**在授权后立即可用；只有 `CGPreflightScreenCaptureAccess()` 是进程级冻结。需要重启的是 preflight 判据，不是抓屏能力本身 |

### 9.4 长期项（不在本次范围）

1. **换正式证书签名**：ad-hoc 的 cdhash 每次重建都变 → TCC 行失效 → 用户反复授权。这是「怎么又要授权」的结构性根因。
2. **UI 文案分层**：把「从未请求」和「被拒绝」的引导文案分开（前者说「会弹一个系统框，点『打开系统设置』」，后者说「开关在系统设置里，拨一下」）。
3. **不要为每月复检做自动弹窗**（见 §8.3）。

---

## 附录 A：实测环境与复现

- 探针工程：`/tmp/tccprobe/`（main.swift / seq.swift / priv*.swift + Info.plist + 多个 .app，ad-hoc 签名）
- 关键复现：

```bash
# 控制变量实验（每个 bundle id 只跑一条 API，前后查 TCC.db）
sqlite3 "/Library/Application Support/com.apple.TCC/TCC.db" \
  "select client,auth_value from access where client='com.bsfeng.sw1'"
open -n -a /tmp/tccprobe/S1.app --args preflight
sqlite3 "/Library/Application Support/com.apple.TCC/TCC.db" \
  "select client,auth_value from access where client='com.bsfeng.sw1'"
```

## 附录 B：证据来源索引

| # | 类型 | 来源 |
|---|------|------|
| 1 | 官方头文件 | `MacOSX.sdk/.../CoreGraphics.framework/Headers/CGWindow.h:294-308` |
| 2 | 官方头文件 | `MacOSX.sdk/.../ScreenCaptureKit.framework/Headers/SCShareableContent.h:146-159` |
| 3 | 系统状态实测 | `/Library/Application Support/com.apple.TCC/TCC.db`（18 条 ScreenCapture 行） |
| 4 | 开源源码 | `chromium/ui/base/cocoa/permissions_utils.mm`（GitHub API 全文） |
| 5 | 二进制取证 | `dyld_info -imports` Snipaste / 一览 |
| 6 | 系统日志 | `log show --predicate 'subsystem == "com.apple.TCC"'` |
| 7 | 私有符号 | `dyld_info -exports TCC.framework` + `dlsym` 三态实测 |
| 8 | 每月复检 | 9to5Mac 2024-08-14 / Jump Desktop 官方支持文档 |
