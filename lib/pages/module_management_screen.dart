import 'package:slime_works/core/widgets/app_dropdown.dart';
import 'package:slime_works/core/feedback/app_dialog.dart';
import 'package:slime_works/core/feedback/app_feedback.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_rust/rust/api/module_manager.dart';
import 'package:slime_works/core/utils/logger.dart';
import 'package:slime_works/core/widgets/app_refresh.dart';
import 'package:slime_works/core/widgets/app_card.dart';
import 'package:slime_works/core/widgets/async_state_view.dart';
import 'package:slime_works/pages/module_management_skeleton.dart';
import 'package:slime_works/core/widgets/glass_menu.dart';
import 'package:slime_works/components/window/screen_chrome.dart';
import 'package:slime_works/core/provider/screen_chrome.dart';


import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/core/widgets/app_menu.dart';
const Loggers _logger = Loggers(name: '模块管理');

/// 按模块名称、版本、类型、路径和安装时间进行本地过滤。
List<InstalledModule> filterInstalledModules(
  List<InstalledModule> modules,
  String query,
) {
  final keyword = query.trim().toLowerCase();
  if (keyword.isEmpty) return modules;
  return modules.where((module) {
    final typeName = module.moduleType == ModuleType.dynamicLibrary ? '动态库' : '可执行';
    final searchable = [
      module.moduleName,
      module.version,
      typeName,
      module.filePath,
      module.installedAt,
    ].join(' ').toLowerCase();
    return searchable.contains(keyword);
  }).toList();
}

/// 模块管理页面
class ModuleManagementScreen extends StatefulWidget {
  const ModuleManagementScreen({super.key});

  @override
  State<ModuleManagementScreen> createState() => _ModuleManagementScreenState();
}

class _ModuleManagementScreenState extends State<ModuleManagementScreen> {
  ModuleManager? _manager;
  ModuleLoader? _loader;
  List<InstalledModule> _modules = [];
  bool _isLoading = false;
  String? _error;
  Object? _loadError;
  String? _installDir;
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<InstalledModule> get _filteredModules =>
      filterInstalledModules(_modules, _searchQuery);

  void _onSearchChanged(String value) {
    setState(() => _searchQuery = value);
  }

  void _clearSearch() {
    _searchController.clear();
    setState(() => _searchQuery = '');
  }

  void _showSnack(String message, {bool success = false, Duration? duration}) {
    if (!mounted) return;
    final wait = duration ?? AppMotion.dwell;
    if (success) {
      AppFeedback.success(message, duration: wait);
    } else {
      AppFeedback.info(message, duration: wait);
    }
  }

  @override
  void initState() {
    super.initState();
    _initialize();
  }

