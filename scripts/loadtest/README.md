# SlimeWorks 节点全功能只读压测

本目录提供可重复运行的 `slime_node` 压测工具链：隔离 seed、全部只读 node action 压测、Markdown/JSON 报告与前后对比。压测只针对**无头节点远程接口**，不修改生产数据，不新增生产后门。

## 1. 可压测性与生产隔离

- `slime_node` 可独立启动（`--data-dir`、`--config`、`--port`），通过 `POST /node/call`（`X-SW-Auth: sha256(auth)`）与只读 HTTP `GET` 路由提供能力；模块按首访懒初始化，数据全部落在 `--data-dir` 指向的隔离目录。
- **硬性隔离**：
  - 所有压测/seed 数据必须位于带 `.slime-loadtest-isolation` 标记的临时隔离根；仓库根、用户主目录、`/tmp` 外的生产目录、系统目录一律拒绝。
  - `seed_100k.py` 显式要求 `--isolation-root`，`loadtest_node.py` 显式要求 `--data-dir` 与 `--config`，并在启动前按 `isolation.py` 校验 data-dir、config、媒体库根归属；压测前后对真实生产配置/目录做快照对比。
  - 任何 seed/压测/清理步骤都不读写生产配置、生产数据库和真实媒体库根。清理只允许对带隔离标记的临时根执行。
- 鉴权、CORS、路径穿越与符号链接限制保持原样，压测不做任何放宽。

## 2. 数据规模与 seed 内容

`seed_100k.py` 生成隔离文件并由 `rust/examples/loadtest_seed.rs` 通过各模块公开 API/存储接口写入：

| 模块 | 代表性数据 |
| --- | --- |
| 小说库 | 100,000 条完整元数据书籍（标题/作者/标签/简介/章节数/封面复用/文件夹/更新时间）、文件夹、章节数缓存、40 本书阅读时长、3 条批注、2 个 AI 任务（成功/暂停）、40 个示例封面复用小图 |
| 媒体集合 | 20 个集合 × 6 张图片（复用 8 张 PNG）、多级媒体文件夹、智能文件夹、条目标签、音视频波形样本 |
| 压缩 | 1 个目录、36 个终态任务（完成/跳过/失败/取消/待处理），其中 3 个待删除确认；无 queued/running，避免压测期间真的转码 |
| Markdown | 2 级文件夹、6 篇文档、1 张图片、1 个分块上传附件 |
| 账本 | 2 个账户、1 个自定义分类、180 条流水 + 1 条待确认邮件流水、收信规则、规则口令引用、2 封邮件、收信日志 |
| 音乐 | 歌单、10 首本地 WAV 曲目（不足时补远程曲目）、收藏、播放记录、均衡器预设、CUE 文件 |
| 自动化/设置 | 电力统计 180 条采样 + `node_config.json`；米家 1 台设备 + 180 条采样 + `node_config.json`；阿里云只读默认配置 |
| 日志 | 160 条 Sentry 事件；120 条设备调试日志 |
| 游戏库 | 12 个游戏、1 个分类、12 条游玩会话与进度、收藏；仅桌面端 FFI，无节点 action，不纳入远程压测 |

媒体根、data-dir、config 均在隔离目录内，封面复用少量真实小图避免 100k 张图片占满磁盘。

## 3. Action 枚举与只读/破坏性分类

`action_catalog.json` 枚举并分类了当前仓库的全部节点 action：

