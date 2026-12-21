#!/usr/bin/env python3
"""Release 自动 OTA 的宿主选择与发布决策。

只做本地 Git 差异分类和 GitHub Actions 输出，不接触签名私钥。
自动模式选择小于当前 run_number 的最大完整宿主；如果该宿主到当前提交
包含不可热更变化，则跳过本轮补丁。更早宿主只会包含更多差异，因此不再
逐个回退尝试。
"""

from __future__ import annotations

import argparse
import json
import os
import pathlib
import subprocess
import sys
from typing import Iterable

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
from patch_guard import classify, parse_name_status, registered_assets_from_pubspec


class DecisionError(RuntimeError):
    pass


def select_host(
    hosts: Iterable[dict],
    current_version_code: str | int,
    target_version_code: str | int | None = None,
) -> dict | None:
    current = int(current_version_code)
    by_code = {str(host["version_code"]): host for host in hosts}
    if target_version_code is not None:
        target = str(target_version_code)
        if target not in by_code:
            raise DecisionError(f"指定宿主 {target} 没有完整 baseline/context")
        if int(target) >= current:
            raise DecisionError("自动补丁目标必须早于当前 Release 构建号")
        return by_code[target]
    eligible = [
        host for code, host in by_code.items() if int(code) < current
    ]
    if not eligible:
        return None
    return max(eligible, key=lambda host: int(host["version_code"]))


def _write_output(path: pathlib.Path | str | None, values: dict[str, str]) -> None:
    if path is None:
        return
    with pathlib.Path(path).open("a", encoding="utf-8") as handle:
        for key, value in values.items():
            # GitHub output 使用单行 key=value；决策值均为受控枚举或数字。
            if "\n" in value or "\r" in value:
                raise DecisionError(f"输出 {key} 不能包含换行")
            handle.write(f"{key}={value}\n")


def _append_summary(path: pathlib.Path | str | None, lines: Iterable[str]) -> None:
    if path is None:
        return
    with pathlib.Path(path).open("a", encoding="utf-8") as handle:
        handle.write("\n".join(lines) + "\n")


def _read_prior_audit(path: pathlib.Path | None) -> dict | None:
    if path is None or not path.is_file():
        return None
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        raise DecisionError(f"无法读取既有 OTA 审计 {path}: {exc}") from exc
    return data if isinstance(data, dict) else None


def decide(
    changes: Iterable[tuple[str, str]],
    registered_assets: Iterable[str],
    *,
    host_commit: str,
    fix_commit: str,
    ancestor: bool,
    prior_audit: dict | None = None,
) -> dict:
    if not host_commit:
        raise DecisionError("宿主 context 缺少 source_commit")
    if not ancestor:
        # 历史重写或宿主基线失效时无法安全计算累计差异；跳过补丁即可，
        # 不影响本轮完整包与新宿主归档。
        return {
            "should_publish": False,
            "skip_reason": "host_not_ancestor",
            "host_commit": host_commit,
        }
    if (
        prior_audit
        and prior_audit.get("fix_commit") == fix_commit
        and not prior_audit.get("withdrawal", False)
        and prior_audit.get("status") in {"published", "already_published"}
    ):
        return {
            "should_publish": False,
            "skip_reason": "already_published",
            "host_commit": host_commit,
        }

    guard = classify(changes, registered_assets)
    if guard.blocked or guard.deleted_assets:
        blocked = sorted(set(guard.blocked) | set(guard.deleted_assets))
        return {
            "should_publish": False,
            "skip_reason": "full_release_required",
            "host_commit": host_commit,
            "blocked": blocked,
        }
    if not guard.patch_inputs:
        return {
            "should_publish": False,
            "skip_reason": "no_patch_inputs",
            "host_commit": host_commit,
        }
    return {
        "should_publish": True,
        "skip_reason": "",
        "host_commit": host_commit,
        "patch_inputs": guard.patch_inputs,
    }


def _git(root: pathlib.Path, *args: str) -> subprocess.CompletedProcess:
    return subprocess.run(
        ["git", "-C", str(root), *args],
        text=True,
        capture_output=True,
        check=False,
    )


