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

    test('彻底去除完整/短 hash、任意 conventional 前缀与 PR/作者元信息', () {
      const fullCommitHash =
          '0a1b2c3d4e5f60718293'
          'a4b5c6d7e8f901234567';
      final source = '''
### 提交记录
- `1f3a745a` fix(library): 已缓存书籍离线优先本地缓存打开 (#123) by @alice
- `d1fbda5` feat(ci)!: iOS 常规 IPA 透传编译参数 @bob
- 4f5e6d7 docs(readme): 更新使用说明
- [89b3027f] misc: 记录一次构建结果
- ($fullCommitHash) style(theme): 调整弹窗间距
- 修复登录闪退 (deadbeef)
- 2222222 perf(core): 优化解析性能 by @carol
''';
      final items = parseUpdateChangeItems(source);
      final groups = groupUpdateChanges(items);
      expect(
        groups.map((group) => group.category.label).toList(),
        ['修复', '新增', '美化', '优化', '其他'],
      );
      final byLabel = {
        for (final group in groups)
          group.category.label: group.items.map((item) => item.text).toList(),
      };
      expect(byLabel['修复'], ['已缓存书籍离线优先本地缓存打开', '修复登录闪退']);
      expect(byLabel['新增'], ['iOS 常规 IPA 透传编译参数']);
      expect(byLabel['美化'], ['调整弹窗间距']);
      expect(byLabel['优化'], ['更新使用说明', '优化解析性能']);
      expect(byLabel['其他'], ['记录一次构建结果']);

      final allText = items.map((item) => item.text).join('\n');
      for (final fragment in [
        '1f3a745a',
        'd1fbda5',
        '4f5e6d7',
        '89b3027f',
        '0a1b2c3d',
        'deadbeef',
        fullCommitHash,
        '2222222',
        'fix(',
        'feat(',
        'docs(',
        'style(',
        'misc:',
        '#123',
        '@alice',
        '@bob',
        '@carol',
      ]) {
        expect(allText, isNot(contains(fragment)), reason: '残留元信息: $fragment');
      }
    });

    test('网页通道纯文本正文无 markdown 标记时仍识别标题并跳过下载说明', () {
      const source = '''
SlimeWorks v1.2.0
构建号：20261219.3fbb124
提交记录（本次推送，2 个非合并提交）

`f2a7f45a` fix(library): 已缓存书籍离线优先本地缓存打开
`d3fbdaf5` feat(ci): iOS 常规 IPA 透传 AMAP_IOS_KEY 编译参数

下载

macOS：自动更新（应用内）或 .dmg 拖进「应用程序」
Windows：.exe 安装包（应用内弹窗跳转下载）
''';
      final items = parseUpdateChangeItems(source);
      final groups = groupUpdateChanges(items);
      expect(groups.map((g) => g.category.label).toList(), ['修复', '新增']);
      expect(groups.first.items.single.text, '已缓存书籍离线优先本地缓存打开');
      expect(groups.last.items.single.text, 'iOS 常规 IPA 透传 AMAP_IOS_KEY 编译参数');
      final allText = items.map((item) => item.text).join('\n');
      expect(allText, isNot(contains('下载')));
      expect(allText, isNot(contains('macOS')));
      expect(allText, isNot(contains('f2a7f45a')));
      expect(allText, isNot(contains('d3fbdaf5')));
    });

    test('空分组不输出', () {
      const source = '''
- fix: 修复弹窗错位
- 记录一次构建结果
''';
      final groups = groupUpdateChanges(parseUpdateChangeItems(source));
      expect(groups.map((g) => g.category.label).toList(), ['修复', '其他']);
    });
  });

  group('多版本更新内容聚合', () {
    test('聚合结果按最新在前并保留各版本构建时间与分组条目', () {
      final latest = _release(
        version: '1.2.0',
        buildNumber: '20261218.3333333',
        buildCode: 703,
        buildTime: '2026-12-18 19:20 UTC+8',
        body: '- `abcdef1` fix: 修复最新问题\n- feat: 新增最新能力',
      );
      final older = _release(
        version: '1.1.0',
        buildNumber: '20261215.2222222',
        buildCode: 701,
        buildTime: '2026-12-15 08:00 UTC+8',
        body: '- `1234567` optimize: 优化旧版性能',
      );
      final current = _release(
        version: '1.0.0',
        buildNumber: '20261201.1111111',
        buildCode: 600,
      );

      final notes = buildUpdateVersionNotes(
        latest: latest,
        releases: [current, older, latest],
        currentVersion: '1.0.0',
        currentBuildCode: 600,
        currentBuildNumber: '20261201.1111111',
      );

      expect(notes.map((item) => item.version).toList(), ['1.2.0', '1.1.0']);
      expect(
        notes.map((item) => item.buildTime).toList(),
        ['2026-12-18 19:20 UTC+8', '2026-12-15 08:00 UTC+8'],
      );
      expect(
        notes.first.groups.map((group) => group.category.label).toList(),
        ['修复', '新增'],
      );
      expect(notes.last.groups.single.category.label, '优化');
      expect(notes.last.groups.single.items.single.text, '优化旧版性能');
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
