import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/buttons/animated_button.dart';
import 'package:slime_works/core/feedback/app_feedback.dart';
import 'package:slime_works/core/feedback/feedback_portal.dart';
import 'package:slime_works/core/feedback/feedback_store.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/widgets/app_text_field.dart';

/// 节点目录浏览器弹窗。
///
/// 以列表方式展示节点上某路径的一级子目录，支持逐层进入/返回上级，
/// 确认后返回所选目录的完整路径。
class NodeDirectoryPicker extends StatefulWidget {
  const NodeDirectoryPicker({
    super.key,
    required this.nodeId,
    required this.nodeSettingsService,
    this.initialPath = '/',
  });

  final String nodeId;
  final NodeSettingsService nodeSettingsService;
  final String initialPath;

  @override
  State<NodeDirectoryPicker> createState() => _NodeDirectoryPickerState();
}

class _NodeDirectoryPickerState extends State<NodeDirectoryPicker> {
  final Object _feedbackOwner = Object();
  final GlobalKey _localFeedbackKey = GlobalKey();
  late String _currentPath;
  List<String> _entries = [];
  bool _loading = false;
  String? _error;

  @override
  void dispose() {
    FeedbackStore.instance.clearOwner(_feedbackOwner);
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _currentPath = widget.initialPath.trim().isEmpty ? '/' : widget.initialPath.trim();
    _loadDirectory(_currentPath);
  }

