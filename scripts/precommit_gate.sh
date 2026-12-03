#!/usr/bin/env bash
# SlimeWorks 提交后校验：analyze → 全量 test → 打包，一次跑完，只输出结论摘要。
# 先提交并推送，再跑本脚本；失败就修、重新提交、重新跑，直到全绿。
#
# 用法：
#   bash scripts/precommit_gate.sh                 # 完整三道门（每次提交后必须跑这个）
#   bash scripts/precommit_gate.sh --skip-package  # 临时排查：只跑分析与测试
#   bash scripts/precommit_gate.sh --skip-test     # 临时排查：只跑分析与打包
#   bash scripts/precommit_gate.sh --help
#
# 统一在这里钉住环境，避免每次手敲命令漏掉 --no-pub / 镜像变量 / SDK 版本：
#   - SDK 以 .dart_tool/version 为准（见 docs/dev-environment.md）
#   - 两个 pub 镜像变量、LIBCLANG_PATH 固定补齐
#   - flutter 命令一律 --no-pub，构建意外改写 pubspec.lock 时自动还原
#   - 打包前把旧 dmg 挪走（appdmg 遇同名目标会直接失败）
#
# 完整日志：$TMPDIR/slime_works_gate/<时间戳>/*.log
# 退出码：0 全部通过；1 有门失败；2 环境/参数问题。
#
# 并发：同一仓库同一时刻只允许一个门禁实例（锁目录 $TMPDIR/slime_works_gate.<uid>.lock.<仓库标识>）。
#       已有实例在跑时先等待；超过 GATE_WAIT_TIMEOUT 秒（默认 1800）仍未结束，
#       则清理旧实例的进程树（含 flutter/dart/fastforge 等构建子进程）后接管。

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

SKIP_PACKAGE=0
SKIP_TEST=0
for arg in "$@"; do
  case "$arg" in
    --skip-package) SKIP_PACKAGE=1 ;;
    --skip-test) SKIP_TEST=1 ;;
    -h|--help) awk 'NR>1 && /^#/ {print} NR>1 && !/^#/ {exit}' "${BASH_SOURCE[0]}"; exit 0 ;;
    *) echo "未知参数: ${arg}（--help 查看用法）"; exit 2 ;;
  esac
done

# ── 单实例互斥：同一仓库同时只允许一个门禁实例 ───────────────────────────────
# 多个任务并发跑门禁会共用 .dart_tool/、build/ 等构建目录，互相拖慢且结果不可靠。
GATE_WAIT_TIMEOUT="${GATE_WAIT_TIMEOUT:-1800}"
GATE_POLL_INTERVAL="${GATE_POLL_INTERVAL:-5}"

LOCK_BASE="${TMPDIR:-/tmp}"
LOCK_BASE="${LOCK_BASE%/}"
# 锁按仓库路径区分：不同 clone 的构建目录互不相干，不应互相阻塞
LOCK_KEY="$(printf '%s' "$ROOT" | cksum | awk '{print $1}')"
LOCK_DIR="$LOCK_BASE/slime_works_gate.${UID:-$(id -u)}.lock.$LOCK_KEY"
PID_FILE="$LOCK_DIR/pid"
LOCK_HELD=0

# 进程存活判断：进程不存在或已是僵尸（stat 以 Z 开头）都算已退出
is_alive() {
  local stat
  stat="$(ps -o stat= -p "$1" 2>/dev/null | tr -d '[:space:]')"
  [ -n "$stat" ] && [ "${stat#Z}" = "$stat" ]
}

# 持锁者是否仍是本脚本：防止 PID 复用把无关进程当成门禁实例
is_gate_process() {
  ps -o command= -p "$1" 2>/dev/null | grep -q 'precommit_gate\.sh'
}

# 递归列出某进程的所有后代（先输出最深层，便于先杀子再杀父）
descendants() {
  local child
  for child in $(pgrep -P "$1" 2>/dev/null); do
    descendants "$child"
    echo "$child"
  done
}

release_lock() {
  if [ "$LOCK_HELD" -eq 1 ]; then
    # 只删除自己持有的锁，避免误删接管者的锁
    if [ "$(cat "$PID_FILE" 2>/dev/null)" = "$$" ]; then
      rm -rf "$LOCK_DIR"
    fi
    LOCK_HELD=0
  fi
}

