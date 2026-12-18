# SlimeWorks 书库全文搜索索引缓存方案设计

- 日期：2026-12-18
- 状态：设计调研报告（只读代码调研 + 临时目录合成基准；**未修改业务代码，未创建 issue，未提交**）
- 范围：书库（小说）全文搜索；不涉及书名/作者筛选、阅读器正文渲染、AI/推荐。
- 证据标记：
  - `[代码]`：本次直接阅读仓库源码得到的事实，附路径/行号。
  - `[本次实测]`：本次在沙箱里用临时脚本/合成数据运行得到的数据，不是生产书库。
  - `[仓库既有实测]`：仓库已有压测文档记录的结果，本次未重跑。
  - `[推断]`：基于代码/实测的估算或尚未验证的判断，实施前需要真实语料/CI/真机验证。

---

## 0. 结论摘要

**推荐：把全文索引做成独立于书库元数据的 SQLite FTS5 侧车缓存（sidecar cache），不做权威存储。**

具体选型：

1. **引擎：SQLite FTS5**，独立 `.sqlite` 文件，放在数据目录的专用隐藏子目录（推荐 `<数据目录>/.SlimeWorks/novel_search/`）。
2. **中文分词：应用层预切分的中文单字 token（unigram）+ FTS5 phrase 查询**，写入 FTS5 时使用 `content=''` 的 contentless 表和内置 `unicode61` tokenizer；不写自定义 C tokenizer，也不直接把原始中文交给 FTS5。
   - 单字查询、2 字词、3 字以上子串走**同一套逻辑**，不会出现「2 字中文词查不到」。
   - 如果真实 68k 语料实测 2 字查询延迟不达标，可在同一 schema/生命周期下把 `tokenizer_version` 切到**预切分双字 bigram**（1 字查询回退逐本扫描）；不需要换引擎或改接口。
3. **职责边界：**
   - 权威数据仍是 `db.redb` 中的书库元数据 + 磁盘上的书文件。
   - 索引只保存「书 id → 分词后的 token 流」，**不保存标题、作者、标签、文件夹、封面**；这些在查询时按当前权威数据过滤/组装，因此标签/封面/文件夹变化不触发索引重建。
   - 命中后的章节片段/出现次数展开仍复用现有逐本搜索链路（`search_in_novel`），索引只负责快速给出候选书集合。
4. **失效与降级：**
   - 清空书库：立即提升索引 generation、摘掉 manifest，O(1) 逻辑失效，物理文件后台删除；绝不让索引阻塞清空/导入。
   - 批量重导：导入只更新权威数据并标记 dirty/安排后台重建；导入过程不等待索引。
   - 索引缺失/构建中/损坏/超预算：搜索自动降级到现有逐本扫描（远程模式用有界分页扫描，避免单请求超时），返回 `mode=scan` + 进度；绝不让搜索报错或返回假空结果。
   - 单本新增/修改/删除：在索引 ready 时使用 dirty 集合叠加：索引查其余书 + 仅扫描 dirty 书，删除结果按权威书库过滤，避免增量窗口内的漏搜/幽灵命中。
5. **远程节点：**
   - 索引在节点侧构建和查询；客户端只发送 `keyword + folder_id + cursor/limit`。
   - 新增分页 action（索引模式一次返回一页；扫描降级模式用 cursor 分页扫描）+ 状态 action（返回 state/progress/generation）。
   - 进度轮询**只在搜索页打开且前台时**进行，页面销毁/退后台/进入终态立即停止；构建本身在节点后台继续，不依赖客户端持续轮询。

**不推荐作为主方案：**

- 只使用 FTS5 `trigram`：实测中文 1 字、2 字词 `MATCH` 返回 0 行，无法满足中文子串搜索。
- 只使用 FTS5 `unicode61` 原始中文：连续中文会被当成一个完整 token，无法子串匹配。
- Tantivy / 自建 redb 倒排 / Meilisearch/Quickwit：在当前规模与「临时书库、频繁清空重导、移动端/节点资源受限」约束下，复杂度/依赖/运维成本高于收益。
- `search_text.json` 渐进改造：保留为降级路径和命中后的逐本展开缓存，不作为 68k 规模的全库检索主索引。

---

## 1. 现状与约束核对

### 1.1 当前全文搜索链路

`[代码]`

- 单本搜索：`search_in_novel` 调 `get_search_chapters`，逐章 `search_in_text` 做大小写不敏感的 `to_lowercase().find(keyword)`，统计全部出现次数并构造片段：`rust/novel_reader/src/api/api_search.rs:92-116`、`143-202`。
- 全库搜索（本机）：
  - `search_in_all_novels_batched` 先锁住书库、`clone()` 整个 `Vec<NovelMetadata>`，再逐本调用 `count_matches_for_file`，按节点 action 的 `batch_size` 收集结果，最后**一次性**返回 `Vec<SearchBatchResult>`：`rust/novel_reader/src/api/api_search.rs:233-324`。
  - `search_in_all_novels` 用 `rayon` 并行扫描每本书，返回时按 `match_count` 降序排序：`rust/novel_reader/src/api/api_search.rs:326-373`。
  - 取消使用进程级全局 `SEARCH_CANCELLED`，不是按请求/按会话隔离：`rust/novel_reader/src/api/api_search.rs:43-48`。
- FFI 封装：`search_in_all_novels_batched` 直接同步返回所有 batch 的完整结果，并非流式进度；Dart 收到的已经是最终列表：`rust/src/api/novel_reader.rs:509-529`。
- 节点侧：`search_all_novels` 调阻塞函数扫描全库并一次性返回全部命中元数据；`search_in_novel` 逐本扫描：`rust/src/node_server/handlers.rs:1371-1384`、`1386-1408`；扫描结果 JSON 组装见 `rust/src/node_server/novel_read.rs:220-255`。
- 客户端：
  - 远程节点搜索只传 `keyword` 和 `folder_id`，先串行获取节点书库列表，再并行逐节点调用 `search_all_novels`；结果一次性并入列表：`lib/view_models/novel_library_viewmodel_actions.dart:401-554`。
  - 本地搜索调用 `searchInAllNovelsBatched` 后遍历 batch 更新 UI：`lib/view_models/novel_library_viewmodel_actions.dart:494-509`。
  - 远程调用失败在 `safeRemoteSearch` 中直接返回空列表（`451-465`），没有区分「索引/查询失败」与「确实无结果」；`90s`/`120s` 超时见 `lib/core/services/node/node_actions.dart:241-261`。
  - 搜索页销毁只取消 UI 标志，没有服务端取消/会话清理：`lib/pages/collection/library/library_search_screen.dart:71-76`、`556-568`。
- 仓库里已有一个未接入的 `SearchEngine` 占位实现（空结果）：`rust/novel_reader/src/search.rs:5-34`；新实现可把它替换为索引模块入口，避免留下两个同名概念。

**结论：** 当前全库搜索本质是「每次查询都打开/解析所有书」的 O(书数) 扫描，没有跨书倒排索引。

### 1.2 当前缓存：`search_text.json` 与逐本文本缓存

`[代码]`

- 磁盘缓存根目录：`get_app_data_dir()/novel_book_cache`：`rust/novel_reader/src/book_disk_cache.rs:38-40`。
- 每本书的缓存 key：`md5(path + "#" + mtime_ms + "#" + file_size)`：`rust/novel_reader/src/book_disk_cache.rs:42-53`、`rust/novel_reader/src/api/api_search_cache.rs:105-120`。
- 每本书缓存目录内：
  - `search_text.json`：`Vec<SearchChapterText { index, title, text }>`，明文 JSON、无版本号/校验：`rust/novel_reader/src/api/api_search_cache.rs:36-41`、`197-229`、`rust/novel_reader/src/book_disk_cache.rs:17-23`。
  - 另有 EPUB 相关缓存；`build_epub_cache` 重建时会原样复制 `search_text.json`：`rust/novel_reader/src/book_disk_cache.rs:488-495`。
- 读取流程：`get_search_chapters` 先查内存 LRU（总预算 32MB、最多 8 本），再查磁盘 `search_text.json`，都没有则解析原书并写回磁盘：`rust/novel_reader/src/api/api_search_cache.rs:39-40`、`282-326`。
- 磁盘缓存有 **30 分钟空闲 TTL**，超过 TTL 的目录会在下一次缓存访问时清理：`rust/novel_reader/src/book_disk_cache.rs:17`、`82-113`。
  - 意味着用户隔一段时间再搜，经常是「冷缓存」：68k 本书要重新解析 68k 个原文件，比都命中 JSON 更慢。
- 清空/删除书库时的清理缺口：
  - `clear_all_novels` 清理元数据、详情、文件夹封面、AI cache，但**没有清理 `novel_book_cache`**：`rust/novel_reader/src/api/mod.rs:645-661`。
  - `remove_novel_core` 清理封面和 epub_images，但**没有清理该书对应的 `novel_book_cache`**：`rust/novel_reader/src/api/folders.rs:67-106`。
  - key 含 `path#mtime#size`，旧缓存最多靠 TTL 自然过期；清空书库后立刻重导同路径同大小同 mtime 文件可能复用旧文本。

