// SlimeWorks UI Importer
// 把 Flutter 渲染树导出的扁平 JSON 重建为 Figma 原生矩形/文本图层。
// 仅用于本地设计稿搬运，不访问网络。

figma.showUI(__html__, { width: 440, height: 600 });
// 某些桌面版本会恢复上次异常的插件窗口尺寸，导致面板缩成一条。
// showUI 后再次显式 resize；延迟校正确保窗口完成首次布局后仍恢复正常。
figma.ui.resize(440, 600);
setTimeout(() => figma.ui.resize(440, 600), 250);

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

// 同一文件只维护一份主组件；重复导入时复用，不在每个 Frame 里复制矢量。
const componentRegistry = {
  icons: new Map(),
  buttons: new Map(),
  inputs: new Map(),
  cards: new Map(),
};
const COMPONENT_META_KEY = 'slimeComponentVariant';
const KIT_CONTAINER_META_KEY = 'slimeKitContainer';
const PLUGIN_DATA_NAMESPACE = 'slimeworks';
let kitPage = null;
let kitContainer = null;

function slugify(value) {
  return String(value || 'unknown').toLowerCase().replace(/[^a-z0-9_.-]+/g, '-');
}

function svgPathData(node) {
  const size = node.viewBox || 24;
  const paths = (node.paths || []).map((path) => {
    const color = node.color || { r: 110, g: 108, b: 102, a: 255 };
    const stroke = path.filled ? 'none' : `rgb(${color.r},${color.g},${color.b})`;
    const fill = path.filled ? `rgb(${color.r},${color.g},${color.b})` : 'none';
    return `<path d="${path.d}" fill="${fill}" stroke="${stroke}" stroke-width="${node.strokeWidth || 2}" stroke-linecap="round" stroke-linejoin="round"/>`;
  }).join('');
  return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${size} ${size}" width="${size}" height="${size}">${paths}</svg>`;
}

function findKitContainer(page) {
  return page.findAll((node) => node.type === 'FRAME'
    && node.getSharedPluginData(PLUGIN_DATA_NAMESPACE, KIT_CONTAINER_META_KEY) === 'v1')[0] || null;
}

function findAnyKitContainer() {
  for (const page of figma.root.children) {
    const container = findKitContainer(page);
    if (container) return container;
  }
  return null;
}

function arrangeKitComponents() {
  const groups = [
    { registry: componentRegistry.icons, columns: 12, gapX: 72, gapY: 72, baseX: 0 },
    { registry: componentRegistry.buttons, columns: 4, gapX: 220, gapY: 110, baseX: 1000 },
    { registry: componentRegistry.inputs, columns: 4, gapX: 220, gapY: 110, baseX: 2000 },
    { registry: componentRegistry.cards, columns: 4, gapX: 220, gapY: 110, baseX: 3000 },
  ];
  for (const group of groups) {
    const components = [...new Set(group.registry.values())];
    components.forEach((component, index) => {
      component.x = group.baseX + (index % group.columns) * group.gapX;
      component.y = Math.floor(index / group.columns) * group.gapY;
    });
  }
}

