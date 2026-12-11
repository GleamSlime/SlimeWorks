#!/usr/bin/env bash
# 导出 390×844 移动端页面并合并为 Figma 插件数据。
# 用法：
#   bash tool/figma_export/export_mobile.sh
#   bash tool/figma_export/export_mobile.sh '/dashboard,/settings'
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"

export LANG=en_US.UTF-8
export LC_ALL=en_US.UTF-8
export SLIME_FIGMA_EXPORT=1

if [[ ! -f /tmp/SlimeFigmaCJK.ttf ]]; then
  echo "缺少 /tmp/SlimeFigmaCJK.ttf，请先按 tool/figma_export/README.md 准备完整中文字体。" >&2
  exit 1
fi

FLUTTER_BIN="${FLUTTER_BIN:-$ROOT/.fvm/flutter_sdk/bin/flutter}"
if [[ ! -x "$FLUTTER_BIN" ]]; then
  echo "找不到 Flutter：$FLUTTER_BIN（可用 FLUTTER_BIN 覆盖）" >&2
  exit 1
fi

run_routes() {
  local paths="$1"
  "$FLUTTER_BIN" test tool/figma_export/export_pages_test.dart \
    --no-pub --reporter expanded \
    --dart-define=FIGMA_MODE=mobile \
    --dart-define="FIGMA_ONLY=$paths"
}

if [[ $# -gt 0 && -n "${1:-}" ]]; then
  run_routes "$1"
  status=$?
else
  # 阅读器有持续滚动/章节异步任务，和其他路由共用一个测试进程时可能卡住。
  # 全量导出时隔离进程；单页失败不阻止其余页面生成，最终由 merge 标记缺失项。
  common_paths=$(python3 - <<'PY'
import re
from pathlib import Path
text = Path('tool/figma_export/mobile/routes.dart').read_text('utf-8')
entries = re.findall(r"ExportRoute\(\s*'([^']+)'[\s\S]*?slug:\s*'([^']+)'", text)
print(','.join(path for path, slug in entries if slug not in {'m_manga_reader', 'm_novel_reader'}))
PY
)
  run_routes "$common_paths"
  common_status=$?
  run_routes '/manga/read/mc-1/1'
  manga_status=$?
  run_routes '/novel-reader'
  novel_status=$?
  status=$((common_status || manga_status || novel_status))
fi

python3 tool/figma_export/merge.py --mobile
if [[ ${status} -ne 0 ]]; then
  echo "部分页面测试报告异常；请查看 build/figma_mobile/report/。已生成可用页面与缺失标记。" >&2
fi
echo "导出完成：$ROOT/build/figma_mobile/pages.json"
# 保留 Flutter 测试的真实退出码；部分产物仍可用于校对，但不能伪装成全部通过。
exit "${status}"
