# SlimeWorks → Figma 页面导出

把真实 Flutter 路由渲染成 1440×900 的桌面设计稿，或 390×844 的移动端设计稿，并通过本地 Figma 插件生成可编辑的文本、矩形、渐变、边框和圆角图层。每页同时保存真实截图，作为默认隐藏且锁定的对照参考；无法可靠向量化的自绘图标、图片等区域会生成独立局部截图补丁。

> 这是设计搬运与校对工具，不参与 App 运行。自绘图表、图片/封面、模糊、复杂裁剪和滚动视口外内容不能保证完整还原；局部补丁是位图，不是矢量。不能把导出结果等同于全矢量 1:1 稿。

## 1. 环境准备

在仓库根目录执行：

```bash
export LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8
```

导出测试会使用完整中文系统字体。`test/helpers/page_golden.dart` 在 `SLIME_FIGMA_EXPORT=1` 时不会把 `PingFang SC` 映射成项目 golden 子集，因此需要准备 `/tmp/SlimeFigmaCJK.ttf`。如果该文件已存在可跳过：

```bash
python3 -m pip install --target /tmp/slime_fonttools fonttools
PYTHONPATH=/tmp/slime_fonttools python3 - <<'PY'
from fontTools.ttLib import TTCollection

collection = TTCollection('/System/Library/Fonts/Hiragino Sans GB.ttc')
for font in collection.fonts:
    cmap = font.getBestCmap() or {}
    if 0x9752 in cmap and 0x8bdd in cmap:
        font.save('/tmp/SlimeFigmaCJK.ttf')
        print('已生成 /tmp/SlimeFigmaCJK.ttf')
        break
else:
    raise SystemExit('未找到包含完整中文的冬青黑体，请检查 macOS 字体路径')
PY
```

系统字体文件只在本机临时读取，不会提交到仓库。

## 2. 导出桌面页面

```bash
bash tool/figma_export/export_desktop.sh
```

只重导指定路由（逗号分隔，需与 `routes.dart` 中的完整路径一致）：

```bash
bash tool/figma_export/export_desktop.sh '/dashboard,/settings'
```

也可以直接运行底层命令：

```bash
export SLIME_FIGMA_EXPORT=1
.fvm/flutter_sdk/bin/flutter test tool/figma_export/export_pages_test.dart \
  --no-pub --reporter expanded
python3 tool/figma_export/merge.py
```

产物全部位于 `build/figma_export/`（构建目录，不入库）：

- `pages/<slug>.json`：单页节点树；
- `shots/<slug>.png`：真实渲染截图；
- `report/<slug>.json`：节点数和页面异常；
- `pages.json`：插件读取的合并数据。

**测试退出码为 0 不代表页面没有异常。** 请查看对应 report 的 `warnings`、`visibleErrors` 和截图；异步异常、溢出、缺失依赖都可能只记录在报告中，已经画进页面的“初始化失败”等错误条会进入 `visibleErrors`。合并后的 `report` 另外提供 `clean`：只有页面已写出，且没有任何 `warnings`、`exportWarnings`、`visibleErrors` 时才为 `true`；缺失页为 `ok=false`、`clean=false`。一键脚本会先合并保留部分产物，再返回 Flutter 测试的真实退出码，非 0 不能视为全量通过。

## 3. 导出移动端页面

```bash
bash tool/figma_export/export_mobile.sh
bash tool/figma_export/export_mobile.sh '/dashboard,/settings'
```

移动清单在 `mobile/routes.dart`，输出到 `build/figma_mobile/`，使用 390×844 视口、`ScreenMetricsScope` 和窄屏 AppShell。路由 path 与桌面共用，slug 使用 `m_` 前缀，合并和报告互不覆盖。

## 4. 在 Figma 中导入

先启动只监听本机回环地址的只读文件服务：

```bash
python3 tool/figma_export/serve.py
```

然后在 Figma 桌面端：

1. 通过 **Plugins → Development → Import plugin from manifest…** 选择 `figma_plugin/manifest.json`；
2. 打开 **SlimeWorks UI Importer**；
3. 桌面使用 `http://localhost:8765/figma_export/pages.json`，移动使用 `http://localhost:8765/figma_mobile/pages.json`；也可点击插件里的 **桌面 / 移动** 快捷按钮；
4. 点击 **读取**；
5. 点击 **生成到 Figma**。

