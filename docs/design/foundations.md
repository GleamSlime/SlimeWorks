# 设计基础

> 本文件定义颜色语义、尺寸体系、文字角色及主题分层。机器可读令牌仍以根目录 `DESIGN.md` 的 YAML frontmatter 为唯一来源。

---

## 1. 分层：原始色 → 语义角色 → 组件

```
app_colors.dart      原始调色板：色值本身，不含判断
   ↓ 只被下一层引用
app_semantics.dart   语义**角色**（ThemeExtension）：明暗在此一次性解析
app_atmosphere.dart  语义**氛围**（ThemeExtension，✅ 已落地）：背景分层 / 玻璃配方 /
   ↓                  成对渐变 / 水洗档 / 发光——只有渐变和 composite 装饰
app_viz.dart         身份色（图表线成对色）
   ↓ 业务代码只碰这三层
页面 / 组件           AppSemantic.of(context).surface · AppAtmosphere.of(context).glassCard
```

`app_colors.dart` 里的 `LightColors` / `DarkColors` / `AppSurfaces` / `AppBrand` /
`AppStatus` / `AppGlass` **不是给业务代码用的**，它们只负责被上面三层装配。
业务代码写 `isDark ? DarkColors.x : LightColors.y` 就是绕过了这一层，属于待清理项（§11）。

**为什么氛围要单开一档，而不是塞进 `AppSemantic`**：`AppSemantic` 是"角色"层，
它的每个字段都是一条能在 lerp 里插值的颜色；氛围层的主体是 `LinearGradient` /
`RadialGradient` 和一个 `List<BoxDecoration>`——`lerp` 对渐变只能整条换（现
`accentGradient` 就是这么处理的），塞进角色层会让主题过渡出现"颜色在动、渐变在跳"的
错位。分档之后调用点仍然是两行、两个入口，不存在第三套取色姿势。

`style_tokens.dart` 是**采集自参考实现的令牌底料**（`DesignPalette` / `DesignRadius` /
`DesignShadow` / `DesignType` / `DesignSpace` / `DesignFont`），**故意不接进运行时**：
它只被样式总览页 `style_showcase_screen.dart` 消费，用来对照"参考值 vs 我们的值"。
不要把它当第二套运行时主题用，也不要为了"统一"把它焊到 `AppSemantic` 上。

---
## 2. 取色入口：`AppSemantic`（角色）+ `AppAtmosphere`（氛围）

```dart
final s = AppSemantic.of(context);   // 或 context.semantic.surface
final a = AppAtmosphere.of(context); // 背景层 / 玻璃配方 / 渐变——✅ 已落地
final m = AppTheme.metrics;
```

两档都以 `ThemeExtension` 注册进 `ThemeData`，因此随明暗自动切换、参与主题过渡动画、
调用点不需要 `brightness` 分支。

**v2 的取色分界线**：一个颜色如果是"这块面是什么用途"的答案（字、描边、选中底、报错），
走 `s.`；如果是"这块面用什么材质画"的答案（玻璃着色、顶缘高光、氛围投影、成对渐变），
走 `a.`。`AppViz`（§2.6）管图表身份。三档之外不许再有第四种取色入口。

### 2.1 角色表（现行值）

每一档都能在代码里逐一对上（`app_semantics.dart` / `app_colors.dart`），不再有"目标值 vs 现状"的分叉。

**表面与描边**

| 角色 | 亮色 | 暗色 | 用途 |
|---|---|---|---|
| `canvas` | `#F6F6F4` | `#111110` | 氛围层的**实底替身**：不画氛围层时（移动端、低端窗）用它 |
| `surface` | `#FFFFFF` | `#1A1A19` | 实色密度面：列表行 / 选中卡 / 菜单 / 输入框 |
| `surfaceRaised` | `#FFFFFF` | `#222220` | 二级实色：卡片内嵌块 / 浮起菜单 |
| `surfaceSunken` | `#EFEEEA` | `#131312` | 下沉面：输入框底 / 图标占位底 |
| `surfaceHover` | `0x0A000000` | `0x12FFFFFF` | 悬停水洗（方向见 §2.2） |
| `surfaceActive` | `0x14000000` | `0x1CFFFFFF` | 按压态 |
| `hairline` | `0x141A1917` | `0x14FFFFFF` | 发丝分隔线：实色面之间 |
| `border` | `#E5E3DE` | `#2A2A28` | 实色面描边 |
| `borderStrong` | `#D2D0C9` | `#3D3D3A` | 强描边：需要边界感处 |

> 表面阶梯整体换成**暖中性**：冷灰画布会把琥珀压成脏黄，暖底才读得出"纸面 + 一层光"。

**文字（暖中性墨阶，四档都按对比度下限取）**

| 角色 | 亮色 | 暗色 | 用途 |
|---|---|---|---|
| `textPrimary` | `#1A1917` | `#F5F5F3` | 主文字、大数字、图标默认色 |
| `textSecondary` | `#57554F` | `#A3A39E` | 次级文字 |
| `textTertiary` | `#6E6C66` | `#84847E` | 说明文字、分组标签 |
| `textDisabled` | `#A3A199` | `#57574F` | 禁用 |

