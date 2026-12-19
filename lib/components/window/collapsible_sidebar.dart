import 'dart:io';

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:get/get.dart';

import 'package:slime_works/components/buttons/stroke_icon_button.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/icons/stroke_zone.dart';
import 'package:slime_works/components/node/sidebar_node_selector.dart';
import 'package:slime_works/components/window/mobile_navigation.dart';
import 'package:slime_works/components/window/screen_top_bar.dart';
import 'package:slime_works/components/window/window_drag_region.dart';
import 'package:slime_works/components/window/sidebar_resize_handle.dart';
import 'package:slime_works/components/window/window_backdrop.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/routes/app_routes.dart';
import 'package:slime_works/core/provider/screen_provider.dart';
import 'package:slime_works/core/routes/role_manager.dart';
import 'package:slime_works/core/services/app_info_service.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_pill_tab_bar.dart';
import 'package:slime_works/core/widgets/tree_connector.dart';

part 'sidebar_models.dart';
part 'sidebar_widget.dart';
part 'sidebar_components.dart';
part 'sidebar_menu_items.dart';
part 'sidebar_business_menu.dart';

/// 子项行高：`TreeConnector` 要按它算每枝的中心线，必须是确定值
double get _kChildRowHeight => AppTheme.metrics.kSpace40;

/// 侧栏导航图标的尺寸：收起态和展开态必须同一档
///
/// 展开态走 `AppTheme.metrics.fontSize18`，收起态原先写 `scaleW(22)`，两族在
/// 字号比例 1 时相差 25%：窗口越大这个绝对差值越扎眼，4K 下图标条那一列就是
/// 靠这一档撑肥的。这里取 `scaleW(18)`——数值和 `fontSize18` 对齐（字号族的
/// 阻尼系数 1.056 对宽度族 1.08，差约 2%，肉眼看不出），但坚持吃宽度族：
/// 图标条只有 75 设计像素宽，一旦吃用户在设置里调的字号比例，栏宽不动而图标
/// 独长，比例拉到 2 就把那一行顶破。
double get _kSidebarIconSize => scaleW(18);

/// 子项图标尺寸：展开态和收起态同一档，都比顶层项小一号
///
/// 收起态原先和顶层项一样吃 `scaleW(22)`，父子在这一列里读不出层级；
/// 而且子项比顶层项多套了一层 kSpace12 内衬，22 那档几乎贴边。
double get _kSidebarChildIconSize => scaleW(16);

/// 侧栏行图标的描边时长
///
/// 缺省的 `AppMotion.slow` 压在侧栏这一列小图标上一闪而过，笔顺根本走不完一遍，
/// hover 那一下读起来像抖了一下而不是"这行被指到了"。提到 emphasis 档才看得清。
const Duration _kRowStrokeDuration = AppMotion.emphasis;

