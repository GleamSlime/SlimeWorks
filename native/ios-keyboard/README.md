# SlimeWorks 拼音 · iOS Keyboard Extension（M2）

对应 PRD：`docs/PRD/2026-12-31-跨平台中文输入法与统一联想键盘-prd.md`（M2 的 iOS Keyboard Extension 部分）。

> **状态声明**：本目录是**独立可构建**的 Keyboard Extension 源码工程（UIKit + Core Animation 自绘，无第三方依赖）。
> 已完成：模拟器 SDK 的 `xcodebuild` 编译链接通过（Debug / `CODE_SIGNING_ALLOWED=NO`）；全部 Swift 源码 `swiftc -typecheck` 零警告；纯逻辑单测 858 项断言通过；用同工程的 Harness App 在 **iPhone 16 / iOS 18.6 模拟器**里渲染真实 `KeyboardView` 并截图冒烟（13 张，见 §3.5 与 `Screenshots/`）。
> **嵌入状态**：已作为 `SlimeWorksKeyboard` target 加入 `ios/Runner.xcodeproj`（源码/配置相对引用本目录），由 Runner target 依赖并嵌入 `Runner.app/PlugIns/SlimeWorksKeyboard.appex`；模拟器 SDK 的 Runner 工程扩展 target 编译通过（`xcodebuild -project ios/Runner.xcodeproj -scheme SlimeWorksKeyboard ...`），Xcode 工程产物 Info.plist 展开为 `SlimeWorksKeyboard.KeyboardViewController` / `com.apple.keyboard-service`。
> **真机状态**：iPhone 13 Pro Max（iOS 27.2.1）安装发布构建 699 后，已在系统设置「添加新键盘…」加入并切换显示，扩展进程正常拉起并接收触摸（见 §4.2）。**未完成/未验证**：尚未实测中文候选上屏（`textDocumentProxy` 插入、`returnKeyType`/`documentContextBeforeInput`、长按连发、横竖屏、VoiceOver）、Full Access 开关、真机内存峰值、签名后的 App Group 真实读取；未接入 `librime` iOS 静态库；未接入节点在线联想、选词上报、真实剪切板解密/系统剪贴板复制；详见 §10。**不得视为已验收。**

---

## 1. 交付范围与实现对照

| PRD / 任务要求 | 实现位置 | 说明 |
|---|---|---|
| `UIInputViewController` 扩展壳、横竖屏/安全区/地球键/听写避让 | `Sources/KeyboardViewController.swift` | 内容约束到 `view.safeAreaLayoutGuide`；高度 = 推荐内容高 + 上下安全区（优先级 999）；`needsInputModeSwitchKey` 为真时底行显示地球键（`advanceToNextInputMode()`）；听写由系统提供，扩展不绘制，底部安全区已避让 |
| Info.plist：`com.apple.keyboard-service`、显示名「SlimeWorks 拼音」、`PrimaryLanguage=zh-Hans`、`RequestsOpenAccess=true` | `SlimeWorksKeyboard/Info.plist` | bundle id `com.gleamslime.works.ime.ios.keyboard`；`RequestsOpenAccess=true` 用于申请「允许完全访问」：系统设置「键盘」列表中该键盘出现箭头入口，用户点入后可打开开关；见 §3 构建产物 Info.plist 回读 |
| `.xcodeproj` 独立可构建（ruby xcodeproj gem 生成） | `scripts/gen_xcodeproj.rb` → `SlimeWorksKeyboard.xcodeproj/` | 无 CocoaPods；`build.sh` 封装 `xcodebuild` 与 `swiftc -typecheck`；另含可选 `SlimeWorksKeyboardHarness` 冒烟 App target（不属于 `.appex`） |
| 主题 Token 从 `native/shared/themes/*.json` 读取（构建时拷贝） | `Sources/Theme.swift`、`Sources/Theme+UIKit.swift` | 工程 Resources 阶段直接引用 `../shared/themes/slime_works.json`、`black_cat_pink.json`，产物中位于 `.appex/` 根；JSON 缺失/损坏回退内置 `slime_works` 色板 |
| QWERTY 字母布局、Shift、退格长按重复、空格、强调色回车、`123`、Emoji、地球键 | `Sources/KeyboardLayout.swift`、`KeyCapView.swift`、`KeyboardView.swift` | 面板：字母 / 符号 / 数字小键盘 / Emoji；键帽圆角/轻阴影/按压缩放/变色；Shift 单次生效；**字母键上划输入数字与符号**（键顶小字提示，上划高亮并输入次字符）；**空格右侧「中/英」切换键**（英文直输、中文走拼音） |
| 工具栏 11 个图标入口 | `Sources/ToolbarView.swift` | 设置、键盘、表情、文字样式、颜文字、对话、主题、贴纸、吉祥物、布局、剪切板；SF Symbols 缺失时回退单字 |
| 候选栏：拼音串 + 横向候选 + 首候选胶囊高亮 + 混合 Emoji/数字 + `×N` 徽标 + 展开更多 | `Sources/CandidateBarView.swift`、`ClipboardPanelView.swift` | 候选胶囊复用池（上限 24）；首个候选主题色胶囊；`×N` 为个人词频累计次数；展开为底部浮层列表（最多 60 行）；无候选显示占位或 Full Access 引导 |
| 本地拼音引擎（`nihao→你好`、`shilaimu→史莱姆`、`nh→泥壕`、模糊前缀、中英混输、数字/Emoji 候选、词频覆盖） | `Sources/PinyinEngine.swift` | 纯 Foundation，可 macOS 单测；内置约 310 条词库；详见 §5 |
| 联想同步接口 `predictCandidates(preedit:context:)` | `Sources/PinyinEngine.swift` | 纯本地同步实现（下一词词表 + 个人词频 `context_prev` + 缓存上限 24）；**未实现真实 HTTP/加密/节点请求**，`node_predict` 仅预留枚举 |
| 皮肤解析（`skin_id` → 主题，缺失回退） | `Sources/Theme.swift` | `ThemeCatalog.normalizedSkinId` / `load` / `nextSkinId` |
| 黑猫吉祥物状态机与动画 | `Sources/MascotStateMachine.swift`、`MascotView.swift`、`MascotAnimator.swift` | 状态：idle / typing / backspace / submit；眼睛跟随最近按键；猫身带前爪/粉色肉垫/嘴型变化/朝向倾斜/待机呼吸；按压瞬间从右前爪锚点到键帽中心画粗手臂（accent 描边 + 白色内芯）+ 末端猫爪沿曲线移动并落键下压弹跳 + 落点波纹 + 沿路径 6 个左右交替爪印粒子（4 固定层 + 8 粒子复用池）；支持 `mascot_enabled=false`、`reduce_motion`、系统减弱动效、内存告警降级静态 |
| 内存治理 | 全部 UIKit 文件 | `didReceiveMemoryWarning` 释放粒子池/非当前皮肤/预测缓存/浮层行控件/提示定时器，吉祥物降级静态；`viewWillDisappear` 停止定时器与动画；候选胶囊、键帽、浮层行均有复用池与上限 |
| 剪切板工具栏入口 | `Sources/ClipboardPanelView.swift`、`OverlaySheetView.swift`、`KeyboardViewController.swift` | 读取共享容器只读缓存 `ime_clipboard_cache.json`；文本条目点击 `insertText`；图片/仅密文条目提示需在主应用复制；空态「请先在 SlimeWorks 主应用同步剪切板」；未开 Full Access 给出引导行；不崩溃 |
| 共享配置 `App Group group.com.gleamslime.works.widgets` 内 `ime_config.json`（`skin_id`、`mascot_enabled`、`reduce_motion`、`dict_version`、`dict_tier`、`node_predict_enabled` 等）只读 | `Sources/SharedContracts.swift`、`SharedConfigStore.swift` | 字段与 `lib/core/services/ime/ime_shared_contract.dart` 对齐；解析失败/缺失回退默认；键盘不写共享容器 |

