# SlimeWorksClipboard — Windows 剪切板监听 / 读写桥

> **状态：源码交付，未在 Windows 上编译或运行验证。**
> 本工程在 macOS 开发机上编写，本机没有 MSVC / Windows SDK，未生成 DLL、未在 Windows 上实测监听/写入/敏感排除。
> 交付前须在 Windows 机器按本文「构建 → 最小验收」执行（对应 PRD 子 issue #207 / M3）。

## 1. 定位与边界

- 原生 Win32 方案：`AddClipboardFormatListener` + 隐藏消息窗口（独立监听线程）、`OpenClipboard` 读取
  `CF_UNICODETEXT` / `PNG`（注册格式）/ `CF_DIBV5` / `CF_DIB`、敏感标记排除、自身写入回环抑制。
- **本 DLL 只负责系统剪切板与敏感排除**：不加密、不上传、不落盘、不联网、不接触密钥。
  剪切板内容的端到端加密（AES-256-GCM）与上传节点由主应用 Dart + Rust `clipboard_module` 完成；
  实时轮询与回环抑制策略在 `lib/core/services/clipboard_realtime_coordinator.dart`。
- 不修改现有 `windows/runner` 源码；Flutter 侧接线以独立适配器 + 说明形式提供（见 §5）。

## 2. 目录结构

```
SlimeWorksClipboard/
├── include/SlimeWorksClipboard.h     # 对外 C ABI（C 编译器可直接包含）
├── src/
│   ├── ClipboardInternal.h          # 内部接口（不导出）
│   ├── ClipboardFormats.cpp          # 敏感格式判定、自身写入标记、读取/写入剪切板
│   └── ClipboardBridge.cpp           # 监听线程（隐藏窗口 + WM_CLIPBOARDUPDATE）、导出函数、DllMain
├── tools/ClipboardProbe.cpp          # 手动验收控制台工具（打印元数据，不默认打印内容）
├── adapters/flutter/
│   ├── clipboard_channel_adapter.h/.cpp  # 接入 windows/runner 的 MethodChannel('slime_works/clipboard') 适配器
├── build_x64.bat / build_x86.bat     # MSVC 构建（输出 out\x64、out\x86）
└── CMakeLists.txt                    # 可选 CMake 构建
```

## 3. C ABI（`include/SlimeWorksClipboard.h`）

```c
int32_t  sw_clipboard_start(sw_clipboard_callback callback, void* user_data);
void     sw_clipboard_stop(void);
int32_t  sw_clipboard_read(sw_clipboard_item* out_item);     // 成功后需 sw_clipboard_free_item
void     sw_clipboard_free_item(sw_clipboard_item* item);
int32_t  sw_clipboard_write(int32_t kind, const uint8_t* data, size_t len, const char* mime);
uint64_t sw_clipboard_sequence(void);                        // GetClipboardSequenceNumber
int32_t  sw_clipboard_is_running(void);
uint32_t sw_clipboard_version(void);                         // 0x00010000
```

`sw_clipboard_item`：`{ int32 kind; const uint8* data; size_t len; char mime[40]; uint64 sequence; }`

| `kind` | 值 | data / mime |
|---|---|---|
| `SW_CLIP_KIND_TEXT` | 1 | UTF-8 文本（无结尾 NUL），`text/plain; charset=utf-8`；上限 256KB（按 UTF-8 字节计） |
| `SW_CLIP_KIND_PNG` | 2 | 完整 PNG 字节（校验 8 字节签名），`image/png`；上限 10MB |
| `SW_CLIP_KIND_DIB` | 3 | `CF_DIBV5`/`CF_DIB` 原始字节（不含 14 字节 BMP 文件头），`image/bmp`；上限 10MB（按原始字节计） |

状态码：`SW_CLIP_OK=0`、`SW_CLIP_EMPTY=1`、`SW_CLIP_ERR_INVALID=-1`、`SW_CLIP_ERR_BUSY=-2`、
`SW_CLIP_ERR_SENSITIVE=-3`、`SW_CLIP_ERR_TOO_LARGE=-4`、`SW_CLIP_ERR_NOMEM=-5`、`SW_CLIP_ERR_STATE=-6`、
`SW_CLIP_ERR_UNSUPPORTED=-7`。

