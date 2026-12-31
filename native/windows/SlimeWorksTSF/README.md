# SlimeWorksTSF — SlimeWorks 拼音 Windows TSF 文本服务（x64 / x86）

> **状态：源码交付，未在 Windows 上编译或运行验证。**
> 本目录的 C++/Win32/TSF 源码与脚本在 macOS 开发机上编写，本机没有 MSVC / Windows SDK，
> 因此 **没有编译出 DLL、没有在 Windows 10/11 上注册或实际打字验证**。
> 交付前必须由 Windows 机器按本文「构建 → 注册 → 最小验收」步骤完成编译与实机验收
> （对应 PRD 子 issue #202 / M3）。

## 1. 定位与边界

- 本目录是 PRD「M3 — Windows TSF 壳」的独立原生工程，放在 `native/windows/SlimeWorksTSF/`，
  不修改现有 `windows/runner` Flutter 工程，也不触碰 `rust/`、`lib/`、`ios/`、`macos/`。
- 只实现「系统输入法胶水 + 占位拼音引擎 + 自绘候选窗 + 主题读取」：
  - **尚未**接入 `librime` / `librime-predict`（`PinyinEngine` 是纯 C++ 内置最小词典占位实现，
    通过 `ICandidateEngine` 接口预留替换点）。
  - **尚未**接入节点 `ime_predict` / `ime_report_selection`（个人词频只在内存中生效，不落盘、不上报）。
  - 不加载 Flutter 引擎，不依赖 GetIt / 主应用代码。
- 配置/主题读取路径与 PRD 对齐：
  - 共享配置：`%APPDATA%\SlimeWorks\ime\ime_config.json`（只读 `skin_id` 与可选扩展字段 `theme_mode`；
    不读取/不保存任何凭据）。
  - 主题：`native/shared/themes/<skin_id>.json`（三端共享 Token 命名）；搜索顺序见 §4。
  - 日志：`%LOCALAPPDATA%\SlimeWorks\ime\logs\tsf.log`（**不含**任何拼音/候选/上屏原文，只记录生命周期、
    候选数量、错误码与主题 ID）。

## 2. 目录结构

```
SlimeWorksTSF/
├── build_x64.bat / build_x86.bat     # cl + link 构建脚本（输出 out\x64、out\x86）
├── register.bat / unregister.bat     # 管理员权限注册/卸载（regsvr32 → DllRegisterServer/DllUnregisterServer）
├── CMakeLists.txt                    # 可选 CMake 构建（-A x64 / -A Win32）
├── tests/engine_selftest.cpp         # 纯逻辑自测（引擎 + JSON；macOS 上可编译运行）
└── src/
    ├── SlimeGuids.h / .cpp           # 全部 GUID/CLSID/IID 单点定义（自定义 + 已核对数值的系统接口）
    ├── ComPtr.h                      # 极简 COM 智能指针（不依赖 ATL/WRL）
    ├── DllModule.h                   # 模块句柄与对象/LockServer 计数声明
    ├── DllMain.cpp                   # DllMain、IClassFactory、DllGetClassObject、DllCanUnloadNow、导出入口
    ├── ServerRegistration.h / .cpp   # 注册/注销：COM 类键、CTF CLSID、语言配置、TIP 类别
    ├── SlimeWorksTSF64.def / 32.def  # 两套导出表（DllCanUnloadNow 等 4 个函数）
    ├── TextService.h / .cpp          # 核心：ITfTextInputProcessor(Ex)、ThreadMgrEventSink、KeyEventSink、
    │                                 #   CompositionSink、TextEditSink、DisplayAttributeProvider
    ├── EditSession.h / .cpp          # ITfEditSession 通用封装（持 owner 引用防异步悬空）
    ├── DisplayAttribute.h / .cpp     # 可选：组合文本显示属性（虚线点状下划线）
    ├── PinyinEngine.h / .cpp         # ICandidateEngine + 内置最小全拼引擎（纯标准库）
    ├── MiniJson.h / .cpp             # 轻量只读 JSON 解析器（纯标准库，深度/大小受限）
    ├── Theme.h / .cpp                # 主题 Token 解析、内置兜底主题、ime_config.json 读取、系统深浅色
    ├── CandidateWindow.h / .cpp      # Win32 分层弹出窗 + GDI+ 自绘候选窗、DPI/边缘翻转、点击/悬停/滚轮
    ├── PlatformUtil.h / .cpp         # 路径、UTF-8/UTF-16、只读文件
    └── Log.h / .cpp                  # 轻量日志（512KB 轮转）
```

