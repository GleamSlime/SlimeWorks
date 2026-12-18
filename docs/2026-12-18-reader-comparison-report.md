# SlimeWorks 书库阅读器 vs textbook-learn-app 对比报告

- 日期：2026-12-18
- SlimeWorks 基准提交：`34019c7b7bcd98e60e5591f9f4449dcd53b1d84a`（Merge branch 'develop'）
- 对比对象：`https://github.com/GleamSlime/textbook-learn-app`（tiptap 前端 dist 渲染）
- 实测环境：Linux 6.18.5 x86_64 / 5 vCPU / 10 GB RAM；Dart 3.14.0；Flutter 3.50.1；rustc 1.93.0

> **先说明阻塞项**：参考仓库 `GleamSlime/textbook-learn-app` 在本任务环境**不可访问**（非公开/无凭据），无法克隆源码、dist 构建产物或运行参考项目。因此：
> - 参考项目的“tiptap dist 如何加载、数据流、构建产物、依赖、功能实现、性能”**均未验证**，报告中不会编造；
> - 本报告完整给出 **SlimeWorks 侧有代码/行号证据的架构、功能矩阵与实测性能**，并在参考侧标注“未验证”；
> - 结论部分基于 SlimeWorks 现状与通用架构约束给出，等拿到参考仓库/压缩包/访问权限后可据第 6 节清单补齐参考侧实测并复核结论。

---

## 1. 参考项目访问结果（阻塞证据）

| 尝试 | 命令 | 结果 |
|---|---|---|
| 克隆 | `git clone --depth 1 https://github.com/GleamSlime/textbook-learn-app.git`（`GIT_TERMINAL_PROMPT=0`） | 要求用户名认证：`fatal: could not read Username for 'https://github.com': terminal prompts disabled` |
| 仓库页 | `curl -sS -o /dev/null -w '%{http_code}' https://github.com/GleamSlime/textbook-learn-app` | `404`（GitHub 对私有/不存在仓库均返回 404） |
| API | `curl https://api.github.com/repos/GleamSlime/textbook-learn-app` | `403`（未认证/代理限制；不能据此判断存在性，页面 404 为准） |
| 公开仓库列表 | `https://github.com/GleamSlime?tab=repositories` | 未出现 `textbook-learn-app` 或明显等价的阅读器仓库 |
| Web 搜索 | `"textbook-learn-app" tiptap GleamSlime` | 无相关结果 |

**结论**：无法确认参考项目的 tiptap dist 加载方式（WebView / JS bridge / 独立 Web）、数据流、构建产物与依赖；本报告所有参考侧条目统一标记为 **未验证（需补访问）**。用户给出的唯一前提是“tiptap 前端 dist 渲染”，仅用于问题框定，不作为已验证事实。

---

## 2. SlimeWorks 阅读器架构（已核实）

### 2.1 入口与数据流

```text
本机阅读（推荐主链路）
  lib/pages/novel_reader/novel_reader_page.dart
    ├─ GetX NovelReaderViewModel (lib/view_models/novel_reader_viewmodel.dart)
    │    ├─ FRB → rust/novel_reader/src/api/mod.rs:659 get_novel_content / :744 get_chapter_content
    │    ├─ FRB → rust/novel_reader/src/api/api_search.rs:93 search_in_novel
    │    └─ NovelAnnotationController → LocalNovelAnnotationRepository → Rust db(redb) 表 novel_annotations
    └─ ReaderContent (lib/pages/novel_reader/components/reader_content.dart)
         ├─ 模式判断：HTML/图片 → HtmlWidget；否则 SelectableText
         ├─ 分页：ReaderPaginator（Flutter TextPainter 测量行高/页高）
         ├─ 批注：applyReaderAnnotationsToHtml（DOM 包 span）+ ReaderAnnotationMark
         └─ UI：SelectionArea/SelectionListener + 选区气泡 + 目录/搜索/批注/设置/更多面板

远程节点阅读
  lib/pages/collection/library/components/remote_novel_reader_dialog.dart
    ├─ NodeSettingsService.action：list_novels / get_novel_content / get_chapter_content / search_in_novel
    │    → rust/src/node_server/handlers.rs:1503 / :1534 / :1386
    ├─ 章节图片不内嵌 base64：get_chapter_content_with_options(embed_images=false)
    │    → 客户端按需请求 /node/novel_epub_image（node_novel_image_urls.dart:65）
    └─ 复用同一套 ReaderPaginator、ReaderAnnotationController（RemoteNovelAnnotationRepository）
        与目录/搜索/设置/批注面板

Rust 解析与缓存（novel_reader crate）
  EPUB：按 spine 元数据 + 按章读取 HTML、内联 CSS 类规则、图片 base64 或资源路径
  TXT ：编码检测 + 6 条章节标题正则；DOCX：线性扫描 OOXML + 图片内联预算
  PDF ：仅文字层（扫描版拒绝）；内容 LRU 5 本、磁盘缓存 30 分钟、搜索文本缓存 32MB/8 本
```

关键入口与组件证据：