async function ensureKitPage() {
  if (kitContainer) return kitPage;
  const existing = figma.root.children.find((page) => page.name === 'SlimeWorks UI Kit');
  if (existing) {
    kitPage = existing;
    // 兼容旧版直接散放在 Kit 页的主组件；有容器时只扫描容器。
    kitContainer = findKitContainer(existing) || existing;
  } else {
    // 套餐受限后 Kit 可能位于任意普通页面，不能只按页面名查找，
    // 否则桌面/移动批次会各自复制一份组件库。
    for (const page of figma.root.children) {
      const container = findKitContainer(page);
      if (container) {
        kitPage = page;
        kitContainer = container;
        break;
      }
    }
  }
  if (!kitPage) {
    try {
      kitPage = figma.createPage();
      kitPage.name = 'SlimeWorks UI Kit';
    } catch (error) {
      // Starter 等套餐限制文件页数。不能因此让每个图标/按钮都静默失败：
      // 复用当前文件已有页面，在远离页面墙的位置放一个独立 Kit 容器。
      kitPage = figma.currentPage;
      kitContainer = findKitContainer(kitPage);
    }
  }
  if (!kitContainer) {
    await figma.setCurrentPageAsync(kitPage);
    kitContainer = figma.createFrame();
    kitContainer.name = existing
      ? 'SlimeWorks UI Kit'
      : 'SlimeWorks UI Kit（组件容器，可移动到独立页）';
    kitContainer.fills = [];
    kitContainer.resize(3900, 3600);
    kitContainer.x = 0;
    kitContainer.y = -2400;
    kitContainer.setSharedPluginData(PLUGIN_DATA_NAMESPACE, KIT_CONTAINER_META_KEY, 'v1');
    kitPage.appendChild(kitContainer);
  }
  for (const component of kitContainer.findAll((node) => node.type === 'COMPONENT')) {
    if (component.name.startsWith('Icon / ')) {
      componentRegistry.icons.set(component.name.slice(7), component);
    }
    const collection = component.name.startsWith('Input / ')
      ? componentRegistry.inputs
      : component.name.startsWith('Card / ')
        ? componentRegistry.cards
        : component.name.startsWith('Button / ')
          ? componentRegistry.buttons
          : null;
    if (collection) {
      const key = component.getSharedPluginData(PLUGIN_DATA_NAMESPACE, COMPONENT_META_KEY);
      // 旧版本没有元数据，按 id 暂存也比完全不复用要好；新导入会补齐 key。
      collection.set(key || `id:${component.id}`, component);
    }
  }
  return kitPage;
}

async function ensureIconComponent(node) {
  const key = slugify(node.icon);
  if (componentRegistry.icons.has(key)) return componentRegistry.icons.get(key);
  const page = await ensureKitPage();
  // ensureKitPage 会从 Figma 恢复已有索引；恢复后必须再查一次，
  // 否则重开插件后的第一个图标仍会重复建主组件。
  if (componentRegistry.icons.has(key)) return componentRegistry.icons.get(key);
  await figma.setCurrentPageAsync(page);
  const svg = figma.createNodeFromSvg(svgPathData(node));
  svg.name = `icon/${key}`;
  const component = figma.createComponent();
  component.name = `Icon / ${key}`;
  const box = node.viewBox || 24;
  component.resize(box, box);
  component.fills = [];
  component.appendChild(svg);
  svg.x = 0;
  svg.y = 0;
  // createNodeFromSvg 的根节点可能保留 24×24 以外的固有尺寸，统一缩放到
  // 图标 viewBox，避免主组件尺寸和页面实例比例随路径变化。
  if (svg.width > 0 && svg.height > 0 && (svg.width !== box || svg.height !== box)) {
    svg.resize(box, box);
  }
  component.x = (componentRegistry.icons.size % 12) * 72;
  component.y = Math.floor(componentRegistry.icons.size / 12) * 72;
  kitContainer.appendChild(component);
  componentRegistry.icons.set(key, component);
  return component;
}

function componentVariantKey(node) {
  const props = node.componentProperties || {};
  return [
    node.component || 'button.standard',
    JSON.stringify(node.radius == null ? node.cornerRadius : node.radius),
    colorKey(node.color),
    colorKey(props.foreground),
    colorKey(props.borderColor),
    props.borderWidth || 0,
    props.state || 'default',
    props.fontSize || 14,
    JSON.stringify(node.shadows || []),
  ].join('|');
}

function findButtonProperty(component, type, name) {
  return Object.entries(component.componentPropertyDefinitions || {})
    .find(([id, definition]) => definition.type === type
      && (definition.name === name || id === name || id.startsWith(`${name}#`)))?.[0];
}