> 弱化字一律写成 `textPrimary.withAlpha(140 / 120 / 90 / 160)` 这类水洗，不进角色表：
> 它们表达的是"同一个墨的不同在场程度"，拆成四个命名色反而丢掉这层关系。

**强调色（琥珀）**

| 角色 | 亮色 | 暗色 | 用途 |
|---|---|---|---|
| `accent` | `#B4791F` | `#E9B45C` | 选中指示、滑轨游标、进度终点、刷新闪烁、图表线 |
| `accentSolid` | `#96631A` | `#96631A` | **要压白字的实心底**（胶囊、徽标、选中底） |
| `accentOn` | `#FFFFFF` | `#FFFFFF` | 强调实心底上的文字——配对对象是 `accentSolid`，不是 `accent` |
| `accentText` | `#8A5A12` | `#E9B45C` | 正文里的强调字、选中文字 |
| `accentContainer` | `#F6EBD6` | `#2A2114` | 选中底 / 图标底 |
| `accentContainerBorder` | `#E6D5B5` | `#3A2E1A` | 选中卡描边 |
| `accentGradient` | `#B4791F → #C99234` | `#E9B45C → #D9A441` | 渐变标题那类"吃 LinearGradient 的老签名" |

⚠️ **"实心底 + 白字"是算过的**：白字压 `#B4791F` 只有 **3.69:1**（AA 正文要 4.5:1），
压 `#96631A` 是 **5.13:1**，所以实心底单独一档，且明暗同值（暗色下按钮是"深琥珀 + 白字"）。
唯一主按钮的底是 `AppBrand.glow`（`#F2C97A`）配深墨字，不走这一档。

⚠️ **强调色文字是第三条线**：`accent` 压暖白画布只有 **3.42:1**，正文强调字要单独取
`accentText`（`#8A5A12`，压画布 **5.49:1**）。非文字用途（线/游标/图标/洗底）按 WCAG
只卡 3:1，`accent` 本来就够，**不跟着深**。任何新加的实心底都要回
`AppTheme._ensureContrast()` 走一遍（§2.3）。

**遮罩 / 投影 / 玻璃**（玻璃配方本体在 §2.9，这里只列角色层保留的那几项）

| 角色 | 亮色 | 暗色 | 用途 |
|---|---|---|---|
| `scrim` | `0xB3000000` | `0xB3000000` | 模态遮罩 |
| `shadowKey` | `0x1A0F172A` | `0x40000000` | **全站唯一**那层弥散阴影（§2.4） |
| `glassTint` | `0xCCFFFFFF` | `0xCC161922` | 玻璃卡着色 |
| `glassPanelTint` | `0xE6FFFFFF` | `0xD8161922` | 常驻面板（侧栏/顶栏） |
| `glassBorder` | `0x80E5E3DE` | `0x20FFFFFF` | 玻璃发丝描边 |
| `glassBlur` | `24`（`AppGlass.blurMedium`） | 同 | 背景模糊半径 |

> `glassHighlight`（顶缘高光）在材质层 `AppAtmosphere`，不在角色层：它是"这块是什么做的"，
> 不是"这块报告了什么"。

### 2.2 状态层方向：**水洗永远朝"看得见"那侧走**

这是本项目踩过最深的一个坑，值得单独写死。

- 亮色侧表面本来就是白（`#FFFFFF` 实色面 / 近白的氛围渐变），再叠半透明**白**是零反馈。
  历史上 `lightSurfaceHover = 0x2DFFFFFF` 正是这个值——卡片、列表行、菜单在亮色模式
  下**完全没有悬停**。现改为半透明黑，压白得 `#F5F5F5`、压氛围得 `#EDE4EA` 一带，依旧透得下去。
  **v2 不换方向**：氛围层再花，水洗这条仍朝"压深"走；玻璃面上的水洗则走 `a.glassHighlight`
  提亮那一档（§7.2），不要在同一张卡上既压深又提亮。
- 暗色侧表面比白暗，所以继续用**提亮**的白水洗。
- 两侧方向相反是有意为之，不是不一致。

配套两条硬规则：

1. **状态层必须是半透明的**，因为它画在内容**之上**（实心色会把文字整个盖掉）。
   `Hoverable` 用 `Stack` 三层：底色在下 → 内容 → 状态层在上并 `IgnorePointer`。
2. **半透明色不能进 `Color.lerp` 的端点**。骨架屏原先 lerp 到 `surfaceHover`，
   alpha 一起被插值，最亮一帧直接消失；端点必须换成实心色（现用 `surfaceRaised`）。

### 2.3 强调色的对比度下限

琥珀这一档已经按 §2.1 的两条实测线拆好（`accent` 3:1 / `accentText` 与 `accentSolid` 4.5:1）。
**用户自选强调色**仍要过 4.5:1：`AppTheme._ensureContrast()` 在填进 `semantic.accent` 前按底色压深/提亮。

一个必须知道的例外：设置页第一档"跟随主题"是**哨兵值**而不是真颜色
（`AppTheme.kFollowThemeAccent`）。它代表"用语义层自己那档琥珀"，硬把一颗真色值送进
`_ensureContrast` 会在暗色档被提成中灰，所以 `_applyCustomization` 里对它短路，
直接把语义层自己的 `accent` 填回去。加新"语义档"强调色时照这个模式办，不要塞真色值。

