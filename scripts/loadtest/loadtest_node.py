#!/usr/bin/env python3
"""slime_node 10 万书籍只读接口压测（Python 标准库）。

安全边界：
- 必须显式传 `--data-dir` 与 `--config`，且两者位于同一带隔离标记的临时目录。
- 启动节点前校验路径不在生产目录、用户主目录或系统目录，清空 SLIME_NODE_* 环境变量覆盖。
- 运行前后记录生产目录/配置状态，发现变化即失败；绝不读写真实媒体库/配置。

用法示例见 `--help` 或 `scripts/loadtest/seed_100k.py` 输出。
"""

from __future__ import annotations

import argparse
from dataclasses import dataclass
from datetime import datetime, timezone
import hashlib
import http.client
import json
import math
import os
from pathlib import Path
import platform
import shutil
import socket
import statistics
import subprocess
import sys
import threading
import time
import urllib.parse

sys.path.insert(0, str(Path(__file__).resolve().parent))
from isolation import (  # noqa: E402
    IsolationError,
    default_home,
    default_production_roots,
    sanitized_node_env,
    snapshot_production_state,
    validate_isolated_path,
    validate_node_config,
)


@dataclass
class RequestSpec:
    method: str
    path: str
    headers: dict[str, str]
    body: bytes | None


@dataclass
class Endpoint:
    name: str
    describe: str
    spec: RequestSpec
    expected_kind: str  # json | binary
    timeout: float = 15.0
    duration: float = 3.0
    max_requests: int = 1200
    warmup: int = 2
    isolate_levels: bool = False
    allow_warmup_timeout: bool = False


# 计算从起始时间到现在的毫秒数。
def elapsed_ms(start: float) -> float:
    return (time.monotonic() - start) * 1000.0


def http_request(
    host: str,
    port: int,
    spec: RequestSpec,
    timeout: float,
    body_prefix_limit: int | None = None,
) -> tuple[int | None, bytes, int, str | None]:
    """返回 (status, body 前缀/全文, 响应字节数, error_kind)。

    `body_prefix_limit` 非 None 时只保留前缀并流式计数，避免基线全量响应把
    Python 客户端自身内存打满（服务端内存问题仍由服务端指标体现）。
    """
    connection = http.client.HTTPConnection(host, port, timeout=timeout)
    try:
        connection.request(
            spec.method,
            spec.path,
            body=spec.body,
            headers=spec.headers,
        )
        response = connection.getresponse()
        if body_prefix_limit is None:
            data = response.read()
            return response.status, data, len(data), None
        kept = bytearray()
        total = 0
        while True:
            chunk = response.read(65536)
            if not chunk:
                break
            total += len(chunk)
            if len(kept) < body_prefix_limit:
                kept.extend(chunk[: body_prefix_limit - len(kept)])
        return response.status, bytes(kept), total, None
    except (socket.timeout, TimeoutError):
        return None, b"", 0, "timeout"
    except ConnectionRefusedError:
        return None, b"", 0, "connection_refused"
    except (ConnectionResetError, BrokenPipeError, http.client.RemoteDisconnected):
        return None, b"", 0, "connection_reset"
    except (OSError, http.client.HTTPException) as error:
        return None, b"", 0, f"http_error:{type(error).__name__}"
    finally:
        try:
            connection.close()
        except OSError:
            pass


# 按状态码、响应类型与 success 字段判断请求是否成功。
def response_ok(
    status: int | None,
    body: bytes,
    kind: str,
    body_len: int | None = None,
) -> bool:
    if status != 200:
        return False
    if kind == "binary":
        return (body_len if body_len is not None else len(body)) > 0
    # 普通 /node/call 与 /health 的字段顺序不同，统一按前缀里是否含 success:true 判定。
    prefix = body[:512]
    return b'"success":true' in prefix and b'"success":false' not in prefix