| 项 | 证据 |
|---|---|
| 本机阅读页 | `lib/pages/novel_reader/novel_reader_page.dart:229-343`（面板装配）、`:562`、`:772`（移动/桌面均 `paginated: true`） |
| 远程阅读页 | `lib/pages/collection/library/components/remote_novel_reader_dialog.dart:331` 起；搜索 `:1362`；设置 `:1534` |
| 正文渲染 | `reader_content.dart:1555`（应用批注）、`:1560`（SelectionArea）、`:1578`（HtmlWidget）、`:1733-1734`（`RenderMode.column` + `enableCaching`） |
| 纯文本回退 | `reader_content.dart:358`、`:1310-1335`（显示纯文本/强制纯文本开关）、`:1472` |
| 分页器 | `lib/core/utils/reader_paginator.dart:195`（窗口 12000 字符）、`:198`（异步阈值 40000）、`:225/:276`（文本/HTML 分页） |
| 批注渲染 | `lib/core/utils/reader_annotation_render.dart:8`（可见文本）、`:76`（HTML→可见文本映射）、`:303`（HTML 包 span）、`:407`（纯文本 span） |
| Rust 章节 API | `rust/novel_reader/src/api/mod.rs:744-817` |
| 远程节点 action | `rust/src/node_server/handlers.rs:1386`（search_in_novel）、`:1503`（get_novel_content）、`:1534`（get_chapter_content，EPUB 仅返回资源路径） |
| 节点图片 URL | `lib/core/services/node/node_novel_image_urls.dart:65` |
| 节点搜索客户端 | `lib/core/services/node/node_settings_service.dart:2353` |

### 2.2 解析与存储细节

- **EPUB**：`EpubParser::get_chapter_content_with_options`（`rust/novel_reader/src/parser/parser_epub.rs:479-585`）按 spine 读取单章 XHTML；命中 book_disk_cache 时直接读缓存（`:490-501`）；图片仅处理本章 `<img src>` 并内嵌 data URL（`:594-663`），远程模式改写为资源路径（`:664+`）；CSS 只抽取 `.class { ... }` 规则并内联到 `class` 属性（`:731-755`、`:759-817`）。
- **TXT**：`parser_txt.rs:27-36` 解析，`:39-47` 编码回退（`chardetng`/`encoding_rs`），`:56-90` 章节标题 6 条正则（章/节/回/卷/Chapter N/`N.`）。
- **DOCX**：`parser_docx.rs:27-32` 单图 12MB / 整本 24MB 内联预算；`:36-56` 线性扫描 `word/document.xml` 输出净化 HTML。
- **PDF**：`parser_pdf.rs:22-35` 只有文字层，`MIN_CHARS_PER_PAGE=20` 拒绝扫描版；无图片/复杂版式还原。
- **批注存储**：`rust/novel_reader/src/api/api_annotations.rs:12` 表 `novel_annotations`；`:32-55` 校验 `bookmark|highlight|thought`；`:87` 列表、`:113` upsert、`:148` 删除；本地走 `LocalNovelAnnotationRepository`，远程走 `RemoteNovelAnnotationRepository`（`lib/core/services/novel_annotation_repository.dart`）。

### 2.3 构建产物与依赖

- Flutter/Dart 应用 + FRB 生成代码（`packages/slime_rust/lib/rust/`、`rust/src/frb_generated.rs`，自动生成不可手改）+ Rust 库/无头 `slime_node`。
- 阅读器核心渲染依赖：`pubspec.yaml:104` `flutter_widget_from_html: ^0.15.2`、`:105` `html: ^0.15.6`、`:112` `flutter_widget_from_html_core: ^0.15.2`。`flutter_widget_from_html` 完整版在 core 基础上额外带 SVG、audio/video（chewie/just_audio）、iframe（webview）、网络图缓存、url_launcher（包内 `lib/src/widget_factory.dart`）；阅读器本机正文未使用 WebView。
- Rust 侧依赖（`rust/novel_reader/Cargo.toml`）：`epub`、`zip`、`image`、`pdf-extract`、`encoding_rs`、`chardetng`、`regex`、`serde`、`flutter_rust_bridge`、`tokio`、`reqwest`、`db_module`、`slime_logger` 等。
- 参考项目构建产物/依赖：**未验证**。

---

## 3. 功能矩阵

说明：参考项目侧因仓库不可访问全部为“未验证”，下表不推测其实现细节；“差距/风险”是对 SlimeWorks 自身现状的评估。