### 2.4 投影：全站只有**一层**弥散阴影

Native 的层次靠 1px 实心描边 + 半透明底拉开，投影只负责"离地一点点"。
叠第二层环境投影会让卡片读成"贴了张纸上去"，所以 `shadowAmbient` 已删除，
`AppSemantic.elevation()` 与 `AppAtmosphere.cardShadow()` 各只返回一层。

**实色面与浮层（五档）**

| 档位 | y / blur / spread | 用途 |
|---|---|---|
| `none` | 0 | 贴平 |
| `raised` | 1 / 2 / 0 | 微浮：侧栏选中卡、静止实色卡 |
| `card` | 1 / 3 / 0 | 实色卡悬停 |
| `floating` | 10 / 15 / -3 | 悬浮工具条、命令面板 |
| `overlay` | 20 / 25 / -5 | 弹窗 / 菜单 |

停靠类控件（如底部播放条）要把 y 翻成负值，向下的影子落在窗口外等于没有。

**玻璃卡（两档）**

| 档 | y / blur / spread | 色 | 用途 |
|---|---|---|---|
| `rest` | `scaleW(6)` / `scaleW(18)` / 0 | `shadowKey` | 静止玻璃卡 |
| `lifted` | `scaleW(12)` / `scaleW(32)` / 0 | 同 | 悬停、选中、被事件点亮 |

- 投影的 y/blur **可以**吃 `scaleW`（投影跟窗口一起长是合理的），这和 §3.3 禁止
  **描边**吃 `scaleW` 是同一条规则的两面：线要保住物理像素，影子要保住透视感。
- **事件驱动发光**是同一档投影的连续抬升，不是加一层（[§5.5](motion.md) 数据事件面）。
- 玻璃的描边**恒定**（`glassBorder`，`strokeUltraThin`），hover 不升粗——粗描边会吃掉
  卡内可用宽度，而玻璃卡本来就是拿来放数据的。要升就升发光与投影那两档。
- ⚠️ 旧的"**描边优先于投影**"从此只约束实色面：玻璃面的层次来自
  **顶缘高光 + 一层弥散阴影**两件事，描边只负责"这块玻璃有边"。
- **投影画在裁剪层外**：圆角、展开动画与滚动视口只能裁剪内容，投影由外层 `DecoratedBox` /
  `BoxShadow` 绘制；`AnimatedSize` / `SingleChildScrollView` 等容器需显式 `Clip.none`
  或使用无裁剪过渡，避免把 Toast / Message、菜单与浮层的圆角投影切平。

### 2.5 状态色族（主色只并了 info 一支，容器底换了合成口径）

每个状态给两档：**主色**（点、图标、图表线）和**容器上的文字色**。
文字必须单独压深/提亮：状态主色是给"点"用的，直接拿它当小字号文字，
亮色下 `#00BB7F` 在白底只有 2.4:1，读起来是一片糊。

| 角色 | 亮 `.color` | 亮 `.onContainer` | 暗 `.color` | 暗 `.onContainer` |
|---|---|---|---|---|
| `success` | `#00BB7F` | `#004E3B` | `#00BB7F` | `#5EEAD4` |
| `warning` | `#EDB200` | `#733E0A` | `#EDB200` | `#FCD34D` |
| `danger` | `#E40014` | `#9F0712` | `#FF6568` | `#FFB4B6` |
| `info` | `#715FFD` | `#4D179A` | `#9C8CFF` | `#D6BBFE` |
| `neutral` | `#737373` | `#404040` | `#A1A1A1` | `#D4D4D4` |

容器底与描边从主色派生，**不要手写 `withAlpha`**：
`role.container` = 主色 @ 10%（亮）/ 16%（暗），`role.containerBorder` = @ 22%（亮）/ 28%（暗）。
暗色浓度更高，否则在深灰表面上看不出层次。同一档浓度也是 §2.1 `accentContainer` 的算法，
以及胶囊水洗的写法（`c.withAlpha(暗 46 / 亮 34)` 底、`c.withAlpha(暗 90 / 亮 70)` 描边）。

⚠️ **2026-10-14 的修正：`role.container` 在返回前先跟画布合成成实色**（`AppStatus.container`
里 `Color.alphaBlend(主色@浓度, canvas)`），描边 `containerBorder` 仍然留半透明。
原先那层 10% 半透明洗底在 v1 的纯白画布上等价于一个固定浅水洗，v2 画布换成暖底 + 四团色团之后，
**同一档 `warning.container` 会随背后色团漂**：账本首页"有 N 笔邮件账单等你确认"横幅实测
`#733E0A` 压在横幅底上，v1 是 **7.82:1**，迁移后那片底被氛围紫染成 `(178,159,148)`，只剩
**3.42:1**——AA 正文要 4.5，整条横幅的文字直接不合格。合成成实色后回到 **6.83:1**
（出图复验：横幅带 `(242,226,205)` 已是不透明）。十档配对全测（`onContainer` vs 合成后的 container）：

| | warning | danger | info | success | neutral |
|---|---|---|---|---|---|
| 亮 | 6.83 | 5.85 | 8.11 | 7.44 | 7.65 |
| 暗 | 8.78 | 8.26 | 7.91 | 9.20 | 8.98 |