## 3. 架构

### 3.1 COM / TSF 骨架

- `CTextService`（`TextService.h`）一个对象实现全部 TSF 接口，统一引用计数：
  - `ITfTextInputProcessor` / `ITfTextInputProcessorEx`：`Activate`/`ActivateEx`/`Deactivate`。
    激活时 `AdviseKeyEventSink`（`ITfKeystrokeMgr`）与 `AdviseSink(IID_ITfThreadMgrEventSink)`（`ITfThreadMgr`）。
  - `ITfThreadMgrEventSink::OnSetFocus(pdimFocus, pdimPrevFocus)`：`pdimFocus->GetTop(&pic)` 绑定上下文，
    并对新上下文 `AdviseSink(IID_ITfTextEditSink)`；焦点切换/失焦时先提交旧上下文上的组合（首候选或原拼音）。
  - `ITfKeyEventSink`：`OnTestKeyDown`/`OnKeyDown` 共用 `DecideKey()`，保证「是否拦截」与「实际处理」一致；
    `OnTestKeyUp`/`OnKeyUp` 处理 Shift 单击切换中英；`OnSetFocus(BOOL fForeground)` 在失焦时结清组合。
  - `ITfCompositionSink::OnCompositionTerminated`：应用或系统终止组合时只清理自身状态，不调用 `EndComposition`。
  - `ITfDisplayAttributeProvider`（可选增强）：提供一个 `TF_LS_DOT` 下划线、`TF_ATTR_INPUT` 的显示属性 GUID；
    组合范围内尽力设置 `GUID_PROP_ATTRIBUTE` 原子，失败不影响输入。
- 所有文档读写都在 `ITfContext::RequestEditSession` 返回的 `ITfEditSession` 里执行（`RunEditSession`）：
  - 首选 `TF_ES_SYNC | TF_ES_READWRITE`（读安全字段时用 `TF_ES_READ`）；
  - 仅在返回 `TF_E_SYNCHRONOUS`/`TF_E_LOCKED`（会话未能执行）时退化为 `TF_ES_ASYNCDONTCARE`，
    避免同步会话被占用时回调被重复执行；异步回调内失败自行清理状态；
  - `CEditSession` 持有文本服务的 COM 引用，异步会话排队期间对象不会悬空。
- 组合（composition）流程：`ITfInsertAtSelection::InsertTextAtSelection(TF_IAS_QUERYONLY)` 取光标处
  range → `ITfContextComposition::StartComposition(..., this)` → `ITfRange::SetText(preedit)` →
  `Clone + Collapse(TF_ANCHOR_END) + SetSelection` 移动光标 → `ITfContextView::GetTextExt`
  取得光标屏幕矩形；提交时用最终文本 `SetText` 后 `EndComposition`；取消时 `SetText(L"")` 后 `EndComposition`。
- **安全输入字段（密码框）**：`QueryPasswordField(ec)` 读取 `GUID_PROP_INPUTSCOPE` → `ITfInputScope::GetInputScopes`，
  命中 `IS_PASSWORD` 即视为敏感字段：
  - 不拦截任何按键（`DecideKey` 直接 `Pass`）、不启动组合、不显示候选、不记录词频；
  - 新上下文绑定后、以及每次 `OnEndEdit(ecReadOnly)` 都会刷新状态；进入敏感字段时立即取消已有组合；
  - 绑定上下文时先按「疑似敏感」处理，确认后解除（读会话失败时由 `OnEndEdit` 自愈）。
  - 说明：这是基于 InputScope 的**最佳努力**方案；传统无 InputScope 的密码框依赖系统自身对 TSF 输入法的
    屏蔽行为，需在 Windows 实机上逐应用核对（见 §7 已知限制）。

### 3.2 按键与交互（P0 最小可用集）