| 能力 | SlimeWorks 现状与限制 | 证据（文件:行号） | 参考项目（tiptap/dist） |
|---|---|---|---|
| **HTML 保真** | 解析器保留原始 XHTML；CSS **只**抽取 `.class{}` 简单规则并内联，不处理 id/标签/后代选择器、`@media`、级联优先级、外链样式；渲染交给 `flutter_widget_from_html`（CSS 子集，无 JS）。本机图片转 data URI；远程改写资源路径。 | `rust/novel_reader/src/parser/parser_epub.rs:479-585`、`:759-817`、`:594-663`；`reader_content.dart:1578`、`:1635-1650` | 未验证 |
| **富文本** | 由 `flutter_widget_from_html_core` 支持常见语义标签：`a/b/strong/i/em/u/s/h1-h6/div/p/br/hr/ol/ul/li/blockquote/code/pre/kbd/samp/tt/table/tr/th/td/ruby/rt/details/summary/sub/sup/mark/img/font/ins/del` 等（`core_widget_factory.dart:682-1010`）；完整包再加 SVG/音视频/iframe。但受 CSS 内联能力与库 CSS 子集限制。 | `pubspec.yaml:104`；pub cache `flutter_widget_from_html_core-0.15.2/lib/src/core_widget_factory.dart:682-1010`、`lib/src/widgets/html_table.dart`、`html_ruby.dart`、`html_details.dart` | 未验证 |
| **标注/高亮** | 三种记录：划线（实线下划线）、想法（引用+笔记，蓝色浅底）、书签（点线，固定色 `0xFFBA69C0`）；选区气泡 5 种颜色 + 收藏/复制/划线/写想法；点标注可打开详情编辑；批注面板分“笔记/划线”两 Tab、支持搜索/跳转/删除/改色；书签在目录面板按章分组展示。限制：重叠区间只显示 `updatedAt` 最新的一条（无嵌套样式）；批注位置依赖可见文本字符偏移，HTML 变更后映射可能漂移。 | 气泡：`reader_annotation_menu.dart:31-37`、`:499-516`；渲染：`reader_annotation_render.dart:303-405`、`:653-688`、重叠 `:622-650`；面板：`reader_annotation_panel.dart:139`、`:298-299`、`:434`；目录书签：`reader_catalog_panel.dart:568-636`；Rust 校验/存储：`api_annotations.rs:32-55`、`:87-178` | 未验证 |
| **搜索** | Rust 全文搜索：大小写不敏感子串匹配（CJK 无大小写走快路径）、±50 字符摘要、字符偏移；上限 **每章 200 条 / 全书 2000 条**；内存 LRU 32MB/8 本 + 磁盘缓存。UI：500ms 防抖、结果列表、当前命中高亮、上一/下一命中跳转、历史最多 20 条全局共享。远程节点同 action `search_in_novel`。限制：非正则/非分词/非整词；HTML 高亮走独立正则扫描（`_highlightHtml`），与 Rust 去标签/实体处理的计数在极端 HTML 下可能不一致。 | `rust/novel_reader/src/api/api_search.rs:51`、`:58`、`:93-109`、`:139-210`；缓存 `api_search_cache.rs:39-40`；面板 `reader_search_panel.dart:116`；历史 `reader_search_history.dart:8-9`；高亮 `reader_content.dart:3178-3306`；节点 `handlers.rs:1386` | 未验证 |
| **翻译** | **当前 UI 不可达**：ViewModel 有 Ollama 逐段翻译、流式更新、失败重试/取消、HTML `data-translated` 段落渲染与重试组件；但 `isAutoTranslateEnabled` 固定初始化为 `false` 且仅由未被 UI 调用的 `toggleAutoTranslate()` 修改；`showTranslationPanel()` 为空实现；全仓 `grep translateCurrentChapter` 在 ViewModel 之外无调用方。PRD 描述的“更多/翻译面板 → 选模型 → 翻译”尚未接线。 | `novel_reader_viewmodel.dart:51`、`:139`、`:311`、`:401`、`:762-764`、`:767`、`:1070`；渲染分支 `reader_content.dart:1678-1699`；PRD 承诺 `docs/PRD/2026-12-18-阅读器-prd.md:87`、`:124-127`、`:150` | 未验证 |
| **TTS** | 无实现、无依赖；PRD 明确非目标：“不做 TTS/听书（当前代码未实现【待确认】）”。 | `docs/PRD/2026-12-18-阅读器-prd.md:34`；`pubspec.yaml` 无 TTS/音频朗读依赖 | 未验证 |
| **分页/滚动** | 本机桌面/移动两个入口均固定 `paginated: true`。`ReaderPaginator` 用 `TextPainter` 按窗口 12000 字符测量；>40000 字符走异步分页并显示 loading；HTML 分页保留祖先样式、按节点切片、估算图片高度；桌面宽度 ≥1000 双栏、手机宽度 ≥700 双栏（单栏结果共享一屏）；Android/iOS 支持纸张卷曲翻页（可设置关闭），桌面横向滑动。自然滚动/虚拟滚动分支（>200000 字符、块 15000）保留但因入口固定分页，本机当前不走。 | `novel_reader_page.dart:571`、`:781`；`reader_paginator.dart:195`、`:198`、`:225-320`、`:329-431`；`reader_mobile_layout.dart:39-51`；虚拟滚动 `reader_content.dart:371-373`、`:2341`；`reader_content.dart:1786-2100` | 未验证 |
| **主题/字体** | 5 档纸张预设（雪纸/羊皮纸/淡薄荷/淡天蓝/石墨深读）+ 自定义十六进制背景；按亮度自动选前景色/强调色；字号 10–40 整数档；行距滑杆（像素 28–60，持久化比例 clamp 0.7–3.75）；无字体族选择（无 `fontFamily` 配置，仅系统默认字体；正文 `letterSpacing: 0.5`）。偏好存 SharedPreferences。 | `app_colors.dart:520-582`；`reader_preferences.dart:5-31`、`:54-55`；`reader_settings_sheet.dart:291`、`:324-329`、`:361`、`:400`、`:409-428`；`reader_content.dart:834-844` | 未验证 |
| **图片** | EPUB 本机内嵌 base64；远程按需 `/node/novel_epub_image`；缓存图片 >1MB 重编码（最长边 2048，JPEG q82 或 PNG）；渲染前按栏宽收敛固定宽图片（保留比例/长图页内滚动）。限制：EPUB 内嵌只匹配 `<img src>`，`<svg><image>` 形式未转换；base64 会显著增大单章 HTML/内存；本地 `file://` 回退会同步读文件+base64。 | `parser_epub.rs:594-663`、`:664+`；`book_disk_cache.rs:29-31`、`:229-280`；`reader_html_block_style.dart:73-132`；`reader_content.dart:3308-3390`；节点 `handlers.rs:1539` | 未验证 |
| **表格** | 渲染库内置 `HtmlTable`，支持 `table/tr/th/td/thead/tbody/tfoot/caption` 与常见 border/cellpadding 等；解析器不做额外表格降级。窄屏宽表表现未实机验证。 | pub cache `flutter_widget_from_html_core-0.15.2/lib/src/widgets/html_table.dart`、`internal/ops/tag_table.dart`；parser 无表格预处理（`parser_epub.rs`） | 未验证 |
| **代码块** | 渲染库支持 `pre`（TagPre）与 `code/kbd/samp/tt`（等宽字体族）；CSS 类规则可内联到 pre/code。未做语法高亮。 | pub cache `core_widget_factory.dart:779-790`、`internal/ops/tag_pre.dart` | 未验证 |
| **脚注** | 无 `noteref/epub:type` 专门处理；`onTapUrl` 只按链接 basename 匹配章节目录。同章内锚点 `#fn1`：路径为空时 `endsWith('')` 会匹配到第 0 章，存在误跳风险（按代码推断，未实机验证）；跨章脚注若匹配当前章只记日志不滚动到锚点；无脚注弹层。 | `reader_content.dart:1583-1634`；grep `noteref/footnote` 在 `rust/novel_reader/src` 无实现（仅测试含 `epub:type="toc"`） | 未验证 |
| **链接** | `onTapUrl` 把所有 URL 当章节链接处理并 `return true`：匹配到章节目录则跳章，否则提示“未找到目标章节”；不会用浏览器打开外链。纯锚点/无路径 URL 存在上面“匹配第 0 章”风险。 | `reader_content.dart:1583-1634`（同逻辑远程分页 HTML `:2182` 起） | 未验证 |
| **选择交互** | `SelectionArea` + `SelectionListener`；抑制系统文本菜单，用自定义 Overlay 气泡（毛玻璃+箭头，自动上下/边界翻转）；鼠标拖选与移动端长按/手柄均走 Flutter SelectionArea；翻页/点空白会清除选区；写想法弹 Composer，保存后清除选区；批注可点开详情。 | `reader_content.dart:1560-1576`、`:2154-2175`；`reader_annotation_menu.dart:230-340`、`:420-560`（气泡布局/动作）；`reader_annotation_render.dart` | 未验证 |
| **离线缓存** | 本机：书籍文件本身在磁盘，阅读无需网络；EPUB 解压/搜索文本磁盘缓存 TTL 1800s（单条上限 64MB、总量 1GB）；Rust 内容 LRU 5 本；搜索文本内存缓存 32MB/8 本；VM 处理后 HTML 缓存 3 章；图片缓存 LRU 8 本。远程：在线阅读依赖节点连接，客户端未见章节/整书离线落盘缓存；图片按需 HTTP 取且节点侧有磁盘缓存。 | `book_disk_cache.rs:17-31`；`api/api_search_cache.rs:39-40`；`api/mod.rs:143`；`api/mod.rs` 图片缓存 `parser_epub_images.rs:20`；`novel_reader_viewmodel.dart:182-200`；远程无本地缓存（`remote_novel_reader_dialog.dart` grep `cache/Cache/File` 仅内存字段） | 未验证 |
| **格式支持** | EPUB / TXT / DOCX / PDF（仅文字层，扫描版报错）。PDF 无图片与版式；DOCX 输出净化 HTML + 内联图片（有预算）；TXT 自动编码检测与 6 类章节标题。 | `parser_epub.rs`、`parser_txt.rs:27-90`、`parser_docx.rs:27-56`、`parser_pdf.rs:22-50` | 未验证 |
| **远程节点阅读** | 节点 action 覆盖列表/内容/章节/搜索/批注增删改查/按需图片；客户端同一套分页、批注、搜索、设置；远程章节 `embed_images=false` 避免 base64 膨胀。远程不支持的入口按项目规则隐藏（与本题阅读器无直接冲突）。 | `handlers.rs:1386`、`:1503`、`:1534`；`remote_novel_reader_dialog.dart:1362`、`:1534`、`:1579`；`node_novel_image_urls.dart:65` | 未验证 |

