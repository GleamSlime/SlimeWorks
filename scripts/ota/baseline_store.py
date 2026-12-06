#!/usr/bin/env python3
"""把 flutter_patcher schema 5 baseline 备份到私有 Draft Release。

GitHub Release 不是插件原生 file/S3/HTTP store，因此上传/下载由 gh 完成；
恢复时写入独立 file store，再由插件校验、解压并缓存。所有对象以 SHA-256
防篡改，同名对象只允许相同内容，绝不覆盖不同构建上下文。
"""

from __future__ import annotations

import argparse
import hashlib
import io
import json
import pathlib
import re
import subprocess
import sys
import tarfile
import time

RELEASE_TAG = "ota-baselines-private"
RELEASE_RE = re.compile(
    r"^release-(?P<flavor>[A-Za-z0-9_-]+)-(?P<code>[0-9]+)-ios-arm64\.tar\.gz$"
)
COMPILE_RE = re.compile(r"^compile-(?P<fp>[0-9a-f]{64})\.tar\.gz$")
CONTEXT_RE = re.compile(r"^host-context-(?P<code>[0-9]+)\.json$")
BUILD_INFO_RE = re.compile(r"^host-build-info-(?P<code>[0-9]+)\.dart$")


def sha256(path: pathlib.Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def run_gh(args: list[str], *, check: bool = True) -> subprocess.CompletedProcess:
    result = subprocess.run(
        ["gh", *args], text=True, capture_output=True, check=False
    )
    if check and result.returncode != 0:
        raise RuntimeError(result.stderr.strip() or "gh 命令失败")
    return result


def ensure_draft_release(repo: str) -> None:
    # 必须显式 --json：不带时 gh 输出的是人类可读文本，json.loads 会失败。
    result = run_gh(
        ["release", "view", RELEASE_TAG, "--repo", repo, "--json", "isDraft"],
        check=False,
    )
    if result.returncode == 0:
        payload = json.loads(result.stdout)
        if not payload.get("isDraft"):
            raise RuntimeError(f"{RELEASE_TAG} 必须保持 Draft；公开会泄露构建输入")
        return
    created = run_gh(
        [
            "release",
            "create",
            RELEASE_TAG,
            "--repo",
            repo,
            "--draft",
            "--title",
            "Private iOS OTA baselines",
            "--notes",
            "受控 baseline，仅供维护者与 CI 使用；请勿发布。",
        ],
        check=False,
    )
    if created.returncode != 0:
        raise RuntimeError(f"创建 Draft Release 失败: {created.stderr.strip()}")


def list_assets(repo: str) -> dict[str, dict]:
    last_error = "unknown"
    for attempt in range(3):
        result = run_gh(
            ["release", "view", RELEASE_TAG, "--repo", repo, "--json", "assets"],
            check=False,
        )
        try:
            if result.returncode != 0:
                raise RuntimeError(result.stderr.strip() or "gh release view 失败")
            payload = json.loads(result.stdout)
            assets = payload["assets"]
            return {asset["name"]: asset for asset in assets}
        except (json.JSONDecodeError, KeyError, TypeError, RuntimeError) as exc:
            last_error = str(exc)
            if attempt < 2:
                time.sleep(2**attempt)
    # 绝不能把“无法列出远端资产”当成空集合，否则同名不同哈希的防覆盖
    # 保护会失效。
    raise RuntimeError(f"连续 3 次无法读取 baseline 资产: {last_error}")


def release_name(version_code: str, flavor: str = "default") -> str:
    if not re.fullmatch(r"[0-9]+", version_code):
        raise RuntimeError("version_code 必须是纯数字")
    if not re.fullmatch(r"[A-Za-z0-9_-]{1,64}", flavor):
        raise RuntimeError("flavor 非法")
    return f"release-{flavor}-{version_code}-ios-arm64.tar.gz"


def compile_name_for_release(path: pathlib.Path) -> str:
    """从 release.tar.gz 内的 release.manifest.json 找到 compile 引用。"""
    with tarfile.open(path, "r:gz") as archive:
        members = [m for m in archive.getmembers() if m.isfile()]
        release_members = [
            m
            for m in members
            if m.name == "release.manifest.json"
            or m.name.endswith("/release.manifest.json")
        ]
        if len(release_members) != 1:
            raise RuntimeError(f"{path.name} 缺少唯一 release.manifest.json")
        extracted = archive.extractfile(release_members[0])
        if extracted is None:
            raise RuntimeError(f"无法读取 {path.name}/release.manifest.json")
        release = json.load(io.TextIOWrapper(extracted, encoding="utf-8"))
    compile_ref = release.get("compile")
    if not isinstance(compile_ref, dict):
        raise RuntimeError("release.manifest.json 缺少 schema 5 compile 引用")
    fingerprint = compile_ref.get("fingerprint")
    manifest_sha = compile_ref.get("manifest_sha256")
    if not COMPILE_RE.fullmatch(f"compile-{fingerprint}.tar.gz"):
        raise RuntimeError("release.json 的 compile fingerprint 非法")
    if not re.fullmatch(r"[0-9a-f]{64}", str(manifest_sha)):
        raise RuntimeError("release.json 的 compile manifest_sha256 非法")
    return f"compile-{fingerprint}.tar.gz"


def collect_upload_files(
    baseline_dir: pathlib.Path, version_code: str, flavor: str = "default"
) -> list[pathlib.Path]:
    release = baseline_dir / release_name(version_code, flavor)
    if not release.is_file():
        # 兼容插件默认 cache 布局：release/<slot>/ 与 compile/<fp>/。
        packed = list(baseline_dir.glob(f"release-*-{version_code}-ios-arm64.tar.gz"))
        if len(packed) != 1:
            raise RuntimeError(f"未找到 {release.name}；请先归档 build 输出")
        release = packed[0]
    compile_name = compile_name_for_release(release)
    compile_object = baseline_dir / compile_name
    if not compile_object.is_file():
        raise RuntimeError(
            f"缺少 release 引用的 {compile_name}；请先执行 build 完成 schema 5 归档"
        )
    return [release, compile_object]


def available_hosts(assets: dict[str, dict]) -> list[dict]:
    """返回 context、build_info 与 release baseline 都齐全的宿主，新到旧排序。

    只有上传到一半的构建不能作为自动补丁目标：缺少 release 时无法恢复
    compile 引用，缺少 context/build_info 时无法复现旧宿主编译输入。
    """
    hosts: list[dict] = []
    for name in assets:
        match = CONTEXT_RE.fullmatch(name)
        if not match:
            continue
        code = match.group("code")
        release = release_name(code)
        build_info = f"host-build-info-{code}.dart"
        if release not in assets or build_info not in assets:
            continue
        hosts.append(
            {
                "version_code": code,
                "release": release,
                "context": f"host-context-{code}.json",
                "build_info": f"host-build-info-{code}.dart",
            }
        )
    hosts.sort(key=lambda host: int(host["version_code"]), reverse=True)
    return hosts


def upload(repo: str, files: list[pathlib.Path]) -> list[dict]:
    ensure_draft_release(repo)
    existing = list_assets(repo)
    receipts = []
    for path in files:
        if not (
            RELEASE_RE.fullmatch(path.name)
            or COMPILE_RE.fullmatch(path.name)
            or CONTEXT_RE.fullmatch(path.name)
            or BUILD_INFO_RE.fullmatch(path.name)
        ):
            raise RuntimeError(f"不是合法的 iOS baseline/宿主上下文对象: {path.name}")
        digest = sha256(path)
        remote = existing.get(path.name)
        if remote:
            remote_digest = remote.get("digest") or ""
            if remote_digest and remote_digest != f"sha256:{digest}":
                raise RuntimeError(f"远端同名对象哈希不同，拒绝覆盖: {path.name}")
            receipts.append(
                {"name": path.name, "sha256": digest, "status": "existing"}
            )
            continue
        result = run_gh(
            [
                "release",
                "upload",
                RELEASE_TAG,
                str(path),
                "--repo",
                repo,
            ],
            check=False,
        )
        if result.returncode != 0:
            # 并发首传可能已由另一个 job 创建；回读确认相同内容，绝不 clobber。
            current = list_assets(repo).get(path.name)
            if not current:
                raise RuntimeError(f"上传 {path.name} 失败: {result.stderr.strip()}")
            remote_digest = current.get("digest") or ""
            if remote_digest and remote_digest != f"sha256:{digest}":
                raise RuntimeError(f"上传竞争产生不同远端内容: {path.name}")
        receipts.append({"name": path.name, "sha256": digest, "status": "uploaded"})
    return receipts


def download(
    repo: str, version_code: str, destination: pathlib.Path, flavor: str = "default"
) -> list[str]:
    destination.mkdir(parents=True, exist_ok=True)
    assets = list_assets(repo)
    release = release_name(version_code, flavor)
    if release not in assets:
        raise RuntimeError(f"Draft Release 中没有 {release}")
    selected = [release]
    for name in selected:
        target = destination / name
        if target.exists():
            target.unlink()
        result = run_gh(
            [
                "release",
                "download",
                RELEASE_TAG,
                "--repo",
                repo,
                "--pattern",
                name,
                "--dir",
                str(destination),
                "--clobber",
            ],
            check=False,
        )
        if result.returncode != 0:
            raise RuntimeError(f"下载 {name} 失败: {result.stderr.strip()}")
        expected = assets[name].get("digest") or ""
        actual = sha256(target)
        if expected and expected != f"sha256:{actual}":
            raise RuntimeError(f"下载后哈希不匹配: {name}")
    compile_name = compile_name_for_release(destination / release)
    if compile_name not in assets:
        raise RuntimeError(f"baseline release 引用的 {compile_name} 不在 Draft Release")
    selected.append(compile_name)
    target = destination / compile_name
    if target.exists():
        target.unlink()
    result = run_gh(
        [
            "release",
            "download",
            RELEASE_TAG,
            "--repo",
            repo,
            "--pattern",
            compile_name,
            "--dir",
            str(destination),
            "--clobber",
        ],
        check=False,
    )
    if result.returncode != 0:
        raise RuntimeError(f"下载 {compile_name} 失败: {result.stderr.strip()}")
    expected = assets[compile_name].get("digest") or ""
    actual = sha256(target)
    if expected and expected != f"sha256:{actual}":
        raise RuntimeError(f"下载后哈希不匹配: {compile_name}")
    return selected


def upload_context(
    repo: str, version_code: str, context: pathlib.Path, build_info: pathlib.Path
) -> list[dict]:
    """持久保存复现编译上下文所需的两个小文件，避免 artifact 过期。"""
    if not context.is_file() or not build_info.is_file():
        raise RuntimeError("upload-context 需要 context 与 build_info 两个文件")
    work = context.parent / f"host-context-upload-{version_code}"
    work.mkdir(parents=True, exist_ok=True)
    named_context = work / f"host-context-{version_code}.json"
    named_build_info = work / f"host-build-info-{version_code}.dart"
    named_context.write_bytes(context.read_bytes())
    named_build_info.write_bytes(build_info.read_bytes())
    return upload(repo, [named_context, named_build_info])


def download_context(
    repo: str, version_code: str, destination: pathlib.Path
) -> tuple[pathlib.Path, pathlib.Path]:
    destination.mkdir(parents=True, exist_ok=True)
    assets = list_assets(repo)
    names = [
        f"host-context-{version_code}.json",
        f"host-build-info-{version_code}.dart",
    ]
    for name in names:
        if name not in assets:
            raise RuntimeError(f"私有 Draft Release 中没有 {name}")
        target = destination / name
        result = run_gh(
            [
                "release",
                "download",
                RELEASE_TAG,
                "--repo",
                repo,
                "--pattern",
                name,
                "--dir",
                str(destination),
                "--clobber",
            ],
            check=False,
        )
        if result.returncode != 0:
            raise RuntimeError(f"下载 {name} 失败: {result.stderr.strip()}")
        expected = assets[name].get("digest") or ""
        actual = sha256(target)
        if expected and expected != f"sha256:{actual}":
            raise RuntimeError(f"下载后哈希不匹配: {name}")
    return destination / names[0], destination / names[1]


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "action",
        choices=[
            "upload",
            "download",
            "verify-draft",
            "upload-context",
            "download-context",
            "list-hosts",
        ],
    )
    parser.add_argument("--repo", default="GleamSlime/SlimeWorks")
    parser.add_argument("--version-code")
    parser.add_argument("--flavor", default="default")
    parser.add_argument("--baseline-dir")
    parser.add_argument("--destination")
    parser.add_argument("--context")
    parser.add_argument("--build-info")
    args = parser.parse_args()
    try:
        if args.action == "verify-draft":
            ensure_draft_release(args.repo)
            print(f"✅ {RELEASE_TAG} 为 Draft")
            return 0
        if args.action == "list-hosts":
            hosts = available_hosts(list_assets(args.repo))
            print(json.dumps(hosts, ensure_ascii=False, indent=2))
            return 0
        if not args.version_code:
            parser.error("需要 --version-code")
        if args.action == "upload":
            if not args.baseline_dir:
                parser.error("upload 需要 --baseline-dir")
            files = collect_upload_files(
                pathlib.Path(args.baseline_dir), args.version_code, args.flavor
            )
            receipts = upload(args.repo, files)
            print(json.dumps(receipts, ensure_ascii=False, indent=2))
        elif args.action == "upload-context":
            if not args.context or not args.build_info:
                parser.error("upload-context 需要 --context 与 --build-info")
            receipts = upload_context(
                args.repo,
                args.version_code,
                pathlib.Path(args.context),
                pathlib.Path(args.build_info),
            )
            print(json.dumps(receipts, ensure_ascii=False, indent=2))
        elif args.action == "download-context":
            if not args.destination:
                parser.error("download-context 需要 --destination")
            context, build_info = download_context(
                args.repo, args.version_code, pathlib.Path(args.destination)
            )
            print(json.dumps([str(context), str(build_info)], ensure_ascii=False))
        else:
            if not args.destination:
                parser.error("download 需要 --destination")
            names = download(
                args.repo,
                args.version_code,
                pathlib.Path(args.destination),
                args.flavor,
            )
            print(json.dumps(names, ensure_ascii=False, indent=2))
    except Exception as error:  # CLI 需要把明确错误传给 CI
        print(f"❌ {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