- 来源：`lib/core/services/node/node_actions.dart`、`rust/src/node_server/handlers.rs`、`novel_details.rs`、`compression_module`、`markdown_module`（含 v2/backup）、`location_module`。
- 结果：共 **253** 个 action，其中 **101** 个只读 action，**92** 个只读 action 已纳入标准压测（新增 `search_all_novels_page` → `novel_search_page`、`get_novel_search_index_status` → `novel_search_index_status`），另有 **7** 个只读 HTTP GET 路由（健康检查、封面/媒体、Sentry 只读路由）；**152** 个写/破坏性动作（删除、上传、改配置、重启、清理、会话控制、构建搜索侧车索引等）禁止在标准压测中调用。
- 9 个只读 action 未覆盖及原因：
  - `location_get_capabilities`、`location_list_devices`、`location_get_session`、`location_list_sessions`、`location_history_list`：虚拟定位依赖本机 go-ios/pymobiledevice3/真实 iOS 设备或定位会话，无设备环境只能返回空状态，单独列为环境依赖未覆盖。
  - `location_search_places`、`location_reverse_geocode`：依赖外部高德网络与密钥。
  - `ledger_check_rule`：需要连接外部邮箱服务器，离线环境不可重复压测。
  - `list_recent_novels`：最近阅读只读聚合接口，当前压测未单独设置端点。
- `ensure_novel_search_index` 会写派生索引缓存，标记为非只读，只在隔离环境的 `--search-index-benchmark` 基准模式显式调用，标准只读压测不调用。
- 破坏性动作清单与逐 action 原因见 `action_catalog.json`；`tests/test_actions.py` 会解析仓库源码校验无遗漏，并保证压测接口只包含只读 action。

## 4. 压测方法

```bash
# 1) 生成隔离数据（生产保护校验内置）
python3 scripts/loadtest/seed_100k.py \
  --isolation-root /tmp/slime-loadtest-all \
  --seed-bin rust/target/release/examples/loadtest_seed

# 2) 运行全部只读接口，warmup + 并发 1/10/50/100
python3 scripts/loadtest/loadtest_node.py \
  --data-dir /tmp/slime-loadtest-all/data \
  --config /tmp/slime-loadtest-all/node.json \
  --bin rust/target/release/slime_node \
  --label baseline-all \
  --report-dir loadtest-reports

# 3) 修复后复跑并生成对比
python3 scripts/loadtest/loadtest_node.py ... --label fixed-all --compare-json loadtest-reports/baseline-all.json

# 4) 70k 书库搜索侧车索引基准（独立模式：先缺失/构建中降级采样，再强制构建并测冷/热查询）
python3 scripts/loadtest/seed_100k.py \
  --isolation-root /tmp/slime-loadtest-search-70k \
  --count 70000 \
  --seed-bin rust/target/release/examples/loadtest_seed
python3 scripts/loadtest/loadtest_node.py \
  --data-dir /tmp/slime-loadtest-search-70k/data \
  --config /tmp/slime-loadtest-search-70k/node.json \
  --bin rust/target/release/slime_node \
  --search-index-benchmark \
  --cold-samples 5 --hot-samples 20 \
  --label search-index-70k \
  --report-dir loadtest-reports

# 5) 清理隔离根（只允许带隔离标记的临时目录）
python3 scripts/loadtest/cleanup_isolation.py --isolation-root /tmp/slime-loadtest-all
```

搜索索引基准模式口径：
- **口径**：冷查询 = 重启 `slime_node` 进程后的首个 `search_all_novels_page` HTTP 请求（含首次打开索引/书库）；热查询 = 同一进程预热 2 次后连续 `hot-samples` 次请求的客户端耗时（同时记录服务端 `took_ms`）。1–3 字查询词 `剑`（1 字，7,000 本）、`星`（1 字，全书 70,000 本，章节标题含“星海”）、`星辰`（2 字，2,800 本）、`星辰大`（3 字，560 本）。
- **命中率与真实命中**：期望命中数由 `seed_100k.py` 确定性注入词频写入 `seed-state.json` 的 `search_expectations`；索引返回 `total` 必须与期望一致，并抽样读取每页前 30 个命中项的原始 TXT 确认关键词确实存在（统计 `verified_hit_ratio` 与假命中数）。
- **降级统计**：分别采样索引缺失（`index_missing`）、`ensure_novel_search_index(force=true)` 构建中（`index_building`）与就绪后不可索引关键词（`剑，` → `keyword_not_indexable`），并统计就绪后全部实测请求的意外降级次数（通过标准为 0）。
- **索引体积与构建耗时**：构建耗时 = 调用 `ensure_novel_search_index(force=true)` 到轮询状态变 `ready` 的墙钟时间；体积取隔离 `data-dir` 下 `.SlimeWorks/novel_search/gen-XXXXXXXX/index.sqlite` 字节数。
- **生产隔离**：与标准压测共用隔离校验与前后生产目录快照对比；基准模式只操作隔离临时目录。

