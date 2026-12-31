#!/usr/bin/env bash
# 后台跟踪 GitHub Actions，轮询期间不打扰 Agent，结束时只输出结论与失败摘要。
#
# 用法：
#   bash scripts/watch_actions.sh --follow                # 默认：成功后继续跟踪新的 main run
#   bash scripts/watch_actions.sh --once                   # 只等待当前 run 到终态并退出
#   bash scripts/watch_actions.sh --run-id 47715287509    # 已知 run id 时直接跟踪
#   bash scripts/watch_actions.sh --sha <commit>          # 等待指定 SHA 的 run 出现
#   bash scripts/watch_actions.sh --interval 60           # 默认 60 秒查询一次
#   bash scripts/watch_actions.sh --timeout 14400         # --once 默认 4 小时；--follow 默认不限时
#   bash scripts/watch_actions.sh --auto-rerun            # 容量取消/明显非代码基础设施失败时自动重跑并继续监听
#   bash scripts/watch_actions.sh --rerun-delay 120       # 自动重跑前等待秒数（默认 120，>=10）
#   bash scripts/watch_actions.sh --max-reruns 20         # 同一 run 最多自动重跑次数（默认 20；0 不限）
#
# 出现更新的 main run 时自动切换，旧 run 因并发取消不会唤醒 Agent。
# --follow 下成功不退出，继续发现后续 run；真实失败/查询异常会退出并
# 触发后台任务完成通知，避免 Agent 因一次成功结束而漏掉之后的新失败。
# --auto-rerun 开启后，仅当异常 job 全部是 runner 容量不足导致的 cancelled/timed_out，
# 或失败日志命中明确的基础设施关键词（如 hdiutil Resource busy、网络抖动、503 等），
# 才自动 `gh run rerun --failed` 并继续等待，不打断长期监听；代码级真实失败不重跑，直接退出。
# 完整日志：$TMPDIR/slime_works_actions/<时间戳>-<run-id>/
# 退出码：0 --once 成功；1 有失败 job；2 查询/参数/重跑异常；3 最新 run 被取消；4 等待超时。

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

BRANCH="main"
WORKFLOW="release.yml"
EXPECTED_SHA="$(git rev-parse HEAD 2>/dev/null || true)"
RUN_ID=""
INTERVAL=60
TIMEOUT=14400
FOLLOW=1
TIMEOUT_SET=0
IGNORE_RUN_ID=""
AUTO_RERUN=0
RERUN_DELAY=120
MAX_RERUNS=20
AUTO_RERUN_COUNT=0

while [ "$#" -gt 0 ]; do
  case "$1" in
    --run-id)
      [ "$#" -ge 2 ] || { echo "缺少 --run-id 参数"; exit 2; }
      RUN_ID="$2"; shift 2 ;;
    --sha)
      [ "$#" -ge 2 ] || { echo "缺少 --sha 参数"; exit 2; }
      EXPECTED_SHA="$2"; shift 2 ;;
    --branch)
      [ "$#" -ge 2 ] || { echo "缺少 --branch 参数"; exit 2; }
      BRANCH="$2"; shift 2 ;;
    --workflow)
      [ "$#" -ge 2 ] || { echo "缺少 --workflow 参数"; exit 2; }
      WORKFLOW="$2"; shift 2 ;;
    --follow)
      FOLLOW=1; shift ;;
    --once)
      FOLLOW=0; shift ;;
    --interval)
      [ "$#" -ge 2 ] || { echo "缺少 --interval 参数"; exit 2; }
      INTERVAL="$2"; shift 2 ;;
    --timeout)
      [ "$#" -ge 2 ] || { echo "缺少 --timeout 参数"; exit 2; }
      TIMEOUT="$2"; TIMEOUT_SET=1; shift 2 ;;
    --auto-rerun)
      AUTO_RERUN=1; shift ;;
    --rerun-delay)
      [ "$#" -ge 2 ] || { echo "缺少 --rerun-delay 参数"; exit 2; }
      RERUN_DELAY="$2"; shift 2 ;;
    --max-reruns)
      [ "$#" -ge 2 ] || { echo "缺少 --max-reruns 参数"; exit 2; }
      MAX_RERUNS="$2"; shift 2 ;;
    -h|--help)
      awk 'NR>1 && /^#/ {sub(/^# ?/, ""); print; next} NR>1 {exit}' "${BASH_SOURCE[0]}"
      exit 0 ;;
    *) echo "未知参数: $1（--help 查看用法）"; exit 2 ;;
  esac
