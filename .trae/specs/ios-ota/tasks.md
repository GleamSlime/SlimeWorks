# SlimeWorks iOS OTA 热更新 - Implementation Plan

## Task 1: 建立依赖、隔离 FRB 边界与发布配置
- **Status**: `implemented`
- **Priority**: high
- **Depends On**: None
- **Description**:
  - 固定 `flutter_patcher 1.1.3`，执行依赖解析和必要的原生配置；确认不升级 Flutter。
  - 将 `lib/src/rust/**` 的生成输出迁移到独立的本地 Dart 包（或经实际工具验证可达到同等“固定包”效果的最小方案），同步 FRB 配置、import、测试和代码生成说明；生成代码保持自动生成，不手改产物。
  - 新增 `flutter_patcher.yaml`：启用签名信任、提交公钥、HTTPS 更新地址 `https://works.gleamslime.com/ota/ios`、本地 baseline/store 目录。
  - 更新 `.gitignore`，排除密钥、baseline、补丁、临时 IPA/签名产物；保留应入库的配置。
- **Acceptance Criteria Addressed**: AC-1, AC-9, AC-11
- **Test Requirements**:
  - `rule` TR-1.1: `flutter pub get --enforce-lockfile` 成功，`flutter analyze` 不因迁移新增 error；全量现有测试可编译。
  - `rule` TR-1.2: 运行 FRB 代码生成后无意外业务 diff，普通业务代码不再直接 import `dart:ffi`，生成包被补丁工具识别为 pinned；保留命令与依赖路径证据。
  - `rule` TR-1.3: `git check-ignore` 证明私钥、`.flutter_patcher/baselines`、补丁输出和 `.env` 被忽略，公钥配置可提交。
- **Notes**: 若独立包迁移导致大规模 import 变更，优先使用机械替换；不得通过删除 FRB 功能或手写 FFI 包装规避。

## Task 2: 实现可测试的 OTA 客户端服务与状态模型
- **Status**: `implemented`
- **Priority**: high
- **Depends On**: Task 1
- **Description**:
  - 新增 iOS OTA 服务/适配接口，封装 `init`、`isAvailable`、`checkUpdate`、`applyPatch`、`lastBootDiagnostic`、`rollback` 和进度。
  - 使用 `ValueNotifier`/GetX 兼容现有状态方式，暴露 idle/checking/available/downloading/ready/error 等明确状态；统一中文日志与错误转换。
  - 防止并发检查和重复弹窗；网络错误不抛出到启动流程；Debug/非 iOS/不可用构建直接门控。
  - 在 `runApp` 前调用 `FlutterPatcher.init`（仅平台支持时），在 GetIt 注册懒单例，不要求新增节点 action。
- **Acceptance Criteria Addressed**: AC-1, AC-2, AC-3, AC-4, AC-5, AC-9
- **Test Requirements**:
  - `rule` TR-2.1: fake adapter 单测覆盖 unavailable、404/无更新、有更新、用户取消、下载成功、各类失败重试、并发检查，断言取消时不调用 apply。
  - `rule` TR-2.2: 初始化/检查抛异常时不影响服务构造和其他更新流程；敏感 URL 不携带用户信息，日志不输出密钥或完整私有请求头。
  - `rule` TR-2.3: 诊断解析覆盖工具定义的关键状态（至少 applied、rolled back/blacklisted、版本不匹配，按实际 API 字段），未知状态安全显示原文。
- **Notes**: 不自行实现补丁签名/哈希算法；将 `PatchInfo` 原样传给 `applyPatch`。

## Task 3: 接入整包更新优先级、提示与关于页
- **Status**: `implemented`
- **Priority**: high
- **Depends On**: Task 2
- **Description**:
  - 在现有 `AppUpdateService` 中增加可注入的 OTA 检查协调点：新整包存在时不检查/不弹出 OTA；无整包更新或整包提示关闭后再检查 OTA。
  - 启动时保持非阻塞；手动“检查更新”显示检查中、无更新、整包更新和 OTA 更新的正确反馈。
  - 关于页增加 iOS 补丁卡片：当前构建号、运行/已安装补丁状态、检查/重试、下载进度、下次冷启动生效和二次确认恢复。
  - 复用 `showDialog`、`AppTheme.metrics`、`scaleW/scaleH` 和现有组件；不改变桌面自动安装策略。
- **Acceptance Criteria Addressed**: AC-2, AC-3, AC-4, AC-15
- **Test Requirements**:
  - `rule` TR-3.1: 协调器测试证明“整包优先”、无整包才查 OTA、OTA 失败不吞掉整包错误、手动与自动检查不并发。
  - `rule` TR-3.2: Widget 测试覆盖确认/取消、进度、成功、失败、ready、rollback 二次确认；非 iOS/unavailable 不渲染 OTA 操作。
  - `rubric` TR-3.3: 更新体验；scale 1-5；anchors 见 AC-15；threshold >= 4；证据为亮/暗与窄屏截图或 Widget 金句柄/布局检查及真机截图。
