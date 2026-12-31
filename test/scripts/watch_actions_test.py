#!/usr/bin/env python3
"""watch_actions.sh 的持续跟随、终态判定与失败摘要回归测试。"""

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
sha = "abc1234def456"
if scenario == "short-sha-latest-run" and "--commit" in args:
    # gh run list --commit 不接受短 SHA；分支最新 run 实际属于该提交。
    sys.exit(0)
if scenario == "follow-short-sha-current-run":
    if args[:2] == ["run", "list"] and "--commit" in args:
        sys.exit(0)
if scenario == "follow-success-then-failure" and args[:2] == ["run", "view"]:
    for arg in args[2:]:
        if arg.isdigit():
            run_id = arg
            sha = "abc1234" if run_id == "9001" else "def456"
            break


def rerun_count():
    path = os.path.join(os.environ["TMPDIR"], "rerun-count")
    if not os.path.exists(path):
        return 0
    return int(open(path, encoding="utf-8").read() or "0")


def emit_run(with_jobs):
    if scenario == "malformed-jobs" and with_jobs:
        print("{not-json")
        return
    if scenario in {"success", "short-sha-latest-run"} or (
        scenario == "follow-success-then-failure" and run_id == "9001"
    ) or (
        scenario in {"capacity-auto-rerun", "capacity-four-cancelled", "hdiutil-busy-rerun", "apt-mirror-slow-rerun"}
        and rerun_count() >= 1
    ):
        conclusion = "success"
        jobs = [
            {"databaseId": 40, "name": "test", "status": "completed", "conclusion": "success", "steps": []},
            {"databaseId": 41, "name": "ota-auto-publish", "status": "completed", "conclusion": "skipped", "steps": []},
        ]
    elif scenario == "capacity-four-cancelled":
        conclusion = "failure"
        jobs = [
            {"databaseId": 40, "name": "test", "status": "completed", "conclusion": "success", "steps": []},
            {"databaseId": 42, "name": "build-headless-macos", "status": "completed", "conclusion": "cancelled", "steps": []},
            {"databaseId": 43, "name": "build-ios", "status": "completed", "conclusion": "cancelled", "steps": []},
            {"databaseId": 44, "name": "build-client-macos", "status": "completed", "conclusion": "cancelled", "steps": []},
            {"databaseId": 45, "name": "build-embedded-macos", "status": "completed", "conclusion": "cancelled", "steps": []},
        ]
    elif scenario == "hdiutil-busy-rerun":
        conclusion = "failure"
        jobs = [
            {"databaseId": 40, "name": "test", "status": "completed", "conclusion": "success", "steps": []},
            {"databaseId": 43, "name": "build-client-macos", "status": "completed", "conclusion": "failure", "steps": []},
        ]
    elif scenario == "apt-mirror-slow-rerun":
        conclusion = "failure"
        jobs = [
            {"databaseId": 40, "name": "test", "status": "completed", "conclusion": "success", "steps": []},
            {"databaseId": 46, "name": "build-headless-linux", "status": "completed", "conclusion": "failure", "steps": []},
        ]
    elif scenario == "hdiutil-warning-plus-code-failure":
        conclusion = "failure"
        jobs = [
            {"databaseId": 44, "name": "test", "status": "completed", "conclusion": "failure", "steps": []},
        ]
    elif scenario == "hdiutil-plus-code-failure":
        conclusion = "failure"
        jobs = [
            {"databaseId": 43, "name": "build-client-macos", "status": "completed", "conclusion": "failure", "steps": []},
            {"databaseId": 44, "name": "test", "status": "completed", "conclusion": "failure", "steps": []},
        ]
    elif scenario == "real-failure":
        conclusion = "failure"
        jobs = [
            {"databaseId": 40, "name": "test", "status": "completed", "conclusion": "success", "steps": []},
            {"databaseId": 42, "name": "build-ios", "status": "completed", "conclusion": "failure", "steps": []},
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
    if scenario == "follow-idle-query-error":
        if "--commit" in args:
            # 模拟指定 SHA 的 run 尚未创建；后续分支最新 run 查询持续失败。
            sys.exit(0)
        print("network unavailable", file=sys.stderr)
        sys.exit(1)
    if scenario == "follow-success-then-failure":
        state_file = os.path.join(os.environ["TMPDIR"], "follow-list-count")
        count = 0
        if os.path.exists(state_file):
            count = int(open(state_file, encoding="utf-8").read())
        count += 1
        with open(state_file, "w", encoding="utf-8") as f:
            f.write(str(count))
        # 首次终态核对仍只有当前 run；下一次轮询出现新失败 run。
        if count <= 1:
            print("9001\tabc1234")
        else:
            print("9002\tdef456")
    else:
        print(f"{run_id}\t{sha}")
elif args[:2] == ["run", "view"] and "--job" in args:
    job_id = args[args.index("--job") + 1]
    if scenario == "apt-mirror-slow-rerun" and job_id == "46":
        print("2026-12-30T14:02:02Z\t安装构建依赖\t2026-12-30 14:02:02 +0000\tGet:5 http://azure.archive.ubuntu.com/ubuntu resolute/main amd64v3 cmake amd64 4.2.3-2ubuntu2 [14.1 MB]")
        print("2026-12-30T14:06:16Z\t安装构建依赖\t2026-12-30 14:06:16 +0000\t##[error]apt 依赖安装连续 3 次失败，请检查 Ubuntu 镜像连通性")
        sys.exit(0)
    if scenario == "hdiutil-busy-rerun" and job_id == "43":
        print("2026-12-30T06:10:00Z\tSign client\t2026-12-30 06:10:00 +0000\thdiutil: create failed - Resource busy")
        sys.exit(0)
    if scenario == "hdiutil-plus-code-failure" and job_id == "43":
        print("2026-12-30T06:10:00Z\tSign client\t2026-12-30 06:10:00 +0000\thdiutil: create failed - Resource busy")
        sys.exit(0)
    if scenario == "hdiutil-plus-code-failure" and job_id == "44":
        print("2026-12-30T06:10:00Z\tRun tests\t2026-12-30 06:10:00 +0000\tExpected: true, Actual: false")
        sys.exit(0)
    if scenario == "hdiutil-warning-plus-code-failure" and job_id == "44":
        print("2026-12-30T12:23:58Z\t轻量静态守卫\t⚠️ hdiutil attach 失败（第 1/5 次），稍后重试：hdiutil: attach failed - Resource temporarily unavailable")
        print("2026-12-30T12:23:58Z\t轻量静态守卫\t##[error]新文件 lib/core/services/ime_service.dart 为 1140 行，超过目标 800；请先拆分")
        sys.exit(0)
    print("log not found", file=sys.stderr)
    sys.exit(1)
elif args[:2] == ["run", "rerun"]:
    path = os.path.join(os.environ["TMPDIR"], "rerun-count")
    count = rerun_count() + 1
    with open(path, "w", encoding="utf-8") as f:
        f.write(str(count))
    print("rerun requested: " + " ".join(args))
elif args[:2] == ["run", "view"]:
    json_fields = ""
    if "--json" in args:
        json_fields = args[args.index("--json") + 1]
    emit_run("jobs" in json_fields.split(","))
elif args[:2] == ["repo", "view"]:
    print("owner/repo")
elif args[:1] == ["api"]:
    endpoint = args[1]
    if "/commits/" in endpoint:
        print("abc1234def456")
    elif endpoint.endswith("/annotations"):
        if scenario == "real-failure":
            print("Process completed with exit code 1.")
        else:
            print("The job was not acquired by Runner of type hosted even after multiple attempts")
    # job 详情查询没有 steps，保持空输出。
else:
    print("unexpected gh args: " + " ".join(args), file=sys.stderr)
    sys.exit(2)
'''


class WatchActionsTest(unittest.TestCase):
    def run_watch(self, scenario, extra_args=("--once",)):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        root = Path(temp.name)
        bin_dir = root / "bin"
        bin_dir.mkdir()
        gh = bin_dir / "gh"
        gh.write_text(FAKE_GH, encoding="utf-8")
        gh.chmod(0o755)
        sleep_bin = bin_dir / "sleep"
        sleep_bin.write_text("#!/bin/sh\nexit 0\n", encoding="utf-8")
        sleep_bin.chmod(0o755)

        env = os.environ.copy()
        env["PATH"] = f"{bin_dir}:{env['PATH']}"
        env["TMPDIR"] = str(root / "tmp")
        env["FAKE_GH_SCENARIO"] = scenario
        (root / "tmp").mkdir()

        result = subprocess.run(
            [
                "bash", str(WATCH), "--run-id", "9001",
                "--interval", "10", *extra_args,
            ],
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

    def rerun_count(self, log_dir):
        path = log_dir.parent.parent / "rerun-count"
        if not path.exists():
            return 0
        return int(path.read_text(encoding="utf-8") or "0")

    def test_short_sha_falls_back_to_matching_latest_run_in_once_mode(self):
        result, _ = self.run_watch(
            "short-sha-latest-run",
            extra_args=("--once", "--run-id", "", "--sha", "abc1234"),
        )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("ACTIONS_RUN_ID=9001", result.stdout)
        self.assertIn("ACTIONS_RESULT=success", result.stdout)

    def test_follow_short_sha_does_not_ignore_current_run(self):
        result, _ = self.run_watch(
            "follow-short-sha-current-run",
            extra_args=("--follow", "--run-id", "", "--sha", "abc1234"),
        )
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertNotIn("发现更新的 run=9001", result.stdout)
        self.assertIn("ACTIONS_RUN_ID=9001", result.stdout)
        self.assertIn("ACTIONS_RESULT=failure", result.stdout)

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

    def test_follow_reports_failure_from_new_run_after_success(self):
        result, _ = self.run_watch(
            "follow-success-then-failure",
            extra_args=("--interval", "10"),
        )
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn("ACTIONS_RUN_ID=9002", result.stdout)
        self.assertIn("ACTIONS_SHA=def456", result.stdout)
        self.assertIn("ACTIONS_CONCLUSION=failure", result.stdout)

    def test_follow_idle_query_errors_exit_to_notify_agent(self):
        result, _ = self.run_watch(
            "follow-idle-query-error",
            extra_args=(
                "--follow", "--run-id", "", "--sha", "pending",
                "--interval", "10",
            ),
        )
        self.assertEqual(result.returncode, 2, result.stdout + result.stderr)
        self.assertIn("等待新 run 时查询失败 10/10", result.stdout)
        self.assertIn("ACTIONS_RESULT=query_error", result.stdout)

    def test_success_with_skipped_optional_job_still_passes(self):
        result, log_dir = self.run_watch("success")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("ACTIONS_RESULT=success", result.stdout)
        failed = (log_dir / "failed-jobs.tsv").read_text(encoding="utf-8")
        self.assertEqual("", failed)

    def test_capacity_cancelled_jobs_are_auto_rerun_until_success(self):
        result, log_dir = self.run_watch(
            "capacity-auto-rerun",
            extra_args=("--once", "--auto-rerun", "--rerun-delay", "10"),
        )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("自动重跑", result.stdout)
        self.assertIn("ACTIONS_RERUN=triggered", result.stdout)
        self.assertIn("ACTIONS_RESULT=success", result.stdout)
        self.assertEqual(self.rerun_count(log_dir), 1)

    def test_fourth_capacity_cancelled_job_still_auto_reruns(self):
        result, log_dir = self.run_watch(
            "capacity-four-cancelled",
            extra_args=("--once", "--auto-rerun", "--rerun-delay", "10"),
        )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.rerun_count(log_dir), 1)
        self.assertIn("ACTIONS_RERUN=triggered", result.stdout)
        self.assertIn("ACTIONS_RERUN_REASON=transient_infra", result.stdout)

    def test_capacity_auto_rerun_stops_at_max_reruns(self):
        result, log_dir = self.run_watch(
            "capacity-rerun-limit",
            extra_args=(
                "--once", "--auto-rerun", "--rerun-delay", "10",
                "--max-reruns", "2",
            ),
        )
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn("已达到自动重跑上限 2 次", result.stdout)
        self.assertIn("ACTIONS_RESULT=failure", result.stdout)
        self.assertEqual(self.rerun_count(log_dir), 2)

    def test_hdiutil_resource_busy_failure_is_auto_rerun(self):
        result, log_dir = self.run_watch(
            "hdiutil-busy-rerun",
            extra_args=("--once", "--auto-rerun", "--rerun-delay", "10"),
        )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("非代码基础设施失败", result.stdout)
        self.assertIn("ACTIONS_RERUN=triggered", result.stdout)
        self.assertIn("ACTIONS_RERUN_REASON=transient_infra", result.stdout)
        self.assertIn("ACTIONS_RESULT=success", result.stdout)
        self.assertEqual(self.rerun_count(log_dir), 1)

    def test_apt_mirror_download_exhausted_failure_is_auto_rerun(self):
        result, log_dir = self.run_watch(
            "apt-mirror-slow-rerun",
            extra_args=("--once", "--auto-rerun", "--rerun-delay", "10"),
        )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("非代码基础设施失败", result.stdout)
        self.assertIn("ACTIONS_RERUN=triggered", result.stdout)
        self.assertIn("ACTIONS_RERUN_REASON=transient_infra", result.stdout)
        self.assertIn("ACTIONS_RESULT=success", result.stdout)
        self.assertEqual(self.rerun_count(log_dir), 1)

    def test_mixed_code_failure_with_infra_failure_never_auto_reruns(self):
        result, log_dir = self.run_watch(
            "hdiutil-plus-code-failure",
            extra_args=("--once", "--auto-rerun", "--rerun-delay", "10"),
        )
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertNotIn("自动重跑", result.stdout)
        self.assertIn("ACTIONS_RESULT=failure", result.stdout)
        self.assertEqual(self.rerun_count(log_dir), 0)

    def test_hdiutil_retry_warning_with_code_failure_never_auto_reruns(self):
        result, log_dir = self.run_watch(
            "hdiutil-warning-plus-code-failure",
            extra_args=("--once", "--auto-rerun", "--rerun-delay", "10"),
        )
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertNotIn("自动重跑", result.stdout)
        self.assertIn("ACTIONS_RESULT=failure", result.stdout)
        self.assertEqual(self.rerun_count(log_dir), 0)

    def test_real_failure_never_auto_reruns(self):
        result, log_dir = self.run_watch(
            "real-failure",
            extra_args=("--once", "--auto-rerun", "--rerun-delay", "10"),
        )
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertNotIn("自动重跑", result.stdout)
        self.assertIn("ACTIONS_RESULT=failure", result.stdout)
        self.assertEqual(self.rerun_count(log_dir), 0)


if __name__ == "__main__":
    unittest.main(verbosity=2)
