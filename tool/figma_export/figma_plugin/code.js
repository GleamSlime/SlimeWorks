// SlimeWorks UI Importer
// 把 Flutter 渲染树导出的扁平 JSON 重建为 Figma 原生矩形/文本图层。
// 仅用于本地设计稿搬运，不访问网络。

figma.showUI(__html__, { width: 440, height: 600 });

const WEIGHT_STYLE = {
  100: 'Thin',
  200: 'Extra Light',
  300: 'Light',
  400: 'Regular',
  500: 'Medium',
  600: 'Semi Bold',
  700: 'Bold',
  800: 'Extra Bold',
  900: 'Black',
};

function base64ToBytes(base64) {
  const binary = atob(base64);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
  return bytes;
}

function solid(color, opacity) {
  const c = color || { r: 0, g: 0, b: 0, a: 255 };
  return {
    type: 'SOLID',
    color: { r: c.r / 255, g: c.g / 255, b: c.b / 255 },
    opacity: (c.a / 255) * (opacity == null ? 1 : opacity),
    visible: true,
    blendMode: 'NORMAL',
  };
}

function paintOpacity(paints, nodeOpacity) {
  // Figma 的 node.opacity 统一作用于整层；颜色 alpha 保留在 paint 中。
  return paints;
}

function cornerRadii(node) {
  const r = node.radius;
  if (r == null) return null;
  if (typeof r === 'number') return { all: r };
  if (Array.isArray(r) && r.length === 4) {
    // Flutter: tl, tr, br, bl；Figma: topLeft, topRight, bottomRight, bottomLeft
    return { tl: r[0], tr: r[1], br: r[2], bl: r[3] };
  }
  return null;
}

function applyRadius(rectangle, node) {
  const r = cornerRadii(node);
  if (!r) return;
  if (r.all != null) {
    rectangle.cornerRadius = r.all;
  } else {
    rectangle.topLeftRadius = r.tl;
    rectangle.topRightRadius = r.tr;
    rectangle.bottomRightRadius = r.br;
    rectangle.bottomLeftRadius = r.bl;
  }
}

function gradientPaint(gradient, opacity) {
  if (!gradient || gradient.type !== 'LINEAR') return null;
  const stops = (gradient.colors || []).map((c, i) => ({
    position: gradient.stops[i] == null ? i / (gradient.colors.length - 1) : gradient.stops[i],
    color: { r: c.r / 255, g: c.g / 255, b: c.b / 255, a: c.a / 255 },
  }));
  // Flutter 的 begin/end 是对齐坐标（0..1）。Figma 渐变矩阵以归一化
  // 起止点为基向量；这里用近似旋转矩阵表达同一方向。
  const b = gradient.begin || { x: 0.5, y: 0 };
  const e = gradient.end || { x: 0.5, y: 1 };
  const dx = e.x - b.x;
  const dy = e.y - b.y;
  const length = Math.max(0.0001, Math.sqrt(dx * dx + dy * dy));
  const ux = dx / length;
  const uy = dy / length;
  return {
    type: 'GRADIENT_LINEAR',
    gradientStops: stops,
    gradientTransform: [
      [ux, uy, b.x],
      [-uy, ux, b.y],
    ],
    opacity: opacity == null ? 1 : opacity,
    visible: true,
    blendMode: 'NORMAL',
  };
}

function effectsFor(node) {
  if (!node.shadows || !node.shadows.length) return [];
  return node.shadows.map((s) => ({
    type: 'DROP_SHADOW',
    color: {
      r: s.color.r / 255,
      g: s.color.g / 255,
      b: s.color.b / 255,
      a: s.color.a / 255,
    },
    offset: { x: (s.offset && s.offset.x) || 0, y: (s.offset && s.offset.y) || 0 },
    radius: s.blur || 0,
    spread: s.spread || 0,
    visible: true,
    blendMode: 'NORMAL',
  }));
}