行为约定：
- `sw_clipboard_start`：创建隐藏顶层窗口 + `AddClipboardFormatListener`，回调在**监听线程**触发；已启动返回
  `SW_CLIP_ERR_STATE`；启动时只把当前序列号记为基线，不回调既有内容。回调内可调用 `read/write`（不要长时间阻塞）。
- `sw_clipboard_stop`：`PostMessage(WM_CLOSE)` → `DestroyWindow` → `RemoveClipboardFormatListener` → 等待线程退出；
  返回后不再回调。未启动时为空操作。**卸载 DLL / 进程退出前应显式调用**（`DllMain` 的 `PROCESS_DETACH` 有兜底停止）。
- `sw_clipboard_read`：同步读取（`OpenClipboard` 最多 8 次退避重试），优先级 文本 → PNG → CF_DIBV5 → CF_DIB；
  `data` 由 DLL 内 `malloc` 分配，必须用 `sw_clipboard_free_item` 释放（同一静态 CRT 内释放）。
- `sw_clipboard_write`：`OpenClipboard` → `EmptyClipboard` → `SetClipboardData`（文本转 UTF-16 含 NUL；
  PNG 写 `"PNG"` 格式；DIB 按头部 `biSize>=124` 写 `CF_DIBV5` 否则 `CF_DIB`）→ 追加私有自身写入标记。
  `kind == SW_CLIP_KIND_PNG` 且 `mime == "image/bmp"` 时按 DIB 写入（便于 Dart 侧把历史中的 DIB 原样回写）。
  写入成功后可 `sw_clipboard_sequence()` 取得新序列号（供 Dart 侧推进 `changeCount`）。

### 敏感内容排除（命中即不读取、不回调，`read` 返回 `SW_CLIP_ERR_SENSITIVE`）

| 注册格式名 | 判定 |
|---|---|
| `ExcludeClipboardContentFromMonitorProcessing` | 存在即排除（Windows 10+ 剪切板历史/云同步排除约定） |
| `Clipboard Viewer Ignore` | 存在即排除（KeePass 等经典密码管理器） |
| `CanIncludeInClipboardHistory` | 存在且 DWORD == 0 排除（不可读/长度异常时保守排除） |
| `CanUploadToCloudClipboard` | 存在且 DWORD == 0 排除（同上，保守处理） |

（未包含 `ExcludeClipboardContentFromMonitorProcessing` 的等价位图/HTML 图片变体；也未识别第三方密码管理器
的私有格式，需按实机验证补充，见 §7。）

### 自身写入回环抑制（三层）

1. **私有标记格式** `SlimeWorks.Clipboard.SelfWrite`：16 字节 token `{magic 'SWML', pid, counter, 0}`；
   监听线程读到有效标记时不回调（`sw_clipboard_read` 仍会正常返回内容）。
2. **序列号**：`sw_clipboard_write` 成功后记录 `GetClipboardSequenceNumber()`；监听线程发现
   `sequence == 最近自身写入序列号` 直接跳过（不必打开剪切板）。
3. **内容哈希兜底**：FNV-1a 64（`kind + payload`）与最近一次自身写入比较，`sequence <= 自身序列号 && hash 相同`
   视为回环（标记被其它程序剥离时仍生效）。哈希仅在进程内存中，不落盘。

## 4. 构建

前置同 TSF：Windows 10/11 + VS 2019/2022（或 Build Tools）「使用 C++ 的桌面开发」。

```bat
cd native\windows\SlimeWorksClipboard
build_x64.bat        :: out\x64\SlimeWorksClipboard.dll + .lib + ClipboardProbe.exe
build_x86.bat        :: out\x86\...（仅当有 32 位宿主直接加载本桥时需要；Flutter Windows Runner 为 64 位）
```

- 编译选项：`/std:c++17 /utf-8 /MT /O2 /GL /W4`，`/DSW_CLIPBOARD_EXPORTS` 使头文件中的
  `__declspec(dllexport)` 生效；链接 `user32.lib advapi32.lib`。
