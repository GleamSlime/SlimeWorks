#!/usr/bin/env python3
"""合成素材自动化验收。

云端没有真实样本目录，因此这里先跑通：
- 合成 fixture 生成与 ffprobe 判定；
- 隔离副本、策略副本与来源只读保护；
- 候选参数校准、SSIM/PSNR/VMAF 能力探测与报告生成；
- PRD 中可纯逻辑验证的 5% / 删除策略 / 有效总数边界；
- 模板完整性，以及真实样本目录存在时的 dry-run 覆盖检查。

输出只给结论表；详细日志留在 `TMPDIR/slime_compression/accept/...`。
本脚本的结论是“测试基础设施可用”，不能当作 PRD 5.4 的真实样本验收证据。
"""

from __future__ import annotations

import contextlib
import io
import os
import shutil
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Callable

from . import calibration, fixtures, isolation, policy
from .common import (
    ToolError,
    default_tmp_root,
    ensure_dir,
    ffmpeg_encoders,
    ffmpeg_filters,
    git_state,
    human_size,
    load_json,
    now_iso,
    now_stamp,
    print_table,
    sha256_file,
    tool_version,
    write_json,
    write_text,
)
from .probe import ProbeError, classify, expect_media

TEMPLATES = Path(__file__).resolve().parents[1] / "templates"


@dataclass
class Check:
    section: str
    name: str
    status: str  # PASS / FAIL / SKIP
    detail: str = ""


class Recorder:
    def __init__(self) -> None:
        self.checks: list[Check] = []

    def add(self, section: str, name: str, status: str, detail: str = "") -> None:
        self.checks.append(Check(section, name, status, detail))
        print(f"[{status}] {section} / {name}" + (f" — {detail}" if detail else ""))

    def guard(self, section: str, name: str, action: Callable[[], str | None]) -> None:
        try:
            detail = action()
        except (ToolError, AssertionError, OSError) as error:
            self.add(section, name, "FAIL", str(error))
        else:
            self.add(section, name, "PASS", detail or "")

    def counts(self) -> dict[str, int]:
        return {
            "PASS": sum(1 for item in self.checks if item.status == "PASS"),
            "FAIL": sum(1 for item in self.checks if item.status == "FAIL"),
            "SKIP": sum(1 for item in self.checks if item.status == "SKIP"),
        }


def _silent_exit(action: Callable[[], None]) -> bool:
    """执行预期会 die() 的检查，吞掉 stderr，返回是否被拒绝。"""
    buffer = io.StringIO()
    try:
        with contextlib.redirect_stderr(buffer):
            action()
    except SystemExit:
        return True
    return False


def _env_checks(rec: Recorder) -> None:
    rec.guard("A 环境", "ffmpeg 可执行", lambda: tool_version("ffmpeg"))
    rec.guard("A 环境", "ffprobe 可执行", lambda: tool_version("ffprobe"))
    required = {"libx264", "aac", "libmp3lame", "flac", "mpeg2video", "ac3", "mjpeg", "srt"}
    encoders = ffmpeg_encoders()
    missing = sorted(required - encoders)
    rec.add(
        "A 环境",
        "必需编码器",
        "FAIL" if missing else "PASS",
        f"缺少 {missing}" if missing else "libx264/aac/mp3/flac/mpeg2/ac3/mjpeg/srt 均可用",
    )
    filters = ffmpeg_filters()
    rec.add(
        "A 环境",
        "画质指标滤镜",
        "SKIP" if "libvmaf" not in filters else "PASS",
        "libvmaf 不可用；SSIM/PSNR 可用，报告会明确写 —，不伪造 VMAF"
        if "libvmaf" not in filters
        else "libvmaf/ssim/psnr 可用",
    )