---

## 2. 目录结构

```
native/ios-keyboard/
├── README.md
├── build.sh                       # xcodebuild（simulator/Debug/不签名）/ --typecheck / --regen
├── .gitignore                     # build/、xcuserdata 等
├── SlimeWorksKeyboard.xcodeproj/  # ruby xcodeproj gem 生成（含共享 scheme），可随时 --regen 重建
├── scripts/gen_xcodeproj.rb       # 唯一的工程生成脚本（纯源码、无 pod；同时生成扩展 target 与 Harness target）
├── Harness/                       # 可选可视化冒烟 App（不属于 .appex）：AppDelegate / HarnessViewController / Info.plist
├── Screenshots/                   # Harness 在 iPhone 16 / iOS 18.6 模拟器的真实截图（见 §3.5）
├── SlimeWorksKeyboard/
│   ├── Info.plist                 # NSExtension 声明（RequestsOpenAccess=true）
│   ├── SlimeWorksKeyboard.entitlements  # App Group + Keychain 组（复用小组件/共享凭据组）
│   ├── Resources/lite_dict.sample.txt   # lite 词库格式示例（不参与运行时加载）
│   └── Sources/
│       ├── SharedContracts.swift      # 纯逻辑：ime_config / 个人词频 / 剪切板缓存解析、相对时间
│       ├── SharedConfigStore.swift    # App Group 只读文件访问（大小/条数上限）
│       ├── Theme.swift                # 纯逻辑：主题 JSON 解析、回退、皮肤切换顺序
│       ├── Theme+UIKit.swift          # UIColor 十六进制解析、KeyboardPalette、ThemeStore 缓存
│       ├── PinyinEngine.swift         # 纯逻辑：本地全拼引擎、个人词频、联想、词典解析
│       ├── MascotStateMachine.swift   # 纯逻辑：吉祥物状态机
│       ├── KeyboardLayout.swift       # 纯逻辑：面板键位、尺寸 Token、几何布局与压缩
│       ├── KeyboardViewController.swift
│       ├── KeyboardView.swift
│       ├── KeyCapView.swift
│       ├── CandidateBarView.swift
│       ├── ToolbarView.swift
│       ├── OverlaySheetView.swift
│       ├── ClipboardPanelView.swift   # 浮层内容构建器（剪切板/颜文字/候选/引导）
│       ├── MascotView.swift
│       └── MascotAnimator.swift
└── Tests/
    ├── main.swift                 # 纯逻辑单测（命令行断言，858 项）
    └── run_tests.sh               # macOS swiftc 编译并运行
```

`ios/Runner.xcodeproj` 已新增 `SlimeWorksKeyboard` app extension target（相对引用本目录 `SlimeWorksKeyboard/Sources/*.swift`、`Info.plist`、`SlimeWorksKeyboard.entitlements`、`Keyboard.xcconfig` 与 `native/shared/themes/*.json`），并在 Runner 的 `Embed App Extensions` 中嵌入 `SlimeWorksKeyboard.appex`；未改动 `rust/`、`lib/`、`test/`、`windows/`、`macos/`、`ios/Runner`、`native/shared/themes/*`。

---

## 3. 构建与验证（真实执行结果）

环境：Xcode 27.0（27A266a）、Swift 6.4（swiftlang-6.4.0.34.1）、`iPhoneSimulator27.0.sdk`、ruby `xcodeproj 1.21.0`、macOS arm64。

### 3.1 生成工程

```bash
ruby native/ios-keyboard/scripts/gen_xcodeproj.rb
# 已生成 .../native/ios-keyboard/SlimeWorksKeyboard.xcodeproj
# 目标：SlimeWorksKeyboard（appex，bundle id com.gleamslime.works.ime.ios.keyboard，最低 iOS 16.0）
# Swift 源文件：16 个
```

### 3.2 xcodebuild（模拟器 Debug，不签名）

```bash
bash native/ios-keyboard/build.sh          # 等价于下面的 xcodebuild
# xcodebuild -project SlimeWorksKeyboard.xcodeproj -scheme SlimeWorksKeyboard \
#   -sdk iphonesimulator -configuration Debug -derivedDataPath build/DerivedData \
#   CODE_SIGNING_ALLOWED=NO build
```

真实输出（节选）：

```
** BUILD SUCCEEDED **
==> 构建成功：.../native/ios-keyboard/build/DerivedData/Build/Products/Debug-iphonesimulator/SlimeWorksKeyboard.appex
==> Bundle 内容：
Info.plist
SlimeWorksKeyboard                 # 主可执行文件（lipo: x86_64 arm64）
SlimeWorksKeyboard.debug.dylib
black_cat_pink.json
lite_dict.sample.txt
slime_works.json
```

产物 Info.plist 回读（`plutil -p` 节选）：

```
"CFBundleDisplayName" => "SlimeWorks 拼音"
"CFBundleIdentifier" => "com.gleamslime.works.ime.ios.keyboard"
"NSExtension" => {
  "NSExtensionAttributes" => {
    "IsASCIICapable" => false
    "PrefersRightToLeft" => false
    "PrimaryLanguage" => "zh-Hans"
    "RequestsOpenAccess" => true
  }
  "NSExtensionPointIdentifier" => "com.apple.keyboard-service"
  "NSExtensionPrincipalClass" => "SlimeWorksKeyboard.KeyboardViewController"
}
"MinimumOSVersion" => "16.0"
"UIDeviceFamily" => [1, 2]
```

> `build.sh` 的 Bundle 列表只打印了 `ls` 结果；`lipo -info` 显示 `x86_64 arm64`（模拟器通用二进制，Xcode 27 默认同时构建两架构）。

### 3.3 类型检查（不依赖工程）

