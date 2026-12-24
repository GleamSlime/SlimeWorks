#!/bin/bash
# 开发启动包装：原样转发 flutter 参数与 stdin/stdout/stderr，同时把日志写入项目根目录 run.log。
# 供 .vscode/launch.json 的 customTool 使用，保持 Dart-Code 的 --machine 协议、调试与热重载能力。

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT" || exit 1

FLUTTER="${FLUTTER_BIN:-$ROOT/.fvm/flutter_sdk/bin/flutter}"
if [ ! -x "$FLUTTER" ]; then
  FLUTTER="$(command -v flutter || true)"
fi
if [ -z "$FLUTTER" ] || [ ! -x "$FLUTTER" ]; then
  echo "未找到 flutter 可执行文件，可通过 FLUTTER_BIN 指定路径" >&2
  exit 127
fi

LOG="$ROOT/run.log"
# 每次启动覆盖上一次日志，避免长期运行无限增长。
: > "$LOG" || exit 1

"$FLUTTER" "$@" > >(tee -a "$LOG") 2> >(tee -a "$LOG" >&2)
status=$?
wait
exit "$status"