**结论：** `search_text.json` 是「每本一个文件」的文本缓存，不是索引；68k 本意味着每次全库搜索需要打开/读取/解析最多 68k 个小文件。实测见第 7 节（合成环境 warm cache 下仍需 11–14 秒/次）。

### 1.3 权威数据、导入/清空/变更链路

`[代码]`

- 书库权威存储：`get_app_data_dir()/db.redb` 的 redb 表 `novels`、`novel_folders`、`novel_reading_progress`、`novel_details`、`novel_folder_covers`；内存 `LIBRARY` 为 `Arc<Mutex<Vec<NovelMetadata>>>`：`rust/novel_reader/src/api/mod.rs:37-48`、`225-256`、`318-339`。
- 单本新增：`add_novel_core` 构造元数据、写 `novels` 表、更新内存库并推进 revision：`rust/novel_reader/src/api/folders.rs:19-64`。
- 单本删除：`remove_novel_core` 从 `novels` 与内存库删除，清理封面/EPUB 图片缓存：`rust/novel_reader/src/api/folders.rs:67-106`。
- 文件扫描/批量导入：
  - `scan_novels_folder` 逐文件解析、写库、更新内存：`rust/novel_reader/src/api/mod.rs:537-570`。
  - `scan_novels_folder_batched` 每批解析/合并/写库，锁只在写库阶段持有：`rust/novel_reader/src/api/mod.rs:1026-1118`。
  - 节点侧 `scan_novel_folder` / `import_novels` 最终走同一套 `novel_reader` API：`rust/src/node_server/handlers.rs:1852-1989`。
  - 导入 `import_novels` 最终走 `add_novel` / `add_novel_to_folder` → `add_novel_core` 路径：`rust/src/api/novel_reader.rs:166-169`、`670-677`（节点 handler 在 `handlers.rs:1954-1989`）。
- 元数据变更：
  - 标签：`update_novel_tags`（`rust/novel_reader/src/api/api_metadata.rs:79-91`）
  - 封面：`update_novel_cover`（`api_metadata.rs:130-202`）
  - 标题/作者/简介等：`update_novel_info`（`api_metadata.rs:237-266`）
  - 移动文件夹/改文件夹：`folders.rs:109-133`、`283+`
  - 这些操作只改元数据与展示信息，不改书正文。
- revision：`LIBRARY_STRUCTURE_REVISION` / `LIBRARY_TITLE_REVISION` / `LIBRARY_ITEM_REVISION` 目前在结构/标题/条目变化时递增：`rust/novel_reader/src/api/mod.rs:42-70`。注意标签、标题、移动文件夹也会推结构/标题 revision，因此**不能直接拿它判断「正文是否变化」**，需要单独的内容版本或 dirty 集合。
- 清空书库：
  - 本机 FFI：`clear_all_novels`（`api/mod.rs:645-661`）
  - 节点 action：`clear_all_novels`（`handlers.rs:1803-1816`）
  - 两者都调用同一 `novel_reader` 实现，所以失效钩子放在 Rust 核心层即可同时覆盖本机与节点。

### 1.4 节点数据目录与路径现状

`[代码]`

- `novel_reader` 的数据目录解析：`rust/novel_reader/src/api/mod.rs:76-135`
  - macOS：`$HOME/Library/Application Support/slimeworks`
  - Windows：`%APPDATA%/slimeworks`
  - Linux：`$HOME/.local/share/slimeworks`
- `slime_node --data-dir` 通过把 `HOME` / `APPDATA` / `XDG_CONFIG_HOME` 指向 data-dir 来隔离：`rust/src/bin/slime_node.rs:220-235`、`342-359`。
- 节点服务器另有一套 `get_app_data_path()`，macOS 下是 `com.slime.works`，与 `novel_reader` 的 `slimeworks` 并不相同：`rust/src/node_server/handlers.rs:3313-3334`。
- 媒体/资源目录 `.SlimeWorks` 用于按资源生成的缓存（如文件夹封面目录），回归测试会断言**复制出来的源目录没有被写入 `.SlimeWorks`**：`docs/dev-environment.md:117-124`。

**结论：** 新索引必须使用 `novel_reader::api::get_app_data_dir()` 这一唯一路径来源（本机与节点进程内一致、且天然位于 `--data-dir` 内）；不能放在书库/媒体根目录，也不能用节点服务器的 `get_app_data_path()` 再算一遍，否则本机与节点/不同平台会分叉。

### 1.5 既有规模记录与文档口径

`[代码]` / `[仓库既有实测]`

- 现有压测文档：100k 合成书库、每本只有几条短文本时，`search_all_novels` 基线全超时，缓存预热后 `c=1` 约 11.7s，`c>=10` 超时：`scripts/loadtest/README.md:94-99`。
- 该压测的书是短文本合成数据：`scripts/loadtest/seed_100k.py:232-249`，所以 11.7s 只能证明「当前实现随书数线性劣化」，不能直接外推到 68k 本真实小说（真实文件解析更重）。
- 文档已明确搜索/缓存现状与边界：`docs/novel_library.md:194-202`、`docs/PRD/2026-12-18-书库管理-prd.md:114-126`、`156-162`、`170-173`。
- 目标规模 68k 本：本次没有访问生产书库，也没有真实总文本字节数；所有容量/耗时必须按总正文大小计算并现场测量（见 4.2、7）。

---

## 2. 候选方案对比与推荐

### 2.1 对比矩阵

| 方案 | 中文子串 | 68k 查询表现 | 索引体积 | 依赖/构建 | 清空/失效 | 移动端/节点 | 结论 |
|---|---|---|---|---|---|---|---|
| **SQLite FTS5 + 应用层预切分中文 unigram phrase** | 1/2/3+ 字均支持 | `[本次实测]` 合成 68k：1 字 2.0ms，2 字 21.9ms，3/4 字 30–36ms（未排序、warm cache） | 实测约为正文 UTF-8 的 **0.54×**，三者最小 | 仓库已有 `rusqlite 0.31 bundled`；无新 crate | generation + manifest 原子切换；O(1) 逻辑清空 | 单文件、可限页缓存、无外部进程；本机/节点一致 | **推荐** |
| SQLite FTS5 `trigram` | 只支持 ≥3 字子串；1–2 字 `MATCH` **查不到** | 3/4 字 <0.2ms，但 2 字中文词直接 0 行 | 实测约 **1.81×** 正文 | 内置，零分词代码 | 同上 | 同上，但中文核心场景不可用 | 不单独采用 |
| SQLite FTS5 `unicode61` 原始中文 | 连续中文是单 token，不支持任意子串 | 只对空格/标点分隔出的整段词有效 | — | 内置 | — | — | 不采用 |
| FTS5 + 自写中文 tokenizer（C API / Rust 注册） | 与 unigram/bigram 相同 | 与预分词方案相同 | 与预分词方案相同 | 需 `fts5_api` FFI/unsafe，跨平台维护成本高 | 同上 | 可行但没必要 | 用预分词替代，后续有性能需要再引入 |
| **SQLite FTS5 + 预切分 bigram** | ≥2 字支持，1 字不支持（需回退扫描） | `[本次实测]` 2 字 2.7ms，3/4 字 ~0.5ms；bm25 分页 2 字 6ms | 实测约 **1.33×** 正文 | 同 unigram，仅分词逻辑不同 | 同上 | 同上 | **备选优化**：真实语料 2 字延迟不达标时切换 |
| Tantivy | 需 ngram/jieba 分词；ngram 可做子串 | 理论快，但本次无法实测 | 理论压缩更好，未验证 | 新增较重依赖、索引格式/写线程/内存/移动端体积成本 | 多文件目录、删除/commit/合并需额外管理 | 可行但重，节点/移动端资源更敏感 | 暂不首选 |
| 自建倒排（redb/内存） | 需自己实现分词、位置、phrase、分页、删除 | 取决于实现 | 取决于实现 | 与权威库共享 redb 写锁风险；手写成本高 | 容易与权威库耦合，清理/损坏恢复都要自己写 | 内存倒排 68k 全量不现实 | 不推荐 |
| Meilisearch / Quickwit 等外部服务 | 好 | 好 | 外部服务存储 | 需额外进程/部署/鉴权/网络；移动端不可用 | 需要同步删除文档，可能变成第二权威或长期落后 | 节点运维重，离线不可用 | 不适合核心路径 |
| 现有 `search_text.json` 渐进改造 | 支持（逐本 find） | `[本次实测]` 68k 文件 warm cache 每查询 11–14s | 约 1.01× 正文（JSON 文件） | 无新依赖，改动最小 | 每本独立文件，无全局代数；只能逐本删 | 68k 小文件打开开销大，NAS 更差 | 保留为降级/展开缓存，不做主索引 |

说明：`[本次实测]` 指标来自合成语料与 Python/SQLite 进程内查询，详见第 7 节；Tantivy/外部服务没有本次实测数据，不虚构数字。

### 2.2 为什么推荐「FTS5 + 预切分 unigram」