# 校验预热响应：章节数未重算、搜索有命中。
def validate_warmup_payload(endpoint: Endpoint, body: bytes) -> None:
    if endpoint.name == "chapter_counts":
        payload = json.loads(body)
        data = payload.get("data") or {}
        if data.get("computed", 0) != 0:
            raise RuntimeError(
                "chapter_counts warmup 触发了重新计算（说明 seed 的 chapter_counts.json 未被节点读到）: "
                f"{data}"
            )
    if endpoint.name == "novel_search":
        payload = json.loads(body)
        data = payload.get("data") or []
        if not isinstance(data, list) or not data:
            raise RuntimeError("novel_search warmup 没有命中任何书籍，请检查 seed 关键词")


class NodeProcess:
    # 保存节点进程配置与日志路径。
    def __init__(
        self,
        binary: Path,
        data_dir: Path,
        config_path: Path,
        isolation_root: Path,
        port: int,
        base_env: dict[str, str],
    ) -> None:
        self.binary = binary
        self.data_dir = data_dir
        self.config_path = config_path
        self.isolation_root = isolation_root
        self.port = port
        self.base_env = base_env
        self.process: subprocess.Popen[bytes] | None = None
        self.stdout_path = isolation_root / "node.stdout.log"
        self.stderr_path = isolation_root / "node.stderr.log"

    # 启动节点并轮询 /health，超时或提前退出时抛错。
    def start(self, wait_seconds: float = 45.0) -> None:
        env = sanitized_node_env(self.data_dir, self.base_env)
        stdout = self.stdout_path.open("ab")
        stderr = self.stderr_path.open("ab")
        try:
            self.process = subprocess.Popen(
                [
                    str(self.binary),
                    "--config",
                    str(self.config_path),
                    "--data-dir",
                    str(self.data_dir),
                    "--port",
                    str(self.port),
                ],
                env=env,
                cwd=str(self.isolation_root),
                stdin=subprocess.DEVNULL,
                stdout=stdout,
                stderr=stderr,
            )
        finally:
            stdout.close()
            stderr.close()
        deadline = time.monotonic() + wait_seconds
        health = RequestSpec(
            "GET",
            "/health",
            {"Accept-Encoding": "identity", "Connection": "close"},
            None,
        )
        while time.monotonic() < deadline:
            if self.process.poll() is not None:
                raise RuntimeError(
                    f"slime_node 启动即退出，退出码 {self.process.returncode}；"
                    f"stderr 末尾:\n{self.tail(self.stderr_path)}"
                )
            status, body, body_len, error = http_request(
                "127.0.0.1", self.port, health, 1.0
            )
            if error is None and response_ok(status, body, "json", body_len):
                # 节点在监听后仍会同步恢复小说 AI 任务等启动任务；等启动阶段收尾再发业务请求，
                # 避免基线版本冷启动首次绑定数据库的竞态干扰压测指标。
                time.sleep(1.0)
                if self.process.poll() is not None:
                    raise RuntimeError(
                        f"slime_node 启动阶段退出，退出码 {self.process.returncode}；"
                        f"stderr 末尾:\n{self.tail(self.stderr_path)}"
                    )
                return
            time.sleep(0.1)
        raise RuntimeError(
            f"等待 /health 超时（{wait_seconds:.0f}s）；stderr 末尾:\n{self.tail(self.stderr_path)}"
        )

    # 读取日志文件末尾内容，失败返回占位文本。
    @staticmethod
    def tail(path: Path, limit: int = 2000) -> str:
        try:
            data = path.read_bytes()
            return data[-limit:].decode("utf-8", errors="replace")
        except OSError:
            return "<无日志>"

    # 终止节点进程，超时后强制结束。
    def stop(self) -> None:
        process = self.process
        if process is None or process.poll() is not None:
            self.process = None
            return
        process.terminate()
        try:
            process.wait(timeout=8)
        except subprocess.TimeoutExpired:
            process.kill()
            try:
                process.wait(timeout=5)
            except subprocess.TimeoutExpired:
                pass
        self.process = None

    # 停止后短暂等待再重新启动节点。
    def restart(self) -> None:
        self.stop()
        time.sleep(0.2)
        self.start()

    def alive(self) -> bool:
        return self.process is not None and self.process.poll() is None


