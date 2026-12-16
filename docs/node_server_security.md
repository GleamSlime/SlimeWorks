# 节点服务（Node Server）安全加固方案

> 状态：**设计文档 + 已落地记录**。§6（授权码）与 §7（归档上传）已实施；
> 2026-12-03 的安全扫描把 §1 表里大部分「现状」变成了「已修」，逐条见 §8。
> §1 是编写时的现状快照，部分条目已随后续改动失效（监听默认值、上传端点、鉴权、证书安装命令行）。
> 阅读时以当前代码为准，本文只保留方案与取舍说明。

---

## 1. 现状事实（已核对代码）

| 项 | 现状 | 位置 |
|----|------|------|
| 监听地址 | `slime_node` 与 `NodeServerConfig::default` 默认 `127.0.0.1`；回环与对外监听都必须配置授权码，否则启动被拒 | `rust/src/bin/slime_node.rs`、`rust/src/node_server/mod.rs` |
| 服务端实现 | 手写 raw TCP HTTP/1.1 服务器，线程模型为「一连接一线程」，上限 30 | `rust/src/node_server/mod.rs:83`、`:660`、`:680` |
| 鉴权 | 已落地共享授权码：请求头 `X-SW-Auth`；仅图片/视频/字幕 GET 允许 `?sw_auth=`（写 API 不接受 query 鉴权）。回环节点也必须鉴权，未配置授权码一律 fail-closed | `rust/src/node_server/mod.rs` `is_authorized` |
| CORS | **已全部关闭**：任何路由都不再发送 `Access-Control-Allow-Origin: *`；Origin 缺失/`null`/畸形、Host 缺失/畸形、scheme+host+port 不一致均 fail-closed | `mod.rs` `request_source_allowed` |
| 本地文件读取 | **已收口**：`GET /node/media` 支持条目 ID 或 canonical 路径 + 媒体/字幕类型与大小限制；`read_roots` 只含显式媒体库根、节点数据目录、小说中转目录 | `rust/src/node_server/path_guard.rs`、`media_handler.rs` |
| 凭据回显 | `GET /manga/token` 仍返回 PC 侧 Manga 登录态，但已和其余路由共用同一道授权门（未配授权码的节点等于仍开放） | `rust/src/node_server/mod.rs` `is_authorized` → `("/GET", "/manga/token")` |
| 写操作 | `POST /node/call` 按 `action` 分发到各模块（含删除、导入、重命名等写路径） | `rust/src/node_server/mod.rs:171` → `handlers::dispatch_action` |
| 日志面 | **已纳入鉴权**：401 在路由分发之前返回，`/sentry/*` 不再有独立免鉴权通道 | `mod.rs` 授权门在 `handle_connection` 内、body 之前 |
| 请求体读取 | **已加上限**：`MAX_BODY_BYTES = 8 MiB`，超限在 `vec![0u8; content_length]` **之前**回 413；上传/归档走独立流式通道 | `mod.rs` `MAX_BODY_BYTES`、`upload_handler.rs` |
| 上传 | `POST /node/upload` 已实现流式落盘：临时 `.part` 独占命名 + 原子占位，同名文件不会互相覆盖；归档上传见 §7 | `rust/src/node_server/upload_handler.rs` |
| TLS | 明文 HTTP；移动端通过 HTTP 中转 PC 节点 | 同上 |
| 证书校验关闭 | **已收窄**：`manga_module` 分流路径只放宽主机名匹配（`danger_accept_invalid_hostnames`），固定 IP 路径改用系统根证书全量校验；`power_stats` 去掉该开关（地址写死 http，留着只给将来的 https 重定向开后门） | `rust/manga_module/src/client.rs`、`rust/power_stats/src/client.rs` |
| iOS ATS | `NSAllowsArbitraryLoads` 开启，允许任意 http 明文 | `ios/Runner/Info.plist:87` |
| 根证书安装 | 已改为直接 `sudo` argv 调用，密码经 stdin 传入，不再拼 shell 串 | `rust/capture_proxy/src/cert.rs` |
| `.env` | 被列进 `pubspec.yaml` assets 随包分发；**内容仅含窗口尺寸与 ffmpeg/ffprobe 下载 URL（含 `FFPROBE_*_SHA256` 固定值，默认留空），无凭据**，且已 gitignore | `pubspec.yaml:139`、`.gitignore:50` |
| CI 密钥 | PGYER key 走 `${{ secrets.* }}`，且**不再进 argv**：落临时文件后用 `curl -F "uKey=<.pgyer_ukey"` 读值，用完删除 | `.github/workflows/release.yml:1381-1388` |

