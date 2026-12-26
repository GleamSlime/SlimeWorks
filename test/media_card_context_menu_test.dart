import 'package:flutter/foundation.dart';
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_context_menu/smart_context_menu.dart';

import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/index.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/media_prefs_service.dart';
import 'package:slime_works/pages/collection/picture/components/media_collection_card.dart';
import 'package:slime_works/pages/collection/picture/components/media_folder_card.dart';
import 'package:slime_works/pages/collection/picture/components/media_card_context_menu.dart';
import 'package:slime_works/pages/collection/picture/components/media_item_tile.dart';
import 'package:slime_rust/rust/api/media_collection.dart' as media_api;

import 'helpers/page_golden.dart';

/// 三类资源卡片的统一上下文菜单回归测试。
void main() {
  setUpAll(() {
    if (!getIt.isRegistered<MediaPrefsService>()) {
      getIt.registerSingleton<MediaPrefsService>(MediaPrefsService());
    }
  });

  tearDownAll(() {
    if (getIt.isRegistered<MediaPrefsService>()) {
      getIt.unregister<MediaPrefsService>();
    }
  });

  testWidgets('菜单采用 iOS 视觉规格并保留 destructive 分组语义', (tester) async {
    late BuildContext context;
    await _mount(
      tester,
      Builder(
        builder: (buildContext) {
          context = buildContext;
          return const SizedBox();
        },
      ),
    );
    const action = MediaCardMenuAction(
      id: 'rename',
      label: '重命名集合',
      icon: StrokeIcons.driveFileRenameOutline,
      onTap: _noop,
    );
    final item =
        buildMediaCardMenuAction(context, action) as SmartContextMenuSimpleItem;
    final style = buildMediaCardMenuStyle(context);
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final expectedPadding = EdgeInsets.symmetric(
      horizontal: m.kSpace16,
      vertical: m.kSpace12,
    );

    expect(kMediaCardMenuWidth, SmartContextMenuDefaults.menuWidth);
    expect(item.titleStyle?.fontSize, m.fontSize17);
    expect(item.padding, EdgeInsets.zero);
    expect((item.leading as Icon).size, m.iconSize20);
    expect(style.titleStyle.fontSize, m.fontSize17);
    expect(style.itemPadding, expectedPadding);
    expect(style.itemChildrenGap, m.kSpace12);
    expect(style.borderRadius, m.radiusOverlay);
    expect(
      style.backButtonStyle.borderRadius,
      BorderRadius.vertical(top: Radius.circular(m.radiusOverlay.topLeft.x)),
    );
    expect(style.separatorThickness, m.kSpace8);
    expect(style.separatorColor, Colors.transparent);
    // 菜单面板透明，只靠背景模糊、hairline 描边与阴影区分层级。
    expect(style.menuColor, Colors.transparent);
    expect(style.borderColor, s.hairline);
    expect(style.menuShadows, s.elevation(Elevation.floating));
    expect(style.defaultIconSize, m.iconSize20);

    final destructive =
        buildMediaCardMenuAction(
              context,
              const MediaCardMenuAction(
                id: 'delete',
                label: '删除集合',
                destructive: true,
                onTap: _noop,
              ),
            )
            as SmartContextMenuSimpleItem;
    // 危险项不再让 simple 自带着色（会叠加淡红底），改由 customBuilder 自绘透明背景。
    expect(destructive.isDestructive, isFalse);
    expect(destructive.tintColor, isNull);
    expect(destructive.customBuilder, isNotNull);
    expect(destructive.titleStyle?.color, s.danger.color);
    expect(item.leading, isA<Icon>());

    // 收藏两态统一为爱心：未收藏描边、已收藏实心并走主题强调色，大小一致。
    final favoriteOn =
        buildMediaCardMenuAction(
              context,
              const MediaCardMenuAction(
                id: 'favorite',
                label: '取消收藏',
                icon: StrokeIcons.favorite,
                isFavorited: true,
                onTap: _noop,
              ),
            )
            as SmartContextMenuSimpleItem;
    final favoriteOff =
        buildMediaCardMenuAction(
              context,
              const MediaCardMenuAction(
                id: 'favorite',
                label: '收藏',
                icon: StrokeIcons.favoriteBorder,
                isFavorited: false,
                onTap: _noop,
              ),
            )
            as SmartContextMenuSimpleItem;
    final onIcon = favoriteOn.leading! as Icon;
    final offIcon = favoriteOff.leading! as Icon;
    expect(onIcon.icon, CupertinoIcons.heart_fill);
    expect(onIcon.color, s.accent);
    expect(offIcon.icon, CupertinoIcons.heart);
    expect(offIcon.color, s.textPrimary);
    expect(onIcon.size, offIcon.size);
  });

  testWidgets('文件夹卡：右键使用悬浮预览菜单并执行重命名', (tester) async {
    var renamed = 0;
    final card = MediaFolderCard(
      folder: media_api.MediaFolder(
        id: 'f-1',
        name: '2026 春季扫街',
        createdAt: 0,
        order: 0,
      ),
      coverSource: null,
      itemCount: 7,
      resourceCount: 214,
      totalSize: BigInt.from(34567890123),
      typeLabel: '文件夹',
      isSelected: false,
      isRemote: false,
      nodeName: null,
      onTap: () {},
      onLongPress: () {},
      onRename: () => renamed++,
      onDelete: () {},
    );
    await _mount(tester, card);

    expect(find.byType(SmartContextMenu), findsOneWidget);
    final config = tester
        .widget<SmartContextMenu>(find.byType(SmartContextMenu))
        .config!;
    final m = AppTheme.metrics;
    expect(
      config.screenPadding,
      EdgeInsets.fromLTRB(m.kSpace16, m.kSpace32, m.kSpace16, m.kSpace16),
    );
    expect(config.menuGap, m.kSpace12);
    await _openWithSecondaryClick(tester, find.byType(MediaFolderCard));
    expect(_quickAction('rename'), findsOneWidget);
    expect(find.text('重命名文件夹'), findsNothing);

    await _tapQuickAction(tester, 'rename');
    expect(renamed, 1);
  });

  testWidgets('集合卡：远程集合长按提供识别与翻译字幕入口', (tester) async {
    String? language;
    var translateTaps = 0;
    final card = MediaCollectionCard(
      collection: media_api.MediaCollection(
        id: 'remote-c-1',
        title: '远程番剧集',
        folderPath: '/volume/番剧集',
        itemCount: BigInt.from(12),
        createdAt: 0,
        updatedAt: 0,
      ),
      coverSource: null,
      isSelected: false,
      isSelecting: false,
      isRemote: true,
      nodeName: '客厅节点',
      resourceCount: 12,
      totalSize: BigInt.zero,
      isFavorited: false,
      onTap: () {},
      onLongPress: () {},
      onRename: () {},
      onDelete: () {},
      onMove: () {},
      onOpenFolder: () {},
      onToggleFavorite: () {},
      onRecognizeSubtitles: (code) => language = code,
      onTranslateSubtitles: () => translateTaps++,
    );
    await _mount(tester, card);
    await _openWithSecondaryClick(tester, find.byType(MediaCollectionCard));
    await tester.tap(find.text('识别字幕').last);
    await _settleMenuAnimation(tester);
    expect(find.text('日语'), findsOneWidget);
    await _tapMenuItem(tester, '日语');
    expect(language, 'ja');

    await _openWithSecondaryClick(tester, find.byType(MediaCollectionCard));
    await _tapMenuItem(tester, '翻译字幕为中文');
    expect(translateTaps, 1);
  });

  testWidgets('集合卡：右键保留收藏与删除操作', (tester) async {
    var favoriteToggles = 0;
    var deletions = 0;
    final card = MediaCollectionCard(
      collection: media_api.MediaCollection(
        id: 'c-1',
        title: '黄昏城市实拍集',
        folderPath: '/Users/test/Movies/黄昏城市实拍集',
        itemCount: BigInt.from(128),
        createdAt: 0,
        updatedAt: 0,
      ),
      coverSource: null,
      isSelected: false,
      isSelecting: false,
      isRemote: false,
      nodeName: null,
      resourceCount: 96,
      totalSize: BigInt.from(8123456789),
      isFavorited: false,
      onTap: () {},
      onLongPress: () {},
      onRename: () {},
      onDelete: () => deletions++,
      onMove: () {},
      onOpenFolder: () {},
      onToggleFavorite: () => favoriteToggles++,
    );
    await _mount(tester, card);

    expect(find.byType(SmartContextMenu), findsOneWidget);
    await _openWithSecondaryClick(tester, find.byType(MediaCollectionCard));
    expect(_quickAction('favorite'), findsOneWidget);
    expect(find.text('收藏'), findsNothing);
    expect(find.text('删除集合'), findsOneWidget);
    expect(
      find.ancestor(
        of: _quickAction('favorite'),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Padding &&
              widget.padding == EdgeInsets.only(bottom: kMediaQuickActionGap),
        ),
      ),
      findsOneWidget,
      reason: '收藏所在快捷气泡与卡片预览之间必须留白，不能贴边',
    );

    await _tapQuickAction(tester, 'favorite');
    expect(favoriteToggles, 1);
    expect(deletions, 0);
  });

  for (final platform in <TargetPlatform>[
    TargetPlatform.macOS,
    TargetPlatform.iOS,
  ]) {
    testWidgets('收藏气泡两态与留白在 ${platform.name} 断点一致', (tester) async {
      Future<void> verify(bool favorited) async {
        final card = MediaCollectionCard(
          collection: media_api.MediaCollection(
            id: 'c-favorite',
            title: favorited ? '已收藏合集' : '未收藏合集',
            folderPath: '/example/Movies/收藏合集',
            itemCount: BigInt.from(8),
            createdAt: 0,
            updatedAt: 0,
          ),
          coverSource: null,
          isSelected: false,
          isSelecting: false,
          isRemote: false,
          nodeName: null,
          resourceCount: 8,
          totalSize: BigInt.zero,
          isFavorited: favorited,
          onTap: () {},
          onLongPress: () {},
          onRename: () {},
          onDelete: () {},
          onMove: () {},
          onOpenFolder: () {},
          onToggleFavorite: () {},
        );
        await _mount(tester, card, platform: platform);
        await _openCardMenu(tester, find.byType(MediaCollectionCard), platform);

        final quick = _quickAction('favorite');
        expect(quick, findsOneWidget);
        expect(
          find.ancestor(
            of: quick,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Padding &&
                  widget.padding ==
                      EdgeInsets.only(bottom: kMediaQuickActionGap),
            ),
          ),
          findsOneWidget,
          reason: '收藏气泡在 ${platform.name} 断点 $favorited 态都必须与卡片留白',
        );
        final s = AppSemantic.of(
          tester.element(find.byType(MediaCollectionCard)),
        );
        final icon = tester.widget<Icon>(
          find.descendant(of: quick, matching: find.byType(Icon)),
        );
        expect(
          icon.icon,
          favorited ? CupertinoIcons.heart_fill : CupertinoIcons.heart,
        );
        expect(icon.color, favorited ? s.accent : s.textPrimary);

        // 快捷栏投影必须在胶囊 ClipRRect 外层，避免圆角裁剪切平阴影。
        final quickShadow = find.ancestor(
          of: quick,
          matching: find.byWidgetPredicate((widget) {
            if (widget is! DecoratedBox) return false;
            final decoration = widget.decoration;
            return decoration is BoxDecoration &&
                (decoration.boxShadow?.isNotEmpty ?? false) &&
                decoration.borderRadius == AppTheme.metrics.radiusPill;
          }),
        );
        expect(quickShadow, findsOneWidget);
        expect(
          find.descendant(of: quickShadow, matching: find.byType(ClipRRect)),
          findsWidgets,
        );
      }

      await verify(false);
      await unmountPage(tester);
      await verify(true);
      await unmountPage(tester);
    });
  }

  testWidgets('资源卡：右键打开标签操作并执行编辑', (tester) async {
    var editTags = 0;
    final card = MediaItemTile(
      item: media_api.MediaItem(
        id: 'i-1',
        collectionId: 'c-1',
        title: 'IMG_2087',
        filePath: '/Users/test/Movies/IMG_2087.png',
        kind: media_api.MediaKind.image,
        fileSize: BigInt.from(6433792),
        modifiedAt: 1759200000,
        order: 0,
      ),
      source: null,
      onTap: () {},
      onEditTags: () => editTags++,
    );
    await _mount(tester, card);

    expect(find.byType(SmartContextMenu), findsOneWidget);
    await _openWithSecondaryClick(tester, find.byType(MediaItemTile));
    // 只有快捷操作、没有剩余列表项时保留普通列表，避免空菜单。
    expect(_quickAction('edit_tags'), findsNothing);
    expect(find.text('标签'), findsOneWidget);

    await _tapMenuItem(tester, '标签');
    expect(editTags, 1);
  });

  testWidgets('桌面端长按文件夹仍直接进入多选，不被新菜单接管', (tester) async {
    var selection = 0;
    final card = MediaFolderCard(
      folder: media_api.MediaFolder(
        id: 'f-1',
        name: '2026 春季扫街',
        createdAt: 0,
        order: 0,
      ),
      coverSource: null,
      itemCount: 7,
      resourceCount: 214,
      totalSize: BigInt.zero,
      typeLabel: '文件夹',
      isSelected: false,
      isRemote: false,
      nodeName: null,
      onTap: () {},
      onLongPress: () => selection++,
      onRename: () {},
      onDelete: () {},
    );
    await _mount(tester, card);

    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(MediaFolderCard)),
    );
    await tester.pump(const Duration(milliseconds: 600));
    await gesture.up();
    await _settleMenuAnimation(tester);

    expect(selection, 1);
    expect(find.text('重命名文件夹'), findsNothing);
  });

  testWidgets('移动端长按文件夹打开悬浮菜单，不再直接触发多选', (tester) async {
    var selection = 0;
    var renamed = 0;
    var opened = 0;
    final card = MediaFolderCard(
      folder: media_api.MediaFolder(
        id: 'f-1',
        name: '2026 春季扫街',
        createdAt: 0,
        order: 0,
      ),
      coverSource: null,
      itemCount: 7,
      resourceCount: 214,
      totalSize: BigInt.zero,
      typeLabel: '文件夹',
      isSelected: false,
      isRemote: false,
      nodeName: null,
      onTap: () => opened++,
      onLongPress: () => selection++,
      onRename: () => renamed++,
      onDelete: () {},
    );
    await _mount(tester, card, platform: TargetPlatform.iOS);

    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(MediaFolderCard)),
    );
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pump(const Duration(milliseconds: 500));
    await gesture.up();
    await _settleMenuAnimation(tester);

    expect(selection, 0);
    expect(opened, 0);
    expect(_quickAction('rename'), findsOneWidget);
    expect(_quickAction('select'), findsOneWidget);
    expect(find.text('重命名文件夹'), findsNothing);
    expect(find.text('进入多选'), findsNothing);
    expect(
      kMediaQuickActionGap,
      greaterThan(AppTheme.metrics.kSpace8),
      reason: '快捷气泡必须与卡片预览留出明确空白，不能贴边',
    );
    expect(
      find.ancestor(
        of: _quickAction('rename'),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Padding &&
              widget.padding == EdgeInsets.only(bottom: kMediaQuickActionGap),
        ),
      ),
      findsOneWidget,
    );
    final s = AppSemantic.of(tester.element(find.byType(MediaFolderCard)));
    final m = AppTheme.metrics;
    expect(
      find.ancestor(
        of: _quickAction('rename'),
        matching: find.byWidgetPredicate((widget) {
          if (widget is! Container) return false;
          final decoration = widget.decoration;
          return decoration is BoxDecoration &&
              decoration.color == s.glassPanelTint.withAlpha(100) &&
              decoration.borderRadius == m.radiusPill &&
              decoration.border ==
                  Border.all(color: s.glassBorder.withAlpha(50), width: m.strokeHairline);
        }),
      ),
      findsOneWidget,
    );
    final quickShadow = find.ancestor(
      of: _quickAction('rename'),
      matching: find.byWidgetPredicate((widget) {
        if (widget is! DecoratedBox) return false;
        final decoration = widget.decoration;
        return decoration is BoxDecoration &&
            decoration.borderRadius == m.radiusPill &&
            listEquals(decoration.boxShadow, s.elevation(Elevation.floating));
      }),
    );
    expect(quickShadow, findsOneWidget);
    expect(
      find.descendant(of: quickShadow, matching: find.byType(ClipRRect)),
      findsWidgets,
      reason: '快捷栏胶囊裁剪层应位于投影层内部',
    );

    await _tapQuickAction(tester, 'rename');
    expect(renamed, 1);
    expect(opened, 0);
  });

  testWidgets('移动端普通点击文件夹仍打开卡片', (tester) async {
    var opened = 0;
    final card = MediaFolderCard(
      folder: media_api.MediaFolder(
        id: 'f-1',
        name: '2026 春季扫街',
        createdAt: 0,
        order: 0,
      ),
      coverSource: null,
      itemCount: 7,
      resourceCount: 214,
      totalSize: BigInt.zero,
      typeLabel: '文件夹',
      isSelected: false,
      isRemote: false,
      nodeName: null,
      onTap: () => opened++,
      onLongPress: () {},
      onRename: () {},
      onDelete: () {},
    );
    await _mount(tester, card, platform: TargetPlatform.iOS);

    await tester.tap(find.byType(MediaFolderCard));
    await tester.pump();

    expect(opened, 1);
    expect(find.text('重命名文件夹'), findsNothing);
  });

  testWidgets('移动端普通点击集合卡仍打开集合', (tester) async {
    var opened = 0;
    final card = MediaCollectionCard(
      collection: media_api.MediaCollection(
        id: 'c-1',
        title: '黄昏城市实拍集',
        folderPath: '/Users/test/Movies/黄昏城市实拍集',
        itemCount: BigInt.from(128),
        createdAt: 0,
        updatedAt: 0,
      ),
      coverSource: null,
      isSelected: false,
      isSelecting: false,
      isRemote: false,
      nodeName: null,
      resourceCount: 96,
      totalSize: BigInt.zero,
      isFavorited: false,
      onTap: () => opened++,
      onLongPress: () {},
      onRename: () {},
      onDelete: () {},
      onMove: () {},
      onOpenFolder: () {},
      onToggleFavorite: () {},
    );
    await _mount(tester, card, platform: TargetPlatform.iOS);

    await tester.tap(find.byType(MediaCollectionCard));
    await tester.pump();

    expect(opened, 1);
    expect(find.text('重命名集合'), findsNothing);
  });

  testWidgets('移动端普通点击资源卡仍打开查看器', (tester) async {
    var opened = 0;
    final card = MediaItemTile(
      item: media_api.MediaItem(
        id: 'i-1',
        collectionId: 'c-1',
        title: 'IMG_2087',
        filePath: '/Users/test/Movies/IMG_2087.png',
        kind: media_api.MediaKind.image,
        fileSize: BigInt.from(6433792),
        modifiedAt: 1759200000,
        order: 0,
      ),
      source: null,
      onTap: () => opened++,
      onEditTags: () {},
    );
    await _mount(tester, card, platform: TargetPlatform.iOS);

    await tester.tap(find.byType(MediaItemTile));
    await tester.pump();

    expect(opened, 1);
    expect(find.text('标签'), findsNothing);
  });

  testWidgets('资源卡：识别字幕使用二级语言菜单并回传语言代码', (tester) async {
    String? language;
    var translateTaps = 0;
    var opened = 0;
    final card = MediaItemTile(
      item: media_api.MediaItem(
        id: 'i-1',
        collectionId: 'c-1',
        title: 'IMG_2087',
        filePath: '/Users/test/Movies/IMG_2087.png',
        kind: media_api.MediaKind.video,
        fileSize: BigInt.from(6433792),
        modifiedAt: 1759200000,
        order: 0,
      ),
      source: null,
      onTap: () => opened++,
      onEditTags: () {},
      onRecognizeSubtitle: (code) => language = code,
      onTranslateSubtitle: () => translateTaps++,
    );
    await _mount(tester, card);

    await _openWithSecondaryClick(tester, find.byType(MediaItemTile));
    await tester.tap(find.text('识别字幕').last);
    await _settleMenuAnimation(tester);
    expect(find.text('日语'), findsOneWidget);

    await _tapMenuItem(tester, '日语');
    expect(language, 'ja');

    // 翻译字幕必须作为带文字的菜单项出现，不能被纯图标快捷栏吞掉。
    await _openWithSecondaryClick(tester, find.byType(MediaItemTile));
    expect(_quickAction('translate_subtitle'), findsNothing);
    await _tapMenuItem(tester, '翻译字幕为中文');
    expect(translateTaps, 1);

    await _openWithSecondaryClick(tester, find.byType(MediaItemTile));
    await _tapQuickAction(tester, 'edit_tags');
    expect(opened, 0);
  });
}