- 导出：`extern "C" __declspec(dllexport)` 的 8 个函数（x86 cdecl 导出名为无修饰的 `sw_clipboard_*`）。
- 可选 CMake：`cmake -S . -B build\x64 -A x64 && cmake --build build\x64 --config Release`。

## 5. 与主应用 / Flutter Windows Runner 的接线契约

Dart 侧已存在的契约（`lib/core/services/clipboard_platform_bridge.dart`，
`MethodChannel('slime_works/clipboard')`，`StandardMethodCodec`）：

| Dart 调用 | 原生返回 |
|---|---|
| `isClipboardBridgeAvailable()` | `true` |
| `readClipboardChange({sinceChangeCount: int})` | `Map`：`changeCount`(int)、`kind`(`"text"`/`"image"`/缺省)、`text`、`bytesBase64`、`mime`、`concealed`(bool)、`tooLarge`(bool) |
| `writeClipboardText({text})` | 写入后 `changeCount`(int) 或 `null` |
| `writeClipboardImage({bytesBase64, mime})` | 写入后 `changeCount`(int) 或 `null` |

`adapters/flutter/clipboard_channel_adapter.h/.cpp` 是该通道的现成适配器（纯新增文件，**未编译验证**）：

- `readClipboardChange`：调 `sw_clipboard_read`；`sequence == sinceChangeCount` 时只返回
  `{changeCount}`（不重复传内容）；敏感 → `concealed: true`；超限 → `tooLarge: true`；
  DIB 图片以 `kind: "image"`、`mime: "image/bmp"`、`bytesBase64` 返回（Dart 侧 `ClipboardRealtimeCoordinator`
  会原样作为 `image/bmp` 入 history；写回时 `mime == "image/bmp"` 触发 DIB 写回）。
- `writeClipboardText/Image`：调 `sw_clipboard_write`，返回 `sw_clipboard_sequence()`；失败返回 `null`。

**接入 `windows/runner` 的步骤（本次未改 runner，需后续接线）**：
1. 将 `adapters/flutter/clipboard_channel_adapter.h/.cpp` 加入 `windows/runner/CMakeLists.txt` 的
   `add_executable(${BINARY_NAME} WIN32 …)` 源列表（并在 runner 头文件里前向声明成员
   `std::unique_ptr<ClipboardChannelAdapter> clipboard_channel_;`）。
2. 链接 `SlimeWorksClipboard` 导入库（或在 runner target 中直接编译 `../native/windows/SlimeWorksClipboard/src/*.cpp`
   并定义 `SW_CLIPBOARD_STATIC`），保证 `SlimeWorksClipboard.dll` 与 `slime_works.exe` 同目录
   （安装器/打包脚本把 `out\x64\SlimeWorksClipboard.dll` 拷入 Release 目录）。
3. 在 `FlutterWindow::OnCreate()` 的 `RegisterPlugins(...)` 之后：
   `clipboard_channel_ = std::make_unique<ClipboardChannelAdapter>(flutter_controller_->engine()->messenger());`
   在 `FlutterWindow::OnDestroy()` 中先 `clipboard_channel_.reset();` 再释放 `flutter_controller_`。
4. 若还需用 C ABI 的监听回调模式（推送式），在 Runner 侧自行调用 `sw_clipboard_start/stop`；
   当前 Dart 契约是「定时轮询 `readClipboardChange`」，无需启动监听线程。
   若两者同时使用，注意 `readClipboardChange` 与监听回调都通过同一 `sw_clipboard_read` 语义读取，互不冲突。

也可完全不接 Flutter：其它 64 位宿主（Rust/C++）直接 `LoadLibrary("SlimeWorksClipboard.dll")` +
`GetProcAddress("sw_clipboard_read")` 等按 C ABI 调用即可（头文件兼容 C）。

## 6. 最小验收步骤（待 Windows 实机执行）

1. `build_x64.bat` 产出 DLL 与 `ClipboardProbe.exe`。
2. `ClipboardProbe.exe listen 30`：在记事本/浏览器复制普通文本 → 应打印 `[变化] kind=text …`；
   复制图片（截图工具/浏览器右键复制图片）→ 应打印 `[变化] kind=png|dib …`。