> 说明：`.env` 与 PGYER 两项经复核**不构成凭据泄露**，属于低优先级的打包/进程可见性卫生问题，
> 之前审计中的「密钥泄露」表述需要按本表修正。

---

## 2. 风险与影响（局域网内、无鉴权的前提下）

1. **同网段任意设备可读取本机任意文件**：`/node/media?path=/Users/x/.ssh/id_rsa` 只要路径可猜/可遍历即可读取，
   不受媒体库范围限制。这是本项目最实质的一条。
2. **任意模块写操作**：`/node/call` 可调用注册过的 action，包含删除集合/删除事件/导入等，等价于
   「局域网内任何人拿到你媒体库的读写权」。
3. **凭据外带**：`/manga/token` 让任意局域网设备取走 Manga 登录态并冒用账号。
4. **浏览器侧间接利用**：所有响应带 `Access-Control-Allow-Origin: *`，浏览器里的任意网页既能**发出**这些请求，
   也能**读到响应内容**（不限于「简单请求」，预检也被允许）。用户访问恶意网页时，§2 的 1/2/3 可被远程网页驱动完成。
5. **无界内存分配**：`Content-Length` 由客户端声明且无上限，服务端先 `vec![0u8; content_length]` 再读体，
   一个声明超大长度的 POST 就能把 PC 端连接线程打到 OOM（10 秒读超时救不了已经完成的分配）。
   属于可用性风险；吞吐/并发侧的性能问题已单独处理（见 §5）。

---

## 3. 加固方案（分四层，可独立启用）

### L1 收敛监听面（改动最小，收益最大）

- 默认 `127.0.0.1`；对外服务改为显式开关，且开关只提供两种模式：
  「仅指定网段」或「需要配对」。UI 上不允许「全网卡 + 无鉴权」这一组合。
- 端口配置项增加校验：禁止 80/443/53 等；启动前打印实际 `host:port` 与暴露级别。
- 验收：`lsof -nP -iTCP -sTCP:LISTEN` 在默认配置下只出现 `127.0.0.1`；
  开启「仅 192.168.1.0/24」后外部网段连接被拒。

### L2 配对 + 请求签名（跨端协议变更，需要移动端与 PC 端同时升级）

- **配对**：PC 端「添加设备」生成一次性配对码（8 位、60 秒有效、只能成功兑换一次），
  移动端输入后换发长期 `device_token`（随机 32 字节）与设备名，PC 端保存 token 哈希（不落明文）。
- **签名**：每个请求带 `X-SW-Device`、`X-SW-Timestamp`、`X-SW-Nonce`、`X-SW-Signature`，
  签名 = `HMAC-SHA256(device_token, METHOD \n PATH \n QUERY \n SHA256(BODY) \n TIMESTAMP \n NONCE)`。
  服务端校验时间窗 ±120s，nonce 在窗口内去重（有界 LRU，避免重放）。
- **降级路径**：仅对 `/health`、`/manga/ping` 保留免鉴权（探活用），其余一律 401。
- **撤权**：PC 端设备列表支持吊销，吊销即从 redb 删除 token 哈希；移动端下次请求失败并提示重新配对。
- 验收：新增集成测试覆盖 缺头/错签/过期时间戳/重放 nonce/已吊销设备 五种用例，全部 401。

### L3 资源范围最小化（防「任意文件」与「凭据外带」）

- **路径白名单**：`/node/media`、缩略图批处理、`/node/call` 中所有带 `path` 的 action，
  统一经过一个 `resolve_within_allowed_roots(path)`：
  `canonicalize()` 解析符号链接 → 必须 `starts_with` 于「已注册媒体根目录 + 应用数据目录 + 缩略图 tmp 目录」
  三者之一，否则拒绝。禁止把用户传入的绝对路径直接 `File::open`。
- **禁止目录穿越**：拒绝含 `..` 分段与 NUL；对 URL 解码后再判断（当前解码点见 `mod.rs:200`、`:320`、`:615`）。
- **`/manga/token` 重做**：改为 `POST /manga/relay` 内部使用，节点服务永不明文回吐 token；
  移动端只发业务请求，PC 侧代签代发（该能力现已存在：`/manga/api`、`/manga/img`）。
