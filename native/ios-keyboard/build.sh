#!/usr/bin/env bash
# 构建 SlimeWorks 拼音键盘扩展（iOS Simulator，Debug，不签名）。
#
# 用法：
#   bash native/ios-keyboard/build.sh            # 生成 xcodeproj（如缺失）并 xcodebuild
#   bash native/ios-keyboard/build.sh --regen    # 重新用 ruby xcodeproj 生成工程后再构建
#   bash native/ios-keyboard/build.sh --typecheck  # 不生成工程，仅用 swiftc 对全部 Swift 源码做模拟器类型检查
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
PROJECT="$ROOT/SlimeWorksKeyboard.xcodeproj"
SCHEME="SlimeWorksKeyboard"
DERIVED="$ROOT/build/DerivedData"
MODE="${1:-build}"

SDK="$(xcrun --sdk iphonesimulator --show-sdk-path)"
SOURCES=()
while IFS= read -r f; do SOURCES+=("$f"); done < <(find "$ROOT/SlimeWorksKeyboard/Sources" -name '*.swift' | sort)

if [[ "$MODE" == "--typecheck" ]]; then
  echo "==> swiftc -typecheck（iphonesimulator，arm64-apple-ios16.0-simulator）"
  xcrun --sdk iphonesimulator swiftc -typecheck -sdk "$SDK" -target arm64-apple-ios16.0-simulator -swift-version 5 "${SOURCES[@]}"
  echo "==> 类型检查通过（${#SOURCES[@]} 个 Swift 文件）"
  exit 0
fi

if [[ "$MODE" == "--regen" || ! -d "$PROJECT" ]]; then
  echo "==> ruby scripts/gen_xcodeproj.rb"
  ruby "$ROOT/scripts/gen_xcodeproj.rb"
fi

echo "==> xcodebuild（simulator / Debug / CODE_SIGNING_ALLOWED=NO）"
set +e
xcodebuild \
  -project "$PROJECT" \
  -scheme "$SCHEME" \
  -sdk iphonesimulator \
  -configuration Debug \
  -derivedDataPath "$DERIVED" \
  CODE_SIGNING_ALLOWED=NO \
  build
STATUS=$?
set -e

if [[ $STATUS -ne 0 ]]; then
  echo "==> 构建失败（退出码 $STATUS）"
  exit $STATUS
fi

APPEX="$(find "$DERIVED/Build/Products/Debug-iphonesimulator" -maxdepth 1 -name '*.appex' | head -1)"
echo "==> 构建成功：$APPEX"
if [[ -n "$APPEX" ]]; then
  echo "==> Bundle 内容："
  ls -1 "$APPEX"
  echo "==> Info.plist 关键字段："
  /usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APPEX/Info.plist"
  /usr/libexec/PlistBuddy -c 'Print :CFBundleDisplayName' "$APPEX/Info.plist"
  /usr/libexec/PlistBuddy -c 'Print :NSExtension:NSExtensionPointIdentifier' "$APPEX/Info.plist"
  /usr/libexec/PlistBuddy -c 'Print :NSExtension:NSExtensionAttributes:RequestsOpenAccess' "$APPEX/Info.plist"
  /usr/libexec/PlistBuddy -c 'Print :NSExtension:NSExtensionAttributes:PrimaryLanguage' "$APPEX/Info.plist"
fi
