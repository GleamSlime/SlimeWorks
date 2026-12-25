import 'package:flutter_test/flutter_test.dart';

import 'package:slime_works/core/feedback/feedback_center.dart';
import 'package:slime_works/core/feedback/manga_download_task_adapter.dart';
import 'package:slime_works/core/feedback/task_center.dart';
import 'package:slime_works/core/services/manga_download_service.dart';
import 'package:slime_works/pages/manga/models/manga_download_model.dart';

void main() {
  late MangaDownloadService service;
  late FeedbackCenter feedback;
  late TaskCenter center;
  late MangaDownloadTaskAdapter adapter;

  setUp(() {
    service = MangaDownloadService();
    service.entries.clear();
    feedback = FeedbackCenter();
    // 保留窗口放宽到数秒：全量并行测试时 30ms 可能被调度抖动吃掉，
    // 导致「完成即清理」早于断言执行而误报。
    center = TaskCenter(
      feedback: feedback,
      successRetention: const Duration(seconds: 3),
    );
    adapter = MangaDownloadTaskAdapter(service: service, center: center);
  });

  tearDown(() {
    adapter.dispose();
    center.dispose();
    feedback.dispose();
    service.entries.clear();
  });

  MangaDownloadEpsInfo eps(
    int order, {
    required MangaDownloadStatus status,
    int totalPages = 0,
    int downloadedPages = 0,
    String? errorMsg,
  }) {
    return MangaDownloadEpsInfo(
      epsOrder: order,
      epsTitle: '第$order话',
      status: status,
      totalPages: totalPages,
      downloadedPages: downloadedPages,
      errorMsg: errorMsg,
    );
  }

  test('章节下载映射为独立任务组，进度更新不重复建组', () async {
    service.entries['c1'] = MangaDownloadEntry(
      comicId: 'c1',
      comicTitle: '测试漫画',
      episodes: {
        1: eps(1, status: MangaDownloadStatus.downloading, totalPages: 10, downloadedPages: 4),
      },
    );
    await Future<void>.delayed(Duration.zero);

    final task = center.visibleTasks.single;
    expect(task.id, MangaDownloadTaskAdapter.groupId('c1', 1));
    expect(task.kind, AppTaskKind.download);
    expect(task.status, AppTaskStatus.running);
    expect(task.progress, 0.4);
    expect(task.detail, '已下载 4/10 页');
    expect(task.route, '/manga/downloads');
    expect(task.canCancel, isFalse);

    final info = service.entries['c1']!.episodes[1]!;
    info.downloadedPages = 7;
    service.entries.refresh();
    await Future<void>.delayed(Duration.zero);

    expect(center.visibleTasks, hasLength(1));
    expect(center.visibleTasks.single.progress, 0.7);

    info.status = MangaDownloadStatus.completed;
    service.entries.refresh();
    await Future<void>.delayed(Duration.zero);
    expect(center.visibleTasks.single.status, AppTaskStatus.done);
    expect(center.finishedGroups, 1);

    // 成功后按保留期清理，不影响任务组总数统计。
    await Future<void>.delayed(const Duration(milliseconds: 3200));
    expect(center.visibleTasks, isEmpty);
  });

  test('失败任务保留安全文案并支持重试，不自动消失', () async {
    service.entries['c2'] = MangaDownloadEntry(
      comicId: 'c2',
      comicTitle: '测试漫画',
      episodes: {1: eps(1, status: MangaDownloadStatus.waiting)},
    );
    await Future<void>.delayed(Duration.zero);

    final info = service.entries['c2']!.episodes[1]!;
    info.status = MangaDownloadStatus.error;
    info.errorMsg = 'http://127.0.0.1:8080/private/path 失败';
    service.entries.refresh();
    await Future<void>.delayed(Duration.zero);

    final task = center.visibleTasks.single;
    expect(task.status, AppTaskStatus.failed);
    expect(task.canRetry, isTrue);
    expect(task.onRetry, isNotNull);
    expect(task.detail, '下载失败，可在下载管理中重试');
    expect(task.detail, isNot(contains('private')));
    expect(task.detail, isNot(contains('http')));

    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(center.visibleTasks.single.id, MangaDownloadTaskAdapter.groupId('c2', 1));
  });

  test('启动时忽略历史终态，只展示本会话观察到的任务', () async {
    adapter.dispose();
    service.entries['old'] = MangaDownloadEntry(
      comicId: 'old',
      comicTitle: '旧漫画',
      episodes: {
        1: eps(1, status: MangaDownloadStatus.completed, totalPages: 1, downloadedPages: 1),
        2: eps(2, status: MangaDownloadStatus.error, errorMsg: '旧失败'),
      },
    );
    adapter = MangaDownloadTaskAdapter(service: service, center: center);
    expect(center.visibleTasks, isEmpty);

    service.entries['fresh'] = MangaDownloadEntry(
      comicId: 'fresh',
      comicTitle: '新漫画',
      episodes: {1: eps(1, status: MangaDownloadStatus.waiting)},
    );
    await Future<void>.delayed(Duration.zero);
    final task = center.visibleTasks.single;
    expect(task.status, AppTaskStatus.queued);
    expect(task.autoRemove, isTrue);
  });

  test('队列移除与 dispose 后停止监听且不误伤其他任务组', () async {
    service.entries['c3'] = MangaDownloadEntry(
      comicId: 'c3',
      comicTitle: '测试漫画',
      episodes: {1: eps(1, status: MangaDownloadStatus.downloading, totalPages: 2)},
    );
    await Future<void>.delayed(Duration.zero);
    expect(center.visibleTasks, hasLength(1));

    adapter.dispose();
    expect(center.visibleTasks, isEmpty);

    service.entries['c4'] = MangaDownloadEntry(
      comicId: 'c4',
      comicTitle: '解绑后漫画',
      episodes: {1: eps(1, status: MangaDownloadStatus.downloading, totalPages: 2)},
    );
    await Future<void>.delayed(Duration.zero);
    expect(center.visibleTasks, isEmpty);
  });
}
