import 'package:get_it/get_it.dart';

import 'package:slime_works/core/feedback/feedback_center.dart';
import 'package:slime_works/core/feedback/compression_task_adapter.dart';
import 'package:slime_works/core/feedback/extract_task_adapter.dart';
import 'package:slime_works/core/feedback/manga_download_task_adapter.dart';
import 'package:slime_works/core/feedback/ncm_decrypt_task_adapter.dart';
import 'package:slime_works/core/feedback/novel_import_task_adapter.dart';
import 'package:slime_works/core/feedback/plugin_system_notification_sender.dart';
import 'package:slime_works/core/feedback/system_notification_event_bridge.dart';
import 'package:slime_works/core/feedback/system_notification_event_bus.dart';
import 'package:slime_works/core/feedback/system_notification_service.dart';
import 'package:slime_works/core/feedback/task_center.dart';
import 'package:slime_works/core/feedback/transcription_task_adapter.dart';
import 'package:slime_works/core/provider/screen_provider.dart';
import 'package:slime_works/core/provider/screen_provider_impl.dart';
import 'package:slime_works/core/services/media_prefs_service.dart';
import 'package:slime_works/core/services/novel_book_cache_service.dart';
import 'package:slime_works/core/services/novel_library_insights_service.dart';
import 'package:slime_works/core/services/page_state_restoration.dart';
import 'package:slime_works/core/services/video_waveform_service.dart';
import 'package:slime_works/core/services/ollama/ollama_service.dart';
import 'package:slime_works/core/services/ollama/ollama_settings_service.dart';
import 'package:slime_works/core/services/lan_transfer_service.dart';
import 'package:slime_works/core/services/game_library_metadata_api.dart';
import 'package:slime_works/core/services/node/node_log_reporter.dart';
import 'package:slime_works/core/services/clipboard_realtime_coordinator.dart';
import 'package:slime_works/core/services/clipboard_service.dart';
import 'package:slime_works/core/services/ime_service.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/services/novel_recommendation_service.dart';
import 'package:slime_works/core/services/reader_window_service.dart';
import 'package:slime_works/core/services/debug_log/debug_log_service.dart';
import 'package:slime_works/core/services/ios_quick_actions_service.dart';
import 'package:slime_works/core/services/game_library_service.dart';
import 'package:slime_works/core/services/game_process_tracker.dart';
import 'package:slime_works/core/services/manga_service.dart';
import 'package:slime_works/core/services/manga_download_service.dart';
import 'package:slime_works/core/services/extract_service.dart';
import 'package:slime_works/core/services/ncm_decrypt_service.dart';
import 'package:slime_works/core/services/compression_service.dart';
import 'package:slime_works/core/services/sentry_settings_service.dart';
import 'package:slime_works/core/services/system_metrics_service.dart';
import 'package:slime_works/core/services/weather_service.dart';
import 'package:slime_works/core/services/aliyun_ddns_service.dart';
import 'package:slime_works/core/services/power_stats_service.dart';
import 'package:slime_works/core/services/mijia_service.dart';
import 'package:slime_works/core/services/widget/widget_bridge.dart';
import 'package:slime_works/core/services/widget/widget_snapshot_coordinator.dart';
import 'package:slime_works/core/services/widget/node_widget_snapshot_fetcher.dart';
import 'package:slime_works/core/services/widget/widget_state_adapters.dart';
import 'package:slime_works/core/services/widget/library_widget_service.dart';
import 'package:slime_works/core/services/ledger_service.dart';
import 'package:slime_works/core/services/markdown_library_service.dart';
import 'package:slime_works/pages/dashboard/dashboard_layout_service.dart';
import 'package:slime_works/core/services/app_update_service.dart';
import 'package:slime_works/core/services/ota_update_service.dart';
import 'package:slime_works/core/services/asr/asr_service.dart';
import 'package:slime_works/core/services/asr/asr_settings_service.dart';
import 'package:slime_works/core/services/asr/subtitle_translate_service.dart';
import 'package:slime_works/core/services/transcription_task_queue.dart';

final getIt = GetIt.instance;