- 指标：每接口每并发级别输出 P50/P95/P99、RPS、错误率、平均响应字节数；报告落盘为 Markdown + JSON。
- 保留 100k 书库场景：`novel_list`、`novel_detail`、`novel_search`、`novel_search_page`（分页搜索，索引缺失时每次只扫 200 本不超时）、`novel_search_index_status`、`novel_folders`、`novel_folder_cover`、`chapter_counts`；二级接口默认 2 秒，核心书库接口 3–4 秒（`novel_search_page` 20 秒超时），仍覆盖全部四档并发。
- 预热：书库文件夹封面、音视频波形缓存只做缓存生成，不纳入计时；每个接口先 warmup，超时/空数据会在正式压测前报错。
- 只读保证：不调用删除、上传、改配置、重启、清理、压缩任务执行等动作；`compression` 目录预置终态任务避免调度器转码。

## 5. 低风险瓶颈修复

（见下节对比表；改动仅涉及共享读路径缓存，不改变鉴权、CORS、路径/符号链接限制与响应契约。）

1. `compression_get_capabilities`：原实现每次调用都拉起 ffmpeg/ffprobe 子进程探测编码器；改为按 `(ffmpeg 路径, ffprobe 路径, 回收站支持状态)` 缓存探测结果，初始化状态与并发数仍实时读取。
2. `compute_chapter_counts`：原实现每批请求都在书库锁内扫描 10 万条元数据判断缺失章节数；新增“全量已覆盖”快速路径缓存，以书库结构版本号 + `chapter_counts.json` 元数据签名失效；有任何缺失、书库变更或计数文件更新时仍走原扫描逻辑。
3. `recommend_novels`：推荐缓存只缓存排序结果，但每次请求仍遍历 10 万本书找最近阅读种子；新增按书库 revision 失效的最近阅读种子/签名缓存（容量固定 1 条），revision 变化时仍重新扫描并重算排序。

## 6. 前后对比

同一隔离数据集、同一脚本、并发 1/10/50/100，报告见本地 `loadtest-reports/`（未提交仓库）：

| 接口 | 并发 | 基线 P95(ms) | 修复后 P95(ms) | 基线 RPS | 修复后 RPS | 错误率(前→后) |
|---|---:|---:|---:|---:|---:|---:|
| compression_capabilities | 1 | 455.94 | 0.61 | 2.4 | 2181.2 | 0% → 0% |
| compression_capabilities | 100 | 9655.04 | 41.41 | 10.4 | 3913.3 | 0% → 0% |
| chapter_counts | 1 | 20.05 | 0.58 | 63.5 | 2328.3 | 0% → 0% |
| chapter_counts | 100 | 1561.61 | 42.45 | 66.1 | 3934.0 | 0% → 0% |
| novel_recommend | 1 | 13.67 | 0.57 | 104.9 | 2169.0 | 0% → 0% |
| novel_recommend | 100 | 1343.38 | 39.01 | 118.4 | 3487.1 | 0% → 0% |

- 全部 98 个只读接口在四档并发下产出 392 条指标的逐行对比见 `fixed-all.md/json` 的 `comparison` 字段；除上述修复接口无性能回退，其余接口响应字节数不变。
- `novel_search`（旧全量搜索接口）在未构建侧车索引或旧节点上仍为重度瓶颈：基线冷缓存下所有并发均 20s 超时；修复后仅因前次基线把磁盘搜索缓存焐热，c=1 以 11.7s 成功，c≥10 仍超时。搜索侧车索引与分页接口见第 6.1 节。