async function chooseFont(available, family, weight) {
  const style = WEIGHT_STYLE[weight] || 'Regular';
  const candidates = [];
  if (family && available.some((f) => f.fontName.family === family)) {
    candidates.push({ family, style });
  }
  // 中文回退：优先苹方，其次黑体/思源，最后 Inter（可能缺中文字形）。
  for (const fallback of ['PingFang SC', 'Heiti SC', 'Noto Sans SC', 'Source Han Sans SC', 'Inter']) {
    if (available.some((f) => f.fontName.family === fallback)) {
      candidates.push({ family: fallback, style });
      if (style !== 'Regular') candidates.push({ family: fallback, style: 'Regular' });
    }
  }
  candidates.push({ family: 'Inter', style: 'Regular' });

  for (const font of candidates) {
    try {
      await figma.loadFontAsync(font);
      return font;
    } catch (_) {
      // 当前字体没有这个字重，尝试下一个候选。
    }
  }
  throw new Error('无法加载任何可用字体（PingFang SC / Inter）');
}

async function buildPage(data, availableFonts, originX, originY) {
  const frame = figma.createFrame();
  frame.name = data.name || 'Flutter Page';
  frame.resize(data.w || 1440, data.h || 900);
  frame.x = originX;
  frame.y = originY;
  frame.clipsContent = true;
  frame.fills = [solid({ r: 245, g: 246, b: 248, a: 255 }, 1)];

  if (data.screenshotBase64) {
    try {
      const image = figma.createRectangle();
      image.name = '原图参考（默认隐藏，可显示对照）';
      image.resize(data.w || 1440, data.h || 900);
      image.x = 0;
      image.y = 0;
      image.fills = [{
        type: 'IMAGE',
        imageHash: figma.createImage(base64ToBytes(data.screenshotBase64)).hash,
        scaleMode: 'FILL',
        visible: true,
        opacity: 1,
        blendMode: 'NORMAL',
      }];
      image.locked = true;
      image.visible = false;
      frame.appendChild(image);
    } catch (error) {
      console.warn('screenshot reference failed', error);
    }
  }

  let created = 0;
  for (const node of data.nodes || []) {
    try {
      if (node.kind === 'TEXT') {
        const style = node.textStyle || {};
        const font = await chooseFont(availableFonts, style.fontFamily, style.fontWeight);
        const text = figma.createText();
        text.fontName = font;
        text.fontSize = style.fontSize || 14;
        text.characters = node.text || '';
        text.name = node.name || 'text';
        // 先用宽高自适应让 Figma 按真实字体测量，再回到固定框。
        // 直接 NONE + 固定窄框会把 Flutter 单行标题错误折行。
        text.textAutoResize = 'WIDTH_AND_HEIGHT';
        text.x = node.x;
        text.y = node.y;
        text.opacity = node.opacity == null ? 1 : node.opacity;
        text.fills = [solid(style.color, 1)];
        if (style.letterSpacing != null) {
          text.letterSpacing = { unit: 'PIXELS', value: style.letterSpacing };
        }
        if (style.height != null && style.height > 0) {
          text.lineHeight = { unit: 'PIXELS', value: (style.fontSize || 14) * style.height };
        }
        if (style.align === 'center') text.textAlignHorizontal = 'CENTER';
        else if (style.align === 'right') text.textAlignHorizontal = 'RIGHT';
        else text.textAlignHorizontal = 'LEFT';
        const measured = text.width;
        text.textAutoResize = 'NONE';
        // 单行短文本不允许 Figma 因字体差异折行；多行正文保留导出宽度。
        const isSingleLine = !String(node.text || '').includes('\n');
        const targetW = isSingleLine
          ? Math.max(node.w, measured + 2)
          : Math.max(node.w, Math.min(measured + 2, node.w));
        text.resize(targetW, Math.max(node.h, text.height));
        frame.appendChild(text);
        created++;
      } else {
        const rect = figma.createRectangle();
        rect.name = node.name || 'rect';
        rect.resize(Math.max(1, node.w), Math.max(1, node.h));
        rect.x = node.x;
        rect.y = node.y;
        rect.opacity = node.opacity == null ? 1 : node.opacity;
        applyRadius(rect, node);

        const paints = [];
        if (node.fill && node.fill.color) paints.push(solid(node.fill.color, 1));
        const gradient = gradientPaint(node.gradient, 1);
        if (gradient) paints.push(gradient);
        rect.fills = paints;

        if (node.border && node.border.width > 0) {
          rect.strokes = [solid(node.border.color, 1)];
          rect.strokeWeight = node.border.width;
          rect.strokeAlign = 'INSIDE';
        } else {
          rect.strokes = [];
        }
        rect.effects = effectsFor(node);
        frame.appendChild(rect);
        created++;
      }
    } catch (error) {
      // 单个异常节点不应该让整页导入失败。
      console.warn('skip node', node.name, error);
    }
  }
  return { frame, created };
}