def _fixture_checks(rec: Recorder, out_dir: Path, groups: set[str], force: bool) -> dict[str, Any]:
    manifest = fixtures.generate(out_dir, groups, force=force)
    failures = manifest.get("failures") or []
    rec.add(
        "B fixture",
        "生成合成素材",
        "FAIL" if failures else "PASS",
        f"{len(manifest.get('fixtures') or [])} 个，失败 {len(failures)} 个" if failures else f"{len(manifest.get('fixtures') or [])} 个",
    )
    by_id = {entry["id"]: entry for entry in manifest.get("fixtures") or []}
    for fixture_id, entry in by_id.items():
        if entry.get("status") == "failed":
            rec.add("C 判定", fixture_id, "FAIL", str(entry.get("error", "")))
            continue
        path = out_dir / entry["path"]
        expected = entry.get("expect") or {}
        if expected.get("kind") == "symlink":
            rec.add(
                "C 判定",
                fixture_id,
                "PASS" if path.is_symlink() else "FAIL",
                "符号链接（扫描不得跟随）" if path.is_symlink() else "未生成符号链接",
            )
            continue
        try:
            info = classify(path)
            problems = expect_media(info, expected)
        except (ProbeError, OSError) as error:
            rec.add("C 判定", fixture_id, "FAIL", str(error))
            continue
        rec.add(
            "C 判定",
            fixture_id,
            "FAIL" if problems else "PASS",
            "；".join(problems) if problems else f"kind={info.kind}, {info.video_codecs or info.audio_codecs}",
        )
    return manifest


def _isolation_checks(rec: Recorder, work_dir: Path, fixture_dir: Path, manifest: dict[str, Any]) -> None:
    tmp = ensure_dir(work_dir / "isolation")
    source = ensure_dir(tmp / "fake-source")
    dest = tmp / "fake-dest"

    # 1) 安全边界：三种重叠都必须被拒绝。
    rec.add(
        "D 隔离",
        "拒绝 source == dest",
        "PASS" if _silent_exit(lambda: isolation.assert_isolated_roots(source, source)) else "FAIL",
    )
    rec.add(
        "D 隔离",
        "拒绝测试目录位于来源内",
        "PASS" if _silent_exit(lambda: isolation.assert_isolated_roots(source, source / "nested")) else "FAIL",
    )
    rec.add(
        "D 隔离",
        "拒绝来源位于测试目录内",
        "PASS" if _silent_exit(lambda: isolation.assert_isolated_roots(source, tmp)) else "FAIL",
    )

    # 2) 用真实 fixture 造一个小来源目录，执行完整复制与策略副本。
    source_entries = []
    nested = ensure_dir(source / "nested" / "sub")
    media = fixture_dir / "nested" / "sub" / "mp4_h264_720p_nested.mp4"
    audio = fixture_dir / "audio" / "m4a_cover_art.m4a"
    fake_ts = fixture_dir / "edge" / "typescript_fake.ts"
    image = fixture_dir / "edge" / "unrelated_image.jpg"
    for path in (media, audio, fake_ts, image):
        if not path.is_file():
            rec.add("D 隔离", "准备小来源目录", "FAIL", f"缺少 fixture：{path}")
            return
    shutil.copy2(media, nested / "a.mp4")
    shutil.copy2(audio, nested / "b.m4a")
    shutil.copy2(fake_ts, nested / "c.ts")
    shutil.copy2(image, nested / "d.jpg")
    source_entries.append(nested / "a.mp4")

    before = isolation.snapshot_tree(source)
    try:
        copy_manifest = isolation.prepare_copy(
            source,
            dest,
            load_json(isolation.SELECTION_CONFIG),
            budget_gib=1,
            max_files=5,
        )
    except (ToolError, OSError) as error:
        rec.add("D 隔离", "复制代表样本", "FAIL", str(error))
        return
    after = isolation.snapshot_tree(source)
    problems = isolation.compare_snapshot(before, after)
    rec.add(
        "D 隔离",
        "复制后来源未变化",
        "FAIL" if problems else "PASS",
        "；".join(problems) if problems else f"{before['file_count']} 个文件 / {human_size(before['total_size'])}",
    )
    copied = copy_manifest.get("entries") or []
    rec.add(
        "D 隔离",
        "复制候选与跳过判定",
        "PASS" if len(copied) >= 2 and any(item.get("kind") == "video" for item in copied) else "FAIL",
        f"复制 {len(copied)} 个，跳过 {len(copy_manifest.get('skipped') or [])} 个（含 .ts 源码/图片）",
    )
    if copied:
        first = copied[0]
        target = Path(copy_manifest["base_root"]) / first["relative_path"]
        rec.add(
            "D 隔离",
            "副本哈希可回读",
            "PASS" if target.is_file() and sha256_file(target) == first["sha256"] else "FAIL",
        )
    verify_problems = isolation.verify_manifest(copy_manifest)
    rec.add(
        "D 隔离",
        "base 副本哈希一致",
        "FAIL" if verify_problems else "PASS",
        "；".join(verify_problems) if verify_problems else "",
    )

    # 3) 五种策略各拿独立副本，且不能反过来改动 base。
    try:
        staged = isolation.stage_strategies(copy_manifest, tmp / "staged", max_files=2)
        strategy_count = len(staged.get("strategies") or {})
        rec.add(
            "D 隔离",
            "五种策略独立副本",
            "PASS" if strategy_count == 5 else "FAIL",
            f"{strategy_count} 个策略目录",
        )
        verify_problems = isolation.verify_manifest(copy_manifest)
        rec.add(
            "D 隔离",
            "策略副本未污染 base",
            "FAIL" if verify_problems else "PASS",
            "；".join(verify_problems) if verify_problems else "",
        )
    except (ToolError, OSError) as error:
        rec.add("D 隔离", "五种策略独立副本", "FAIL", str(error))

    # 4) dry-run 不能创建目标目录。
    dry_dest = tmp / "dry-run-dest"
    try:
        isolation.prepare_copy(
            source,
            dry_dest,
            load_json(isolation.SELECTION_CONFIG),
            budget_gib=1,
            max_files=5,
            dry_run=True,
        )
        rec.add(
            "D 隔离",
            "dry-run 不写目标目录",
            "PASS" if not dry_dest.exists() else "FAIL",
            "" if not dry_dest.exists() else f"意外创建 {dry_dest}",
        )
    except (ToolError, OSError) as error:
        rec.add("D 隔离", "dry-run 不写目标目录", "FAIL", str(error))


