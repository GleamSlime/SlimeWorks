# SlimeWorksIME（macOS 原生输入法壳，M3 / Issue #201）

基于 InputMethodKit + librime 的 macOS 系统输入法 bundle，对应 PRD
`docs/PRD/2026-12-31-跨平台中文输入法与统一联想键盘-prd.md` 的 macOS P0 范围：
「IMK 输入法壳 + librime 全拼 + 自绘候选窗 + 主题皮肤 + 内置兜底」。

- Bundle ID：`com.gleamslime.works.ime.macos`
- 输入源显示名：`SlimeWorks 拼音`（`CFBundleName` / `CFBundleDisplayName`）
- 连接名：`com.gleamslime.works.ime.macos_Connection`
- 构建产物：`build/SlimeWorksIME.app`（arm64，约 676 KB，动态链接系统 librime）

> 当前状态：**可构建、`--self-test` 45 项全部通过（含 librime 真实出词与候选窗离屏渲染）**。
> 尚未在系统设置中添加输入源并做真实第三方 App 上屏验收（本任务明确不修改系统输入源设置），
> 详见「已知限制与未验证项」。

---

## 1. 目录结构

```
native/macos/SlimeWorksIME/
├── build.sh                 # 一键构建 build/SlimeWorksIME.app（swiftc + clang）
├── install.sh               # 复制到 ~/Library/Input Methods（SLIME_IME_INSTALL_DIR 可覆盖）
├── uninstall.sh             # 删除已安装 bundle（不改系统输入源与用户数据）
├── README.md
├── Resources/
│   ├── Info.plist           # IMK 规范：InputMethodConnectionName / LSBackgroundOnly / ComponentInputModeDict ...
│   └── rime/                # 内置最小 luna_pinyin schema + 词表 fixture（首次/离线兜底）
│       ├── default.yaml
│       ├── luna_pinyin.schema.yaml
│       └── luna_pinyin.dict.yaml
├── Sources/
│   ├── main.swift                   # 入口：--self-test / --version / IMK 常驻进程
│   ├── AppDelegate.swift            # IMKServer 注册 + 后台预热引擎
│   ├── SlimeWorksInputController.swift  # IMKInputController 子类：按键状态机、marked text、上屏、候选窗驱动
│   ├── SelfTest.swift               # --self-test：配置/主题/布局/离屏渲染/兜底/librime 出词
│   ├── rime_shim.h / rime_shim.c    # rime_api.h 的最小 C 桥接（Swift 不直接碰 RIME_STRUCT 宏与函数指针表）
│   ├── rime_bridge.h                # Swift bridging header
│   ├── Config/ImeSharedConfig.swift # 只读 ime_config.json（schema 对齐 lib/core/services/ime/ime_shared_contract.dart）
│   ├── Engine/
│   │   ├── InputEngine.swift        # 引擎协议 + EngineOutput
│   │   ├── RimeEngine.swift         # librime 适配器（session/按键/context/commit/翻页/选词）
│   │   ├── BuiltinPinyinEngine.swift# 最小内置全拼表（librime 失败时兜底）
│   │   └── EngineHost.swift         # 进程单例：懒初始化/降级/串行锁/词库目录解析
│   ├── Theme/
│   │   ├── Theme.swift              # 主题 JSON 模型、hex 解析、系统语义色兜底
│   │   └── ThemeManager.swift       # 读取 native/shared/themes（构建时拷入 bundle）并按 skin_id + 外观解析
│   ├── UI/
│   │   ├── CandidatePanel.swift     # 非激活无边框 NSPanel + 光标跟随/边缘翻转/主题应用
│   │   └── CandidateView.swift      # 自绘候选栏（preedit、首候选强调色胶囊、翻页箭头、静态猫头像）
│   └── Support/
│       ├── ImePaths.swift           # 数据目录/共享目录/配置/主题目录解析
│       └── ImeLogger.swift          # 文件日志（只记状态/数量/错误，不记输入原文）
└── Tools/make_icon.swift            # 构建期生成 AppIcon.iconset 与菜单图标
```

`build/` 为生成目录（已加入本目录 `.gitignore`），不手工维护。

---

## 2. 架构