> 为什么只合成 container 不合成 border：描边是**贴在自己那块水洗上**的发丝线，量的是 3:1 那条线
> （图形/边界），半透明让它能顺着所在卡的深浅走，不会在玻璃卡上显出一条硬边。文字底是**承字的面**，
> 承字的面颜色不能随背景漂——这是 §10 规则 26 的同一件事。

> `danger` 只用于**破坏性**操作（删除、从库中移除）。收藏/喜欢这类"选中"状态
> 用 `accent`，不是红——原先播放器里两处 `Colors.redAccent` 就是这个口径错位。

🚩 **v2 明确：涨跌 / 多空 / 峰谷不是状态，是身份。** 试验页那套绿 `#0CA678`、
粉 `#F06E81`、橙 `#FF855A`、青 `#1B8FB5` **不进 `AppStatus`**，它们和 `violet` 一起
归 `AppAtmosphere` 的方向色与渐变端点（§2.9.2）。理由很实际：`success` 的 `#00BB7F`
和"用电量上涨"的绿是两个语义，硬合成一档会让"抓取成功"和"消耗变多"在界面上同色；
`danger` 的红和"读数下降"更是相反的意思。判据一句话——**这块颜色在报告"好不好"还是在报告"往哪走"**，
前者上状态族，后者上身份档。

### 2.6 身份色板 `AppViz`：图表和图标底，不进语义层

概览/监控类页面里并排的卡片需要一个"身份"来区分（CPU 是天蓝、内存是暖橙…）。
这些色相**不是语义角色**——既不是"成功/危险"，也不是"强调"——所以单列一档
（`app_viz.dart` 的 `AppVizSet.light` / `.dark`），**别塞进 `AppSemantic` 冒充状态色**。

一个 `AppViz` = `base`（主线/图标色）+ `to`（渐变终点），成对出现：
图标底的水洗色、折线本身、折线末端那个圆点共用同一个身份。

用法固定三件套：图标底 `viz.base.withValues(alpha: 暗 0.18 / 亮 0.12)`、
图标 `viz.base`、图表线 `viz.gradient`。**身份色只出现在图标底和图表里，不做卡片描边、不做按钮底。**

**v2 的分工**：`AppViz` 管"这张卡是谁"（CPU/内存/流量…），`AppAtmosphere` 的方向档
管"这个数往哪走"（涨/跌/越过阈值）。两档都是成对色，都不进角色层；
新页面要加身份优先扩 `AppVizSet`，要加方向优先扩 `AppAtmosphere`，不要就地取 hex。

---

### 2.7 媒体层 chrome：唯一一族**故意不跟主题走**的取色

封面卡、看图器、播放器、朗读页压的是照片/视频/专辑图，底色由内容自己决定。
这里的字必须与任意画面对抗，所以暗色下是白、亮色下**还是白**——拿 `textPrimary` 去顶封面，
切到亮色主题就变成白字白底。历史上这族色一直写成 `Colors.white70` / `Color(0x18000000)`
散在 widget 里，现在一律走 `AppSemantic` 上的 getter（底层是 `app_colors.dart` 的
`AppMediaChrome`，全是 `const`，不参与 `lerp`，也不给"顺手调暗"留口子）：

| 角色 | 值 | 顶替掉的写法 |
|---|---|---|
| `s.onMedia` | `#FFFFFFFF` | `Colors.white` |
| `s.onMediaSecondary` | `#B3FFFFFF` | `Colors.white70` |
| `s.onMediaTertiary` | `#99FFFFFF` | `Colors.white60`、`Colors.white54`（两档已并成一条，5 个透明度单位分不出） |
| `s.onMediaFaint` | `#61FFFFFF` | `Colors.white38` |
| `s.onMediaWash` | `#1FFFFFFF` | `Colors.white12`（悬停/选中水洗） |
| `s.onMediaInk` | `#FF0A0A0A` | 恒白底上的深墨字：看图器改名框、白实心按钮、白色磨砂工具条。原 `Colors.black87` 那一档要保浓度就写算式 `s.onMediaInk.withValues(alpha: .87)` |
| `s.mediaStage` | `#FF000000` | 看图/播放舞台底、`Colors.black.withAlpha(n)` 的基准 |
| `s.mediaScrimTrace/Soft/Medium/Strong/Foot/Veil` | `#18/#22/#8A/#DE/#AA/#BB` 前缀 | 封面遮罩渐变、`black54`≈Medium、`black87`≈Strong |
| `s.immersivePanel` / `s.immersiveBorder` | `#6B000000` / `#26FFFFFF` | 沉浸式黑玻璃浮层与其白 15% 描边 |
| `s.onStatusBadge` | `#FFFFFFFF` | **实心**状态底上的字/图标；半透明容器底仍用 `AppStatusRole.onContainer` |

自定义透明度不许往邻近档上靠，走算式形式保像素一致：`s.onMedia.withAlpha(220)`、
`s.mediaStage.withValues(alpha: .35)`。**取色入口仍然是 `s.`**——业务不需要知道它不跟主题走。

⚠️ **chrome 要成对换，不能只换底**：一处底色落进这一族（恒白输入框、白实心按钮、
白色磨砂条），它的**字/图标也必须同时落进 `onMediaInk`**——底恒白而字取 `textPrimary`，
切到暗色主题就是白字白底。这一类是收编时最容易漏的半个转换，判据只看"底跟不跟主题翻"。

