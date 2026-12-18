#!/usr/bin/env python3
"""压测隔离目录与生产保护校验（seed / loadtest / cleanup 共用）。

硬约束：
- 压测只能使用带隔离标记的临时目录，绝不读写生产数据目录、生产配置和真实媒体库。
- 所有路径在比对前都先 realpath，防止符号链接把临时目录指回生产目录。
- 缺少显式 `--data-dir` / `--config` 或缺少隔离标记时默认拒绝运行。
"""

from __future__ import annotations

from dataclasses import dataclass
import json
import os
from pathlib import Path
import tempfile
from typing import Any, Mapping


ISOLATION_MARKER = ".slime-loadtest-isolation"
MARKER_VERSION = 1
MARKER_PURPOSE = "slime_node_loadtest"

# 固定在源码里的系统关键目录：既不允许直接作为隔离目录，也不允许包含隔离目录。
SYSTEM_DIRS = (
    "/etc",
    "/usr",
    "/bin",
    "/sbin",
    "/lib",
    "/lib64",
    "/boot",
    "/dev",
    "/proc",
    "/sys",
    "/opt",
    "/root",
    "/home",
    "/Users",
    "/System",
    "/Library",
    "/Applications",
)

# 允许承载隔离目录的临时根。用 realpath 后的形式比较。
ALLOWED_TEMP_ROOTS = tuple(
    dict.fromkeys(
        os.path.realpath(path)
        for path in (tempfile.gettempdir(), "/tmp", "/var/tmp")
        if path
    )
)


class IsolationError(ValueError):
    """隔离路径/配置校验失败。"""


@dataclass(frozen=True)
class ValidatedPath:
    raw: str
    resolved: Path
    marker_root: Path


# 判断路径是否等于父目录或位于其下。
def _within(child: Path, parent: Path) -> bool:
    return child == parent or parent in child.parents


# 解析真实路径（跟随符号链接）。
def _resolve(raw: str | os.PathLike[str]) -> Path:
    return Path(os.path.realpath(os.fspath(raw)))


# 取当前用户主目录并解析真实路径。
def default_home(env: Mapping[str, str] | None = None) -> Path:
    env = env if env is not None else os.environ
    home = env.get("HOME") or os.environ.get("HOME") or str(Path.home())
    return _resolve(home)


def default_production_roots(
    env: Mapping[str, str] | None = None,
    home: Path | None = None,
) -> list[Path]:
    """收集已知的生产数据/配置目录，作为隔离路径的拒绝清单。"""
    env = env if env is not None else os.environ
    home = home if home is not None else default_home(env)
    candidates: list[str] = [
        str(home / ".local/share/slimeworks"),
        str(home / ".config/slimeworks"),
        str(home / ".slimeworks"),
        str(home / "Library/Application Support/slimeworks"),
        str(home / "Library/Application Support/SlimeWorks"),
        str(home / "Library/Application Support/com.slime.works"),
        str(home / "Library/Application Support/com.gleamslime.works"),
        str(home / "Library/Preferences/com.gleamslime.works.plist"),
    ]
    for key in ("APPDATA", "LOCALAPPDATA"):
        if env.get(key):
            candidates.append(str(Path(env[key]) / "slimeworks"))
            candidates.append(str(Path(env[key]) / "SlimeWorks"))
    if env.get("XDG_DATA_HOME"):
        candidates.append(str(Path(env["XDG_DATA_HOME"]) / "slimeworks"))
        candidates.append(str(Path(env["XDG_DATA_HOME"]) / "SlimeWorks"))
    for key in ("SLIME_NODE_DATA_DIR", "SLIME_NODE_CONFIG", "SLIME_NODE_LOG_DIR"):
        value = (env.get(key) or "").strip()
        if value:
            candidates.append(value)
    for value in (env.get("SLIME_NODE_MEDIA_ROOTS") or "").split(os.pathsep):
        value = value.strip()
        if value:
            candidates.append(value)
    for value in (env.get("SLIME_LOADTEST_PRODUCTION_DIRS") or "").split(os.pathsep):
        value = value.strip()
        if value:
            candidates.append(value)
    # 去重并保留顺序；不存在也保留用于祖先/后代比对。
    result: list[Path] = []
    seen: set[str] = set()
    for raw in candidates:
        resolved = _resolve(raw)
        key = str(resolved)
        if key not in seen:
            seen.add(key)
            result.append(resolved)
    return result


# 校验隔离根不在系统目录、主目录或生产目录内。
def _validate_isolation_root(
    root: Path,
    *,
    home: Path,
    production_roots: list[Path],
    require_temp: bool = True,
) -> None:
    if root == Path(root.anchor):
        raise IsolationError("拒绝使用文件系统根目录作为隔离目录")
    if _within(root, home) or _within(home, root):
        raise IsolationError(f"拒绝使用用户主目录或其子/父目录作为隔离目录: {root}")
    for system in SYSTEM_DIRS:
        system_path = _resolve(system)
        if _within(root, system_path):
            raise IsolationError(f"拒绝使用系统目录作为隔离目录: {root}")
    for prod in production_roots:
        if _within(root, prod):
            raise IsolationError(f"隔离目录位于生产目录内: {root} -> {prod}")
        if _within(prod, root):
            raise IsolationError(f"隔离目录包含生产目录: {root} -> {prod}")
    if require_temp:
        allowed = any(_within(root, Path(temp)) for temp in ALLOWED_TEMP_ROOTS)
        if not allowed:
            roots_text = ", ".join(ALLOWED_TEMP_ROOTS)
            raise IsolationError(
                f"隔离目录必须位于系统临时目录（{roots_text}）下: {root}"
            )


