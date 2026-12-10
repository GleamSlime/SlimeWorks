# SlimeWorks → Figma 页面导出

把真实 Flutter 路由渲染成 1440×900 的桌面设计稿，并通过本地 Figma 插件生成可编辑的文本、矩形、渐变、边框和圆角图层。每页同时保存真实截图，作为默认隐藏且锁定的对照参考。

> 这是设计搬运与校对工具，不参与 App 运行。当前只覆盖桌面路由；自绘图标、图片/封面、图表、模糊、复杂裁剪和滚动视口外内容不能保证完整还原，因此不能把导出结果等同于 1:1 矢量稿。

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

**测试退出码为 0 不代表页面没有异常。** 请查看对应 report 的 `warnings` 和截图；异步异常、溢出、缺失依赖都可能只记录在报告中。

## 3. 在 Figma 中导入

先启动只监听本机回环地址的只读文件服务：

```bash
python3 tool/figma_export/serve.py
```

然后在 Figma 桌面端：

1. 通过 **Plugins → Development → Import plugin from manifest…** 选择 `figma_plugin/manifest.json`；
2. 打开 **SlimeWorks UI Importer**；
3. 保持默认地址 `http://localhost:8765/pages.json`，点击 **读取**；
4. 点击 **生成到 Figma**。

每批结果放在独立的 `App Pages <时间>` 页面中，不会覆盖其他 Figma 页面。每页包含：

- `NN · 页面名`：1440×900 Frame；
- `页面标题`：Frame 上方的可编辑标题；
- `原图参考（默认隐藏，可显示对照）`：锁定的整页截图。

修改 `routes.dart` 可维护正式页面清单。路由需要 URL 之外的对象时，使用 `extraKey` 在 `export_pages_test.dart` 中构造真实参数；不要为了让测试通过而伪造业务成功结果。

## 4. 已知限制

- 自绘描边图标、`CustomPaint`、网络图片、封面、图表、视频和粒子等主要依赖截图对照，尚不能全部转成矢量图层；
- 只导出当前布局和视口内可见内容，不自动滚动拼接长页；
- 漫画/小说/游戏等详情使用内置 Mock 数据，空列表不代表真实账号没有内容；
- 音乐页为避免测试进程加载 `Mpv.framework`，使用不初始化播放器的 ViewModel 导出空播放列表外观；
- 局域网聊天、小说阅读器等直达路由需要测试补注册上游 ViewModel，相关逻辑只存在于导出测试；
- 页面中的 `RenderFlex overflow`、异步状态错误会进入报告，需要与真实 App 截图对照后再作为设计依据。

## 5. 静态检查

```bash
.fvm/flutter_sdk/bin/flutter analyze tool/figma_export
python3 -m py_compile tool/figma_export/merge.py tool/figma_export/serve.py
node --check tool/figma_export/figma_plugin/code.js
```
