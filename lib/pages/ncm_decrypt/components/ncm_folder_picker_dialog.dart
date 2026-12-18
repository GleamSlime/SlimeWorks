import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:slime_works/core/feedback/app_feedback.dart';
import 'package:slime_works/core/feedback/feedback_portal.dart';
import 'package:slime_works/core/feedback/feedback_store.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/ncm_decrypt_service.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';

class NcmFolderPickerDialog extends StatefulWidget {
  const NcmFolderPickerDialog({super.key});

  @override
  State<NcmFolderPickerDialog> createState() => _NcmFolderPickerDialogState();
}

class _NcmFolderPickerDialogState extends State<NcmFolderPickerDialog> {
  final Object _feedbackOwner = Object();
  final GlobalKey _localFeedbackKey = GlobalKey();
  String? _selectedDir;
  String? _selectedFile;
  String? _outputDir;
  bool _deleteAfterDecrypt = false;
  bool _isScanning = false;
  List<NcmFileInfo> _scannedFiles = [];
  int _totalSize = 0;

  @override
  void dispose() {
    FeedbackStore.instance.clearOwner(_feedbackOwner);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);

    return AlertDialog(
      title: const Text('NCM 解密'),
      content: SizedBox(
        width: scaleW(480),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            FeedbackScopeHost(
              owner: _feedbackOwner,
              child: LocalFeedbackHost(
                key: _localFeedbackKey,
                owner: _feedbackOwner,
              ),
            ),
            // 选择文件夹或单个 NCM 文件
            Text('选择包含 NCM 文件的文件夹或单个 .ncm 文件', style: AppTextStyles.body(context)),
            SizedBox(height: m.kSpace12),
            Text(
              _selectedFile ?? _selectedDir ?? '未选择文件夹或文件',
              key: const ValueKey('ncm-source-path'),
              // 路径选定后就是内容，从占位的三档提到二档，和"未选择"区分开
              style: AppTextStyles.role(
                context,
                fontSize: m.fontSize12,
                height: 1.6,
                color: (_selectedFile ?? _selectedDir) != null ? s.textSecondary : s.textTertiary,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            SizedBox(height: m.kSpace8),
            Wrap(
              spacing: m.kSpace8,
              runSpacing: m.kSpace8,
              children: [
                OutlinedButton.icon(
                  key: const ValueKey('ncm-source-pick'),
                  onPressed: _isScanning ? null : _pickFolder,
                  icon: DrawIcon(StrokeIcons.folderOpen, size: m.iconSize18),
                  label: const Text('选文件夹'),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('ncm-file-pick'),
                  onPressed: _isScanning ? null : _pickFile,
                  icon: DrawIcon(StrokeIcons.audioFile, size: m.iconSize18),
                  label: const Text('选择单个 .ncm 文件'),
                ),
              ],
            ),
            SizedBox(height: m.kSpace16),

            // 输出目录：留空时与源文件夹相同
            Text('输出目录（可选）', style: AppTextStyles.body(context)),
            SizedBox(height: m.kSpace8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    _outputDir ?? '与源文件夹相同',
                    key: const ValueKey('ncm-output-path'),
                    style: AppTextStyles.role(
                      context,
                      fontSize: m.fontSize12,
                      height: 1.6,
                      color: _outputDir != null ? s.textSecondary : s.textTertiary,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (_outputDir != null) ...[
                  SizedBox(width: m.kSpace4),
                  TextButton(
                    key: const ValueKey('ncm-output-clear'),
                    onPressed: _isScanning ? null : () => setState(() => _outputDir = null),
                    child: const Text('恢复默认'),
                  ),
                ],
                SizedBox(width: m.kSpace8),
                OutlinedButton.icon(
                  key: const ValueKey('ncm-output-pick'),
                  onPressed: _isScanning ? null : _pickOutputDir,
                  icon: DrawIcon(StrokeIcons.folderOpen, size: m.iconSize18),
                  label: const Text('选择'),
                ),
              ],
            ),
            SizedBox(height: m.kSpace16),

            // 删除源文件选项
            CheckboxListTile(
              value: _deleteAfterDecrypt,
              onChanged: (v) => setState(() => _deleteAfterDecrypt = v ?? false),
              title: const Text('解密成功后删除源 NCM 文件'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              dense: true,
            ),
            if (_deleteAfterDecrypt)
              Padding(
                padding: EdgeInsets.only(bottom: m.kSpace8),
                child: Text(
                  _outputDir == null
                      ? '将先写入音频文件，成功后再删除源目录中的 NCM 文件'
                      : '将先写入输出目录，成功后再删除源目录中的 NCM 文件',
                  style: AppTextStyles.role(
                    context,
                    fontSize: m.fontSize12,
                    height: 1.6,
                    color: s.warning.onContainer,
                  ),
                ),
              ),
            SizedBox(height: m.kSpace12),

            // 扫描结果
            if (_isScanning)
              Center(
                child: Padding(
                  padding: EdgeInsets.all(m.kSpace16),
                  child: CircularProgressIndicator(strokeWidth: AppTheme.metrics.strokeRegular),
                ),
              )
            else if (_scannedFiles.isNotEmpty) ...[
              Container(
                padding: EdgeInsets.all(m.kSpace12),
                decoration: BoxDecoration(
                  color: s.accentContainer,
                  borderRadius: m.radius8,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _selectedFile != null
                          ? '已选择 1 个 NCM 文件'
                          : '发现 ${_scannedFiles.length} 个 NCM 文件',
                      style: AppTextStyles.cardTitle(context),
                    ),
                    SizedBox(height: m.kSpace4),
                    Text(
                      '总大小: ${_formatFileSize(_totalSize)}',
                      style: AppTextStyles.role(
                        context,
                        fontSize: m.fontSize12,
                        height: 1.6,
                        color: s.textTertiary,
                      ),
                    ),
                  ],
                ),
              ),
              SizedBox(height: m.kSpace8),
              // 文件列表预览（最多显示 5 个）
              ..._scannedFiles.take(5).map(
                    (f) => Padding(
                      padding: EdgeInsets.symmetric(vertical: m.kSpace2),
                      child: Row(
                        children: [
                          DrawIcon(StrokeIcons.audioFile, size: m.iconSize16, color: s.textTertiary),
                          SizedBox(width: m.kSpace8),
                          Expanded(
                            child: Text(
                              f.fileName,
                              style: AppTextStyles.role(
                                context,
                                fontSize: m.fontSize12,
                                height: 1.6,
                                color: s.textTertiary,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          SizedBox(width: m.kSpace8),
                          Text(
                            _formatFileSize(f.fileSize),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyles.role(
                              context,
                              fontSize: m.fontSize12,
                              height: 1.6,
                              color: s.textTertiary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              if (_scannedFiles.length > 5)
                Padding(
                  padding: EdgeInsets.only(top: m.kSpace4),
                  child: Text(
                    '...还有 ${_scannedFiles.length - 5} 个文件',
                    style: AppTextStyles.role(
                      context,
                      fontSize: m.fontSize12,
                      height: 1.6,
                      color: s.textTertiary,
                    ),
                  ),
                ),
            ] else if (_selectedDir != null && !_isScanning)
              Padding(
                padding: EdgeInsets.symmetric(vertical: m.kSpace8),
                child: Text(
                  '该目录下未发现 NCM 文件',
                  style: AppTextStyles.role(
                    context,
                    fontSize: m.fontSize12,
                    height: 1.6,
                    color: s.warning.onContainer,
                  ),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        ElevatedButton(
          onPressed: _scannedFiles.isNotEmpty ? _startDecrypt : null,
          child: const Text('开始解密'),
        ),
      ],
    );
  }

  Future<void> _pickFolder() async {
    final result = await FilePicker.platform.getDirectoryPath(dialogTitle: '选择 NCM 文件所在文件夹');
    if (result == null) return;

    setState(() {
      _selectedDir = result;
      _selectedFile = null;
      // 换了源目录后旧的输出目录若与之相同则恢复为同目录输出。
      if (_outputDir != null &&
          _normalizeDirPath(_outputDir!) == _normalizeDirPath(result)) {
        _outputDir = null;
      }
      _isScanning = true;
      _scannedFiles = [];
      _totalSize = 0;
    });

    try {
      final service = getIt.get<NcmDecryptService>();
      final files = await service.scanFiles(result);
      if (mounted) {
        setState(() {
          _scannedFiles = files;
          _totalSize = files.fold(0, (sum, f) => sum + f.fileSize);
          _isScanning = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isScanning = false);
        // 扫描失败要和「目录里没有 NCM」区分开，否则用户以为选错文件夹。
        final feedbackContext = _localFeedbackKey.currentContext;
        if (feedbackContext == null || !feedbackContext.mounted) return;
        AppFeedback.of(feedbackContext).errorLocal('扫描 NCM 文件失败: $e');
      }
    }
  }

  /// 选择单个 .ncm 文件并校验扩展名，非 NCM 文件直接拒绝。
  Future<void> _pickFile() async {
    final result = await FilePicker.platform.pickFiles(
      dialogTitle: '选择 NCM 文件',
      type: FileType.custom,
      allowedExtensions: const ['ncm'],
      allowMultiple: false,
    );
    if (!mounted || result == null || result.files.isEmpty) return;
    final file = result.files.single;
    final path = file.path;
    if (path == null || path.trim().isEmpty) {
      _showLocalError('无法读取所选文件路径');
      return;
    }
    if (p.extension(path).toLowerCase() != '.ncm') {
      _showLocalError('仅支持解密 .ncm 文件');
      return;
    }
    final baseDir = p.dirname(path);
    setState(() {
      _selectedFile = path;
      _selectedDir = null;
      _isScanning = false;
      _scannedFiles = [
        NcmFileInfo(
          path: path,
          fileName: p.basename(path),
          fileSize: file.size,
        ),
      ];
      _totalSize = file.size;
      if (_outputDir != null &&
          _normalizeDirPath(_outputDir!) == _normalizeDirPath(baseDir)) {
        _outputDir = null;
      }
    });
  }

  /// 在当前弹窗内展示错误提示。
  void _showLocalError(String message) {
    final feedbackContext = _localFeedbackKey.currentContext;
    if (feedbackContext == null || !feedbackContext.mounted) return;
    AppFeedback.of(feedbackContext).errorLocal(message);
  }

  /// 选择自定义输出目录；与源目录相同时按同目录输出处理。
  Future<void> _pickOutputDir() async {
    final result = await FilePicker.platform.getDirectoryPath(dialogTitle: '选择解密输出文件夹');
    if (result == null || !mounted) return;
    final source = _selectedFile != null ? p.dirname(_selectedFile!) : _selectedDir;
    final sameAsSource =
        source != null && _normalizeDirPath(source) == _normalizeDirPath(result);
    setState(() => _outputDir = sameAsSource ? null : result);
  }

  /// 统一路径分隔符/尾斜杠并屏蔽 Windows 大小写差异，便于比较目录是否相同。
  String _normalizeDirPath(String path) {
    var normalized = path.replaceAll('\\', '/');
    while (normalized.length > 1 && normalized.endsWith('/')) {
      normalized = normalized.substring(0, normalized.length - 1);
    }
    return Platform.isWindows ? normalized.toLowerCase() : normalized;
  }

  void _startDecrypt() {
    final selectedFile = _selectedFile;
    final selectedDir = _selectedDir;
    if (selectedFile == null && selectedDir == null) return;

    final service = getIt.get<NcmDecryptService>();
    if (selectedFile != null) {
      service.startDecrypt(
        sourceDir: p.dirname(selectedFile),
        deleteAfterDecrypt: _deleteAfterDecrypt,
        outputDir: _outputDir,
        files: [selectedFile],
      );
    } else {
      service.startDecrypt(
        sourceDir: selectedDir!,
        deleteAfterDecrypt: _deleteAfterDecrypt,
        outputDir: _outputDir,
      );
    }

    Navigator.of(context).pop();
  }

  String _formatFileSize(int bytes) {
    const kb = 1024;
    const mb = 1024 * kb;
    const gb = 1024 * mb;
    if (bytes >= gb) return '${(bytes / gb).toStringAsFixed(2)} GB';
    if (bytes >= mb) return '${(bytes / mb).toStringAsFixed(2)} MB';
    if (bytes >= kb) return '${(bytes / kb).toStringAsFixed(2)} KB';
    return '$bytes B';
  }
}