```bash
bash native/ios-keyboard/build.sh --typecheck
# ==> swiftc -typecheck（iphonesimulator，arm64-apple-ios16.0-simulator）
# ==> 类型检查通过（16 个 Swift 文件）
# 输出 warning 计数：0
```

### 3.4 纯逻辑单元测试

```bash
bash native/ios-keyboard/Tests/run_tests.sh
```

真实输出：

```
── PinyinEngine 基础候选
── PinyinEngine 模糊前缀 / 简拼 / 大小写
── PinyinEngine 词频覆盖 ×N 徽标与个人词频
── PinyinEngine 中英混输 / 数字 / Emoji
── PinyinEngine 联想接口与缓存治理
── PinyinEngine 词典解析与 lite 词库加载
── PinyinEngine 工具函数
── Theme 解析与回退
── SharedContracts 解析
── MascotStateMachine
── KeyboardLayout 几何

全部通过：858 项断言
```

测试覆盖要点：
- `nihao → 你好`（首候选，附 👋 Emoji 混排）；`shilaimu → 史莱姆`（附 🟢）；`nh → 泥壕` 首位、`你好` 次之；对 `nh` 选一次「你好」后 `×1` 且词频覆盖到首位，三次后 `×3`；`nihao` 仍以「你好」为首。
- 模糊前缀（`nih`、`shil`）、简拼、大写归一化、preedit 上限 48、去重。
- 个人词频快照加载、半衰期折算（30 天半衰期，60 天后 1/4）、上下文命中 `你好 → 世界` 且 `contextBonus=1`、`×N` 徽标。
- 中英混输：`hello → hello`（英文兜底+补全）、`ni2 → 你2`、`ni好 → 你好`、无法解析时保留原文；数字 `12 → 12/十二/一二`；Emoji 候选。
- 联想接口、空上下文、最长后缀命中（`今天天气 → 真好`）、缓存清理、待上报队列上限 200 与内存告警裁剪到 20。
- lite 词库解析（Tab/空白/注释/非法行/权重覆盖/新增词/无效词库不破坏原词典/超过 12000 条按权重裁剪）。
- 主题：两份共享 JSON 逐字段校验、内置兜底与 `slime_works.json` 完全一致、未知皮肤回退、缺失目录回退、非法颜色/JSON 返回 nil、8 位 hex alpha。
- 共享契约：`ime_config.json` 合法/缺字段/schema 不兼容/类型异常钳制；个人词频与剪切板缓存解析（过滤无效项、密文与图片不可插入）；相对时间。
- 吉祥物状态机：idle/typing/backspace/submit 迁移、900ms 超时回待机、`submitHoldMs` 后复位并清空注视、清空立即复位、眨眼周期与按键打断、归一化坐标钳制。
- 键盘几何：推荐高度（竖屏含吉祥物 304 / 无吉祥物 276 / 横屏 220）、字母/符号/数字小键盘/Emoji 四面板行结构、键帽不越界不重叠、高度不足时压缩行高（38 → 下限 22）、零尺寸安全；**字母键上划次标签与次动作**（q→1、p→0、a→~ … l→?、z→( … m→'）、底行「中/英」紧邻空格右侧且其后仅回车；**数字小键盘** 21 键三列几何（左列 5 个运算符 + − * / = 平分总高、中间 4×3 网格 1-9/返回/0/.、右列 ⌫/↵/@/发送，列内同宽对齐、不越界、左列键高小于行高、数字键宽明显大于左列）；**符号面板**三行各 10 键（含中文标点）与底行返回/123/空格/退格/回车。

> 说明：单测只覆盖纯逻辑文件（无 UIKit 依赖）；UIKit 层另由 §3.2 编译与 §3.5 的模拟器可视化冒烟验证，**未做 UI 自动化/XCTest 快照测试**。

### 3.5 模拟器可视化冒烟（Harness，iPhone 16 / iOS 18.6）

为避免"只编译、看不到"，工程额外包含一个**可选的 Harness App target**（`Harness/`，bundle id `com.gleamslime.works.ime.ios.keyboard.harness`，复用扩展同一批 `Sources/`，不嵌入 `.appex`，不是扩展产物）。它在普通 `UIViewController` 中按 304pt 高摆放真实 `KeyboardView`，并复用与 `KeyboardViewController` 等价的按键/候选/吉祥物/浮层路径；`KeyboardView.simulatePressForDiagnostics(keyId:)` 走与真实触摸相同的 `handlePressBegan`（状态机 + 手臂 + 键位动作）。

```bash
xcodebuild -project SlimeWorksKeyboard.xcodeproj -scheme SlimeWorksKeyboardHarness \
  -sdk iphonesimulator -configuration Debug -derivedDataPath build/DerivedData build
xcrun simctl boot 38DE1F64-F29D-4C22-A25D-D2BF57D44534      # iPhone 16 / iOS 18.6
xcrun simctl install booted build/DerivedData/Build/Products/Debug-iphonesimulator/SlimeHarness.app
xcrun simctl launch booted com.gleamslime.works.ime.ios.keyboard.harness demo select
xcrun simctl io booted screenshot build/screenshots/05_select_nh_freq.png
```

启动参数：`black_cat_pink`（皮肤）、`dark`（深色）、`demo`（依次模拟按 n/i/h/a/o）、`select`（demo 后选首候选并再按 n/h）、`sheet`（展开候选浮层）、`clipboard`（剪切板浮层）、`numbers` / `symbols` / `emoji`（切数字小键盘 / 符号 / Emoji 面板）、`english`（按「中/英」切英文模式）、`swipeup`（在 `q` 键上划输入 `1`，经 `KeyCapView.onSecondaryAction` 回调链路）。

真实截图（已存 `Screenshots/`，均为 1179×2556 模拟器原图）：

| 文件 | 内容 / 验证点 |
|---|---|
| `01_initial.png` | 首次渲染（改造后）：工具栏 11 个图标、带前爪与粉色肉垫的黑猫、候选占位、QWERTY 键帽；**字母键顶部上划小字提示**（q-p 为 1-0、a-l 为 ~ ! @ # % “ & * ?、z-m 为 ( ) - _ : ; '）；底行 `符`/`123`/`😊`/`空格`/`中/英`/`换行`，**「中/英」紧邻空格右侧** |
| `02_demo_nihao.png` | 模拟输入 `nihao` 的按键瞬间：拼音串 + 候选 `你好`/`👋`/`泥壕`/`拟好`；黑猫带嘴型与倾斜，**从右前爪到 `o` 键的粗手臂（主题绿描边 + 白色内芯）+ 末端猫爪落点波纹 + 沿路径 6 个左右交替爪印** |
| `03_demo_after.png` | 动画结束：手臂/爪印消失，恢复 idle 待机（前爪搭在条带底部） |
| `04_select_nh_freq.png` | 选「你好」上屏后再输入 `nh`：`你好 ×1` 词频徽标 + 首候选胶囊，`泥壕` 次之——词频覆盖排序与 `×N` 徽标生效 |
| `05_cat_pink_light_demo.png` | `black_cat_pink` 亮色：粉色首候选胶囊 + 粉色强调回车键 + 粉色手臂/猫爪/爪印 |
| `06_cat_pink_dark_demo.png` | `black_cat_pink` 深色：深色键帽/候选栏/工具栏，黑猫带浅描边仍可辨，粉色手臂/爪印 |
| `07_sheet.png` | 「全部候选（4）」底部浮层：候选 + 来源「本地词库」、👋 注释「你好」、脚注 |
| `08_clipboard_empty.png` | 剪切板浮层空态 + 未开 Full Access 引导 + 未开启同步提示 + 「请先在 SlimeWorks 主应用同步剪切板」 |
| `09_numbers.png` | `123` 数字小键盘（参考布局）：左列 `+` `−` `*` `/` `=` 5 键平分总高；中间 4×3 网格 `1-9` / `返回` `0` `.`；右列 `⌫`、`↵`、`@`、强调色 `换行`（发送） |
| `10_emoji.png` | Emoji 面板：3×6 网格 + `ABC`/空格/退格/换行 |
| `11_symbols.png` | `符` 符号面板：三行各 10 键（中文标点 ，。？！：；、…~" / 括号引号 【】《》“”‘’ / 运算符 -_+=/@#%&*）+ 底行 `返回`/`123`/空格/退格/`换行` |
| `12_english.png` | 按「中/英」切英文模式：键帽显示 `英/中` 且「英」高亮为主题绿、Toast「英文模式」、候选栏占位「英文模式 · 点击「中/英」切回中文」 |
| `13_swipeup_q_1.png` | 在 `q` 键上划：通过上划回调输入次字符 `1`，上方已上屏文本预览显示 `1`（验证上划从 `KeyCapView` 到键位动作的完整链路） |

> 冒烟覆盖的是 `KeyboardView` 及其回调路径（真实 `UIKit` 渲染、`Core Animation` 手臂/粒子、主题、浮层）；**不覆盖** `.appex` 被系统作为键盘调起、`textDocumentProxy`、安全区真实 inset、带签名设备上的 Full Access 箭头/开关显示与签名后的 App Group 读取，也**未覆盖**横屏运行时（横屏仅单测几何）。

---

## 4. 嵌入 Runner 工程（已完成）与设备启用

### 4.1 仓库内的集成方式

- `ios/Runner.xcodeproj` 新增 `SlimeWorksKeyboard` app extension target（bundle id `com.gleamslime.works.ime.ios.keyboard`，最低 iOS 15.0，`APPLICATION_EXTENSION_API_ONLY=YES`，`SWIFT_VERSION=5.0`），仍以 `native/ios-keyboard/SlimeWorksKeyboard/` 为单一源码来源，未复制维护第二份源码。
- Runner target 通过 `PBXTargetDependency` 依赖该 target，并在现有 `Embed App Extensions` 阶段嵌入 `SlimeWorksKeyboard.appex`（`RemoveHeadersOnCopy`，安装后位于 `Runner.app/PlugIns/SlimeWorksKeyboard.appex`）。
- 扩展 target 的 `Info.plist` 使用本目录 `SlimeWorksKeyboard/Info.plist`（`NSExtensionPointIdentifier=com.apple.keyboard-service`、`PrimaryLanguage=zh-Hans`、`RequestsOpenAccess=true`（申请完全访问，系统键盘列表显示箭头入口，由用户开启）、显示名「SlimeWorks 拼音」），`NSExtensionPrincipalClass=$(PRODUCT_MODULE_NAME).KeyboardViewController` 在目标 `PRODUCT_MODULE_NAME=SlimeWorksKeyboard` 下展开为 `SlimeWorksKeyboard.KeyboardViewController`。
- Entitlements 使用 `SlimeWorksKeyboard/SlimeWorksKeyboard.entitlements`：App Group `group.com.gleamslime.works.widgets` 与 Keychain 组 `$(AppIdentifierPrefix)com.gleamslime.works.shared`（与 Runner / Widget 一致，不新增 App Group）；主题 JSON 从 `native/shared/themes/` 加入扩展 Copy Bundle Resources。
- `Keyboard.xcconfig` 仅 `#include "../../../ios/Flutter/Generated.xcconfig"`，让扩展复用主工程的 `FLUTTER_BUILD_NAME`/`FLUTTER_BUILD_NUMBER` 作为版本号。
- 扩展无需链接任何 pod，`ios/Podfile` 未改动。

### 4.2 设备上启用键盘

1. 用包含该扩展的签名包安装（Xcode Run / Ad Hoc / TestFlight / App Store；确认包内存在 `Runner.app/PlugIns/SlimeWorksKeyboard.appex`）。
2. 打开「设置 → 通用 → 键盘 → 键盘 → 添加新键盘…」，**点一下**「SlimeWorks 拼音」把它加入键盘列表（首次安装后系统才会扫描到该扩展，且仅出现在「添加新键盘…」候选里，未点选加入前不会出现在地球键切换列表；若之前装过不含扩展的包，请删除旧 App 重装或重启设备）。
3. 在「设置 → 通用 → 键盘 → 键盘」列表中点该键盘右侧箭头进入详情，按需打开「允许完全访问」（`RequestsOpenAccess=true` 系统才会显示此箭头；是否显示与开关状态需在真机安装后确认，见 §10）；在输入框长按/连点地球键切换到 SlimeWorks 拼音。iOS 没有「设为默认系统键盘」的开关，第三方键盘只能加入列表后通过地球键切换。

**真机实测（2026-01-02）**：iPhone 13 Pro Max（iOS 27.2.1）安装发布构建 699（`Runner.app/PlugIns/SlimeWorksKeyboard.appex`）后，在「添加新键盘…」点选加入，随后在 QQ 输入框切到该键盘。设备日志显示 `QQ` 请求扩展 `com.gleamslime.works.ime.ios.keyboard` 后，系统拉起 `SlimeWorksKeyboard` 进程（`Runner.app/PlugIns/SlimeWorksKeyboard.appex/SlimeWorksKeyboard`，arm64，签名与 App Group / Keychain entitlements 正常），并持续接收 `InputUI` 下发的触摸事件，键盘可正常显示与操作。中文候选上屏、`textDocumentProxy` 插入、内存峰值等仍未单独验证。

### 4.3 签名要求

- 扩展需要独立 App ID `com.gleamslime.works.ime.ios.keyboard` 的 provisioning profile，并在该 App ID 下开通 App Groups（`group.com.gleamslime.works.widgets`）与 Keychain Sharing（`768STVFH48.com.gleamslime.works.shared`）。
- 本地 Xcode 使用 Automatic Signing + Team `768STVFH48` 时会为扩展自动签名；命令行/CI 走 Manual Signing，需要在 GitHub Secrets 配置 `IOS_KEYBOARD_PROVISIONING_PROFILE`（base64 单行 mobileprovision，对应上面的 bundle id）。未配置该 secret 时 `release.yml` 会以 `IOS_KEYBOARD_ENABLED=false` 跳过嵌入并输出 `::warning::`，此时安装包不会包含键盘扩展，系统设置也不会出现该键盘。

## 5. 中文输入引擎（本地兜底）

`PinyinEngine`（`Sources/PinyinEngine.swift`，纯 Foundation，不依赖 `librime`）：

- **输入状态**：`preedit` 仅接受 `a-z`、`0-9`、`'`，最长 48；数字键进入组合串（候选为原文/逐位读法/数值读法 0–99），标点/Emoji/颜文字直接上屏（若正在组合先提交首候选）。
- **候选生成顺序**：
  1. 全拼精确匹配（权重 = 词条 `weight`）；
  2. 模糊前缀（`entry.pinyin.hasPrefix(input)`，权重 × `0.45 + 0.25 × 输入长度/词长`）；
  3. 简拼首字母（`nh → 泥壕/你好`，使用 `shortWeight`；仅输入长度 ≥ 2）；
  4. Emoji 混排：取权重靠前的最多 4 个中文候选，查 `emojiByWord`，基础分 × 0.45；
  5. 英文：无任何拼音命中时按原文兜底（基础分 1000）+ 内置英文词前缀补全（最多 6 个）；拼音与英文同形（内置英文表命中）时附加原文候选（低权重）。
- **中英/数字混输**：`ni2 → 你2`（字母段最佳中文 + 数字，最多 2 个）+ 原文；含非 ASCII 或符号（如 `ni好`）时按连续字母段/其它段拆分，字母段解析为首候选后拼接，解析失败保留原文。
- **统一排序**（与 PRD 公式同语义，本地兜底实现；节点侧 Rust 为权威实现）：
  `final_score = base / max_base + 0.8 × ln(1 + decayed_user_freq) + 1.2 × context_match_bonus`
  - `base / max_base` 为本次候选内归一化基础分；
  - `decayed_user_freq`：个人词频衰减权重（30 天半衰期；只读快照按 `last_used_at_ms` 折算，会话内每选一次 +1）；
  - `context_match_bonus = 1`：该候选的个人词频记录中 `context_prev` 是当前上下文的非空后缀。
  - 并列时按基础分、再按词典/生成顺序稳定排序。
- **`×N` 徽标**：`Candidate.badgeCount = userFreq`（个人模型累计选择次数，不是连击）；`userFreq == 0` 不显示。
- **选词**：`select(candidate, context:, nowMs:)` 返回上屏文本、清空组合串、记录累计次数/衰减权重/上下文并生成内存 `SelectionEvent`（队列上限 200，内存告警裁剪到 20）。**不写共享容器、不上报节点**。
- **联想**：`predictCandidates(preedit:context:)` 同步；`preedit` 为空时基于 `context` 末尾最长后缀命中内置 `nextWords`（如 `你好 → 世界/吗/呀/👋`），并合并个人词频 `context_prev` 命中（`source=user_history`）；结果缓存上限 24，选词/换词典/内存告警时失效。
- **未接入**：`librime`、`librime-predict`、`node_predict` 在线联想、词频上报（`ime_report_selection`）、`ime_sync_user_model`。整个扩展**没有任何网络请求代码**（不 import/调用 URLSession/CFNetwork），因此未开 Full Access 时不会发起网络请求这一约束在实现上天然成立。

### 5.1 内置词库与 lite 词库

- 内置兜底词典约 310 条（312 条 `d(...)` 定义，含同一拼音多候选）（`PinyinEngine.builtinEntries`），覆盖：PRD 示例（`ni hao` 你好/泥壕/拟好、`shi lai mu` 史莱姆）、高频单音节、常用词/短语、输入法界面词、常见地名/品牌词、中文数字读法等。
- 外部 lite 词库：只读共享容器 `ime/dict/lite/current.txt`，格式（UTF-8 文本）：

```
# 注释行
拼音（音节间可空格）<TAB>候选词<TAB>基础权重<数字> [<TAB>简拼权重]
ni hao	你好	1000	280
ni hao	泥壕	260	360
python	派森	600
```

  - 解析规则：Tab 分隔优先（拼音可含空格）；无 Tab 时接受空白分隔 3–4 列（拼音不含空格）；同 `(拼音, 词)` 覆盖内置权重；新词追加。
  - 资源上限：文件 ≤ 4 MB、有效行 ≤ 20000、合并后条目 ≤ 12000（超出按基础权重裁剪）；非法行跳过；整文件无有效条目时保持原词典。
  - 读取失败/缺失 → 使用内置词库（状态占位显示「内置离线词库」）。
  - 格式为**本次实现自定义**（节点 `lite` 词库当前为 tar 包，尚无既有文本格式约定；主应用落盘链路尚未实现），`Resources/lite_dict.sample.txt` 仅为示例。

---

## 6. 主题与皮肤

- 主题文件：`native/shared/themes/slime_works.json`（SlimeWorks 协调）、`black_cat_pink.json`（黑猫粉灰），`schema_version=1`，各含 `light` / `dark` 两套 Token：`background`、`key_background`、`function_key_background`、`key_pressed`、`key_text`、`text_secondary`、`candidate_background`、`candidate_selected_background`、`candidate_selected_text`、`accent`、`border`、`shadow`、`corner_radius_key`、`corner_radius_candidate`（颜色为 `#RRGGBB` 或 `#RRGGBBAA`）。
- 加载：`ThemeCatalog.load(skinId:searchDirectories:)` 在目录中查找 `<id>.json` 或 `themes/<id>.json`；扩展内用 `Bundle.resourceURL` / `Bundle.bundleURL`。未知 `skin_id` 归一化为 `slime_works`；文件缺失/损坏返回内置兜底色板并保留请求的 id（`source = "fallback"`）。
- 深/浅色：`KeyboardViewController` 按 `traitCollection.userInterfaceStyle` 选 `light` / `dark`，`traitCollectionDidChange` 时重刷全部键帽、候选胶囊、工具栏、吉祥物、浮层。
- 会话内主题按钮：在 `slime_works ↔ black_cat_pink` 间切换（`ThemeCatalog.nextSkinId`），只改内存，不写共享容器（与「键盘扩展只读」一致）。持久皮肤以主应用写入的 `ime_config.json.skin_id` 为准。
- 键帽圆角取 `corner_radius_key`，候选胶囊取 `corner_radius_candidate`；强调键/Shift 激活/首候选胶囊用 `candidate_selected_background` + `candidate_selected_text`；阴影取 `shadow`（含 alpha）。

---

## 7. 共享容器只读约定

App Group：`group.com.gleamslime.works.widgets`（`ImeSharedConfig.appGroupIdentifier`）。`SharedConfigStore.containerURL()` 通过 `FileManager.containerURL(forSecurityApplicationGroupIdentifier:)` 获取；缺 entitlement/未签名模拟器下返回 nil → 全部使用默认值，不崩溃。

| 文件（相对容器根） | 来源 | 说明 |
|---|---|---|
| `ime_config.json` | **既有契约**（`lib/core/services/ime/ime_shared_contract.dart`，`schema_version=1`） | 读取 `node_mode`、`node_id`、`node_endpoint`、`node_predict_enabled`、`predict_timeout_ms`、`skin_id`、`mascot_enabled`、`reduce_motion`、`dict_version`、`dict_tier`、`dict_sha256`、`dict_installed_at_ms`、`clipboard_enabled`、`clipboard_realtime`、`clipboard_poll_ms`、`clipboard_max_items`、`clipboard_retention_days`、`updated_at_ms`。解析规则对齐 Dart：`schema_version != 1` 或 `node_id` 缺失/空白 → 整体回退默认；超范围数值钳制（`predict_timeout_ms` 80–500、`clipboard_poll_ms` 500–5000、`clipboard_max_items` 1–5000、`clipboard_retention_days` 1–365）。文件读取上限 128 KB |
| `ime/dict/lite/current.txt` | **本次自定义格式**（节点 lite 包落盘尚未实现） | lite 词库文本，见 §5.1 |
| `ime/personal_freq.json` | **本次自定义格式，主应用尚未写入** | `{"schema_version":1,"node_id":"local","entries":[{"text":"泥壕","count":3,"last_used_at_ms":1767000000000,"context_prev":"你好"}]}`；仅当 `node_id` 与 `ime_config.json.node_id` 相同才载入（按节点隔离）；最多 5000 条；缺失时仅使用会话内词频 |
| `ime_clipboard_cache.json` | **本次自定义格式，主应用尚未写入** | `{"schema_version":1,"node_id":"local","entries":[{"id":"...","kind":"text","preview":"...","text":"...","source_device":"iPhone","created_at_ms":1767000000000,"size_bytes":12,"encrypted":false}]}`；`kind=text` 且带明文 `text` 的条目可点击上屏；仅含密文（无 `text`）的文本条目提示在主应用复制；`kind=image` 提示需在主应用复制；未知类型不可插入；最多展示 30 条 |

- 键盘**从不写入**共享容器（无 `write`/`createFile` 调用，仅 `Data(contentsOf:)` 只读）。
- Full Access：`hasFullAccess` 用于状态占位提示（未开启时「未开启「允许完全访问」· 仅本地输入（点此查看引导）」）与剪切板浮层提示；未开启时仍尝试只读共享容器（按 Apple 规则可读），失败回退默认。
- 个人词频只读快照的格式（`personal_freq.json`、`ime_clipboard_cache.json`）均为**本地约定**，后续主应用侧写入实现时需与本 README 对齐或同步调整解析。

---

## 8. 自绘 UI 与交互要点

- **视图层级**：`view`（主题背景色，铺满含底部安全区）→ `KeyboardView`（约束到 `safeAreaLayoutGuide`）：`toolbarView` / `mascotView` / `candidateBar` / `keyArea`（键帽）+ 顶层 `effectLayer`（手臂/爪印粒子）+ `toastLabel` + 按需 `OverlaySheetView`。仅外层用 Auto Layout，内部手动 frame（避免每键约束重建）。
- **高度**：竖屏 工具栏 36 + 吉祥物 28（可关）+ 候选栏 44 + 键区 4×42 + 间距 = **304**（不含安全区）；关闭吉祥物 276；横屏（垂直 SizeClass 紧凑）工具栏 30 + 候选 36 + 键区 4×34 = **220**，隐藏吉祥物条。控制器请求高度 = 上述 + `safeAreaInsets.top + bottom`（优先级 999）；系统给到的高度更小时，`KeyboardLayoutCalculator.layout` 按可用高度压缩行高（下限 22pt）并垂直居中。
- **键帽**：`KeyCapView` 为 `UIView` + `UILabel`（主文字 + 上划提示小字）/`UIImageView`；圆角/阴影/背景来自主题；按下 `transform 0.95`、阴影消失、背景变 `key_pressed`（强调键变 accent 0.82）；退格按下即删一次，0.42s 后每 0.085s 连发；滑出键帽取消（已上划时不取消）。SF Symbols：`shift`/`shift.fill`、`delete.left`、`globe`、`return`（数字面板 `↵`），缺失时回退文字。
- **上划输入**：字母键 `KeySpec.secondaryLabel/secondaryAction` 携带次字符与动作，键帽顶部绘制次要标签（`text_secondary` 色，主文字略收窄下移）；在键帽内竖直上划超过 `max(8, 0.26×键高)` 且竖向位移 ≥ 横向 0.75 倍时进入上划态（次标签变 `accent` 放大 1.12、主文字 alpha 0.35），松手派发次动作（数字/符号直接上屏并提交当前拼音），不上屏主字母。
- **中英文切换**：「中/英」位于空格右侧、回车左侧；点击切换 `isEnglishMode`（当前激活字以 `accent` 粗体高亮，另一字与 `/` 为次要色），切到英文前先提交未上屏拼音；英文模式下字母直接上屏（受 Shift 影响大小写）不进拼音，数字/符号/空格/回车语义不变；状态占位显示「英文模式 · 点击「中/英」切回中文」并 Toast 提示。
- **面板**：字母（`qwertyuiop` / `asdfghjkl` / Shift+`zxcvbnm`+退格 / `符`、`123`、`😊`、[地球]、空格、`中/英`、回车）；符号（三行各 10 键：中文标点/括号引号/运算符，直接上屏；底行 `返回`/`123`/[地球]/空格/退格/回车）；数字小键盘（`numberPadColumns`：左列 `+` `−` `*` `/` `=` 5 键平分 4 行网格总高；中间 4×3 网格 `1-9` / `返回` `0` `.`；右列 `⌫`、`↵`（回车图标）、`@`、强调色发送键（按 `returnKeyType` 显示文案）；数字与符号直接上屏）；Emoji（3×6 网格 + `ABC`/空格/退格/回车）。切换面板时释放旧面板键帽视图（数量上限约 32 个键帽视图），复用的键帽通过 `updateSpec` 更新语义与显示。
- **候选栏**：左侧拼音串（`byTruncatingHead`，宽度 ≤ 32%）；横向 `UIScrollView` 内 24 个复用胶囊（首候选主题胶囊 + 加粗；`×N` 小号上标；Emoji 候选字号 +3）；候选数 ≥ 3 时右侧出现 `⌄` 展开浮层（全部候选 + 注释/来源/已选次数，最多 60 行）；无拼音无候选时显示一行占位（未开 Full Access 为可点击引导，否则为词库状态提示）。
- **回车键**：按 `textDocumentProxy.returnKeyType` 显示「发送 / 前往 / 搜索 / 完成 / 下一项 / 换行」；强调色背景 = 主题 `accent`（slime_works 绿 / 黑猫粉）。正在组合时按回车/空格先提交首候选；无组合时回车插入 `\n`。
- **工具栏**：设置（状态说明浮层）、键盘（切回字母）、表情（切 Emoji 面板）、文字样式（说明浮层）、颜文字（10 条可点击上屏）、对话（未接入说明浮层）、主题（会话内切换皮肤 + Toast）、贴纸（未接入说明）、吉祥物（会话内开关 + 重算高度）、布局（说明浮层）、剪切板（历史浮层）。未接入项只给出明确说明，不伪装可用。

---

## 9. 吉祥物互动层与内存治理

- **状态机**（`MascotStateMachine`，纯逻辑）：
  - `keyPress(target)` → `typing`，`isSweating=true`，`eyeTarget=归一化按键中心`；无输入 900ms 后 `tick` 回 `idle` 并停止流汗。
  - `backspace(target)` → `backspace`（流汗、看向退格键）；900ms 无输入回 `idle`。
  - `submit` → `submit`（停止流汗、眯眼）；保持 520ms 后回 `idle` 且清空 `eyeTarget`。
  - `clear` → 立即 `idle`、清空 `eyeTarget`（退格清空组合串、外部清空时调用）。
  - 待机：每 3200ms 眨眼 140ms；按键打断眨眼。
- **黑猫绘制**（`MascotView`，纯 `CAShapeLayer`，无位图）：耳朵/脸/内耳/前爪（两只搭在条带底部的黑色小爪 + 粉色肉垫）/嘴型（idle 微笑弧线、typing 小张嘴、backspace 大张嘴、submit 大笑）/鼻子/眼白（主题 `accent`）/瞳孔（随 `eyeTarget` 在眼内偏移，待机缓慢左右扫视）/高光/汗珠（`#5AC8FA`，流汗时 0.9s 透明度 + 位移循环）。条带高度 28，猫头直径 26，位于条带右侧；`catLayer` 用 `anchorPoint` 围绕猫心做朝向倾斜（typing/backspace 按最近按键方向 ±0.075 rad，逐帧平滑）与待机呼吸缩放（±1.4%）；`shoulderAnchor(in:)` 返回右前爪位置（相对猫包围盒 `(0.68, 0.94)`）。
- **手臂与猫爪**（`MascotAnimator`，挂在 `KeyboardView.effectLayer`）：
  - 固定 4 个专属层：`armLayer`（主题 `accent` 描边，线宽 5，圆头圆角）+ `armCoreLayer`（白色 0.75 内芯，线宽 1.8）+ `pawLayer`（末端 13×13 猫爪，accent 填充 + 白色描边 + 阴影）+ `impactLayer`（落点 22×22 波纹圆环）。
  - 按键按下瞬间由 `KeyCapView.onPressBegan` 触发（不等抬手）：从猫右前爪锚点到键帽中心（`keyCenterCache` 换算到 `KeyboardView` 坐标）生成三次贝塞尔曲线（`lift = clamp(16…72, 0.20|dx| + 0.30|dy|)`，控制点先略上拱再落到键帽）；手臂 `strokeEnd 0→1` 0.16s（easeOut）→ 保持 0.12s → 0.20s 淡出，内芯同步。
  - 末端猫爪 `pawLayer` 沿同一路径移动（`CAKeyframeAnimation.path`，0.16s），按曲线切线旋转朝向，落点缩放序列 `0.35→1.0→1.18→0.86→1.0→0.72` 做下压弹跳；落键瞬间 `impactLayer` 圆环从 0.25 扩到 1.5 倍并淡出（0.30s）。
  - 沿曲线 `t = 0.18 … 0.94` 布置 6 个爪印粒子（掌垫 + 4 趾，左右交替偏移 ±4pt、按切线旋转、随手臂前进依次出现），0.62s 内淡入 → 停留 → 缩小消散。
  - **图层上限**：4 个固定层 + 8 个爪印粒子层（复用池、轮转覆盖），触发多少次都不新增图层。
  - `mascot_enabled=false`：`MascotView` 隐藏、条带高度为 0、`handlePressBegan` 直接返回，无任何吉祥物动画。
  - `reduce_motion`（共享配置）或 `UIAccessibility.isReduceMotionEnabled`：`MascotAnimator.isReducedMotion=true` 不生成手臂/粒子；`MascotView` 停止定时器、固定平视睁眼、不流汗。
  - `setMascotEnabled`/`setReduceMotion` 由控制器在启动与会话内开关时调用。
- **内存治理清单**：
  - `didReceiveMemoryWarning` → `KeyboardView.enterLowMemoryMode()`：`MascotAnimator.releaseParticleCaches()`（移除并释放 8 个粒子层，此后不再生成粒子，仅保留单层手臂描边或静态）、`MascotView.degradeToStatic()`（停定时器、清状态、冻结为静态图标）、关闭并释放浮层行控件、清空 Toast 定时器；`PinyinEngine.handleMemoryWarning()`（清联想缓存、待上报队列裁剪到 20、`entries` 超过 2000 条按衰减权重裁剪）；`ThemeStore.purge(keeping:)` 仅保留当前皮肤定义。
  - `viewWillDisappear` → `KeyboardView.stopAnimations()`：停吉祥物定时器、取消手臂/粒子动画、清 Toast 定时器。
  - 吉祥物定时器（20Hz）只在 `viewDidAppear` 且未降级/未减弱动效时启动；`isVisible` 控制开关吉祥物后是否重启。
  - 候选胶囊复用池 ≤ 24；键帽只保留当前面板（≤ 32 个视图）；浮层行控件池常驻 ≤ 24（展开 60 行后收起即释放多余行）；词典合并 ≤ 12000 条；个人词频快照 ≤ 5000 条；联想缓存 ≤ 24 项；共享文件读取上限 128 KB / 1 MB / 4 MB。
- **尚未验证**：真实内存峰值（PRD 目标 ≤ 55 MB）需真机 Instruments 实测，本次未测。

---

## 10. 未完成、限制与未验证项（不得视为已验收）

**功能未实现 / 仅占位**
1. 未接入 `librime` / `librime-predict` iOS 静态库；`PinyinEngine` 是内置约 310 条的手写最小词库与简化组合逻辑，不是完整拼音引擎。
2. 未实现节点在线联想（`ime_predict`）、`node_predict_enabled` 仅被读取未生效、`node_predict` 来源仅预留枚举；无任何网络代码与加密实现。
3. 未实现选词事件上报（`ime_report_selection`）、 `ime_sync_user_model`、个人词频跨启动持久化：事件只在内存队列（上限 200），键盘不写共享容器。
4. `ime/personal_freq.json` 与 `ime_clipboard_cache.json` 的格式是本次自定义的本地约定，主应用尚未写入；合入前需与主应用侧对齐。
5. 剪切板：不负责端到端解密；仅密文文本、图片条目无法在键盘内上屏/复制到系统剪贴板（需主应用复制；`UIPasteboard` 复制能力未实现）；主应用尚未落盘缓存文件时浮层只显示空态引导。无实时剪切板采集/轮询。
6. 工具栏「文字样式 / 对话 / 贴纸 / 布局」为说明浮层占位；「设置」打开的是键盘内状态说明，不跳转系统设置/主应用（`extensionContext?.open` 在键盘扩展内不可靠）。
7. Emoji 面板为 18 个常用 Emoji 的简化网格，非完整 Emoji 键盘；颜文字为 10 条内置列表。
8. 双拼、九宫格、滑动选词、光标移动、手写、听写、贴纸、AI 对话均未实现（PRD 列为 P1/P2 或非目标）。
9. 未提供宿主 App target；仅构建 `.appex`。
10. 上划符号仅覆盖 26 个字母键（符号/数字面板本身无上划）；英文模式仅直输字母，无英文联想/纠错；数字面板 `↵` 与强调回车键都执行回车动作。

**未执行的验证（风险）**
1. **`.appex` 真机运行已部分验证**：iPhone 13 Pro Max（iOS 27.2.1）安装发布构建 699 后，扩展进程从 `Runner.app/PlugIns/SlimeWorksKeyboard.appex` 正常拉起、键盘显示并接收系统触摸事件（§4.2），但以下仍**未实测**：`UIInputViewController` 生命周期与高度约束被系统接受的情况、安全区真实 inset（刘海/灵动岛/横屏左右安全区）、地球键 `advanceToNextInputMode()`、`textDocumentProxy.insertText/deleteBackward` 中文候选上屏与 `returnKeyType`/`documentContextBeforeInput`、长按连发（Timers）、横竖屏旋转（横屏仅单测几何）、真实触摸下的按压反馈与 `touchesMoved` 取消、VoiceOver；模拟器侧仍仅有 Harness 渲染 `KeyboardView` 截图（§3.5）。
2. **未做真实 App Group 读取验证**：`CODE_SIGNING_ALLOWED=NO` 模拟器构建无签名/entitlement 生效，`containerURL` 预计返回 nil 并走默认配置路径；带 Team 签名的真机/模拟器读取 `ime_config.json`、lite 词库、个人词频、剪切板缓存未实测。剪切板浮层仅验证了空态（Harness 传入 `snapshot: nil`），带数据的文本插入/图片提示/密文提示未做运行时验证。
3. **Full Access 申请已配置但真机开关未实测**：`Info.plist` 的 `RequestsOpenAccess=true`（`scripts/ci/widget_release.py` 已校验），系统「键盘」列表应出现箭头入口并可打开「允许完全访问」；但尚未在真机复核箭头是否显示、`hasFullAccess` 是否随开关变化。
4. **未做内存红线实测**（PRD 目标峰值 ≤ 55 MB、`didReceiveMemoryWarning` 实际触发路径）；仅静态保证图层/缓存/队列有上限，未用 Instruments 测量。
5. 未做无障碍（VoiceOver 朗读键名/候选徽标）与动态字体实测；键帽已设置 `accessibilityLabel`。
6. 真机 Ad Hoc 签名安装已在发布构建 699 验证通过；SideStore/自签安装与 iOS 16 真机兼容性未验证（当前仅用 Xcode 27 / iOS Simulator 27.0 SDK 编译，部署目标 16.0）。
7. 已与 Runner 主工程联合构建并随发布包嵌入（构建 699，见 §4）；独立 xcodeproj 构建仍保留。

---

## 11. 文件清单

```
native/ios-keyboard/README.md
native/ios-keyboard/build.sh
native/ios-keyboard/.gitignore
native/ios-keyboard/scripts/gen_xcodeproj.rb
native/ios-keyboard/Harness/AppDelegate.swift
native/ios-keyboard/Harness/HarnessViewController.swift
native/ios-keyboard/Harness/Info.plist
native/ios-keyboard/Screenshots/01_initial.png … 13_swipeup_q_1.png（13 张模拟器截图）
native/ios-keyboard/SlimeWorksKeyboard.xcodeproj/project.pbxproj
native/ios-keyboard/SlimeWorksKeyboard.xcodeproj/xcshareddata/xcschemes/SlimeWorksKeyboard.xcscheme
native/ios-keyboard/SlimeWorksKeyboard.xcodeproj/xcshareddata/xcschemes/SlimeWorksKeyboardHarness.xcscheme
native/ios-keyboard/SlimeWorksKeyboard/Info.plist
native/ios-keyboard/SlimeWorksKeyboard/SlimeWorksKeyboard.entitlements
native/ios-keyboard/SlimeWorksKeyboard/Resources/lite_dict.sample.txt
native/ios-keyboard/SlimeWorksKeyboard/Sources/SharedContracts.swift
native/ios-keyboard/SlimeWorksKeyboard/Sources/SharedConfigStore.swift
native/ios-keyboard/SlimeWorksKeyboard/Sources/Theme.swift
native/ios-keyboard/SlimeWorksKeyboard/Sources/Theme+UIKit.swift
native/ios-keyboard/SlimeWorksKeyboard/Sources/PinyinEngine.swift
native/ios-keyboard/SlimeWorksKeyboard/Sources/MascotStateMachine.swift
native/ios-keyboard/SlimeWorksKeyboard/Sources/KeyboardLayout.swift
native/ios-keyboard/SlimeWorksKeyboard/Sources/KeyboardViewController.swift
native/ios-keyboard/SlimeWorksKeyboard/Sources/KeyboardView.swift
native/ios-keyboard/SlimeWorksKeyboard/Sources/KeyCapView.swift
native/ios-keyboard/SlimeWorksKeyboard/Sources/CandidateBarView.swift
native/ios-keyboard/SlimeWorksKeyboard/Sources/ToolbarView.swift
native/ios-keyboard/SlimeWorksKeyboard/Sources/OverlaySheetView.swift
native/ios-keyboard/SlimeWorksKeyboard/Sources/ClipboardPanelView.swift
native/ios-keyboard/SlimeWorksKeyboard/Sources/MascotView.swift
native/ios-keyboard/SlimeWorksKeyboard/Sources/MascotAnimator.swift
native/ios-keyboard/Tests/main.swift
native/ios-keyboard/Tests/run_tests.sh
```

`native/ios-keyboard/build/` 为构建产物目录（`build.sh` 输出，已 `.gitignore`，不随源码交付）。
