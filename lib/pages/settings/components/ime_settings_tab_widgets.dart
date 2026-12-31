part of 'ime_settings_tab.dart';

/// 通用信息条：警告/错误文案的轻量底板。
class _InfoBanner extends StatelessWidget {
  const _InfoBanner({required this.text, this.tone = Tone.warning});

  final String text;
  final Tone tone;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final color = resolveToneColor(s, tone);
    final role = resolveToneRole(s, tone);
    return Container(
      width: double.infinity,
      padding: EdgeInsets.symmetric(
        horizontal: m.kSpace10,
        vertical: m.kSpace8,
      ),
      decoration: BoxDecoration(
        color: role?.container ?? s.surfaceSunken,
        borderRadius: m.radius8,
        border: Border.all(
          color: role?.containerBorder ?? s.hairline,
          width: m.strokeHairline,
        ),
      ),
      child: Text(
        text,
        style: AppTextStyles.role(
          context,
          fontSize: m.fontSize12,
          color: role?.onContainer ?? color,
          height: 1.5,
        ),
      ),
    );
  }
}

/// 「标签：值」一行。
class _KeyValueLine extends StatelessWidget {
  const _KeyValueLine({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Padding(
      padding: EdgeInsets.symmetric(vertical: m.kSpace2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: scaleW(104),
            child: Text(
              label,
              style: AppTextStyles.role(
                context,
                fontSize: m.fontSize12,
                color: s.textTertiary,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: AppTextStyles.role(
                context,
                fontSize: m.fontSize12,
                color: s.textSecondary,
                height: 1.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 指标块：小标题 + 数值。
class _MetricText extends StatelessWidget {
  const _MetricText({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text(
          '$label ',
          style: AppTextStyles.role(
            context,
            fontSize: m.fontSize12,
            color: s.textTertiary,
          ),
        ),
        Text(
          value,
          style: AppTextStyles.role(
            context,
            fontSize: m.fontSize15,
            weight: FontWeight.w600,
            color: s.textPrimary,
          ),
        ),
      ],
    );
  }
}

/// 排序参数编辑弹窗：带范围校验与恢复默认，确认后返回新配置。
class _RankingEditDialog extends StatefulWidget {
  const _RankingEditDialog({required this.initial});

  final ImeRankingConfig initial;

  @override
  State<_RankingEditDialog> createState() => _RankingEditDialogState();
}

class _RankingEditDialogState extends State<_RankingEditDialog> {
  late final TextEditingController _alpha;
  late final TextEditingController _beta;
  late final TextEditingController _gamma;
  late final TextEditingController _halfLife;
  String? _error;

  @override
  void initState() {
    super.initState();
    _alpha = TextEditingController(text: _fmt(widget.initial.alpha));
    _beta = TextEditingController(text: _fmt(widget.initial.beta));
    _gamma = TextEditingController(text: _fmt(widget.initial.gamma));
    _halfLife = TextEditingController(text: _fmt(widget.initial.halfLifeDays));
  }

  @override
  void dispose() {
    _alpha.dispose();
    _beta.dispose();
    _gamma.dispose();
    _halfLife.dispose();
    super.dispose();
  }

  static String _fmt(double value) {
    if (value == value.roundToDouble()) return value.toStringAsFixed(1);
    return value.toStringAsFixed(4).replaceFirst(RegExp(r'0+$'), '');
  }

  void _restoreDefaults() {
    const defaults = ImeRankingConfig.defaults;
    _alpha.text = _fmt(defaults.alpha);
    _beta.text = _fmt(defaults.beta);
    _gamma.text = _fmt(defaults.gamma);
    _halfLife.text = _fmt(defaults.halfLifeDays);
    setState(() => _error = null);
  }

  void _submit() {
    final alpha = double.tryParse(_alpha.text.trim());
    final beta = double.tryParse(_beta.text.trim());
    final gamma = double.tryParse(_gamma.text.trim());
    final halfLife = double.tryParse(_halfLife.text.trim());
    if (alpha == null || beta == null || gamma == null || halfLife == null) {
      setState(() => _error = '请输入有效数字');
      return;
    }
    final config = ImeRankingConfig(
      alpha: alpha,
      beta: beta,
      gamma: gamma,
      halfLifeDays: halfLife,
    );
    final error = config.validate();
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    Navigator.of(context).pop(config);
  }

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return AlertDialog(
      title: const Text('编辑排序参数'),
      content: SizedBox(
        width: scaleW(360),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '权重范围 0–10，半衰期 1–365 天；默认 α=1.0、β=0.6、γ=0.25、半衰期 30 天。',
                style: AppTextStyles.role(
                  context,
                  fontSize: m.fontSize12,
                  color: s.textTertiary,
                  height: 1.5,
                ),
              ),
              SizedBox(height: m.kSpace12),
              _field(
                key: const ValueKey('ime-ranking-alpha'),
                controller: _alpha,
                label: 'α（词频权重）',
              ),
              _field(
                key: const ValueKey('ime-ranking-beta'),
                controller: _beta,
                label: 'β（上下文加成）',
              ),
              _field(
                key: const ValueKey('ime-ranking-gamma'),
                controller: _gamma,
                label: 'γ（近期增益）',
              ),
              _field(
                key: const ValueKey('ime-ranking-half-life'),
                controller: _halfLife,
                label: '半衰期（天）',
              ),
              if (_error != null) ...[
                SizedBox(height: m.kSpace4),
                Text(
                  _error!,
                  key: const ValueKey('ime-ranking-error'),
                  style: AppTextStyles.role(
                    context,
                    fontSize: m.fontSize12,
                    color: s.danger.color,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('ime-ranking-reset'),
          onPressed: _restoreDefaults,
          child: const Text('恢复默认'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        ElevatedButton(
          key: const ValueKey('ime-ranking-save'),
          onPressed: _submit,
          child: const Text('保存'),
        ),
      ],
    );
  }

  Widget _field({
    required Key key,
    required TextEditingController controller,
    required String label,
  }) {
    final m = AppTheme.metrics;
    return Padding(
      padding: EdgeInsets.only(bottom: m.kSpace8),
      child: AppTextField(
        key: key,
        controller: controller,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: InputDecoration(labelText: label),
      ),
    );
  }
}

/// 剪切板保留策略编辑弹窗：条数 1–5000、天数 1–365。
class _ClipboardConfigDialog extends StatefulWidget {
  const _ClipboardConfigDialog({required this.initial});

  final ClipboardConfig initial;

  @override
  State<_ClipboardConfigDialog> createState() => _ClipboardConfigDialogState();
}

class _ClipboardConfigDialogState extends State<_ClipboardConfigDialog> {
  late final TextEditingController _maxItems;
  late final TextEditingController _retentionDays;
  String? _error;

  @override
  void initState() {
    super.initState();
    _maxItems = TextEditingController(text: '${widget.initial.maxItems}');
    _retentionDays = TextEditingController(
      text: '${widget.initial.retentionDays}',
    );
  }

  @override
  void dispose() {
    _maxItems.dispose();
    _retentionDays.dispose();
    super.dispose();
  }

  void _submit() {
    final maxItems = int.tryParse(_maxItems.text.trim());
    final retentionDays = int.tryParse(_retentionDays.text.trim());
    if (maxItems == null || retentionDays == null) {
      setState(() => _error = '请输入有效整数');
      return;
    }
    final error = ClipboardConfig.validateValues(
      maxItems: maxItems,
      retentionDays: retentionDays,
    );
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    Navigator.of(
      context,
    ).pop(ClipboardConfig(maxItems: maxItems, retentionDays: retentionDays));
  }

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return AlertDialog(
      title: const Text('编辑剪切板保留策略'),
      content: SizedBox(
        width: scaleW(320),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '默认保留 100 条 / 7 天；条数范围 1–5000，天数范围 1–365。',
              style: AppTextStyles.role(
                context,
                fontSize: m.fontSize12,
                color: s.textTertiary,
                height: 1.5,
              ),
            ),
            SizedBox(height: m.kSpace12),
            AppTextField(
              key: const ValueKey('clipboard-config-max-items'),
              controller: _maxItems,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: '保留条数'),
            ),
            SizedBox(height: m.kSpace8),
            AppTextField(
              key: const ValueKey('clipboard-config-retention-days'),
              controller: _retentionDays,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: '保留天数'),
            ),
            if (_error != null) ...[
              SizedBox(height: m.kSpace8),
              Text(
                _error!,
                key: const ValueKey('clipboard-config-error'),
                style: AppTextStyles.role(
                  context,
                  fontSize: m.fontSize12,
                  color: s.danger.color,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        ElevatedButton(
          key: const ValueKey('clipboard-config-save'),
          onPressed: _submit,
          child: const Text('保存'),
        ),
      ],
    );
  }
}