done

if ! [[ "$INTERVAL" =~ ^[0-9]+$ ]] || [ "$INTERVAL" -lt 10 ]; then
  echo "--interval 必须是 >=10 的整数秒"; exit 2
fi
if ! [[ "$TIMEOUT" =~ ^[0-9]+$ ]]; then
  echo "--timeout 必须是非负整数秒"; exit 2
fi
if ! [[ "$RERUN_DELAY" =~ ^[0-9]+$ ]] || [ "$RERUN_DELAY" -lt 10 ]; then
  echo "--rerun-delay 必须是 >=10 的整数秒"; exit 2
fi
if ! [[ "$MAX_RERUNS" =~ ^[0-9]+$ ]]; then
  echo "--max-reruns 必须是非负整数"; exit 2
fi
if ! command -v gh >/dev/null 2>&1; then
  echo "未找到 gh，请先安装并登录 GitHub CLI"; exit 2
fi
if ! command -v python3 >/dev/null 2>&1; then
  echo "未找到 python3，无法解析 Actions 结果"; exit 2
fi

LOG_ROOT="${TMPDIR:-/tmp}/slime_works_actions"
mkdir -p "$LOG_ROOT"
START_STAMP="$(date +%Y%m%d-%H%M%S)"
LOG_DIR="$LOG_ROOT/$START_STAMP-${RUN_ID:-pending}"
mkdir -p "$LOG_DIR"
GH_ERR_LOG="$LOG_DIR/gh-errors.log"

echo "[watch] 每 ${INTERVAL}s 查询一次，完整日志目录：$LOG_DIR"

fetch_latest_run() {
  gh run list --branch "$BRANCH" --workflow "$WORKFLOW" --limit 1 \
    --json databaseId,headSha --jq '.[0] | [.databaseId,.headSha] | @tsv' \
    2>>"$GH_ERR_LOG"
}

# gh run list --commit 只接受完整 SHA；手工传入 7~40 位短 SHA 时，
# 用分支最新 run 兜底，避免把正在跟踪的 run 错设成忽略基线。
sha_matches() {
  local expected="$1" actual="$2"
  [ -n "$expected" ] && [ -n "$actual" ] || return 1
  [ "$expected" = "$actual" ] && return 0
  [ "${#expected}" -ge 7 ] && [ "${#expected}" -lt "${#actual}" ] \
    && [ "${actual#"$expected"}" != "$actual" ]
}

resolve_expected_sha() {
  [ -n "$EXPECTED_SHA" ] || return 0
  [[ "$EXPECTED_SHA" =~ ^[0-9a-fA-F]{7,40}$ ]] || return 0
  local resolved
  resolved="$(gh api "repos/{owner}/{repo}/commits/$EXPECTED_SHA" --jq '.sha' \
    2>>"$GH_ERR_LOG" || true)"
  if [[ "$resolved" =~ ^[0-9a-f]{40}$ ]]; then
    EXPECTED_SHA="$resolved"
  fi
}

