---
version: beta
name: SlimeWorks Design System
description: Native 设计语言：暖白画布、玻璃材质与单一琥珀强调。颜色、字体、圆角、间距及组件令牌以本文件 frontmatter 为唯一数据来源；实现原则见正文，动效细则见 docs/design/motion.md。
colors:
  # 每一档都能在代码里逐一对上：`app_colors.dart`（AppSurfaces / AppBrand /
  # AppStatus / AppGlass / AppAtmosphereColors）、`app_semantics.dart`、`app_atmosphere.dart`。
  canvas: "#F6F6F4"
  canvas-dark: "#111110"
  surface: "#FFFFFF"
  surface-dark: "#1A1A19"
  surface-raised: "#FFFFFF"
  surface-raised-dark: "#222220"
  surface-sunken: "#EFEEEA"
  surface-sunken-dark: "#131312"
  surface-hover: "#0A000000"
  surface-hover-dark: "#12FFFFFF"
  surface-active: "#14000000"
  surface-active-dark: "#1CFFFFFF"
  hairline: "#1A191714"
  hairline-dark: "#FFFFFF14"
  border: "#E5E3DE"
  border-dark: "#2A2A28"
  border-strong: "#D2D0C9"
  border-strong-dark: "#3D3D3A"
  ink: "#1A1917"
  ink-dark: "#F5F5F3"
  text-secondary: "#57554F"
  text-secondary-dark: "#A3A39E"
  text-tertiary: "#6E6C66"
  text-tertiary-dark: "#84847E"
  text-disabled: "#A3A199"
  text-disabled-dark: "#57574F"
  # ── 强调色：全站只有一个色相（琥珀），下面几档是同一色相的不同明度 ──
  accent: "#B4791F"
  accent-dark: "#E9B45C"
  accent-text: "#8A5A12"
  accent-text-dark: "#E9B45C"
  accent-solid: "#96631A"
  accent-solid-dark: "#96631A"
  accent-on: "#FFFFFF"
  glow: "#F2C97A"
  accent-container: "#F6EBD6"
  accent-container-dark: "#2A2114"
  accent-container-border: "#E6D5B5"
  accent-container-border-dark: "#3A2E1A"
  accent-deep: "#8A5A12"
  accent-deep-dark: "#C99234"
  warm: "#C99234"
  warm-dark: "#D9A441"
  banner-stops: ["#96631A", "#B4791F", "#C99234"]
  # ── Q2 豁免：方向色与状态语义色不并进强调色 ──
  data-rise: "#0CA678"
  data-rise-dark: "#3FD19C"
  data-fall: "#F06E81"
  data-fall-dark: "#FF8DA0"
  success: "#00BB7F"
  warning: "#EDB200"
  danger: "#E40014"
  danger-dark: "#FF6568"
  info: "#715FFD"
  info-dark: "#9C8CFF"
  neutral: "#737373"
  # ── 氛围层：暖白对角底 + 顶部冷雾 + 一团琥珀暖光 ──
  canvas-gradient: ["#F8F8F6", "#F6F6F4", "#F5F4F1", "#F3F2EE"]
  canvas-gradient-dark: ["#121211", "#111110", "#131312", "#101010"]
  wash-cool-fog: "#DCE5EB"
  wash-amber-glow: "#F2C97A"
  # ── 玻璃材质 ──
  glass-tint: "#FFFFFFCC"
  glass-tint-dark: "#161922CC"
  glass-panel-tint: "#FFFFFFE6"
  glass-panel-tint-dark: "#161922D8"
  glass-border: "#E5E3DE80"
  glass-border-dark: "#FFFFFF20"
  glass-highlight: "#FFFFFFC8"
  glass-highlight-dark: "#FFFFFF1A"
  # ── 投影：全站只有这一层弥散阴影 ──
  shadow-key: "#0F172A1A"
  shadow-key-dark: "#00000040"
  chip-rest: "#FFFFFFAA"
  chip-rest-dark: "#FFFFFF18"
  scrim: "#000000B3"
typography:
  display-number:
    fontFamily: "system, PingFang SC, Hiragino Sans GB, Microsoft YaHei, Noto Sans SC"
    fontSize: 52px
    fontWeight: 700
    lineHeight: 1.02
    letterSpacing: -1.5px
  metric:
    fontFamily: "system, PingFang SC, Noto Sans SC"
    fontSize: 36px
    fontWeight: 500
    lineHeight: 1.1
    letterSpacing: -0.6px
  heading-page:
    fontFamily: "system, PingFang SC, Noto Sans SC"
    fontSize: 15px
    fontWeight: 600
    lineHeight: 1.35
    letterSpacing: 0px
  heading-card:
    fontFamily: "system, PingFang SC, Noto Sans SC"
    fontSize: 13px
    fontWeight: 600
    lineHeight: 1.35
    letterSpacing: 0px
  row-title:
    fontFamily: "system, PingFang SC, Noto Sans SC"
    fontSize: 13px
    fontWeight: 500
    lineHeight: 1.4
    letterSpacing: 0px
  body:
    fontFamily: "system, PingFang SC, Noto Sans SC"
    fontSize: 13px
    fontWeight: 400
    lineHeight: 1.5
    letterSpacing: 0px
  caption:
    fontFamily: "system, PingFang SC, Noto Sans SC"
    fontSize: 11px
    fontWeight: 400
    lineHeight: 1.4
    letterSpacing: 0px
  overline:
    fontFamily: "system, PingFang SC, Noto Sans SC"
    fontSize: 11px
    fontWeight: 600
    lineHeight: 1.3
    letterSpacing: 1.2px
  badge:
    fontFamily: "system, PingFang SC, Noto Sans SC"
    fontSize: 11px
    fontWeight: 700
    lineHeight: 1.2
    letterSpacing: 0.8px
  code:
    fontFamily: "Menlo, Consolas, DejaVu Sans Mono, Liberation Mono, monospace"
    fontSize: 12px
    fontWeight: 400
    lineHeight: 1.5
    letterSpacing: 0px
rounded:
  # Native 只有三档大圆角 + pill，明确禁止 12~16 这一段中间档（§3）
  card: 24px
  panel: 26px
  overlay: 28px
  full: 999px
spacing:
  xxs: 2px
  xs: 4px
  sm: 6px
  md: 8px
  lg: 12px
  xl: 16px
  xxl: 20px
  xxxl: 24px
  section: 40px
