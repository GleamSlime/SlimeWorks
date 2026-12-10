// dart format width=120

/// GENERATED CODE - DO NOT MODIFY BY HAND
/// *****************************************************
///  FlutterGen
/// *****************************************************

// coverage:ignore-file
// ignore_for_file: type=lint
// ignore_for_file: deprecated_member_use,directives_ordering,implicit_dynamic_list_literal,unnecessary_import

import 'package:flutter/widgets.dart';

class $AssetsImageGen {
  const $AssetsImageGen();

  /// Directory path: assets/image/svg
  $AssetsImageSvgGen get svg => const $AssetsImageSvgGen();

  /// Directory path: assets/image/tray
  $AssetsImageTrayGen get tray => const $AssetsImageTrayGen();
}

class $AssetsImageSvgGen {
  const $AssetsImageSvgGen();

  /// File path: assets/image/svg/bookmark-selected.svg
  String get bookmarkSelected => 'assets/image/svg/bookmark-selected.svg';

  /// File path: assets/image/svg/bookmark-unselected.svg
  String get bookmarkUnselected => 'assets/image/svg/bookmark-unselected.svg';

  /// File path: assets/image/svg/copy.svg
  String get copy => 'assets/image/svg/copy.svg';

  /// File path: assets/image/svg/delete_underline.svg
  String get deleteUnderline => 'assets/image/svg/delete_underline.svg';

  /// File path: assets/image/svg/idea.svg
  String get idea => 'assets/image/svg/idea.svg';

  /// File path: assets/image/svg/top_bar_logo.svg
  String get topBarLogo => 'assets/image/svg/top_bar_logo.svg';

  /// File path: assets/image/svg/underline.svg
  String get underline => 'assets/image/svg/underline.svg';

  /// List of all assets
  List<String> get values => [bookmarkSelected, bookmarkUnselected, copy, deleteUnderline, idea, topBarLogo, underline];
}

class $AssetsImageTrayGen {
  const $AssetsImageTrayGen();

  /// File path: assets/image/tray/tray_icon.ico
  String get trayIconIco => 'assets/image/tray/tray_icon.ico';

  /// File path: assets/image/tray/tray_icon.png
  AssetGenImage get trayIconPng => const AssetGenImage('assets/image/tray/tray_icon.png');

  /// File path: assets/image/tray/tray_icon_dark.ico
  String get trayIconDarkIco => 'assets/image/tray/tray_icon_dark.ico';

  /// File path: assets/image/tray/tray_icon_dark.png
  AssetGenImage get trayIconDarkPng => const AssetGenImage('assets/image/tray/tray_icon_dark.png');

  /// List of all assets
  List<dynamic> get values => [trayIconIco, trayIconPng, trayIconDarkIco, trayIconDarkPng];
}

abstract final class Assets {
  static const String aEnv = '.env';
  static const String colors = 'assets/colors.xml';
  static const $AssetsImageGen image = $AssetsImageGen();

  /// List of all assets
  static List<String> get values => [aEnv, colors];
}

class AssetGenImage {
  const AssetGenImage(this._assetName, {this.size, this.flavors = const {}, this.animation});

  final String _assetName;

  final Size? size;
  final Set<String> flavors;
  final AssetGenImageAnimation? animation;

  Image image({
    Key? key,
    AssetBundle? bundle,
    ImageFrameBuilder? frameBuilder,
    ImageErrorWidgetBuilder? errorBuilder,
    String? semanticLabel,
    bool excludeFromSemantics = false,
    double? scale,
    double? width,
    double? height,
    Color? color,
    Animation<double>? opacity,
    BlendMode? colorBlendMode,
    BoxFit? fit,
    AlignmentGeometry alignment = Alignment.center,
    ImageRepeat repeat = ImageRepeat.noRepeat,
    Rect? centerSlice,
    bool matchTextDirection = false,
    bool gaplessPlayback = true,
    bool isAntiAlias = false,
    String? package,
    FilterQuality filterQuality = FilterQuality.medium,
    int? cacheWidth,
    int? cacheHeight,
  }) {
    return Image.asset(
      _assetName,
      key: key,
      bundle: bundle,
      frameBuilder: frameBuilder,
      errorBuilder: errorBuilder,
      semanticLabel: semanticLabel,
      excludeFromSemantics: excludeFromSemantics,
      scale: scale,
      width: width,
      height: height,
      color: color,
      opacity: opacity,
      colorBlendMode: colorBlendMode,
      fit: fit,
      alignment: alignment,
      repeat: repeat,
      centerSlice: centerSlice,
      matchTextDirection: matchTextDirection,
      gaplessPlayback: gaplessPlayback,
      isAntiAlias: isAntiAlias,
      package: package,
      filterQuality: filterQuality,
      cacheWidth: cacheWidth,
      cacheHeight: cacheHeight,
    );
  }

  ImageProvider provider({AssetBundle? bundle, String? package}) {
    return AssetImage(_assetName, bundle: bundle, package: package);
  }

  String get path => _assetName;

  String get keyName => _assetName;
}

class AssetGenImageAnimation {
  const AssetGenImageAnimation({required this.isAnimation, required this.duration, required this.frames});

  final bool isAnimation;
  final Duration duration;
  final int frames;
}
