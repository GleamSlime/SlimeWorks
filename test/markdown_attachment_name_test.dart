import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/pages/markdown/widgets/markdown_attachment.dart';

void main() {
  test('附件保存名去掉目录和非法字符', () {
    expect(safeMarkdownAttachmentName('../../etc/passwd'), 'passwd');
    expect(safeMarkdownAttachmentName('..\\..\\a<b>.pdf'), 'a_b_.pdf');
    expect(safeMarkdownAttachmentName('..'), 'attachment');
    expect(safeMarkdownAttachmentName('正常 文件名.zip'), '正常 文件名.zip');
  });
}