| 状态 | 按键 | 行为 |
|---|---|---|
| 任意 | Ctrl / Alt / Win 组合 | 直通应用（不拦截） |
| 非组合 | `a-z` | 进入组合并显示候选窗（全拼） |
| 非组合 | `Shift + 字母` | 大写英文直通 |
| 非组合 | `, . ; / ' [ ] \` 及 `Shift+1/4/; / '` | 输出中文标点（`，。；、‘【】、！￥？：“`） |
| 单击 Shift（不按其它键） | 切换中/英（英文模式全部直通；切换时显示短暂提示窗） |
| 组合中 | `a-z` | 追加拼音 |
| 组合中 | `1-5` | 选择当前页第 N 个候选并上屏 |
| 组合中 | `空格` / `回车` | 提交当前页首候选；无候选时提交原拼音字母 |
| 组合中 | `退格` | 删除末尾字母；删空即取消组合 |
| 组合中 | `Esc` | 取消组合（不上屏） |
| 组合中 | `,` `-` `←` / `.` `=` `→` | 上一页 / 下一页（到首尾不循环） |
| 组合中 | `↑` `↓` | 吞掉、不处理 |
| 组合中 | 数字 `0`、`6-9` | 吞掉（每页 5 个候选，超出页内无动作） |
| 组合中 | 其它键（Tab、标点等） | 直通应用（TSF 通常因此终止组合，由 `OnCompositionTerminated` 清理） |
| 窗口失焦 / 焦点切换 / 停用 | — | 提交当前组合（首候选或原拼音）并隐藏候选窗 |

鼠标：候选窗 `WS_EX_NOACTIVATE`，点击候选直接上屏，点击 `‹`/`›` 翻页，滚轮翻页，悬停高亮。

### 3.3 引擎（P0 占位实现）

`PinyinEngine`（`PinyinEngine.h/.cpp`，纯 C++ 标准库、无 Windows 依赖）：
- 内置约 200 条最小词典（含 `nihao→你好`、`shilaimu→史莱姆`、`nl` 示例外的自定义词 `nh→泥壕`），
  词条音节用 `'` 分隔，自动推导全拼与声母简拼。
- 候选来源：全拼精确、全拼前缀、声母精确/前缀、多词切分组合（DP 束搜索，如 `nihaoshilaimu→你好史莱姆`）。
- 占位排序分（**不是**权威排序）：`weight + 类型加成`，再叠加 `650 * ln(1 + 选择次数)`；
  例如 `nh` 默认 `你好`(1700) 在 `泥壕`(1108) 前，选择 `泥壕` 3 次后约 2009 反超。
- 接口 `ICandidateEngine` 已抽象 `Reset/AppendLetter/Backspace/Preedit/Candidates/RecordSelection`，
  后续替换为 `librime` 桥接实现时 `TextService` 无需改动。
- **PRD 约束提醒**：正式版本中拼音解码由 `librime(+librime-predict)` 负责、候选合并与个人词频排序由
  Rust `ime_module` 单点实现；本文件的打分公式只是首次可用/离线兜底的占位，不得在节点或其它端复制。

### 3.4 候选窗

`CandidateWindow`（`CandidateWindow.h/.cpp`）：
- 样式 `WS_POPUP` + `WS_EX_NOACTIVATE | WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_LAYERED`；
  通过 `UpdateLayeredWindow` 提交 32 位预乘 alpha 位图（`CreateDIBSection` + GDI+ `PixelFormat32bppPARGB` 绘制）。
- 内容：顶行拼音串（`accent` 色）+ 右侧「中/英」胶囊（`candidateSelectedBackground` / `functionKeyBackground`）；
  候选行横向排列，序号 `1..5`（`textSecondary`）、候选词；**当前页首候选**使用
  `candidateSelectedBackground` 圆角高亮 + `candidateSelectedText` 加粗文字；注释（如「分词」「前缀」）弱化显示；
  分页时右侧显示 `‹ 页/总页 ›`（禁用方向降低不透明度），每页最多 5 个候选、超宽时截断省略。
- 主题 Token 全部来自 `native/shared/themes/<skin_id>.json`：`candidate_background`、`candidate_selected_*`、
  `accent`、`key_text`、`text_secondary`、`border`、`shadow`(RRGGBBAA 的 A 作为阴影不透明度)、
  `candidate_selected_*`、`corner_radius_candidate`、`key_pressed`（悬停）、`function_key_background`。
- 定位：以 `GetTextExt` 的光标矩形为锚点（无效时退回鼠标位置），默认在光标下方、靠右/靠底自动翻转并夹取到
  `MonitorFromRect → GetMonitorInfo().rcWork`；`WM_DPICHANGED` 更新 DPI 并按新缩放重新布局渲染。
