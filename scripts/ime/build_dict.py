#!/usr/bin/env python3
"""从开源词库构建 SlimeWorks 输入法分档词典（lite / full）。

数据源（rime-ice 雾凇拼音，GPL-3.0，见 native/ios-keyboard/SlimeWorksKeyboard/Resources/lite_dict.LICENSE.txt）：
  - cn_dicts/8105.dict.yaml  《通用规范汉字表》8105 字 + 字频（单字兜底）
  - cn_dicts/base.dict.yaml  基础词库：词 + 拼音 + 词频（数万～数十万词条）
  - cn_dicts/ext.dict.yaml / tencent.dict.yaml（仅 full 档追加）

输出格式（UTF-8 文本，TAB 分隔，与 PinyinEngine.DictEntry.parse 对齐）：
  拼音(音节空格分隔) <TAB> 词 <TAB> 权重 <TAB> 简拼权重
  - 权重使用原始词频（排序时按当前候选集合归一化，量纲无关）；
  - 简拼权重 = 权重 × 0.3（与引擎默认一致，显式写出便于外部工具调权）。

用法：
  python3 scripts/ime/build_dict.py                 # 生成 iOS lite 词库（默认 2 万词 + 8105 字）
  python3 scripts/ime/build_dict.py --tier full --out build/ime/full_dict.tsv
  python3 scripts/ime/build_dict.py --offline       # 只用缓存源文件重新生成
  python3 scripts/ime/build_dict.py --words 30000   # 调整 lite 词条数

源文件缓存在 <repo>/build/ime-dict-src/；CDN 单次响应可能有 2MB 截断，脚本自动按 Range 分块下载。
"""
from __future__ import annotations

import argparse
import os
import re
import subprocess
import sys
import time
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
CACHE = REPO / "build" / "ime-dict-src"
DEFAULT_OUT = REPO / "native" / "ios-keyboard" / "SlimeWorksKeyboard" / "Resources" / "lite_dict.tsv"

CDN = "https://fastly.jsdelivr.net/gh/iDvel/rime-ice@main/cn_dicts"
SOURCES = {
    "8105.dict.yaml": f"{CDN}/8105.dict.yaml",
    "base.dict.yaml": f"{CDN}/base.dict.yaml",
    "ext.dict.yaml": f"{CDN}/ext.dict.yaml",
    "tencent.dict.yaml": f"{CDN}/tencent.dict.yaml",
}

CJK_RE = re.compile(r"^[\u3400-\u4dbf\u4e00-\u9fff\u3007]+$")
PINYIN_RE = re.compile(r"^[a-z']+(?: [a-z']+)*$")


def _curl(args: list[str], timeout: int = 120) -> bytes:
    proc = subprocess.run(
        ["curl", "-sL", "--max-time", str(timeout)] + args,
        capture_output=True,
    )
    if proc.returncode != 0:
        raise RuntimeError(f"curl failed ({proc.returncode}): {' '.join(args)}")
    return proc.stdout


def _content_length(url: str) -> int:
    out = subprocess.run(
        ["curl", "-sIL", "--max-time", "30", url], capture_output=True, text=True
    ).stdout
    length = 0
    for line in out.splitlines():
        if line.lower().startswith("content-length:"):
            try:
                length = int(line.split(":", 1)[1].strip())
            except ValueError:
                pass
    return length


def download(name: str, offline: bool) -> Path:
    """下载词库源文件到缓存目录；大文件按 1.5MB 分块避免 CDN 截断。"""
    dest = CACHE / name
    if dest.exists() and dest.stat().st_size > 0:
        return dest
    if offline:
        raise SystemExit(f"缺少缓存源文件 {dest}（--offline 模式不联网）")
    url = SOURCES[name]
    CACHE.mkdir(parents=True, exist_ok=True)
    total = _content_length(url)
    if total <= 0:
        raise SystemExit(f"无法获取 {name} 大小：{url}")
    tmp = dest.with_suffix(dest.suffix + ".part")
    chunk = 1_500_000
    pos = 0
    with open(tmp, "wb") as fh:
        while pos < total:
            end = min(pos + chunk - 1, total - 1)
            data = b""
            for attempt in range(4):
                data = _curl(["-r", f"{pos}-{end}", url])
                if len(data) == end - pos + 1:
                    break
                time.sleep(1 + attempt)
            if len(data) != end - pos + 1:
                raise SystemExit(
                    f"分块下载 {name} 失败：块 {pos}-{end} 收到 {len(data)} 字节"
                )
            fh.write(data)
            pos = end + 1
            print(f"  {name}: {pos}/{total} bytes", flush=True)
    tmp.replace(dest)
    return dest


