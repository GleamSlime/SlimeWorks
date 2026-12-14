import 'package:flutter/widgets.dart';
import 'package:get/get.dart';
import 'package:slime_rust/rust/api/novel_reader.dart';
import 'package:slime_works/core/services/reader_window_launcher.dart';
import 'package:slime_works/view_models/novel_library_viewmodel.dart';

import 'reader_chrome.dart';

/// 本机阅读器顶栏。独立窗口不读书库 ViewModel，也不显示收藏。
class NovelReaderTopBar extends StatelessWidget {
  const NovelReaderTopBar({
    super.key,
    required this.novel,
    required this.backgroundColor,
    required this.onBack,
    required this.onMore,
    this.floatingWindow = false,
    this.mobile = false,
    this.onTitlePressed,
    this.onOpenFloatingWindow,
  });

  final NovelMetadata novel;
  final Color backgroundColor;
  final VoidCallback onBack;
  final VoidCallback onMore;
  final bool floatingWindow;
  final bool mobile;
  final VoidCallback? onTitlePressed;
  final VoidCallback? onOpenFloatingWindow;

  @override
  Widget build(BuildContext context) {
    if (floatingWindow) {
      return ReaderTopBar(
        title: novel.title,
        backgroundColor: backgroundColor,
        onBackPressed: onBack,
        hideFavorite: true,
        onMorePressed: onMore,
      );
    }
    return Obx(() {
      final libraryVm = Get.find<NovelLibraryViewModel>();
      final index = libraryVm.novels.indexWhere((item) => item.id == novel.id);
      final isFavorite = index >= 0 && libraryVm.novels[index].isFavorite;
      return ReaderTopBar(
        title: novel.title,
        backgroundColor: backgroundColor,
        isBookmarked: isFavorite,
        onTitlePressed: mobile ? onTitlePressed : null,
        onBackPressed: onBack,
        onBookmarkPressed: () => libraryVm.toggleFavorite(novel.id),
        onFloatWindowPressed:
            !floatingWindow && ReaderWindowLauncher.isSupported
            ? onOpenFloatingWindow
            : null,
        onMorePressed: onMore,
      );
    });
  }
}