def _calibration_checks(rec: Recorder, work_dir: Path, fixture_dir: Path) -> None:
    paths = [
        fixture_dir / "nested" / "sub" / "mp4_h264_720p_nested.mp4",
        fixture_dir / "video" / "mkv_h264_ac3_multi.mkv",
        fixture_dir / "audio" / "mp3_320.mp3",
    ]
    missing = [str(path) for path in paths if not path.is_file()]
    if missing:
        rec.add("E 校准", "校准输入齐全", "FAIL", f"缺少 {missing}")
        return
    try:
        inputs = calibration.load_inputs([str(path) for path in paths], None, limit=None, max_duration=None)
        config = calibration.load_config()
        result = calibration.calibrate(
            inputs,
            config,
            work_dir / "calibration",
            preset_ids={"quality", "speed"},
            timeout=600,
            hash_source=True,
        )
    except (ToolError, OSError) as error:
        rec.add("E 校准", "候选参数矩阵", "FAIL", str(error))
        return
    rec.add(
        "E 校准",
        "候选参数矩阵",
        "PASS" if result["jobs"] > 0 and result["failed"] == 0 else "FAIL",
        f"{result['jobs']} 个任务，失败 {result['failed']} 个",
    )
    report = Path(result["report"])
    text = report.read_text(encoding="utf-8") if report.exists() else ""
    rec.add(
        "E 校准",
        "校准报告生成",
        "PASS" if report.is_file() and "{{" not in text else "FAIL",
        str(report),
    )
    rec.add(
        "E 校准",
        "来源哈希未变化",
        "FAIL" if result["source_problems"] else "PASS",
        "；".join(result["source_problems"]) if result["source_problems"] else "",
    )
    payload = load_json(Path(result["results"]))
    records = payload.get("results") or []
    video_records = [
        item for item in records if item.get("status") == "ok" and item.get("output_video_bitrate")
    ]
    ssim_ok = any(item.get("ssim") is not None for item in video_records)
    rec.add(
        "E 校准",
        "视频输出可探测且指标可用",
        "PASS" if video_records and ssim_ok else "FAIL",
        f"{len(video_records)} 个视频输出，SSIM {'有' if ssim_ok else '缺失'}",
    )
    mp3_quality = next(
        (item for item in records if item["input"].endswith("mp3_320.mp3") and item["preset"] == "quality"),
        None,
    )
    rec.add(
        "E 校准",
        "有损音频不被二次编码",
        "PASS" if mp3_quality and mp3_quality.get("audio_codec") == "copy" else "FAIL",
        "MP3 质量优先走音频流复制" if mp3_quality else "缺少 MP3 质量优先任务",
    )
    filters = ffmpeg_filters()
    if "libvmaf" in filters:
        vmaf_ok = any(item.get("vmaf") is not None for item in video_records)
        rec.add("E 校准", "VMAF 指标", "PASS" if vmaf_ok else "FAIL", "libvmaf 可用但未产出 VMAF")
    else:
        rec.add("E 校准", "VMAF 指标", "SKIP", "本机 FFmpeg 无 libvmaf，报告保留 —")


