import 'package:slime_works/core/widgets/app_dropdown.dart';
import 'package:slime_works/core/feedback/app_feedback.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:material_ui/material_ui.dart';
import 'dart:convert';
import 'package:slime_works/components/window/screen_chrome.dart';
import 'package:slime_works/core/provider/screen_chrome.dart';
import 'package:slime_rust/rust/api/http_bridge.dart';
import 'package:slime_works/core/utils/logger.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/widgets/app_text_field.dart';
const Loggers _logger = Loggers(name: 'HTTP桥测试');


/// HTTP Bridge 测试页面 - 类似 Postman
class HttpBridgeTestPage extends StatefulWidget {
  const HttpBridgeTestPage({super.key});

  @override
  State<HttpBridgeTestPage> createState() => _HttpBridgeTestPageState();
}

class _HttpBridgeTestPageState extends State<HttpBridgeTestPage> {
  final _moduleController = TextEditingController(text: 'novel_reader');
  final _functionController = TextEditingController(text: 'get_all_novels');
  final _paramsController = TextEditingController(text: '{}');

  String _response = '';
  bool _isLoading = false;
  int? _responseTime;
  String? _errorMessage;

  void _showSnack(String message, {bool error = false}) {
    if (!mounted) return;
    if (error) {
      AppFeedback.error(message);
    } else {
      AppFeedback.info(message);
    }
  }

  // 已注册的接口列表（从后端获取）
  List<String> _registeredModules = ['novel_reader'];
  List<String> _registeredFunctions = [
    'get_all_novels',
    'get_novel_content',
    'get_chapter_content',
    'search_in_novel',
    'add_novel',
  ];

  @override
  void initState() {
    super.initState();
    _initHttpBridge();
  }

  /// 初始化HTTP Bridge
  Future<void> _initHttpBridge() async {
    try {
      // 初始化HTTP Bridge（注册所有接口）
      final success = initHttpBridge();
      if (success) {
        _logger.info('HTTP Bridge initialized successfully');
      }
    } catch (e) {
      _logger.error('Failed to initialize HTTP Bridge: $e');
    }
    _loadRegisteredHandlers();
  }

  /// 加载已注册的接口列表
  Future<void> _loadRegisteredHandlers() async {
    try {
      final handlers = getRegisteredHandlers();

      // 提取模块名和函数名
      final modules = <String>{};
      final functions = <String>{};

      for (final handler in handlers) {
        modules.add(handler.$1);
        functions.add(handler.$2);
      }

      setState(() {
        _registeredModules = modules.toList();
        _registeredFunctions = functions.toList();
      });

      _logger.info('Loaded ${handlers.length} registered handlers');
    } catch (e) {
      _logger.error('Failed to load registered handlers: $e');
    }
  }

  @override
  void dispose() {
    _moduleController.dispose();
    _functionController.dispose();
    _paramsController.dispose();
    super.dispose();
  }