# 刚推送时 run 可能尚未创建；最多等 30 秒，避免把短暂延迟误判为没有触发。
if [ -z "$RUN_ID" ]; then
  resolve_expected_sha
  if [ -z "$EXPECTED_SHA" ]; then
    echo "无法读取当前 HEAD，请显式传 --sha 或 --run-id"; exit 2
  fi
  for _ in 1 2 3 4 5 6; do
    RUN_ID="$(gh run list --branch "$BRANCH" --workflow "$WORKFLOW" \
      --commit "$EXPECTED_SHA" --limit 1 --json databaseId \
      --jq '.[0].databaseId // empty' 2>>"$GH_ERR_LOG" || true)"
    [ -n "$RUN_ID" ] && break
    sleep 5
  done
  if [ -z "$RUN_ID" ] && [ "$FOLLOW" -eq 0 ]; then
    if LATEST_STATE="$(fetch_latest_run)"; then
      LATEST_ID="${LATEST_STATE%%$'\t'*}"
      LATEST_SHA="${LATEST_STATE#*$'\t'}"
      if [ -n "$LATEST_ID" ] && sha_matches "$EXPECTED_SHA" "$LATEST_SHA"; then
        RUN_ID="$LATEST_ID"
      fi
    fi
  fi
  if [ -z "$RUN_ID" ] && [ "$FOLLOW" -eq 0 ]; then
    echo "ACTIONS_RESULT=no_run"
    echo "未找到 $EXPECTED_SHA 对应的 $WORKFLOW run；纯文档改动可能被 paths-ignore 跳过。"
    exit 2
  fi
fi

if [ -n "$RUN_ID" ]; then
  echo "[watch] 跟踪 run=$RUN_ID sha=${EXPECTED_SHA:-unknown}"
else
  echo "[watch] $EXPECTED_SHA 暂无对应 run；改为持续发现 $BRANCH 的最新 run"
  if BASELINE_STATE="$(fetch_latest_run)"; then
    BASELINE_ID="${BASELINE_STATE%%$'\t'*}"
    BASELINE_SHA="${BASELINE_STATE#*$'\t'}"
    if sha_matches "$EXPECTED_SHA" "$BASELINE_SHA"; then
      RUN_ID="$BASELINE_ID"
    else
      IGNORE_RUN_ID="$BASELINE_ID"
    fi
  fi
fi
START_SECONDS=$SECONDS
CONSECUTIVE_GH_ERRORS=0
LAST_STATUS=""

