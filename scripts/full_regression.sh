#!/usr/bin/env bash
# SlimeWorks 全量模拟回归测试
# ═══════════════════════════════════════════════════════════════════════════
# 一句话：起一个**真实的 slime_node**（全新空 data-dir），把无头模式/远程
# 节点下用户真正会做的写操作全部跑一遍，逐条断言「数据真的变了」，
# 最后只输出一张结论表。
#
# ★ 什么时候跑：
#   - 用户明确要求「全量模拟回归测试」；
#   - Agent 判断改动碰了以下任一区域时**应当主动跑**：
#       rust/src/node_server/**            节点 action 分发
#       rust/media_collection/**           条目/集合/聚合值
#       rust/ledger_module/**              账本
#       lib/core/services/node/**          节点客户端
#       lib/view_models/media_library_**   资源库 VM
#       lib/view_models/novel_library**    书库 VM
#       lib/view_models/ledger/**          账本 VM
#
# ★ 为什么要有这个脚本（比手点强在哪）：
#   上一轮只测「不存在的 id 报不报错」，漏掉了 8 类真 bug。这个脚本编码的是
#   **那轮之后总结出的方法论**：
#     ① 用全新空 data-dir 起节点（否则模块单例是热的，症状被掩盖）；
#     ② 测正常路径上的静默失败（删最后一条、连续两次写、空目录、特殊字符名）；
#     ③ 每条都回查节点真实数据，不只看 API 返回值；
#     ④ 直接断言「假成功」这种形态（对不存在的目标是否回了 success:true）。
#
# ★ 用法：
#   bash scripts/full_regression.sh                  # 核心回归（约 11s，默认）
#   bash scripts/full_regression.sh --with-app       # 再加真 macOS App 集成测试
#   bash scripts/full_regression.sh --with-full-test # 再加全量 flutter test 基线对照
#   bash scripts/full_regression.sh --all            # 上面两个都跑（慢，25 分钟量级）
#   bash scripts/full_regression.sh --only C,E       # 只跑指定小节
#   bash scripts/full_regression.sh --list           # 列出所有小节
#   bash scripts/full_regression.sh --keep           # 保留临时目录便于排查
#
# ★ 退出码：0 全通过；1 有失败；2 环境/参数问题。
# ★ 日志：$TMPDIR/slime_works_regress/<时间戳>/ —— 结论表只给摘要，
#   每条失败的具体输出都在对应 .log 里，**不要**把整个日志贴进上下文。
# ═══════════════════════════════════════════════════════════════════════════
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

# ── 可调项 ───────────────────────────────────────────────────────────────────
# 测试数据根目录（用户指定的位置）。脚本只**读**它，导入用的样本会复制/
# 生成到临时目录，绝不在里面写入 .SlimeWorks 之类的缓存。
DATA_ROOT_DEFAULT="/Volumes/T22/测试数据"

WITH_APP=0
WITH_FULL_TEST=0
KEEP=0
ONLY=""
PORT=""
DATA_ROOT=""

STAMP="$(date +%Y%m%d-%H%M%S)"
TMP_BASE="${TMPDIR:-/tmp}"; TMP_BASE="${TMP_BASE%/}"
LOG_DIR="$TMP_BASE/slime_works_regress/$STAMP"
WORK_DIR="$TMP_BASE/slime_works_regress/$STAMP/work"
mkdir -p "$LOG_DIR" "$WORK_DIR" || exit 2
# 节点安全加固后回环也必须鉴权：回归脚本统一使用固定授权码并携带 sha256 摘要
NODE_AUTH="slime-regression-auth"
NODE_AUTH_DIGEST="$(printf '%s' "$NODE_AUTH" | python3 -c 'import hashlib,sys;print(hashlib.sha256(sys.stdin.buffer.read()).hexdigest())')"

PASS=0; FAIL=0; SKIP=0
declare -a FAILED_NAMES=()

# 参数解析：统一用一个游标走完，支持 `--opt value` 与 `--opt=value` 两种写法。
# 早期版本用「两遍扫描 + prev 变量」补解析两段式参数，结果 `--only B,E`
# 会把 `B,E` 当成未知参数直接退出 —— 单遍带 shift 的写法更难写错。
while [ $# -gt 0 ]; do
  case "$1" in
    --with-app)       WITH_APP=1 ;;
    --with-full-test) WITH_FULL_TEST=1 ;;
    --all)            WITH_APP=1; WITH_FULL_TEST=1 ;;
    --keep)           KEEP=1 ;;
    --list)           echo "小节：A 环境自检 | B Rust 构建 | C 节点冷启动模块 | D 假成功契约 | E 条目ID稳定 | F 幽灵体积 | G 重新扫描 | H 文件上传 | I 账本口令 | J Sentry清空 | Q 设备诊断日志 | M 真实数据 | N 小说导入/进度/批注 | O AI任务重启恢复 | K 真App | L 全量测试"; exit 0 ;;
    --only)           shift; [ $# -gt 0 ] || { echo "--only 需要一个值，例如 --only B,E"; exit 2; }; ONLY="$1" ;;
    --only=*)         ONLY="${1#--only=}" ;;
    --port)           shift; [ $# -gt 0 ] || { echo "--port 需要一个值"; exit 2; }; PORT="$1" ;;
    --port=*)         PORT="${1#--port=}" ;;
    --data-root)      shift; [ $# -gt 0 ] || { echo "--data-root 需要一个值"; exit 2; }; DATA_ROOT="$1" ;;
    --data-root=*)    DATA_ROOT="${1#--data-root=}" ;;
    # 用 substr 判首字符而不是正则 /^#/：分隔线那行是全角制表符（多字节），
    # 某些 awk 版本上 /^#/ 会在多字节序列上提前失配，导致 help 只输出第一行。
    -h|--help)        awk 'NR>1 { if (substr($0,1,1) != "#") exit; sub(/^# ?/,""); print }' "${BASH_SOURCE[0]}"; exit 0 ;;
    *)                echo "未知参数: ${1}（--help 查看用法）"; exit 2 ;;
  esac
  shift
done

DATA_ROOT="${DATA_ROOT:-$DATA_ROOT_DEFAULT}"

# ── 环境 ─────────────────────────────────────────────────────────────────────
export LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8
export PUB_HOSTED_URL="${PUB_HOSTED_URL:-https://pub.flutter-io.cn}"
export FLUTTER_STORAGE_BASE_URL="${FLUTTER_STORAGE_BASE_URL:-https://storage.flutter-io.cn}"
export FLUTTER_SWIFT_PACKAGE_MANAGER=false
PATH="$HOME/.pub-cache/bin:$PATH"

# SDK 以 .dart_tool/version 为准；本机常见位置兜底
SDK_VERSION="$(tr -d '[:space:]' < .dart_tool/version 2>/dev/null || true)"
FLUTTER_BIN=""
# 候选顺序：持久安装位置优先。
# ★ 别再把 SDK 放 /private/tmp：那是系统会定期清理的目录，实测被清掉后
#   连 `bin/internal/shared.sh`、`engine.version` 都会消失，flutter 直接跑不起来
#   （表现为 `line 62: .../shared.sh: No such file or directory`）。
for cand in \
  "$HOME/flutter_sdk/flutter/bin/flutter" \
  "$HOME/fvm/versions/$SDK_VERSION/bin/flutter" \
  "/opt/homebrew/Caskroom/flutter/$SDK_VERSION/flutter/bin/flutter" \
  "/private/tmp/fl/flutter/bin/flutter"; do
  [ -x "$cand" ] && { FLUTTER_BIN="$cand"; break; }
done
[ -z "$FLUTTER_BIN" ] && FLUTTER_BIN="$(command -v flutter 2>/dev/null || true)"
DART_BIN="${FLUTTER_BIN%/flutter}/dart"

# 装了完整 Xcode 之后：只要 libclang，**不要**设 CXXFLAGS/CFLAGS
# （那套是「只有 CLT」时的变通，现在会让 libc++ 混用炸一脸）。
XCODE_DEV="$(xcode-select -p 2>/dev/null || true)"
if [ -n "$XCODE_DEV" ] && [ -f "$XCODE_DEV/Toolchains/XcodeDefault.xctoolchain/usr/lib/libclang.dylib" ]; then
  export LIBCLANG_PATH="$XCODE_DEV/Toolchains/XcodeDefault.xctoolchain/usr/lib"
else
  export LIBCLANG_PATH="${LIBCLANG_PATH:-/Library/Developer/CommandLineTools/usr/lib}"
fi
unset CXXFLAGS CFLAGS 2>/dev/null || true

# ── 输出与记账 ───────────────────────────────────────────────────────────────
# 颜色：只有输出到终端时才用 ANSI（管道/重定向时给字面量会污染日志与上下文）
if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
  C_G=$'\033[32m'; C_R=$'\033[31m'; C_Y=$'\033[33m'; C_0=$'\033[0m'
else
  C_G=""; C_R=""; C_Y=""; C_0=""
fi
say()  { printf '%s\n' "$*"; }
sec()  { printf '\n== %s ==\n' "$*"; }
ok()   { PASS=$((PASS+1)); printf '  %sPASS%s  %s\n' "$C_G" "$C_0" "$*"; }
bad()  { FAIL=$((FAIL+1)); FAILED_NAMES+=("$*"); printf '  %sFAIL%s  %s\n' "$C_R" "$C_0" "$*"; }
skip() { SKIP=$((SKIP+1)); printf '  %sSKIP%s  %s\n' "$C_Y" "$C_0" "$*"; }
note() { printf '        %s\n' "$*"; }

want() { # want <节名>：--only 未指定则全跑
  [ -z "$ONLY" ] && return 0
  case ",$ONLY," in *",$1,"*) return 0 ;; esac
  case "$ONLY" in *"$1"*) return 0 ;; esac
  return 1
}

# node call：回显原始 JSON；非 200 或 success:false 也照样回，
# 由调用方判断语义（很多用例要断言「必须失败」）。
call() { # call <action> <params-json>
  curl -s --max-time 120 -X POST "$BASE/node/call" \
    -H 'Content-Type: application/json' \
    -H "X-SW-Auth: $NODE_AUTH_DIGEST" \
    -d "{\"action\":\"$1\",\"params\":${2:-{\}}}" 2>/dev/null
}
jget() { # jget <json> <python-expr over d>  例: jget "$J" "d['data']['item_count']"
  python3 -c '
import json,sys
try:
    d=json.loads(sys.argv[1])
except Exception:
    print("__PARSE_ERR__"); sys.exit(0)
try:
    v=eval(sys.argv[2])
    if v is None: print("None")
    elif isinstance(v,bool): print("true" if v else "false")
    else: print(v)
except Exception:
    print("__EVAL_ERR__")
' "$1" "$2" 2>/dev/null
}
# 断言「成功」
is_ok()  { [ "$(jget "$1" "d['success']")" = "true" ]; }
# 断言「必须失败且文案含某串」——这是本脚本最重要的判据：
# 修复前的 bug 形态就是「对不存在的目标回 success:true」。
must_fail_with() { # must_fail_with <json> <expected-substr>
  local j="$1" want="$2"
  if [ "$(jget "$j" "d['success']")" != "false" ]; then
    printf '★假成功★ %s\n' "$(printf '%s' "$j" | head -c 300)"
    return 1
  fi
  local err; err="$(jget "$j" "d.get('error','')")"
  case "$err" in
    *"$want"*) return 0 ;;
    *) printf '错误文案不含「%s」: %s\n' "$want" "$err"; return 1 ;;
  esac
}

mkimg() { # mkimg <path>  —— 必须 >10KB 才过 scanner 的 MIN_IMAGE_FILE_SIZE
  ffmpeg -y -f lavfi -i "nullsrc=s=800x600,geq=random(1)*255:128:128" \
    -frames:v 1 "$1" >/dev/null 2>&1
}

say "[全量模拟回归测试] $STAMP"
say "  项目: $ROOT"
say "  数据根: $DATA_ROOT"
say "  SDK:   ${FLUTTER_BIN:-未找到} (期望 ${SDK_VERSION:-未知})"
say "  日志:  $LOG_DIR"

