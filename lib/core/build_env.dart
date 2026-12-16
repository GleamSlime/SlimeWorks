import 'package:flutter_dotenv/flutter_dotenv.dart';

/// 构建期编译参数进入运行期环境表的唯一桥接点。
///
/// `.env` 已不再作为 Flutter 资源随包分发：产物里读不到文件内容，运行期
/// `dotenv.env` 只可能来自构建期注入。需要这些值的构建命令必须显式传
/// `--dart-define` / `--dart-define-from-file=.env`，取值经 `String.fromEnvironment`
/// 编进二进制后再并入 `dotenv.env`，调用方继续按原键名读取即可。
///
/// 新增键必须先在这里登记默认值，不要在业务代码里另起一份 `String.fromEnvironment`
/// ——同一参数两处来源，最终一定会出现只改了一处的情况。
Future<void> loadBuildEnv() {
  return dotenv.loadFromString(
    envString: '',
    isOptional: true,
    mergeWith: const {
      // 应用显示名（窗口标题、关于页）与桌面窗口初始尺寸
      'APP_NAME': String.fromEnvironment('APP_NAME', defaultValue: '史莱姆工坊'),
      'APP_SIZE_WIDTH': String.fromEnvironment('APP_SIZE_WIDTH', defaultValue: '1520'),
      'APP_SIZE_HEIGHT': String.fromEnvironment('APP_SIZE_HEIGHT', defaultValue: '855'),
      // 本机 ffmpeg / ffprobe 自动下载地址；留空表示不自动下载，只用系统已安装的
      'FFMPEG_WINDOWS_URL': String.fromEnvironment('FFMPEG_WINDOWS_URL'),
      'FFMPEG_MACOS_URL': String.fromEnvironment('FFMPEG_MACOS_URL'),
      'FFPROBE_WINDOWS_URL': String.fromEnvironment('FFPROBE_WINDOWS_URL'),
      'FFPROBE_MACOS_URL': String.fromEnvironment('FFPROBE_MACOS_URL'),
      // 下载完比对的 sha256；留空则只在日志打印摘要、不校验来源
      'FFPROBE_WINDOWS_SHA256': String.fromEnvironment('FFPROBE_WINDOWS_SHA256'),
      'FFPROBE_MACOS_SHA256': String.fromEnvironment('FFPROBE_MACOS_SHA256'),
    },
  );
}
