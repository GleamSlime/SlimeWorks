import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/services/clipboard_favorites.dart';
import 'package:slime_works/core/services/clipboard_service.dart';

ClipboardEntry _entry(String id, {String kind = 'text', String mime = 'text/plain', String device = 'dev-1'}) {
  return ClipboardEntry(
    itemId: id,
    kind: kind,
    mime: mime,
    size: 12,
    sha256: 'abc',
    nonce: 'n',
    createdAt: 1700000000,
    deviceId: device,
    deleted: false,
  );
}

void main() {
  group('ClipboardFavorites', () {
    test('切换收藏、编码解码往返与上限', () {
      var f = ClipboardFavorites.empty;
      expect(f.contains('a'), isFalse);
      f = f.toggle('a');
      expect(f.contains('a'), isTrue);
      expect(ClipboardFavorites.decode(f.encode()).ids, {'a'});
      f = f.toggle('a');
      expect(f.contains('a'), isFalse);

      expect(ClipboardFavorites.decode(null).ids, isEmpty);
      expect(ClipboardFavorites.decode('not json').ids, isEmpty);
      expect(ClipboardFavorites.decode(jsonEncode({'a': 1})).ids, isEmpty);
      expect(ClipboardFavorites.decode(jsonEncode(['a', '', 3, ' b '])).ids, {'a', 'b'});

    });

    test('超上限时不再新增，仅可移除已有项', () {
      final full = ClipboardFavorites({
        for (var i = 0; i < ClipboardFavorites.maxEntries; i++) 'id-$i',
      });
      final next = full.toggle('new-id');
      expect(next.contains('new-id'), isFalse);
      expect(next.ids.length, ClipboardFavorites.maxEntries);
      final removed = full.toggle('id-0');
      expect(removed.contains('id-0'), isFalse);
      expect(removed.ids.length, ClipboardFavorites.maxEntries - 1);
    });

    test('prune 丢弃已不存在的收藏', () {
      const f = ClipboardFavorites({'a', 'b', 'c'});
      expect(f.prune(['a', 'c']).ids, {'a', 'c'});
      expect(identical(f.prune(['a', 'b', 'c']), f), isTrue);
    });
  });

  group('ClipboardSearch', () {
    test('按元数据与已解密明文匹配，多关键词 AND', () {
      final entry = _entry('item-1', device: 'MacBook', mime: 'text/plain');
      expect(ClipboardSearch.matches(query: '', entry: entry), isTrue);
      expect(ClipboardSearch.matches(query: 'item-1', entry: entry), isTrue);
      expect(ClipboardSearch.matches(query: 'macbook', entry: entry), isTrue);
      expect(ClipboardSearch.matches(query: '文本', entry: entry), isTrue);
      expect(ClipboardSearch.matches(query: '文本 未解密', entry: entry, decryptedText: '未解密的明文'), isTrue);
      expect(ClipboardSearch.matches(query: '未解密 不存在', entry: entry, decryptedText: '未解密的明文'), isFalse);
      expect(ClipboardSearch.matches(query: '图片', entry: entry), isFalse);
      final image = _entry('img-1', kind: 'image', mime: 'image/png');
      expect(ClipboardSearch.matches(query: '图片', entry: image), isTrue);
    });

    test('过滤保持顺序并支持仅收藏', () {
      final entries = [_entry('a'), _entry('b'), _entry('c')];
      final byQuery = ClipboardSearch.filter(
        entries: entries,
        query: '',
        favoriteIds: const {},
        favoritesOnly: false,
        decryptedTextOf: (id) => id == 'b' ? '特殊关键词' : null,
      );
      expect(byQuery.map((e) => e.itemId), ['a', 'b', 'c']);
      final matched = ClipboardSearch.filter(
        entries: entries,
        query: '特殊',
        favoriteIds: const {},
        favoritesOnly: false,
        decryptedTextOf: (id) => id == 'b' ? '特殊关键词' : null,
      );
      expect(matched.map((e) => e.itemId), ['b']);
      final favOnly = ClipboardSearch.filter(
        entries: entries,
        query: '',
        favoriteIds: const {'c', 'a'},
        favoritesOnly: true,
      );
      expect(favOnly.map((e) => e.itemId), ['a', 'c']);
    });

    test('富文本 MIME 识别与 HTML 纯文本提取', () {
      expect(ClipboardSearch.isHtmlMime('text/html'), isTrue);
      expect(ClipboardSearch.isHtmlMime('text/html; charset=utf-8'), isTrue);
      expect(ClipboardSearch.isHtmlMime('application/xhtml+xml'), isTrue);
      expect(ClipboardSearch.isHtmlMime('text/plain'), isFalse);
      expect(ClipboardSearch.isHtmlMime(''), isFalse);

      const html = '<style>.a{color:red}</style><p>你好&nbsp;<b>世界</b></p><script>alert(1)</script><p>第二行&amp;结尾</p>';
      final plain = ClipboardSearch.plainTextFromHtml(html);
      expect(plain.contains('你好'), isTrue);
      expect(plain.contains('世界'), isTrue);
      expect(plain.contains('alert'), isFalse);
      expect(plain.contains('color:red'), isFalse);
      expect(plain.contains('<'), isFalse);
      expect(plain, contains('第二行&结尾'));
      expect(plain, contains('\n'));
      expect(ClipboardSearch.plainTextFromHtml('<br><br><br>x'), 'x');
    });
  });
}
