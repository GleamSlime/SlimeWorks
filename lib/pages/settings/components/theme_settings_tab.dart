import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/window/live_frost.dart';
import 'package:slime_works/components/window/mobile_shell.dart';
import 'package:slime_works/core/theme/app_accent_preset.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/widgets/app_card.dart';
import 'package:slime_works/core/widgets/app_switch.dart';
import 'package:slime_works/core/widgets/section_header.dart';

class ThemeSettingsTab extends StatefulWidget {
  const ThemeSettingsTab({super.key});

  @override
  State<ThemeSettingsTab> createState() => _ThemeSettingsTabState();
}

class _ThemeSettingsTabState extends State<ThemeSettingsTab> {
  static const String _themeModeKey = 'theme_mode';
  static const String _fontScaleKey = 'font_scale';

  ThemeMode _themeMode = ThemeMode.system;
  double _fontScale = 1.0;
  bool _liveTranslucent = false;

  @override
  void initState() {
    super.initState();
    _themeMode = AppTheme.themeModeObs.value;
    _fontScale = AppTheme.fontScaleObs.value;
    _loadLiveTranslucent();
  }

  Future<void> _loadLiveTranslucent() async {
    if (!LiveFrost.supported) return;
    final bool enabled = await LiveFrost.loadPreference();
    if (mounted) setState(() => _liveTranslucent = enabled);
  }

  Future<void> _onLiveTranslucentChanged(bool value) async {
    setState(() => _liveTranslucent = value);
    // 开关即起停整条抓帧链路：开=窗口透明+实时磨砂底，关=不透明 Dart 底色。
    await LiveFrost.setEnabled(value);
  }

