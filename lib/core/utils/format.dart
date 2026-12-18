/// 将秒/毫秒混用的时间戳统一换算成毫秒。
///
/// 本机 FRB / 节点接口的 last_read_at 为 epoch 秒，测试夹具与乐观更新可能
/// 使用毫秒；统一在读取处归一化，避免排序和展示偏差。
int libraryEpochMillis(int value) =>
    value.abs() < 100000000000 ? value * 1000 : value;

/// 格式化文件大小
/// 例如：1024 -> 1.00 KB
/// [bytes] 文件大小，单位为字节
String formatFileSize(BigInt bytes) {
  const suffixes = ['B', 'KB', 'MB', 'GB', 'TB'];
  var size = bytes.toDouble();
  var suffixIndex = 0;
  while (size >= 1024 && suffixIndex < suffixes.length - 1) {
    size /= 1024;
    suffixIndex++;
  }
  return '${size.toStringAsFixed(2)} ${suffixes[suffixIndex]}';
}

/// 从 mpv `demuxer-cache-state` JSON 中提取网络下载速率（字节/秒）。
///
/// 不同 mpv 版本的字段名不一致：新版用 `raw-input-rate`，部分版本只给
/// `cache-speed`，旧实现曾读取并不存在的 `raw-bytes-per-sec`，导致速率角标
/// 永远没有数据。按真实网络输入、缓存填充、旧字段的顺序兼容取值。
double? videoDownloadRateBytesPerSec(Map<String, dynamic> cacheState) {
  double? firstFinite;
  for (final key in const ['raw-input-rate', 'cache-speed', 'raw-bytes-per-sec']) {
    final value = cacheState[key];
    if (value is! num) continue;
    final bytesPerSec = value.toDouble();
    if (!bytesPerSec.isFinite || bytesPerSec < 0) continue;
    // 某些 mpv 版本在起播/缓存命中时先报 0，后面的 cache-speed 才有值。
    // 不能拿到第一个 0 就返回，否则角标会长期显示 0KB/s。
    if (bytesPerSec > 0) return bytesPerSec;
    firstFinite ??= bytesPerSec;
  }
  return firstFinite;
}

/// 视频实时下载速率：小于 1 MB/s 用整数 KB/s，否则保留两位小数。
String formatVideoDownloadRate(double bytesPerSec) {
  final kbps = bytesPerSec / 1024.0;
  if (kbps >= 1024) return '${(kbps / 1024).toStringAsFixed(2)} MB/s';
  return '${kbps.toStringAsFixed(0)} KB/s';
}
