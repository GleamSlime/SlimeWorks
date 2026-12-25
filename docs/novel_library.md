# 书库模块（Novel Library）

## 简介

书库模块用于管理本地和远程节点上的电子书（TXT、EPUB、DOCX、PDF），支持章节浏览、阅读进度记录、标签管理以及跨节点联合书库。核心解析与数据库逻辑由 Rust 的 `novel_reader` 模块实现。

## 导入时的本地模型检测

- 导入文件或扫描文件夹前可选择已配置的任意 Ollama 服务器模型；不选择模型时保持普通导入。
- Rust 按首、中、尾分层抽取最多 8 章（每本 = 最多 8 次模型请求），每章最多 1200 字符；抽样前排除封面、简介、前言和后记，跳过仅重复标题或过短的无效样本。超长章节再轮换取开头、中部、结尾。超过 5000 章的 TXT 仍保留完整分章，不会回退为单章全文。EPUB 只提取纯正文，不发送图片或样式。单次请求上下文限制为 4096 token。
- 解析吞吐：任务内每批 3 本书并发（全局同时在途的书数固定为 3，多任务共用这份预算），worker 最多同时推进 2 个任务，避免排在几万本大任务后面的新任务一直停在 0；每批只做一次任务记录写回，成功条目丢弃逐样本结论与正文样本。
- 每本书独立汇总样本分类，任一样本命中露骨性描写即添加 `H`；未命中不代表整本书已确认安全。类型标签直接使用 `玄幻`、`武侠` 等类型名，可经现有标签筛选集合查看。
- 单本检测失败不阻断其他书籍，失败书籍保留原标签并在完成后汇总提示。重复检测会替换自动生成的类型与 `H` 标签，并清理旧版 `类型:<类型>`、`待人工审核` 标签，保留用户其他标签。
- 远程模式在节点上执行目录扫描、文件导入与正文抽样；本地文件先上传到节点，不会静默写入本机书库。
- 扫描文件夹时默认开启「按原目录创建文件夹」：以所选文件夹为第一级，逐级镜像子目录，并复用同名文件夹；关闭后保持扁平归档。该规则由 Rust 统一执行，本机与远程节点一致。

## 文件位置

| 层 | 文件 |
|----|------|
| 书库入口 | `lib/pages/collection/library/collection_library_screen.dart` |
| 首页更多列表页 | `lib/pages/collection/library/library_home_collection_screen.dart` |
| 旧版书库页 | `lib/pages/novel_library/novel_library_page.dart` |
| 阅读器 | `lib/pages/novel_reader/novel_reader_page.dart` |
| | `lib/pages/novel_reader/` (子组件) |
| ViewModel | `lib/view_models/novel_library_viewmodel.dart` |
| | `lib/view_models/novel_library_viewmodel_novel.dart`（part） |
| | `lib/view_models/novel_library_viewmodel_actions.dart`（part） |
| Rust 核心 | `rust/novel_reader/src/types.rs` |
| | `rust/novel_reader/src/scanner.rs` |
| | `rust/novel_reader/src/parser/parser_epub.rs` |
| | `rust/novel_reader/src/parser/parser_txt.rs` |
| | `rust/novel_reader/src/search_index/`（`mod.rs` / `builder.rs` / `store.rs` / `tokenizer.rs`，FTS5 侧车索引） |
| | `rust/novel_reader/src/api/`（`mod.rs` / `api_metadata.rs` / `api_search.rs` / `api_search_cache.rs` / `api_search_index.rs` / `api_annotations.rs`） |

## 数据模型

### `NovelMetadata`（书籍元数据）

Rust 与 Dart 两端同构，通过 JSON 在 FFI 边界传递。

