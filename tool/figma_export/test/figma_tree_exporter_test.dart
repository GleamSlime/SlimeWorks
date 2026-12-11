// 导出器测试直接引用 tool 内实现；这些文件不是 lib/ 发布库。
// ignore_for_file: avoid_relative_lib_imports, deprecated_member_use

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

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
