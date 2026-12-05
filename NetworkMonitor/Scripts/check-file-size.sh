#!/bin/bash
# 大文件门禁 —— 单文件超过 500 行 / 15360 字节即视为违反「单一职责」原则
#
# 检查范围：Sources/ 下全部 *.swift（含 NetworkMonitor、NetworkMonitorCore、TestRunner）
# 判据来源：.agents/skills/toolbar-coding-standards/SKILL.md「3. 单一职责（SRP）」
#
# 用法：
#   bash NetworkMonitor/Scripts/check-file-size.sh            # 全绿 exit 0
#   CHECK_MAX_LINES=400 CHECK_MAX_BYTES=12000 bash ...        # 临时收紧阈值
#
# 纯只读：不格式化、不修改任何文件。命中超限时 exit 1。
#
# 为什么不是「每个文件起 awk + wc」：改造前 1185 个文件 = 2370 个进程、12.5s，
# 而门禁在每次提交前都要跑。现在整棵树只起 3 个进程（find / stat / awk），
# 实测降到亚秒级；输出格式与退出码逐字不变（对比基线见提交说明）。

set -euo pipefail

cd "$(dirname "$0")/.."

SOURCES_DIR="Sources"
MAX_LINES="${CHECK_MAX_LINES:-500}"
MAX_BYTES="${CHECK_MAX_BYTES:-15360}"

if [ ! -d "$SOURCES_DIR" ]; then
    echo "错误：找不到目录 ${SOURCES_DIR}（脚本应在 NetworkMonitor/Scripts/ 下）" >&2
    exit 1
fi

work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT

file_list="$work_dir/files"
byte_tsv="$work_dir/bytes.tsv"
line_tsv="$work_dir/lines.tsv"

# 1) 文件清单（与旧实现同样按路径排序，失败报告的行序不能变）
find "$SOURCES_DIR" -type f -name '*.swift' -print0 | sort -z > "$file_list"

# 2) 一次 stat 拿到全部字节数；一次 awk 拿到全部行数
#    行数以 awk 为准：wc -l 会漏算末尾无换行的最后一行
xargs -0 stat -f '%z	%N' < "$file_list" > "$byte_tsv" 2>/dev/null || true
xargs -0 awk 'FNR == 1 { if (NR > 1) printf "%d\t%s\n", count, previous; previous = FILENAME; count = 0 } { count++ } END { if (NR > 0) printf "%d\t%s\n", count, previous }' \
    < "$file_list" > "$line_tsv" 2>/dev/null || true

# 3) 汇总：字节表是全集（每个文件都有字节数），行数表缺项 = 空文件（0 行）
result=$(awk -F '\t' -v maxLines="$MAX_LINES" -v maxBytes="$MAX_BYTES" '
    NR == FNR { bytes[$2] = $1; order[++total] = $2; next }
    { lines[$2] = $1 }
    END {
        checked = total
        failed = 0
        report = ""
        for (position = 1; position <= total; position++) {
            path = order[position]
            lineCount = lines[path] + 0
            byteCount = bytes[path] + 0
            if (lineCount > maxLines || byteCount > maxBytes) {
                failed++
                report = report path ": " lineCount "行 / " byteCount "B（超阈值）\n"
            }
        }
        printf "%d\t%d\t%s", checked, failed, report
    }
' "$byte_tsv" "$line_tsv")

checked=${result%%	*}
rest=${result#*	}
failed=${rest%%	*}
report=${rest#*	}

if [ "$failed" -eq 0 ]; then
    echo "✅ 大文件门禁通过：已检查 ${checked} 个文件（阈值 ${MAX_LINES} 行 / ${MAX_BYTES} 字节）"
    exit 0
fi

echo "❌ 大文件门禁未通过：${failed}/${checked} 个文件超限（阈值 ${MAX_LINES} 行 / ${MAX_BYTES} 字节）"
echo ""
# $(...) 会吃掉尾部换行，report 末尾补一个换行；随后的空行与旧输出逐字节一致
printf '%s\n' "$report"
echo ""
echo "拆分指引（见 .agents/skills/toolbar-coding-standards/SKILL.md「3. 单一职责」）："
echo "  · 主类文件只保留核心职责，其余按 <类名>+<职责>.swift 拆成扩展文件"
echo "  · 例：DatabaseManager.swift + DatabaseManager+HookEventRepository.swift"
echo "  · conformance 声明写在扩展文件；跨文件访问成员时 private 放宽为 internal 并注释原因"
exit 1
