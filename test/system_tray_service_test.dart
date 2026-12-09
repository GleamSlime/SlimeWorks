import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/services/system_tray_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('托盘图标按系统外观和桌面平台选择资源', () {
    expect(
      trayIconAssetForBrightness(Brightness.dark, windows: false),
      'assets/image/tray/tray_icon_dark.png',
    );
    expect(
      trayIconAssetForBrightness(Brightness.light, windows: false),
      'assets/image/tray/tray_icon.png',
    );
    expect(
      trayIconAssetForBrightness(Brightness.dark, windows: true),
      'assets/image/tray/tray_icon_dark.ico',
    );
    expect(
      trayIconAssetForBrightness(Brightness.light, windows: true),
      'assets/image/tray/tray_icon.ico',
    );
  });

  test('明暗托盘资源均已打包且是有效 PNG', () async {
    for (final path in [
      'assets/image/tray/tray_icon.png',
      'assets/image/tray/tray_icon_dark.png',
    ]) {
      final data = await rootBundle.load(path);
      final bytes = data.buffer.asUint8List();
      expect(bytes, isNotEmpty, reason: path);
      expect(bytes.sublist(0, 8), <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
    }
  });
}
