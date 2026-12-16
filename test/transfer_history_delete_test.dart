import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/services/lan_transfer_service.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/pages/lan_transfer/components/transfer_history.dart';

void main() {
  testWidgets('删除传输记录：取消不删除，仅删除记录不删文件', (tester) async {
    var recordDeletes = 0;
    var fileDeletes = 0;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: Scaffold(
          body: TransferHistory(
            items: [
              TransferItem(
                transferId: 't1',
                senderDeviceId: 'remote',
                senderDeviceName: '远端设备',
                receiverDeviceId: 'local',
                transferType: TransferType.file,
                fileName: 'a.bin',
                filePath: '/tmp/a.bin',
                status: TransferStatus.completed,
                progress: 1,
                createdAt: '2026-01-01T00:00:00Z',
                updatedAt: '2026-01-01T00:00:01Z',
              ),
            ],
            onCancel: (_) {},
            onDelete: (_) => recordDeletes++,
            onDeleteWithFile: (_) => fileDeletes++,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    Future<void> openDeleteDialog() async {
      await tester.tap(find.text('删除').last);
      await tester.pumpAndSettle();
      expect(find.text('是否同时删除已保存的文件？'), findsOneWidget);
    }

    await openDeleteDialog();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(recordDeletes, 0);
    expect(fileDeletes, 0);

    await openDeleteDialog();
    await tester.tap(find.byKey(const ValueKey('app-dialog-close')));
    await tester.pumpAndSettle();
    expect(recordDeletes, 0);
    expect(fileDeletes, 0);

    await openDeleteDialog();
    await tester.tap(find.text('仅删除记录'));
    await tester.pumpAndSettle();
    expect(recordDeletes, 1);
    expect(fileDeletes, 0);
  });
}
