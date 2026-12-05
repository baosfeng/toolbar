#!/bin/bash
# 单文件语法自检 —— 改完先过这一关，再进整包构建
#
# 为什么需要：历史 3,959 次 swift build 里有 402 次失败，其中 64 次是纯语法级错误
# （多一个 }、一行两条语句、字符串没闭合），都是「文件写到一半就整包构建」的结果。
# 整包构建要重编依赖它的所有 target（本机 2.7s 起、冷构建 79s），
# swiftc -parse 只做语法解析、不解析 import、不查类型，单文件 <0.3s。
#
# 用法：
#   bash NetworkMonitor/Scripts/syntax-check.sh                 # 检查工作区里改过的 .swift
#   bash NetworkMonitor/Scripts/syntax-check.sh 路径/文件.swift   # 只查指定文件
#
# 纯只读：不生成产物、不修改文件。语法有错 exit 1。
# 注意：它只判语法，不替代 swift build（类型错误还是要靠整包构建兜住）。

set -uo pipefail

cd "$(dirname "$0")/.."

repo_root=$(git rev-parse --show-toplevel 2>/dev/null || pwd)
targets_file=$(mktemp)
trap 'rm -f "$targets_file"' EXIT

if [ "$#" -gt 0 ]; then
    printf '%s\n' "$@" > "$targets_file"
else
    {
        # --relative：脚本总是先 cd 到 NetworkMonitor，git 默认吐仓库根相对路径，
        # 不转成相对当前目录的话后面的 [ -f ] 会全部落空（静默显示「没有可检查的文件」）
        git -c core.quotePath=false diff --name-only --relative --diff-filter=ACM
        git -c core.quotePath=false ls-files --others --exclude-standard
    } 2>/dev/null | grep '\.swift$' > "$targets_file" || true
fi

checked=0
failed=0
report=""
started=$(date +%s)

while IFS= read -r file; do
    [ -z "$file" ] && continue
    [ -f "$file" ] || continue
    checked=$((checked + 1))
    if ! output=$(swiftc -parse "$file" 2>&1); then
        failed=$((failed + 1))
        report="${report}${file}:
${output}
"
    fi
done < "$targets_file"

elapsed=$(( $(date +%s) - started ))

if [ "$checked" -eq 0 ]; then
    echo "ℹ️  没有可检查的 .swift（工作区无改动，可显式传文件）"
    exit 0
fi

if [ "$failed" -eq 0 ]; then
    echo "✅ 语法检查通过：${checked} 个文件（${elapsed}s）"
    exit 0
fi

echo "❌ 语法检查未通过：${failed}/${checked} 个文件"
echo ""
printf '%s' "$report"
echo ""
echo "先修语法再整包构建：整包构建会连带重编依赖 target，语法错在 -parse 阶段 0.3s 就能拦下。"
exit 1