导入时会创建或复用 **SlimeWorks UI Kit** 页面：`Icon / <名称>`、`Button / <类型> / <圆角>`、`Input / text / <圆角>`、`Card / surface / <圆角>` 均为主组件，页面中放置对应 Instance。相同视觉样式复用同一主组件；按钮 Label、Show Label 和输入框 State 通过组件属性暴露。复杂按钮、输入框和卡片只把背景放入组件，真实文字、图标与内容仍保留在页面 Frame 中，因此修改主组件底色、圆角或描边可以联动所有实例，而不会吞掉页面内容。

如果 Figma Starter 等套餐已达到文件页数上限，插件无法新建独立 Kit 页或批次页：此时会在当前页的负坐标区域创建带 `slimeKitContainer` 共享元数据的隔离 Kit 容器，并在当前页现有内容下方追加新稿，**不会改名或清空当前页**。Kit 可跨批次页恢复复用；在可重建的 `App Pages Desktop/Mobile` 批次页中重导时，也会保留该页的 Kit 容器。导入结束必须检查跳过节点警告；存在警告时不能视为完整导入。

旧批次中的位图图标和普通矩形不会自动转换成 Instance，需要用本版本重新生成一批页面。若要调整图标映射，只修改 `tool/stroke_icons/data/icon_map.json` 并运行 `dart run tool/stroke_icons/generate.dart`；Material 与 Cupertino 按各自字体生成码点索引，不能混用码点。

每批结果放在独立的 `App Pages Desktop <时间>` 或 `App Pages Mobile <时间>` 页面中，不会覆盖其他 Figma 页面；同一类插件批次页可在再次导入时原地重建。每页包含：

- `NN · 页面名`：与导出视口一致的 Frame（桌面 1440×900，移动 390×844）；
- `页面标题`：Frame 上方的可编辑标题；
- `原图参考（默认隐藏，可显示对照）`：锁定的整页截图；
- `真实 App 校对`：如果存在 `build/figma_export/real/<slug>.png`，合并时会额外带入，默认隐藏。真实窗口比例可能与 1440×900 不同，因此该层使用 FIT，仅作人工对照，不会自动对齐；`real/` 中的截图不入库。

修改 `routes.dart` 可维护正式页面清单。路由需要 URL 之外的对象时，使用 `extraKey` 在 `export_pages_test.dart` 中构造真实参数；不要为了让测试通过而伪造业务成功结果。

## 5. 已知限制

- 项目 `DrawIcon` 和已建立映射的 Material/Cupertino `Icon` 会导出为可复用矢量组件；未映射的 Icon 不会作为私有字体文本导出，而会尝试生成局部截图补丁。自绘 `CustomPaint`、网络图片、封面、图表、视频和粒子等仍可能依赖局部截图或位图；
- 只导出当前布局和视口内可见内容，不自动滚动拼接长页；
- 漫画/小说/游戏等详情使用内置 Mock 数据，空列表不代表真实账号没有内容；
- 音乐页为避免测试进程加载 `Mpv.framework`，使用不初始化播放器的 ViewModel 导出空播放列表外观；
- 局域网聊天、小说阅读器等直达路由需要测试补注册上游 ViewModel，相关逻辑只存在于导出测试；
- 页面中的 `RenderFlex overflow`、异步状态错误会进入报告，需要与真实 App 截图对照后再作为设计依据。

## 6. 测试与静态检查

```bash
.fvm/flutter_sdk/bin/flutter test tool/figma_export/test/figma_tree_exporter_test.dart --no-pub
python3 -m unittest tool/figma_export/test_merge.py -v
.fvm/flutter_sdk/bin/flutter analyze tool/figma_export
python3 -m py_compile tool/figma_export/merge.py tool/figma_export/serve.py
node --check tool/figma_export/figma_plugin/code.js
node --test tool/figma_export/figma_plugin/code.test.js
dart run tool/stroke_icons/generate.dart --check
```
