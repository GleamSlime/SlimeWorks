#!/usr/bin/env bash
# 导出 390×844 移动端页面并合并为 Figma 插件数据。
# 用法：
#   bash tool/figma_export/export_mobile.sh
#   bash tool/figma_export/export_mobile.sh '/dashboard,/settings'
set -euo pipefail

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

ARGS=(
  test tool/figma_export/export_pages_test.dart
  --no-pub
  --reporter expanded
  --dart-define=FIGMA_MODE=mobile
)
if [[ $# -gt 0 && -n "${1:-}" ]]; then
  ARGS+=("--dart-define=FIGMA_ONLY=$1")
fi

"$FLUTTER_BIN" "${ARGS[@]}"
python3 tool/figma_export/merge.py --mobile
echo "导出完成：$ROOT/build/figma_mobile/pages.json"