figma.ui.onmessage = async (message) => {
  if (message.type === 'cancel') {
    figma.closePlugin();
    return;
  }
  if (message.type !== 'import') return;

  try {
    const payload = message.pages;
    if (!Array.isArray(payload) || payload.length === 0) {
      figma.ui.postMessage({ type: 'error', text: '没有可导入的页面数据' });
      return;
    }
    figma.ui.postMessage({ type: 'progress', text: '正在读取可用字体…' });
    const availableFonts = await figma.listAvailableFontsAsync();

    // 每一批导入使用独立 Figma 页面，不覆盖用户已经排版/修改过的旧画布。
    // 只有名称和内容都符合本插件批次特征时才原地重建，避免产生多份重复版本。
    const activePage = figma.currentPage;
    const isGeneratedBatch = activePage.name.startsWith('App Pages ')
      && activePage.children.some((node) => node.type === 'FRAME' && /^\d{2} · /.test(node.name))
      && activePage.children.every((node) => (
        (node.type === 'FRAME' && /^\d{2} · /.test(node.name))
        || (node.type === 'TEXT' && node.name === '页面标题')
      ));
    let importPage;
    if (isGeneratedBatch) {
      for (const node of [...activePage.children]) node.remove();
      importPage = activePage;
    } else {
      importPage = figma.createPage();
    }
    importPage.name = `App Pages ${new Date().toISOString().slice(0, 10)} ${new Date().toLocaleTimeString('zh-CN', { hour: '2-digit', minute: '2-digit' })}`;
    figma.currentPage = importPage;

    const gap = 120;
    const columns = payload.length > 1 ? 4 : 1;
    const labelHeight = 44;
    let maxRowHeight = 0;
    let x = 0;
    let y = 0;
    let col = 0;
    const frames = [];

    for (let i = 0; i < payload.length; i++) {
      const data = payload[i];
      figma.ui.postMessage({
        type: 'progress',
        text: `正在生成 ${i + 1}/${payload.length}：${data.name}`,
      });
      const result = await buildPage(data, availableFonts, x, y + labelHeight);
      // 页面上方放可编辑标题，方便在 Figma 页面墙里搜索。
      const title = figma.createText();
      title.fontName = await chooseFont(availableFonts, 'PingFang SC', 600);
      title.fontSize = 20;
      title.characters = `${String(i + 1).padStart(2, '0')}  ${data.name || data.path || '页面'}`;
      title.fills = [solid({ r: 35, g: 34, b: 31, a: 255 }, 1)];
      title.x = x;
      title.y = y + 8;
      title.name = '页面标题';
      figma.currentPage.appendChild(title);
      result.frame.name = `${String(i + 1).padStart(2, '0')} · ${data.name || '未命名页面'}`;
      frames.push(result.frame);
      maxRowHeight = Math.max(maxRowHeight, result.frame.height + labelHeight);
      col++;
      if (col >= columns) {
        col = 0;
        x = 0;
        y += maxRowHeight + gap;
        maxRowHeight = 0;
      } else {
        x += result.frame.width + gap;
      }
    }

    try {
      figma.currentPage.selection = frames;
      figma.viewport.scrollAndZoomIntoView(frames);
    } catch (selectionError) {
      // 页面和图层已生成；选中数量过多或视口接口异常不应把整批误报为失败。
      console.warn('无法选中全部导出帧', selectionError);
    }
    figma.ui.postMessage({
      type: 'done',
      text: `已生成 ${frames.length} 个页面，共 ${frames.reduce((n, f) => n + f.children.length, 0)} 个图层。`,
    });
    figma.notify(`SlimeWorks 导入完成：${frames.length} 个页面`);
  } catch (error) {
    figma.ui.postMessage({
      type: 'error',
      text: String(error && error.stack ? error.stack : error),
    });
  }
};