async function ensureSurfaceComponent(node, collectionName) {
  const props = node.componentProperties || {};
  const isInput = collectionName === 'inputs';
  const isCard = collectionName === 'cards';
  const contentMode = props.contentMode || (isInput || isCard ? 'background' : 'label');
  const key = componentVariantKey(node);
  const registry = componentRegistry[collectionName];
  if (registry.has(key)) return registry.get(key);
  const page = await ensureKitPage();
  if (registry.has(key)) return registry.get(key);
  await figma.setCurrentPageAsync(page);

  const component = figma.createComponent();
  const prefix = isInput ? 'Input' : isCard ? 'Card' : 'Button';
  const kind = (node.component || 'button')
    .replace(/^(button|action|input|card)\./, '');
  const radius = node.cornerRadius == null ? 8 : node.cornerRadius;
  component.name = `${prefix} / ${kind} / ${Math.round(radius)}`;
  // Kit 页只放可浏览的预览主组件；页面 Instance 会再缩放到真实节点尺寸。
  // 不能直接用整行 Card/action 的宽度，否则固定网格中的主组件会互相覆盖。
  const previewWidth = isInput ? 240 : isCard ? 200 : 160;
  const previewHeight = isInput ? 48 : isCard ? 120 : 44;
  component.resize(previewWidth, previewHeight);
  applyComponentRadius(component, node, radius);
  component.fills = node.color ? [solid(node.color, 1)] : [];
  if (props.borderColor && props.borderWidth) {
    component.strokes = [solid(props.borderColor, 1)];
    component.strokeWeight = props.borderWidth;
    component.strokeAlign = 'INSIDE';
  } else {
    component.strokes = [];
  }
  if (node.shadows && typeof effectsFor === 'function') {
    component.effects = effectsFor(node);
  }

  // 输入框、卡片和复杂操作区只把背景作为组件；真实提示/正文/图标仍在
  // 页面 Frame 中，避免主组件里出现一份重复示例文字。
  const label = figma.createText();
  label.name = 'Label';
  await figma.loadFontAsync(label.fontName);
  label.fontSize = props.fontSize || 14;
  label.fills = [solid(props.foreground || { r: 26, g: 25, b: 23, a: 255 }, 1)];
  label.visible = contentMode === 'label';
  component.appendChild(label);
  label.characters = props.label || (isInput ? '输入框' : '按钮');
  label.textAutoResize = 'WIDTH_AND_HEIGHT';
  label.textAlignHorizontal = isInput ? 'LEFT' : 'CENTER';
  // 不在 Instance 中直接移动 Label：relative-transform 属于主组件。
  // Auto Layout 让不同文案和真实实例尺寸下都保持居中/左对齐。
  component.layoutMode = 'HORIZONTAL';
  component.primaryAxisSizingMode = 'FIXED';
  component.counterAxisSizingMode = 'FIXED';
  component.primaryAxisAlignItems = isInput ? 'MIN' : 'CENTER';
  component.counterAxisAlignItems = 'CENTER';
  component.paddingLeft = isInput ? 12 : 0;
  component.paddingRight = isInput ? 12 : 0;
  if (typeof component.addComponentProperty === 'function') {
    const textProperty = component.addComponentProperty('Label', 'TEXT', label.characters);
    const labelVisibility = component.addComponentProperty(
      'Show Label', 'BOOLEAN', contentMode === 'label',
    );
    label.componentPropertyReferences = {
      characters: textProperty,
      visible: labelVisibility,
    };
  }
  if (isInput && typeof component.addComponentProperty === 'function') {
    component.addComponentProperty('State', 'TEXT', props.state || 'default');
  }

  component.x = (registry.size % 4) * 220;
  component.y = Math.floor(registry.size / 4) * 110
    + 620 + (isInput ? 420 : isCard ? 820 : 0);
  kitContainer.appendChild(component);
  component.setSharedPluginData(PLUGIN_DATA_NAMESPACE, COMPONENT_META_KEY, key);
  registry.set(key, component);
  return component;
}

function applyComponentRadius(component, node, fallback) {
  const r = cornerRadii(node);
  if (!r) {
    component.cornerRadius = fallback;
    return;
  }
  if (r.all != null) {
    component.cornerRadius = r.all;
  } else {
    component.topLeftRadius = r.tl;
    component.topRightRadius = r.tr;
    component.bottomRightRadius = r.br;
    component.bottomLeftRadius = r.bl;
  }
}