print_jobs_and_failures() {
  local run_json="$LOG_DIR/run-$RUN_ID.json"
  if ! gh run view "$RUN_ID" --json status,conclusion,headSha,url,jobs >"$run_json" 2>>"$GH_ERR_LOG"; then
    echo "读取 run 详情失败，见 $GH_ERR_LOG"
    return 1
  fi

  python3 - "$run_json" "$LOG_DIR" <<'PY'
import json
import os
import sys

with open(sys.argv[1], encoding="utf-8") as f:
    data = json.load(f)
log_dir = sys.argv[2]
print("JOBS:")
failed = []
# cancelled/timed_out 也可能意味着构建根本没启动。只收集 failure 会让
# runner 容量不足、排队取消和超时从失败摘要里消失。
abnormal_conclusions = {"failure", "cancelled", "timed_out", "action_required"}
for job in data.get("jobs", []):
    conclusion = job.get("conclusion") or "-"
    print(f"- {job.get('name')}: {job.get('status')}/{conclusion}")
    if conclusion in abnormal_conclusions:
        failed.append((
            str(job.get("databaseId")),
            job.get("name", "unknown"),
            conclusion,
        ))
with open(os.path.join(log_dir, "failed-jobs.tsv"), "w", encoding="utf-8") as f:
    for job_id, name, conclusion in failed:
        f.write(f"{job_id}\t{name}\t{conclusion}\n")
with open(os.path.join(log_dir, "abnormal-jobs.count"), "w", encoding="utf-8") as f:
    f.write(str(len(failed)) + "\n")
PY
  local parse_status=$?
  if [ "$parse_status" -ne 0 ]; then
    echo "解析 run/job 详情失败，见 $run_json 与 $GH_ERR_LOG"
    return 1
  fi

  local repo failed_file="$LOG_DIR/failed-jobs.tsv"
  repo="$(gh repo view --json nameWithOwner --jq '.nameWithOwner' 2>>"$GH_ERR_LOG" || true)"
  [ -f "$failed_file" ] || return 0

  local shown=0
  while IFS=$'\t' read -r job_id job_name job_conclusion; do
    [ -n "$job_id" ] || continue
    shown=$((shown + 1))
    if [ "$shown" -gt 3 ]; then
      echo "其余异常 job 的完整日志未展开，可用 gh run view --job <job-id> --log 查看。"
      break
    fi

    local steps_file="$LOG_DIR/job-$job_id.failed-steps"
    : > "$steps_file"
    if [ -n "$repo" ]; then
      gh api "repos/$repo/actions/jobs/$job_id" \
        --jq '.steps[] | select(.conclusion == "failure") | .name' \
        >>"$steps_file" 2>>"$GH_ERR_LOG" || true
    fi

    # 未分配 runner 的 cancelled job 没有日志，失败原因只在 check-run
    # annotations（例如容量不足、多次尝试未获取 runner）中。
    local annotations_file="$LOG_DIR/job-$job_id.annotations"
    : > "$annotations_file"
    if [ -n "$repo" ]; then
      gh api "repos/$repo/check-runs/$job_id/annotations" \
        --jq '.[] | [.annotation_level, .message] | @tsv' \
        >>"$annotations_file" 2>>"$GH_ERR_LOG" || true
    fi

    echo "--- 异常 job 摘要：$job_name (job $job_id, conclusion=${job_conclusion:-unknown}) ---"

    local job_log="$LOG_DIR/job-$job_id.log"
    if gh run view --job "$job_id" --log >"$job_log" 2>>"$GH_ERR_LOG"; then
      python3 - "$job_log" "$steps_file" <<'PY'
import re
import sys

log_path, steps_path = sys.argv[1], sys.argv[2]
with open(steps_path, encoding="utf-8", errors="replace") as f:
    failed_steps = {line.strip() for line in f if line.strip()}

ansi = re.compile(r"(?:\x1b|\^\[)\[[0-9;?]*[ -/]*[@-~]")
error = re.compile(
    r"##\[error\]|process completed with exit code|fatal error|"
    r"(^|[\s:])(error|failed|failure|exception|panic|timed? out)([\s:]|$)|"
    r"no such file or directory|not found|could not|unable to",
    re.IGNORECASE,
)
noise = re.compile(r"^(##\[group\]|##\[endgroup\]|shell: |env: )")
redact = re.compile(
    r"(?i)((?:token|secret|password|private[_ ]?key)\s*[=:]\s*)\S+"
)

lines = []
with open(log_path, encoding="utf-8", errors="replace") as f:
    for raw in f:
        parts = raw.rstrip("\n").split("\t", 2)
        if len(parts) == 3:
            step, body = parts[1], parts[2]
            if failed_steps and step not in failed_steps:
                continue
        else:
            body = raw.rstrip("\n")
        body = ansi.sub("", body).lstrip("\ufeff")
        body = re.sub(r"^\d{4}-\d\d-\d\dT\S+\s*", "", body)
        if not body.strip() or noise.search(body):
            continue
        # workflow 的 `echo "::error::..."` 是命令回显，不是实际失败事件。
        if re.search(r'(?:echo|printf).*::error::', body):
            continue
        lines.append(redact.sub(r"\1***", body))

key_indexes = [i for i, line in enumerate(lines) if error.search(line)]
selected = set()
for i in key_indexes:
    for j in range(max(0, i - 2), min(len(lines), i + 4)):
        selected.add(j)
if not selected:
    selected = set(range(max(0, len(lines) - 60), len(lines)))

indexes = sorted(selected)[-120:]
for i in indexes:
    print(lines[i])
if len(indexes) >= 120:
    print("... 摘要已截断；完整失败日志见上方日志目录。")
PY
    else
      echo "异常 job $job_name 的运行日志暂不可读：gh run view --job $job_id --log"
    fi
    if [ -s "$annotations_file" ]; then
      echo "--- Runner/check 注解：$job_name ---"
      python3 - "$annotations_file" <<'PY'
import re
import sys

redact = re.compile(
    r"(?i)((?:token|secret|password|private[_ ]?key)\s*[=:]\s*)\S+"
)
with open(sys.argv[1], encoding="utf-8", errors="replace") as f:
    for raw in f:
        line = raw.rstrip("\n")
        if line:
            print(redact.sub(r"\1***", line))
PY
    fi
  done < "$failed_file"
}

