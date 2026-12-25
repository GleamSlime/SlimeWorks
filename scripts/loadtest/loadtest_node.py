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
    if kind == "raw_json":
        # 压测阶段可能只保留响应前缀，这里只判断 200 + JSON 起始字符；
        # 完整 JSON 与错误字段在 warmup 阶段用完整响应体校验。
        stripped = body.lstrip()
        return bool(stripped) and stripped[:1] in (b"{", b"[")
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
    if endpoint.name == "novel_search_page":
        payload = json.loads(body)
        data = payload.get("data") or {}
        if data.get("mode") not in ("index", "scan"):
            raise RuntimeError(f"novel_search_page warmup mode 异常: {data}")
        if not isinstance(data.get("items"), list) or not isinstance(data.get("index"), dict):
            raise RuntimeError(f"novel_search_page warmup 缺少 items/index: {data}")
    if endpoint.name == "novel_search_index_status":
        payload = json.loads(body)
        data = payload.get("data") or {}
        if not isinstance(data.get("state"), str):
            raise RuntimeError(f"novel_search_index_status warmup 状态异常: {data}")
    if endpoint.expected_kind == "raw_json":
        payload = json.loads(body)
        if isinstance(payload, dict) and payload.get("error"):
            raise RuntimeError(f"{endpoint.name} warmup 返回错误: {payload['error']}")
        if endpoint.name in ("sentry_projects", "sentry_logs") and not payload:
            raise RuntimeError(f"{endpoint.name} warmup 数据为空，请检查 Sentry seed")
        return
    require_data = {
        "media_collections",
        "media_items",
        "media_folders",
        "novel_folders",
        "novel_annotations",
        "novel_ai_tasks",
        "novel_ai_task",
        "novel_details",
        "novel_reading_stats",
        "novel_recommend",
        "smart_folders",
        "markdown_tree",
        "markdown_document",
        "compression_jobs",
        "compression_candidates",
        "music_playlists",
        "music_items",
        "music_favorites",
        "music_recent",
        "music_eq",
        "ledger_accounts",
        "ledger_categories",
        "ledger_transactions",
        "ledger_rules",
        "ledger_templates",
        "ledger_received_emails",
        "ledger_logs",
        "debug_log_devices",
        "debug_log_events",
        "debug_log_export",
        "power_summary",
        "mijia_overviews",
        "mijia_trend",
        "mijia_energy",
        "mijia_summary",
    }
    if endpoint.name in require_data:
        payload = json.loads(body)
        data = payload.get("data")
        if data in (None, [], {}, ""):
            raise RuntimeError(f"{endpoint.name} warmup 数据为空，请检查 seed: {payload}")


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

    json_get_headers = {
        "X-SW-Auth": auth_digest,
        "Accept-Encoding": "identity",
        "Connection": "close",
    }

    # 构造返回原生 JSON（非 NodeResponse 包装）的 GET 接口配置，如 Sentry HTTP 路由。
    def get_json(name: str, describe: str, path: str, **kwargs) -> Endpoint:
        kwargs.setdefault("timeout", 10.0)
        kwargs.setdefault("duration", 2.0)
        kwargs.setdefault("max_requests", 2000)
        kwargs.setdefault("warmup", 2)
        return Endpoint(
            name=name,
            describe=describe,
            spec=RequestSpec("GET", path, json_get_headers, None),
            expected_kind="raw_json",
            **kwargs,
        )

    first_book = state["first_book"]
    media = state["media"]
    keyword = state.get("search_keyword", "压测关键词")
    folder_id = first_book["folder_id"]
    auth_query = urllib.parse.quote(auth_digest)
    markdown = state.get("markdown", {})
    compression = state.get("compression", {})
    music = state.get("music", {})
    ledger = state.get("ledger", {})
    sentry = state.get("sentry", {})
    automation = state.get("automation", {})
    debug_logs = state.get("debug_logs", {})
    novel_extras = state.get("novel_extras", {})
    media_dir = str(Path(media["item_path"]).parent)
    photo_webp = media.get("waveform_file", "")
    debug_query_params = {
        "device_id": debug_logs.get("device_id", ""),
        "date": debug_logs.get("date", ""),
        "limit": 50,
    }

    # 二级接口默认时长缩短到 2 秒，控制全功能压测总耗时，同时保留全部并发级别。
    def fast_call(name: str, describe: str, action: str, params: dict, **kwargs) -> Endpoint:
        kwargs.setdefault("duration", 2.0)
        kwargs.setdefault("max_requests", 1500)
        kwargs.setdefault("warmup", 2)
        return call(name, describe, action, params, **kwargs)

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
            "novel_search_page",
            f"search_all_novels_page（关键词 {keyword}，索引就绪时走 FTS5，否则有界扫描）",
            "search_all_novels_page",
            {"keyword": keyword, "with_cover": False, "limit": 50},
            timeout=20.0,
            duration=3.0,
            max_requests=400,
            warmup=1,
            isolate_levels=True,
        ),
        call(
            "novel_search_title",
            f"search_novels_by_title（书名关键词 {keyword}）",
            "search_novels_by_title",
            {"keyword": keyword, "with_cover": False},
            timeout=15.0,
            duration=2.0,
            max_requests=600,
            warmup=2,
        ),
        call(
            "novel_search_index_status",
            "get_novel_search_index_status 侧车索引状态",
            "get_novel_search_index_status",
            {},
            timeout=10.0,
            duration=2.0,
            max_requests=1200,
            warmup=1,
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
        # ── 基础状态/设置 ──────────────────────────────────────────────────
        fast_call("ping", "ping 存活探测", "ping", {}, max_requests=3000),
        fast_call("node_status", "get_status 节点状态", "get_status", {}),
        fast_call(
            "system_metrics",
            "get_system_metrics 系统指标",
            "get_system_metrics",
            {},
            timeout=20.0,
            max_requests=600,
        ),
        fast_call("dashboard_layout", "get_dashboard_layout 首页布局", "get_dashboard_layout", {}),
        fast_call(
            "media_library_roots",
            "get_media_library_roots 媒体库根",
            "get_media_library_roots",
            {},
        ),
        fast_call(
            "check_media_paths",
            "check_media_paths_exist 路径存在性检查",
            "check_media_paths_exist",
            {"paths": [media["item_path"], first_book["file_path"]]},
        ),
        fast_call(
            "list_directories",
            "list_directories 目录列举",
            "list_directories",
            {"path": media_dir},
            max_requests=800,
        ),
        call(
            "media_waveform",
            "read_media_waveform 音视频波形读取（已预热缓存）",
            "read_media_waveform",
            {"file_path": photo_webp, "bins": 300},
            timeout=15.0,
            duration=2.0,
            max_requests=800,
            warmup=2,
        ),
        fast_call(
            "media_item_tags",
            "get_media_item_tags 资源标签",
            "get_media_item_tags",
            {},
        ),
        fast_call(
            "resolve_upload_target",
            "resolve_folder_upload_target 文件夹上传目标",
            "resolve_folder_upload_target",
            {"folder_id": media["folder_id"]},
        ),
        fast_call("smart_folders", "list_smart_folders 智能文件夹", "list_smart_folders", {}),
        # ── 小说扩展只读接口 ────────────────────────────────────────────────
        call(
            "novel_details",
            "get_novel_details 书籍详情",
            "get_novel_details",
            {"novel_id": first_book["id"]},
            timeout=15.0,
            duration=3.0,
            max_requests=800,
            warmup=2,
        ),
        call(
            "novel_chapter",
            "get_chapter_content 章节正文",
            "get_chapter_content",
            {
                "file_path": first_book["file_path"],
                "chapter_index": 0,
                "inline_images": False,
            },
            timeout=15.0,
            duration=3.0,
            max_requests=800,
            warmup=2,
        ),
        call(
            "novel_content_search",
            "search_in_novel 单书内容搜索",
            "search_in_novel",
            {"file_path": first_book["file_path"], "keyword": "第1章"},
            timeout=15.0,
            duration=2.0,
            max_requests=600,
            warmup=2,
        ),
        call(
            "novel_sample",
            "sample_novel_for_detection 抽样检测",
            "sample_novel_for_detection",
            {
                "file_path": first_book["file_path"],
                "title": first_book["title"],
                "max_sample_chars": 800,
                "max_samples": 4,
            },
            timeout=15.0,
            duration=2.0,
            max_requests=600,
            warmup=2,
        ),
        fast_call("novel_upload_dir", "novel_upload_dir 上传目录", "novel_upload_dir", {}),
        fast_call(
            "novel_reading_stats",
            "get_novel_reading_stats 阅读时长统计",
            "get_novel_reading_stats",
            {},
            max_requests=800,
        ),
        call(
            "novel_recommend",
            "recommend_novels 推荐分页",
            "recommend_novels",
            {"offset": 0, "limit": 12},
            timeout=20.0,
            duration=3.0,
            max_requests=200,
            warmup=1,
        ),
        fast_call(
            "novel_ai_task",
            "get_novel_ai_task 单个 AI 任务详情",
            "get_novel_ai_task",
            {"task_id": novel_extras.get("ai_task_id", ""), "include_items": True},
            max_requests=800,
        ),
        fast_call(
            "novel_annotations",
            "list_novel_annotations 批注列表",
            "list_novel_annotations",
            {"novel_id": first_book["id"]},
            max_requests=800,
        ),
        # ── 压缩只读接口 ────────────────────────────────────────────────────
        call(
            "compression_capabilities",
            "compression_get_capabilities 能力探测",
            "compression_get_capabilities",
            {},
            timeout=20.0,
            duration=2.0,
            max_requests=400,
            warmup=1,
        ),
        fast_call(
            "compression_candidates",
            "compression_list_delete_candidates 待删除候选",
            "compression_list_delete_candidates",
            {"directoryId": compression.get("directory_id", "")},
            max_requests=800,
        ),
        # ── Markdown 只读接口 ───────────────────────────────────────────────
        fast_call("markdown_tree", "markdown_get_tree 文档树", "markdown_get_tree", {}),
        fast_call(
            "markdown_document",
            "markdown_get_document 文档正文",
            "markdown_get_document",
            {"id": markdown.get("document_id", "")},
            max_requests=800,
        ),
        call(
            "markdown_image",
            "markdown_get_image 文档图片读取",
            "markdown_get_image",
            {
                "document_id": markdown.get("document_id", ""),
                "ref": markdown.get("image_ref", ""),
            },
            timeout=15.0,
            duration=2.0,
            max_requests=600,
            warmup=2,
        ),
        fast_call(
            "markdown_asset_info",
            "markdown_get_asset_info 附件信息",
            "markdown_get_asset_info",
            {
                "document_id": markdown.get("document_id", ""),
                "ref": markdown.get("asset_ref", ""),
            },
        ),
        call(
            "markdown_download_chunk",
            "markdown_download_chunk 附件分块读取",
            "markdown_download_chunk",
            {
                "document_id": markdown.get("document_id", ""),
                "ref": markdown.get("asset_ref", ""),
                "offset": 0,
                "length": 65536,
            },
            timeout=15.0,
            duration=2.0,
            max_requests=800,
            warmup=2,
        ),
        fast_call(
            "markdown_vault_status",
            "markdown_vault_status 加密目录状态",
            "markdown_vault_status",
            {"id": markdown.get("folder_id", "")},
        ),
        fast_call(
            "markdown_backup_config",
            "markdown_backup_get_config 备份配置",
            "markdown_backup_get_config",
            {},
        ),
        fast_call(
            "markdown_backup_status",
            "markdown_backup_status 备份状态",
            "markdown_backup_status",
            {},
        ),
        # ── 阿里云 DDNS 只读接口 ────────────────────────────────────────────
        fast_call("aliyun_status", "aliyun_get_status 状态", "aliyun_get_status", {}),
        fast_call("aliyun_logs", "aliyun_get_logs 日志", "aliyun_get_logs", {}),
        fast_call(
            "aliyun_watch_domains",
            "aliyun_get_watch_domains 监控域名",
            "aliyun_get_watch_domains",
            {},
        ),
        # ── 电力统计只读接口 ────────────────────────────────────────────────
        fast_call("power_config", "power_stats_get_config 配置", "power_stats_get_config", {}),
        fast_call("power_status", "power_stats_get_status 状态", "power_stats_get_status", {}),
        fast_call(
            "power_summary",
            "power_stats_get_summary 汇总",
            "power_stats_get_summary",
            {},
        ),
        fast_call(
            "power_aggregated",
            "power_stats_get_aggregated 聚合曲线",
            "power_stats_get_aggregated",
            {"range": "1day"},
        ),
        fast_call("power_logs", "power_stats_get_logs 日志", "power_stats_get_logs", {}),
        fast_call(
            "widget_power",
            "widget_get_snapshot 电力小组件快照",
            "widget_get_snapshot",
            {"kind": "power"},
        ),
        # ── 米家只读接口 ────────────────────────────────────────────────────
        fast_call("mijia_status", "mijia_get_status 状态", "mijia_get_status", {}),
        fast_call("mijia_config", "mijia_get_config 配置", "mijia_get_config", {}),
        fast_call(
            "mijia_overviews",
            "mijia_get_overviews 设备概览",
            "mijia_get_overviews",
            {},
        ),
        fast_call(
            "mijia_trend",
            "mijia_get_trend 设备趋势",
            "mijia_get_trend",
            {"did": automation.get("mijia_did", ""), "range": "1day"},
        ),
        fast_call(
            "mijia_energy",
            "mijia_get_energy_stats 用电统计",
            "mijia_get_energy_stats",
            {"did": automation.get("mijia_did", ""), "preset": "day", "anchor": ""},
        ),
        fast_call(
            "mijia_summary",
            "mijia_get_summary 设备汇总",
            "mijia_get_summary",
            {"did": automation.get("mijia_did", "")},
        ),
        fast_call("mijia_logs", "mijia_get_logs 抓取日志", "mijia_get_logs", {}),
        fast_call("mijia_qr_status", "mijia_qr_status 扫码状态", "mijia_qr_status", {}),
        fast_call(
            "widget_mijia",
            "widget_get_snapshot 米家小组件快照",
            "widget_get_snapshot",
            {"kind": "mijia", "did": automation.get("mijia_did", "")},
            max_requests=600,
        ),
        # ── 音乐只读接口 ────────────────────────────────────────────────────
        fast_call("music_playlists", "music_list_playlists 歌单列表", "music_list_playlists", {}),
        fast_call(
            "music_items",
            "music_get_playlist_items 歌单曲目",
            "music_get_playlist_items",
            {"playlist_id": music.get("playlist_id", "")},
        ),
        fast_call("music_favorites", "music_get_favorites 收藏曲目", "music_get_favorites", {}),
        fast_call(
            "music_recent",
            "music_get_recent_played 最近播放",
            "music_get_recent_played",
            {"limit": 50},
        ),
        fast_call("music_eq", "music_get_eq_presets 均衡器预设", "music_get_eq_presets", {}),
        call(
            "music_cue",
            "music_parse_cue CUE 解析",
            "music_parse_cue",
            {"cue_path": music.get("cue_path", "")},
            timeout=10.0,
            duration=2.0,
            max_requests=800,
            warmup=2,
        ),
        # ── 账本只读接口 ────────────────────────────────────────────────────
        fast_call("ledger_accounts", "ledger_list_accounts 账户列表", "ledger_list_accounts", {}),
        fast_call(
            "ledger_categories",
            "ledger_list_categories 类别列表",
            "ledger_list_categories",
            {"direction": ""},
        ),
        fast_call(
            "ledger_merchant_memory",
            "ledger_list_merchant_memory 商户记忆",
            "ledger_list_merchant_memory",
            {},
        ),
        fast_call(
            "ledger_transactions",
            "ledger_list_transactions 流水列表",
            "ledger_list_transactions",
            {"filter_json": "{}"},
            max_requests=800,
        ),
        fast_call(
            "ledger_count",
            "ledger_count_transactions 流水计数",
            "ledger_count_transactions",
            {"filter_json": "{}"},
        ),
        fast_call(
            "ledger_duplicate",
            "ledger_check_duplicate 流水查重",
            "ledger_check_duplicate",
            {
                "dup_json": json.dumps(
                    {
                        "bill_date": "2026-09-01",
                        "amount": 12.5,
                        "merchant": "压测咖啡",
                        "account_id": ledger.get("account_id", 0),
                    },
                    ensure_ascii=False,
                )
            },
        ),
        fast_call(
            "ledger_stats_day",
            "ledger_stats_by_day 按天统计",
            "ledger_stats_by_day",
            {"filter_json": "{}"},
        ),
        fast_call(
            "ledger_stats_category",
            "ledger_stats_by_category 按类别统计",
            "ledger_stats_by_category",
            {"filter_json": "{}"},
        ),
        fast_call(
            "ledger_stats_merchant",
            "ledger_stats_by_merchant 按商户统计",
            "ledger_stats_by_merchant",
            {"filter_json": "{}", "top": 10},
        ),
        fast_call(
            "ledger_stats_summary",
            "ledger_stats_summary 区间汇总",
            "ledger_stats_summary",
            {"filter_json": "{}"},
        ),
        fast_call(
            "ledger_stats_month",
            "ledger_stats_by_month 按月统计",
            "ledger_stats_by_month",
            {"months": 12},
        ),
        fast_call("ledger_rules", "ledger_list_rules 邮箱规则", "ledger_list_rules", {}),
        fast_call(
            "ledger_rule_password",
            "ledger_has_rule_password 规则口令状态",
            "ledger_has_rule_password",
            {"rule_id": ledger.get("rule_id", 0)},
        ),
        fast_call("ledger_templates", "ledger_templates 解析模板", "ledger_templates", {}),
        fast_call(
            "ledger_parse_preview",
            "ledger_parse_preview 解析预览",
            "ledger_parse_preview",
            {
                "html": "<p>2026-10-18 金额 88.80 元 商户 压测咖啡</p>",
                "template_id": "generic_keyword",
                "template_config": json.dumps(
                    {
                        "include_keywords": ["金额"],
                        "exclude_keywords": [],
                        "income_keywords": [],
                        "amount_pattern": "",
                        "date_pattern": "",
                        "skip_header_lines": False,
                    },
                    ensure_ascii=False,
                ),
            },
            max_requests=800,
        ),
        fast_call(
            "ledger_pending",
            "ledger_list_pending 待确认账单",
            "ledger_list_pending",
            {"limit": 50},
        ),
        fast_call(
            "ledger_received_emails",
            "ledger_list_received_emails 已收邮件",
            "ledger_list_received_emails",
            {"limit": 50},
        ),
        fast_call(
            "ledger_email_tx",
            "ledger_email_transactions 邮件对应流水",
            "ledger_email_transactions",
            {"email_id": ledger.get("email_id", 0)},
        ),
        fast_call(
            "ledger_pending_count",
            "ledger_pending_count 待确认计数",
            "ledger_pending_count",
            {},
        ),
        fast_call(
            "ledger_scheduler_status",
            "ledger_scheduler_status 调度状态",
            "ledger_scheduler_status",
            {},
        ),
        fast_call(
            "ledger_logs",
            "ledger_get_logs 收信日志",
            "ledger_get_logs",
            {"limit": 50},
        ),
        # ── 设备调试日志只读接口 ────────────────────────────────────────────
        fast_call(
            "debug_settings",
            "get_debug_log_settings 日志设置",
            "get_debug_log_settings",
            {},
        ),
        fast_call(
            "debug_devices",
            "list_debug_log_devices 设备列表",
            "list_debug_log_devices",
            {},
            max_requests=800,
        ),
        fast_call(
            "debug_events",
            "query_debug_log_events 事件查询",
            "query_debug_log_events",
            debug_query_params,
            max_requests=800,
        ),
        fast_call(
            "debug_export",
            "export_debug_log_events 事件导出",
            "export_debug_log_events",
            debug_query_params,
            max_requests=400,
        ),
        # ── Sentry 原生 HTTP 只读路由 ───────────────────────────────────────
        get_json("sentry_stats", "GET /sentry/stats 统计", "/sentry/stats"),
        get_json("sentry_projects", "GET /sentry/projects 项目", "/sentry/projects"),
        get_json(
            "sentry_logs",
            "GET /sentry/logs 日志查询",
            f"/sentry/logs?project_id={urllib.parse.quote(str(sentry.get('project_id', '1')))}&limit=50",
        ),
        get_json(
            "sentry_event",
            "GET /sentry/events/{id} 事件详情",
            f"/sentry/events/{urllib.parse.quote(str(sentry.get('event_id', '')))}",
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


# 预热音视频波形缓存，后续 read_media_waveform 只读命中缓存。
def prepare_waveform(host: str, port: int, config: dict, file_path: str) -> None:
    if not file_path:
        return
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
                "action": "ensure_media_waveform",
                "params": {"file_path": file_path, "bins": 300},
            },
            ensure_ascii=False,
            separators=(",", ":"),
        ).encode("utf-8"),
    )
    status, body, body_len, error = http_request(host, port, spec, 30.0)
    if error is not None or not response_ok(status, body, "json", body_len):
        raise RuntimeError(
            f"预热波形失败: error={error} status={status} body={body[:300]!r}"
        )
    payload = json.loads(body)
    data = (payload.get("data") or {}).get("data")
    if not isinstance(data, list) or not data:
        raise RuntimeError(f"波形预热结果为空: {payload}")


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


