#!/bin/bash
# 安装 SlimeWorks macOS 输入法到当前用户的 ~/Library/Input Methods。
# 不修改系统输入源设置（需在系统设置中手动添加输入源）。
# 可用 SLIME_IME_INSTALL_DIR 覆盖安装目录（默认 ~/Library/Input Methods）。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
BUILT_APP="$ROOT/build/SlimeWorksIME.app"
DEST_DIR="${SLIME_IME_INSTALL_DIR:-$HOME/Library/Input Methods}"
DEST="$DEST_DIR/SlimeWorksIME.app"
PROCESS_PATH="$DEST/Contents/MacOS/SlimeWorksIME"

if [[ ! -d "$BUILT_APP" ]]; then
  echo "==> 未找到构建产物，先执行 build.sh"
  "$ROOT/build.sh"
fi

mkdir -p "$DEST_DIR"

# 结束旧版常驻进程（仅匹配已安装路径），避免旧 bundle 被占用。
if pgrep -f "$PROCESS_PATH" >/dev/null 2>&1; then
  echo "==> 停止正在运行的旧版输入法进程"
  pkill -f "$PROCESS_PATH" 2>/dev/null || true
  sleep 1
fi

rm -rf "$DEST"
ditto "$BUILT_APP" "$DEST"
# 清理可能残留的隔离属性（从网络下载的构建产物）。
xattr -dr com.apple.quarantine "$DEST" 2>/dev/null || true

# 校验 bundle 与签名；失败时重新 ad-hoc 签名（本机自用）。
plutil -lint "$DEST/Contents/Info.plist" >/dev/null
if ! codesign --verify --deep --strict "$DEST" >/dev/null 2>&1; then
  codesign --force --sign - --timestamp=none "$DEST" >/dev/null
fi

echo "==> 已安装：$DEST"
cat <<'EOF'

后续步骤（本脚本不会修改系统输入源设置）：
  1. 打开「系统设置 → 键盘 → 输入法 → 编辑…」，点击「+」，在「简体中文」下选择「SlimeWorks 拼音」并添加。
  2. 如果列表中没有出现：注销并重新登录（或重启）后再打开系统设置添加。
  3. 用 Ctrl+Space（或输入菜单）切换到「SlimeWorks 拼音」；轻按 Shift 切换中英文。
  4. 卸载：执行 ./uninstall.sh，并在系统设置中移除该输入源。
EOF
