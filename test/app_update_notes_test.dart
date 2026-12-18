import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/services/app_update_notes.dart';
import 'package:slime_works/core/services/app_update_service.dart';

AppUpdateInfo _release({
  required String version,
  required String buildNumber,
  int? buildCode,
  String body = '',
  String buildTime = '',
}) => AppUpdateInfo(
  version: version,
  buildNumber: buildNumber,
  title: 'SlimeWorks v$version',
  description: body,
  downloadUrl: 'https://example.com/slime.dmg',
  releaseUrl: 'https://example.com/release',
  remoteBuildCode: buildCode,
  hasDmg: true,
  hasWindowsInstaller: true,
  hasIpa: false,
  hasApk: false,
  buildTime: buildTime,
);

void main() {
  group('多版本聚合', () {
    test('只保留当前版本之后到最新版本之间的 Release，且最新在前', () {
      final latest = _release(
        version: '1.2.0',
        buildNumber: '20261218.3333333',
        buildCode: 703,
      );
      final releases = [
        _release(version: '1.2.0', buildNumber: '20261218.3333333', buildCode: 703),
        _release(version: '1.1.0', buildNumber: '20261215.2222222', buildCode: 701),
        _release(version: '1.0.0', buildNumber: '20261201.1111111', buildCode: 600),
        _release(version: '0.9.0', buildNumber: '20261101.0000000', buildCode: 500),
      ];

      final result = buildUpdateVersionNotes(
        latest: latest,
        releases: releases,
        currentVersion: '1.0.0',
        currentBuildCode: 600,
        currentBuildNumber: '20261201.1111111',
      );

      expect(result.map((notes) => notes.version).toList(), ['1.2.0', '1.1.0']);
    });

    test('历史列表缺少最新 Release 时自动补齐且不重复', () {
      final latest = _release(
        version: '1.2.0',
        buildNumber: '20261218.3333333',
        buildCode: 703,
      );
      final releases = [
        _release(version: '1.1.0', buildNumber: '20261215.2222222', buildCode: 701),
        _release(version: '1.0.0', buildNumber: '20261201.1111111', buildCode: 600),
      ];

      final result = buildUpdateVersionNotes(
        latest: latest,
        releases: releases,
        currentVersion: '1.0.0',
        currentBuildCode: 600,
        currentBuildNumber: '20261201.1111111',
      );

      expect(result.map((notes) => notes.version).toList(), ['1.2.0', '1.1.0']);
    });

    test('无数字构建号时按语义版本过滤历史版本', () {
      final latest = _release(version: '2.0.0', buildNumber: '20261218.abc');
      final releases = [
        _release(version: '1.10.0', buildNumber: '20261210.def'),
        _release(version: '1.2.0', buildNumber: '20261201.ghi'),
        _release(version: '1.0.0', buildNumber: '20261101.jkl'),
      ];

      final result = buildUpdateVersionNotes(
        latest: latest,
        releases: releases,
        currentVersion: '1.2.0',
        currentBuildNumber: '20261201.ghi',
      );

      expect(result.map((notes) => notes.version).toList(), ['2.0.0', '1.10.0']);
    });
  });

  group('变更归类解析', () {
    const body = '''
## SlimeWorks v1.2.0

构建号：20261218.abc1234

### 提交记录（本次推送，8 个非合并提交）

- `1111111` fix(ui): 修复弹窗错位
- `2222222` feat: 新增版本聚合
- `3333333` style(theme): 美化弹窗视觉
- `4444444` remove: 删除旧入口
- `5555555` perf: 优化解析性能
- `6666666` chore: 调整构建脚本
- `7777777` 修复登录闪退
- `8888888` 新增加载动画

### 下载

- **macOS**：自动更新（应用内）或 `.dmg` 拖进「应用程序」
- **Windows**：`.exe` 安装包
''';

    test('按修复、新增、移除、美化、优化顺序分组并去掉提交 hash', () {
      final items = parseUpdateChangeItems(body);
      final groups = groupUpdateChanges(items);

      expect(
        groups.map((group) => group.category.label).toList(),
        ['修复', '新增', '移除', '美化', '优化'],
      );
      final byLabel = {
        for (final group in groups)
          group.category.label: group.items.map((item) => item.text).toList(),
      };
      expect(byLabel['修复'], ['修复弹窗错位', '修复登录闪退']);
      expect(byLabel['新增'], ['新增版本聚合', '新增加载动画']);
      expect(byLabel['移除'], ['删除旧入口']);
      expect(byLabel['美化'], ['美化弹窗视觉']);
      expect(byLabel['优化'], ['优化解析性能', '调整构建脚本']);

      final allText = items.map((item) => item.text).join('\n');
      expect(allText, isNot(contains('1111111')));
      expect(allText, isNot(contains('2222222')));
      expect(allText, isNot(contains('abc1234')));
      expect(allText, isNot(contains('fix(')));
      expect(allText, isNot(contains('macOS')));
      expect(allText, isNot(contains('Windows')));
    });

    test('支持按标题归类以及纯中文关键词兜底', () {
      const source = '''
### 修复
- `aaaaaaaa` 解决同步冲突
### 其他改动
- 记录一次构建结果
''';
      final groups = groupUpdateChanges(parseUpdateChangeItems(source));
      expect(groups.map((g) => g.category.label).toList(), ['修复', '其他']);
      expect(groups.first.items.single.text, '解决同步冲突');
    });
  });

  group('构建时间解析与兜底', () {
    test('优先使用 published_at 并按 UTC+8 格式化', () {
      final info = AppUpdateService.parseRelease(<String, dynamic>{
        'tag_name': 'v1.2.0+20261218.abc1234',
        'published_at': '2026-12-18T11:20:14Z',
        'body': '- `abc1234` fix: 修复问题',
        'assets': <dynamic>[],
      });
      expect(info!.buildTime, '2026-12-18 19:20 UTC+8');
      expect(info.publishedAt, DateTime.utc(2026, 12, 18, 11, 20, 14));
    });

    test('published_at 缺失时用 created_at 兜底', () {
      final info = AppUpdateService.parseRelease(<String, dynamic>{
        'tag_name': 'v1.2.0+20261218.abc1234',
        'created_at': '2026-12-17T16:05:00Z',
        'assets': <dynamic>[],
      });
      expect(info!.buildTime, '2026-12-18 00:05 UTC+8');
    });

    test('时间字段全部缺失时从构建号日期兜底，再缺则留空', () {
      final fromBuildNumber = AppUpdateService.parseRelease(<String, dynamic>{
        'tag_name': 'v1.2.0+20261218.abc1234',
        'assets': <dynamic>[],
      });
      expect(fromBuildNumber!.buildTime, '2026-12-18');

      final fromHtml = AppUpdateService.parseReleaseHtml(
        releaseHtml: '''
<html><head>
<meta property="og:url" content="https://github.com/GleamSlime/SlimeWorks/releases/tag/v1.2.0">
</head><body>
<div data-test-selector="body-content">- fix: 修复问题</div>
<relative-time datetime="2026-12-18T11:20:14Z"></relative-time>
</body></html>
''',
        assetsHtml: '''
<ul><li>
<a href="/GleamSlime/SlimeWorks/releases/download/v1.2.0/slime_works-1.2.0+703-macos.dmg">dmg</a>
sha256:${'a' * 64}
</li></ul>
''',
        tag: 'v1.2.0',
        releaseUrl: 'https://github.com/GleamSlime/SlimeWorks/releases/tag/v1.2.0',
      );
      expect(fromHtml!.buildTime, '2026-12-18 19:20 UTC+8');

      final missing = AppUpdateService.parseRelease(<String, dynamic>{
        'tag_name': 'v1.2.0+abc',
        'assets': <dynamic>[],
      });
      expect(missing!.buildTime, isEmpty);
      final notes = AppUpdateVersionNotes.fromRelease(missing);
      expect(notes.buildTime, isEmpty);
    });
  });
}