- **能力开关**：`/sentry/*`、`/aliyun/*`、`/node/call` 的写类 action 各自受节点设置里的独立开关控制，
  默认只开「读媒体」。
- **请求体上限**：解析头部后先判断 `content_length > MAX_BODY` 就直接回 413，再分配缓冲；
  上限按 action 区分（JSON 调用 1-4MB，未来的上传另行放大），并把 `unwrap_or(0)` 的静默降级改成显式 400。
- **收紧 CORS**：`Access-Control-Allow-Origin` 从 `*` 改为按已配对设备/显式白名单回源，缺省不回 CORS 头。
- 验收：`/node/media?path=/etc/passwd`、`?path=../../..%2fetc/passwd`、含 NUL 的参数均 403；
  媒体库内的合法路径与缩略图路径行为不变。

### L4 传输与依赖卫生（可选，成本较高）

- **TLS**：内网自签 + 客户端 pin（移动端保存 PC 指纹）比「随便找个 CA」更安全，但会带来证书轮换与
  配对流程复杂化。建议仅在跨不可信网络（异地/组网工具）时启用；纯家庭内网可停留在 L1-L3。
- **ATS 收紧**：完成 TLS 后把 `ios/Runner/Info.plist:87` 的 `NSAllowsArbitraryLoads` 改为按域名例外
  （`NSAppTransportSecurity` → `NSExceptionDomains` 仅允许局域网节点），而不是全局放开。
- **`danger_accept_invalid_certs(true)`**：`manga_module`（自签/中转链路）与 `power_stats`（cnyiot 证书链不完整）
  改为「内置根证书/中间证书 + 正常校验」，或至少按域名精确例外，避免全局关闭校验。
- **sudo 安装根证书**：`capture_proxy/src/cert.rs:283` 改为 `Command::new(sudo).args([...])` 传参、
  密码走 `sudo -S` 的 stdin 而非拼进 shell 字符串，消除引号注入面；或改用 macOS `security` 的用户级钥匙串
  避免提权。
- **CI**：`_api_key` 改用 `curl --form _api_key="<${PGYER_API_KEY}"`（`<` 读文件）或临时 netrc，避免 `ps` 可见；
  `.env` 从 `pubspec.yaml` assets 中移除（当前无凭据，属卫生项）。

---

## 4. 建议落地顺序

1. L1（半天，无协议变更）→ 立刻消除「默认全网卡」暴露。
2. L3 的路径白名单与 `/manga/token` 重做（1 天，无协议变更）→ 消除 §2 中最实的 1、3 两条。
3. L2 配对 + 签名（2-3 天，含移动端改造与兼容窗口）→ 之后才谈「可以给同事/另一台设备开外网访问」。
4. L3 能力开关（0.5 天）。
5. L4 按需排期，不与前三项绑定。

兼容窗口建议：L2 上线后保留 1 个大版本的「免鉴权局域网模式」开关，并在 UI 上标红提示风险，
避免移动端旧版本直接不可用；到期后移除。

---

## 5. 与性能改动的边界（本分支已完成，避免混淆）

以下属于本轮**性能**修复，不代表安全问题已解决：

- `node_server` runtime 由 `worker_threads(2)` 提升到按 CPU 自适应并解除与 30 连接上限的冲突；
  ffmpeg/文件读/`Condvar::wait` 等阻塞工作移入 `spawn_blocking`。
- Range 解析的 u64 下溢修复 + 正则预编译（`media_handler.rs`）。
- redb 批量单事务导入、缩略图并发生成与常见位图跳过 ffmpeg、音乐扫描目录索引、
  game_library N+1 与 WAL、`reqwest::Client` 复用。

安全侧的实质问题（**任何能连到该端口、并且过了授权码的人 = 你的媒体库读 + 大部分模块写**）
已经按 §8 逐条收口：来源校验、fail-closed CORS、路径白名单、请求体上限、授权码校验（见 §6）都已落地。
剩下的「拿到授权码之后能干什么」仍受 §7 的残留风险与 §3 L2（配对 + 签名）约束。

---

## 6. 已落地：节点授权码（L2 的简化版）

L2 的完整配对/签名尚未实现，先落了成本最低的一档：**共享授权码**。

- **生成/存储**：`NodeSettingsService` 在首次加载时用 `Random.secure()` 生成 16 位十六进制授权码
  （形如 `ABCD-1234-...`，分 4 段），值存**系统钥匙串**（`SecureStore`，键 `node_local_auth_code`）；
  旧版本写在 SharedPreferences 的明文值在首次读取时搬进钥匙串并删掉明文键。设置页开启本机节点后
  展示该码，复制按钮写入剪切板，重置按钮换发新码并重建监听。钥匙串不可用时只是本次不持久化，
  **不回退成明文**。
