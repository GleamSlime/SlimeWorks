# Git 提交、推送与 Actions 工作流

## 适用范围与默认策略

- 只读分析、代码解释、方案讨论和代码审查不执行 Git 写操作。
- 用户明确要求实现并交付代码时，项目默认工作流是完成必要自查后直接提交、推送到 `main`，再由 GitHub Actions 编译、测试、打包并作最终验收；用户明确要求不提交/不推送时，以用户要求为准。
- 功能/修复直接在默认分支 `main` 上开发、提交和推送，不再创建功能分支。
- 一个提交一个目的；功能、根因修复、重构、格式化和依赖清理尽量分开。不要 amend 或 force push 修复已推送提交。

## 提交前验证边界

- 仓库 `.githooks/pre-commit` 强制执行 `flutter analyze --no-pub` 与 `flutter test --no-pub --exclude-tags golden`；启用方式：

  ```bash
  git config core.hooksPath .githooks
  ```

- Hook 未通过不得提交。Agent 不要求重复运行 Hook 已执行的相同完整 Flutter 检查。
- 不要求在本地 macOS 先行执行 `flutter build`、`cargo build`、Xcode 构建或 `fastforge` 打包，也不要求把完整测试套件作为额外提交前置；不得因等待本地 macOS 编译或打包而阻塞提交，也不得用本地构建成功替代 Actions 结论。
- 除 `flutter analyze` 和 Hook 强制测试外，本地定向测试与脚本用于复现、快速反馈和排查；命中 `testing.md` 列出的高风险区域时，仍必须运行 `scripts/full_regression.sh`。
- 本地 `scripts/precommit_gate.sh` 和全量 golden 基线比对不是提交前置条件，不得擅自将其增加为阻塞提交的门槛。
- 改动依赖后，提交前使用 `.github/workflows/release.yml` 中 `FLUTTER_VERSION` 对应的 SDK，并以 `PUB_HOSTED_URL=https://pub.dev flutter pub get --enforce-lockfile` 校验；`pubspec.lock` 的 hosted URL 保持 `pub.dev`，避免镜像源导致 CI 判定依赖整体变化。

## 只提交本次改动

工作区可能同时存在并行任务和用户尚未提交的改动。提交前必须收窄范围：

1. 用 `git status --short` 列出工作区全部改动，对照本次任务实际修改的文件清单，只把本次文件显式传给 `git add`。
2. 其他已修改/未跟踪文件一律不暂存、不回退、不格式化、不删除；不要为了“清爽”执行 `git checkout .`、`git reset --hard`、`git clean`。
3. 同一文件混有本次与他人 hunk 时，用 `git add -p` 只暂存本次 hunk；无法安全拆分（同一段代码交织）则先向用户确认，禁止把他人半成品一起提交。
4. 提交前查看 `git diff --cached --name-status`，确认暂存内容只包含本次改动；提交后查看 `git show --format= --name-status HEAD` 和 `git status --short`，确认没有误带文件，其他改动仍原样留在工作区。
5. 涉及 Issue 的功能、修复和 TODO，按 `docs/issues.md` 在提交正文使用 `Refs/Fixes #编号`，并在 Actions/验收后更新状态；不要求每个提交机械评论或建单。
6. 分支落后 `origin/main` 时先同步再推送（rebase 到远端）；同步过程中同样只处理本次文件，不覆盖、不丢弃他人改动。不得使用强制推送绕过冲突。

## 提交、推送与回读验证

推荐顺序是**先提交推送，再追踪 Actions**：

```bash
git status --short
git add <显式文件路径>              # 不用 git add -A / .
git diff --cached --name-status
git commit -m "..."
git log -1 --oneline                # 回读：HEAD 必须是本次新提交
git show --format= --name-status HEAD
git status --short
git push origin main
git ls-remote origin refs/heads/main # 回读远端 main SHA
```

判定口径：

- `git commit` 退出码非 0（钩子拦截、`nothing to commit`、身份/索引锁问题）即为**未提交**；修复后重新创建新提交，不得对外称已提交。
- pre-commit / commit-msg 钩子失败时提交可能根本没有发生，必须回读 `git log -1` 确认。
- 只 `git add` 不 commit，或 commit 后没回读，一律按“未提交”处理。
- 推送后用 `git ls-remote origin refs/heads/main` 回读远端 SHA。远端 tip 等于本次 HEAD 时可直接确认；若远端已被其他提交继续推进，先 fetch，再确认本次提交是远端 `main` 的祖先（例如 `git merge-base --is-ancestor <本次SHA> FETCH_HEAD`），不能仅因 tip 不相等就误判推送失败。
- 每说一句“已提交/已推送”，都必须有真实回读命令输出作证据，汇报时引用提交短 SHA。一次汇报多个提交时逐条列 SHA，不要笼统说“以上改动已提交”。

