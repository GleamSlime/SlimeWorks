# 设计系统迁移状态

> **状态快照，待复核**：本节来自原始 DESIGN.md，包含大量截至 2026-10-14 的目录、代码行、数量和测试状态。迁移脚本不会假设这些信息仍然准确。更新任务状态前，必须对照当前仓库重新检查代码、测试和 CI 结果，并补充核验日期。
>
> 本文件是执行台账，不是设计规则的定义来源；设计原则以仓库根目录 `DESIGN.md` 为准。

---
## 13. 迁移进度与已知缺口

### 已完成

- 语义色层 + token 地基（`app_semantics.dart` / `app_colors.dart` / `ThemeMetrics` / `AppTextStyles` / `AppMotion`）
- macOS 原生窗口透出与磨砂
- 悬停状态层地基（水洗方向 + `Hoverable` 画层顺序 + 骨架屏 lerp）
- 菜单与浮层精修（`GlassMenuItem`、透明度档位）
- 音乐播放器整模块接入语义层（9 个文件），顺带修掉两处"界面在骗人"的功能缺陷
- **设计语言换底**：中性灰阶表面 + 反相墨主色 + Inter 字族 + 圆角整体收小
- **默认强调色的运行时 bug**：`buildCustom*` 会用旧品牌紫覆盖 `semantic.accent`，
  导致换底在真机上完全不生效；现由 `kFollowThemeAccent` 哨兵 + 短路解决
- **组件主题丢字族的 bug**：20 处 `textStyle` 整条替换处已补 `_font()`
- 外壳样板：侧栏（画布底 + 发丝右缘 + 选中白卡 + 墨色指示条）、仪表盘（实色卡片）、
  共享组件主题；侧栏收起态 9 条布局回归 + 明暗出图
- **全站图标收敛**（[§9.1](components.md)）：`Icon(Icons.*)` 与 `assets/image/svg` 的 41 张自绘图标全部换成
  构建期生成的 `DrawIcon(StrokeIcons.*)` + 描边动画，122 个调用点一遍过；只保留品牌标
  `top_bar_logo.svg`。产物里"没引用的图标不进包"（mac/windows/ios 三端同理）
- **动效实验室**（[§12](labs.md)）：50 格参考案例全部落地，一格一个组件、零全局主题耦合，
  150 张 golden（每格静止/途中/终态）可复现；途中帧哈希比对证明 50 格**全部**在动

- **媒体层 chrome 整族收编**（[§2.7](foundations.md)）：封面卡/看图器/播放器/朗读页/漫画阅读器的
  `Colors.white*`·`Colors.black*`·`Color(0x…)` 遮罩全部落进 `AppMediaChrome`（经 `s.` 暴露），
  并补齐"底恒白则字恒深"的配对（改名框、白实心按钮、白色磨砂工具条）；日志控制台整块
  换 `s.terminal`（`AppTerminalPalette`），两处阅读器纸张底色换 `AppReaderPaper` 单一出处。
- **动效档位补齐**（[§5.2](motion.md)）：循环动画（`beat/pulse/ambient/spin`）与浮层驻留（`dwell/dwellLong`）
  从过渡档位里分出来——它们不是 A→B 的时长，以前一律拿 `base/slow` 顶，常驻呼吸就抖得发慌。
- **描边宽度成阶梯**（[§3.3](foundations.md)）：`strokeUltraThin/Hairline/Thin/Regular/Emphasis/Bold` 六档固定值、
  不吃 `scaleW`；主题自身的 11 处发丝线已从 `scaleW(1)` 换成 `m.strokeHairline`。
  这一族**全部四个入口**（`Border.all`/`BorderSide`/`Divider(thickness:)`/`Paint..strokeWidth`
  与 `CircularProgressIndicator(strokeWidth:)`）已整体落到档上：生产代码里剩下的数值描边
  只有图表几何两处（仪表盘环 6、十字线 0.8，[§2.6](foundations.md) 口径），约 60 处 `scaleW(1)/(2)` 边框已改掉
  （**副作用**：边框不再随窗口缩放变粗，高分屏上是有意为之）。
