# 电力统计与米家系统小组件 - Independent Review

- [x] CP-R1: 统一 Rust 聚合与节点/FFI 契约返回电力、米家总览和单设备快照；无样本、无效 did 与旧节点不伪装成功。
  - **Type**: `rule`
  - **Covers**: AC-2、AC-3、AC-4、AC-11；TR-1.1–1.3、TR-2.1–2.3
  - **Evidence**: Rust Widget 3 passed；最新 main 合并树 `mijia_module` 26 passed；完整节点回归 102 passed、0 failed、3 skipped。第四轮独立复审未发现算法或契约阻断问题。

- [x] CP-R2: Dart 节点选择、隐私、删除/切换和在途响应不会展示跨节点或隐私前旧数据；Deep Link 仅进入白名单路由。
  - **Type**: `rule`
  - **Covers**: AC-5、AC-6、AC-8、AC-11；TR-3.1–3.4、TR-7.1、TR-7.3
  - **Evidence**: `widget_snapshot_test.dart` 15 passed；与 Deep Link 合计 17 passed；最新 main 路由契约加入后 25 passed；action/mobile shell/privacy 26 passed。覆盖同节点服务两个 kind 的删除失效和在途请求 epoch。

- [x] CP-R3: iOS/macOS 扩展、共享存储、Keychain 摘要、网络限制和发布工程的静态实现完整。
  - **Type**: `rule`
  - **Covers**: AC-1（编译部分）、AC-5、AC-7、AC-9（静态部分）；TR-4.1–4.4、TR-8.1–8.2（脚本/静态部分）
  - **Evidence**: Swift 25 tests 连续 3 轮通过；iOS 模拟器与 macOS Widget target `BUILD SUCCEEDED`；两端 `check-source` 与 plist/entitlements lint 通过；Xcode 工程和 workflow YAML 解析通过。公网 HTTP 不发送鉴权，响应限 2MB，未知 schema/坏缓存降级。

- [ ] CP-R4: 真实系统 Widget 添加、点击和签名发布验收。
  - **Type**: `rule`
  - **Covers**: AC-1（安装/添加）、AC-8（真实点击）、AC-9（Actions/签名）；TR-7.2、TR-8.1、TR-8.3、TR-9.2
  - **Evidence**: Blocked。尚无模拟器/真机/macOS 实际添加和点击证据，也未完成真实 archive/导出、Apple 后台能力、描述文件与签名 Secrets 验证。编译、renderer 和静态验签脚本均不能替代这些验收。

- [x] CP-U1: 小/中尺寸、深浅色、长名称、大数值和辅助功能布局清晰，Swift 不复制电量算法。
  - **Type**: `rubric`
  - **Covers**: AC-10、AC-11；TR-5.2、TR-6.4、TR-9.3
  - **Scale**: 1–5
  - **Anchors**: 1 = 不可读/溢出；3 = 主要数据可读但长名称或图表明显瑕疵；5 = 各尺寸和状态均清晰且契约单一。
  - **Pass Threshold**: >= 4
  - **Evidence**: 暂评 **4/5**。独立 ImageRenderer 已核对多尺寸、深浅色、隐私、长名称、辅助功能和大数值；主要指标与图表清晰，长名称省略、极大数值缩写/截断。最终真实 Widget 图库评分仍需 CP-R4 解除后复核。

## Review History

### Review R1–R3
- **Result**: `fail`
- **Evidence**: 前几轮发现并已修复跨进程隐私/节点竞态、设备缓存覆盖、公网 HTTP 凭据风险、未知 schema 降级、今日无样本语义、失败回退竞态、响应内存上限和节点删除失效等问题。每轮修复后补充定向回归。

### Review R4
- **Result**: `pass`（代码与静态检查）；整体交付仍为 `blocked`（真实系统与发布验收）
- **Evidence**: 全新只读复审未发现可证实的 P0/P1，结论为代码 pass；另发现 P2 测试共享 UserDefaults 导致固定时间用例可能不执行网络 stub。
- **Finding I-R4-1**: `actionable` / P2 / 测试隔离；provider 使用 `test.group` 的持久化 `lastAttempt`，重复测试可跳过请求。已为 `WidgetSnapshotStore` 增加可注入 `refreshDefaults`，该用例使用独立 suite 并在结束后清理。修复提交 `c0208e35`；Swift 25 tests 连续 3 轮通过。
- **Blocked By**: CP-R4 的真实 Widget 添加/点击与 Apple 签名配置。Actions run `48877453646` 中 test、test-rust、build-macos、build-windows、build-headless-{macos,windows,linux}、release 均成功；`build-ios` 因主 App profile 未授权 Widget App Group 失败，`publish-pgyer` 因无 IPA 连带失败。
- **Resume When**: 更新两个 App ID 的 App Groups/Keychain 能力及主 App/Widget profile Secrets，重跑并通过 build-ios；再使用 iOS 模拟器/真机和 macOS 完成实际添加与点击。