1. **中文子串正确性优先**
   - `trigram` 实测对 `"长剑"`、`"星辰"` 这类 2 字中文词 `MATCH` 返回 0 行；虽然 `LIKE '%xx%'` 结果正确，但无法使用 FTS 索引，退化为扫描。
   - `unicode61` 把 `"他提起长剑，剑光如霜。星辰大海"` 中的连续中文切成一个整 token，搜 `"长剑"`/`"星辰"` 都命不中。
   - unigram phrase 把每个中文/字母数字字符作为一个 token，查询 `"星 辰"` 要求相邻位置；天然支持 1 字、2 字、任意长度子串，并且标点/换行/章节边界用哨兵 token 占位，避免跨标点误命中。
2. **68k 规模下延迟足够低，且体积最小**
   - 合成 68k 本实测：unigram 索引只有正文的 0.54×，bigram 1.33×，trigram 1.81×；对 68k 本真实书，总正文才是主导变量，节省一半以上磁盘非常有价值。
   - 未排序查询 p50：2 字 21.9ms、3/4 字 30–36ms；加上 `bm25` 排序后 2 字 51ms（都仍远低于逐本扫描 11–14s）。端到端再加元数据过滤/网络 RTT，仍预期在可接受范围（`[推断]`，需真实语料验证）。
3. **同一套逻辑覆盖所有查询长度**
   - 不需要为 1 字/2 字/3 字以上分别维护不同索引或不同回退路径，减少抗熵增成本。
   - 如果真实大书语料下 2 字查询延迟超标，只需把 tokenizer 切成 bigram 并提升 `tokenizer_version`，接口、表结构、生命周期、节点协议都不变；不需要先用复杂方案再返工。
4. **依赖与平台成本最低**
   - 工作区已有多处 `rusqlite = { version = "0.31", features = ["bundled"] }`（如 `rust/ledger_module/Cargo.toml:14`），`Cargo.lock` 锁定 `rusqlite 0.31.0` / `libsqlite3-sys 0.28.0`。
   - `libsqlite3-sys` 的 bundled 构建默认带 FTS5 且包含 `contentless_delete` 支持；其 bundled SQLite 为 3.45.0（`libsqlite3-sys-0.28.0/sqlite3/sqlite3.h`、`build.rs:127-129`）。FTS5 的 `contentless_delete=1` 在 3.43+ 可用；本次 Python 3.46.1 已实测可用。
   - 本机 Flutter 应用和 `slime_node` 都已经会链接 SQLite（ledger 等模块使用），给 `novel_reader` 增加 `rusqlite` 的边际体积/构建成本较低（`[推断]`，需 CI 核对各平台二进制大小和 `build-headless-*`）。
5. **非权威、易失效**
   - 一个普通 SQLite 文件 + 小 manifest，可整目录丢弃/后台删除；不进入 redb 事务，不污染权威库。
   - 使用 contentless FTS，不额外保存一份原始正文；丢失/损坏只需重建。

### 2.3 为什么不选其他方案

- **Tantivy**：功能强（BM25、ngram tokenizer、压缩 posting），但当前仓库没有依赖；引入会显著增加编译时间/二进制体积/内存写线程配置，还要管理索引目录、commit/merge、删除 tombstone 和跨平台构建。作为「先用 FTS5 验证真实 68k 语料」的后备更合适；若未来真实语料达到 FTS5 明显瓶颈，再在模块边界后替换，不在第一期承担成本。
- **自建倒排（redb/内存）**：
  - 内存倒排对 68k 本全量正文不可行，重启即失，且移动端内存受限。
  - redb 是权威元数据库，写入串行、copy-on-write；把大 posting 表放进去会与导入/标签/进度写入争锁，清空/损坏恢复也会牵连权威数据。仓库已有内存推荐索引（`api_recommend.rs:91-128`）只是小规模元数据索引，不适合全文。
- **Meilisearch / Quickwit**：需要独立服务、端口、持久化、鉴权和运维；移动端无法运行；「临时书库经常清空重导」会要求源源不断同步删除/重建外部文档，网络抖动还会让搜索结果与权威书库不一致。违背「索引不是权威、不能阻塞导入/搜索」。
- **渐进改造 `search_text.json`**：
  - 可以低风险优化（加版本号/校验、压缩、批量预热、并行读取），但 68k 独立文件仍是 O(书数) 打开与 JSON 解析；实测 warm cache 也需 11–14 秒/次（合成 68k）。冷缓存还要重新解析原书，更慢。
  - 保留它很有价值：作为索引构建的文本来源之一、索引不可用时的降级路径、以及命中书展开章节片段时的逐本缓存；不建议删除。

---

## 3. 推荐索引设计

### 3.1 索引模型与查询

建议模块：在 `rust/novel_reader` 内实现 `search_index`（可先替换未使用的 `search.rs` 占位），拆分为 store/tokenizer/lifecycle，单文件控制在 800 行以内。

#### 表结构（每个 generation 一个独立 SQLite 文件）

```sql
CREATE TABLE meta (
  key TEXT PRIMARY KEY,
  value TEXT NOT NULL
); -- schema_version / tokenizer_version / generation / content_revision / built_at / indexed_count

CREATE TABLE indexed_books (
  rowid INTEGER PRIMARY KEY,
  novel_id TEXT NOT NULL UNIQUE,
  file_path TEXT NOT NULL,
  mtime_ms INTEGER NOT NULL,
  file_size INTEGER NOT NULL,
  indexed_at INTEGER NOT NULL
);

CREATE VIRTUAL TABLE book_fts USING fts5(
  tokens,
  content='',
  contentless_delete=1,
  tokenize="unicode61 remove_diacritics 0"
);
```

- 一行一本：`indexed_books.rowid == book_fts.rowid`；只索引正文，不索引标题/标签/作者/文件夹/封面。
- 不存原始正文（contentless），节省磁盘；需要片段/章节标题时由现有 `search_in_novel` 重新读取该书（命中通常远少于 68k）。
- `contentless_delete=1` 支持按 rowid 删除后重新插入，适合单本更新；旧 SQLite 版本若不支持则整代重建（项目 bundled 3.45 支持）。

#### 分词规则（`tokenizer_version = cjk-unigram-v1`）

1. 输入文本先走现有 `strip_all_html_tags`（EPUB 章节 HTML 去标签），按章节顺序拼接。
2. 对每个字符：
   - Unicode 字母/数字（含中文、拉丁字母、数字）：转小写后输出为**单个字符 token**。
   - 空白、标点、HTML 边界、**章节边界**：输出固定哨兵 token `zzsepzz`（多字符 token，查询永远不会生成它，但占据一个位置）。
3. 写入 `book_fts.tokens` 的是空格分隔的 token 串（如 `"星 辰 zzsepzz 大 海"`）。
4. 查询归一化：
   - 若关键词为空/超过长度上限（建议 128 字符）→ 返回空/提示。
   - 若关键词包含空白、标点或其他非字母数字字符：**回退逐本字面搜索**，保持当前 `find(keyword)` 的精确语义，避免索引与旧行为不一致。
   - 否则转小写、逐字符用空格连接，包成 FTS5 短语参数：`"星 辰"`；**不要把用户输入拼进 FTS5 查询语法**，始终用 `?` 绑定参数。
5. 语义说明：连续字符才能 phrase 命中；中间有标点/换行/章节边界时哨兵会隔断，与原逐章 `find` 不跨标点/不跨章节的行为一致（`api_search.rs:92-116`）。`remove_diacritics 0` 避免把带重音拉丁字母错误等同；大小写由应用层统一小写。

#### 查询 SQL 与过滤

```sql
SELECT b.novel_id
FROM book_fts
JOIN indexed_books b ON b.rowid = book_fts.rowid
WHERE book_fts MATCH ?1
ORDER BY bm25(book_fts)
LIMIT ?2 OFFSET ?3;
```

- **权威过滤必须在分页之前**：调用方先在当前书库元数据上解析 `folder_id` 作用域，把允许的 `novel_id` 集合放进同一连接的临时表或 Rust 侧集合，再过滤 FTS 结果，避免「先 LIMIT/OFFSET 再过滤文件夹」导致少页/漏结果。
- 过滤掉当前书库已不存在的 `novel_id`（删除后索引尚未清理时也不返回幽灵结果）；过滤掉 dirty 集合（由 dirty 扫描单独补充）。
- **排序/计数**：现有实现统计每本书出现总次数并按 `match_count` 降序（`api_search.rs:205-212`、`369-371`）。FTS 一行一本无法直接给出精确出现次数：
  - 推荐索引模式按 `bm25(book_fts)` 排序（实测 68k 合成 2 字分页 51ms，bigram 约 6ms），`match_count` 不再作为全库排序依据；
  - UI 目前并不展示 `match_count`，仅本地 batch 内用它排序（`lib/view_models/novel_library_viewmodel_actions.dart:502-509`）；这属于可接受的排序口径变化，但需在 PRD/验收中明确。
  - 如果必须保持「按出现次数降序」，可在命中集合不大时（如 ≤ 几百本）回读这些书计算精确次数；命中很大时仍用 bm25，避免为了排序重扫全库。
- 命中书展开章节片段仍调用现有 `search_in_novel`（`api_search.rs:92-116`，节点 `handlers.rs:1386-1408`），保持片段展示一致。

#### 索引构建的文本来源

