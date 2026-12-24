# 历史设计决策与待复核事项

> 以下内容来自原 DESIGN.md 的冲突与待确认章节。状态标签和代码位置可能已经过期；在依据这些记录修改实现前，先核对当前代码及最新决策。已完成事项只作为决策轨迹保留，不自动代表当前仍有缺陷。

---
## 14. 冲突与待确认

这一节只干一件事：**把"试验页已验收"和"全站现状"打架的地方列出来，并给出实测代价**。
试验页证明的是这套语言**能成立**，不是它**能和现有页面无痛共存**。下面五条里，
C3 已经当场解决（记录结论供复核），C1/C2/C4/C5 原先**需要拍板**——
2026-10-14 的批复见下面的引用块，C1/C2/C3/C4 都已按建议动工，只有 C5 还没动。

> **2026-10-14 批复与落地状态**：C4「圆角全站改」→ 已按建议的全站一起升档落地；
> C1/C2「颜色按看情况改，先改后续走查有问题再订正」→ C2 已按建议 1 换值（`info` 归并到 violet，
> 名字不动、38 处调用点零改动），C1 未动（`danger` 与方向色的分工已写进 [§2.5](../foundations.md)，靠走查验）；
> C3 令牌与主题两档实心按钮已接，**业务侧实心底也迁完了**（19 处取点 / 22 行，清单见 C3）；
> C5「主题色保留」的两种读法（迁移旧存的值 vs 完全不动）**仍未确认**，所以一行代码没动。

### C1 `danger` 与"下跌"撞车：错误红 vs 走势rose  `needs-decision`

| | v1 状态色 | v2 方向色（试验页实测） |
|---|---|---|
| 用途 | "这块数据有问题" | "这块数据在往下走" |
| 亮 | `danger #E40014` | `data-fall #F06E81` |
| 暗 | `danger` 同一支 | `data-fall-dark #FF8DA0` |

- **冲突点**：两个都是红族，小尺寸徽标上肉眼分不出"故障"和"跌了"。试验页里 `data-fall` 出现频率远高于
  `danger`，因为它要给每一根下行柱上色；而同一屏的事件流水里失败项就挂着 `s.danger`
  （`power_stats_screen.dart:1047`：`success ? s.success.color : s.danger.color`）——那一屏里红有两种意思。
- **实测代价**：`grep -rn "s\.danger" lib --include='*.dart'` → **142 处 / 54 个文件**。
  这不是要改这些点，而是说：任何"红族重新分工"的方案都要在这 54 个文件的出图里被验证，
  改一支等于 54 个文件的 golden 重看。
- **我的建议**：`danger` 保留且**只**给"操作失败/不可用/超阈值"；`data-fall` 永远不进状态角色层
  （它在 `AppAtmosphere`/`AppViz`，[§2.5](../foundations.md) 的判据"这块颜色在报告'好不好'还是在报告'往哪走'"）。
  记账页的收入/支出、电量的峰/谷一律走方向色，**不许借用 `success`/`danger` 当涨跌**——
  这条已经写进 [§2.5](../foundations.md)，此处只是把代价说明白。

### C2 `info` 的紫与 `violet` 的紫几乎是同一支  `已定：走 1，已落地`

- **现状**：`AppSemantic.info` = `#8D54FF`（`app_colors.dart` 的 `lightInfo`）；
  试验页的 `violet` = `#715FFD`，暗档 `#9C8CFF`。相差不到一档明度，同屏放一起会被读成"同一个紫用错了"。
- **实测代价**：`grep -rn "s\.info" lib --include='*.dart'` → **75 处 / 38 个文件**。
- **三条路**：
  1. **info 归并到 violet**（推荐）：`info` 换值成 `#715FFD`，两族合成一族。代价是 38 个文件跟着换值，
     且"提示"从此没有独立色相可用。
  2. **info 换色相**：把 info 挪到青蓝一侧（例如与 `cool #1B8FB5` 同族），紫整个让给氛围。
     代价：38 处的语义色彩全部重认一遍，历史截图失去可比性。
  3. **两者都留**：靠"info 只用于文字/图标点缀、violet 只用于渐变与身份"分工。
     代价：这条分工只能靠 §10 的规矩维持，最容易在后续页面破功。
