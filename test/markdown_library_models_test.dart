import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/pages/markdown/models/markdown_models.dart';

void main() {
  group('Markdown 动态 JSON 容错', () {
    test('文件夹和文档兼容字符串数值与缺失时间', () {
      final folder = MarkdownFolder.fromJson(<String, dynamic>{
        'id': 'f1',
        'parent_id': '',
        'name': '笔记',
        'created_at': '12',
        'updated_at': 13,
      });
      expect(folder.id, 'f1');
      expect(folder.parentId, isEmpty);
      expect(folder.createdAt, 12);
      expect(folder.updatedAt, 13);

      final document = MarkdownDocument.fromJson(<String, dynamic>{
        'id': 'd1',
        'folder_id': 'f1',
        'title': '第一篇',
        'version': '7',
        'size': '1024',
      });
      expect(document.version, 7);
      expect(document.size, 1024);
      expect(document.createdAt, 0);
    });

    test('树响应丢弃非法条目但保留合法数据', () {
      final tree = MarkdownTree.fromJson(<String, dynamic>{
        'revision': '3',
        'folders': <dynamic>[
          <String, dynamic>{'id': 'f1', 'name': '正常'},
          <String, dynamic>{'parent_id': '', 'name': '缺少 id'},
          'bad',
        ],
        'documents': <dynamic>[
          <String, dynamic>{'id': 'd1', 'title': '文档'},
          null,
        ],
      });
      expect(tree.revision, 3);
      expect(tree.folders, hasLength(1));
      expect(tree.documents, hasLength(1));
    });

    test('保存结果区分成功与版本冲突', () {
      final saved = MarkdownSaveResult.fromJson(<String, dynamic>{
        'saved': true,
        'document': <String, dynamic>{'id': 'd1', 'version': 2},
      });
      expect(saved.conflict, isNull);
      expect(saved.document?.version, 2);

      final conflict = MarkdownSaveResult.fromJson(<String, dynamic>{
        'saved': false,
        'conflict': <String, dynamic>{
          'document': <String, dynamic>{'id': 'd1', 'version': 3},
          'content': '外部内容',
        },
      });
      expect(conflict.saved, isFalse);
      expect(conflict.conflict?.content, '外部内容');
      expect(conflict.conflict?.document.version, 3);
    });
  });

  group('Markdown 名称与附件引用', () {
    test('显示标题统一去掉末尾 .md', () {
      expect(markdownDisplayTitle('笔记.md'), '笔记');
      expect(markdownDisplayTitle('笔记.MD'), '笔记');
      expect(markdownDisplayTitle('笔记'), '笔记');
    });

    test('只接受当前文档的相对附件名', () {
      expect(isMarkdownAssetRef('a1.png'), isTrue);
      expect(isMarkdownAssetRef('folder/a1.png'), isFalse);
      expect(isMarkdownAssetRef('../a1.png'), isFalse);
      expect(isMarkdownAssetRef('/tmp/a1.png'), isFalse);
      expect(isMarkdownAssetRef('a1.png?x=1'), isFalse);
    });
  });
}