# ── 搜索侧车索引基准模式 ──────────────────────────────────────────────


# 1~3 字基准查询词，与 seed_100k.py 的确定性注入词频一一对应。
SEARCH_INDEX_BENCHMARK_QUERIES: list[tuple[str, int]] = [
    ("剑", 1),
    ("星", 1),
    ("星辰", 2),
    ("星辰大", 3),
]


# 调用节点 action 并返回 (data, 客户端耗时ms, 服务端 took_ms)。
def benchmark_node_call(
    host: str,
    port: int,
    auth_digest: str,
    action: str,
    params: dict,
    timeout: float = 180.0,
) -> tuple[dict, float, float | None]:
    headers = {
        "Content-Type": "application/json",
        "X-SW-Auth": auth_digest,
        "Accept-Encoding": "identity",
        "Connection": "close",
    }
    body = json.dumps(
        {"action": action, "params": params},
        ensure_ascii=False,
        separators=(",", ":"),
    ).encode("utf-8")
    spec = RequestSpec("POST", "/node/call", headers, body)
    started = time.perf_counter()
    status, response_body, body_len, error = http_request(host, port, spec, timeout)
    elapsed_ms = (time.perf_counter() - started) * 1000.0
    if error is not None:
        raise RuntimeError(f"搜索索引基准调用失败 {action}: error={error}")
    if not response_ok(status, response_body, "json", body_len):
        raise RuntimeError(
            f"搜索索引基准调用失败 {action}: status={status} body={response_body[:300]!r}"
        )
    payload = json.loads(response_body)
    if payload.get("success") is not True:
        raise RuntimeError(f"搜索索引基准 action 返回失败 {action}: {payload}")
    data = payload.get("data")
    if not isinstance(data, dict):
        raise RuntimeError(f"搜索索引基准 action 返回非对象 {action}: {data!r}")
    server_took = data.get("took_ms")
    return data, elapsed_ms, float(server_took) if isinstance(server_took, (int, float)) else None