3. 同窗口运行 `ClipboardProbe.exe write-text "你好"`：应打印序列号，监听窗口**不应**打印变化（自身写入被排除），
   且记事本 Ctrl+V 得到 `你好`。
4. 用密码管理器（KeePass / 1Password / Bitwarden 等）复制密码：监听窗口**不应**打印变化；
   `ClipboardProbe.exe read` 应输出 `SENSITIVE(已排除)`。也可用脚本写入
   `ExcludeClipboardContentFromMonitorProcessing` / `Clipboard Viewer Ignore` / `CanIncludeInClipboardHistory=0` 验证。
5. 复制 >256KB 文本 / >10MB 图片：`read` 输出 `TOO_LARGE(超限)`，监听不回调。
6. 接好 Flutter 通道后：在 SlimeWorks 主应用打开「实时剪切板」，另一端（iOS/macOS）同步来的文本/图片 3 秒内可直接
   Ctrl+V 粘贴；本机复制普通文本会进入节点历史；关闭实时剪切板后不再写入系统剪切板。

## 7. 已知限制与风险（均未实机验证）

- **未编译/未运行验证**：全部源码与脚本依赖 Windows SDK 10 与 MSVC；首次编译若有个别 API/宏差异以编译器为准。
- **DIB 不做 PNG 转码**：`CF_DIB(V5)` 以原始 DIB 字节 + `image/bmp` 交付（避免引入 WIC 转码依赖），
  这会使 node 历史里的图片条目为 `image/bmp`；跨端显示依赖 Flutter/Skia 对 BMP 的解码能力（需真机确认）。
  如需统一为 PNG，可在 `ClipboardFormats.cpp` 中增加 WIC（`IWICImagingFactory`）转码路径。
- **DIB 10MB 上限按原始 DIB 计**：大分辨率截图的原始 DIB 可能超过 10MB（PNG 压缩后通常不会），
  此时会按 `SW_CLIP_ERR_TOO_LARGE` 拒绝且不回落其它格式；可考虑后续改为按 PNG 编码后再判断。
- **未监听 `WM_DRAWCLIPBOARD`/`SetClipboardViewer` 链**：仅使用 `AddClipboardFormatListener`（Vista+ 推荐）；
  不兼容极老系统。
- **敏感格式清单固定**：只识别上表 4 类标准标记；密码管理器的私有私有格式（如部分国产浏览器/密码管理器）未覆盖，
  需要按实机清单扩展 `IsClipboardMarkedSensitive()`。
- **`CanIncludeInClipboardHistory` 等 DWORD 读取**：假定为 `HGLOBAL` 4 字节 DWORD；若第三方以非 HGLOBAL 句柄写入，
  长度为 0 时会被保守排除（安全侧偏向）。
- **监听线程回调阻塞**：回调在 `WM_CLIPBOARDUPDATE` 处理中同步执行；若回调耗时过长会拖慢后续剪切板通知。
  Flutter 适配器采用轮询模式不启动监听线程，不受此影响。
- **未实测 `OpenClipboard` 重试参数**（最多 8 次、4→32ms 退避）在高频复制场景下的成功率；当前失败时静默跳过，
  下一轮轮询/下一次变化会再读取（Dart `ClipboardRealtimeCoordinator` 以 `changeCount` 推进）。
- **未测跨会话/远程桌面/剪贴板同步（RDP 双向剪贴板）与 UWP 应用**的混合行为。

## 8. 已做的静态核对（非编译验证）

- 全部文件 UTF-8；C 头文件可在 C 与 C++ 下包含（`extern "C"` + `<stddef.h>/<stdint.h>`）。
- 头文件声明的 8 个 `sw_clipboard_*` 函数与 `ClipboardBridge.cpp` 的 `extern "C"` 定义逐项一致；Flutter 适配器与
  `ClipboardProbe` 仅使用头文件中声明的符号；适配器的 4 个方法名/参数/返回字段与
  `lib/core/services/clipboard_platform_bridge.dart`、`clipboard_realtime_coordinator.dart` 逐项核对一致。
- 括号/引号配对、`#pragma once`、换行结尾由脚本统一检查（见 `native/windows/README.md`）。
- **未做**：MSVC 编译、链接、Windows 上实际监听/写入/敏感排除运行验证。
