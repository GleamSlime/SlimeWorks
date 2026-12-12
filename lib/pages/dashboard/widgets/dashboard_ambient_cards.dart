import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:get_it/get_it.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/services/weather_service.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/pages/dashboard/widgets/dashboard_insight_cards.dart';

/// 时钟卡片。计时器只存在于本卡片 State，不会触发整个概览页重建。
class DashboardClockCard extends StatefulWidget {
  final bool compact;

  /// 测试可注入固定时钟；正式运行时使用设备本地时间。
  final DateTime Function()? timeProvider;

  const DashboardClockCard({
    super.key,
    required this.compact,
    this.timeProvider,
  });

  @override
  State<DashboardClockCard> createState() => _DashboardClockCardState();
}

class _DashboardClockCardState extends State<DashboardClockCard> {
  Timer? _timer;
  late DateTime _now;

  @override
  void initState() {
    super.initState();
    _now = _readNow();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() => _now = _readNow());
    });
  }

  DateTime _readNow() => widget.timeProvider?.call() ?? DateTime.now();

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final date = _dateText(_now);
    final weekday = _weekdayText(_now.weekday);

    return LayoutBuilder(
      builder: (context, constraints) {
        // 极窄卡片即使处于非紧凑模式，也优先保证时间与日期不横向溢出。
        final showSeconds = !widget.compact && constraints.maxWidth >= 190;
        final time = showSeconds ? _timeWithSecondsText(_now) : _timeText(_now);
        return _AmbientFrame(
          title: '时钟',
          icon: StrokeIcons.accessTime,
          child: _AmbientContent(
            children: [
              Text(
                time,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyles.metric(
                  context,
                ).copyWith(fontSize: showSeconds ? m.fontSize32 : m.fontSize28),
              ),
              SizedBox(height: m.kSpace6),
              Row(
                children: [
                  Flexible(
                    child: Text(
                      date,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.caption(context),
                    ),
                  ),
                  SizedBox(width: m.kSpace10),
                  Text(weekday, style: AppTextStyles.caption(context)),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

/// 天气卡片：城市、天气状况、当前温度、高低温和体感。
class DashboardWeatherCard extends _WeatherCardWidget {
  const DashboardWeatherCard({
    super.key,
    required super.config,
    required super.compact,
    super.onConfigure,
    super.onLocationChanged,
    super.service,
    super.refreshController,
  }) : super(temperatureOnly: false);

  @override
  State<DashboardWeatherCard> createState() => _DashboardWeatherCardState();
}

/// 气温卡片：与天气卡片共用 WeatherService 的坐标缓存和在途请求。
class DashboardTemperatureCard extends _WeatherCardWidget {
  const DashboardTemperatureCard({
    super.key,
    required super.config,
    required super.compact,
    super.onConfigure,
    super.onLocationChanged,
    super.service,
    super.refreshController,
  }) : super(temperatureOnly: true);

  @override
  State<DashboardTemperatureCard> createState() =>
      _DashboardTemperatureCardState();
}

abstract class _WeatherCardWidget extends StatefulWidget {
  final Map<String, dynamic> config;
  final bool compact;
  final bool temperatureOnly;
  final VoidCallback? onConfigure;
  final ValueChanged<WeatherLocation>? onLocationChanged;
  final WeatherService? service;
  final DashboardRefreshController? refreshController;

  const _WeatherCardWidget({
    super.key,
    required this.config,
    required this.compact,
    required this.temperatureOnly,
    this.onConfigure,
    this.onLocationChanged,
    this.service,
    this.refreshController,
  });
}

class _DashboardWeatherCardState
    extends _WeatherCardState<DashboardWeatherCard> {}

class _DashboardTemperatureCardState
    extends _WeatherCardState<DashboardTemperatureCard> {}

class _WeatherCardState<T extends _WeatherCardWidget> extends State<T>
    implements DashboardRefreshable {
  WeatherLocation? _configured;
  WeatherLocation? _resolved;
  WeatherSnapshot? _snapshot;
  String? _error;
  bool _loading = true;
  int _generation = 0;

  WeatherService get _service =>
      widget.service ?? GetIt.instance<WeatherService>();

  String get _title => widget.temperatureOnly ? '气温' : '天气';

  @override
  void initState() {
    super.initState();
    widget.refreshController?.add(this);
    _configured = _parseConfig();
    _load();
  }

  @override
  void dispose() {
    widget.refreshController?.remove(this);
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant T oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshController != widget.refreshController) {
      oldWidget.refreshController?.remove(this);
      widget.refreshController?.add(this);
    }
    if (oldWidget.service != widget.service ||
        !_sameLocationConfig(oldWidget.config, widget.config)) {
      _configured = _parseConfig();
      _load(clear: true);
    }
  }

  @override
  Future<void> refresh() => _load(forceRefresh: true);

  WeatherLocation? _parseConfig() {
    try {
      return WeatherLocation.fromConfig(widget.config);
    } on WeatherException catch (error) {
      _error = error.message;
      return null;
    }
  }

  bool _sameLocationConfig(
    Map<String, dynamic> oldConfig,
    Map<String, dynamic> newConfig,
  ) {
    for (final key in const [
      'mode',
      'lat',
      'lon',
      'city',
      'region',
      'country',
    ]) {
      if (oldConfig[key] != newConfig[key]) return false;
    }
    return true;
  }

  Future<void> _load({bool forceRefresh = false, bool clear = false}) async {
    final generation = ++_generation;
    final configured = _configured;
    if (configured == null) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _loading = false;
        _snapshot = null;
      });
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
      // 普通刷新保留旧天气；位置或服务变化时才清除，避免展示异地数据。
      if (clear) _snapshot = null;
      if (!configured.automatic) _resolved = configured;
    });

    try {
      final resolved = await _service.resolveLocation(configured);
      if (!mounted || generation != _generation) return;
      _resolved = resolved;
      final snapshot = await _service.currentWeather(
        resolved,
        forceRefresh: forceRefresh,
      );
      if (!mounted || generation != _generation) return;
      setState(() {
        _snapshot = snapshot;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _error = error is WeatherException
            ? error.message
            : '$_title加载失败，请稍后重试';
        _loading = false;
      });
    }
  }

  Future<void> _configure() async {
    final externalConfigure = widget.onConfigure;
    if (externalConfigure != null) {
      externalConfigure();
      return;
    }

    final selected = await showWeatherCityPicker(
      context,
      current: _resolved ?? _configured,
      service: _service,
    );
    if (selected == null || !mounted) return;
    setState(() {
      _configured = selected;
      _resolved = selected.automatic ? null : selected;
      _error = null;
      _snapshot = null;
    });
    widget.onLocationChanged?.call(selected);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    return _AmbientFrame(
      title: _title,
      icon: widget.temperatureOnly ? StrokeIcons.waterDrop : StrokeIcons.cloud,
      action: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_loading && _snapshot != null)
            SizedBox(
              width: AppTheme.metrics.iconSize14,
              height: AppTheme.metrics.iconSize14,
              child: CircularProgressIndicator(
                strokeWidth: AppTheme.metrics.strokeRegular,
              ),
            )
          else if (_error != null && _snapshot != null)
            IconButton(
              tooltip: '刷新失败，点击重试',
              onPressed: () => _load(forceRefresh: true),
              padding: EdgeInsets.zero,
              visualDensity: VisualDensity.compact,
              constraints: BoxConstraints(
                minWidth: AppTheme.metrics.kSpace32,
                minHeight: AppTheme.metrics.kSpace32,
              ),
              icon: DrawIcon(
                StrokeIcons.refresh,
                size: AppTheme.metrics.iconSize16,
                color: AppSemantic.of(context).danger.color,
              ),
            ),
          _SettingsButton(onPressed: _configure),
        ],
      ),
      child: _buildContent(context),
    );
  }

  Widget _buildContent(BuildContext context) {
    final snapshot = _snapshot;
    if (_error != null && snapshot == null) {
      return _AmbientContent(
        children: [
          Text(
            '$_title加载失败',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyles.rowTitle(context),
          ),
          SizedBox(height: AppTheme.metrics.kSpace4),
          Text(
            _error!,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyles.caption(context),
          ),
          SizedBox(height: AppTheme.metrics.kSpace6),
          _CardActions(
            compact: widget.compact,
            onRetry: () => _load(forceRefresh: true),
            onConfigure: _configure,
          ),
        ],
      );
    }
    if (_loading && snapshot == null) {
      return _AmbientContent(
        children: [
          Row(
            children: [
              SizedBox(
                width: AppTheme.metrics.iconSize14,
                height: AppTheme.metrics.iconSize14,
                child: CircularProgressIndicator(
                  strokeWidth: AppTheme.metrics.strokeRegular,
                  color: AppSemantic.of(context).textTertiary,
                ),
              ),
              SizedBox(width: AppTheme.metrics.kSpace8),
              Flexible(
                child: Text(
                  _configured?.automatic ?? true ? '正在自动粗略定位…' : '正在获取$_title…',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.caption(context),
                ),
              ),
            ],
          ),
        ],
      );
    }
    if (snapshot == null) {
      return _AmbientContent(
        children: [
          Text('暂无$_title数据', style: AppTextStyles.caption(context)),
          _CardActions(
            compact: widget.compact,
            onRetry: () => _load(forceRefresh: true),
            onConfigure: _configure,
          ),
        ],
      );
    }
    return _buildSnapshot(context, snapshot);
  }

  Widget _buildSnapshot(BuildContext context, WeatherSnapshot snapshot) {
    final m = AppTheme.metrics;
    final city = _locationText();
    final temperature = '${_oneDecimal(snapshot.temperature)}°';
    final apparent = snapshot.apparentTemperature;
    final extremes = _extremesText(snapshot);
    final observedAt = snapshot.observedAt;

    return _AmbientContent(
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                city,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyles.caption(context),
              ),
            ),
            if (!widget.compact && observedAt != null) ...[
              SizedBox(width: m.kSpace8),
              Text(
                '更新 ${_hourMinute(observedAt)}',
                style: AppTextStyles.caption(context),
              ),
            ],
          ],
        ),
        SizedBox(height: m.kSpace4),
        if (widget.temperatureOnly)
          SizedBox(
            width: double.infinity,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                temperature,
                maxLines: 1,
                style: AppTextStyles.metric(
                  context,
                ).copyWith(fontSize: m.fontSize36),
              ),
            ),
          )
        else
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    temperature,
                    maxLines: 1,
                    style: AppTextStyles.metric(
                      context,
                    ).copyWith(fontSize: m.fontSize32),
                  ),
                ),
              ),
              SizedBox(width: m.kSpace8),
              Flexible(
                child: Padding(
                  padding: EdgeInsets.only(bottom: m.kSpace4),
                  child: Text(
                    snapshot.weatherText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyles.body(context),
                  ),
                ),
              ),
            ],
          ),
        SizedBox(height: m.kSpace4),
        if (!widget.temperatureOnly && extremes != null)
          Text(
            extremes,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyles.caption(context),
          ),
        if (apparent != null && (widget.temperatureOnly || !widget.compact))
          Text(
            '体感 ${_oneDecimal(apparent)}°',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyles.caption(context),
          ),
        if (widget.temperatureOnly && !widget.compact && extremes != null)
          Text(
            extremes,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyles.caption(context),
          ),
      ],
    );
  }

  String _locationText() {
    final configured = _configured;
    if (configured?.automatic ?? true) {
      final city = _resolved?.city ?? '';
      return city.isEmpty ? '自动定位 · 粗略位置' : '自动定位 · $city';
    }
    if (configured?.city.isNotEmpty == true) return configured!.city;
    return '当前城市';
  }
}