# 轮询等待索引进入 ready；返回最终状态与构建期采集的进度快照数。
def wait_search_index_ready(
    host: str,
    port: int,
    auth_digest: str,
    timeout: float = 600.0,
) -> tuple[dict, int]:
    deadline = time.monotonic() + timeout
    progress_seen = 0
    last_done = -1
    while True:
        data, _, _ = benchmark_node_call(
            host, port, auth_digest, "get_novel_search_index_status", {}, timeout=30.0
        )
        state = data.get("state")
        if state == "ready":
            return data, progress_seen
        if state in ("failed", "disabled"):
            raise RuntimeError(f"索引构建进入异常状态: {data}")
        progress = data.get("progress") or {}
        done = progress.get("done")
        if isinstance(done, int) and done != last_done:
            last_done = done
            progress_seen += 1
        if time.monotonic() >= deadline:
            raise RuntimeError(f"等待索引构建超时：{data}")
        time.sleep(0.1)


# 定位当前 generation 的索引文件与体积信息（严格限制在隔离 data-dir 内）。
def locate_index_files(data_dir: Path, generation: int) -> dict:
    data_dir_resolved = data_dir.resolve()
    root_matches = sorted(
        data_dir_resolved.glob("**/.SlimeWorks/novel_search"), key=lambda p: len(str(p))
    )
    root = root_matches[0] if root_matches else None
    result = {
        "index_root": str(root) if root else None,
        "generation": generation,
        "index_file": None,
        "index_file_bytes": 0,
        "gen_dir_bytes": 0,
        "manifest_bytes": 0,
    }
    if root is None:
        return result
    gen_dir = root / f"gen-{generation:08d}"
    index_file = gen_dir / "index.sqlite"
    if not index_file.is_file():
        candidates = sorted(root.glob("gen-*/index.sqlite"))
        if candidates:
            index_file = candidates[-1]
            gen_dir = index_file.parent
    if gen_dir.is_dir():
        result["gen_dir_bytes"] = sum(
            p.stat().st_size for p in gen_dir.rglob("*") if p.is_file()
        )
    if index_file.is_file():
        result["index_file"] = str(index_file)
        result["index_file_bytes"] = index_file.stat().st_size
    manifest = root / "manifest.json"
    if manifest.is_file():
        result["manifest_bytes"] = manifest.stat().st_size
    return result


