# AI 开发工具与 UI 实测规范

## Dart / Flutter MCP

- 仓库提供 `.mcp.json`（Dart/Flutter 官方 MCP Server，`dart mcp-server` 统一入口，含分析/测试/hot reload 等工具），并开启 `flutter_app_lifecycle`、`run_tests`。
- 本地 `dart` 命令必须解析到与 `.dart_tool/version` 一致的 SDK，版本和环境选择详见 `docs/dev-environment.md`。

## 模拟器与真机 UI 实测

- 需要模拟器或真机 UI 实测时，用 `list_devices` 选择设备，通过 `launch_app` 指定 `test_driver/app.dart` 启动。
- `test_driver/app.dart` 只注册 Flutter Driver 并调用正式 `main()`；不要把 Driver 扩展加进正式入口。
- 连接后先用 `widget_inspector` 读取真实 widget 树，再用 `flutter_driver_command` 点击、输入、滚动、等待或截图；禁止凭空猜测选择器。
- 固定回归仍写入 `integration_test/`；MCP 实时操作不能替代可重复测试。
- 可能写入业务数据时必须先隔离数据目录，避免污染用户数据或开发环境。
