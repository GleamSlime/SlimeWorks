import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/services/node/headless_node_launcher.dart';

// 无头节点的启动参数与环境变量。
//
// 授权码不进 argv：同机任意进程 `ps -ef` 都能看到命令行，
// 等于把节点通行证摊给这台机器上的所有用户；改由 SLIME_NODE_AUTH 传给子进程
// （slime_node 侧 pick_string 已支持该变量）。
void main() {
  group('HeadlessNodeLauncher.buildArguments', () {
    test('带上端口与名称，授权码不出现在命令行', () {
      final args = HeadlessNodeLauncher.buildArguments(
        port: 17888,
        name: '客厅 NAS',
        authCode: 'ABCD-1234',
      );

      expect(args, containsAllInOrder(['--host', '0.0.0.0']));
      expect(args, containsAllInOrder(['--port', '17888']));
      expect(args, containsAllInOrder(['--name', '客厅 NAS']));
      expect(args, isNot(contains('--auth')));
      // 反向钉住：授权码本身也不能以任何形式出现在 argv 里
      expect(args, isNot(contains('ABCD-1234')));
      // 未指定目录时不传，让子进程继承客户端环境，数据目录天然一致
      expect(args, isNot(contains('--data-dir')));
      expect(args, isNot(contains('--log-dir')));
    });

    test('授权码为空时只监听回环，名称空白回落默认名', () {
      final args = HeadlessNodeLauncher.buildArguments(
        port: 17888,
        name: '   ',
        authCode: '  ',
      );

      // 节点侧「非回环 + 无授权码」直接拒启动，这里必须提前收口到 127.0.0.1
      expect(args, containsAllInOrder(['--host', '127.0.0.1']));
      expect(args, isNot(contains('--auth')));
      expect(args, containsAllInOrder(['--name', '本机节点']));
    });

    test('指定目录时追加对应参数', () {
      final args = HeadlessNodeLauncher.buildArguments(
        port: 18000,
        name: 'NAS',
        authCode: 'CODE',
        dataDir: '/mnt/slime',
        logDir: '/mnt/slime/logs',
      );

      expect(args, containsAllInOrder(['--data-dir', '/mnt/slime']));
      expect(args, containsAllInOrder(['--log-dir', '/mnt/slime/logs']));
    });
  });

  group('HeadlessNodeLauncher.buildEnvironment', () {
    test('授权码经 SLIME_NODE_AUTH 下发，并去掉首尾空白', () {
      expect(
        HeadlessNodeLauncher.buildEnvironment('  ABCD-1234 '),
        <String, String>{'SLIME_NODE_AUTH': 'ABCD-1234'},
      );
    });

    test('没有授权码时不注入变量（其余环境继续继承客户端）', () {
      expect(HeadlessNodeLauncher.buildEnvironment('   '), isEmpty);
      expect(HeadlessNodeLauncher.buildEnvironment(''), isEmpty);
    });
  });
}
