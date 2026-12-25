import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/view_models/novel_library_viewmodel.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/services/node/node_actions.dart';
import 'package:slime_works/core/services/node/node_models.dart';
import 'package:slime_works/core/services/node/novel_search_node_service.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/utils/logger.dart';
import 'package:slime_works/pages/collection/library/components/remote_reader_chapter_body.dart';

import 'helpers/fake_node_server.dart';

/// prefs 键名（与 NodeSettingsService 的私有常量保持一致）
const String _kLocalEnabledKey = 'node_local_enabled';

/// 假节点上 `/node/call` 的路径
const String _kCallPath = '/node/call';

/// 直接 new 出服务并只初始化到"可发 HTTP"的程度：
/// init() 负责挂 X-SW-Auth 拦截器 + 读 prefs，本机节点保持关闭以避开 Rust FFI。
Future<NodeSettingsService> createService({Map<String, Object> initialPrefs = const <String, Object>{}}) async {
  SharedPreferences.setMockInitialValues(<String, Object>{
    _kLocalEnabledKey: false,
    ...initialPrefs,
  });
  final service = NodeSettingsService();
  await service.init();
  // init() 会在 200ms 后触发一次后台连通性检测；先让它跑完（此刻 remoteNodes 仍为空），
  // 避免后台 ping 混进后面的请求计数。
  await Future<void>.delayed(const Duration(milliseconds: 350));
  return service;
}

/// 把一个节点塞进服务内存列表（不走 addRemoteNode，避免其自带的连通性探测副作用）
NodeEndpoint mountNode(
  NodeSettingsService service, {
  required String apiBaseUrl,
  String? lanApiBaseUrl,
  String authCode = '',
  String id = 'node-a',
  String name = '测试节点',
}) {
  final node = NodeEndpoint(
    id: id,
    name: name,
    apiBaseUrl: apiBaseUrl,
    lanApiBaseUrl: lanApiBaseUrl,
    authCode: authCode,
  );
  service.remoteNodes.add(node);
  return node;
}

