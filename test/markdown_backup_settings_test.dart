import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/components/buttons/animated_button.dart';
import 'package:slime_works/core/services/markdown_library_service.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/pages/markdown/models/markdown_backup_models.dart';
import 'package:slime_works/pages/markdown/models/markdown_models.dart';
import 'package:slime_works/pages/markdown/widgets/markdown_backup_dialog.dart';

void main() {
  late FakeBackupApi api;

  setUp(() {
    api = FakeBackupApi();
  });

  Future<void> pumpDialog(
    WidgetTester tester, {
    Size size = const Size(1100, 900),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => showMarkdownBackupDialog(context, api: api),
                child: const Text('open-backup'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open-backup'));
    await tester.pumpAndSettle();
  }

  testWidgets('非法时间、端口、邮箱和卷预算均阻止保存', (tester) async {
    await pumpDialog(tester);
    await tester.enterText(
      find.byKey(const ValueKey('markdown-backup-time')),
      '25:99',
    );
    await tester.enterText(
      find.byKey(const ValueKey('markdown-backup-port')),
      '70000',
    );
    await tester.enterText(
      find.byKey(const ValueKey('markdown-backup-recipients')),
      'not-an-email',
    );
    await tester.enterText(
      find.byKey(const ValueKey('markdown-backup-volume')),
      '2',
    );
    await tester.tap(find.byKey(const ValueKey('markdown-backup-save')));
    await tester.pump();

    expect(find.text('请输入有效时间（HH:MM）'), findsOneWidget);
    expect(find.text('端口需为 1–65535'), findsOneWidget);
    expect(find.text('收件人邮箱格式不正确'), findsOneWidget);
    expect(find.text('每卷预算需为 3–100 MiB'), findsOneWidget);
    expect(api.savedConfigs, isEmpty);
  });

  testWidgets('密码默认 obscure，空白备份密码保存时不写秘密', (tester) async {
    await pumpDialog(tester);
    final passwordFields = <Finder>[
      find.byKey(const ValueKey('markdown-backup-smtp-secret')),
      find.byKey(const ValueKey('markdown-backup-archive-password')),
      find.byKey(const ValueKey('markdown-backup-archive-confirm')),
    ];
    for (final finder in passwordFields) {
      expect(
        tester.widget<TextField>(finder).obscureText,
        isTrue,
        reason: finder.toString(),
      );
    }

    await tester.tap(find.byKey(const ValueKey('markdown-backup-save')));
    await tester.pumpAndSettle();
    expect(api.savedConfigs, hasLength(1));
    expect(api.secretWrites, isEmpty);
    expect(find.text('配置已保存'), findsOneWidget);
  });

  testWidgets('首次未设置备份密码时空白保存被阻止', (tester) async {
    api.config = api.config.copyWith(archivePasswordSet: false);
    await pumpDialog(tester);
    await tester.tap(find.byKey(const ValueKey('markdown-backup-save')));
    await tester.pump();
    expect(find.text('首次使用请设置备份密码'), findsOneWidget);
    expect(api.savedConfigs, isEmpty);
  });

  testWidgets('输入授权码和两次一致的备份密码后分别写入，不进入配置 JSON', (tester) async {
    api.config = api.config.copyWith(archivePasswordSet: false);
    await pumpDialog(tester);
    await tester.enterText(
      find.byKey(const ValueKey('markdown-backup-smtp-secret')),
      'smtp-sensitive',
    );
    await tester.enterText(
      find.byKey(const ValueKey('markdown-backup-archive-password')),
      'archive-sensitive',
    );
    await tester.enterText(
      find.byKey(const ValueKey('markdown-backup-archive-confirm')),
      'archive-other',
    );
    await tester.tap(find.byKey(const ValueKey('markdown-backup-save')));
    await tester.pump();
    expect(find.text('两次输入的备份密码不一致'), findsOneWidget);
    expect(api.savedConfigs, isEmpty);

    await tester.enterText(
      find.byKey(const ValueKey('markdown-backup-archive-confirm')),
      'archive-sensitive',
    );
    await tester.tap(find.byKey(const ValueKey('markdown-backup-save')));
    await tester.pumpAndSettle();
    expect(api.savedConfigs.single.toSaveJson().containsKey('value'), isFalse);
    expect(api.secretWrites.map((entry) => entry.kind), [
      MarkdownBackupSecretKinds.smtpPassword,
      MarkdownBackupSecretKinds.archivePassword,
    ]);
    expect(api.secretWrites.first.value, 'smtp-sensitive');

    // 保存响应可能是写入秘密前的快照；客户端必须按本次写入更新状态。
    await tester.tap(find.byKey(const ValueKey('markdown-backup-save')));
    await tester.pumpAndSettle();
    expect(api.savedConfigs, hasLength(2));
    expect(find.text('首次使用请设置备份密码'), findsNothing);
  });

  testWidgets('320px 窄屏可纵向滚动且底部保存按钮不溢出，宽屏限宽', (tester) async {
    api.config = MarkdownBackupConfig(
      vaults: [
        for (var i = 0; i < 4; i++)
          MarkdownBackupVault(id: 'v$i', name: '加密文件夹 $i'),
      ],
    );
    await pumpDialog(tester, size: const Size(320, 700));
    expect(tester.takeException(), isNull);
    final dialogRect = tester.getRect(
      find.byKey(const ValueKey('markdown-backup-dialog')),
    );
    expect(dialogRect.left, greaterThanOrEqualTo(0));
    expect(dialogRect.right, lessThanOrEqualTo(320));
    expect(find.byKey(const ValueKey('markdown-backup-save')), findsOneWidget);
    expect(
      tester
          .getBottomLeft(find.byKey(const ValueKey('markdown-backup-save')))
          .dy,
      lessThanOrEqualTo(700),
    );

    await tester.drag(
      find.byKey(const ValueKey('markdown-backup-scroll')),
      const Offset(0, -500),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(
      find.byKey(const ValueKey('markdown-backup-vault-password-v3')),
      findsOneWidget,
    );
  });

  testWidgets('宽屏表单限制最大宽度', (tester) async {
    await pumpDialog(tester, size: const Size(1400, 1000));
    final rect = tester.getRect(
      find.byKey(const ValueKey('markdown-backup-dialog')),
    );
    expect(rect.width, lessThanOrEqualTo(760));
  });

  testWidgets('手动备份先确认，确认后 force 运行且防重复点击', (tester) async {
    final runCompleter = Completer<MarkdownBackupStatus>();
    api.runCompleter = runCompleter;
    await pumpDialog(tester);
    final manual = find.byKey(const ValueKey('markdown-backup-run'));
    await tester.tap(manual);
    await tester.pumpAndSettle();
    expect(find.text('立即备份全部备忘录？'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(api.runs, isEmpty);

    await tester.tap(manual);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('markdown-backup-confirm-run')));
    await tester.pump();
    expect(api.runs, hasLength(1));
    expect(api.lastForce, isTrue);
    await tester.tap(manual);
    await tester.pump();
    expect(api.runs, hasLength(1), reason: '运行期间不能重复提交');

    runCompleter.complete(const MarkdownBackupStatus(lastStatus: 'success'));
    await tester.pumpAndSettle();
    expect(find.text('备份请求已完成，请以最新运行状态为准'), findsOneWidget);
  });

  testWidgets('SMTP 测试先保存当前主机和新授权码，不要求先设置备份密码', (tester) async {
    api.config = api.config.copyWith(archivePasswordSet: false);
    await pumpDialog(tester);
    await tester.enterText(
      find.byKey(const ValueKey('markdown-backup-host')),
      'smtp.new.example',
    );
    await tester.enterText(
      find.byKey(const ValueKey('markdown-backup-smtp-secret')),
      'new-smtp-secret',
    );
    await tester.tap(find.byKey(const ValueKey('markdown-backup-test-smtp')));
    await tester.pumpAndSettle();

    expect(api.savedConfigs.single.smtpHost, 'smtp.new.example');
    expect(
      api.secretWrites.single.kind,
      MarkdownBackupSecretKinds.smtpPassword,
    );
    expect(api.secretWrites.single.value, 'new-smtp-secret');
    expect(api.smtpTests, 1);
  });

  testWidgets('SMTP 失败只显示中文脱敏文案，不回显异常中的秘密', (tester) async {
    api.testError = Exception('SMTP failed: password=super-secret-value');
    await pumpDialog(tester);
    await tester.tap(find.byKey(const ValueKey('markdown-backup-test-smtp')));
    await tester.pumpAndSettle();
    expect(find.textContaining('SMTP 连接测试失败'), findsOneWidget);
    expect(find.textContaining('super-secret-value'), findsNothing);
    expect(find.textContaining('password='), findsNothing);
  });

  testWidgets('旧节点显示升级提示并禁用密码输入和保存', (tester) async {
    api.configError = const MarkdownException(
      'markdown_unknown_action: markdown_backup_get_config',
      code: 'markdown_backup_unsupported',
    );
    await pumpDialog(tester);
    expect(find.text('当前节点不支持邮件备份，请升级节点后重试'), findsOneWidget);
    expect(
      tester
          .widget<TextField>(
            find.byKey(const ValueKey('markdown-backup-smtp-secret')),
          )
          .enabled,
      isFalse,
    );
    final save = tester.widget<AnimatedButton>(
      find.byKey(const ValueKey('markdown-backup-save')),
    );
    expect(save.onTap, isNull);
  });

  testWidgets('vault 密码逐文件夹保存和清除，空白不提交', (tester) async {
    api.config = const MarkdownBackupConfig(
      vaults: [MarkdownBackupVault(id: 'v1', name: '日记', passwordSet: true)],
    );
    await pumpDialog(tester);
    final field = find.byKey(
      const ValueKey('markdown-backup-vault-password-v1'),
    );
    expect(tester.widget<TextField>(field).obscureText, isTrue);
    final saveVault = find.byKey(
      const ValueKey('markdown-backup-vault-save-v1'),
    );
    await tester.ensureVisible(saveVault);
    await tester.pumpAndSettle();
    await tester.tap(saveVault);
    await tester.pump();
    expect(find.text('请输入文件夹密码'), findsOneWidget);
    expect(api.secretWrites, isEmpty);

    await tester.enterText(field, 'vault-sensitive');
    await tester.tap(
      find.byKey(const ValueKey('markdown-backup-vault-save-v1')),
    );
    await tester.pumpAndSettle();
    expect(
      api.secretWrites.single.kind,
      MarkdownBackupSecretKinds.vaultPassword,
    );
    expect(api.secretWrites.single.vaultId, 'v1');

    await tester.tap(
      find.byKey(const ValueKey('markdown-backup-vault-clear-v1')),
    );
    await tester.pumpAndSettle();
    expect(api.clearedSecrets.single, ('vault_password', 'v1'));
  });

  testWidgets('部分分卷和空间不足显示中文状态与已发送数量', (tester) async {
    api.status = const MarkdownBackupStatus(
      lastStatus: 'partial_failure',
      lastError: 'markdown_backup_volume_failed: details',
      volumesSent: 2,
      volumesTotal: 5,
    );
    await pumpDialog(tester);
    expect(find.text('部分分卷发送失败'), findsOneWidget);
    expect(find.text('已发送 2 / 5 卷'), findsOneWidget);
    expect(find.textContaining('某一卷或多卷邮件未成功发送'), findsOneWidget);

    api.status = const MarkdownBackupStatus(
      lastStatus: 'failed',
      lastError: 'markdown_backup_space_insufficient',
    );
    final refresh = find.byTooltip('刷新备份状态');
    await tester.ensureVisible(refresh);
    await tester.pumpAndSettle();
    await tester.tap(refresh);
    await tester.pumpAndSettle();
    expect(find.textContaining('可用空间不足，备份在复制前已中止'), findsOneWidget);
  });

  testWidgets('未知状态错误码不原文展示，避免回显敏感值', (tester) async {
    api.status = const MarkdownBackupStatus(
      lastStatus: 'failed',
      lastError: 'super_sensitive_value',
    );
    await pumpDialog(tester);
    expect(find.textContaining('super_sensitive_value'), findsNothing);
    expect(find.textContaining('节点报告备份未完成'), findsOneWidget);
  });

  testWidgets('异步保存返回前关闭弹窗，返回后不再 setstate', (tester) async {
    final completer = Completer<MarkdownBackupConfig>();
    api.saveCompleter = completer;
    await pumpDialog(tester);
    await tester.tap(find.byKey(const ValueKey('markdown-backup-save')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('markdown-backup-close')));
    await tester.pumpAndSettle();

    completer.complete(api.config);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}

class FakeBackupApi implements MarkdownBackupApi {
  MarkdownBackupConfig config = const MarkdownBackupConfig(
    archivePasswordSet: true,
    smtpHost: 'smtp.example.com',
    smtpUsername: 'sender@example.com',
    fromAddress: 'sender@example.com',
    recipients: ['receiver@example.com'],
  );
  MarkdownBackupStatus status = const MarkdownBackupStatus();
  Object? configError;
  Object? testError;
  Completer<MarkdownBackupConfig>? saveCompleter;
  Completer<MarkdownBackupStatus>? runCompleter;
  final List<MarkdownBackupConfig> savedConfigs = [];
  final List<({String kind, String value, String? vaultId})> secretWrites = [];
  final List<(String, String?)> clearedSecrets = [];
  final List<String> runs = [];
  int smtpTests = 0;
  bool lastForce = false;

  @override
  Future<MarkdownBackupConfig> getBackupConfig() async {
    final error = configError;
    if (error != null) throw error;
    return config;
  }

  @override
  Future<MarkdownBackupStatus> getBackupStatus() async => status;

  @override
  Future<MarkdownBackupConfig> saveBackupConfig(
    MarkdownBackupConfig value,
  ) async {
    savedConfigs.add(value);
    final completer = saveCompleter;
    if (completer != null) return completer.future;
    config = value;
    return value;
  }

  @override
  Future<void> setBackupSecret({
    required String kind,
    required String value,
    String? vaultId,
  }) async {
    secretWrites.add((kind: kind, value: value, vaultId: vaultId));
  }

  @override
  Future<void> clearBackupSecret({
    required String kind,
    String? vaultId,
  }) async {
    clearedSecrets.add((kind, vaultId));
  }

  @override
  Future<void> testBackupSmtp() async {
    smtpTests++;
    final error = testError;
    if (error != null) throw error;
  }

  @override
  Future<MarkdownBackupStatus> runBackup({
    bool force = false,
    String? scheduledDate,
  }) async {
    runs.add(scheduledDate ?? '');
    lastForce = force;
    final completer = runCompleter;
    if (completer != null) return completer.future;
    return status;
  }
}
