import 'dart:async';

import 'package:slime_works/core/index.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/services/novel_tag_repository.dart';
import 'package:slime_works/view_models/tag_management_controller.dart';

/// 标签管理页 ViewModel：把 BasePage 可见性/销毁生命周期接到控制器上。
class LibraryTagManagementViewModel extends BaseViewModel {
  LibraryTagManagementViewModel({TagManagementController? controller})
    : controller =
          controller ?? _createDefaultController();

  final TagManagementController controller;

  static TagManagementController _createDefaultController() {
    final nodeService = getIt.isRegistered<NodeSettingsService>()
        ? getIt<NodeSettingsService>()
        : NodeSettingsService();
    return TagManagementController(
      repository: NodeAwareNovelTagRepository(nodeService: nodeService),
      nodeScope: nodeService.activeNodeId,
    );
  }

  @override
  Future<void> onInitAsync() async {
    await controller.activate();
    await super.onInitAsync();
  }

  @override
  void onPageVisibilityChanged(bool visible) {
    if (visible) {
      unawaited(controller.activate());
    } else {
      controller.deactivate();
    }
  }

  @override
  void onClose() {
    controller.dispose();
    super.onClose();
  }
}
