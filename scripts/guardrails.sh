#!/usr/bin/env bash
# 轻量守卫统一入口：static 不依赖 Flutter/Rust，contracts 复用现有契约测试。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

MODE="${1:-static}"
case "$MODE" in
  static|contracts|all) ;;
  *)
    echo "用法: bash scripts/guardrails.sh [static|contracts|all]" >&2
    exit 2
    ;;
esac

run_static() {
  echo "== FRB 版本与生成文件标记 =="
  python3 scripts/ci/check_frb.py metadata

  echo "== Workflow 输出引用 =="
  python3 scripts/ci/check_workflow_outputs.py

  echo "== CI 辅助脚本测试 =="
  python3 test/scripts/watch_actions_test.py
  python3 scripts/ci/test_artifact_manifest.py
  python3 scripts/ci/test_verify_release_assets.py
  python3 scripts/ci/test_render_inno_setup.py
  python3 scripts/ci/test_release_embedded.py
  python3 scripts/ci/test_release_workflow_variants.py
  python3 scripts/ci/test_appcast_update.py
  python3 scripts/ci/test_private_strings.py
  python3 scripts/ci/test_pgyer_upload.py
  python3 scripts/ci/test_file_sizes.py
  python3 scripts/ci/test_page_imports.py
  python3 scripts/ci/test_ios_manga_env.py
  (cd scripts/ci && python3 test_widget_release.py)
  python3 scripts/loadtest/tests/test_isolation.py
  python3 scripts/loadtest/tests/test_metrics.py
  python3 scripts/loadtest/tests/test_actions.py
  python3 scripts/loadtest/tests/test_seed_assets.py

  echo "== Dart/Rust 文件规模棘轮 =="
  python3 scripts/ci/check_file_sizes.py

  echo "== page 层禁止 import slime_rust =="
  python3 scripts/ci/check_page_imports.py

  echo "== 新增内容私密信息检查 =="
  private_base="${GUARDRAILS_PRIVATE_BASE:-HEAD}"
  # 强推/历史重写后 event.before 可能已不在远端对象库，退回与上一提交比较。
  if ! git cat-file -e "${private_base}^{commit}" 2>/dev/null; then
    echo "基线 ${private_base} 不存在，改用 HEAD~1"
    private_base="HEAD~1"
  fi
  python3 scripts/ci/check_private_strings.py --base "$private_base"

  if [ "${GUARDRAILS_FRB_CODEGEN:-0}" = "1" ]; then
    echo "== FRB 重新生成一致性 =="
    python3 scripts/ci/check_frb.py codegen
  fi
}

run_contracts() {
  if ! command -v flutter >/dev/null 2>&1; then
    echo "::error::未找到 flutter，无法运行契约测试" >&2
    exit 1
  fi
  flutter test \
    test/route_contract_test.dart \
    test/node_action_contract_test.dart \
    test/e2e_headless_node_contract_test.dart \
    test/dashboard_widget_contract_test.dart
}

if [ "$MODE" = "static" ] || [ "$MODE" = "all" ]; then
  run_static
fi
if [ "$MODE" = "contracts" ] || [ "$MODE" = "all" ]; then
  run_contracts
fi

echo "守卫检查通过：$MODE"
