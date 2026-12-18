import 'package:material_ui/material_ui.dart';

/// 选择本地时区的起止日期与时间，取消任意一步返回 null。
Future<DateTimeRange?> pickDateTimeRange(
  BuildContext context, {
  DateTime? initialStart,
  DateTime? initialEnd,
}) async {
  final now = DateTime.now();
  final startDefault = initialStart ?? now.subtract(const Duration(days: 1));
  final endDefault = initialEnd ?? now;
  final startDate = await showDatePicker(
    context: context,
    initialDate: startDefault,
    firstDate: DateTime(2020),
    lastDate: now.add(const Duration(days: 1)),
    helpText: '选择开始日期',
  );
  if (startDate == null || !context.mounted) return null;
  final endDate = await showDatePicker(
    context: context,
    initialDate: endDefault.isBefore(startDate) ? startDate : endDefault,
    firstDate: startDate,
    lastDate: now.add(const Duration(days: 1)),
    helpText: '选择结束日期',
  );
  if (endDate == null || !context.mounted) return null;
  final startTime = await showTimePicker(
    context: context,
    initialTime: TimeOfDay.fromDateTime(startDefault),
    helpText: '开始时间（客户端本地时区）',
  );
  if (startTime == null || !context.mounted) return null;
  final endTime = await showTimePicker(
    context: context,
    initialTime: TimeOfDay.fromDateTime(endDefault),
    helpText: '结束时间（客户端本地时区）',
  );
  if (endTime == null) return null;
  final start = DateTime(
    startDate.year,
    startDate.month,
    startDate.day,
    startTime.hour,
    startTime.minute,
  );
  var end = DateTime(
    endDate.year,
    endDate.month,
    endDate.day,
    endTime.hour,
    endTime.minute,
    59,
    999,
  );
  if (end.isBefore(start)) end = start;
  return DateTimeRange(start: start, end: end);
}

/// 把起止时间格式化为筛选栏展示的简短文案。
String formatDateTimeRangeLabel(DateTimeRange range) {
  String two(int v) => v.toString().padLeft(2, '0');
  String fmt(DateTime dt) =>
      '${two(dt.month)}-${two(dt.day)} ${two(dt.hour)}:${two(dt.minute)}';
  return '${fmt(range.start)} ~ ${fmt(range.end)}';
}
