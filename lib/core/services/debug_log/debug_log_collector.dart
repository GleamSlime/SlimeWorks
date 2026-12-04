import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoTextField;
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'debug_log_models.dart';
import 'debug_log_queue.dart';
import 'debug_log_settings.dart';

/// 全局操作采集器：只在 debug 开关开启时挂监听。
///
/// 指针事件走 global route，不参与竞技、不消费事件；文本只监听当前
/// EditableText 的 controller，不替换系统输入通道。
class DebugLogCollector {
  DebugLogCollector({required this.settings, required this.queue});

  final DebugLogSettings settings;
  final DebugLogQueue queue;

  bool _attached = false;
  String _currentRoute = '';
  String _lastInputSignature = '';
  DateTime? _lastInputAt;
  _InputBinding? _inputBinding;
  _LifecycleObserver? _lifecycleObserver;

  bool get attached => _attached;
  String get currentRoute => _currentRoute;

  void start() {
    if (_attached || !settings.enabled) return;
    _attached = true;
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointerEvent);
    HardwareKeyboard.instance.addHandler(_onKeyEvent);
    FocusManager.instance.addListener(_onFocusChanged);
    _lifecycleObserver = _LifecycleObserver(this);
    WidgetsBinding.instance.addObserver(_lifecycleObserver!);
    _onFocusChanged();
    emit(category: 'app', message: '调试日志采集已开启', level: DebugLogLevel.info);
  }

  void stop() {
    if (!_attached) return;
    _attached = false;
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointerEvent);
    HardwareKeyboard.instance.removeHandler(_onKeyEvent);
    FocusManager.instance.removeListener(_onFocusChanged);
    if (_lifecycleObserver != null) {
      WidgetsBinding.instance.removeObserver(_lifecycleObserver!);
      _lifecycleObserver = null;
    }
    _inputBinding?.dispose();
    _inputBinding = null;
    emit(category: 'app', message: '调试日志采集已关闭', level: DebugLogLevel.info);
  }

  void setRoute(String route, {String? previous}) {
    if (!_attached || route.isEmpty || route == _currentRoute) return;
    _currentRoute = route;
    emit(
      category: 'navigation',
      message: previous == null || previous.isEmpty
          ? '进入 $route'
          : '$previous → $route',
      extra: <String, Object?>{'route': route, 'from': ?previous},
    );
  }

  void emit({
    required String category,
    required String message,
    DebugLogLevel level = DebugLogLevel.info,
    String? module,
    int? durationMs,
    Object? error,
    StackTrace? stackTrace,
    Map<String, Object?> extra = const <String, Object?>{},
  }) {
    if (!_attached && category != 'app') return;
    try {
      queue.add(
        DebugLogEvent(
          timestamp: DateTime.now(),
          level: level,
          category: category,
          message: DebugLogRedactor.message(message),
          page: _currentRoute,
          module: module,
          durationMs: durationMs,
          error: error == null ? null : DebugLogRedactor.text(error),
          stack: DebugLogRedactor.stack(stackTrace),
          extra: DebugLogRedactor.jsonSafeMap(extra),
        ),
      );
    } catch (_) {
      // 日志绝不能影响业务。
    }
  }

  void _onPointerEvent(PointerEvent event) {
    if (!_attached || event is! PointerDownEvent) return;
    // 每次点击最多做一次命中遍历；只读取已有渲染树，不建立语义树。
    final label = _describePointer(event.position, event.viewId);
    emit(
      category: 'click',
      message: label.isEmpty
          ? '指针按下 (${event.position.dx.round()}, ${event.position.dy.round()})'
          : '点击 $label',
      extra: <String, Object?>{
        'x': event.position.dx.round(),
        'y': event.position.dy.round(),
        'view_id': event.viewId,
        if (label.isNotEmpty) 'target': label,
      },
    );
  }

  String _describePointer(Offset position, int viewId) {
    try {
      final result = HitTestResult();
      RendererBinding.instance.hitTestInView(result, position, viewId);
      final labels = <String>{};
      for (final entry in result.path) {
        final target = entry.target;
        if (target is RenderSemanticsAnnotations) {
          final properties = target.properties;
          final semanticLabel = [
            properties.tooltip,
            properties.label,
            properties.hint,
          ].whereType<String>().where((e) => e.trim().isNotEmpty).join(' / ');
          if (semanticLabel.isNotEmpty) {
            labels.add(DebugLogRedactor.text(semanticLabel, maxLength: 100));
          } else {
            final creator = target.debugCreator?.toString() ?? '';
            final clean = _cleanCreator(creator);
            if (clean.isNotEmpty) labels.add(clean);
          }
        } else if (target is RenderParagraph) {
          final text = target.text.toPlainText().trim();
          if (text.isNotEmpty) {
            labels.add(DebugLogRedactor.text(text, maxLength: 80));
          }
        }
        if (labels.length >= 3) break;
      }
      return labels.take(2).join(' / ');
    } catch (_) {
      return '';
    }
  }

  String _cleanCreator(String raw) {
    final match = RegExp(r'\(([^()]+)\)').firstMatch(raw);
    final value = (match?.group(1) ?? raw)
        .replaceAll(RegExp(r'#\w+'), '')
        .trim();
    if (value.isEmpty || value.length > 100) return '';
    return value;
  }

  void _onFocusChanged() {
    if (!_attached) return;
    final context = FocusManager.instance.primaryFocus?.context;
    if (context == null) {
      _inputBinding?.dispose();
      _inputBinding = null;
      return;
    }
    final state = context.findAncestorStateOfType<EditableTextState>();
    if (state == null) {
      _inputBinding?.dispose();
      _inputBinding = null;
      return;
    }
    if (identical(_inputBinding?.state, state)) return;
    _inputBinding?.dispose();
    _inputBinding = _InputBinding(state, this);
    _inputBinding!.attach();
    final field = _InputBinding.fieldName(state);
    emit(
      category: 'input',
      message: '输入框获得焦点: $field',
      extra: <String, Object?>{'field': field},
    );
  }

  void _onInputChanged(EditableTextState state) {
    if (!_attached) return;
    final now = DateTime.now();
    final value = state.textEditingValue.text;
    final signature = '${value.length}:${value.hashCode}';
    if (signature == _lastInputSignature &&
        _lastInputAt != null &&
        now.difference(_lastInputAt!) < const Duration(milliseconds: 400)) {
      return;
    }
    _lastInputSignature = signature;
    _lastInputAt = now;
    final field = _InputBinding.fieldName(state);
    final sensitive =
        state.widget.obscureText || DebugLogRedactor.isSensitiveKey(field);
    final longContent =
        value.length > 200 ||
        value.contains('\n') ||
        (state.widget.maxLines ?? 1) != 1;
    final displayValue = sensitive
        ? DebugLogRedactor.mask
        : longContent
        ? '<长文本，仅记录长度>'
        : DebugLogRedactor.text(value, key: field, maxLength: 200);
    emit(
      category: 'input',
      message: '输入 $field: $displayValue',
      extra: <String, Object?>{
        'field': field,
        'length': value.length,
        if (sensitive) 'value': DebugLogRedactor.mask,
      },
    );
  }

  bool _onKeyEvent(KeyEvent event) {
    if (!_attached || event is! KeyDownEvent) return false;
    if (event.logicalKey != LogicalKeyboardKey.enter &&
        event.logicalKey != LogicalKeyboardKey.numpadEnter) {
      return false;
    }
    final state = _inputBinding?.state;
    if (state == null || !state.mounted || !state.widget.focusNode.hasFocus) {
      return false;
    }
    final field = _InputBinding.fieldName(state);
    final sensitive =
        state.widget.obscureText || DebugLogRedactor.isSensitiveKey(field);
    emit(
      category: 'input',
      message: '提交输入框: $field${sensitive ? ' ***' : ''}',
      extra: <String, Object?>{
        'field': field,
        'submitted': true,
        if (sensitive) 'value': DebugLogRedactor.mask,
      },
    );
    // 只观察，不消费事件，回车仍由原输入框处理。
    return false;
  }

  void _onLifecycle(AppLifecycleState state) {
    emit(category: 'app', message: '应用生命周期 ${state.name}');
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached ||
        state == AppLifecycleState.hidden) {
      unawaited(queue.flush());
    }
  }
}

