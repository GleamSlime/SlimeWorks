import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/services/asr/asr_models.dart';
import 'package:slime_works/core/services/asr/asr_service.dart';
import 'package:slime_works/core/services/asr/asr_settings_service.dart';
import 'package:slime_works/core/services/asr/subtitle_translate_service.dart';

// ASR / 字幕翻译服务的 apiKey 落盘口径。
//
// 两类服务都以整份 JSON 存进 SharedPreferences，apiKey 混在其中——
// 备份/读目录即可拿走。现在 JSON 里不再带该字段，凭据单独进钥匙串。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const String keyServers = 'asr_servers';
  const String keyTranslateServers = 'asr_translate_servers';

  late AsrSettingsService settings;

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    FlutterSecureStorage.setMockInitialValues(<String, String>{});
    settings = AsrSettingsService(AsrService(), SubtitleTranslateService());
  });

  tearDown(() {
    FlutterSecureStorage.setMockInitialValues(<String, String>{});
  });

  List<dynamic> decode(String? raw) =>
      raw == null ? <dynamic>[] : jsonDecode(raw) as List<dynamic>;

  group('AsrSettingsService 的 apiKey 存储', () {
    test('新增服务：prefs 的 JSON 不含 apiKey，钥匙串里有', () async {
      await settings.init();
      await settings.upsertServer(
        AsrServer(name: '内网', url: 'http://10.0.0.2:8000', apiKey: 'sk-asr'),
      );

      final prefs = await SharedPreferences.getInstance();
      expect(decode(prefs.getString(keyServers)).first.containsKey('apiKey'), isFalse);
      expect(
        await const FlutterSecureStorage().read(
          key: AsrSettingsService.asrApiKeyStorageKey('http://10.0.0.2:8000'),
        ),
        'sk-asr',
      );
    });

    test('旧版明文 JSON：加载后搬进钥匙串并改写掉明文那份', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        keyServers: jsonEncode(<Map<String, dynamic>>[
          <String, dynamic>{'name': '老数据', 'url': 'http://legacy:8000', 'apiKey': 'sk-legacy'},
        ]),
        keyTranslateServers: jsonEncode(<Map<String, dynamic>>[
          <String, dynamic>{'name': '老翻译', 'url': 'http://legacy:5000', 'apiKey': 'sk-tr'},
        ]),
      });

      await settings.init();

      expect(settings.servers.single.apiKey, 'sk-legacy');
      expect(settings.translateServers.single.apiKey, 'sk-tr');

      final prefs = await SharedPreferences.getInstance();
      expect(decode(prefs.getString(keyServers)).first.containsKey('apiKey'), isFalse);
      expect(
        decode(prefs.getString(keyTranslateServers)).first.containsKey('apiKey'),
        isFalse,
      );
      expect(
        await const FlutterSecureStorage().read(
          key: AsrSettingsService.translateApiKeyStorageKey('http://legacy:5000'),
        ),
        'sk-tr',
      );
    });

    test('删除服务：钥匙串不留孤儿 apiKey', () async {
      await settings.init();
      await settings.upsertServer(
        AsrServer(name: '待删', url: 'http://gone:8000', apiKey: 'sk-gone'),
      );
      await settings.upsertTranslateServer(
        TranslateServer(name: '待删翻译', url: 'http://gone:5000', apiKey: 'sk-gone-tr'),
      );

      await settings.removeServer('http://gone:8000');
      await settings.removeTranslateServer('http://gone:5000');

      expect(
        await const FlutterSecureStorage().read(
          key: AsrSettingsService.asrApiKeyStorageKey('http://gone:8000'),
        ),
        isNull,
      );
      expect(
        await const FlutterSecureStorage().read(
          key: AsrSettingsService.translateApiKeyStorageKey('http://gone:5000'),
        ),
        isNull,
      );
    });

    test('清空 apiKey 时连钥匙串里的旧凭据一起删', () async {
      await settings.init();
      await settings.upsertServer(
        AsrServer(name: '有密钥', url: 'http://a:8000', apiKey: 'sk-a'),
      );
      final key = AsrSettingsService.asrApiKeyStorageKey('http://a:8000');
      expect(await const FlutterSecureStorage().read(key: key), 'sk-a');

      await settings.upsertServer(
        AsrServer(name: '有密钥', url: 'http://a:8000', apiKey: ''),
      );
      expect(await const FlutterSecureStorage().read(key: key), isNull);
    });
  });
}