### 3.1 矩阵要点

1. **翻译是“代码存在但 UI 断线”**：PRD 与 ViewModel/渲染组件都在，但没有任何 UI 入口把 `isAutoTranslateEnabled` 置 true、调用 `translateCurrentChapter()` 或配置模型，`showTranslationPanel()` 还是空函数。这是 SlimeWorks 当前最大的功能缺口之一。
2. **TTS 是明确非目标**（PRD 第 34 行），不算缺陷；若对标参考项目需要 TTS，要新增需求。
3. **链接/脚注不可用且可能误跳第 0 章**：`onTapUrl` 仅按章节文件名匹配；纯 `#anchor` 会得到空 basename，而 `endsWith('')` 恒真。建议至少先做空 basename/当前页锚点保护。
4. **HTML 保真度有明确上限**：CSS 只支持 `.class` 简单内联，复杂排版（多列、定位、媒体查询、字体族、复杂选择器）会失真；但常见小说/教材的段落、标题、图片、表格、pre/code 基本可渲染。
5. **搜索/批注共享同一个“可见文本字符偏移”语义**，但 HTML 路径用独立 DOM 映射/正则高亮，Rust 搜索用去标签文本；遇到实体、空白折叠、ruby 等复杂 HTML 时存在偏移/命中序号偏差风险，需要回归用例锁定。
6. **远程无离线缓存**：断网/节点离线时无法读远程书；离线需求若重要需补客户端章节缓存。

