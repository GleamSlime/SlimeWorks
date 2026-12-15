#!/usr/bin/env python3
"""自适应压缩测试基础设施的共享工具。

只服务于 tests/compression 下的测试、校准与验收脚本，不参与业务代码。
所有会写入的路径都必须落在隔离测试目录或临时目录；来源样本目录只读。
"""

from __future__ import annotations

import hashlib
import json
import os
import shutil
import subprocess
import sys
import time
from pathlib import Path
from typing import Any, Iterable, NoReturn, Sequence

# tests/compression/lib/common.py -> 仓库根目录
ROOT = Path(__file__).resolve().parents[3]

TEXT_SAMPLE_LIMIT = 4096


class ToolError(RuntimeError):
    """外部命令失败或环境不满足要求。"""


def now_stamp() -> str:
    return time.strftime("%Y%m%d-%H%M%S")


def now_iso() -> str:
    return time.strftime("%Y-%m-%dT%H:%M:%S%z")


def expand_path(value: str | os.PathLike[str]) -> Path:
    """展开 ~ 与环境变量，但保留为绝对路径；不要求路径已存在。"""
    text = os.path.expandvars(os.path.expanduser(str(value)))
    return Path(os.path.abspath(text))


def ensure_dir(path: Path) -> Path:
    path.mkdir(parents=True, exist_ok=True)
    return path


def die(message: str, code: int = 2) -> NoReturn:
    print(f"错误：{message}", file=sys.stderr)
    raise SystemExit(code)


def require_tool(name: str) -> str:
    found = shutil.which(name)
    if not found:
        die(f"未找到 {name}，请先安装并确保在 PATH 中")
    return found


def tool_version(name: str) -> str:
    try:
        result = subprocess.run(
            [name, "-version"],
            capture_output=True,
            text=True,
            timeout=20,
            check=False,
        )
    except (OSError, subprocess.TimeoutExpired):
        return "unavailable"
    first = (result.stdout or result.stderr).splitlines()
    return first[0].strip() if first else "unknown"


def ffmpeg_filters() -> set[str]:
    """返回当前 ffmpeg 可用的滤镜名称集合，用于探测 libvmaf/ssim。"""
    try:
        result = subprocess.run(
            ["ffmpeg", "-hide_banner", "-filters"],
            capture_output=True,
            text=True,
            timeout=30,
            check=False,
        )
    except (OSError, subprocess.TimeoutExpired):
        return set()
    names: set[str] = set()
    for line in result.stdout.splitlines():
        parts = line.split()
        # 形如 " TS. ssim VV->V ..."，第二列是滤镜名；表头行只有一列。
        if len(parts) >= 2 and len(parts[0]) == 3:
            names.add(parts[1])
    return names


def ffmpeg_encoders() -> set[str]:
    try:
        result = subprocess.run(
            ["ffmpeg", "-hide_banner", "-encoders"],
            capture_output=True,
            text=True,
            timeout=30,
            check=False,
        )
    except (OSError, subprocess.TimeoutExpired):
        return set()
    names: set[str] = set()
    for line in result.stdout.splitlines():
        parts = line.split()
        if len(parts) >= 2 and parts[0].startswith(("V", "A", "S")):
            names.add(parts[1])
    return names


def run_cmd(
    argv: Sequence[str],
    *,
    cwd: Path | None = None,
    timeout: float | None = 120,
    check: bool = True,
    env: dict[str, str] | None = None,
) -> subprocess.CompletedProcess[str]:
    """运行命令并返回输出；不经过 shell，避免拼接注入。"""
    try:
        result = subprocess.run(
            list(argv),
            cwd=str(cwd) if cwd else None,
            capture_output=True,
            text=True,
            timeout=timeout,
            check=False,
            env=env,
        )
    except FileNotFoundError as error:
        raise ToolError(f"命令不存在：{argv[0]}") from error
    except subprocess.TimeoutExpired as error:
        raise ToolError(f"命令超时：{argv[0]}（{timeout}s）") from error
    if check and result.returncode != 0:
        detail = (result.stderr or result.stdout or "").strip().splitlines()
        tail = " | ".join(detail[-4:]) if detail else "无输出"
        raise ToolError(f"命令失败（退出码 {result.returncode}）：{argv[0]}；{tail}")
    return result


def sha256_file(path: Path, chunk_size: int = 1024 * 1024) -> str:
    """计算文件哈希；拒绝符号链接，避免把链接目标当成测试样本。"""
    if path.is_symlink():
        raise ToolError(f"拒绝计算符号链接哈希：{path}")
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        while True:
            chunk = handle.read(chunk_size)
            if not chunk:
                break
            digest.update(chunk)
    return digest.hexdigest()


def looks_like_text(path: Path, limit: int = TEXT_SAMPLE_LIMIT) -> bool:
    """粗判文本文件，用于区分扩展名相同但其实是源码的 `.ts` 与损坏视频。"""
    try:
        data = path.read_bytes()[:limit]
    except OSError:
        return False
    if not data:
        return False
    if b"\x00" in data:
        return False
    try:
        text = data.decode("utf-8")
    except UnicodeDecodeError:
        return False
    printable = sum(1 for char in text if char.isprintable() or char in "\r\n\t")
    return printable / max(len(text), 1) >= 0.9


def human_size(num_bytes: float | int) -> str:
    value = float(num_bytes)
    for unit in ("B", "KiB", "MiB", "GiB", "TiB"):
        if abs(value) < 1024 or unit == "TiB":
            return f"{value:.1f} {unit}" if unit != "B" else f"{int(value)} B"
        value /= 1024
    return f"{value:.1f} TiB"


