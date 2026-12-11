#!/usr/bin/env bash
# 安装 Rust 原生依赖所需的系统库。
# Ubuntu 镜像偶发卡顿或下载重置：update/install 各允许 3 次，单次命令设置上限，
# 但最后一次仍失败必须返回非零，不能把依赖缺失留给后续编译阶段。
set -euo pipefail

# 测试时可覆盖为假命令；CI 使用默认的 sudo/timeout/apt-get。
SUDO=${SUDO:-sudo}
TIMEOUT=${TIMEOUT:-timeout}
APT_GET=${APT_GET:-apt-get}

for attempt in 1 2 3; do
  echo "--- 更新 apt 软件源（第 $attempt 次）---"
  if "$SUDO" "$TIMEOUT" 120 "$APT_GET" -o Acquire::Retries=3 update; then
    break
  fi
  if [ "$attempt" -eq 3 ]; then
    echo "::error::apt update 连续 3 次失败，请检查 Ubuntu 镜像连通性"
    exit 1
  fi
  sleep 10
done

for attempt in 1 2 3; do
  echo "--- 安装 Rust 构建依赖（第 $attempt 次）---"
  if "$SUDO" "$TIMEOUT" 300 "$APT_GET" -o Acquire::Retries=3 install -y \
    build-essential cmake clang libclang-dev pkg-config perl; then
    break
  fi
  if [ "$attempt" -eq 3 ]; then
    echo "::error::apt 依赖安装连续 3 次失败，请检查 Ubuntu 镜像连通性"
    exit 1
  fi
  sleep 10
done