async function createSurfaceInstance(node, destinationPage, collectionName, parentFrame) {
  const component = await ensureSurfaceComponent(node, collectionName);
  if (destinationPage) await figma.setCurrentPageAsync(destinationPage);
  const instance = component.createInstance();
  // Instance 的 relative-transform 只有在挂载后才可覆盖；先加入 Frame，
  // 再设置真实位置和尺寸，避免按钮/输入框整节点被跳过。
  (parentFrame || figma.currentPage).appendChild(instance);
  instance.name = `${node.component || 'Button'} / ${(node.componentProperties || {}).label || ''}`;
  instance.resize(node.w, node.h);
  instance.x = node.x;
  instance.y = node.y;
  instance.opacity = node.opacity == null ? 1 : node.opacity;
  const props = node.componentProperties || {};
  const isInput = collectionName === 'inputs';
  const isBackground = collectionName !== 'buttons';
  const contentMode = props.contentMode || (isBackground ? 'background' : 'label');
  const textProperty = findButtonProperty(component, 'TEXT', 'Label');
  const showLabelProperty = findButtonProperty(component, 'BOOLEAN', 'Show Label');
  const stateProperty = isInput
    ? findButtonProperty(component, 'TEXT', 'State')
    : null;
  const values = {};
  if (textProperty && props.label) values[textProperty] = props.label;
  if (showLabelProperty) values[showLabelProperty] = contentMode !== 'background';
  if (stateProperty && props.state) values[stateProperty] = props.state;
  if (Object.keys(values).length && typeof instance.setProperties === 'function') {
    instance.setProperties(values);
  } else {
    // 兼容旧 Figma API；新文件始终走组件属性覆盖。
    const label = instance.findOne((child) => child.type === 'TEXT' && child.name === 'Label');
    if (label) {
      label.visible = contentMode !== 'background';
      if (props.label) {
        await figma.loadFontAsync(label.fontName);
        label.characters = props.label;
      }
    }
  }
  return instance;
}

async function createButtonInstance(node, destinationPage, parentFrame) {
  return createSurfaceInstance(node, destinationPage, 'buttons', parentFrame);
}

async function createIconInstance(node, destinationPage, parentFrame) {
  const component = await ensureIconComponent(node);
  if (destinationPage) await figma.setCurrentPageAsync(destinationPage);
  const instance = component.createInstance();
  (parentFrame || figma.currentPage).appendChild(instance);
  instance.name = `Icon / ${node.icon}`;
  instance.resize(node.w, node.h);
  instance.x = node.x;
  instance.y = node.y;
  instance.opacity = node.opacity == null ? 1 : node.opacity;
  // 实例保留主组件几何；颜色按当前页面真实色覆盖，避免不同状态被固化成一个颜色。
  const color = node.color || { r: 110, g: 108, b: 102, a: 255 };
  for (const child of instance.findAll((n) => n.type === 'VECTOR')) {
    const originalStroke = child.strokes || [];
    if (originalStroke.length) child.strokes = [solid(color, 1)];
    const originalFills = child.fills || [];
    if (originalFills.length && originalFills.some((paint) => paint.type === 'SOLID' && paint.opacity !== 0)) {
      child.fills = [solid(color, 1)];
    }
  }
  return instance;
}

function base64ToBytes(base64) {
  const binary = atob(base64);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
  return bytes;
}

