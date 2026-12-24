# 共享组件规范

> 本文件展开根目录 `DESIGN.md` 中的组件体系。组件代码 API 以当前源码为准；文档中的待上收标记需要重新核验。

---

## 9. 共享组件库

新增 UI 前先在这里找，**找不到再考虑加**——右列是收敛前的重复实现数量。

| 组件 | 位置 | 消灭的重复 |
|---|---|---|
| `AppCard(child, padding, onTap, elevated, selected, hoverable, borderRadius, borderColor, color)` | `app_card.dart` | 95 处手写 `BoxShadow`、三套卡片圆角 |
| `Hoverable` | `app_card.dart` | 各页自建 `MouseRegion + setState` |
| `StatCard(label, value, hint, icon, tone, onTap)` | `app_card.dart` | 6 种统计卡实现 |
| `AppDivider(indent, endIndent, spacing)` | `app_card.dart` | 各写各的 `Divider(height:1)` |
| `StatusChip(label, tone, icon, showDot, dense, onTap)` | `app_chips.dart` | 裸 `Colors.green/orange/red` 手写胶囊 |
| `TagChip(label, onTap, onRemoved, selected)` | `app_chips.dart` | 分类/作者标签的多套实现 |
| `CountBadge(count, tone, max)` | `app_chips.dart` | 未读数徽标 |
| `StatusDot(tone, size, pulsing)` | `app_chips.dart` | 在线/离线指示 |
| `KeyValueRow(label, value, valueColor, copyable)` | `app_chips.dart` | 详情面板的"标签: 值" |
| `ToolIconButton(icon, onPressed, tooltip, selected, size, color)` | `app_chips.dart` | 工具栏小按钮的尺寸/悬停态 |
| `EmptyState(title, description, icon, action, compact, padding)` | `empty_state.dart` | 10 份各写各的空状态 |
| `AppLoading` / `Scrim` / `SkeletonBox` | `empty_state.dart` | 写死的 `Colors.black.withValues(alpha:.3)` 遮罩 |
| `AppFeedback.success/error/warning/info` / `AppDialog` / `AppSheet` | `core/feedback/` | 39 个文件里 111 处手写 `showSnackBar`（时长、图标、颜色各写一套）+ 报错原文铺界面；旧 `AppToast` 已删除 |
| `SectionHeader` / `OverlineLabel` | `section_header.dart` | 约 12 份小节标题（仅设置模块就 7 份） |
| `ContentContainer` / `AppSplitView` | `page_container.dart` | 18 种不同 `maxWidth`、各页 `Row + SizedBox(魔数) + Expanded` |
| `GlassSurface` / `GlassAppBar` / `GlassFloat` / `GlassMenuItem` | `glass_surface.dart` / `glass_menu.dart` | 见 §7 |
| `GlassCard(child, padding, radius, glow, glowColor, onTap)` 🔧 | 待上收（现 `power_stats/components/power_stats_widgets.dart`） | 每页各写一遍"磨砂 + 高光 + 有色投影" |
| `MetricNumber(value, majorStyle, minorStyle, flashColor, prefix, suffix)` 🔧 | 待上收（现 `PsRollingNumber`） | 各页 `Text('$value')` 硬换值，数据刷新时整块重画 |
| `GradientBar(value, gradient, track, height)` 🔧 | 待上收（现 `PsGradientBar`） | 各写各的 `FractionallySizedBox + 单色` |
| `StaggerBlock(index, trigger, rise, fromScale, child)` 🔧 | 待上收（现 `PsStagger`） | 各页手写的 `Future.delayed(300 + i*80)`（[§5.3](motion.md) 点名的空窗写法） |
| `SectionLabel(text, color, trailing)` 🔧 | 待上收（现 `PsSectionLabel`） | 与既有 `SectionHeader` / `OverlineLabel` **合并成一族**，不要三套并立（§9.2） |
| `Pill(label, color, filled, leading, dense)` 🔧 | 待上收（现 `PsPill`） | 与 `StatusChip` 的分工见 §9.2 |
| `RangeTrack(ranges, selected, onChanged)` 🔧 | 待上收（现 `PsRangeTrack`） | 各页分段选择器（[§5.5](motion.md) 的 11）与时间范围条 |
| `ChartTooltip(label, valueText, note, color)` + `TooltipLayoutDelegate` 🔧 | 待上收（现 `power_stats_chart.dart`） | 各图表浮层各写各的定位，且都会撞 [§3.1](foundations.md) 的高度约束坑 |
| `Breadcrumb({entries})` / `BreadcrumbEntry(label, {onTap})` | `core/widgets/breadcrumb.dart` | 外壳顶栏层级位；宽度不够只折中间级、首尾不折（§6.3） |
| `TreeConnector({childCount, rowHeight, spacing, child})` | `core/widgets/tree_connector.dart` | 侧栏子项连接线，整族一层 `CustomPaint` 画完（§6.5） |
| `DrawIcon` / `StrokeZone` / `StrokeIconButton` | `components/icons/`、`components/buttons/` | 全站图标：`Icon(Icons.*)` 与 41 张自绘 svg 一起换掉（§9.1） |

