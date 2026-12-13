import 'package:slime_works/core/services/location/location_map_config.dart';

/// 统一使用 WGS84。国内地图的 GCJ-02/BD-09 必须先转换，不能直接传给 iOS。
class LocationCoordinate {
  const LocationCoordinate({required this.latitude, required this.longitude});

  final double latitude;
  final double longitude;

  static LocationCoordinate? tryParse(String latitude, String longitude) {
    final lat = double.tryParse(latitude.trim());
    final lon = double.tryParse(longitude.trim());
    if (lat == null || lon == null || !lat.isFinite || !lon.isFinite) {
      return null;
    }
    if (lat < -90 || lat > 90 || lon < -180 || lon > 180) return null;
    return LocationCoordinate(latitude: lat, longitude: lon);
  }

  Map<String, dynamic> toJson() => {
    'latitude': latitude,
    'longitude': longitude,
  };
}

class LocationDevice {
  const LocationDevice({
    required this.id,
    required this.name,
    required this.productVersion,
    required this.connectionType,
    required this.isValidationProfile,
    required this.supported,
  });

  final String id;
  final String name;
  final String productVersion;
  final String connectionType;
  final bool isValidationProfile;
  final bool supported;

  bool get usesWirelessBackend => connectionType.toUpperCase() == 'NETWORK';

  String get displayVersion {
    final connection = usesWirelessBackend
        ? 'Wi-Fi（外部组件）'
        : (connectionType.isEmpty ? 'USB' : connectionType);
    return 'iOS $productVersion · $connection';
  }

  factory LocationDevice.fromJson(Map<String, dynamic> json) {
    return LocationDevice(
      id: json['device_id']?.toString() ?? '',
      name: json['name']?.toString() ?? 'iPhone',
      productVersion: json['product_version']?.toString() ?? '',
      connectionType: json['connection_type']?.toString() ?? 'USB',
      isValidationProfile: json['validation_profile'] == 'iphone13promax-ios27',
      supported: json['supported'] != false,
    );
  }

  static List<LocationDevice> listFromJson(Map<String, dynamic> json) {
    final raw = json['devices'];
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((item) => LocationDevice.fromJson(Map<String, dynamic>.from(item)))
        .where((device) => device.id.isNotEmpty)
        .toList(growable: false);
  }
}

class LocationPlace {
  const LocationPlace({
    required this.id,
    required this.name,
    required this.address,
    required this.coordinate,
    required this.favorite,
    required this.useCount,
    this.lastUsedAt,
  });

  final int id;
  final String name;
  final String address;
  final LocationCoordinate coordinate;
  final bool favorite;
  final int useCount;
  final int? lastUsedAt;

  String get displayTitle => name.trim().isEmpty ? '所选位置' : name;
  String get displaySubtitle => address.trim().isEmpty
      ? '${coordinate.latitude.toStringAsFixed(6)}, ${coordinate.longitude.toStringAsFixed(6)}'
      : address;

  factory LocationPlace.fromJson(Map<String, dynamic> json) {
    return LocationPlace(
      id: (json['id'] as num?)?.toInt() ?? 0,
      name: json['name']?.toString() ?? '',
      address: json['address']?.toString() ?? '',
      coordinate: LocationCoordinate(
        latitude: (json['latitude'] as num?)?.toDouble() ?? 0,
        longitude: (json['longitude'] as num?)?.toDouble() ?? 0,
      ),
      favorite: json['favorite'] == true,
      useCount: (json['use_count'] as num?)?.toInt() ?? 0,
      lastUsedAt: (json['last_used_at'] as num?)?.toInt(),
    );
  }

  static List<LocationPlace> listFromJson(Map<String, dynamic> json) {
    final raw = json['places'];
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((item) => LocationPlace.fromJson(Map<String, dynamic>.from(item)))
        .where((place) => place.id > 0)
        .toList(growable: false);
  }
}

class LocationSuggestion {
  const LocationSuggestion({
    required this.name,
    required this.address,
    required this.coordinate,
  });

  final String name;
  final String address;
  final LocationCoordinate coordinate;

