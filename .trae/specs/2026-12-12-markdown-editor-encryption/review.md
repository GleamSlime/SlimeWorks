# Markdown 第二轮实现复审记录（2026-12-12）

## 已执行验证

- Dart：45 项 Markdown/节点契约测试通过（模型、服务分块、编解码、VM、Widget、密码框、附件名、渲染器、action 契约）。
- Rust：`cargo test -p markdown_module --lib -- --test-threads=1` 23/23 通过；`cargo check --bin slime_node` 通过。
- 真实节点 HTTP：全新数据目录启动 `slime_node`，24 项检查通过：
  - 15,320,947 字节 PNG、PDF、ZIP 分块上传/下载 SHA-256 一致；
  - 错误密码、锁定正文拒绝、正确解锁、递归解密、重新加密与后代继承；
  - 磁盘扫描未发现正文秘密或原始附件片段；
  - 重启后密钥清空，正确密码可重新解锁。
- 节点行为回归：`bash scripts/full_regression.sh` 为 102 通过、0 失败、3 跳过（未指定的 App/全量测试）。
- 依赖：指定 Flutter 3.50.1 下 `PUB_HOSTED_URL=https://pub.dev flutter pub get --enforce-lockfile` 通过；lock 中无镜像 hosted URL。

## 独立复审发现与处理

1. 大附件/图片分块下载中途切换节点，可能拼接两个节点数据。
   - 修复：上传、文件下载、图片下载均绑定开始时 generation/node；发送下一块前校验；abort 显式发回原节点。
   - 上传与文件下载绑定包含于 `09f0d4b0`；图片下载补充绑定提交为 `fd8b3523`。
2. 未完成上传会话数量无上限，可能耗尽 inode/磁盘。
   - 修复：全局 128、单文档 8 个活动会话上限；abort 释放名额；新增 Rust 测试。
   - 包含于 `09f0d4b0`。
3. 富文本自定义图片 Builder 排在默认 Builder 后，导致绕过节点鉴权请求 `assets/...`。
   - 修复：自定义 Builder 前置；新增图片后继续输入 Widget 测试。
   - 包含于 `09f0d4b0`。
4. `MarkdownException.from` 对已有异常重新解析 `toString()`，丢失稳定错误码。
   - 修复：已有异常原样返回；新增 locked/wrong_password 测试。
   - 包含于 `09f0d4b0`。
5. SuperEditor 默认删除线输出 `~x~`，代码块多空行。
   - 修复：GFM `~~x~~`，保留代码语言并去除多余尾部空行；raw block 不参与规范化。
   - 包含于 `09f0d4b0`。
6. 无扩展名链接文字会导致 PDF/ZIP 保存/分享时无类型。
   - 修复：仅在文件名无扩展名时继承真实 ref 扩展名；提交 `02b1b895`。
7. 剪贴板图片仍走旧整段 Base64 action，形成第二套上传契约。
   - 修复：临时文件 + 统一分块上传；提交 `7f945b7c`。

未发现高危路径穿越、跨文档附件读取、密码/块绑定或移动继承问题。

## 未验证/限制（不得视为通过）

- macOS 真 App 未启动：本机 Runner/SlimeWidgets 自动签名要求开发证书，手动签名又要求 provisioning profile；未修改工程签名。
- iPhone 16 模拟器未完成：先遇 AMap CocoaPods 依赖解析，临时移除地图后又遇 GitHub 无法克隆 `hyperoslo/Cache`；已还原临时地图、Podfile、pubspec 与锁文件改动。
- 因此“真实 macOS/iOS 点击、中文 IME、键盘 inset、系统文件选择器、桌面/iPhone 截图与视觉评分”未获本轮真 App 证据。Widget 测试覆盖了中文 IME 输入、模式循环、390px 工具栏换行和图片后继续编辑。
- 上传进度目前有忙碌文案与回调，未实现百分比和取消按钮。
- 规格要求的跨 vault 双密钥移动已有 Rust 测试；未做真实多节点/多进程和超大文件长稳测试。

## 提交

- `09f0d4b0` feat(markdown): 富文本编辑、通用附件与文件夹加密
- `7f945b7c` refactor(markdown): 剪贴板图片复用分块上传会话
- `02b1b895` fix(markdown): 无扩展名附件链接保留真实文件类型
- `fd8b3523` fix(markdown): 图片分块加载绑定原节点会话

最终 Actions 结论以最新 `fd8b3523` 对应 run 为准。