def _preset_matrix_checks(rec: Recorder, work_dir: Path, fixture_dir: Path) -> None:
    """四预设同副本矩阵：覆盖 HDR/10-bit、多声道、多格式与音画时长。"""
    paths = [
        fixture_dir / "nested" / "sub" / "mp4_h264_720p_nested.mp4",
        fixture_dir / "video" / "mkv_h264_ac3_multi.mkv",
        fixture_dir / "video" / "avi_mpeg2_mp3.avi",
        fixture_dir / "video" / "ts_h264_aac.ts",
        fixture_dir / "video" / "mkv_hdr10.mkv",
        fixture_dir / "audio" / "mp3_320.mp3",
        fixture_dir / "audio" / "m4a_aac.m4a",
        fixture_dir / "audio" / "flac_lossless.flac",
        fixture_dir / "audio" / "wav_pcm_51.wav",
    ]
    missing = [str(path) for path in paths if not path.is_file()]
    if missing:
        rec.add("I 预设矩阵", "矩阵输入齐全", "FAIL", f"缺少 {missing}")
        return
    try:
        inputs = calibration.load_inputs([str(path) for path in paths], None, limit=None, max_duration=None)
        config = calibration.load_config()
        result = calibration.calibrate(
            inputs,
            config,
            work_dir / "preset-matrix",
            preset_ids={"quality", "speed", "small", "audio-quality"},
            timeout=900,
            hash_source=True,
        )
    except (ToolError, OSError) as error:
        rec.add("I 预设矩阵", "四预设矩阵执行", "FAIL", str(error))
        return
    payload = load_json(Path(result["results"]))
    records = payload.get("results") or []
    presets_seen = {item["preset"] for item in records if item.get("status") == "ok"}
    rec.add(
        "I 预设矩阵",
        "四预设同副本矩阵",
        "PASS"
        if result["jobs"] > 0
        and result["failed"] == 0
        and presets_seen == {"quality", "speed", "small", "audio-quality"}
        else "FAIL",
        f"{result['jobs']} 个任务，失败 {result['failed']} 个，预设 {sorted(presets_seen)}",
    )
    rec.add(
        "I 预设矩阵",
        "来源哈希未变化",
        "FAIL" if result["source_problems"] else "PASS",
        "；".join(result["source_problems"]) if result["source_problems"] else "",
    )

    def ok_records(name: str) -> list[dict[str, Any]]:
        return [item for item in records if Path(item["input"]).name == name and item.get("status") == "ok"]

    hdr_ok = True
    hdr_outputs = []
    for item in ok_records("mkv_hdr10.mkv"):
        probe = item.get("output_probe") or {}
        hdr_outputs.append((item["preset"], probe.get("pix_fmt"), probe.get("hdr")))
        if not probe.get("hdr") or "10" not in str(probe.get("pix_fmt", "")):
            hdr_ok = False
    rec.add(
        "I 预设矩阵",
        "HDR/10-bit 保持",
        "PASS" if hdr_ok and hdr_outputs else "FAIL",
        str(hdr_outputs),
    )
    wav_ok = True
    wav_outputs = []
    for item in ok_records("wav_pcm_51.wav"):
        probe = item.get("output_probe") or {}
        channels = probe.get("channels") or []
        wav_outputs.append((item["preset"], channels))
        if not channels or min(channels) < 6:
            wav_ok = False
    rec.add(
        "I 预设矩阵",
        "多声道保持",
        "PASS" if wav_ok and wav_outputs else "FAIL",
        str(wav_outputs),
    )

    drift = []
    for item in records:
        if item.get("status") != "ok":
            continue
        probe = item.get("output_probe") or {}
        if probe.get("has_video") and probe.get("has_audio"):
            delta = abs(float(item.get("output_duration") or 0) - float(item.get("source_duration") or 0))
            if delta > 0.5:
                drift.append(f"{Path(item['input']).name}/{item['preset']}={delta:.2f}s")
    rec.add(
        "I 预设矩阵",
        "音画时长同步",
        "PASS" if not drift else "FAIL",
        "；".join(drift) if drift else "视频输出音画时长差均 ≤ 0.5s",
    )

    video_records = [item for item in records if (item.get("output_probe") or {}).get("has_video")]
    ssim_ok = video_records and all(item.get("ssim") is not None for item in video_records)
    rec.add(
        "I 预设矩阵",
        "SSIM 指标完整",
        "PASS" if ssim_ok else "FAIL",
        f"{len(video_records)} 个视频输出均产出 SSIM" if ssim_ok else "存在缺失 SSIM 的视频输出",
    )
    filters = ffmpeg_filters()
    if "libvmaf" in filters:
        vmaf_ok = video_records and all(item.get("vmaf") is not None for item in video_records)
        rec.add("I 预设矩阵", "VMAF 指标", "PASS" if vmaf_ok else "FAIL", f"{len(video_records)} 个视频输出")
    else:
        rec.add("I 预设矩阵", "VMAF 指标", "SKIP", "本机 FFmpeg 无 libvmaf，报告保留 —")

    suffixes = {Path(item["input"]).suffix.lower() for item in records if item.get("status") == "ok"}
    needed = {".mp4", ".mkv", ".avi", ".ts", ".mp3", ".m4a", ".flac", ".wav"}
    rec.add(
        "I 预设矩阵",
        "格式覆盖",
        "PASS" if needed.issubset(suffixes) else "FAIL",
        f"覆盖 {sorted(suffixes)}" if needed.issubset(suffixes) else f"缺少 {sorted(needed - suffixes)}",
    )


