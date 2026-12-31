# SlimeWorks Windows 原生层（M3 源码交付）

> **重要声明：本目录全部 Windows 代码与脚本均未在 Windows 上编译、链接或运行验证。**
> 编写环境为 macOS（无 MSVC / Windows SDK）。本目录交付的是可审查的 C++/Win32/TSF 源码、构建/注册脚本与
> 验收步骤；**不是**已构建或已验收的产物。对应 PRD `docs/PRD/2026-12-31-跨平台中文输入法与统一联想键盘-prd.md`
> 的 M3（Windows TSF x64/x86 壳 + 桌面剪切板监听）与子 issue #202 / #207。

## 1. 交付内容

| 目录 | 内容 | 产物（Windows 构建后） |
|---|---|---|
| `SlimeWorksTSF/` | TSF 文本服务：COM/TSF 骨架、`ITfTextInputProcessor(Ex)`、`ITfThreadMgrEventSink`、`ITfKeyEventSink`、`ITfCompositionSink`、`ITfTextEditSink`、`ITfDisplayAttributeProvider`、占位拼音引擎、GDI+ 自绘分层候选窗、主题读取、注册/注销 | `out/x64/SlimeWorksTSF64.dll`、`out/x86/SlimeWorksTSF32.dll` |
| `SlimeWorksClipboard/` | Win32 剪切板：`AddClipboardFormatListener` 监听线程、文本/PNG/DIB(V5) 读取写入、敏感标记排除、自身写入回环抑制、C ABI `sw_clipboard_*`、Flutter `MethodChannel` 适配器、手动验收工具 | `out/x64/SlimeWorksClipboard.dll`（+ `.lib`）、`out/x64/ClipboardProbe.exe`（x86 可选） |
| `../shared/themes/*.json` | 三端共享主题 Token（已存在，只读使用） | 运行时读取 |
| `tools/static_check.py` | 静态核对脚本（编码/括号配对/源文件清单/导出符号一致/GUID 唯一/主题 Token 对齐/`bat` 结构），可重复执行：`python3 native/windows/tools/static_check.py` | 无（开发辅助） |

详细说明见 [`SlimeWorksTSF/README.md`](SlimeWorksTSF/README.md) 与
[`SlimeWorksClipboard/README.md`](SlimeWorksClipboard/README.md)。

## 2. 产物与系统集成方式

### 2.1 TSF 输入法（x64 + x86）

- 两个位数的 DLL 注册**同一个** COM CLSID `{7C1E4B2A-9D3F-4E6A-B8C5-1F2D3E4A5B6C}` 与语言配置 GUID
  `{9A8B7C6D-5E4F-4A3B-8C2D-1E0F9A8B7C6D}`（zh-CN 全拼，显示名「SlimeWorks 拼音」）。
- 注册：管理员运行 `SlimeWorksTSF\register.bat`（`regsvr32` → `DllRegisterServer`：写 COM 类键、
  `ITfInputProcessorProfiles::Register`、`ITfInputProcessorProfileMgr::RegisterProfile`、注册 TIP/显示属性类别）。
  64 位系统同时注册 x64 与 x86（x86 走 `SysWOW64\regsvr32.exe`，写入 WOW6432Node 与 32 位 CTF）。
- 卸载：管理员运行 `SlimeWorksTSF\unregister.bat`（需保留 `out\` 下 DLL）。
- 运行期只读 `%APPDATA%\SlimeWorks\ime\ime_config.json` 的 `skin_id`（及可选 `theme_mode`），
  主题从 `%APPDATA%\SlimeWorks\ime\themes\`、`<DLL 目录>\themes\`、仓库 `native\shared\themes\` 或内置兜底加载。
- 日志：`%LOCALAPPDATA%\SlimeWorks\ime\logs\tsf.log`（无输入原文）。

### 2.2 剪切板桥（Windows）

- 64 位 Flutter Runner 通过 `SlimeWorksClipboard.dll`（或把源文件静态编入 runner）访问系统剪切板；
  Dart 侧既有契约：`MethodChannel('slime_works/clipboard')`（见 `SlimeWorksClipboard/README.md` §5）。
- 现有 `windows/runner` **未改动**；适配器 `SlimeWorksClipboard/adapters/flutter/clipboard_channel_adapter.*`
  为新增独立文件，等待 runner 维护者按 README 步骤接线（加入 runner 源列表、链接导入库、把 DLL 放到
  `slime_works.exe` 同目录、在 `FlutterWindow::OnCreate()` 构造、`OnDestroy()` 释放）。

## 3. 与主应用 / 节点的职责契约

```
[系统剪切板] ──(SlimeWorksClipboard.dll / C ABI)──> Dart ClipboardRealtimeCoordinator
      │                                                  │ AES-256-GCM 加密（密钥由节点凭据 HKDF 派生，Dart 侧）
      │ 仅文本/图片字节、敏感排除、自身写入抑制            ▼
      │                                          clipboard_push（密文 + 元数据）──> 节点 clipboard_*
      ▲
      └──(sw_clipboard_write / writeClipboardText/Image)── Dart 解密远端条目后回写（带自身写入标记，不回环）