/// 依赖注入是否已注册过（`getItInit` 的幂等守卫）。
///
/// ★ 这个名字必须区别于 `BaseViewModel.isInitialized`！
/// 之前它叫顶层变量 `isInitialized`，而 ViewModel 文件普遍
/// `import 'package:slime_works/core/provider/main.dart'`。Dart 的作用域规则下，
/// 子类方法体里裸写 `isInitialized` 会解析到这个**顶层变量**而不是基类 getter，
/// 于是：
///   - `NovelLibraryViewModel.onInitAsync()` 打开那个 `if (isInitialized) return;`
///     永远是 true（main 里 getItInit 后即置 true）→ **初始化整段从不执行**
///     → `refreshRemoteNovels()` 一次都没跑 → 远程书库永远空；
///   - 本机模式靠别处直接读 FFI 照样有数据，把这个坑完全盖住；
///   - `MediaLibraryViewModel` 同款写法，也受影响。
/// 这是个不报错、只静默跑错分支的隐式遮蔽，改名是最省事的根治办法。
bool diRegistryInitialized = false;

void getItInit() {
  if (diRegistryInitialized) {
    return;
  }

  getIt.registerLazySingleton<FeedbackCenter>(FeedbackCenter.new);
  getIt.registerLazySingleton<SystemNotificationEventBus>(
    SystemNotificationEventBus.new,
  );
  getIt.registerLazySingleton<SystemNotificationService>(
    () => SystemNotificationService(sender: PluginSystemNotificationSender()),
  );
  getIt.registerLazySingleton<SystemNotificationEventBridge>(() {
    return SystemNotificationEventBridge(
      notifications: getIt<SystemNotificationService>(),
      bus: getIt<SystemNotificationEventBus>(),
    )..start();
  });

  getIt.registerLazySingleton<DesktopScreenProvider>(
    () => DesktopScreenProviderImpl(),
  );

  // Ollama 服务
  getIt.registerLazySingleton<OllamaService>(() => OllamaService());
  getIt.registerLazySingleton<OllamaSettingsService>(
    () => OllamaSettingsService(getIt.get<OllamaService>()),
  );

  // 局域网传输服务
  getIt.registerLazySingleton<LanTransferService>(() => LanTransferService());

  // 节点设置服务
  getIt.registerLazySingleton<NodeSettingsService>(() => NodeSettingsService());
  getIt.registerLazySingleton<NovelDetailsService>(() => NovelDetailsService());
  getIt.registerLazySingleton<NovelRecommendationService>(
    () => NovelRecommendationService(),
  );
  getIt.registerLazySingleton<NovelReadingStatsService>(
    () => NovelReadingStatsService(),
  );
  // 书库书籍离线缓存服务：只读写本地缓存目录，不删除原始书籍
  getIt.registerLazySingleton<BookCacheService>(() => BookCacheService());
  getIt.registerLazySingleton<ReaderWindowService>(() => ReaderWindowService());
  getIt.registerLazySingleton<PageStateRestoration>(
    () => PageStateRestoration(),
  );
  // iOS 主屏长按快捷菜单（设备唤醒列表 + 媒体库 / 书库 / 电力统计）
  getIt.registerLazySingleton<IosQuickActionsService>(
    () => IosQuickActionsService(getIt<NodeSettingsService>()),
  );
  // 客户端日志上报：远程节点模式下出错时把现场推给节点（见 NodeLogReporter 注释）
  getIt.registerLazySingleton<NodeLogReporter>(
    () => NodeLogReporter(getIt<NodeSettingsService>()),
  );
  getIt.registerLazySingleton<DebugLogService>(
    () => DebugLogService(nodeSettings: getIt<NodeSettingsService>()),
  );

  // 媒体偏好设置服务
  getIt.registerLazySingleton<MediaPrefsService>(() => MediaPrefsService());

  // 视频预览振幅进度条的波形服务：本地交给本机 Rust，远程交给节点算
  // （客户端只取 JSON，移动端因此也能用），故需注入节点服务
  getIt.registerLazySingleton<VideoWaveformService>(
    () => VideoWaveformService(nodeService: getIt<NodeSettingsService>()),
  );

  // Manga 漫画平台服务
  getIt.registerLazySingleton<MangaService>(() => MangaService());

  // Manga 下载服务
  getIt.registerLazySingleton<MangaDownloadService>(
    () => MangaDownloadService(),
  );

  // 游戏库服务
  getIt.registerLazySingleton<GameLibraryMetadataApi>(
    () => GameLibraryMetadataApi(),
  );
  getIt.registerLazySingleton<GameLibraryService>(
    () => GameLibraryService(metadataApi: getIt<GameLibraryMetadataApi>()),
  );
  // 游戏进程追踪器（依赖 GameLibraryService，务必在其后注册）
  getIt.registerLazySingleton<GameProcessTracker>(
    () => GameProcessTracker(service: getIt<GameLibraryService>()),
  );

  // 解压服务
  getIt.registerLazySingleton<ExtractService>(() => ExtractService());

  // NCM 解密服务
  getIt.registerLazySingleton<NcmDecryptService>(() => NcmDecryptService());

  // 自适应压缩：本机 FFI 与远程节点共用同一批 DTO / action（§4.8）
  getIt.registerLazySingleton<CompressionService>(() => CompressionService());

  // Sentry 设置服务
  getIt.registerLazySingleton<SentrySettingsService>(
    () => SentrySettingsService(),
  );

  // 系统资源监控服务
  getIt.registerLazySingleton<SystemMetricsService>(
    () => SystemMetricsService(),
  );

  // 天气与 IP 粗略定位；不持久化自动定位结果。
  getIt.registerLazySingleton<WeatherService>(() => WeatherService());

  // 概览组件布局
  getIt.registerLazySingleton<DashboardLayoutService>(
    () => DashboardLayoutService(),
  );

  // 阿里云DDNS服务
  getIt.registerLazySingleton<AliyunDdnsService>(() => AliyunDdnsService());

  // 电力定时统计服务
  getIt.registerLazySingleton<PowerStatsService>(() => PowerStatsService());

  // 米家智能插座采集服务（本机 FFI 直连小米云，或切到远程节点）
  getIt.registerLazySingleton<MijiaService>(() => MijiaService());

  // 系统 Widget 快照：平台桥缺失时全部 no-op，不影响其他平台启动。
  getIt.registerLazySingleton<WidgetBridge>(() => MethodChannelWidgetBridge());
  getIt.registerLazySingleton<WidgetSnapshotFetcher>(
    () => NodeWidgetSnapshotFetcher(
      nodes: getIt<NodeSettingsService>(),
      prepareLocal: (kind) async {
        // 与页面共用初始化锁；这里只加载配置，不启动采集。
        if (kind == 'power') {
          await getIt<PowerStatsService>().ensureInitialized();
        } else if (kind == 'mijia') {
          await getIt<MijiaService>().ensureInitialized();
        }
      },
    ),
  );
  getIt.registerLazySingleton<WidgetSnapshotCoordinator>(
    () => WidgetSnapshotCoordinator(
      nodes: GetxWidgetNodeState(getIt<NodeSettingsService>()),
      power: RxWidgetSelection(getIt<PowerStatsService>().selectedNodeId),
      mijia: RxWidgetSelection(getIt<MijiaService>().selectedNodeId),
      prefs: RxWidgetPrivacy(getIt<MediaPrefsService>().privacyMode),
      bridge: getIt<WidgetBridge>(),
      fetcher: getIt<WidgetSnapshotFetcher>(),
    ),
  );
  // App 内书库小组件与系统小组件共用同一 Rust/节点快照来源。
  getIt.registerLazySingleton<LibraryWidgetService>(
    () => LibraryWidgetService(
      nodes: getIt<NodeSettingsService>(),
      fetcher: getIt<WidgetSnapshotFetcher>(),
      readingSeconds: getIt<NovelReadingStatsService>().readingSeconds,
    ),
  );
  getIt.registerLazySingleton<WidgetStateSubscriptions>(
    () => WidgetStateSubscriptions(
      nodes: getIt<NodeSettingsService>(),
      power: getIt<PowerStatsService>().selectedNodeId,
      mijia: getIt<MijiaService>().selectedNodeId,
      powerSummary: getIt<PowerStatsService>().summary,
      powerAggregated: getIt<PowerStatsService>().aggregated,
      mijiaOverviews: getIt<MijiaService>().overviews,
      privacy: getIt<MediaPrefsService>().privacyMode,
      libraryReadingSeconds: getIt<NovelReadingStatsService>().readingSeconds,
      coordinator: getIt<WidgetSnapshotCoordinator>(),
    ),
  );

  // 输入法与跨端加密剪切板：本机回环与当前远程节点共用 ime_* / clipboard_* action
  getIt.registerLazySingleton<ImeService>(
    () => ImeService(getIt<NodeSettingsService>()),
  );
  getIt.registerLazySingleton<ClipboardService>(
    () => ClipboardService(getIt<NodeSettingsService>()),
  );
  getIt.registerLazySingleton<ClipboardRealtimeCoordinator>(
    () => ClipboardRealtimeCoordinator(service: getIt<ClipboardService>()),
  );

  // 流水账服务（手工记账 + 邮件账单自动入账）
  getIt.registerLazySingleton<LedgerService>(() => LedgerService());

  getIt.registerLazySingleton<MarkdownLibraryService>(
    () => MarkdownLibraryService(nodeSettings: getIt<NodeSettingsService>()),
  );

  // 应用更新服务
  getIt.registerLazySingleton<AppUpdateService>(() => AppUpdateService());
  getIt.registerLazySingleton<OtaUpdateService>(
    () => OtaUpdateService(eventBus: getIt<SystemNotificationEventBus>()),
  );

  // 语音识别任务队列与全局任务坞；适配器只监听队列，不改变执行逻辑。
  getIt.registerLazySingleton<TranscriptionTaskQueue>(
    TranscriptionTaskQueue.new,
  );
  getIt.registerLazySingleton<TaskCenter>(
    () => TaskCenter(
      feedback: getIt<FeedbackCenter>(),
      systemNotifications: getIt<SystemNotificationService>(),
    ),
  );
  getIt.registerLazySingleton<TranscriptionTaskAdapter>(
    () => TranscriptionTaskAdapter(
      queue: getIt<TranscriptionTaskQueue>(),
      center: getIt<TaskCenter>(),
    ),
  );
  getIt.registerLazySingleton<CompressionTaskAdapter>(
    () => CompressionTaskAdapter(
      service: getIt<CompressionService>(),
      center: getIt<TaskCenter>(),
    ),
  );
  getIt.registerLazySingleton<NovelImportTaskAdapter>(
    () => NovelImportTaskAdapter(
      center: getIt<TaskCenter>(),
      privacyMode: getIt<MediaPrefsService>().privacyMode,
    ),
  );
  getIt.registerLazySingleton<MangaDownloadTaskAdapter>(
    () => MangaDownloadTaskAdapter(
      service: getIt<MangaDownloadService>(),
      center: getIt<TaskCenter>(),
    ),
  );
  // 解压/NCM 为本机工具队列：远程节点模式按既有入口规则隐藏任务。
  getIt.registerLazySingleton<ExtractTaskAdapter>(
    () => ExtractTaskAdapter(
      service: getIt<ExtractService>(),
      center: getIt<TaskCenter>(),
      activeNodeId: getIt<NodeSettingsService>().activeNodeId,
    ),
  );
  getIt.registerLazySingleton<NcmDecryptTaskAdapter>(
    () => NcmDecryptTaskAdapter(
      service: getIt<NcmDecryptService>(),
      center: getIt<TaskCenter>(),
      activeNodeId: getIt<NodeSettingsService>().activeNodeId,
    ),
  );

  // 语音识别（字幕）：内网大模型列表 + 本地 SenseVoice 引擎部署
  getIt.registerLazySingleton<AsrService>(() => AsrService());
  // 字幕翻译：内网 NMT（LibreTranslate 兼容）服务，把日韩文字幕转中文供审核
  getIt.registerLazySingleton<SubtitleTranslateService>(
    () => SubtitleTranslateService(),
  );
  getIt.registerLazySingleton<AsrSettingsService>(
    () => AsrSettingsService(
      getIt<AsrService>(),
      getIt<SubtitleTranslateService>(),
    ),
  );

  diRegistryInitialized = true;
}
