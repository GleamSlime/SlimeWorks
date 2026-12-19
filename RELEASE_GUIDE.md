# SlimeWorks 发版指南

> 技术栈：fastforge（打包） + GitHub Releases（托管与更新信息源） + 应用内自动更新（macOS 全自动 / 其余平台弹窗跳转） + 蒲公英（iOS/Android 分发）

---

## 一、前置条件

### 全局工具

```bash
# 安装 fastforge（flutter_distributor 的继任者）
dart pub global activate fastforge

# 安装 auto_updater CLI（用于生成签名密钥）
# 添加 auto_updater 依赖后自动可用
```

### 平台要求

| 平台 | 要求 |
|------|------|
| macOS | Xcode Command Line Tools, create-dmg（`brew install create-dmg`） |
| Windows | Inno Setup 6（[下载](https://jrsoftware.org/isdl.php)）, OpenSSL（`choco install openssl`） |

### 项目配置确认

- `pubspec.yaml` 中 `version: x.y.z+n` 已更新
- `flutter analyze` 无错误
- `flutter_rust_bridge_codegen generate` 绑定已更新
- `flutter pub run build_runner build` 代码生成已完成

---

## 二、目录结构

```
slime_works/
├── distribute_options.yaml              # fastforge 主配置
├── macos/packaging/dmg/make_config.yaml # macOS DMG 布局配置
├── windows/packaging/exe/inno_setup.iss # Windows Inno Setup 模板
├── scripts/ci/render_inno_setup.py      # 内嵌版 Windows 安装脚本渲染
├── docs/appcast.xml                     # Sparkle 更新源模板
├── scripts/release.sh                   # 一键发版脚本
└── dist/                                # 打包产物输出目录
```

---

## 三、fastforge 配置

### distribute_options.yaml

```yaml
output: dist/
releases:
  - name: release
    jobs:
      - name: release-macos
        package:
          platform: macos
          target: dmg
          build_args:
            release: true
      - name: release-windows
        package:
          platform: windows
          target: exe
          build_args:
            release: true
```

### macOS DMG 配置 (macos/packaging/dmg/make_config.yaml)

```yaml
title: 史莱姆工坊
contents:
  - x: 448
    y: 244
    type: link
    path: "/Applications"
  - x: 192
    y: 244
    type: file
    path: 史莱姆工坊.app
```

### Windows EXE 配置 (windows/packaging/exe/inno_setup.iss)

fastforge 会自动使用 Inno Setup 模板，如需自定义可编辑 `windows/packaging/exe/inno_setup.iss`。
关键配置项已由 distribute_options.yaml 中的变量注入。

---

## 四、auto_updater 自动更新配置

### 4.1 生成签名密钥

**macOS（EdDSA）：**
```bash
# 首次使用前需先执行 pod install 安装 Sparkle
cd macos && pod install && cd ..
dart run auto_updater:generate_keys
```
输出示例：
```
SUPublicEDKey: yAXFDhgJ/LYFRcYsW/UT/gLJ4hm4IE2wT6aiJW71kNg=
```
将此公钥添加到 `macos/Runner/Info.plist`。

**Windows（DSA）：**
在 Windows 机器上执行相同命令，将公钥添加到 Windows 配置。

### 4.2 Info.plist 添加 Sparkle 公钥

> 当前仓库**已启用** EdDSA 校验：`SUPublicEDKey` 固定为本机钥匙串中那把私钥
> 对应的公钥，CI 用仓库 Secret `SPARKLE_PRIVATE_KEY` 为 DMG 生成
> `sparkle:edSignature`。缺 Secret 时 `build-client-macos` 会直接失败，避免发出
> 客户端无法验证的更新包。

在 `macos/Runner/Info.plist` 的 `</dict>` 前添加：
```xml
<key>SUPublicEDKey</key>
<string>你的公钥</string>
```

### 4.3 应用内更新机制（现行）

自 2026-11 起，更新检查**不再走 auto_updater（Sparkle/WinSparkle）**，改由
`AppUpdateService` 直接调用 GitHub REST API（`releases/latest`）：

- 更新内容 = Release 正文（CI 用 `scripts/ci_release_body.sh` 生成的提交清单）；
- 弹窗按钮按平台分流：
  - **macOS**：全自动——后台下载 DMG（sha256 以 API 资产 `digest` 字段校验）→
    挂载 → 独立 bash 脚本等主进程退出后 `ditto` 替换 `/Applications` → `open` 重启，
    全程无人工点击（开关开启 + 闲置 5 分钟触发，或弹窗点「立即更新」）；
  - **Windows / Android**：跳转 GitHub Release 页面；
  - **iOS**：跳转蒲公英页面 `https://www.pgyer.com/SlimeWork`；
- macOS/Windows 使用 CI 数字构建号（`github.run_number`）：客户端读
  `CiBuildInfo.buildCode`，远端从 DMG/Windows 资产名解出；独立 OTA 宿主
 （`buildNumber == buildCode == N`）的 iOS 只比较营销版本，不套用桌面
  run_number，避免桌面频繁发版挡住 OTA 检查；主 Release 的 buildNumber
  是日期+commit、buildCode 是 N，仍按数字构建号比较；
- appcast.xml 仍由 CI 维护：Sparkle/WinSparkle 的自动检查已停用（Info.plist
  未配 `SUFeedURL`、代码不再调 `setFeedURL`），保留它仅为兼容旧版本客户端。

## 五、发版流程

### 5.1 日常发版步骤

```bash
# 1. 更新版本号
#    编辑 pubspec.yaml: version: 1.0.1+26

# 2. 更新代码生成
flutter_rust_bridge_codegen generate
flutter pub run build_runner build

# 3. 检查代码
flutter analyze

# 4. 打包（macOS 端执行）
fastforge release --name release

# 5. 签名安装包
dart run auto_updater:sign dist/史莱姆工坊-1.0.1-macos.dmg

# 6. 上传到 GitHub Releases
gh release create v1.0.1 \
  dist/史莱姆工坊-1.0.1-macos.dmg \
  dist/史莱姆工坊-1.0.1-windows.exe \
  --title "v1.0.1" \
  --notes "修复了若干问题"

# 7. 更新 appcast.xml 并推送到仓库
#    更新 sparkle:version / sparkle:shortVersionString / edSignature / length / url
```

### 5.2 一键发版脚本

```bash
bash scripts/release.sh 1.0.1 26
```

---

## 六、签名与公证（可选但推荐）

### macOS Ad-hoc 签名（无需 Apple Developer 账号）

```bash
codesign --force --deep --sign - "dist/史莱姆工坊-1.0.1-macos.dmg"
```

### macOS 正式签名 + 公证（需要 Apple Developer 账号）

```bash
# 签名
codesign --force --deep --sign "Developer ID Application: 你的名字 (TEAM_ID)" \
  "build/macos/Build/Products/Release/史莱姆工坊.app"

# 公证
xcrun notarytool submit "dist/史莱姆工坊-1.0.1-macos.dmg" \
  --apple-id "你的AppleID" \
  --team-id "TEAM_ID" \
  --password "App专用密码" \
  --wait

# 装订公证票据
xcrun stapler staple "dist/史莱姆工坊-1.0.1-macos.dmg"
```

---

## 七、注意事项

| 事项 | 说明 |
|------|------|
| 交叉编译 | macOS 构建必须在 macOS 机器，Windows 构建必须在 Windows 机器 |
| capture_proxy | 仅桌面端 cdylib 动态库，确认 Release 构建中正确包含 |
| Rust 版本 | 确保 Rust toolchain 与构建机器一致（1.92.0） |
| entitlements | 沙盒已关闭（`app-sandbox=false`），非 App Store 分发无需开启 |
| Bonjour | 局域网传输依赖 mDNS，DMG 安装后需确认网络权限弹窗正常 |
| Sparkle 签名 | 每次发版必须用 `dart run auto_updater:sign` 签名安装包，否则客户端拒绝更新 |
| appcast.xml | 必须通过 HTTPS 托管，GitHub Pages / Cloudflare 均可 |
| fastforge | flutter_distributor 已改名为 fastforge，配置格式和命令基本不变 |

---

## 八、GitHub Actions CI/CD

### 8.1 工作流说明

提交到 `main` 分支时，GitHub Actions 自动执行以下流程：

```
push main → detect-version
  ├─ build-client-macos   (客户端版 DMG)     ─┐
  ├─ build-client-windows (客户端版 EXE)     ─┴→ verify-release  ─┐
  ├─ build-headless-macos/linux/windows      ───→ verify-headless ─┼→ release (GitHub Release + appcast.xml 部署)
  └─ build-embedded-macos (内嵌版 DMG)       ─┐                    │
     build-embedded-windows (内嵌版 EXE)     ─┴→ verify-embedded ─┘
```

三类构建在 Actions 任务列表中独立可见、可单独重跑；macOS / Windows 桌面构建的公共步骤收敛在
`.github/actions/release-macos-desktop/action.yml` 与 `.github/actions/release-windows-desktop/action.yml`，
通过 `variant: client | embedded` 区分是否构建并打包 `slime_node`。

| Job | 运行环境 | 产物 / Artifact | 说明 |
|-----|----------|-----------------|------|
| `detect-version` | ubuntu-latest | — | 从 pubspec.yaml 提取版本号和构建号 |
| `build-client-macos` | macos-26 | 客户端版 `.dmg`（含 Sparkle 签名） / `client-macos-dmg`、`client-macos-sparkle-signature` | 不含内嵌节点 |
| `build-client-windows` | windows-2022 | 客户端版 `.exe`（Inno Setup） / `client-windows-exe` | 不含内嵌节点 |
| `build-headless-macos` / `build-headless-linux` / `build-headless-windows` | macos/ubuntu/windows | 三平台无头 `slime_node` 压缩包 / `headless-*` | 纯 Rust，无 Flutter |
| `build-embedded-macos` | macos-26 | 内嵌版 `...-macos-embedded.dmg` / `embedded-macos-dmg` | 内嵌 universal `slime_node` 并嵌套签名 |
| `build-embedded-windows` | windows-2022 | 内嵌版 `..._windows_x64_embedded.exe` / `embedded-windows-exe` | 内嵌 `slime_node.exe` |
| `verify-release` | ubuntu-latest | — | 只校验客户端版清单（含 SHA-256、Sparkle 签名与资产结构） |
| `verify-headless` | ubuntu-latest | — | 单独校验三平台无头版压缩包与清单 |
| `verify-embedded` | ubuntu-latest | — | 单独校验 Win/mac 内嵌版安装包与清单 |
| `release` | ubuntu-latest | — | 汇总三类资产创建 GitHub Release；appcast 只取客户端版 DMG/EXE |

### 8.2 工作流文件

- `.github/workflows/release.yml`
- `.github/actions/release-macos-desktop/action.yml`
- `.github/actions/release-windows-desktop/action.yml`

### 8.3 GitHub Pages 配置

appcast.xml 通过 GitHub Pages 托管，访问地址：
```
https://gleamslime.github.io/slime_works/appcast.xml
```

**首次使用需配置：**
1. 进入仓库 Settings → Pages
2. Source 选择 `gh-pages` 分支
3. 保存

### 8.4 触发条件

- ✅ 推送到 `main` 分支时触发
- ❌ 仅修改 `docs/`、`*.md`、`.gitignore` 时不触发

### 8.5 版本号来源

`version` 从 `pubspec.yaml` 提取（`x.y.z+n` 的 `x.y.z` 部分），构建号由 CI 统一覆盖：

- 展示用构建号（About 页 / Release tag）：`YYYYMMDD.commit短hash`
- 数字构建号（macOS CFBundleVersion、Windows 文件版本、appcast `sparkle:version`）：`github.run_number`

两者分开是有意为之：tag 需要可读，Sparkle / WinSparkle 只认单调递增的数字。
若数字构建号与安装包内的版本不一致，客户端会永远提示"发现新版本"。

### 8.6 更新签名现状

- **新版客户端**（≥ 2026-11）：完整性靠 GitHub API 的 `digest`（sha256），
  不依赖 Sparkle 签名链；EdDSA 签名与 appcast 仅服务旧版升级链路
- macOS：`Info.plist` 配置了 `SUPublicEDKey`，`build-client-macos` 用 `sign_update`
  + Secret `SPARKLE_PRIVATE_KEY` 生成 `sparkle:edSignature`，再写入 appcast
- macOS 应用本体：CI 用**固定自签证书**签名（Secret `MAC_SIGN_IDENTITY_*`，
  生成方式见 `scripts/make_mac_signing_cert.sh`）。这是"TCC 权限每次更新后
  被重置"问题的根治手段——ad-hoc 签名每次构建 CDHash 都变，系统视其为新 App，
  磁盘访问等授权全部清零；证书身份恒定后授权跨版本保留。
  注意：用户**第一次**从 ad-hoc 旧版迁移到证书签名版时仍会重置一次权限，
  之后每次更新保持不掉落
- Windows：`Runner.rc` 未嵌入 DSAPub，WinSparkle 验签恒失败（旧版"更新失败"
  的根因）；新版 Windows 客户端已不走 WinSparkle，此问题不再影响用户

### 8.7 三类产物（客户端版 / 无头版 / 内嵌版）发布说明

三类产物分别对应独立 job、独立 artifact 与独立 SHA-256 清单，互不串用：

| 大类 | 构建入口（Actions job） | 产物文件 | Artifact / 清单名 |
|------|--------------------------|----------|-------------------|
| Flutter 客户端版 | `build-client-macos` / `build-client-windows` | `...-macos.dmg`、`..._windows_x64.exe`（不含 `embedded`） | `client-macos-dmg`、`client-windows-exe`、`client-macos-sparkle-signature` |
| 无头版 | `build-headless-macos` / `build-headless-linux` / `build-headless-windows` | `slime_node-<版本>-macos-arm64.tar.gz`、`...-linux-x86_64.tar.gz`、`...-windows-x86_64.zip` | `headless-macos`、`headless-linux`、`headless-windows` |
| Flutter 内嵌无头版 | `build-embedded-macos` / `build-embedded-windows` | `...-macos-embedded.dmg`、`..._windows_x64_embedded.exe` | `embedded-macos-dmg`、`embedded-windows-exe` |

- **公共步骤**：macOS / Windows 桌面构建抽到 `.github/actions/release-macos-desktop/action.yml` 与 `.github/actions/release-windows-desktop/action.yml`，用 `variant: client | embedded` 控制内嵌节点构建、内嵌打包、Sparkle 签名与上传分支。
- **macOS 内嵌版**：
  - `build-embedded-macos` 构建 arm64 + x86_64 的 `slime_node` 并用 `lipo` 合成 universal 二进制（`rust/target/embedded/slime_node`）。
  - 复制已签名 App 到暂存目录，把 `slime_node` 放入 `Contents/MacOS/slime_node` 并 `chmod +x`；先对二进制单独 `codesign`，再用同一身份与 `Release.entitlements` 重签主 App，保证嵌套签名链完整。
  - 使用同一自签身份链路，未接入 Apple Developer ID 公证；如后续启用公证，需对含嵌套二进制的 App 重新提交公证并 staple。
  - 内嵌版 DMG 文件名由构建产物推导为 `...-embedded.dmg`，移除临时普通版 DMG，只上传 `embedded-macos-dmg`，不写入 Sparkle appcast。
- **Windows 内嵌版**：
  - `build-embedded-windows` 构建 `rust/target/release/slime_node.exe`，复制 Flutter 构建输出到 `dist\embedded_stage` 并放入 `slime_node.exe`（与主程序同目录），用 `scripts/ci/render_inno_setup.py` 复用 `windows/packaging/exe/inno_setup.iss` 渲染内嵌版脚本并调用 Inno Setup 生成 `..._windows_x64_embedded.exe`；随后移除临时普通版 EXE，只上传 `embedded-windows-exe`。
  - 安装路径默认无空格；内嵌节点首次监听时 Windows 可能弹出防火墙提示：仅本机使用可拒绝，允许后局域网设备可访问内置节点。
  - Inno `StopRunningApp` 按进程树结束 `slime_works.exe`，应用退出/更新前也会先优雅停止 `slime_node`。
- **数据目录**：内嵌节点默认使用应用支持目录 `embedded_node/data` 与 `embedded_node/logs`（通过 `--data-dir` / `--log-dir` 隔离），不写入用户生产目录。
- **校验与发布**：
  - `verify-release` 只下载 `client-*` 产物并执行 `verify_release_assets.py --scope client --require-sparkle-signature`，清单仅 `client-macos-dmg` / `client-windows-exe`。
  - `verify-headless`、`verify-embedded` 分别下载 `headless-*`、`embedded-*` 并执行对应 `--scope` 校验。
  - `release` 汇总三类资产到 GitHub Release；`更新 appcast.xml` 与 `获取 DMG 文件信息` 显式排除 `*embedded*` 与 `*headless*`，appcast 只取客户端版。
- **成本说明**：拆分后桌面端 Flutter 构建由 2 个重型 runner 增至 4 个（macOS / Windows 各多一份内嵌版构建），以换取三类独立可见、可单独重跑；如后续需要压缩成本，可改为 embedded job 复用 client 产物，但会失去单独重跑能力，不直接砍掉任一类。
- **本地检查**：`python3 scripts/ci/test_release_embedded.py`、`test_release_workflow_variants.py`、`test_render_inno_setup.py`、`test_verify_release_assets.py`、`test_artifact_manifest.py`（已纳入 `scripts/guardrails.sh static`）。

### 8.8 本地发版（备选）

如需手动发版，仍可使用一键脚本：
```bash
bash scripts/release.sh 1.0.1 26
```

---

## 九、iOS OTA 热修复（仅 Dart / 已声明资源）

### 9.1 能力边界

- 当前仅支持 iOS arm64；Android 未接入。
- 补丁只在用户确认后下载，**下次冷启动生效**，不自动重启、不强制更新。
- 启动时先检查完整安装包；有整包更新时不检查 OTA。关于页也可手动检查。
- Rust、FRB 生成层、`packages/slime_rust`、iOS/原生工程、插件、
  `pubspec.yaml`/`pubspec.lock`、Flutter SDK、`.env`、构建信息发生变化时，
  必须发完整安装包，`patch_guard.py` 会拒绝这类差异。
- 资源只能使用 `pubspec.yaml` 已声明且未删除的输入；新增资源声明属于整包变更。
- 补丁使用 Ed25519 签名。公钥在 `flutter_patcher.yaml`，私钥只在
  GitHub Secret `FLUTTER_PATCHER_KEYS` 和维护者离线密钥库中。
  **请立即离线备份私钥 bundle；丢失后无法为既有宿主签发兼容补丁。**
- `flutter_patcher 1.1.3` 把 baseline JSON 限制为 64 MiB，而本项目
  `interface_detailed.json` 约 71 MB。两个 OTA workflow 会通过
  `scripts/ota/patch_patcher.py` 将这一处元数据上限临时放宽到 256 MiB；
  插件升级后必须核对脚本的唯一匹配，优先改用上游可配置限制。
  该调整不涉及签名校验或设备端 64 MiB 补丁条目限制。

### 9.2 每次 Release 自动构建宿主并尝试自动补丁

常规 `Release` 推送到 `main` 时，先用已验证的 `xcodebuild archive/exportArchive`
生成原有 IPA，再单独执行 `flutter_patcher build ios` 生成 OTA 宿主。常规 IPA
是发布硬门槛；OTA 宿主或 baseline 失败会在 Actions 中明确标红并输出隔离构建
日志，但不阻断 IPA 上传和其他平台发布。只有 OTA baseline 完整归档后，
`ota-auto-plan` 才会启动。每个 OTA 成功的 iOS Release 会得到：

1. 原有 `ios-ipa` artifact、蒲公英和 GitHub Release 使用的 IPA；
2. 以本次 `github.run_number` 为 `CFBundleVersion`/OTA `versionCode` 的 OTA 宿主；
3. 私有 Draft Release 中该 N 的 release/compile baseline、context 和
   `build_info`（不进入公开 GitHub Release，也不作为额外 artifact 被
   `release` 的“下载全部产物”混入发布资产）。

展示用 `CiBuildInfo.buildNumber` 仍是 `YYYYMMDD.commit`，`buildCode` 与
OTA `versionCode` 都是 `run_number`，不要把两者混为一谈。常规 Release 的
`.env` 使用 `APP_NAME` 占位并追加 `AMAP_IOS_KEY`，context 标记为
`app_name_amap_ci_v2`；独立 `ota-host` 的 `.env` 只含 `AMAP_IOS_KEY`，
context 标记为 `amap_ci_v3`（Manga 密钥只走 Rust 构建期环境变量，不进
`.env`），两者的 defines 不能交叉复现。旧 `app_name_ci_v1` 仅用于恢复历史
宿主上下文；`picacg_*` 旧 profile 的 `.env` 曾写入真实 Manga 密钥，现已
停止复现，这类宿主必须重新出宿主后才能发补丁。`AMAP_WEB_KEY` 仅由 Release 中编译桌面 App 与无头节点的步骤
注入 Rust 编译期默认值，**会进入这些客户端和节点二进制，可被提取**；
iOS 控制端不编译定位 Rust 模块，无需接收该 Secret。节点仍可用进程环境
变量 `AMAP_WEB_KEY`，或 `slime_node` JSON 配置的 `amap_web_key` /
`amapWebKey` 覆盖（优先级：环境变量 > JSON 配置 > 编译期默认值）。
它不写入 Flutter `.env`，也不作为 Dart define 注入。部署时应在高德控制台
配置与所用 Key 类型匹配的调用限制；不要把真实 Key 写入仓库或日志。

`build-ios`、GitHub Release 成功后，`ota-auto-plan` 会选择**小于当前 N 的
最大完整宿主**（context、build_info、release baseline 三者齐全），比较
该宿主 commit 到当前 commit 的完整差异：

- 只有普通 Dart/已声明资源变化：调用可复用的 `ota-patch` 工作流，自动生成、
  签名、提交并回读验证累计补丁；
- 含 Rust、原生、插件、依赖锁、`pubspec.yaml`、`.env` 或资源删除：
  **跳过本轮自动补丁**，Actions 摘要列出阻断路径，新 IPA 和新宿主 baseline
  照常发布。不会只比较最近一次 commit 来绕过整包边界；
- 没有旧宿主、没有实际补丁输入，或同一 `fix_commit` 已发布：成功跳过；
- 宿主 commit 不是当前提交祖先、Git 历史不足、baseline/context 损坏，或
  真正编译/签名/发布失败：任务失败，需要人工处理。

自动补丁面向旧宿主；当前新宿主 N 的首个补丁应等下一次 Release（或手动
指定它）。同一旧宿主后续仍可继续累计发布，seq 由 patcher 递增。重跑前先
查看 `docs/ota/ios/<N>-release.json` 与最近 `chore(ota)` 提交，避免重复
操作；自动决策会按相同 `fix_commit` 的成功审计跳过重复发布。

### 9.3 手动重建指定宿主

如需为指定 commit 重建宿主，运行 GitHub Actions `ota-host`：

- `version_code`：纯数字且该宿主生命周期内固定；留空使用本次 `run_number`。
  它会同步写入 `pubspec +N`、`CFBundleVersion`、patcher 和 baseline。
- `source_ref`：要发布的分支/tag/commit。
- `export_method`：内测可选 `ad-hoc`，App Store 选择 `app-store`。

工作流复用 `IOS_CERTIFICATE_P12`、`IOS_PROVISIONING_PROFILE`、
`IOS_TEAM_ID` 等现有 secrets，构建后会：

1. 解包 IPA 校验 `CFBundleVersion == version_code`；
2. 只上传该宿主 release 及其引用的 compile baseline 到**私有 Draft Release**
   `ota-baselines-private`，不会覆盖不同哈希的同名对象；
3. 将 `host-context-<N>.json` 与 `host-build-info-<N>.dart` 持久备份到上述
   私有 Draft Release；即使 CI artifact 过期，后续补丁与撤回仍能复现上下文；
4. 在 artifact `ios-ota-host-<N>` 保存 IPA、`build-context.json`、
   `host-build_info.dart` 和 baseline 回执（保留 14 天，仅作便捷副本）。

记录 `version_code`、`host_run_id` 和 `source_commit`。后续所有补丁都必须
对应这个 N，不能用新的 run_number 替代。

### 9.4 手动发布补丁

准备只含允许 Dart/资源改动的 `fix_ref`，然后运行 `ota-patch`：

- `version_code`：上述宿主 N；
- `host_run_id`：上述成功构建的 run ID（持久上下文存在时仅作备用）；
- `fix_ref`：修复源码；
- `diff_ref`：通常留空，自动与宿主 commit 比较；若修复分支已包含后续无关
  提交，应指定真正的修复基线，守卫会阻止无法归类的改动；
- `dry_run`：首次先选 true，验证 baseline、编译上下文与守卫，不发布；
- `withdraw`：需要撤回时选 true，不编译新代码，只发布更高序号的撤回文件。

发布脚本会恢复 baseline，校验 Flutter SDK、构建号、`.env` 哈希、
`build_info` 哈希和 target，再签名写入 `main:docs/ota/ios/<文件名>.fptc`。
同一构建号只使用一个公开文件名；重复发布必须具有更高 seq，插件会拒绝回退。
工作流提交并推送后，会从 `https://works.gleamslime.com/ota/ios/` 实际下载，
核对长度与 SHA-256。`*-release.json` 是审计回执，客户端不读取它。

### 9.5 撤回、崩溃保护与手动恢复

- **撤回线上补丁**：对同一 N 运行 `ota-patch` 并勾选 `withdraw`。
  已下载补丁的客户端检查到更高 seq 的撤回文件后会丢弃补丁；未重新联网的
  已加载补丁不会被远程强制杀死，必要时发布修复版本或引导用户恢复完整应用。
- **连续启动失败**：插件 crash protection / circuit breaker 会自动丢弃
  问题补丁，具体状态可在关于页“热修复补丁”区域查看。
- **手动恢复**：关于页 → 热修复补丁 → “恢复完整应用”，二次确认后清除本地
  补丁；该操作不删除用户数据，也不代替完整 App Store 版本升级。
- **整包升级后**：构建号不匹配的旧补丁会被丢弃。新版本需要自己的 baseline，
  不要把旧 N 的补丁发布给新 N。

### 9.6 本地脚本与测试

```bash
# 守卫与 baseline 离线测试
python3 test/ota/patch_guard_test.py -v
python3 test/ota/baseline_store_test.py -v
python3 test/ota/auto_patch_test.py -v
flutter test test/ota

# baseline 必须在 arm64 macOS、与宿主一致的 Flutter 3.50.0 下使用；
# 本机 x64 SDK 不受 flutter_patcher build/patch 支持。
python3 scripts/ota/baseline_store.py verify-draft --repo GleamSlime/SlimeWorks
```

真实 IPA 构建、设备冷启动、崩溃自动保护和撤回需要 Apple 签名与真机验收，
不能用上述离线单元测试替代。