# 仅当所有异常 job 都属于基础设施层的明确可重试问题才自动重跑：
# 1. cancelled/timed_out 且 check-run 注解明确指向 runner 容量不足；
# 2. failure 且失败日志命中明确的非代码关键词（资源占用、网络抖动、网关错误等）。
# 只要夹带一个代码级失败就不重跑，避免掩盖真实缺陷。
TRANSIENT_FAILURE_PATTERN='hdiutil: create failed - Resource busy|Device or resource busy|Text file busy|Could not resolve host|Temporary failure in name resolution|Temporary failure resolving|Connection reset by peer|Connection timed out|TLS handshake timeout|Operation too slow|Timeout was reached|502 Bad Gateway|503 Service Unavailable|504 Gateway Time-out|The process cannot access the file|apt update 连续 [0-9]+ 次失败|apt 依赖安装连续 [0-9]+ 次失败|请检查 Ubuntu 镜像连通性|pod install 连续 [0-9]+ 次失败|请检查 CocoaPods Specs 与 SDK 下载源|连续 [0-9]+ 次拉取 libmpv 失败'
CAPACITY_ANNOTATION_PATTERN='not acquired by Runner|capacity constraints|runner capacity|no runner|runner.*unavailable'

is_transient_infra_failure() {
  local failed_file="$LOG_DIR/failed-jobs.tsv"
  [ -s "$failed_file" ] || return 1
  local count=0
  while IFS=$'\t' read -r job_id _job_name job_conclusion; do
    [ -n "$job_id" ] || continue
    count=$((count + 1))
    case "$job_conclusion" in
      cancelled|timed_out)
        local annotations_file="$LOG_DIR/job-$job_id.annotations"
        # 失败摘要只展开前 3 个异常 job 的注解；其余 job 在判定时按需补拉，
        # 否则第 4 个起的容量取消 job 因缺少注解文件会被误判为非临时失败。
        if [ ! -s "$annotations_file" ]; then
          local annotations_repo
          annotations_repo="$(gh repo view --json nameWithOwner --jq '.nameWithOwner' 2>>"$GH_ERR_LOG" || true)"
          if [ -n "$annotations_repo" ]; then
            gh api "repos/$annotations_repo/check-runs/$job_id/annotations" \
              --jq '.[] | [.annotation_level, .message] | @tsv' \
              >"$annotations_file" 2>>"$GH_ERR_LOG" || true
          fi
        fi
        if [ ! -s "$annotations_file" ] \
          || ! grep -qiE "$CAPACITY_ANNOTATION_PATTERN" "$annotations_file"; then
          return 1
        fi
        ;;
      failure)
        local job_log="$LOG_DIR/job-$job_id.log"
        if [ ! -s "$job_log" ]; then
          gh run view --job "$job_id" --log >"$job_log" 2>>"$GH_ERR_LOG" || true
        fi
        # 忽略「稍后重试/warning」之类的过程中警告，只让真正的失败行命中关键词，
        # 避免测试输出或重试提示里的通用文案把真实代码失败误判为基础设施失败。
        if [ ! -s "$job_log" ] \
          || ! grep -aviE '⚠|warning|warn:|稍后重试|重试：' "$job_log" \
            | grep -aqiE "$TRANSIENT_FAILURE_PATTERN"; then
          return 1
        fi
        ;;
      *)
        return 1
        ;;
    esac
  done < "$failed_file"
  [ "$count" -gt 0 ]
}