  factory LocationSuggestion.fromJson(Map<String, dynamic> json) {
    return LocationSuggestion(
      name: json['name']?.toString() ?? '未知地点',
      address: json['address']?.toString() ?? '',
      coordinate: LocationCoordinate(
        latitude: (json['latitude'] as num?)?.toDouble() ?? 0,
        longitude: (json['longitude'] as num?)?.toDouble() ?? 0,
      ),
    );
  }

  static List<LocationSuggestion> listFromJson(Map<String, dynamic> json) {
    final raw = json['places'];
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map(
          (item) =>
              LocationSuggestion.fromJson(Map<String, dynamic>.from(item)),
        )
        .toList(growable: false);
  }
}

enum LocationSessionPhase {
  starting,
  running,
  updating,
  stopping,
  stopped,
  error,
}

class LocationSession {
  const LocationSession({
    required this.deviceId,
    required this.coordinate,
    required this.phase,
    required this.effective,
    this.lastError,
  });

  final String deviceId;
  final LocationCoordinate coordinate;
  final LocationSessionPhase phase;
  final bool effective;
  final String? lastError;

  factory LocationSession.fromJson(Map<String, dynamic> json) {
    final phaseName = json['phase']?.toString() ?? 'error';
    return LocationSession(
      deviceId: json['device_id']?.toString() ?? '',
      coordinate: LocationCoordinate(
        latitude: (json['latitude'] as num?)?.toDouble() ?? 0,
        longitude: (json['longitude'] as num?)?.toDouble() ?? 0,
      ),
      phase: LocationSessionPhase.values.firstWhere(
        (phase) => phase.name == phaseName,
        orElse: () => LocationSessionPhase.error,
      ),
      effective: json['effective'] == true,
      lastError: json['last_error']?.toString(),
    );
  }
}

class LocationCapabilities {
  /// 保留旧字段名，避免大面积改动；默认源已统一切换为高德 GCJ-02 瓦片。
  static const String defaultTileUrl = LocationMapConfig.desktopTileUrl;
  static const String defaultAttribution = '© 高德地图';

  const LocationCapabilities({
    required this.toolInstalled,
    required this.toolVersion,
    required this.tileUrl,
    required this.attribution,
    required this.notes,
    this.wirelessToolInstalled = false,
    this.wirelessToolVersion = '',
    this.wirelessMinVersion = '',
  });

  final bool toolInstalled;
  final String toolVersion;
  final String tileUrl;
  final String attribution;
  final List<String> notes;
  final bool wirelessToolInstalled;
  final String wirelessToolVersion;
  final String wirelessMinVersion;

  factory LocationCapabilities.fromJson(Map<String, dynamic> json) {
    final map = json['map'] is Map
        ? Map<String, dynamic>.from(json['map'] as Map)
        : const <String, dynamic>{};
    return LocationCapabilities(
      toolInstalled: json['tool_installed'] == true,
      toolVersion: json['tool_version']?.toString() ?? '',
      tileUrl: _amapTileUrl(map['tile_url']) ?? defaultTileUrl,
      attribution: _isAmapTileUrl(map['tile_url'])
          ? (_nonEmpty(map['attribution']) ?? defaultAttribution)
          : defaultAttribution,
      notes:
          (json['notes'] as List?)?.map((e) => e.toString()).toList() ??
          const [],
      wirelessToolInstalled: json['wireless_tool_installed'] == true,
      wirelessToolVersion:
          json['wireless_tool_version']?.toString().trim() ?? '',
      wirelessMinVersion: json['wireless_min_version']?.toString().trim() ?? '',
    );
  }
}

String? _amapTileUrl(Object? value) {
  final url = _nonEmpty(value);
  return _isAmapTileUrl(url) ? url : null;
}

bool _isAmapTileUrl(Object? value) {
  final uri = Uri.tryParse(value?.toString().trim() ?? '');
  if (uri == null || uri.scheme != 'https') return false;
  final host = uri.host.toLowerCase();
  return host == 'autonavi.com' ||
      host.endsWith('.autonavi.com') ||
      host == 'amap.com' ||
      host.endsWith('.amap.com');
}

String? _nonEmpty(Object? value) {
  final text = value?.toString().trim() ?? '';
  return text.isEmpty ? null : text;
}
