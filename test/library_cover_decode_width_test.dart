import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/pages/collection/library/components/library_cover_decode_width.dart';

void main() {
  group('书库封面解码宽度', () {
    test('按逻辑宽度和 DPR 计算物理像素并向上分桶', () {
      expect(
        libraryCoverDecodeWidth(
          logicalWidth: 200,
          devicePixelRatio: 1,
          previewWidth: 480,
        ),
        224,
      );
      expect(
        libraryCoverDecodeWidth(
          logicalWidth: 200,
          devicePixelRatio: 2,
          previewWidth: 480,
        ),
        416,
      );
      expect(
        libraryCoverDecodeWidth(
          logicalWidth: 200,
          devicePixelRatio: 3,
          previewWidth: 480,
        ),
        480,
      );
    });

    test('预览宽度始终是上限', () {
      expect(
        libraryCoverDecodeWidth(
          logicalWidth: 200,
          devicePixelRatio: 3,
          previewWidth: 240,
        ),
        240,
      );
    });

    test('0 保留原图语义，null 表示无用户上限但仍按显示尺寸解码', () {
      expect(
        libraryCoverDecodeWidth(
          logicalWidth: 200,
          devicePixelRatio: 3,
          previewWidth: 0,
        ),
        isNull,
      );
      expect(
        libraryCoverDecodeWidth(
          logicalWidth: 200,
          devicePixelRatio: 3,
          previewWidth: null,
        ),
        608,
      );
    });

    test('宽度未知时使用回退值，极小宽度保留清晰度下限', () {
      expect(
        libraryCoverDecodeWidth(
          logicalWidth: 0,
          devicePixelRatio: 2,
          previewWidth: 480,
          fallbackWidth: 200,
        ),
        224,
      );
      expect(
        libraryCoverDecodeWidth(
          logicalWidth: 10,
          devicePixelRatio: 1,
          previewWidth: 480,
        ),
        64,
      );
    });
  });
}