# 清理旧锁：用独立的标记目录把清理动作串行化，
# 避免多个等待者同时超时时互相删掉对方刚接管的新锁
force_takeover() {
  local holder="$1" mode="${2:-timeout}" steal="$LOCK_DIR.takeover"
  local targets pid alive now_pid
  if ! mkdir "$steal" 2>/dev/null; then
    # 已有等待者在清理；清理标记超过 1 分钟视为残留，直接清掉
    if [ -n "$(find "$steal" -maxdepth 0 -mmin +1 2>/dev/null)" ]; then
      rm -rf "$steal"
    fi
    sleep 1
    return 0
  fi
  if [ "$mode" = "timeout" ]; then
    echo "已有门禁实例 pid=$holder 超过 ${GATE_WAIT_TIMEOUT}s 仍未结束，清理其进程树后接管"
  else
    echo "发现残留的门禁锁 (pid ${holder:-无})，清理后接管"
  fi
  # 仅当命令行确实是本脚本时才杀，防止 PID 复用误杀无关进程
  if is_gate_process "$holder"; then
    targets="$(descendants "$holder") $holder"
    # shellcheck disable=SC2086
    kill -TERM $targets 2>/dev/null
    for _ in $(seq 1 10); do
      alive=0
      for pid in $targets; do
        if is_alive "$pid"; then alive=1; break; fi
      done
      [ "$alive" -eq 0 ] && break
      sleep 1
    done
    for pid in $targets; do
      if is_alive "$pid"; then kill -KILL "$pid" 2>/dev/null; fi
    done
  fi
  # 仍归旧实例所有才删除，避免误删别人刚接管的新锁
  now_pid="$(tr -d '[:space:]' <"$PID_FILE" 2>/dev/null || true)"
  if [ "$now_pid" = "$holder" ]; then
    rm -rf "$LOCK_DIR"
  fi
  rmdir "$steal" 2>/dev/null
  sleep 1
}

acquire_lock() {
  local holder deadline waited_holder=""
  deadline=$(( $(date +%s) + GATE_WAIT_TIMEOUT ))
  while :; do
    if mkdir "$LOCK_DIR" 2>/dev/null; then
      echo "$$" >"$PID_FILE"
      LOCK_HELD=1
      return 0
    fi
    holder="$(tr -d '[:space:]' <"$PID_FILE" 2>/dev/null || true)"
    if [ -z "$holder" ]; then
      # 可能刚好撞上对方 mkdir 后还没写 pid 的瞬间，给一点缓冲再判定为残留锁
      sleep 1
      holder="$(tr -d '[:space:]' <"$PID_FILE" 2>/dev/null || true)"
    fi
    if [ -z "$holder" ] || ! is_alive "$holder" || ! is_gate_process "$holder"; then
      force_takeover "$holder" stale   # 上次异常退出留下的残留锁
      waited_holder=""
      deadline=$(( $(date +%s) + GATE_WAIT_TIMEOUT ))
      continue
    fi
    # 锁换了主人（原实例已退出或已被别人接管）：对新实例重新计时，
    # 否则多个等待者同时超时会把刚接管、正常运行的实例连环强杀
    if [ "$holder" != "$waited_holder" ]; then
      waited_holder="$holder"
      deadline=$(( $(date +%s) + GATE_WAIT_TIMEOUT ))
      echo "检测到已有门禁实例 (pid $holder)，等待其结束（最多 ${GATE_WAIT_TIMEOUT}s）..."
    fi
    if [ "$(date +%s)" -ge "$deadline" ]; then
      force_takeover "$holder"
      waited_holder=""
      deadline=$(( $(date +%s) + GATE_WAIT_TIMEOUT ))
      continue
    fi
    sleep "$GATE_POLL_INTERVAL"
  done
}

trap release_lock EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

mkdir -p "$LOCK_BASE" 2>/dev/null || true
acquire_lock

STAMP="$(date +%Y%m%d-%H%M%S)"
# macOS 的 TMPDIR 自带结尾斜杠，去掉避免日志路径出现 "//"
TMP_BASE="${TMPDIR:-/tmp}"
TMP_BASE="${TMP_BASE%/}"
LOG_DIR="$TMP_BASE/slime_works_gate/$STAMP"
mkdir -p "$LOG_DIR"

