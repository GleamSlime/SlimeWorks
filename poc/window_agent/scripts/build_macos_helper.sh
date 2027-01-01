#!/usr/bin/env bash
# 在 macOS 上编译 ScreenCaptureKit + VideoToolbox Swift helper（最低 macOS 12.3）。
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SWIFT_DIR="$ROOT_DIR/swift"
SOURCES=(
  "$SWIFT_DIR/CaptureEngine.swift"
  "$SWIFT_DIR/InputInjector.swift"
  "$SWIFT_DIR/Viewer.swift"
  "$SWIFT_DIR/CLI.swift"
  "$SWIFT_DIR/main.swift"
)
OUT_DIR="${1:-$ROOT_DIR/bin}"
OUT="$OUT_DIR/window_capture_helper"

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "error: build_macos_helper.sh requires macOS (current: $(uname -s))" >&2
  exit 1
fi
if ! command -v swiftc >/dev/null 2>&1; then
  echo "error: swiftc not found; install Xcode command line tools (xcode-select --install)" >&2
  exit 1
fi
for src in "${SOURCES[@]}"; do
  if [[ ! -f "$src" ]]; then
    echo "error: missing $src" >&2
    exit 1
  fi
done

mkdir -p "$OUT_DIR"
ARCH="$(uname -m)"
echo "building $OUT for ${ARCH}-apple-macos12.3 ..."
swiftc -O \
  -target "${ARCH}-apple-macos12.3" \
  -framework ScreenCaptureKit \
  -framework VideoToolbox \
  -framework CoreMedia \
  -framework CoreVideo \
  -framework CoreGraphics \
  -framework AppKit \
  -framework AVFoundation \
  -framework QuartzCore \
  -framework ApplicationServices \
  "${SOURCES[@]}" \
  -o "$OUT"
chmod +x "$OUT"
echo "built $OUT"
echo "next: $OUT permission --request   # 触发屏幕录制授权，授权后重启终端"