/// 城市搜索与自动粗略定位选择器；使用项目统一的 showDialog。
Future<WeatherLocation?> showWeatherCityPicker(
  BuildContext context, {
  WeatherLocation? current,
  WeatherService? service,
}) {
  return showDialog<WeatherLocation>(
    context: context,
    builder: (_) => _WeatherCityPickerDialog(
      current: current,
      service: service ?? GetIt.instance<WeatherService>(),
    ),
  );
}

class _WeatherCityPickerDialog extends StatefulWidget {
  final WeatherLocation? current;
  final WeatherService service;

  const _WeatherCityPickerDialog({this.current, required this.service});

  @override
  State<_WeatherCityPickerDialog> createState() =>
      _WeatherCityPickerDialogState();
}

class _WeatherCityPickerDialogState extends State<_WeatherCityPickerDialog> {
  final TextEditingController _controller = TextEditingController();
  List<WeatherCity> _cities = const <WeatherCity>[];
  bool _searching = false;
  bool _hasSearched = false;
  String? _error;
  int _generation = 0;

  @override
  void dispose() {
    _generation++;
    _controller.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final query = _controller.text.trim();
    final generation = ++_generation;
    if (query.isEmpty) {
      setState(() {
        _cities = const [];
        _error = null;
        _hasSearched = false;
        _searching = false;
      });
      return;
    }

    setState(() {
      _searching = true;
      _error = null;
      _hasSearched = true;
    });
    try {
      final cities = await widget.service.searchCities(query);
      if (!mounted || generation != _generation) return;
      setState(() {
        _cities = cities;
        _searching = false;
      });
    } catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _error = error is WeatherException ? error.message : '城市搜索失败，请稍后重试';
        _cities = const [];
        _searching = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return AlertDialog(
      title: Text('选择城市', style: AppTextStyles.sectionTitle(context)),
      content: SizedBox(
        width: scaleW(440),
        height: scaleH(460),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _controller,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _search(),
              style: AppTheme.fieldTextStyle,
              decoration: InputDecoration(
                hintText: '输入城市名称搜索',
                prefixIcon: DrawIcon(
                  StrokeIcons.search,
                  size: m.iconSize18,
                  color: s.textTertiary,
                ),
                suffixIcon: IconButton(
                  tooltip: '搜索城市',
                  onPressed: _searching ? null : _search,
                  icon: DrawIcon(
                    StrokeIcons.search,
                    size: m.iconSize18,
                    color: s.accentText,
                  ),
                ),
              ),
            ),
            SizedBox(height: m.kSpace10),
            TextButton.icon(
              onPressed: () => Navigator.of(
                context,
              ).pop(const WeatherLocation(automatic: true)),
              icon: DrawIcon(
                StrokeIcons.cloud,
                size: m.iconSize16,
                color: s.accentText,
              ),
              label: const Text('使用自动粗略定位'),
            ),
            Text(
              '仅使用 IP 级粗略位置，不请求精确 GPS；可随时改为手动城市。',
              style: AppTextStyles.caption(context),
            ),
            SizedBox(height: m.kSpace10),
            Divider(height: m.strokeHairline, color: s.hairline),
            SizedBox(height: m.kSpace6),
            Expanded(child: _buildResults(context)),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
      ],
    );
  }

  Widget _buildResults(BuildContext context) {
    final m = AppTheme.metrics;
    if (_searching) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _error!,
              textAlign: TextAlign.center,
              style: AppTextStyles.body(context),
            ),
            SizedBox(height: m.kSpace8),
            TextButton(onPressed: _search, child: const Text('重试搜索')),
          ],
        ),
      );
    }
    if (!_hasSearched) {
      return Center(
        child: Text('搜索后选择城市', style: AppTextStyles.caption(context)),
      );
    }
    if (_cities.isEmpty) {
      return Center(
        child: Text('没有找到匹配城市', style: AppTextStyles.caption(context)),
      );
    }

    return ListView.separated(
      itemCount: _cities.length,
      separatorBuilder: (context, index) => Divider(
        height: AppTheme.metrics.strokeUltraThin,
        color: AppSemantic.of(context).hairline,
      ),
      itemBuilder: (context, index) {
        final city = _cities[index];
        final detail = [
          city.region,
          city.country,
        ].where((part) => part.isNotEmpty).join(' · ');
        return ListTile(
          dense: true,
          title: Text(city.name, style: AppTextStyles.rowTitle(context)),
          subtitle: detail.isEmpty
              ? null
              : Text(
                  detail,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.caption(context),
                ),
          onTap: () => Navigator.of(context).pop(city.toLocation()),
        );
      },
    );
  }
}