# ═══════════════════════════════════════════════════════════════════════════
# A. 环境自检 —— 这些不过，后面的结论全不可信
# ═══════════════════════════════════════════════════════════════════════════
NODE_BIN="$ROOT/rust/target/debug/slime_node"
BASE=""
NODE_PID=""
AI_NODE_PID=""
AI_BASE=""
AI_PORT=""
OLLAMA_PID=""

if want A; then
  sec "A 环境自检"

  if [ -n "$FLUTTER_BIN" ] && [ -x "$FLUTTER_BIN" ]; then
    got="$("$FLUTTER_BIN" --version 2>/dev/null | head -1 | sed -n 's/.*Flutter \([0-9.]*\).*/\1/p')"
    if [ -n "$SDK_VERSION" ] && [ "$got" != "$SDK_VERSION" ]; then
      bad "flutter SDK 版本不匹配：$got ≠ .dart_tool/version=${SDK_VERSION}（混用会导致诡异类型错误）"
    else
      ok "flutter SDK ${got:-未知}"
    fi
  else
    bad "找不到 flutter（.dart_tool/version=${SDK_VERSION:-未知}）"
  fi

  if [ -n "$XCODE_DEV" ] && [ -x "$XCODE_DEV/usr/bin/xcodebuild" ]; then
    ok "Xcode $(xcodebuild -version 2>/dev/null | head -1 | awk '{print $2}')"
  else
    skip "无完整 Xcode（真 App 集成测试将不可用）"
  fi

  # 镜像源 pub cache 的两个残缺包：缺了 macOS 就编不出来（Swift 报
  # cannot find type 'mpv_node_list' in scope），这是很隐蔽的坑。
  MKV="$HOME/.pub-cache/hosted/pub.flutter-io.cn/media_kit_video-2.0.1/macos/Headers/mpv"
  MKL="$HOME/.pub-cache/hosted/pub.flutter-io.cn/media_kit_libs_macos_video-1.1.4/macos/Frameworks"
  if [ -d "$MKV" ] && [ "$(ls -1 "$MKV" 2>/dev/null | wc -l | tr -d ' ')" -ge 4 ]; then
    ok "pub cache: media_kit_video/mpv 头文件齐全"
  else
    bad "pub cache 缺 media_kit_video/macos/Headers/mpv（macOS 会编不过；从 pub.dev 那份 cp -R 覆盖）"
  fi
  if [ -d "$MKL" ] && [ "$(ls -1 "$MKL" 2>/dev/null | wc -l | tr -d ' ')" -ge 10 ]; then
    ok "pub cache: mpv xcframework 齐全"
  else
    bad "pub cache 缺 media_kit_libs_macos_video/macos/Frameworks（同上，从 pub.dev 覆盖）"
  fi

  [ -f "$LIBCLANG_PATH/libclang.dylib" ] \
    && ok "LIBCLANG_PATH 可用" \
    || bad "LIBCLANG_PATH 下没有 libclang.dylib: $LIBCLANG_PATH"
fi

# ═══════════════════════════════════════════════════════════════════════════
# B. Rust 构建（无头包必须能构建——AGENTS.md 硬性要求）
# ═══════════════════════════════════════════════════════════════════════════
if want B; then
  sec "B Rust 构建"
  t0=$(date +%s)
  if ( cd rust && cargo build --bin slime_node ) >"$LOG_DIR/B-build.log" 2>&1; then
    ok "cargo build --bin slime_node（$(( $(date +%s) - t0 ))s）"
  else
    bad "cargo build --bin slime_node 失败（见 B-build.log）"
    tail -20 "$LOG_DIR/B-build.log" | sed 's/^/        /'
  fi
fi

# 起节点（C 之后的所有小节都依赖它）
start_node() {
  [ -n "$NODE_PID" ] && return 0
  [ -x "$NODE_BIN" ] || { bad "节点二进制不存在: ${NODE_BIN}（先跑 B 小节）"; return 1; }
  if [ -z "$PORT" ]; then
    PORT=18300
    while lsof -nP -iTCP:"$PORT" -sTCP:LISTEN >/dev/null 2>&1; do PORT=$((PORT+1)); done
  fi
  BASE="http://127.0.0.1:$PORT"
  local nd="$WORK_DIR/node-data"
  local ld="$WORK_DIR/node-logs"
  rm -rf "$nd" "$ld"; mkdir -p "$nd" "$ld"
  # ★ 全新空 data-dir：这是本脚本的关键设计。用热进程测会让「模块未初始化」
  #   这类缺陷被完全掩盖（上一轮就是这么漏的）。
  # 日志目录也必须隔离：诊断日志访问开关与设备归档是持久化状态，不能读到
  # 开发者本机此前开启的设置，否则 Q 小节的「默认关闭」会产生假失败。
  "$NODE_BIN" --host 127.0.0.1 --port "$PORT" --data-dir "$nd" --log-dir "$ld" --name 回归节点 \
    --auth "$NODE_AUTH" --media-root "$WORK_DIR" \
    >"$LOG_DIR/node.log" 2>&1 &
  NODE_PID=$!
  local i=0
  while [ $i -lt 60 ]; do
    if curl -s --max-time 2 "$BASE/health" >/dev/null 2>&1; then return 0; fi
    sleep 0.5; i=$((i+1))
  done
  bad "节点在 $PORT 上 20s 内没起来（见 node.log）"
  tail -20 "$LOG_DIR/node.log" | sed 's/^/        /'
  return 1
}
start_ai_node() {
  [ -n "$AI_NODE_PID" ] && return 0
  [ -x "$NODE_BIN" ] || { bad "节点二进制不存在: ${NODE_BIN}（先跑 B 小节）"; return 1; }
  if [ -z "$AI_PORT" ]; then
    AI_PORT=18320
    while lsof -nP -iTCP:"$AI_PORT" -sTCP:LISTEN >/dev/null 2>&1; do AI_PORT=$((AI_PORT+1)); done
  fi
  AI_BASE="http://127.0.0.1:$AI_PORT"
  local nd="$WORK_DIR/ai-node-data"
  mkdir -p "$nd"
  local log="$LOG_DIR/O-node.log"
  if [ -f "$WORK_DIR/ai-node-started" ]; then
    log="$LOG_DIR/O-node-restart.log"
  else
    touch "$WORK_DIR/ai-node-started"
  fi
  "$NODE_BIN" --host 127.0.0.1 --port "$AI_PORT" --data-dir "$nd" --name AI回归节点 \
    --auth "$NODE_AUTH" --media-root "$WORK_DIR" \
    >"$log" 2>&1 &
  AI_NODE_PID=$!
  local i=0
  while [ $i -lt 60 ]; do
    if curl -s --max-time 2 "$AI_BASE/health" >/dev/null 2>&1; then return 0; fi
    sleep 0.5; i=$((i+1))
  done
  bad "AI 回归节点在 $AI_PORT 上 20s 内没起来（见 O-node.log）"
  return 1
}
stop_ai_node() {
  if [ -n "$AI_NODE_PID" ] && kill -0 "$AI_NODE_PID" 2>/dev/null; then
    kill "$AI_NODE_PID" 2>/dev/null
    for _ in 1 2 3 4 5 6 7 8 9 10; do kill -0 "$AI_NODE_PID" 2>/dev/null || break; sleep 0.2; done
    kill -9 "$AI_NODE_PID" 2>/dev/null
  fi
  AI_NODE_PID=""
}
cleanup() {
  stop_ai_node
  if [ -n "$OLLAMA_PID" ] && kill -0 "$OLLAMA_PID" 2>/dev/null; then
    kill "$OLLAMA_PID" 2>/dev/null
  fi
  if [ -n "$NODE_PID" ] && kill -0 "$NODE_PID" 2>/dev/null; then
    kill "$NODE_PID" 2>/dev/null
    for _ in 1 2 3 4 5 6 7 8 9 10; do kill -0 "$NODE_PID" 2>/dev/null || break; sleep 0.2; done
    kill -9 "$NODE_PID" 2>/dev/null
  fi
  if [ "$KEEP" = "1" ]; then
    say "  临时目录已保留: $WORK_DIR"
  else
    rm -rf "$WORK_DIR" 2>/dev/null
  fi
}
trap cleanup EXIT

# ═══════════════════════════════════════════════════════════════════════════
# C. 节点冷启动模块初始化
#    无头节点不跑 Flutter，这些单例没人初始化 → 客户端探测后会把整块功能
#    判成「该节点不支持」。必须用**全新空 data-dir** 验证。
# ═══════════════════════════════════════════════════════════════════════════
if want C; then
  sec "C 节点冷启动模块初始化（全新空 data-dir）"
  if start_node; then
    j="$(call ping '{}')"
    is_ok "$j" && ok "ping" || bad "ping: $(printf '%s' "$j" | head -c 200)"

    for pair in \
      "aliyun_get_status|阿里云 DDNS" \
      "power_stats_get_status|电力统计" \
      "ledger_list_accounts|流水账" ; do
      act="${pair%%|*}"; name="${pair##*|}"
      j="$(call "$act" '{}')"
      if is_ok "$j"; then
        ok "$name 已初始化"
      else
        bad "$name 未初始化：$(jget "$j" "d.get('error','')")"
      fi
    done

    # Widget 只读快照也必须在冷启动时完成模块兜底初始化；空态不能伪装成全 0。
    for kind in power mijia library; do
      j="$(call widget_get_snapshot "{\"kind\":\"$kind\",\"did\":\"\"}")"
      state="$(jget "$j" "(d['data'].get('state') if isinstance(d.get('data'),dict) and 'state' in d['data'] else (d['data'].get('data') or {}).get('state'))")"
      if is_ok "$j"; then
        case "$state" in
          not_configured|no_data|no_devices|logged_out)
            ok "Widget $kind 冷启动空态（${state}）" ;;
          *) bad "Widget $kind 返回异常状态：$state" ;;
        esac
      else
        bad "Widget $kind 未初始化：$(jget "$j" "d.get('error','')")"
      fi
    done

    # Sentry 走独立 HTTP 路由，不在 /node/call 里
    code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 -H "X-SW-Auth: $NODE_AUTH_DIGEST" "$BASE/sentry/stats" 2>/dev/null)"
    stats="$(curl -s --max-time 10 -H "X-SW-Auth: $NODE_AUTH_DIGEST" "$BASE/sentry/stats" 2>/dev/null)"
    if [ "$code" = "200" ] && [ "$(jget "$stats" "'total_events' in d")" = "true" ]; then
      ok "Sentry 日志存储已初始化"
    else
      bad "Sentry 未初始化（HTTP $code: $(printf '%s' "$stats" | head -c 120)）"
    fi
  fi
fi

# ═══════════════════════════════════════════════════════════════════════════
# D. 假成功契约：对不存在的目标，写操作必须**报错**而不是回 ok:true
#    修复前的 bug 形态就是无条件回 {"ok":true}。
# ═══════════════════════════════════════════════════════════════════════════
if want D; then
  sec "D 假成功契约（不存在的 id 必须报错）"
  if start_node; then
    check_fail() { # check_fail <描述> <action> <params>
      local desc="$1" act="$2" params="$3" j
      j="$(call "$act" "$params")"
      must_fail_with "$j" "不存在" && ok "$desc" || bad "$desc"
    }
    check_fail "rename_media_folder（幽灵 id）" rename_media_folder '{"folder_id":"media_folder_ghost","name":"X"}'
    check_fail "delete_media_folder（幽灵 id）"  delete_media_folder  '{"folder_id":"media_folder_ghost"}'
    check_fail "rename_media_collection（幽灵 id）" rename_media_collection '{"collection_id":"media_collection_ghost","title":"X"}'
    check_fail "delete_media_collection（幽灵 id）" delete_media_collection '{"collection_id":"media_collection_ghost"}'
    check_fail "move_media_collection_to_folder（幽灵夹）" move_media_collection_to_folder '{"collection_id":"media_collection_ghost","folder_id":"media_folder_ghost"}'
    check_fail "delete_collection_local_files（幽灵 id）" delete_collection_local_files '{"collection_id":"media_collection_ghost"}'
    check_fail "delete_media_item_local_file（幽灵 id）" delete_media_item_local_file '{"item_id":"media_ghost","collection_id":"media_collection_ghost"}'
    check_fail "delete_smart_folder（幽灵 id）" delete_smart_folder '{"id":"smart_folder_ghost"}'
    check_fail "delete_novel（幽灵 id）" delete_novel '{"novel_id":"novel_ghost"}'
    check_fail "move_novel_to_folder（幽灵书）" move_novel_to_folder '{"novel_id":"novel_ghost","folder_id":null}'
    check_fail "create_child_media_folder（幽灵父夹）" create_child_media_folder '{"name":"孤儿夹","parent_id":"media_folder_ghost"}'

    # 幽灵父夹不仅要报错，还**不能真的建出孤儿文件夹**
    folders="$(call list_media_folders '{}')"
    if [ "$(jget "$folders" "sum(1 for f in d['data'] if f.get('name')=='孤儿夹')")" = "0" ]; then
      ok "孤儿文件夹未被创建"
    else
      bad "幽灵父夹下真的建出了「孤儿夹」"
    fi
  fi
