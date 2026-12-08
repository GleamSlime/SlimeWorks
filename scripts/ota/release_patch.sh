#!/usr/bin/env bash
# 为指定 iOS 宿主构建生成、签名并发布 OTA 补丁。
# 本脚本只应在发布工作流的隔离 checkout 中运行，不读取或打印私钥。
#
# 必需环境：FLUTTER_SDK、FLUTTER_PATCHER_KEYS、GH_TOKEN、OTA_BUILD_CONTEXT
# 可选：OTA_REPO、OTA_DRY_RUN=1、OTA_WITHDRAW=1、OTA_SEQ、OTA_EXTRA_DEFINES
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
REPO=${OTA_REPO:-GleamSlime/SlimeWorks}
PAGES_DIR="$ROOT/docs/ota/ios"
WORK="$ROOT/.dart_tool/ota-release"
DRY_RUN=${OTA_DRY_RUN:-0}
WITHDRAW=${OTA_WITHDRAW:-0}
VERSION_CODE=${1:?用法: release_patch.sh <versionCode> <source-ref>}
HOST_COMMIT=${2:?缺少宿主源码 commit}
# 差异基线默认就是宿主 commit；工作流可通过 OTA_DIFF_REF 比较修复分支基线。
SOURCE_REF=${OTA_DIFF_REF:-$HOST_COMMIT}

if [[ ! "$VERSION_CODE" =~ ^[0-9]+$ ]]; then
  echo "❌ versionCode 必须是纯数字" >&2
  exit 2
fi
if [[ -z "${FLUTTER_SDK:-}" || ! -x "$FLUTTER_SDK/bin/flutter" ]]; then
  echo "❌ 请设置与宿主一致的 FLUTTER_SDK" >&2
  exit 2
fi
if [[ "$DRY_RUN" != "1" && -z "${FLUTTER_PATCHER_KEYS:-}" ]]; then
  echo "❌ 缺少 FLUTTER_PATCHER_KEYS" >&2
  exit 2
fi
if [[ -z "${OTA_BUILD_CONTEXT:-}" || ! -f "$OTA_BUILD_CONTEXT" ]]; then
  echo "❌ 缺少宿主 ota-build-context.json（只能从该次构建 artifact 获取）" >&2
  exit 2
fi

# 记录真实 SDK 版本，下面的上下文守卫会与宿主版本逐项比对。
OTA_ACTUAL_FLUTTER_VERSION=$("$FLUTTER_SDK/bin/flutter" --version --machine \
  | python3 -c 'import json,sys; print(json.load(sys.stdin)["frameworkVersion"])')
export OTA_ACTUAL_FLUTTER_VERSION

mkdir -p "$WORK" "$PAGES_DIR"
BASELINE_DIR="$ROOT/.flutter_patcher/baselines"
mkdir -p "$BASELINE_DIR"

# 恢复 release 及其唯一引用的 compile 对象；gh 不支持校验 digest 时脚本会
# 对实际文件做 SHA-256，并由插件再次验证对象完整性。
python3 "$ROOT/scripts/ota/baseline_store.py" download \
  --repo "$REPO" --version-code "$VERSION_CODE" --destination "$BASELINE_DIR"

# 在受控覆盖 build_info 前确认没有未提交的受跟踪改动。
if [[ "$WITHDRAW" != "1" && "${OTA_ALLOW_DIRTY:-0}" != "1" ]]; then
  DIRTY=$(git -C "$ROOT" status --porcelain --untracked-files=no)
  if [[ -n "$DIRTY" ]]; then
    echo "❌ 工作区存在未提交的受跟踪改动，请先提交或使用隔离 checkout" >&2
    printf '%s\n' "$DIRTY" >&2
    exit 2
  fi
fi

# 旧宿主的 build_time/buildNumber 是编译输入，必须在修复 checkout 中复现。
if [[ -n "${OTA_HOST_BUILD_INFO:-}" ]]; then
  cp "$OTA_HOST_BUILD_INFO" "$ROOT/lib/core/build_info.dart"