- **Notes**: 避免修改 `docs/appcast.xml` 或桌面下载/哈希逻辑。

## Task 4: 统一 iOS 数字构建号并改造宿主 CI
- **Status**: `in_progress_main_release_integration_pending`
- **Priority**: high
- **Depends On**: Task 1
- **Description**:
  - iOS job 在 pubspec 版本覆盖时同时使用 `--build-number=${{ github.run_number }}` 或等效 `sed`，并确保 archive/export 后 `CFBundleVersion` 一致。
  - 将直接 `flutter build ios`/`xcodebuild archive` 的编译阶段替换或包装为 `dart run flutter_patcher build ios --version-code <run_number> ...`，保留现有 Rust 构建、CocoaPods、证书导入、profile UUID、 entitlements 和 ExportOptions。
  - 向构建命令传入与原 CI 相同的 `.env`/dart defines、`--no-tree-shake-icons`（如现有配置需要）和签名参数；若 CLI 不能传递 archive 签名参数，则在生成的临时工程/xcconfig 中做最小且可审计的覆盖，不修改正式发布证书配置。
  - 保留 IPA 上传、蒲公英发布、GitHub Release 和现有 `build_info.dart` 写入逻辑。
- **Acceptance Criteria Addressed**: AC-6, AC-7, AC-16
- **Test Requirements**:
  - `rule` TR-4.1: workflow 静态检查/本地脚本 dry-run 证明 run_number 传入 pubspec、patcher、archive 和 CiBuildInfo；构建产物 `CFBundleVersion` 与之一致。
  - `rule` TR-4.2: CI 或本机 macOS 实际完成一次 OTA 宿主 archive/IPA 导出；日志证明使用 OTA 引擎且 baseline 归档成功，设备安装后 `isAvailable == true`。
  - `rule` TR-4.3: 非 iOS job 的构建号、appcast、桌面自动更新文件模式无变化。
- **Notes**: 独立 `ota-host.yml` 已完成离线实现；主 `release.yml` 的 iOS job 尚未接入 patcher/baseline，需在独立宿主真实 CI 验证通过后按 AC-6/AC-7 合并同一方案。

## Task 5: 实现 baseline 受控归档与恢复
- **Status**: `implemented_offline_ci_pending`
- **Priority**: high
- **Depends On**: Task 4
- **Description**:
  - 为每次 iOS 构建定位工具生成的 `compile-*.tar.gz`、`release-*.tar.gz` 及必要 sidecar/receipt，计算 SHA-256。
  - 创建或复用固定 Draft Release（如 `ota-baselines`），按构建号/指纹上传且禁止覆盖；上传后回读资产摘要。公开 Release、Pages 和 workflow artifact 不包含敏感 baseline（如需临时 artifact，必须限制保留期并避免公开）。
  - 提供恢复脚本：从 Draft Release 按构建号下载到本地 file store 的正确对象名，校验哈希，再供 `patch ios --version-code N` 使用；必要时通过 `gh release download` 而非把 GitHub 当只读 HTTPS PUT store。
  - 在 CI summary 记录 tag、commit、run_number、指纹、baseline 资产与哈希。
- **Acceptance Criteria Addressed**: AC-8, AC-9, AC-16
- **Test Requirements**:
  - `rule` TR-5.1: 用模拟 `gh` 或实际测试 Release 验证资产名、防覆盖、重复上传处理和哈希回读；公开 API 匿名访问确认 baseline 不在公开 Release/Pages。
  - `rule` TR-5.2: 清空本地 baseline 缓存后，按恢复脚本取得 N 的对象并成功运行 `doctor --project . --baseline-store file://... --version-code N`（或等价 patch 前置检查）。
  - `rubric` TR-5.3: 可审计性；scale 1-5；anchors 见 AC-16；threshold >= 4；证据为一次真实构建 summary 和资产对应关系。
- **Notes**: 不打印 `GH_TOKEN`；脚本只接受显式 Release/构建号，避免误删其他资产。

## Task 6: 实现补丁发布守卫与 GitHub Pages 发布脚本
- **Status**: `implemented`
- **Priority**: high
- **Depends On**: Task 2, Task 5
- **Description**:
  - 新增 `scripts/ota/` 下必要的 Dart/shell 工具（优先少量、可直接测试的脚本）：参数校验、目标源码 commit/构建号检查、敏感路径与不支持变更检查、补丁生成、publish、receipt 和 Pages 文件部署。
  - 守卫覆盖 `rust/`（除非明确证明仅为非运行时文档且工具输入不变，默认禁止）、`lib/src/rust/` 与独立 FRB 包、`ios/`、插件/pubspec.lock 固定包、Flutter 版本、`.env`、资源删除；调用工具自身规则，不绕过 `PATCH_FFI_UNSUPPORTED`。
  - 补丁发布到 `docs/ota/ios/<versionCode>-ios-arm64.fptc`（实际文件名以 `PatchTarget` 为准），通过现有 Pages 仓库流程提交；提交信息包含构建号、seq 和源码 commit，不把补丁放到 Draft baseline Release。
  - 发布后使用 `curl` 验证 200/Content-Length/直接响应/SHA-256；提供 `--withdraw` 和 `--dry-run`，并处理 `already_published`/冲突。
