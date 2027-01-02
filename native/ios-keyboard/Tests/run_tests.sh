#!/usr/bin/env bash
# 纯逻辑单元测试：用 macOS 的 swiftc 直接编译「纯 Foundation/CoreGraphics」源码 + Tests/main.swift 并运行。
# 不依赖模拟器或 XCTest；UIKit 层由 build.sh 的 xcodebuild 编译验证。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/build/tests"
mkdir -p "$OUT"

xcrun swiftc -O -swift-version 5 \
  "$ROOT/SlimeWorksKeyboard/Sources/SharedContracts.swift" \
  "$ROOT/SlimeWorksKeyboard/Sources/Theme.swift" \
  "$ROOT/SlimeWorksKeyboard/Sources/PinyinEngine.swift" \
  "$ROOT/SlimeWorksKeyboard/Sources/PinyinDictionary.swift" \
  "$ROOT/SlimeWorksKeyboard/Sources/MascotStateMachine.swift" \
  "$ROOT/SlimeWorksKeyboard/Sources/KeyboardLayout.swift" \
  "$ROOT/SlimeWorksKeyboard/Sources/LLMCorrection.swift" \
  "$ROOT/Tests/main.swift" \
  -o "$OUT/run_tests"

"$OUT/run_tests" "$ROOT/../shared/themes" "$ROOT/SlimeWorksKeyboard/Resources/lite_dict.tsv"
