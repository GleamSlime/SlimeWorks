import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/pages/markdown/widgets/markdown_dialogs.dart';

void main() {
  testWidgets('加密密码必须非空且两次一致', (tester) async {
    MarkdownPasswordResult? result;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        supportedLocales: const [Locale('en', 'US')],
        locale: const Locale('en', 'US'),
        home: Builder(
          builder: (context) => Scaffold(
            body: ElevatedButton(
              onPressed: () async {
                result = await showMarkdownPasswordDialog(
                  context,
                  title: '加密文件夹',
                  confirmLabel: '加密',
                  requireConfirmation: true,
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey('markdown-vault-password-submit')),
    );
    await tester.pump();
    expect(find.text('请输入密码'), findsOneWidget);
    expect(result, isNull);

    await tester.enterText(
      find.byKey(const ValueKey('markdown-vault-password')),
      'secret-one',
    );
    await tester.enterText(
      find.byKey(const ValueKey('markdown-vault-password-confirm')),
      'secret-two',
    );
    await tester.tap(
      find.byKey(const ValueKey('markdown-vault-password-submit')),
    );
    await tester.pump();
    expect(find.text('两次输入的密码不一致'), findsOneWidget);
    expect(result, isNull);

    await tester.enterText(
      find.byKey(const ValueKey('markdown-vault-password-confirm')),
      'secret-one',
    );
    await tester.tap(
      find.byKey(const ValueKey('markdown-vault-password-submit')),
    );
    await tester.pumpAndSettle();
    expect(result?.password, 'secret-one');
  });
}
