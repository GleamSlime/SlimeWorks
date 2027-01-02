import 'package:get/get.dart';
import 'package:slime_works/core/services/clipboard_service.dart';
import 'package:slime_works/core/viewmodels/base_viewmodel.dart';

/// 剪切板历史页状态：列表、内联解密预览（仅内存）、删除与清空。
///
/// 预览内容只保存在 RxMap 中，页面销毁时清空；不写 SharedPreferences、不落日志。
class ClipboardHistoryViewModel extends BaseViewModel {
  ClipboardHistoryViewModel({required this.service});

  final ClipboardService service;

  /// 当前节点的剪切板历史元数据（含删除墓碑）。
  final RxList<ClipboardEntry> entries = <ClipboardEntry>[].obs;

  /// 列表加载失败原因（节点不可达 / 旧节点不支持 / 授权失败等）。
  final Rxn<String> loadError = Rxn<String>();

  /// 正在刷新列表。
  final RxBool refreshing = false.obs;

  /// 正在下载并解密的条目 ID 集合。
  final RxSet<String> loadingPreview = <String>{}.obs;

  /// 已解密预览内容（仅内存）：item_id → 文本或图片字节。
  final RxMap<String, ClipboardDecryptedContent> previews =
      <String, ClipboardDecryptedContent>{}.obs;

  /// 预览失败原因（密钥不匹配 / 密文损坏 / 条目已删除等）：item_id → 文案。
  final RxMap<String, String> previewErrors = <String, String>{}.obs;

  /// 正在复制到系统剪切板的条目 ID 集合。
  final RxSet<String> copying = <String>{}.obs;

  /// 正在把当前系统剪切板同步到节点。
  final RxBool syncingCurrent = false.obs;

  /// 当前节点保留策略（读取失败时保持 null，不阻塞历史列表）。
  final Rxn<ClipboardConfig> config = Rxn<ClipboardConfig>();

  /// 最近一次分页拉取的游标（调试与展示用）。
  int get lastCursor => _lastCursor;
  int _lastCursor = 0;

  @override
  Future<void> onInitAsync() async {
    await super.onInitAsync();
    await load();
  }

  @override
  void onClose() {
    // 页面销毁时立即释放内存中的明文预览。
    previews.clear();
    previewErrors.clear();
    loadingPreview.clear();
    copying.clear();
    super.onClose();
  }

  /// 重新拉取当前节点全部历史（分页拉完）。
  Future<void> load() async {
    if (refreshing.value) return;
    refreshing.value = true;
    try {
      await service.init();
      final result = await service.listEntries();
      entries.assignAll(result.entries);
      _lastCursor = result.cursor;
      loadError.value = null;
    } on ClipboardException catch (error) {
      loadError.value = error.message;
    } catch (error) {
      loadError.value = ClipboardException.from(error).message;
    } finally {
      refreshing.value = false;
      try {
        if (!isClosed) update();
      } catch (_) {}
    }
    // 保留策略读取失败只影响说明行，不影响历史列表展示。
    try {
      config.value = await service.fetchConfig();
    } catch (_) {
      config.value = null;
    }
  }

  /// 切换某条目的内联解密预览；再次点击收起并清掉内存明文。
  Future<void> togglePreview(ClipboardEntry entry) async {
    final id = entry.itemId;
    if (previews.containsKey(id) || previewErrors.containsKey(id)) {
      clearPreview(id);
      return;
    }
    if (loadingPreview.contains(id)) return;
    loadingPreview.add(id);
    previewErrors.remove(id);
    try {
      final content = await service.decryptEntry(entry);
      previews[id] = content;
    } on ClipboardException catch (error) {
      previewErrors[id] = error.message;
    } catch (error) {
      previewErrors[id] = ClipboardException.from(error).message;
    } finally {
      loadingPreview.remove(id);
    }
  }

  /// 把条目解密后写入系统剪切板（明文只经内存中转，不落盘/不写日志）。
  ///
  /// 未预览时先按需解密并保留在内存预览中，避免重复下载。
  Future<void> copyEntry(ClipboardEntry entry) async {
    final id = entry.itemId;
    if (copying.contains(id)) return;
    copying.add(id);
    try {
      final content = previews[id] ?? await service.decryptEntry(entry);
      previews[id] = content;
      previewErrors.remove(id);
      await service.writeDecryptedToSystemClipboard(content, mime: entry.mime);
    } on ClipboardException catch (error) {
      previewErrors[id] = error.message;
      rethrow;
    } catch (error) {
      final wrapped = ClipboardException.from(error);
      previewErrors[id] = wrapped.message;
      throw wrapped;
    } finally {
      copying.remove(id);
    }
  }

  /// 前台显式同步当前系统剪切板到当前节点；返回是否实际产生了新条目。
  Future<bool> syncCurrentClipboard() async {
    if (syncingCurrent.value) return false;
    syncingCurrent.value = true;
    try {
      final result = await service.syncCurrentClipboard();
      await load();
      return result.accepted;
    } finally {
      syncingCurrent.value = false;
    }
  }

  /// 清掉单条预览的内存内容。
  void clearPreview(String itemId) {
    previews.remove(itemId);
    previewErrors.remove(itemId);
  }

  /// 删除单条历史并刷新列表；失败时抛出 [ClipboardException] 由页面提示。
  Future<bool> deleteEntry(String itemId) async {
    final deleted = await service.deleteEntry(itemId);
    clearPreview(itemId);
    await load();
    return deleted;
  }

  /// 清空历史并刷新列表；失败时抛出 [ClipboardException] 由页面提示。
  Future<int> clearAll() async {
    final cleared = await service.clearAll();
    previews.clear();
    previewErrors.clear();
    await load();
    return cleared;
  }
}
