import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/widgets/tree_connector.dart';

void main() {
  group('侧栏树连接线展开节奏', () {
    test('竖干从上往下描出，展开完成时为全长', () {
      expect(treeStemProgress(0), 0);
      final early = treeStemProgress(0.3);
      final later = treeStemProgress(0.6);
      expect(early, greaterThan(0));
      expect(later, greaterThan(early));
      expect(treeStemProgress(1), 1);
    });

    test('横枝按行错开，且最后一枝在整段时间结束前开始', () {
      expect(treeBranchProgress(0.2, 0, 3), 0);
      expect(treeBranchProgress(0.2, 2, 3), 0);

      final first = treeBranchProgress(0.6, 0, 3);
      final second = treeBranchProgress(0.6, 1, 3);
      final third = treeBranchProgress(0.6, 2, 3);
      expect(first, greaterThan(second));
      expect(second, greaterThan(third));
      expect(treeBranchProgress(1, 2, 3), 1);
    });

    test('子项很多时压缩 stagger，不会把末枝推到动画结束后', () {
      expect(treeBranchProgress(1, 99, 100), 1);
    });
  });
}