### 2.8 成套但不进语义层的三块

同一批迁移里冒出来的另两类：一处一处看像噪音，成套看才发现是"一整套"。

- `s.iconWashAccent` / `s.bubbleSelf` + `s.bubbleSelfOn`（`AppBrandWash`）：品牌紫的图标底水洗与
  我方聊天气泡。这两族**必须按主题分档**——同一条 12% 紫洗压白卡刚好、压暗面几乎看不见。
- `s.terminal`（`AppTerminalPalette`，11 对亮暗）：日志控制台是一整套代码编辑器
  配色。不走 `surface/textSecondary`：界面语义色一改，日志正文跟着失层次，那格也不再像终端。
- `AppReaderPaper`（5 档纸张）：阅读页正文底色是**用户选的**内容主题，选了羊皮纸就一直是羊皮纸，
  不跟明暗翻。两处阅读器共用这一份清单，预设与默认值只有一处出处。

### 2.9 氛围层 `AppAtmosphere`：材质档

这一档回答"这块东西**是什么做的**"（玻璃、轨道、空槽、氛围底），角色层回答"这块区域
**报告了什么**"。渐变只能待在这层：角色层每帧走 `ThemeExtension.lerp`，把渐变塞进去
只会在明暗切换的动画里整段跳变，所以 `lerp` 里按 t 取半、不做补间。

#### 2.9.1 背景：暖白对角底 + 两团色团

```
一层 LinearGradient(topLeft → bottomRight)
  亮：#F8F8F6 → #F6F6F4 → #F5F4F1 → #F3F2EE   stops 0 / .35 / .70 / 1
  暗：#121211 → #111110 → #131312 → #101010   stops 0 / .38 / .72 / 1
+ 两团 RadialGradient
  顶部冷雾 #DCE5EB（暗档 alpha 0x2E）、右上琥珀暖光 #F2C97A（亮 0x59 / 暗 0x38）
```

- **`BoxDecoration` 只吃一个 gradient**，所以分层交给页面/外壳叠 `Stack`，
  色板只交 `List<BoxDecoration>`（`backgroundLayers`）——越靠后越浮在上面。
- 这一层永远 `IgnorePointer`：纯装饰不参与命中。
- **只画一次**，画在外壳（§7.4）。页面再画一层就是两张氛围皮叠在一起，滚动时色差会漂。
- 透明端用**同色 alpha 0** 而不是透明黑：后者在径向插值里会经过一圈发灰的边，
  暖光叠在暖白上尤其明显。
- 色团只有两团：v2 那四团（暖橙/天蓝/薰衣草/粉）各自带一个色相，与"单一琥珀"直接冲突。

#### 2.9.2 方向色与强调档（成对，明暗各一档）

| 档 | 亮 | 暗 | 用途 |
|---|---|---|---|
| `accent` | `#B4791F` | `#E9B45C` | 游标、进度终点、刷新闪烁（= `AppSemantic.accent`） |
| `accentDeep` | `#8A5A12` | `#C99234` | 渐变中间档、峰值徽章、选中态 |
| `rise`（绿） | `#0CA678` | `#3FD19C` | 正向增量、上涨柱 |
| `fall`（粉） | `#F06E81` | `#FF8DA0` | 负向、下降柱、空头标记 |
| `warm` | `#C99234` | `#D9A441` | 轨道起点、被越过的档位 |

> `accent` 与角色层的 `accent` 是**同一个值的两个名字**（同一个 `AppBrand` 常量），
> 用户自选强调色时由 `AppTheme._applyCustomization` 一并顶掉，两处不会分叉。
> `cool`（青）已删除：横幅渐变改用琥珀三档 `bannerStops`。

#### 2.9.3 成对渐变：六档，全是"同一个动作的起收点"

| 档 | 色标 | 方向 | 用途 |
|---|---|---|---|
| `trackFill` | `warm → accentDeep → accent` | 左→右 | 滑轨已填充段：档位越高越深 |
| `banner` | `#96631A → #B4791F → #C99234` | 左→右 | 事件横幅（琥珀三档） |
| `progress` | `rise → accent` | 左→右 | 进度条 |
| `spark` | `warm → accentDeep → accent` | 左→右 | 迷你趋势线 |
| `peakBar` | `accent → accentDeep` | 下→上 | 峰值柱 |
| `underline` | `warm → accent` | 左→右 | 卡片底缘那条身份线 |

**三条硬规矩**：① 渐变只在**氛围层 / 图表填充 / 轨道与进度填充**三处出现（§0.4）；
② 端点必须成对给，**不许在页面里现拼色标**（`colors: [x, y]` 出现在页面就是债）；
③ 零宽盒上不挂 gradient——Flutter 会在零尺寸 shader 上断言。

#### 2.9.4 静止档：轨道、胶囊、空槽、基线