- 不要为 68k 本全量生成 `search_text.json`（会额外产生 68k 个小文件）；新增/复用一个「逐本流式提取章节文本」的内部 helper：
  - 复用现有解析/HTML 清洗函数；
  - 逐本处理、每本只保留当前书文本与 token 串；
  - 只在单本增量或正常阅读/搜索时按现有策略写 `search_text.json`。
- 避免在持有书库 `Mutex` 时解析/建索引：先批次快照 `(id, path, mtime, size)`，释放锁后再解析；写回状态前校验 generation。

### 3.2 生命周期状态机

用显式状态与事件，不靠多个 bool/时间戳拼状态（符合 AGENTS 生命周期要求）：

```text
状态：
  Missing             无索引 / 已清空 / 首次使用
  Building { job, done, total, phase }
  Ready { generation, indexed_count, dirty_count }
  Failed { reason, retryable, last_attempt }
  Disabled { reason: TooLarge | LowDisk | Unsupported | PermissionDenied }

事件：
  LibraryCleared
  BooksImported { ids } / BookChanged { id } / BooksDeleted { ids }
  ContentChangedWhileBuilding
  EnsureRequested { force }        // 搜索页打开/用户手动重建
  BuildFinished { generation, revision }
  BuildFailed { reason }
  ProcessRestarted
```

状态与字段通过 `IndexStatus` 快照暴露给 FFI / 节点 action：

```json
{
  "state": "ready",
  "generation": 7,
  "index_version": 1,
  "tokenizer_version": "cjk-unigram-v1",
  "indexed_books": 68000,
  "dirty_books": 0,
  "progress": { "phase": "idle", "done": 68000, "total": 68000 },
  "error": null
}
```

关键不变量：

- `Ready` 只表示「manifest 指向的 generation 完整且版本匹配」；若 `dirty_count > 0`，搜索必须走 dirty 叠加，不能直接认为全量准确。
- 只有 generation 等于当前世代的构建结果才能发布；清空/重建期间旧构建必须被丢弃。
- 任何索引错误只影响 `IndexStatus`，**不向书库导入/清空/元数据变更抛错**。

### 3.3 各类操作的生命周期

| 事件 | 处理策略 | 搜索行为 |
|---|---|---|
| **清空书库** | 1) 立即 `generation += 1`，把内存状态置 `Missing`，取消/作废进行中的构建；2) 原子摘掉/替换 manifest（小文件操作）；3) 旧 generation 目录改名/加入垃圾队列，由后台线程删除，失败只重试不阻塞响应。绝不等待大 SQLite 文件同步删除。 | 清空后书库为空 → 直接返回空；若立刻重导，重导期间按「未就绪」降级扫描。 |
| **批量重导 / 扫描** | 导入/扫描核心函数只更新权威 redb，并在完成后发 `BooksImported{ids}`（或只递增内容版本 + 记录 dirty）；**不等待索引**。防抖（如 1–2s）后启动后台构建；若构建中又发生批量变化，取消旧任务或标记 `rebuild_needed` 后重来；构建写临时目录。 | 构建期间不读半成品索引，走扫描降级（远程为 cursor 分页扫描）；UI 可见状态/进度。 |
| **单本新增** | 若 `Ready`：把 id 放入 dirty 集合，立即返回；后台做单本 upsert（解析→删除旧 rowid→插入新 rowid→更新 mapping，单事务）。若 `Missing/Building`：只记 dirty，随全量/后续任务处理。 | dirty 很小的查询：索引结果排除 dirty id + 对 dirty 书单独逐本扫描，合并结果，**不漏搜**；dirty 很大或非 Ready：全量扫描降级。 |
| **单本删除** | 权威库删除后立即把 id 加入删除 dirty/从 dirty upsert 移除；后台按 `indexed_books` 找 rowid 删除 FTS 行与映射。 | 查询结果按当前书库存在性过滤，所以在索引清理完成前也不会返回已删书；不触发全量重建。 |
| **文件修改**（导入/扫描发现同 id 新 mtime 或 size） | 比较 `indexed_books` 的 `mtime_ms/file_size` 与权威元数据；不一致则视为内容变化，进入 dirty/upsert。保留现有 `path#mtime#size` 语义；同毫秒同大小修改是既有缓存局限，必要时用内容 hash 增强（见 6.1）。 | 同单本新增/修改；旧索引命中会被排除，改由扫描新内容得到。 |
| **标签 / 文件夹 / 收藏 / 标题 / 作者变化** | 不改正文，不写索引。标签、文件夹筛选和结果元数据在查询时从当前权威书库读取，因此立刻生效。 | 不需要重建；新查询直接拿到新标签/文件夹/标题。当前已展示的旧列表项是否刷新沿用页面既有刷新策略。 |
| **封面变化** | 不影响正文索引；封面 URL/路径由元数据按 id 解析。 | 不触发索引操作。 |
| **索引版本/分词升级** | manifest 写入 `index_version` / `tokenizer_version` / `schema_version`。打开时发现不匹配：不迁移、不读取，状态置 `Missing/Stale`，走降级并安排后台按新版本重建；旧目录后台清理。 | 降级扫描；重建完成后自动切新 generation。 |
| **应用/节点重启** | 索引磁盘持久化，但启动时**不阻塞**加载：懒校验 manifest（只读小文件 + 必要 SQLite open/sanity query）。版本匹配则可用；不匹配/损坏则清理重建。 | 校验失败即走降级扫描，不阻塞首页/书库/BLAS 等启动流程。 |
| **索引损坏** | 见 3.4；状态置 `Failed`/`Missing`，隔离坏文件并后台重建，限制重试频率。 | 当前请求立即转降级扫描，不能返回空或报错。 |
| **超预算 / 磁盘不足 / 无写权限** | 构建前根据总正文大小与可用空间做准入检查；超限直接 `Disabled{TooLarge|LowDisk}` 或构建失败后 `Failed`，不反复重试；保留元数据与正常搜索。 | 永久使用扫描降级；搜索页可提示原因。 |

**清空/重导的关键点：** 清空动作必须能在「旧索引 1GB、磁盘慢、构建还在跑」时立刻返回；因此只能做内存失效 + manifest 摘除 + 后台物理删除，不能同步 `remove_dir_all`，也不能让后台构建在清空后仍发布旧 generation。

### 3.4 未就绪时的搜索降级与损坏恢复

#### 降级路径

搜索入口（本机 FFI 和节点 action 共用 Rust 核心）按以下顺序决定模式：

1. **`Ready` 且 dirty 为空**：`mode=index`，走 FTS 查询 + 权威过滤 + 分页。
2. **`Ready` 且 dirty 较小（建议阈值：≤ 200 本或 ≤ 2% 书库）**：`mode=index` + dirty 叠加：
   - FTS 查询排除 dirty id；
   - 对 dirty id 调现有 `count_matches_for_file` / `search_in_novel` 逻辑扫描并合并；
   - 去重、排序、分页。
3. **`Missing` / `Building` / `Failed` / `Disabled` / dirty 很大**：`mode=scan`，走现有逐本扫描降级：
   - 本机：可继续用现有 `search_in_all_novels_batched` 逻辑，或统一为分页扫描接口；
   - 远程节点：**必须避免单个 HTTP 请求扫 68k 本导致 90s 超时**，采用有界 `ScanSession`（每次请求扫描例如 200 本或 150ms 时间片，返回本页命中 + `cursor` + `progress`，直到 `has_more=false`/`finished`）；详见第 5 节。
4. 索引查询过程中发现 SQLite 错误（`SQLITE_CORRUPT`/`SQLITE_NOTADB`/IO error）：**同一请求内立即回退 scan**，同时把状态标失败并安排重建；返回 `mode=scan, degraded=true, reason=index_error`，不返回空结果。

**降级语义要求：**

- 降级不是「静默回退本机」；远程模式下仍然只调用远程节点 action，只回退到该节点上的逐本扫描，不把数据功能切回本机（符合 AGENTS 节点硬性规则）。
- 响应明确区分 `mode=index` / `mode=scan` 与 `degraded/reason`，客户端可展示「索引构建中（x/y），当前逐本搜索较慢」，但结果与取消/分页仍可用。
- 单个文件解析失败沿用现有行为跳过并计数（`api_search.rs:224-232`），不能让整次搜索失败；失败文件不阻塞其他书。

#### 损坏检测与重建

- **开放时轻量校验**：manifest JSON 可解析、generation 匹配、`meta` 版本匹配、`PRAGMA user_version`/查询 `meta` 成功；不做每次搜索全库校验。
- **后台 `PRAGMA quick_check`**（可选、低优先级）：仅在首次打开/空闲时执行；失败则隔离并重建。大索引不要在每个请求上跑。
- **原子构建**：写入 `gen-<n>.tmp/`，构建完成后关闭连接、`fsync`、同文件系统原子 rename 为 `gen-<n>`，最后原子替换 manifest（tmp+rename）。任何中途崩溃只留下 `.tmp`，读侧永远看不到半成品。
- **坏文件隔离**：将坏 generation 改名或标记后后台删除；记录 `error` 摘要（不记录查询文本/正文）。重建失败采用退避（如 1min/5min/30min，或连续 3 次失败后停在 `Failed`，由显式 `EnsureRequested{force}` 或下次清空/导入触发），避免磁盘满/权限问题时无限重试。
- **构建失败不阻塞导入**：索引构建异常只写日志/状态；`add_novel`、`scan_novels_folder`、`clear_all_novels` 的返回值不受影响。

