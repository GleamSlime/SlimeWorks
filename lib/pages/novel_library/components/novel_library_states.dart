import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';

/// 书库完全为空时的引导；移动端提示先连接节点。
class NovelLibraryEmptyView extends StatelessWidget {
  const NovelLibraryEmptyView({
    super.key,
    required this.isNarrow,
    required this.onScanFolder,
    required this.onAddNovel,
  });

  final bool isNarrow;
  final VoidCallback onScanFolder;
  final VoidCallback onAddNovel;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    // 移动端没有本机书库：空著的真实原因通常是「没连节点」或「节点上没书」，
    // 而不是「还没添加书籍」——直接说清该做什么，别让用户去本机找文件。
    final mobile = PlatformUtil.isMobile;
    final nodeService = getIt<NodeSettingsService>();
    final mobileNoNode = mobile && nodeService.enabledRemoteNodes.isEmpty;
    final title = mobileNoNode ? '还没有连接节点' : (mobile ? '节点上还没有书籍' : '还没有添加书籍');
    final hint = mobileNoNode
        ? '移动端只能读取远程节点：请到「设置 → 节点」添加一个节点'
        : (mobile ? '书籍保存在节点上，请到节点机器上导入' : '点击右上角按钮添加书籍');
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          DrawIcon(
            StrokeIcons.menuBook,
            size: isNarrow ? scaleW(80) : scaleW(120),
            color: s.textTertiary,
          ),
          SizedBox(height: m.kSpace24),
          Text(
            title,
            style: AppTextStyles.role(
              context,
              fontSize: isNarrow ? m.fontSize18 : m.fontSize20,
              color: s.textTertiary,
              weight: FontWeight.w500,
            ),
          ),
          SizedBox(height: m.kSpace12),
          Text(
            hint,
            textAlign: TextAlign.center,
            style: AppTextStyles.role(
              context,
              fontSize: isNarrow ? m.fontSize14 : m.fontSize16,
              color: s.textTertiary,
            ),
          ),
          SizedBox(height: m.kSpace32),
          Wrap(
            spacing: m.kSpace12,
            runSpacing: m.kSpace12,
            alignment: WrapAlignment.center,
            children: [
              ElevatedButton.icon(
                onPressed: onScanFolder,
                icon: DrawIcon(StrokeIcons.folderOpen),
                label: const Text('扫描文件夹'),
                style: ElevatedButton.styleFrom(
                  padding: EdgeInsets.symmetric(
                    horizontal: isNarrow ? m.kSpace16 : m.kSpace24,
                    vertical: isNarrow ? m.kSpace12 : m.kSpace16,
                  ),
                ),
              ),
              OutlinedButton.icon(
                onPressed: onAddNovel,
                icon: DrawIcon(StrokeIcons.add),
                label: const Text('添加单个文件'),
                style: OutlinedButton.styleFrom(
                  padding: EdgeInsets.symmetric(
                    horizontal: isNarrow ? m.kSpace16 : m.kSpace24,
                    vertical: isNarrow ? m.kSpace12 : m.kSpace16,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 有书籍数据，但当前搜索没有匹配项。
class NovelNoSearchResults extends StatelessWidget {
  const NovelNoSearchResults({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          DrawIcon(
            StrokeIcons.searchOff,
            size: m.iconSize64,
            color: s.textTertiary,
          ),
          SizedBox(height: m.kSpace16),
          Text(
            '没有找到匹配的书籍',
            style: AppTextStyles.role(
              context,
              fontSize: m.fontSize15,
              color: s.textTertiary,
            ),
          ),
        ],
      ),
    );
  }
}