- **曲线全归 AppMotion**（[§5.3](motion.md)）：`Curves.*` 在生产代码归零，映射一条不加新档
  （`easeOutCubic/easeOut→decelerate`、`easeIn*/reverseCurve→accelerate`、
  `easeInOut*→standard`、`easeOutBack/elasticOut→springCurve`）。
  多次过冲那两处（gooey 下拉的 `elasticOut`、传输气泡的 `easeOutBack`）按 [§5.1](motion.md) 换成弹簧近似档。
- **磨砂 sigma 全归 AppGlass**（[§5.4](motion.md)）：12 处裸 sigma（6/8/10/12/20/30）收进现有档，
  并补了下界两档 `blurTrace 3` / `blurFeather 8` 给封面卡浮层；漫画阅读器两条
  `scaleW(18)` 磨砂换成 `blurMedium`（描边/磨砂不吃 `scaleW` 的同一理由）。
- **驻留与循环补齐调用点**（[§5.2](motion.md)）：SnackBar 默认值、导入状态自动清除、节点面板自收、
  局域网扫描雷达那类改走 `dwell/dwellLong/dwellNotice/ambient`；
  同时把"不是动效的时长"（超时/轮询/防抖/seek/idle 计时）划出档位之外并写明判据。
- **两处白字白底类缺陷**：标签色板的勾（`#F6BD16` 这类亮黄上恒白看不见）改按底色亮度取
  `s.onMediaInk`/`s.onMedia`；关于页品牌标 tint 换 `s.onMedia`。
- **看图器进场缩放成档**：`AppMotion.scaleStage 0.93`（三处入口原本各写各的 0.93）。
- **等宽字族单一出处**：`AppTheme._monoFontFamily` + `_monoFontFamilyFallback`（Menlo → Consolas →
  DejaVu/Liberation → monospace），调用点只走 `AppTextStyles.mono(context, …)`。
- **v2 试验田整页验收**（`lib/pages/power_stats/`）：柔彩氛围底 + 玻璃卡 + 事件驱动动效
  在一页上跑通，11 条用例 + 13 张 golden（明/暗/宽/窄 + 三处悬停浮层 + 四个事件帧 +
  区间重播 + 尾巴动画 + **1.6 字阶无溢出回归**）。色板出处 `power_stats_theme.dart`，
  通用件出处 `power_stats/components/`——**这两处就是 [§2.9](foundations.md) 与 [§9](components.md) 上收前的唯一实体来源**。

### v2 全局化波次（本节是执行计划，不是历史）

**关键杠杆**：619 处 `AppSemantic.of(context)` 取色入口**不用逐页改**——换掉令牌值，它们自动跟着换
（口径：`grep -rn "AppSemantic\.of" lib --include='*.dart' | wc -l`，其中约 20 处就在 `core/theme/` 自己）。
所以每个波次只有两种动作：**W0 换值**（一次性、全局生效），**W1+ 换表面**（逐页：加氛围层接收、
卡片换 `GlassCard`、数据面接 [§9.2](components.md) 四条）。`lib/pages/**` 下共 56 个 `*_screen.dart` / `*_page.dart`，
扣掉豁免树（`backup` 1、`demo` 2、三页 lab 3）与死文件 1，**待铺 48 页 / 已完成 1 页（样板页）**。