---

## 4. 性能对比（能实测的已实测）

### 4.1 测试方法与诚实边界

- **参考项目性能**：无法运行，全部未验证。
- **Rust 实测**：从当前提交复制 `rust/novel_reader/src` 到临时目录 `/tmp/novel_reader_trim` 构建 release 基准二进制（`/tmp/reader_bench/target_dyn/release/reader_bench`），隔离 `HOME=$(mktemp -d /tmp/sw_bench_home.*)`。为保证在无系统 C 工具链的沙箱可编译，仅对基准副本做了两项**非功能裁剪**：移除 `ai_tasks` / `http_bridge_register`（仅去掉依赖 reqwest 的网络模块，`clear_novel_ai_tag_cache` 置空桩）并去掉 `reqwest/http_bridge` 依赖；**parser、search、api、cache 源码未改**。因此数据反映 Rust 解析/搜索/缓存逻辑，不含 FFI 与网络开销。
- **Dart/Flutter 实测**：`flutter test --no-pub` 调试模式（JIT，非 release、无真实 GPU 光栅）；临时测试文件运行后已删除。页面尺寸 360×600、字号 16、行高 1.8；文本/HTML 夹具为脚本生成（见下）。debug JIT 的绝对毫秒数**不能直接等同设备 release 体验**，适合看量级、线性扩展和相对成本。
- **未实测**：真机/桌面 App 冷启动总时长、FFI 往返、真实滚动帧率、真实 GPU 绘制、WebView 参考项目任何指标、翻译/TTS 延迟。凡属推断均标注“推断”。

### 4.2 夹具

| 夹具 | 生成方式 | 规模 |
|---|---|---|
| `novel_500ch.txt` | 500 章，每章 85 段中文 | 8,205,712 B；2,929,712 字符 |
| `novel_single.txt` | 单章 41,999 段 | 8,052,702 B；2,844,826 字符 |
| `novel_100ch.epub` | 100 章，30 段/章 + 1 张小图 + table + pre/code + CSS 类规则 | 72,548 B；单章输出 2,870–2,902 字符（含 data URI） |
| `novel_10ch.epub` | 10 章同结构 | 8,677 B |
| Dart 文本 | 中文段落重复 | 10k / 40k / 100k / 200k / 1,000,000 字符 |
| Dart HTML | 段落 + 标题 + 少量 data URI 图 + table/pre | 5.8KB / 23KB / 71KB |

### 4.3 Rust 结果（实测，release，单进程冷启动后计时）

| 场景 | 命令（HOME 隔离） | 结果 |
|---|---|---|
| TXT 解析 500 章 8.2MB | `reader_bench txt_parse novel_500ch.txt` | 冷 95.06ms / 二次 86.15ms；RSS 28.6MB（VmHWM 28.7MB） |
| TXT 解析单章 8.0MB | `reader_bench txt_parse novel_single.txt` | 冷 100.09ms / 二次 83.24ms；RSS 28.5MB |
| EPUB 元数据 100 章 | `reader_bench epub_parse novel_100ch.epub` | 49.91ms；RSS 6.9MB |
| EPUB 元数据 10 章 | `reader_bench epub_parse novel_10ch.epub` | 10.46ms；RSS 6.7MB |
| 整书内容（EPUB 100 章，触发预热） | `reader_bench api_content novel_100ch.epub` | 冷 52.26ms / 命中缓存 0.31ms；RSS 7.1MB |
| EPUB 单章加载（第 51 章，含 CSS 内联+图片 base64） | `reader_bench epub_chapter novel_100ch.epub 50` | 冷 3.13ms / 热 2.68ms；HTML 2,902 字符；RSS 8.1MB |
| EPUB 单章加载（第 1 章） | `reader_bench epub_chapter novel_100ch.epub 0` | 冷 3.39ms / 热 2.63ms；HTML 2,870 字符；RSS 8.0MB |
| TXT 全文搜索（2.93M 字符，关键词“青石板”） | `reader_bench txt_search novel_500ch.txt 青石板` | 冷 123.93ms / 热 1.00ms；命中上限 2000；VmHWM 34.6MB |
| TXT 长单章搜索（2.84M 字符） | `reader_bench txt_search novel_single.txt 青石板` | 冷 123.86ms / 热 7.19ms；命中上限 200；VmHWM 36.9MB |
| EPUB 全文搜索（100 章） | `reader_bench epub_search novel_100ch.epub 青石板` | 冷 61.43ms / 热 1.30ms；命中上限 2000；RSS 9.3MB |