# 根据 seed 状态构造各只读接口压测配置。
def build_endpoints(state: dict, auth_digest: str) -> list[Endpoint]:
    json_headers = {
        "Content-Type": "application/json",
        "X-SW-Auth": auth_digest,
        "Accept-Encoding": "identity",
        "Connection": "close",
    }
    binary_headers = {
        "Accept-Encoding": "identity",
        "Connection": "close",
    }

    # 构造 /node/call POST 接口配置。
    def call(
        name: str,
        describe: str,
        action: str,
        params: dict,
        *,
        timeout: float = 15.0,
        duration: float = 3.0,
        max_requests: int = 1200,
        warmup: int = 2,
        isolate_levels: bool = False,
        allow_warmup_timeout: bool = False,
    ) -> Endpoint:
        body = json.dumps(
            {"action": action, "params": params},
            ensure_ascii=False,
            separators=(",", ":"),
        ).encode("utf-8")
        return Endpoint(
            name=name,
            describe=describe,
            spec=RequestSpec("POST", "/node/call", json_headers, body),
            expected_kind="json",
            timeout=timeout,
            duration=duration,
            max_requests=max_requests,
            warmup=warmup,
            isolate_levels=isolate_levels,
            allow_warmup_timeout=allow_warmup_timeout,
        )

    # 构造二进制 GET 接口配置。
    def get_bytes(name: str, describe: str, path: str, **kwargs) -> Endpoint:
        return Endpoint(
            name=name,
            describe=describe,
            spec=RequestSpec("GET", path, binary_headers, None),
            expected_kind="binary",
            **kwargs,
        )

    first_book = state["first_book"]
    media = state["media"]
    keyword = state.get("search_keyword", "压测关键词")
    folder_id = first_book["folder_id"]
    auth_query = urllib.parse.quote(auth_digest)

    endpoints: list[Endpoint] = [
        Endpoint(
            name="health",
            describe="GET /health 健康检查",
            spec=RequestSpec(
                "GET",
                "/health",
                {"Accept-Encoding": "identity", "Connection": "close"},
                None,
            ),
            expected_kind="json",
            timeout=10.0,
            duration=3.0,
            max_requests=3000,
            warmup=3,
        ),
        call(
            "novel_list",
            "list_novels（带 limit=100；基线忽略该参数会返回全量）",
            "list_novels",
            {"with_cover": False, "limit": 100, "offset": 0},
            timeout=25.0,
            duration=4.0,
            max_requests=120,
            warmup=1,
        ),
        call(
            "novel_detail",
            "get_novel_content 单本书详情",
            "get_novel_content",
            {"file_path": first_book["file_path"]},
            timeout=15.0,
            duration=3.0,
            max_requests=600,
            warmup=2,
        ),
        call(
            "novel_search",
            f"search_all_novels（关键词 {keyword}）",
            "search_all_novels",
            {"keyword": keyword, "with_cover": False},
            timeout=20.0,
            duration=4.0,
            max_requests=160,
            warmup=1,
            isolate_levels=True,
            allow_warmup_timeout=True,
        ),
        call(
            "novel_folders",
            "list_novel_folders 文件夹列表",
            "list_novel_folders",
            {},
            timeout=15.0,
            duration=3.0,
            max_requests=1200,
            warmup=2,
        ),
        get_bytes(
            "novel_folder_cover",
            "GET /node/novel_folder_cover 文件夹封面（已预热缓存）",
            f"/node/novel_folder_cover?folder_id={urllib.parse.quote(folder_id)}&sw_auth={auth_query}",
            timeout=15.0,
            duration=3.0,
            max_requests=1200,
            warmup=2,
        ),
        call(
            "chapter_counts",
            "compute_chapter_counts（seed 已全部预填，只读校验）",
            "compute_chapter_counts",
            {"limit": 100},
            timeout=15.0,
            duration=3.0,
            max_requests=800,
            warmup=2,
        ),
        call(
            "media_collections",
            "list_media_collections 媒体集合列表",
            "list_media_collections",
            {},
            timeout=15.0,
            duration=3.0,
            max_requests=1200,
            warmup=2,
        ),
        call(
            "media_folders",
            "list_media_folders 媒体文件夹列表",
            "list_media_folders",
            {},
            timeout=15.0,
            duration=3.0,
            max_requests=1200,
            warmup=2,
        ),
        call(
            "media_items",
            "get_media_collection_items 媒体项列表/详情",
            "get_media_collection_items",
            {"collection_id": media["collection_id"]},
            timeout=15.0,
            duration=3.0,
            max_requests=1200,
            warmup=2,
        ),
        get_bytes(
            "media_file",
            "GET /node/media 媒体文件读取（原图）",
            "/node/media?path="
            + urllib.parse.quote(media["item_path"])
            + f"&sw_auth={auth_query}",
            timeout=15.0,
            duration=3.0,
            max_requests=1000,
            warmup=2,
        ),
        call(
            "compression_status",
            "compression_get_status 压缩状态",
            "compression_get_status",
            {},
            timeout=15.0,
            duration=3.0,
            max_requests=800,
            warmup=2,
        ),
        call(
            "compression_jobs",
            "compression_list_jobs 压缩任务列表",
            "compression_list_jobs",
            {"limit": 50},
            timeout=15.0,
            duration=3.0,
            max_requests=800,
            warmup=2,
        ),
        call(
            "novel_ai_tasks",
            "list_novel_ai_tasks 小说 AI 任务状态",
            "list_novel_ai_tasks",
            {"limit": 20},
            timeout=15.0,
            duration=3.0,
            max_requests=800,
            warmup=2,
        ),
        call(
            "thumb_progress",
            "get_thumb_progress 缩略图任务进度",
            "get_thumb_progress",
            {},
            timeout=15.0,
            duration=3.0,
            max_requests=800,
            warmup=2,
        ),
    ]
    return endpoints