- **传输形态**：明文只在生成/复制时出现。运行时发送与存储的都是它的 sha256 摘要：
  Rust `NodeServerConfig` 只保留 `auth_code_hash`（`rust/src/node_server/mod.rs`），
  启动日志只打印"是否启用校验"，不落摘要。摘要必须与 Dart 侧 `NodeSettingsService.authCodeDigest`
  一致，`test/node_auth_code_test.dart` 用 sha256 标准向量钉住这一点。
- **请求头**：`X-SW-Auth: <sha256(授权码)>`，由 Dio 拦截器 `_NodeAuthInterceptor` 按请求 URL 匹配节点后注入，
  覆盖 `/node/call`、`/node/upload` 与连通性探测。
- **媒体 URL 例外**：图片/视频 URL 会直接交给 `Image.network` 与播放器，拿不到自定义请求头，
  因此 `/node/media` 额外接受同一份摘要以 `?sw_auth=<hex>` 提供（`AUTH_QUERY_PARAM`）。
  摘要出现在 URL 里意味着它会进入访问日志/代理日志，属已知取舍；
  若要收紧，需要把媒体取回改走带请求头的 Dio 缓存层。
- **放行面**：`/health` 与 `OPTIONS` 预检保持免鉴权——客户端要靠 `/health` 区分"节点不在线"和
  "授权码不对"，否则只能报"不可达"。
- **校验位置**：401 在读取请求体之前返回，未授权请求的 body 不进内存，顺带堵掉
  超大 `Content-Length` 打爆节点内存这条最省事的打法（L3 的请求体上限也已单独落地，见 §8）。
- **兼容**：授权码为空 = 不校验，旧部署与未配置的节点行为不变；401 在 UI 上显示为
  「授权码错误，请核对节点授权码」，且不触发熔断（节点是在线的）。

仍不解决的问题：摘要即凭据（拿到码即等同拿到库），无设备维度、无重放保护、无 TLS，
明文 HTTP 下抓取包仍可复用该摘要。要按 §3 L2 升级为配对 + HMAC 签名。

---

## 7. 已落地：归档上传端点 `POST /node/upload/archive`

给「在远程文件夹内拖入本地目录」用的传输通道（`rust/src/node_server/upload_handler.rs`）。

- **协议**：请求体是 zip 的**原始字节流**（非 multipart），`?dest=<绝对路径>`；
  节点用 `io::copy` 流式写入 `std::env::temp_dir()/sw_upload_<millis>.zip`，收满后调
  `extract_module::extractor::extract_archive` 解压到 `dest`，最后无论成败删除临时 zip。
  这样大目录不会像通用 body 路径那样 `vec![0u8; content_length]` 全量进内存。
- **配额**：`MAX_UPLOAD_BYTES = 8 GiB`，超出返回 413；实收字节与 `Content-Length` 不符按 400 处理并清理。
- **鉴权**：与普通路由同一道门——401 在读体之前返回，没有授权码连不上上传。
- **落点校验**：`validate_dest` 只接受非空、无 NUL、**绝对路径**且**当前已存在**的目录，
  节点不会因为一个请求就在磁盘上凭空建目录树。正常客户端的 `dest` 来自节点自己回传的
  `resolve_folder_upload_target`（库内集合的磁盘父目录）或节点目录浏览器，路径不出节点。
- **解压穿越**：zip 条目走 `enclosed_name()`，`../` 与绝对路径条目被丢弃；
  客户端打包侧 `zip_directory_to_tmp` 也拒绝含分隔符/`..` 的 `entry_root`（有测试钉住）。

残留风险（本轮按约定只记录不改码）：

1. `dest` 仍是**调用方给的绝对路径**：拿到授权码 = 能往节点机器上任意已存在目录写文件，
   没有"只能写进媒体库根目录之下"的白名单（对应 §3 L3）。
2. 落点存在性检查与写入之间仍有 TOCTOU 窗口；单文件上传已用原子占位避免覆盖，
   解压路径现在也会跳过已存在的同名文件（单文件压缩包改名为 `stem (2)`），不再静默覆盖。