  Future<void> _initialize() async {
    setState(() {
      _isLoading = true;
      _error = null;
      _loadError = null;
    });

    try {
      // 获取应用支持目录
      final appDir = await getApplicationSupportDirectory();
      _installDir = '${appDir.path}/modules';

      // 确保目录存在
      await Directory(_installDir!).create(recursive: true);

      // 创建管理器和加载器
      _manager = createModuleManager(installDir: _installDir!);
      _loader = createModuleLoader(installDir: _installDir!);

      // 加载模块列表
      await _refreshModules();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadError = e;
        _isLoading = false;
      });
    }
  }

  Future<void> _refreshModules() async {
    final manager = _manager;
    if (manager == null) {
      await _initialize();
      return;
    }

    if (mounted) setState(() => _isLoading = true);
    try {
      final modules = await moduleListAll(manager: manager);
      _logger.info("Loaded modules: ${modules.length}");
      if (!mounted) return;
      setState(() {
        _modules = modules;
        _isLoading = false;
        _loadError = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadError = e;
        _isLoading = false;
      });
    }
  }

  Future<void> _installModule(String moduleName) async {
    if (_manager == null) return;

    setState(() => _isLoading = true);

    try {
      await moduleInstall(
        manager: _manager!,
        moduleName: moduleName,
        version: null, // 安装最新版本
        lockVersion: false,
        autoLoad: true,
      );

      await _refreshModules();

      if (mounted) {
        _showSnack('模块 $moduleName 安装成功', success: true);
      }
    } catch (e) {
      setState(() {
        _error = '安装模块失败: $e';
        _isLoading = false;
      });
    }
  }

  Future<void> _uninstallModule(String moduleName, String? version) async {
    if (_manager == null) return;

    setState(() => _isLoading = true);

    try {
      await moduleUninstall(manager: _manager!, moduleName: moduleName, version: version);

      await _refreshModules();

      if (mounted) {
        _showSnack('模块 $moduleName 卸载成功', success: true);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = '卸载模块失败: $e';
          _isLoading = false;
        });
      }
      rethrow;
    }
  }

  Future<void> _checkUpdate(String moduleName) async {
    if (_manager == null) return;

    try {
      final newVersion = await moduleCheckUpdate(manager: _manager!, moduleName: moduleName);

      if (mounted) {
        if (newVersion != null) {
          _showSnack('模块 $moduleName 有新版本: $newVersion', duration: AppMotion.dwellNotice);
        } else {
          _showSnack('模块 $moduleName 已是最新版本');
        }
      }
    } catch (e) {
      setState(() => _error = '检查更新失败: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return ScreenChrome(
      data: const ScreenChromeData(title: '模块管理'),
      child: Column(
        children: [
          // 顶部操作栏
          Container(
            padding: EdgeInsets.all(m.kSpace16),
            decoration: BoxDecoration(
              color: s.surface,
              border: Border(bottom: BorderSide(color: s.hairline, width: m.strokeHairline)),
            ),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final compact = constraints.maxWidth < 600;
                final count = _filteredModules.length;
                final title = _searchQuery.trim().isEmpty
                    ? '已安装模块: ${_modules.length}'
                    : '已安装模块: $count / ${_modules.length}';
                final searchField = _buildSearchField(context, m, s);
                final actions = Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ElevatedButton.icon(
                      onPressed: _isLoading ? null : _refreshModules,
                      icon: DrawIcon(StrokeIcons.refresh),
                      label: const Text('刷新'),
                    ),
                    SizedBox(width: m.kSpace8),
                    ElevatedButton.icon(
                      onPressed: _isLoading ? null : () => _showInstallDialog(),
                      icon: DrawIcon(StrokeIcons.add),
                      label: const Text('安装模块'),
                    ),
                  ],
                );
                if (compact) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              title,
                              style: AppTextStyles.cardTitle(context),
                            ),
                          ),
                          actions,
                        ],
                      ),
                      SizedBox(height: m.kSpace12),
                      searchField,
                    ],
                  );
                }
                return Row(
                  children: [
                    Text(title, style: AppTextStyles.cardTitle(context)),
                    SizedBox(width: m.kSpace16),
                    SizedBox(width: scaleW(260), child: searchField),
                    const Spacer(),
                    actions,
                  ],
                );
              },
            ),
          ),

        // 安装/卸载等操作错误保留原有提示；列表刷新错误不遮挡已有模块。
        if (_error != null)
          Container(
            padding: EdgeInsets.all(m.kSpace16),
            color: s.danger.container,
            child: Row(
              children: [
                DrawIcon(StrokeIcons.error, color: s.danger.color),
                SizedBox(width: m.kSpace8),
                Expanded(
                  child: Text(
                    _error!,
                    style: AppTextStyles.role(
                      context,
                      fontSize: m.fontSize13,
                      color: s.danger.onContainer,
                    ),
                  ),
                ),
                IconButton(icon: DrawIcon(StrokeIcons.close), onPressed: () => setState(() => _error = null)),
              ],
            ),
          ),
        if (_loadError != null && _modules.isNotEmpty)
          Padding(
            padding: EdgeInsets.fromLTRB(m.kSpace16, m.kSpace12, m.kSpace16, 0),
            child: AsyncInlineError(
              error: _loadError!,
              onRetry: _isLoading ? null : _refreshModules,
              margin: EdgeInsets.zero,
            ),
          ),

        // 模块列表
        Expanded(child: _buildModuleBody(context)),
        ],
      ),
    );
  }

  /// 构建本地搜索输入框。
  Widget _buildSearchField(
    BuildContext context,
    ThemeMetrics m,
    AppSemantic s,
  ) {
    return TextField(
      controller: _searchController,
      onChanged: _onSearchChanged,
      style: AppTextStyles.body(context),
      decoration: InputDecoration(
        hintText: '搜索模块名称或描述',
        isDense: true,
        prefixIcon: Padding(
          padding: EdgeInsets.all(m.kSpace10),
          child: DrawIcon(
            StrokeIcons.search,
            size: m.iconSize16,
            color: s.textTertiary,
          ),
        ),
        suffixIcon: _searchQuery.trim().isEmpty
            ? null
            : IconButton(
                tooltip: '清空搜索',
                onPressed: _clearSearch,
                icon: DrawIcon(
                  StrokeIcons.close,
                  size: m.iconSize14,
                  color: s.textTertiary,
                ),
              ),
      ),
    );
  }

  Widget _buildModuleBody(BuildContext context) {
    final m = AppTheme.metrics;
    if (_isLoading && _modules.isEmpty) {
      return const ModuleManagementSkeleton();
    }
    if (_loadError != null && _modules.isEmpty) {
      return RefreshableEmptyView(
        onRefresh: _initialize,
        child: AsyncErrorView(error: _loadError!, onRetry: _initialize),
      );
    }
    if (_modules.isEmpty) {
      return RefreshableEmptyView(
        onRefresh: _refreshModules,
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              DrawIcon(
                StrokeIcons.inbox,
                size: m.iconSize64,
                color: AppSemantic.of(context).textDisabled,
              ),
              SizedBox(height: m.kSpace16),
              Text('暂无已安装的模块', style: AppTextStyles.body(context)),
              SizedBox(height: m.kSpace8),
              ElevatedButton.icon(
                onPressed: () => _showInstallDialog(),
                icon: DrawIcon(StrokeIcons.add),
                label: const Text('安装模块'),
              ),
            ],
          ),
        ),
      );
    }
    final filtered = _filteredModules;
    if (filtered.isEmpty) {
      final s = AppSemantic.of(context);
      return RefreshableEmptyView(
        onRefresh: _refreshModules,
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              DrawIcon(
                StrokeIcons.searchOff,
                size: m.iconSize64,
                color: s.textDisabled,
              ),
              SizedBox(height: m.kSpace16),
              Text('没有匹配的模块', style: AppTextStyles.body(context)),
              SizedBox(height: m.kSpace8),
              Text(
                '试试其他关键字或清空搜索条件',
                style: AppTextStyles.caption(context),
              ),
              SizedBox(height: m.kSpace12),
              TextButton.icon(
                onPressed: _clearSearch,
                icon: DrawIcon(StrokeIcons.close, size: m.iconSize14),
                label: const Text('清空搜索'),
              ),
            ],
          ),
        ),
      );
    }
    return AppPullRefresh(
      onRefresh: _refreshModules,
      child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.all(m.kSpace16),
        itemCount: filtered.length,
        itemBuilder: (context, index) => _buildModuleCard(filtered[index]),
      ),
    );
  }

  Widget _buildModuleCard(InstalledModule module) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final isLoaded =
        _loader != null && moduleIsLoaded(loader: _loader!, moduleName: module.moduleName);

    return Padding(
      padding: EdgeInsets.only(bottom: m.kSpace12),
      child: AppCard(
        hoverable: false,
        padding: EdgeInsets.all(m.kSpace16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 模块名称和状态
            Row(
              children: [
                DrawIcon(
                  _getModuleIcon(module.moduleType),
                  size: m.iconSize32,
                  color: s.accent,
                ),
                SizedBox(width: m.kSpace12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(module.moduleName, style: AppTextStyles.cardTitle(context)),
                          SizedBox(width: m.kSpace8),
                          if (module.isLocked)
                            Chip(
                              label: Text(
                                '已锁定',
                                style: AppTextStyles.role(
                                  context,
                                  fontSize: AppTheme.metrics.fontSize10,
                                  color: s.textPrimary,
                                ),
                              ),
                              visualDensity: VisualDensity.compact,
                              padding: EdgeInsets.symmetric(horizontal: AppTheme.metrics.kSpace4),
                            ),
                          if (isLoaded)
                            Chip(
                              label: Text(
                                '已加载',
                                style: AppTextStyles.role(
                                  context,
                                  fontSize: AppTheme.metrics.fontSize10,
                                  color: AppSemantic.of(context).success.onContainer,
                                ),
                              ),
                              visualDensity: VisualDensity.compact,
                              padding: EdgeInsets.symmetric(horizontal: AppTheme.metrics.kSpace4),
                              backgroundColor: AppSemantic.of(context).success.container,
                            ),
                        ],
                      ),
                      Text(
                        '版本: ${module.version}',
                        style: AppTextStyles.role(
                          context,
                          fontSize: m.fontSize12,
                          color: s.textTertiary,
                        ),
                      ),
                    ],
                  ),
                ),
                AppPopupMenuButton<String>(
                  itemBuilder: (context) => [
                    GlassMenuItem<String>(
                      value: 'update',
                      label: '检查更新',
                      icon: StrokeIcons.update,
                    ),
                    GlassMenuItem<String>(
                      value: 'reinstall',
                      label: '重新安装',
                      icon: StrokeIcons.refresh,
                    ),
                    GlassMenuItem<String>(
                      value: 'uninstall',
                      label: '卸载',
                      icon: StrokeIcons.deleteOutline,
                      destructive: true,
                    ),
                  ],
                  onSelected: (value) {
                    switch (value) {
                      case 'update':
                        _checkUpdate(module.moduleName);
                        break;
                      case 'reinstall':
                        _showReinstallDialog(module);
                        break;
                      case 'uninstall':
                        _showUninstallDialog(module);
                        break;
                    }
                  },
                ),
              ],
            ),
            SizedBox(height: AppTheme.metrics.kSpace12),

            // 模块信息
            Row(
              children: [
                Expanded(child: _buildInfoItem('类型', _getModuleTypeName(module.moduleType))),
                Expanded(child: _buildInfoItem('大小', _formatFileSize(module.fileSize))),
                Expanded(child: _buildInfoItem('安装时间', module.installedAt)),
              ],
            ),
            SizedBox(height: AppTheme.metrics.kSpace8),

            // 文件路径
            Text(
              '路径: ${module.filePath}',
              style: AppTextStyles.role(
                context,
                fontSize: AppTheme.metrics.fontSize12,
                color: AppSemantic.of(context).textTertiary,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInfoItem(String label, String value) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: AppTextStyles.role(context, fontSize: m.fontSize12, color: s.textTertiary),
        ),
        Text(value, style: AppTextStyles.body(context)),
      ],
    );
  }

  StrokeIcon _getModuleIcon(ModuleType type) {
    switch (type) {
      case ModuleType.dynamicLibrary:
        return StrokeIcons.libraryBooks;
      case ModuleType.executable:
        return StrokeIcons.terminal;
    }
  }

  String _getModuleTypeName(ModuleType type) {
    switch (type) {
      case ModuleType.dynamicLibrary:
        return '动态库';
      case ModuleType.executable:
        return '可执行';
    }
  }

  String _formatFileSize(BigInt bytes) {
    final kb = bytes ~/ BigInt.from(1024);
    final mb = kb ~/ BigInt.from(1024);

    if (mb > BigInt.zero) {
      return '${(bytes.toDouble() / 1024 / 1024).toStringAsFixed(2)} MB';
    } else if (kb > BigInt.zero) {
      return '$kb KB';
    } else {
      return '$bytes B';
    }
  }

  void _showInstallDialog() async {
    // 确保manager已初始化
    if (_manager == null) {
      AppFeedback.warning('模块管理器未初始化');
      return;
    }

    // 从Rust获取可用模块列表
    final List<AvailableModuleInfo> availableModules;
    try {
      availableModules = await moduleGetAvailable(manager: _manager!);
    } catch (e) {
      if (mounted) {
        AppFeedback.error('获取模块列表失败: $e');
      }
      return;
    }

    if (availableModules.isEmpty) {
      if (mounted) {
        AppFeedback.info('没有可用的模块');
      }
      return;
    }

    String? selectedModuleName;
    if (!mounted) return;
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('安装模块'),
        content: StatefulBuilder(
          builder: (context, setState) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AppDropdownFormField<String>(
                decoration: const InputDecoration(labelText: '选择模块', border: OutlineInputBorder()),
                items: availableModules.map((module) {
                  return DropdownMenuItem(
                    value: module.name,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(module.name, style: AppTextStyles.cardTitle(context)),
                        if (module.description.isNotEmpty)
                          Text(module.description, style: AppTextStyles.caption(context)),
                      ],
                    ),
                  );
                }).toList(),
                onChanged: (value) => setState(() => selectedModuleName = value),
              ),
              SizedBox(height: AppTheme.metrics.kSpace16),
              if (selectedModuleName != null) ...[
                Text(
                  '版本: ${availableModules.firstWhere((m) => m.name == selectedModuleName).version}',
                  style: AppTextStyles.role(
                    context,
                    fontSize: AppTheme.metrics.fontSize11,
                    color: AppSemantic.of(context).textSecondary,
                  ),
                ),
                SizedBox(height: AppTheme.metrics.kSpace4),
              ],
              Text('将安装最新版本的模块', style: AppTextStyles.caption(context)),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('取消')),
          ElevatedButton(
            onPressed: () {
              if (selectedModuleName != null) {
                Navigator.of(context).pop();
                _installModule(selectedModuleName!);
              }
            },
            child: const Text('安装'),
          ),
        ],
      ),
    );
  }

  Future<void> _showUninstallDialog(InstalledModule module) async {
    await AppDialog.confirm(
      context,
      title: '确认卸载',
      message: '确定要卸载模块 ${module.moduleName} (${module.version}) 吗？',
      confirmLabel: '卸载',
      destructive: true,
      onConfirm: () => _uninstallModule(module.moduleName, module.version),
    );
  }

  Future<void> _showReinstallDialog(InstalledModule module) async {
    await AppDialog.confirm(
      context,
      title: '重新安装',
      message: '确定要重新安装模块 ${module.moduleName} 吗？',
      confirmLabel: '重新安装',
      onConfirm: () async {
        if (_manager != null) {
          setState(() => _isLoading = true);
          try {
            await moduleReinstall(
              manager: _manager!,
              moduleName: module.moduleName,
              version: null,
              lockVersion: module.isLocked,
              autoLoad: true,
            );
            await _refreshModules();
            if (!context.mounted) return;
            _showSnack(
              '模块 ${module.moduleName} 重新安装成功',
              success: true,
            );
          } catch (e) {
            if (mounted) {
              setState(() {
                _error = '重新安装失败: $e';
                _isLoading = false;
              });
            }
            // 交给 AppDialog 保持弹窗并显示局部错误，避免吞异常后误关闭。
            rethrow;
          }
        }
      },
    );
  }
}