---

## 4. 存储位置、隔离与资源估算

### 4.1 位置与隔离

**推荐路径：`<数据目录>/.SlimeWorks/novel_search/`**

- `<数据目录>` 统一使用 `novel_reader::api::get_app_data_dir()`（`rust/novel_reader/src/api/mod.rs:76-135`）：
  - 本机 macOS：`~/Library/Application Support/slimeworks/.SlimeWorks/novel_search/`
  - 本机 Linux：`~/.local/share/slimeworks/.SlimeWorks/novel_search/`
  - 本机 Windows：`%APPDATA%/slimeworks/.SlimeWorks/novel_search/`
  - `slime_node --data-dir <dir>`：`HOME`/`APPDATA` 已指向 `<dir>`（`rust/src/bin/slime_node.rs:342-359`），因此落在 `<data-dir>/.../slimeworks/.SlimeWorks/novel_search/`，与 `db.redb`、`novel_book_cache` 同属节点数据目录。
- 如果团队不同意在应用数据目录使用 `.SlimeWorks` 隐藏目录命名，等价替代是 `<数据目录>/novel_search_index/`；**关键隔离边界不变**：
  - 不放在书库/媒体根目录的 `.SlimeWorks`：媒体根可能只读、可移除、属于 NAS/用户备份，且 `docs/dev-environment.md:121-122` 的回归会断言源目录不被写入 `.SlimeWorks`；
  - 不放进 `novel_book_cache/<hash>/`：索引是跨书全局结构，不是单书缓存；
  - 不放进 `db.redb`：清空/损坏索引不能牵连权威元数据。
- 目录内布局：

```text
novel_search/
  manifest.json              # active_generation / index_version / tokenizer_version / built_at / stats
  gen-000007/
    index.sqlite             # FTS5 + indexed_books（可能带 -wal/-shm）
  gen-000008.tmp/            # 构建中，永不被读侧选择
  garbage/                   # 待后台删除的旧 generation
```

- 权限/安全：
  - 与 `db.redb` 同用户权限；索引 token 流本质仍可泄露正文片段，按现有 `search_text.json` 同等级敏感缓存保护；日志不打印查询词/正文，不经 HTTP 静态目录暴露。
  - 清理/替换路径必须来自内部生成的 generation 名，不接受客户端传路径；防止路径穿越。
  - 只允许节点已鉴权的 action 查询；查询长度、页大小、并发数都设上限。

### 4.2 磁盘、内存、时间、延迟估算

#### 磁盘

`[本次实测]` 合成 68k × 1,200 汉字（81.6M 字符 / 233.46 MiB UTF-8）：
- unigram：124.90 MiB，即 **0.535× 原正文 UTF-8**
- bigram：311.00 MiB，即 **1.33×**
- trigram：421.79 MiB，即 **1.81×**
- 含 `indexed_books` 映射表与 FTS5 索引；已执行 optimize，不含 WAL 瞬时空间。

`[推断]` 真实书库容量估算公式：

```
预计索引 MiB ≈ 总正文字节数 / 1048576 × 系数 × 1.2（安全余量）
unigram 系数取 0.54；bigram 取 1.33；trigram 取 1.81（仅作合成实测参考）
```

假设场景（仅示例，**不是对真实 68k 书库的断言**，实施前应统计实测总正文大小）：

| 总正文大小（假设） | unigram 索引（×0.54） | bigram 索引（×1.33） | trigram 索引（×1.81） |
|---|---|---|---|
| 1 GiB | ~0.54 GiB | ~1.33 GiB | ~1.81 GiB |
| 5 GiB | ~2.7 GiB | ~6.7 GiB | ~9.1 GiB |
| 20 GiB | ~10.7 GiB | ~26.6 GiB | ~36.2 GiB |
| 50 GiB | ~26.8 GiB | ~66.6 GiB | ~90.3 GiB |

- 真实自然中文重复度高，压缩率可能与合成随机字符不同（可能更小，也可能因书更多元而接近）；**不要直接用合成比例承诺磁盘占用**。
- 建准入预算（建议可配置，具体阈值待产品确认真实语料后定）：
  - 构建前根据书库 `file_size` 或实际字符统计估算索引大小；
  - 可用空间不足（例如 预计大小×1.2 + 重建峰值 + 安全余量 > 可用空间）或总正文超过阈值时，置 `Disabled{TooLarge|LowDisk}`，不强行构建；搜索继续走降级扫描。
  - 重建期间旧 generation + 新 `.tmp` 可能同时存在，峰值约 2× 索引；清空后旧文件未删完也会占空间，所以后台删除和配额要纳入。
  - 移动端默认预算应显著小于桌面/节点（例如先禁用大书库本地索引，或阈值 512MiB–1GiB 可调）；节点可按磁盘配置更大阈值。`[推断]` 阈值需要真机/真实书库测试。

#### 内存

- 查询侧：SQLite 连接页缓存有界，建议 `cache_size` 约 32–64MiB/实例总量，配合 `busy_timeout`；只读连接复用/小连接池，不 mmap 整文件到无界内存；同时查询用信号量限流（节点建议 2–4 个并发，移动端 1–2 个）。
- 构建侧：**逐本流式**处理，一次只保留当前书文本和 token 串；假设 20MiB 正文的书，预分词空格串约 1.3× 文本量级，单 worker 数十 MiB；移动端限制 1 个 worker、节点 1–2 个解析 worker + 1 个 SQLite 写线程，避免和现有 `rayon` 全库扫描/导入争抢 CPU。不要像本次临时基准那样把 68k 本书文本全放内存（基准脚本仅为统计，不代表实现）。
- 现有 `search_text` 内存 LRU 32MB/8 本保留；索引 manager 状态只保留 generation/统计/少量 dirty id，不常驻全量正文。

#### 构建时间

`[本次实测]` 合成 68k × 1,200 字，纯「分词 + SQLite 插入/提交」单线程（不含文件解析、EPUB 解压、FTS5 optimize）：
- unigram：11.49s（约 20.3 MiB/s 输入）
- bigram：45.25s（约 5.2 MiB/s）
- trigram：113.88s（约 2.0 MiB/s）

`[推断]` 真实 68k 书库：
- 构建时间 = **文件读取/EPUB 解压/HTML 清洗/文本提取** + 分词 + SQLite 写入；前者通常占主导，尤其网络盘/EPUB 场景，必须后台、分批、可取消、可续/重来，绝不能放在导入请求或搜索请求里同步做。
- 线性外推（仅统计分词+SQLite 部分，不承诺总耗时）：5GiB 正文 unigram 约 4 分钟起，20GiB 约 17 分钟起；真实环境按文件类型和磁盘 IO 可能显著更久。
- 支持单本增量 + dirty 叠加后，第二次打开/增量导入无需每次全量重建；全量重建只在首次、清空后重导、版本升级、损坏时发生。

#### 查询延迟

`[本次实测]` 合成 68k，warm page cache，SQL 只返回 `novel_id`，不含查询分词、元数据组装、网络与逐本片段展开：

| 查询 | trigram | bigram | unigram |
|---|---|---|---|
| 1 字 `"剑"` | 0 行（索引不支持） | 不支持（需回退） | 截断 5000 行，p50 **1.98ms** |
| 2 字 `"星辰"`（实际 5866 本） | 0 行（索引不支持） | 截断 5000 行，p50 **2.68ms**；bm25 分页 50 条约 6.0ms | 截断 5000 行，p50 **21.86ms**；bm25 分页 50 条约 51ms |
| 3 字 `"星辰大"`（188 本） | 188 行，0.18ms | 188 行，0.47ms | 188 行，30.27ms |
| 4 字 `"星辰大海"`（136 本） | 136 行，0.17ms | 136 行，0.49ms | 136 行，36.42ms |

- 同一合成语料 warm JSON 扫描：2 字 14.1s / 3 字 11.3s / 4 字 14.1s（p50）。索引查询相对现有逐本缓存约快 370–650 倍（unigram）到数千倍（bigram）。
- `[推断]` 端到端还需加：查询归一化（微秒级）、权威书库过滤/元数据组装、逐本片段展开（用户点开某本时才有）、远程 HTTP 往返与序列化；真实 68k 大书语料下 unigram 的 2 字查询可能高于合成的 22ms，仍预期远低于现有 11s 扫描，具体需在真实书库上压测后再定 unigram/bigram。

---

## 5. 远程节点模式设计

### 5.1 原则

- 索引在节点侧（`slime_node` 进程内 `novel_reader`）构建和查询；客户端只发送查询、文件夹作用域、分页 cursor/limit 和取消信号，**不上传文本、不下载索引文件**。
- 节点不能依赖 Flutter 初始化：索引 manager 在 Rust 内按需初始化，路径/日志由节点运行时环境提供；`cargo build --release --bin slime_node` 不引入新启动依赖。
- 远程节点不支持索引时（旧节点或磁盘/权限原因），仍然只在该节点内回退扫描，不静默切回本机。
- 旧 `search_all_novels` / `search_in_novel` 保留兼容旧客户端；客户端升级后可以按新 action 调用，旧节点不支持新 action 时，可继续调用该节点的旧 `search_all_novels`（仍是远程，不是本机回退），并展示为旧版降级模式；若项目约定旧节点缺能力应提示升级，则按约定处理，但不静默本地执行。