3. 只有单次体积上限，没有按节点/按天的存储配额，也没有速率限制。
4. 请求体按嗅探出的格式分派（zip/7z/tar…），非 zip 格式的穿越防护依赖各 crate 的默认行为。

---

## 8. 2026-12-03 安全扫描：已落地的代码侧修复

按 AGENTS.md 的安全底线全仓逐条审计后动手的部分（提交在 `main` 上，短 sha 供回读）：

| 项 | 改动 | sha |
|----|------|-----|
| CI 密钥不进 argv | PGYER `uKey`/`_api_key` 落临时文件后用 `curl -F "k=<file"` 读值，用完删除；`.env` 模板不再放任何凭据 | `39095e4` |
| 节点来源校验 + fail-closed | `request_source_allowed`（Origin↔Host 同源、回环监听只认回环 Host，挡 DNS rebinding）、`allows_browser_cors` 默认不发 ACAO、通用 body `MAX_BODY_BYTES=8MiB` 且卡在分配之前 | `b48d9af` |
| 读取/落点白名单 | 新增 `rust/src/node_server/path_guard.rs`：`read_roots()`（库目录+数据目录+小说中转，**不含**系统临时目录）与 `upload_dest_roots()`（不含数据目录），媒体读取与上传落点全部走 `resolve_within`（canonicalize 解符号链接） | `654954a` |
| PowerShell 注入 | 游戏目录扫描与 ffprobe 下载不再把外部值拼进 `-Command` 串 | `f0b8785` |
| 凭据进钥匙串 | 节点授权码 / 各口令 / AK-SK / API Key 改走 `SecureStore`，旧 prefs 明文首次读取时搬迁并删键；钥匙串失败=本次不持久化，**不写明文兜底** | `a6a9a17` |
| 更新链路完整性 | `slime_node` 自更新：下载 host 白名单 + `digest` 缺失即拒装；`module_manager` 去掉相对 CWD 搜动态库，只认 `SLIME_DEV_MODULE_DIR` 绝对路径；模块下载 `validate_download_url`（https，或 http+环回） | `5c87844` |
| TLS 例外按主机 | `manga_module` 分流路径 `danger_accept_invalid_certs` → `danger_accept_invalid_hostnames`，固定 IP 路径改 `with_native_roots()` 全量校验（删掉手写的不校验 verifier）；`power_stats` 去掉该开关 + 表号字符白名单 | `21888d9` |
| 授权码传递形态 | 无头节点切换不再把授权码放 argv（同机任意进程 `ps` 可见），改 `SLIME_NODE_AUTH` 环境变量；无授权码时只监听 `127.0.0.1` | `6c52c67` |
| 互传与取图收敛 | 互传未设码不再被当成「可猜的秘密」：陌生设备与「信任但没带正确码」一律人工确认，接入码进钥匙串；`/manga/img` 的 `file_server` 只认 CDN 白名单，`path` 的 `..` 段不再抬出 `/static`；`comicId` 过白名单才允许拼落盘目录 | `44a6e75` |

### 残余风险（本轮按约定只记录，不改码）

1. **模块/ffmpeg 下载无 sha256 固定**：`initialize_ffmpeg`、`download_capture_proxy_module` 的 digest 要进
   FFI 参数就得重跑 `flutter_rust_bridge_codegen`（整份 `lib/src/rust/` 重生成）。现状是「强制 https +
   体积门槛」；Dart 侧 ffprobe 下载可用 `FFPROBE_MACOS_SHA256` / `FFPROBE_WINDOWS_SHA256` 固定摘要，
   这两个键和下载地址一样只能由构建期 `--dart-define` / `--dart-define-from-file` 注入
   （`.env` 已不是 Flutter 资源，运行期读不到），留空则只在日志打印摘要、不在下载阶段拒绝。
2. **节点目录浏览器不设白名单**：`list_directories` / `create_directory` 按产品需求可浏览全盘，拿到授权码
   即可枚举节点文件系统（读取仍受 `read_roots` 限制）。
3. **`/manga/token` 仍明文回吐登录态**：已过授权门，但拿码即拿 token；按 §3 L3 应改成 PC 代签代发。
4. **归档上传 dest 的 TOCTOU**：存在性检查与写入之间仍可被本机其他进程换目录。
5. **跨端协议项未做**（需要移动端与 PC 端同时升级，本轮只出设计）：§3 L2 的一次性配对码 + 设备 token +
   HMAC 请求签名、§3 L4 的内网自签 TLS + 客户端 pin、iOS ATS 按域名收紧。