# 校验一页返回的书确实在正文中命中关键词（读原始 TXT，防假命中）。
def verify_page_items(data: dict, keyword: str, limit: int = 30) -> dict:
    items = data.get("items") or []
    checked = 0
    matched = 0
    missing_files = 0
    false_positives: list[str] = []
    for item in items[:limit]:
        if not isinstance(item, dict):
            continue
        file_path = item.get("file_path")
        if not isinstance(file_path, str) or not file_path:
            continue
        checked += 1
        try:
            text = Path(file_path).read_text(encoding="utf-8", errors="ignore")
        except OSError:
            missing_files += 1
            continue
        if keyword in text:
            matched += 1
        else:
            false_positives.append(file_path)
    return {
        "checked_items": checked,
        "verified_hits": matched,
        "missing_files": missing_files,
        "false_positive_paths": false_positives[:5],
        "false_positive_count": len(false_positives),
    }


# 对单个关键词执行冷/热查询采样，全部请求都校验 mode/total/降级。
def benchmark_query(
    host: str,
    port: int,
    auth_digest: str,
    node: NodeProcess,
    keyword: str,
    length: int,
    expected_hits: int,
    cold_samples: int,
    hot_samples: int,
) -> dict:
    cold_latencies: list[float] = []
    hot_latencies: list[float] = []
    cold_server: list[float] = []
    hot_server: list[float] = []
    mode_counts = {"index": 0, "scan": 0}
    degraded_count = 0
    degraded_reasons: dict[str, int] = {}
    mismatched_totals: list[int] = []
    verification: dict | None = None
    failures: list[str] = []

    def record(data: dict, elapsed_ms: float, server_ms: float | None) -> None:
        nonlocal degraded_count, verification
        mode = str(data.get("mode"))
        mode_counts[mode] = mode_counts.get(mode, 0) + 1
        if data.get("degraded") is True:
            degraded_count += 1
            reason = str(data.get("degraded_reason"))
            degraded_reasons[reason] = degraded_reasons.get(reason, 0) + 1
            failures.append(f"就绪后请求发生降级: {keyword} reason={reason}")
        if mode != "index":
            failures.append(f"就绪后请求未走索引: {keyword} mode={mode}")
        total = data.get("total")
        if total != expected_hits:
            mismatched_totals.append(total if isinstance(total, int) else -1)
            failures.append(f"命中总数不一致: {keyword} got={total} expected={expected_hits}")
        if verification is None:
            verification = verify_page_items(data, keyword)

    # 冷查询：每个样本重启节点进程后发首个请求，计入进程冷启动与索引打开开销
    for sample in range(cold_samples):
        node.restart()
        data, elapsed_ms, server_ms = benchmark_node_call(
            host,
            port,
            auth_digest,
            "search_all_novels_page",
            {"keyword": keyword, "with_cover": False, "limit": 200},
        )
        record(data, elapsed_ms, server_ms)
        cold_latencies.append(elapsed_ms)
        if server_ms is not None:
            cold_server.append(server_ms)

    # 热查询：同一进程内预热 2 次后连续采样
    for _ in range(2):
        benchmark_node_call(
            host,
            port,
            auth_digest,
            "search_all_novels_page",
            {"keyword": keyword, "with_cover": False, "limit": 200},
        )
    for _ in range(hot_samples):
        data, elapsed_ms, server_ms = benchmark_node_call(
            host,
            port,
            auth_digest,
            "search_all_novels_page",
            {"keyword": keyword, "with_cover": False, "limit": 200},
        )
        record(data, elapsed_ms, server_ms)
        hot_latencies.append(elapsed_ms)
        if server_ms is not None:
            hot_server.append(server_ms)

    def summarize(values: list[float]) -> dict:
        if not values:
            return {"samples": 0}
        ordered = sorted(values)
        return {
            "samples": len(values),
            "p50_ms": round(percentile(ordered, 50), 3),
            "p95_ms": round(percentile(ordered, 95), 3),
            "min_ms": round(ordered[0], 3),
            "max_ms": round(ordered[-1], 3),
            "avg_ms": round(sum(ordered) / len(ordered), 3),
        }

    verified_ratio = None
    if verification and verification["checked_items"] > 0:
        verified_ratio = round(
            verification["verified_hits"] / verification["checked_items"], 4
        )
    return {
        "keyword": keyword,
        "length": length,
        "expected_hits": expected_hits,
        "returned_total_matches_expected": not mismatched_totals,
        "mismatched_totals": mismatched_totals[:10],
        "mode_counts": mode_counts,
        "degraded_count": degraded_count,
        "degraded_reasons": degraded_reasons,
        "verification": verification,
        "verified_hit_ratio": verified_ratio,
        "cold": summarize(cold_latencies),
        "cold_server_took_ms": summarize(cold_server),
        "hot": summarize(hot_latencies),
        "hot_server_took_ms": summarize(hot_server),
        "failures": failures[:20],
    }