- **我的建议**：走 1，但**留 `info` 这个名字**（业务代码不动），只换值。这样 38 处调用点零改动。
- **已定并落地（2026-10-14，批复口径"先改，走查有问题再订正"）**：走 1。`AppStatus.lightInfo`
  `#8D54FF`→`#715FFD`、`darkInfo`→`#9C8CFF`（`app_colors.dart:320/331`），名字与 75 处调用点未动。

### C3 暗色实心胶囊的对比度（**已解**，记录供复核）

- **问题**：白字压试验页的 `accent-dark #7C9BFF` 只有 **2.63:1**，WCAG AA 要求 4.5:1，不达标。
- **实测**：压 `#2F65DE`（亮档）= **5.2:1**；压 `#3B63D8` = **5.3:1**。
- **结论**：拆两档——`accent` 负责"亮着的东西"（线、游标、字、洗底），
  新增 **`accentSolid`** 负责"要压白字的实心底"（实心胶囊、主按钮），暗档取深一档的 `#3B63D8`。
  已落 [§2.1](../foundations.md) 表格与 frontmatter。
- **落地进度（2026-10-14 收口）**：令牌已建（`AppSemantic.accentSolid`，含 `copyWith`/`lerp`），
  主题里 Elevated/Filled 两档实心按钮已改吃它，`_applyCustomization` 保证用户自选色同步顶掉实心档。
  业务侧逐处核对完毕并转掉 **19 处取点 / 22 行**（口径：`grep -rn "accentSolid" lib --include='*.dart' | grep -v "core/theme/"`；
  其中 `sentry_log_filter_bar.dart` 的 4 行是同一处渐变 stops，`media_cutout_card.dart` 的 4 行是 2 处实心 + 2 处 `_Flare` 光斑）。
  剩下 **33 行 `s.accentOn` 不改**（口径：同一 grep 去掉 `core/theme/`），逐条看完底之后的账是：
  ① 2 行其实是注释（`transfer_chat.dart:440`、`lan_transfer_screen.dart:1202`），真实取点 **31 处**；
  ② **29 处承的都是实心强调底**——18 处的底就在同一段代码里（正是上面转过的那 19 处之一，
  含 ternary 里的 `isCurrent ? s.accentSolid : …` 这类），11 处是主题 Elevated/Filled 按钮的
  `foregroundColor:` 或按钮 `icon:` 槽里的 `CircularProgressIndicator`，那头已经吃 `accentSolid`；
  ③ **2 处是真正的例外**，都不涉及实心蓝：`game_detail_screen.dart:372` 把 `accentOn.withAlpha(60)`
  当两个按钮之间的 1px 发丝分隔线用（按 v2 应该读 `s.glassBorder`），`manga_history_screen.dart:193`
  是白字压 `s.danger.color` 红底（实测 4.6:1，达标）。这两条记进走查，不属于 C3。
  `accentOn` 两档都是 `Colors.white`（`app_semantics.dart:73/128`），所以"白字压浅蓝"只可能出在底上。
  判据是**这一处配对的是哪个底**，确实不能一把 sed：`s.accent` 的发光（`boxShadow`）、描边、洗底
  按结论要**留在亮档**——它们不压白字，是"亮着的东西"。唯一一处需要人眼复核的是
  `sentry_log_filter_bar.dart` 的辉光阴影仍吃 `s.accent`（刻意，外发光不是承墨面）。
  参考量级：`grep -rn "color: s\.accent\b\|backgroundColor: s\.accent\b" lib --include='*.dart'` → 191 处
  （含图标取色，不是都要改），其中与 `accentOn` 同文件的有 22 个。

### C4 圆角整体升档是**全站重排**，不是一页的事  `已定：全站一起升`