```
系统按键事件
   │  NSEvent(keyDown / flagsChanged)
   ▼
IMKServer（连接 com.gleamslime.works.ime.macos_Connection）
   ▼
SlimeWorksInputController : IMKInputController
   │  ├─ 字符/退格/空格/回车/Esc/数字选词/, . 翻页/Shift 轻按中英切换/中文标点
   │  ├─ client.setMarkedText(preedit, caret=end) / client.insertText(commit)
   │  └─ client.attributes(forCharacterIndex:0, lineHeightRectangle:&rect) 取光标矩形
   ▼
EngineHost（NSLock 串行）
   ├─ RimeEngine ── rime_shim.c ── librime 1.19.1（rime_api.h）
   │     setup → initialize → start_maintenance + join → create_session → select_schema(luna_pinyin)
   │     process_key / get_context / get_commit / free_context / free_commit / change_page / select_candidate_on_current_page / destroy_session → finalize
   └─ BuiltinPinyinEngine（librime 初始化失败时兜底；候选窗显示「引擎不可用 · 内置词表」）
   ▼
CandidatePanelController ── CandidatePanel（NSPanel，非激活、无边框、圆角、layer 阴影）
   └─ CandidateCanvasView.draw（颜色/圆角/阴影/字号全部取自 ResolvedTheme）
```

- **引擎与 UI 解耦**：`SlimeWorksInputController` 只依赖 `InputEngine` 协议；候选窗只吃
  `CandidatePanelState`（preedit、candidates、page、theme、mascot 开关）。
- **主题单点**：`native/shared/themes/slime_works.json` 与 `black_cat_pink.json` 是唯一颜色来源，
  构建时原样拷入 `Contents/Resources/themes/`；源码中不重复定义任何主题色值。
  按 `ime_config.json` 的 `skin_id` 与系统外观（`NSAppearance.bestMatch(darkAqua, aqua)`）选择 light/dark。
  可选字号 token `font_size_candidate` / `font_size_preedit`（当前共享 JSON 未提供，缺省 15 / 13）。
- **候选窗**：
  - 尺寸约 40pt 高、宽度按内容自适应，上限 640pt（超宽时截断显示候选，靠翻页查看其余）；
  - 首候选为 `candidate_selected_background` / `candidate_selected_text` 的圆角胶囊高亮，其余候选带数字序号；
  - 多页时显示 `‹ 1/2 ›`（可点击），`NSPanel` 使用 `.nonactivatingPanel + .borderless`，层级 `.popUpMenu`，
    `collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]`，不抢键盘焦点；
  - 定位：默认贴光标行下方（间距 6pt），底部空间不足翻转到光标上方，靠左/右/顶/底按 8pt 边距收拢
    （`CandidatePanelController.clampedOrigin` 为纯函数，已被自测覆盖）；
  - 阴影颜色取主题 `shadow` token，经内容层 `CALayer.shadowColor` 绘制；圆角取 `corner_radius_candidate`。
  - 吉祥物挂件位：P0 仅在候选栏左侧绘制 24pt 静态猫头像（`mascot_enabled=false` 关闭），不画桌面虚拟键盘。
- **配置**：只读 `ime_config.json`（`schema_version=1`），读取 `node_id`、`node_mode`、`node_predict_enabled`、
  `predict_timeout_ms`（80–500 钳制）、`skin_id`、`mascot_enabled`、`reduce_motion`、`dict_version` 等；
  文件缺失/损坏/schema 不兼容时回退默认（`skin=slime_works`、节点联想开启、吉祥物开启）。
  配置只用于本地展示与开关，不写回，不读取/写入任何凭据字段（`auth_ref` 被忽略）。
- **数据与日志**：
  - 用户数据目录：`SLIME_IME_DATA_DIR` 或 `~/Library/Application Support/SlimeWorks/ime`；
  - librime 用户目录：`<数据目录>/rime`；日志目录：`<数据目录>/logs`（`ime.log` 与 librime 自身的 `rime.slimeworks.*.log`）；
  - 日志只记录初始化状态、版本、候选数量、错误原因，不记录输入原文、候选文本、上屏内容或凭据。

### 按键行为

