#!/usr/bin/env python3
"""iOS 构建路径的 Manga 编译期密钥注入契约测试。"""

from __future__ import annotations

from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[2]
RELEASE = (ROOT / ".github/workflows/release.yml").read_text(encoding="utf-8")
OTA_HOST = (ROOT / ".github/workflows/ota-host.yml").read_text(encoding="utf-8")
SIGNATURE = (ROOT / "rust/manga_module/src/signature.rs").read_text(encoding="utf-8")


class IosMangaEnvTest(unittest.TestCase):
    def test_signature_reads_compile_time_env_without_fallback(self) -> None:
        self.assertIn('env!("MANGA_API_KEY")', SIGNATURE)
        self.assertIn('env!("MANGA_SIGN_KEY")', SIGNATURE)
        self.assertNotIn("option_env!", SIGNATURE)

    def test_release_workflow_injects_keys_for_ios_archive(self) -> None:
        header = RELEASE.split("\njobs:", 1)[0]
        self.assertIn("MANGA_API_KEY: ${{ secrets.PICACG_API_KEY }}", header)
        self.assertIn("MANGA_SIGN_KEY: ${{ secrets.PICACG_SIGN_KEY }}", header)
        self.assertIn('test -n "$MANGA_API_KEY"', RELEASE)
        self.assertIn('test -n "$MANGA_SIGN_KEY"', RELEASE)
        # 常规 iOS archive 通过 xcodebuild 触发 cargokit，依赖进程环境而不是 Generated.xcconfig
        self.assertIn("xcodebuild archive", RELEASE)

    def test_ota_host_workflow_injects_and_validates_keys(self) -> None:
        self.assertIn("MANGA_API_KEY: ${{ secrets.PICACG_API_KEY }}", OTA_HOST)
        self.assertIn("MANGA_SIGN_KEY: ${{ secrets.PICACG_SIGN_KEY }}", OTA_HOST)
        self.assertIn('test -n "$MANGA_API_KEY"', OTA_HOST)
        self.assertIn('test -n "$MANGA_SIGN_KEY"', OTA_HOST)
        self.assertIn("flutter_patcher build ios", OTA_HOST)


if __name__ == "__main__":
    unittest.main()