# ── 环境：与 docs/dev-environment.md 的记录保持一致 ─────────────────────────
export LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8
export PUB_HOSTED_URL="${PUB_HOSTED_URL:-https://pub.flutter-io.cn}"
export FLUTTER_STORAGE_BASE_URL="${FLUTTER_STORAGE_BASE_URL:-https://storage.flutter-io.cn}"
# iOS/macOS 钉死 CocoaPods：Flutter 3.50 起 SPM 默认开启，不关闭会让打包门走另一条
# 依赖解析路线（且部分插件不支持 SPM），与 docs/dev-environment.md 的记录不一致。
export FLUTTER_SWIFT_PACKAGE_MANAGER=false
if command -v xcode-select >/dev/null 2>&1; then
  XCODE_DEV="$(xcode-select -p 2>/dev/null)"
  export LIBCLANG_PATH="${LIBCLANG_PATH:-$XCODE_DEV/Toolchains/XcodeDefault.xctoolchain/usr/lib}"
fi

# ── SDK 选择：唯一权威来源是 .dart_tool/version ──────────────────────────────
SDK_VERSION="$(tr -d '[:space:]' < .dart_tool/version 2>/dev/null || true)"
FLUTTER_BIN=""
if [ -n "$SDK_VERSION" ] && [ -x "$HOME/fvm/versions/$SDK_VERSION/bin/flutter" ]; then
  FLUTTER_BIN="$HOME/fvm/versions/$SDK_VERSION/bin/flutter"
elif [ -n "$SDK_VERSION" ] && [ -x "$HOME/flutter_sdk/flutter/bin/flutter" ] \
  && "$HOME/flutter_sdk/flutter/bin/flutter" --version 2>/dev/null | grep -q "Flutter ${SDK_VERSION} "; then
  FLUTTER_BIN="$HOME/flutter_sdk/flutter/bin/flutter"
elif command -v flutter >/dev/null 2>&1; then
  CANDIDATE="$(command -v flutter)"
  if [ -z "$SDK_VERSION" ] || "$CANDIDATE" --version 2>/dev/null | grep -q "Flutter ${SDK_VERSION} "; then
    FLUTTER_BIN="$CANDIDATE"
  fi
fi
if [ -z "$FLUTTER_BIN" ]; then
  echo "找不到与 .dart_tool/version=${SDK_VERSION:-未知} 匹配的 flutter，请检查 SDK 安装"
  exit 2
fi
export PATH="$(dirname "$FLUTTER_BIN"):$HOME/.pub-cache/bin:$PATH"
if [ -x "$TMP_BASE/sw_appdmg/node_modules/.bin/appdmg" ]; then
  export PATH="$TMP_BASE/sw_appdmg/node_modules/.bin:$PATH"
fi

# 记下 lock 的初始状态：构建偶尔会按镜像地址重写它，收尾时还原，避免误提交
LOCK_DIRTY_BEFORE="$(git status --porcelain -- pubspec.lock 2>/dev/null)"

FAILED=0
STEP=0
TOTAL=3
if [ "$SKIP_TEST" -eq 1 ]; then TOTAL=$((TOTAL - 1)); fi
if [ "$SKIP_PACKAGE" -eq 1 ]; then TOTAL=$((TOTAL - 1)); fi

TITLE="SlimeWorks 提交后校验"
echo "== $TITLE =="
echo "SDK: ${SDK_VERSION:-未知} ($FLUTTER_BIN)"
echo "日志: $LOG_DIR"

now() { date +%s; }
elapsed() { echo "$(( $(now) - $1 ))s"; }

# ── 1. flutter analyze ──────────────────────────────────────────────────────
STEP=$((STEP + 1))
START=$(now)
"$FLUTTER_BIN" analyze --no-pub >"$LOG_DIR/analyze.log" 2>&1
RC=$?
if [ $RC -eq 0 ]; then
  printf '[%d/%d] analyze           通过 (%s)\n' "$STEP" "$TOTAL" "$(elapsed "$START")"
else
  FAILED=1
  ERRORS="$(grep -cE '^[[:space:]]*(error|warning) •' "$LOG_DIR/analyze.log" 2>/dev/null || true)"
  printf '[%d/%d] analyze           失败 (%s 条 error/warning, %s)\n' \
    "$STEP" "$TOTAL" "${ERRORS:-0}" "$(elapsed "$START")"
  grep -E '^[[:space:]]*(error|warning) •' "$LOG_DIR/analyze.log" | head -15 | sed 's/^/    /'
  echo "    完整输出: $LOG_DIR/analyze.log"