---

## 9. Markdown 备份秘密写入与长任务（2026-12-14）

`markdown_backup_set_secret` 与 `markdown_backup_clear_secret` 可以写入或删除 SMTP、
Vault 等备份凭据。节点只接受以下两类来源：

1. 已建立 TCP 连接的对端地址是回环地址（`127.0.0.0/8`、`::1`），默认允许；
2. 其他来源只有管理员**显式**配置 `trusted_tls_termination=true` 才允许。

配置方式：

```bash
slime_node --trusted-tls-termination
# 或
SLIME_NODE_TRUSTED_TLS_TERMINATION=1 slime_node
```

JSON 配置文件：

```json
{
  "trusted_tls_termination": true
}
```

该开关默认 `false`，也可用 `--no-trusted-tls-termination` 或环境变量 `0` 关闭。
它表示管理员确认节点位于受控 TLS 反向代理之后，而不是“请求看起来是 HTTPS”。
节点**绝不**根据 `X-Forwarded-Proto`、`Forwarded` 等客户端可伪造请求头自动开启；
代理应覆盖而非透传这些头，并限制谁能直接连接节点端口。普通远程 HTTP 调用上述
两个 action 会稳定返回 `markdown_backup_insecure_transport`，且不会进入 Markdown
初始化或参数处理。策略在原生 TCP 与 hyper 共享的 action 分发入口执行，不能只靠
Dart 客户端拦截。

`markdown_backup_run` 与 `markdown_backup_test_smtp` 可能执行压缩、分卷、上传和
SMTP 投递，节点在阻塞线程池运行；远程 Dart 客户端对这两个 action 使用 30 秒发送
超时和 30 分钟接收超时。`markdown_backup_set_secret` 的 `value` 在 Dart 与节点
结构化日志的共同边界均固定为 `***`，仅保留 `kind`、`vault_id` 等排障元数据。

---

## 10. 2026-12-16 节点安全加固

- **来源校验 fail-closed**：`Origin: null`、畸形 Origin、缺 Host/畸形 Host、`HTTP/1.1` 缺 Host、重复 Host/Origin 一律拒绝；带 Origin 时比较完整 scheme + host + port（scheme 由 `trusted_tls_termination` 决定）。`/sentry/*`、`/api/*/store|envelope` 的 `Access-Control-Allow-Origin: *` 全部移除。
- **回环也鉴权**：`slime_node` 与 `start_node_server*` 在回环/对外监听下都要求授权码；`is_authorized` 在未配置授权码时对受保护路由返回拒绝。Flutter 本机节点始终生成并携带 `X-SW-Auth`，原生客户端不发 Origin，正常本机/远程节点调用不受影响。
- **显式媒体库根**：配置来源为 `--media-root`（可重复）/ JSON `media_roots` / `SLIME_NODE_MEDIA_ROOTS` / 管理 action `set_media_library_roots`。导入、扫描、上传落点、压缩目录与媒体读取都只能落在这些根内；禁止 `/`、家目录及系统关键目录；移除 `collection_roots()` 通用放行父目录的规则。
- **旧数据迁移**：未配置任何显式根时，自动把已导入集合目录自身（绝不加父目录）作为兼容库根；既有媒体库仍可读取/重扫/导入到原目录。需要保留“集合兄弟目录上传”的用户把上层媒体库目录显式配置为根即可。
- **上传落点兼容**：`resolve_folder_upload_target` 不再返回越界的集合父目录；不合法时返回过滤后的候选或显式媒体库根。
- **绕过路径修复**：小说读取/搜索/样本/导入/扫描与封面读取统一走 canonical 路径、非符号链接与扩展名/体积校验；波形 action 校验音视频类型并拒绝符号链接，ffmpeg 输入与 `.SlimeWorks/waveform` 缓存逐层拒绝软链、写前校验 canonical 目录；压缩新增/修改目录限制在媒体库根内、禁止远程 `compression_init`，永久删源/改名前重新校验源与成品都在压缩根内且不是软链；媒体/小说扫描器均 `follow_links(false)`，删除条目与清理缓存前重新 canonical 校验并拒绝符号链接。
- **兼容性变化**：无授权码的旧本机/无头部署必须补授权码；未配置媒体库根的新节点需先配置 `--media-root` / `media_roots` / `SLIME_NODE_MEDIA_ROOTS` 才能导入新目录；`/logs` 外壳仍免鉴权，其余受保护路由需要授权。

