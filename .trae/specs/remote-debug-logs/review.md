# 远程诊断日志评审记录

## 第一轮：实现评审

- Dart 独立评审：无 P0；发现凭据冒号/JSON 形式打码不足、关闭时退避阻止冲刷、空级别语义反转、缺手动刷新、切节点旧状态、输入提交漏采、窄屏溢出等问题。
- Rust 独立评审：无 P0；发现同类脱敏缺口、伪造设备绕过全局容量、导出达到扫描上限后静默缺数据、设备元数据符号链接、非法查询参数被忽略、同步扫描阻塞 async worker 等问题。

## 修复与复测

已完成：

1. 客户端与节点统一补充带引号键值、冒号形式、带空格引号值和 Authorization 的脱敏；节点自身错误日志先脱敏。
2. 增加全局每日 200MB、200 个当日活跃设备限制；写入锁覆盖配额检查与追加，避免并发超限。
3. Unix 使用设备目录 fd + `openat(O_NOFOLLOW|O_CLOEXEC)`，临时文件 `O_EXCL`，元数据 `renameat`；读取、列表、清理均拒绝符号链接。Windows 增加 reparse-point 打开标志，实际 Windows 运行行为尚未动态验证。
4. 导出遇到 `truncated` 或超过 10000 条明确报错；查询返回截断标志，PC 明示结果不完整；非法数字/负数 limit 返回 400；极端时间范围使用 i128 计算，避免溢出。
5. 空级别至少保留一项；切节点立即清空旧设备/事件，设置与导出按 generation 防止旧节点响应覆盖；增加手动刷新、回车提交观察、响应式筛选/操作栏。
6. 现有 INFO/WARN/DEBUG 日志按名称映射级别；Rust action 与 hyper 查询移入 `spawn_blocking`；设置页和日志卡修复窄屏/材质警告。

复测证据：

- `flutter analyze --no-pub`：No issues found（最终由独立 reviewer 复跑）。
- `flutter test --no-pub test/debug_log`：14/14 通过，含真实点击/输入、密码不泄露、远程节点跟随、设置即时生效、360px 设备日志页和设置页排版。
- `cargo test --locked --lib node_server::`：99/99 通过，其中 `debug_logs` 11 项。
- `bash scripts/full_regression.sh --only Q`：15/15 通过。
- `bash scripts/full_regression.sh`：97 通过、0 失败、3 跳过（该次运行早于最后的 openat 与少量 UI 修复，Q 已在最终代码复跑）。
- `cargo build --release --bin slime_node`：成功。
- 节点网页：授权、设备/级别/关键词筛选、重置、详情、XSS 文本化已用浏览器验证；390px CDP 实测无横向溢出。

## 第二轮：复核与最终验收

- Dart 复核发现带空格引号密码只遮首词；已修复并补测试。
- Rust 复核发现 Authorization 未覆盖及极端时间戳相减溢出；已修复并补测试。
- 最终独立只读验收：**代码层面 pass**，未发现仍可证实、阻断交付的 P0/P1。

## 尚未关闭的验收证据

- 真实 macOS App / 真机上的“操作→归档→查询”以及 PC 导出、切节点人工验收未执行；不能用 widget/浏览器测试冒充该项。
- 全量 `flutter test --no-pub`：2206 通过、4 跳过、109 失败，失败以既有 golden 像素差异为主，未包含 `test/debug_log`、日志中心或诊断设置；仍需按仓库要求与 `HEAD^` 基线比较失败集合。
- `scripts/precommit_gate.sh`、完整打包门与推送后回读尚未完成。

结论：代码评审通过；Task 9 在上述验证完成前保持 `in_progress`。
