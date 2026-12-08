#!/usr/bin/env python3
"""watch_actions.sh 的终态判定与失败摘要回归测试。"""

import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]
WATCH = ROOT / "scripts" / "watch_actions.sh"

FAKE_GH = r'''#!/usr/bin/env python3
import json
import os
import sys

args = sys.argv[1:]
scenario = os.environ["FAKE_GH_SCENARIO"]
run_id = "9001"
sha = "abc123"


def emit_run(with_jobs):
    if scenario == "malformed-jobs" and with_jobs:
        print("{not-json")
        return
    if scenario == "success":
        conclusion = "success"
        jobs = [
            {"databaseId": 40, "name": "test", "status": "completed", "conclusion": "success", "steps": []},
            {"databaseId": 41, "name": "ota-auto-publish", "status": "completed", "conclusion": "skipped", "steps": []},
        ]
    elif scenario == "run-success-with-cancelled-job":
        conclusion = "success"
        jobs = [
            {"databaseId": 42, "name": "build-ios", "status": "completed", "conclusion": "cancelled", "steps": []},
        ]
    elif scenario == "malformed-jobs":
        conclusion = "success"
        jobs = []
    else:
        conclusion = "failure"
        jobs = [
            {"databaseId": 40, "name": "test", "status": "completed", "conclusion": "success", "steps": []},
            {"databaseId": 42, "name": "build-ios", "status": "completed", "conclusion": "cancelled", "steps": []},
        ]
    if with_jobs:
        print(json.dumps({
            "status": "completed",
            "conclusion": conclusion,
            "headSha": sha,
            "url": "https://example.test/run/9001",
            "jobs": jobs,
        }))
    else:
        print("\t".join(["completed", conclusion, sha, "https://example.test/run/9001"]))


if args[:2] == ["run", "list"]:
    print(f"{run_id}\t{sha}")
elif args[:2] == ["run", "view"] and "--job" in args:
    print("log not found", file=sys.stderr)
    sys.exit(1)
elif args[:2] == ["run", "view"]:
    json_fields = ""
    if "--json" in args:
        json_fields = args[args.index("--json") + 1]
    emit_run("jobs" in json_fields.split(","))
elif args[:2] == ["repo", "view"]:
    print("owner/repo")
elif args[:1] == ["api"]:
    endpoint = args[1]
    if endpoint.endswith("/annotations"):
        print("The job was not acquired by Runner of type hosted even after multiple attempts")
    # job 详情查询没有 steps，保持空输出。
else:
    print("unexpected gh args: " + " ".join(args), file=sys.stderr)
    sys.exit(2)
'''


class WatchActionsTest(unittest.TestCase):
    def run_watch(self, scenario):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        root = Path(temp.name)
        bin_dir = root / "bin"
        bin_dir.mkdir()
        gh = bin_dir / "gh"
        gh.write_text(FAKE_GH, encoding="utf-8")
        gh.chmod(0o755)

        env = os.environ.copy()
        env["PATH"] = f"{bin_dir}:{env['PATH']}"
        env["TMPDIR"] = str(root / "tmp")
        env["FAKE_GH_SCENARIO"] = scenario
        (root / "tmp").mkdir()

        result = subprocess.run(
            ["bash", str(WATCH), "--run-id", "9001", "--interval", "10"],
            cwd=ROOT,
            env=env,
            text=True,
            capture_output=True,
            timeout=30,
            check=False,
        )
        log_dir = None
        for line in result.stdout.splitlines():
            if line.startswith("LOG_DIR="):
                log_dir = Path(line.split("=", 1)[1])
                break
        return result, log_dir

    def test_cancelled_job_is_listed_with_check_annotation(self):
        result, log_dir = self.run_watch("cancelled-with-annotation")
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn("- build-ios: completed/cancelled", result.stdout)
        self.assertIn("异常 job 摘要：build-ios", result.stdout)
        self.assertIn("conclusion=cancelled", result.stdout)
        self.assertIn("not acquired by Runner", result.stdout)
        failed = (log_dir / "failed-jobs.tsv").read_text(encoding="utf-8")
        self.assertIn("42\tbuild-ios", failed)

    def test_run_success_cannot_hide_cancelled_job(self):
        result, log_dir = self.run_watch("run-success-with-cancelled-job")
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn("ACTIONS_RESULT=failure", result.stdout)
        self.assertIn("ACTIONS_CONCLUSION=success", result.stdout)
        failed = (log_dir / "failed-jobs.tsv").read_text(encoding="utf-8")
        self.assertIn("42\tbuild-ios", failed)

    def test_unreadable_job_details_are_query_error_not_success(self):
        result, _ = self.run_watch("malformed-jobs")
        self.assertEqual(result.returncode, 2, result.stdout + result.stderr)
        self.assertIn("ACTIONS_RESULT=query_error", result.stdout)

    def test_success_with_skipped_optional_job_still_passes(self):
        result, log_dir = self.run_watch("success")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("ACTIONS_RESULT=success", result.stdout)
        failed = (log_dir / "failed-jobs.tsv").read_text(encoding="utf-8")
        self.assertEqual("", failed)


if __name__ == "__main__":
    unittest.main(verbosity=2)
