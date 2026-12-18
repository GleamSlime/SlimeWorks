// 导出器测试直接引用 tool 内实现；这些文件不是 lib/ 发布库。
// ignore_for_file: avoid_relative_lib_imports, deprecated_member_use

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/components/buttons/animated_button.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/widgets/app_card.dart';

import '../lib/figma_tree_exporter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('无子节点的 CustomPaint 生成局部截图补丁', (tester) async {
    tester.view.physicalSize = const Size(200, 200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      const Center(
        child: SizedBox(
          width: 40,
          height: 40,
          child: CustomPaint(painter: _DotPainter()),
        ),
      ),
    );

    final exporter = FigmaTreeExporter();
    final result = exporter.export(
      tester.binding.renderViews.first,
      name: 'patch',
    );
    final images = result.nodes.where((node) => node.kind == 'IMAGE').toList();

    expect(images, hasLength(1));
    expect(images.single.width, 40);
    expect(images.single.height, 40);
    expect(images.single.toJson()['patch'], isTrue);
  });

  testWidgets('部分越界补丁按可见视口裁剪且不生成完全离屏补丁', (tester) async {
    tester.view.physicalSize = const Size(200, 200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: Stack(
          children: [
            Positioned(
              left: 180,
              top: 40,
              width: 40,
              height: 40,
              child: CustomPaint(painter: _DotPainter()),
            ),
            Positioned(
              left: 20,
              top: 210,
              width: 40,
              height: 40,
              child: CustomPaint(painter: _DotPainter()),
            ),
          ],
        ),
      ),
    );

    final result = FigmaTreeExporter().export(
      tester.binding.renderViews.first,
      name: 'clipped',
    );
    final images = result.nodes.where((node) => node.kind == 'IMAGE').toList();

    expect(images, hasLength(1));
    expect(images.single.x, 180);
    expect(images.single.y, 40);
    expect(images.single.width, 20);
    expect(images.single.height, 40);
  });

  testWidgets('包含子节点的 CustomPaint 不整块位图化', (tester) async {
    tester.view.physicalSize = const Size(200, 200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: SizedBox(
            width: 120,
            height: 60,
            child: CustomPaint(painter: _DotPainter(), child: Text('保留文本')),
          ),
        ),
      ),
    );

    final result = FigmaTreeExporter().export(
      tester.binding.renderViews.first,
      name: 'container',
    );

    expect(result.nodes.where((node) => node.kind == 'IMAGE'), isEmpty);
    expect(result.nodes.where((node) => node.kind == 'TEXT'), isNotEmpty);
  });

  testWidgets('自定义可点击容器生成 action 组件并保留圆角', (tester) async {
    tester.view.physicalSize = const Size(400, 200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: GestureDetector(
            onTap: () {},
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFEEEEEE),
                borderRadius: BorderRadius.all(Radius.circular(10)),
              ),
              child: const Text('常规'),
            ),
          ),
        ),
      ),
    );

    final result = FigmaTreeExporter().export(
      tester.binding.renderViews.first,
      name: 'tap-container',
    );
    final actions = result.nodes
        .where((node) => node.component == 'action.control')
        .toList();

    expect(actions, hasLength(1));
    expect(actions.single.toJson()['cornerRadius'], 10);
    expect(
      actions.single.toJson()['componentProperties'],
      containsPair('label', '常规'),
    );
  });

  testWidgets('带图标和两段文字的点击卡片只生成一个背景组件并保留内容', (tester) async {
    tester.view.physicalSize = const Size(500, 300);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: GestureDetector(
            onTap: () {},
            child: Container(
              width: 360,
              height: 120,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFFFFFFFF),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: const Color(0xFFEEEEEE),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const DrawIcon(
                      StrokeIcons.settings,
                      size: 24,
                      trigger: StrokeTrigger.none,
                    ),
                  ),
                  const Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [Text('数据捕获'), Text('采集与处理')],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    final result = FigmaTreeExporter().export(
      tester.binding.renderViews.first,
      name: 'tap-card-contents',
    );
    final actions = result.nodes
        .where((node) => node.component == 'card.clickable')
        .toList();

    expect(actions, hasLength(1));
    expect(
      actions.single.toJson()['componentProperties'],
      containsPair('contentMode', 'background'),
    );
    expect(actions.single.cornerRadius, 20);
    expect(result.nodes.where((node) => node.kind == 'ICON'), hasLength(1));
    expect(
      result.nodes
          .where((node) => node.kind == 'TEXT')
          .map((node) => node.text),
      containsAll(['数据捕获', '采集与处理']),
    );
  });

  testWidgets('超大圆角按控件短边钳制为胶囊半径', (tester) async {
    tester.view.physicalSize = const Size(300, 160);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: GestureDetector(
            onTap: () {},
            child: Container(
              width: 160,
              height: 40,
              decoration: BoxDecoration(
                color: const Color(0xFFEEEEEE),
                borderRadius: BorderRadius.circular(999),
              ),
              child: const Text('胶囊'),
            ),
          ),
        ),
      ),
    );

    final result = FigmaTreeExporter().export(
      tester.binding.renderViews.first,
      name: 'pill',
    );
    final action = result.nodes.singleWhere(
      (node) => node.component == 'action.control',
    );
    expect(action.cornerRadius, 20);
  });

  testWidgets('普通装饰卡片生成 surface 组件且不吞掉内容', (tester) async {
    tester.view.physicalSize = const Size(500, 300);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: Container(
            width: 300,
            height: 140,
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: const Color(0xFFFFFFFF),
              borderRadius: BorderRadius.circular(16),
            ),
            child: const Text('卡片正文'),
          ),
        ),
      ),
    );

    final result = FigmaTreeExporter().export(
      tester.binding.renderViews.first,
      name: 'surface-card',
    );
    final cards = result.nodes
        .where((node) => node.component == 'card.surface')
        .toList();
    expect(cards, hasLength(1));
    expect(cards.single.cornerRadius, 16);
    expect(result.nodes.where((node) => node.kind == 'TEXT'), isNotEmpty);
  });

  testWidgets('同一卡片的多层装饰只生成一个 surface 并保留白底阴影边框', (tester) async {
    tester.view.physicalSize = const Size(500, 300);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: Container(
            width: 300,
            height: 140,
            decoration: BoxDecoration(
              color: Colors.transparent,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Container(
              decoration: BoxDecoration(
                color: const Color(0xCCFFFFFF),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0x80E5E3DE)),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x1A0F172A),
                    offset: Offset(0, 6),
                    blurRadius: 20,
                  ),
                ],
              ),
              child: Container(
                decoration: BoxDecoration(
                  color: Colors.transparent,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: const Center(child: Text('明细卡片')),
              ),
            ),
          ),
        ),
      ),
    );

    final result = FigmaTreeExporter().export(
      tester.binding.renderViews.first,
      name: 'nested-card',
    );
    final cards = result.nodes
        .where((node) => node.component == 'card.surface')
        .toList();

    expect(
      cards,
      hasLength(1),
      reason: result.nodes.map((node) => node.toJson()).join('\n'),
    );
    expect(cards.single.color, {'r': 255, 'g': 255, 'b': 255, 'a': 204});
    expect(cards.single.shadows, hasLength(1));
    expect(cards.single.componentProperties, containsPair('borderWidth', 1.0));
    expect(result.nodes.where((node) => node.text == '明细卡片'), hasLength(1));
  });

  testWidgets('同位置的独立兄弟卡片不会被误合并', (tester) async {
    tester.view.physicalSize = const Size(500, 300);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    Widget card(String text) => Container(
      width: 300,
      height: 140,
      decoration: BoxDecoration(
        color: const Color(0xCCFFFFFF),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Text(text),
    );

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: SizedBox(
            width: 300,
            height: 140,
            child: Stack(children: [card('底层状态'), card('顶层状态')]),
          ),
        ),
      ),
    );

    final result = FigmaTreeExporter().export(
      tester.binding.renderViews.first,
      name: 'stack-cards',
    );
    expect(
      result.nodes.where((node) => node.component == 'card.surface'),
      hasLength(2),
    );
  });

  testWidgets('普通卡片内的独立按钮仍生成操作组件', (tester) async {
    tester.view.physicalSize = const Size(500, 400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: Container(
            width: 320,
            height: 220,
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: const Color(0xFFFFFFFF),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              children: [
                const Text('主题设置'),
                const SizedBox(height: 16),
                GestureDetector(
                  onTap: () {},
                  child: Container(
                    width: 140,
                    height: 44,
                    decoration: BoxDecoration(
                      color: const Color(0xFFEEEEEE),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Center(child: Text('亮色')),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    final result = FigmaTreeExporter().export(
      tester.binding.renderViews.first,
      name: 'card-with-action',
    );
    expect(
      result.nodes.where((node) => node.component == 'card.surface'),
      hasLength(1),
    );
    expect(
      result.nodes.where((node) => node.component == 'action.control'),
      hasLength(1),
      reason: result.nodes
          .map((node) => '${node.kind}/${node.component}/${node.name}')
          .join(', '),
    );
    final action = result.nodes.singleWhere(
      (node) => node.component == 'action.control',
    );
    expect(action.toJson()['componentProperties'], containsPair('label', '亮色'));
  });

  testWidgets('AppCard 的 Hoverable 状态层不重复生成卡片组件', (tester) async {
    tester.view.physicalSize = const Size(500, 300);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 300,
              child: AppCard(
                onTap: () {},
                child: const SizedBox(
                  width: 300,
                  height: 96,
                  child: Column(children: [Text('流水卡片'), Text('第二行')]),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    final result = FigmaTreeExporter().export(
      tester.binding.renderViews.first,
      name: 'app-card',
    );
    final cards = result.nodes
        .where((node) => node.component == 'card.surface')
        .toList();
    expect(
      cards,
      hasLength(1),
      reason: result.nodes
          .where((node) => node.component != null)
          .map(
            (node) =>
                '${node.kind}/${node.component} ${node.x},${node.y} '
                '${node.width}x${node.height} '
                '${node.toJson()['color']} ${node.componentProperties}',
          )
          .join('\n'),
    );
    expect(cards.single.shadows, isNotEmpty);
    expect(cards.single.componentProperties?['borderWidth'], greaterThan(0));
  });

  testWidgets('TextField 生成输入框组件并保留提示文本', (tester) async {
    tester.view.physicalSize = const Size(500, 300);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          inputDecorationTheme: InputDecorationTheme(
            filled: true,
            fillColor: const Color(0xFFF4F4F4),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
        ),
        home: const Scaffold(
          body: Center(
            child: SizedBox(
              width: 260,
              child: TextField(decoration: InputDecoration(hintText: '搜索内容')),
            ),
          ),
        ),
      ),
    );

    final result = FigmaTreeExporter().export(
      tester.binding.renderViews.first,
      name: 'input',
    );
    final inputs = result.nodes
        .where((node) => node.component == 'input.text')
        .toList();
    expect(inputs, hasLength(1));
    expect(inputs.single.cornerRadius, 12);
    expect(
      result.nodes
          .where((node) => node.kind == 'TEXT')
          .map((node) => node.text),
      contains('搜索内容'),
    );
  });

  testWidgets('AnimatedButton 保留项目装饰并生成组件实例数据', (tester) async {
    tester.view.physicalSize = const Size(400, 200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: AnimatedButton(
            label: '保存',
            onTap: () {},
            decoration: BoxDecoration(
              color: const Color(0xFF223344),
              borderRadius: BorderRadius.circular(18),
            ),
          ),
        ),
      ),
    );

    final result = FigmaTreeExporter().export(
      tester.binding.renderViews.first,
      name: 'animated-button',
    );
    final buttons = result.nodes
        .where((node) => node.component == 'button.animated')
        .toList();

    expect(buttons, hasLength(1));
    final json = buttons.single.toJson();
    expect(json['componentProperties'], containsPair('label', '保存'));
    expect(json['cornerRadius'], 18);
    expect(json['color'], {'r': 34, 'g': 51, 'b': 68, 'a': 255});
  });

  testWidgets('标准按钮导出组件语义、真实圆角和标签', (tester) async {
    tester.view.physicalSize = const Size(400, 200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          outlinedButtonTheme: OutlinedButtonThemeData(
            style: OutlinedButton.styleFrom(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
          ),
        ),
        home: Scaffold(
          body: Center(
            child: OutlinedButton(onPressed: () {}, child: const Text('取消')),
          ),
        ),
      ),
    );

    final result = FigmaTreeExporter().export(
      tester.binding.renderViews.first,
      name: 'button',
    );
    final buttons = result.nodes
        .where((node) => node.component == 'button.outlined')
        .toList();

    expect(buttons, hasLength(1));
    final json = buttons.single.toJson();
    expect(json['componentProperties'], containsPair('label', '取消'));
    expect(json['cornerRadius'], 14);
    expect(json['w'], greaterThan(60));
    expect(json['h'], greaterThan(30));
  });

  testWidgets('DrawIcon 导出可复用矢量路径而不是位图补丁', (tester) async {
    tester.view.physicalSize = const Size(200, 200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: DrawIcon(
            StrokeIcons.settings,
            size: 24,
            color: Color(0xFF112233),
            trigger: StrokeTrigger.none,
          ),
        ),
      ),
    );

    final result = FigmaTreeExporter().export(
      tester.binding.renderViews.first,
      name: 'icon',
    );
    final icons = result.nodes.where((node) => node.kind == 'ICON').toList();

    expect(icons, hasLength(1));
    final json = icons.single.toJson();
    expect(json['icon'], 'settings');
    expect(json['paths'], isNotEmpty);
    expect(json['strokeWidth'], 2.0);
    expect(json['color'], {'r': 17, 'g': 34, 'b': 51, 'a': 255});
    expect(result.nodes.where((node) => node.kind == 'IMAGE'), isEmpty);
  });

  testWidgets('直接使用 Material Icon 时复用统一映射导出矢量', (tester) async {
    tester.view.physicalSize = const Size(200, 200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: Icon(Icons.usb, size: 24, color: Color(0xFF112233)),
        ),
      ),
    );

    final result = FigmaTreeExporter().export(
      tester.binding.renderViews.first,
      name: 'material-icon',
    );
    final icons = result.nodes.where((node) => node.kind == 'ICON').toList();

    expect(icons, hasLength(1));
    expect(icons.single.icon, 'usb');
    expect(icons.single.paths, isNotEmpty);
    expect(icons.single.color, {'r': 17, 'g': 34, 'b': 51, 'a': 255});
    expect(result.nodes.where((node) => node.kind == 'IMAGE'), isEmpty);
  });

  testWidgets('Cupertino 图标按字体映射，不使用同码点的 Material 图标', (tester) async {
    tester.view.physicalSize = const Size(200, 200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: Center(child: Icon(CupertinoIcons.link, size: 24)),
      ),
    );

    final result = FigmaTreeExporter().export(
      tester.binding.renderViews.first,
      name: 'cupertino-icon',
    );
    expect(result.nodes.where((node) => node.kind == 'ICON'), hasLength(1));
    expect(
      result.nodes.singleWhere((node) => node.kind == 'ICON').icon,
      'link',
    );
    expect(result.nodes.where((node) => node.kind == 'TEXT'), isEmpty);
  });

  testWidgets('未映射的 Icon 不输出私有码点文本，改为局部截图补丁', (tester) async {
    tester.view.physicalSize = const Size(200, 200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: Icon(
            IconData(0xE000, fontFamily: 'UnknownTestIcons'),
            size: 24,
          ),
        ),
      ),
    );

    final result = FigmaTreeExporter().export(
      tester.binding.renderViews.first,
      name: 'unknown-icon',
    );
    expect(result.nodes.where((node) => node.kind == 'TEXT'), isEmpty);
    final images = result.nodes.where((node) => node.kind == 'IMAGE').toList();
    expect(images, hasLength(1));
    expect(images.single.patch, isTrue);
  });

  testWidgets('径向渐变保留颜色、中心点与半径', (tester) async {
    tester.view.physicalSize = const Size(200, 200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      const Center(
        child: SizedBox(
          width: 100,
          height: 100,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: Alignment(-0.5, 0.25),
                radius: 0.8,
                colors: [Color(0xCCFFAA00), Color(0x00FFAA00)],
              ),
            ),
          ),
        ),
      ),
    );

    final result = FigmaTreeExporter().export(
      tester.binding.renderViews.first,
      name: 'radial',
    );
    final gradient = result.nodes
        .map((node) => node.toJson()['gradient'])
        .whereType<Map>()
        .cast<Map<String, Object?>>()
        .firstWhere((value) => value['type'] == 'RADIAL');

    expect(gradient['radius'], 0.8);
    expect(gradient['center'], {'x': 0.25, 'y': 0.625});
    expect(gradient['colors'], hasLength(2));
  });
}

class _DotPainter extends CustomPainter {
  const _DotPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawCircle(
      Offset(size.width / 2, size.height / 2),
      8,
      Paint()..color = const Color(0xFFAA5500),
    );
  }

  @override
  bool shouldRepaint(covariant _DotPainter oldDelegate) => false;
}