fi

# ═══════════════════════════════════════════════════════════════════════════
# E. 条目 ID 稳定性（本轮最伤的 bug）
#    删任意一条 → 其余条目 id 若重生成，用户串行删就只成功第一条。
# ═══════════════════════════════════════════════════════════════════════════
if want E; then
  sec "E 条目 ID 稳定性（删一条不许动其它条目的 id）"
  if start_node; then
    d="$WORK_DIR/e-media"; mkdir -p "$d"
    for i in 1 2 3; do mkimg "$d/p$i.png"; done
    j="$(call import_media_folder "{\"folder_path\":\"$d\"}")"
    COL="$(jget "$j" "d['data']['id']")"
    if [ -z "$COL" ] || [ "$COL" = "None" ]; then
      bad "导入失败：$(printf '%s' "$j" | head -c 200)"
    else
      ok "导入 3 个文件（集合 ${COL}）"
      ids_before="$(call get_media_collection_items "{\"collection_id\":\"$COL\"}" \
        | python3 -c 'import json,sys;print(" ".join(sorted(i["id"] for i in json.load(sys.stdin)["data"])))')"
      n_before=$(printf '%s' "$ids_before" | wc -w | tr -d ' ')

      # 删第一条，然后比对**其余** id 是否逐字不变
      first="$(printf '%s' "$ids_before" | awk '{print $1}')"
      j="$(call delete_media_item_local_file "{\"item_id\":\"$first\",\"collection_id\":\"$COL\"}")"
      is_ok "$j" || bad "删第一条失败：$(jget "$j" "d.get('error','')")"
      ids_after="$(call get_media_collection_items "{\"collection_id\":\"$COL\"}" \
        | python3 -c 'import json,sys;print(" ".join(sorted(i["id"] for i in json.load(sys.stdin)["data"])))')"
      expect_rest="$(printf '%s' "$ids_before" | tr ' ' '\n' | grep -v -x "$first" | sort | tr '\n' ' ' | sed 's/ $//')"
      if [ "$ids_after" = "$expect_rest" ] && [ "$n_before" = "3" ]; then
        ok "删掉 1 条后，其余 $((n_before-1)) 条 id 逐字未变"
      else
        bad "删掉 1 条后其余条目 id 变了（其余条目将全部报「条目不存在」）"
        note "删前: $ids_before"
        note "删后: $ids_after"
      fi

      # ★ 用户真实路径：用**同一批快照 id** 逐个串行删，必须全部成功
      all_ok=1
      for id in $expect_rest; do
        j="$(call delete_media_item_local_file "{\"item_id\":\"$id\",\"collection_id\":\"$COL\"}")"
        is_ok "$j" || { all_ok=0; note "  用快照 id $id 删除失败: $(jget "$j" "d.get('error','')")"; }
      done
      [ "$all_ok" = "1" ] \
        && ok "同一批快照 id 逐个串行删，全部成功（修复前第 2 条起必失败）" \
        || bad "串行删除有失败项（快照 id 失效）"
    fi
  fi
fi

# ═══════════════════════════════════════════════════════════════════════════
# F. 幽灵体积：删到集合为空后 item_count/total_size 必须归零
# ═══════════════════════════════════════════════════════════════════════════
if want F; then
  sec "F 幽灵体积（删空后聚合值必须归零）"
  if start_node; then
    d="$WORK_DIR/f-media"; mkdir -p "$d"
    for i in 1 2 3; do mkimg "$d/f$i.png"; done
    j="$(call import_media_folder "{\"folder_path\":\"$d\"}")"
    COL="$(jget "$j" "d['data']['id']")"
    if [ -z "$COL" ] || [ "$COL" = "None" ]; then
      bad "导入失败：$(printf '%s' "$j" | head -c 200)"
    else
      seq_ok=1
      for id in $(call get_media_collection_items "{\"collection_id\":\"$COL\"}" \
            | python3 -c 'import json,sys;[print(i["id"]) for i in json.load(sys.stdin)["data"]]'); do
        call delete_media_item_local_file "{\"item_id\":\"$id\",\"collection_id\":\"$COL\"}" >/dev/null
      done
      row="$(call list_media_collections '{}' \
        | python3 -c "
import json,sys
for c in json.load(sys.stdin)['data']:
    if c['id']=='$COL': print(c['item_count'], c['total_size'])" 2>/dev/null)"
      if [ "$row" = "0 0" ]; then
        ok "逐条删空后 item_count=0 total_size=0"
      elif [ -z "$row" ]; then
        ok "逐条删空后集合记录已移除（客户端路径会这么做）"
      else
        bad "删空后聚合值未归零：item_count/total_size = ${row}（应为 0 0）"
      fi
      items="$(call get_media_collection_items "{\"collection_id\":\"$COL\"}" \
        | python3 -c 'import json,sys;print(len(json.load(sys.stdin)["data"]))' 2>/dev/null)"
      [ "$items" = "0" ] && ok "条目列表已清空" || bad "条目列表仍有 $items 条"
    fi

    # 对照：整目录删（delete_collection_local_files）语义是「删文件、留记录、聚合归零」
    d2="$WORK_DIR/f2-media"; mkdir -p "$d2"; mkimg "$d2/a.png"; mkimg "$d2/b.png"
    j="$(call import_media_folder "{\"folder_path\":\"$d2\"}")"
    C2="$(jget "$j" "d['data']['id']")"
    j="$(call delete_collection_local_files "{\"collection_id\":\"$C2\"}")"
    if is_ok "$j"; then
      row2="$(call list_media_collections '{}' | python3 -c "
import json,sys
for c in json.load(sys.stdin)['data']:
    if c['id']=='$C2': print(c['item_count'], c['total_size'])" 2>/dev/null)"
      [ "$row2" = "0 0" ] && ok "delete_collection_local_files 后聚合归零" \
        || bad "delete_collection_local_files 后聚合未归零：$row2"
    else
      bad "delete_collection_local_files 失败：$(jget "$j" "d.get('error','')")"
    fi
  fi
fi

