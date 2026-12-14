import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/widgets/app_card.dart';
import 'package:slime_works/core/widgets/app_switch.dart';
import 'package:slime_works/view_models/sentry_log/device_log_viewmodel.dart';

class DeviceLogView extends StatefulWidget {
  const DeviceLogView({super.key, required this.viewModel});

  final DeviceLogViewModel viewModel;

  @override
  State<DeviceLogView> createState() => _DeviceLogViewState();
}

class _DeviceLogViewState extends State<DeviceLogView> {
  final TextEditingController _search = TextEditingController();
  final ScrollController _scroll = ScrollController();
  bool _exporting = false;
  bool _copyingWebUrl = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 240) {
      widget.viewModel.loadMore();
    }
  }

  @override
  Widget build(BuildContext context) {
    final vm = widget.viewModel;
    final m = AppTheme.metrics;
    return Obx(() {
      if (vm.loading.value && vm.events.isEmpty) {
        return const Center(child: CircularProgressIndicator());
      }
      if (vm.errorText.value.isNotEmpty) {
        return _state(
          context,
          icon: StrokeIcons.errorOutline,
          title: '暂时无法读取设备日志',
          message: vm.errorText.value,
          action: FilledButton(
            onPressed: vm.loadInitial,
            child: const Text('重新连接'),
          ),
        );
      }
      return Column(
        children: [
          _filters(context),
          if (vm.loading.value)
            const LinearProgressIndicator(minHeight: 2)
          else
            SizedBox(height: m.kSpace2),
          if (vm.truncated.value)
            Padding(
              padding: EdgeInsets.only(bottom: m.kSpace8),
              child: Text(
                '已达到节点扫描或匹配上限，当前不是完整结果；请指定设备、缩小时间范围或增加关键词。',
                style: AppTextStyles.role(
                  context,
                  fontSize: m.fontSize12,
                  color: AppSemantic.of(context).warning.color,
                ),
              ),
            ),
          Expanded(
            child: vm.events.isEmpty
                ? _state(
                    context,
                    icon: StrokeIcons.listAlt,
                    title: vm.devices.isEmpty ? '该节点还没有设备日志' : '没有符合条件的日志',
                    message: vm.devices.isEmpty
                        ? '在 App 设置中开启“调试日志模式”并产生操作后，日志会出现在这里。'
                        : vm.selectedDeviceId.isNotEmpty &&
                              vm.devices.any(
                                (device) =>
                                    device.id == vm.selectedDeviceId.value &&
                                    device.lastSeenMs == 0,
                              )
                        ? '本机首批日志尚未上报；保持调试模式开启，页面会每 5 秒自动刷新。'
                        : '试试调整设备、时间范围、级别或关键词。',
                  )
                : ListView.separated(
                    controller: _scroll,
                    padding: EdgeInsets.fromLTRB(
                      m.kSpace16,
                      0,
                      m.kSpace16,
                      m.kSpace16,
                    ),
                    itemCount: vm.events.length + (vm.hasMore.value ? 1 : 0),
                    separatorBuilder: (_, _) => SizedBox(height: m.kSpace6),
                    itemBuilder: (context, index) {
                      if (index >= vm.events.length) {
                        return Padding(
                          padding: EdgeInsets.all(m.kSpace12),
                          child: const Center(
                            child: CircularProgressIndicator(),
                          ),
                        );
                      }
                      return _eventTile(context, vm.events[index]);
                    },
                  ),
          ),
        ],
      );
    });
  }

  Widget _filters(BuildContext context) {
    final vm = widget.viewModel;
    final m = AppTheme.metrics;
    return Container(
      margin: EdgeInsets.fromLTRB(m.kSpace16, 0, m.kSpace16, m.kSpace12),
      padding: EdgeInsets.all(m.kSpace12),
      decoration: AppCard.glassDecoration(context, borderRadius: m.radius12),
      child: Column(
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final compact = constraints.maxWidth < 720;
              final device = _dropdown<String>(
                context,
                value: vm.selectedDeviceId.value,
                hint: '全部设备',
                items: [
                  const DropdownMenuItem(value: '', child: Text('全部设备')),
                  ...vm.devices.map(
                    (d) => DropdownMenuItem(
                      value: d.id,
                      child: Text(
                        '${d.name} · ${d.platform}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
                onChanged: (v) {
                  vm.selectedDeviceId.value = v ?? '';
                  vm.query();
                },
              );
              final date = _dropdown<String>(
                context,
                value: vm.selectedDate.value,
                hint: '全部日期',
                items: [
                  const DropdownMenuItem(value: '', child: Text('全部日期')),
                  ..._dates(
                    vm,
                  ).map((d) => DropdownMenuItem(value: d, child: Text(d))),
                ],
                onChanged: (v) {
                  vm.selectedDate.value = v ?? '';
                  vm.query();
                },
              );
              final search = TextField(
                controller: _search,
                decoration: const InputDecoration(
                  hintText: '搜索消息、页面或错误',
                  prefixIcon: Icon(Icons.search, size: 18),
                  isDense: true,
                ),
                onSubmitted: (v) {
                  vm.keyword.value = v;
                  vm.query();
                },
              );
              final timeButtons = Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: '自定义起止时间',
                    onPressed: () => _pickTimeRange(context, vm),
                    icon: const Icon(Icons.date_range, size: 18),
                  ),
                  IconButton(
                    tooltip: '筛选最近 1 小时',
                    onPressed: () {
                      vm.setQuickRange(const Duration(hours: 1));
                      vm.query();
                    },
                    icon: const Icon(Icons.schedule, size: 18),
                  ),
                  IconButton(
                    tooltip: '清除时间范围',
                    onPressed: () {
                      vm.setQuickRange(null);
                      vm.query();
                    },
                    icon: const Icon(Icons.event_busy, size: 18),
                  ),
                ],
              );
              if (compact) {
                return Column(
                  children: [
                    Row(
                      children: [
                        Expanded(child: device),
                        SizedBox(width: m.kSpace8),
                        Expanded(child: date),
                      ],
                    ),
                    SizedBox(height: m.kSpace8),
                    search,
                    Align(alignment: Alignment.centerLeft, child: timeButtons),
                  ],
                );
              }
              return Row(
                children: [
                  Expanded(flex: 3, child: device),
                  SizedBox(width: m.kSpace8),
                  Expanded(flex: 2, child: date),
                  SizedBox(width: m.kSpace8),
                  Expanded(flex: 3, child: search),
                  timeButtons,
                ],
              );
            },
          ),
          SizedBox(height: m.kSpace8),
          Wrap(
            spacing: m.kSpace8,
            runSpacing: m.kSpace4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Padding(
                padding: EdgeInsets.only(right: m.kSpace4),
                child: Text(
                  '共 ${vm.totalCount.value}${vm.countsTruncated.value ? '+' : ''} 条',
                  style: AppTextStyles.role(
                    context,
                    fontSize: m.fontSize12,
                    color: AppSemantic.of(context).textSecondary,
                  ),
                ),
              ),
              for (final level in const ['debug', 'info', 'warn', 'error'])
                FilterChip(
                  label: Text(
                    '${level.toUpperCase()} ${vm.levelCounts[level] ?? 0}',
                  ),
                  selected: vm.levels.contains(level),
                  onSelected: (v) {
                    vm.setLevel(level, v);
                    vm.query();
                  },
                ),
              TextButton.icon(
                onPressed: () {
                  vm.descending.value = !vm.descending.value;
                  vm.query();
                },
                icon: Icon(
                  vm.descending.value ? Icons.south : Icons.north,
                  size: 16,
                ),
                label: Text(vm.descending.value ? '最新在前' : '最早在前'),
              ),
              TextButton.icon(
                onPressed: _exporting ? null : () => _exportFile(context, vm),
                icon: _exporting
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.download, size: 16),
                label: Text(_exporting ? '正在导出' : '导出全部'),
              ),
              TextButton.icon(
                onPressed: _copyingWebUrl
                    ? null
                    : () => _copyWebAddress(context, vm),
                icon: const Icon(Icons.link, size: 16),
                label: Text(_copyingWebUrl ? '生成中' : '网页地址'),
              ),
              TextButton.icon(
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: vm.exportText()));
                  ScaffoldMessenger.of(
                    context,
                  ).showSnackBar(const SnackBar(content: Text('当前日志已复制为文本')));
                },
                icon: const Icon(Icons.copy, size: 16),
                label: const Text('复制'),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('5 秒实时刷新'),
                  AppSwitch(
                    value: vm.autoRefresh.value,
                    onChanged: (value) {
                      vm.toggleAutoRefresh(value);
                      setState(() {});
                    },
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _copyWebAddress(
    BuildContext context,
    DeviceLogViewModel vm,
  ) async {
    if (_copyingWebUrl) return;
    setState(() => _copyingWebUrl = true);
    try {
      final uri = await vm.createWebLogUri();
      await Clipboard.setData(ClipboardData(text: uri.toString()));
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('临时只读网页地址已复制，30 分钟内有效'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('生成网页地址失败：$e')));
    } finally {
      if (mounted) setState(() => _copyingWebUrl = false);
    }
  }

  Future<void> _pickTimeRange(
    BuildContext context,
    DeviceLogViewModel vm,
  ) async {
    final now = DateTime.now();
    final initialStart = vm.start ?? now.subtract(const Duration(days: 1));
    final startDate = await showDatePicker(
      context: context,
      initialDate: initialStart,
      firstDate: DateTime(2020),
      lastDate: now.add(const Duration(days: 1)),
      helpText: '选择开始日期',
    );
    if (startDate == null || !context.mounted) return;
    final endDate = await showDatePicker(
      context: context,
      initialDate: vm.end ?? now,
      firstDate: startDate,
      lastDate: now.add(const Duration(days: 1)),
      helpText: '选择结束日期',
    );
    if (endDate == null || !context.mounted) return;
    final startTime = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(vm.start ?? initialStart),
      helpText: '开始时间（客户端本地时区）',
    );
    if (startTime == null || !context.mounted) return;
    final endTime = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(vm.end ?? now),
      helpText: '结束时间（客户端本地时区）',
    );
    if (endTime == null) return;
    vm.start = DateTime(
      startDate.year,
      startDate.month,
      startDate.day,
      startTime.hour,
      startTime.minute,
    );
    vm.end = DateTime(
      endDate.year,
      endDate.month,
      endDate.day,
      endTime.hour,
      endTime.minute,
      59,
      999,
    );
    await vm.query();
  }

  Future<void> _exportFile(BuildContext context, DeviceLogViewModel vm) async {
    final messenger = ScaffoldMessenger.of(context);
    final path = await FilePicker.platform.saveFile(
      dialogTitle: '导出当前筛选的全部设备日志',
      fileName: 'device_logs_${DateTime.now().millisecondsSinceEpoch}.log',
      allowedExtensions: const ['log', 'txt'],
      type: FileType.custom,
      lockParentWindow: true,
    );
    if (path == null || !mounted) return;
    setState(() => _exporting = true);
    try {
      final all = await vm.exportAll();
      if (all.isEmpty) {
        messenger.showSnackBar(const SnackBar(content: Text('当前筛选没有可导出的日志')));
        return;
      }
      await File(path).writeAsString(vm.exportText(all));
      messenger.showSnackBar(
        SnackBar(content: Text('已导出 ${all.length} 条到 $path')),
      );
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('导出失败：$e')));
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  List<String> _dates(DeviceLogViewModel vm) {
    final dates = <String>{};
    for (final device in vm.devices) {
      if (vm.selectedDeviceId.value.isNotEmpty &&
          device.id != vm.selectedDeviceId.value) {
        continue;
      }
      dates.addAll(device.dates);
    }
    final result = dates.toList()..sort((a, b) => b.compareTo(a));
    return result;
  }

  Widget _dropdown<T>(
    BuildContext context, {
    required T value,
    required String hint,
    required List<DropdownMenuItem<T>> items,
    required ValueChanged<T?> onChanged,
  }) {
    return DropdownButtonFormField<T>(
      initialValue: value,
      isExpanded: true,
      decoration: InputDecoration(hintText: hint, isDense: true),
      items: items,
      onChanged: onChanged,
    );
  }

  Widget _eventTile(BuildContext context, DeviceLogEvent event) {
    final m = AppTheme.metrics;
    final color = switch (event.level) {
      'error' => Theme.of(context).colorScheme.error,
      'warn' => Colors.orange,
      'debug' => Colors.grey,
      _ => Theme.of(context).colorScheme.primary,
    };
    final time = DateTime.fromMillisecondsSinceEpoch(event.timestampMs);
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: m.kSpace12,
        vertical: m.kSpace8,
      ),
      decoration: AppCard.glassDecoration(context, borderRadius: m.radius8),
      child: Material(
        type: MaterialType.transparency,
        child: ExpansionTile(
          tilePadding: EdgeInsets.zero,
          childrenPadding: EdgeInsets.only(bottom: m.kSpace8),
          leading: Container(
            width: m.kSpace8,
            height: m.kSpace8,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          title: SelectableText(
            event.message,
            maxLines: 2,
            style: AppTextStyles.role(
              context,
              fontSize: m.fontSize12,
              color: Theme.of(context).colorScheme.onSurface,
            ),
          ),
          subtitle: Padding(
            padding: EdgeInsets.only(top: m.kSpace4),
            child: Text(
              '${_time(time)}  ${event.level.toUpperCase()}  '
              '${event.deviceName.isEmpty ? event.deviceId : event.deviceName}  '
              '[${event.category}]${event.page.isEmpty ? '' : '  ${event.page}'}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyles.role(
                context,
                fontSize: m.fontSize12,
                color: AppSemantic.of(context).textTertiary,
              ),
            ),
          ),
          children: [
            Container(
              width: double.infinity,
              padding: EdgeInsets.all(m.kSpace8),
              decoration: BoxDecoration(
                color: AppSemantic.of(context).surfaceSunken,
                borderRadius: m.radius6,
              ),
              child: SelectableText(
                event.detail.isEmpty ? '无更多上下文' : event.detail,
                style: const TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 11,
                  height: 1.5,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _time(DateTime time) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${time.month}-${two(time.day)} ${two(time.hour)}:${two(time.minute)}:${two(time.second)}';
  }

  Widget _state(
    BuildContext context, {
    required StrokeIcon icon,
    required String title,
    required String message,
    Widget? action,
  }) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: m.kSpace64 * 6),
        child: Padding(
          padding: EdgeInsets.all(m.kSpace24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DrawIcon(icon, size: m.iconSize32, color: s.textTertiary),
              SizedBox(height: m.kSpace12),
              Text(
                title,
                style: AppTextStyles.cardTitle(context),
                textAlign: TextAlign.center,
              ),
              SizedBox(height: m.kSpace8),
              Text(
                message,
                textAlign: TextAlign.center,
                style: AppTextStyles.role(
                  context,
                  fontSize: m.fontSize12,
                  color: s.textTertiary,
                  height: 1.6,
                ),
              ),
              if (action != null) ...[SizedBox(height: m.kSpace16), action],
            ],
          ),
        ),
      ),
    );
  }
}