| 波 | 范围 | 页量 | 出口判据 |
|---|---|---|---|
| **W0 地基** | 新建 `app_atmosphere.dart`（[§2.9](foundations.md) 全表上收）+ `AppSemantic` 换值 + `ThemeMetrics` 圆角三档升档（[§3](foundations.md)）+ 字重与 `w800` 收编（[§4](foundations.md)）+ `AppMotion` 补 `roll`/`scaleBlock` 两档（[§5.2](motion.md)/[§5.4](motion.md)）+ **[§9](components.md) 通用件上收** + **外壳收口氛围层**（§7.4）+ `PowerStatsPalette` 改为消费全局层 | — | 全仓 `dart analyze` 分域干净；样板页 11 条用例与 13 张 golden 全部重跑并**逐张看图**（令牌换值必然改基线）；`s.`/`a.` 双入口文档化 |
| **W1 门面** | `components/window/*`（侧栏/顶栏/把手/浮层）+ `dashboard_screen` + `theme_preview_screen`（新令牌可视化总览） | 1 + 外壳 | `shell_chrome_*` / `sidebar_*` / `dashboard_*` 出图重跑；外壳同屏 `BackdropFilter` ≤ 8 实测计数 |
| **W2 高密度业务** | `ledger`(9) / `manga`(8) / `game_library`(8) / `collection`(3) | 28 | 每模块明暗各一张 + 一条 1.6 字阶回归；列表族**保持实色**（§7.1），只有卡族换玻璃 |
| **W3 内容与播放** | `novel_library`(1) / `novel_reader`(1) / `music_player`(2) / `about`(1) | 5 | 阅读器纸张族（`AppReaderPaper`）与媒体 chrome（[§2.7](foundations.md)）**不受本次影响**，只换外壳与卡片 |
| **W4 工具与运维** | `tools` / `sentry_log` / `aliyun_ddns` / `lan_transfer`(2) / `ncm_decrypt` / `module_management` / `settings` / `websocket_test` / `http_bridge_test` / `capture_screen_page` | 11 | 日志控制台仍走 `s.terminal`（[§2.8](foundations.md)），别把终端格玻璃化 |
| **W5 清账** | 死文件 `lib/pages/novel_library_page.dart` 删除（**需用户确认**）+ §13 残余豁免复账 + 旧语言注释清理 | — | §10 全部 grep 口径复跑一遍归零或记账 |

每波结束跑 W0 的三件套：analyze 分域、golden 明暗重跑、玻璃预算与旧语言 grep 复账（§11 的命令口径）。
**不要跨波混做**：令牌值没定稿就逐页换玻璃，会得到"卡片有的厚有的薄、有的透有的实"的中间态。

> **2026-10-14 的实情：波次被打乱了，但只打乱了"换表面"这一半。**
> W0 的令牌/地基七项已全部落地（逐项状态见"未完成"表第一列），W2/W3/W4 的**卡片材质**没有逐波走，
> 而是用 §7.2 "卡片材质的落地口径"那三个杠杆（56 处 `glassDecoration` + `cardTheme` 换玻璃 +
> 外壳铺底）一次性铺满全站，所以 W1–W4 里"只有卡族换玻璃"这一条**已经整体过了**；
> W3 点名跳过的纸张族与媒体 chrome 也照旧没动。
> 剩下的不是材质而是**编排与验收**：W0 的"[§9](components.md) 通用件上收"只做了一半——试验页 `power_stats_widgets.dart`
> 里的 6 个 `Ps*` 组件（`PsGlassCard`/`PsRollingNumber`/`PsGradientBar`/`PsStagger`/`PsSectionLabel`/`PsPill`）
> 加图表浮层与刻度标签格式化还留在页面目录（口径：`grep -rn "^class Ps" lib/pages/power_stats`），
> W1 的浮层与把手玻璃化没复账，
> W1–W4 每波的"出图 + 1.6 字阶回归 + 帧时间"三件套**一张都还没重拍**（384 张明暗基线现在全红），
> W5 的死文件仍需用户确认才删。

### 未完成（按可见度排序）