- GDI+ 在首个候选窗创建时懒启动，窗口销毁时关闭；字体优先 `Microsoft YaHei UI → Microsoft YaHei → Segoe UI → 系统无衬线`。
- 坐标说明：不做进程级 DPI 感知设置（DLL 注入任意宿主进程，不能改宿主进程的 DPI 模式）；
  候选窗与宿主同 DPI 感知上下文，`GetDpiForWindow` 不可用时回退 96 DPI。混合 DPI 多显示器场景需实机核对。

### 3.5 注册 / 注销

`DllRegisterServer`（`ServerRegistration.cpp`，需管理员权限）：
1. 写 `HKLM\SOFTWARE\Classes\CLSID\{7C1E4B2A-…}` 默认值与 `InprocServer32`（DLL 路径、`ThreadingModel=Apartment`）；
2. `ITfInputProcessorProfiles::Register(clsid)`；
3. `ITfInputProcessorProfileMgr::RegisterProfile(clsid, zh-CN, {9A8B7C6D-5E4F-4A3B-8C2D-1E0F9A8B7C6D}, L"SlimeWorks 拼音", …, hkl=nullptr, …, TRUE, 0)`
   ——失败时回退 `ITfInputProcessorProfiles::AddLanguageProfile`；
4. 注册 TIP 类别 `GUID_TFCAT_TIP_KEYBOARD` 与 `GUID_TFCAT_DISPLAYATTRIBUTEPROVIDER`（失败仅告警）。

`DllUnregisterServer` 反向执行：`UnregisterProfile` → `RemoveLanguageProfile`/`Unregister` → `UnregisterCategory` →
`RegDeleteTree` 删除 COM 类键。x64 与 x86 使用**同一个 CLSID/profile GUID**，分别写入 64 位与 32 位（WOW6432Node）
注册表视图与对应位数的 CTF；`register.bat` 在 64 位系统上通过 `%SystemRoot%\SysWOW64\regsvr32.exe` 注册 x86 DLL。

### 3.6 主题与配置读取

- `LoadThemeSettings()` 读取 `%APPDATA%\SlimeWorks\ime\ime_config.json`：
  - `skin_id`：只接受 `[a-z0-9_]` 且长度 1..40，否则回退 `slime_works`（防路径穿越）；
  - `theme_mode`（可选扩展字段，不在 `ImeSharedConfig` 契约中）：`light`/`dark`/`auto`，缺省跟随系统
    `HKCU\…\Themes\Personalize\AppsUseLightTheme`。
- `FindThemeFile(skinId)` 搜索顺序：`%APPDATA%\SlimeWorks\ime\themes\<id>.json` →
  `<DLL 目录>\themes\<id>.json` → 从 DLL 目录向上最多 6 级查找 `shared\themes\<id>.json` 与
  `native\shared\themes\<id>.json`（覆盖仓库开发目录 `native\windows\SlimeWorksTSF\out\x64` 布局）→ 内置兜底主题
  （与仓库两份 JSON 初始内容一致，避免缺文件时白屏）。
- 每次开始新组合时检查配置/主题文件最后写入时间，变化才重载；`ActivateEx` 时强制重载一次。

## 4. 构建

前置：Windows 10/11 x64；Visual Studio 2019/2022（或 Build Tools 2022）勾选「使用 C++ 的桌面开发」
（需要 MSVC v142/v143 + Windows SDK 10）。脚本通过 `vswhere` 自动定位 `vcvarsall.bat`。

```bat
cd native\windows\SlimeWorksTSF
build_x64.bat
build_x86.bat
```

- 产物：`out\x64\SlimeWorksTSF64.dll`、`out\x86\SlimeWorksTSF32.dll`（另生成 `.lib/.exp/.pdb` 中间产物）。
- 编译选项要点：`/std:c++17 /utf-8`（源码为 UTF-8，中文宽字符串依赖它）、`/MT` 静态链接 CRT
  （DLL 注入任意宿主进程，不依赖 VC 运行库再分发；静态 CRT 与 MSVC 许可允许随自有二进制分发）、
  `/O2 /GL` + `/LTCG`、`/W4`、`/DUNICODE /D_UNICODE`、`/DNOMINMAX /DWIN32_LEAN_AND_MEAN`。
