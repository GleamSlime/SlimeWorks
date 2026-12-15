#!/usr/bin/env bash
# 自适应压缩测试基础设施入口。
# 完整说明见 tests/compression/README.md；本脚本不修改业务代码。
#
# 常用：
#   bash tests/compression/run.sh fixtures --groups core,extended
#   bash tests/compression/run.sh accept
#   SLIME_MEDIA_SAMPLE_ROOT=... SLIME_MEDIA_TEST_ROOT=... \
#     bash tests/compression/run.sh prepare-copy
#   bash tests/compression/run.sh calibrate --manifest <base.json>
#   bash tests/compression/run.sh real-matrix --test-root <test-root> --stage
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$DIR"

if ! command -v python3 >/dev/null 2>&1; then
  echo "错误：需要 python3" >&2
  exit 2
fi
if ! command -v ffmpeg >/dev/null 2>&1 || ! command -v ffprobe >/dev/null 2>&1; then
  echo "错误：需要 ffmpeg 与 ffprobe（建议 >= 5.1，需 libx264/aac/mp3/flac）" >&2
  exit 2
fi

exec python3 -m lib.cli "$@"