def parse_rime_dict(path: Path) -> list[tuple[str, str, float]]:
    """解析 Rime 词典 yaml 正文：返回 (词, 拼音空格分隔, 权重)。"""
    entries: list[tuple[str, str, float]] = []
    with open(path, encoding="utf-8") as fh:
        started = False
        for raw in fh:
            line = raw.rstrip("\n").rstrip("\r")
            if not started:
                if line.strip() == "...":
                    started = True
                continue
            if not line or line.startswith("#"):
                continue
            cols = line.split("\t")
            if len(cols) < 2:
                continue
            word = cols[0].strip()
            pinyin = " ".join(cols[1].strip().lower().split())
            weight = 1.0
            if len(cols) >= 3:
                try:
                    weight = float(cols[2].strip().rstrip("%"))
                except ValueError:
                    continue
            if not word or not pinyin or weight <= 0:
                continue
            if not CJK_RE.match(word) or not PINYIN_RE.match(pinyin):
                continue
            syllables = pinyin.split(" ")
            # 只保留音节数与字数一致、且音节长度合理的词条（排除儿化、外来拼写等异常注音）。
            if len(syllables) != len(word):
                continue
            if any(len(s) > 6 or not s.isalpha() for s in syllables):
                continue
            entries.append((word, pinyin, weight))
    return entries


def load_source(name: str, offline: bool) -> list[tuple[str, str, float]]:
    path = download(name, offline)
    print(f"读取 {name} ...", flush=True)
    entries = parse_rime_dict(path)
    print(f"  {name}: {len(entries)} 条有效词条", flush=True)
    return entries


def dedupe(entries: list[tuple[str, str, float]]) -> list[tuple[str, str, float]]:
    """同 (拼音, 词) 保留权重最高者。"""
    best: dict[tuple[str, str], float] = {}
    for word, pinyin, weight in entries:
        key = (pinyin, word)
        if key not in best or weight > best[key]:
            best[key] = weight
    return [(word, pinyin, weight) for (pinyin, word), weight in best.items()]


def fmt_weight(value: float) -> str:
    if value >= 100:
        return str(int(round(value)))
    if value == int(value):
        return str(int(value))
    return f"{value:.2f}".rstrip("0").rstrip(".")


def build(tier: str, word_count: int, offline: bool) -> list[tuple[str, str, float]]:
    singles = load_source("8105.dict.yaml", offline)
    base = load_source("base.dict.yaml", offline)
    base_words = [e for e in base if len(e[0]) >= 2]
    base_singles = [e for e in base if len(e[0]) == 1]

    if tier == "lite":
        # 单字：通用规范汉字表全量（含多音字各自读音）+ 基础库补充单字。
        char_entries = dedupe(singles + base_singles)
        # 词：按词频取 top N，覆盖 2~8 字常用词。
        ranked = sorted(dedupe(base_words), key=lambda e: (-e[2], e[1], e[0]))
        picked = ranked[:word_count]
        merged = dedupe(char_entries + picked)
    else:
        extra = load_source("ext.dict.yaml", offline) + load_source("tencent.dict.yaml", offline)
        merged = dedupe(singles + base + extra)

    merged.sort(key=lambda e: (e[1], -e[2], e[0]))
    return merged


def write_dict(path: Path, entries: list[tuple[str, str, float]], tier: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(path.suffix + ".tmp")
    with open(tmp, "w", encoding="utf-8") as fh:
        fh.write("# SlimeWorks 输入法词典（自动生成，勿手改）\n")
        fh.write(f"# tier: {tier} | entries: {len(entries)} | generator: scripts/ime/build_dict.py\n")
        fh.write("# source: rime-ice (https://github.com/iDvel/rime-ice) - GPL-3.0；许可证见 lite_dict.LICENSE.txt\n")
        fh.write("# 格式: 拼音(音节空格分隔) <TAB> 词 <TAB> 权重 <TAB> 简拼权重\n")
        for word, pinyin, weight in entries:
            short = max(1.0, weight * 0.3)
            fh.write(f"{pinyin}\t{word}\t{fmt_weight(weight)}\t{fmt_weight(short)}\n")
    tmp.replace(path)
    size = path.stat().st_size
    print(f"输出 {path}：{len(entries)} 条，{size / 1024:.0f} KB")


def main() -> None:
    parser = argparse.ArgumentParser(description="构建 SlimeWorks 输入法词库")
    parser.add_argument("--tier", choices=["lite", "full"], default="lite")
    parser.add_argument("--words", type=int, default=20000, help="lite 档多字词数量（默认 20000）")
    parser.add_argument("--out", type=Path, default=None, help="输出路径（默认 iOS lite 资源路径 / full 输出到 build/ime）")
    parser.add_argument("--offline", action="store_true", help="只用缓存源文件，不联网")
    args = parser.parse_args()

    out = args.out
    if out is None:
        out = DEFAULT_OUT if args.tier == "lite" else REPO / "build" / "ime" / "full_dict.tsv"
    entries = build(args.tier, args.words, args.offline)
    write_dict(out, entries, args.tier)


if __name__ == "__main__":
    sys.exit(main())