def is_within(child: Path, parent: Path) -> bool:
    """判断 child 是否位于 parent 内（含相等），使用绝对路径比较。"""
    try:
        child.resolve(strict=False).relative_to(parent.resolve(strict=False))
        return True
    except ValueError:
        return False


def dangerous_root(path: Path) -> str | None:
    """返回拒绝原因；文件系统根、用户主目录和仓库根不能作为扫描/写入根。"""
    resolved = path.resolve(strict=False)
    if resolved == Path(resolved.anchor):
        return "文件系统根目录"
    try:
        if resolved == Path.home().resolve(strict=False):
            return "用户主目录"
    except RuntimeError:
        pass
    if resolved == ROOT.resolve(strict=False):
        return "仓库根目录"
    return None


def assert_isolated_roots(source: Path, dest: Path) -> None:
    """校验来源只读、测试目录独立，避免把测试写入样本来源目录。

    规则：
    - 两者都必须是非空绝对目录（dest 可以尚不存在）；
    - source 必须存在；
    - 不能是文件系统根、用户主目录或仓库根；
    - source 与 dest 不能相同或互相包含。
    """
    reason = dangerous_root(source)
    if reason:
        die(f"样本来源目录不能是{reason}：{source}")
    reason = dangerous_root(dest)
    if reason:
        die(f"测试目录不能是{reason}：{dest}")
    if not source.exists() or not source.is_dir():
        die(f"样本来源目录不存在或不是目录：{source}")
    if source.resolve(strict=False) == dest.resolve(strict=False):
        die("样本来源目录与测试目录不能相同；测试必须使用独立副本")
    if is_within(dest, source):
        die("测试目录不能位于样本来源目录内部（来源必须只读）")
    if is_within(source, dest):
        die("样本来源目录不能位于测试目录内部（避免清理测试目录时误删来源）")


def assert_output_root(path: Path, source: Path | None = None) -> None:
    """校验校准/验收输出目录不落在样本来源目录内。"""
    reason = dangerous_root(path)
    if reason:
        die(f"输出目录不能是{reason}：{path}")
    if source is not None and is_within(path, source):
        die(f"输出目录不能位于样本来源目录内：{path}")


def copy_file_verified(src: Path, dst: Path) -> str:
    """复制单个文件并校验哈希；调用方保证 dst 已通过隔离校验。"""
    if src.is_symlink():
        raise ToolError(f"拒绝复制符号链接：{src}")
    if not src.is_file():
        raise ToolError(f"源文件不存在或不是普通文件：{src}")
    ensure_dir(dst.parent)
    if dst.exists():
        dst.unlink()
    shutil.copyfile(src, dst)
    shutil.copystat(src, dst, follow_symlinks=False)
    source_hash = sha256_file(src)
    dest_hash = sha256_file(dst)
    if source_hash != dest_hash:
        raise ToolError(f"复制后哈希不一致：{src} -> {dst}")
    return source_hash


def load_json(path: Path) -> Any:
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except FileNotFoundError:
        die(f"配置文件不存在：{path}")
    except json.JSONDecodeError as error:
        die(f"JSON 解析失败 {path}: {error}")


def write_json(path: Path, payload: Any) -> None:
    ensure_dir(path.parent)
    text = json.dumps(payload, ensure_ascii=False, indent=2, sort_keys=False)
    path.write_text(text + "\n", encoding="utf-8")


def write_text(path: Path, text: str) -> None:
    ensure_dir(path.parent)
    path.write_text(text, encoding="utf-8")


def git_state() -> dict[str, Any]:
    commit = "unknown"
    dirty = True
    try:
        commit_result = subprocess.run(
            ["git", "-C", str(ROOT), "rev-parse", "HEAD"],
            capture_output=True,
            text=True,
            timeout=15,
            check=False,
        )
        if commit_result.returncode == 0:
            commit = commit_result.stdout.strip()
        status_result = subprocess.run(
            ["git", "-C", str(ROOT), "status", "--porcelain", "-uno"],
            capture_output=True,
            text=True,
            timeout=20,
            check=False,
        )
        dirty = bool(status_result.stdout.strip())
    except (OSError, subprocess.TimeoutExpired):
        pass
    return {"commit": commit, "dirty": dirty, "root": str(ROOT)}


def render_template(template: str, values: dict[str, str]) -> tuple[str, list[str]]:
    """替换 {{KEY}} 占位符，返回渲染结果与未替换键，避免静默漏填。"""
    rendered = template
    for key, value in values.items():
        rendered = rendered.replace("{{" + key + "}}", value)
    unresolved = []
    start = 0
    while True:
        left = rendered.find("{{", start)
        if left < 0:
            break
        right = rendered.find("}}", left + 2)
        if right < 0:
            break
        unresolved.append(rendered[left + 2 : right])
        start = right + 2
    return rendered, sorted(set(unresolved))


def default_tmp_root() -> Path:
    return Path(os.environ.get("TMPDIR", "/tmp")).resolve() / "slime_compression"


def print_table(rows: Iterable[Sequence[str]], headers: Sequence[str]) -> None:
    """简单对齐表格，仅在终端展示摘要，不写入报告。"""
    data = [list(headers)] + [list(row) for row in rows]
    widths = [max(len(str(row[i])) for row in data) for i in range(len(headers))]
    for index, row in enumerate(data):
        line = "  ".join(str(cell).ljust(widths[i]) for i, cell in enumerate(row))
        print(line.rstrip())
        if index == 0:
            print("  ".join("-" * width for width in widths))
