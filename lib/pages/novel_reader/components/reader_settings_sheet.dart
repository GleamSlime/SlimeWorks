import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:slime_works/components/buttons/animated_button.dart';
import 'package:slime_works/core/services/reader_preferences.dart';
import 'package:slime_works/core/theme/app_colors.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/pages/novel_reader/components/reader_mobile_layout.dart';

class ReaderSettingsSlider extends StatefulWidget {
  const ReaderSettingsSlider({
    super.key,
    required this.value,
    required this.divisions,
    required this.onChanged,
    required this.paperColor,
    this.leading,
    this.trailing,
    this.thumbLabel,
  });

  final double value;
  final int divisions;
  final ValueChanged<double> onChanged;
  final Color paperColor;
  final Widget? leading;
  final Widget? trailing;
  final String? thumbLabel;

  @override
  State<ReaderSettingsSlider> createState() => _ReaderSettingsSliderState();
}

class _ReaderSettingsSliderState extends State<ReaderSettingsSlider> {
  double? _lastEmittedValue;

  void _update(double localX, double start, double width) {
    final raw = ((localX - start) / width).clamp(0.0, 1.0);
    final step = 1.0 / (widget.divisions - 1);
    final next = ((raw / step).round() * step).clamp(0.0, 1.0);
    if (_lastEmittedValue == null ||
        (next - _lastEmittedValue!).abs() > 0.0005) {
      HapticFeedback.selectionClick();
      _lastEmittedValue = next;
    }
    widget.onChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final height = m.kSpace32;
    final diameter = m.kSpace32;
    final foreground = AppReaderPaper.foregroundFor(widget.paperColor);
    final accent = AppReaderPaper.accentFor(widget.paperColor);
    final thumbText = AppReaderPaper.secondaryForegroundFor(widget.paperColor);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final start = diameter / 2;
        final trackWidth = (width - diameter).clamp(0.0, double.infinity);
        final center = start + trackWidth * widget.value.clamp(0.0, 1.0);

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (details) =>
              _update(details.localPosition.dx, start, trackWidth),
          onHorizontalDragStart: (details) =>
              _update(details.localPosition.dx, start, trackWidth),
          onHorizontalDragUpdate: (details) =>
              _update(details.localPosition.dx, start, trackWidth),
          child: SizedBox(
            height: height,
            child: Stack(
              clipBehavior: Clip.hardEdge,
              children: [
                Positioned(
                  left: 0,
                  bottom: 0,
                  width: width,
                  height: height,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: foreground.withValues(alpha: 0.06),
                      borderRadius: BorderRadius.circular(scaleR(20)),
                    ),
                  ),
                ),
                Positioned(
                  left: 0,
                  bottom: 0,
                  width: (center + m.kSpace12).clamp(0.0, width),
                  height: height,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(scaleR(20)),
                    ),
                  ),
                ),
                for (var i = 1; i < widget.divisions - 1; i++)
                  if (widget.divisions <= 33 &&
                      (i % ((widget.divisions - 1) ~/ 4) == 0))
                    Positioned(
                      left: width * (i / (widget.divisions - 1)) - m.kSpace2,
                      bottom: m.kSpace14,
                      child: Container(
                        width: m.kSpace4,
                        height: m.kSpace4,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: foreground.withValues(alpha: 0.12),
                        ),
                      ),
                    ),
                if (widget.leading != null)
                  Positioned(
                    left: 0,
                    bottom: 0,
                    height: height,
                    child: Center(child: widget.leading),
                  ),
                if (widget.trailing != null)
                  Positioned(
                    right: 0,
                    bottom: 0,
                    height: height,
                    child: Center(child: widget.trailing),
                  ),
                Positioned(
                  left: center - diameter / 2,
                  bottom: (height - diameter) / 2,
                  child: Container(
                    width: diameter,
                    height: diameter,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: widget.paperColor,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: foreground.withValues(alpha: 0.18),
                        width: m.strokeRegular,
                      ),
                    ),
                    child: Text(
                      widget.thumbLabel ?? '',
                      style: TextStyle(
                        fontSize: m.fontSize13,
                        color: thumbText,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class ReaderSettingsSheet extends StatefulWidget {
  const ReaderSettingsSheet({
    super.key,
    required this.fontSize,
    required this.lineHeightPixels,
    required this.paperColor,
    required this.onFontSizeChanged,
    required this.onLineHeightChanged,
    required this.onPaperColorChanged,
    this.curlPageTurn = true,
    this.onCurlPageTurnChanged,
  });

  final double fontSize;
  final double lineHeightPixels;
  final Color paperColor;
  final ValueChanged<double> onFontSizeChanged;
  final ValueChanged<double> onLineHeightChanged;
  final ValueChanged<Color> onPaperColorChanged;
  final bool curlPageTurn;
  final ValueChanged<bool>? onCurlPageTurnChanged;

  @override
  State<ReaderSettingsSheet> createState() => _ReaderSettingsSheetState();
}

class _ReaderColorPickerDialog extends StatefulWidget {
  const _ReaderColorPickerDialog({required this.initialColor});

  final Color initialColor;

  @override
  State<_ReaderColorPickerDialog> createState() =>
      _ReaderColorPickerDialogState();
}

class _ReaderColorPickerDialogState extends State<_ReaderColorPickerDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialColor
        .toARGB32()
        .toRadixString(16)
        .padLeft(8, '0')
        .substring(2)
        .toUpperCase(),
  );
  bool _invalid = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _apply() {
    final raw = _controller.text.trim().replaceFirst('#', '');
    if ((raw.length != 6 && raw.length != 8) ||
        !RegExp(r'^[0-9a-fA-F]+$').hasMatch(raw)) {
      setState(() => _invalid = true);
      return;
    }
    final value = int.parse(raw, radix: 16);
    Navigator.of(
      context,
    ).pop(Color(raw.length == 6 ? 0xFF000000 | value : value));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('自定义背景色'),
    content: TextField(
      key: const Key('reader-custom-color-hex'),
      controller: _controller,
      autofocus: true,
      maxLength: 8,
      decoration: InputDecoration(
        labelText: '十六进制色值',
        hintText: 'RRGGBB 或 AARRGGBB',
        errorText: _invalid ? '请输入 6 位或 8 位十六进制色值' : null,
      ),
      onChanged: (_) {
        if (_invalid) setState(() => _invalid = false);
      },
      onSubmitted: (_) => _apply(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('取消'),
      ),
      AnimatedButton(onTap: _apply, label: '应用'),
    ],
  );
}