components:
  glass-card:
    backgroundColor: "{colors.glass-tint}"
    textColor: "{colors.ink}"
    typography: "{typography.body}"
    rounded: "{rounded.card}"
    padding: "16px"
  glass-card-lifted:
    backgroundColor: "{colors.glass-tint}"
    textColor: "{colors.ink}"
    typography: "{typography.body}"
    rounded: "{rounded.card}"
    padding: "16px"
  glass-card-glow:
    backgroundColor: "{colors.glass-tint}"
    textColor: "{colors.accent}"
    rounded: "{rounded.card}"
  hero-panel:
    backgroundColor: "{colors.glass-tint}"
    textColor: "{colors.ink}"
    typography: "{typography.display-number}"
    rounded: "{rounded.card}"
    padding: "16px"
  card-dense:
    backgroundColor: "{colors.glass-tint}"
    textColor: "{colors.ink}"
    typography: "{typography.caption}"
    rounded: "{rounded.card}"
    padding: "12px 12px 10px"
  pill-filled:
    backgroundColor: "{colors.accent-solid}"
    textColor: "{colors.accent-on}"
    typography: "{typography.badge}"
    rounded: "{rounded.full}"
    padding: "6px 12px"
  pill-wash:
    textColor: "{colors.accent}"
    typography: "{typography.badge}"
    rounded: "{rounded.full}"
    padding: "6px 12px"
  section-label:
    backgroundColor: "{colors.canvas}"
    textColor: "{colors.ink}"
    typography: "{typography.overline}"
  range-stop:
    backgroundColor: "{colors.warm}"
    textColor: "{colors.accent-on}"
    typography: "{typography.badge}"
    rounded: "{rounded.full}"
    size: "52px x 24px"
  range-stop-rest:
    backgroundColor: "{colors.chip-rest}"
    textColor: "{colors.ink}"
    typography: "{typography.badge}"
    rounded: "{rounded.full}"
    size: "52px x 24px"
  button-primary:
    backgroundColor: "{colors.glow}"
    textColor: "{colors.ink}"
    typography: "{typography.row-title}"
    rounded: "{rounded.full}"
    height: 32px
  text-input:
    backgroundColor: "{colors.surface-sunken}"
    textColor: "{colors.ink}"
    typography: "{typography.body}"
    rounded: "{rounded.full}"
    padding: "8px 12px"
  chart-tooltip:
    backgroundColor: "{colors.surface}"
    textColor: "{colors.ink}"
    typography: "{typography.caption}"
    rounded: "{rounded.card}"
    padding: "8px 10px"
  sidebar-row-selected:
    backgroundColor: "{colors.surface}"
    textColor: "{colors.ink}"
    typography: "{typography.row-title}"
    rounded: "{rounded.full}"
    height: 30px
  modal:
    backgroundColor: "{colors.surface}"
    textColor: "{colors.ink}"
    typography: "{typography.heading-card}"
    rounded: "{rounded.overlay}"
    padding: "20px"
---

# SlimeWorks Design System

> **Native**：暖白画布、玻璃材质、单一琥珀强调。通过材质、留白和克制的事件反馈建立层次，避免装饰性渐变与持续发光。
>
> 本文件定义当前有效的视觉原则、基础令牌和产品界面约束。开头的 YAML frontmatter 是颜色、字体、圆角、间距及组件预设的唯一机器可读来源；不要在其他文件维护第二份令牌表。
>
> **代码入口**：`lib/core/theme/`（`app_semantics.dart`、`app_atmosphere.dart`、`app_viz.dart`、`app_theme.dart`、`app_motion.dart`）、`lib/core/widgets/`、`lib/components/window/`。
>
> **阅读方式**：先读本文件的总纲与相关基础章节；涉及动效、组件、实验室、迁移状态或历史决策时，再按下方索引加载对应专项文档。不要无差别加载全部资料。

## 文档导航

| 主题 | 文档 | 适用场景 |
|---|---|---|
| 设计原则、外壳、材质、响应式、编写与验收规则 | 本文件 | 所有 UI 任务 |
| 色彩、尺寸、文字与主题分层 | [docs/design/foundations.md](docs/design/foundations.md) | 定义或修改设计基础令牌 |
| 动效时长、曲线、弹簧、位移与场景编排 | [docs/design/motion.md](docs/design/motion.md) | 新增或修改动画、交互反馈 |
| 共享组件、图标、数据面组件分工 | [docs/design/components.md](docs/design/components.md) | 新增组件或重构页面 UI |
| Motion / Interaction / Surface 实验室 | [docs/design/labs.md](docs/design/labs.md) 与 [docs/ui_labs.md](docs/ui_labs.md) | 修改实验室案例 |
| 迁移进度与已知缺口 | [docs/design/migration-status.md](docs/design/migration-status.md) | 规划迁移、确认遗留工作 |
| v1 / v2 / Native 演进记录 | [docs/design/decisions/design-evolution.md](docs/design/decisions/design-evolution.md) | 需要理解历史取舍 |
| 尚待复核的设计决策 | [docs/design/decisions/open-decisions.md](docs/design/decisions/open-decisions.md) | 修改相关令牌或行为前 |
| 历史提交索引 | [docs/design/decisions/history.md](docs/design/decisions/history.md) | 追溯设计变更来源 |

---
## 0. 七条总纲

1. **暖白底，不是灰底**：画布是一层**氛围**——暖白对角线性渐变打底 + 顶部一团冷雾 +
   一团琥珀暖光，整个窗口只画一次（§7.4）。低饱和度是硬约束：色团一旦上饱和度，
   玻璃卡上的小灰字立刻读不出。
2. **卡片是玻璃，密度面仍是实色**：内容卡走玻璃配方（着色 + 发丝描边 + **顶缘高光** + 有色投影），
   底必须透出氛围层的色团；列表行 / 输入框 / 菜单行 / 图标底这类高密度面**一律实色或水洗**，
   把它们玻璃化只会让整页发脏。