  Future<void> _sendRequest() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _response = '';
      _responseTime = null;
    });

    final stopwatch = Stopwatch()..start();

    try {
      // 验证 JSON 格式
      final paramText = _paramsController.text.trim();
      if (paramText.isEmpty) {
        throw const FormatException('参数不能为空');
      }
      // 预先验证 JSON 格式是否合法
      json.decode(paramText);

      // 调用真实的HTTP Bridge API
      final resultJson = callHandler(
        module: _moduleController.text,
        function: _functionController.text,
        params: paramText,
      );

      stopwatch.stop();
      _responseTime = stopwatch.elapsedMilliseconds;

      // 解析结果
      final result = json.decode(resultJson);

      setState(() {
        _response = const JsonEncoder.withIndent('  ').convert(result);
        _isLoading = false;
      });
    } catch (e) {
      stopwatch.stop();
      setState(() {
        _errorMessage = e.toString();
        _isLoading = false;
        _responseTime = stopwatch.elapsedMilliseconds;
      });
    }
  }

  /// 根据函数更新参数模板
  void _updateParamsTemplate(String function) {
    String template = '{}';
    switch (function) {
      case 'get_all_novels':
        template = '{}';
        break;
      case 'get_novel_content':
        template = '{\n  "file_path": "path/to/novel.txt"\n}';
        break;
      case 'get_chapter_content':
        template = '{\n  "file_path": "path/to/novel.txt",\n  "chapter_index": 0\n}';
        break;
      case 'search_in_novel':
        template = '{\n  "file_path": "path/to/novel.txt",\n  "keyword": "搜索关键词"\n}';
        break;
      case 'add_novel':
        template = '{\n  "file_path": "path/to/novel.txt"\n}';
        break;
    }
    _paramsController.text = template;
  }

  void _clearResponse() {
    setState(() {
      _response = '';
      _errorMessage = null;
      _responseTime = null;
    });
  }

  void _formatJson() {
    try {
      final paramText = _paramsController.text.trim();
      if (paramText.isEmpty) {
        _showSnack('JSON 内容为空');
        return;
      }
      final params = json.decode(paramText);
      _paramsController.text = const JsonEncoder.withIndent('  ').convert(params);
    } catch (e) {
      _showSnack('JSON 格式无效: $e', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isNarrow = MediaQuery.of(context).size.width < 800;

    return ScreenChrome(
      data: ScreenChromeData(
        title: 'HTTP Bridge 测试工具',
        actions: [
          IconButton(
            icon: DrawIcon(StrokeIcons.helpOutline),
            tooltip: '帮助',
            onPressed: () => _showHelp(),
          ),
        ],
      ),
      child: Scaffold(body: isNarrow ? _buildNarrowLayout() : _buildWideLayout()),
    );
  }

  Widget _buildWideLayout() {
    return Row(
      children: [
        // 左侧：请求配置
        Expanded(flex: 1, child: _buildRequestPanel()),

        VerticalDivider(width: AppTheme.metrics.kSpace1),

        // 右侧：响应显示
        Expanded(flex: 1, child: _buildResponsePanel()),
      ],
    );
  }

  Widget _buildNarrowLayout() {
    return Column(
      children: [
        Expanded(
          child: SingleChildScrollView(
            child: Column(
              children: [
                _buildRequestPanel(),
                Divider(height: AppTheme.metrics.kSpace1),
                _buildResponsePanel(),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildRequestPanel() {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Container(
      padding: EdgeInsets.all(m.kSpace16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('请求配置', style: AppTextStyles.sectionTitle(context)),
          SizedBox(height: m.kSpace24),

          // 模块名（下拉选择）
          AppDropdownFormField<String>(
            initialValue: _moduleController.text,
            decoration: const InputDecoration(
              labelText: '模块名称',
              border: OutlineInputBorder(),
              prefixIcon: DrawIcon(StrokeIcons.category),
            ),
            items: _registeredModules.map((module) {
              return DropdownMenuItem(value: module, child: Text(module));
            }).toList(),
            onChanged: (value) {
              if (value != null) {
                _moduleController.text = value;
              }
            },
          ),
          SizedBox(height: m.kSpace16),

          // 函数名（下拉选择+编辑）
          Row(
            children: [
              Expanded(
                child: AppDropdownFormField<String>(
                  initialValue: _registeredFunctions.contains(_functionController.text)
                      ? _functionController.text
                      : null,
                  decoration: const InputDecoration(
                    labelText: '函数名称',
                    border: OutlineInputBorder(),
                    prefixIcon: DrawIcon(StrokeIcons.functions),
                  ),
                  items: _registeredFunctions.map((func) {
                    return DropdownMenuItem(value: func, child: Text(func));
                  }).toList(),
                  onChanged: (value) {
                    if (value != null) {
                      setState(() {
                        _functionController.text = value;
                        _updateParamsTemplate(value);
                      });
                    }
                  },
                ),
              ),
            ],
          ),
          SizedBox(height: m.kSpace16),

          // 参数 (JSON)
          Row(
            children: [
              Expanded(
                child: Text(
                  '参数 (JSON)',
                  style: AppTextStyles.role(
                    context,
                    fontSize: m.fontSize14,
                    weight: FontWeight.w500,
                    color: s.textPrimary,
                  ),
                ),
              ),
              TextButton.icon(
                onPressed: _formatJson,
                icon: DrawIcon(StrokeIcons.autoFixHigh, size: m.iconSize18),
                label: const Text('格式化'),
              ),
            ],
          ),
          SizedBox(height: m.kSpace8),
          Container(
            height: scaleW(300),
            decoration: BoxDecoration(
              border: Border.all(color: s.border),
              borderRadius: m.radius4,
            ),
            child: AppTextField(
              controller: _paramsController,
              maxLines: null,
              expands: true,
              textAlignVertical: TextAlignVertical.top,
              style: AppTextStyles.mono(context, size: m.fontSize13),
              decoration: InputDecoration(
                hintText: '输入 JSON 格式的参数',
                border: InputBorder.none,
                contentPadding: EdgeInsets.all(m.kSpace12),
              ),
            ),
          ),
          SizedBox(height: m.kSpace24),

          // 发送按钮
          ElevatedButton.icon(
            onPressed: _isLoading ? null : _sendRequest,
            icon: _isLoading
                ? SizedBox(
                    width: m.kSpace16,
                    height: m.kSpace16,
                    child: CircularProgressIndicator(strokeWidth: AppTheme.metrics.strokeRegular),
                  )
                : DrawIcon(StrokeIcons.send),
            label: Text(_isLoading ? '发送中...' : '发送请求'),
            style: ElevatedButton.styleFrom(
              padding: EdgeInsets.symmetric(vertical: m.kSpace16),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildResponsePanel() {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Container(
      padding: EdgeInsets.all(m.kSpace16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text('响应结果', style: AppTextStyles.sectionTitle(context))),
              if (_response.isNotEmpty || _errorMessage != null)
                IconButton(icon: DrawIcon(StrokeIcons.clear), tooltip: '清除', onPressed: _clearResponse),
            ],
          ),
          SizedBox(height: m.kSpace16),

          // 响应时间
          if (_responseTime != null)
            Container(
              padding: EdgeInsets.all(m.kSpace12),
              decoration: BoxDecoration(
                color: s.accentContainer,
                borderRadius: m.radius8,
              ),
              child: Row(
                children: [
                  DrawIcon(StrokeIcons.timer, size: m.iconSize16),
                  SizedBox(width: m.kSpace8),
                  Text('响应时间: $_responseTime ms', style: AppTextStyles.rowTitle(context)),
                ],
              ),
            ),
          SizedBox(height: m.kSpace16),

          // 错误消息
          if (_errorMessage != null)
            Container(
              padding: EdgeInsets.all(m.kSpace16),
              decoration: BoxDecoration(
                color: s.danger.container,
                border: Border.all(color: s.danger.containerBorder),
                borderRadius: m.radius8,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      DrawIcon(StrokeIcons.error, color: s.danger.color),
                      SizedBox(width: m.kSpace8),
                      Text(
                        '错误',
                        style: AppTextStyles.role(
                          context,
                          fontSize: m.fontSize13,
                          weight: FontWeight.w600,
                          color: s.danger.onContainer,
                        ),
                      ),
                    ],
                  ),
                  SizedBox(height: m.kSpace8),
                  SelectableText(
                    _errorMessage!,
                    style: AppTextStyles.mono(context, size: m.fontSize11),
                  ),
                ],
              ),
            ),

          // 响应内容
          if (_response.isNotEmpty)
            Expanded(
              child: Container(
                padding: EdgeInsets.all(m.kSpace12),
                decoration: BoxDecoration(
                  color: s.surface,
                  border: Border.all(color: s.border),
                  borderRadius: m.radius8,
                ),
                child: SingleChildScrollView(
                  child: SelectableText(
                    _response,
                    style: AppTextStyles.mono(context, size: m.fontSize13),
                  ),
                ),
              ),
            ),

          // 空状态
          if (_response.isEmpty && _errorMessage == null)
            Expanded(
              child: Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    DrawIcon(StrokeIcons.http, size: m.iconSize64, color: s.textTertiary),
                    SizedBox(height: m.kSpace16),
                    Text(
                      '发送请求后，响应将显示在这里',
                      style: AppTextStyles.role(
                        context,
                        fontSize: m.fontSize13,
                        color: s.textTertiary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  void _showHelp() {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('使用说明'),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '这个工具用于测试 HTTP Bridge 模块的请求和响应。\n',
                style: AppTextStyles.cardTitle(context),
              ),
              const Text('1. 模块名称: 从下拉列表选择已注册的模块'),
              SizedBox(height: m.kSpace8),
              const Text('2. 函数名称: 从下拉列表选择已注册的函数'),
              SizedBox(height: m.kSpace8),
              const Text('3. 参数: 以 JSON 格式输入函数参数（会自动填充模板）'),
              SizedBox(height: m.kSpace8),
              const Text('4. 点击"发送请求"按钮'),
              SizedBox(height: m.kSpace16),
              Text('已注册的接口:', style: AppTextStyles.cardTitle(context)),
              SizedBox(height: m.kSpace8),
              Container(
                padding: EdgeInsets.all(m.kSpace8),
                decoration: BoxDecoration(
                  color: s.surfaceSunken,
                  borderRadius: m.radius4,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (var module in _registeredModules)
                      Padding(
                        padding: EdgeInsets.symmetric(vertical: m.kSpace4),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('模块: $module', style: AppTextStyles.cardTitle(context)),
                            for (var func in _registeredFunctions)
                              Padding(
                                padding: EdgeInsets.only(left: m.kSpace16, top: m.kSpace2),
                                child: Text(
                                  '- $func',
                                  style: AppTextStyles.mono(context, size: m.fontSize11),
                                ),
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('关闭')),
        ],
      ),
    );
  }
}