  Future<void> _saveThemeMode(ThemeMode mode) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_themeModeKey, mode.index);
  }

  Future<void> _saveFontScale(double scale) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_fontScaleKey, scale);
  }

  void _onThemeModeChanged(ThemeMode mode) {
    if (_themeMode == mode) return;
    setState(() {
      _themeMode = mode;
    });
    _saveThemeMode(mode);
    _applyTheme();
  }

  Future<void> _onAccentChanged(AppAccentPreset preset) async {
    if (AppTheme.accentPresetObs.value == preset) return;
    // 先更新响应式状态，让当前 MaterialApp、原生 tab tint 与所有语义色立即重建；
    // 持久化失败不回滚本次会话的选择，下次启动仍沿用旧值。
    AppTheme.accentPresetObs.value = preset;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(AppTheme.accentPresetKey, preset.id);
  }

  void _onFontScaleChanged(double value) {
    setState(() => _fontScale = value);
    _saveFontScale(value);
    _applyTheme();
    AppTheme.resetMetrics();
  }

  void _applyTheme() {
    AppTheme.themeModeObs.value = _themeMode;
    AppTheme.fontScaleObs.value = _fontScale;
  }

  String _themeModeLabel(ThemeMode mode) {
    switch (mode) {
      case ThemeMode.light:
        return '亮色';
      case ThemeMode.dark:
        return '暗色';
      case ThemeMode.system:
        return '跟随系统';
    }
  }

  StrokeIcon _themeModeIcon(ThemeMode mode) {
    switch (mode) {
      case ThemeMode.light:
        return StrokeIcons.lightMode;
      case ThemeMode.dark:
        return StrokeIcons.darkMode;
      case ThemeMode.system:
        return StrokeIcons.brightnessAuto;
    }
  }

  Widget _buildModeChip(ThemeMode mode) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final isSelected = _themeMode == mode;
    return GestureDetector(
      onTap: () => _onThemeModeChanged(mode),
      child: AnimatedContainer(
        duration: AppMotion.base,
        curve: AppMotion.standardCurve,
        padding: EdgeInsets.symmetric(horizontal: m.kSpace16, vertical: m.kSpace12),
        decoration: BoxDecoration(
          color: isSelected ? s.accent.withAlpha(25) : s.surface,
          borderRadius: m.radius12,
          border: Border.all(
            color: isSelected ? s.accent : s.border,
            width: isSelected ? 1.5 : 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            DrawIcon(
              _themeModeIcon(mode),
              size: m.iconSize20,
              color: isSelected ? s.accent : s.textTertiary,
            ),
            SizedBox(width: m.kSpace8),
            // 标签吃字号族，界面字号拉到 2.0 时必须能被压，否则这颗 chip 会顶破 Wrap
            Flexible(
              child: Text(
                _themeModeLabel(mode),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyles.role(
                  context,
                  fontSize: m.fontSize13,
                  height: 1.5,
                  weight: isSelected ? FontWeight.w600 : FontWeight.w400,
                  color: isSelected ? s.accent : s.textPrimary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAccentSwatch(AppAccentPreset preset) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Obx(() {
      final selected = AppTheme.accentPresetObs.value == preset;
      // 选择圆点本身是非文字用途，亮/暗分别取该预设最鲜明的 accent。
      final swatch = preset.accentFor(s.isDark);
      return Semantics(
        selected: selected,
        button: true,
        label: '${preset.label}主题色',
        child: GestureDetector(
          key: ValueKey('accent-preset-${preset.id}'),
          onTap: () => _onAccentChanged(preset),
          child: AnimatedContainer(
            duration: AppMotion.base,
            curve: AppMotion.standardCurve,
            padding: EdgeInsets.symmetric(
              horizontal: m.kSpace12,
              vertical: m.kSpace10,
            ),
            decoration: BoxDecoration(
              color: selected ? s.accentContainer : s.surface,
              borderRadius: m.radius12,
              border: Border.all(
                color: selected ? s.accent : s.border,
                width: selected ? 1.5 : 1,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: m.kSpace18,
                  height: m.kSpace18,
                  decoration: BoxDecoration(
                    color: swatch,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: s.glassBorder,
                      width: m.strokeHairline,
                    ),
                  ),
                  child: selected
                      ? Icon(
                          Icons.check,
                          size: m.iconSize12,
                          color: s.accentOn,
                        )
                      : null,
                ),
                SizedBox(width: m.kSpace8),
                Text(
                  preset.label,
                  style: AppTextStyles.role(
                    context,
                    fontSize: m.fontSize13,
                    height: 1.4,
                    weight: selected ? FontWeight.w600 : FontWeight.w400,
                    color: selected ? s.accentText : s.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;

    return SingleChildScrollView(
      padding: mobileContentPadding(
        context,
        EdgeInsets.symmetric(horizontal: m.kSpace12, vertical: m.kSpace24),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionBadgeTitle('主题模式', icon: StrokeIcons.palette),
          SizedBox(height: m.kSpace12),
          Container(
            width: double.infinity,
            padding: EdgeInsets.all(m.kSpace16),
            decoration: AppCard.glassDecoration(
              context,
              borderRadius: m.radius12,
            ),
            child: Wrap(
              spacing: m.kSpace12,
              runSpacing: m.kSpace8,
              children: ThemeMode.values.map(_buildModeChip).toList(),
            ),
          ),
          SizedBox(height: m.kSpace24),
          SectionBadgeTitle('主题色', icon: StrokeIcons.colorLens),
          SizedBox(height: m.kSpace4),
          Text(
            '用于按钮、选中态、导航和强调文字；设置会自动保存',
            style: AppTextStyles.role(
              context,
              fontSize: m.fontSize12,
              height: 1.5,
              color: s.textTertiary,
            ),
          ),
          SizedBox(height: m.kSpace12),
          Container(
            width: double.infinity,
            padding: EdgeInsets.all(m.kSpace16),
            decoration: AppCard.glassDecoration(
              context,
              borderRadius: m.radius12,
            ),
            child: Wrap(
              spacing: m.kSpace12,
              runSpacing: m.kSpace8,
              children: AppAccentPreset.values.map(_buildAccentSwatch).toList(),
            ),
          ),
          SizedBox(height: m.kSpace24),
          SectionBadgeTitle('字号大小', icon: StrokeIcons.textFields),
          SizedBox(height: m.kSpace4),
          Text(
            '调整全局文本缩放比例，影响所有页面的文字大小',
            style: AppTextStyles.role(
              context,
              fontSize: m.fontSize12,
              height: 1.5,
              color: s.textTertiary,
            ),
          ),
          SizedBox(height: m.kSpace12),
          Container(
            width: double.infinity,
            padding: EdgeInsets.all(m.kSpace16),
            decoration: AppCard.glassDecoration(
              context,
              borderRadius: m.radius12,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Slider(
                        value: _fontScale,
                        min: 0.8,
                        max: 1.3,
                        divisions: 10,
                        label: '${(_fontScale * 100).round()}%',
                        onChanged: _onFontScaleChanged,
                      ),
                    ),
                    SizedBox(width: m.kSpace8),
                    Container(
                      padding: EdgeInsets.symmetric(horizontal: m.kSpace10, vertical: m.kSpace3),
                      decoration: BoxDecoration(
                        color: s.accentContainer,
                        borderRadius: m.radius999,
                      ),
                      child: Text(
                        '${(_fontScale * 100).round()}%',
                        maxLines: 1,
                        style: AppTextStyles.role(
                          context,
                          fontSize: m.fontSize12,
                          weight: FontWeight.w600,
                          color: s.accent,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          SizedBox(height: m.kSpace32),
          if (LiveFrost.supported) ...[
            SectionBadgeTitle('窗口效果', icon: StrokeIcons.waterDrop),
            SizedBox(height: m.kSpace4),
            Text(
              '开启后窗口底色实时透出并模糊桌面内容（磨砂质感）；关闭则使用不透明底色',
              style: AppTextStyles.role(
                context,
                fontSize: m.fontSize12,
                height: 1.5,
                color: s.textTertiary,
              ),
            ),
            SizedBox(height: m.kSpace12),
            Container(
              width: double.infinity,
              padding: EdgeInsets.symmetric(horizontal: m.kSpace16, vertical: m.kSpace8),
              decoration: AppCard.glassDecoration(
                context,
                borderRadius: m.radius12,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '实时半透明',
                      style: AppTextStyles.role(
                        context,
                        fontSize: m.fontSize14,
                        color: s.textPrimary,
                      ),
                    ),
                  ),
                  AppSwitch(
                    value: _liveTranslucent,
                    onChanged: _onLiveTranslucentChanged,
                  ),
                ],
              ),
            ),
            SizedBox(height: m.kSpace32),
          ],
          SectionBadgeTitle('预览样式', icon: StrokeIcons.preview),
          SizedBox(height: m.kSpace12),
          Container(
            width: double.infinity,
            padding: EdgeInsets.all(m.kSpace20),
            decoration: AppCard.glassDecoration(
              context,
              borderRadius: m.radius12,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('标题文本', style: theme.textTheme.headlineSmall),
                SizedBox(height: m.kSpace8),
                Text('正文示例：当前主题配色和字号大小将影响全局文本。', style: theme.textTheme.bodyMedium),
                SizedBox(height: m.kSpace16),
                Row(
                  children: [
                    ElevatedButton(onPressed: () {}, child: const Text('操作按钮')),
                    SizedBox(width: m.kSpace12),
                    OutlinedButton(onPressed: () {}, child: const Text('次要按钮')),
                    SizedBox(width: m.kSpace12),
                    TextButton(onPressed: () {}, child: const Text('文字按钮')),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
