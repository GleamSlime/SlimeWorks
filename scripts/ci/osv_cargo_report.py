#!/usr/bin/env python3
"""从 Cargo.lock 生成 OSV 依赖漏洞报告，默认始终非阻塞。"""

from __future__ import annotations

import argparse
import concurrent.futures
import json
import os
import tomllib
import urllib.parse
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
OSV_BATCH_URL = "https://api.osv.dev/v1/querybatch"
BATCH_SIZE = 500


def load_packages(lockfile: Path) -> list[tuple[str, str]]:
    data = tomllib.loads(lockfile.read_text(encoding="utf-8"))
    packages: set[tuple[str, str]] = set()
    for package in data.get("package", []):
        if "crates.io" not in package.get("source", ""):
            continue
        packages.add((package["name"], package["version"]))
    return sorted(packages)


def query_osv(packages: list[tuple[str, str]]) -> list[dict]:
    queries = [
        {"package": {"ecosystem": "crates.io", "name": name}, "version": version}
        for name, version in packages
    ]
    findings: list[dict] = []
    for start in range(0, len(queries), BATCH_SIZE):
        chunk = queries[start:start + BATCH_SIZE]
        request = urllib.request.Request(
            OSV_BATCH_URL,
            data=json.dumps({"queries": chunk}).encode("utf-8"),
            headers={"Content-Type": "application/json"},
            method="POST",
        )
        with urllib.request.urlopen(request, timeout=60) as response:
            payload = json.loads(response.read().decode("utf-8"))
        results = payload.get("results", [])
        if len(results) != len(chunk):
            raise RuntimeError(f"OSV 返回条数不匹配：{len(results)} != {len(chunk)}")
        for (name, version), result in zip(packages[start:start + BATCH_SIZE], results):
            for vuln in result.get("vulns", []):
                findings.append({
                    "package": name,
                    "version": version,
                    "id": vuln.get("id", ""),
                    "aliases": [],
                    "summary": "",
                    "modified": vuln.get("modified", ""),
                })
    details = fetch_details(sorted({item["id"] for item in findings if item["id"]}))
    for item in findings:
        detail = details.get(item["id"], {})
        item["aliases"] = detail.get("aliases", [])
        item["summary"] = detail.get("summary", "")
        item["modified"] = detail.get("modified", item["modified"])
    return findings


def fetch_details(vuln_ids: list[str]) -> dict[str, dict]:
    def fetch(vuln_id: str) -> tuple[str, dict]:
        url = "https://api.osv.dev/v1/vulns/" + urllib.parse.quote(vuln_id, safe="")
        try:
            with urllib.request.urlopen(url, timeout=30) as response:
                return vuln_id, json.loads(response.read().decode("utf-8"))
        except Exception:
            return vuln_id, {}

    with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
        return dict(pool.map(fetch, vuln_ids))


def write_summary(packages: int, findings: list[dict]) -> None:
    lines = [
        "## OSV 依赖漏洞报告（非阻塞）",
        "",
        f"- 扫描包数：{packages}",
        f"- 已知漏洞：{len(findings)}",
        "",
    ]
    if findings:
        lines.extend(["| 包 | 版本 | 漏洞 | 摘要 |", "| --- | --- | --- | --- |"])
        for item in findings:
            summary = item["summary"].replace("|", "/").replace("\n", " ")
            lines.append(f"| {item['package']} | {item['version']} | {item['id']} | {summary} |")
    else:
        lines.append("未命中 OSV 已知漏洞。")
    step_summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if step_summary:
        with open(step_summary, "a", encoding="utf-8") as handle:
            handle.write("\n".join(lines) + "\n")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--lockfile", default=str(ROOT / "rust" / "Cargo.lock"))
    parser.add_argument("--output", default="")
    args = parser.parse_args()

    packages = load_packages(Path(args.lockfile))
    print(f"OSV 扫描 crates.io 依赖：{len(packages)} 个")
    try:
        findings = query_osv(packages)
    except Exception as error:  # 报告步骤不因网络或脚本异常阻断 CI
        print(f"::warning::OSV 查询失败，跳过依赖漏洞报告：{error}")
        return 0

    findings.sort(key=lambda item: (item["package"], item["id"], item["version"]))
    report = {
        "lockfile": str(args.lockfile),
        "package_count": len(packages),
        "vulnerability_count": len(findings),
        "findings": findings,
    }
    if args.output:
        Path(args.output).write_text(
            json.dumps(report, ensure_ascii=False, indent=2) + "\n",
            encoding="utf-8",
        )
    for item in findings:
        aliases = f" ({', '.join(item['aliases'])})" if item["aliases"] else ""
        print(
            f"::warning::OSV {item['id']}{aliases}: "
            f"{item['package']}@{item['version']} - {item['summary']}"
        )
    write_summary(len(packages), findings)
    print(f"OSV 报告完成：{len(findings)} 条已知漏洞（非阻塞，不影响 CI 结论）")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