3. **全站只有一个色相：琥珀**：`accent` 是琥珀（亮 `#B4791F` / 暗 `#E9B45C`），
   表达"这是主动作"的实心底走 `accentSolid`（`#96631A`）配白字，唯一主按钮底是
   `AppBrand.glow`（`#F2C97A`）配深墨字；暖中性墨（`#1A1917` / `#F5F5F3`）只做文字与轨道基线。
   渐变里的中间档是 `accentDeep`，仍是同一个色相——不再有第二个品牌色。
   状态色、涨跌方向色、图表身份色按 Q2 豁免另立门户（[§2.5](docs/design/foundations.md) / [§2.6](docs/design/foundations.md)）。
4. **渐变只有三个容身之处**：**氛围层**、**图表填充**、**进度/轨道填充**（都是"同一个动作的起收点"，
   成对给，§2.9.3）。按钮底、卡片底、输入底、图标底一律纯色——渐变铺在 UI 骨架上，
   控件就从"一个形状"变成"一块装饰"。
5. **发光只由事件驱动**：外发光是同一元素投影的一次性抬升（0→1→0）或状态点的呼吸，
   不是装饰。层次仍然主要来自描边——玻璃上的描边是白 60%（亮）/ 白 13%（暗）。
6. **一个形状，永不分裂**：默认/悬停/选中/展开是**同一个元素**在改宽高、圆角、底色、发光，
   内容在切换瞬间糊一下。不叠第二层描边、不加第二颗常驻光晕。
7. **两族尺寸不能混用**（v1 原样继承，仍是本项目最贵的一次翻车）：宽度族 `scaleW` 只跟窗口，
   字号族 `scaleS` 还乘用户的界面字号比例。**展示型数字走宽度族**（[§3.1](docs/design/foundations.md) 例外档）：
   大数字要和面板一起长，且绝不允许被用户字号顶破卡片。

---
## 6. 应用外壳（布局契约）

外壳是这版语言的**门面**，六个必要元素，缺一个就不算这套语言：

```
┌──┬────────────┬──────────────────────────────────────────┐
│灯│  LOGO      │  拖拽把手                                  │
│  ├────────────┤  ┌────────────────────────────────────┐  │
│  │ 分组标签    │  │ 面包屑  A / B / C        [actions] │  │ ← 顶栏：标题 + 面包屑
│  │ ▍选中项     │  ├────────────────────────────────────┤  │
│  │  └─ 子项    │  │                                    │  │
│  │  └─ 子项    │  │            内容区                   │  │
│  ├────────────┤  │                                    │  │
│  │ 底部固定项  │  └────────────────────────────────────┘  │
└──┴────────────┴──────────────────────────────────────────┘
```

代码位置：`lib/components/window/`（`desktop_layout.dart` 装配、`collapsible_sidebar.dart`
侧栏、`desktop_scaffold.dart` 的 `DesktopTopBar`、`sidebar_resize_handle.dart` 把手、
`screen_top_bar.dart` 窗口灯）。

### 6.1 侧边栏

- **底色 = `canvas`**，与内容区同底，只靠右缘一条 `glassBorder` 发丝线分栏。
  不用 `glassTint`：它在浅色档合成后接近纯白，和卡片同色，侧栏就读不出是一个独立面板。
  也不用 `surfaceSunken`：栏底一旦下沉，选中白卡和栏底就糊成一片。
- 贴窗口左/上/下边缘，**不自带圆角**——圆角交给 macOS 的窗口蒙版裁。
  历史上 `margin + radius12` 的浮卡比窗口角（实测半径约 19pt）更方，两条弧在角上会分叉。
- 透明度只在 macOS 上留（透出原生振动层）：浅色 120 / 深色 175，
  设了全局封面图时统一 100。深浅不对称是有实测依据的：深色玻璃压在亮壁纸上会被
  提亮到中灰、浅色字只剩 2.8:1。
- 收起态 = 75 设计像素的图标条，内部一切尺寸走**宽度族**（[§3.1](docs/design/foundations.md)）。
- **层级只从路由元数据读一份**（`app_sidebars.dart`）：`showInSidebar` 的含义是
  "这一页能从侧栏点到"——站在顶层和站在父项展开里都算，**具体在哪一层由 `sidebarParent` 决定**。
  父项没进侧栏名单（没列进来、或被权限挡了）时，子项退回顶层显示：静默丢掉的话，
  症状是"某个页面从侧栏消失了"，很难往层级元数据上想。
- 展开箭头（`expandMore`）在**行末右端**，不在行首：行首那一格是图标和选中指示条的位置，
  再塞一个箭头会先撞车，读起来也像两列。收合 `›`、展开 `⌄`，和分组标题那枚是**同一个图形**——
  用带杆的整支箭头会读成"往下跳"，而且两枚箭头的笔画粗细不一样，一眼就是拼的（[§9.1](docs/design/components.md)）。

### 6.2 侧边栏 logo 区 ✅ 已落地已出图（`_SidebarLogo`）

位置在窗口灯之下、分组标签之上，图标 + 字标（"史莱姆工坊"）+ 折叠按钮一条 `Row`。契约：

- 位置：窗口灯之下、分组标签之上；展开态显示图标 + 字标，收起态只显示图标。
- 图标尺寸走宽度族（展开 22 / 收起 22），字标 `fontSize14` w600，字标用 `AnimatedSize` 收放。
- 点击 = 回首页（`DashboardRoute`），和选中指示器共用同一套形变（§6.4）。
- 收起↔展开之间**不重排、不淡出重进**：头部始终是一条 `Row`，图标是同一个元素平移 +
  字标宽度收放；换成 Column/Row 两套结构会让整块重排，就不是"同一个形状形变"了。

### 6.3 标题与面包屑 ✅ 已落地已出图（面包屑为新增）

顶栏（`DesktopTopBar`，高 60 设计像素）从左到右：**leading → 标题/面包屑 → actions → toolbar**。

- 内容区**只有一个标题位**：有层级时用面包屑，没有层级时用单级标题，二者互斥、
  占据同一格，切换时同一形状形变（[§5.1](docs/design/motion.md)），不要上下叠两行。
- 面包屑组成：`模块 / 集合 / 当前项`，由 `AppRouteData.sidebarParent` 反查父链
  （`AppRoutes.breadcrumbFor`）生成——**侧栏的嵌套层级和面包屑是同一份数据**，
  各写一遍迟早对不上。页面要自己指定时走 `ScreenChromeData.breadcrumb`。
  只有一级时返回 `null`，顶栏回落到单级标题。