结论（Rust 层实测）：常见 8MB 级 TXT 首次解析约 0.1s；100 章 EPUB 元数据 ~50ms、单章取内容 ~3ms；整书搜索首次 60–125ms、热缓存 1–7ms；RSS 约 7–37MB。

### 4.4 Dart/Flutter 结果（实测，debug test，绝对值有 JIT 开销）

测试初始 RSS 368,280 KB（含 test runner/引擎，非阅读器净内存）。

| 场景 | 规模 | 页数 | 耗时 | 进程 RSS |
|---|---|---|---|---|
| 文本同步分页 | 10,000 字符 | 29 | 26ms（首轮含预热） | 373.7MB |
| 文本同步分页 | 40,000 字符 | 115 | 30ms | 385.0MB |
| 文本同步分页 | 100,000 字符 | 281 | 60ms | 393.8MB |
| 文本同步分页 | 200,000 字符 | 559 | 118ms | 400.0MB |
| 文本异步分页 | 1,000,000 字符 | 2,733 | 785ms | 712.4MB（较基线 +344MB） |
| HTML 可见文本/映射 | 100 段 5.8KB | — | visible 20ms（首次预热）/ analyze 5ms / map 2ms | — |
| HTML 可见文本/映射 | 400 段 23KB | — | 10ms / 7ms / 7ms | — |
| HTML 可见文本/映射 | 1200 段 71KB | — | 15ms / 9ms / 8ms | — |
| HTML 分页（含 3 图） | 100 段 6.3KB | 21 | 34ms（含首次预热） | — |
| HTML 分页（含 3 图） | 400 段 24KB | 84 | 55ms | — |
| HTML 批注应用（DOM 解析+包裹） | 47KB、10 条 | — | 13ms（24 个 span 插入） | — |
| HTML 批注应用（DOM 解析+包裹） | 47KB、100 条 | — | 16ms（238 个 span 插入） | — |
| `MaterialApp + SelectionArea + SingleChildScrollView + HtmlWidget` 布局（debug test） | 50 段 3.4KB | — | 首次 186ms / 二次 72ms（首调用含 JIT） | 403MB |
| 同上 | 200 段 12KB | — | 首次 40ms / 二次 15ms | — |
| 同上 | 600 段 36KB | — | 首次 10ms / 二次 13ms（已预热 JIT） | — |
| 同上 | 1200 段 71KB | — | 首次 15ms / 二次 11ms（已预热 JIT） | — |

解读与推断（明确区分实测/推断）：

- **章节加载（实测）**：Rust 取章约 3ms；版本里已内置 `ReaderLoadTiming` 记录 `html_text`、`pagination`、`first_frame` 阶段（`lib/core/utils/reader_load_timing.dart`），但本次无法在真实 App 上采集日志。Dart 侧 10k–40k 字符分页约 26–30ms（debug JIT，release 预期更低），与 Rust 取章相比，**分页/HtmlWidget 首帧是章节切换的主要成本**（推断）。
- **长章节（实测+风险）**：200k 字符同步分页 118ms，1M 字符异步分页 785ms 且测试进程 RSS 增加约 344MB（页对象 + TextPainter/文本布局；debug 测试）。当前 >40000 字符走异步分页避免卡死 UI，但超大单章（如整本 TXT 无分章、或超大 EPUB 章）仍有内存与等待风险；正常网文 1–10k 字/章、EPUB 单章 3k 字含图时压力小。
- **冷启动（未实测，仅推断）**：确定性部分可估算为 Flutter 引擎/Dart 启动 + 首屏读取书籍目录/进度 +（首次打开时）Rust 解析（8MB TXT ~0.1s 或 100 章 EPUB ~50ms）+ 单章 ~3ms + Dart HTML 扫描/分页 ~10–30ms + HtmlWidget 首帧。真实冷启动主耗时通常在引擎与首屏 widget 树，需要真机/桌面计时或读取应用日志 `ReaderLoad` 才能给出可信总数；本次不编造总毫秒数。
- **内存（实测范围）**：Rust 解析/搜索峰值 7–37MB；远程按需取图避免 base64；本机 EPUB base64 图片会随章节 HTML 一起进入 Dart 字符串与 HtmlWidget 节点，插图多的章节是内存重点；大 HTML 单章 + 大量批注会触发整章 DOM 重解析与重渲染。
- **滚动（未实测）**：本机固定整页分页（非连续滚动），每页 Flutter widget 滚动在长图页内；卷曲翻页在 Android/iOS，由 CustomPainter/手势实现（`reader_curl_page_view.dart`），真实帧率未测。虚拟滚动阈值 200k 当前本地入口不走。
- **标注（实测局部）**：47KB HTML 上应用 100 条批注的纯 DOM 变换约 16ms（debug），但每次批注增删改会重新执行 `applyReaderAnnotationsToHtml` 并触发 `HtmlWidget` 重建（`reader_content.dart:1555` 每次 build 重新计算），在长章/多批注下可能掉帧；未做真机重建帧率实测。
- **搜索（实测）**：3M 字符冷搜 124ms、热 1ms，交互上由 500ms 防抖 + async 调用承担；200/2000 上限避免了超大响应，但超过上限的结果需用户收窄关键词。