| 档 | 亮 | 暗 | 用途 |
|---|---|---|---|
| `glassHighlight` | `#FFFFFF`@200 | `#FFFFFF`@26 | **顶缘高光**（两端 alpha 0、中间全值） |
| `trackRest` | `#261A3A`@22 | `#FFFFFF`@28 | 轨道未填充段 |
| `chipRest` / `chipRestBorder` | `#FFFFFF`@170 / @200 | `#FFFFFF`@24 / @38 | 未选中档位胶囊 |
| `slotRest` | `#FFFFFF`@70 | `#FFFFFF`@16 | 空槽（榜单未填满那几格） |
| `baseline` | `#261A3A`@40 | `#FFFFFF`@46 | 柱状带基线 |

#### 2.9.5 玻璃卡与发光

`a.cardShadow()` 的几何与"发光就是同一档投影的连续抬升"见 §2.4；顶缘高光的画法
（比下沿亮的一道线，去掉"塑料贴片"感）见 §7.2。磨砂那层**不重写实现**，
`GlassSurface` 已经是全站收敛后的那一份（本期补上了顶缘高光），氛围档只提供
tint/border/highlight 三个值。

---
## 3. 尺寸令牌：`AppTheme.metrics`

```dart
final m = AppTheme.metrics;
BorderRadius r = m.radiusCard;   // 注意：radius* 是 BorderRadius，不是 double
double sp = m.kSpace16;
```

- **圆角族：只有 24 / 26 / 28 三档大圆角 + pill**（调用点用语义档，不要记数字）：

  | 档 | 值 | 用在 |
  |---|---|---|
  | `radiusCard` | 24 | 卡片 / 列表项 / Hero 面板 |
  | `radiusPanel` | 26 | 面板 / 分栏容器 |
  | `radiusOverlay` | 28 | 弹窗 / 抽屉等浮层 |
  | `radiusPill`（= `radiusControl` = `radiusField`） | 999 | 按钮、输入框、胶囊、徽标、滑轨游标 |

  ⚠️ **明确禁止 12~16 这一段中间档**：那是"贴了块不透明板子"的观感来源。
  密排小卡不再降档——降档会得到一版"卡片有的厚有的薄"。

  ⚠️ 数值档 `radius2…radius40` / `radius100` / `radius999` 仍在，但**已全部变成上面四档的别名**
  （≤22 → 24、25 → 26、28/32/40 → 28、100/999 → pill），不再有独立取值。
  S3 组件上收时逐个改写为语义档，改完即删。

- **间距**：`kSpace1/2/3/4/5/6/8/10/12/14/16/18/20/24/32/40/44/48/56/64/80`
  （别名 `paddingSmall/Medium/Large/XLarge`、`spacingSmall…`）
  ⚠️ **没有 `kSpace26/36/96`**，超出档位用 `scaleW(n)`
- **字号**：`fontSize9/10/11/12/13/14/15/16/17/18/20/22/24/28/32/36/48/72`
- **图标**：`iconSize12/13/14/15/16/18/20/22/24/28/32/40/44/48/64/96`（**没有 38**）
- **描边宽度**：`strokeUltraThin`(0.5) · `strokeHairline`(1.0) · `strokeThin`(1.5) ·
  `strokeRegular`(2.0) · `strokeEmphasis`(2.5) · `strokeBold`(3.0)——这六档是**固定值，
  不吃 `scaleW`**（原因见 §3.3），别在调用点裸写 `width: 0.5` / `strokeWidth: 2.5`，
  也别写 `width: scaleW(1)`：后者看着像走了尺寸口径，实际是把"1 这条线"塞进了宽度族，
  窗口一放大描边就跟着变粗。
  **覆盖范围是四个入口**：`Border.all(width:)`、`BorderSide(width:)`、
  `Divider(thickness:)`、`Paint()..strokeWidth` 与 `CircularProgressIndicator(strokeWidth:)`。
  口径：`grep -rn "Border\.all(\|BorderSide(\|strokeWidth\|thickness:" lib/ --include='*.dart' | grep -E "(width|thickness|strokeWidth)[=:] *(scaleW\()?0?[0-9]"`
  剩下的应当只有图表画笔（§2.6 的 `AppViz` 那类：仪表盘环 6、十字线 0.8 这类跟几何走的量）。
  `strokeEmphasis` 是给"2.0 压在封面上细成一条线、3.0 又太笨"那档进度环/选中环的

### 3.1 两族尺寸：宽度族 vs 字号族（最贵的一个坑）

| 族 | 函数 | 受什么影响 | 用在 |
|---|---|---|---|
| 宽度族 | `scaleW(n)` / `scaleH(n)`，`m.kSpace*`、`m.radius*` | 只跟**窗口宽度** | 间距、尺寸、圆角、描边、图标盒 |
| 字号族 | `scaleS(n)` → `scaleSWithUserFont(n)`，`m.fontSize*`、`m.iconSize*` | 窗口宽度 **× 用户的"界面字号"比例（0.5–2.0）** | 文字、跟随文字的图标 |

**一个容器里不能混用两族**。真实事故：收起态图标条只有 75 设计像素宽，
图标原先走字号族的 `fontSize22`，于是"栏宽不动、图标跟着字体长"，字号比例只要不是 1
就把那一行顶破（`RenderFlex overflowed by 1.1 pixels`）。修法是把图标盒整体换成宽度族
`scaleW(22)`。同理，macOS 三颗窗口灯也只跟 `scaleW`——系统的红黄绿从不随字体变大。

