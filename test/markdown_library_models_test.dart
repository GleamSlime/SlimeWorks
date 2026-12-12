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
      expect(document.encrypted, isFalse);
      expect(folder.locked, isFalse);
    });

    test('vault 状态与远程包装错误码可解析', () {
      final folder = MarkdownFolder.fromJson(<String, dynamic>{
        'id': 'f1',
        'name': '加密资料',
        'vault_id': 'v1',
        'locked': true,
      });
      expect(folder.encrypted, isTrue);
      expect(folder.locked, isTrue);
      final error = MarkdownException.from(
        Exception('节点返回失败(HTTP 500): markdown_wrong_password: 密码错误'),
      );
      expect(error.code, 'markdown_wrong_password');
      final locked = MarkdownException.from(
        'NodeBusinessException: markdown_vault_locked',
      );
      expect(locked.code, 'markdown_vault_locked');
    });

    test('任意附件引用可下载，只有支持的图片扩展名内联', () {
      expect(isMarkdownAssetRef('01234567-abc.zip'), isTrue);
      expect(isMarkdownAssetRef('report.final.pdf'), isTrue);
      expect(isMarkdownImageRef('01234567-abc.png'), isTrue);
      expect(isMarkdownImageRef('01234567-abc.pdf'), isFalse);
      expect(isMarkdownAssetRef('../library.json'), isFalse);
      expect(isMarkdownAssetRef('a/b.zip'), isFalse);
      final upload = MarkdownImageUpload.fromJson(<String, dynamic>{
        'ref': 'a.png',
        'markdown': '![](assets/a.png)',
        'kind': 'image',
      });
      expect(upload.isImage, isTrue);
      final file = MarkdownImageUpload.fromJson(<String, dynamic>{
        'ref': 'a.zip',
        'markdown': '[a.zip](assets/a.zip)',
        'kind': 'file',
      });
      expect(file.isImage, isFalse);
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