# 预生成示例文件夹封面并校验版本非空。
def prepare_folder_cover(host: str, port: int, config: dict, folder_id: str) -> None:
    auth_digest = hashlib.sha256(config["auth"].encode("utf-8")).hexdigest()
    spec = RequestSpec(
        "POST",
        "/node/call",
        {
            "Content-Type": "application/json",
            "X-SW-Auth": auth_digest,
            "Accept-Encoding": "identity",
            "Connection": "close",
        },
        json.dumps(
            {
                "action": "ensure_novel_folder_covers",
                "params": {"folder_ids": [folder_id]},
            },
            ensure_ascii=False,
            separators=(",", ":"),
        ).encode("utf-8"),
    )
    status, body, body_len, error = http_request(host, port, spec, 30.0)
    if error is not None or not response_ok(status, body, "json", body_len):
        raise RuntimeError(
            f"预热文件夹封面失败: error={error} status={status} body={body[:300]!r}"
        )
    payload = json.loads(body)
    versions = (payload.get("data") or {}).get("cover_versions") or {}
    if not versions.get(folder_id):
        raise RuntimeError(f"文件夹封面生成失败（version 为空）: {versions}")


# 按最近秩法计算排序样本的百分位值。
def percentile(sorted_values: list[float], p: float) -> float:
    if not sorted_values:
        return 0.0
    rank = max(1, math.ceil((p / 100.0) * len(sorted_values)))
    return sorted_values[min(rank - 1, len(sorted_values) - 1)]