def _run_select(args: argparse.Namespace) -> int:
    hosts = json.loads(pathlib.Path(args.hosts_file).read_text(encoding="utf-8"))
    if not isinstance(hosts, list):
        raise DecisionError("hosts JSON 必须是数组")
    host = select_host(hosts, args.current_version_code, args.target_version_code)
    if host is None:
        result = {
            "version_code": "",
            "should_publish": "false",
            "skip_reason": "no_previous_host",
        }
        _write_output(args.github_output, result)
        _append_summary(
            args.step_summary,
            [
                "### iOS OTA 自动补丁",
                "未找到早于当前构建号的完整宿主，本轮只归档新宿主。",
            ],
        )
        print(json.dumps(result, ensure_ascii=False))
        return 0
    code = str(host["version_code"])
    _write_output(args.github_output, {"version_code": code})
    _append_summary(
        args.step_summary,
        [f"### iOS OTA 自动补丁", f"候选目标宿主：`{code}`（等待差异检查）。"],
    )
    print(json.dumps({"version_code": code}, ensure_ascii=False))
    return 0


def _run_decide(args: argparse.Namespace) -> int:
    root = pathlib.Path(args.repo_root).resolve()
    host_exists = _git(
        root, "cat-file", "-e", f"{args.host_commit}^{{commit}}"
    ).returncode == 0
    ancestor = False
    if host_exists:
        ancestor_result = _git(
            root, "merge-base", "--is-ancestor", args.host_commit, args.fix_commit
        )
        if ancestor_result.returncode not in {0, 1}:
            raise DecisionError(
                "git merge-base 执行失败（可能是浅克隆或对象缺失）: "
                + ancestor_result.stderr.strip()
            )
        ancestor = ancestor_result.returncode == 0
    if ancestor:
        diff = _git(root, "diff", "--name-status", args.host_commit, args.fix_commit, "--", ".")
        if diff.returncode != 0:
            raise DecisionError("读取宿主到修复提交的差异失败: " + diff.stderr.strip())
        changes = parse_name_status(diff.stdout)
    else:
        changes = []
    pubspec = (root / "pubspec.yaml").read_text(encoding="utf-8")
    assets = registered_assets_from_pubspec(pubspec)
    prior_audit = _read_prior_audit(
        pathlib.Path(args.prior_audit) if args.prior_audit else None
    )
    result = decide(
        changes,
        assets,
        host_commit=args.host_commit,
        fix_commit=args.fix_commit,
        ancestor=ancestor,
        prior_audit=prior_audit,
    )
    outputs = {
        "should_publish": "true" if result["should_publish"] else "false",
        "skip_reason": result["skip_reason"],
        "host_commit": result["host_commit"],
    }
    _write_output(args.github_output, outputs)
    summary = ["### iOS OTA 自动补丁", f"目标宿主：`{args.version_code}`"]
    if result["should_publish"]:
        summary.append(
            f"差异守卫通过，{len(result.get('patch_inputs', []))} 个 Dart/资源输入，"
            "继续生成、签名并发布累计补丁。"
        )
    elif result["skip_reason"] == "full_release_required":
        summary.append("本轮完整差异包含不可热更输入，跳过补丁，仅发布完整包与新宿主：")
        summary.extend(f"- `{path}`" for path in result.get("blocked", []))
    elif result["skip_reason"] == "host_not_ancestor":
        summary.append("宿主 commit 不在当前历史中（可能历史重写），跳过补丁，仅发布完整包与新宿主。")
    elif result["skip_reason"] == "already_published":
        summary.append("当前修复 commit 的补丁已发布，跳过重复发布。")
    else:
        summary.append("宿主到当前提交没有新的 Dart/已声明资源输入，跳过空补丁。")
    _append_summary(args.step_summary, summary)
    print(json.dumps(result, ensure_ascii=False, indent=2))
    return 0


def main() -> int:
    parser = argparse.ArgumentParser()
    subparsers = parser.add_subparsers(dest="command", required=True)

    select_parser = subparsers.add_parser("select", help="选择旧宿主")
    select_parser.add_argument("--hosts-file", required=True)
    select_parser.add_argument("--current-version-code", required=True)
    select_parser.add_argument("--target-version-code")
    select_parser.add_argument("--github-output")
    select_parser.add_argument("--step-summary")
    select_parser.set_defaults(handler=_run_select)

    decide_parser = subparsers.add_parser("decide", help="检查完整差异并决定是否发布")
    decide_parser.add_argument("--repo-root", default=".")
    decide_parser.add_argument("--version-code", required=True)
    decide_parser.add_argument("--host-commit", required=True)
    decide_parser.add_argument("--fix-commit", default="HEAD")
    decide_parser.add_argument("--prior-audit")
    decide_parser.add_argument("--github-output")
    decide_parser.add_argument("--step-summary")
    decide_parser.set_defaults(handler=_run_decide)

    args = parser.parse_args()
    try:
        return args.handler(args)
    except (DecisionError, OSError, json.JSONDecodeError) as exc:
        print(f"❌ {exc}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