- **末端的名字取页面自己报出的 `chrome.title`**（详情页的实体名，如某个游戏标题），
  静态路由在那一格上的名字是废话；**上级各取 `sidebarLabel`**，跟侧栏叫法一致。
  页面给了 `titleWidget`（自定义标题位，里面带控件）时外壳不抢。
- 分隔符是 `/`（`textDisabled`，比正文再退一档，`fontSize13` 但不加粗），当前项 `textPrimary` w500 且**不可点**，
  其余各级 `textSecondary`、可点、悬停出水洗药丸。
- **分隔符的样式必须从 role 复制**（`AppTextStyles.rowTitle(context).copyWith(...)`），
  不能现写一个裸 `TextStyle`：裸的没有 `fontFamily`，会落到环境默认字体上——真机也许看不出来，
  离屏出图直接是一个豆腐块；而且 `_measure` 量的是 role 的宽度，量与画分家之后，
  折叠判定（下面那条）算出来的宽度是假的。
- 溢出：中间层级折叠成 `…`，首尾两级永不折叠。窄窗（<900）只显当前项 + 返回箭头。
- 移动端：面包屑收成"← 当前项"，层级由返回手势承担。
- 现有可参考的实现：`pages/collection/library/components/library_folder_breadcrumb.dart`
  （集合内的文件夹路径），外壳面包屑应把它抽成 `core/widgets/breadcrumb.dart` 复用，
  而不是再造一套。

### 6.4 选中指示器：一个形状形变

侧栏菜单项的选中态**不是"加一层品牌色底"**，而是这一行本身抬起成一张卡：

```dart
color:   isSelected ? s.surface : hovered ? s.surfaceHover : transparent
border:  isSelected ? Border.all(color: s.accentContainerBorder) : null   // 只有选中项描边
radius:  m.radiusControl
shadow:  isSelected ? s.elevation(Elevation.raised) : const []
```

外加一根 3 设计像素宽的墨色竖条（`s.accent`，`scaleW(3)`），高度从 0 长到 20：
**它就是指示器本体**，靠高度形变进出，不靠透明度淡入淡出。

- **未选中项不画描边**：每行都套一个框，一列看下去全是格子，抬升关系反而读不出来。
- 悬停只有水洗（`surfaceHover`），不加描边、不加投影。
- 图标底（`accentContainer` + 圆角 `radius8`）在选中时长出来，与白卡同一条时间轴。

### 6.5 展开的子项：**连接线成组**

一个可展开项（有 `children`）展开后，子项必须用**树形连接线**和父项串成一族，
让"这三行属于上面那一行"在视觉上成立，而不是靠缩进猜：

```
◉  Saving goals                              ⌃
│
├─╴ House rent                    ◔ 20%
│
├─ Workspace setup               ● 45%
│
└─ Birthday gift                  88%
```

契约：

> 📐 **实现状态**：连接线本体已落地并出图验收（`sidebar_tree_light.png`）——`TreeConnector` 把整族
> 子项套在**一层** `CustomPaint` 底下，竖干/横枝按调用方给的 `rowHeight` 一次算完，不会逐行漂移。
> 两条踩过的几何口径写死在这：**竖干起于本层顶端（`y = 0`，也就是父项那一行的下沿），不是第一枝
> 的中心**——从中心起的话，只有一个子项时竖干短到看不见，多个子项时父项和第一枝之间断一截；
> **只有一个子项也要画干**（"只有一枝就跳过竖干"读起来是一个悬空的小钩）。还缺两条：
> 下面的"动画"（描干 + stagger）和子项右侧状态位（`_SidebarChildItem` 目前没有那个槽）。

- **竖干**：从父项图标底部中心起，画到最后一个子项的横线处**为止**（不穿过末项）。
  线色 `s.border`，宽度固定 1 逻辑像素（[§3.3](docs/design/foundations.md)，不写 `1.w`）。
- **横枝**：每个子项一行，从竖干向右伸出到子项图标左缘，长度 10–12 设计像素，
  末端带圆角（`radiusControl` 的 1/4），是"括号"不是"直角折线"。
- **缩进**：子项整体相对父项缩进一档（`kSpace20` 量级），图标左缘对齐横枝末端。
- **子项文字**：`AppTextStyles.rowTitle`（13 / w500），色 `textSecondary`；
  选中子项才升 `textPrimary`。**子项不画白卡**——一族里只允许一个抬升主体，
  否则连接线和白卡会打架。选中子项的反馈：文字升色 + 图标底出水洗。
- **右侧状态位**（如进度环 + 百分比）：进度环用 `AppViz` / 状态色，
  百分比数字 `caption` 且**必须 tabular figures**（`fontFeatures: [tabularFigures()]`），
  否则数值一变行就抖。
- 🔧 **动画（未做）**：展开时竖干**从上往下描出来**（高度 0→满），横枝按 `stagger` 依次长出；
  折叠时整族一起收，不逐条退。箭头（chevron）旋转 90°，与 `AnimatedSize` 同一条时间轴。
- 收起态（图标条）**画不出竖干**：75 设计像素里没有横枝的容身位置，子项仍逐条排在父项下面，
  只是退成纯图标行 + `Tooltip` 补名。
- 连接线只在**一层**内画。多层嵌套（≥2 层）目前不支持，需要时先补契约再写代码。

---
## 7. 玻璃、氛围层与窗口透出

"透出背后内容"是**两层**结构，缺一层就不成立：

1. **窗口本身透明** —— `macos/Runner/MainFlutterWindow.swift` 往 `NSThemeFrame`
   插 `NSVisualEffectView`（`.fullScreenUI` / `.behindWindow`），负责透出**桌面**。
   该视图重写了 `hitTest` 返回 nil：否则 AppKit 会把事件全吃进原生层，Flutter 收不到点击。
   Windows 走 DWM 背景材质（申请压克力而非 Mica：Mica 只是壁纸静态着色，不透不糊）。
2. **面板与卡片再叠 `BackdropFilter`** —— 负责透出**同一 App 内**它下面的东西
   （氛围层色团、滚到卡下方的列表），这是 v2 层次感的主要来源。

### 7.1 哪些面**不许**是玻璃（v1 那张表反转了）

| 允许玻璃 | 不许玻璃（一律实色或水洗） |
|---|---|
| 内容卡片、Hero 面板、侧栏、顶栏、悬浮工具条、弹窗/菜单、底部播放条、图表浮层 | **列表行**、**输入框**、**菜单行**、**图标底**、**按钮底**、代码/日志正文区 |

