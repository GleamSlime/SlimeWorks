import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:get/get.dart';

import 'package:slime_works/core/provider/screen_chrome.dart';
import 'package:slime_works/core/utils/breakpoints.dart';

bool isDesktop = Platform.isWindows || Platform.isLinux || Platform.isMacOS;
bool isMobile = Platform.isAndroid || Platform.isIOS;

abstract class DesktopScreenProvider {
  /// 最小宽度
  double minWidth = 360;

  /// 最小高度
  double minHeight = 480;

  /// 窗口尺寸
  Rx<Size> get size => Rx<Size>(
    Size(
      double.parse(dotenv.env['APP_SIZE_WIDTH'] ?? "1520"),
      double.parse(dotenv.env['APP_SIZE_HEIGHT'] ?? "855"),
    ),
  );

  /// 窗口标题
  RxString title = (dotenv.env['APP_NAME'] ?? "").obs;

  /// 页面级顶部栏配置
  Rx<ScreenChromeEntry> screenChrome = const ScreenChromeEntry.empty().obs;

  /// 移动端沉浸模式
  RxBool mobileImmersiveMode = false.obs;

  /// 侧边栏展开比例
  RxDouble sidebarExpandScale = 1.0.obs;

  /// 窗口宽度
  RxDouble width = double.parse(dotenv.env['APP_SIZE_WIDTH'] ?? "1520").obs;

  /// 窗口高度
  RxDouble height = double.parse(dotenv.env['APP_SIZE_HEIGHT'] ?? "855").obs;

  /// 是否为桌面端
  RxBool get isDesktop => isDesktopObs;
  final RxBool isDesktopObs =
      (!isPhoneWidth(double.parse(dotenv.env['APP_SIZE_WIDTH'] ?? "1520")) &&
              !Platform.isAndroid &&
              !Platform.isIOS)
          .obs;

  /// 是否为移动端
  RxBool get isMobile => isMobileObs;
  final RxBool isMobileObs =
      (isPhoneWidth(double.parse(dotenv.env['APP_SIZE_WIDTH'] ?? "1520")) ||
              Platform.isAndroid ||
              Platform.isIOS)
          .obs;

  /// 全局背景图路径（详情页设置，空字符串表示无背景）
  RxString globalBackgroundPath = ''.obs;

  /// 桌面端沉浸模式（隐藏侧边栏和顶部栏）
  RxBool desktopImmersiveMode = false.obs;

  /// Windows 的系统背景材质（Mica/压克力）是否真的挂上了。
  ///
  /// 侧栏的半透明以它为准：材质没挂上时半透明只会压在一片黑上。做成 Rx 是为了
  /// 让主题预览页能当场换材质、当场看到侧栏跟着变。macOS 不走这一项，那边由
  /// MainFlutterWindow 直接挂振动层，见 WindowGlass。
  RxBool windowsBackdropActive = false.obs;

  /// Windows「实时半透明」抓帧磨砂是否正在运行（见 LiveFrost）。
  ///
  /// 系统材质在这台 26200 上不渲染，磨砂改由应用自绘：开着它时窗口底必须留
  /// 透明给磨砂帧，关掉则退回不透明 Dart 底色。
  RxBool liveFrostActive = false.obs;

  /// 设置窗口宽度
  void setWidth(double w);

  /// 设置窗口高度
  void setHeight(double h);

  /// 设置窗口标题
  void setTitle(String t);

  /// 设置页面级顶部栏配置
  void setScreenChrome(ScreenChromeData chrome, {Object? owner});

  /// 清空页面级顶部栏配置
  void clearScreenChrome({Object? owner});

  /// 设置移动端沉浸模式
  void setMobileImmersiveMode(bool isImmersive);
}