- **Acceptance Criteria Addressed**: AC-10, AC-11, AC-12, AC-16
- **Test Requirements**:
  - `rule` TR-6.1: 守卫单测对 rust、FRB、ios、pubspec.lock、`.env`、资源删除、纯 Dart 修复分别给出拒绝/允许结果；拒绝发生在 publish 前。
  - `rule` TR-6.2: 使用本地 file store/静态服务器完成一次测试补丁与 withdrawal，断言同一文件名、seq 增长、其他构建号不变、404 语义和哈希。
  - `rule` TR-6.3: dry-run 不产生提交/上传；真实发布命令不打印 `FLUTTER_PATCHER_KEYS`、Token 或 `.env`。
- **Notes**: 发布工作流 `workflow_dispatch` 接收 `version_code`、`source_ref`、`withdraw`、`dry_run`；默认从目标发布 tag 构建补丁，避免把 main 上无关改动混入。

## Task 7: 配置发布工作流、密钥与运维文档
- **Status**: `implemented`
- **Priority**: medium
- **Depends On**: Task 6
- **Description**:
  - 新增手动 OTA patch workflow：checkout 指定 `source_ref`、安装固定 Flutter/Rust 所需最小环境、代码生成、创建与目标发布一致的 `.env`、恢复 baseline、注入 `FLUTTER_PATCHER_KEYS`、执行守卫/发布、上传非敏感 receipt。
  - 检查并记录 GitHub Secret `FLUTTER_PATCHER_KEYS` 的配置状态；若需生成新密钥，只在安全终端输出一次，公钥入库、私钥通过 `gh secret set` 写入，不在聊天/日志回显。
  - 更新 `RELEASE_GUIDE.md` 和必要的 `docs/README.md` 导航：密钥备份、baseline Draft Release、正式发版、补丁、撤回、回滚、故障码、必须整包的边界；不新写重复的大篇文档。
  - 在 `docs/README.md` 的架构导航中补充 OTA 服务位置（若现有表格适合）。
- **Acceptance Criteria Addressed**: AC-9, AC-10, AC-12, AC-13, AC-16
- **Test Requirements**:
  - `rule` TR-7.1: workflow YAML 语法/action 输入校验通过，`dry_run` 能在无副作用情况下走到发布前检查；缺少 Secret/baseline 时给出明确错误。
  - `rule` TR-7.2: 按文档从零执行一次密钥状态检查、baseline 定位和补丁 dry-run，命令与文档一致。
  - `rule` TR-7.3: 文档明确“Rust/FFI/原生/插件/SDK/资源删除必须整包”和“私钥、baseline 丢失的后果”，且不包含真实 secret。
- **Notes**: 不自动轮换现有无关密钥；若用户选择复用测试密钥，必须明确其已公开并重新生成。

## Task 8: 端到端验证、质量门与独立审查修复
- **Status**: `in_progress_device_and_live_ci_blocked`
- **Priority**: high
- **Depends On**: Task 3, Task 7
- **Description**:
  - 运行 analyze、相关测试、全量 flutter test、FRB/脚本测试和必要的桌面打包；按仓库要求先提交再运行 `scripts/precommit_gate.sh`。
  - 在可用的真机/CI 上验证：安装 N 宿主 → 检查 N 补丁 → 取消/确认 → 下载成功 → 冷启动 → 诊断；再验证 rollback 和 withdrawal（可按设备条件拆分）。
  - 完成一次崩溃保护演练：使用仅含测试性启动异常的补丁或工具支持的模拟方式，验证自动禁用/回滚；测试补丁不得发布给真实用户。
  - 汇总 AC 证据，进入独立只读 Review；若 fail，将每条 actionable finding 新建为 Issue 并修复、重跑。
- **Acceptance Criteria Addressed**: AC-1 至 AC-16
- **Test Requirements**:
  - `rule` TR-8.1: 全量门禁退出码 0；若有既有 golden 失败，按仓库基线 worktree 对比证明无新增；打包实际通过，提交/推送后回读 sha 与远端差异为空。
  - `rule` TR-8.2: AC-1 至 AC-14 每项均有可回读证据；无法执行的真实设备/签名项目明确标为 blocked 并说明解除条件，不得伪造通过。
  - `rubric` TR-8.3: AC-15 评分 >= 4，AC-16 评分 >= 4，附具体证据与理由。