规则：**会随用户字号变长的东西，不能塞进一个宽度固定的窄栏里。** 窄栏（图标条、
工具栏、状态条）内的一切尺寸走宽度族。

推论（同一条坑的第二次发作）：**行尾那簇附属内容必须封顶。** 侧栏主行的标签是
`Expanded`（会被压），后面跟的计数徽章 / 状态点 / 版本号是 `Text`（不会被压），
于是字号比例 2.0 时版本号自己就能吃掉整行——`A RenderFlex overflowed by 15 pixels`。
一律套 `ConstrainedBox(maxWidth: m.kSpace56) + ClipRect`（上限走宽度族，跟行宽同比），
并且源头的 `Text` 自己写 `maxLines: 1, overflow: ellipsis`。**宁可截断，不许顶破。**

推论（第三次发作，v2 立档）：**图表浮层是"字号族内容 + 宽度族画布"的正面冲突，必须让浮层逃出画布。**
浮层的字取 `m.fontSize*`（吃用户字号），它挂在图表的绘制盒上（`scaleW(126)` 之类，不吃字号），
于是字号一放大就报 `A RenderFlex overflowed by 4.9 pixels on the bottom`。修法不是在盒子里缩字，
而是让浮层**不受画布高度约束**——`SingleChildLayoutDelegate.getConstraintsForChild` 返回
`BoxConstraints(maxWidth: constraints.maxWidth)`。两个坑叠在这里：

1. `constraints.loosen()` 只松掉 min，`maxHeight` 还留着画布那一档；
2. `copyWith(maxHeight: null)` 是"**保持原值**"，不是无穷——必须重新构造 `BoxConstraints`。

浮层本来就该盖在图表外面（父 `Stack` 是 `Clip.none`），所以高度这一档不给上限。
**验收姿势（写死）**：任何带文字浮层的组件，必须有一条 `AppTheme.fontScaleObs.value = 1.6` 的
用例并 `expect(tester.takeException(), isNull)`；只看 1.0 档的出图等于没测（§11 第 7 条）。

**例外档：展示型数字走宽度族。** Hero 大数字是 `scaleW(52)` + `letterSpacing: scaleW(-1.5)`，
小数位 `scaleW(24)`——它和面板一起长，**不跟用户字号长**。理由：这块数字在版式里是图形不是正文，
让它吃字号会把整块 Hero 顶变形，而读屏幕的人真正需要放大的是正文。
约束：这类数字必须待在宽度有界的容器里，并且**必须有 1.6 字阶回归兜底**（因为同卡内的
说明文字会放大，数字不放大，两者会互相挤）。判据一句话——**这串数字是"看量级"的还是"读内容"的**，
前者走宽度族（`display-number` / `metric`），后者走字号族。

### 3.2 为什么宽度类尺寸要 `scaleW` 而不是 `const`

`scaleW(w) = ScreenUtil().setWidth(w * _adaptiveScaleFactor())`，按**当前窗口宽度**折算。
写死 `const _kSidebarWidth = 220.0` 的话窗口缩小侧边栏不会跟着收，所以这类值要写成
`double get _kSidebarWidth => scaleW(220);`——**用 getter，不是 const**。

规范：禁止裸数字和 `int.w`；`AppTheme.metrics` 里没有的档用 `scaleW()`。

### 3.3 高/低分辨率与 DPI：**"看着差不多大"怎么成立**

两条独立的通道，别混：

1. **物理 DPI**（1× / 2× Retina / 4K）：Flutter 的 `devicePixelRatio` 已经把逻辑像素
   折算成物理像素，**这一层不需要项目做任何事**。要防的是"1 物理像素"的东西被抗锯齿
   冲淡——发丝线一律 `width: 1` 固定值（写成 `m.strokeHairline`，别写 `scaleW(1)`，
   主题构建器里那批 `scaleW(1)` 是历史遗留、已收编），**不要写 `1.w`**（缩放后不足 1 物理像素就糊成灰边）。
2. **窗口尺寸**（同一台机器把窗口拖大拖小）：由 `_adaptiveScaleFactor()` 处理，
   它按 `ScreenUtil().screenWidth` 分档给 `scaleW` 一个 0.94–1.14 的放大系数，
   窄窗（<600）反过来收到 0.94–1.0。字号族再叠一档 `_adaptiveFontScaleFactor()`，
   **放大只吃 70%、缩小只吃 60%**——这是"看着差不多大"的关键：
   窗口翻倍时字不跟着翻倍，否则大屏上全是标题。

由此定三条口径：

- **控件高度、间距、图标盒**：宽度族，随窗口线性走（1920 档约 +8%，1366 档约 +12%）。
- **文字**：字号族，随窗口**亚线性**走，且吃用户字号比例。
- **发丝线/描边**：固定 1 逻辑像素，不吃任何缩放。

🔧 **待落地**：`_adaptiveScaleFactor()` 目前只分四档且上限 1.14，超宽屏（2560+）
与 4K 物理 2× 下仍偏小；外壳改造时一并把档位补齐，并把 `collapsible_sidebar.dart`
里残留的 `1.w` 收掉。

### 3.4 侧栏宽度

- 展开态：`SidebarController.expandedWidth`，用户可拖，默认 240、范围 160–420（设计像素），
  且**不超过窗口宽度的 45%**。