class _ReaderSettingsSheetState extends State<ReaderSettingsSheet> {
  late double _fontSize = widget.fontSize;
  late double _lineHeight = widget.lineHeightPixels;
  late Color _paperColor = widget.paperColor;
  late bool _curlPageTurn = widget.curlPageTurn;

  void _setFont(double value) {
    final next = ReaderPreferences.fontSizeFromSlider(value);
    setState(() => _fontSize = next);
    widget.onFontSizeChanged(next);
    widget.onLineHeightChanged(_lineHeight / next);
  }

  void _setLine(double value) {
    final next = 28 + value * 32;
    setState(() => _lineHeight = next);
    widget.onLineHeightChanged(next / _fontSize);
  }

  @override
  Widget build(BuildContext context) {
    final semantic = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final accent = AppReaderPaper.accentFor(_paperColor);
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          scaleW(16),
          scaleW(16),
          scaleW(16),
          scaleW(8),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _title('字号大小', semantic),
            SizedBox(height: scaleW(16)),
            ReaderSettingsSlider(
              value: ReaderPreferences.fontSizeToSlider(_fontSize),
              divisions: ReaderPreferences.fontSizeDivisions + 1,
              onChanged: _setFont,
              paperColor: _paperColor,
              thumbLabel: _fontSize.toStringAsFixed(0),
              leading: SizedBox(
                width: scaleW(40),
                child: Center(
                  child: Text(
                    'A',
                    style: TextStyle(
                      fontSize: m.fontSize13,
                      fontWeight: FontWeight.bold,
                      color: semantic.textTertiary,
                    ),
                  ),
                ),
              ),
              trailing: SizedBox(
                width: scaleW(40),
                child: Center(
                  child: Text(
                    'A',
                    style: TextStyle(
                      fontSize: m.fontSize20,
                      fontWeight: FontWeight.bold,
                      color: semantic.textTertiary,
                    ),
                  ),
                ),
              ),
            ),
            SizedBox(height: scaleW(24)),
            _title('行间距', semantic),
            SizedBox(height: scaleW(16)),
            ReaderSettingsSlider(
              value: (_lineHeight - 28) / 32,
              divisions: 33,
              onChanged: _setLine,
              paperColor: _paperColor,
              thumbLabel: _lineHeight.toStringAsFixed(1),
              leading: SizedBox(
                width: scaleW(40),
                child: Center(
                  child: Text(
                    '紧',
                    style: TextStyle(
                      fontSize: m.fontSize14,
                      color: semantic.textTertiary,
                    ),
                  ),
                ),
              ),
              trailing: SizedBox(
                width: scaleW(40),
                child: Center(
                  child: Text(
                    '松',
                    style: TextStyle(
                      fontSize: m.fontSize14,
                      color: semantic.textTertiary,
                    ),
                  ),
                ),
              ),
            ),
            SizedBox(height: scaleW(24)),
            _title('背景色', semantic),
            SizedBox(height: scaleW(16)),
            Row(
              children: [
                for (final color in AppReaderPaper.presets) ...[
                  if (color != AppReaderPaper.presets.first)
                    SizedBox(width: scaleW(12)),
                  Expanded(
                    child: GestureDetector(
                      onTap: () {
                        setState(() => _paperColor = color);
                        widget.onPaperColorChanged(color);
                      },
                      child: Container(
                        height: scaleW(38),
                        decoration: BoxDecoration(
                          color: color,
                          borderRadius: BorderRadius.circular(scaleW(12)),
                          border: Border.all(
                            color: _paperColor == color
                                ? accent
                                : semantic.border,
                            width: _paperColor == color
                                ? scaleW(1)
                                : scaleW(0.5),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
            SizedBox(height: scaleW(12)),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => _showCustomColorPicker(context),
                icon: Icon(Icons.palette_outlined, size: m.iconSize18),
                label: const Text('自定义背景'),
              ),
            ),
            if (widget.onCurlPageTurnChanged != null &&
                ReaderMobileLayout.supportsCurlPageTurn()) ...[
              SizedBox(height: scaleW(20)),
              InkWell(
                borderRadius: BorderRadius.circular(scaleW(12)),
                onTap: () {
                  final next = !_curlPageTurn;
                  setState(() => _curlPageTurn = next);
                  widget.onCurlPageTurnChanged!(next);
                },
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '仿真翻页',
                        style: TextStyle(
                          fontSize: m.fontSize15,
                          fontWeight: FontWeight.w500,
                          color: semantic.textPrimary,
                        ),
                      ),
                    ),
                    Switch.adaptive(
                      value: _curlPageTurn,
                      onChanged: (value) {
                        setState(() => _curlPageTurn = value);
                        widget.onCurlPageTurnChanged!(value);
                      },
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _showCustomColorPicker(BuildContext context) async {
    final selected = await showDialog<Color>(
      context: context,
      builder: (_) => _ReaderColorPickerDialog(initialColor: _paperColor),
    );
    if (selected == null || !mounted) return;
    setState(() => _paperColor = selected);
    widget.onPaperColorChanged(selected);
  }

  Widget _title(String text, AppSemantic semantic) => Text(
    text,
    style: TextStyle(
      fontSize: AppTheme.metrics.fontSize16,
      fontWeight: FontWeight.w500,
      color: semantic.textPrimary,
    ),
  );
}