| 字段 | 类型 | 说明 |
|------|------|------|
| `id` | `String` | UUID |
| `title` | `String` | 书名 |
| `author` | `Option<String>` | 作者 |
| `file_path` | `String` | 磁盘绝对路径 |
| `format` | `NovelFormat` | `Txt` / `Epub` |
| `file_size` | `u64` | 字节 |
| `modified_at` | `String` | 文件修改时间（RFC3339） |
| `is_favorite` | `bool` | 收藏标记 |
| `tags` | `Vec<String>` | 标签列表 |
| `added_at` | `String` | 加入书库时间 |
| `progress` | `f32` | 阅读进度 `0.0 ~ 1.0` |
| `current_chapter_id` | `Option<String>` | 当前阅读章节 ID |
| `last_read_at` | `Option<String>` | 最近阅读时间 |
| `cover_path` | `Option<String>` | 封面图路径 |
| `folder_id` | `Option<String>` | 所属文件夹 ID |
| `custom_order` | `Option<i64>` | 自定义排序权重 |
| `notes` | `Option<String>` | 用户备注 |

### `NovelChapter`（章节）

| 字段 | 类型 | 说明 |
|------|------|------|
| `id` | `String` | 章节 ID（EPUB 内部路径 / TXT 自动序号） |
| `title` | `String` | 章节标题 |
| `index` | `u32` | 序号（从 0 开始） |
| `content` | `Option<String>` | 按需加载的章节正文 |

### `NovelFolder`（书库文件夹）

| 字段 | 类型 | 说明 |
|------|------|------|
| `id` | `String` | UUID |
| `name` | `String` | 文件夹名 |
| `order` | `i64` | 排序权重 |
| `parent_id` | `Option<String>` | 父文件夹（`null` = 根） |

文件夹卡片的「N 本」与封面按**整棵子树**统计（含全部子孙夹），否则「夹里全是夹」的父夹恒显示 0 本；进入文件夹后的列表仍只显示直属书籍 + 子夹，不跟着合并。远程节点的虚拟目录树同口径。文件夹子树恰好只有一本书时，点击文件夹直接进入该书详情；空文件夹与多本文件夹仍进入文件夹列表。

文件夹封面由 Rust 在导入/扫描和内容增删改（含换封面）时预合成缓存，不再每次加载都拉最多 6 张书封：
- 逻辑文件夹无独立磁盘路径，每个文件夹的数据目录为 `<app_data>/novel_folders/<folder_id>/`，缓存固定写入其 `.SlimeWorks/folder_cover.jpg`，不进入媒体扫描列表。
- 网格按实际书籍数量铺满：1 本全幅、2 本左右各 1/2、3 本三列各 1/3、4 本 2×2、5 本及以上 3×2；每格按 0.65 卡片比例 `BoxFit.cover` 居中裁切，输出 520×800 JPEG（最长边 800px，质量 82）。混合格式（TXT/DOCX/PDF 无封面）按实际书籍数占格并保留占位底色，坏图/缺失顺延下一张有效封面，全部无效时删除缓存。
- 采用同目录临时文件 + rename 原子写入；批量操作合并去重受影响的文件夹及全部父级，只重算一次。
- 缓存缺失或解码失败时，客户端按同一套数量规则回退按需拼图。远程节点在 `list_novel_folders` 返回 `cover_version`（缓存 mtime），并提供 `GET /node/novel_folder_cover?folder_id=...` 单请求返回合成图。

## 支持的书籍格式

### TXT（`TxtParser`）

- 自动编码检测：`chardetng` crate，支持 GB2312 / GBK / UTF-8 等常见编码
- 自动章节识别：正则匹配"第X章"、"Chapter X"等常见章节格式
- 长文件自动分章节，每章节按需读取，不全部载入内存

### EPUB（`EpubParser`）

- 解析 `epub` crate，从 OPF/NCX/NAV 中提取 TOC 和 spine
- 章节顺序遵循 spine 定义
- 封面图从 `epub` 资源（`cover.jpg` 或 `metadata cover` 属性）中提取
- Windows 特殊支持：`.epub` 目录（解压后的 epub 文件夹）

### DOCX（`DocxParser`）

