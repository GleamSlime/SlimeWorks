# 输入法与跨端加密剪切板

> 需求 PRD：[2026-12-31-跨平台中文输入法与统一联想键盘-prd.md](PRD/2026-12-31-跨平台中文输入法与统一联想键盘-prd.md)
> 关联 Issue：主入口 #196；子 issue #197–#208。

## 模块职责

| 层 | 位置 | 职责 |
|------|------|------|
| 输入法领域模块 | `rust/ime_module/` | 词库清单与安全路径解析（`manifest.rs`）、个人词频 SQLite（时间衰减 + 上下文 + `event_id`/`batch_id` 去重 + 变更游标，`storage.rs`）、统一排序公式与本地/节点候选去重合并（`ranking.rs`）、`ime_*` JSON 分发（`api.rs`） |
| 剪切板领域模块 | `rust/clipboard_module/` | HKDF-SHA256 派生 + AES-256-GCM 端到端加解密（`crypto.rs`）、密文 blob + SQLite 历史/去重/墓碑/游标/保留策略（`storage.rs`）、`clipboard_*` JSON 分发（`api.rs`） |
| 节点接入 | `rust/src/node_server/handlers.rs` · `download_routes.rs` · `mod.rs` · `router.rs` | `ime_*` / `clipboard_*` 前缀委托与惰性初始化；`/node/ime/dict` 与 `/node/clipboard/blob` 鉴权下载（GET/HEAD、单段 Range、ETag/SHA-256 头） |
| 主应用服务 | `lib/core/services/ime_service.dart` · `clipboard_service.dart` · `lib/core/utils/clipboard_crypto.dart` | 本机回环与远程节点共用同一 action 契约；节点能力探测、词频同步/管理、剪切板历史与加解密、保留策略 |
| 主应用界面 | `lib/pages/settings/components/ime_settings_tab.dart` · `lib/pages/clipboard/clipboard_history_screen.dart` | 「设置 → 其他设置 → 输入法」配置页；剪切板历史页（浏览/解密预览/删除/清空） |
| 共享配置契约 | `lib/core/services/ime/ime_shared_contract.dart` | `ime_config.json` 版本化非敏感共享配置（复用 widget App Group 名，只存 `auth_ref` 不存凭据）；schema 版本与字段校验 |

## 节点 action 契约

### 输入法（`ime_module::api::dispatch`）

- `ime_dictionary_manifest`：`{platform, arch, schema, client_version, tier?}` → `{supported, ready, version, tier, sha256, size_bytes, min_client_version, schemas, download_path}`。未发布词库时 `ready=false`、`version="0.0.0"`。
- `ime_predict`：`{preedit, context_prev_text?, limit, ...}` → `{candidates: [{text, score, source, user_freq, badge_count, comment, last_used_at}], server_ts}`。节点不做拼音解码，只返回个人词频/上下文命中候选。
- `ime_report_selection`：`{batch_id, events: [...]}` → `{accepted, duplicates}`；仅接受中文选词，`batch_id`/`event_id` 双层幂等。
- `ime_sync_user_model`：`{since_cursor, limit?}` → `{cursor, entries, has_more}`；删除写墓碑随游标同步。
- `ime_user_dict_manage`：`op = list | delete | clear | pin | stats | ranking_get | ranking_set`。

### 剪切板（`clipboard_module::api::dispatch`）

- `clipboard_push`：`{event_id, item: {item_id, kind, mime, size, sha256, nonce, created_at, device_id, ciphertext_base64}}` → `{accepted, duplicate, cursor}`。密文长度必须等于明文 + 16 字节 GCM tag；明文上限文本 256KB / 图片 10MB。
- `clipboard_list`：`{since_cursor, limit?}` → `{cursor, entries, has_more}`（含删除墓碑与 `blob_path`，绝不含明文）。
- `clipboard_delete` / `clipboard_clear`：写墓碑、删除密文并推进游标。
- `clipboard_get_config` / `clipboard_set_config`：保留策略默认 100 条 / 7 天，可调范围 1–5000 条 / 1–365 天。

未知动作返回 `ime_unknown_action` / `clipboard_unknown_action`，供旧节点能力探测；旧节点不做静默回退。

### 下载路由（GET/HEAD，必须带 `X-SW-Auth` 头，不入 query 鉴权白名单）

- `/node/ime/dict?tier=full|lite&version=<ver>`：按清单解析并校验 SHA-256 后返回词库包，支持单段 Range 与 HEAD。
- `/node/clipboard/blob?item_id=<id>`：返回密文 blob；`ETag`/`X-Content-SHA256` 为明文 SHA-256，`Content-Length`/Range 按密文长度，附 `X-Clipboard-Kind/Mime/Nonce/Size/Device` 头（值做 CRLF/控制字符过滤）。
- 路径与输入校验：词库文件名白名单 + `canonicalize` 目录边界；剪切板 `item_id` 白名单，杜绝穿越。

## 数据与加密约定

- 节点数据目录：`<app_data>/ime/ime_user.db`、`<app_data>/ime/dict/`、`<app_data>/clipboard/clipboard.db`、`<app_data>/clipboard/blobs/`。
- 剪切板密钥：`HKDF-SHA256(ikm=节点授权码明文, salt="slimeworks-clipboard-v1", info="clipboard-e2e-aes-256-gcm", len=32)`；AAD = `"slimeworks-clipboard-v1|<item_id>|<kind>"`；节点不持有密钥。
- 黄金向量（Rust 与 Dart 测试共同固化）：`derive_key("slimeworks-test-secret") = 9890cf45c375b3b7cfb2a1f665046b38444301618c095e7f848ff0001f265136`。

## 当前落地状态与未完成项

已落地并在本机验证：纯 Rust 两个领域模块、节点 action 与下载路由、主应用输入法设置页 / 剪切板历史页 / 服务层、Dart/Rust 单元与契约测试。

未落地（按 PRD 属于 M2/M3 原生壳与真机验收，保留在 #196 子 issue 跟踪）：
- macOS IMK、Windows TSF（x64/x86）、iOS Keyboard Extension 原生壳与 `librime` / `librime-predict` 桥接、词库打包与皮肤/吉祥物自绘 UI；
- 系统剪切板监听、桌面实时写入与 iOS 键盘工具栏剪切板入口；
- 共享快照 `ime_config.json` 的原生 App Group 写入与输入法进程读取；
- 三端真机内存、签名、安装脚本与全量回归验收。
