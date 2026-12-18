import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/window/screen_chrome.dart';
import 'package:slime_works/components/window/mobile_shell.dart';
import 'package:slime_works/core/provider/screen_chrome.dart';
import 'package:slime_works/core/services/compression/compression_status.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/widgets/app_card.dart';
import 'package:slime_works/pages/tools/components/adaptive_compression_common.dart';
import 'package:slime_works/pages/tools/components/adaptive_compression_summary_panel.dart';
import 'package:slime_works/view_models/compression/compression_status_controller.dart';

/// iOS 远程只读进度页（PRD §2.1-14、§3.4）。
///
/// 只展示节点侧任务：总进度、当前文件、成功/失败/取消数量、累计实际耗时和 ETA。
/// 不提供添加目录、取消、删除或改并发入口；节点切换由控制器丢弃旧响应。
class AdaptiveCompressionReadonlyScreen extends StatefulWidget {
  const AdaptiveCompressionReadonlyScreen({super.key});

  @override
  State<AdaptiveCompressionReadonlyScreen> createState() =>
      _AdaptiveCompressionReadonlyScreenState();
}

class _AdaptiveCompressionReadonlyScreenState
    extends State<AdaptiveCompressionReadonlyScreen> {
  late final CompressionStatusController _status;

  @override
  void initState() {
    super.initState();
    _status = CompressionStatusController.ensure();
    _status.acquire();
    _status.refresh(showLoading: false);
  }

  @override
  void dispose() {
    _status.release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return ScreenChrome(
      data: const ScreenChromeData(title: '节点压缩任务', mobileBodyHandlesInsets: true),
      child: RefreshIndicator(
        onRefresh: () => _status.refresh(showLoading: false),
        child: Obx(() {
          final status = _status.status.value;
          return Builder(builder: (bodyContext) => ListView(
            padding: mobileContentPadding(bodyContext, EdgeInsets.all(m.kSpace16)),
            physics: const AlwaysScrollableScrollPhysics(),
            children: [
              if (_status.paused.value)
                _ReadonlyNotice(
                  icon: StrokeIcons.pauseCircleFilled,
                  text: '应用已进入后台，刷新已暂停；回到前台会重新拉取节点进度。',
                )
              else if (_status.lastError.value.isNotEmpty)
                _ReadonlyNotice(
                  icon: StrokeIcons.warningAmber,
                  text: '连接已断开：${_status.lastError.value}',
                ),
              if (_status.unsupported.value)
                _ReadonlyNotice(
                  icon: StrokeIcons.infoOutline,
                  text: _status.service.isRemoteMode
                      ? '当前节点版本不支持自适应压缩，请升级节点。'
                      : '本机模式不支持自适应压缩，请连接远程节点。',
                ),
              Padding(
                padding: EdgeInsets.only(bottom: m.kSpace8),
                child: CompressionTag(
                  label: '节点：${_status.scopeName.value}',
                  color: AppSemantic.of(context).accent,
                ),
              ),
              AdaptiveCompressionSummaryPanel(status: status, readOnly: true),
              SizedBox(height: m.kSpace16),
              if (status != null && status.activeJobs.isNotEmpty) ...[
                Text('当前处理', style: AppTextStyles.sectionTitle(context)),
                SizedBox(height: m.kSpace8),
                for (final job in status.activeJobs) ...[
                  CompressionActiveJobCard(job: job),
                  SizedBox(height: m.kSpace8),
                ],
                SizedBox(height: m.kSpace8),
              ],
              Text('目录进度', style: AppTextStyles.sectionTitle(context)),
              SizedBox(height: m.kSpace8),
              if (status == null || status.directories.isEmpty)
                Text('当前节点暂无压缩任务。', style: AppTextStyles.caption(context))
              else
                for (final directory in status.directories) ...[
                  _ReadonlyDirectoryRow(directory: directory),
                  SizedBox(height: m.kSpace8),
                ],
              SizedBox(height: m.kSpace24),
            ],
          ));
        }),
      ),
    );
  }
}

class _ReadonlyNotice extends StatelessWidget {
  const _ReadonlyNotice({required this.icon, required this.text});

  final StrokeIcon icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Container(
      margin: EdgeInsets.only(bottom: m.kSpace8),
      padding: EdgeInsets.all(m.kSpace10),
      decoration: BoxDecoration(
        color: s.warning.container,
        borderRadius: m.radiusCard,
      ),
      child: Row(
        children: [
          DrawIcon(icon, size: m.iconSize16, color: s.warning.color),
          SizedBox(width: m.kSpace8),
          Expanded(
            child: Text(
              text,
              style: AppTextStyles.role(
                context,
                fontSize: m.fontSize11,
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

class _ReadonlyDirectoryRow extends StatelessWidget {
  const _ReadonlyDirectoryRow({required this.directory});

  final CompressionDirectorySummary directory;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return AppCard(
      fullWidth: true,
      hoverable: false,
      padding: EdgeInsets.all(m.kSpace12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  directory.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.rowTitle(context),
                ),
              ),
              CompressionTag(
                label: directory.isScanning
                    ? '扫描中'
                    : '${directory.completed}/${directory.totalJobs}',
                color: directory.isScanning ? s.info.color : null,
              ),
            ],
          ),
          SizedBox(height: m.kSpace6),
          ClipRRect(
            borderRadius: m.radius2,
            child: LinearProgressIndicator(
              value: directory.progress,
              minHeight: m.kSpace4,
              backgroundColor: s.surfaceSunken,
              valueColor: AlwaysStoppedAnimation<Color>(s.accent),
            ),
          ),
          SizedBox(height: m.kSpace4),
          Text(
            '成功 ${directory.succeeded} · 跳过 ${directory.skipped} · '
            '失败 ${directory.failed} · 取消 ${directory.cancelled}',
            style: AppTextStyles.caption(context),
          ),
        ],
      ),
    );
  }
}