- 直接读 zip 里的 `word/document.xml`，用手写线性标签扫描器解析，**不额外引入 XML 依赖**（保持 `slime_node` 无头包跨平台可编）
- 分章优先用 Word 大纲：`<w:pStyle>` 命中标题样式或 `<w:outlineLvl>`，取书中最高一级作章标题；无样式时退回与 TXT 共用的标题正则
- 正文渲染成阅读器可吃的 HTML：`<p>` 分段、`<w:br/>` → `<br/>`、`word/media/*` 按关系表内联成 `data:` 图片（仅位图/SVG，单图上限 12MB、整本图片额度 24MB，超额只留文字）
- 修订痕迹里的 `<w:delText>`、域代码 `<w:instrText>` 不计入正文；元数据取 `docProps/core.xml` 的 `dc:title` / `dc:creator`，缺失时回退文件名
- 与 TXT 同为**即时解析**：整本正文进 LRU 内容缓存，`get_chapter_content` 直接按章切片
- 关键词打标签、正文存在性判断与 AI 检测抽样都会先剥掉 HTML 标签，避免 base64 图片撑爆样本或在短关键词上假命中

### PDF（`PdfParser`）

- 只处理**有文字层**的 PDF：`pdf-extract` 按页取文本，`lopdf` 读书签，两者都是纯 Rust
- 段落重排按中文排版习惯：首行缩进（`　` 或两空格）视为段首，上一行写满行宽则视为被硬换行切断、与下一行接回同一段；跨页同理用「末行是否写满」判定
- 清洗页码（`1` / `第 3 页` / `- 12 -`）与在过半页面首尾重复出现的短行（书名、站点水印）
- 分章优先 PDF 书签（只取一级、页码需递增），无书签时退回标题正则；命中过少或占比过半都判为不可信，整本作为「全文」单章
- 每页平均字符数低于阈值即认定为扫描版，直接报「需先 OCR 再导入」，不静默生成空书
- 标题 metadata 一律取文件名：PDF 的 `/Title` 常是导出工具写死的绝对路径，不可信

> CHM 暂不支持：没有成熟的纯 Rust LZX/ITS 读取实现，接 C 版 `chmlib` 会破坏 macOS/Windows/Linux 无头节点包。
> 现有 CHM 书籍请用 Calibre 转成 EPUB 后导入，链路完全复用 EPUB 解析。

## 目录扫描（`DirectoryScanner`）

```rust
// 递归遍历目录，返回所有支持格式的书籍文件路径
scan_async(dir_path: String, progress_callback: ...) -> Result<Vec<NovelMetadata>>
```

- 使用 `WalkDir` 递归遍历，跳过 `.` 和 `._` 开头的隐藏路径
- 实时上报进度：`ScanProgress { scanned: u64, found: u64, current_file: String }`
- 同步运行在 `tokio::task::spawn_blocking` 避免阻塞异步运行时

## 阅读进度追踪

进度数据存储在 `NovelMetadata` 中，通过以下 FFI 调用更新：

```dart
// ViewModel 调用
await viewModel.updateNovelProgress(
  id: novelId,
  progress: 0.45,       // 0.0 ~ 1.0
  chapterId: 'ch_12',
);
// → rust_api.updateReadingProgress(id, progress, chapterId)
```

最近阅读时间 `last_read_at` 同步写回，用于"最近阅读"排序。远程书（含离线缓存远程书）以远程节点为准：客户端在翻页时节流调用节点 `update_reading_progress`（节点同时更新 `last_read_at`），退出阅读器立即冲刷并在返回书库后刷新节点最近阅读列表；本机书继续使用本机 FFI 与本地最近阅读缓存。

## ViewModel 关键状态

```dart
// NovelLibraryViewModel
RxList<NovelMetadata> novels;              // 本地书库列表
RxList<NovelMetadata> remoteNovels;        // 远程节点书库列表（聚合所有节点）
RxList<NovelFolder> folders;              // 文件夹（含树形 parent_id）
RxnString currentFolderId;               // null = 根目录
Map<String, String> remoteNovelNodeId;   // novelId → nodeId（标记来源节点）
RxBool isLoading;
RxString searchKeyword;                   // 搜索关键词
```

通过 `isRemoteNovel(id)` 判断是否来自远程节点，通过 `getNovelNodeName(id)` 获取来源节点名称。

## 远程节点书库访问

### 节点 Actions

通过 `POST /node/call { action, params }` 调用：

