import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:slime_works/components/buttons/animated_button.dart';
import 'package:slime_works/components/window/screen_chrome.dart';
import 'package:slime_works/core/provider/screen_chrome.dart';
import 'package:slime_works/core/feedback/app_feedback.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/local_codec_tools.dart';
import 'package:slime_works/core/utils/size_utils.dart';

/// 纯本地 Base64 / 哈希 / JSON 小工具页，不访问节点数据。
class LocalToolsScreen extends StatefulWidget {
  const LocalToolsScreen({super.key});

  @override
  State<LocalToolsScreen> createState() => _LocalToolsScreenState();
}

class _LocalToolsScreenState extends State<LocalToolsScreen> {
  final TextEditingController _base64Input = TextEditingController();
  final TextEditingController _base64Output = TextEditingController();
  final TextEditingController _hashInput = TextEditingController();
  final TextEditingController _hashOutput = TextEditingController();
  final TextEditingController _jsonInput = TextEditingController();
  final TextEditingController _jsonOutput = TextEditingController();

  LocalHashAlgorithm _hashAlgorithm = LocalHashAlgorithm.sha256;
  String? _base64Error;
  String? _jsonError;

  @override
  void dispose() {
    _base64Input.dispose();
    _base64Output.dispose();
    _hashInput.dispose();
    _hashOutput.dispose();
    _jsonInput.dispose();
    _jsonOutput.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return ScreenChrome(
      data: ScreenChromeData(title: '本地小工具', mobileBodyHandlesInsets: true),
      child: SingleChildScrollView(
        padding: EdgeInsets.all(m.kSpace24),
        child: Align(
          alignment: Alignment.topLeft,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: scaleW(880)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildBase64Card(context),
                SizedBox(height: m.kSpace16),
                _buildHashCard(context),
                SizedBox(height: m.kSpace16),
                _buildJsonCard(context),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBase64Card(BuildContext context) {
    final m = AppTheme.metrics;
    return _ToolCard(
      title: 'Base64 编解码',
      description: '按 UTF-8 文本编码或解码，兼容 URL-safe 与缺失填充。',
      children: [
        TextField(
          key: const ValueKey('local-tools-base64-input'),
          controller: _base64Input,
          minLines: 3,
          maxLines: 6,
          decoration: const InputDecoration(labelText: '输入内容', hintText: '输入文本或 Base64 字符串'),
        ),
        SizedBox(height: m.kSpace12),
        Wrap(
          spacing: m.kSpace8,
          runSpacing: m.kSpace8,
          children: [
            AnimatedButton(
              key: const ValueKey('local-tools-base64-encode'),
              onTap: () => _runBase64(encode: true),
              label: '编码',
            ),
            OutlinedButton(
              key: const ValueKey('local-tools-base64-decode'),
              onPressed: () => _runBase64(encode: false),
              child: const Text('解码'),
            ),
          ],
        ),
        SizedBox(height: m.kSpace12),
        _buildOutputField(
          context,
          key: const ValueKey('local-tools-base64-output'),
          controller: _base64Output,
          error: _base64Error,
        ),
      ],
    );
  }

  Widget _buildHashCard(BuildContext context) {
    final m = AppTheme.metrics;
    return _ToolCard(
      title: '哈希摘要',
      description: '计算文本 UTF-8 字节的十六进制摘要。',
      children: [
        TextField(
          key: const ValueKey('local-tools-hash-input'),
          controller: _hashInput,
          minLines: 2,
          maxLines: 5,
          decoration: const InputDecoration(labelText: '输入内容', hintText: '输入待计算哈希的文本'),
        ),
        SizedBox(height: m.kSpace12),
        Wrap(
          spacing: m.kSpace8,
          runSpacing: m.kSpace8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final algorithm in LocalHashAlgorithm.values)
              ChoiceChip(
                key: ValueKey('local-tools-hash-${algorithm.name}'),
                label: Text(algorithm.label),
                selected: _hashAlgorithm == algorithm,
                onSelected: (_) => setState(() => _hashAlgorithm = algorithm),
              ),
            AnimatedButton(
              key: const ValueKey('local-tools-hash-run'),
              onTap: _runHash,
              label: '计算',
            ),
          ],
        ),
        SizedBox(height: m.kSpace12),
        _buildOutputField(
          context,
          key: const ValueKey('local-tools-hash-output'),
          controller: _hashOutput,
        ),
      ],
    );
  }

  Widget _buildJsonCard(BuildContext context) {
    final m = AppTheme.metrics;
    return _ToolCard(
      title: 'JSON 格式化',
      description: '校验并格式化或压缩 JSON 文本。',
      children: [
        TextField(
          key: const ValueKey('local-tools-json-input'),
          controller: _jsonInput,
          minLines: 3,
          maxLines: 8,
          decoration: const InputDecoration(labelText: 'JSON 输入', hintText: '{"key":"value"}'),
        ),
        SizedBox(height: m.kSpace12),
        Wrap(
          spacing: m.kSpace8,
          runSpacing: m.kSpace8,
          children: [
            AnimatedButton(
              key: const ValueKey('local-tools-json-format'),
              onTap: () => _runJson(format: true),
              label: '格式化',
            ),
            OutlinedButton(
              key: const ValueKey('local-tools-json-minify'),
              onPressed: () => _runJson(format: false),
              child: const Text('压缩'),
            ),
          ],
        ),
        SizedBox(height: m.kSpace12),
        _buildOutputField(
          context,
          key: const ValueKey('local-tools-json-output'),
          controller: _jsonOutput,
          error: _jsonError,
          maxLines: 10,
        ),
      ],
    );
  }

  Widget _buildOutputField(
    BuildContext context, {
    required Key key,
    required TextEditingController controller,
    String? error,
    int maxLines = 4,
  }) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          key: key,
          controller: controller,
          readOnly: true,
          minLines: 1,
          maxLines: maxLines,
          decoration: InputDecoration(
            labelText: '结果',
            suffixIcon: IconButton(
              tooltip: '复制结果',
              onPressed: controller.text.isEmpty ? null : () => _copyOutput(controller.text),
              icon: const Icon(Icons.copy_rounded),
            ),
          ),
        ),
        if (error != null) ...[
          SizedBox(height: m.kSpace6),
          Text(
            error,
            style: AppTextStyles.role(
              context,
              fontSize: m.fontSize12,
              height: 1.6,
              color: s.danger.color,
            ),
          ),
        ],
      ],
    );
  }

  void _runBase64({required bool encode}) {
    try {
      final result = encode
          ? encodeBase64Text(_base64Input.text)
          : decodeBase64Text(_base64Input.text);
      setState(() {
        _base64Error = null;
        _base64Output.text = result;
      });
    } on FormatException catch (error) {
      setState(() {
        _base64Error = error.message;
        _base64Output.text = '';
      });
    }
  }

  void _runHash() {
    setState(() {
      _hashOutput.text = computeHashText(_hashInput.text, _hashAlgorithm);
    });
  }

  void _runJson({required bool format}) {
    try {
      final result = format
          ? formatJsonText(_jsonInput.text)
          : minifyJsonText(_jsonInput.text);
      setState(() {
        _jsonError = null;
        _jsonOutput.text = result;
      });
    } on FormatException catch (error) {
      setState(() {
        _jsonError = error.message;
        _jsonOutput.text = '';
      });
    }
  }

  Future<void> _copyOutput(String text) async {
    if (text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    AppFeedback.success('已复制结果');
  }
}

class _ToolCard extends StatelessWidget {
  final String title;
  final String description;
  final List<Widget> children;

  const _ToolCard({
    required this.title,
    required this.description,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return Card(
      child: Padding(
        padding: EdgeInsets.all(m.kSpace20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: AppTextStyles.cardTitle(context)),
            SizedBox(height: m.kSpace4),
            Text(description, style: AppTextStyles.caption(context)),
            SizedBox(height: m.kSpace16),
            ...children,
          ],
        ),
      ),
    );
  }
}
