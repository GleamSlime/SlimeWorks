import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/services/reader_window_protocol.dart';
import 'package:slime_works/core/services/reader_window_service.dart';
import 'package:slime_rust/rust/api/novel_reader.dart';

class _FakeWindow implements ReaderWindowHandle {
  _FakeWindow(this.id);

  @override
  final String id;

  @override
  String get arguments => '';
  int showCalls = 0;
  int hideCalls = 0;
  int closeCalls = 0;

  @override
  Future<void> show() async => showCalls++;

  @override
  Future<void> hide() async => hideCalls++;

  @override
  Future<void> requestClose() async => closeCalls++;
}

class _FakeDesktopWindow implements ReaderDesktopWindow {
  bool alwaysOnTop = false;
  String? title;
  Size? size;
  Size? minimumSize;
  int hideCalls = 0;
  int closeCalls = 0;
  bool preventClose = true;

  @override
  Future<void> setAlwaysOnTop(bool value) async => alwaysOnTop = value;

  @override
  Future<void> setTitle(String value) async => title = value;

  @override
  Future<void> setMinimumSize(Size value) async => minimumSize = value;

  @override
  Future<void> setPreventClose(bool value) async => preventClose = value;

  @override
  Future<void> setSize(Size value) async => size = value;

  @override
  Future<void> hide() async => hideCalls++;

  @override
  Future<void> close() async => closeCalls++;
}

class _FakeTransport implements ReaderWindowTransport {
  int hideAllCalls = 0;
  final created = <ReaderWindowPayload>[];
  final existing = <ReaderWindowHandle>[];
  final existingPayloads = <String, ReaderWindowPayload>{};
  final desktop = _FakeDesktopWindow();
  bool supported = true;

  @override
  bool get isSupported => supported;

  @override
  Future<ReaderWindowHandle> create(ReaderWindowPayload payload) async {
    created.add(payload);
    final handle = _FakeWindow('new-${created.length}');
    existing.add(handle);
    return handle;
  }

  @override
  Future<void> hideAllWindows() async => hideAllCalls++;

  @override
  ReaderDesktopWindow get currentDesktop => desktop;
}

NovelMetadata _novel(String id) => NovelMetadata(
  id: id,
  title: '书 $id',
  filePath: '/books/$id.txt',
  format: NovelFormat.txt,
  fileSize: BigInt.one,
  modifiedAt: 0,
  addedAt: 0,
  progress: 0,
  isFavorite: false,
  tags: const [],
);

void main() {
  test('不支持的平台不创建窗口', () async {
    final transport = _FakeTransport()..supported = false;
    final service = ReaderWindowService(transport: transport);

    expect(service.isSupported, isFalse);
    await service.openReader(ReaderWindowPayload.local(_novel('a')));
    expect(transport.created, isEmpty);
  });

  test('同一书籍重复打开时复用并显示已有窗口，不创建第二份', () async {
    final transport = _FakeTransport();
    final payload = ReaderWindowPayload.local(_novel('a'));
    final service = ReaderWindowService(transport: transport);

    final first = await service.openReader(payload);
    final second = await service.openReader(payload);

    expect(transport.created, [payload]);
    expect(identical(first, second), isTrue);
    expect((second! as _FakeWindow).showCalls, 1);
  });

  test('新窗口使用紧凑尺寸、最小宽度和置顶设置', () async {
    final transport = _FakeTransport();
    final service = ReaderWindowService(transport: transport);
    final payload = ReaderWindowPayload.local(_novel('a'));

    await service.openReader(payload);
    await service.configureCurrentReader();

    expect(transport.created.single, payload);
    expect(transport.desktop.size, const Size(480, 720));
    expect(transport.desktop.minimumSize, const Size(360, 480));
    expect(transport.desktop.alwaysOnTop, isTrue);
    expect(transport.desktop.title, isEmpty);
  });

  test('最多保留三个阅读窗，复用会刷新 LRU 并关闭最旧窗口', () async {
    final transport = _FakeTransport();
    final service = ReaderWindowService(transport: transport);
    final handles = <String, _FakeWindow>{};
    for (final id in ['a', 'b', 'c']) {
      handles[id] =
          await service.openReader(ReaderWindowPayload.local(_novel(id)))
              as _FakeWindow;
    }

    await service.openReader(ReaderWindowPayload.local(_novel('a')));
    await service.openReader(ReaderWindowPayload.local(_novel('d')));

    expect(transport.created, hasLength(4));
    expect(handles['a']!.closeCalls, 0);
    expect(handles['b']!.closeCalls, 1);
    expect(handles['c']!.closeCalls, 0);
  });

  test('LRU 关闭当前窗口前解除防关闭，普通 Esc 仍只隐藏', () async {
    final transport = _FakeTransport();
    final service = ReaderWindowService(transport: transport);

    await service.closeCurrentReader();

    expect(service.closeRequested, isTrue);
    expect(transport.desktop.preventClose, isFalse);
    expect(transport.desktop.closeCalls, 1);
    expect(transport.desktop.hideCalls, 0);
  });

  test('Esc 隐藏应用全部窗口，不只是当前阅读窗', () async {
    final transport = _FakeTransport();
    final service = ReaderWindowService(transport: transport);

    await service.hideAllWindows();

    expect(transport.hideAllCalls, 1);
    expect(transport.desktop.closeCalls, 0);
  });

  test('返回按钮与红色关闭仍只隐藏当前阅读窗', () async {
    final transport = _FakeTransport();
    final handle = _FakeWindow('current');
    final service = ReaderWindowService(transport: transport);
    service.attachCurrentWindow(handle);

    await service.hideCurrentReader();

    expect(handle.hideCalls, 1);
    expect(transport.desktop.hideCalls, 0);
  });
}
