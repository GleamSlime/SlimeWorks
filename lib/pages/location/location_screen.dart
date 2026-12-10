import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:get/get.dart';
import 'package:get_it/get_it.dart';
import 'package:latlong2/latlong.dart';
import 'package:slime_works/core/services/ios_quick_actions_service.dart';
import 'package:slime_works/core/services/location/location_models.dart';
import 'package:slime_works/core/services/location/location_service.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_card.dart';
import 'package:slime_works/core/widgets/app_text_field.dart';
import 'package:slime_works/components/window/screen_chrome.dart';
import 'package:slime_works/core/provider/screen_chrome.dart';

/// iOS 虚拟定位。
///
/// 移动控制端只走当前全局节点；目标 iPhone 连接在节点机器上。
/// 页面里的“选点”只改本地草稿，点击应用后才会启动节点上的定位会话。
class LocationScreen extends StatefulWidget {
  const LocationScreen({super.key});

  @override
  State<LocationScreen> createState() => _LocationScreenState();
}

class _LocationScreenState extends State<LocationScreen> {
  static const _defaultPoint = LatLng(30.21434834, 120.21842471);

  final MapController _mapController = MapController();
  final TextEditingController _searchController = TextEditingController();
  final TextEditingController _latitudeController = TextEditingController(
    text: '30.21434834',
  );
  final TextEditingController _longitudeController = TextEditingController(
    text: '120.21842471',
  );
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _addressController = TextEditingController();

  NodeSettingsService? _nodeSettings;
  LocationService? _service;
  Worker? _nodeWorker;
  Timer? _sessionTimer;

  LocationCapabilities? _capabilities;
  List<LocationDevice> _devices = const [];
  List<LocationPlace> _places = const [];
  List<LocationSuggestion> _suggestions = const [];
  LocationDevice? _selectedDevice;
  LocationSession? _session;
  LatLng _draftPoint = _defaultPoint;
  bool _favoritesOnly = false;
  bool _loading = true;
  bool _busy = false;
  bool _searching = false;
  String? _error;
  String? _statusMessage;
  String _activeNodeId = '';
  int _loadGeneration = 0;
  int _pollTicks = 0;
  bool _polling = false;

  /// 瓦片加载失败时显示提示，允许用户重试重建 TileLayer。
  bool _tileFailed = false;
  int _tileEpoch = 0;

