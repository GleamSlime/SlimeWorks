part of 'ime_service.dart';

const String _prefsLlmCorrectEnabled = 'ime_llm_correct_enabled';
const String _prefsLlmEndpoint = 'ime_llm_endpoint';
const String _prefsLlmModel = 'ime_llm_model';

/// 长句纠错配置（P1）：本地 Ollama / 兼容云拼音网关；与 `ime_config.json` 的 `llm_*` 字段对应。
extension ImeServiceLlmCorrection on ImeService {
  /// 读取本地偏好（由 `init()` 调用）。
  void loadLlmPreferences() {
    final prefs = _prefs;
    llmCorrectEnabled.value = prefs?.getBool(_prefsLlmCorrectEnabled) ?? false;
    llmEndpoint.value = prefs?.getString(_prefsLlmEndpoint) ?? '';
    final storedModel = prefs?.getString(_prefsLlmModel)?.trim() ?? '';
    llmModel.value = storedModel.isEmpty
        ? ImeSharedConfigContract.defaultLlmModel
        : storedModel;
  }

  /// 保存长句纠错配置（endpoint 去掉末尾 `/`；model 为空时回退默认模型）。
  Future<void> setLlmCorrection({
    bool? enabled,
    String? endpoint,
    String? model,
  }) async {
    if (enabled != null) llmCorrectEnabled.value = enabled;
    if (endpoint != null) {
      var trimmed = endpoint.trim();
      while (trimmed.endsWith('/')) {
        trimmed = trimmed.substring(0, trimmed.length - 1);
      }
      llmEndpoint.value = trimmed;
    }
    if (model != null) {
      final trimmed = model.trim();
      llmModel.value = trimmed.isEmpty
          ? ImeSharedConfigContract.defaultLlmModel
          : trimmed;
    }
    final prefs = await _preferences;
    await prefs.setBool(_prefsLlmCorrectEnabled, llmCorrectEnabled.value);
    await prefs.setString(_prefsLlmEndpoint, llmEndpoint.value);
    await prefs.setString(_prefsLlmModel, llmModel.value);
    unawaited(refreshSharedSnapshot());
  }

  /// 在共享配置快照上附加当前长句纠错设置。
  ImeSharedConfig withLlmConfig(ImeSharedConfig base) => base.copyWith(
    llmCorrectEnabled: llmCorrectEnabled.value,
    llmEndpoint: llmEndpoint.value,
    llmModel: llmModel.value,
    llmTimeoutMs: ImeSharedConfigContract.defaultLlmTimeoutMs,
  );
}