## GitHub Actions 跟踪

提交推送后，检查**最新 `main` 提交对应 run** 的 `test`、`test-rust` 和各 `build-*` / `build-headless-*` 结果；需要发布时继续跟踪 `release`、`publish-pgyer` 等后续 job。

```bash
# 默认持续跟随 main；后台执行能力可用时启动并等待完成通知
bash scripts/watch_actions.sh --sha "$(git rev-parse HEAD)"
# 已知 run id 时
bash scripts/watch_actions.sh --run-id <run-id>
# 只需当前 run 终态时才显式使用 --once
bash scripts/watch_actions.sh --sha "$(git rev-parse HEAD)" --once
# 长期监听并自动重跑 runner 容量不足导致的取消 job（默认重跑前等待 120s，同一 run 最多 20 次）
bash scripts/watch_actions.sh --follow --auto-rerun
# 持久后台长期监听（日志写入固定文件，便于后续排查）
mkdir -p "${TMPDIR:-/tmp}/slime_works_actions"
nohup bash scripts/watch_actions.sh --follow --auto-rerun --interval 60 \
  > "${TMPDIR:-/tmp}/slime_works_actions/watch-long.log" 2>&1 &
```

- 轮询交给 `scripts/watch_actions.sh`，不要让 Agent 每 1/2/5 分钟唤醒查询；默认每 60 秒检查一次。支持后台进程及完成通知的环境中，启动脚本后等待通知，不反复调用 `gh`、不轮询后台任务、不读取进度。
- `--auto-rerun` 仅在所有异常 job 都属于基础设施层明确可重试问题才自动执行 `gh run rerun --failed` 并继续跟随：一类是 `cancelled`/`timed_out` 且 check-run 注解明确指向 runner 容量不足（如 `not acquired by Runner`、`capacity constraints`）；另一类是 `failure` 且失败日志命中明确的非代码关键词（如 `hdiutil: create failed - Resource busy`、`Device or resource busy`、DNS 解析失败/连接重置/超时、`Operation too slow`、502/503/504 网关错误，以及 CI 依赖安装重试耗尽提示如 `apt 依赖安装连续 3 次失败，请检查 Ubuntu 镜像连通性`、`pod install 连续 3 次失败`、`连续 6 次拉取 libmpv 失败`）。只要夹带任意代码级失败就不自动重试，仍按失败退出通知 Agent；不可用延长超时或忽略失败掩盖真实问题。扫描关键词时忽略 `warning` / `⚠` / `稍后重试` 等过程警告行，避免测试输出或重试提示里的通用文案把真实代码失败误判为基础设施失败。可用 `--rerun-delay`（秒，>=10）和 `--max-reruns`（默认 20，0 不限）调整；同一 run 达到上限后不再重跑并输出失败摘要。切换到更新 run 或成功后重跑计数自动清零。
- 默认持续跟随 `main`：当前 run 成功也不退出；后续新 run 的失败/取消或连续查询异常会退出并通知 Agent。脚本最终输出全部 job 结论及过滤后的失败摘要，完整日志落在 `$TMPDIR/slime_works_actions/`。
- `--once` 仅用于明确只需要单次结论的场景，不能在持续开发时用它代替跟随；不要因为切换监控 SHA 或人工整理后台任务而停止仍在跟随 `main` 的进程。
- 脚本发现更新的 `main` run 会自动切换。旧 run 被 `cancelled` 且已有新提交时，不要重跑旧 run，也不要把它算成失败；没有更新提交但最新 run 被取消时，再重跑或重新触发 workflow。
- 只有最新 `main` 对应 run 的实际 `failure` 才是门禁失败。优先读脚本输出摘要；需要更多上下文时，只按输出中的 job id / 日志目录读取对应片段，不要拉取整份日志。
- 失败后立即告知失败 job 和关键错误，修问题后创建新 commit（不 amend/force push）、推送，再跟踪新的 Actions run，直到相关检查通过。
- 纯文档等被 `paths-ignore` 跳过的改动不要求必须产生 Release run；需要验证 CI/发布流程时用 `gh workflow run release.yml --ref main` 手动触发。
- 若运行环境不支持后台进程或完成通知，不得假称正在后台监控；应采用当前环境实际支持的方式检查，或明确报告 Actions 尚未验证。