### 5.2 建议 action 与返回契约

在 `NodeActions` 集中登记新 action，并同步 `scripts/loadtest/action_catalog.json` / 契约测试（`tests/test_node_action_contract.py` 等）：

1. **`search_all_novels_page`**（名称可随现有命名规范微调）
   - 请求参数：
     ```json
     {
       "keyword": "星辰",
       "folder_id": "可选",
       "limit": 50,
       "cursor": null,
       "with_cover": true
     }
     ```
   - `limit` 服务端 clamp（如默认 50、最大 200）；`cursor` 为不透明字符串：
     - 索引模式：编码 `generation + offset`（或排序键+offset），无状态；若 generation 已变化返回 `generation_stale`，客户端清空当前结果并从第一页重查（防止跨代混合）。
     - 扫描降级模式：编码服务端 `ScanSession` 的会话 id + 位置；会话有 TTL（如 60s）和最大并发数，过期/清空后返回 `cursor_expired/generation_stale`，客户端重新发起即可。
   - 返回：
     ```json
     {
       "mode": "index",              // 或 "scan"
       "items": [ /* 与现有小说卡片一致的元数据 JSON */ ],
       "has_more": true,
       "next_cursor": "opaque-or-null",
       "progress": { "phase": "searching", "done": 5000, "total": 5000 },
       "index": {
         "state": "ready",
         "generation": 7,
         "indexed_books": 68000,
         "dirty_books": 0,
         "progress": { "phase": "idle", "done": 68000, "total": 68000 },
         "error": null
       },
       "degraded": false,
       "degraded_reason": null,
       "took_ms": 12
     }
     ```
   - 索引模式：一次请求查一页，速度足够快，不需要服务端持久会话；`total` 可只在低成本时返回或返回估算值，客户端用 `has_more` 加载下一页。
   - 扫描降级模式：每次请求最多扫描固定书数/时间片（如 200 本或 150ms），返回当前扫到的命中，由客户端按 cursor 继续请求；`progress.done/total` 反映扫描进度。这样即使 68k 冷扫描也不会单请求 90s 超时，且用户关闭页面后可立即停止继续请求。
   - 扫描降级模式的排序：可在每个 item 附带 `match_count`，客户端累积后按现有规则排序；或会话结束时服务端按 match_count 返回有序结果。索引模式按服务端 bm25 排序；两者排序口径差异在 UI/PRD 中说明，或索引模式也仅做轻量排序。
2. **`get_novel_search_index_status`**
   - 无参数/只读；返回 3.2 的 `IndexStatus` 快照；不触碰磁盘重扫描，不触发构建（除显式 `ensure`）。
3. **`ensure_novel_search_index`**（可选）
   - 请求 `{ "force": false }`；当状态 Missing/Stale/Failed(retryable) 时启动/重启后台构建；返回当前快照。搜索页首次打开或用户点「重建索引」时调用。
4. **`cancel_novel_search`**（可选，或由 cursor TTL 自动清理）
   - 参数 `{ "cursor": "..." }`，只取消对应扫描会话，不再使用全局 `SEARCH_CANCELLED`；不影响其他客户端/其他搜索。

> 本机 FFI 暴露相同的 Rust 数据结构和语义（由同一份 Rust 核心函数生成，Dart 只解析同一套字段），避免本机与节点两套分页/状态逻辑。

### 5.3 进度/状态上报与轮询策略

- **构建进度**：节点后台线程/任务维护原子计数（phase + done/total）；`get_novel_search_index_status` 读取快照即可，O(1)。
- **轮询只在搜索页打开且前台时进行**：
  - 搜索页初始化：调用一次状态（必要时调 `ensure` 开始缺失/过期索引的构建）。
  - 仅当 `state == "building"`：启动定时器，建议 500ms–1s 轮询一次，显示进度；达到 `ready/failed/disabled` 立即停表。
  - 页面 `dispose`、路由离开、App 退后台（`WidgetsBindingObserver`）时取消定时器并丢弃在途响应（用请求序号/页面代数校验，迟到响应不写回状态）。
  - 搜索请求的响应本身携带 `index` 快照；有搜索请求进行时可以顺带更新 UI，避免重复轮询。
  - 不在首页、书库列表页或全局后台定时轮询状态；不因为关闭搜索页而取消节点构建。节点构建独立于客户端轮询，下次打开搜索页再读状态。
- **扫描降级进度**：由 `search_all_novels_page` 每次响应返回 `progress`，客户端顺序请求下一页直到 `has_more=false`；页面关闭/取消时停止发下一页请求（可选调用 `cancel_novel_search` 让节点提前释放会话）；节点会话 TTL 到时自动清理，不留下常驻全量结果。
- **错误语义**：节点 action 返回明确错误码/状态，客户端不要像当前 `safeRemoteSearch` 一样把所有异常吞成空结果（`lib/view_models/novel_library_viewmodel_actions.dart:451-465` 的问题）；应保留「查询失败」「索引构建中，已降级」「无命中」三种状态，便于界面提示和重试。
- **会话容量控制**：ScanSession 存查询、文件夹作用域、书库快照/游标与取消标记；限制最大并发会话数与 TTL（如 8–16 个、60s），清空书库/世代变化时统一失效；不把扫描状态放进跨用户全局单例长期增长。

### 5.4 移动端/节点资源差异

- **移动端（本机模式）**：索引可选；默认更保守的磁盘预算与并发（1 个构建 worker、1–2 个查询连接）；App 退后台暂停构建线程；远程模式下不构建本地索引。
- **节点（NAS/服务器）**：构建线程优先级低于导入/阅读请求或限制并行数，避免把 68k 导入拖慢；节点磁盘预算可配置；`--data-dir` 下所有索引文件随节点数据目录迁移/备份策略走；不要求 Flutter 初始化；
- **纯节点无 Flutter**：状态/构建/清空全部通过 Rust `novel_reader` + node handler 完成，`cargo build --release --bin slime_node` 必须通过。

---

## 6. 迁移、依赖、并发、失败恢复与测试

### 6.1 迁移路径与改动范围

建议分阶段，避免一次性切换：

1. **先更新 PRD / issue**：本次行为变化包括新增分页/状态接口、索引模式排序从 `match_count` 改为 `bm25`（或混合）、降级模式提示；按 AGENTS 需先订正 `docs/PRD/2026-12-18-书库管理-prd.md` 并建/复用 issue，再改代码。
2. **Rust 核心**：
   - 在 `rust/novel_reader` 新增 `search_index` 模块（或替换 `rust/novel_reader/src/search.rs:5-34` 的空 `SearchEngine`），实现 tokenizer/store/lifecycle/status；
   - 在 `novel_reader/Cargo.toml` 增加 `rusqlite 0.31 bundled`（与 workspace 现有版本一致，不新增第二个 SQLite 版本）；
   - 在 `api/mod.rs`、`folders.rs` 的核心变更函数加索引事件/失效钩子（只加在 Rust 共享层，不在 Dart 或 node handler 各写一份）：`clear_all_novels`、`add_novel_core`、`remove_novel_core`、`scan_novels_folder(_batched)`、文件签名变化处；标签/封面/标题/移动文件夹不加正文失效；
   - 提供统一 `search_novels_page(keyword, folder_id, cursor, limit)` + `get_search_index_status()` + `ensure/rebuild`；现有 `search_in_all_novels` / `search_in_all_novels_batched` 保留作兼容与降级内部实现，最终让本机/节点都走同一分页核心，避免双实现。
   - 逐本展开继续复用 `search_in_novel`，不另写片段逻辑。
3. **FFI / 生成代码**：
   - 新增 FRB 暴露，重新生成 `packages/slime_rust/lib/rust/` 与 `rust/src/frb_generated.rs`（遵守生成文件不手改）；校验 FRB 版本/守卫。
4. **节点 action**：
   - `rust/src/node_server/handlers.rs` 新增 action；`lib/core/services/node/node_actions.dart` 集中登记名称；`scripts/loadtest/action_catalog.json` 与契约测试同步；旧 `search_all_novels` 保留。
5. **客户端搜索页**：
   - `NodeSettingsService` 新增分页/状态方法（参考 `searchNodeNovels` `node_settings_service.dart:2316-2343`）；
   - `novel_library_viewmodel_actions.dart` 搜索流程改为分页聚合/按需加载 + 状态轮询/降级提示；使用页面/请求代数丢弃迟到响应；替换全局取消为 per-search/cursor 取消；
   - `library_search_screen.dart` 在 `initState` 查状态、构建/扫描时更新进度、`dispose` 停轮询；页面进入后台停止轮询；搜索结果显示 `mode=scan` 时的降级提示。
6. **旧数据/旧缓存**：
   - 不需要迁移旧索引（不存在）；`search_text.json` / `novel_book_cache` 可继续按原 key 使用；建议未来给 `search_text.json` 增加格式版本/校验，避免解析规则升级后复用旧文本（当前无版本：`api_search_cache.rs:197-229`、`book_disk_cache.rs:488-495`）。
   - 删除 `SearchEngine` 占位与不再需要的重复扫描入口（保留 fallback 实现所需的部分）；不要留下永久双写/双索引。

