import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_semantics.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/size_utils.dart';
import '../models/markdown_models.dart';

/// 附件下载任务回调；由调用方决定实际下载与保存实现。
typedef MarkdownDownloadRunner =
    Future<void> Function({
      required void Function(int received, int total) onProgress,
      required MarkdownTransferCancelToken cancelToken,
      required void Function() onDownloaded,
    });

/// 下载弹窗关闭时带回的结果。
class MarkdownDownloadOutcome {
  const MarkdownDownloadOutcome.completed() : cancelled = false, error = null;

  const MarkdownDownloadOutcome.cancelled() : cancelled = true, error = null;

  const MarkdownDownloadOutcome.failed(this.error) : cancelled = false;

  final bool cancelled;
  final Object? error;
}

/// 附件下载进度弹窗：展示真实百分比与传输字节，并支持取消下载。
class MarkdownDownloadProgressDialog extends StatefulWidget {
  const MarkdownDownloadProgressDialog({
    super.key,
    required this.fileName,
    required this.runner,
  });

  final String fileName;
  final MarkdownDownloadRunner runner;

  @override
  State<MarkdownDownloadProgressDialog> createState() =>
      _MarkdownDownloadProgressDialogState();
}

class _MarkdownDownloadProgressDialogState
    extends State<MarkdownDownloadProgressDialog> {
  final MarkdownTransferCancelToken _cancelToken =
      MarkdownTransferCancelToken();
  MarkdownTransferProgress _progress = const MarkdownTransferProgress();
  bool _cancelling = false;
  bool _downloaded = false;
  bool _finished = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  Future<void> _start() async {
    try {
      await widget.runner(
        onProgress: (received, total) {
          if (!mounted) return;
          setState(() {
            _progress = MarkdownTransferProgress(
              transferred: received,
              total: total,
            );
          });
        },
        cancelToken: _cancelToken,
        onDownloaded: () {
          if (!mounted) return;
          setState(() {
            _downloaded = true;
            final total = _progress.total;
            _progress = MarkdownTransferProgress(
              transferred: total > 0 ? total : _progress.transferred,
              total: total,
            );
          });
        },
      );
      _finish(const MarkdownDownloadOutcome.completed());
    } catch (error) {
      final cancelled =
          _cancelToken.isCancelled ||
          (error is MarkdownException &&
              error.code == 'markdown_transfer_cancelled');
      _finish(
        cancelled
            ? const MarkdownDownloadOutcome.cancelled()
            : MarkdownDownloadOutcome.failed(error),
      );
    }
  }

  void _finish(MarkdownDownloadOutcome outcome) {
    if (!mounted || _finished) return;
    _finished = true;
    Navigator.of(context).pop(outcome);
  }

  void _cancel() {
    if (_cancelling || _downloaded) return;
    setState(() => _cancelling = true);
    _cancelToken.cancel();
  }

  @override
  void dispose() {
    if (!_finished) _cancelToken.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final fraction = _progress.fraction;
    final percent = fraction == null ? null : (fraction * 100).round();
    return PopScope(
      canPop: false,
      child: AlertDialog(
        key: const ValueKey('markdown-download-dialog'),
        title: Text(_downloaded ? '正在保存附件' : '正在下载附件'),
        content: SizedBox(
          width: scaleW(340),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                widget.fileName,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              SizedBox(height: AppTheme.metrics.kSpace16),
              TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: fraction ?? 0),
                duration: const Duration(milliseconds: 160),
                builder: (context, value, _) => LinearProgressIndicator(
                  key: const ValueKey('markdown-download-progress'),
                  value: fraction == null ? null : value,
                  minHeight: m.kSpace6,
                ),
              ),
              SizedBox(height: AppTheme.metrics.kSpace8),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _downloaded
                          ? '下载完成，请选择保存位置'
                          : _cancelling
                          ? '正在取消下载…'
                          : '正在下载附件',
                      style: Theme.of(
                        context,
                      ).textTheme.bodySmall?.copyWith(color: s.textSecondary),
                    ),
                  ),
                  Text(
                    percent == null ? '--' : '$percent%',
                    key: const ValueKey('markdown-download-percent'),
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                ],
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            key: const ValueKey('markdown-download-cancel'),
            onPressed: (_cancelling || _downloaded) ? null : _cancel,
            child: Text(_cancelling ? '正在取消…' : '取消'),
          ),
        ],
      ),
    );
  }
}