判据是**密度**，不是层级：一张卡里少于 ~20 个可视元素才经得起磨砂，一屏 40 行的列表玻璃化之后
整页发脏、字对比度被吃。所以 v2 是"卡片玻璃化 + 密度面保持实色"，而不是"全都半透明"。
实色密度面继续走 [§2.1](docs/design/foundations.md) 的 `surface` / `surfaceSunken` / `surfaceHover`。

### 7.2 组件与档位

| 组件 | 签名要点 |
|---|---|
| `GlassSurface(child, blur, tint, borderColor, borderRadius, padding, elevated, asPanel)` | 全站唯一磨砂实现，**不要另写一份**；v2 起默认 `tint = a.glassTint`、`radius = radiusCard(24)` |
| `GlassCard(child, padding, radius, glow, glowColor, tint, borderColor, onTap)` 🔧 | **由 `PsGlassCard` 上收**：`GlassSurface` + 顶缘高光 + 事件驱动发光三件套（[§5.5](docs/design/motion.md) 的 20） |
| `GlassAppBar(title, leading, actions, bottom)` | 顶/底吸附条，内容从其下方滚过（外壳顶栏应走这个，🔧） |
| `GlassFloat(child, padding, borderRadius)` | 命令面板 / 悬浮工具条 / 下拉浮窗 |
| `GlassMenuItem(label, icon, destructive, selected, value, enabled)` | 桌面紧凑菜单行，行高 30（Material 默认 48 是给触屏定的）——**这一族保持实色**，见 §7.1 |

**顶缘高光是玻璃的必备第三层**（不是可选装饰）：一道 `strokeUltraThin` 的线，
两端 alpha 0、中间全值（`glassHighlight`），左右各留 `radius × 0.6` 的起点。
没有它，玻璃卡读起来就是"贴了片半透明塑料"；有了它，光才像是从氛围层那边过来的。
它必须 `IgnorePointer`，且**永远只在顶缘**——下沿来一道就成了描边，那是 v1 的语言。

**卡片材质的落地口径（2026-10-14，"换表面"这一批）**——不做 143 处逐点重写，而是三个杠杆：

1. `AppCard.glassDecoration(context, {borderRadius, color, borderColor, selected, lifted})`
   —— 玻璃配方（`s.glassTint` + `a.glassBorder` 发丝 + `a.cardShadow` 同色相投影）的单一出处，
   给"容器已经自己写着 `Container(decoration:)`"的调用点用，不要求换成 `AppCard`。
   口径 `grep -rn "AppCard.glassDecoration(" lib --include='*.dart' | grep -v core/widgets/app_card.dart | grep -vE ":\s*//"`
   → **56 处 / 31 个文件**（settings 16、game_library 11、sentry_log 10、manga 5、collection 4、
   lan_transfer 3、aliyun_ddns 3、dashboard 2、tools 1、about 1）。
2. 主题 `cardTheme` 直接换成玻璃（`color: s.glassTint` + `shadowColor: s.shadowKey` +
   `elevation: scaleW(6)` + `radiusCard` 描边）——**这一条一次性把裸 `Card(` 并进新语言**：
   口径 `grep -rEn "(^\|[^A-Za-z0-9_])Card\(" lib --include='*.dart'`（排除 `core/theme/`、`lib/gen/`）
   → **39 处，全在 `lib/pages`**（`lib/components` 0 处）。其中只有 2 处自带 `color:`
   （`game_detail_screen.dart:1094`、`ncm_decrypt_screen.dart:252`，都是 `s.success.container`
   状态结果条，按 [§2.5](docs/design/foundations.md) 本来就不该是玻璃），其余 37 处直接吃到主题档。
3. `GlassSurface`（真磨砂那颗）在 Android/iOS 上降级：没有窗口振动层、背后只有静态柔彩底，
   真磨砂白花 GPU 且列表滚到面板下会糊成一片；提前把着色压到画布上合成成一颗实心色。
   口径：`Platform.isAndroid || Platform.isIOS` → 走 `Color.alphaBlend(tint, s.canvas)` 分支。

`AppCard` 与 `glassDecoration` 都是**假玻璃**（不含 `BackdropFilter`）——这是 §7.4 那条 ≤8 预算能守住的前提：
只有 Hero 级面板走真 `GlassSurface`。顶缘高光目前仍只在 `AppCard` 上（缺口见本节末尾的表）。

**刻意没有玻璃化的地方**（避免"密度面也半透明"的倒挂）：`node_switcher_button.dart` 的底部抽屉外壳与
toast 壳（已经是 v2 的 overlay 口径）、`popupMenuTheme`、theme 设置页的模式切换 chip、
`playlist_sidebar.dart` 的面板层、阅读器工具栏/章节列表（`novel_reader_page.dart` 内联）的零圆角方向性阴影、
`ledger_shared` 的底部导航，以及所有 `surfaceSunken/Hover/Active`、输入框、菜单、封面艺术上的
`scrim`/`onMedia` 叠加层与 `AppReaderPaper` 纸张族、`theme_preview_screen.dart` 整页（它是色板本身）。

| 档位（`WindowGlass`，`window_backdrop.dart`） | alpha | 生效条件 |
|---|---|---|
| `contentAlpha` | 180 | 仅 macOS（正文密度高，透明度已收敛得很低） |
| `panelAlpha` | 200 | 侧栏/面板 |
| `overlayAlpha` | 242 | 浮层（菜单、弹窗、底部播放条） |

非对应平台一律 255（实心）。模糊半径：卡片走 `blurMedium`(24)（即 `s.glassBlur` 默认档），
浮层小片用 `blurSoft`(12)，封面卡上的角标类浮层用 `blurFeather`(8) / `blurTrace`(3) 两档下界。
`kWindowsGlassEnabled` 是 Windows 子窗口 HWND 能否透出的总开关——**该项在 Windows 上尚未实测**，
观感异常先把它改成 `false` 退回实心底。

### 7.3 取色禁忌

- 菜单项统一走 `AppMenuItem` / `GlassMenuItem` 自带的圆角 `InkWell` 水洗层（`AppMenuStyle`），
  弹层不整块裁剪以保留圆角投影，水洗层与内容各自按圆角裁剪，禁止再靠默认方形 hover 叠出越界方块灰；
  所有弹出菜单按钮 / 下拉项 / `showAppMenu` 共用同一份样式来源（`app_menu_style.dart` + `app_menu.dart`）。
