import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/feedback/app_feedback.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/asr/asr_models.dart';
import 'package:slime_works/core/services/asr/asr_settings_service.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/services/transcription_task_queue.dart';
import 'package:slime_rust/rust/api/asr.dart' as asr_api;
import 'package:slime_rust/rust/api/media_collection.dart' as media_api;

const Set<String> _subtitleMediaExtensions = <String>{
  'mp4',
  'mkv',
  'mov',
  'avi',
  'flv',
  'webm',
  'ts',
  'm4v',
  'wmv',
  'mp3',
  'wav',
  'm4a',
  'flac',
  'aac',
  'ogg',
  'opus',
  'wma',
};

class _SubtitleTarget {
  const _SubtitleTarget(this.filePath, this.title);

  final String filePath;
  final String title;
}

bool _isRemoteNodeId(String? nodeId) => nodeId != null && nodeId.isNotEmpty;

String _basename(String path) {
  final slash = path.lastIndexOf('/');
  final backslash = path.lastIndexOf(r'\');
  final separator = slash > backslash ? slash : backslash;
  return separator >= 0 && separator + 1 < path.length
      ? path.substring(separator + 1)
      : path;
}

bool _isSupportedMediaPath(String path) {
  final dot = path.lastIndexOf('.');
  if (dot < 0 || dot + 1 >= path.length) return false;
  return _subtitleMediaExtensions.contains(
    path.substring(dot + 1).toLowerCase(),
  );
}

/// 右键「识别字幕」的统一入口：校验文件 → 入队 → 识别结束后提示产出路径
///
/// 进度与结束记录由全局任务坞承载，这里只负责入队前校验和入队反馈。
/// [language] 来自右键子菜单的选择，同时记成下次的默认语言。
/// [nodeId] 非空时表示远程节点媒体，由节点执行识别并回传任务状态。
Future<void> recognizeSubtitleAction(
  BuildContext context, {
  required String filePath,
  required String displayName,
  required String language,
  String? nodeId,
}) async {
  final settings = getIt<AsrSettingsService>();
  unawaited(settings.setDefaultLanguage(language));
  final remote = _isRemoteNodeId(nodeId);

  if (remote) {
    if (!_isSupportedMediaPath(filePath)) {
      AppFeedback.warning('该文件格式暂不支持字幕识别');
      return;
    }
  } else {
    if (!asr_api.asrIsSupportedMedia(filePath: filePath)) {
      AppFeedback.warning('该文件格式暂不支持字幕识别');
      return;
    }
    if (!File(filePath).existsSync()) {
      AppFeedback.warning('文件不在本机，无法识别字幕');
      return;
    }
    // 只做了可用性判断，不做实际下载：真正的引擎选择与回退在队列任务里执行
    final hasRemote = settings.servers.any((s) => s.enabled);
    if (!hasRemote &&
        settings.supportsLocalEngine &&
        !settings.localReady.value) {
      AppFeedback.warning(
        '尚未部署本地语音识别引擎，也没有可用的内网大模型，请先到资源库设置中配置',
        duration: AppMotion.dwellLong,
      );
      return;
    }
  }

  getIt<TranscriptionTaskQueue>().enqueueSubtitle(
    mediaFilePath: filePath,
    displayName: displayName,
    language: language,
    nodeId: remote ? nodeId : null,
  );
  AppFeedback.success(
    '「$displayName」已加入识别队列（${asrLanguageLabel(language)}${remote ? '，节点处理' : ''}）',
    duration: AppMotion.dwell,
  );
}

/// 右键「翻译字幕」的统一入口：把同名 .srt 逐段译成中文并写出 .zh.srt
///
/// 源语言取上一次识别时选定的语言（[AsrSettingsService.defaultLanguage]），
/// 因此"先识别韩语字幕、再翻译"这条链路上不需要二次点选。
Future<void> translateSubtitleAction(
  BuildContext context, {
  required String filePath,
  required String displayName,
  String? nodeId,
}) async {
  final settings = getIt<AsrSettingsService>();
  final remote = _isRemoteNodeId(nodeId);

  if (!remote && !File(filePath).existsSync()) {
    AppFeedback.warning('文件不在本机，无法翻译字幕');
    return;
  }
  final sourceSrt = siblingSrtPath(filePath);
  if (!remote && !File(sourceSrt).existsSync()) {
    AppFeedback.warning(
      '未找到字幕文件 $sourceSrt，请先执行"识别字幕"',
      duration: AppMotion.dwellLong,
    );
    return;
  }
  if (!settings.translateServers.any((s) => s.enabled)) {
    AppFeedback.warning(
      '尚未配置内网字幕翻译服务（LibreTranslate 兼容的 NMT 接口），请先到资源库设置中添加',
      duration: AppMotion.dwellLong,
    );
    return;
  }

  final language = settings.defaultLanguage.value;
  getIt<TranscriptionTaskQueue>().enqueueTranslate(
    mediaFilePath: filePath,
    displayName: displayName,
    subtitlePath: sourceSrt,
    language: language,
    nodeId: remote ? nodeId : null,
  );
  AppFeedback.success(
    '「$displayName」已加入翻译队列（源语言：${asrLanguageLabel(language)} → 中文${remote ? '，节点处理' : ''}）',
    duration: AppMotion.dwell,
  );
}

Future<List<_SubtitleTarget>> _loadCollectionTargets({
  required String collectionId,
  String? nodeId,
  String? rawRemoteCollectionId,
}) async {
  final remote = _isRemoteNodeId(nodeId);
  final targets = <_SubtitleTarget>[];
  if (remote) {
    final rawId = rawRemoteCollectionId;
    if (rawId == null || rawId.isEmpty) return targets;
    final payloads = await getIt<NodeSettingsService>()
        .fetchNodeMediaCollectionItems(nodeId: nodeId!, collectionId: rawId);
    for (final payload in payloads) {
      final kind = payload['kind'] as String? ?? '';
      if (kind != 'video' && kind != 'audio') continue;
      final path = payload['file_path'] as String? ?? '';
      if (path.isEmpty || !_isSupportedMediaPath(path)) continue;
      final titleRaw = payload['title'] as String? ?? '';
      targets.add(
        _SubtitleTarget(path, titleRaw.isEmpty ? _basename(path) : titleRaw),
      );
    }
    return targets;
  }

  final items = await media_api.getMediaCollectionItems(
    collectionId: collectionId,
  );
  for (final item in items) {
    if (item.kind != media_api.MediaKind.video &&
        item.kind != media_api.MediaKind.audio) {
      continue;
    }
    if (!_isSupportedMediaPath(item.filePath)) continue;
    if (!File(item.filePath).existsSync()) continue;
    final title = item.title.trim();
    targets.add(
      _SubtitleTarget(
        item.filePath,
        title.isEmpty ? _basename(item.filePath) : title,
      ),
    );
  }
  return targets;
}

/// 长按集合「识别字幕」：把集合内所有音视频加入识别队列（含远程节点）。
Future<void> recognizeCollectionSubtitlesAction(
  BuildContext context, {
  required String collectionId,
  required String collectionTitle,
  required String language,
  String? nodeId,
  String? rawRemoteCollectionId,
}) async {
  final settings = getIt<AsrSettingsService>();
  unawaited(settings.setDefaultLanguage(language));
  final remote = _isRemoteNodeId(nodeId);

  List<_SubtitleTarget> targets;
  try {
    targets = await _loadCollectionTargets(
      collectionId: collectionId,
      nodeId: nodeId,
      rawRemoteCollectionId: rawRemoteCollectionId,
    );
  } catch (error) {
    AppFeedback.warning('读取集合条目失败：$error', duration: AppMotion.dwellLong);
    return;
  }
  if (targets.isEmpty) {
    AppFeedback.warning('集合内没有可识别字幕的音视频文件');
    return;
  }
  if (!remote) {
    final hasRemote = settings.servers.any((s) => s.enabled);
    if (!hasRemote &&
        settings.supportsLocalEngine &&
        !settings.localReady.value) {
      AppFeedback.warning(
        '尚未部署本地语音识别引擎，也没有可用的内网大模型，请先到资源库设置中配置',
        duration: AppMotion.dwellLong,
      );
      return;
    }
  }

  final queue = getIt<TranscriptionTaskQueue>();
  for (final target in targets) {
    queue.enqueueSubtitle(
      mediaFilePath: target.filePath,
      displayName: target.title,
      language: language,
      nodeId: remote ? nodeId : null,
    );
  }
  AppFeedback.success(
    '「$collectionTitle」已加入识别队列（${targets.length} 个文件，${asrLanguageLabel(language)}${remote ? '，节点处理' : ''}）',
    duration: AppMotion.dwell,
  );
}

/// 长按集合「翻译字幕」：为集合内已有 SRT 的音视频批量入队翻译（含远程节点）。
Future<void> translateCollectionSubtitlesAction(
  BuildContext context, {
  required String collectionId,
  required String collectionTitle,
  String? nodeId,
  String? rawRemoteCollectionId,
}) async {
  final settings = getIt<AsrSettingsService>();
  final remote = _isRemoteNodeId(nodeId);
  if (!settings.translateServers.any((s) => s.enabled)) {
    AppFeedback.warning(
      '尚未配置内网字幕翻译服务（LibreTranslate 兼容的 NMT 接口），请先到资源库设置中添加',
      duration: AppMotion.dwellLong,
    );
    return;
  }

  List<_SubtitleTarget> targets;
  try {
    targets = await _loadCollectionTargets(
      collectionId: collectionId,
      nodeId: nodeId,
      rawRemoteCollectionId: rawRemoteCollectionId,
    );
  } catch (error) {
    AppFeedback.warning('读取集合条目失败：$error', duration: AppMotion.dwellLong);
    return;
  }
  if (targets.isEmpty) {
    AppFeedback.warning('集合内没有可翻译字幕的音视频文件');
    return;
  }
  final pending = <_SubtitleTarget>[];
  for (final target in targets) {
    if (remote || File(siblingSrtPath(target.filePath)).existsSync()) {
      pending.add(target);
    }
  }
  if (pending.isEmpty) {
    AppFeedback.warning(
      '集合内未找到可翻译的 .srt 字幕，请先执行"识别字幕"',
      duration: AppMotion.dwellLong,
    );
    return;
  }

  final language = settings.defaultLanguage.value;
  final queue = getIt<TranscriptionTaskQueue>();
  for (final target in pending) {
    queue.enqueueTranslate(
      mediaFilePath: target.filePath,
      displayName: target.title,
      subtitlePath: siblingSrtPath(target.filePath),
      language: language,
      nodeId: remote ? nodeId : null,
    );
  }
  AppFeedback.success(
    '「$collectionTitle」已加入翻译队列（${pending.length} 个文件，源语言：${asrLanguageLabel(language)} → 中文${remote ? '，节点处理' : ''}）',
    duration: AppMotion.dwell,
  );
}