---

## 5. 结论：保持原生、混合还是切 tiptap/WebView

### 5.1 基于现有证据的建议

**默认建议：保持 Flutter 原生 + Rust 解析的现有架构**，优先补齐真实功能缺口（翻译 UI 接线、脚注/链接、TTS 如需要、HTML/CSS 增强），而不是切到 tiptap/WebView。理由：

1. **已实测的确定性优势**：Rust 解析/搜索毫秒级、内存可控；原生分页、卷曲翻页、选区气泡、批注渲染、节点远程模式已经跑通且有测试基线。切 WebView 会失去这些原生交互和性能优势。
2. **功能缺口多为“未接线/未实现”，不是渲染架构导致**：翻译面板未接线、脚注/链接处理缺失、CSS 保真有限、无字体族、TTS 非目标，都可在原生链路内补齐（成本远低于整体迁移）。
3. **但参考项目无法验证**：如果参考项目在复杂教材 HTML 保真、tiptap 富文本编辑/渲染一致性、已有 dist 资产复用方面有显著优势，需要先拿到仓库做真实对比再决定；在没有访问权限前不应以“tiptap 更好”为前提做迁移。

### 5.2 三种路线对比（不依赖未验证的参考实现细节）

| 路线 | 适用条件 | 主要成本/风险 |
|---|---|---|
| **保持原生（推荐 baseline）** | 以中文小说/普通 EPUB 阅读为主，重视翻页手感、批注、离线、节点远程、包体/性能 | 需要自行补翻译入口、脚注/链接、CSS 复杂样式、字体族、TTS（若新增需求）；复杂教材版式上限低于浏览器引擎 |
| **混合（原生壳 + 局部 WebView 渲染复杂文档）** | 仅少量复杂排版/富交互教材需要浏览器引擎；其余仍原生 | 需要为 WebView 维护第二套正文渲染/选择/批注/主题/图片/离线/远程协议；两套渲染的批注偏移、搜索高亮、分页进度、字体主题必须统一；桌面三端 WebView 能力差异大；增加包体/内存/安全面（本地文件、JS bridge、node 鉴权）。按项目抗熵增规则，若引入必须有明确退出口与统一契约，不能长期双写静默回退 |
| **全面切 tiptap/WebView** | 确认参考项目的 tiptap dist 已覆盖核心体验，且需求更看重原样富文本/教材排版/与参考端内容一致；团队能承担跨端 WebView 与 JS bridge 维护 | 需要重做：分页（TextPainter→JS/CSS 分页）、卷曲翻页、选区与批注（JS↔Dart 桥、offset 映射）、搜索高亮、翻译/TTS 接入、离线缓存、远程节点取章与图片鉴权、进度同步；冷启动与内存受 WebView 引擎影响；Android/iOS/macOS/Windows/Linux 的 WebView 实现与字体差异大；安全需 CSP/沙箱/防注入；现有 Rust 解析/搜索/存储与远程 action 仍需保留或重写数据层 |

### 5.3 迁移成本与风险清单（若走 WebView/tiptap）

- **数据层不迁移但需桥接**：Rust 解析/搜索/批注/缓存仍可作为事实来源；需设计章节 HTML + 资源URL + 批注位置的 JS 协议；远程节点图片需带鉴权的 URL 或 extraHeaders；`file://`/本地资源在 WebView 的访问策略与 CORS/沙箱。
- **分页与进度**：当前分页由 Flutter `TextPainter` 精确计算（含图片高度估算、祖先样式克隆、页内分数进度）；WebView 内需 JS 测量或 CSS 多列，翻页进度/批注跳转需重建映射。
- **选择/标注**：当前 Flutter `SelectionArea` + 字符偏移（可见文本）存储；WebView 需 `window.getSelection()` + DOM Range→可见文本偏移；需处理跨节点选区、平台原生长按菜单、与卷曲翻页手势冲突。
- **搜索**：Rust 搜索返回字符位置；WebView 内高亮 DOM/CSS Custom Highlight API 与当前 Rust 偏移的统一需回归；每章 200/全书 2000 上限及异步取消逻辑需保留。
- **主题/字体/沉浸**：CSS 变量同步、系统字体回退、暗色、字号/行距、背景色；分页宽度/双栏/栏距需在 CSS 重实现。
- **性能/内存**：WebView 实例常驻内存、跨平台引擎差异、冷启动；长章节/大图 base64 在 WebView 同样有压力，甚至更重（DOM + 图片解码）。
- **平台与合规**：项目硬性规则要求桌面/移动与远程节点一致、无头 `slime_node` 可构建、动态库仅桌面可用；WebView 在桌面端（尤其 Linux）与移动端需要不同实现，且新增桥接面有安全边界要求（不得留下可被利用的路径/鉴权洞）。
- **测试矩阵**：现有 Flutter 单测/Widget 测试/节点回归无法覆盖 JS 侧；需新增 WebView 集成测试、跨端 UI 验证和性能基线。