# 以指定并发运行一轮压测并汇总延迟与吞吐指标。
def run_level(
    host: str,
    port: int,
    endpoint: Endpoint,
    concurrency: int,
) -> dict:
    thread_latencies: list[list[float]] = [[] for _ in range(concurrency)]
    thread_results: list[dict] = [
        {
            "requests": 0,
            "errors": 0,
            "bytes": 0,
            "timeouts": 0,
            "status_counts": {},
        }
        for _ in range(concurrency)
    ]
    lock = threading.Lock()
    total_requests = 0
    stop_event = threading.Event()
    start_event = threading.Event()

    # 压测工作线程：在时间窗口内循环发请求并记录指标。
    def worker(index: int) -> None:
        nonlocal total_requests
        latencies = thread_latencies[index]
        result = thread_results[index]
        start_event.wait()
        deadline = start + endpoint.duration
        while not stop_event.is_set() and time.monotonic() < deadline:
            with lock:
                if total_requests >= endpoint.max_requests:
                    stop_event.set()
                    break
                total_requests += 1
            request_started = time.monotonic()
            status, body, body_len, error = http_request(
                host, port, endpoint.spec, endpoint.timeout, body_prefix_limit=512
            )
            latency = (time.monotonic() - request_started) * 1000.0
            latencies.append(latency)
            result["requests"] += 1
            result["bytes"] += body_len
            status_key = str(status) if error is None else (error or "unknown")
            result["status_counts"][status_key] = (
                result["status_counts"].get(status_key, 0) + 1
            )
            if error == "timeout":
                result["timeouts"] += 1
            if error is not None or not response_ok(
                status, body, endpoint.expected_kind, body_len
            ):
                result["errors"] += 1

    threads = [
        threading.Thread(target=worker, args=(index,), daemon=True)
        for index in range(concurrency)
    ]
    for thread in threads:
        thread.start()
    # 先记录起始时间，再放行线程，避免把线程创建时间算进测量窗口。
    start = time.monotonic()
    start_event.set()
    for thread in threads:
        thread.join()

    elapsed = max(time.monotonic() - start, 1e-9)
    total = sum(item["requests"] for item in thread_results)
    errors = sum(item["errors"] for item in thread_results)
    timeouts = sum(item["timeouts"] for item in thread_results)
    total_bytes = sum(item["bytes"] for item in thread_results)
    status_counts: dict[str, int] = {}
    for item in thread_results:
        for key, value in item["status_counts"].items():
            status_counts[key] = status_counts.get(key, 0) + value
    latencies = sorted(value for group in thread_latencies for value in group)
    average_ms = statistics.fmean(latencies) if latencies else 0.0
    return {
        "endpoint": endpoint.name,
        "concurrency": concurrency,
        "requests": total,
        "errors": errors,
        "error_rate": round(errors / total, 6) if total else 0.0,
        "timeouts": timeouts,
        # RPS 以成功请求计（错误率单列）；total_rps 保留总请求吞吐便于对照。
        "rps": round((total - errors) / elapsed, 3),
        "total_rps": round(total / elapsed, 3),
        "avg_ms": round(average_ms, 3),
        "p50_ms": round(percentile(latencies, 50), 3),
        "p95_ms": round(percentile(latencies, 95), 3),
        "p99_ms": round(percentile(latencies, 99), 3),
        "avg_response_bytes": round(total_bytes / total, 1) if total else 0.0,
        "elapsed_seconds": round(elapsed, 3),
        "status_counts": status_counts,
    }


# 采集平台、CPU 与内存总量等主机信息。
def collect_host_info() -> dict:
    memory_total = None
    try:
        for line in Path("/proc/meminfo").read_text(encoding="utf-8").splitlines():
            if line.startswith("MemTotal:"):
                memory_total = int(line.split()[1]) * 1024
                break
    except OSError:
        pass
    return {
        "platform": platform.platform(),
        "python": platform.python_version(),
        "cpu_count": os.cpu_count(),
        "memory_total_bytes": memory_total,
    }


# 读取仓库当前 HEAD 提交号，失败返回 None。
def git_commit(repo_root: Path) -> str | None:
    try:
        result = subprocess.run(
            ["git", "-C", str(repo_root), "rev-parse", "HEAD"],
            capture_output=True,
            text=True,
            check=False,
        )
        return result.stdout.strip() or None
    except OSError:
        return None


# 流式计算文件 SHA-256 摘要。
def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


