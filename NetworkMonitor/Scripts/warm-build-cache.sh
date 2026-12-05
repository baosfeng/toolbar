#!/bin/bash
# 构建缓存预热 —— 给新建的 worktree / 仓库副本复制一份 SwiftPM 构建缓存
#
# 为什么需要：本机冷构建 76s（866 个编译单元），多 agent 并行各开一个 worktree 时
# 每个都要付一次；同一时刻两三个 swift build 抢 CPU 会把这个数字拉到十几分钟。
# 历史 29 个 worktree 的命令等待合计 1,334 分钟（占全部构建/测试/门禁等待的 48%）。
#
# 做法：把主仓的 .build 复制过去。APFS 上用 cp -c（clonefile）是 COW 复制，918MB 约 1.3s，
# 不额外占盘；非 APFS 或 clone 失败时回落 rsync（约 8s）。复制后的下一次构建只做增量。
# 实测：冷构建 76.5s → clone 1.3s + 构建 2.5s。
#
# 用法：
#   bash NetworkMonitor/Scripts/warm-build-cache.sh            # 在当前 worktree 里预热
#   bash NetworkMonitor/Scripts/warm-build-cache.sh --force    # 已存在也重新复制
#   bash NetworkMonitor/Scripts/warm-build-cache.sh /path/to/worktree
#
# 纯复制：不改源码、不动 git 状态；目标已存在且非空时默认跳过（幂等）。

set -euo pipefail

force=0
target_root=""
for argument in "$@"; do
    case "$argument" in
        --force) force=1 ;;
        -h|--help)
            sed -n '2,22p' "$0"
            exit 0
            ;;
        *) target_root="$argument" ;;
    esac
done

if [ -z "$target_root" ]; then
    target_root=$(git rev-parse --show-toplevel)
fi
if [ ! -d "$target_root" ]; then
    echo "错误：目标目录不存在：$target_root" >&2
    exit 1
fi
target_root=$(cd "$target_root" && pwd)

if ! git -C "$target_root" rev-parse --git-dir >/dev/null 2>&1; then
    echo "错误：$target_root 不是 git 工作区" >&2
    exit 1
fi

# --git-common-dir 在主仓里返回相对路径（.git），在 worktree 里返回绝对路径，统一成绝对路径
target_common_dir=$(git -C "$target_root" rev-parse --git-common-dir)
case "$target_common_dir" in
    /*) ;;
    *) target_common_dir="$target_root/$target_common_dir" ;;
esac
target_common_dir=$(cd "$target_common_dir" && pwd)
main_root=$(cd "$(dirname "$target_common_dir")" && pwd)

if [ "$target_root" = "$main_root" ]; then
    echo "ℹ️  当前就是主仓（${main_root}），构建缓存本来就在用，无需预热"
    exit 0
fi

arch=$(uname -m)
main_build="$main_root/NetworkMonitor/.build"
target_build="$target_root/NetworkMonitor/.build"

if [ ! -d "$main_build/$arch-apple-macosx" ]; then
    echo "❌ 主仓还没有构建缓存：$main_build/$arch-apple-macosx" >&2
    echo "   先在主仓跑一次：cd $main_root/NetworkMonitor && swift build --disable-sandbox --build-system native" >&2
    exit 1
fi

if [ -d "$target_build" ] && [ -n "$(ls -A "$target_build" 2>/dev/null || true)" ]; then
    if [ "$force" -eq 0 ]; then
        echo "ℹ️  目标已有构建缓存，跳过：${target_build}（--force 可重做）"
        exit 0
    fi
    rm -rf "$target_build"
fi

started=$(date +%s)
method="cp -c（APFS 克隆）"
mkdir -p "$(dirname "$target_build")"
if ! cp -c -a "$main_build" "$target_build" 2>/dev/null; then
    method="rsync"
    rm -rf "$target_build"
    rsync -a "$main_build/" "$target_build/"
fi
elapsed=$(( $(date +%s) - started ))
if [ "$elapsed" -eq 0 ]; then
    elapsed_text="<1s"
else
    elapsed_text="${elapsed} 秒"
fi

echo "✅ 已预热构建缓存：$target_build"
echo "   来源：${main_root}（${arch}-apple-macosx，${method}，${elapsed_text}）"
echo "   接下来：cd $target_root/NetworkMonitor && swift build --disable-sandbox --build-system native"