- 链接库：`ole32.lib oleaut32.lib advapi32.lib user32.lib gdi32.lib gdiplus.lib`。
- 导出：`SlimeWorksTSF64.def`（x64 无修饰名）与 `SlimeWorksTSF32.def`（x86 显式
  `DllRegisterServer=_DllRegisterServer@0` 等 __stdcall 映射，导出名均为标准 4 个函数）。
- 可选 CMake：`cmake -S . -B build\x64 -A x64 && cmake --build build\x64 --config Release`
  （x86 用 `-A Win32`）；产物同样写到 `out\x64` / `out\x86`。
- 纯逻辑自测（不含 Windows 头文件，可在 macOS/Linux 运行）：

  ```bash
  cd native/windows/SlimeWorksTSF
  c++ -std=c++17 -Wall -Wextra -I src tests/engine_selftest.cpp src/PinyinEngine.cpp src/MiniJson.cpp -o /tmp/sw_engine_selftest && /tmp/sw_engine_selftest
  ```

  已在本机 macOS（clang++）运行通过：23 项引擎断言 + 19 项 JSON 断言（`nihao→你好`、`shilaimu→史莱姆`、
  `nh` 词频覆盖 `泥壕`、切分 `nihaoshilaimu→你好史莱姆`、`SeedUserFrequency`、大小写、长度上限、非法字符拒绝、
  JSON 转义/代理对/非法输入拒绝等）。

## 5. 注册与卸载

```bat
:: 以管理员身份运行
cd native\windows\SlimeWorksTSF
register.bat          :: 注册 x64（64 位系统）与 x86（通过 SysWOW64\regsvr32）
unregister.bat        :: 反向注销；需保留 out\ 下 DLL 才能调用 DllUnregisterServer
```

- 等价的单条命令：`regsvr32 /s out\x64\SlimeWorksTSF64.dll`；
  x86：`%SystemRoot%\SysWOW64\regsvr32.exe /s out\x86\SlimeWorksTSF32.dll`。
- 注册后在「设置 → 时间和语言 → 语言 → 中文(简体) → 选项 → 添加键盘」选择「SlimeWorks 拼音」；
  若列表未立即刷新，注销并重新登录。
- 失败排查：脚本会回显 regsvr32 退出码方向；详细原因看
  `%LOCALAPPDATA%\SlimeWorks\ime\logs\tsf.log`（`RegisterProfile`/`Register` 失败的 HRESULT 已记录）。

## 6. 最小验收步骤（待 Windows 实机执行）

1. `build_x64.bat`、`build_x86.bat` 零错误产出两个 DLL（如编译器有告警/错误，请以实际输出为准修正后回填本 README）。
2. 管理员运行 `register.bat`；确认注册表存在 `HKLM\SOFTWARE\Classes\CLSID\{7C1E4B2A-9D3F-4E6A-B8C5-1F2D3E4A5B6C}\InprocServer32`，
   且 Windows 语言设置中能看到「SlimeWorks 拼音」。
3. 在 64 位应用（记事本、VS Code、Chromium/Edge、微信）切到 SlimeWorks 输入法：
   - 输入 `nihao` → 候选窗出现，首候选 `你好` 高亮，空格上屏 `你好`；
   - 输入 `shilaimu` → 首候选 `史莱姆`；输入 `nh` → 首候选 `你好`、第二 `泥壕`，按 `2` 上屏 `泥壕`；
     再次输入 `nh` → `泥壕` 升到首位（仅本进程内有效）；
   - 退格、Esc、`,`/`.`、`-`/`=` 翻页、`1-5` 选词、点击候选、Shift 切换中英（提示窗）均符合 §3.2；
   - 候选窗跟随光标，靠近屏幕右/下边缘时自动翻转；在 125%/150% 缩放下位置与清晰度可接受。
4. 用 32 位应用（如 32 位安装的旧版编辑器 / `SysWOW64\notepad.exe` 若存在）重复上一步，验证 x86 DLL。
5. 密码框：在浏览器登录页/Windows 凭据输入框，确认输入法不弹候选、不产生组合（必要时记录哪些应用依赖系统屏蔽）。
6. 切换窗口/最小化/失焦时组合被提交、候选窗消失；应用崩溃或强杀后重新登录无残留问题。
7. 换肤：把 `ime_config.json` 的 `skin_id` 改为 `black_cat_pink`（或把主题 JSON 改色），重新开始输入后候选窗配色变化；
   删除主题文件时回退内置主题不崩溃。