# 执行搜索索引基准：缺失/构建中降级采样 → 强制构建 → 体积/构建耗时 → 冷/热查询。
def run_search_index_benchmark(
    args,
    state: dict,
    node: NodeProcess,
    host: str,
    port: int,
    auth_digest: str,
    data_dir: Path,
) -> tuple[dict, bool]:
    expectations = state.get("search_expectations")
    if not isinstance(expectations, dict):
        raise RuntimeError(
            "seed-state.json 缺少 search_expectations，请用更新后的 seed_100k.py 重新生成数据"
        )
    counts = state.get("counts") or {}
    dataset_books = int(counts.get("novels", counts.get("books", state.get("book_count", 0))))
    failures: list[str] = []

    # 1) 构建前：索引缺失时应自动降级有界扫描
    pre_data, pre_ms, _ = benchmark_node_call(
        host,
        port,
        auth_digest,
        "search_all_novels_page",
        {"keyword": "剑", "with_cover": False, "limit": 50},
    )
    pre_build = {
        "mode": pre_data.get("mode"),
        "degraded": pre_data.get("degraded"),
        "reason": pre_data.get("degraded_reason"),
        "took_ms": round(pre_ms, 3),
    }
    if pre_build["mode"] != "scan" or pre_build["degraded"] is not True:
        failures.append(f"构建前未按预期降级扫描: {pre_build}")

    # 2) 强制构建并测量耗时、进度
    build_started = time.monotonic()
    ensure_data, ensure_ms, _ = benchmark_node_call(
        host,
        port,
        auth_digest,
        "ensure_novel_search_index",
        {"force": True},
        timeout=60.0,
    )
    # 构建中立刻发一页请求，验证不阻塞且返回 building 降级
    during_data, during_ms, _ = benchmark_node_call(
        host,
        port,
        auth_digest,
        "search_all_novels_page",
        {"keyword": "剑", "with_cover": False, "limit": 50},
    )
    during_build = {
        "ensure_state": ensure_data.get("state"),
        "mode": during_data.get("mode"),
        "degraded": during_data.get("degraded"),
        "reason": during_data.get("degraded_reason"),
        "index_state": (during_data.get("index") or {}).get("state"),
        "took_ms": round(during_ms, 3),
    }
    build_status, progress_seen = wait_search_index_ready(host, port, auth_digest)
    build_ms = (time.monotonic() - build_started) * 1000.0
    generation = build_status.get("generation")
    index_files = (
        locate_index_files(data_dir, int(generation))
        if isinstance(generation, int)
        else locate_index_files(data_dir, 0)
    )
    indexed_books = build_status.get("indexed_books")
    if build_status.get("state") != "ready":
        failures.append(f"索引构建未就绪: {build_status}")
    if dataset_books and indexed_books != dataset_books:
        failures.append(f"索引书籍数不一致: indexed={indexed_books} dataset={dataset_books}")
    if index_files["index_file_bytes"] <= 0:
        failures.append(f"未找到非空索引文件: {index_files}")

    # 3) 就绪后验证不可索引关键词（标点）仍走字面扫描
    punct_data, punct_ms, _ = benchmark_node_call(
        host,
        port,
        auth_digest,
        "search_all_novels_page",
        {"keyword": "剑，", "with_cover": False, "limit": 50},
    )
    post_ready_unindexable = {
        "mode": punct_data.get("mode"),
        "degraded": punct_data.get("degraded"),
        "reason": punct_data.get("degraded_reason"),
        "total": punct_data.get("total"),
        "took_ms": round(punct_ms, 3),
    }
    if punct_data.get("mode") != "scan" or punct_data.get("degraded") is not True:
        failures.append(f"不可索引关键词未按预期降级扫描: {post_ready_unindexable}")

    # 4) 冷却/热基准查询（1~3 字）
    per_query: list[dict] = []
    ready_requests = 0
    ready_fallbacks = 0
    for keyword, length in SEARCH_INDEX_BENCHMARK_QUERIES:
        expected = expectations.get(keyword)
        if not isinstance(expected, int):
            failures.append(f"缺少关键词期望命中数: {keyword}")
            expected = 0
        row = benchmark_query(
            host,
            port,
            auth_digest,
            node,
            keyword,
            length,
            expected,
            args.cold_samples,
            args.hot_samples,
        )
        per_query.append(row)
        ready_requests += row["cold"]["samples"] + row["hot"]["samples"]
        ready_fallbacks += row["degraded_count"]
        if row["verification"] is None or row["verification"]["checked_items"] <= 0:
            failures.append(f"关键词验证页为空: {keyword}")
        elif row["verification"]["false_positive_count"] > 0:
            failures.append(f"关键词存在假命中: {keyword} {row['verification']}")
        elif row["verification"]["verified_hits"] != row["verification"]["checked_items"]:
            failures.append(f"关键词验证命中不完整: {keyword} {row['verification']}")
        failures.extend(row["failures"])

    index_requests = sum(row["mode_counts"].get("index", 0) for row in per_query)
    total_mode_counts = {"index": 0, "scan": 0}
    for row in per_query:
        for key, value in row["mode_counts"].items():
            total_mode_counts[key] = total_mode_counts.get(key, 0) + value
    total_degraded = (
        (1 if pre_build["degraded"] is True else 0)
        + (1 if during_build["degraded"] is True else 0)
        + (1 if post_ready_unindexable["degraded"] is True else 0)
        + ready_fallbacks
    )
    if ready_requests > 0 and ready_fallbacks > 0:
        failures.append(f"就绪后出现 {ready_fallbacks} 次回退扫描")

    report = {
        "mode": "search-index-benchmark",
        "generated_at": datetime.now(timezone.utc).isoformat(),
        "label": args.label,
        "dataset": {
            "books": dataset_books,
            "expectations": expectations,
        },
        "build": {
            "build_ms": round(build_ms, 1),
            "ensure_call_ms": round(ensure_ms, 3),
            "progress_updates_observed": progress_seen,
            "status": build_status,
            "indexed_books": indexed_books,
            "index_files": index_files,
            "index_size_kb": round(index_files["index_file_bytes"] / 1024.0, 1),
        },
        "degradation": {
            "pre_build": pre_build,
            "during_build": during_build,
            "post_ready_unindexable_keyword": post_ready_unindexable,
            "ready_unexpected_fallbacks": ready_fallbacks,
            "total_observed_fallback_requests": total_degraded,
        },
        "queries": per_query,
        "summary": {
            "ready_measured_requests": ready_requests,
            "index_served_requests": index_requests,
            "index_hit_rate": round(index_requests / ready_requests, 4)
            if ready_requests
            else 0.0,
            "mode_counts": total_mode_counts,
            "ready_unexpected_fallbacks": ready_fallbacks,
            "total_observed_fallback_requests": total_degraded,
            "cold_samples_per_query": args.cold_samples,
            "hot_samples_per_query": args.hot_samples,
            "cold_definition": "重启 slime_node 进程后的首个 HTTP 查询（含进程启动后首次打开索引/书库）",
            "hot_definition": "同一节点进程预热 2 次后连续顺序查询的客户端耗时",
        },
        "failures": failures,
        "passed": len(failures) == 0,
    }
    return report, len(failures) == 0