`Tone` 枚举（`neutral/success/warning/danger/info/accent`）是组件侧的语义档位，
用 `resolveToneColor(s, tone)` 在一帧内解析成具体颜色。

### 9.1 图标：`DrawIcon` + 描边动画

全站图标只剩一种写法：`DrawIcon(StrokeIcons.x)`。**没有 `Icon`、没有 `SvgPicture.asset`、
没有 icon font**——唯一保留的 svg 是 `assets/image/svg/top_bar_logo.svg`（品牌标，不是图标）。

| 件 | 位置 | 职责 |
|---|---|---|
| `DrawIcon(icon, {size, color, weight, trigger, effect, duration, curve, controller, semanticLabel})` | `components/icons/draw_icon.dart` | 单个图标：按弧长顺序描出来，`size`/`color` 缺省跟 `IconTheme`，从 `Icon` 直接换过来外观不变 |
| `StrokeTrigger`（`auto/appear/press/hover/manual/none`） | 同上 | 什么时候播：见下表 |
| `StrokeEffect`（`draw/blur/flow`） | 同上 | 怎么播：描边 / 描+模糊收敛 / 画完接一段沿笔画流动的高光（"进行中"） |
| `StrokeController` + `StrokeTrigger.manual` | 同上 | 外部驱动进度：滚动进度、入场级联、录制时长 |
| `StrokeZone(child, {broadcastPress, broadcastHover, enabled})` | `components/icons/stroke_zone.dart` | 事件源：整行/整卡按下时，让**内部所有**图标一起重播 |
| `StrokeIconButton(icon, {onTap, size, color, hoverColor, scaleOnPress})` | `components/buttons/stroke_icon_button.dart` | 图标即按钮：悬停换色 + 按下缩放 + 自己就是事件源 |
| `StrokeIcons`（239 几何 + 338 别名） | `components/icons/stroke_icons.g.dart` | 构建期生成的常量，**勿手改** |
| 生成器 + 映射表 | `tool/stroke_icons/generate.dart`、`data/icon_map.json` | 换图标/加图标只改映射表再重跑 |
| `StrokeIcon.viewBox`（默认 24） | `components/icons/stroke_geometry.dart` | 非 Tabler 的自绘图形按资产自己的坐标系走，笔宽自动折算回 24 口径 |

**为什么是构建期常量而不是 icon font 或 svg 资产**：只有这一条路能做到"没引用的图标不进产物"。
icon font 整包进 `pubspec`，svg 目录整目录进 bundle；生成出来的 Dart 常量没被 import 的符号会被
tree-shake 掉，mac/windows/ios 三端同理。代价是多一个构建期步骤，换来的是产物里图标体积 = 用到的图标体积。

触发口径按"这个图标可不可点"收敛，不设第二套规则：

| 场景 | 写法 |
|---|---|
| 99% 的调用点 | 不写 `trigger`（= `auto`）：出现时播一次，按下再重播 |
| 密集列表 / 装饰性图标 | `StrokeTrigger.appear`，避免满屏乱闪 |
| 大容器里的图标（卡片、菜单行、侧栏行） | 容器包 `StrokeZone`，图标仍用默认 `auto` |
| 只读状态图标 | `StrokeTrigger.none` 或 `appear` |
| 换图标（展开/收起、播放/暂停、选中态） | 直接换 `icon`，`DrawIcon` 自己走"旧的擦回去 + 新的描出来" |
| 悬停才浮现的符号（macOS 窗口灯） | `manual` + 外层一个 `AnimationController` 写 `StrokeController.progress`：进场描出、离场擦回 |
| 笔画数远超一枚图标的整幅标记（侧栏品牌标记 45 笔） | `appear` + `duration: AppMotion.entrance`：只在自己挂载那一下描，不吃容器脉冲 |