  Future<void> _loadDirectory(String path) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final dirs = await widget.nodeSettingsService.listNodeDirectories(
        nodeId: widget.nodeId,
        path: path,
      );
      if (mounted) {
        setState(() {
          _currentPath = path;
          _entries = dirs;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _entries = [];
          _loading = false;
          _error = '无法访问目录: $e';
        });
      }
    }
  }

  void _navigateTo(String path) => _loadDirectory(path);

  void _navigateUp() {
    final parts = _currentPath.replaceAll(RegExp(r'[/\\]+$'), '').split(RegExp(r'[/\\]'));
    if (parts.length <= 1) {
      _loadDirectory('/');
      return;
    }
    parts.removeLast();
    final parent = parts.join('/');
    _loadDirectory(parent.isEmpty ? '/' : parent);
  }

  /// 拼接路径：base 尾斜杠统一去掉，根目录下直接拼接。
  String _join(String base, String name) {
    final b = base.replaceAll(RegExp(r'[/\\]+$'), '');
    if (b.isEmpty) return '/$name';
    return '$b/$name';
  }

  Future<String?> _promptName(String title, String initial) {
    final controller = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: AppTextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: '名称'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('取消')),
          AnimatedButton(
            onTap: () => Navigator.of(ctx).pop(controller.text.trim()),
            label: '确定',
          ),
        ],
      ),
    );
  }

  /// 在当前路径下新建子目录并刷新列表。
  Future<void> _createFolder() async {
    final name = await _promptName('新建文件夹', '');
    if (name == null || name.isEmpty || !mounted) return;
    bool ok = false;
    try {
      ok = await widget.nodeSettingsService.createNodeDirectory(
        nodeId: widget.nodeId,
        path: _join(_currentPath, name),
      );
    } catch (e) {
      _showOpError('新建文件夹失败', e);
      return;
    }
    if (!mounted) return;
    if (ok) {
      await _loadDirectory(_currentPath);
    } else {
      _showOpError('新建文件夹失败', null);
    }
  }

  /// 重命名当前目录（根目录下禁用），成功后切换到新路径。
  Future<void> _renameFolder() async {
    final parts = _currentPath.replaceAll(RegExp(r'[/\\]+$'), '').split(RegExp(r'[/\\]'));
    if (parts.isEmpty) return;
    final currentName = parts.last;
    final newName = await _promptName('重命名文件夹', currentName);
    if (newName == null || newName.isEmpty || newName == currentName || !mounted) return;
    final parent = parts.sublist(0, parts.length - 1).join('/');
    final newPath = parent.isEmpty ? '/$newName' : '$parent/$newName';
    bool ok = false;
    try {
      ok = await widget.nodeSettingsService.renameNodeDirectory(
        nodeId: widget.nodeId,
        oldPath: _currentPath,
        newPath: newPath,
      );
    } catch (e) {
      _showOpError('重命名文件夹失败', e);
      return;
    }
    if (!mounted) return;
    if (ok) {
      await _loadDirectory(newPath);
    } else {
      _showOpError('重命名文件夹失败', null);
    }
  }

  /// 目录操作失败提示：带原因（节点版本过旧/网络异常等）。
  void _showOpError(String action, Object? error) {
    if (!mounted) return;
    final reason = error == null
        ? '操作未生效'
        : error.toString().split('\n').first;
    AppFeedback.of(context).errorLocal(
      '$action：$reason（请确认节点已升级且可访问）',
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return AlertDialog(
      title: const Text('选择目录'),
      contentPadding: EdgeInsets.zero,
      content: SizedBox(
        width: scaleW(400),
        height: scaleH(420),
        child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
            // 当前路径展示
            Container(
              padding: EdgeInsets.symmetric(
                horizontal: AppTheme.metrics.kSpace16,
                vertical: AppTheme.metrics.kSpace8,
              ),
              color: s.surfaceRaised,
              child: Row(
                children: [
                  IconButton(
                    icon: DrawIcon(StrokeIcons.arrowUpward),
                    tooltip: '上级目录',
                    iconSize: m.iconSize18,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    onPressed: _loading ? null : _navigateUp,
                  ),
                  IconButton(
                    icon: Icon(Icons.create_new_folder, size: m.iconSize18),
                    tooltip: '新建文件夹',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    onPressed: _loading ? null : _createFolder,
                  ),
                  IconButton(
                    icon: Icon(Icons.drive_file_rename_outline, size: m.iconSize18),
                    tooltip: '重命名文件夹',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    onPressed:
                        _loading || _currentPath.trim() == '/' ? null : _renameFolder,
                  ),
                  SizedBox(width: AppTheme.metrics.kSpace8),
                  Expanded(
                    child: Text(
                      _currentPath,
                      style: AppTextStyles.mono(context, size: m.fontSize12).copyWith(
                        color: s.textTertiary,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
            FeedbackScopeHost(
              owner: _feedbackOwner,
              child: LocalFeedbackHost(
                key: _localFeedbackKey,
                owner: _feedbackOwner,
              ),
            ),
            // 目录列表
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                  ? Center(
                      child: Padding(
                        padding: EdgeInsets.all(AppTheme.metrics.kSpace16),
                        child: Text(
                          _error!,
                          style: AppTextStyles.role(
                            context,
                            fontSize: m.fontSize13,
                            color: s.danger.color,
                            height: 1.65,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    )
                  : _entries.isEmpty
                  ? Center(
                      child: Text(
                        '此目录下没有子目录',
                        style: AppTextStyles.role(
                          context,
                          fontSize: m.fontSize12,
                          color: s.textTertiary,
                          height: 1.6,
                        ),
                      ),
                    )
                  : ListView.builder(
                      itemCount: _entries.length,
                      itemBuilder: (context, index) {
                        final entry = _entries[index];
                        final name = entry.split(RegExp(r'[/\\]')).last;
                        return ListTile(
                          dense: true,
                          leading: DrawIcon(StrokeIcons.folder, size: AppTheme.metrics.iconSize20),
                          title: Text(name),
                          subtitle: Text(
                            entry,
                            style: AppTextStyles.role(
                              context,
                              fontSize: m.fontSize11,
                              weight: FontWeight.w600,
                              color: s.textTertiary,
                              height: 1.5,
                              letterSpacing: 0.6,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                          onTap: () => _navigateTo(entry),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('取消')),
        AnimatedButton(
          onTap: () => Navigator.of(context).pop(_currentPath),
          label: '选择此目录',
        ),
      ],
    );
  }
}
