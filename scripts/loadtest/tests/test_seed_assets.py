#!/usr/bin/env python3
"""seed 模块样本资产生成回归测试。"""

from __future__ import annotations

from pathlib import Path
import sys
import tempfile
import unittest
import wave

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import seed_100k  # noqa: E402


class SeedAssetTests(unittest.TestCase):
    def test_generate_module_assets_creates_valid_samples(self) -> None:
        with tempfile.TemporaryDirectory(prefix="slime-seed-assets-") as temp:
            root = Path(temp)
            cover = root / "cover.png"
            cover.write_bytes(b"\x89PNG\r\n\x1a\nfake-cover")
            assets = seed_100k.generate_module_assets(root, [cover])
            for key in (
                "audio_path",
                "music_dir",
                "cue_path",
                "compression_dir",
                "markdown_image",
            ):
                path = Path(assets[key])
                self.assertTrue(path.is_absolute())
                self.assertTrue(path.exists(), f"{key} 不存在: {path}")
            self.assertTrue(assets["audio_path"].endswith(".wav"))
            self.assertTrue(assets["cue_path"].endswith(".cue"))
            self.assertIn("TRACK 01 AUDIO", Path(assets["cue_path"]).read_text(encoding="utf-8"))
            music_files = sorted(Path(assets["music_dir"]).glob("song_*.wav"))
            self.assertEqual(len(music_files), 10)
            compression_files = sorted(Path(assets["compression_dir"]).glob("clip_*.wav"))
            self.assertEqual(len(compression_files), 12)
            with wave.open(assets["audio_path"], "rb") as handle:
                self.assertEqual(handle.getnchannels(), 1)
                self.assertGreater(handle.getnframes(), 0)


if __name__ == "__main__":
    unittest.main()