| Action | 参数 | 说明 |
|--------|------|------|
| `list_novels` | — | 返回所有书籍元数据（含章节数、文件夹名） |
| `search_all_novels` | `keyword, folder_id?` | 关键词搜索（兼容入口；节点索引就绪且无 dirty 时复用 FTS5，否则逐本扫描）；`folder_id` 为空搜全书库，指定时只搜该文件夹子树；不设总数上限 |
| `search_all_novels_page` | `keyword, folder_id?, cursor?, limit?, with_cover?` | 分页正文搜索：优先 FTS5 侧车索引，未就绪/损坏/含标点等自动降级有界扫描；返回 `mode/items/has_more/next_cursor/total/progress/index/degraded/degraded_reason/took_ms/stale`；单页上限 200 本、不设总数上限，客户端按游标翻页至 `has_more=false`；索引模式命中列表带容量 4 / TTL 120s 有界缓存（generation/revision/dirty/索引文件签名变化即失效），连续翻页复用已排序命中 |
| `search_in_novel` | `file_path, keyword` | 单书正文匹配（本机 FFI 与节点共用同一实现），返回全部命中章节/摘要，不再限制每章 200 条或总数 2000 条 |
| `get_novel_search_index_status` | — | 读取搜索侧车索引状态（`state=missing/building/ready/failed/disabled`、`generation`、`indexed_books`、`dirty_books`、构建进度） |
| `ensure_novel_search_index` | `force?` | 请求（强制）在后台构建/重建侧车索引，立即返回状态；仅客户端搜索页首访/隔离基准显式调用 |
| `get_novel_content` | `file_path` | 获取章节列表（不含正文） |
| `get_chapter_content` | `file_path, chapter_index, inline_images?` | 获取指定章节正文；EPUB `inline_images=false` 时只返回资源路径，图片走 `GET /node/novel_epub_image` |
| `delete_novel` | `novel_id` | 删除书籍 |
| `update_novel_info` | `novel_id, title?, author?, notes?, tags?` | 更新元数据 |
| `set_novel_favorite` | `novel_id, is_favorite` | 收藏/取消收藏 |
| `move_novel_to_folder` | `novel_id, folder_id?` | 移至文件夹 |
| `update_novel_cover_base64` | `novel_id, image_base64, image_ext` | 更新封面（Base64） |
| `recommend_novels` | `offset, limit` | 按最近阅读返回分页推荐（`items: [{novel_id, score, reason}]`、`total`、`has_more`）；旧节点不支持时客户端置空，不回退本机 |

### 数据合并流程

```dart
// ViewModel 拉取所有启用节点的书库并合并
for (final node in nodeSettingsService.enabledRemoteNodes) {
  final novels = await nodeSettingsService.fetchNodeNovels(node);
  // 合并至 remoteNovels，通过 remoteNovelNodeId 记录来源
}
```

## 全文搜索

本地搜索通过 `rust_api.searchNovels(keyword)` 调用，Rust 侧在内存中对已加载的书籍元数据（标题、作者）进行匹配。远程搜索通过节点的 `search_all_novels` action 执行。