class _InputBinding {
  _InputBinding(this.state, this.collector);

  final EditableTextState state;
  final DebugLogCollector collector;
  bool _attached = false;

  void attach() {
    if (_attached) return;
    state.widget.controller.addListener(_onChanged);
    state.widget.focusNode.addListener(_onFocus);
    _attached = true;
  }

  void dispose() {
    if (!_attached) return;
    state.widget.controller.removeListener(_onChanged);
    state.widget.focusNode.removeListener(_onFocus);
    _attached = false;
  }

  void _onChanged() => collector._onInputChanged(state);

  void _onFocus() {
    if (!state.widget.focusNode.hasFocus) {
      collector.emit(
        category: 'input',
        message: '输入框失去焦点: ${fieldName(state)}',
        extra: <String, Object?>{'field': fieldName(state)},
      );
    }
  }

  static String fieldName(EditableTextState state) {
    final widget = state.widget;
    // EditableText 自身没有 decoration；从父级 TextField 的 widget 取标签。
    final element = state.context;
    TextField? textField;
    CupertinoTextField? cupertino;
    try {
      textField = element.findAncestorWidgetOfExactType<TextField>();
      cupertino = element.findAncestorWidgetOfExactType<CupertinoTextField>();
    } catch (_) {}
    final decoration = textField?.decoration;
    final label =
        decoration?.labelText ??
        decoration?.hintText ??
        decoration?.helperText ??
        cupertino?.placeholder ??
        widget.key?.toString() ??
        '未命名输入框';
    return DebugLogRedactor.text(label, maxLength: 100);
  }
}

class _LifecycleObserver with WidgetsBindingObserver {
  _LifecycleObserver(this.collector);
  final DebugLogCollector collector;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    collector._onLifecycle(state);
  }
}