class _AmbientFrame extends StatelessWidget {
  final String title;
  final StrokeIcon icon;
  final Widget? action;
  final Widget child;

  const _AmbientFrame({
    required this.title,
    required this.icon,
    this.action,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return AppCardSurface(
      child: Padding(
        padding: EdgeInsets.all(m.kSpace16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                DrawIcon(icon, size: m.iconSize18, color: s.accentText),
                SizedBox(width: m.kSpace8),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyles.cardTitle(context),
                  ),
                ),
                ?action,
              ],
            ),
            SizedBox(height: m.kSpace8),
            Expanded(child: child),
          ],
        ),
      ),
    );
  }
}

class _SettingsButton extends StatelessWidget {
  final VoidCallback onPressed;

  const _SettingsButton({required this.onPressed});

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return IconButton(
      tooltip: '设置城市',
      onPressed: onPressed,
      padding: EdgeInsets.zero,
      visualDensity: VisualDensity.compact,
      constraints: BoxConstraints(minWidth: m.kSpace32, minHeight: m.kSpace32),
      icon: DrawIcon(
        StrokeIcons.settings,
        size: m.iconSize16,
        color: AppSemantic.of(context).textTertiary,
      ),
    );
  }
}

class _CardActions extends StatelessWidget {
  final bool compact;
  final VoidCallback onRetry;
  final VoidCallback onConfigure;