void _noop() {}

Future<void> _mount(
  WidgetTester tester,
  Widget card, {
  TargetPlatform platform = TargetPlatform.macOS,
}) async {
  // flutter_test 默认目标平台是 Android；用例显式指定平台。
  // 此 addTearDown 必须注册在 testWidgets body 内：它比框架的 postTest
  // 先执行，才能在 debug 变量校验前恢复。
  debugDefaultTargetPlatformOverride = platform;
  addTearDown(() => debugDefaultTargetPlatformOverride = null);
  final mobile =
      platform == TargetPlatform.iOS || platform == TargetPlatform.android;
  await pumpAppPage(
    tester,
    Center(child: SizedBox(width: 260, height: 340, child: card)),
    size: mobile ? const Size(390, 844) : const Size(1440, 900),
    designSize: mobile ? const Size(390, 844) : const Size(1920, 1080),
  );
  await tester.pump();
}

Future<void> _openWithSecondaryClick(WidgetTester tester, Finder card) async {
  final gesture = await tester.startGesture(
    tester.getCenter(card),
    buttons: kSecondaryButton,
  );
  await tester.pump(const Duration(milliseconds: 50));
  await gesture.up();
  await _settleMenuAnimation(tester);
}

Future<void> _openCardMenu(
  WidgetTester tester,
  Finder card,
  TargetPlatform platform,
) async {
  if (platform == TargetPlatform.iOS || platform == TargetPlatform.android) {
    final gesture = await tester.startGesture(tester.getCenter(card));
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pump(const Duration(milliseconds: 500));
    await gesture.up();
    await _settleMenuAnimation(tester);
    return;
  }
  await _openWithSecondaryClick(tester, card);
}

Finder _quickAction(String id) => find.byKey(ValueKey('media-menu-quick-$id'));

Future<void> _tapQuickAction(WidgetTester tester, String id) async {
  await tester.tap(_quickAction(id));
  await _settleMenuAnimation(tester);
}

Future<void> _tapMenuItem(WidgetTester tester, String label) async {
  await tester.tap(find.text(label).last);
  await _settleMenuAnimation(tester);
}

Future<void> _settleMenuAnimation(WidgetTester tester) async {
  // 打开时的 RepaintBoundary.toImage() 只在真实异步时间中完成；
  // 与组件官方测试一致，pump 之间穿插 runAsync。
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 80));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
  }
}