  @override
  void initState() {
    super.initState();
    if (GetIt.instance.isRegistered<NodeSettingsService>()) {
      _nodeSettings = GetIt.instance<NodeSettingsService>();
      _activeNodeId = _nodeSettings!.resolveNodeSelection('');
      _nodeWorker = ever<String>(
        _nodeSettings!.activeNodeId,
        (_) => _rebuildService(),
      );
    }
    _rebuildService();
    _sessionTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => _pollRemoteState(),
    );
  }

  @override
  void dispose() {
    _nodeWorker?.dispose();
    _sessionTimer?.cancel();
    _mapController.dispose();
    _searchController.dispose();
    _latitudeController.dispose();
    _longitudeController.dispose();
    _nameController.dispose();
    _addressController.dispose();
    super.dispose();
  }

  void _rebuildService() {
    final nextNode = _nodeSettings?.resolveNodeSelection('') ?? '';
    if (_service != null && nextNode == _activeNodeId) return;
    _activeNodeId = nextNode;
    _loadGeneration += 1;
    _service =
        LocationService.debugServiceFactory?.call(nextNode) ??
        LocationService(nodeId: nextNode);
    _selectedDevice = null;
    _session = null;
    _suggestions = const [];
    _places = const [];
    _capabilities = null;
    _searching = false;
    _busy = false;
    _tileFailed = false;
    _tileEpoch += 1;
    _loading = true;
    _error = null;
    _statusMessage = null;
    if (mounted) setState(() {});
    _loadAll();
  }

  Future<void> _loadAll() async {
    final service = _service;
    if (service == null) return;
    final generation = ++_loadGeneration;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final capabilities = await service.capabilities();
      final results = await Future.wait([
        service.listDevices(),
        service.history(favoritesOnly: _favoritesOnly),
      ]);
      if (!_isCurrentService(service) || generation != _loadGeneration) return;
      setState(() {
        _capabilities = capabilities;
        _devices = results[0] as List<LocationDevice>;
        _places = results[1] as List<LocationPlace>;
        if (_devices.isNotEmpty) {
          _selectedDevice = _devices.firstWhere(
            (device) => device.id == _selectedDevice?.id,
            orElse: () => _devices.first,
          );
        }
        _loading = false;
      });
      await _refreshSession();
    } catch (error) {
      if (!_isCurrentService(service) || generation != _loadGeneration) return;
      setState(() {
        _loading = false;
        _error = _readableError(error);
      });
    }
  }

  bool _isCurrentService(LocationService service) =>
      mounted && identical(service, _service);

  /// 设备列表不是一次性数据：目标手机可能稍后才解锁、信任或接入节点。
  /// 空列表时每 5 秒重试；有设备后每 4 个周期（约 20 秒）检查热插拔。
  Future<void> _pollRemoteState() async {
    if (!mounted || _busy || _loading || _polling) return;
    _polling = true;
    try {
      _pollTicks += 1;
      if (_devices.isEmpty || _pollTicks % 4 == 0) {
        await _refreshDevicesSilently();
      }
      await _refreshSession(silent: true);
    } finally {
      _polling = false;
    }
  }

  Future<void> _refreshDevicesSilently() async {
    final service = _service;
    if (service == null) return;
    try {
      final devices = await service.listDevices();
      if (!_isCurrentService(service)) return;
      setState(() {
        final previousId = _selectedDevice?.id;
        _devices = devices;
        if (devices.isEmpty) {
          _selectedDevice = null;
        } else {
          final selected = devices.where((device) => device.id == previousId);
          if (selected.isNotEmpty) {
            _selectedDevice = selected.first;
          } else {
            _selectedDevice = devices.first;
            _session = null;
          }
        }
      });
    } catch (_) {
      // 后台轮询不打断用户；首次加载和手动刷新会显示明确错误。
    }
  }

  Future<void> _refreshSession({bool silent = false}) async {
    final device = _selectedDevice;
    final service = _service;
    if (device == null || service == null || _busy || _loading) return;
    try {
      final session = await service.getSession(device.id);
      if (!_isCurrentService(service) || _selectedDevice?.id != device.id) {
        return;
      }
      setState(() => _session = session);
    } catch (error) {
      if (!silent && _isCurrentService(service)) {
        _showMessage(_readableError(error), isError: true);
      }
    }
  }

  Future<void> _installTool() async {
    await _runBusy((service) async {
      await service.installTool();
      final capabilities = await service.capabilities();
      if (!_isCurrentService(service)) return;
      _capabilities = capabilities;
      _statusMessage = 'iOS 设备组件已安装';
    });
  }

  Future<void> _prepareDevice() async {
    final device = _selectedDevice;
    if (device == null) return;
    await _runBusy((service) async {
      await service.prepareDevice(device.id);
      if (!_isCurrentService(service) || _selectedDevice?.id != device.id) {
        return;
      }
      _statusMessage = '设备准备命令已完成，请回到地图页应用定位';
    });
  }

  Future<void> _apply() async {
    final device = _selectedDevice;
    final coordinate = LocationCoordinate.tryParse(
      _latitudeController.text,
      _longitudeController.text,
    );
    if (device == null) {
      _showMessage('请先检测并选择 iPhone', isError: true);
      return;
    }
    if (coordinate == null) {
      _showMessage('经纬度无效：纬度 -90～90，经度 -180～180', isError: true);
      return;
    }
    await _runBusy((service) async {
      final name = _nameController.text;
      final address = _addressController.text;
      final session = await service.apply(
        deviceId: device.id,
        coordinate: coordinate,
        name: name,
        address: address,
      );
      if (!_isCurrentService(service) || _selectedDevice?.id != device.id) {
        return;
      }
      _session = session;
      _statusMessage = '定位会话已启动，请在 iPhone 地图中确认';
      _nameController.clear();
      _addressController.clear();
      await _reloadHistory();
    });
  }

  Future<void> _createFavorite() async {
    final coordinate = LocationCoordinate.tryParse(
      _latitudeController.text,
      _longitudeController.text,
    );
    if (coordinate == null) {
      _showMessage('请先输入有效经纬度：纬度 -90～90，经度 -180～180', isError: true);
      return;
    }
    final nameController = TextEditingController(
      text: _nameController.text.trim(),
    );
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('新建快捷收藏'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${coordinate.latitude.toStringAsFixed(6)}, '
                '${coordinate.longitude.toStringAsFixed(6)}（WGS84）',
              ),
              const SizedBox(height: 12),
              AppTextField(
                controller: nameController,
                autofocus: true,
                textInputAction: TextInputAction.done,
                decoration: const InputDecoration(
                  labelText: '收藏名称（必填）',
                  hintText: '例如：公司、家',
                ),
                onSubmitted: (_) => Navigator.of(dialogContext).pop(true),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    final name = nameController.text.trim();
    if (confirmed == true && mounted) {
      if (name.isEmpty) {
        _showMessage('请填写收藏名称', isError: true);
      } else {
        await _saveFavorite(name, coordinate);
      }
    }
    // 等对话框退出动画结束再释放控制器，避免动画最后一帧读取已释放对象。
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => nameController.dispose(),
    );
  }

  Future<void> _saveFavorite(String name, LocationCoordinate coordinate) async {
    await _runBusy((service) async {
      await service.saveFavorite(name: name, coordinate: coordinate);
      if (!_isCurrentService(service)) return;
      _nameController.text = name;
      await _reloadHistory();
      if (GetIt.instance.isRegistered<IosQuickActionsService>()) {
        await GetIt.instance<IosQuickActionsService>().syncShortcuts();
      }
      _statusMessage = '已收藏；主屏长按 App 图标可直接应用最近使用的收藏';
    });
  }

  Future<void> _reset() async {
    final device = _selectedDevice;
    if (device == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('还原真实位置？'),
        content: const Text('将停止本节点上的定位会话，并向 iPhone 发送清除模拟位置指令。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('还原'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await _runBusy((service) async {
      await service.reset(device.id);
      if (!_isCurrentService(service) || _selectedDevice?.id != device.id) {
        return;
      }
      _session = null;
      _statusMessage = '已发送还原指令';
    });
  }

  Future<void> _search() async {
    if (_searchController.text.trim().isEmpty) return;
    final service = _service;
    if (service == null) return;
    setState(() => _searching = true);
    try {
      final result = await service.search(_searchController.text);
      if (!_isCurrentService(service)) return;
      setState(() => _suggestions = result);
    } catch (error) {
      if (_isCurrentService(service)) {
        _showMessage(_readableError(error), isError: true);
      }
    } finally {
      if (_isCurrentService(service)) setState(() => _searching = false);
    }
  }

  void _choosePoint(LatLng point, {String name = '', String address = ''}) {
    setState(() {
      _draftPoint = point;
      _latitudeController.text = point.latitude.toStringAsFixed(8);
      _longitudeController.text = point.longitude.toStringAsFixed(8);
      if (name.isNotEmpty) _nameController.text = name;
      if (address.isNotEmpty) _addressController.text = address;
      _suggestions = const [];
    });
    _mapController.move(point, _mapController.camera.zoom);
  }

  Future<void> _chooseSuggestion(LocationSuggestion suggestion) async {
    _choosePoint(
      LatLng(suggestion.coordinate.latitude, suggestion.coordinate.longitude),
      name: suggestion.name,
      address: suggestion.address,
    );
    _searchController.text = suggestion.name;
  }

  Future<void> _choosePlace(LocationPlace place) async {
    _choosePoint(
      LatLng(place.coordinate.latitude, place.coordinate.longitude),
      name: place.name,
      address: place.address,
    );
  }

  Future<void> _reloadHistory() async {
    final service = _service;
    if (service == null) return;
    final favoritesOnly = _favoritesOnly;
    final places = await service.history(favoritesOnly: favoritesOnly);
    if (_isCurrentService(service) && favoritesOnly == _favoritesOnly) {
      setState(() => _places = places);
      if (GetIt.instance.isRegistered<IosQuickActionsService>()) {
        await GetIt.instance<IosQuickActionsService>().syncShortcuts();
      }
    }
  }

  Future<void> _toggleFavorite(LocationPlace place) async {
    final service = _service;
    if (service == null) return;
    try {
      await service.setFavorite(place.id, !place.favorite);
      if (!_isCurrentService(service)) return;
      await _reloadHistory();
    } catch (error) {
      if (_isCurrentService(service)) {
        _showMessage(_readableError(error), isError: true);
      }
    }
  }

  Future<void> _deletePlace(LocationPlace place) async {
    final service = _service;
    if (service == null) return;
    try {
      await service.deletePlace(place.id);
      if (!_isCurrentService(service)) return;
      await _reloadHistory();
    } catch (error) {
      if (_isCurrentService(service)) {
        _showMessage(_readableError(error), isError: true);
      }
    }
  }

  Future<void> _runBusy(
    Future<void> Function(LocationService service) task,
  ) async {
    if (_busy) return;
    final service = _service;
    if (service == null) return;
    setState(() {
      _busy = true;
      _error = null;
      _statusMessage = null;
    });
    try {
      await task(service);
      if (_isCurrentService(service) && _statusMessage != null) {
        _showMessage(_statusMessage!);
      }
    } catch (error) {
      if (!_isCurrentService(service)) return;
      final message = _readableError(error);
      setState(() => _error = message);
      _showMessage(message, isError: true);
    } finally {
      if (_isCurrentService(service)) setState(() => _busy = false);
    }
  }

  String _readableError(Object error) {
    final raw = error.toString().replaceFirst('LocationException: ', '');
    if (raw.contains('IOS_TOOL_NOT_INSTALLED')) {
      return '节点尚未安装 iOS 设备组件，请先点击“安装组件”。';
    }
    if (raw.contains('DEVICE_NOT_FOUND')) {
      return '没有检测到已连接的 iPhone。请确认 USB 连接、解锁并信任节点电脑，然后重新检测。';
    }
    if (raw.contains('DEVELOPER_MODE_REQUIRED')) {
      return '请在 iPhone 的“隐私与安全性”中开启开发者模式，并按提示重启。';
    }
    if (raw.contains('DEVICE_NOT_PAIRED')) {
      return '设备尚未配对或未信任。请在设备 1 上解锁 iPhone 并完成“信任此电脑”。';
    }
    if (raw.contains('TUNNEL_FAILED')) {
      return 'iOS 17+ 开发者隧道启动失败。请先在设备 1 上检查驱动、权限和配对状态，再重试准备。';
    }
    return raw;
  }

  void _showMessage(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
          backgroundColor: isError
              ? AppSemantic.of(context).danger.color
              : null,
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final nodeName = _activeNodeId.isEmpty
        ? '本机桌面'
        : (_nodeSettings?.getNodeById(_activeNodeId)?.name ?? '远程节点');
    return ScreenChrome(
      data: ScreenChromeData(
        title: '虚拟定位',
        actions: [
          Padding(
            padding: EdgeInsets.only(right: m.kSpace12),
            child: Center(
              child: Text(nodeName, style: AppTextStyles.body(context)),
            ),
          ),
          IconButton(
            tooltip: '重新检测',
            onPressed: _busy ? null : _loadAll,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      child: _loading
          ? const Center(child: CircularProgressIndicator())
          : LayoutBuilder(
              builder: (context, constraints) {
                final wide = constraints.maxWidth >= 1080;
                final map = _buildMap(context);
                final controls = _buildControlPanel(context);
                final history = _buildHistoryPanel(context);
                if (wide) {
                  return Padding(
                    padding: EdgeInsets.all(m.kSpace16),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(
                          width: scaleW(310),
                          child: SingleChildScrollView(child: controls),
                        ),
                        SizedBox(width: m.kSpace16),
                        Expanded(flex: 3, child: map),
                        SizedBox(width: m.kSpace16),
                        SizedBox(
                          width: scaleW(280),
                          child: SingleChildScrollView(child: history),
                        ),
                      ],
                    ),
                  );
                }
                return RefreshIndicator(
                  onRefresh: _loadAll,
                  child: SingleChildScrollView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: EdgeInsets.all(m.kSpace12),
                    child: Column(
                      children: [
                        SizedBox(height: 360, child: map),
                        SizedBox(height: m.kSpace12),
                        controls,
                        SizedBox(height: m.kSpace12),
                        history,
                      ],
                    ),
                  ),
                );
              },
            ),
    );
  }

  Widget _buildMap(BuildContext context) {
    final s = AppSemantic.of(context);
    final tileUrl =
        _capabilities?.tileUrl ?? LocationCapabilities.defaultTileUrl;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: AppCard.glassDecoration(
        context,
        borderRadius: AppTheme.metrics.radius16,
      ),
      child: Stack(
        children: [
          FlutterMap(
            mapController: _mapController,
            options: MapOptions(
              initialCenter: _draftPoint,
              initialZoom: 13,
              minZoom: 3,
              maxZoom: 19,
              onTap: (_, point) => _choosePoint(point),
            ),
            children: [
              TileLayer(
                key: ValueKey('tiles-$_tileEpoch'),
                urlTemplate: tileUrl,
                userAgentPackageName: 'com.slime.works',
                maxZoom: 19,
                // 瓦片失败时给出可操作提示，避免整块地图无信息空白。
                errorTileCallback: (tile, error, stackTrace) {
                  if (_tileFailed || !mounted) return;
                  setState(() => _tileFailed = true);
                },
              ),
              MarkerLayer(
                markers: [
                  Marker(
                    point: _draftPoint,
                    width: 48,
                    height: 48,
                    child: Icon(
                      Icons.location_on,
                      size: 44,
                      color: s.danger.color,
                    ),
                  ),
                ],
              ),
            ],
          ),
          Positioned(
            left: 12,
            right: 12,
            top: 12,
            child: Column(
              children: [
                Material(
                  elevation: 3,
                  borderRadius: BorderRadius.circular(12),
                  child: Row(
                    children: [
                      Expanded(
                        child: AppTextField(
                          controller: _searchController,
                          decoration: const InputDecoration(
                            hintText: '搜索地点（节点代理）',
                            prefixIcon: Icon(Icons.search),
                          ),
                          onSubmitted: (_) => _search(),
                        ),
                      ),
                      IconButton(
                        onPressed: _searching ? null : _search,
                        icon: _searching
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.arrow_forward),
                      ),
                    ],
                  ),
                ),
                if (_suggestions.isNotEmpty)
                  Container(
                    margin: const EdgeInsets.only(top: 6),
                    constraints: const BoxConstraints(maxHeight: 240),
                    decoration: BoxDecoration(
                      color: s.surfaceRaised,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: s.border),
                    ),
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: _suggestions.length,
                      separatorBuilder: (_, _) =>
                          Divider(height: 1, color: s.hairline),
                      itemBuilder: (context, index) {
                        final place = _suggestions[index];
                        return ListTile(
                          dense: true,
                          title: Text(
                            place.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            place.address,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onTap: () => _chooseSuggestion(place),
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
          if (_tileFailed)
            Positioned(
              left: 12,
              right: 12,
              bottom: 36,
              child: Material(
                color: s.surface.withValues(alpha: 0.94),
                borderRadius: BorderRadius.circular(10),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '地图瓦片加载失败，请检查控制端网络；仍可手动输入经纬度或重试。',
                          style: AppTextStyles.caption(context),
                        ),
                      ),
                      TextButton(
                        onPressed: () => setState(() {
                          _tileFailed = false;
                          _tileEpoch += 1;
                        }),
                        child: const Text('重试'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          Positioned(
            right: 10,
            bottom: 8,
            child: ColoredBox(
              color: s.surface.withValues(alpha: 0.82),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                child: Text(
                  _capabilities?.attribution ?? '© OpenStreetMap contributors',
                  style: AppTextStyles.caption(context),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildControlPanel(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    final device = _selectedDevice;
    final sessionActive = _session?.effective == true;
    return SingleChildScrollView(
      child: Container(
        padding: EdgeInsets.all(m.kSpace16),
        decoration: AppCard.glassDecoration(context, borderRadius: m.radius16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('设备与会话', style: AppTextStyles.cardTitle(context)),
            SizedBox(height: m.kSpace12),
            DropdownButtonFormField<String>(
              initialValue: device?.id,
              decoration: const InputDecoration(labelText: '目标 iPhone'),
              items: _devices
                  .map(
                    (item) => DropdownMenuItem(
                      value: item.id,
                      child: Text(item.name, overflow: TextOverflow.ellipsis),
                    ),
                  )
                  .toList(),
              onChanged: _busy || _devices.isEmpty
                  ? null
                  : (id) {
                      setState(() {
                        _selectedDevice = _devices.firstWhere(
                          (item) => item.id == id,
                        );
                        _session = null;
                      });
                      _refreshSession();
                    },
            ),
            if (_devices.isEmpty) ...[
              SizedBox(height: m.kSpace8),
              Text(
                _activeNodeId.isEmpty
                    ? '未检测到设备。请用 USB 连接 iPhone，解锁并信任这台电脑。'
                    : '节点未返回设备。请确认 iPhone 已连接到设备 1，而不是当前手机。',
                style: AppTextStyles.body(context),
              ),
            ],
            SizedBox(height: m.kSpace8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: _busy ? null : _loadAll,
                  icon: const Icon(Icons.usb, size: 18),
                  label: const Text('检测设备'),
                ),
                if (_capabilities?.toolInstalled != true)
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _installTool,
                    icon: const Icon(Icons.download, size: 18),
                    label: const Text('安装组件'),
                  )
                else
                  OutlinedButton.icon(
                    onPressed: _busy || device == null ? null : _prepareDevice,
                    icon: const Icon(Icons.build_outlined, size: 18),
                    label: const Text('准备设备'),
                  ),
              ],
            ),
            if (device != null) ...[
              SizedBox(height: m.kSpace8),
              Text(
                device.isValidationProfile
                    ? '该机型/版本是本次优先验收配置；真机定位效果仍需以地图实际显示为准。'
                    : '当前机型/版本不是本次优先验收配置，仍可尝试，但需自行确认真机兼容性。',
                style: AppTextStyles.caption(
                  context,
                ).copyWith(color: s.warning.color),
              ),
            ],
            SizedBox(height: m.kSpace16),
            Row(
              children: [
                Expanded(
                  child: AppTextField(
                    controller: _longitudeController,
                    decoration: const InputDecoration(labelText: '经度'),
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                      signed: true,
                    ),
                    onChanged: (value) => _syncPointFromInputs(),
                  ),
                ),
                SizedBox(width: m.kSpace8),
                Expanded(
                  child: AppTextField(
                    controller: _latitudeController,
                    decoration: const InputDecoration(labelText: '纬度'),
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                      signed: true,
                    ),
                    onChanged: (value) => _syncPointFromInputs(),
                  ),
                ),
              ],
            ),
            SizedBox(height: m.kSpace8),
            AppTextField(
              controller: _nameController,
              decoration: const InputDecoration(labelText: '地点名称（可选）'),
            ),
            SizedBox(height: m.kSpace8),
            AppTextField(
              controller: _addressController,
              decoration: const InputDecoration(labelText: '地址备注（可选）'),
            ),
            SizedBox(height: m.kSpace16),
            OutlinedButton.icon(
              onPressed: _busy ? null : _createFavorite,
              icon: const Icon(Icons.star_border, size: 18),
              label: const Text('新建收藏'),
            ),
            SizedBox(height: m.kSpace8),
            FilledButton.icon(
              onPressed: _busy || device == null ? null : _apply,
              icon: _busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.my_location),
              label: const Text('应用到 iPhone'),
            ),
            SizedBox(height: m.kSpace8),
            OutlinedButton.icon(
              onPressed: _busy || device == null ? null : _reset,
              icon: const Icon(Icons.restore),
              label: const Text('还原真实位置'),
            ),
            SizedBox(height: m.kSpace12),
            _SessionStatus(session: _session, active: sessionActive),
            if (_error != null) ...[
              SizedBox(height: m.kSpace8),
              Text(
                _error!,
                style: AppTextStyles.caption(
                  context,
                ).copyWith(color: s.danger.color),
              ),
            ],
            SizedBox(height: m.kSpace12),
            Text(
              '首次使用需在设备 1 上完成信任、开发者模式和开发者镜像准备。'
              '远程控制端退出不会自动还原；重启 iPhone 可清除模拟位置。',
              style: AppTextStyles.caption(context),
            ),
          ],
        ),
      ),
    );
  }

  void _syncPointFromInputs() {
    final coordinate = LocationCoordinate.tryParse(
      _latitudeController.text,
      _longitudeController.text,
    );
    if (coordinate == null) return;
    setState(() {
      _draftPoint = LatLng(coordinate.latitude, coordinate.longitude);
    });
  }

  Widget _buildHistoryPanel(BuildContext context) {
    final m = AppTheme.metrics;
    return Container(
      padding: EdgeInsets.all(m.kSpace16),
      decoration: AppCard.glassDecoration(context, borderRadius: m.radius16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text('历史与收藏', style: AppTextStyles.cardTitle(context)),
              ),
              IconButton(
                tooltip: _favoritesOnly ? '显示全部' : '只看收藏',
                onPressed: () async {
                  setState(() => _favoritesOnly = !_favoritesOnly);
                  await _reloadHistory();
                },
                icon: Icon(_favoritesOnly ? Icons.star : Icons.star_border),
              ),
            ],
          ),
          SizedBox(height: m.kSpace8),
          if (_places.isEmpty)
            Padding(
              padding: EdgeInsets.symmetric(vertical: m.kSpace24),
              child: Text(
                '暂无记录。应用定位后会保存在当前节点。',
                style: AppTextStyles.body(context),
              ),
            )
          else
            ..._places.map(
              (place) => _PlaceTile(
                place: place,
                onTap: () => _choosePlace(place),
                onFavorite: () => _toggleFavorite(place),
                onDelete: () => _deletePlace(place),
              ),
            ),
        ],
      ),
    );
  }
}

class _SessionStatus extends StatelessWidget {
  const _SessionStatus({required this.session, required this.active});

  final LocationSession? session;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final color = active ? s.success.color : s.textTertiary;
    final text = session == null
        ? '尚无活动会话'
        : active
        ? '节点正在维持定位会话'
        : '会话异常或已结束，请重新应用';
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 3),
          child: Icon(Icons.circle, size: 9, color: color),
        ),
        const SizedBox(width: 7),
        Expanded(
          child: Text(
            session?.lastError == null ? text : '$text\n${session!.lastError}',
            style: AppTextStyles.caption(context).copyWith(color: color),
          ),
        ),
      ],
    );
  }
}

class _PlaceTile extends StatelessWidget {
  const _PlaceTile({
    required this.place,
    required this.onTap,
    required this.onFavorite,
    required this.onDelete,
  });

  final LocationPlace place;
  final VoidCallback onTap;
  final VoidCallback onFavorite;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      dense: true,
      title: Text(
        place.displayTitle,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        place.displaySubtitle,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      onTap: onTap,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            visualDensity: VisualDensity.compact,
            onPressed: onFavorite,
            icon: Icon(
              place.favorite ? Icons.star : Icons.star_border,
              size: 19,
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            onPressed: onDelete,
            icon: const Icon(Icons.close, size: 17),
          ),
        ],
      ),
    );
  }
}