- **文件夹范围**：在文件夹内搜索时只搜索当前文件夹及子文件夹，根目录搜索全书库；本机文件夹只搜本机，远程文件夹只请求对应节点。节点 `search_all_novels` 支持可选 `folder_id`，客户端在旧节点忽略该参数时按目录子树兜底过滤。
- **FTS5 侧车索引（派生缓存，非权威数据）**：位于 `<应用数据目录>/.SlimeWorks/novel_search/`，按 generation 存 `gen-XXXXXXXX/index.sqlite` 并通过原子 `manifest.json` 切换；`book_fts` 为 contentless FTS5 表（不存正文），`indexed_books` 只存 `novel_id/file_path/mtime/size`。分词为 `cjk-unigram-v1`：每个 Unicode 字母数字字符转小写为单字 token，空白/标点与章节边界落哨兵 `zzsepzz`，查询用短语匹配避免跨标点/章节误命中；含标点/空白或超长关键词自动降级逐本字面扫描。索引不存书名/标签/文件夹/封面，这些元数据变化不会使正文索引失效；仅正文文件新增/修改/删除标记 dirty 并后台增量同步。
- **生命周期与降级**：清空书库立即提升失效代数、删除 manifest、取消构建并后台删除旧 generation，绝不阻塞清空/重导；导入/扫描/单本增删改通过 hooks 标记 dirty（超过 5000 条转后台整库重建）。索引状态为 `missing/building/ready/failed/disabled`；未就绪、构建中、损坏、版本不匹配或 dirty 超阈值时，搜索请求自动降级为分页有界扫描（每次最多扫描 200 本书，返回 `mode=scan`、`degraded=true` 与 `progress`），不会报错或假空；索引损坏的当次查询降级扫描，下一次 `ensure` 自动重建。索引只读查询按 `bm25` 排序并按当前权威书库/文件夹过滤，dirty 少量书用逐本扫描叠加补齐；游标含 generation/书库 revision，过期返回 `stale=true` 由客户端从头重查。
- **结果缓存**：阅读器内搜索/整库搜索/展开概览按路径 + mtime + 大小缓存去 HTML 后的章节纯文本（全局 32MB / 最多 8 本，LRU 淘汰），未命中时写入书目录下的 `search_text.json`，后续搜索直接读盘；同一本书并发搜索按 key 分片去重，避免重复解压与临时文件竞争。搜索只读不写内容 LRU，不会把正在阅读的书从 5 本内容缓存中挤掉。节点 `search_all_novels`/`search_all_novels_page` 与 `list_novels` 复用同一套 `with_cover` 约定，新客户端传 `with_cover=false` 跳过逐本封面 base64，封面改走 `/node/novel_cover` 按需加载（旧客户端不带参数仍内嵌封面）。
- **本机/远程接入**：本机首次内容搜索触发一次 `ensureNovelSearchIndex`（后台构建），沿用批式搜索接口（索引就绪且无 dirty 时 Rust 内部直接走 FTS5，否则扫描）；远程节点经 `NodeSettingsService` 扩展调用 `search_all_novels_page` 按游标翻页聚合**全部结果（不设 2000 本上限）**，客户端 Set 去重并按 80ms 节流刷新结果列表，游标不前进时终止防死循环，旧节点不支持该 action 时回退 `search_all_novels`。本地/远程搜索页状态与降级均由共享分页接口返回，不各自实现扫描或缓存。单书 `search_in_novel` 命中不设每章 200/总数 2000 上限，概览仅按需展示前 50 条并显示总数。
- **搜索结果页筛选**：结果页（书名/正文模式通用）支持书籍类型——格式（TXT/EPUB/DOCX/PDF）、分类（文件夹/未分类/类型分类）与标签多选；同维度多选为 OR、跨维度为 AND，并与当前关键词命中结果组合；无命中时保留「没有找到匹配的书籍」空结果态；筛选候选项从当前关键词未筛选结果生成，无筛选条件时直接复用结果列表不做复制。筛选逻辑位于 `NovelLibraryViewModel` 的 `NovelLibrarySearchFilters` 扩展，界面组件为 `library_search_filter_bar.dart`。
- **单本书磁盘缓存**：打开/阅读单本书时，后台把 EPUB 安全解压到应用数据目录的 `novel_book_cache/<md5(path#mtime#len)>`，保留 `.ok` 标记、格式版本 `.format`、`spine_paths.tsv`、合并 `styles.css` 与 `entries/`，并持久化 `content_meta.json`（章节元数据，缓存完整时重开/翻页免整本解析）与 `search_text.json`。本机 FFI 与节点服务共用该实现；章节 HTML、搜索文本 JSON、图片字节优先读缓存，缺失时回退 zip 并回填。大于 1MB 的缓存图片在解压写入缓存时自动压缩：JPEG 与不透明 PNG 转为长边不超过 2048 的 JPEG（质量 82），带透明通道 PNG 走无损重编码；解压缓存尚未就绪时按需取图也先压缩再返回；读取端按文件魔数嗅探真实 MIME，避免压缩后扩展名与实际格式不一致。缓存按 `.access` 刷新访问时间，最后一次访问后 30 分钟（滑动 TTL）由访问/预热触发的节流清理回收；10 分钟过短会导致用户隔十几分钟再整库搜索时逐本缓存被清理、退回全量解压。
- **搜索概览展开**：书库全文搜索结果每本书右侧有展开按钮，加载并显示该书命中的章节标题和摘要（关键词高亮）；标题旁提供「全部展开 / 全部收起」。点击概览直接打开本机或远程阅读器并定位到命中章节与位置。
- **远程 EPUB 图片**：`get_chapter_content` 传 `inline_images=false` 时只返回 epub 内部资源路径，客户端改写为 `GET /node/novel_epub_image?novel_id=&resource=&sw_auth=` 按需加载并进入图片缓存；旧节点仍返回 base64 时客户端保持兼容。

