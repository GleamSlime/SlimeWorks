import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/pages/markdown/widgets/markdown_attachment.dart';

void main() {
  test('附件保存名去掉目录和非法字符', () {
    expect(safeMarkdownAttachmentName('../../etc/passwd'), 'passwd');
    expect(safeMarkdownAttachmentName('..\\..\\a<b>.pdf'), 'a_b_.pdf');
    expect(safeMarkdownAttachmentName('..'), 'attachment');
    expect(safeMarkdownAttachmentName('正常 文件名.zip'), '正常 文件名.zip');
  });

  test('文档 ID 只允许安全的单级路径段', () {
    expect(
      isSafeMarkdownDocumentId('6f1e8c2a-9d0b-4d61-8e2f-0123456789ab'),
      isTrue,
    );
    expect(isSafeMarkdownDocumentId('doc_1.test'), isTrue);
    expect(isSafeMarkdownDocumentId('../escape'), isFalse);
    expect(isSafeMarkdownDocumentId('a/b'), isFalse);
    expect(isSafeMarkdownDocumentId(r'a\b'), isFalse);
    expect(isSafeMarkdownDocumentId('/etc/passwd'), isFalse);
    expect(isSafeMarkdownDocumentId(r'C:\Windows\temp'), isFalse);
    expect(isSafeMarkdownDocumentId('doc\u0000id'), isFalse);
    expect(isSafeMarkdownDocumentId('..'), isFalse);
    expect(isSafeMarkdownDocumentId('.'), isFalse);
    expect(isSafeMarkdownDocumentId(''), isFalse);
  });

  test('链接文字没有扩展名时继承真实附件类型', () {
    expect(
      preferredMarkdownAttachmentName(fileName: '报告', ref: '01234567-abc.pdf'),
      '报告.pdf',
    );
    expect(
      preferredMarkdownAttachmentName(
        fileName: '说明',
        ref: '01234567-abc.final.zip',
      ),
      '说明.zip',
    );
    expect(
      preferredMarkdownAttachmentName(
        fileName: '报告.txt',
        ref: '01234567-abc.pdf',
      ),
      '报告.txt',
    );
  });
}