/// 取指定 action 的第一个请求（忽略后台 ping 探测噪声）
FakeNodeRequest requestFor(FakeNodeServer server, String action) =>
    server.requests.firstWhere((r) => r.action == action);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // TestWidgetsFlutterBinding 默认会装上拦截所有 HttpClient 的 mock（一切请求都回 400），
  // 这里把它摘掉，让 Dio 走真实环回 socket 打本机假节点。
  setUpAll(() {
    HttpOverrides.global = null;
  });

  late FakeNodeServer server;

  setUp(() async {
    server = await FakeNodeServer.start();
  });

  tearDown(() async {
    await server.dispose();
  });

  // ── 正常调用链路 ────────────────────────────────────────────────────────

  group('callNodeAction 正常链路', () {
    test('success:true 时原样返回 data，请求体是 {action, params} JSON', () async {
      final service = await createService();
      mountNode(service, apiBaseUrl: server.baseUrl);
      server.responder = (req) => FakeNodeReply.successData(<dynamic>[
            <String, dynamic>{'id': 'n1', 'title': '第一本'},
            <String, dynamic>{'id': 'n2', 'title': '第二本'},
          ]);

      final response = await service.callNodeAction(
        nodeId: 'node-a',
        action: 'list_novels',
        params: <String, dynamic>{'keyword': '第一'},
      );

      final data = response['data'];
      expect(data, isA<List<dynamic>>());
      expect((data as List<dynamic>).length, 2);
      expect(Map<String, dynamic>.from(data.first as Map), <String, dynamic>{
        'id': 'n1',
        'title': '第一本',
      });
      expect(response['success'], isTrue);

      final recorded = requestFor(server, 'list_novels');
      expect(recorded.method, 'POST');
      expect(recorded.path, _kCallPath);
      expect(recorded.header('content-type'), contains('application/json'));
      expect(recorded.params, <String, dynamic>{'keyword': '第一'});
      // 成功调用会把节点标记为在线
      expect(service.nodeConnectivity['node-a'], isTrue);
      expect(service.nodeConnectivityError['node-a'], isEmpty);
    });

    test('写操作附带稳定 operation_id，繁忙重试复用同一个值', () async {
      final service = await createService();
      mountNode(service, apiBaseUrl: server.baseUrl);
      var attempts = 0;
      server.responder = (req) {
        if (req.action != 'save_dashboard_layout') {
          return FakeNodeReply.successData(<String, dynamic>{});
        }
        attempts++;
        if (attempts == 1) {
          return FakeNodeReply(
            statusCode: HttpStatus.serviceUnavailable,
            json: <String, dynamic>{'success': false, 'error': '节点繁忙'},
          );
        }
        return FakeNodeReply.successData(<String, dynamic>{'document': {}});
      };

      await service.callNodeAction(
        nodeId: 'node-a',
        action: 'save_dashboard_layout',
        params: <String, dynamic>{'document': <String, dynamic>{}},
      );

      final requests = server.requests
          .where((r) => r.action == 'save_dashboard_layout')
          .toList();
      expect(requests, hasLength(2));
      final operationId = requests.first.jsonBody?['operation_id'];
      expect(
        operationId,
        isA<String>().having(
          (id) => id,
          'format',
          matches(RegExp(r'^op_[0-9a-z]+_[0-9a-f]{24}$')),
        ),
      );
      expect(requests.last.jsonBody?['operation_id'], operationId);
    });

    test('只读操作不附带 operation_id', () async {
      final service = await createService();
      mountNode(service, apiBaseUrl: server.baseUrl);
      server.responder = (req) => FakeNodeReply.successData(<dynamic>[]);

      await service.callNodeAction(
        nodeId: 'node-a',
        action: 'list_novels',
      );

      final recorded = requestFor(server, 'list_novels');
      expect(recorded.jsonBody?.containsKey('operation_id'), isFalse);
    });

    test('success:false 时抛出含节点 error 文案的异常，且不熔断', () async {
      final service = await createService();
      mountNode(service, apiBaseUrl: server.baseUrl);
      server.responder = (req) =>
          req.action == 'list_novels' ? FakeNodeReply.businessError('集合不存在') : FakeNodeReply.successData(<String, dynamic>{});

      await expectLater(
        service.callNodeAction(nodeId: 'node-a', action: 'list_novels'),
        throwsA(
          isA<Exception>().having((e) => e.toString(), 'message', contains('集合不存在')),
        ),
      );
      expect(service.isNodeCircuitBreaked('node-a'), isFalse);
      // 节点回了 HTTP 应答，业务失败不代表离线
      expect(service.nodeConnectivity['node-a'], isTrue);
      expect(service.nodeConnectivityError['node-a'], contains('集合不存在'));
    });

    test('旧节点不支持备忘录备份时不污染节点连接错误', () async {
      final service = await createService();
      mountNode(service, apiBaseUrl: server.baseUrl);
      server.responder = (req) => FakeNodeReply.businessError(
        'markdown_unknown_action: markdown_backup_get_config',
      );

      await expectLater(
        service.callNodeAction(
          nodeId: 'node-a',
          action: 'markdown_backup_get_config',
        ),
        throwsA(isA<Exception>()),
      );

      expect(service.nodeConnectivityError['node-a'], isEmpty);
      expect(service.isNodeCircuitBreaked('node-a'), isFalse);
    });

    test('节点把业务失败写成 HTTP 500 时也要还原 error 文案', () async {
      // 真实节点（node_server）对业务失败回的是 500 + {"success":false,"error":"…"}，
      // 而 Dio 的默认 validateStatus 会先把这种响应抛成 DioException：文案一旦丢在
      // 响应体里，日志就只剩「status code of 500」，调用方按文案做的「已导入」去重
      // 也永远命中，用户只能看到一句没根据的「请检查磁盘空间」。
      final service = await createService();
      mountNode(service, apiBaseUrl: server.baseUrl);
      server.responder = (req) => req.action == 'import_media_folder'
          ? FakeNodeReply(
              statusCode: HttpStatus.internalServerError,
              json: <String, dynamic>{
                'success': false,
                'error': '该文件夹已导入: /Volumes/T22/图/图集/空相册',
              },
            )
          : FakeNodeReply.successData(<String, dynamic>{});

      Object? caught;
      try {
        await service.callNodeAction(
          nodeId: 'node-a',
          action: 'import_media_folder',
          params: <String, dynamic>{'folder_path': '/Volumes/T22/图/图集/空相册'},
        );
      } catch (e) {
        caught = e;
      }

      expect(caught, isNotNull);
      expect(caught, isNot(isA<DioException>()));
      expect(caught.toString(), contains('该文件夹已导入'));
      expect(service.nodeConnectivityError['node-a'], contains('该文件夹已导入'));
      expect(service.isNodeCircuitBreaked('node-a'), isFalse);
    });

    test('fetchNodeNovels 复用同一条链路并把 data 转成 List<Map>，且带 with_cover=false', () async {
      final service = await createService();
      final node = mountNode(service, apiBaseUrl: server.baseUrl);
      server.responder = (req) => FakeNodeReply.successData(<dynamic>[
            <String, dynamic>{'id': 'n1'},
          ]);

      final novels = await service.fetchNodeNovels(node);
      expect(novels, <Map<String, dynamic>>[
        <String, dynamic>{'id': 'n1'}
      ]);
      final recorded = requestFor(server, 'list_novels');
      expect(recorded, isNotNull);
      // 审计 #3：列表取数显式关闭内嵌封面（旧节点不认识该参数会忽略，行为兼容）
      expect(recorded.params['with_cover'], false);
    });

    test('searchNodeNovels 显式带 with_cover=false，避免整库搜索响应内嵌所有封面', () async {
      final service = await createService();
      final node = mountNode(service, apiBaseUrl: server.baseUrl);
      server.responder = (req) => FakeNodeReply.successData(<dynamic>[
            <String, dynamic>{'id': 'n1', 'title': '命中书'},
          ]);

      final rows = await service.searchNodeNovels(node, '潮水');
      expect(rows, <Map<String, dynamic>>[
        <String, dynamic>{'id': 'n1', 'title': '命中书'}
      ]);
      final recorded = requestFor(server, 'search_all_novels');
      expect(recorded, isNotNull);
      expect(recorded.params['keyword'], '潮水');
      expect(recorded.params['with_cover'], false);
    });
  });

  // ── 熔断 ─────────────────────────────────────────────────────────────────

  group('节点熔断', () {
    test('探测全部失败 → 熔断位为真，后续 callNodeAction 直接抛"已熔断"', () async {
      final service = await createService();
      final deadPort = await freeLoopbackPort();
      mountNode(service, apiBaseUrl: 'http://127.0.0.1:$deadPort');
      await service.checkNodeConnectivity('node-a');

      expect(service.isNodeCircuitBreaked('node-a'), isTrue);
      expect(service.nodeConnectivity['node-a'], isFalse);
      expect(service.nodeConnectivityError['node-a'], '节点不可达');
      await expectLater(
        service.callNodeAction(nodeId: 'node-a', action: 'list_novels'),
        throwsA(
          isA<StateError>().having((e) => e.message, 'message', contains('节点已熔断')),
        ),
      );
    });

    test('resetNodeCircuitBreaker 后指向可用节点即可恢复', () async {
      final service = await createService();
      final deadPort = await freeLoopbackPort();
      mountNode(service, apiBaseUrl: 'http://127.0.0.1:$deadPort');
      await service.checkNodeConnectivity('node-a');
      expect(service.isNodeCircuitBreaked('node-a'), isTrue);

      service.resetNodeCircuitBreaker('node-a');
      expect(service.isNodeCircuitBreaked('node-a'), isFalse);

      // 把地址改到活节点：熔断位是按 id 记录的，改地址不影响它
      service.remoteNodes[0] = service.remoteNodes[0].copyWith(apiBaseUrl: server.baseUrl);
      final response = await service.callNodeAction(nodeId: 'node-a', action: 'list_novels');
      expect(response['success'], isTrue);
      expect(requestFor(server, 'list_novels'), isNotNull);
    });

    test('callNodeAction 连接失败会经快速探测后置熔断位', () async {
      final service = await createService();
      final deadPort = await freeLoopbackPort();
      mountNode(service, apiBaseUrl: 'http://127.0.0.1:$deadPort');

      await expectLater(
        service.callNodeAction(nodeId: 'node-a', action: 'list_novels'),
        throwsA(isA<DioException>()),
      );
      expect(service.isNodeCircuitBreaked('node-a'), isTrue);
      expect(service.nodeConnectivityError['node-a'], contains('熔断'));

      // 熔断后不再发出 HTTP 请求
      final before = server.requests.length;
      await expectLater(
        service.callNodeAction(nodeId: 'node-a', action: 'list_novels'),
        throwsA(isA<StateError>()),
      );
      expect(server.requests.length, before);
    });

    test('熔断+活节点：真实请求会自己把熔断解掉', () async {
      final service = await createService();
      final deadPort = await freeLoopbackPort();
      mountNode(service, apiBaseUrl: 'http://127.0.0.1:$deadPort');
      await service.checkNodeConnectivity('node-a');
      expect(service.isNodeCircuitBreaked('node-a'), isTrue);

      // 只把地址改回活节点，不手动 reset：下一次业务请求的复探应当场解除熔断
      service.remoteNodes[0] = service.remoteNodes[0].copyWith(apiBaseUrl: server.baseUrl);
      server.responder = (req) => req.action == 'ping'
          ? FakeNodeReply.successData(<String, dynamic>{'pong': true})
          : FakeNodeReply.successData(<dynamic>[
              <String, dynamic>{'id': 'n1'}
            ]);

      final response = await service.callNodeAction(nodeId: 'node-a', action: 'list_novels');
      expect(response['success'], isTrue);
      expect(service.isNodeCircuitBreaked('node-a'), isFalse);
      expect(service.nodeConnectivity['node-a'], isTrue);
      expect(requestFor(server, 'list_novels'), isNotNull);
    });

    test('熔断+活节点：并发请求共用一次复探，解除熔断日志只记一条', () async {
      final service = await createService();
      final deadPort = await freeLoopbackPort();
      mountNode(service, apiBaseUrl: 'http://127.0.0.1:$deadPort');
      await service.checkNodeConnectivity('node-a');
      expect(service.isNodeCircuitBreaked('node-a'), isTrue);
      service.remoteNodes[0] = service.remoteNodes[0].copyWith(apiBaseUrl: server.baseUrl);
      server.responder = (req) => req.action == 'ping'
          ? FakeNodeReply.successData(<String, dynamic>{'pong': true})
          : FakeNodeReply.successData(<dynamic>[]);

      final logStart = Loggers.allLogs.length;
      final results = await Future.wait(<Future<Map<String, dynamic>>>[
        for (var i = 0; i < 5; i++)
          service.callNodeAction(
            nodeId: 'node-a',
            action: 'list_novels',
            params: <String, dynamic>{'page': i},
          ),
      ]);
      expect(results.every((r) => r['success'] == true), isTrue);
      expect(service.isNodeCircuitBreaked('node-a'), isFalse);
      expect(server.requestCount(action: 'ping'), 1, reason: '并发请求共用一次复探');
      final unlockLogs = Loggers.allLogs
          .sublist(logStart)
          .where((line) => line.contains('节点复探成功，已自动解除熔断'))
          .toList();
      expect(unlockLogs.length, 1, reason: '单次复探只记一条解除熔断日志');
    });

    test('快速探测首轮失败会复测一次，短时抖动不会误判离线', () async {
      final service = await createService();
      final flaky = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => flaky.close(force: true));
      var healthy = false;
      flaky.listen((request) async {
        if (!healthy) {
          Future<void>.delayed(const Duration(milliseconds: 60), () {
            healthy = true;
          });
          final socket = await request.response.detachSocket(writeHeaders: false);
          socket.destroy();
          return;
        }
        request.response.headers.contentType = ContentType.json;
        request.response.write('{"success":true,"data":{}}');
        await request.response.close();
      });
      mountNode(service, apiBaseUrl: 'http://127.0.0.1:${flaky.port}');
      await expectLater(
        service.callNodeAction(nodeId: 'node-a', action: 'list_novels'),
        throwsA(isA<DioException>()),
      );
      expect(service.isNodeCircuitBreaked('node-a'), isFalse);
      expect(service.nodeConnectivity['node-a'], isNot(false));
    });

    test('旧节点不支持书名搜索 action 时回退书库列表并缓存，不判节点离线', () async {
      final service = await createService();
      mountNode(service, apiBaseUrl: server.baseUrl);
      server.responder = (req) {
        if (req.action == NodeActions.searchNovelsByTitle) {
          return FakeNodeReply.businessError(
            '不支持的动作: search_novels_by_title',
          );
        }
        if (req.action == 'list_novels') {
          return FakeNodeReply.successData(<dynamic>[
            <String, dynamic>{
              'id': 'deep-book',
              'title': '我在综漫世界混迹乐园',
              'folder_id': 'deep',
            },
          ]);
        }
        return FakeNodeReply.successData(<String, dynamic>{});
      };
      final node = service.remoteNodes.first;

      final first = await service.searchNodeNovelsByTitle(node, '综漫乐园');
      expect(first.map((p) => p['id']).toList(), ['deep-book']);
      final listCalls = server.requestCount(action: 'list_novels');
      expect(listCalls, 1);
      expect(service.nodeConnectivity[node.id], isNot(false));

      final second = await service.searchNodeNovelsByTitle(node, '综漫');
      expect(second.map((p) => p['id']).toList(), ['deep-book']);
      expect(
        server.requestCount(action: 'list_novels'),
        listCalls,
        reason: '回退列表缓存复用，且 60 秒内不再反复请求不支持的 action',
      );
      expect(
        server.requestCount(action: NodeActions.searchNovelsByTitle),
        1,
        reason: '不支持标记生效后不应每次输入都重试旧节点不认识的 action',
      );
    });

    test('401 不熔断，错误文案为授权码错误', () async {
      final service = await createService();
      mountNode(service, apiBaseUrl: server.baseUrl, authCode: 'WRONG-CODE');
      server.responder = (req) => FakeNodeReply.unauthorized();

      await service.checkNodeConnectivity('node-a');
      expect(service.isNodeCircuitBreaked('node-a'), isFalse);
      expect(service.nodeConnectivity['node-a'], isFalse);
      expect(service.nodeConnectivityError['node-a'], '授权码错误，请核对节点授权码');

      await expectLater(
        service.callNodeAction(nodeId: 'node-a', action: 'list_novels'),
        throwsA(
          isA<DioException>().having((e) => e.response?.statusCode, 'statusCode', 401),
        ),
      );
      expect(service.isNodeCircuitBreaked('node-a'), isFalse);
      expect(service.nodeConnectivityError['node-a'], '授权码错误，请核对节点授权码');
    });
  });

  // ── 内网地址失效、外网可用 ────────────────────────────────────────────────

  group('LAN 不通 WAN 通', () {
    test('业务调用回退到外网地址，并把应答过的那一路记成首选', () async {
      final service = await createService();
      final deadPort = await freeLoopbackPort();
      mountNode(
        service,
        apiBaseUrl: server.baseUrl,
        lanApiBaseUrl: 'http://127.0.0.1:$deadPort',
      );

      final response = await service.callNodeAction(nodeId: 'node-a', action: 'list_novels');
      expect(response['success'], isTrue);
      // 图片/上传 URL 交给 Image.network 与播放器，没有换地址的机会，只能靠首选指对
      expect(service.getNodeEffectiveBaseUrl('node-a'), server.baseUrl);
      expect(
        service.buildNodeMediaUrl(nodeId: 'node-a', filePath: '/a.jpg'),
        startsWith(server.baseUrl),
      );
    });

    test('连通性探测探通外网后，后续调用不再付内网超时', () async {
      final service = await createService();
      final deadPort = await freeLoopbackPort();
      mountNode(
        service,
        apiBaseUrl: server.baseUrl,
        lanApiBaseUrl: 'http://127.0.0.1:$deadPort',
      );

      await service.checkNodeConnectivity('node-a');
      expect(service.nodeConnectivity['node-a'], isTrue);
      expect(service.getNodeEffectiveBaseUrl('node-a'), server.baseUrl);

      final before = server.requests.length;
      await service.callNodeAction(nodeId: 'node-a', action: 'list_novels');
      // 一发即中：内网那一路没排在候选地址最前面
      expect(server.requests.length, before + 1);
    });

    test('禁止重放的控制指令优先走已应答的外网地址，不再先撞死的内网', () async {
      final service = await createService();
      final deadPort = await freeLoopbackPort();
      mountNode(
        service,
        apiBaseUrl: server.baseUrl,
        lanApiBaseUrl: 'http://127.0.0.1:$deadPort',
      );
      await service.checkNodeConnectivity('node-a');
      expect(service.getNodeEffectiveBaseUrl('node-a'), server.baseUrl);

      server.responder = (req) => req.action == NodeActions.subtitleTaskStart
          ? FakeNodeReply.successData(<String, dynamic>{'task_id': 't1'})
          : FakeNodeReply.successData(<dynamic>[]);
      final before = server.requests.length;
      final response = await service.callNodeAction(
        nodeId: 'node-a',
        action: NodeActions.subtitleTaskStart,
        params: <String, dynamic>{'media_path': '/a.mp3'},
      );
      expect(response['success'], isTrue);
      // 一发即中：不先等内网连接超时，也不跨地址重放
      expect(server.requests.length, before + 1);
      expect(
        server.requests
            .where((r) => r.action == NodeActions.subtitleTaskStart)
            .length,
        1,
      );
    });

    test('改节点地址会作废首选：请求打到新地址而不是旧的首选', () async {
      final service = await createService();
      final deadPort = await freeLoopbackPort();
      final other = await FakeNodeServer.start();
      addTearDown(other.dispose);
      mountNode(
        service,
        apiBaseUrl: server.baseUrl,
        lanApiBaseUrl: 'http://127.0.0.1:$deadPort',
      );
      await service.callNodeAction(nodeId: 'node-a', action: 'list_novels');
      expect(service.getNodeEffectiveBaseUrl('node-a'), server.baseUrl);

      // 用户把外网地址换成另一台机器：旧首选那台还"活着"，不作废就会一直打错地方
      await service.updateRemoteNode(
        service.remoteNodes[0].copyWith(apiBaseUrl: other.baseUrl),
      );
      final response = await service.callNodeAction(nodeId: 'node-a', action: 'list_novels');
      expect(response['success'], isTrue);
      expect(service.getNodeEffectiveBaseUrl('node-a'), other.baseUrl);
      expect(requestFor(other, 'list_novels'), isNotNull);
    });
  });

  // ── 并发打满时的背压（节点回 503） ────────────────────────────────────────

  group('节点并发满（HTTP 503）', () {
    /// 每次都回 503 的节点：模拟连接数打满
    void replyBusyAlways() {
      server.responder = (req) => FakeNodeReply(
        statusCode: HttpStatus.serviceUnavailable,
        json: <String, dynamic>{'success': false, 'error': 'node busy'},
      );
    }

    test('业务调用先 503 后成功：重试吃掉背压，用户侧不报错', () async {
      final service = await createService();
      mountNode(service, apiBaseUrl: server.baseUrl);
      server.responder = (req) => server.requestCount(path: _kCallPath) <= 2
          ? FakeNodeReply(
              statusCode: HttpStatus.serviceUnavailable,
              json: <String, dynamic>{'success': false, 'error': 'node busy'},
            )
          : FakeNodeReply.successData(<String, dynamic>{'ok': true});

      final response = await service.callNodeAction(nodeId: 'node-a', action: 'list_novels');

      expect(response['data'], <String, dynamic>{'ok': true});
      // 1 次首发 + 2 次重试
      expect(server.requestCount(path: _kCallPath), 3);
      expect(service.isNodeCircuitBreaked('node-a'), isFalse);
    });

    test('重试用尽仍 503：抛出但不熔断（节点是在线的）', () async {
      final service = await createService();
      mountNode(service, apiBaseUrl: server.baseUrl);
      replyBusyAlways();

      await expectLater(
        service.callNodeAction(nodeId: 'node-a', action: 'list_novels'),
        throwsA(
          isA<DioException>().having(
            (e) => e.response?.statusCode,
            'statusCode',
            HttpStatus.serviceUnavailable,
          ),
        ),
      );
      expect(server.requestCount(path: _kCallPath), 3);
      expect(service.isNodeCircuitBreaked('node-a'), isFalse);
    });

    test('连通性探测拿到 503 判为在线', () async {
      final service = await createService();
      mountNode(service, apiBaseUrl: server.baseUrl);
      replyBusyAlways();

      await service.checkNodeConnectivity('node-a');

      expect(service.isNodeCircuitBreaked('node-a'), isFalse);
      expect(service.nodeConnectivity['node-a'], isTrue);
      expect(service.nodeConnectivityError['node-a'], isEmpty);
    });
  });

  // ── 并发去重 ──────────────────────────────────────────────────────────────

  group('并发调用去重', () {
    test('同 nodeId+action+params 并发两次只发一个请求', () async {
      final service = await createService();
      mountNode(service, apiBaseUrl: server.baseUrl);
      server.responder = (req) => req.action == 'list_media_collections'
          ? FakeNodeReply(json: <String, dynamic>{'success': true, 'data': <dynamic>[]},
              delay: const Duration(milliseconds: 300))
          : FakeNodeReply.successData(<dynamic>[]);

      final first = service.callNodeAction(
        nodeId: 'node-a',
        action: 'list_media_collections',
        params: <String, dynamic>{'folder_id': 'f1'},
      );
      final second = service.callNodeAction(
        nodeId: 'node-a',
        action: 'list_media_collections',
        params: <String, dynamic>{'folder_id': 'f1'},
      );
      final results = await Future.wait(<Future<Map<String, dynamic>>>[first, second]);

      expect(results[0], same(results[1]));
      expect(server.requestCount(path: _kCallPath, action: 'list_media_collections'), 1);
    });

    test('参数不同不去重，各发一个请求', () async {
      final service = await createService();
      mountNode(service, apiBaseUrl: server.baseUrl);
      server.responder = (req) => FakeNodeReply(
        json: <String, dynamic>{'success': true, 'data': <dynamic>[]},
        delay: const Duration(milliseconds: 150),
      );

      await Future.wait(<Future<Map<String, dynamic>>>[
        service.callNodeAction(
            nodeId: 'node-a', action: 'list_media_collections', params: <String, dynamic>{'k': 1}),
        service.callNodeAction(
            nodeId: 'node-a', action: 'list_media_collections', params: <String, dynamic>{'k': 2}),
      ]);

      expect(server.requestCount(path: _kCallPath, action: 'list_media_collections'), 2);
    });

    test('失败后去重 key 被清理，可以重新发起', () async {
      final service = await createService();
      mountNode(service, apiBaseUrl: server.baseUrl);
      var shouldFail = true;
      server.responder = (req) {
        if (req.action != 'scan_media_folders') {
          return FakeNodeReply.successData(<dynamic>[]);
        }
        return shouldFail
            ? FakeNodeReply.businessError('扫描失败')
            : FakeNodeReply.successData(<dynamic>[
                <String, dynamic>{'id': 'c1'}
              ]);
      };

      final failing = service.callNodeAction(nodeId: 'node-a', action: 'scan_media_folders');
      final duplicated = service.callNodeAction(nodeId: 'node-a', action: 'scan_media_folders');
      await expectLater(failing, throwsA(isA<Exception>()));
      await expectLater(duplicated, throwsA(isA<Exception>()));
      expect(server.requestCount(path: _kCallPath, action: 'scan_media_folders'), 1);

      shouldFail = false;
      final retried = await service.callNodeAction(nodeId: 'node-a', action: 'scan_media_folders');
      expect(retried['data'], isA<List<dynamic>>());
      expect(server.requestCount(path: _kCallPath, action: 'scan_media_folders'), 2);
    });
  });

  // ── 授权头 ────────────────────────────────────────────────────────────────

  group('X-SW-Auth 授权头', () {
    test('配置 authCode 后节点收到 sha256(授权码) 十六进制摘要', () async {
      final service = await createService();
      mountNode(service, apiBaseUrl: server.baseUrl, authCode: 'ABCD-1234-EFGH');

      await service.callNodeAction(nodeId: 'node-a', action: 'list_novels');

      final digest = requestFor(server, 'list_novels').header('x-sw-auth');
      // 与 Rust node_server::auth_code_hash（sha2::Sha256 + trim + 小写 hex）对齐
      expect(digest, sha256.convert(utf8.encode('ABCD-1234-EFGH')).toString());
      expect(digest, NodeSettingsService.authCodeDigest('ABCD-1234-EFGH'));
    });

    test('授权码前后空白被裁剪后仍与节点侧一致', () async {
      final service = await createService();
      mountNode(service, apiBaseUrl: server.baseUrl, authCode: '  ABCD-1234  ');

      await service.callNodeAction(nodeId: 'node-a', action: 'list_novels');

      expect(
        requestFor(server, 'list_novels').header('x-sw-auth'),
        sha256.convert(utf8.encode('ABCD-1234')).toString(),
      );
    });

    test('未配置 authCode 时不发该头', () async {
      final service = await createService();
      mountNode(service, apiBaseUrl: server.baseUrl);

      await service.callNodeAction(nodeId: 'node-a', action: 'list_novels');

      expect(requestFor(server, 'list_novels').header('x-sw-auth'), isNull);
    });

    test('buildNodeMediaUrl 对带授权码的节点把摘要放进 sw_auth 查询参数', () {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final service = NodeSettingsService();
      final node = NodeEndpoint(
        id: 'node-a',
        name: '测试节点',
        apiBaseUrl: 'http://127.0.0.1:17888',
        authCode: 'ABCD-1234',
      );
      service.remoteNodes.add(node);

      final url = service.buildNodeMediaUrl(nodeId: 'node-a', filePath: '/media/a.jpg');
      final uri = Uri.parse(url);
      expect(uri.path, '/node/media');
      expect(uri.queryParameters['path'], '/media/a.jpg');
      expect(uri.queryParameters['sw_auth'], sha256.convert(utf8.encode('ABCD-1234')).toString());
    });

    test('buildNodeNovelCoverUrl：按需封面 URL 带 novel_id/版本号/sw_auth，未知节点返回 null', () {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final service = NodeSettingsService();
      final node = NodeEndpoint(
        id: 'node-a',
        name: '测试节点',
        apiBaseUrl: 'http://127.0.0.1:17888',
        authCode: 'ABCD-1234',
      );
      service.remoteNodes.add(node);

      final url = service.buildNodeNovelCoverUrl(
        nodeId: 'node-a',
        novelId: 'raw-id:with:colon',
        width: 240,
        cacheBuster: 42,
      );
      expect(url, isNotNull);
      final uri = Uri.parse(url!);
      expect(uri.path, '/node/novel_cover');
      expect(uri.queryParameters['novel_id'], 'raw-id:with:colon');
      expect(uri.queryParameters['width'], '240');
      expect(uri.queryParameters['v'], '42');
      expect(uri.queryParameters['sw_auth'], sha256.convert(utf8.encode('ABCD-1234')).toString());

      // cover_version 优先于旧 modified_at，并支持详情 480 档位
      final versioned = Uri.parse(service.buildNodeNovelCoverUrl(
        nodeId: 'node-a',
        novelId: 'raw-id:with:colon',
        width: 480,
        coverVersion: '1700000000000000000-12345',
        cacheBuster: 42,
      )!);
      expect(versioned.queryParameters['width'], '480');
      expect(versioned.queryParameters['v'], '1700000000000000000-12345');

      // 无授权码节点：不带 sw_auth；未知节点：null（调用方显示占位）
      service.remoteNodes.add(const NodeEndpoint(
        id: 'node-b',
        name: '无码节点',
        apiBaseUrl: 'http://127.0.0.1:17889',
      ));
      final noAuth = Uri.parse(service.buildNodeNovelCoverUrl(nodeId: 'node-b', novelId: 'x')!);
      expect(noAuth.queryParameters.containsKey('sw_auth'), isFalse);
      expect(service.buildNodeNovelCoverUrl(nodeId: 'ghost', novelId: 'x'), isNull);
    });

    test('buildNodeNovelEpubImageUrl：按需图片 URL 带 novel_id/resource/版本号/sw_auth', () {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final service = NodeSettingsService();
      service.remoteNodes.add(
        NodeEndpoint(
          id: 'node-a',
          name: '测试节点',
          apiBaseUrl: 'http://127.0.0.1:17888',
          authCode: 'ABCD-1234',
        ),
      );

      final url = service.buildNodeNovelEpubImageUrl(
        nodeId: 'node-a',
        novelId: 'raw-id:with:colon',
        resource: 'OEBPS/img/ch1.png',
        cacheBuster: 42,
      );
      expect(url, isNotNull);
      final uri = Uri.parse(url!);
      expect(uri.path, '/node/novel_epub_image');
      expect(uri.queryParameters['novel_id'], 'raw-id:with:colon');
      expect(uri.queryParameters['resource'], 'OEBPS/img/ch1.png');
      expect(uri.queryParameters['v'], '42');
      expect(
        uri.queryParameters['sw_auth'],
        sha256.convert(utf8.encode('ABCD-1234')).toString(),
      );
      expect(
        service.buildNodeNovelEpubImageUrl(
          nodeId: 'node-a',
          novelId: 'x',
          resource: '',
        ),
        isNull,
      );
      expect(
        service.buildNodeNovelEpubImageUrl(
          nodeId: 'ghost',
          novelId: 'x',
          resource: 'OEBPS/img/ch1.png',
        ),
        isNull,
      );
    });

    test('rewriteRemoteChapterImageUrls 只改写相对图片地址，保留 data/http', () {
      const html =
          "<p>正文</p>"
          '<img src="../img/a.png" alt="图"/>'
          "<img src='OEBPS/img/b.png'>"
          '<img src="data:image/png;base64,AA==">'
          '<img src="https://example.com/c.png">';
      final out = rewriteRemoteChapterImageUrls(
        html,
        (src) =>
            'http://node.example.com/node/novel_epub_image?novel_id=n&resource=${Uri.encodeQueryComponent(src)}&sw_auth=abc',
      );
      expect(
        out,
        contains(
          'src="http://node.example.com/node/novel_epub_image?novel_id=n&amp;resource=..%2Fimg%2Fa.png&amp;sw_auth=abc"',
        ),
      );
      expect(
        out,
        contains(
          "src='http://node.example.com/node/novel_epub_image?novel_id=n&amp;resource=OEBPS%2Fimg%2Fb.png&amp;sw_auth=abc'",
        ),
      );
      expect(out, contains('src="data:image/png;base64,AA=="'));
      expect(out, contains('src="https://example.com/c.png"'));
      expect(out, contains('<p>正文</p>'));
    });
  });

  // ── params 清洗 ───────────────────────────────────────────────────────────

  group('_sanitizeJsonMap 参数清洗', () {
    test('BigInt/DateTime/Uint8List/嵌套 Map/List 均转成 JSON 安全形态', () async {
      final service = await createService();
      mountNode(service, apiBaseUrl: server.baseUrl);

      await service.callNodeAction(
        nodeId: 'node-a',
        action: 'import_media_folder',
        params: <String, dynamic>{
          'big': BigInt.parse('12345678901234567890'),
          'when': DateTime.utc(2026, 1, 2, 3, 4, 5),
          'bytes': Uint8List.fromList(<int>[1, 2, 3]),
          'nested': <Object?, Object?>{
            'inner_big': BigInt.zero,
            'list': <dynamic>[DateTime.utc(2020), 'text', 7, true, null],
            1: '数字键会被转成字符串',
          },
          'plain_num': 3.5,
          'missing': null,
        },
      );

      final params = requestFor(server, 'import_media_folder').params;
      expect(params['big'], '12345678901234567890');
      expect(params['when'], '2026-01-02T03:04:05.000Z');
      expect(params['bytes'], base64Encode(<int>[1, 2, 3]));
      final nested = Map<String, dynamic>.from(params['nested'] as Map);
      expect(nested['inner_big'], '0');
      expect(nested['1'], '数字键会被转成字符串');
      final list = nested['list'] as List<dynamic>;
      expect(list[0], '2020-01-01T00:00:00.000Z');
      expect(list.sublist(1), <dynamic>['text', 7, true, null]);
      expect(params['plain_num'], 3.5);
      // null 保留为 JSON null（_sanitizeJsonValue 对 null 直接返回 null）
      expect(params.containsKey('missing'), isTrue);
      expect(params['missing'], isNull);
    });

    test('未知类型退化为 toString()', () async {
      final service = await createService();
      mountNode(service, apiBaseUrl: server.baseUrl);

      await service.callNodeAction(
        nodeId: 'node-a',
        action: 'update_novel_info',
        params: <String, dynamic>{'duration': const Duration(seconds: 5)},
      );

      expect(requestFor(server, 'update_novel_info').params['duration'], '0:00:05.000000');
    });

    test('清洗后的参数参与去重 key（同值不同实例也算同一 key）', () async {
      final service = await createService();
      mountNode(service, apiBaseUrl: server.baseUrl);
      server.responder = (req) => FakeNodeReply(
        json: <String, dynamic>{'success': true, 'data': <dynamic>[]},
        delay: const Duration(milliseconds: 200),
      );

      final a = service.callNodeAction(
        nodeId: 'node-a',
        action: 'list_smart_folders',
        params: <String, dynamic>{'id': BigInt.from(42)},
      );
      final b = service.callNodeAction(
        nodeId: 'node-a',
        action: 'list_smart_folders',
        params: <String, dynamic>{'id': BigInt.parse('42')},
      );
      await Future.wait(<Future<Map<String, dynamic>>>[a, b]);

      expect(server.requestCount(path: _kCallPath, action: 'list_smart_folders'), 1);
    });
  });

  // ── 流量统计（_recordAppTraffic） ────────────────────────────────────────

  group('调用后的流量统计', () {
    test('成功调用会把收发字节写进 appTxKbps/appRxKbps', () async {
      final service = await createService();
      mountNode(service, apiBaseUrl: server.baseUrl);

      expect(service.appTxKbps.value, 0);
      await service.callNodeAction(
        nodeId: 'node-a',
        action: 'list_novels',
        params: <String, dynamic>{'keyword': 'x' * 200},
      );

      expect(service.appTxKbps.value, greaterThan(0));
      expect(service.appRxKbps.value, greaterThan(0));
      // 空闲 1.5s 后归零
      await Future<void>.delayed(const Duration(milliseconds: 1600));
      service.syncTrafficDisplayNow();
      expect(service.appTxKbps.value, 0);
      expect(service.appRxKbps.value, 0);
    });
  });

  // ── 书库清空与 AI 标签缓存 ───────────────────────────────────────────────

  group('清空节点书库 / AI 解析任务', () {
    test('clearNodeNovels 把勾选项原样写成 clear_ai_cache', () async {
      final service = await createService();
      mountNode(service, apiBaseUrl: server.baseUrl);
      server.responder = (req) => FakeNodeReply.successData(<String, dynamic>{'cleared': '3', 'ai_cache_cleared': false});

      await service.clearNodeNovels(nodeId: 'node-a', clearAiCache: false);
      expect(requestFor(server, 'clear_all_novels').params, <String, dynamic>{'clear_ai_cache': false});

      await service.clearNodeNovels(nodeId: 'node-a', clearAiCache: true);
      final repeated = server.requests.where((r) => r.action == 'clear_all_novels').toList();
      expect(repeated.length, 2);
      expect(repeated.last.params, <String, dynamic>{'clear_ai_cache': true});
    });

    test('clearNodeNovels 对未配置节点直接抛错，不发请求', () async {
      final service = await createService();
      await expectLater(
        service.clearNodeNovels(nodeId: 'node-missing', clearAiCache: true),
        throwsA(isA<StateError>()),
      );
      expect(server.requestCount(path: _kCallPath), 0);
    });

    test('createNodeNovelAiTask 默认复用缓存，勾选后带 ignore_cache', () async {
      final service = await createService();
      mountNode(service, apiBaseUrl: server.baseUrl);
      server.responder = (req) => FakeNodeReply.successData(<String, dynamic>{
            'task': <String, dynamic>{
              'id': 'task-1',
              'status': 'running',
              'total_books': 1,
              'completed_books': 0,
              'failed_books': 0,
              'total_samples': 3,
              'completed_samples': 0,
              'current_title': '',
              'model_label': 'model-a',
              'items': <Map<String, dynamic>>[],
            },
          });

      await service.createNodeNovelAiTask(
        nodeId: 'node-a',
        novelIds: const <String>['n1'],
        model: const <String, dynamic>{'url': 'http://127.0.0.1:11434'},
      );
      expect(requestFor(server, 'create_novel_ai_task').params['ignore_cache'], isFalse);

      await service.createNodeNovelAiTask(
        nodeId: 'node-a',
        novelIds: const <String>['n1'],
        model: const <String, dynamic>{'url': 'http://127.0.0.1:11434'},
        ignoreCache: true,
      );
      final requests = server.requests.where((r) => r.action == 'create_novel_ai_task').toList();
      expect(requests.last.params['ignore_cache'], isTrue);
      expect(requests.last.params['novel_ids'], <String>['n1']);
    });
  });

  // ── 本机回环不按远程节点探测 ──────────────────────────────────────────────

  group('本机回环调用', () {
    test('成功调用不写入远程节点连通状态', () async {
      final service = await createService();
      service.localNodePort.value = Uri.parse(server.baseUrl).port;
      server.responder = (req) =>
          FakeNodeReply.successData(<String, dynamic>{'cpu_usage_percent': 1});

      final response = await service.callLocalNodeAction(
        action: 'get_system_metrics',
      );

      expect(response['success'], isTrue);
      expect(service.nodeConnectivity.containsKey('__local_loopback__'), isFalse);
      expect(service.nodeConnectivityError.containsKey('__local_loopback__'), isFalse);
      expect(service.isNodeCircuitBreaked('__local_loopback__'), isFalse);
    });

    test('失败调用不熔断、不写连通错误且不做远程探测', () async {
      final service = await createService();
      final deadPort = await freeLoopbackPort();
      service.localNodePort.value = deadPort;

      await expectLater(
        service.callLocalNodeAction(action: 'get_system_metrics', silent: false),
        throwsA(isA<DioException>()),
      );
      expect(service.isNodeCircuitBreaked('__local_loopback__'), isFalse);
      expect(service.nodeConnectivityError.containsKey('__local_loopback__'), isFalse);
      expect(service.nodeConnectivity.containsKey('__local_loopback__'), isFalse);

      // 再次调用仍是普通网络异常，而不是被远程熔断拦下。
      await expectLater(
        service.callLocalNodeAction(action: 'get_system_metrics', silent: false),
        throwsA(isA<DioException>()),
      );
    });
  });

  // ── 远程全文搜索分页聚合 ────────────────────────────────────────────────

  group('远程全文搜索分页', () {
    test('超过 2000 条结果时按游标继续翻页并全部聚合，不再截断', () async {
      final service = await createService();
      final node = mountNode(service, apiBaseUrl: server.baseUrl);
      service.activeNodeId.value = node.id;
      const total = 2500;
      const pageSize = 200;
      server.responder = (req) {
        if (req.action == 'ensure_novel_search_index') {
          return FakeNodeReply.successData(<String, dynamic>{});
        }
        if (req.action == 'search_all_novels_page') {
          final cursor = req.params['cursor']?.toString();
          final offset = cursor == null || cursor.isEmpty
              ? 0
              : int.parse(cursor);
          final end = (offset + pageSize).clamp(0, total);
          return FakeNodeReply.successData(<String, dynamic>{
            'mode': 'index',
            'items': <Map<String, dynamic>>[
              for (var i = offset; i < end; i++)
                <String, dynamic>{'id': 'n$i', 'title': '书$i', 'format': 'txt'},
            ],
            'has_more': end < total,
            'next_cursor': end < total ? '$end' : null,
            'total': total,
          });
        }
        return FakeNodeReply.successData(<dynamic>[]);
      };

      await getIt.reset();
      getIt.registerSingleton<NodeSettingsService>(service);
      final vm = Get.put(NovelLibraryViewModel());
      addTearDown(() async {
        Get.delete<NovelLibraryViewModel>(force: true);
        await getIt.reset();
      });

      await vm.searchInContent('潮水');

      expect(vm.contentSearchResults.length, total);
      expect(vm.contentSearchResults.map((n) => n.id).toSet().length, total);
      final pages = server.requests
          .where((r) => r.action == 'search_all_novels_page')
          .toList();
      expect(pages.length, (total / pageSize).ceil());
      expect(pages.last.params['limit'], 200);
    });
  });

  // ── 兜底：不存在的节点 ───────────────────────────────────────────────────

  test('未配置的 nodeId 直接抛 StateError，不发请求', () async {
    final service = await createService();
    await expectLater(
      service.callNodeAction(nodeId: 'node-missing', action: 'list_novels'),
      throwsA(isA<StateError>().having((e) => e.message, 'message', contains('节点不存在'))),
    );
    expect(server.requestCount(path: _kCallPath), 0);
  });
}
