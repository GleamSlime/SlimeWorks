#!/usr/bin/env python3
"""检查 Git 新增行中的个人目录、tailnet 域名和常见凭据。

除通用凭据外还覆盖本仓库实际踩过的几类：蒲公英（Pgyer）上传密钥/uKey、
裸露的长 hex（疑似被固化的 API Key/摘要）、中文住宅地址与电表号。
"""

from __future__ import annotations

import argparse
from dataclasses import dataclass
import re
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]

# 仓库约定的脱敏写法：示例住址、全零表号等占位值不报错。
PLACEHOLDER = re.compile(r"示例|范例|placeholder|(?<![0-9A-Za-z])0{9,}(?![0-9A-Za-z])")


@dataclass(frozen=True)
class Rule:
    name: str
    pattern: re.Pattern[str]
    # 命中该正则的行豁免本条规则，只用于有明确占位/摘要语义的规则。
    suppress: re.Pattern[str] | None = None


RULES: tuple[Rule, ...] = (
    Rule("personal-home", re.compile(r"/" + r"Users/(?!<|\$|your|example|username|user\b|xxx|shared\b|guest\b)[A-Za-z0-9._-]+|C:\\Users\\(?!<|%|your|example|username|user\b|xxx|Public\b)[A-Za-z0-9._-]+", re.IGNORECASE)),
    Rule("tailnet-domain", re.compile(r"\b[a-z0-9][a-z0-9-]*\.[a-z0-9][a-z0-9-]*\.ts\.net\b", re.IGNORECASE)),
    Rule("github-token", re.compile(r"\b(?:gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{50,})\b")),
    Rule("aws-access-key", re.compile(r"\b(?:AKIA|ASIA)[A-Z0-9]{16}\b")),
    Rule("private-key", re.compile(r"-----BEGIN (?:RSA |EC |OPENSSH |DSA )?PRIVATE KEY-----")),
    Rule("jwt", re.compile(r"\beyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\b")),
    # 蒲公英上传密钥/UKey 是 32 位 hex，常以 api_key=/ukey: 形式出现。
    Rule("pgyer-ukey", re.compile(r"(?i)(?:pgyer[_-]?)?(?:api[_-]?key|ukey)\s*[:=]\s*[\"']?[0-9A-Fa-f]{16,}")),
    # 裸露的长 hex：疑似被写死的 API Key/盐值；带摘要关键字或全零的行豁免。
    Rule(
        "long-hex",
        re.compile(r"(?<![0-9A-Za-z])[0-9A-Fa-f]{32,}(?![0-9A-Za-z])"),
        suppress=re.compile(
            r"(?i)sha(?:1|256|384|512)|md5|integrity|checksum|digest|fingerprint|hash|commit"
            r"|(?<![0-9A-Za-z])0{32,}(?![0-9A-Za-z])"
        ),
    ),
    # 中文住宅地址：小区/花园/苑 等后缀后跟至少三段门牌号（如 示例小区1-1-101）。
    Rule(
        "cn-address",
        re.compile(r"(?:小区|花园|花苑|新村|家园|公寓|雅苑|号院|苑|园)\s*[0-9A-Za-z]{1,4}(?:[-－][0-9A-Za-z]{1,4}){2,}"),
        suppress=PLACEHOLDER,
    ),
    # 电表号：表号上下文 + 9~12 位数字；全零占位按 PLACEHOLDER 豁免。
    Rule(
        "meter-id",
        re.compile(r"(?i)(?:电表号?|表号|meter[_-]?id)[^\n]{0,12}?\b\d{9,12}\b"),
        suppress=PLACEHOLDER,
    ),
)


@dataclass(frozen=True)
class Finding:
    path: str
    line: int
    rule: str


def scan_line(line: str) -> list[str]:
    return [
        rule.name
        for rule in RULES
        if not (rule.suppress and rule.suppress.search(line)) and rule.pattern.search(line)
    ]


def parse_diff(diff: str) -> list[tuple[str, int, str]]:
    path = ""
    new_line = 0
    added: list[tuple[str, int, str]] = []
    for raw in diff.splitlines():
        if raw.startswith("+++ b/"):
            path = raw[6:]
            continue
        if raw.startswith("+++ /dev/null"):
            path = ""
            continue
        hunk = re.match(r"^@@ -\d+(?:,\d+)? \+(\d+)(?:,\d+)? @@", raw)
        if hunk:
            new_line = int(hunk.group(1))
            continue
        if not path or raw.startswith(("diff --git", "index ", "--- ")):
            continue
        if raw.startswith("+") and not raw.startswith("+++"):
            added.append((path, new_line, raw[1:]))
            new_line += 1
        elif raw.startswith(" "):
            new_line += 1
        # 删除行和文件元数据不增加新文件行号。
    return added


TEXT_SUFFIXES = {
    ".c", ".cc", ".cpp", ".dart", ".h", ".hpp", ".java", ".js", ".json", ".kt",
    ".md", ".plist", ".py", ".rs", ".sh", ".swift", ".toml", ".ts", ".txt",
    ".xml", ".yaml", ".yml",
}


def git_diff(base: str, head: str) -> str:
    if head == "WORKTREE":
        command = ["git", "diff", "--no-color", "--unified=0", base]
    else:
        command = ["git", "diff", "--no-color", "--unified=0", base, head]
    result = subprocess.run(command, cwd=ROOT, text=True, capture_output=True)
    if result.returncode != 0:
        raise ValueError(result.stderr.strip() or "无法读取 Git diff")
    return result.stdout


def untracked_lines() -> list[tuple[str, int, str]]:
    result = subprocess.run(
        ["git", "ls-files", "--others", "--exclude-standard"],
        cwd=ROOT, text=True, capture_output=True, check=True,
    )
    entries = []
    for relative in result.stdout.splitlines():
        path = Path(relative)
        if relative.startswith(".") or path.suffix.lower() not in TEXT_SUFFIXES:
            continue
        full = ROOT / path
        if not full.is_file() or full.stat().st_size > 2 * 1024 * 1024:
            continue
        try:
            text = full.read_text(encoding="utf-8")
        except (UnicodeDecodeError, OSError):
            continue
        entries.extend((relative, number, line) for number, line in enumerate(text.splitlines(), 1))
    return entries


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base", default="HEAD", help="比较基线，默认 HEAD（包含暂存与未暂存改动）")
    parser.add_argument("--head", default="WORKTREE", help="比较终点；默认 WORKTREE，CI 可设为 HEAD")
    args = parser.parse_args()

    try:
        diff = git_diff(args.base, args.head)
        lines = parse_diff(diff)
        if args.head == "WORKTREE":
            lines.extend(untracked_lines())
        findings = []
        for path, line, content in lines:
            for rule in scan_line(content):
                findings.append(Finding(path, line, rule))
    except ValueError as error:
        print(f"::error::{error}", file=sys.stderr)
        return 1

    if findings:
        for finding in findings:
            print(
                f"::error file={finding.path},line={finding.line}::"
                f"新增内容命中私密信息规则 {finding.rule}；请改用占位路径、示例域名或环境变量"
            )
        print(f"共 {len(findings)} 处疑似私密信息；日志不输出命中原文。", file=sys.stderr)
        return 1

    print("新增内容未命中个人目录、tailnet 域名或常见凭据规则")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
