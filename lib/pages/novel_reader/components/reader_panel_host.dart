import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/pages/novel_reader/components/reader_chrome.dart';

enum ReaderPanelKind { catalog, notes, settings, more, search }

class ReaderPanelHost extends StatefulWidget {
  const ReaderPanelHost({
    required this.panelKey,
    required this.paperColor,
    required this.builders,
    this.onOpenChanged,
  }) : super(key: panelKey);

  final GlobalKey<ReaderPanelHostState> panelKey;
  final Color paperColor;
  final Map<ReaderPanelKind, WidgetBuilder> builders;
  final ValueChanged<bool>? onOpenChanged;

  @override
  State<ReaderPanelHost> createState() => ReaderPanelHostState();
}

class ReaderPanelHostState extends State<ReaderPanelHost> {
  ReaderPanelKind? _panel;

  bool get isOpen => _panel != null;

  void open(ReaderPanelKind panel) {
    if (!mounted) return;
    setState(() => _panel = _panel == panel ? null : panel);
    widget.onOpenChanged?.call(isOpen);
  }

  void show(ReaderPanelKind panel) {
    if (!mounted) return;
    setState(() => _panel = panel);
    widget.onOpenChanged?.call(isOpen);
  }

  void close() {
    if (mounted && _panel != null) {
      setState(() => _panel = null);
      widget.onOpenChanged?.call(false);
    }
  }

  void _select(ReaderPanelKind panel) {
    if (_panel == panel) {
      close();
    } else {
      show(panel);
    }
  }

  int get _selectedIndex => switch (_panel) {
    ReaderPanelKind.catalog => 0,
    ReaderPanelKind.notes => 1,
    ReaderPanelKind.settings => 2,
    _ => -1,
  };

  @override
  Widget build(BuildContext context) {
    final panel = _panel;
    if (panel == null) return const SizedBox.shrink();
    final semantic = AppSemantic.of(context);
    final bottomBarHeight = scaleW(60) + MediaQuery.paddingOf(context).bottom;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) close();
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: close,
              // 搜索浮层是从正文直接铺开的整页，底板用纸张本身而不是半透明遮罩，
              // 否则正文会从上面透出来，看起来像毛玻璃弹窗。
              child: ColoredBox(
                color: panel == ReaderPanelKind.search
                    ? widget.paperColor
                    : semantic.scrim.withValues(alpha: 0.35),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            bottom: bottomBarHeight,
            child: SafeArea(
              bottom: false,
              child: Align(
                alignment: Alignment.bottomCenter,
                child:
                    panel == ReaderPanelKind.catalog ||
                        panel == ReaderPanelKind.notes
                    ? SizedBox.expand(child: widget.builders[panel]!(context))
                    : widget.builders[panel]!(context),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: ReaderBottomBar(
              backgroundColor: widget.paperColor,
              selectedIndex: _selectedIndex,
              onCatalogPressed: () => _select(ReaderPanelKind.catalog),
              onNotesPressed: () => _select(ReaderPanelKind.notes),
              onSettingsPressed: () => _select(ReaderPanelKind.settings),
            ),
          ),
        ],
      ),
    );
  }
}