fi

extract_failed_tests() {
  python3 - "$1" <<'PY'
import re, sys
failed = set()
for line in open(sys.argv[1], encoding='utf-8', errors='replace'):
    match = re.search(r'/test/([^:\n]+\.dart): (.*?) \[E\]\s*$', line)
    if match:
        failed.add(f'{match.group(1)}: {match.group(2)}')
for item in sorted(failed):
    print(item)
PY
}

# ── 2. 全量 flutter test ────────────────────────────────────────────────────
if [ "$SKIP_TEST" -eq 1 ]; then
  printf '[跳过] test               --skip-test（收尾必须补跑）\n'
else
  STEP=$((STEP + 1))
  START=$(now)
  "$FLUTTER_BIN" test --no-pub >"$LOG_DIR/test.log" 2>&1
  RC=$?
  if [ $RC -eq 0 ]; then
    SUMMARY="$(grep -E '\+[0-9]+.*All tests passed!|All tests passed!' "$LOG_DIR/test.log" | tail -1 | sed 's/^[0-9:]*[[:space:]]*//')"
    printf '[%d/%d] test              通过 (%s, %s)\n' \
      "$STEP" "$TOTAL" "${SUMMARY:-全量通过}" "$(elapsed "$START")"
  else
    extract_failed_tests "$LOG_DIR/test.log" >"$LOG_DIR/head-fail.txt"
    BASELINE_DIR="$LOG_DIR/baseline"
    # 提交后跑门禁：工作区干净时被测代码就是 HEAD，基线应取父提交，
    # 否则 HEAD 会包含本次改动，基线等于自己，测试门永远查不出回归。
    # 打包/镜像会改动这两个 lock，它们不代表还有未提交的代码改动
    DIRTY_TRACKED="$(git status --porcelain --untracked-files=no 2>/dev/null \
      | grep -vE '(^| )(pubspec\.lock|macos/Podfile\.lock)$' || true)"
    BASE_REV="$(git rev-parse HEAD)"
    if [ -z "$DIRTY_TRACKED" ] \
      && git rev-parse --verify -q HEAD^ >/dev/null 2>&1; then
      BASE_REV="$(git rev-parse HEAD^)"
      printf '    基线: HEAD^ %s（工作区干净，对比上一次提交）\n' "${BASE_REV:0:10}"
    else
      printf '    基线: HEAD %s（工作区有未提交改动，按旧行为对比 HEAD）\n' "${BASE_REV:0:10}"
    fi
    if git worktree add --detach "$BASELINE_DIR" "$BASE_REV" >"$LOG_DIR/baseline-worktree.log" 2>&1; then
      [ ! -f .env ] || cp .env "$BASELINE_DIR/.env"
      DART_BIN="$(dirname "$FLUTTER_BIN")/dart"
      ( cd "$BASELINE_DIR" && "$DART_BIN" run tool/stroke_icons/generate.dart ) >>"$LOG_DIR/baseline-worktree.log" 2>&1
      ( cd "$BASELINE_DIR" && "$DART_BIN" run build_runner build --delete-conflicting-outputs ) >>"$LOG_DIR/baseline-worktree.log" 2>&1
      ( cd "$BASELINE_DIR" && "$FLUTTER_BIN" test --no-pub ) >"$LOG_DIR/baseline-test.log" 2>&1
      extract_failed_tests "$LOG_DIR/baseline-test.log" >"$LOG_DIR/baseline-fail.txt"
      comm -23 "$LOG_DIR/head-fail.txt" "$LOG_DIR/baseline-fail.txt" >"$LOG_DIR/new-fail.txt"
      NEW_FAILURES="$(wc -l <"$LOG_DIR/new-fail.txt" | tr -d ' ')"
      EXISTING_FAILURES="$(wc -l <"$LOG_DIR/baseline-fail.txt" | tr -d ' ')"
      git worktree remove --force "$BASELINE_DIR" >/dev/null 2>&1
      if [ "$NEW_FAILURES" = "0" ]; then
        printf '[%d/%d] test              通过 (%s 条既有失败，零新增, %s)\n' \
          "$STEP" "$TOTAL" "$EXISTING_FAILURES" "$(elapsed "$START")"
      else
        FAILED=1
        printf '[%d/%d] test              失败 (%s 条新增失败, %s)\n' \
          "$STEP" "$TOTAL" "$NEW_FAILURES" "$(elapsed "$START")"
        head -12 "$LOG_DIR/new-fail.txt" | sed 's/^/    /'
      fi
    else
      FAILED=1
      printf '[%d/%d] test              失败 (无法建立基线 worktree, %s)\n' "$STEP" "$TOTAL" "$(elapsed "$START")"
    fi
    echo "    完整输出: $LOG_DIR/test.log"
  fi