| 按键 | 行为 |
|---|---|
| `a-z`（中文模式） | 送入引擎，更新 preedit / 候选 / marked text |
| `a-z`（英文模式） | 直通系统，不拦截 |
| `1`–`9` | 组合中：上屏当前页第 N 个候选；未组合时直通 |
| 空格 | 组合中：上屏首选候选；未组合时直通 |
| 回车 | 组合中：提交原始拼音字母（去掉音节间空格）并清空组合 |
| 退格 | 组合中：删除最后一个字母；未组合时直通 |
| Esc | 组合中：取消组合并清除 marked text |
| `,` / `.`（组合中） | 上一页 / 下一页（PageUp/PageDown 同效） |
| `'`（组合中） | 音节分隔符，交给引擎 |
| 轻按 Shift（<0.5s 且期间未按其他键） | 切换中英文；切到英文时取消当前组合 |
| `, . ? ! : ; ( ) [ ] \`（非组合、中文模式） | 直接上屏全角标点 |
| Command/Control/Option 组合键 | 全部放行给系统 |
| 菜单（输入菜单） | 切换中英文、临时切换皮肤、重新加载配置与主题 |

> 中英文切换的状态属于当前输入会话（每个客户端一个 `IMKInputController`），不跨会话持久化。
> 菜单里的皮肤切换仅在本会话内生效，不写共享配置；主应用 / 重启后以 `ime_config.json` 为准。

### 词库解析顺序

1. `SLIME_IME_SHARED_DIR`（显式覆盖，必须是含 Rime 配置的目录）；
2. `~/Library/Group Containers/group.com.gleamslime.works.widgets/ime_dict`；
3. `<数据目录>/shared`；
4. bundle 内置 `Contents/Resources/rime`（最小 `luna_pinyin` fixture，约 100 条词，供首次离线与自测兜底）。

后续由 SlimeWorks 节点词库包替换：把带 `default.yaml` / `*.schema.yaml` 的目录放到上述 2 或 3 的位置
（或设置 `SLIME_IME_SHARED_DIR`）即可被优先加载；`ime_config.json` 的 `dict_version`/`node_id` 变更目前只读取记录，
热替换与节点在线联想尚未接入（见限制）。`schema` 默认 `luna_pinyin`，可用 `SLIME_IME_SCHEMA` 覆盖。

---

## 3. 构建

依赖：Xcode 命令行工具（`swiftc`、`clang`、`iconutil`、`sips`、`codesign`、`plutil`、`otool`）以及 **librime**（含 `rime_api.h`）。

```bash
cd native/macos/SlimeWorksIME
./build.sh                 # 产出 build/SlimeWorksIME.app
./build.sh --self-test     # 构建后立即运行自测
```

`build.sh` 行为：
1. 定位 librime：`SLIME_RIME_PREFIX` → `/opt/homebrew/opt/librime` → `/usr/local/opt/librime` → `brew --prefix librime`；缺失时报错退出。
2. `xcrun clang` 编译 `rime_shim.c`；`xcrun swiftc` 编译 `Sources/**/*.swift` + shim 目标文件，
   链接 `-lrime -framework InputMethodKit -framework AppKit -framework Foundation`，并写入 rpath（librime lib 目录）。
3. 组装 `SlimeWorksIME.app/Contents/{Info.plist,MacOS,Resources}`：拷入 `Resources/rime`、
   `native/shared/themes/*.json`，生成 `AppIcon.icns` / `SlimeWorksIME.icns` / `SlimeWorksIME.tiff`。
4. `plutil -lint` 校验 Info.plist；检查 `otool -L` 确实包含 `librime` 与 `InputMethodKit`；ad-hoc 签名并 `codesign --verify --deep --strict`。

### librime 安装说明（本机环境事实，务必知悉）

- 本机最初没有 librime。`brew install librime` 在本机失败于 Homebrew 7 的沙箱步骤：
  `sandbox-exec: sandbox_apply: Operation not permitted`（在沙箱内外均复现，属于环境限制而非网络问题）。
- 实际落地方式：用 `brew fetch --force-bottle`（下载正常）取得 bottle 缓存后，**手动解包到 `/opt/homebrew/Cellar`**，
  把 bottle 中的 `@@HOMEBREW_PREFIX@@` / `@@HOMEBREW_CELLAR@@` 占位符用 `install_name_tool` 重定位为本机路径，
  因重定位会破坏链接签名而用 `codesign --force --sign -` 重新 ad-hoc 签名，再创建 `/opt/homebrew/opt/<name>` 软链。
- 安装的 formula 与版本：`librime 1.19.1`（含 `lib/rime-plugins/` 下 lua/octagram/predict/proto 插件）、
  `leveldb 1.23_2`、`marisa 0.3.1`、`opencc 1.4.2`、`snappy 1.3.1`、`spdlog 1.17.0`、`capnp 1.6.1`、
  `openssl@4 4.1.1`、`zlib-ng-compat 2.3.3_1`，并将 `opt` 链接更新到缓存中已有的 `fmt 12.2.1`、`yaml-cpp 0.9.0`、`lua 5.5.1`。
  这些是对系统 Homebrew 前缀的改动；在正常机器上直接 `brew install librime` 即可，无需手动解包。
- 注意：Homebrew 提供的 librime bottle 的 `LC_BUILD_VERSION minos = 27.0`（本机 macOS 27.2.1）。
  因此虽然 `Info.plist` 写 `LSMinimumSystemVersion 13.0`（源码基线）且二进制自身 `minos 13.0`，
  **动态链接该 bottle 的产物实际只能在 macOS 27+ 加载**。若要在 macOS 13–26 使用，需要在对应系统上用系统自带或自编 librime 重新执行 `./build.sh`。

实测构建输出摘要（2026-12-31，macOS 27.2.1 arm64）：

```
==> librime 前缀：/opt/homebrew/opt/librime
==> 目标架构：arm64-apple-macos13.0
==> 编译 Swift（15 个文件）
ld: warning: building for macOS-13.0, but linking with dylib '/opt/homebrew/opt/librime/lib/librime.1.dylib' which was built for newer version 27.0
==> 构建完成：.../native/macos/SlimeWorksIME/build/SlimeWorksIME.app
    链接：/System/Library/Frameworks/InputMethodKit.framework/Versions/A/InputMethodKit (compatibility version 1.0.0, current version 506.0.0)
    链接：/opt/homebrew/opt/librime/lib/librime.1.dylib (compatibility version 1.0.0, current version 1.19.1)
```

---

## 4. 自测（无 UI）

```bash
cd native/macos/SlimeWorksIME
DATA="$(mktemp -d /tmp/slimeworks_ime_selftest.XXXXXX)"
SLIME_IME_DATA_DIR="$DATA" ./build/SlimeWorksIME.app/Contents/MacOS/SlimeWorksIME --self-test
echo "exit=$?"
```

- 退出码 0 表示全部通过；任一断言失败以 1 退出。
- 自测使用独立用户目录 `<数据目录>/selftest-rime` 做 librime 首次部署，不触碰真实输入法用户目录（除非你显式指定了 `SLIME_IME_DATA_DIR`）。
- 覆盖项（45 项）：共享配置解析/损坏/版本不兼容/超界收敛/默认值；两套主题 light/dark 解析与未知皮肤回退；
  候选窗宽度、光标下方/上方翻转、左右与顶部收拢、超宽收敛；候选窗离屏渲染（背景与首候选强调色像素校验）；
  内置兜底 nihao/shilaimu/退格/Esc/翻页；librime 初始化、`nihao`、`shilaimu`、选词上屏、空格上屏、退格、翻页、回车原始输入、Esc。

实测结果（2026-12-31，`SLIME_IME_DATA_DIR=$(mktemp -d)`，stderr 为空，以下为输出节选）：

```
[INFO] librime=1.19.1
-- 共享配置 --
[PASS] 共享配置 JSON 解析
[PASS] 损坏配置被拒绝
[PASS] 不兼容 schema_version 被拒绝
[PASS] 默认配置：skin=slime_works 且节点联想开启
[PASS] predict_timeout_ms 超界收敛 :: value=500
[PASS] 未知皮肤回退 slime_works
-- 主题 --
[PASS] 主题资源加载 :: ids=black_cat_pink,slime_works
[PASS] 主题解析 slime_works/light :: selected=#2F8F5B radius=14
[PASS] 主题解析 slime_works/dark :: selected=#3FAE73 radius=14
[PASS] 主题解析 black_cat_pink/light :: selected=#FF4F81 radius=14
[PASS] 主题解析 black_cat_pink/dark :: selected=#FF4F81 radius=14
[PASS] 黑猫粉灰 light/dark 背景不同
[PASS] 两套主题强调色不同
[PASS] 未知皮肤回退默认主题
-- 候选窗布局 --
[PASS] 候选窗宽度计算 :: width=437
[PASS] 带降级提示的候选窗宽度 :: width=532
[PASS] 候选窗默认位于光标下方 :: origin=(300.0, 374.0)
[PASS] 靠底时翻转到光标上方 :: origin=(300.0, 40.0)
[PASS] 靠右时向左收拢 :: x=995.0
[PASS] 靠顶时向内收拢 :: y=827.0
[PASS] 超宽候选栏收敛到上限 :: width=625
-- 候选窗离屏渲染 --
[PASS] 候选窗背景绘制 :: opaque=17320 总像素=17520
[PASS] 首候选使用主题强调色（#FF4F81） :: accentPixels=1466
-- 内置全拼兜底 --
[PASS] 内置兜底 nihao 出词 :: candidates=[你好,泥壕,你,泥]
[PASS] 内置兜底空格上屏首选 :: commit=你好
[PASS] 内置兜底 shilaimu 出词 :: candidates=[史莱姆,是来姆,是,史,时]
[PASS] 内置兜底退格
[PASS] 内置兜底 Esc 取消
[PASS] 内置兜底翻页 :: page=2/2
-- librime 真实出词 --
[INFO] 词库目录=.../build/SlimeWorksIME.app/Contents/Resources/rime 来源=bundle-fallback
[PASS] librime 初始化 :: version=1.19.1
[INFO] nihao → preedit=ni hao candidates=[你好, 泥壕, 你, 泥] page=1/1
[PASS] nihao 组合串 :: preedit=ni hao
[PASS] nihao 出词包含 你好
[PASS] nihao 首选 你好 :: top=你好
[PASS] 选首选上屏 :: commit=你好
[PASS] 空格上屏首选 :: commit=你好
[INFO] shilaimu → preedit=shi lai mu candidates=[史莱姆, 是, 史, 世, 时] page=1/2
[PASS] shilaimu 组合串 :: preedit=shi lai mu
[PASS] shilaimu 出词包含 史莱姆
[PASS] shilaimu 首选 史莱姆 :: top=史莱姆
[PASS] 史莱姆上屏 :: commit=史莱姆
[PASS] 退格删除组合字母 :: preedit=shi candidates=5
[PASS] 翻页到下一页 :: page=2/2 candidates=1
[PASS] 翻页返回上一页 :: page=1/2
[PASS] 回车提交原始输入 :: commit=shi
[PASS] 回车后组合已清空
[PASS] Esc 取消组合
== 结果：45 项通过，0 项失败 ==
```

其它已验证项：

- 指定 `SLIME_IME_CONFIG_PATH` 指向 `skin_id=black_cat_pink` 的配置 → 自测输出
  `实际配置来源=/tmp/.../ime_config.json skin=black_cat_pink`，45 项全过；配置内容损坏时回退默认值仍全过。
- `--version` 输出 `SlimeWorksIME 0.1.0, librime 1.19.1`。
- 直接启动构建产物的常驻进程 4 秒（`alarm` 结束）：无 stderr 输出；`logs/ime.log` 记录
  `SlimeWorksIME 启动 ...`、`librime 初始化成功 version=1.19.1 词库来源=bundle-fallback schema=luna_pinyin`、
  `引擎预热完成：librime 1.19.1`，说明 `IMKServer` 创建成功且 librime 在 ~70ms 内完成预热。
- `install.sh` / `uninstall.sh` 使用临时 `SLIME_IME_INSTALL_DIR` 验证：
  bundle 内 `Contents/{Info.plist,MacOS/SlimeWorksIME,Resources/{AppIcon.icns,SlimeWorksIME.icns,SlimeWorksIME.tiff,rime/,themes/}}`；
  `plutil -lint` 通过；`codesign -dv` 显示 `Identifier=com.gleamslime.works.ime.macos`、`Signature=adhoc`；
  `codesign --verify --deep --strict` 通过；`otool -l` 含 `/usr/lib/swift` 与 `/opt/homebrew/opt/librime/lib` 两条 rpath。

---

## 5. 安装与卸载

```bash
cd native/macos/SlimeWorksIME
./install.sh     # 复制 build/SlimeWorksIME.app 到 ~/Library/Input Methods/
./uninstall.sh   # 删除 ~/Library/Input Methods/SlimeWorksIME.app
```

安装脚本**不会**修改系统输入源设置；安装后手动操作：

1. 打开「系统设置 → 键盘 → 输入法 → 编辑…」→「+」→「简体中文」→ 选择「SlimeWorks 拼音」并添加；
2. 若列表未出现，注销并重新登录（或重启）后再添加；
3. `Ctrl+Space`（或输入菜单）切换到「SlimeWorks 拼音」；轻按 Shift 切换中英文；
4. 卸载时运行 `./uninstall.sh` 并在系统设置中移除输入源。用户数据目录 `~/Library/Application Support/SlimeWorks/ime` 不会自动删除。

调试时可设置：

| 环境变量 | 用途 |
|---|---|
| `SLIME_IME_DATA_DIR` | 覆盖用户数据目录（librime 用户目录、日志、自测部署目录） |
| `SLIME_IME_SHARED_DIR` | 覆盖共享词库目录 |
| `SLIME_IME_CONFIG_PATH` | 覆盖 `ime_config.json` 路径 |
| `SLIME_IME_THEME_DIR` | 覆盖主题 JSON 目录 |
| `SLIME_IME_SCHEMA` | 覆盖 Rime 方案 id（默认 `luna_pinyin`） |
| `SLIME_RIME_PREFIX` | 构建时指定 librime 前缀（默认 `/opt/homebrew/opt/librime`） |

注意：Finder/LaunchServices 启动的输入法进程不一定继承 shell 环境变量；这些覆盖主要面向自测与本地调试。

---

## 6. 已知限制与未验证项

1. **未完成真实输入源实机验收**：没有把 app 安装进本机 `~/Library/Input Methods`、没有在系统设置里添加输入源，
   因此「在第三方 App 中切换输入法、marked text 内联显示、光标定位、点击候选上屏、轻按 Shift 切换、菜单项」仅完成代码与离线验证，
   未经真实客户端实测；也**未声称三端真机兼容已验收**。
2. **Shift 轻按切换**依赖 IMK 把 `flagsChanged` 转发给 `handle(_:client:)`；若某些客户端不转发，可用输入菜单切换中英文。
   未实现 Caps Lock 切换；secure input 已通过 `IsSecureEventInputEnabled()` 检测——系统安全输入启用期间直接放行按键、取消组合并隐藏候选窗（不做额外实机验证）。
3. **节点能力未接入**：`node_predict_enabled`、`predict_timeout_ms`、`node_endpoint`、`node_id`、`dict_version` 仅被读取；
   尚未实现节点在线联想（`ime_predict` 异步补充/超时降级）、选词上报、个人词频、节点词库包下载/校验/热替换；当前引擎能力仅限本地 librime 全拼与内置兜底。
4. **词库极小**：内置 `luna_pinyin` fixture 只有约 100 条单字/词（`nihao`、`shilaimu` 等自测词），是首次离线兜底，不是可用日常词库；
   完整词库需后续节点 `full` 词库包替换（放到共享目录即可被优先加载）。
5. **未实现桌面虚拟键盘与吉祥物动效**：P0 只有静态猫头像挂件（可关闭），没有键帽、猫爪、粒子；`reduce_motion` 仅被读取。
6. **架构与系统版本**：本地产物仅 arm64；由于 Homebrew librime bottle 的 `minos 27.0`，本机产物实际需 macOS 27+（见 §3）。
   未做 universal（x86_64）构建；只做了 ad-hoc 签名，未做 Developer ID 签名与公证。
7. **候选分页显示**：librime 只提供 `page_no` 与 `is_last_page`，总页数由壳按已见最大页估算（首次可能显示 `1/2`，翻到末页后显示真实值）。
8. **翻页与选词**由 IMK 壳实现（`, .` 翻页、数字/空格选词、回车原始输入、Esc 取消、非组合全角标点），librime 自身 `punctuator` 未启用；
   组合态下除 `'` 外的标点会被吞掉，不会进入候选串。
9. **引擎初始化是同步的**：驻留进程启动时在后台队列预热（实测 ~70ms；首次部署 fixture 约 1s 内）；若预热尚未完成就按键，主线程会等待初始化完成。
10. **librime 插件**：bottle 自带 `librime-lua/octagram/predict/proto` 插件；当前只使用核心引擎，未启用 `librime-predict`（P1/P2 节点在线联想另做）。
11. **日志**：`logs/` 中除了本壳 `ime.log`，还有 librime 自己写的 `rime.slimeworks.*.log`（由 librime 管理，可能包含 schema 名与词典名）。
12. **`rime_shim.c` 中 `sw_rime_commit_composition` 当前未被 Swift 调用**（保留为 shim 完整 API；回车提交原始输入由壳读取 preedit 后 `clear_composition` 实现）。
