/// 展示格式化小工具（时间 / 字节数），供输入法与剪切板相关页面共用。
library;

/// Unix 秒 → `yyyy-MM-dd HH:mm`（本地时区）；非正数返回「未知时间」。
String formatUnixTime(int unixSeconds) {
  if (unixSeconds <= 0) return '未知时间';
  final date = DateTime.fromMillisecondsSinceEpoch(unixSeconds * 1000);
  String two(int value) => value.toString().padLeft(2, '0');
  return '${date.year}-${two(date.month)}-${two(date.day)} '
      '${two(date.hour)}:${two(date.minute)}';
}

/// 字节数 → 人类可读大小。
String formatByteSize(int bytes) {
  if (bytes <= 0) return '0 B';
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
}
