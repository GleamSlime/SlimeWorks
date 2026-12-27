import '../icons/stroke_geometry.dart';

/// 整个 Agent 运行的状态。
enum RunCardStatus {
  running,
  paused,
  done,
  failed,
  stopped,
  queued,
  needsApproval,
}

/// 步骤进度呈现方式。
enum RunCardProgress {
  /// 默认：单条进度条，显示「Step 5 of 6」。
  current,

  /// 每个步骤一条泳道，只有该步完成才填满，显示「4 of 6 steps」。
  completed,
}

/// 单个步骤的状态。
enum RunCardStepStatus { pending, running, done, failed, stopped }

/// Run card 中的一个步骤。
class RunCardStep {
  const RunCardStep({
    required this.id,
    required this.label,
    this.detail,
    this.icon,
    required this.status,
    this.duration,
    this.lines = const <String>[],
  });

  final String id;
  final String label;
  final String? detail;

  /// 步骤工具图标。
  final StrokeIcon? icon;
  final RunCardStepStatus status;

  /// 步骤耗时展示，如 `0:24`。
  final String? duration;

  /// 当前步骤展开时显示的进度行。
  final List<String> lines;
}

/// 运行产物。
class RunCardArtifact {
  const RunCardArtifact({
    required this.id,
    required this.label,
    this.kind,
    this.stepId,
    this.meta,
  });

  final String id;
  final String label;

  /// 产物类型，`csv` / `spreadsheet` 等使用表格图标，其余使用文档图标。
  final String? kind;
  final String? stepId;

  /// 产物元信息，如 `1.2 KB · Step 3`。
  final String? meta;
}

/// 需要人工确认时的审批提示。
class RunCardApproval {
  const RunCardApproval({required this.title, this.description, this.pausedAt});

  final String title;
  final String? description;
  final String? pausedAt;
}