def _policy_checks(rec: Recorder) -> None:
    rec.add(
        "F 语义",
        "节省率 5% 边界",
        "PASS"
        if policy.savings_pct(100, 95) == 5.0
        and not policy.delete_decision("over5", 100, 95, verified=True)["delete"]
        and policy.delete_decision("over5", 100, 94, verified=True)["delete"]
        else "FAIL",
    )
    rec.add(
        "F 语义",
        "输出变大保留源文件",
        "PASS"
        if not policy.delete_decision("delete", 100, 100, verified=True)["delete"]
        and not policy.delete_decision("over5", 100, 120, verified=True)["delete"]
        else "FAIL",
    )
    rec.add(
        "F 语义",
        "五种策略默认行为",
        "PASS"
        if not policy.delete_decision("keep", 100, 50, verified=True)["delete"]
        and policy.delete_decision("delete", 100, 50, verified=True)["delete"]
        and policy.delete_decision("confirm", 100, 50, verified=True)["pending_confirmation"]
        and not policy.delete_decision("trash", 100, 50, verified=True, trash_available=False)["delete"]
        and policy.delete_decision("trash", 100, 50, verified=True)["trash"]
        else "FAIL",
    )
    rec.add(
        "F 语义",
        "未校验不删除/不改名",
        "PASS"
        if not policy.delete_decision("delete", 100, 50, verified=False)["delete"]
        and not policy.delete_decision("delete", 100, 50, verified=False)["restore_name"]
        else "FAIL",
    )
    totals = policy.effective_total(["completed", "cancelled", "running"])
    rec.add(
        "F 语义",
        "取消任务从有效总数移除",
        "PASS"
        if totals == {"total": 3, "effective": 2, "processed": 1, "active": 1, "cancelled": 1}
        else "FAIL",
        str(totals),
    )


def _template_checks(rec: Recorder) -> None:
    evidence = TEMPLATES / "acceptance-evidence.md"
    checklist = TEMPLATES / "real-sample-checklist.md"
    calibration_template = TEMPLATES / "calibration-report.md"
    evidence_text = evidence.read_text(encoding="utf-8") if evidence.exists() else ""
    checklist_text = checklist.read_text(encoding="utf-8") if checklist.exists() else ""
    calibration_text = calibration_template.read_text(encoding="utf-8") if calibration_template.exists() else ""
    rec.add(
        "G 模板",
        "§5.4 证据回填模板",
        "PASS"
        if evidence.is_file() and "5.4" in evidence_text and "未验证" in evidence_text and "真实证据" in evidence_text
        else "FAIL",
        str(evidence),
    )
    rec.add(
        "G 模板",
        "真实样本清单",
        "PASS"
        if checklist.is_file() and "SLIME_MEDIA_SAMPLE_ROOT" in checklist_text and "五种" in checklist_text
        else "FAIL",
        str(checklist),
    )
    rec.add(
        "G 模板",
        "校准报告模板占位符",
        "PASS"
        if calibration_template.is_file()
        and all(key in calibration_text for key in ("{{SUMMARY_TABLE}}", "{{DETAIL_TABLE}}", "{{NOTES}}"))
        else "FAIL",
        str(calibration_template),
    )