### 6.2 依赖与构建影响

- 现有锁定：`rusqlite 0.31.0`（`rust/Cargo.lock:3452-3457`）、`libsqlite3-sys 0.28.0`（`Cargo.lock:2189-2195`）、`bundled` 开启 FTS5（libsqlite3-sys `build.rs:127-129`），其 bundled SQLite 3.45.0 支持 FTS5 `contentless_delete=1`。
- `novel_reader` 当前没有 `rusqlite` 依赖（`rust/novel_reader/Cargo.toml:6-63`）；添加时复用 workspace 同版本与 feature，不引入 Tantivy/外部客户端 crate，不需要新系统库。
- 由于 ledger 等模块已在 Flutter 各端/节点链接 bundled SQLite，预计新增的二进制体积与编译影响有限；仍需在 Actions 的 `test`、`test-rust`、`build-*`、`build-headless-*` 上验证（`[推断]`，本次环境无 cargo/flutter，未运行）。
- 索引目录/文件操作使用 `std::fs` + SQLite；不要新增异步 runtime 嵌套或 `block_on`；构建放在后台线程/`spawn_blocking`，查询也可在阻塞线程池执行。

### 6.3 并发与锁

- **书库锁**：绝不在持有 `LIBRARY` 锁时解析文件或构建/查询索引；先快照所需 id/路径/元数据，释放锁后再做 IO。写回状态时校验 generation/revision。
- **SQLite 并发**：
  - 一个 generation 内只允许**一个写连接/写任务**；WAL 模式允许多个只读查询并发；设置 `busy_timeout`；
  - 查询使用只读连接（`open_flags=SQLITE_OPEN_READ_ONLY`），不阻塞写；写事务按小批次提交（如 100–200 本/批或 100ms），避免长事务阻塞读和无法取消；
  - 缓存数据库可用 `PRAGMA synchronous=NORMAL`（崩溃后可重建，不需要强持久性；元数据仍在 redb）；不把 cache 当权威。
- **构建切换**：在新 generation 临时目录构建，完成校验后原子 rename + manifest 原子替换；旧 reader 持有旧文件句柄可以继续完成当前查询，旧文件进入垃圾队列，待句柄释放/下次启动删除（Windows 上打开中的文件无法删除，必须延迟清理）。
- **取消**：用 generation/cancel token 按请求/任务隔离；不要复用当前进程级 `SEARCH_CANCELLED`（`api_search.rs:43-48`），否则节点多客户端会互相取消。
- **并发限流**：查询并发信号量、构建 worker 数、扫描分页单请求工作量均有上限；避免搜索/导入/索引同时把节点 CPU/IO 打满；移动端构建暂停/降低优先级。
- **结果一致性**：索引 generation 不可变；同一 generation 内分页稳定。若期间发生清空/重建/大幅变化导致 generation 变化，返回 `generation_stale`，客户端回到第一页并丢弃旧页，避免跨代拼接漏/重。dirty 集合变化不会改变已返回页的语义（新结果以新查询为准）。

### 6.4 失败恢复矩阵

| 故障 | 检测 | 行为 |
|---|---|---|
| 索引目录不存在/首次启动 | manifest 不存在 | `Missing`；不阻塞；首次搜索或 `ensure` 后台构建；搜索走 scan |
| manifest 损坏/字段缺失 | 解析失败/版本不符 | 不读旧索引；隔离并重建；当前搜索 scan |
| SQLite 文件损坏/不是数据库 | open/查询返回 `SQLITE_CORRUPT/NOTADB` | 当前请求同次回退 scan；标 `Failed`；后台隔离+重建；退避防抖 |
| 构建中途崩溃/强杀 | 启动时发现 `.tmp`/无新 manifest | 忽略并清理残留 `.tmp`；旧的 `Ready` generation 若仍有效继续用；否则 scan+按需重建 |
| 构建中清空书库 | generation 变化 | 构建任务看到取消/代数不符，丢弃 `.tmp`，绝不发布 |
| 磁盘空间不足 | 构建前准入 / 写入 `SQLITE_FULL` | 保留旧 generation（如有）；`.tmp` 清理；`Disabled{LowDisk}`/`Failed`；不反复重试；搜索 scan |
| 无写权限/目录只读 | 创建目录/文件失败 | 标记 `Failed/Disabled`，不阻塞导入/搜索；日志一次聚合错误；可提示用户 |
| 单本书文件缺失/解析失败 | 解析错误 | 跳过并计数；不打断整库构建/搜索；下次同步重试；不把该书标记为已索引干净（或记录失败集合避免假阴性） |
| 索引查询超时/缓慢 | 超时/信号量满 | 取消该查询并回退 scan（或返回可重试错误）；不影响其他查询 |
| 节点重启 | 进程启动 | 懒加载 manifest；状态可恢复 `Ready`；不阻塞启动；若正在构建则按 missing/failed 重新调度 |
| 移动端退后台/被杀 | 生命周期回调/进程结束 | 暂停构建；未提交 `.tmp` 丢弃；下次前台/搜索页按状态恢复 |

### 6.5 测试点

需在隔离临时 `--data-dir` / 临时媒体库根下执行，不碰生产数据；Rust 单测/集成测试 + Flutter widget/服务测试 + 节点契约测试 + 回归脚本：

1. **分词与查询语义单测**
   - 1 字、2 字、3 字、4 字、长串中文子串；大小写不敏感（ASCII）；全角/半角；数字/英文混合；空串、超长关键词；特殊字符/FTS5 保留词/引号/`*`/`AND`/`OR` 不注入且不报错；标点/换行/章节边界不跨边界误命中；HTML 标签去除后子串仍命中。
   - 与旧逐本 `search_in_text` 在固定 fixture 上结果集一致（关键词合法范围内）；rank 差异按 PRD 约定。
   - 切到 bigram 时：2+ 字正确、1 字回退行为/性能有测试；tokenizer_version 变更强制重建。
2. **索引生命周期单测/集成**
   - 冷启动 missing → `ensure` 构建 → ready；清空书库（包括构建中清空）→ generation 立即变化、旧构建不发布、旧查询不污染新状态；清空后重导同 id/不同内容。
   - 批量导入不等待索引；导入期间搜索返回 scan 模式结果正确；导入完成后索引自动追平。
   - 单本新增/修改（mtime/size 变化）/删除：ready 下 dirty 叠加不漏搜、不返回已删书；删除后再新增同 id；连续快速修改合并。
   - 标签、文件夹移动、封面、标题变化不触发重建；查询过滤/元数据立即反映新值；只改标签不增加 dirty。
   - 索引版本/分词版本不匹配 → 不读旧索引、自动重建；旧目录清理。
   - 损坏：截断/写垃圾字节 SQLite、坏 manifest、缺 meta、只读目录、磁盘满模拟（小容量临时目录/故障注入）→ 当前搜索仍走 scan 且有结果；退避重试有上限；重建成功恢复。
   - 构建失败后重试；清空/删除与构建并发；查询与构建并发（旧 generation 可读）。
   - 预算准入：超阈值状态 Disabled/scan；不写索引文件。
3. **节点契约与远程模式测试**
   - 新 action 入 `NodeActions` / `action_catalog.json` / 契约测试；旧 action 仍可用；旧节点不支持新 action 时客户端行为明确且不切本机。
   - 分页：limit clamp、cursor 编码非法/过期/generation 变化返回稳定错误；文件夹作用域过滤在分页前完成，页间无漏/重；扫描降级 cursor 多次请求结果完整且可取消/TTL 释放。
   - 状态：ready/building/failed/disabled/missing 上报 schema；`ensure` 幂等；不暴露本地路径/正文错误。
   - 客户端：只在搜索页打开且前台时轮询；dispose/退后台停表；迟到响应不覆盖新查询；`mode=scan` 提示与进度展示；不把失败吞成空结果。
   - 移动端本机/节点切换：远程模式不构建/不查本地索引（不静默回退本机）；`NodeSettingsService.resolveNodeSelection` 规则照旧。
   - 无头构建：`cargo build --release --bin slime_node` 与 CI `build-headless-*` 通过；全新空 `--data-dir` 冷启动不触发索引初始化错误。
4. **真规模/性能验证（隔离数据目录）**
   - 用真实脱敏 68k 书库（或 M 小节复制到临时目录）测量总正文大小、unigram/bigram 索引体积、构建总耗时（含解析）、冷/热查询 p50/p95、进程 RSS/句柄数、磁盘峰值、移动端真机耗时；根据结果决定 unigram 还是 bigram 默认及预算阈值。
   - 现有 `scripts/full_regression.sh` 对应小节（尤其 C 冷启动、N 小说导入、G 重新扫描等）回归；不得只跑单测不跑节点回归。

---

## 7. 实测、仓库既有记录与推断的边界

### 7.1 本次实际执行的验证

**环境：** Linux 沙箱，5 vCPU，9.8 GiB 内存，Python 3.13.5，SQLite 3.46.1（FTS5 可用，`contentless_delete=1` 可用）；**没有 `cargo`/`rustc`/`flutter`**，因此没有编译或运行仓库 Rust/Flutter 测试，也没有改代码。

