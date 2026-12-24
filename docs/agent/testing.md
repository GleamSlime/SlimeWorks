# 测试与回归规范

## 全量模拟回归测试

无头节点 / 远程节点模式的**行为回归**，与 `git-workflow.md` 中的 GitHub Actions 编译、测试和打包门禁是两回事：Actions 验证“能不能编、测试过不过”，本脚本验证“用户在远程模式下操作后，数据是否真实按预期变化”。

### 触发条件

用户明确要求时必须运行；或改动涉及以下任一区域时必须运行（这是行为回归要求，不是额外的本地 macOS 编译/打包前置）：

- `rust/src/node_server/**`
- `rust/media_collection/**`
- `rust/ledger_module/**`
- `lib/core/services/node/**`
- `lib/view_models/media_library_**`
- `lib/view_models/novel_library**`
- `lib/view_models/ledger/**`

仅仅因为任务与“节点”有关但未触及上述区域，不自动要求全量模拟回归；根据实际变更路径和行为影响判断。

### 执行命令

```bash
bash scripts/full_regression.sh                  # 核心回归，约 40s
bash scripts/full_regression.sh --with-app       # 再加真 macOS App 集成测试
bash scripts/full_regression.sh --all            # 全量（含 flutter test 基线对照）
bash scripts/full_regression.sh --only C,E,F     # 只跑指定小节
bash scripts/full_regression.sh --list           # 列出小节
```

### 测试边界与结果

- 脚本启动一个**全新空 `--data-dir`** 的真实 `slime_node`（热进程可能掩盖模块未初始化缺陷）。
- 覆盖冷启动模块初始化、幽灵 ID 写操作必须报错（不能假成功）、条目 ID 稳定性、幽灵体积、重新扫描、单文件上传（含同名唯一化/路径穿越/越界拒绝）、账本口令清空及 Sentry 清空事件。
- 输出只有结论表（每条 PASS/FAIL 一行，失败时附一句现场）；详细日志位于 `$TMPDIR/slime_works_regress/<时间戳>/`。**不要把整个日志贴进上下文**，需要哪条只读对应文件。退出码非 0 即视为回归失败。
- 设计依据和各小节判据写在脚本头部注释中。

## 测试有效性要求

- 缺陷回归测试必须针对报告行为，能在修复前失败、修复后通过；断言用户可见结果或对外 API，不绑定私有状态和调用顺序。
- 新增测试须确认被实际 CI 命令覆盖；仅特定 feature/平台运行的测试，要在对应 workflow 显式启用。
- 不以放宽断言、吞异常或假成功换取通过。
- 结果报告必须区分已运行、未运行、被 CI 跳过及未验证项目，不得将计划执行写成已通过。