[Tsf 输入法 DLL] ── 系统输入法协议（TSF）──> 任意应用输入框
      ├─ 只读 ime_config.json 的 skin_id / theme_mode（不读凭据）
      ├─ 占位引擎（未接 librime / 未接节点 ime_predict / 未上报 ime_report_selection）
      └─ 日志不含输入原文、不上报任何输入
```

- **密文由主应用 Dart 层加密后上传**；本机原生层（两个 DLL）不掌握密钥、不联网、不落盘剪切板内容。
- 原生剪切板桥只做：读取系统剪切板（文本/PNG/DIB）、敏感内容排除（`ExcludeClipboardContentFromMonitorProcessing`、
  `Clipboard Viewer Ignore`、`CanIncludeInClipboardHistory=0`、`CanUploadToCloudClipboard=0`）、大小校验
  （文本 256KB / 图片 10MB）、自身写入抑制、把远端解密后的内容写回系统剪切板。
- 节点 `ime_*` / `clipboard_*` 契约与 Rust 实现见 `docs/ime_and_clipboard.md`；本原生层**未**实现节点调用与
  个人词频同步（Tsf 占位引擎的个人词频仅进程内存内有效）。

## 4. 构建与注册速查

```bat
:: 需要：Windows 10/11 x64 + Visual Studio 2019/2022（或 Build Tools）的“使用 C++ 的桌面开发”
cd native\windows\SlimeWorksTSF
build_x64.bat
build_x86.bat
:: 以管理员身份运行
register.bat
:: 卸载
unregister.bat

