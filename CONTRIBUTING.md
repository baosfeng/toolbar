# 贡献指南

感谢你愿意改进一览。为了让改动顺利合入，请先阅读下面几条。

## 环境要求

- macOS 14+（Apple Silicon）
- Swift 6.3 工具链（Xcode 26+ 自带）
- 只装 Command Line Tools 的机器，构建命令需追加 `--build-system native`，详见[踩坑记录](docs/踩坑/构建/swift-build-会话初始化失败.md)

## 开发流程

```bash
cd NetworkMonitor
swift run --disable-sandbox --build-system native TestRunner   # 全部测试通过
swift build --disable-sandbox --build-system native             # 无 error
```

提交前在仓库根跑两个门禁（与 CI 同一套）：

```bash
bash NetworkMonitor/Scripts/check-file-size.sh      # 单文件 500 行 / 15360 字节
bash NetworkMonitor/Scripts/check-file-families.sh  # 同族合计只降不升
```

## 提交前自查

- [ ] 测试全部通过（`🎉 所有测试通过！`）
- [ ] 编译无 error、无新增 warning
- [ ] 单文件不超过 500 行 / 15360 字节（大文件门禁）
- [ ] 提交信息为 `<type>: <中文描述>`，一次提交只做一件事
- [ ] 涉及行为变更时同步更新 `docs/` 下的文档

## 代码与文档规范

- 编码 / 提交 / 文档规范都在一处：[.agents/skills/toolbar-coding-standards/SKILL.md](.agents/skills/toolbar-coding-standards/SKILL.md)
- 文档导航：[docs/索引.md](docs/索引.md)

## 提交 PR

1. 从 `main` 拉出特性分支
2. 完成改动与测试
3. 提交 PR，描述清楚「改了什么 / 为什么 / 怎么验证」
4. 等 CI 变绿后再合并

## 发布流程

一条命令走完（版本号、提交、tag、推送、等 Release 到终态都由它代劳）：

```bash
NetworkMonitor/Scripts/release.sh 1.34.0            # 真发版
NetworkMonitor/Scripts/release.sh 1.34.0 --dry-run  # 只检查不改文件
```

脚本按顺序做：工作区干净 → 版本号校验 → 门禁与测试 → 远端 HEAD 的 CI 已绿 → 改
`NetworkMonitor/version.env` 与 `AGENTS.md` 版本行并提交 → 推 `main` → 打 tag → 跟 Release
workflow 到底，并逐个核对五个资产是否齐全。

产物是 `Yilan-<版本>.dmg`（universal）+ `Yilan-<版本>-arm64.dmg` / `-x86_64.dmg`（单架构）+
`SHA256SUMS.txt` + `update.json`。手动发版时把 `release.sh` 里对 `github` remote 的引用照抄
即可——本仓只有一个 remote。

## 报告问题

- Bug 与功能建议走 [Issues](https://github.com/baosfeng/toolbar/issues)
- 安全漏洞请按 [SECURITY.md](SECURITY.md) 私下联系，不要开公开 issue
