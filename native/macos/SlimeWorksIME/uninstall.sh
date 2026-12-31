#!/bin/bash
# 卸载 SlimeWorks macOS 输入法（仅删除已安装的输入法 bundle，不改动系统输入源设置与用户数据）。
set -euo pipefail

DEST_DIR="${SLIME_IME_INSTALL_DIR:-$HOME/Library/Input Methods}"
DEST="$DEST_DIR/SlimeWorksIME.app"
PROCESS_PATH="$DEST/Contents/MacOS/SlimeWorksIME"

if pgrep -f "$PROCESS_PATH" >/dev/null 2>&1; then
  pkill -f "$PROCESS_PATH" 2>/dev/null || true
  sleep 1
fi

if [[ -d "$DEST" ]]; then
  rm -rf "$DEST"
  echo "==> 已删除：$DEST"
else
  echo "==> 未安装：$DEST"
fi

cat <<'EOF'

请在「系统设置 → 键盘 → 输入法」中移除「SlimeWorks 拼音」；若仍显示在列表中，请注销并重新登录。
用户数据、librime 用户目录与日志位于：
  ~/Library/Application Support/SlimeWorks/ime/
本脚本不会自动删除这些数据；确认不需要后可手动清理。
EOF
