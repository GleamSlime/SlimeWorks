import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/services/manga_download_service.dart';

// 漫画下载的落盘目录由接口返回的 comicId 拼出来，ID 必须先过白名单。
// 否则一个 `../../..` 就能把图片写到 manga_downloads 之外，
// 而「删除下载」带着 recursive，等于让远端 JSON 指定要删哪个本地目录。
void main() {
  group('MangaDownloadService.isSafeComicId', () {
    test('正常 oid 通过', () {
      expect(MangaDownloadService.isSafeComicId('5f5b8b7a1aca5e0023f1e2c3'), isTrue);
      expect(MangaDownloadService.isSafeComicId('Ab-12_3'), isTrue);
      expect(MangaDownloadService.isSafeComicId('  5f5b8b7a1aca5e0023f1e2c3  '), isTrue);
      // 先 trim 再判定：首尾空白不会带进目录名（落盘用的也是 trim 后的值）
      expect(MangaDownloadService.isSafeComicId('5f5b8b7a1aca5e0023f1e2c3\n'), isTrue);
    });

    test('穿越与控制字符一律拒绝', () {
      for (final bad in <String>[
        '',
        '   ',
        '../../../etc',
        'a/b',
        r'a\b',
        '..',
        'id;rm -rf',
        'id\x00',
        '漫画id',
        'a' * 65,
        // 首尾空白会被 trim 掉，夹在中间的不会——这类必须拒
        'id\n../../etc',
        'id /etc',
      ]) {
        expect(MangaDownloadService.isSafeComicId(bad), isFalse, reason: '$bad 应被拒绝');
      }
    });
  });
}