- 全局背景图生效时，侧栏、appbar 与正文共用 `WindowGlass.globalBackgroundAlpha` 透出同一张图，
  页面不得再自绘局部背景或覆盖实心底色。
- 菜单/浮层底色一律 `surfaceRaised.withAlpha(WindowGlass.overlayAlpha)`，
  不要写死 `Colors.black45` 之类。
- 玻璃上的描边只用 `a.glassBorder`，不要另配 `Colors.white.withAlpha(180)`——
  那条历史上就是浅色档看不见、深色档过重的一根线。
- **不许玻璃叠玻璃**：玻璃卡内部的小块（内嵌分组、槽位）走 `slotRest` / `chipRest` 水洗档
  （§2.9.4），不再套一层 `BackdropFilter`。两层模糊叠在一起除了贵没有别的效果。
- **发光不靠加粗描边**：事件点亮抬的是投影与发光（[§2.4](docs/design/foundations.md)），描边只做颜色 lerp，
  加粗会吃掉卡内可用宽度。

### 7.4 氛围层只画一次：收口位置与预算

- **单一出处（✅ 已收口，2026-10-14）**：氛围层只由外壳画——桌面是 `desktop_layout.dart` 的
  `_ContentSurface`（`AtmosphereBackdrop`，默认 `layered: true` = 对角底 + 四团色团；
  `MobileLayout` 传 `layered: false` 只留单层对角渐变，且 `alpha` 保持 255 不透明），
  移动端的这一层由主题的 `scaffoldBackgroundColor: Colors.transparent`
  让出来（填实色会把外壳的柔彩底整页盖掉）。试验页自己的 `_buildBackground` 已撤，
  试验期特权取消。理由见 §2.9.1：两张氛围皮叠着，滚动时色差会漂。
- **性能预算**：同屏 `BackdropFilter` 实例 **≤ 8**。试验页实测 5 张 `PsGlassCard` + 内部件，
  明暗两档出图和真机都跟得住；再往上加要先测帧时间，不要凭感觉加卡。
  需要"很多张卡"的页面（媒体库、账本明细）用**分组长卡**：一张玻璃包住 N 行实色内容。
- **降级**：移动端与窗口 ≤600 时 `GlassSurface` 一律走 `alpha=255` + 跳过 `BackdropFilter`，
  玻璃卡退成 `surface` 实色卡（§8）。氛围层**保留**——它是底色语言，不是效果，
  在移动端换成单层 `canvas` 实底即可（渐变层数按平台裁）。
- **命中**：氛围层与顶缘高光永远 `IgnorePointer`。

---
## 8. 响应式与移动端兼容

- 平台判断：`SizeUtils.isDesktop / isMobile`（macOS·Windows / iOS·Android）。
- 窗口降级：`isPhone`（宽 <600）时 `_adaptiveScaleFactor()` 自动收紧所有 `scaleW` 值。
- 外壳：`DesktopLayout` 在窗口 ≤600 或移动端平台时切 `MobileLayout`——侧栏**浮在内容之上**
  （不是贴在桌面之上），所以那一层必须整窗不透明，否则根 Material 一透明，
  正文就直接压在桌面背景上（这条已经踩过，见 `desktop_layout.dart` 注释）。
- 移动端**没有磨砂**：没有原生振动层，半透明只会透出窗口底色，观感是"脏"。
  所有 `Glass*` 组件在移动端走 `alpha=255` 分支，玻璃卡退成 `surface` 实色卡（§7.4）。
  **但氛围层不降级成 v1 的纯灰**：移动端保留柔彩底，只是把 4 团径向色团裁掉、留单层对角渐变，
  卡片退回实色——换了材质，不换颜色语言。
- 玻璃预算（同屏 `BackdropFilter` ≤ 8）是按桌面定的；移动端一律 0，桌面窄窗（≤600 强制移动模式）
  也按 0 处理。
- 触控目标最小 44×44 逻辑像素（桌面可小到 30，见 `GlassMenuItem`）。
- 内容宽度只有四档：`ContentWidth.narrow`(460) / `medium`(680) / `regular`(920) / `wide`(1440)。

---
## 10. 编写规范（硬约束）

1. 取色只走 `AppSemantic.of(context)`；**禁止** `isDark ? … : …` 分支和裸 `Colors.*`。
2. 尺寸只走 `AppTheme.metrics`，超档用 `scaleW()`；**禁止**裸数字与 `int.w`。
3. **两族尺寸不混用**（[§3.1](docs/design/foundations.md)）：窄栏内一切尺寸走宽度族。
4. 文字只走 `AppTextStyles.*`；**禁止**裸 `TextStyle(...)`（丢 fontFamily）。组件主题里的
   `textStyle` 是整条替换，必须过 `AppTheme._font(...)`。
5. 时长/曲线/位移/缩放/瞬时模糊只走 `AppMotion.*`（[§5.2](docs/design/motion.md)–[§5.4](docs/design/motion.md)，别在页面里现写 `0.93`、
   `Duration(milliseconds: 260)`）；反馈类 ≤160ms；退场取进场的下一档。
   位移族是**宽度族 getter**，和 [§3.2](docs/design/foundations.md) 同一条理由。
6. **渐变只有三处容身**：氛围层、图表填充、轨道与进度填充（§0.4、§2.9.3），且端点必须成对
   取自令牌，不许页面里 `colors: [x, y]` 现拼。**发光只由事件驱动**（[§5.5](docs/design/motion.md) 的 20），
   常驻装饰性 glow、外发光描边仍然禁止。按钮底 / 卡片底 / 输入底 / 图标底一律纯色。
7. 弹窗用 `showDialog`，不用 `Get.dialog`。
8. 注释必须中文，且**不要删除已有注释**——现有注释大量是踩坑记录（本文多条规则就来自它们）。
   注释只写"为什么"，一句话；**不要在代码/注释/命名/提交信息里点名任何参考实现**。