- 收起态：图标条固定 75 设计像素。
- 存的值是设计像素，渲染仍走 `scaleW`，所以窄窗自动收缩的行为不变。

---
## 4. 文本角色：`AppTextStyles`

**字族**：**系统字体**（macOS/iOS 的 SF、Windows 的 Segoe UI、Android 的 Roboto），
应用不再给西文挂主字族；中文走系统（`PingFang SC` → `Hiragino Sans GB` → `Microsoft YaHei`
→ `Noto Sans SC`），最后兜底到内置的 `FZLanTingYuanS-EB-GB`（headless 出图、精简过的
Android 字库全落空时由它兜底，否则整页中文变豆腐块）。定义在 `AppTheme._fontFamilyFallback`，
**主字族留空** = 交给引擎取平台默认。

`Inter` 四档资产**已从仓库删除**：三棵实验室豁免树（`motion_lab` / `interaction_lab` /
`surface_lab`）一并改吃系统字体，它们的 `SvFont` / `IlFont` / `LabFont` 现在只留
`fallback = ['PingFang SC']` 与 `tabular`。参考稿量死的容器几何（岛的宽高、胶囊、卡片）
一律不动，放不下时让文字自适应：单行内容用 `FittedBox(fit: BoxFit.scaleDown)` 缩字号，
可折行的内容按容器宽排完再整体等比缩，位置由内容撑出来的读数（正文行数、标签宽）
跟着字形走。

**字重政策**：`w400` 正文 · `w500` 行标题/按钮/标签/大数字 · `w600` 小节与卡片标题 ·
`w700` 只给徽标胶囊里的字。仍然不放开 w800/w900。

**数字排版**：展示型数字与徽标一律开 `FontFeature.tabularFigures()`（等宽数字，
滚动补间时不左右跳）；大数字用 **medium 而不是粗体**——字号一大，w600 的笔画在暖白底上
会糊成一团墨。单位尾巴单独一档（**40% 字号 + 次要字色**），别让单位继承父级正文样式。

所有角色都从 `textTheme.bodyMedium` 派生（`_role()`），**不能裸 `TextStyle(...)` 构造**——
裸构造会丢 `fontFamily` 和回退清单，中文会静默落到引擎兜底字上。

| 角色 | 字号 / 字重 / 色 | 用途 |
|---|---|---|
| `pageTitle` | `headlineMedium` | 页面主标题（外壳里由面包屑承担，见 §6.3） |
| `sectionTitle` | 15 / w600 / textPrimary | 小节标题（原 12 种变体统一到此） |
| `cardTitle` | 13 / w600 / textPrimary | 卡片标题 |
| `rowTitle` | 13 / w500 / textPrimary | 列表行标题 |
| `body` | 13 / w400 / textSecondary | 正文 |
| `caption` | 11 / w400 / textTertiary | 次要说明 |
| `overline` | 10 / w600 / textTertiary / +0.9 字距 | 分组标签 |
| `metric` | 36 / w500 / textPrimary / height 1.1 / `-0.6` 字距 / 等宽数字 | 数据大屏数字 |
| （未落地）Hero 96 / 64 两档大数字 | — | Native 参考里有 96 / 64 / 36 三档，本期只落地了 36 这一档；需要更大数字时先补角色再改调用点 |
| `badge` | 10–11 / w700 / 状态或强调色 / `+0.8~1.2` 字距 / 等宽数字 | 胶囊徽标、LIVE、W/L 计数、档位名 |
| `mono` | Menlo 12 / textSecondary | 日志、路径、代码 |

`rowTitle` 与 `cardTitle` 只差一档字重：整页卡片标题要撑住区块，列表行里几十条同名行
用 w600 会糊成一片黑。

⚠️ `mono` 的 Menlo 是 **macOS 字体**，但整块终端/日志区是跨平台成套的：`AppTheme._monoFontFamilyFallback`
已排好 `Consolas`(Win) → `DejaVu Sans Mono`/`Liberation Mono`(Linux) → `monospace`，
字族名单收口在这一处。**不要在调用点手写 `fontFamily: 'Menlo'`**，那等于绕过回退清单。

⚠️ **`TextStyle` 在组件主题里是整条替换，不是叠加**。`ButtonStyle.textStyle`、
`dialogTheme.titleTextStyle`、`popupMenuTheme.textStyle`… 一共 20 处，裸写就会把
主题字阶的 `fontFamily` 丢掉（表现是：只有按钮和菜单里的中文是豆腐块，其余正常）。
统一走 `AppTheme._font(...)` 和 `_buttonTextStyle()`。

⚠️ 反过来说，**裸 `TextStyle(...)` 在 `Text` 里且 `inherit: true`（默认）时是安全的**：
它会和 `DefaultTextStyle` 合并，字族能继承下来。所以日志终端那种"整段继承等宽、
子 span 只改颜色"的写法是合法的——`RichText` 的子 span 千万不要重复写 `fontFamily`。

`AppTextStyles.role(...)` 逃生口除 `fontSize`/`color`/`weight` 外还吃 `decoration`：
"划掉/下划线"这类只改修饰的调用点以前只能 `role(...).copyWith(decoration: …)`，
多一次 `copyWith` 就多一个能跑偏的地方。

---
