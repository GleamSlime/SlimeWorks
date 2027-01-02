import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/services/ime/ime_shared_contract.dart';

void main() {
  test('共享配置默认值、往返编码与节点重载判定', () {
    final defaults = ImeSharedConfig.defaults(nowMs: 100);
    expect(defaults.nodeId, ImeSharedConfig.localNodeId);
    expect(defaults.authRef, 'ime_node_auth_local');
    expect(defaults.predictTimeoutMs, 160);
    expect(defaults.clipboardRealtime, false);

    final remote = defaults.copyWith(
      nodeMode: ImeNodeMode.remote,
      nodeId: 'node-abc',
      nodeEndpoint: 'https://node.example:17888',
      skinId: ImeSkinId.blackCatPink,
      dictVersion: '1.0.0',
      dictTier: 'lite',
    );
    final decoded = ImeSharedConfig.decode(remote.encode());
    expect(decoded, isNotNull);
    expect(decoded!.nodeId, 'node-abc');
    expect(decoded.authRef, 'ime_node_auth_node-abc');
    expect(decoded.skinId, ImeSkinId.blackCatPink);
    expect(decoded.dictTier, 'lite');
    expect(decoded.needsNodeReloadComparedTo(defaults), isTrue);
    expect(decoded.needsNodeReloadComparedTo(remote), isFalse);
  });

  test('共享配置不落任何凭据字段且非法版本/越界值被拒绝或钳制', () {
    final json = ImeSharedConfig.defaults().toJson();
    expect(json.containsKey('auth_code'), isFalse);
    expect(json.containsKey('key'), isFalse);
    expect(json['auth_ref'], 'ime_node_auth_local');

    final wrongVersion = Map<String, dynamic>.from(json);
    wrongVersion['schema_version'] = 99;
    expect(ImeSharedConfig.decode(jsonEncode(wrongVersion)), isNull);

    final missingNode = Map<String, dynamic>.from(json);
    missingNode['node_id'] = '';
    expect(ImeSharedConfig.decode(jsonEncode(missingNode)), isNull);

    final tainted = Map<String, dynamic>.from(json);
    tainted['predict_timeout_ms'] = 99999;
    tainted['clipboard_poll_ms'] = 1;
    tainted['clipboard_max_items'] = 0;
    final parsed = ImeSharedConfig.decode(jsonEncode(tainted))!;
    expect(parsed.predictTimeoutMs, 500);
    expect(parsed.clipboardPollMs, 500);
    expect(parsed.clipboardMaxItems, 1);

    expect(ImeSharedConfig.decode('not-json'), isNull);
  });

  test('长句纠错配置字段默认关闭、可往返并钳制超时', () {
    final defaults = ImeSharedConfig.defaults();
    expect(defaults.llmCorrectEnabled, isFalse);
    expect(defaults.llmEndpoint, '');
    expect(defaults.llmModel, ImeSharedConfigContract.defaultLlmModel);
    expect(defaults.llmTimeoutMs, ImeSharedConfigContract.defaultLlmTimeoutMs);

    final enabled = defaults.copyWith(
      llmCorrectEnabled: true,
      llmEndpoint: 'http://127.0.0.1:11434',
      llmModel: 'qwen2.5:7b',
      llmTimeoutMs: 2500,
    );
    final decoded = ImeSharedConfig.decode(enabled.encode())!;
    expect(decoded.llmCorrectEnabled, isTrue);
    expect(decoded.llmEndpoint, 'http://127.0.0.1:11434');
    expect(decoded.llmModel, 'qwen2.5:7b');
    expect(decoded.llmTimeoutMs, 2500);

    final json = enabled.toJson();
    json['llm_timeout_ms'] = 999999;
    json['llm_model'] = '   ';
    final clamped = ImeSharedConfig.decode(jsonEncode(json))!;
    expect(clamped.llmTimeoutMs, ImeSharedConfigContract.maxLlmTimeoutMs);
    expect(clamped.llmModel, ImeSharedConfigContract.defaultLlmModel);
  });
}