- **v1 现状（已作废，留作对照）**：`ThemeMetrics` 里 `radiusControl = scaleW(8)`、`radiusCard = scaleW(10)`，
  试验页实测：所有玻璃卡走 `radius16`（`PsGlassCard` 默认），六列维度卡走 `radius14`，抓取按钮走 `radius20`。
  v2 [§3](../foundations.md) 把三档定为 `10 / 16 / 20`。
- **实测代价（口径钉死）**：五档语义圆角（`radiusControl/Field/Card/Panel/Overlay`）的**业务读取点**
  = `grep -rn "\.radius\(Control\|Field\|Card\|Panel\|Overlay\)\b" lib --include='*.dart'`
  再排除令牌定义所在的 `core/theme/app_theme.dart` → **67 处 / 24 个文件**
  （分档：Control 16/11、Field 11/3、Card 24/13、Panel 10/5、Overlay 7/7；文件数按档分别统计，
  一个文件常同时读两档，所以合计 24 而不是各档相加）。
  ⚠️ 这一族**调用点一行都不用改**——改的是令牌值，数字量的是"会变圆的走查范围"。
  改值即**所有明暗基线重拍**：`test/goldens/` 现有 **384 张**基线、24 个出图文件，
  凡被测面用到这五档都会像素变，包括还没迁到 v2 的旧页面。
- **已定并落地（2026-10-14）**：接受"一次把 24 个文件一起变圆"，五档值已在 `app_theme.dart` 的
  `ThemeMetrics` 构造函数里换掉（`radiusControl/Field` 8→10、`radiusCard` 10→16、`radiusPanel/Overlay` 14→20）。
  混用"有的厚有的薄"这条路被否。下一步是 §11/任务 #18 的 384 张基线重拍 + 逐张看图。

### C5 用户自选强调色会顶掉柔彩蓝  `needs-decision`

- **机制**：`AppTheme.kFollowThemeAccent` 是"跟随主题"哨兵（`app_theme.dart:34`）；只有选到第一档时
  `buildCustom*` 才短路（`app_theme.dart:117` 的 `followTheme` 判定），否则用存的色覆盖 `semantic.accent`。
- **实测代价**：`accent` 相关取色点 **537 处 / 96 个文件**（`grep -rn "s\.accent" lib --include='*.dart'`）。
  也就是说：**只要用户以前存过一档自定义强调色，v2 换底在他机器上等于没换**——整屏还是 v1 的墨/紫。
  选择器里存的还是旧色板（`theme_settings_tab.dart:20` 的 `_accentPalette`，10 档原始色）。
- **三条路**：
  1. **迁移一次**：读到存的值等于旧色板任意一档时，重置为"跟随主题"；用户真自定义过的保留。
  2. **换色板**：`_accentPalette` 换成 v2 的六支（accent/violet/warm/cool/data-rise/data-fall），
     存过的旧值自动失效，但不通知用户。
  3. **只改文档**：让用户自己去设置页点第一档（[§13](../migration-status.md) 现在的口径）。
- **我的建议**：1 + 2 同做——换色板，并把旧值映射到最近的新一档（而不是直接重置），迁移完在设置页留一行说明。
  这条涉及用户存的偏好，所以我**不擅自动手**。

### 已定不再议（本页已出图验收，改动前请先看 §11）

| # | 结论 | 出处 |
|---|---|---|
| D1 | 状态色族五档不动，涨跌/峰谷是**身份**不是**状态** | [§2.5](../foundations.md)、[§0.5](design-evolution.md) 末行 |
| D2 | 氛围层只在**外壳画一次**，页面不许自铺背景；同屏 `BackdropFilter` ≤ 8 | §7.4、§10 第 20/21 条 |
| D3 | 移动端保留柔彩**颜色**、去掉**模糊**、玻璃退化实色 | §8 |
| D4 | 展型大数字走宽度族（`scaleW(52)`，实测 `power_stats_hero.dart:77`） | [§3.1](../foundations.md) 例外档 |

---