cd native\windows\SlimeWorksClipboard
build_x64.bat          :: 另生成 out\x64\ClipboardProbe.exe 用于手动验收，可选 build_x86.bat
```

TSF 构建脚本用 `vswhere` 自动定位 `vcvarsall.bat`，调用 `cl /LD` 直接生成 DLL（`/MT` 静态 CRT、`/utf-8`、`/W4`）；
`register.bat` / `unregister.bat` 含管理员权限检查与失败回显。脚本未在 Windows 上执行验证，首次使用请核对输出。

## 5. 验证状态

### 5.1 已执行的验证（本机 macOS，2026-12-31）

- **纯逻辑自测（真实编译运行）**：`SlimeWorksTSF/tests/engine_selftest.cpp` + `PinyinEngine.cpp` + `MiniJson.cpp`
  以 `clang++ -std=c++17 -Wall -Wextra` 编译并运行，全部通过：
  - 引擎 23 项：`nihao→你好` 首位、`shilaimu→史莱姆`、`nh` 同时给出 `你好`/`泥壕` 且默认 `你好` 在前、
    连续选择 `泥壕` 3 次后 `nh`/`nihao` 下 `泥壕` 均升首位并带 `×3` 徽标、`nih` 前缀、`nihaoshilaimu` 切分组合
    `你好史莱姆`、非法字符（数字/空格/汉字）拒绝、退格、重置、长度上限、大写归一、`SeedUserFrequency`。
  - JSON 19 项：对象/数组/数字/布尔/null/UTF-8 中文/转义与代理对、拒绝尾随逗号与垃圾、未闭合数组、
    孤立代理项、超深嵌套、主题结构（`light.accent`）。
- **静态核对（脚本 `tools/static_check.py`，已在 macOS 运行全部通过）**：
  - 全部 `.cpp/.h` 为 UTF-8（无 BOM）、以换行结尾；`{}`、`()`、`[]` 配对（字符串/字符/注释感知）。
  - 所有构建脚本/CMake 中列出的源文件与 `.def` 均存在；TSF `.def` 的 4 个导出名与 `DllMain.cpp` 的
    `DllGetClassObject/DllCanUnloadNow/DllRegisterServer/DllUnregisterServer` 一致；x86 `.def` 的 `_Name@N` 映射与
    `STDAPI`/`__stdcall` 约定一致。
  - `SlimeWorksClipboard.h` 声明的 8 个 `sw_clipboard_*` 函数与 `ClipboardBridge.cpp` 的定义一致；
    `ClipboardProbe.cpp`、Flutter 适配器只引用已声明符号；适配器方法名/字段与 Dart 侧
    `clipboard_platform_bridge.dart`、`clipboard_realtime_coordinator.dart` 一致。
  - `SlimeGuids.h` 自定义 GUID 唯一；系统 IID/CLSID/属性 GUID 数值与 `windows-rs 0.61` 的
    `Win32_UI_TextServices` 绑定逐项核对（另核对了 `ITfRange::Clone`、`ITfInputProcessorProfileMgr::RegisterProfile`
    的 12 参数签名、`TF_ES_*`、`TF_IAS_*`、`IS_PASSWORD=31` 等）。
  - `Theme.cpp` 读取的 Token 名与 `native/shared/themes/*.json`、`ime_config.json` 的 `skin_id` 与
    `lib/core/services/ime/ime_shared_contract.dart` 一致。
  - `.bat` 脚本括号配对、`setlocal enabledelayedexpansion`、`vswhere` 兜底路径、管理员检查存在。

### 5.2 未验证（必须视为未完成，不得据此宣称验收通过）

- **Windows 编译/链接**：`cl` 对全部 TSF/剪切板源文件的编译、`.def` 链接、x86 修饰名解析。
- **注册/卸载**：`regsvr32`（x64 与 SysWOW64 x86）、`RegisterProfile` / TIP 类别注册、语言列表中出现「SlimeWorks 拼音」。
- **TSF 运行时**：在记事本/VS Code/Chromium/Office/微信/32 位应用中的组合、上屏、候选窗定位与翻转、DPI、
  点击候选、焦点切换提交、密码框不拦截、失焦/崩溃恢复。
- **剪切板运行时**：`WM_CLIPBOARDUPDATE` 回调、敏感标记排除、大小上限、自身写入抑制、DIB/PNG 往返。
- **Flutter 集成**：`clipboard_channel_adapter` 未加入 `windows/runner`、未编译；Windows 端到端「实时剪切板」未联调。
- **与节点/引擎的集成**：未接 `librime`/`librime-predict`、未接 `ime_predict` / `ime_report_selection`、
  词频不落盘不同步、占位打分公式未与 Rust `ime_module` 统一排序对齐。

## 6. 后续接线清单（按优先级）

1. 在 Windows 上首次编译并按编译器输出修正（窗口/线程/正则等细节最可能出问题）。
2. 实机注册 + §6 最小验收（见 `SlimeWorksTSF/README.md`），把结果回填到 PRD §5.4 与 issue #202。
3. 将 `SlimeWorksClipboard/adapters/flutter/clipboard_channel_adapter.*` 接入 `windows/runner`，
   把 `SlimeWorksClipboard.dll` 加入安装/打包；用 `ClipboardProbe.exe` 做敏感内容与回环验收（issue #207）。
4. 用 `librime` + `librime-predict` 的 C ABI 实现 `ICandidateEngine` 替换 `PinyinEngine`；候选合并与个人词频
   排序接入 Rust `ime_module` 统一实现（同一套权重语义），并打通 `ime_predict` / `ime_report_selection`（#200/#198）。
5. 将 `imi_config.json` 的写入（`skin_id`、节点切换）与 `ime_config.json` 主题目录部署纳入主应用/安装器。
6. 补齐 ARM64（P1）与无 InputScope 密码框的更可靠识别策略（实机调研后固化）。