  const _CardActions({
    required this.compact,
    required this.onRetry,
    required this.onConfigure,
  });

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final style = TextButton.styleFrom(
      padding: EdgeInsets.symmetric(
        horizontal: m.kSpace8,
        vertical: EdgeInsets.zero.vertical,
      ),
      minimumSize: Size(0, compact ? m.kSpace32 : m.kSpace40),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      textStyle: AppTextStyles.caption(context),
    );
    return Wrap(
      spacing: m.kSpace4,
      runSpacing: m.kSpace2,
      children: [
        TextButton(onPressed: onRetry, style: style, child: const Text('重试')),
        TextButton(
          onPressed: onConfigure,
          style: style,
          child: const Text('选择城市'),
        ),
      ],
    );
  }
}

/// 内容超高时只滚动自身，不压缩标题或整体缩小正文；正常高度下贴底排列。
class _AmbientContent extends StatelessWidget {
  final List<Widget> children;

  const _AmbientContent({required this.children});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minWidth: constraints.maxWidth,
              minHeight: constraints.maxHeight,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.end,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: children,
            ),
          ),
        );
      },
    );
  }
}

String _twoDigits(int value) => value.toString().padLeft(2, '0');

String _timeText(DateTime time) =>
    '${_twoDigits(time.hour)}:${_twoDigits(time.minute)}';

String _timeWithSecondsText(DateTime time) =>
    '${_timeText(time)}:${_twoDigits(time.second)}';

String _dateText(DateTime time) =>
    '${time.year.toString().padLeft(4, '0')}-${_twoDigits(time.month)}-${_twoDigits(time.day)}';

String _weekdayText(int weekday) {
  const names = ['星期一', '星期二', '星期三', '星期四', '星期五', '星期六', '星期日'];
  return names[(weekday - 1).clamp(0, names.length - 1)];
}

String _oneDecimal(double value) {
  if (value == value.roundToDouble()) return value.toInt().toString();
  return value.toStringAsFixed(1);
}

String? _extremesText(WeatherSnapshot snapshot) {
  final max = snapshot.tempMax;
  final min = snapshot.tempMin;
  if (max == null && min == null) return null;
  final parts = <String>[
    if (max != null) '最高 ${max.round()}°',
    if (min != null) '最低 ${min.round()}°',
  ];
  return parts.join(' · ');
}

String _hourMinute(DateTime time) =>
    '${_twoDigits(time.hour)}:${_twoDigits(time.minute)}';
