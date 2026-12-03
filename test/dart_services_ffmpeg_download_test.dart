import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/services/initialize/ffmpeg.dart';

// Windows 下 ffprobe 下载的 PowerShell 脚本形态。
//
// 两条历史约束叠在一起：
// 1. P1-6：旧实现写成 `-OutFile "$targetPath"-UseBasicParsing`——少一个空格，
//    PowerShell 把 `-UseBasicParsing` 当成路径尾巴，命令必然失败，Windows 上
//    ffprobe 永远下不下来（视频元数据/缩略图整条链路不可用）。
// 2. 命令注入：URL 与落盘路径一旦拼进 `-Command` 字符串，值里的引号就是代码边界，
//    改一行 .env 就等于在用户机器上执行任意命令。所以现在脚本零插值，
//    两个值都走环境变量传给子进程。
void main() {
  group('Windows ffprobe 下载脚本', () {
    test('脚本不内联任何参数值，URL 与路径只来自环境变量', () {
      final cmd = RustFFmpeg.buildProbePowershellCommand();

      expect(cmd, contains(r'$env:SW_DL_URL'));
      expect(cmd, contains(r'$env:SW_DL_TARGET'));
      // 反向钉住注入面：脚本里不该出现任何被引号包起来的实参
      expect(cmd, isNot(contains('"')));
      expect(cmd, isNot(contains('-Uri "')));
      expect(cmd, isNot(contains('-OutFile "')));
    });

    test('参数之间有空格，顺序固定：Uri → OutFile → UseBasicParsing', () {
      final cmd = RustFFmpeg.buildProbePowershellCommand();

      expect(cmd, contains(' -Uri '));
      expect(cmd, contains(' -OutFile '));
      expect(cmd, contains(r'-OutFile $o -UseBasicParsing'));
      // 反向断言：旧 bug 的拼接形式（参数名紧跟值/无空格）不许再出现
      expect(cmd, isNot(contains(r'$o"-UseBasicParsing')));
      expect(cmd, isNot(contains('-UseBasicParsing-')));

      final uriAt = cmd.indexOf('-Uri');
      final outFileAt = cmd.indexOf('-OutFile');
      final useBasicAt = cmd.indexOf('-UseBasicParsing');
      expect(uriAt, greaterThanOrEqualTo(0));
      expect(outFileAt, greaterThan(uriAt));
      expect(useBasicAt, greaterThan(outFileAt));
    });

    test('缺 URL 或缺落盘路径时先退出，绝不带着空值下载', () {
      final cmd = RustFFmpeg.buildProbePowershellCommand();

      // `-OutFile $null` 会把文件下到当前目录，留一个没人知道在哪的可执行文件
      expect(cmd, contains('IsNullOrEmpty'));
      expect(cmd, contains('exit 1'));
      final guardAt = cmd.indexOf('IsNullOrEmpty');
      expect(guardAt, lessThan(cmd.indexOf('-Uri')), reason: '守卫必须在下载之前');
    });

    test('脚本以 Invoke-WebRequest 为主体', () {
      final cmd = RustFFmpeg.buildProbePowershellCommand();
      expect(cmd, contains('Invoke-WebRequest '));
    });
  });

  // ffprobe 下完就 chmod +x 执行：传输层和落地摘要两头都得卡住，
  // 否则改一行 .env 或网络中间一跳就能把用户机器上的可执行文件换掉。
  group('ffprobe 下载传输要求', () {
    test('https 放行，非环回 http 拒绝', () {
      expect(RustFFmpeg.isTrustworthyDownloadUrl('https://github.com/o/r/dl/ffprobe'), isTrue);
      expect(RustFFmpeg.isTrustworthyDownloadUrl('  https://mirror.example.com/ffprobe '), isTrue);
      expect(RustFFmpeg.isTrustworthyDownloadUrl('http://mirror.example.com/ffprobe'), isFalse);
    });

    test('环回例外只认本机地址', () {
      expect(RustFFmpeg.isTrustworthyDownloadUrl('http://localhost:8080/ffprobe'), isTrue);
      expect(RustFFmpeg.isTrustworthyDownloadUrl('http://127.0.0.1:8080/ffprobe'), isTrue);
      expect(RustFFmpeg.isTrustworthyDownloadUrl('http://[::1]:8080/ffprobe'), isTrue);
      // 前缀伪装成环回的普通域名：DNS 由攻击者控制，不能算例外
      expect(RustFFmpeg.isTrustworthyDownloadUrl('http://127.0.0.1.evil.com/ffprobe'), isFalse);
      expect(RustFFmpeg.isTrustworthyDownloadUrl('http://10.0.0.5/ffprobe'), isFalse);
    });

    test('非 http(s) 协议一律拒绝', () {
      for (final url in ['file:///etc/passwd', 'ftp://h/ffprobe', '/Users/me/ffprobe', '']) {
        expect(RustFFmpeg.isTrustworthyDownloadUrl(url), isFalse, reason: url);
      }
    });
  });

  group('ffprobe 摘要固定', () {
    test('裸 hex 与 sha256: 前缀都接受，大小写不敏感', () {
      final hex = 'a' * 64;
      expect(RustFFmpeg.normalizePinnedDigest(hex), hex);
      expect(RustFFmpeg.normalizePinnedDigest('sha256:$hex'), hex);
      expect(RustFFmpeg.normalizePinnedDigest('  SHA256:  ${hex.toUpperCase()} '), hex);
    });

    test('写法不对等于没配，绝不降级成跳过校验', () {
      expect(RustFFmpeg.normalizePinnedDigest(null), isNull);
      expect(RustFFmpeg.normalizePinnedDigest(''), isNull);
      expect(RustFFmpeg.normalizePinnedDigest('sha256:'), isNull);
      expect(RustFFmpeg.normalizePinnedDigest('a' * 63), isNull);
      expect(RustFFmpeg.normalizePinnedDigest('${'a' * 63}z'), isNull);
      expect(RustFFmpeg.normalizePinnedDigest('md5:${'a' * 32}'), isNull);
    });
  });
}