8. 管理员运行 `unregister.bat`，确认语言列表移除、注册表键删除；重新注册仍可用。

## 7. 已知限制与风险（均未实机验证）

- **未编译验证**：全部源码/脚本依赖 Windows SDK 10 与 MSVC；若个别 SDK 版本 API/宏差异导致编译失败，
  以编译错误为准修正（高风险点：`ITfInputScope`/`IS_PASSWORD` 所在头、`TfGuidAtom` typedef、
  x86 `.def` 名称映射、GDI+ 头包含顺序）。
- **未接入 librime / librime-predict**：占位引擎词量极小；未做长句智能纠错、模糊音、双拼、Emoji/数字候选混排。
- **未接入节点联想/词频同步**：不调用 `ime_predict` / `ime_report_selection`；个人词频仅内存、退出即失；
  与 Rust `ime_module` 的统一排序尚未打通（首次真实集成时须替换本目录占位打分）。
- **未实测应用兼容性**：Chromium/Electron、UWP、管理员窗口（UIPI 跨权限边界）、控制台、Java/Swing、Office
  等对 TSF 组合的支持差异均需在 Windows 上逐项验证（对应 PRD §5.3 真机人工实测）。
- **密码框检测为最佳努力**：依赖 `GUID_PROP_INPUTSCOPE` 的 `IS_PASSWORD`；无 InputScope 的旧式密码框、
  部分自绘输入框可能无法识别，依赖系统对 TSF 的自身屏蔽。
- **`ITfInputScope` 的 `GetValue(ec, nullptr, &var)` 取当前选区属性**：不同宿主实现对 `pRange=nullptr`
  的行为可能存在差异；若密码框识别在个别应用失灵，可改为先取当前选区 range 再查询。
- **x86 `.def` 导出映射、`RegisterProfile` 参数**、C++ 源码中 UTF-8 中文字面量与 `/utf-8` 的配合
  均只做了静态核对（见 §8），未经链接器/运行时验证。
- 未处理 TSF 语言栏/模式隔间（`GUID_COMPARTMENT_KEYBOARD_OPENCLOSE` 等），输入法列表中的中英状态图标
  不会跟随内部 Shift 切换；未做 preserved key、候选窗无障碍（UIA）支持；候选窗不做多显示器跨屏跟随动画。
- 不处理浮点/手势/触摸键盘、不做 ARM64（PRD 列为 P1）。
- 静态 CRT（`/MT`）意味着每个宿主进程各加载一份 GDI+ 初始化，内存开销随宿主进程数线性增长，属预期。

## 8. 已做的静态核对（非编译验证）

> 下列检查可由 `python3 native/windows/tools/static_check.py` 重复执行（编码、括号配对、源文件清单、
> 导出符号一致、GUID 唯一、主题 Token 对齐、`bat` 结构），全部通过。

- 全部源码文件为 UTF-8，中文注释与宽字面量配合 `/utf-8`。
- 以脚本检查所有 `.cpp/.h` 的 `{}`、`()`、`[]` 括号配对、`#pragma once`、文件结尾换行。
- 字符串/导出名一致性：`DllMain.cpp` 中的 `DllGetClassObject`/`DllCanUnloadNow`/`DllRegisterServer`/
  `DllUnregisterServer` 与两份 `.def` 中的导出名逐项对应；`SlimeWorksTSF64.def`/`32.def` 的文件名与构建脚本引用一致。
- `SlimeGuids.h` 中的自定义 CLSID/profile GUID/显示属性 GUID 全局唯一；系统接口 IID/CLSID/属性 GUID 数值
  已与 `windows-rs 0.61` 的 `Win32_UI_TextServices` 绑定逐项核对（接口方法签名、vtable 顺序、常量枚举值）。
- 自测（macOS clang++ 实跑）：`tests/engine_selftest.cpp` + `PinyinEngine.cpp` + `MiniJson.cpp` 全部通过。
- 三个仓库主题/配置的字段名（`skin_id`、`background`、`candidate_selected_background`、`corner_radius_candidate` 等）
  与 `native/shared/themes/*.json`、`lib/core/services/ime/ime_shared_contract.dart` 核对一致。
- **未做**：MSVC 编译、链接、regsvr32 注册、任何 Windows 运行时行为验证。