## 阅读器功能

| 功能 | 说明 |
|------|------|
| 章节目录 | 从 `get_novel_content` 获取章节列表展示 |
| 正文渲染 | Dart `SelectableText.rich` 渲染，支持字体大小调整 |
| 进度保存 | 翻页时自动 debounce 写回 Rust |
| 夜间模式 | 遵从全局 `AppTheme.themeModeObs` |
| 字体缩放 | `MediaPrefsService` 或专属设置 |

## 平台支持

| 功能 | macOS | Windows | iOS |
|------|-------|---------|-----|
| 本地扫描 | ✅ | ✅ | ✅（沙盒） |
| TXT 编码检测 | ✅ | ✅ | ✅ |
| EPUB 解析 | ✅ | ✅（含 .epub 目录） | ✅ |
| DOCX 解析 | ✅ | ✅ | ✅ |
| PDF 文字层解析 | ✅ | ✅ | ✅ |
| 远程节点访问 | ✅ | ✅ | ✅ |

## 书库首页与书籍详情

- **根页面页签**：`CollectionLibraryScreen` 根目录提供「首页 / 全部书籍」两个页签，默认进入首页；页签通过 `ScreenChromeData.centerWidget` 居中显示在顶栏，进入文件夹后隐藏页签并沿用原列表视图。顶栏不再显示「当前书籍：N 本」计数（桌面宽屏与移动端 AppBar 统一移除）。
- **首页**：展示总览（藏书、已开始阅读、累计阅读时长）、我的收藏（本机与远程收藏书籍合并）、最近阅读（按 `lastReadAt` 倒序）、阅读时间最长（按累计阅读时长倒序）与底部「为你推荐」纵向列表；推荐列表滚动到底部自动加载下一页，带加载中、没有更多、空状态与失败重试；点击卡片进入书籍详情页。旧节点不支持 `recommend_novels` 时该节点推荐置空，不静默回退本机。
- **首页阴影与留白**：首页纵向列表在顶栏下方与左右两侧预留总览卡投影扩散空间，横向「首页小组件」列表关闭视口裁剪并为上下投影预留高度，卡片圆角外阴影完整显示，不改变滚动与列表构建路径。
- **首页「更多」完整列表页**：我的收藏、最近阅读、阅读时间最长三个区块右侧均有「更多」入口，打开 `/collection/library/home/:kind`（`favorites` / `most-read` / `recent`）对应的 `LibraryHomeCollectionScreen`；列表每页 50 本，上拉加载更多直至「没有更多了」，顶部显示总数与排序说明，空态区分三类来源。收藏页沿用 `isFavorite` 收藏数据与书库排序规则；阅读时间最长按累计阅读时长倒序并显示「累计阅读 X」；最近阅读按 `lastReadAt` 倒序且展示全部记录（首页与阅读历史弹层仍裁剪到上限）。
- **推荐核心**：本机 FFI `get_novel_recommendations` 与节点 action `recommend_novels` 共用 Rust `api_recommend`：取最近阅读前 20 本作种子，按标签 IDF 加权 Jaccard + 同作者 + 同文件夹（按夹大小降权）+ 标题字符 bigram Dice 打分；排除种子书、已读完降权并返回中文理由。倒排索引懒构建，仅随标签/作者/文件夹/标题/增删书等结构性变更重建；排序结果按「库 revision + 种子签名」缓存（单条），分页 offset/limit 复用同一排序结果保证不重复不遗漏；排序后按 `novel_id` 去重并保留稳定顺序。客户端按代际号丢弃过期请求，远程模式按已启用节点并行分页归并，归并输出时按还原后的原始书籍 ID 去重，同一本书跨来源只保留分数排序更靠前的一条。
- **书籍详情页**：`LibraryBookDetailScreen`（路由 `/collection/library/book-detail`，`$extra` 传入 `NovelMetadata`）。有封面时以封面高斯模糊 + 暗色渐变作为全屏背景，前景采用 `BackdropFilter` 磨砂卡片；展示封面、标题、作者、格式/标签、阅读状态/进度、阅读时长、字数、文件大小、路径、添加/最后阅读时间、EPUB 扩展元数据（出版社、语言、出版日期、系列、标识/ISBN、主题、内容简介）以及章节目录；提供「开始阅读」「阅读 当前章节」与章节点击入口，均跳转到对应阅读器章节。
- **详情数据接口**：新增 Rust `get_novel_details(novel_id)` 与本机/节点共用的 `get_novel_details` action，返回 JSON：`reading_seconds`、`word_count`、`chapter_count`、`chapters`（最多 500 条）、`epub`（出版社/语言/出版日期/标识/简介/系列/主题）。字数基于统一搜索文本统计（非空白字符数）；结果按 `novel_id` + 修改时间 + 文件大小缓存在 `novel_details_cache` 表，文件变化自动失效。
- **已缓存书籍离线打开**：书库「已缓存书籍」列表、书库列表与搜索等入口打开已缓存远程书时，`BookCacheService` 先校验本地缓存文件存在、非空且大小与索引一致，详情与阅读器优先使用本地缓存文件与缓存元数据：详情经本机 FFI `get_cached_novel_details(novel_id, file_path, format)` 解析（解析前自行绑定小说相关表，按缓存文件大小/修改时间缓存，不依赖本地书库记录与节点 action；阅读时长读取失败时降级为 0，不阻断详情），阅读器走本机 `NovelReaderPage`，阅读进度与最后阅读时间回写缓存 `metadata.json` 并同步远程节点，封面为本地缓存文件时优先本地文件（缓存封面失败时依次回退封面缓存服务解析来源与节点按需封面接口，元数据无封面时不额外请求节点）。节点离线/不可用/熔断时打开已缓存书籍不请求节点且不显示节点熔断或不可用提示；仅当缓存缺失、为空或损坏时提示可理解原因（缺失 / 为空或已损坏 / 大小不一致 / 损坏或无法解析，请重新下载），详情错误态提供「重新下载」入口恢复缓存。在线且节点正常时未缓存远程书仍走节点详情与远程阅读器，行为不变。
- **阅读时长统计**：`add_novel_reading_seconds` / `get_novel_reading_stats`（本机 FFI 与节点 action 同名），数据按 `novel_id` 存入 `novel_reading_stats` 表；删除书籍、清空书库时同步清理。客户端在 `openLibraryNovel` 包装一次阅读会话的停留秒数并在返回后上报；本地与远程节点分别持久化，失败时保留乐观缓存不影响阅读。
- **标签管理与全库扫描**：顶部标签筛选面板第一项进入 `/collection/library/tags` 独立管理页。规则存于 `novel_tag_rules` 表（标签名、标签正则、标签匹配词，正则/匹配词至少一项，名称唯一，正则保存时编译校验并忽略大小写）。扫描按标签名做集合校准：命中规则的书补标，已有该标签但不再命中的书移除，其它标签保留；解析失败的书保留原标签并计入失败数。EPUB 与 TXT 正文统一经搜索缓存提取，EPUB 先去除 `<script>`/`<style>`/注释与 HTML 标签后按纯文本匹配；单次扫描每本书只解析一次，按 64 本一批并行解析并一次事务写回标签，进度按批更新（68k 本约 1063 次进度更新）。本机 FFI 与节点 action 同名（`list_novel_tag_rules`、`save_novel_tag_rule`、`delete_novel_tag_rule`、`start_novel_tag_scan`、`get_novel_tag_scan_status`）；节点侧 `start_novel_tag_scan` 在 `spawn_blocking` 准备快照并启动阻塞线程池任务，立即返回任务状态，客户端轮询进度 N/N、不拉取正文。客户端 `TagManagementController` 只在标签页激活时按 500ms 间隔轮询，离开页面、切换节点或销毁立即取消定时器并丢弃在途响应；改名同步迁移书上标签，删除规则同步移除同名标签，扫描中禁止修改/删除/重复启动。