# 生成搜索索引基准 Markdown 摘要。
def format_search_benchmark_markdown(report: dict) -> str:
    lines = [
        f"# 搜索侧车索引基准（{report['label']}）",
        "",
        f"- 生成时间: {report['generated_at']}",
        f"- 数据集书籍数: {report['dataset']['books']}",
        f"- 构建耗时: {report['build']['build_ms']} ms，索引入库 {report['build']['indexed_books']} 本",
        f"- 索引体积: {report['build']['index_size_kb']} KB（{report['build']['index_file_bytes'] if 'index_file_bytes' in report['build'] else report['build']['index_files']['index_file_bytes']} bytes），generation={report['build']['status'].get('generation')}",
        f"- 就绪后实测请求: {report['summary']['ready_measured_requests']}，走索引 {report['summary']['index_served_requests']}（命中率 {report['summary']['index_hit_rate']:.2%}）",
        f"- 就绪后意外降级: {report['summary']['ready_unexpected_fallbacks']}；总观测降级请求: {report['summary']['total_observed_fallback_requests']}",
        f"- 结论: {'PASS' if report['passed'] else 'FAIL'}",
        "",
    ]
    for name in ("pre_build", "during_build", "post_ready_unindexable_keyword"):
        item = report["degradation"][name]
        lines.append(
            f"- 降级采样 {name}: mode={item.get('mode')} degraded={item.get('degraded')} "
            f"reason={item.get('reason')} took_ms={item.get('took_ms')}"
        )
    lines += [
        "",
        "| 查询词 | 字数 | 期望命中 | 返回一致 | 冷 p50(ms) | 冷 p95(ms) | 热 p50(ms) | 热 p95(ms) | 索引请求 | 降级 | 校验命中率 |",
        "|---|---|---|---|---|---|---|---|---|---|---|",
    ]
    for row in report["queries"]:
        verify = row.get("verification") or {}
        verified = row.get("verified_hit_ratio")
        lines.append(
            f"| {row['keyword']} | {row['length']} | {row['expected_hits']} | "
            f"{row['returned_total_matches_expected']} | {row['cold'].get('p50_ms')} | "
            f"{row['cold'].get('p95_ms')} | {row['hot'].get('p50_ms')} | {row['hot'].get('p95_ms')} | "
            f"{row['mode_counts'].get('index', 0)} | {row['degraded_count']} | "
            f"{verified if verified is not None else 0} ({verify.get('verified_hits', 0)}/{verify.get('checked_items', 0)}) |"
        )
    if report["failures"]:
        lines += ["", "## 失败项", ""]
        lines.extend(f"- {item}" for item in report["failures"])
    return "\n".join(lines) + "\n"