9. 命名：页面 `_screen.dart` 结尾、class `Screen` 结尾、继承 `BasePage`。
10. Flutter 只做 UI 与 UI 相关数据处理；逻辑/存储/文件/进程一律 Rust（FRB）。
11. **不要全仓 `dart format`**：HEAD 本身不是 format-clean，全量格式化会产出上千行噪声 diff。
12. 图标一律走 `DrawIcon(StrokeIcons.*)`（[§9.1](docs/design/components.md)）：尺寸走宽度族、颜色走语义色，
    描边粗细统一 2（小尺寸才提权）。**禁止**再引入 `Icon(Icons.*)`、icon font 或
    svg 资产图标；换图标/加图标只改 `tool/stroke_icons/data/icon_map.json` 再重跑生成器，
    不要手改 `stroke_icons.g.dart`。
    品牌标记那种自绘资产走生成器的 `_svgMarks`：生成器直接读那张 svg 的 `<path>`
    裁成 `StrokeIcons.brandMark`（`viewBox` 跟着资产走），**资产仍是唯一来源**，
    不要手抄 d 字符串。全站只剩关于页那枚大图还直接画 `SvgPicture`——它不需要描边，
    留着是为了保资产的多色。
13. 系统平台自带的控件外观**不为了统一而动**：macOS 三颗窗口灯仍是红黄绿实心圆，
    符号只在悬停时描出来（`_MacLight`，走 `manual` 由悬停驱动）——平台约定优先于组件统一。
14. **第 1 条的唯一例外是媒体层 chrome**（[§2.7](docs/design/foundations.md)）：压在图片/视频/播放器上的白黑族
    （`s.onMedia*`、`s.mediaStage*`、`s.mediaScrim*`、`s.immersive*`）**故意不跟主题走**，
    收口在 `AppMediaChrome`/`AppTerminalPalette`/`AppReaderPaper`。判据是"这层颜色挂在
    什么底上"：挂内容图上→永远走 chrome 族，跟主题走会在浅色封面上直接消失；
    挂窗口底上→必须跟主题。终端语法色是**例外中的例外**：它压的是自己的深/浅底，
    按 `s.terminal` 成套取，不许逐色判主题。
15. **描边粗细走 `m.strokeUltraThin/strokeHairline/strokeThin/strokeRegular/strokeEmphasis/strokeBold`**
    （[§3.3](docs/design/foundations.md)）：发丝线是**固定 1**，写成 `1.w`/`scaleW(1)` 会在高分屏上被缩成糊线。
    这六档是固定值、不吃 `scaleW`，别当"漏改的裸数字"收掉。
    四个入口都算：`Border.all(width:)`、`BorderSide(width:)`、`Divider(thickness:)`、
    `Paint()..strokeWidth` 与 `CircularProgressIndicator(strokeWidth:)`。
16. **收编字面色到令牌时必须字节等价**：只有精确对上命名档位才换 token，对不上就写算式
    （`s.onMedia.withAlpha(0x5C)`、`s.mediaStage.withValues(alpha: .35)`），
    **不许往邻近档上靠**。收编是治理，不是重新设计——规范化的同时改了渲染像素就算失败。
17. **动效族反过来：就是要它靠档**。时长、曲线、缩放、sigma、描边这些一档之差看不出来，
    留着 250/260/280/300/400 五种"差不多"才是问题；把 `Curves.easeOutCubic` 换成
    `decelerate`、`sigmaX: 8` 换成 `blurSoft` 是这套语言的落位，不是回归失败（映射见 [§5.3](docs/design/motion.md)）。
    代价必须**当场列出来报给用户**，并且出图的用例要跟着重跑基线。
    颜色不许靠、动效许靠，是同一枚硬币的两面：颜色错了是缺陷，节奏差了是风格。
18. **接口报错一律走 `AppFeedback` 或干净空态，禁止把异常原文铺在界面上**：`e.toString()` 带着
    FRB 前缀和 ` caused by: …` 链，用户读不下去，还会把正常内容整页盖掉。过一遍
    `MangaErrorText.describe()`：压成一句话、命中关键字表就翻成可行动的中文（"登录已过期，
    请重新登录"），没命中也只截到一行。**弹层（Dialog/Sheet）里走局部反馈或行内提示**——全局
    Toast 在模态路由打开时会暂停；弹层内保留行内错误文案（同样过 `describe()`），
    整块列表的失败态用 `EmptyState(compact: true)` 承载，别自己铺一段红字。

**v2 新增（材质与数据面）**

19. **取色三个入口，不许第四个**：角色走 `s.`（`AppSemantic`）、材质走 `a.`（`AppAtmosphere`）、
    图表身份走 `AppViz`（[§1](docs/design/foundations.md)、[§2.6](docs/design/foundations.md)）。判据是"这块颜色在回答**用途**还是**材质**"；
    同一段颜色在两处各写一遍就是债（`ink`/`textPrimary` 必须同一档值）。
20. **氛围层只画一次**，画在外壳（§7.4，✅ 已收口）。页面自己叠一层 `DecoratedBox(gradient: …)` 当背景
    就是违规——试验页那一层也已经撤了。
21. **玻璃预算**：同屏 `BackdropFilter` ≤ 8，移动端与窄窗一律 0（走 `alpha=255` 实色分支）；
    **不许玻璃叠玻璃**，玻璃卡内的小块用水洗档（`slotRest`/`chipRest`）。
    新增玻璃卡前先数实例，不要等出图掉帧才发现。
22. **动效只在数据变化时发生**：`didUpdateWidget` 先比值，相等就直接跟到新终值、不起钟；
    新数据只动末尾段；一次性动画播完静止，不循环不倒放（[§5.1](docs/design/motion.md) 第一原则）。
23. **字重上限 w700**，且只有徽标与展示数字能用那一档（[§4](docs/design/foundations.md)）。**禁止新增 `FontWeight.w800`**：
    应用侧是 [§4](docs/design/foundations.md) 的字重政策（medium 为主，w800 会把层级压平）；实验室页另有硬限制——
    它们照参考稿写的 `font-black`(900) 在系统字下也拿不到实体字面、静默降 Bold。
    口径：`grep -rn "FontWeight.w800" lib/ --include='*.dart'` 应当归零。
24. **带文字的浮层/弹层必须能逃出宿主高度**（[§3.1](docs/design/foundations.md) 第三次发作）：定位委托返回
    `BoxConstraints(maxWidth: …)`，不要 `loosen()`、不要 `copyWith(maxHeight: null)`；
    并且**必须有一条 `fontScaleObs = 1.6` 的回归**断言 `takeException()` 为空。
