import 'package:get/get.dart';

import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/game_library_service.dart';
import 'package:slime_works/core/viewmodels/base_viewmodel.dart';
import 'package:slime_works/pages/game_library/models/game_library_models.dart';

class GameLibrarySettingsViewModel extends BaseViewModel {
  final GameLibraryService _service = getIt<GameLibraryService>();

  final Rxn<GameLibrarySettings> settings = Rxn<GameLibrarySettings>();

  @override
  Future<void> onInitAsync() async {
    await super.onInitAsync();
    await _service.init();
    settings.value = await _service.getSettings();
  }

  Future<void> saveSettings(GameLibrarySettings next) async {
    await _service.updateSettings(next);
    settings.value = next;
  }

  /// TODO(#46): 当前仅导出数据库备份提示，不是真实备份；修复前 UI 不得提示导出成功。
  String exportBackupJson() {
    return '{"note": "请直接复制数据库文件进行备份"}';
  }

  /// TODO(#46): 实现带版本校验、导入前备份和事务回滚的 SQLite 数据恢复。
  Future<void> importBackupJson(String jsonText) async {}
}