fi
# 生成当前编译上下文；source_commit 仅作审计，不要求等于宿主 commit。
python3 - "$ROOT" "$OTA_BUILD_CONTEXT" <<'PY'
import hashlib, json, os, pathlib, subprocess, sys
root = pathlib.Path(sys.argv[1])
expected = json.loads(pathlib.Path(sys.argv[2]).read_text())
actual = {
    'version_code': os.environ.get('OTA_VERSION_CODE', expected['version_code']),
    'source_commit': subprocess.check_output(['git', '-C', str(root), 'rev-parse', 'HEAD'], text=True).strip(),
    'flutter_version': os.environ['OTA_ACTUAL_FLUTTER_VERSION'],
    'target': 'lib/main.dart',
    'defines_sha256': hashlib.sha256((root / '.env').read_bytes()).hexdigest(),
    'build_info_sha256': hashlib.sha256((root / 'lib/core/build_info.dart').read_bytes()).hexdigest(),
}
(root / 'ota-build-context.json').write_text(json.dumps(actual, indent=2))
PY
python3 "$ROOT/scripts/ota/patch_guard.py" \
  --context-expected "$OTA_BUILD_CONTEXT" \
  --context-actual "$ROOT/ota-build-context.json"

if [[ "$WITHDRAW" != "1" ]]; then
  # 比较修复提交本身，不受旧 build_info 复现覆盖影响。
  FIX_COMMIT=$(git -C "$ROOT" rev-parse HEAD)
  git -C "$ROOT" diff --name-status "$SOURCE_REF" "$FIX_COMMIT" -- . \
    > "$WORK/changes.txt"
  python3 "$ROOT/scripts/ota/patch_guard.py" \
    --pubspec "$ROOT/pubspec.yaml" \
    --name-status-file "$WORK/changes.txt" \
    --json > "$WORK/guard.json"

  # diff_ref 只用于缩小审计范围，不能豁免宿主到当前 HEAD 之间的其他变化；
  # 实际编译的是整个源码树，因此禁止路径必须按完整区间再检查一次。
  git -C "$ROOT" diff --name-status "$HOST_COMMIT" "$FIX_COMMIT" -- . \
    > "$WORK/changes-full.txt"
  python3 "$ROOT/scripts/ota/patch_guard.py" \
    --pubspec "$ROOT/pubspec.yaml" \
    --name-status-file "$WORK/changes-full.txt" \
    --json > "$WORK/guard-full.json"

  # 代码生成若改写 Rust/FRB/原生/依赖锁等禁止路径，也必须失败。
  # build_info 的受控恢复是唯一允许的工作区差异。
  GENERATED_DIRTY=$(git -C "$ROOT" status --porcelain --untracked-files=no \
    | grep -v ' lib/core/build_info.dart$' || true)
  if [[ -n "$GENERATED_DIRTY" ]]; then
    echo "❌ 依赖/代码生成改写了受跟踪文件，请先提交生成结果：" >&2
    printf '%s\n' "$GENERATED_DIRTY" >&2
    exit 2
  fi
fi

# publish 只从 flutter_patcher.yaml 读取 store；在隔离 checkout 写入绝对 URI。
python3 - "$ROOT/flutter_patcher.yaml" "$PAGES_DIR" "$BASELINE_DIR" <<'PY'
import pathlib, sys
path = pathlib.Path(sys.argv[1])
text = path.read_text()
text += f"\nstore: {pathlib.Path(sys.argv[2]).as_uri()}\n"
text += f"baseline_store: {pathlib.Path(sys.argv[3]).as_uri()}\n"
path.write_text(text)
PY

OUT="$WORK/patch-$VERSION_CODE-$(date +%s)"
mkdir -p "$OUT"
cd "$ROOT"
PATCH_ARGS=(
  patch ios
  --project "$ROOT"
  --version-code "$VERSION_CODE"
  --baseline-store "file://$BASELINE_DIR"
  --flutter-sdk "$FLUTTER_SDK"
  --out "$OUT/draft"
)
if [[ "$WITHDRAW" == "1" ]]; then
  # CLI 明确禁止 withdraw 与 target/assets/dart-define 同用。
  PATCH_ARGS+=(--withdraw)