while :; do
  if [ -z "$RUN_ID" ]; then
    if ! LATEST_STATE="$(fetch_latest_run)"; then
      CONSECUTIVE_GH_ERRORS=$((CONSECUTIVE_GH_ERRORS + 1))
      echo "[watch] 等待新 run 时查询失败 ${CONSECUTIVE_GH_ERRORS}/10，详见 $GH_ERR_LOG"
      if [ "$CONSECUTIVE_GH_ERRORS" -ge 10 ]; then
        echo "ACTIONS_RESULT=query_error"
        exit 2
      fi
      sleep "$INTERVAL"
      continue
    fi
    CONSECUTIVE_GH_ERRORS=0
    CANDIDATE_ID="${LATEST_STATE%%$'\t'*}"
    if [ -z "$CANDIDATE_ID" ] || [ "$CANDIDATE_ID" = "$IGNORE_RUN_ID" ]; then
      sleep "$INTERVAL"
      continue
    fi
    RUN_ID="$CANDIDATE_ID"
    IGNORE_RUN_ID=""
    EXPECTED_SHA="${LATEST_STATE#*$'\t'}"
    LOG_DIR="$LOG_ROOT/$START_STAMP-$RUN_ID"
    mkdir -p "$LOG_DIR"
    LAST_STATUS=""
    AUTO_RERUN_COUNT=0
    START_SECONDS=$SECONDS
    echo "[watch] 发现新 run=$RUN_ID sha=$EXPECTED_SHA"
    continue
  fi

  if ! RUN_STATE="$(gh run view "$RUN_ID" \
      --json status,conclusion,headSha,url \
      --jq '[.status,.conclusion,.headSha,.url] | @tsv' 2>>"$GH_ERR_LOG")"; then
    CONSECUTIVE_GH_ERRORS=$((CONSECUTIVE_GH_ERRORS + 1))
    echo "[watch] 查询失败 ${CONSECUTIVE_GH_ERRORS}/10，详见 $GH_ERR_LOG"
    if [ "$CONSECUTIVE_GH_ERRORS" -ge 10 ]; then
      echo "ACTIONS_RESULT=query_error"
      exit 2
    fi
    sleep "$INTERVAL"
    continue
  fi
  CONSECUTIVE_GH_ERRORS=0
  IFS=$'\t' read -r STATUS CONCLUSION RUN_SHA RUN_URL <<< "$RUN_STATE"

  if [ "$STATUS" != "$LAST_STATUS" ]; then
    echo "[watch] $(date +%H:%M:%S) run=$RUN_ID status=$STATUS conclusion=${CONCLUSION:-pending}"
    LAST_STATUS="$STATUS"
  fi

  if [ "$STATUS" = "completed" ]; then
    # 终态时始终看一眼分支最新 run：若期间有新提交，旧 run 的失败/取消不算结论。
    LATEST_STATE="$(fetch_latest_run || true)"
    LATEST_ID="${LATEST_STATE%%$'\t'*}"
    if [ -n "$LATEST_ID" ] && [ "$LATEST_ID" != "$RUN_ID" ]; then
      echo "[watch] 发现更新的 run=${LATEST_ID}（旧 run=${RUN_ID} conclusion=${CONCLUSION}），自动切换"
      RUN_ID="$LATEST_ID"
      EXPECTED_SHA="${LATEST_STATE#*$'\t'}"
      LAST_STATUS=""
      AUTO_RERUN_COUNT=0
      LOG_DIR="$LOG_ROOT/$START_STAMP-$RUN_ID"
      mkdir -p "$LOG_DIR"
      START_SECONDS=$SECONDS
      continue
    fi

    echo "================ ACTIONS SUMMARY ================"
    echo "ACTIONS_RUN_ID=$RUN_ID"
    echo "ACTIONS_SHA=${RUN_SHA:-unknown}"
    echo "ACTIONS_URL=${RUN_URL:-https://github.com/GleamSlime/SlimeWorks/actions/runs/$RUN_ID}"
    echo "ACTIONS_CONCLUSION=$CONCLUSION"
    echo "LOG_DIR=$LOG_DIR"
    if ! print_jobs_and_failures; then
      echo "ACTIONS_RESULT=query_error"
      exit 2
    fi

    abnormal_count=0
    if [ -f "$LOG_DIR/abnormal-jobs.count" ]; then
      abnormal_count="$(tr -cd '0-9' < "$LOG_DIR/abnormal-jobs.count")"
      abnormal_count="${abnormal_count:-0}"
    fi

    if [ "$AUTO_RERUN" -eq 1 ] && [ "$abnormal_count" -gt 0 ] && is_transient_infra_failure; then
      if [ "$MAX_RERUNS" -gt 0 ] && [ "$AUTO_RERUN_COUNT" -ge "$MAX_RERUNS" ]; then
        echo "已达到自动重跑上限 ${MAX_RERUNS} 次，停止自动重跑；请手动检查 ${RUN_URL:-run $RUN_ID}"
      else
        AUTO_RERUN_COUNT=$((AUTO_RERUN_COUNT + 1))
        if gh run rerun "$RUN_ID" --failed >>"$LOG_DIR/auto-rerun.log" 2>>"$GH_ERR_LOG" \
          || gh run rerun "$RUN_ID" >>"$LOG_DIR/auto-rerun.log" 2>>"$GH_ERR_LOG"; then
          if [ "$MAX_RERUNS" -gt 0 ]; then
            echo "[watch] 检测到 runner 容量取消或非代码基础设施失败，自动重跑（第 ${AUTO_RERUN_COUNT}/${MAX_RERUNS} 次，等待 ${RERUN_DELAY}s）"
          else
            echo "[watch] 检测到 runner 容量取消或非代码基础设施失败，自动重跑（第 ${AUTO_RERUN_COUNT} 次，不限次数，等待 ${RERUN_DELAY}s）"
          fi
          echo "ACTIONS_RERUN=triggered"
          echo "ACTIONS_RERUN_REASON=transient_infra"
          LAST_STATUS=""
          START_SECONDS=$SECONDS
          sleep "$RERUN_DELAY"
          continue
        fi
        echo "[watch] 自动重跑触发失败，详见 $GH_ERR_LOG"
        echo "ACTIONS_RESULT=rerun_error"
        exit 2
      fi
    fi

    # 以 run 结论为主，同时核对 job 明细。曾出现 run 仍为 success、
    # 个别 job 已 cancelled 的异常数据，不能仅凭顶层结论放行。
    if [ "$abnormal_count" -gt 0 ] && [ "$CONCLUSION" = "success" ]; then
      echo "ACTIONS_RESULT=failure"
      echo "run 顶层结论为 success，但有 ${abnormal_count} 个 failure/cancelled/timed_out job；按异常处理。"
      exit 1
    fi

    case "$CONCLUSION" in
      success)
        if [ "$FOLLOW" -eq 1 ]; then
          echo "ACTIONS_RESULT=success"
          echo "[watch] run=$RUN_ID 已成功；继续跟踪 $BRANCH 后续 run（--once 可在终态退出）"
          IGNORE_RUN_ID="$RUN_ID"
          RUN_ID=""
          RUN_SHA=""
          RUN_URL=""
          LAST_STATUS=""
          AUTO_RERUN_COUNT=0
          START_SECONDS=$SECONDS
          sleep "$INTERVAL"
          continue
        fi
        echo "ACTIONS_RESULT=success"
        exit 0 ;;
      cancelled)
        echo "ACTIONS_RESULT=cancelled"
        echo "最新 run 已取消且没有更新的 run；请确认是否手动重跑或重新触发 workflow。"
        exit 3 ;;
      *)
        echo "ACTIONS_RESULT=failure"
        exit 1 ;;
    esac
  fi

  if { [ "$FOLLOW" -eq 0 ] || [ "$TIMEOUT_SET" -eq 1 ]; } \
    && [ "$TIMEOUT" -gt 0 ] && [ "$((SECONDS - START_SECONDS))" -ge "$TIMEOUT" ]; then
    echo "ACTIONS_RESULT=timeout"
    echo "等待超过 ${TIMEOUT}s，当前 run=${RUN_ID} status=${STATUS}；请手动检查 ${RUN_URL}"
    exit 4
  fi

  sleep "$INTERVAL"
done