# 向上查找包含隔离标记文件的根目录。
def _find_marker_root(path: Path) -> Path | None:
    for candidate in (path, *path.parents):
        marker = candidate / ISOLATION_MARKER
        if marker.is_file():
            return candidate
    return None


# 读取并校验隔离标记内容与版本。
def _read_marker(marker_root: Path) -> dict[str, Any]:
    marker = marker_root / ISOLATION_MARKER
    if not marker.is_file() or marker.is_symlink():
        raise IsolationError(f"隔离标记缺失或不是普通文件: {marker}")
    try:
        payload = json.loads(marker.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise IsolationError(f"隔离标记损坏: {marker}: {error}") from error
    if payload.get("purpose") != MARKER_PURPOSE:
        raise IsolationError(f"隔离标记 purpose 不匹配: {marker}")
    if payload.get("version") != MARKER_VERSION:
        raise IsolationError(f"隔离标记版本不支持: {marker}")
    return payload


def validate_isolated_path(
    raw: str | os.PathLike[str],
    *,
    role: str,
    env: Mapping[str, str] | None = None,
    home: Path | None = None,
    production_roots: list[Path] | None = None,
    expected_root: Path | None = None,
    require_temp: bool = True,
) -> ValidatedPath:
    """校验一个路径位于合法的隔离目录内。

    - 必须是显式绝对路径（不接受 `~` 或相对路径，避免脚本 CWD 漂移）。
    - 必须位于带有效标记的临时隔离根内。
    - 不得位于/包含生产目录、用户主目录或系统目录。
    """
    raw_str = os.fspath(raw)
    if not raw_str or not os.path.isabs(raw_str):
        raise IsolationError(f"{role} 必须是显式绝对路径: {raw_str!r}")
    env = env if env is not None else os.environ
    home = home if home is not None else default_home(env)
    production_roots = (
        production_roots
        if production_roots is not None
        else default_production_roots(env, home)
    )
    resolved = _resolve(raw_str)
    _validate_isolation_root(
        resolved,
        home=home,
        production_roots=production_roots,
        require_temp=require_temp,
    )
    marker_root = _find_marker_root(resolved)
    if marker_root is None:
        raise IsolationError(
            f"{role} 不在压测隔离目录内（缺少 {ISOLATION_MARKER} 标记）: {resolved}"
        )
    _validate_isolation_root(
        marker_root,
        home=home,
        production_roots=production_roots,
        require_temp=require_temp,
    )
    _read_marker(marker_root)
    if expected_root is not None:
        expected = _resolve(expected_root)
        if marker_root != expected:
            raise IsolationError(
                f"{role} 与指定隔离根不一致: {resolved} -> {marker_root} != {expected}"
            )
    return ValidatedPath(raw=raw_str, resolved=resolved, marker_root=marker_root)


def create_isolation_root(
    raw: str | os.PathLike[str] | None = None,
    *,
    prefix: str = "slime-loadtest-",
    env: Mapping[str, str] | None = None,
) -> Path:
    """创建（或校验）一个隔离根目录并写入标记文件。"""
    env = env if env is not None else os.environ
    home = default_home(env)
    production_roots = default_production_roots(env, home)
    if raw is None:
        base = _resolve(tempfile.gettempdir())
        _validate_isolation_root(
            base, home=home, production_roots=production_roots, require_temp=True
        )
        root = _resolve(tempfile.mkdtemp(prefix=prefix, dir=str(base)))
    else:
        raw_str = os.fspath(raw)
        if not raw_str or not os.path.isabs(raw_str):
            raise IsolationError(f"隔离根必须是显式绝对路径: {raw_str!r}")
        root = _resolve(raw_str)
        _validate_isolation_root(
            root, home=home, production_roots=production_roots, require_temp=True
        )
        if root.exists():
            marker = root / ISOLATION_MARKER
            if not marker.is_file():
                if any(root.iterdir()):
                    raise IsolationError(f"隔离根已存在且非空但没有隔离标记: {root}")
            else:
                _read_marker(root)
        else:
            root.mkdir(parents=True, exist_ok=False)
    marker_path = root / ISOLATION_MARKER
    if not marker_path.exists():
        payload = {
            "version": MARKER_VERSION,
            "purpose": MARKER_PURPOSE,
            "note": "仅用于 SlimeWorks 节点压测；可安全删除",
        }
        marker_path.write_text(
            json.dumps(payload, ensure_ascii=False, indent=2) + "\n",
            encoding="utf-8",
        )
        os.chmod(marker_path, 0o644)
    return root


def validate_node_config(
    config_path: str | os.PathLike[str],
    data_dir: str | os.PathLike[str],
    *,
    env: Mapping[str, str] | None = None,
) -> dict[str, Any]:
    """校验节点配置：路径全部位于同一隔离根、仅回环监听、鉴权开启、自更新关闭。"""
    env = env if env is not None else os.environ
    home = default_home(env)
    production_roots = default_production_roots(env, home)
    validated_data = validate_isolated_path(
        data_dir,
        role="--data-dir",
        env=env,
        home=home,
        production_roots=production_roots,
    )
    validated_config = validate_isolated_path(
        config_path,
        role="--config",
        env=env,
        home=home,
        production_roots=production_roots,
        expected_root=validated_data.marker_root,
    )
    config_file = validated_config.resolved
    if not config_file.is_file():
        raise IsolationError(f"配置文件不存在: {config_file}")
    try:
        config = json.loads(config_file.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise IsolationError(f"配置文件解析失败: {config_file}: {error}") from error
    if not isinstance(config, dict):
        raise IsolationError("配置文件顶层必须是 JSON 对象")

    host = str(config.get("host") or "127.0.0.1").strip()
    if host not in {"127.0.0.1", "localhost", "::1"}:
        raise IsolationError(f"压测节点必须只监听回环地址，实际 host={host!r}")
    if not str(config.get("auth") or "").strip():
        raise IsolationError("压测节点配置必须设置非空授权码 auth")
    if config.get("auto_update") not in (None, False):
        raise IsolationError("压测节点配置必须关闭 auto_update")
    if config.get("trusted_tls_termination") not in (None, False):
        raise IsolationError("压测节点配置必须关闭 trusted_tls_termination")

    config_data_dir = config.get("data_dir")
    if config_data_dir is not None:
        if not isinstance(config_data_dir, str) or not config_data_dir:
            raise IsolationError("配置 data_dir 必须是非空字符串")
        validated_config_data = validate_isolated_path(
            config_data_dir,
            role="config.data_dir",
            env=env,
            home=home,
            production_roots=production_roots,
            expected_root=validated_data.marker_root,
        )
        if validated_config_data.resolved != validated_data.resolved:
            raise IsolationError(
                "配置 data_dir 与 --data-dir 不一致，拒绝启动: "
                f"{validated_config_data.resolved} != {validated_data.resolved}"
            )

    for field in ("log_dir",):
        value = config.get(field)
        if value:
            validate_isolated_path(
                value,
                role=f"config.{field}",
                env=env,
                home=home,
                production_roots=production_roots,
                expected_root=validated_data.marker_root,
            )

    media_roots = config.get("media_roots")
    if not isinstance(media_roots, list) or not media_roots:
        raise IsolationError("配置 media_roots 必须是非空数组，避免节点回退到生产媒体库")
    resolved_media_roots: list[Path] = []
    for index, raw_root in enumerate(media_roots):
        if not isinstance(raw_root, str) or not raw_root:
            raise IsolationError(f"config.media_roots[{index}] 必须是非空字符串")
        validated_media = validate_isolated_path(
            raw_root,
            role=f"config.media_roots[{index}]",
            env=env,
            home=home,
            production_roots=production_roots,
            expected_root=validated_data.marker_root,
        )
        resolved_media_roots.append(validated_media.resolved)

    return {
        "config_path": str(validated_config.resolved),
        "config": config,
        "data_dir": str(validated_data.resolved),
        "isolation_root": str(validated_data.marker_root),
        "media_roots": [str(path) for path in resolved_media_roots],
    }


def snapshot_production_state(
    env: Mapping[str, str] | None = None,
) -> dict[str, dict[str, Any]]:
    """记录生产目录/配置文件元数据，用于运行前后比对（只读 stat）。"""
    env = env if env is not None else os.environ
    home = default_home(env)
    snapshot: dict[str, dict[str, Any]] = {}
    for root in default_production_roots(env, home):
        entry: dict[str, Any] = {"exists": root.exists()}
        try:
            stat = root.lstat()
            entry.update(
                {
                    "type": "symlink" if root.is_symlink() else ("dir" if root.is_dir() else "file"),
                    "mtime_ns": stat.st_mtime_ns,
                    "size": stat.st_size,
                }
            )
        except OSError:
            pass
        snapshot[str(root)] = entry
    return snapshot


def sanitized_node_env(
    data_dir: str | os.PathLike[str],
    base_env: Mapping[str, str] | None = None,
) -> dict[str, str]:
    """构造启动节点的环境：清掉 SLIME_NODE_* 覆盖项，HOME/XDG 指向隔离 data-dir。"""
    source = dict(base_env if base_env is not None else os.environ)
    env = {
        key: value
        for key, value in source.items()
        if not key.startswith("SLIME_NODE_")
    }
    resolved_data = str(_resolve(data_dir))
    env["HOME"] = resolved_data
    env["XDG_DATA_HOME"] = resolved_data
    env["XDG_CONFIG_HOME"] = str(Path(resolved_data) / "xdg-config")
    env["XDG_CACHE_HOME"] = str(Path(resolved_data) / "xdg-cache")
    return env