**合成基准方法（临时脚本，位于 `/tmp`，不属于仓库）：**
- 68,000 本合成书，每本 1,200 个中文字符（从约 100 个常用字随机组合），共 81.6M 字符 / 233.46 MiB UTF-8；每 500 本注入一次 `"星辰大海"`。
- 每本一行写入 SQLite `content=''` FTS5 + `indexed_books` 映射表；trigram 使用内置 tokenizer；bigram/unigram 在 Python 中预切分空格串后用 `unicode61` 写入；写入后执行 FTS5 optimize。
- 查询 3 次预热 + 30 次计时，`LIMIT 5000`，无 `ORDER BY`；另测 bm25 排序 `LIMIT 50`；warm OS 页缓存；SQL 只返回 `novel_id`，不含查询分词、元数据拼装、网络、片段展开。
- 构建耗时只计「分词 + SQLite 插入/提交」，**不含**文件解析/EPUB 解压/HTML 清洗，也不含 optimize 时间（output 显示 optimize 后 DB 大小）。
- JSON 基线：把每本写成与 `search_text.json` 同形状的单章 JSON 文件（共 68,000 个、236.44 MiB），`os.listdir + open + json.loads` 全量扫描，每查询 3 次计时（warm cache）；不含读取原书解析。
- 字符分布是随机合成而非自然小说，索引压缩率/命中分布与真实语料会不同；**所有数字都不能直接当成真实书库承诺**。

**实测结果：**

| 指标 | trigram | bigram | unigram | JSON 扫描基线 |
|---|---:|---:|---:|---:|
| 构建耗时（插入+提交） | 113.88s | 45.25s | 11.49s | 写文件 18.75s |
| 索引/缓存磁盘体积 | 421.79 MiB（1.81×） | 311.00 MiB（1.33×） | 124.90 MiB（0.54×） | 236.44 MiB（1.01×） |
| 1 字 `"剑"` p50 | 0 行（`MATCH` 不支持） | 不支持（<2 字） | 5000 行（截断），1.98ms | 未测 |
| 2 字 `"星辰"` p50 | 0 行（`MATCH` 不支持） | 5000 行（截断），2.68ms | 5000 行（截断），21.86ms | 5866 行，14.13s |
| 3 字 `"星辰大"` p50 | 188 行，0.18ms | 188 行，0.47ms | 188 行，30.27ms | 188 行，11.28s |
| 4 字 `"星辰大海"` p50 | 136 行，0.17ms | 136 行，0.49ms | 136 行，36.42ms | 136 行，14.11s |
| bm25 分页 LIMIT 50（2/3/4 字） | 3 字 0.31ms（2 字不支持） | 2 字 6.03ms；3 字 1.03ms；4 字 0.92ms | 2 字 51.06ms（3/4 字未单独测） | — |

**额外 SQLite 探针（本次实测）：**
- `trigram` 对 `"长剑"`/`"星辰"`（2 字）`MATCH` 返回 0 行，`LIKE '%星辰%'` 返回正确行；3 字 `MATCH` 正常并支持 `highlight()`。
- `unicode61` 原始中文：`"他提起长剑，剑光如霜。星辰大海 修仙 逆天"` 中，只有空格分隔的 `"修仙"` 等能匹配，`"长剑"`/`"星辰"` 匹配不到；`fts5vocab` 显示整段连续中文成为一个 token。
- `contentless_delete=1` 建表、插入、按 rowid 删除后查询均正常；哨兵 token `zzsepzz` 能阻断跨标点 phrase 命中。

### 7.2 仓库既有记录（本次未重跑）

- `scripts/loadtest/README.md:94-99`：100k 合成短文本书库，冷/热 `search_all_novels` 基线全超时；预热后 `c=1` 约 11.7s，`c>=10` 超时。对应种子为 2–12 章、每章约一行的短文本（`scripts/loadtest/seed_100k.py:232-249`），**不是真实 68k 小说**，但说明现有按书扫描的复杂度不可接受。
- 仓库依赖版本/构建配置：`rust/Cargo.lock:2189-2195`、`3452-3457`；`libsqlite3-sys-0.28.0/build.rs:127-129` 与 `sqlite3.h` 显示 SQLite 3.45.0 + FTS5 编译宏；`rust/ledger_module/Cargo.toml:14` 已有 `rusqlite` bundled 用法。

### 7.3 明确属于推断/待验证的内容

- 真实 68k 书库的总正文大小、不同格式（TXT/EPUB）比例、自然中文的真实索引压缩比、需要多少磁盘。
- 真实解析 + 构建总耗时（可能远高于本次纯分词/SQLite 时间），尤其是 EPUB/网络盘/NAS 和移动端。
- 真实语料上 unigram 2 字查询在 bm25 排序、元数据过滤、片段展开和并发下的 p95/端到端延迟；是否需要切换到 bigram。
- Tantivy / 外部服务的真实性能/体积对比（本次未装依赖、未实测，不引用虚构数字）。
- SQLite WAL 并发、锁竞争、`rusqlite bundled` 在 Android/iOS/Windows/macOS 与无头节点的编译/二进制体积影响。
- 现有书库元数据的标签/文件夹筛选若放在 Rust 还是 Dart 聚合、前端分页交互（加载更多 vs 自动取页）的具体 UI 改动。
- 预算阈值（移动端/节点禁用索引的正文大小或磁盘余量）的具体数值，需要真机与真实书库测试后确定。
- 用户搜索行为分布（1 字、2 字、长词、包含标点的比例），会影响分词模式与降级触发频率。

---

## 8. 现有代码路径索引

| 主题 | 路径与行号 |
|---|---|
| 单本搜索/片段/出现次数 | `rust/novel_reader/src/api/api_search.rs:36-41`、`92-116`、`143-212` |
| 全库并行/分批扫描、排序、global cancel | `rust/novel_reader/src/api/api_search.rs:43-48`、`224-373` |
| 内存 LRU、磁盘 `search_text.json`、缓存 key、预取 | `rust/novel_reader/src/api/api_search_cache.rs:36-41`、`39-40`、`75-120`、`197-326` |
| 缓存根目录、30 分钟 TTL、清理、EPUB 重建保留 | `rust/novel_reader/src/book_disk_cache.rs:17-23`、`38-113`、`138-147`、`488-495` |
| 数据目录解析、redb 表、内存书库、revision | `rust/novel_reader/src/api/mod.rs:37-70`、`76-135`、`225-256`、`318-339` |
| 清空书库、扫描/批量导入 | `rust/novel_reader/src/api/mod.rs:537-570`、`645-661`、`1026-1118` |
| 单本新增/删除/移动文件夹 | `rust/novel_reader/src/api/folders.rs:19-64`、`67-106`、`109-133` |
| 标签/封面/标题/作者/ rename 元数据变更 | `rust/novel_reader/src/api/api_metadata.rs:79-91`、`114-126`、`130-202`、`206-220`、`237-266` |
| 未使用占位 SearchEngine | `rust/novel_reader/src/search.rs:5-34` |
| FFI 分批搜索 / 新增导入 / 清空 / 元数据 action | `rust/src/api/novel_reader.rs:166-169`、`187-190`、`509-529`、`670-677` |
| 节点 action：搜索、清空、删除、标签、扫描、导入 | `rust/src/node_server/handlers.rs:1371-1408`、`1803-1989` |
| 节点搜索 JSON/扫描阻塞函数、缓存模式参考 | `rust/src/node_server/novel_read.rs:105-142`、`220-255`、`303-357` |
| 节点 app data 路径与上传目录 | `rust/src/node_server/handlers.rs:3313-3334`、`3342-3344` |
| `slime_node --data-dir` 环境重定向 | `rust/src/bin/slime_node.rs:220-235`、`342-359` |
| 客户端搜索/进度/取消/远程调用 | `lib/view_models/novel_library_viewmodel_actions.dart:401-568` |
| 搜索结果展开章节片段 | `lib/pages/collection/library/library_search_screen.dart:95-143`、`496-522` |
| 节点 action 名称与超时 | `lib/core/services/node/node_actions.dart:241-261`、`lib/core/services/node/node_settings_service.dart:2316-2368` |
| rusqlite / SQLite 依赖版本与 FTS5 配置 | `rust/novel_reader/Cargo.toml:6-63`、`rust/ledger_module/Cargo.toml:14`、`rust/Cargo.lock:2189-2195`、`3452-3457`、`libsqlite3-sys-0.28.0/build.rs:127-129` |
| 现有 100k 压测记录与种子 | `scripts/loadtest/README.md:94-99`、`scripts/loadtest/seed_100k.py:232-249` |
| 现有文档/PRD 搜索硬约束 | `docs/novel_library.md:194-202`、`docs/PRD/2026-12-18-书库管理-prd.md:114-126`、`156-173` |
| 源目录不得写 `.SlimeWorks` 的回归约定 | `docs/dev-environment.md:117-124` |
| 抗熵增/文件规模/全量回归规则 | `AGENTS.md`（文件规模、节点硬性规则、`scripts/full_regression.sh`） |