25. **时序图的四条数据面约定**（浮层、日期+周几标签、零值段不画、尾巴动画）见 [§9.2](docs/design/components.md)，
    新做图表页照抄电量统计页，不要再发明一遍。
26. **换画布底色 = 重算一遍强调色文字的对比度**（2026-10-14 的实测教训）：v2 把亮档画布从
    纯白换成暖底 `#F3E7E4`，`accent` 压画布从 5.20:1 掉到 **4.30:1**，正文档直接跌破 AA，
    而且压玻璃合成底是 4.81:1 —— 同一支色忽达标忽不达标，肉眼在出图里看不出来。
    所以动 `canvas`/`glassTint` 任何一档时，必须把 `accentText`（以及所有"彩色当字色"的角色）
    在**画布、玻璃合成底**两种底上各算一遍比值（两种底都要 ≥4.5），不达标就单独给文字拆一档，
    不要去动品牌色本身。复算口径见 [§2.1](docs/design/foundations.md) 的 ⚠️ 段落。

---
## 11. 视觉验收：离屏 golden

**不启第二个 `flutter run`**（会抢 redb 单实例锁，且用户自己的会话热重启即可）。
视觉改动一律走 golden，真机报错也要先在离屏复现。

```bash
flutter test --update-goldens test/design_system_render_test.dart
flutter test test/music_player_render_test.dart
flutter test test/sidebar_collapsed_layout_test.dart      # 布局回归（快，CI 跑）
flutter test --update-goldens -t golden test/sidebar_collapsed_layout_test.dart  # 出图
flutter test --update-goldens -t golden test/shell_chrome_render_test.dart       # 顶栏标题格两态
flutter test test/power_stats_render_test.dart            # 新语言的样板页：11 条含动效与字阶回归
flutter test --update-goldens -t golden test/power_stats_render_test.dart        # 明暗/宽窄/悬停/重播 13 张
```

外壳的验收点是分开的两块：**侧栏**（`sidebar_*`）看 logo、指示条、行末箭头、子项连接线；
**顶栏标题格**（`shell_topbar_*`）看单级标题 / 面包屑各是哪张脸、上级叫法是否跟侧栏一致。
标题格那三张按 `find.byType(DesktopTopBar)` 截，但页面体是个空的 `SizedBox.expand`，
所以产物是整窗尺寸、内容只占顶上 60——看图只看那一条，别以为漏画了。

产物在 `test/goldens/`；改版前的对照基线在 `test/goldens/before/`，
左右拼图在 `test/goldens/compare/`。`test/failures/`（不匹配时 Flutter 吐的 diff 图）
是临时产物，不要提交。

八个必须知道的坑：

1. **有无限循环动画就不能 `pumpAndSettle`**——正在播放行的跳动指示条、`StatusDot` 的
   脉冲、骨架屏的呼吸都永远 settle 不下来，测试直接超时。改用
   `await tester.pump(); await tester.pump(const Duration(milliseconds: 400));`
   或 `advance(tester, steps: 35)` 一小步一小步走（入场级联最后一条要 900ms+ 才起跳，
   中途每一帧都排过版，窄宽度下的溢出才藏不住）。
2. **改窗口尺寸必须 `AppTheme.resetMetrics()`**：`AppTheme.metrics` 是缓存下来的常量，
   真机靠窗口变化回调刷新。测试里先泵一个 const `ScreenUtilInit` 再调它，
   否则拿上一台"窗口"的数排版，报出来的是铺垫造成的**假溢出**。
3. **字体要手动加载**：统一走 `helpers/page_golden.dart` 的 `loadAppFonts()`。
   它加载 MaterialIcons 并把 `PingFang SC` 钉到内置中文上——
   出图环境没有系统中文字体，不钉这一份中文整页变豆腐块（真机由系统字提供，不需要）。
   代价：**golden 里的中文和真机不是同一款字**，验收只看版式不看字形。
4. **悬停要真实指针**：`createGesture(kind: PointerDeviceKind.mouse)` **必须 await**，
   再 `addPointer / moveTo / removePointer`，不然 `MouseRegion` 不触发。
   `onEnter/onExit` 是在**这一帧的 hitTest** 里派发、下一帧才建出来的，
   所以 `moveTo` 之后要连泵两下（`pump()` 再 `pump(时长)`）才读得到状态变化。
5. **`takeException()` 会吞掉 dump**：溢出断言要单独一条 `expect(tester.takeException(), isNull)`，
   别和 golden 混在同一个用例里；golden 用例要 `tags: 'golden'`，CI 用 `--exclude-tags golden` 跳过。
6. **`Get.put` 返回的是"已注册的那个"**：`GetInstance.put` 内部会先 `find`，同类型已经注册过
   就把传进去的新实例丢掉、返回旧的。所以谁往公共铺垫 `registerPageServices()` 里塞
   `Get.put(SidebarController())`，就会把用例里自己配好的那个（收起态、选中项）顶掉，
   出图直接变成另一种布局。要补的依赖在**自己的测试文件里**注册，并且先
   `SharedPreferences.setMockInitialValues({})`——`SidebarController.onInit` 要读持久化栏宽，
   没有假 prefs 第一帧就抛 `MissingPluginException`。
7. **字阶放大档必须进验收矩阵**：把用户的"界面字号"比例顶到 1.6 再跑一遍真实页面，
   每个浮层/悬停态后面补一条 `expect(tester.takeException(), isNull)`。
   只出 1.0 档的图等于没测——[§3.1](docs/design/foundations.md) 那次 `overflowed by 4.9 pixels` 在 1.0 档是**完全看不见的**。
   写法：`AppTheme.fontScaleObs.value = 1.6;` + `addTearDown(() => AppTheme.fontScaleObs.value = 1.0);`
   （`fontScaleObs` 是全局 ValueNotifier，不复位会污染下一个用例）。
8. **时序类 golden 的数据不许拿 `DateTime.now()` 造**：桶的 `timestamp` 一旦跟着真实日期走，
   周几标签、日期标签就会**一周后全部错位**，基线自己变红且看不出是谁改坏的。
   固定基准（样板页用 `DateTime(2026, 10, 13)`，周二）再往后推小时；桩数据给 0 时
   标签函数必须原样返回短标签（[§9.2](docs/design/components.md) 第 2 条）。

---
