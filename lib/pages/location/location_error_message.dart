import 'package:slime_works/core/services/location/location_service.dart';

/// 未连接设备、未安装组件等用户可自行恢复的状态，不应按程序故障上报。
bool isRecoverableLocationError(Object error) {
  final raw = error.toString();
  final code = error is LocationException ? error.code : '';
  final text = '$code $raw';
  const expectedCodes = <String>{
    'TARGET_DEVICE_NOT_FOUND',
    'DEVICE_NOT_FOUND',
    'WIRELESS_TOOL_NOT_INSTALLED',
    'WIRELESS_TOOL_VERSION_UNSUPPORTED',
    'DEVICE_TOOLS_NOT_INSTALLED',
    'IOS_TOOL_NOT_INSTALLED',
    'DEVICE_NOT_PAIRED',
    'DEVELOPER_MODE_REQUIRED',
  };
  return expectedCodes.any(text.contains);
}

/// 将节点稳定错误码转换为控制端操作指引；原始诊断细节不直接展示给用户。
String locationErrorMessage(Object error) {
  final raw = error.toString().replaceFirst('LocationException: ', '');
  final code = error is LocationException ? error.code : '';
  bool hasCode(String value) => code == value || raw.contains(value);
  if (hasCode('WIRELESS_TOOL_NOT_INSTALLED')) {
    return '节点尚未安装无线定位组件。请由管理员自行安装 pymobiledevice3（>= 11.76.0），确认其在节点 PATH 中，或设置 SLIME_PYMOBILEDEVICE3 为 CLI 绝对路径后重启节点。应用不会自动安装该组件。';
  }
  if (hasCode('WIRELESS_TOOL_VERSION_UNSUPPORTED')) {
    return '节点的 pymobiledevice3 版本过旧，请由管理员升级到 11.76.0 或更新版本后重试。';
  }
  if (hasCode('WIRELESS_CLEAR_FAILED')) {
    return '无线还原失败。请确认手机已解锁、与节点处于同一 Wi-Fi，然后重试；也可以重启 iPhone 清除模拟位置。';
  }
  if (hasCode('DEVICE_TOOLS_NOT_INSTALLED')) {
    return '节点尚未安装设备工具：USB 可安装 go-ios 组件；Wi-Fi 需由节点管理员自行安装 pymobiledevice3（>= 11.76.0），并配置 PATH 或 SLIME_PYMOBILEDEVICE3。应用不会自动下载无线组件。';
  }
  if (hasCode('IOS_TOOL_NOT_INSTALLED')) {
    return '节点尚未安装 iOS 设备组件，请先点击“安装组件”。';
  }
  if (hasCode('TARGET_DEVICE_NOT_FOUND') || hasCode('DEVICE_NOT_FOUND')) {
    return '没有检测到已连接的 iPhone。请确认 USB 连接、解锁并信任节点电脑，然后重新检测。';
  }
  if (hasCode('DEVELOPER_MODE_REQUIRED')) {
    return '请在 iPhone 的“隐私与安全性”中开启开发者模式，并按提示重启。';
  }
  if (hasCode('DEVICE_NOT_PAIRED')) {
    return '设备尚未配对或未信任。请在设备 1 上解锁 iPhone 并完成“信任此电脑”。';
  }
  if (hasCode('TUNNEL_FAILED')) {
    return 'iOS 17+ 开发者隧道启动失败。请先在设备 1 上检查驱动、权限和配对状态，再重试准备。';
  }
  return raw;
}