def _real_sample_check(rec: Recorder, work_dir: Path) -> None:
    raw = os.environ.get("SLIME_MEDIA_SAMPLE_ROOT", "").strip()
    if not raw:
        rec.add("H 真实样本", "真实样本目录", "SKIP", "未设置 SLIME_MEDIA_SAMPLE_ROOT；云端仅跑合成素材")
        return
    source = Path(os.path.expandvars(os.path.expanduser(raw))).resolve()
    if not source.is_dir():
        rec.add("H 真实样本", "真实样本目录", "FAIL", f"目录不存在：{source}")
        return
    before = isolation.snapshot_tree(source)
    try:
        config = load_json(isolation.SELECTION_CONFIG)
        result = isolation.prepare_copy(
            source,
            work_dir / "real-dry-run",
            config,
            dry_run=True,
        )
    except (ToolError, OSError) as error:
        rec.add("H 真实样本", "真实样本 dry-run", "FAIL", str(error))
        return
    after = isolation.snapshot_tree(source)
    problems = isolation.compare_snapshot(before, after)
    selected = result.get("selected") or []
    unmet = result.get("unmet") or []
    rec.add(
        "H 真实样本",
        "真实样本 dry-run",
        "PASS" if selected and not problems else "FAIL",
        f"选中 {len(selected)} 个，覆盖缺口 {unmet or '无'}，来源变化 {problems or '无'}",
    )


def run_acceptance(
    work_dir: Path | None = None,
    *,
    groups: set[str] | None = None,
    force_fixtures: bool = False,
    keep: bool = False,
) -> dict[str, Any]:
    groups = groups or {"core", "extended"}
    stamp = now_stamp()
    work_dir = ensure_dir(work_dir or (default_tmp_root() / "accept" / stamp))
    fixture_dir = work_dir / "fixtures"

    rec = Recorder()
    print("=" * 72)
    print("自适应压缩合成素材验收（测试基础设施，不是真实样本验收）")
    print(f"工作目录：{work_dir}")
    print("=" * 72)

    _env_checks(rec)
    manifest = _fixture_checks(rec, fixture_dir, groups, force_fixtures)
    _isolation_checks(rec, work_dir, fixture_dir, manifest)
    _calibration_checks(rec, work_dir, fixture_dir)
    _preset_matrix_checks(rec, work_dir, fixture_dir)
    _policy_checks(rec)
    _template_checks(rec)
    _real_sample_check(rec, work_dir)

    counts = rec.counts()
    print("=" * 72)
    print_table(
        [(item.section, item.name, item.status, item.detail) for item in rec.checks],
        ["小节", "检查项", "状态", "说明"],
    )
    print("=" * 72)
    print(f"PASS={counts['PASS']} FAIL={counts['FAIL']} SKIP={counts['SKIP']}；产物：{work_dir}")

    summary = {
        "schema": 1,
        "created_at": now_iso(),
        "git": git_state(),
        "ffmpeg": tool_version("ffmpeg"),
        "note": "合成素材管线冒烟；不得当作 PRD 5.4 真实样本验收证据",
        "work_dir": str(work_dir),
        "counts": counts,
        "checks": [item.__dict__ for item in rec.checks],
    }
    write_json(work_dir / "acceptance-summary.json", summary)
    lines = [
        "# 自适应压缩合成素材验收摘要",
        "",
        "> 本摘要只证明测试基础设施在合成素材上跑通，不能替代 PRD 5.4 的真实样本/真机验收。",
        "",
        f"- 时间：{summary['created_at']}",
        f"- 提交：{summary['git']['commit']}",
        f"- FFmpeg：{summary['ffmpeg']}",
        f"- 结果：PASS={counts['PASS']}，FAIL={counts['FAIL']}，SKIP={counts['SKIP']}",
        f"- 工作目录：{work_dir}",
        "",
        "| 小节 | 检查项 | 状态 | 说明 |",
        "|---|---|---|---|",
    ]
    for item in rec.checks:
        detail = item.detail.replace("|", "\\|")
        lines.append(f"| {item.section} | {item.name} | {item.status} | {detail} |")
    write_text(work_dir / "acceptance-summary.md", "\n".join(lines) + "\n")

    if not keep:
        # 只清理临时中间文件，保留报告与日志；合成媒体可复现，删除大文件节省空间。
        for directory in (fixture_dir / ".tmp", work_dir / "calibration" / "outputs"):
            if directory.exists():
                shutil.rmtree(directory, ignore_errors=True)
    return summary