动效叠加的上限：**一个转场里只允许一个主角**。`StateTransitionAnimation` 已经有位移 + 模糊 +
淡入三层，里面的图标就固定 `StrokeTrigger.none`，再描一遍会糊成一团。

半透明直接传就行：`_StrokePainter` 会把 `color.a` 整枚提到一层 `saveLayer` 上，笔画自己按不透明色画。
调用点**不要**再为"淡化"去拆每条笔画的 alpha——一枚图标是几条分离轮廓各画各的，交叉处会把 alpha 乘两遍，
读起来像图标自己叠出第二层颜色（`close`、图片上压斜杠这类最明显）。守这条的 test：
`半透明上色 自交叉处不叠色`。


---

### 9.2 v2 的组件分工（谁顶掉谁）与数据面约定

**卡片两族（2026-10-14 起按材质分档，不再是"一个实色族"）**：
`GlassSurface` 是**真磨砂**，只留给 Hero 级面板与浮层（同屏 ≤8 的那笔预算）；
`AppCard` 是**假玻璃**（`glassDecoration` 配方 + 顶缘高光，无 `BackdropFilter`），
它是全站数据卡的默认材质；需要实色的密度面**继续用 `AppCard`，显式传 `color: s.surface`**
（列表行卡、玻璃卡内嵌的分组块、设置页密集条目）。页面里已经自己写 `Container(decoration:)`
的卡不必换成 `AppCard`，只把 decoration 换成 `AppCard.glassDecoration(context)` 即可。
判据还是 §7.1 的密度：同屏可见元素多过 ~20 就往实色档走。两族共用
`radiusCard(24)` / `radiusPanel(26)` 两档圆角，**不要一页里厚薄混排**。

**小节标题合并成一族**：`SectionLabel`（带字距的 overline，[§4](foundations.md) `overline` 档）与
`SectionHeader`（带操作区/副标题的区块头）各管一档，`OverlineLabel` 收进 `SectionLabel`。
现在三套并立是 §9 右列那串"约 12 份小节标题"还没清完的直接原因。

**徽标两族**：`StatusChip` 报**状态**（成功/警告/危险/信息，走 [§2.5](foundations.md) 五档语义）；
`Pill` 报**身份与方向**（涨/跌、计数、LIVE、被越过的档位，走 §2.9.2 方向档）。
两族都有 `filled`（实心底 + 恒白字，字色走 `s.onStatusBadge`）与水洗底（走 [§2.5](foundations.md) 的浓度档）两种；
**实心与半透明配对不同，别混**——这是历史上白字白底类缺陷的源头。

**数据面四条约定**（电量统计页验收时定下，全站时序类页面照此办）：

1. **时序图必须有跟随指针的浮层**，用 `ChartTooltip` + 不受高度约束的定位委托（[§3.1](foundations.md)）。
2. **浮层时间标签必须补齐到"哪天 + 周几 + 几点"**：后端只给短标签
   （`%H:%M` 或 `%m-%d`，见 `rust/power_stats/src/aggregator.rs::range_config`），
   前端拿桶上的 `timestamp`（**秒**）补成 `MM-dd 周X HH:mm`（时刻型把日期顶在前面）或
   `MM-dd 周X`（日期型往后挂）。时间戳为 0（桩数据）时**原样返回短标签**，不许编一个 1970 出来。
   现成实现：`psTooltipLabel()`，上收时改名 `formatBucketLabel()` 放进 `core/widgets/`。
3. **零值段不画**：整点级数据里"没用就是 0.00"是噪声，画出来会把有效柱压成一排矮桩；
   过滤发生在**绘图层**，不进统计口径（均值/峰值仍按原始桶算）。
4. **刷新只动新增的那一段**（[§5.5](motion.md) 的 22），换范围整带重播一次（[§5.5](motion.md) 的 23）。
   数值补间用 `MetricNumber`，值不变一律不起钟。

---
