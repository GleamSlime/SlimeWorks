import 'dart:io';
import 'package:slime_works/core/provider/screen_chrome.dart';
import 'package:slime_works/core/provider/screen_provider.dart';
import 'package:slime_works/core/utils/breakpoints.dart';

class DesktopScreenProviderImpl extends DesktopScreenProvider {
  final List<ScreenChromeEntry> _chromeStack = <ScreenChromeEntry>[];

  @override
  void setWidth(double w) {
    width.value = w;
    // 桌面端也遵循手机档断点：窗口拖到手机比例时应切移动布局，
    // 而不是像旧实现那样只要平台是 macOS/Windows 就永远认成桌面。
    final bool narrow = isPhoneWidth(w);
    final bool mobilePlatform = Platform.isAndroid || Platform.isIOS;
    isDesktopObs.value = !mobilePlatform && !narrow;
    isMobileObs.value = mobilePlatform || narrow;
  }

  @override
  void setHeight(double h) {
    height.value = h;
  }

  @override
  void setTitle(String t) {
    title.value = t;
  }

  @override
  void setScreenChrome(ScreenChromeData chrome, {Object? owner}) {
    final ScreenChromeEntry entry = ScreenChromeEntry(
      owner: owner,
      data: chrome,
    );

    if (owner == null) {
      _chromeStack
        ..clear()
        ..add(entry);
      screenChrome.value = entry;
      mobileImmersiveMode.value = false;
      return;
    }

    final int existingIndex = _chromeStack.indexWhere(
      (item) => identical(item.owner, owner),
    );
    if (existingIndex >= 0) {
      _chromeStack[existingIndex] = entry;
    } else {
      _chromeStack.add(entry);
      mobileImmersiveMode.value = false;
    }

    screenChrome.value = _chromeStack.isEmpty
        ? const ScreenChromeEntry.empty()
        : _chromeStack.last;
  }

  @override
  void clearScreenChrome({Object? owner}) {
    if (owner == null) {
      _chromeStack.clear();
      screenChrome.value = const ScreenChromeEntry.empty();
      mobileImmersiveMode.value = false;
      return;
    }

    _chromeStack.removeWhere((entry) => identical(entry.owner, owner));
    screenChrome.value = _chromeStack.isEmpty
        ? const ScreenChromeEntry.empty()
        : _chromeStack.last;
    mobileImmersiveMode.value = false;
  }

  @override
  void setMobileImmersiveMode(bool isImmersive) {
    mobileImmersiveMode.value = isImmersive;
  }
}