# 将压测报告渲染为 Markdown 文本。
def format_markdown(report: dict) -> str:
    lines: list[str] = []
    lines.append(f"# slime_node 压测报告（{report['label']}）")
    lines.append("")
    lines.append(f"- 生成时间：{report['generated_at']}")
    lines.append(f"- git commit：{report.get('git_commit')}")
    lines.append(
        f"- node 二进制：{report['binary']['path']} "
        f"(sha256={report['binary']['sha256'][:16]}…, {report['binary']['size_bytes']} bytes)"
    )
    lines.append(
        f"- 主机：{report['host']['platform']} / cpu={report['host']['cpu_count']} / "
        f"mem={report['host']['memory_total_bytes']}"
    )
    lines.append(
        f"- 并发：{report['config']['concurrency']}，单请求超时见各接口配置，"
        f"客户端：Python 标准库 http.client（Connection: close）"
    )
    lines.append("")
    lines.append("## 隔离与生产保护")
    lines.append("")
    isolation = report["isolation"]
    lines.append(f"- 隔离根：`{isolation['isolation_root']}`")
    lines.append(f"- data-dir：`{isolation['data_dir']}`")
    lines.append(f"- config：`{isolation['config_path']}`")
    lines.append(f"- media-roots：{isolation['media_roots']}")
    lines.append(f"- 生产保护校验：`{json.dumps(isolation['production_guard'], ensure_ascii=False)}`")
    lines.append("")
    lines.append("## 数据规模")
    lines.append("")
    lines.append("```json")
    lines.append(json.dumps(report["dataset"], ensure_ascii=False, indent=2))
    lines.append("```")
    lines.append("")
    lines.append("## 指标")
    lines.append("")
    lines.append(
        "| 接口 | 并发 | 请求数 | 成功RPS | 平均(ms) | P50(ms) | P95(ms) | P99(ms) | 错误率 | 平均响应(B) |"
    )
    lines.append("|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|")
    for row in report["results"]:
        lines.append(
            f"| {row['endpoint']} | {row['concurrency']} | {row['requests']} | {row['rps']} | "
            f"{row['avg_ms']} | {row['p50_ms']} | {row['p95_ms']} | {row['p99_ms']} | "
            f"{row['error_rate'] * 100:.2f}% | {row['avg_response_bytes']} |"
        )
    if report.get("comparison"):
        lines.append("")
        lines.append("## 与基线对比")
        lines.append("")
        lines.append(
            "| 接口 | 并发 | 基线RPS | 修复RPS | RPS倍数 | 基线P95 | 修复P95 | 基线错误率 | 修复错误率 | 基线响应B | 修复响应B |"
        )
        lines.append("|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|")
        for item in report["comparison"]:
            lines.append(
                f"| {item['endpoint']} | {item['concurrency']} | {item['baseline_rps']} | "
                f"{item['current_rps']} | {item['rps_ratio']} | {item['baseline_p95_ms']} | "
                f"{item['current_p95_ms']} | {item['baseline_error_rate'] * 100:.2f}% | "
                f"{item['current_error_rate'] * 100:.2f}% | {item['baseline_avg_response_bytes']} | "
                f"{item['current_avg_response_bytes']} |"
            )
    lines.append("")
    return "\n".join(lines)


# 按接口与并发级别对比当前结果与基线指标。
def build_comparison(
    current_results: list[dict], baseline: dict
) -> list[dict]:
    baseline_map = {
        (row["endpoint"], row["concurrency"]): row
        for row in baseline.get("results", [])
    }
    comparison: list[dict] = []
    for row in current_results:
        base = baseline_map.get((row["endpoint"], row["concurrency"]))
        if base is None:
            continue
        base_rps = base.get("rps", 0.0)
        current_rps = row.get("rps", 0.0)
        ratio = round(current_rps / base_rps, 2) if base_rps > 0 else None
        comparison.append(
            {
                "endpoint": row["endpoint"],
                "concurrency": row["concurrency"],
                "baseline_rps": base_rps,
                "current_rps": current_rps,
                "rps_ratio": ratio,
                "baseline_p95_ms": base.get("p95_ms"),
                "current_p95_ms": row.get("p95_ms"),
                "baseline_error_rate": base.get("error_rate", 0.0),
                "current_error_rate": row.get("error_rate", 0.0),
                "baseline_avg_response_bytes": base.get("avg_response_bytes"),
                "current_avg_response_bytes": row.get("avg_response_bytes"),
            }
        )
    return comparison


