import 'dart:ui';
import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';
import 'package:slime_works/core/widgets/app_dropdown.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/theme/app_colors.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/utils/date_time_range_picker.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/view_models/sentry_log/sentry_log_viewmodel.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';

/// 日志筛选栏组件
class SentryLogFilterBar extends StatelessWidget {
  final SentryLogViewModel viewModel;
  final VoidCallback onFilterChanged;

  const SentryLogFilterBar({super.key, required this.viewModel, required this.onFilterChanged});

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final theme = Theme.of(context);
    final s = AppSemantic.of(context);

    return Container(
      padding: EdgeInsets.fromLTRB(m.kSpace16, m.kSpace12, m.kSpace16, m.kSpace4),
      child: ClipRRect(
        borderRadius: m.radius12,
        child: BackdropFilter(
          // 常驻玻璃取 AppGlass 档位，语义层的 glassBlur(24) 对这条窄栏偏重
          filter: ImageFilter.blur(sigmaX: AppGlass.blurSoft, sigmaY: AppGlass.blurSoft),
          child: Container(
            padding: EdgeInsets.symmetric(horizontal: m.kSpace10, vertical: m.kSpace6),
            decoration: BoxDecoration(
              color: s.glassTint,
              borderRadius: m.radius12,
              border: Border.all(color: s.glassBorder, width: AppTheme.metrics.strokeUltraThin),
            ),
            child: Wrap(
              spacing: m.kSpace8,
              runSpacing: m.kSpace8,
              alignment: WrapAlignment.start,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _buildProjectFilter(context, theme, m, s),
                _buildLevelChips(context, theme, m, s),
                _buildEnvironmentField(context, theme, m, s),
                SizedBox(
                  width: scaleW(160),
                  child: _buildSearchField(context, theme, m, s),
                ),
                _buildTimeRangeControls(context, m, s),
                _buildFilterButton(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 构建项目筛选下拉框
  Widget _buildProjectFilter(BuildContext context, ThemeData theme, ThemeMetrics m, AppSemantic s) {
    return Obx(() {
      final items = <DropdownMenuItem<String>>[
        DropdownMenuItem<String>(
          value: '',
          child: Text('全部项目', overflow: TextOverflow.ellipsis),
        ),
        ...viewModel.projects.map(
          (p) => DropdownMenuItem<String>(
            value: p['id']?.toString() ?? '',
            child: Text(
              p['name']?.toString() ?? p['id']?.toString() ?? '',
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
      ];

      return SizedBox(
        width: scaleW(120),
        child: AppDropdownFormField<String>(
          initialValue: viewModel.selectedProjectId.value.isEmpty
              ? null
              : viewModel.selectedProjectId.value,
          hint: Text(
            '全部项目',
            style: AppTextStyles.body(context),
            overflow: TextOverflow.ellipsis,
          ),
          isDense: true,
          isExpanded: true,
          decoration: InputDecoration(
            filled: true,
            fillColor: s.surfaceSunken,
            contentPadding: EdgeInsets.symmetric(horizontal: m.kSpace8, vertical: m.kSpace6),
            border: OutlineInputBorder(borderRadius: m.radiusField, borderSide: BorderSide.none),
            enabledBorder: OutlineInputBorder(borderRadius: m.radiusField, borderSide: BorderSide.none),
            focusedBorder: OutlineInputBorder(
              borderRadius: m.radiusField,
              borderSide: BorderSide(color: s.accent, width: m.strokeThin),
            ),
          ),
          icon: DrawIcon(StrokeIcons.unfoldMore, size: m.iconSize16, color: s.textTertiary),
          style: theme.textTheme.bodySmall,
          items: items,
          onChanged: (value) {
            viewModel.selectedProjectId.value = value ?? '';
            onFilterChanged();
          },
        ),
      );
    });
  }

  /// 构建日志级别筛选标签组
  Widget _buildLevelChips(BuildContext context, ThemeData theme, ThemeMetrics m, AppSemantic s) {
    const levels = ['', 'fatal', 'error', 'warning', 'info', 'debug'];
    const levelLabels = ['全部', '致命', '错误', '警告', '信息', '调试'];
    // 语义层没有"致命"这一档，fatal 先与 error 同归 danger
    final levelRoles = <AppStatusRole?>[null, s.danger, s.danger, s.warning, s.info, s.neutral];

    return Obx(
      () => Container(
        height: m.kSpace32,
        decoration: BoxDecoration(
          color: s.surfaceSunken,
          borderRadius: m.radiusControl,
          border: Border.all(color: s.border, width: AppTheme.metrics.strokeUltraThin),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: List.generate(levels.length, (i) {
            final isSelected = viewModel.selectedLevel.value == levels[i];
            final role = levelRoles[i];
            final fg = role?.color ?? s.accent;
            return Padding(
              padding: EdgeInsets.only(
                left: i == 0 ? m.kSpace4 : m.kSpace2,
                right: i == levels.length - 1 ? m.kSpace4 : 0,
              ),
              child: GestureDetector(
                onTap: () {
                  viewModel.selectedLevel.value = levels[i];
                  onFilterChanged();
                },
                child: AnimatedContainer(
                  duration: AppMotion.base,
                  curve: AppMotion.standard,
                  padding: EdgeInsets.symmetric(horizontal: m.kSpace8),
                  decoration: BoxDecoration(
                    // 容器底与描边从角色派生，不手写 withAlpha
                    color: isSelected ? (role?.container ?? s.accentContainer) : Colors.transparent,
                    borderRadius: m.radius6,
                    boxShadow: isSelected
                        ? [
                            BoxShadow(
                              color: fg.withAlpha(30),
                              blurRadius: scaleW(6),
                              offset: Offset(0, scaleW(2)),
                            ),
                          ]
                        : null,
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    levelLabels[i],
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: isSelected ? fg : s.textTertiary,
                      fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                ),
              ),
            );
          }),
        ),
      ),
    );
  }

  /// 构建环境筛选输入框
  Widget _buildEnvironmentField(
    BuildContext context,
    ThemeData theme,
    ThemeMetrics m,
    AppSemantic s,
  ) {
    return Obx(
      () => SizedBox(
        width: scaleW(110),
        height: m.kSpace32,
        child: TextFormField(
          style: AppTheme.fieldTextStyle,
          decoration: InputDecoration(
            hintText: '环境',
            prefixIcon: DrawIcon(StrokeIcons.language, size: m.iconSize16, color: s.textTertiary),
            contentPadding: EdgeInsets.symmetric(vertical: m.kSpace4),
            filled: true,
            fillColor: s.surfaceSunken,
            border: OutlineInputBorder(borderRadius: m.radiusField, borderSide: BorderSide.none),
            enabledBorder: OutlineInputBorder(borderRadius: m.radiusField, borderSide: BorderSide.none),
            focusedBorder: OutlineInputBorder(
              borderRadius: m.radiusField,
              borderSide: BorderSide(color: s.accent, width: m.strokeThin),
            ),
            suffixIcon: viewModel.selectedEnvironment.value.isNotEmpty
                ? GestureDetector(
                    onTap: () {
                      viewModel.selectedEnvironment.value = '';
                      onFilterChanged();
                    },
                    child: DrawIcon(StrokeIcons.close, size: m.iconSize14, color: s.textTertiary),
                  )
                : null,
            isDense: true,
          ),
          onChanged: (value) => viewModel.selectedEnvironment.value = value,
          onFieldSubmitted: (_) => onFilterChanged(),
        ),
      ),
    );
  }

  /// 构建搜索输入框
  Widget _buildSearchField(BuildContext context, ThemeData theme, ThemeMetrics m, AppSemantic s) {
    return Obx(
      () => SizedBox(
        height: m.kSpace32,
        child: TextFormField(
          style: AppTheme.fieldTextStyle,
          decoration: InputDecoration(
            hintText: '搜索事件...',
            prefixIcon: Padding(
              padding: EdgeInsets.only(left: m.kSpace8, right: m.kSpace4),
              child: DrawIcon(StrokeIcons.search, size: m.iconSize18, color: s.textTertiary),
            ),
            contentPadding: EdgeInsets.symmetric(vertical: m.kSpace4),
            filled: true,
            fillColor: s.surfaceSunken,
            border: OutlineInputBorder(borderRadius: m.radiusField, borderSide: BorderSide.none),
            enabledBorder: OutlineInputBorder(borderRadius: m.radiusField, borderSide: BorderSide.none),
            focusedBorder: OutlineInputBorder(
              borderRadius: m.radiusField,
              borderSide: BorderSide(color: s.accent, width: m.strokeThin),
            ),
            suffixIcon: viewModel.searchQuery.value.isNotEmpty
                ? GestureDetector(
                    onTap: () {
                      viewModel.searchQuery.value = '';
                      onFilterChanged();
                    },
                    child: Padding(
                      padding: EdgeInsets.only(right: m.kSpace8),
                      child: DrawIcon(StrokeIcons.close, size: m.iconSize14, color: s.textTertiary),
                    ),
                  )
                : null,
            isDense: true,
          ),
          onChanged: (value) => viewModel.searchQuery.value = value,
          onFieldSubmitted: (_) => onFilterChanged(),
        ),
      ),
    );
  }

  /// 构建时间范围筛选：自定义起止时间、最近 1 小时与清除。
  Widget _buildTimeRangeControls(
    BuildContext context,
    ThemeMetrics m,
    AppSemantic s,
  ) {
    return Obx(() {
      final start = viewModel.startTime.value;
      final end = viewModel.endTime.value;
      final hasRange = start != null && end != null;
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (hasRange)
            Padding(
              padding: EdgeInsets.only(right: m.kSpace4),
              child: Text(
                formatDateTimeRangeLabel(DateTimeRange(start: start, end: end)),
                style: AppTheme.fieldTextStyle.copyWith(
                  fontSize: m.fontSize11,
                  color: s.textSecondary,
                ),
              ),
            ),
          IconButton(
            tooltip: '自定义起止时间',
            visualDensity: VisualDensity.compact,
            constraints: BoxConstraints(
              minWidth: m.kSpace32,
              minHeight: m.kSpace32,
            ),
            padding: EdgeInsets.zero,
            onPressed: () async {
              final range = await pickDateTimeRange(
                context,
                initialStart: start,
                initialEnd: end,
              );
              if (range == null) return;
              viewModel.setTimeRange(range.start, range.end);
              onFilterChanged();
            },
            icon: DrawIcon(
              StrokeIcons.dateRange,
              size: m.iconSize18,
              color: s.textTertiary,
            ),
          ),
          IconButton(
            tooltip: '筛选最近 1 小时',
            visualDensity: VisualDensity.compact,
            constraints: BoxConstraints(
              minWidth: m.kSpace32,
              minHeight: m.kSpace32,
            ),
            padding: EdgeInsets.zero,
            onPressed: () {
              viewModel.setQuickTimeRange(const Duration(hours: 1));
              onFilterChanged();
            },
            icon: DrawIcon(
              StrokeIcons.schedule,
              size: m.iconSize18,
              color: s.textTertiary,
            ),
          ),
          IconButton(
            tooltip: '清除时间范围',
            visualDensity: VisualDensity.compact,
            constraints: BoxConstraints(
              minWidth: m.kSpace32,
              minHeight: m.kSpace32,
            ),
            padding: EdgeInsets.zero,
            onPressed: hasRange
                ? () {
                    viewModel.setQuickTimeRange(null);
                    onFilterChanged();
                  }
                : null,
            icon: DrawIcon(
              StrokeIcons.eventBusy,
              size: m.iconSize18,
              color: hasRange ? s.textTertiary : s.textDisabled,
            ),
          ),
        ],
      );
    });
  }

  /// 构建筛选按钮（渐变 + 发光阴影）
  Widget _buildFilterButton() {
    return _FilterButtonWidget(onFilterChanged: onFilterChanged);
  }
}

/// 筛选按钮组件（带悬停发光效果）
class _FilterButtonWidget extends StatefulWidget {
  final VoidCallback onFilterChanged;

  const _FilterButtonWidget({
    required this.onFilterChanged,
  });

  @override
  State<_FilterButtonWidget> createState() => _FilterButtonWidgetState();
}

class _FilterButtonWidgetState extends State<_FilterButtonWidget> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final theme = Theme.of(context);
    final s = AppSemantic.of(context);
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onFilterChanged,
        child: AnimatedContainer(
          duration: AppMotion.base,
          curve: AppMotion.standard,
          height: m.kSpace32,
          padding: EdgeInsets.symmetric(horizontal: m.kSpace12),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: _hovered
                  ? [
                      s.accentSolid,
                      s.accentSolid.withAlpha(200),
                    ]
                  : [
                      s.accentSolid,
                      s.accentSolid.withAlpha(180),
                    ],
            ),
            borderRadius: m.radiusControl,
            boxShadow: [
              BoxShadow(
                color: s.accent.withAlpha(_hovered ? 80 : 60),
                blurRadius: _hovered ? scaleW(12) : scaleW(6),
                offset: Offset(0, _hovered ? scaleW(3) : scaleW(2)),
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedScale(
                scale: _hovered ? 1.1 : 1.0,
                duration: AppMotion.fast,
                curve: AppMotion.standard,
                child: DrawIcon(StrokeIcons.tune, size: m.iconSize16, color: s.accentOn),
              ),
              SizedBox(width: m.kSpace4),
              Text(
                '筛选',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: s.accentOn,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
