import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'system_notification_service.dart';

/// flutter_local_notifications 的唯一适配点；业务不直接依赖插件类型。
class PluginSystemNotificationSender implements SystemNotificationSender {
  PluginSystemNotificationSender([FlutterLocalNotificationsPlugin? plugin])
    : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  final FlutterLocalNotificationsPlugin _plugin;
  ValueChanged<String?>? _onTap;

  @override
  Future<void> initialize({required ValueChanged<String?> onTap}) async {
    _onTap = onTap;
    const darwin = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );
    const windows = WindowsInitializationSettings(
      appName: 'SlimeWorks',
      // 固定 AUMID/GUID：升级后仍归属同一应用，不能随运行实例变化。
      appUserModelId: 'com.gleamslime.slimeworks',
      guid: '7b6d1b34-1f6d-4e28-9d62-9b73f0b1e5a8',
      groupName: 'SlimeWorks',
    );
    const settings = InitializationSettings(
      iOS: darwin,
      macOS: darwin,
      windows: windows,
    );
    await _plugin.initialize(
      settings: settings,
      onDidReceiveNotificationResponse: (response) =>
          _onTap?.call(response.payload),
    );
  }

  @override
  Future<String?> launchRoute() async {
    final details = await _plugin.getNotificationAppLaunchDetails();
    if (details?.didNotificationLaunchApp != true) return null;
    return details?.notificationResponse?.payload;
  }

  @override
  Future<bool> requestPermission() async {
    final ios = _plugin
        .resolvePlatformSpecificImplementation<
          IOSFlutterLocalNotificationsPlugin
        >();
    if (ios != null) {
      return await ios.requestPermissions(
            alert: true,
            badge: false,
            sound: true,
          ) ??
          false;
    }
    final macos = _plugin
        .resolvePlatformSpecificImplementation<
          MacOSFlutterLocalNotificationsPlugin
        >();
    if (macos != null) {
      return await macos.requestPermissions(
            alert: true,
            badge: false,
            sound: true,
          ) ??
          false;
    }
    // Windows Toast 由系统按应用设置管理，没有运行时权限弹窗。
    return true;
  }

  @override
  Future<void> show(SystemNotificationRequest request) async {
    final darwin = DarwinNotificationDetails(
      presentAlert: true,
      presentBanner: true,
      presentSound: !request.silent,
      interruptionLevel: request.category == SystemNotificationCategory.security
          ? InterruptionLevel.timeSensitive
          : InterruptionLevel.active,
    );
    final windows = WindowsNotificationDetails(
      duration:
          request.category == SystemNotificationCategory.security ||
              request.category == SystemNotificationCategory.taskFailure
          ? WindowsNotificationDuration.long
          : WindowsNotificationDuration.short,
      audio: request.silent ? WindowsNotificationAudio.silent() : null,
    );
    await _plugin.show(
      id: request.id,
      title: request.title,
      body: request.body,
      notificationDetails: NotificationDetails(
        iOS: darwin,
        macOS: darwin,
        windows: windows,
      ),
      payload: request.route,
    );
  }
}