# 解析参数、校验隔离配置并执行压测与报告输出。
def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bin", help="slime_node 可执行文件（默认 rust/target/release/slime_node）")
    parser.add_argument("--data-dir", required=True, help="隔离 data-dir（必须位于带标记的临时隔离根内）")
    parser.add_argument("--config", required=True, help="隔离节点配置 JSON")
    parser.add_argument("--state", help="seed-state.json（默认取隔离根下 seed-state.json）")
    parser.add_argument("--label", default="run", help="报告标签，如 baseline / fixed")
    parser.add_argument("--report-dir", help="报告目录（默认仓库下 loadtest-reports）")
    parser.add_argument(
        "--concurrency",
        default="1,10,50,100",
        help="逗号分隔的并发级别",
    )
    parser.add_argument("--only", help="只跑指定接口（逗号分隔 name）")
    parser.add_argument("--port", type=int, default=0, help="节点监听端口（默认自动选空闲端口）")
    parser.add_argument("--warmup-scale", type=float, default=1.0, help="warmup 次数缩放（调试用）")
    parser.add_argument("--compare-json", help="与基线 JSON 对比生成对比表")
    args = parser.parse_args()

    repo_root = Path(__file__).resolve().parents[2]
    env = os.environ
    home = default_home(env)
    production_roots = default_production_roots(env, home)
    before_production = snapshot_production_state(env)
    try:
        validated = validate_node_config(args.config, args.data_dir, env=env)
    except IsolationError as error:
        print(f"拒绝运行：{error}", file=sys.stderr)
        return 2

    data_dir = Path(validated["data_dir"])
    config_path = Path(validated["config_path"])
    isolation_root = Path(validated["isolation_root"])
    config = validated["config"]
    state_path = (
        Path(args.state).resolve()
        if args.state
        else isolation_root / "seed-state.json"
    )
    validated_state = validate_isolated_path(
        state_path,
        role="--state",
        env=env,
        home=home,
        production_roots=production_roots,
        expected_root=isolation_root,
    )
    state = json.loads(validated_state.resolved.read_text(encoding="utf-8"))

    binary = (
        Path(args.bin).resolve()
        if args.bin
        else (repo_root / "rust" / "target" / "release" / "slime_node").resolve()
    )
    if not binary.is_file():
        print(f"拒绝运行：找不到 slime_node 可执行文件: {binary}", file=sys.stderr)
        return 2
    report_dir = Path(args.report_dir).resolve() if args.report_dir else repo_root / "loadtest-reports"
    report_dir.mkdir(parents=True, exist_ok=True)
    levels = [int(item.strip()) for item in args.concurrency.split(",") if item.strip()]
    if not levels or any(level < 1 for level in levels):
        parser.error("--concurrency 必须是正整数列表")

    auth_digest = hashlib.sha256(config["auth"].encode("utf-8")).hexdigest()
    endpoints = build_endpoints(state, auth_digest)
    if args.only:
        wanted = {item.strip() for item in args.only.split(",") if item.strip()}
        endpoints = [endpoint for endpoint in endpoints if endpoint.name in wanted]
        if not endpoints:
            parser.error("--only 没有匹配到任何接口")

    port = args.port or 0
    if port == 0:
        with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as sock:
            sock.bind(("127.0.0.1", 0))
            port = int(sock.getsockname()[1])

    host = "127.0.0.1"
    node = NodeProcess(binary, data_dir, config_path, isolation_root, port, env)
    node_restarts = 0
    warmup_timeouts: list[str] = []
    results: list[dict] = []
    try:
        node.start()
        prepare_folder_cover(host, port, config, state["first_book"]["folder_id"])
        for endpoint in endpoints:
            warmup_count = max(1, int(round(endpoint.warmup * args.warmup_scale)))
            warmup_timed_out = False
            for _ in range(warmup_count):
                status, body, body_len, error = http_request(
                    host, port, endpoint.spec, endpoint.timeout
                )
                if endpoint.allow_warmup_timeout and error == "timeout":
                    warmup_timed_out = True
                    warmup_timeouts.append(endpoint.name)
                    print(
                        f"[{args.label}] 警告：{endpoint.name} warmup 超时 "
                        f"({endpoint.timeout:.0f}s)，跳过 warmup 并重启节点",
                        file=sys.stderr,
                    )
                    break
                if error is not None or not response_ok(
                    status, body, endpoint.expected_kind, body_len
                ):
                    raise RuntimeError(
                        f"warmup 失败 {endpoint.name}: error={error} status={status} "
                        f"body={body[:300]!r}"
                    )
                if endpoint.expected_kind == "json":
                    try:
                        validate_warmup_payload(endpoint, body)
                    except (json.JSONDecodeError, RuntimeError) as error:
                        raise RuntimeError(f"warmup 校验失败 {endpoint.name}: {error}") from error
            if warmup_timed_out:
                node.restart()
                node_restarts += 1
            for level_index, concurrency in enumerate(levels):
                if endpoint.isolate_levels and level_index > 0:
                    node.restart()
                    node_restarts += 1
                row = run_level(host, port, endpoint, concurrency)
                row["endpoint_description"] = endpoint.describe
                results.append(row)
                print(
                    f"[{args.label}] {endpoint.name} c={concurrency}: "
                    f"req={row['requests']} rps={row['rps']} p95={row['p95_ms']}ms "
                    f"err={row['error_rate'] * 100:.2f}% bytes={row['avg_response_bytes']}",
                    flush=True,
                )
                has_remaining = (
                    level_index + 1 < len(levels)
                    or endpoint is not endpoints[-1]
                )
                next_level_will_restart = (
                    endpoint.isolate_levels and level_index + 1 < len(levels)
                )
                if (
                    has_remaining
                    and not next_level_will_restart
                    and (row["timeouts"] > 0 or not node.alive())
                ):
                    node.restart()
                    node_restarts += 1
    finally:
        node.stop()

    after_production = snapshot_production_state(env)
    production_unchanged = before_production == after_production
    if not production_unchanged:
        print("错误：检测到生产目录状态发生变化！", file=sys.stderr)

    baseline = None
    if args.compare_json:
        baseline = json.loads(Path(args.compare_json).read_text(encoding="utf-8"))
    report = {
        "label": args.label,
        "generated_at": datetime.now(timezone.utc).isoformat(),
        "git_commit": git_commit(repo_root),
        "host": collect_host_info(),
        "binary": {
            "path": str(binary),
            "size_bytes": binary.stat().st_size,
            "sha256": sha256_file(binary),
        },
        "isolation": {
            "isolation_root": str(isolation_root),
            "data_dir": str(data_dir),
            "config_path": str(config_path),
            "media_roots": validated["media_roots"],
            "production_guard": {
                "checked_roots": sorted(before_production.keys()),
                "unchanged": production_unchanged,
                "before": before_production,
                "after": after_production,
            },
        },
        "dataset": state.get("counts", {}),
        "config": {
            "concurrency": levels,
            "endpoints": [
                {
                    "name": endpoint.name,
                    "description": endpoint.describe,
                    "timeout_seconds": endpoint.timeout,
                    "duration_seconds": endpoint.duration,
                    "max_requests": endpoint.max_requests,
                    "warmup": max(1, int(round(endpoint.warmup * args.warmup_scale))),
                    "isolate_levels": endpoint.isolate_levels,
                }
                for endpoint in endpoints
            ],
            "node_restarts": node_restarts,
            "warmup_timeouts": warmup_timeouts,
            "client": "python-stdlib-http.client",
        },
        "results": results,
    }
    if baseline is not None:
        report["comparison"] = build_comparison(results, baseline)
        report["baseline_label"] = baseline.get("label")

    json_path = report_dir / f"{args.label}.json"
    markdown_path = report_dir / f"{args.label}.md"
    json_path.write_text(
        json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
    )
    markdown_path.write_text(format_markdown(report), encoding="utf-8")
    print(f"报告已写入: {markdown_path} , {json_path}")
    if not production_unchanged:
        return 3
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except IsolationError as error:
        print(f"拒绝运行：{error}", file=sys.stderr)
        raise SystemExit(2)