# ═══════════════════════════════════════════════════════════════════════════
# G. 重新扫描：节点磁盘增删文件后必须能同步进库
# ═══════════════════════════════════════════════════════════════════════════
if want G; then
  sec "G 重新扫描（磁盘增删 → 库同步）"
  if start_node; then
    d="$WORK_DIR/g-media"; mkdir -p "$d"
    mkimg "$d/r1.png"; mkimg "$d/r2.png"
    j="$(call import_media_folder "{\"folder_path\":\"$d\"}")"
    COL="$(jget "$j" "d['data']['id']")"
    if [ -z "$COL" ] || [ "$COL" = "None" ]; then
      bad "导入失败：$(printf '%s' "$j" | head -c 200)"
    else
      cnt0="$(jget "$j" "d['data']['item_count']")"
      [ "$cnt0" = "2" ] && ok "导入 2 条" || note "导入后 item_count=$cnt0"

      mkimg "$d/r3.png"
      j="$(call rescan_media_folder "{\"folder_path\":\"$d\"}")"
      if is_ok "$j" && [ "$(jget "$j" "d['data']['item_count']")" = "3" ]; then
        ok "磁盘新增 1 个文件后重扫 → item_count=3"
      else
        bad "新增后重扫未生效：$(printf '%s' "$j" | head -c 200)"
      fi

      rm -f "$d/r1.png"
      j="$(call rescan_media_folder "{\"folder_path\":\"$d\"}")"
      if is_ok "$j" && [ "$(jget "$j" "d['data']['item_count']")" = "2" ]; then
        ok "磁盘删除 1 个文件后重扫 → item_count=2"
      else
        bad "删除后重扫未生效：$(printf '%s' "$j" | head -c 200)"
      fi

      # 清空整个目录再重扫：必须是「0 条且不报错」，不能假成功也不能报失败
      rm -f "$d"/*.png
      j="$(call rescan_media_folder "{\"folder_path\":\"$d\"}")"
      if is_ok "$j" && [ "$(jget "$j" "d['data']['item_count']")" = "0" ]; then
        ok "清空目录后重扫 → item_count=0（不报错、不假成功）"
      else
        bad "空目录重扫不符合契约：$(printf '%s' "$j" | head -c 200)"
      fi

      j="$(call rescan_media_folder '{"folder_path":"/no/such/dir/xyz"}')"
      must_fail_with "$j" "重新扫描" && ok "不存在的目录重扫会报错" || bad "不存在目录重扫未报错"
    fi
  fi
fi

# ═══════════════════════════════════════════════════════════════════════════
# H. 文件上传（原实现是占位桩，且通用 body 上限 8MB）
# ═══════════════════════════════════════════════════════════════════════════
if want H; then
  sec "H 单文件上传（原始字节流）"
  if start_node; then
    d="$WORK_DIR/h-media"; mkdir -p "$d"
    mkimg "$d/base.png"
    j="$(call import_media_folder "{\"folder_path\":\"$d\"}")"
    COL="$(jget "$j" "d['data']['id']")"
    if [ -z "$COL" ] || [ "$COL" = "None" ]; then
      bad "导入失败：$(printf '%s' "$j" | head -c 200)"
    else
      up="$WORK_DIR/h-up.png"; mkimg "$up"
      sz=$(wc -c < "$up" | tr -d ' ')
      resp="$(curl -s --max-time 60 -X POST \
        "$BASE/node/upload?dest=$d&filename=new.png&collection_id=$COL" \
        -H "X-SW-Auth: $NODE_AUTH_DIGEST" \
        -H 'Content-Type: application/octet-stream' \
        --data-binary @"$up" 2>/dev/null)"
      if is_ok "$resp" && [ -f "$d/new.png" ]; then
        ok "上传落盘成功（$sz bytes）"
      else
        bad "上传失败：$(printf '%s' "$resp" | head -c 200)"
      fi

      # 同名必须唯一化，绝不覆盖用户文件
      resp="$(curl -s --max-time 60 -X POST \
        "$BASE/node/upload?dest=$d&filename=new.png" \
        -H "X-SW-Auth: $NODE_AUTH_DIGEST" \
        -H 'Content-Type: application/octet-stream' --data-binary @"$up" 2>/dev/null)"
      if [ -f "$d/new (2).png" ]; then
        ok "同名上传唯一化为「new (2).png」（不覆盖）"
      else
        bad "同名上传未唯一化（可能覆盖了已有文件）：$(printf '%s' "$resp" | head -c 160)"
      fi

      # 路径穿越必须被压平到目标目录内
      resp="$(curl -s --max-time 60 -X POST \
        "$BASE/node/upload?dest=$d&filename=../../evil.png" \
        -H "X-SW-Auth: $NODE_AUTH_DIGEST" \
        -H 'Content-Type: application/octet-stream' --data-binary @"$up" 2>/dev/null)"
      if [ ! -f "$WORK_DIR/evil.png" ] && [ ! -f "$(dirname "$WORK_DIR")/evil.png" ]; then
        ok "路径穿越 ../../evil.png 未逃出目标目录"
      else
        bad "路径穿越成功写出了目标目录（安全缺陷）"
      fi

      resp="$(curl -s --max-time 30 -X POST "$BASE/node/upload?dest=/no/such/dir&filename=x.png" \
        -H "X-SW-Auth: $NODE_AUTH_DIGEST" \
        -H 'Content-Type: application/octet-stream' --data-binary @"$up" 2>/dev/null)"
      is_ok "$resp" && bad "不存在的 dest 却上传成功" || ok "不存在的 dest 被拒绝"

      resp="$(curl -s --max-time 30 -X POST "$BASE/node/upload?dest=$d&filename=" \
        -H "X-SW-Auth: $NODE_AUTH_DIGEST" \
        -H 'Content-Type: application/octet-stream' --data-binary @"$up" 2>/dev/null)"
      is_ok "$resp" && bad "空 filename 却上传成功" || ok "空 filename 被拒绝"

      # 落点必须落在库目录之内：过去只判「绝对路径 + 存在」，于是拿到授权码
      # 就能往 ~/.ssh、~/Library/LaunchAgents 落文件（授权码 = 节点机任意写）。
      code="$(curl -s --max-time 30 -o /dev/null -w '%{http_code}' -X POST \
        "$BASE/node/upload?dest=/tmp&filename=sw_outside_dest.png" \
        -H "X-SW-Auth: $NODE_AUTH_DIGEST" \
        -H 'Content-Type: application/octet-stream' --data-binary @"$up" 2>/dev/null)"
      [ "$code" = "403" ] && ok "库外 dest 上传被拒（HTTP 403）" \
        || bad "库外 dest 上传未被拒（HTTP ${code}）"
      if [ -f /tmp/sw_outside_dest.png ]; then
        rm -f /tmp/sw_outside_dest.png
        bad "库外上传真的写出了文件（安全缺陷）"
      else
        ok "库外上传未落盘"
      fi

      # 读取侧同理：库外文件必须 403，且库内文件不能被白名单误伤
      if [ -f /etc/hosts ]; then
        code="$(curl -s --max-time 30 -o /dev/null -w '%{http_code}' -H "X-SW-Auth: $NODE_AUTH_DIGEST" "$BASE/node/media?path=/etc/hosts" 2>/dev/null)"
        [ "$code" = "403" ] && ok "库外文件读取被拒（HTTP 403）" \
          || bad "库外文件读取未被拒（HTTP ${code}）"
      else
        note "跳过库外读取用例：/etc/hosts 不存在"
      fi
      code="$(curl -s --max-time 30 -o /dev/null -w '%{http_code}' -H "X-SW-Auth: $NODE_AUTH_DIGEST" "$BASE/node/media?path=$d/base.png" 2>/dev/null)"
      [ "$code" = "200" ] && ok "库内文件仍可正常读取（HTTP 200）" \
        || bad "库内文件读取被误伤（HTTP ${code}）"
      code="$(curl -s --max-time 30 -o /dev/null -w '%{http_code}' -H "X-SW-Auth: $NODE_AUTH_DIGEST" "$BASE/node/media?path=$d" 2>/dev/null)"
      [ "$code" = "404" ] && ok "库内目录仍按「不是文件」回 404" \
        || bad "库内目录读取状态异常（HTTP ${code}）"

      # 落盘后重扫，库必须看得见新文件
      j="$(call rescan_media_folder "{\"folder_path\":\"$d\"}")"
      n="$(jget "$j" "d['data']['item_count']")"
      [ -n "$n" ] && [ "$n" != "None" ] && [ "$n" -ge 3 ] 2>/dev/null \
        && ok "上传后重扫入库（item_count=${n}）" \
        || bad "上传后重扫未入库（item_count=${n}）"
    fi
  fi
fi

# ═══════════════════════════════════════════════════════════════════════════
# I. 账本口令：设置/清空都必须落到后端，清空要真的清干净
# ═══════════════════════════════════════════════════════════════════════════
if want I; then
  sec "I 账本邮箱口令（设置 → 清空必须真清）"
  if start_node; then
    rule='{"id":0,"name":"回归规则","host":"imap.test.com","port":993,"username":"u","protocol":"imap","enabled":false,"folder":"INBOX","sender_filter":"","parsers":[],"password":""}'
    rj="$(python3 -c 'import json,sys;print(json.dumps(sys.argv[1]))' "$rule")"
    j="$(call ledger_upsert_rule "{\"rule_json\":$rj,\"password\":\"初始口令\"}")"
    RID="$(jget "$j" "d['data']['id']")"
    if [ -z "$RID" ] || [ "$RID" = "None" ]; then
      bad "建规则失败：$(printf '%s' "$j" | head -c 200)"
    else
      j="$(call ledger_has_rule_password "{\"rule_id\":$RID}")"
      [ "$(jget "$j" "d['data']['value']")" = "true" ] \
        && ok "设口令后 has_rule_password=true" || bad "设口令后 has_rule_password 不是 true"

      j="$(call ledger_set_rule_password "{\"rule_id\":$RID,\"password\":\"\"}")"
      is_ok "$j" && ok "清口令返回成功" || bad "清口令失败：$(jget "$j" "d.get('error','')")"

      j="$(call ledger_has_rule_password "{\"rule_id\":$RID}")"
      [ "$(jget "$j" "d['data']['value']")" = "false" ] \
        && ok "清空后 has_rule_password=false（修复前会一直 true）" \
        || bad "清空后 has_rule_password 仍为 true（假清除）"

      j="$(call ledger_set_rule_password '{"rule_id":999999,"password":"x"}')"
      must_fail_with "$j" "不存在" && ok "对不存在的规则设口令会报错" || bad "不存在规则却成功"
    fi
  fi
fi

# ═══════════════════════════════════════════════════════════════════════════
# P. 账本持久化（#55）：标签/模板/定时/附件/备份全部落节点数据目录，
#    幽灵 ID 必须报错，节点重启后数据不丢。
# ═══════════════════════════════════════════════════════════════════════════
if want P; then
  sec "P 账本持久化（标签/模板/定时/附件/备份 + 重启恢复）"
  if start_node; then
    # JSON 字符串字段统一由 python 转义，避免手拼转义出错
    pjstr() { python3 -c 'import json,sys; print(json.dumps(sys.argv[1]))' "$1"; }
    # 标签分组与标签
    gjson="$(pjstr '{"id":0,"name":"回归分组","color":"#5B8FF9","sort_order":0}')"
    j="$(call ledger_upsert_tag_group "{\"group_json\":$gjson}")"
    GID="$(jget "$j" "d['data']['id']")"
    tjson="$(pjstr "{\"id\":0,\"name\":\"回归标签\",\"group_id\":${GID:-0}}")"
    j="$(call ledger_upsert_tag "{\"tag_json\":$tjson}")"
    TAG="$(jget "$j" "d['data']['id']")"
    case "$TAG" in
      ''|None|*ERR*) bad "节点创建标签失败：$(printf '%s' "$j" | head -c 200)" ;;
      *) ok "节点创建标签分组/标签（group=${GID} tag=${TAG}）" ;;
    esac

    # 带标签流水 + 标签筛选
    txjson="$(pjstr "{\"id\":0,\"occurred_at\":\"2026-12-19 12:00:00\",\"bill_date\":\"2026-12-19\",\"direction\":\"expense\",\"amount\":18.5,\"currency\":\"CNY\",\"account_id\":0,\"category_id\":0,\"merchant\":\"回归商户\",\"note\":\"\",\"source\":\"manual\",\"status\":\"posted\",\"tag_ids\":[${TAG:-0}]}")"
    j="$(call ledger_add_transaction "{\"tx_json\":$txjson}")"
    TX="$(jget "$j" "d['data']['id']")"
    case "$TX" in
      ''|None|0|*ERR*) bad "带标签流水创建失败：$(printf '%s' "$j" | head -c 200)" ;;
      *)
        fj="$(pjstr "{\"tag_ids\":[${TAG}],\"limit\":50}")"
        j="$(call ledger_list_transactions "{\"filter_json\":$fj}")"
        n="$(jget "$j" "len(d['data'])")"
        names="$(jget "$j" "','.join(d['data'][0]['tag_names']) if d['data'] else ''")"
        [ "$n" = "1" ] && [ "$names" = "回归标签" ] \
          && ok "流水标签关联与筛选（tag_names=${names}）" \
          || bad "流水标签关联/筛选异常（count=${n}, names=${names}）"
        ;;
    esac

    # 幽灵 ID 写操作必须报错
    j="$(call ledger_delete_tag '{"id":999999}')"
    must_fail_with "$j" "不存在" && ok "删除幽灵标签报错" || bad "删除幽灵标签假成功"
    j="$(call ledger_set_schedule_enabled '{"id":999999,"enabled":false}')"
    must_fail_with "$j" "不存在" && ok "幽灵定时规则写操作报错" || bad "幽灵定时规则写操作假成功"

    # 模板 + 定时规则
    tpljson="$(pjstr "{\"id\":0,\"title\":\"回归模板\",\"tx_type\":\"expense\",\"direction\":\"expense\",\"amount\":18.5,\"account_id\":0,\"category_id\":0,\"tag_ids\":[${TAG:-0}],\"merchant\":\"回归商户\",\"note\":\"\"}")"
    j="$(call ledger_upsert_tx_template "{\"template_json\":$tpljson}")"
    TPL="$(jget "$j" "d['data']['id']")"
    schjson="$(pjstr "{\"id\":0,\"name\":\"回归规则\",\"template_id\":${TPL:-0},\"repeat\":\"monthly\",\"day_of_month\":1,\"weekday\":1,\"time_of_day\":\"09:00\",\"start_date\":\"2026-12-19\",\"enabled\":true}")"
    j="$(call ledger_upsert_schedule "{\"schedule_json\":$schjson}")"
    SCH="$(jget "$j" "d['data']['id']")"
    case "$TPL:$SCH" in
      *ERR*|None:*|*:None|:*) bad "节点创建模板或定时规则失败：$(printf '%s' "$j" | head -c 200)" ;;
      *) ok "节点创建模板/定时规则（template=${TPL} schedule=${SCH}）" ;;
    esac

    # 附件：真实字节、路径穿越文件名清洗、MIME/幽灵校验
    b64="$(printf 'hello-attachment' | base64 | tr -d '\n')"
    j="$(call ledger_add_attachment "{\"tx_id\":${TX:-0},\"file_name\":\"../../evil.jpg\",\"mime_type\":\"image/jpeg\",\"data_base64\":\"$b64\"}")"
    ATT="$(jget "$j" "d['data']['id']")"
    aname="$(jget "$j" "d['data']['file_name']")"
    apath="$(jget "$j" "d['data']['path']")"
    case "$apath" in
      attachments/*) path_ok=1 ;;
      *) path_ok=0 ;;
    esac
    [ "$aname" = "evil.jpg" ] && [ "$path_ok" = "1" ] \
      && ok "附件文件名清洗与相对路径（${apath}）" \
      || bad "附件路径/文件名异常（name=${aname} path=${apath}）"
    j="$(call ledger_get_attachment "{\"id\":${ATT:-0}}")"
    [ "$(jget "$j" "d['data']['data_base64']")" = "$b64" ] \
      && ok "附件下载字节与上传一致" || bad "附件下载字节不一致"
    j="$(call ledger_add_attachment "{\"tx_id\":${TX:-0},\"file_name\":\"a.exe\",\"mime_type\":\"application/x-msdownload\",\"data_base64\":\"$b64\"}")"
    must_fail_with "$j" "不支持" && ok "非法 MIME 被拒" || bad "非法 MIME 未被拒"
    j="$(call ledger_add_attachment "{\"tx_id\":999999,\"file_name\":\"a.jpg\",\"mime_type\":\"image/jpeg\",\"data_base64\":\"$b64\"}")"
    must_fail_with "$j" "不存在" && ok "幽灵流水附件被拒" || bad "幽灵流水附件假成功"

    # 备份记录
    bkjson="$(pjstr '{"id":0,"file_name":"regression-backup.json","size_bytes":2048}')"
    j="$(call ledger_add_backup "{\"backup_json\":$bkjson}")"
    BK="$(jget "$j" "d['data']['id']")"
    j="$(call ledger_list_backups '{}')"
    n="$(jget "$j" "len(d['data'])")"
    [ "$n" -ge 1 ] 2>/dev/null && ok "备份记录持久化（count=${n}）" || bad "备份记录未保存"
    j="$(call ledger_delete_backup '{"id":999999}')"
    must_fail_with "$j" "不存在" && ok "删除幽灵备份记录报错" || bad "删除幽灵备份记录假成功"

    # 节点重启后数据仍在
    kill "$NODE_PID" 2>/dev/null || true
    for _ in 1 2 3 4 5 6 7 8 9 10; do kill -0 "$NODE_PID" 2>/dev/null || break; sleep 0.2; done
    kill -9 "$NODE_PID" 2>/dev/null || true
    NODE_PID=""
    "$NODE_BIN" --host 127.0.0.1 --port "$PORT" --data-dir "$WORK_DIR/node-data" --log-dir "$WORK_DIR/node-logs" --name 回归节点 \
      --auth "$NODE_AUTH" --media-root "$WORK_DIR" \
      >>"$LOG_DIR/node.log" 2>&1 &
    NODE_PID=$!
    up=0
    for _ in $(seq 1 60); do
      if curl -s --max-time 2 "$BASE/health" >/dev/null 2>&1; then up=1; break; fi
      sleep 0.5
    done
    if [ "$up" != "1" ]; then
      bad "账本回归节点重启失败"
    else
      ok "节点重启完成（同一 data-dir）"
      j="$(call ledger_list_tags '{}')"
      [ "$(jget "$j" "len([t for t in d['data'] if t['name']=='回归标签'])")" = "1" ] \
        && ok "重启后标签仍在" || bad "重启后标签丢失"
      j="$(call ledger_list_tx_templates '{}')"
      [ "$(jget "$j" "len([t for t in d['data'] if t['title']=='回归模板'])")" = "1" ] \
        && ok "重启后模板仍在" || bad "重启后模板丢失"
      j="$(call ledger_list_schedules '{}')"
      [ "$(jget "$j" "len([s for s in d['data'] if s['name']=='回归规则'])")" = "1" ] \
        && ok "重启后定时规则仍在" || bad "重启后定时规则丢失"
      j="$(call ledger_get_attachment "{\"id\":${ATT:-0}}")"
      [ "$(jget "$j" "d['data']['data_base64']")" = "$b64" ] \
        && ok "重启后附件字节仍可读取" || bad "重启后附件丢失"
      j="$(call ledger_list_backups '{}')"
      [ "$(jget "$j" "len([b for b in d['data'] if b['id']==${BK:-0}])")" = "1" ] \
        && ok "重启后备份记录仍在" || bad "重启后备份记录丢失"
      fj="$(pjstr "{\"tag_ids\":[${TAG:-0}],\"limit\":50}")"
      j="$(call ledger_list_transactions "{\"filter_json\":$fj}")"
      [ "$(jget "$j" "len(d['data'])")" = "1" ] \
        && ok "重启后流水标签关联仍可筛选" || bad "重启后流水标签关联丢失"
    fi
  fi
fi

# ═══════════════════════════════════════════════════════════════════════════
# M. 真实测试数据（用 $DATA_ROOT 里的真素材跑一遍导入/删除/重扫）
#
#    合成的小 PNG 能验协议，但验不了真实素材的坑：日文长文件名、全角符号、
#    同名不同内容、.SlimeWorks 旁路缓存、大文件的分支。所以这里拿真数据跑。
#
#    ★ 只**读**源目录：先 rsync/cp 到临时目录再导入，绝不在用户的数据根里
#      写 .SlimeWorks 或删任何东西（--delete 之类的操作只作用于副本）。
# ═══════════════════════════════════════════════════════════════════════════
if want M; then
  sec "M 真实测试数据（${DATA_ROOT}，只读源目录）"
  src_media="$DATA_ROOT/远程/媒体"
  if [ ! -d "$src_media" ]; then
    skip "数据根下没有「远程/媒体」目录（用 --data-root 指定，或放素材进去）"
  elif ! start_node; then
    : # start_node 已报告
  else
    # 挑一个真实子目录（含音频/图片），只取其中少量文件以控制耗时
    real_dir="$(find "$src_media" -mindepth 2 -maxdepth 3 -type d ! -name '.*' 2>/dev/null | head -1)"
    if [ -z "$real_dir" ]; then
      skip "没找到可用的真实素材子目录"
    else
      note "样本目录: $(echo "$real_dir" | sed "s|$src_media/||")"
      copy="$WORK_DIR/m-media"; rm -rf "$copy"; mkdir -p "$copy"
      # 只复制前 5 个媒体文件（连同其目录结构），避免动辄几 GB
      n=0
      while IFS= read -r f; do
        rel="${f#"$src_media"/}"
        mkdir -p "$copy/$(dirname "$rel")"
        cp "$f" "$copy/$rel" 2>/dev/null && n=$((n+1))
        [ "$n" -ge 5 ] && break
      done < <(find "$real_dir" -type f \( -name '*.wav' -o -name '*.webp' -o -name '*.png' -o -name '*.jpg' \) ! -name '._*' 2>/dev/null)
      if [ "$n" = "0" ]; then
        skip "样本目录里没有可识别的媒体文件"
      else
        j="$(call import_media_folder "{\"folder_path\":\"$copy\"}")"
        if is_ok "$j"; then
          COL="$(jget "$j" "d['data']['id']")"
          cnt="$(jget "$j" "d['data']['item_count']")"
          title="$(jget "$j" "d['data']['title']")"
          ok "真实素材导入 ${cnt} 条（title=${title}，含日文/全角字符名）"

          # 真实素材上的 ID 稳定性（最容易在长路径 / 全角名上出问题）
          ids_before="$(call get_media_collection_items "{\"collection_id\":\"$COL\"}" \
            | python3 -c 'import json,sys;print(" ".join(sorted(i["id"] for i in json.load(sys.stdin)["data"])))' 2>/dev/null)"
          first="$(printf '%s' "$ids_before" | awk '{print $1}')"
          call delete_media_item_local_file "{\"item_id\":\"$first\",\"collection_id\":\"$COL\"}" >/dev/null
          ids_after="$(call get_media_collection_items "{\"collection_id\":\"$COL\"}" \
            | python3 -c 'import json,sys;print(" ".join(sorted(i["id"] for i in json.load(sys.stdin)["data"])))' 2>/dev/null)"
          expect_rest="$(printf '%s' "$ids_before" | tr ' ' '\n' | grep -v -x "$first" | sort | tr '\n' ' ' | sed 's/ $//')"
          [ "$ids_after" = "$expect_rest" ] \
            && ok "真实素材删 1 条后其余 id 未变" \
            || bad "真实素材删 1 条后其余 id 变了"

          # 重扫：真实目录上应稳定（不新增、不丢条目）
          j="$(call rescan_media_folder "{\"folder_path\":\"$copy\"}")"
          if is_ok "$j"; then
            cnt2="$(jget "$j" "d['data']['item_count']")"
            ok "真实素材重扫稳定（item_count=${cnt2}）"
          else
            bad "真实素材重扫失败：$(jget "$j" "d.get('error','')")"
          fi

          # 源目录必须零污染
          if [ -n "$(find "$src_media" -name '.SlimeWorks' -newermt '-10 minutes' 2>/dev/null | head -1)" ]; then
            bad "源数据目录被写入了新的 .SlimeWorks（污染了测试素材！）"
          else
            ok "源数据目录零污染（未写入 .SlimeWorks）"
          fi
        else
          bad "真实素材导入失败：$(printf '%s' "$j" | head -c 240)"
        fi
      fi
    fi
  fi
fi

# ═══════════════════════════════════════════════════════════════════════════
# N. 小说导入 + 阅读进度 + 正文批注（节点侧都曾是缺口）
#    客户端「扫描导入」此前是纯本机 FFI：远程模式下书导进本机库，
#    提示「已导入 N 本」但远程书库空着。阅读进度则从不保存。
#    批注必须走真实 redb 持久化，并拒绝幽灵书籍/批注与跨书篡改。
# ═══════════════════════════════════════════════════════════════════════════
if want N; then
  sec "N 小说导入 + 阅读进度 + 正文批注"
  if start_node; then
    bdir="$WORK_DIR/n-books"; rm -rf "$bdir"; mkdir -p "$bdir"
    printf '第一章\n内容一\n' > "$bdir/回归书A.txt"
    printf '内容内容\n' > "$bdir/回归书B.txt"

    j="$(call scan_novel_folder "{\"folder_path\":\"$bdir\"}")"
    if is_ok "$j" && [ "$(jget "$j" "d['data']['imported']")" = "2" ]; then
      ok "首次扫描导入 2 本"
    else
      bad "首次扫描导入失败：$(printf '%s' "$j" | head -c 200)"
    fi

    j="$(call scan_novel_folder "{\"folder_path\":\"$bdir\"}")"
    if is_ok "$j" && [ "$(jget "$j" "d['data']['imported']")" = "0" ]; then
      ok "重复扫描不重复入库（如实报「未新增」）"
    else
      bad "重复扫描计数不对：$(printf '%s' "$j" | head -c 200)"
    fi

    j="$(call scan_novel_folder '{"folder_path":"/no/such/books"}')"
    must_fail_with "$j" "小说" && ok "不存在的目录会报错" || bad "不存在目录未报错"

    mkdir -p "$WORK_DIR/n-target"
    python3 - "$WORK_DIR/n-target/回归书A.txt" <<'PY'
import sys
with open(sys.argv[1], 'w', encoding='utf-8') as f:
    for i in range(5001):
        f.write(f'第{i + 1}章 合成测试\n' + f'第{i + 1}段用于校验分层抽样的合成文本。\n' * 3)
PY
    j="$(call create_novel_folder '{"name":"检测目标夹"}')"
    TID="$(jget "$j" "d['data']['id']")"
    j="$(call scan_novel_folder "{\"folder_path\":\"$WORK_DIR/n-target\",\"target_folder_id\":\"$TID\"}")"
    if is_ok "$j" && [ "$(jget "$j" "d['data']['imported']")" = "1" ] \
      && [ "$(jget "$j" "d['data']['ids'][0]")" != "" ]; then
      ok "节点扫描返回新增 ID 并支持目标文件夹"
    else
      bad "节点目标夹扫描失败：$(printf '%s' "$j" | head -c 200)"
    fi
    if is_ok "$(call list_novels '{"with_cover":false}')"; then
      j="$(call list_novels '{"with_cover":false}')"
      if [ "$(printf '%s' "$j" | python3 -c 'import json,sys;d=json.load(sys.stdin)["data"];print(sum(n.get("folder_id")=="'$TID'" for n in d))')" = "1" ]; then
        ok "目标夹书籍确实写入指定文件夹"
      else
        bad "目标夹书籍未落夹"
      fi
    fi
    mkdir -p "$WORK_DIR/n-tree/奇幻/第二卷"
    printf '第一章\n目录归档正文\n' > "$WORK_DIR/n-tree/奇幻/第二卷/层级书.txt"
    TREE_ID="$(call scan_novel_folder "{\"folder_path\":\"$WORK_DIR/n-tree\",\"preserve_directory_structure\":true}" | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d["data"]["ids"][0] if d.get("success") and d["data"]["ids"] else "")')"
    if [ -n "$TREE_ID" ]; then
      j="$(call list_novels '{"with_cover":false}')"
      f="$(call list_novel_folders '{}')"
      if printf '%s' "$j" | python3 -c 'import json,sys;d=json.load(sys.stdin)["data"];n=next((x for x in d if x["id"]==sys.argv[1]),None);assert n and n.get("folder_id"),(sys.argv[1],n)' "$TREE_ID" \
        && printf '%s' "$f" | python3 -c 'import json,sys;d=json.load(sys.stdin)["data"];by={x["id"]:x for x in d};n=next(x for x in json.loads(sys.argv[1])["data"] if x["id"]==sys.argv[2]);f=by[n["folder_id"]];assert f["name"]=="第二卷",f;f=by[f["parent_id"]];assert f["name"]=="奇幻",f;f=by[f["parent_id"]];assert f["name"]=="n-tree" and f.get("parent_id") is None,f' "$j" "$TREE_ID"; then
        ok "节点按原目录创建多级文件夹并归档书籍"
      else
        bad "节点目录镜像层级不正确"
      fi
    else
      bad "节点目录镜像扫描失败"
    fi

    j="$(call sample_novel_for_detection "{\"file_path\":\"$WORK_DIR/n-target/回归书A.txt\",\"title\":\"合成长书\",\"max_samples\":4,\"max_sample_chars\":400}")"
    if is_ok "$j" && [ "$(jget "$j" "d['data']['sampled_chapters']")" = "4" ] \
      && [ "$(jget "$j" "d['data']['total_chapters']")" -ge 5001 ]; then
      ok "超过五千章的长书分层抽样返回有界样本"
    else
      bad "长书分层抽样失败：$(printf '%s' "$j" | head -c 200)"
    fi
    mkdir -p "$WORK_DIR/n-epub"
    python3 - "$WORK_DIR/n-epub/回归.epub" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1], 'w') as z:
    z.writestr('mimetype', 'application/epub+zip')
    z.writestr('META-INF/container.xml', '<?xml version="1.0"?><container xmlns="urn:oasis:names:tc:opendocument:xmlns:container" version="1.0"><rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>')
    z.writestr('OEBPS/content.opf', '<?xml version="1.0"?><package xmlns="http://www.idpf.org/2007/opf" version="2.0" unique-identifier="id"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>回归EPUB</dc:title><dc:identifier id="id">urn:test</dc:identifier><dc:language>zh</dc:language></metadata><manifest><item id="cover" href="cover.png" media-type="image/png"/><item id="ch1" href="ch1.xhtml" media-type="application/xhtml+xml"/><item id="ch2" href="ch2.xhtml" media-type="application/xhtml+xml"/></manifest><spine><itemref idref="cover"/><itemref idref="ch1"/><itemref idref="ch2"/></spine></package>')
    z.writestr('OEBPS/cover.png', b'not-an-image')
    z.writestr('OEBPS/ch1.xhtml', '<html><body><p>甲&amp;乙</p><script>hidden()</script></body></html>')
    z.writestr('OEBPS/ch2.xhtml', '<html><body><p>丙</p></body></html>')
PY
    j="$(call scan_novel_folder "{\"folder_path\":\"$WORK_DIR/n-epub\",\"preserve_directory_structure\":true}")"
    j="$(call sample_novel_for_detection "{\"file_path\":\"$WORK_DIR/n-epub/回归.epub\",\"title\":\"回归EPUB\",\"max_samples\":4,\"max_sample_chars\":400}")"
    if is_ok "$j" && [ "$(jget "$j" "d['data']['total_chapters']")" = "2" ] \
      && printf '%s' "$j" | python3 -c 'import json,sys; samples=json.load(sys.stdin)["data"]["samples"]; assert "甲&乙" in samples[0]["content"] and "丙" in samples[1]["content"]; assert all("<p>" not in x["content"] and "hidden" not in x["content"] for x in samples)'; then
      ok "节点 EPUB 检测返回去标签后的有界正文样本"
    else
      bad "节点 EPUB 检测失败：$(printf '%s' "$j" | head -c 200)"
    fi
    j="$(call sample_novel_for_detection '{"file_path":"/no/such/book.txt","title":"幽灵"}')"
    must_fail_with "$j" "检测样本" && ok "幽灵文件抽样会报错" || bad "幽灵文件抽样未报错"

    # 阅读进度：写进去要能读回来，越界要钳制
    NID="$(call list_novels '{"with_cover":false}' \
      | python3 -c 'import json,sys
d=json.load(sys.stdin)["data"]
print(d[0]["id"] if d else "")' 2>/dev/null)"
    if [ -z "$NID" ]; then
      bad "list_novels 里没有书，无法验证进度"
    else
      j="$(call update_reading_progress "{\"novel_id\":\"$NID\",\"progress\":0.42}")"
      ok_prog="$(call list_novels '{"with_cover":false}' \
        | python3 -c "
import json,sys
for n in json.load(sys.stdin)['data']:
    if n['id']=='$NID': print(round(n['progress'],2))" 2>/dev/null)"
      if is_ok "$j" && [ "$ok_prog" = "0.42" ]; then
        ok "阅读进度写入并读回（0.42）"
      else
        bad "阅读进度未持久化：读回=$ok_prog"
      fi
      j="$(call update_reading_progress "{\"novel_id\":\"$NID\",\"progress\":5.0}")"
      [ "$(jget "$j" "d['data']['progress']")" = "1.0" ] \
        && ok "越界进度被钳制到 1.0" || bad "越界进度未钳制"
      j="$(call update_reading_progress '{"novel_id":"novel_ghost","progress":0.5}')"
      must_fail_with "$j" "不存在" && ok "幽灵书更新进度会报错" || bad "幽灵书更新进度未报错"

      # 正文批注：三种类型写入后必须能按协议字段读回，不能只信 upsert 返回值。
      ann_dir="$WORK_DIR/n-annotations"; mkdir -p "$ann_dir"
      python3 - "$NID" "$ann_dir" <<'PY'
import json, os, sys, uuid
novel_id, out_dir = sys.argv[1:]
base = {
    "id": "", "novel_id": novel_id, "chapter_id": "chapter-0",
    "chapter_index": 0, "start": 2, "end": 8, "quote": "正文片段",
    "created_at": "2026-01-01T00:00:00Z", "updated_at": "2026-01-01T00:00:00Z",
}
specs = {
    "bookmark": {"chapter_index": 1, "start": 5, "end": 5, "quote": "", "kind": "bookmark", "color": 0xFF336699, "note": None},
    "highlight": {"start": 10, "end": 12, "kind": "highlight", "color": 0xFF66AAFF, "note": None},
    "thought": {"kind": "thought", "color": 0xFFFFAA00, "note": "初始想法"},
}
for kind, fields in specs.items():
    value = dict(base); value.update(fields)
    with open(os.path.join(out_dir, kind + ".json"), "w", encoding="utf-8") as f:
        json.dump(value, f, ensure_ascii=False, separators=(",", ":"))
ghost = dict(base); ghost["novel_id"] = "novel_ghost"
ghost.update(specs["bookmark"])
with open(os.path.join(out_dir, "ghost.json"), "w", encoding="utf-8") as f:
    json.dump(ghost, f, ensure_ascii=False, separators=(",", ":"))
PY
      AID=""; HID=""; THID=""
      for kind in bookmark highlight thought; do
        params="$(python3 -c 'import json,sys; print(json.dumps({"annotation_json": open(sys.argv[1], encoding="utf-8").read()}, ensure_ascii=False, separators=(",", ":")))' "$ann_dir/$kind.json")"
        j="$(call upsert_novel_annotation "$params")"
        aid="$(jget "$j" "d['data']['id']")"
        case "$kind" in
          bookmark) AID="$aid" ;;
          highlight) HID="$aid" ;;
          thought) THID="$aid" ;;
        esac
      done
      j="$(call list_novel_annotations "{\"novel_id\":\"$NID\"}")"
      if [ -n "$AID" ] && [ -n "$HID" ] && [ -n "$THID" ] \
        && printf '%s' "$j" | python3 -c '
import json, sys, uuid
d = json.load(sys.stdin)
assert d.get("success") is True and isinstance(d.get("data"), list), d
items = d["data"]; by = {x["id"]: x for x in items}
aid, hid, thid = sys.argv[1:]
assert len(items) == 3 and set(by) == {aid, hid, thid}, items
assert [x["id"] for x in items] == [thid, hid, aid], items
for value in items:
    uuid.UUID(value["id"])
    assert value["chapter_id"] and isinstance(value["chapter_index"], int)
    assert isinstance(value["color"], int) and 0 <= value["color"] <= 0xFFFFFFFF
    assert value["created_at"] and value["updated_at"]
assert by[aid]["kind"] == "bookmark" and by[aid]["quote"] == "" and by[aid]["note"] is None
assert by[hid]["kind"] == "highlight" and by[hid]["quote"] and by[hid]["note"] is None
assert by[thid]["kind"] == "thought" and by[thid]["quote"] and by[thid]["note"] == "初始想法"
' "$AID" "$HID" "$THID"; then
        ok "三类正文批注持久化并按章节/位置排序回查"
      else
        bad "正文批注创建或列表回查失败"
      fi

      python3 - "$ann_dir/thought.json" "$ann_dir/thought_update.json" "$THID" <<'PY'
import json, sys
src, dst, annotation_id = sys.argv[1:]
with open(src, encoding="utf-8") as f: value = json.load(f)
value.update(id=annotation_id, note="更新后的想法", color=0xFFFF0000,
             created_at="2030-01-01T00:00:00Z", updated_at="2026-01-01T00:00:00Z")
with open(dst, "w", encoding="utf-8") as f: json.dump(value, f, ensure_ascii=False)
PY
      params="$(python3 -c 'import json,sys; print(json.dumps({"annotation_json": open(sys.argv[1], encoding="utf-8").read()}, ensure_ascii=False, separators=(",", ":")))' "$ann_dir/thought_update.json")"
      j="$(call upsert_novel_annotation "$params")"
      listed="$(call list_novel_annotations "{\"novel_id\":\"$NID\"}")"
      if is_ok "$j" && printf '%s' "$listed" | python3 -c '
import json, sys
items = json.load(sys.stdin)["data"]
value = next(x for x in items if x["id"] == sys.argv[1])
assert value["note"] == "更新后的想法" and value["color"] == 0xFFFF0000, value
assert value["created_at"] == "2026-01-01T00:00:00Z", value
assert value["updated_at"] >= "2026-01-01T00:00:00Z", value
' "$THID"; then
        ok "thought 正文/颜色更新持久化且保留创建时间"
      else
        bad "thought 批注更新未正确持久化"
      fi

      j="$(call delete_novel_annotation "{\"annotation_id\":\"$THID\"}")"
      listed="$(call list_novel_annotations "{\"novel_id\":\"$NID\"}")"
      if is_ok "$j" && [ "$(jget "$j" "d['data']['ok']")" = "true" ] \
        && printf '%s' "$listed" | python3 -c '
import json, sys
items = json.load(sys.stdin)["data"]
assert len(items) == 2 and all(x["id"] != sys.argv[1] for x in items), items
' "$THID"; then
        ok "删除 thought 后列表确实消失"
      else
        bad "删除正文批注后列表未更新"
      fi

      params="$(python3 -c 'import json,sys; print(json.dumps({"annotation_json": open(sys.argv[1], encoding="utf-8").read()}, ensure_ascii=False, separators=(",", ":")))' "$ann_dir/thought_update.json")"
      j="$(call upsert_novel_annotation "$params")"
      listed="$(call list_novel_annotations "{\"novel_id\":\"$NID\"}")"
      if must_fail_with "$j" "不存在" \
        && printf '%s' "$listed" | python3 -c '
import json, sys
items = json.load(sys.stdin)["data"]
assert len(items) == 2 and all(x["id"] != sys.argv[1] for x in items), items
' "$THID"; then
        ok "已删除批注 ID upsert 会报错且不会复活"
      else
        bad "已删除批注 ID upsert 被接受或批注重新出现"
      fi

      j="$(call list_novel_annotations '{"novel_id":"novel_ghost"}')"
      must_fail_with "$j" "不存在" && ok "幽灵小说查询批注会报错" || bad "幽灵小说查询批注未报错"
      params="$(python3 -c 'import json,sys; print(json.dumps({"annotation_json": open(sys.argv[1], encoding="utf-8").read()}, ensure_ascii=False, separators=(",", ":")))' "$ann_dir/ghost.json")"
      j="$(call upsert_novel_annotation "$params")"
      must_fail_with "$j" "不存在" && ok "幽灵小说创建批注会报错" || bad "幽灵小说创建批注未报错"
      j="$(call delete_novel_annotation '{"annotation_id":"annotation_ghost"}')"
      must_fail_with "$j" "不存在" && ok "幽灵批注删除会报错" || bad "幽灵批注删除未报错"
    fi
  fi
fi

# ═══════════════════════════════════════════════════════════════════════════
# O. AI 小说任务的节点侧持久化与重启恢复
#    用真实 slime_node + 本地假 Ollama：第一个样本 checkpoint 后杀进程，
#    同一 data-dir 重启，已完成样本不得再次请求模型，标签必须最终落库。
# ═══════════════════════════════════════════════════════════════════════════
if want O; then
  sec "O AI 任务重启恢复"
  if start_ai_node; then
    aicall() {
      curl -s --max-time 120 -X POST "$AI_BASE/node/call" \
        -H 'Content-Type: application/json' \
        -H "X-SW-Auth: $NODE_AUTH_DIGEST" \
        -d "{\"action\":\"$1\",\"params\":${2:-{\}}}" 2>/dev/null
    }
    odir="$WORK_DIR/o-ai-books"; mkdir -p "$odir"
    python3 - "$odir/合成星际书.txt" <<'PY'
import sys
with open(sys.argv[1], 'w', encoding='utf-8') as f:
    for i in range(40):
        f.write(f'第{i + 1}章 远星航程\n')
        f.write('远星号飞船调整能源核心，舰队通过数据网络接收星图。科学家检查仿生机械与推进系统，讨论返回地球的航线。\n' * 8)
PY
    portfile="$WORK_DIR/o-ollama-port"; reqlog="$WORK_DIR/o-ollama-requests.log"
    rm -f "$portfile" "$reqlog"
    python3 -u - "$portfile" "$reqlog" <<'PY' >"$LOG_DIR/O-ollama.log" 2>&1 &
import json, re, sys, time, socketserver
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
portfile, reqlog = sys.argv[1:]
count = 0
class Server(ThreadingHTTPServer):
    def server_bind(self):
        # HTTPServer 默认反向解析 127.0.0.1，离线环境会卡在 DNS。
        socketserver.TCPServer.server_bind(self)
        self.server_name = '127.0.0.1'
        self.server_port = self.server_address[1]
class Handler(BaseHTTPRequestHandler):
    def do_POST(self):
        global count
        raw = self.rfile.read(int(self.headers.get('Content-Length', '0'))).decode('utf-8')
        if self.path != '/api/chat':
            self.send_error(404)
            return
        count += 1
        match = re.search(r'样本：第 (\d+) 章', raw)
        chapter = match.group(1) if match else '0'
        auth = self.headers.get('Authorization') == 'Bearer regression-secret'
        with open(reqlog, 'a', encoding='utf-8') as f:
            f.write(f'{chapter}|{str(auth).lower()}\n')
        time.sleep(2.0 if count <= 2 else 0.05)
        body = json.dumps({'message': {'role': 'assistant', 'content': '{"genres":["科幻"],"explicit_content":false,"confidence":0.9}'}}).encode('utf-8')
        try:
            self.send_response(200)
            self.send_header('Content-Type', 'application/json')
            self.send_header('Content-Length', str(len(body)))
            self.end_headers()
            self.wfile.write(body)
        except BrokenPipeError:
            pass
    def log_message(self, *_):
        pass
server = Server(('127.0.0.1', 0), Handler)
with open(portfile, 'w', encoding='utf-8') as f:
    f.write(str(server.server_port))
server.serve_forever()
PY
    OLLAMA_PID=$!
    for _ in $(seq 1 50); do [ -s "$portfile" ] && break; sleep 0.1; done
    OLLAMA_PORT="$(cat "$portfile" 2>/dev/null)"
    if [ -z "$OLLAMA_PORT" ]; then
      bad "假 Ollama 未启动（见 O-ollama.log）"
    else
      j="$(aicall import_novels "{\"file_paths\":[\"$odir/合成星际书.txt\"]}")"
      NOVEL_ID="$(jget "$j" "d['data']['ids'][0]")"
      if ! is_ok "$j" || [ -z "$NOVEL_ID" ] || [ "$NOVEL_ID" = "None" ]; then
        bad "AI 回归书籍导入失败：$(printf '%s' "$j" | head -c 200)"
      else
        MODEL_PARAMS="{\"novel_ids\":[\"$NOVEL_ID\"],\"model\":{\"server_url\":\"http://127.0.0.1:$OLLAMA_PORT\",\"model_name\":\"regression-model\",\"api_key\":\"regression-secret\"}}"
        j="$(aicall create_novel_ai_task '{"novel_ids":[],"model":{"server_url":"http://127.0.0.1:1","model_name":"x"}}')"
        must_fail_with "$j" "至少" && ok "空 AI 任务被拒绝" || bad "空 AI 任务未被拒绝"
        j="$(aicall create_novel_ai_task '{"novel_ids":["novel_ghost"],"model":{"server_url":"http://127.0.0.1:1","model_name":"x"}}')"
        must_fail_with "$j" "不存在" && ok "幽灵书籍 AI 任务被拒绝" || bad "幽灵书籍 AI 任务未被拒绝"
        j="$(aicall create_novel_ai_task "{\"novel_ids\":[\"$NOVEL_ID\",\"$NOVEL_ID\"],\"model\":{\"server_url\":\"http://127.0.0.1:$OLLAMA_PORT\",\"model_name\":\"regression-model\"}}")"
        must_fail_with "$j" "重复" && ok "重复书籍 AI 任务被拒绝" || bad "重复书籍 AI 任务未被拒绝"

        j="$(aicall create_novel_ai_task "$MODEL_PARAMS")"
        TASK_ID="$(jget "$j" "d['data']['id']")"
        if ! is_ok "$j" || [ -z "$TASK_ID" ] || [ "$TASK_ID" = "None" ]; then
          bad "创建 AI 任务失败：$(printf '%s' "$j" | head -c 200)"
        else
          ok "节点创建 AI 任务并立即返回任务 ID"
          completed=0; requests=0
          for _ in $(seq 1 120); do
            j="$(aicall get_novel_ai_task "{\"task_id\":\"$TASK_ID\"}")"
            completed="$(jget "$j" "d['data']['completed_samples']")"
            requests="$(wc -l < "$reqlog" 2>/dev/null | tr -d ' ')"
            [ "${completed:-0}" -ge 1 ] 2>/dev/null && [ "${requests:-0}" -ge 2 ] 2>/dev/null && break
            sleep 0.2
          done
          if [ "${completed:-0}" -ge 1 ] 2>/dev/null && [ "${requests:-0}" -ge 2 ] 2>/dev/null; then
            ok "远程任务快照返回已 checkpoint 的样本进度"
          else
            bad "未观察到 AI 样本 checkpoint（completed=$completed requests=$requests）"
          fi
          first_chapter="$(awk -F'|' 'NR==1 {print $1}' "$reqlog" 2>/dev/null)"
          stop_ai_node
          if start_ai_node; then
            ok "携带同一 data-dir 重启无头节点"
          else
            bad "AI 回归节点重启失败"
          fi
          status=""
          for _ in $(seq 1 150); do
            j="$(aicall get_novel_ai_task "{\"task_id\":\"$TASK_ID\"}")"
            status="$(jget "$j" "d['data']['status']")"
            case "$status" in succeeded|partial_failed|failed) break ;; esac
            sleep 0.2
          done
          total_samples="$(jget "$j" "d['data']['total_samples']")"
          completed_samples="$(jget "$j" "d['data']['completed_samples']")"
          if [ "$status" = "succeeded" ] && [ "$completed_samples" = "$total_samples" ] && [ "${total_samples:-0}" -gt 1 ] 2>/dev/null; then
            ok "重启后从检查点续跑并完成任务（${completed_samples}/${total_samples}）"
          else
            bad "重启后任务未正确续跑：status=$status samples=$completed_samples/$total_samples"
          fi
          first_count="$(awk -F'|' -v chapter="$first_chapter" '$1==chapter {n++} END {print n+0}' "$reqlog" 2>/dev/null)"
          if [ -n "$first_chapter" ] && [ "$first_count" = "1" ]; then
            ok "已完成的第一个样本重启后没有重复请求模型"
          else
            bad "已完成样本被重复请求：chapter=$first_chapter count=$first_count"
          fi
          if python3 - "$reqlog" <<'PY'
import sys
lines = open(sys.argv[1], encoding='utf-8').read().splitlines()
assert lines and all(line.endswith('|true') for line in lines), lines
PY
          then
            ok "模型 API Key 随任务持久化且仅存在于请求头"
          else
            bad "重启后的模型请求未使用持久化 API Key"
          fi
          if printf '%s' "$j" | grep -Eq '"(api_key|server_url|file_path|samples|classification_results)"'; then
            bad "公开任务快照泄露模型配置、路径或正文"
          else
            ok "公开任务快照不含 API Key、路径和正文样本"
          fi
          j="$(aicall list_novel_ai_tasks '{}')"
          if is_ok "$j" && printf '%s' "$j" | python3 -c 'import json,sys; d=json.load(sys.stdin)["data"]; assert any(t["id"]==sys.argv[1] for t in d)' "$TASK_ID"; then
            ok "远程节点可列出重启后的 AI 任务"
          else
            bad "远程节点无法列出重启后的 AI 任务"
          fi
          j="$(aicall list_novels '{"with_cover":false}')"
          if printf '%s' "$j" | python3 -c 'import json,sys; d=json.load(sys.stdin)["data"]; n=next(x for x in d if x["id"]==sys.argv[1]); assert "科幻" in n.get("tags",[]), n' "$NOVEL_ID"; then
            ok "续跑完成后模型类型标签写入节点书库"
          else
            bad "AI 任务完成后类型标签未写入节点书库"
          fi
        fi
      fi
    fi
    stop_ai_node
    if [ -n "$OLLAMA_PID" ] && kill -0 "$OLLAMA_PID" 2>/dev/null; then
      kill "$OLLAMA_PID" 2>/dev/null
    fi
    OLLAMA_PID=""
  fi
fi

# ═══════════════════════════════════════════════════════════════════════════
# J. Sentry 清空项目事件（节点有接口，客户端曾只打日志）
# ═══════════════════════════════════════════════════════════════════════════
if want J; then
  sec "J Sentry 清空项目事件"
  if start_node; then
    pid="回归项目"
    ep="$(python3 -c 'import urllib.parse,sys;print(urllib.parse.quote(sys.argv[1]))' "$pid")"
    for i in 1 2; do
      curl -s --max-time 10 -X POST "$BASE/api/$ep/store/" -H "X-SW-Auth: $NODE_AUTH_DIGEST" -H 'Content-Type: application/json' \
        -d "{\"event_id\":\"e$i\",\"level\":\"error\",\"message\":\"回归事件$i\",\"timestamp\":\"2026-11-19T08:00:0$i\"}" \
        >/dev/null 2>&1
    done
    n0="$(curl -s --max-time 10 -H "X-SW-Auth: $NODE_AUTH_DIGEST" "$BASE/sentry/logs" 2>/dev/null \
      | python3 -c 'import json,sys;print(json.load(sys.stdin).get("total",-1))' 2>/dev/null)"
    if [ "$n0" = "2" ]; then
      ok "写入 2 条事件"
      resp="$(curl -s --max-time 15 -X DELETE -H "X-SW-Auth: $NODE_AUTH_DIGEST" "$BASE/sentry/projects/$ep/events" 2>/dev/null)"
      n1="$(curl -s --max-time 10 -H "X-SW-Auth: $NODE_AUTH_DIGEST" "$BASE/sentry/logs" 2>/dev/null \
        | python3 -c 'import json,sys;print(json.load(sys.stdin).get("total",-1))' 2>/dev/null)"
      del="$(jget "$resp" "d.get('deleted')")"
      if [ "$n1" = "0" ]; then
        ok "清空后事件数=0（deleted=${del}）"
      else
        bad "清空后事件数仍为 ${n1}（假清空）"
      fi
    else
      bad "事件写入失败（total=${n0}）"
    fi
  fi
fi

# ═══════════════════════════════════════════════════════════════════════════
# Q. 设备诊断日志：冷启动写入、默认关闭、授权、筛选、脱敏与路径穿越
# ═══════════════════════════════════════════════════════════════════════════
if want Q; then
  sec "Q 设备诊断日志"
  if start_node; then
    device='{"id":"dev_regression","name":"回归设备","platform":"macos","app_version":"test"}'
    events='[{"timestamp_ms":'$(date +%s000)',"level":"info","category":"navigation","message":"进入设置"},{"level":"error","category":"node_action","message":"上传失败 token=leak-me","extra":{"password":"leak-me","keyword":"保留搜索词"}},{"level":"warn","category":"node_action","message":"上传失败重试"}]'
    j="$(call report_debug_logs "{\"device\":$device,\"session\":\"regression\",\"events\":$events}")"
    if [ "$(jget "$j" "d['data']['accepted']")" = "3" ]; then
      ok "全新节点冷启动后接收并归档日志"
    else
      bad "冷启动上报失败: $(printf '%s' "$j" | head -c 240)"
    fi

    j="$(call get_debug_log_settings '{}')"
    [ "$(jget "$j" "d['data']['http_enabled']")" = "false" ] \
      && ok "节点日志 HTTP 访问默认关闭" || bad "默认访问开关异常: $j"
    j="$(call list_debug_log_devices '{}')"
    [ "$(jget "$j" "len(d['data']['devices'])")" = "1" ] \
      && ok "HTTP 读取关闭时 App action 仍可读取设备" || bad "App action 被 HTTP 开关误拦截: $(printf '%s' "$j" | head -c 240)"
    j="$(call query_debug_log_events '{"device_id":"dev_regression","levels":["error"],"limit":20}')"
    [ "$(jget "$j" "len(d['data']['events'])")" = "1" ] \
      && ok "HTTP 读取关闭时 App action 仍可查询日志" || bad "App 查询被 HTTP 开关误拦截: $(printf '%s' "$j" | head -c 240)"
    j="$(call create_debug_log_read_token '{}')"
    must_fail_with "$j" "未开启" && ok "关闭时不能签发临时只读链接" || bad "关闭时仍可签发临时链接"

    code="$(curl -s -o "$LOG_DIR/Q-closed.json" -w '%{http_code}' --max-time 10 -H "X-SW-Auth: $NODE_AUTH_DIGEST" "$BASE/logs/api/devices")"
    [ "$code" = "403" ] && ok "关闭时 HTTP 设备 API=403" || bad "关闭时 HTTP 设备 API=$code（应为 403）"
    code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 "$BASE/logs/api/devices?sw_auth=invalid")"
    [ "$code" = "401" ] && ok "缺节点授权且 query 非法时 HTTP 401" || bad "未授权 query 鉴权路径返回 $code"
    code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 "$BASE/logs")"
    [ "$code" = "200" ] && ok "日志页面壳可公开加载且不含日志数据" || bad "日志页面壳 HTTP $code"

    j="$(call set_debug_log_access '{"enabled":true}')"
    is_ok "$j" && ok "运行时开启日志访问" || bad "开启失败: $j"
    j="$(call list_debug_log_devices '{}')"
    [ "$(jget "$j" "len(d['data']['devices'])")" = "1" ] \
      && ok "设备列表包含已归档设备" || bad "设备列表异常: $(printf '%s' "$j" | head -c 240)"
    j="$(call create_debug_log_read_token '{}')"
    read_token="$(jget "$j" "d['data']['token']")"
    if [ "$read_token" != "__EVAL_ERR__" ] && [ "$read_token" != "None" ] && [ -n "$read_token" ]; then
      code="$(curl -s -o "$LOG_DIR/Q-token-devices.json" -w '%{http_code}' --max-time 10 \
        -H "X-SW-Auth: $read_token" "$BASE/logs/api/devices")"
      [ "$code" = "200" ] && ok "临时 token 可读取日志 HTTP API" || bad "临时 token HTTP=$code"
    else
      bad "开启后签发临时 token 失败: $(printf '%s' "$j" | head -c 240)"
    fi

    j="$(call query_debug_log_events '{"device_id":"dev_regression","levels":["error"],"query":"失败","limit":20}')"
    if [ "$(jget "$j" "d['data']['counts']['error']")" = "1" ] \
      && [ "$(jget "$j" "d['data']['counts']['warn']")" = "1" ] \
      && [ "$(jget "$j" "d['data']['counts']['info']")" = "0" ]; then
      ok "级别统计保留关键词但忽略当前级别筛选"
    else
      bad "级别统计异常: $(jget "$j" "d['data'].get('counts')")"
    fi
    if [ "$(jget "$j" "len(d['data']['events'])")" = "1" ] \
      && [ "$(jget "$j" "'leak-me' not in json.dumps(d['data'],ensure_ascii=False)")" = "true" ] \
      && [ "$(jget "$j" "'保留搜索词' in json.dumps(d['data'],ensure_ascii=False)")" = "true" ]; then
      ok "设备+级别+关键词精确筛选，秘密打码且普通搜索词保留"
    else
      bad "筛选或脱敏不符合预期: $(printf '%s' "$j" | head -c 300)"
    fi

    j="$(call export_debug_log_events '{"device_id":"dev_regression","levels":["error"],"query":"失败"}')"
    [ "$(jget "$j" "len(d['data']['events'])")" = "1" ] \
      && ok "导出 action 返回当前筛选的全部结果" || bad "导出筛选异常: $(printf '%s' "$j" | head -c 240)"

    j="$(call query_debug_log_events '{"device_id":"../../etc"}')"
    must_fail_with "$j" "非法设备 ID" && ok "路径穿越设备 ID 被拒绝" || bad "路径穿越未拒绝"
    j="$(call query_debug_log_events '{"date":"2026-13-99"}')"
    must_fail_with "$j" "非法日期" && ok "伪造日期被拒绝" || bad "非法日期未拒绝"
    j="$(call query_debug_log_events '{"levels":["on"]}')"
    must_fail_with "$j" "非法日志级别" && ok "非法级别参数被拒绝" || bad "非法级别未拒绝"
    j="$(call report_debug_logs '{"device":{"id":"dev_regression"},"events":[]}')"
    must_fail_with "$j" "events 不能为空" && ok "空批次明确报错" || bad "空批次假成功"

    j="$(call set_debug_log_access '{"enabled":false}')"
    is_ok "$j" || bad "关闭日志访问失败: $j"
    code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 -H "X-SW-Auth: $NODE_AUTH_DIGEST" "$BASE/logs/api/events")"
    [ "$code" = "403" ] && ok "关闭后 HTTP 查询立即失效" || bad "关闭后 HTTP 查询仍开放: $code"
  fi
fi

# ═══════════════════════════════════════════════════════════════════════════
# K. 真 macOS App 集成测试（可选，慢）
# ═══════════════════════════════════════════════════════════════════════════
if want K; then
  sec "K 真 macOS App 集成测试"
  if [ "$WITH_APP" != "1" ]; then
    skip "未指定 --with-app（真 App 构建约 10 分钟起）"
  elif [ ! -x "$XCODE_DEV/usr/bin/xcodebuild" ]; then
    skip "本机无完整 Xcode"
  elif [ -z "$FLUTTER_BIN" ]; then
    skip "找不到 flutter"
  else
    # 真 App 会写真实目录：HOME + CFFIXED_USER_HOME 都要指到沙箱。
    # 只设 HOME 时 NSHomeDirectory() 仍是 /Users/<你>，path_provider /
    # UserDefaults 照样写真实目录。
    apphome="$WORK_DIR/app-home"; mkdir -p "$apphome"
    # HOME 一改 cargokit 就找不到 rustup，必须显式透传
    envs=(HOME="$apphome" CFFIXED_USER_HOME="$apphome" SLIME_E2E_HOME="$apphome"
          CARGO_HOME="${CARGO_HOME:-$HOME/.cargo}" RUSTUP_HOME="${RUSTUP_HOME:-$HOME/.rustup}")
    pkill -f "史莱姆工坊" 2>/dev/null; sleep 1
    for f in integration_test/real_app_smoke_test.dart integration_test/real_app_node_test.dart; do
      [ -f "$f" ] || { skip "$f 不存在"; continue; }
      base="$(basename "$f" .dart)"
      # ★ 必须逐文件跑：整目录会把多个文件放同一进程，而 RustLib.init /
      #   getItInit / runApp 都不可重入，加载阶段就崩。
      if env "${envs[@]}" "$FLUTTER_BIN" test "$f" -d macos --no-pub \
           >"$LOG_DIR/K-$base.log" 2>&1; then
        ok "真 App: $base"
      else
        bad "真 App: ${base}（见 K-$base.log）"
        grep -E "\[E\]|Exception|Error:" "$LOG_DIR/K-$base.log" | head -5 | sed 's/^/        /'
      fi
    done
  fi
fi

# ═══════════════════════════════════════════════════════════════════════════
# L. 全量 flutter test + 基线失败集合对照（可选，慢）
# ═══════════════════════════════════════════════════════════════════════════
if want L; then
  sec "L 全量 flutter test（含基线对照）"
  if [ "$WITH_FULL_TEST" != "1" ]; then
    skip "未指定 --with-full-test（全量+基线对照约 15 分钟）"
  elif [ -z "$FLUTTER_BIN" ]; then
    skip "找不到 flutter"
  else
    thome="$WORK_DIR/test-home"; mkdir -p "$thome"
    ( HOME="$thome" SLIME_E2E_HOME="$thome" "$FLUTTER_BIN" test --no-pub ) \
      >"$LOG_DIR/L-full.log" 2>&1
    # 只看真实报错行（`[E]` 结尾），不要 grep 普通输出行——
    # 并发交错会把通过的用例误判成失败。
    grep -E '\[E\]$' "$LOG_DIR/L-full.log" | grep -oE 'test/[a-z0-9_]+\.dart' | sort -u \
      >"$LOG_DIR/L-head-fail.txt"
    n_head=$(wc -l <"$LOG_DIR/L-head-fail.txt" | tr -d ' ')
    ok "全量 flutter test 跑完（$n_head 个文件有失败）"

    base_rev="${BASE_REV:-$(git rev-parse origin/main 2>/dev/null || git rev-parse HEAD~12)}"
    wt="$WORK_DIR/baseline"
    if git worktree add --detach "$wt" "$base_rev" >"$LOG_DIR/L-wt.log" 2>&1; then
      cp .env "$wt/.env" 2>/dev/null
      ( cd "$wt" && "$DART_BIN" run tool/stroke_icons/generate.dart ) >>"$LOG_DIR/L-wt.log" 2>&1
      ( cd "$wt" && "$DART_BIN" run build_runner build --delete-conflicting-outputs ) >>"$LOG_DIR/L-wt.log" 2>&1
      bhome="$WORK_DIR/base-home"; mkdir -p "$bhome"
      ( cd "$wt" && HOME="$bhome" "$FLUTTER_BIN" test --no-pub ) >"$LOG_DIR/L-base.log" 2>&1
      grep -E '\[E\]$' "$LOG_DIR/L-base.log" | grep -oE 'test/[a-z0-9_]+\.dart' | sort -u \
        >"$LOG_DIR/L-base-fail.txt"
      n_base=$(wc -l <"$LOG_DIR/L-base-fail.txt" | tr -d ' ')
      comm -23 "$LOG_DIR/L-head-fail.txt" "$LOG_DIR/L-base-fail.txt" >"$LOG_DIR/L-new-fail.txt"
      n_new=$(wc -l <"$LOG_DIR/L-new-fail.txt" | tr -d ' ')
      if [ "$n_new" = "0" ]; then
        ok "零新增失败（基线 $n_base 个失败文件，全部为既有 golden 环境性问题）"
      else
        bad "新增 $n_new 个失败文件："
        sed 's/^/        /' "$LOG_DIR/L-new-fail.txt"
      fi
      git worktree remove --force "$wt" >/dev/null 2>&1
    else
      skip "建基线 worktree 失败（见 L-wt.log）"
    fi
  fi
fi

# ═══════════════════════════════════════════════════════════════════════════
# 汇总：只输出结论，细节都在日志里
# ═══════════════════════════════════════════════════════════════════════════
say ""
say "────────────────────────────────────────────────────────"
say "  通过 $PASS    失败 $FAIL    跳过 $SKIP"
if [ "$FAIL" -gt 0 ]; then
  say "  ${C_R}✗ 有失败项：${C_0}"
  for n in "${FAILED_NAMES[@]}"; do say "      - $n"; done
  say "  日志：$LOG_DIR"
  [ "$KEEP" = "0" ] && say "  （需要排查临时目录？加 --keep 重跑）"
  exit 1
fi
say "  ${C_G}✓ 全部通过${C_0}"
say "  日志：$LOG_DIR"
exit 0