fi

# ── 3. 打包（本机只能验 macOS） ─────────────────────────────────────────────
# .env 在 pubspec.yaml 里是随包分发的 asset，任何人拿到安装包都能解包读取，
# 所以本地 .env 只该放窗口尺寸/下载地址这类配置。真把凭据写进去，DMG 就成了泄密载体。
if [ -f "$ROOT/.env" ] && grep -Eiq '^[[:space:]]*[A-Z_]*(SECRET|API_KEY|APIKEY|PASSWORD|PASSWD|TOKEN|ACCESS_KEY)[A-Z_]*[[:space:]]*=' "$ROOT/.env"; then
  FAILED=1
  printf '[失败] env-secret          .env 含凭据字段，且它会被打进安装包\n'
  echo "    把凭据改成从环境变量读取，不要写进 .env（详见 AGENTS.md 安全底线）"
else
if [ "$SKIP_PACKAGE" -eq 1 ]; then
  printf '[跳过] package            --skip-package（收尾必须补跑）\n'
else
  STEP=$((STEP + 1))
  START=$(now)
  if ! command -v fastforge >/dev/null 2>&1; then
    FAILED=1
    printf '[%d/%d] package           失败 (找不到 fastforge)\n' "$STEP" "$TOTAL"
    echo "    先执行: dart pub global activate fastforge"
  else
    # 旧产物挪走：appdmg 见目标文件已存在会直接报 Target already exists
    mkdir -p "$LOG_DIR/old_artifacts"
    while IFS= read -r f; do
      [ -n "$f" ] && mv "$f" "$LOG_DIR/old_artifacts/" 2>/dev/null
    done < <(find dist -maxdepth 3 -name '*.dmg' 2>/dev/null)

    MARKER="$LOG_DIR/package.start"
    touch "$MARKER"
    fastforge package --platform macos --target dmg --no-version-check \
      >"$LOG_DIR/package.log" 2>&1
    RC=$?
    NEW_DMG="$(find dist -maxdepth 3 -name '*.dmg' -newer "$MARKER" 2>/dev/null | head -1)"
    if [ $RC -eq 0 ] && [ -n "$NEW_DMG" ]; then
      printf '[%d/%d] package           通过 (%s, %s)\n' \
        "$STEP" "$TOTAL" "$NEW_DMG" "$(elapsed "$START")"
    else
      FAILED=1
      printf '[%d/%d] package           失败 (exit=%s, %s)\n' \
        "$STEP" "$TOTAL" "$RC" "$(elapsed "$START")"
      tail -15 "$LOG_DIR/package.log" | sed 's/^/    /'
      echo "    完整输出: $LOG_DIR/package.log"
    fi
  fi
fi
fi

# ── 收尾：还原被构建改写的 pubspec.lock ──────────────────────────────────────
LOCK_DIRTY_AFTER="$(git status --porcelain -- pubspec.lock 2>/dev/null)"
if [ -z "$LOCK_DIRTY_BEFORE" ] && [ -n "$LOCK_DIRTY_AFTER" ]; then
  git checkout -- pubspec.lock 2>/dev/null
  echo "已还原 pubspec.lock（构建按镜像重写了地址，与代码无关）"
fi

echo
if [ "$FAILED" -eq 0 ]; then
  if [ "$SKIP_TEST" -eq 1 ] || [ "$SKIP_PACKAGE" -eq 1 ]; then
    echo "结论: 已跑的门全部通过（有跳过项，收尾请完整跑一遍）"
  else
    echo "结论: 三道门全部通过，本次提交有效"
  fi
  exit 0
fi
echo "结论: 校验失败，修复后重新提交并重跑门禁（日志: ${LOG_DIR}）"
exit 1