else
  PATCH_ARGS+=(--target lib/main.dart)
  PATCH_ARGS+=(--dart-define-from-file=.env)
fi
# OTA_EXTRA_DEFINES 仅允许工作流维护者传入与宿主一致的受控编译参数；
# 撤回不编译，CLI 同样禁止任何 defines。
if [[ "$WITHDRAW" != "1" && -n "${OTA_EXTRA_DEFINES:-}" ]]; then
  # shellcheck disable=SC2206
  PATCH_ARGS+=($OTA_EXTRA_DEFINES)
fi
"$FLUTTER_SDK/bin/dart" run flutter_patcher "${PATCH_ARGS[@]}"

if [[ "$DRY_RUN" == "1" ]]; then
  echo "✅ dry-run：补丁草稿已生成，不签名发布、不提交 Pages"
  exit 0
fi

RECEIPT="$OUT/publish-receipt.json"
PUBLISH_STDOUT="$OUT/publish-stdout.json"
if [[ -n "${OTA_SEQ:-}" ]]; then
  "$FLUTTER_SDK/bin/dart" run flutter_patcher publish \
    --project "$ROOT" --patch "$OUT/draft" --yes \
    --receipt "$RECEIPT" --seq "$OTA_SEQ" | tee "$PUBLISH_STDOUT"
else
  # macOS 自带 Bash 3.2 在 set -u 下展开空数组会报 unbound variable，
  # 因此无 OTA_SEQ 时不要构造/展开空的 SEQ_ARGS。
  "$FLUTTER_SDK/bin/dart" run flutter_patcher publish \
    --project "$ROOT" --patch "$OUT/draft" --yes \
    --receipt "$RECEIPT" | tee "$PUBLISH_STDOUT"
fi

# 相同内容与 seq 重发时插件返回 already_published，但不会写 receipt。
# stdout 是单行 JSON，保存它作为审计回执；其他情况仍以 receipt 为准。
if [[ ! -f "$RECEIPT" ]]; then
  python3 - "$PUBLISH_STDOUT" "$RECEIPT" <<'PY'
import json, pathlib, sys
stdout = pathlib.Path(sys.argv[1]).read_text().strip().splitlines()
payload = None
for line in reversed(stdout):
    try:
        candidate = json.loads(line)
    except json.JSONDecodeError:
        continue
    if isinstance(candidate, dict) and candidate.get('status') == 'already_published':
        payload = candidate
        break
if payload is None:
    raise SystemExit('publish 未生成 receipt，且 stdout 没有 already_published 结果')
pathlib.Path(sys.argv[2]).write_text(json.dumps(payload, indent=2))
PY
fi

python3 - "$RECEIPT" "$PAGES_DIR" "$VERSION_CODE" "$SOURCE_REF" "$WORK" <<'PY'
import hashlib, json, pathlib, sys
receipt_path, pages, version, source, work = map(pathlib.Path, sys.argv[1:5])
receipt = json.loads(receipt_path.read_text())
name = receipt.get('file') or receipt.get('fileName') or receipt.get('name')
if not name:
    raise SystemExit(f'publish receipt 缺少文件名: {receipt}')
patch = pages / str(name)
if not patch.is_file():
    raise SystemExit(f'publish 未写入预期文件: {patch}')
digest = hashlib.sha256(patch.read_bytes()).hexdigest()
audit = {
    'version_code': str(version),
    'source_ref': str(source),
    'file': patch.name,
    'sha256': digest,
    'size': patch.stat().st_size,
    'seq': receipt.get('seq'),
    'status': receipt.get('status'),
    'withdrawal': bool(receipt.get('withdraw', False)),
}
(pathlib.Path(work) / 'audit.json').write_text(json.dumps(audit, indent=2))
print(json.dumps(audit, ensure_ascii=False))
PY

# 由工作流负责 git 提交/推送，便于在推送前回读 diff 和避免脚本越权。
echo "OTA_PATCH_FILE=$PAGES_DIR/$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["file"])' "$WORK/audit.json")" >> "$GITHUB_ENV"
echo "OTA_AUDIT_FILE=$WORK/audit.json" >> "$GITHUB_ENV"