| 缺口 | 现状 | 复测方式 |
|---|---|---|
| 📐 外壳 logo / 面包屑 / 子项连接线 | 代码与出图都已就位（§6.2/§6.3/§6.5：`sidebar_expanded_*` / `sidebar_tree_light` / `shell_topbar_*`）；剩连接线"自上而下描出 + 横枝 stagger"和面包屑末端换脸两组动效未做 | [§5.5](motion.md) 的 3、5，§6.5 |
| 🔧 弹簧档已有、调用点未接线 | `AppMotion.spring` / `springCurve` 已落地，全站 `AnimatedX` 仍挂 `Cubic` | [§5.3](motion.md)、[§5.5](motion.md) 的 1/3/7/10/11/12 |
| 🔧 DPI 档位偏少 | `_adaptiveScaleFactor()` 只四档、上限 1.14 | [§3.3](foundations.md) |
| 图标残留：`IconData` 形参的-helper | `Icon(Icons.*)` 直接渲染只剩 5 处（`node_directory_picker` 2、看图器三个 part 各 1），但**私有 helper 用 `IconData` 收参数、内部再 `Icon(icon)`** 的写法在看图器那组 `part` 里成窝（`_GlassIconButton` 收 4 个 `Icons.*_rounded`）。§13 早先记的"图标全部收敛"指的是渲染点，这一类是漏网的签名层 | `rg -o 'Icon\(Icons\.[a-zA-Z_]+' lib --no-heading \| wc -l`；再逐处查 `final IconData` 形参 |
| 历史取色的**残余豁免**（收编已到底，剩下的是记账） | 生产代码（排 `core/theme/`、`lib/gen/`、[§12.3](labs.md) 实验室与两张展示页）里：① 裸 hex **21 处**全部在命名常量族内——黑胶盘面 `_DiscMaterial` 10、搜索高亮 `_SearchHighlight` 4、小说卡 3、漫画条按钮 `_BarBtn` 3、音频舞台渐变 1；② 裸 `Colors.*`（非 `transparent`）**26 处**各有豁免理由——启动图 5（`runApp` 前禁 `AppTheme.metrics`）、强调色选择器的原始色板 12（这个面的职责就是摆色板）、按亮度反差挑勾字 2（`computeLuminance()`）、死文件 7、设备头像 HSL 派生 1；③ `LightColors.`/`DarkColors.` **12 行** = 色板 10 + `live_frost` 窗口底 1 + 死文件 1；④ `Colors.transparent` 82 处不是取色，是"这里没底"，不进这套账。`brandColor` 已 0 处 | `grep -rn "Color(0x[0-9A-Fa-f]\{8\})" lib --include='*.dart' \| grep -vE "core/theme/\|lib/gen/" \| grep -v ":[ ]*//"`；`grep -rn "Colors\.[a-z]" lib --include='*.dart' \| grep -v Colors.transparent \| grep -vE "core/theme/\|pages/(backup\|demo\|surface_lab\|motion_lab\|interaction_lab\|theme_preview_screen\|style_showcase_screen)"` |
| 死文件待清 | `lib/pages/novel_library_page.dart`（根级，10KB，路由实际指向 `pages/novel_library/novel_library_page.dart`，全仓零引用）带着 7 处裸 `Colors.*` + 1 处 `LightColors/DarkColors` 三元分支（另 2 处 `transparent`），收编时按"死代码"跳过 | `rg -n 'pages/novel_library_page' lib/ test/` 应为空 |
| 其余页面的**表面**已换，**编排**还没换 | 2026-10-14 把"换表面"做完了（口径见下一行）：卡片材质全站并进 v2，氛围底只由外壳画。剩下的不是材质而是 [§5.5](motion.md)/[§9.2](components.md) 那两类编排——绝大多数 `AnimatedX` 仍挂 `standard`、退场还在倒放同一条时间轴，以及图表/列表这四类数据面还没按 [§9.2](components.md) 的约定走 | 单页判据三件事实测：卡片是否吃 `AppCard.glassDecoration`（✅ 已过）、氛围层是否只由外壳画（✅ 已过）、[§9.2](components.md) 四条数据面约定（🔧 未过）。波次见 §13 v2 表 W1–W4 |
| **v2 地基已全部接线（2026-10-14 收口）** | ✅ ① `AppAtmosphere` 已建成独立 ThemeExtension（`core/theme/app_atmosphere.dart`：柔彩底 5 层 + 卡影 + 涨跌/冷暖档 + `glassHighlight`），`power_stats_theme.dart` 只剩转发 getter；✅ ② 柔彩档值已替换；✅ ③ 圆角五档已升（Control/Field 8→10、Card 10→16、Panel/Overlay 14→20）；✅ ④ `AppMotion` 已补 `roll` 720ms 与 `scaleBlock` 0.90；✅ ⑤ 17 处 `FontWeight.w800` 已收编到 `w700`；✅ ⑥ `s.accentOn` 取点的**实心底**已换 `s.accentSolid`——19 处取点 / 22 行（口径 `grep -rn "accentSolid" lib --include='*.dart' \| grep -v "core/theme/"`），另有 `s.accent` 的发光/描边类用法刻意留在亮档不动。剩下 33 行 `s.accentOn` 不用改：它们的前景压的底要么是已经转过的 `accentSolid`，要么是主题按钮（6 行 `foregroundColor:` 直接吃主题） | ②③④⑤ 的 golden 重拍量见 [§14](decisions/open-decisions.md) C4；⑥ 逐处判据见 [§14](decisions/open-decisions.md) C3 |
| **氛围层已收口到外壳** | `desktop_layout.dart` 的 `_ContentSurface` 是全站唯一铺底点（`AtmosphereBackdrop`，桌面 `layered: true` / 移动 `false`），`scaffoldBackgroundColor` 已改透明、样板页自己的 5 层渐变已撤。`backgroundLayers` 归零，`lib/pages` 里剩下的 10 处 `RadialGradient(` 全是**局部效果**（实验室 case、黑胶盘面、终端辉光、空态图标光环、电量刻度带），不是页面底 | `grep -rn "backgroundLayers" lib --include='*.dart'` 应为空；`grep -rn "AtmosphereBackdrop" lib --include='*.dart'` 应只命中外壳与注释 |
| **玻璃预算未实测** | 同屏 `BackdropFilter` ≤ 8 是按样板页（5 张卡）推的，没在 Windows / 低端机 / 大列表页验过帧时间 | W1 起每波首次出图时顺手记一次帧时间 |
| ~~Inter 缺 800 档~~ **资产已删** | `Inter` 四档已从仓库删除（实验室三页一并改系统字体），这条限制不再是资产缺失：`w800` 在系统字下同样拿不到实体字面、静默降 Bold。禁 `w800` 现在纯是 [§4](foundations.md) 的字重政策 | [§4](foundations.md)；仍禁止新增 `w800` |
| **暗色实心胶囊对比度不达标**（实测算出来的，不是猜的） | 白字压 `#7C9BFF` 只有 **2.63:1**（WCAG 需 4.5:1）；压 `#2F65DE` 是 5.2:1。所以暗色档"实心底 + 白字"必须换深一档蓝 | 令牌已落地：`AppSemantic.accentSolid`（暗 `#3B63D8`，5.3:1），主题里 Elevated/Filled 两档实心按钮已改吃它（`app_theme.dart` 的 `_elevatedButton`/`_filledButton`）。业务侧 19 处取点已转完（2026-10-14，口径见上一节"v2 地基已全部接线"⑥）。🔧 待走查：`sentry_log_filter_bar` 的辉光 `boxShadow` 仍吃亮档 `s.accent`——它是外发光不是承墨面，判定为"故意留亮"，需要人眼确认一次 |
| **顶缘高光只在 `AppCard` 上** | `AppCard.edgeHighlight`（§7.2 玻璃卡第 3 件）是 `Stack` 里的 `Positioned`，只有走 `AppCard` 的卡片带它；直接用 `AppCard.glassDecoration` 铺在自有容器上的 56 处没有顶缘高光，材质比样板薄一档。试过用更亮的上边 `BorderSide` 代替，圆角处会出现接缝断点，弃 | 口径 `grep -rn "edgeHighlight" lib --include='*.dart'` = 3 行（定义 + 调用 + 注释）。收口方案待定：给 `glassDecoration` 配一个 `glassStack(context, child:)` 便捷件，或把这 56 处逐点包进 `Stack` |
| **sentry 事件卡悬停不再"抬一档"** | 玻璃化时把手写的 `BoxShadow` 列表换成了 `a.cardShadow`，代价是**悬停态的投影变化**没了：原代码是 `s.elevation(_hovered ? card : raised)` + 一枚 `levelRole.color.withAlpha(15)`、blur 16~20 的外发光。按级别的**描边**用 `borderColor:` 保住了（`sentry_log_list.dart` 的 `_hovered ? widget.levelRole.containerBorder : null`），丢的只有抬升与那枚 6% 发光——`glassDecoration` 的 `lifted` 是静态参数，不跟 `hovered` 走，要动必须给调用点传 `lifted: _hovered` | 口径：`git diff -- lib/pages/sentry_log | grep "^-.*boxShadow"` → 3 处。修法待定：给 `glassDecoration` 加一个 `hovered` 入参（内部选 `cardShadow(lifted:)` 档），比逐点回退手写阴影便宜 |
| ~~出图里两处"看着淡"~~ **实测都排除了** | 走查 `ledger_home_desktop` 时怀疑两件事，算完都不是本次的债：① 暗档 ¥8,258.82 那类**压玻璃的强调色数字**实测 **6.32:1**（`#7C9BFF` 压 `#201B32`），大字号本来只要 3:1，达标得很；② 邮件账单那条横幅走的是 `s.warning.container` + `s.warning.onContainer` 状态角色对（`ledger_screen.dart:398` 的 `_PendingBanner`，`AppCard` 显式传了 `color:` 所以它**不是**玻璃），v1 就是这个浓度。真正的亮档问题在别处，见 [§2.1](foundations.md) 的 ⚠️ 与 §10 第 26 条 | 复算口径：`glassTint` 与 `canvas` 先 `Color.alphaBlend` 合成再算 WCAG 比值；别拿原始 hex  eyeball |
| 共享组件库未铺满 | 大量页面仍手搓卡片/空状态/小节标题（~25 套卡片、`_GlassCard` 两处重复、`EmptyState` 两套打架）。2026-10-14 之后**材质统一了、实现还没**：卡片都吃到玻璃配方，但 `lib/pages` 仍有 136 处手写 `BoxShadow(`（口径 `grep -rn "BoxShadow(" lib/pages --include='*.dart'`，其中一部分是发光/描边而非卡影，不能全算债），`_GlassCard` 私有实现还有 7 处引用 | 见 [§9](components.md) 右列；复账时先把"卡影"与"发光"分开数 |
| 动效**字面量已清零，编排还没统一** | 时长/曲线/描边/sigma 四类字面量都落档了（口径见 [§5.3](motion.md)、[§3.3](foundations.md)、[§5.4](motion.md) 的 grep），剩下的不是数字而是编排：① 绝大多数 `AnimatedX` 还挂 `standard`，弹簧档只接到 [§5.5](motion.md) 点名的几面；② 退场普遍还在倒放同一条时间轴（该取相邻低档，[§5.2](motion.md)）；③ 路由转场两条手写 builder 没并给 `AppPageTransitions.fadeUp`（260ms 与 0.985 因此还在档外，[§5.3](motion.md)）；④ `StateTransitionAnimation.animationDuration` 默认仍是手写 400ms。另：`StateTransitionAnimation` 已随图标迁移换签名（`icon`/`hoverIcon` 现为 `StrokeIcon?`），图标固定 `StrokeTrigger.none`（[§9.1](components.md) 的"一个主角"） | [§5.5](motion.md) 逐面 + [§5.6](motion.md) 逐输入；字面量账：`grep -rn "Duration(milliseconds:\|Curves\.\|sigmaX: [0-9]\|Border\.all(.*width: [0-9]" lib/pages lib/components --include='*.dart'`（曲线 / sigma / 描边三项应只剩 [§12.3](labs.md) 实验室页与图表几何两处；`Duration(milliseconds:` 剩下的 18 处全是 [§5.2](motion.md) 划出去的"数据节奏"——超时、轮询、防抖、重试、逐帧节拍、idle 计时，逐处自解释） |
| 自选强调色仍会覆盖新主色 | 用户以前存过自定义强调色的话，除非改选第一档"跟随主题"，否则旧色仍生效。**v2 起这条更要紧**：存过的品牌紫/旧墨色会直接顶掉柔彩蓝，整页看着还是 v1 | 设置页 → 主题 → 第一档；`AppTheme.kFollowThemeAccent` 哨兵（[§2.3](foundations.md)） |
| `surfaceActive` 仍是实心 | 按压态会打断窗口磨砂（悬停已修，按压未修） | `app_colors.dart` |
| 仪表盘卡片是死控件 | `onTap: () {}`；指标卡在 300px 封顶，宽窗留白 | `dashboard_screen.dart` |
| 仪表盘 golden 里数值是 `--` | `SystemMetricsService.lastSnapshot` 没有测试桩 | 需要时补注入点 |
| 真·背景模糊菜单 | `GlassMenuItem` 靠 `ThemeData.hoverColor`，浮层模糊仍需 `MenuAnchor.overlayBuilder` | `glass_menu.dart` |
| Flutter 侧调系统命令 | `music_player_viewmodel.dart:838` 用 `scutil --proxy`、`:1223` 用 `open -R`/`explorer`，违反 §10.10，应下沉 Rust | `grep -rn "Process.run" lib/` |
| 底部播放条重复/空实现 | 播放模式按钮出现两次（全同）；"播放列表"按钮 `onPressed` 空函数体 | `bottom_player_bar.dart` |
| Windows 透出未实测 | 子窗口 HWND 的 alpha 行为未验证 | `window_backdrop.dart:46` |

---