# 基准模式入口：起停隔离节点并落盘报告。
def run_search_index_benchmark_mode(
    args,
    state: dict,
    binary: Path,
    data_dir: Path,
    config_path: Path,
    isolation_root: Path,
    repo_root: Path,
    env: dict[str, str],
    report_dir: Path,
    before_production: dict,
) -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as sock:
        sock.bind(("127.0.0.1", 0))
        port = int(sock.getsockname()[1])
    host = "127.0.0.1"
    config = json.loads(config_path.read_text(encoding="utf-8"))
    auth_digest = hashlib.sha256(config["auth"].encode("utf-8")).hexdigest()
    node = NodeProcess(binary, data_dir, config_path, isolation_root, port, env)
    report: dict
    passed = False
    try:
        node.start()
        report, passed = run_search_index_benchmark(
            args, state, node, host, port, auth_digest, data_dir
        )
        report["isolation_root"] = str(isolation_root)
        report["data_dir"] = str(data_dir)
        report["binary"] = {"path": str(binary), "size_bytes": binary.stat().st_size, "sha256": sha256_file(binary)}
        report["host"] = collect_host_info()
        report["git_commit"] = git_commit(repo_root)
    finally:
        node.stop()
    after_production = snapshot_production_state(env)
    production_unchanged = before_production == after_production
    report["production_guard"] = {"unchanged": production_unchanged}
    if not production_unchanged:
        print("错误：检测到生产目录状态发生变化！", file=sys.stderr)
        passed = False
    stem = args.label if args.label.startswith("search-index") else f"search-index-{args.label}"
    json_path = report_dir / f"{stem}.json"
    markdown_path = report_dir / f"{stem}.md"
    json_path.write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    markdown_path.write_text(format_search_benchmark_markdown(report), encoding="utf-8")
    print(format_search_benchmark_markdown(report))
    print(f"报告已写入: {markdown_path} , {json_path}")
    if not production_unchanged:
        return 3
    return 0 if passed else 1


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
    parser.add_argument(
        "--search-index-benchmark",
        action="store_true",
        help="运行书库搜索侧车索引基准（构建耗时/体积、缺失与构建中降级、1~3 字冷/热 p50/p95 与命中率）",
    )
    parser.add_argument("--cold-samples", type=int, default=5, help="每个查询冷启动采样次数")
    parser.add_argument("--hot-samples", type=int, default=20, help="每个查询热查询采样次数")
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
    if args.search_index_benchmark:
        if args.cold_samples < 1 or args.hot_samples < 1:
            parser.error("--cold-samples/--hot-samples 必须大于 0")
        return run_search_index_benchmark_mode(
            args,
            state,
            binary,
            data_dir,
            config_path,
            isolation_root,
            repo_root,
            env,
            report_dir,
            before_production,
        )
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
        prepare_waveform(host, port, config, state.get("media", {}).get("waveform_file", ""))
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
