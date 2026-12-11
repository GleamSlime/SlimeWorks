#!/usr/bin/env bash
# 导出全部桌面页面并合并为 Figma 插件数据。
# 用法：
#   bash tool/figma_export/export_desktop.sh
#   bash tool/figma_export/export_desktop.sh '/dashboard,/settings'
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

if [[ $# -gt 0 && -n "${1:-}" ]]; then
  "$FLUTTER_BIN" test tool/figma_export/export_pages_test.dart \
    --no-pub --reporter expanded \
    --dart-define="FIGMA_ONLY=$1"
else
  "$FLUTTER_BIN" test tool/figma_export/export_pages_test.dart \
    --no-pub --reporter expanded
fi
test_status=$?

# 即使部分页面有异步异常，也保留已写出的截图/节点并标记缺失项。
python3 tool/figma_export/merge.py
echo "导出产物：$ROOT/build/figma_export/pages.json"
if [[ ${test_status} -ne 0 ]]; then
  echo "Flutter 测试有失败/异常（${test_status}），请查看 report 与测试日志。" >&2
fi
exit "${test_status}"
