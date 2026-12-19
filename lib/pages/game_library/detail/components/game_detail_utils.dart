import 'dart:io';

import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/feedback/app_feedback.dart';
import 'package:slime_works/pages/game_library/models/game_library_models.dart';
import 'package:slime_works/view_models/game_library/game_library_detail_viewmodel.dart';

/// 只允许带主机名的 http/https 链接，避免自定义 scheme 唤起本机应用。
Uri? parseSafeGameDetailHttpUri(String raw) {
  final uri = Uri.tryParse(raw.trim());
  if (uri == null ||
      !uri.hasScheme ||
      (uri.scheme != 'http' && uri.scheme != 'https') ||
      uri.host.isEmpty) {
    return null;
  }
  return uri;
}

/// 游戏状态对应的图标。
StrokeIcon gameStatusIcon(GameStatus status) {
  switch (status) {
    case GameStatus.notStarted:
      return StrokeIcons.schedule;
    case GameStatus.playing:
      return StrokeIcons.sportsEsports;
    case GameStatus.completed:
      return StrokeIcons.emojiEvents;
    case GameStatus.onHold:
      return StrokeIcons.pauseCircleOutline;
    case GameStatus.dropped:
      return StrokeIcons.cancel;
  }
}

/// 启动游戏并在失败时给出统一错误提示。
Future<void> launchGameWithFeedback(
  GameLibraryDetailViewModel viewModel, {
  String? overrideExePath,
}) async {
  final bool ok = await viewModel.launchGame(overrideExePath: overrideExePath);
  if (!ok) {
    final String? err = viewModel.errorMessage;
    AppFeedback.error(err?.isNotEmpty == true ? err! : '启动失败');
  }
}

/// 在系统文件管理器中打开目录或选中文件。
void openContainingFolder(String path) {
  if (path.isEmpty) return;
  try {
    if (Platform.isWindows) {
      Process.start('explorer.exe', <String>[path]);
    } else if (Platform.isMacOS) {
      Process.start('open', <String>[path]);
    } else {
      Process.start('xdg-open', <String>[path]);
    }
  } catch (_) {}
}

/// 用系统默认浏览器打开 http/https 外链；非法 scheme 直接忽略。
Future<void> openExternalHttpUrl(String raw) async {
  final Uri? uri = parseSafeGameDetailHttpUri(raw);
  if (uri == null) return;
  try {
    if (Platform.isWindows) {
      await Process.start('cmd', <String>['/c', 'start', '', uri.toString()]);
    } else if (Platform.isMacOS) {
      await Process.run('open', <String>[uri.toString()]);
    } else {
      await Process.run('xdg-open', <String>[uri.toString()]);
    }
  } catch (_) {}
}

/// 取可执行文件文件名用于展示。
String exeDisplayName(String path) {
  if (path.isEmpty) return '未设置';
  return path.split(Platform.pathSeparator).last;
}
