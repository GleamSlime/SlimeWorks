#!/bin/bash
# SlimeWorks macOS 输入法（IMK）构建脚本：直接以 swiftc + clang 产出 SlimeWorksIME.app。
#
# 用法：
#   ./build.sh            构建 build/SlimeWorksIME.app
#   ./build.sh --self-test  构建后立即运行 --self-test
#
# 依赖：Xcode 命令行工具（swiftc/clang/iconutil/sips/codesign）与 librime
#   brew install librime   或通过 SLIME_RIME_PREFIX 指定 librime 前缀。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
BUILD_DIR="$ROOT/build"
APP="$BUILD_DIR/SlimeWorksIME.app"
CONFIGURATION="${CONFIGURATION:-release}"
RIME_PREFIX="${SLIME_RIME_PREFIX:-}"

# ---------- 1. 定位 librime ----------
if [[ -z "$RIME_PREFIX" ]]; then
  for candidate in /opt/homebrew/opt/librime /usr/local/opt/librime; do
    if [[ -f "$candidate/include/rime_api.h" && -e "$candidate/lib/librime.dylib" ]]; then
      RIME_PREFIX="$candidate"
      break
    fi
  done
fi
if [[ -z "$RIME_PREFIX" ]]; then
  if command -v brew >/dev/null 2>&1; then
    brew_prefix="$(brew --prefix librime 2>/dev/null || true)"
    if [[ -n "$brew_prefix" && -f "$brew_prefix/include/rime_api.h" ]]; then
      RIME_PREFIX="$brew_prefix"
    fi
  fi
fi
if [[ -z "$RIME_PREFIX" || ! -f "$RIME_PREFIX/include/rime_api.h" || ! -e "$RIME_PREFIX/lib/librime.dylib" ]]; then
  echo "错误：未找到 librime（需要 include/rime_api.h 与 lib/librime.dylib）。" >&2
  echo "请先执行 brew install librime，或设置 SLIME_RIME_PREFIX=/path/to/librime 后重试。" >&2
  exit 1
fi
echo "==> librime 前缀：$RIME_PREFIX"

# ---------- 2. 准备输出目录 ----------
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/themes" "$APP/Contents/Resources/rime" "$BUILD_DIR/obj"

ARCH="$(uname -m)"
TARGET="$ARCH-apple-macos13.0"
SDK_PATH="$(xcrun --show-sdk-path)"
echo "==> 目标架构：$TARGET"

# ---------- 3. 编译 C shim（rime_api.h 最小桥接） ----------
xcrun clang -c "$ROOT/Sources/rime_shim.c" \
  -o "$BUILD_DIR/obj/rime_shim.o" \
  -I "$ROOT/Sources" -I "$RIME_PREFIX/include" \
  -target "$TARGET" -O2 -fPIC -Wall -Wextra

# ---------- 4. 编译 Swift 并链接 InputMethodKit / AppKit / librime ----------
SWIFT_SOURCES=()
while IFS= read -r -d '' file; do
  SWIFT_SOURCES+=("$file")
done < <(find "$ROOT/Sources" -name '*.swift' -print0 | sort -z)
if [[ ${#SWIFT_SOURCES[@]} -eq 0 ]]; then
  echo "错误：Sources 目录下没有 Swift 源文件" >&2
  exit 1
fi

SWIFT_FLAGS=(
  -module-name SlimeWorksIME
  -target "$TARGET"
  -sdk "$SDK_PATH"
  -import-objc-header "$ROOT/Sources/rime_bridge.h"
  -I "$ROOT/Sources"
  -I "$RIME_PREFIX/include"
  -L "$RIME_PREFIX/lib"
  -lrime
  -framework InputMethodKit
  -framework AppKit
  -framework Foundation
  -Xlinker -rpath -Xlinker "$RIME_PREFIX/lib"
  -Xlinker -dead_strip
)
if [[ "$CONFIGURATION" == "debug" ]]; then
  SWIFT_FLAGS+=(-Onone -g)
else
  SWIFT_FLAGS+=(-O)
fi

echo "==> 编译 Swift（${#SWIFT_SOURCES[@]} 个文件）"
xcrun swiftc "${SWIFT_SOURCES[@]}" "$BUILD_DIR/obj/rime_shim.o" \
  "${SWIFT_FLAGS[@]}" \
  -o "$APP/Contents/MacOS/SlimeWorksIME"

# ---------- 5. 组装 bundle 资源 ----------
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
ditto "$ROOT/Resources/rime" "$APP/Contents/Resources/rime"

# 主题 JSON 以 native/shared/themes 为单点来源（只读拷贝，不在本目录重复维护）。
THEME_SRC="$ROOT/../../shared/themes"
if [[ ! -d "$THEME_SRC" ]]; then
  echo "错误：未找到共享主题目录 $THEME_SRC" >&2
  exit 1
fi
for theme in "$THEME_SRC"/*.json; do
  cp "$theme" "$APP/Contents/Resources/themes/"
done

# ---------- 6. 生成图标（失败不阻塞构建） ----------
ICON_WORK="$BUILD_DIR/iconwork"
rm -rf "$ICON_WORK"
mkdir -p "$ICON_WORK"
if xcrun swift "$ROOT/Tools/make_icon.swift" "$ICON_WORK" >/dev/null 2>&1; then
  if iconutil -c icns "$ICON_WORK/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns" >/dev/null 2>&1; then
    cp "$APP/Contents/Resources/AppIcon.icns" "$APP/Contents/Resources/SlimeWorksIME.icns"
  else
    echo "警告：iconutil 生成 .icns 失败，输入源菜单可能显示默认图标" >&2
  fi
  if [[ -f "$ICON_WORK/icon_32.png" ]]; then
    sips -s format tiff "$ICON_WORK/icon_32.png" --out "$APP/Contents/Resources/SlimeWorksIME.tiff" >/dev/null 2>&1 || true
  fi
else
  echo "警告：图标生成失败，继续构建（使用系统默认图标）" >&2
fi

# ---------- 7. 校验与临时签名 ----------
plutil -lint "$APP/Contents/Info.plist" >/dev/null
PlistBuddy=/usr/libexec/PlistBuddy
if [[ ! -x "$PlistBuddy" ]] || ! "$PlistBuddy" -c "Print :InputMethodConnectionName" "$APP/Contents/Info.plist" >/dev/null 2>&1; then
  echo "错误：Info.plist 缺少 InputMethodConnectionName" >&2
  exit 1
fi

# 链接检查：确认构建产物真实链接了 librime 与 InputMethodKit。
if ! otool -L "$APP/Contents/MacOS/SlimeWorksIME" | grep -q "librime"; then
  echo "错误：产物未链接 librime" >&2
  exit 1
fi
if ! otool -L "$APP/Contents/MacOS/SlimeWorksIME" | grep -q "InputMethodKit"; then
  echo "错误：产物未链接 InputMethodKit" >&2
  exit 1
fi

# ad-hoc 签名：本机自用可直接加载；正式分发需替换为开发者证书签名。
codesign --force --sign - --timestamp=none "$APP" >/dev/null 2>&1
codesign --verify --deep --strict "$APP" >/dev/null 2>&1

echo "==> 构建完成：$APP"
otool -L "$APP/Contents/MacOS/SlimeWorksIME" | grep -E "librime|InputMethodKit" | sed 's/^/    链接：/'

# ---------- 8. 可选自测 ----------
if [[ "${1:-}" == "--self-test" ]]; then
  echo "==> 运行 --self-test"
  "$APP/Contents/MacOS/SlimeWorksIME" --self-test
fi
