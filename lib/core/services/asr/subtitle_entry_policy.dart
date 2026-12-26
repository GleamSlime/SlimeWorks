/// 判断音视频条目是否展示「识别字幕 / 翻译字幕」入口。
///
/// 本地条目直接可用；远程条目必须已映射到可用节点（由节点执行并由任务坞轮询）。
bool supportsSubtitleEntry({
  required bool isAudioOrVideo,
  required bool isRemote,
  String? nodeId,
}) {
  if (!isAudioOrVideo) return false;
  if (!isRemote) return true;
  return nodeId != null && nodeId.isNotEmpty;
}