function colorKey(color) {
  if (!color) return 'none';
  return [color.r, color.g, color.b, color.a].join(',');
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

function radialGradientPaint(gradient, opacity) {
  if (!gradient || gradient.type !== 'RADIAL') return null;
  const stops = (gradient.colors || []).map((c, i) => ({
    position: gradient.stops[i] == null ? i / (gradient.colors.length - 1) : gradient.stops[i],
    color: { r: c.r / 255, g: c.g / 255, b: c.b / 255, a: c.a / 255 },
  }));
  const center = gradient.center || { x: 0.5, y: 0.5 };
  const radius = Math.max(0.001, gradient.radius || 0.5);
  // Figma 的径向变换把归一化单位圆映射到矩形；Flutter radius 以最短边为基准。
  // 非正方形区域由调用方传入实际宽高，这里用对角近似避免色斑被拉成异常椭圆。
  return {
    type: 'GRADIENT_RADIAL',
    gradientStops: stops,
    gradientTransform: [
      [radius * 2, 0, center.x - radius],
      [0, radius * 2, center.y - radius],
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

async function buildPage(data, availableFonts, originX, originY, destinationPage) {
  if (destinationPage) await figma.setCurrentPageAsync(destinationPage);
  const frame = figma.createFrame();
  frame.name = data.name || 'Flutter Page';
  frame.resize(data.w || 1440, data.h || 900);
  frame.x = originX;
  frame.y = originY;
  frame.clipsContent = true;
  frame.fills = [solid({ r: 245, g: 246, b: 248, a: 255 }, 1)];

  if (data.exportError) {
    const warning = figma.createText();
    const warningFont = await chooseFont(availableFonts, 'PingFang SC', 'Regular');
    await figma.loadFontAsync(warningFont);
    warning.name = '导出状态';
    warning.fontName = warningFont;
    warning.characters = `未完成：${data.exportError}`;
    warning.fontSize = 16;
    warning.fills = [solid({ r: 184, g: 51, b: 41, a: 255 }, 1)];
    warning.x = 24;
    warning.y = 24;
    warning.resize(frame.width - 48, 80);
    warning.textAutoResize = 'HEIGHT';
    frame.appendChild(warning);
    return { frame, created: 1 };
  }

  const referenceImages = [
    [data.screenshotBase64, '原图参考（默认隐藏，可显示对照）'],
    [data.realScreenshotBase64, '真实 App 校对（比例不同，默认隐藏）'],
  ];
  for (const [base64, referenceName] of referenceImages) {
    if (!base64) continue;
    try {
      const image = figma.createRectangle();
      image.name = referenceName;
      image.resize(data.w || 1440, data.h || 900);
      image.x = 0;
      image.y = 0;
      image.fills = [{
        type: 'IMAGE',
        imageHash: figma.createImage(base64ToBytes(base64)).hash,
        scaleMode: 'FIT',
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
  const skipped = [];
  for (const node of data.nodes || []) {
    try {
      // 组件主组件创建会临时切换到 Kit；普通文本/矩形必须先回到导入页，
      // 否则会成为 Kit 的直接子节点，而不是当前 Frame 的子节点。
      if (destinationPage) await figma.setCurrentPageAsync(destinationPage);
      if (node.kind === 'BUTTON') {
        const button = await createButtonInstance(node, figma.currentPage, frame);
        created++;
      } else if (node.kind === 'INPUT' || node.kind === 'CARD') {
        const collection = node.kind === 'INPUT' ? 'inputs' : 'cards';
        const surface = await createSurfaceInstance(
          node, figma.currentPage, collection, frame,
        );
        created++;
      } else if (node.kind === 'ICON') {
        const icon = await createIconInstance(node, figma.currentPage, frame);
        created++;
      } else if (node.kind === 'IMAGE') {
        if (!node.imageBase64) continue;
        const image = figma.createRectangle();
        image.name = node.name || '局部截图';
        image.resize(Math.max(1, node.w), Math.max(1, node.h));
        image.x = node.x;
        image.y = node.y;
        image.opacity = node.opacity == null ? 1 : node.opacity;
        image.fills = [{
          type: 'IMAGE',
          imageHash: figma.createImage(base64ToBytes(node.imageBase64)).hash,
          scaleMode: 'FILL',
          visible: true,
          opacity: 1,
          blendMode: 'NORMAL',
        }];
        frame.appendChild(image);
        created++;
      } else if (node.kind === 'TEXT') {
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
        const gradient = gradientPaint(node.gradient, 1) || radialGradientPaint(node.gradient, 1);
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
      // 单个异常节点不应该让整页导入失败，但必须在完成报告中可见；
      // 否则组件创建失败时会出现“成功生成”却缺图标/按钮的假成功。
      const message = error && error.message ? error.message : String(error);
      skipped.push(`${node.kind || 'NODE'} ${node.name || ''}: ${message}`);
      console.warn('skip node', node.name, error);
    }
  }
  return { frame, created, skipped };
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
    // 页面名由本插件生成且包含平台前缀时允许原地重建；历史批次可能含有
    // 隐藏辅助节点，不能再用“所有直接子节点必须是 Frame/标题”严格排除。
    // 桌面/移动使用不同前缀，防止在桌面页导入移动数据时误删桌面稿。
    const first = payload[0] || {};
    const isMobile = (first.h || 900) <= 844 && (first.w || 1440) <= 500;
    const batchPrefix = isMobile ? 'App Pages Mobile ' : 'App Pages Desktop ';
    const activePage = figma.currentPage;
    const isGeneratedBatch = activePage.name.startsWith(batchPrefix);
    let importPage;
    let appendToExisting = false;
    if (isGeneratedBatch) {
      const activeKitContainer = findKitContainer(activePage);
      for (const node of [...activePage.children]) {
        // Kit 因页数上限可能暂时放在批次页；重建页面时只清稿件，不清组件库。
        if (node === activeKitContainer) continue;
        node.remove();
      }
      importPage = activePage;
      if (activeKitContainer) {
        kitPage = activePage;
        kitContainer = activeKitContainer;
      }
    } else {
      try {
        importPage = figma.createPage();
      } catch (error) {
        // 免费套餐可能已达页数上限。保留当前页所有内容，在最下方追加，
        // 且不把当前页改名成可清空的 App Pages 批次。
        importPage = activePage;
        appendToExisting = true;
      }
    }
    const stamp = new Date().toLocaleString('zh-CN', {
      timeZone: 'Asia/Shanghai', year: 'numeric', month: '2-digit', day: '2-digit',
      hour: '2-digit', minute: '2-digit', hour12: false,
    });
    if (!appendToExisting) importPage.name = `${batchPrefix}${stamp}`;
    figma.currentPage = importPage;

    const gap = 120;
    const columns = payload.length > 1 ? (isMobile ? 6 : 4) : 1;
    const labelHeight = 44;
    let maxRowHeight = 0;
    let x = 0;
    let y = 0;
    if (appendToExisting) {
      // 使用现有内容的几何底部，而不是固定 (0,0)，避免覆盖历史画布。
      const bottoms = importPage.children
        .filter((node) => node !== kitContainer && Number.isFinite(node.y)
          && Number.isFinite(node.height) && node.y > -1000)
        .map((node) => node.y + node.height);
      y = (bottoms.length ? Math.max(...bottoms) : 0) + gap;
    }
    let col = 0;
    const frames = [];
    const skippedNodes = [];

    for (let i = 0; i < payload.length; i++) {
      const data = payload[i];
      figma.ui.postMessage({
        type: 'progress',
        text: `正在生成 ${i + 1}/${payload.length}：${data.name}`,
      });
      const result = await buildPage(
        data, availableFonts, x, y + labelHeight, importPage,
      );
      await figma.setCurrentPageAsync(importPage);
      // 页面上方放可编辑标题，方便在 Figma 页面墙里搜索。
      const title = figma.createText();
      title.fontName = await chooseFont(availableFonts, 'PingFang SC', 600);
      title.fontSize = 20;
      title.characters = `${String(i + 1).padStart(2, '0')}  ${data.name || data.path || '页面'}`;
      title.fills = [solid({ r: 35, g: 34, b: 31, a: 255 }, 1)];
      title.x = x;
      title.y = y + 8;
      title.name = '页面标题';
      importPage.appendChild(title);
      result.frame.name = `${String(i + 1).padStart(2, '0')} · ${data.name || '未命名页面'}`;
      frames.push(result.frame);
      skippedNodes.push(...(result.skipped || []).map((message) => `${data.name}: ${message}`));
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
    if (kitPage) {
      try {
        await figma.setCurrentPageAsync(kitPage);
        arrangeKitComponents();
        await figma.setCurrentPageAsync(importPage);
      } catch (layoutError) {
        console.warn('整理 UI Kit 网格失败', layoutError);
        await figma.setCurrentPageAsync(importPage);
      }
    }
    const kitComponentCount = kitContainer
      ? kitContainer.findAll((node) => node.type === 'COMPONENT').length
      : 0;
    const skippedSummary = skippedNodes.length
      ? `\n警告：${skippedNodes.length} 个节点未生成。前 3 个原因：\n${[...new Set(skippedNodes)].slice(0, 3).join('\n')}`
      : '';
    const appendNote = appendToExisting ? '\n页数已达上限：已在当前页现有内容下方追加，未删除原内容。' : '';
    figma.ui.postMessage({
      type: skippedNodes.length ? 'warning' : 'done',
      text: `已生成 ${frames.length} 个页面，共 ${frames.reduce((n, f) => n + f.children.length, 0)} 个图层。`
        + `\nUI Kit：${kitComponentCount} 个主组件（${kitPage && kitPage.name}）。`
        + appendNote + skippedSummary,
    });
    figma.notify(`SlimeWorks 导入完成：${frames.length} 个页面${skippedNodes.length ? `，${skippedNodes.length} 个节点跳过` : ''}`);
  } catch (error) {
    figma.ui.postMessage({
      type: 'error',
      text: `${error && error.message ? error.message : String(error)}\n当前页：${figma.currentPage.name}\n${error && error.stack ? error.stack : ''}`,
    });
  }
};