---

## 6. 拿到参考仓库后需要补齐的验证清单

1. 克隆仓库并记录 commit；阅读构建配置（`package.json`/`vite.config.*`/`dist/`）确认 tiptap 版本、扩展列表、dist 产物结构、依赖体积。
2. 确认 dist 加载方式：WebView / JS bridge / 独立 Web；桥接协议（方法、事件、数据格式、鉴权）；离线资源如何打包与缓存。
3. 数据流：章节 HTML 从何而来（后端接口/本地数据库/文件）、图片如何提供、批注/高亮/搜索/翻译/TTS/主题/字体/分页/滚动分别在 JS 还是宿主实现。
4. 功能矩阵逐项对照本文第 3 节 SlimeWorks 条目并补参考侧证据（文件/行号）。
5. 性能：在相同内容夹具（建议复用本报告 4.2 的 TXT/EPUB 夹具与 10k–1M 字符文本、5.8–71KB HTML）测冷启动、章节切换、长章节、搜索、标注、内存（RSS/WebView 引擎）、滚动帧率；记录设备/构建模式/命令。
6. 重点核对 SlimeWorks 当前缺口（翻译 UI、脚注/链接、TTS、CSS 保真、字体族、远程离线）在参考项目的真实实现与质量，再决定是否混合/迁移。

---

## 7. 复现与证据索引

- SlimeWorks 提交：`34019c7b7bcd98e60e5591f9f4449dcd53b1d84a`；本次分析未修改仓库源码，临时基准测试文件已删除，工作区无未提交源码改动（仅新增本报告）。
- 参考项目访问命令与结果：见第 1 节。
- Rust 基准：`/tmp/novel_reader_trim`（源码副本）、`/tmp/reader_bench`（基准二进制与 CLI）、`/tmp/sw_fixtures`（夹具）；运行命令示例：
  - `HOME=$(mktemp -d) /tmp/reader_bench/target_dyn/release/reader_bench txt_parse /tmp/sw_fixtures/novel_500ch.txt`
  - `HOME=$(mktemp -d) /tmp/reader_bench/target_dyn/release/reader_bench epub_chapter /tmp/sw_fixtures/novel_100ch.epub 50`
- Dart 基准：临时 `test/_reader_bench_tmp_test.dart`（已删除），通过 `flutter test --no-pub` 在 360×600、字号 16、行高 1.8 下测量，夹具为内存生成。
- 关键代码索引汇总：
  - 阅读器页面：`lib/pages/novel_reader/novel_reader_page.dart:229-343`、`:562`、`:772`
  - 正文渲染/链接/批注：`lib/pages/novel_reader/components/reader_content.dart:1555-1740`、`:3178-3390`
  - 分页：`lib/core/utils/reader_paginator.dart:195-320`、`:329-431`
  - 批注映射/重叠/样式：`lib/core/utils/reader_annotation_render.dart:8`、`:76`、`:303-405`、`:622-688`
  - 批注 UI：`lib/pages/novel_reader/components/reader_annotation_menu.dart:31-37`、`:499-516`；`reader_annotation_panel.dart:139`、`:298-299`、`:434`
  - 主题/设置：`lib/core/theme/app_colors.dart:520-582`；`lib/core/services/reader_preferences.dart:5-55`；`reader_settings_sheet.dart:291`、`:324-329`、`:361-409`
  - 翻译死路径：`lib/view_models/novel_reader_viewmodel.dart:51`、`:139`、`:311`、`:401`、`:762-764`、`:1070`
  - Rust 解析：`rust/novel_reader/src/parser/parser_epub.rs:479-585`、`:594-663`、`:731-817`；`parser_txt.rs:27-90`；`parser_docx.rs:27-56`；`parser_pdf.rs:22-50`
  - 搜索/缓存/批注：`rust/novel_reader/src/api/api_search.rs:51-210`；`api_search_cache.rs:39-40`；`book_disk_cache.rs:17-31`、`:229-280`；`api_annotations.rs:32-178`；`api/mod.rs:143`、`:659`、`:744-817`
  - 节点：`rust/src/node_server/handlers.rs:1386`、`:1503`、`:1534`；`lib/core/services/node/node_settings_service.dart:2353`；`node_novel_image_urls.dart:65`
  - PRD：`docs/PRD/2026-12-18-阅读器-prd.md:34`（TTS 非目标）、`:87`、`:124-127`、`:150`（翻译入口承诺）