### 6.1 70k 搜索侧车索引基准（实测）

环境：Linux x86_64（5 核，~9.8 GiB），release `slime_node`；隔离数据 `seed_100k.py --count 70000`；命令 `loadtest_node.py --search-index-benchmark --cold-samples 5 --hot-samples 20 --label search-index-70k`，报告落在本地 `loadtest-reports/search-index-70k.json/.md`（未提交仓库）。

- 构建：`ensure_novel_search_index(force=true)` → `ready` 墙钟 **85,035.6 ms**，入库 70,000 本（与数据集一致，dirty=0），索引文件 `gen-00000001/index.sqlite` **46,696.0 KB（47,816,704 bytes）**。
- 降级（实测）：缺失 `index_missing` 扫描 1,235.048 ms；构建中 `index_building` 扫描 119.604 ms；就绪后含标点 `剑，` 按预期 `keyword_not_indexable` 降级 89.323 ms；就绪后 100 次实测请求全部走索引（命中率 100.00%，意外降级 0）；总观测降级请求 3 次（均为预期场景）。
- 命中对账（实测）：返回 `total` 与 seed 期望完全一致（剑 7,000、星 70,000、星辰 2,800、星辰大 560）；每词抽样前 30 本原始 TXT 全部真实命中（120/120，假命中 0）。
- 冷/热延迟（客户端耗时，冷=重启节点后首查，热=预热 2 次后连续 20 次）：

| 查询词 | 字数 | 命中 | 冷 p50(ms) | 冷 p95(ms) | 热 p50(ms) | 热 p95(ms) |
|---|---:|---:|---:|---:|---:|---:|
| 剑 | 1 | 7,000 | 1,074.149 | 1,161.327 | 120.666 | 137.048 |
| 星 | 1 | 70,000 | 1,154.866 | 1,274.130 | 256.555 | 264.288 |
| 星辰 | 2 | 2,800 | 1,049.773 | 1,098.979 | 92.843 | 103.906 |
| 星辰大 | 3 | 560 | 1,019.021 | 1,039.861 | 64.970 | 77.744 |

- 标准只读端点冒烟（同一索引就绪数据，`--only novel_search_page,novel_search_index_status --concurrency 1`）：`novel_search_page` 108 请求 p95 34.931 ms、错误率 0；`novel_search_index_status` 1,200 请求 p95 0.612 ms、错误率 0。
- 未验证：100k 规模、macOS/Windows/移动端与高并发混合写入；Linux 下冷启动未清 OS 页缓存。
- `debug_devices` / `debug_events` / `debug_export` 在 c=100 时存在瞬时 `503` / `connection_reset`（总错误率约 17%–35%），属于节点 128 连接上限在高并发短连接下的容量现象；其余接口四档并发错误率为 0%。

## 7. 剩余风险与未覆盖清单

- 全库内容搜索：已新增 FTS5 侧车索引与 `search_all_novels_page` 分页接口（70k 实测见 6.1）；但旧 `search_all_novels` 在索引未构建/存在 dirty/旧节点时仍会逐本扫描，冷缓存高并发下依然是最重接口；扫描降级每请求上限 200 本，大书库高并发的降级态性能未单独压测。
- `system_metrics` 依赖系统信息采集；响应较大且存在全局锁竞争风险，当前保持现有实现。
- 压测为单机回环（127.0.0.1）环境，不代表真实网络 RTT、TLS、移动端弱网场景。
- 未覆盖项：游戏库（非节点 action，仅桌面 FFI）；虚拟定位 5 个本地只读 action（缺真实 iOS 设备/会话）；高德搜索/逆地理 2 个 action（外部网络+密钥）；`ledger_check_rule`（外部邮箱）；所有写/破坏性 action（按要求禁止）。
