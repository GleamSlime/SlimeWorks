#!/usr/bin/env bash
# 自适应压缩（compression_module）Rust 侧验证入口。
#
# 用法：
#   bash scripts/compression_check.sh                 # 单元测试 + 全部真实 FFmpeg 集成测试
#   bash scripts/compression_check.sh --unit          # 只跑纯逻辑/数据库单元测试
#   bash scripts/compression_check.sh --acceptance    # 只跑 #62 自动化验收（5% 边界/故障注入/去重/故障矩阵）
#   bash scripts/compression_check.sh --calibrate DIR # 用本机样本目录校准 CRF/码率，报告输出到临时目录
#
# 说明：
# - 集成测试会自己生成短样本，只读写临时目录，不会碰真实媒体目录；
# - 压缩模块是进程级单例，集成测试必须串行执行；
# - compression_acceptance / compression_fault_recovery 覆盖 issue #62 的
#   严格 5%/故障注入/去重/故障矩阵；
#   故障注入钩子只在调试/测试构建（debug_assertions）启用，发布构建为空操作；
# - 云端 CI 已由 release.yml 的 test-rust 安装 ffmpeg 并跑 cargo test --workspace，
#   因此两个集成测试二进制都会进入 CI；四预设矩阵与真实样本验收见 tests/compression/run.sh accept。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT/rust"

MODE="all"
CALIBRATE_DIR=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --unit)
      MODE="unit"
      shift
      ;;
    --acceptance)
      MODE="acceptance"
      shift
      ;;
    --calibrate)
      MODE="calibrate"
      CALIBRATE_DIR="${2:-}"
      if [[ -z "$CALIBRATE_DIR" ]]; then
        echo "--calibrate 需要样本目录" >&2
        exit 2
      fi
      shift 2
      ;;
    *)
      echo "未知参数: $1" >&2
      exit 2
      ;;
  esac
done

if ! command -v cargo >/dev/null 2>&1; then
  echo "未找到 cargo，请先按 docs/dev-environment.md 准备 Rust 工具链" >&2
  exit 1
fi

require_ffmpeg() {
  if ! command -v ffmpeg >/dev/null 2>&1 || ! command -v ffprobe >/dev/null 2>&1; then
    echo "缺少 ffmpeg/ffprobe，无法运行自适应压缩验证" >&2
    exit 1
  fi
}

echo "== 编译检查 =="
cargo check -p compression_module --all-targets

if [[ "$MODE" != "acceptance" ]]; then
  echo "== 单元测试（参数决策/状态机/数据库/恢复）=="
  cargo test -p compression_module --lib
fi

if [[ "$MODE" == "unit" ]]; then
  exit 0
fi

require_ffmpeg

if [[ "$MODE" == "acceptance" ]]; then
  echo "== #62 自动化验收（串行）=="
  cargo test -p compression_module --test compression_acceptance -- --test-threads=1
  cargo test -p compression_module --test compression_fault_recovery -- --test-threads=1
  exit 0
fi

if [[ "$MODE" == "calibrate" ]]; then
  OUT="$(mktemp -d "${TMPDIR:-/tmp}/compression-calibration.XXXXXX")"
  echo "== 参数校准（样本只读，报告在 $OUT）=="
  cargo run -p compression_module --bin compression_calibrate -- \
    --root "$CALIBRATE_DIR" --out "$OUT" --ssim --sample-seconds 60
  echo "校准报告目录: $OUT"
  exit 0
fi

echo "== 真实 FFmpeg 集成测试（串行）=="
cargo test -p compression_module --test compression_flow -- --test-threads=1
cargo test -p compression_module --test compression_acceptance -- --test-threads=1
cargo test -p compression_module --test compression_fault_recovery -- --test-threads=1

echo "自适应压缩验证完成"
