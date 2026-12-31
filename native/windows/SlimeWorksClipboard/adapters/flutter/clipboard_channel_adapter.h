// SlimeWorks 剪切板 MethodChannel 适配器（Windows Runner 侧）
//
// 用途：把 native/windows/SlimeWorksClipboard 的 C ABI 桥接到 Dart 侧既有契约
//   MethodChannel('slime_works/clipboard')
//     - isClipboardBridgeAvailable() -> bool
//     - readClipboardChange({ sinceChangeCount }) -> Map
//     - writeClipboardText({ text }) -> int?
//     - writeClipboardImage({ bytesBase64, mime }) -> int?
// 对应 Dart 实现：lib/core/services/clipboard_platform_bridge.dart（MethodChannelClipboardBridge）
// 与 lib/core/services/clipboard_realtime_coordinator.dart。
//
// 接线方式（不在本次交付中改动 windows/runner，需后续由 runner 维护者接入）：
//   1) 把本目录（native/windows/SlimeWorksClipboard/adapters/flutter）下的
//      clipboard_channel_adapter.h/.cpp 复制或加入 windows/runner 的 add_executable 源列表；
//   2) 链接 SlimeWorksClipboard.lib（build_x64.bat 同时在 out\x64 生成导入库），
//      并把 SlimeWorksClipboard.dll 放到可执行文件同目录（安装器/打包脚本负责拷贝）；
//      或定义 SW_CLIPBOARD_STATIC 后直接编译 ../src/*.cpp 并加 /I ../include；
//   3) 在 FlutterWindow::OnCreate() 中 RegisterPlugins(...) 之后调用：
//        clipboard_channel_ = std::make_unique<ClipboardChannelAdapter>(
//            flutter_controller_->engine()->messenger());
//      并在 FlutterWindow::OnDestroy() 中先 clipboard_channel_.reset() 再释放 controller；
//   4) 在 windows/runner/flutter_window.h 中加入成员声明与前向声明。
// 注意：本适配器文件未在 Windows/Flutter 环境中编译验证（编写环境为 macOS）。
#pragma once

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>

#include <memory>

class ClipboardChannelAdapter {
 public:
  explicit ClipboardChannelAdapter(flutter::BinaryMessenger* messenger);
  ~ClipboardChannelAdapter();

  ClipboardChannelAdapter(const ClipboardChannelAdapter&) = delete;
  ClipboardChannelAdapter& operator=(const ClipboardChannelAdapter&) = delete;

 private:
  void HandleMethodCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
};
