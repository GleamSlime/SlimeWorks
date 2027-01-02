import 'dart:io';

import 'package:file_picker/file_picker.dart';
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
import 'package:slime_works/core/services/ime/theme_pack_service.dart';
import 'package:slime_works/core/feedback/app_feedback.dart';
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
  List<ThemePack> _skinPacks = const [];
  bool _skinBusy = false;

  @override
  void initState() {
    super.initState();
    _themeMode = AppTheme.themeModeObs.value;
    _fontScale = AppTheme.fontScaleObs.value;
    _loadLiveTranslucent();
    _loadSkinWorkshop();
  }

  Future<void> _loadSkinWorkshop() async {
    final packs = await ThemePack.listLocalWorkshop();
    if (mounted) setState(() => _skinPacks = packs);
  }

  /// 导出当前内置皮肤包（slime_works / black_cat_pink 同构 JSON）。
  Future<void> _exportSkinPack() async {
    if (_skinBusy) return;
    setState(() => _skinBusy = true);
    try {
      final pack = _builtinSkinPack(AppTheme.accentPresetObs.value.name);
      final path = await FilePicker.platform.saveFile(
        dialogTitle: '导出输入法皮肤包',
        fileName: 'slimeworks_${pack.id}.json',
        type: FileType.custom,
        allowedExtensions: const ['json'],
      );
      if (path == null) return;
      final target = path.endsWith('.json') ? path : '$path.json';
      final ok = await pack.exportToFile(target);
      if (ok) {
        AppFeedback.success('皮肤包已导出', body: target);
      } else {
        AppFeedback.warning('导出失败', body: '无法写入目标路径');
      }
    } catch (e) {
      AppFeedback.error('导出失败', body: '$e');
    } finally {
      if (mounted) setState(() => _skinBusy = false);
    }
  }

  /// 本地导入皮肤包：校验 JSON → 写入本地皮肤工坊并弹出预览。
  Future<void> _importSkinPack() async {
    if (_skinBusy) return;
    setState(() => _skinBusy = true);
    try {
      final result = await FilePicker.platform.pickFiles(
        dialogTitle: '选择输入法皮肤包（*.json）',
        type: FileType.custom,
        allowedExtensions: const ['json'],
        withData: true,
      );
      final file = result?.files.singleOrNull;
      if (file == null) return;
      String? raw;
      if (file.bytes != null) {
        raw = String.fromCharCodes(file.bytes!);
      } else if (file.path != null) {
        raw = await File(file.path!).readAsString();
      }
      final pack = raw == null ? null : ThemePack.parse(raw);
      if (pack == null) {
        AppFeedback.error('皮肤包格式不合法', body: '需要 schema_version=1、合法 id 与亮/暗两套完整色板');
        return;
      }
      final savedPath = await pack.saveToLocalWorkshop();
      await _loadSkinWorkshop();
      if (mounted) await _showSkinPreview(pack, savedPath: savedPath);
    } catch (e) {
      AppFeedback.error('导入失败', body: '$e');
    } finally {
      if (mounted) setState(() => _skinBusy = false);
    }
  }

  /// 预览工坊：按亮/暗两套色板渲染迷你键盘与候选胶囊预览。
  Future<void> _showSkinPreview(ThemePack pack, {String? savedPath}) async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        final s = AppSemantic.of(dialogContext);
        final m = AppTheme.metrics;
        Widget preview(ThemePackPalette p, String label) {
          final bg = _parseHex(p.background);
          final key = _parseHex(p.keyBackground);
          final fn = _parseHex(p.functionKeyBackground);
          final accent = _parseHex(p.accent);
          final text = _parseHex(p.keyText);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: AppTextStyles.role(dialogContext, fontSize: m.fontSize12, color: s.textSecondary)),
              SizedBox(height: m.kSpace6),
              Container(
                padding: EdgeInsets.all(m.kSpace10),
                decoration: BoxDecoration(color: bg, borderRadius: m.radius12),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Container(
                            padding: EdgeInsets.symmetric(horizontal: m.kSpace8, vertical: m.kSpace6),
                            decoration: BoxDecoration(color: accent, borderRadius: m.radius999),
                            child: Text('候选一', textAlign: TextAlign.center, style: TextStyle(fontSize: m.fontSize12, color: _parseHex(p.candidateSelectedText))),
                          ),
                        ),
                        SizedBox(width: m.kSpace6),
                        Text('候选二', style: TextStyle(fontSize: m.fontSize12, color: text)),
                        SizedBox(width: m.kSpace6),
                        Text('候选三', style: TextStyle(fontSize: m.fontSize12, color: _parseHex(p.textSecondary))),
                      ],
                    ),
                    SizedBox(height: m.kSpace8),
                    Row(
                      children: [
                        for (final item in ['Q', 'W', 'E']) ...[
                          Expanded(
                            child: Container(
                              height: 28,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(color: key, borderRadius: m.radius8),
                              child: Text(item, style: TextStyle(fontSize: m.fontSize13, color: text)),
                            ),
                          ),
                          SizedBox(width: m.kSpace6),
                        ],
                        Expanded(
                          child: Container(
                            height: 28,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(color: fn, borderRadius: m.radius8),
                            child: Text('⌫', style: TextStyle(fontSize: m.fontSize13, color: text)),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          );
        }

        return AlertDialog(
          title: Text('皮肤预览 · ${pack.name}'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('id: ${pack.id}', style: AppTextStyles.role(dialogContext, fontSize: m.fontSize12, color: s.textTertiary)),
                if (savedPath != null) Text('已保存到本地工坊：$savedPath', style: AppTextStyles.role(dialogContext, fontSize: m.fontSize11, color: s.textTertiary)),
                SizedBox(height: m.kSpace12),
                preview(pack.light, '亮色'),
                SizedBox(height: m.kSpace12),
                preview(pack.dark, '暗色'),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(dialogContext).pop(), child: const Text('完成')),
          ],
        );
      },
    );
  }

  Color _parseHex(String raw) {
    var hex = raw.replaceFirst('#', '');
    if (hex.length == 3) hex = hex.split('').map((c) => '$c$c').join();
    if (hex.length == 6) hex = 'FF$hex';
    final value = int.tryParse(hex.length == 8 ? hex.substring(6) + hex.substring(0, 6) : hex, radix: 16);
    return Color(value ?? 0xFF888888);
  }

  /// 生成与内置主题同构的皮肤包（导出用）。
  ThemePack _builtinSkinPack(String accentName) {
    const light = ThemePackPalette(
      background: '#F5F6F3', keyBackground: '#FFFFFF', functionKeyBackground: '#E8EAE6',
      keyPressed: '#D9E8DC', keyText: '#1F2A24', textSecondary: '#65706A',
      candidateBackground: '#FFFFFF', candidateSelectedBackground: '#2F8F5B', candidateSelectedText: '#FFFFFF',
      accent: '#2F8F5B', border: '#DDE2DC', shadow: '#1F2A241F', cornerRadiusKey: 9, cornerRadiusCandidate: 14,
    );
    const dark = ThemePackPalette(
      background: '#171A18', keyBackground: '#242925', functionKeyBackground: '#30352F',
      keyPressed: '#2F8F5B', keyText: '#F2F5F2', textSecondary: '#A4AEA7',
      candidateBackground: '#242925', candidateSelectedBackground: '#3FAE73', candidateSelectedText: '#0E1711',
      accent: '#3FAE73', border: '#3A413B', shadow: '#00000059', cornerRadiusKey: 9, cornerRadiusCandidate: 14,
    );
    return ThemePack(
      schemaVersion: ThemePack.supportedSchemaVersion,
      id: 'slime_works',
      name: 'SlimeWorks 协调',
      light: light,
      dark: dark,
      appAccentPreset: accentName,
    );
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
          border: Border.all(color: isSelected ? s.accent : s.border, width: isSelected ? 1.5 : 1),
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

  Widget _skinActionChip({required Key key, required String label, VoidCallback? onTap}) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return GestureDetector(
      key: key,
      onTap: onTap,
      child: Opacity(
        opacity: onTap == null ? 0.5 : 1,
        child: Container(
          padding: EdgeInsets.symmetric(horizontal: m.kSpace12, vertical: m.kSpace8),
          decoration: BoxDecoration(
            color: s.accentContainer,
            borderRadius: m.radius999,
          ),
          child: Text(
            label,
            style: AppTextStyles.role(context, fontSize: m.fontSize13, weight: FontWeight.w600, color: s.accent),
          ),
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
            padding: EdgeInsets.symmetric(horizontal: m.kSpace12, vertical: m.kSpace10),
            decoration: BoxDecoration(
              color: selected ? s.accentContainer : s.surface,
              borderRadius: m.radius12,
              border: Border.all(color: selected ? s.accent : s.border, width: selected ? 1.5 : 1),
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
                    border: Border.all(color: s.glassBorder, width: m.strokeHairline),
                  ),
                  child: selected ? Icon(Icons.check, size: m.iconSize12, color: s.accentOn) : null,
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
            decoration: AppCard.glassDecoration(context, borderRadius: m.radius12),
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
            decoration: AppCard.glassDecoration(context, borderRadius: m.radius12),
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
            decoration: AppCard.glassDecoration(context, borderRadius: m.radius12),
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
          SizedBox(height: m.kSpace24),
          SectionBadgeTitle('输入法皮肤包', icon: StrokeIcons.palette),
          SizedBox(height: m.kSpace4),
          Text(
            '导入/导出与输入法共享的皮肤包 JSON（schema_version=1，亮/暗两套完整色板）；导入后可预览迷你键盘效果并保存到本地皮肤工坊',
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
            decoration: AppCard.glassDecoration(context, borderRadius: m.radius12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: m.kSpace10,
                  runSpacing: m.kSpace8,
                  children: [
                    _skinActionChip(
                      key: const ValueKey('skin-export-pack'),
                      label: '导出当前皮肤包',
                      onTap: _skinBusy ? null : _exportSkinPack,
                    ),
                    _skinActionChip(
                      key: const ValueKey('skin-import-pack'),
                      label: '导入皮肤包并预览',
                      onTap: _skinBusy ? null : _importSkinPack,
                    ),
                  ],
                ),
                if (_skinPacks.isNotEmpty) ...[
                  SizedBox(height: m.kSpace12),
                  Text(
                    '本地皮肤工坊（${_skinPacks.length}）',
                    style: AppTextStyles.role(context, fontSize: m.fontSize12, color: s.textSecondary),
                  ),
                  SizedBox(height: m.kSpace6),
                  Wrap(
                    spacing: m.kSpace8,
                    runSpacing: m.kSpace8,
                    children: [
                      for (final pack in _skinPacks)
                        GestureDetector(
                          key: ValueKey('skin-pack-${pack.id}'),
                          onTap: () => _showSkinPreview(pack),
                          child: Container(
                            padding: EdgeInsets.symmetric(horizontal: m.kSpace10, vertical: m.kSpace6),
                            decoration: BoxDecoration(
                              color: _parseHex(pack.light.keyBackground),
                              borderRadius: m.radius999,
                              border: Border.all(color: _parseHex(pack.light.border)),
                            ),
                            child: Text(
                              '${pack.name} · ${pack.id}',
                              style: TextStyle(fontSize: m.fontSize12, color: _parseHex(pack.light.keyText)),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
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
              decoration: AppCard.glassDecoration(context, borderRadius: m.radius12),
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
                  AppSwitch(value: _liveTranslucent, onChanged: _onLiveTranslucentChanged),
                ],
              ),
            ),
            SizedBox(height: m.kSpace32),
          ],
        ],
      ),
    );
  }
}
