// 插件逻辑的无界面契约测试：用最小 Figma API 模拟验证组件和实例。
// 运行：node --test tool/figma_export/figma_plugin/code.test.js
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const source = fs.readFileSync(path.join(__dirname, 'code.js'), 'utf8');

class MockNode {
  constructor(figma, type) {
    this.figma = figma;
    this.type = type;
    this.id = `${type}:${++figma.ids}`;
    this.name = type;
    this._x = 0;
    this._y = 0;
    this.width = 10;
    this.height = 10;
    this.opacity = 1;
    this.visible = true;
    this.fills = [{ type: 'SOLID', color: { r: 0, g: 0, b: 0 }, opacity: 1 }];
    this.strokes = [{ type: 'SOLID', color: { r: 0, g: 0, b: 0 }, opacity: 1 }];
    this.strokeWeight = 1;
    this.cornerRadius = 0;
    this.effects = [];
    this.children = [];
    this.parent = null;
    this.fontName = { family: 'Inter', style: 'Regular' };
    this._characters = '';
    this._fontSize = 14;
    this.textAutoResize = 'NONE';
    this.componentPropertyDefinitions = {};
    this.componentPropertyReferences = {};
    this.pluginData = {};
    this.sharedPluginData = {};
    this.loadedFonts = new Set();
  }

  set fontSize(value) {
    const key = `${this.fontName.family}/${this.fontName.style}`;
    if (this.type === 'TEXT' && this.characters
      && !this.figma.loadedFonts.has(key)) {
      throw new Error(`Cannot write to node with unloaded font "${key}"`);
    }
    this._fontSize = value;
  }

  get fontSize() {
    return this._fontSize || 14;
  }

  set characters(value) {
    const key = `${this.fontName.family}/${this.fontName.style}`;
    if (this.type === 'TEXT' && !this.figma.loadedFonts.has(key)) {
      throw new Error(`Cannot write characters with unloaded font "${key}"`);
    }
    this._characters = value;
  }

  get characters() {
    return this._characters || '';
  }

  set x(value) {
    if (this.type === 'INSTANCE' && !this.parent) {
      throw new Error('This property cannot be overridden in an instance: relative-transform');
    }
    this._x = value;
  }

  get x() {
    return this._x || 0;
  }

  set y(value) {
    if (this.type === 'INSTANCE' && !this.parent) {
      throw new Error('This property cannot be overridden in an instance: relative-transform');
    }
    this._y = value;
  }

  get y() {
    return this._y || 0;
  }

  resize(width, height) {
    this.width = width;
    this.height = height;
  }

  appendChild(child) {
    if (child.parent) {
      const index = child.parent.children.indexOf(child);
      if (index >= 0) child.parent.children.splice(index, 1);
    }
    child.parent = this;
    this.children.push(child);
  }

  findAll(predicate) {
    const result = [];
    const visit = (node) => {
      for (const child of node.children || []) {
        if (predicate(child)) result.push(child);
        visit(child);
      }
    };
    visit(this);
    return result;
  }

  findOne(predicate) {
    return this.findAll(predicate)[0] || null;
  }

  setPluginData(key, value) {
    this.pluginData[key] = value;
  }

  getPluginData(key) {
    return this.pluginData[key] || '';
  }

  setSharedPluginData(namespace, key, value) {
    this.sharedPluginData[`${namespace}/${key}`] = value;
  }

  getSharedPluginData(namespace, key) {
    return this.sharedPluginData[`${namespace}/${key}`] || '';
  }

  addComponentProperty(name, type, defaultValue) {
    const id = `${name}#${Object.keys(this.componentPropertyDefinitions).length + 1}:1`;
    this.componentPropertyDefinitions[id] = { name, type, defaultValue };
    return id;
  }

  createInstance() {
    const instance = new MockNode(this.figma, 'INSTANCE');
    instance.mainComponent = this;
    instance.width = this.width;
    instance.height = this.height;
    instance.componentProperties = {};
    for (const [id, definition] of Object.entries(this.componentPropertyDefinitions)) {
      instance.componentProperties[id] = { type: definition.type, value: definition.defaultValue };
    }
    for (const child of this.children) instance.appendChild(cloneNode(this.figma, child));
    return instance;
  }

  setProperties(properties) {
    for (const [id, value] of Object.entries(properties)) {
      if (!this.componentProperties[id]) continue;
      this.componentProperties[id].value = value;
      for (const child of this.findAll(() => true)) {
        const references = child.componentPropertyReferences || {};
        if (references.characters === id) child.characters = String(value);
        if (references.visible === id) child.visible = Boolean(value);
      }
    }
  }
}

function cloneNode(figma, node) {
  const copy = new MockNode(figma, node.type);
  copy.name = node.name;
  copy.visible = node.visible;
  copy.characters = node.characters;
  copy.fontSize = node.fontSize;
  copy.fontName = node.fontName;
  copy.fills = node.fills;
  copy.componentPropertyReferences = { ...node.componentPropertyReferences };
  for (const child of node.children) copy.appendChild(cloneNode(figma, child));
  return copy;
}

function createFigma() {
  const figma = {
    ids: 0,
    pages: [],
    root: null,
    currentPage: null,
    showUI() {},
    loadedFonts: new Set(),
    ui: { onmessage: null, postMessage() {}, resize() {} },
    notify() {},
    createPage() {
      const page = new MockNode(figma, 'PAGE');
      page.name = 'Page';
      figma.pages.push(page);
      figma.root.children.push(page);
      return page;
    },
    createFrame() {
      const node = new MockNode(figma, 'FRAME');
      figma.currentPage.appendChild(node);
      return node;
    },
    createComponent() {
      const node = new MockNode(figma, 'COMPONENT');
      figma.currentPage.appendChild(node);
      return node;
    },
    createText() {
      const node = new MockNode(figma, 'TEXT');
      figma.currentPage.appendChild(node);
      return node;
    },
    createRectangle() {
      const node = new MockNode(figma, 'RECTANGLE');
      figma.currentPage.appendChild(node);
      return node;
    },
    createNodeFromSvg() {
      const svg = new MockNode(figma, 'FRAME');
      svg.appendChild(new MockNode(figma, 'VECTOR'));
      return svg;
    },
    async setCurrentPageAsync(page) { figma.currentPage = page; },
    async loadFontAsync(fontName) {
      figma.loadedFonts.add(`${fontName.family}/${fontName.style}`);
    },
    async listAvailableFontsAsync() {
      return [{ fontName: { family: 'Inter', style: 'Regular' } }];
    },
  };
  figma.root = new MockNode(figma, 'DOCUMENT');
  figma.root.children = [];
  const first = figma.createPage();
  figma.currentPage = first;
  return figma;
}

function loadPlugin(figma) {
  const context = vm.createContext({
    figma,
    __html__: '',
    console,
    atob: () => '',
    Uint8Array,
    setTimeout,
    clearTimeout,
  });
  vm.runInContext(source, context, { filename: 'code.js' });
  vm.runInContext(`globalThis.__plugin = {
    ensureKitPage,
    ensureIconComponent,
    ensureSurfaceComponent,
    createIconInstance,
    createButtonInstance,
    createSurfaceInstance,
    buildPage,
    findAnyKitContainer,
    arrangeKitComponents,
    componentRegistry,
  };`, context, { filename: 'code-test-hook.js' });
  return context.__plugin;
}

const usbIcon = {
  kind: 'ICON', icon: 'usb', x: 10, y: 20, w: 24, h: 24,
  color: { r: 17, g: 34, b: 51, a: 255 }, paths: [{ d: 'M0 0', filled: false }],
};

function actionNode(contentMode = 'background', label = '设置') {
  return {
    kind: 'BUTTON', component: 'action.control', x: 30, y: 40, w: 180, h: 48,
    cornerRadius: 18, color: { r: 246, g: 235, b: 214, a: 255 },
    componentProperties: {
      label, contentMode,
      foreground: { r: 26, g: 25, b: 23, a: 255 },
    },
  };
}

test('图标只建立一次主组件，后续页面创建实例并保留颜色', async () => {
  const figma = createFigma();
  const plugin = loadPlugin(figma);
  const page = figma.currentPage;

  const first = await plugin.createIconInstance(usbIcon, page);
  const second = await plugin.createIconInstance({ ...usbIcon, x: 80 }, page);
  const kit = figma.pages.find((p) => p.name === 'SlimeWorks UI Kit');
  const components = kit.findAll((n) => n.type === 'COMPONENT' && n.name === 'Icon / usb');

  assert.equal(components.length, 1);
  assert.equal(first.type, 'INSTANCE');
  assert.equal(second.type, 'INSTANCE');
  assert.equal(first.mainComponent, components[0]);
  assert.equal(second.mainComponent, components[0]);
  assert.equal(first.x, 10);
  assert.equal(second.x, 80);
  const vector = first.findOne((n) => n.type === 'VECTOR');
  assert.equal(vector.strokes[0].color.r, 17 / 255);
  assert.equal(vector.strokes[0].color.g, 34 / 255);
});

test('background 按钮复用圆角组件但不显示示例 Label，label 实例写入真实文案', async () => {
  const figma = createFigma();
  const plugin = loadPlugin(figma);
  const page = figma.currentPage;

  const background = await plugin.createButtonInstance(actionNode('background', '设置'), page);
  const labeled = await plugin.createButtonInstance(actionNode('label', '保存'), page);
  const kit = figma.pages.find((p) => p.name === 'SlimeWorks UI Kit');
  const components = kit.findAll((n) => n.type === 'COMPONENT' && n.name.startsWith('Button / '));

  assert.equal(components.length, 1, '相同视觉样式应复用同一主组件');
  assert.equal(components[0].width, 160, 'Kit 主组件使用固定预览宽度');
  assert.equal(components[0].height, 44);
  assert.equal(background.width, 180, '页面实例保留真实按钮尺寸');
  assert.equal(background.height, 48);
  assert.equal(components[0].cornerRadius, 18);
  assert.deepEqual({ ...components[0].fills[0].color }, { r: 246 / 255, g: 235 / 255, b: 214 / 255 });
  assert.equal(background.findOne((n) => n.name === 'Label').visible, false);
  const label = labeled.findOne((n) => n.name === 'Label');
  assert.equal(label.visible, true);
  assert.equal(label.characters, '保存');
  assert.equal(label.componentPropertyReferences.characters, Object.keys(components[0].componentPropertyDefinitions).find((id) => id.startsWith('Label#')));
});

test('重新打开插件后从 UI Kit 恢复组件索引，不重复创建', async () => {
  const figma = createFigma();
  const firstPlugin = loadPlugin(figma);
  const page = figma.currentPage;
  await firstPlugin.createIconInstance(usbIcon, page);
  await firstPlugin.createButtonInstance(actionNode(), page);

  const secondPlugin = loadPlugin(figma);
  await secondPlugin.ensureKitPage();
  await secondPlugin.createIconInstance(usbIcon, page);
  await secondPlugin.createButtonInstance(actionNode(), page);
  const kit = figma.pages.find((p) => p.name === 'SlimeWorks UI Kit');

  assert.equal(kit.findAll((n) => n.type === 'COMPONENT' && n.name === 'Icon / usb').length, 1);
  assert.equal(kit.findAll((n) => n.type === 'COMPONENT' && n.name.startsWith('Button / ')).length, 1);
});

test('输入框和卡片使用独立组件，背景模式不产生重复示例文案', async () => {
  const figma = createFigma();
  const plugin = loadPlugin(figma);
  const page = figma.currentPage;
  const inputNode = {
    kind: 'INPUT', component: 'input.text', x: 0, y: 0, w: 260, h: 44,
    cornerRadius: 12, color: { r: 244, g: 244, b: 244, a: 255 },
    componentProperties: { label: '搜索内容', placeholder: '搜索内容', state: 'default' },
  };
  const cardNode = {
    kind: 'CARD', component: 'card.surface', x: 0, y: 0, w: 300, h: 140,
    cornerRadius: 16, color: { r: 255, g: 255, b: 255, a: 255 },
    componentProperties: { contentMode: 'background' },
  };
  const input = await plugin.createSurfaceInstance(inputNode, page, 'inputs');
  const card = await plugin.createSurfaceInstance(cardNode, page, 'cards');
  const kit = figma.pages.find((p) => p.name === 'SlimeWorks UI Kit');

  assert.equal(input.type, 'INSTANCE');
  assert.equal(card.type, 'INSTANCE');
  assert.match(input.mainComponent.name, /^Input \/ text/);
  assert.match(card.mainComponent.name, /^Card \/ surface/);
  assert.equal(input.findOne((n) => n.name === 'Label').visible, false);
  const stateProperty = Object.keys(input.mainComponent.componentPropertyDefinitions)
    .find((id) => id.startsWith('State#'));
  assert.ok(stateProperty, 'Input 应暴露 State 属性');
  assert.equal(input.componentProperties[stateProperty].value, 'default');
  assert.equal(card.findOne((n) => n.name === 'Label').visible, false);
  assert.equal(kit.findAll((n) => n.type === 'COMPONENT' && n.name.startsWith('Input / ')).length, 1);
  assert.equal(kit.findAll((n) => n.type === 'COMPONENT' && n.name.startsWith('Card / ')).length, 1);
});

test('组件主组件留在 Kit，Frame 与普通节点始终归属导入页', async () => {
  const figma = createFigma();
  const plugin = loadPlugin(figma);
  const importPage = figma.currentPage;
  const data = {
    name: '归属测试', w: 200, h: 100,
    nodes: [
      usbIcon,
      actionNode('background'),
      {
        kind: 'TEXT', name: '普通文本', text: '你好', x: 1, y: 2, w: 80, h: 20,
        textStyle: { fontSize: 14, color: { r: 1, g: 2, b: 3, a: 255 } },
      },
      {
        kind: 'RECT', name: '普通矩形', x: 0, y: 0, w: 10, h: 10,
        fill: { color: { r: 255, g: 255, b: 255, a: 255 } },
      },
    ],
  };

  const result = await plugin.buildPage(data, [], 0, 0, importPage);
  const kit = figma.pages.find((page) => page.name === 'SlimeWorks UI Kit');
  assert.ok(kit, '应创建 UI Kit 页');
  assert.equal(result.frame.parent, importPage);
  assert.equal(figma.currentPage, importPage, '每个节点后应回到导入页');
  assert.equal(
    kit.children.some((node) => node.name === '归属测试'),
    false,
    '页面 Frame 不能直接落在 Kit 页或混进容器',
  );
  const components = kit.findAll((node) => node.type === 'COMPONENT');
  assert.equal(components.length, 2, '图标与按钮各一个主组件');
  assert.equal(
    result.frame.children.filter((node) => node.type === 'INSTANCE').length,
    2,
  );
  assert.ok(result.frame.children.some((node) => node.name === '普通文本'));
  assert.ok(result.frame.children.some((node) => node.name === '普通矩形'));
  assert.equal(
    kit.children.some((node) => node.name === '普通文本' || node.name === '普通矩形'),
    false,
  );
});

test('页数达到套餐上限时在当前页隔离 Kit，不阻断图标和按钮实例', async () => {
  const figma = createFigma();
  const originalPage = figma.currentPage;
  const existing = new MockNode(figma, 'FRAME');
  existing.name = '用户已有内容';
  originalPage.appendChild(existing);
  figma.createPage = () => {
    throw new Error('The Starter plan only comes with 3 pages');
  };
  const plugin = loadPlugin(figma);

  const result = await plugin.buildPage({
    name: '额度回归', w: 200, h: 100,
    nodes: [usbIcon, actionNode('label', '保存')],
  }, [], 0, 0, originalPage);

  assert.equal(result.skipped.length, 0, String(result.skipped));
  assert.equal(result.frame.parent, originalPage);
  assert.ok(originalPage.children.includes(existing), '不能删除当前页已有内容');
  const container = originalPage.children.find(
    (node) => node.getSharedPluginData('slimeworks', 'slimeKitContainer') === 'v1',
  );
  assert.ok(container, '应创建隔离 Kit 容器');
  assert.equal(container.findAll((node) => node.type === 'COMPONENT').length, 2);
  assert.equal(container.y, -2400, 'Kit 应远离普通页面内容');
  assert.equal(figma.currentPage, originalPage);
});

test('从其他批次页恢复位于 Page 1 的共享 Kit，不重复创建组件', async () => {
  const figma = createFigma();
  const firstPage = figma.currentPage;
  const plugin = loadPlugin(figma);
  await plugin.ensureIconComponent(usbIcon);
  const container = plugin.findAnyKitContainer();
  assert.ok(container);

  const batchPage = figma.createPage();
  batchPage.name = 'App Pages Desktop 测试批次';
  figma.currentPage = batchPage;
  const reopened = loadPlugin(figma);
  await reopened.ensureIconComponent(usbIcon);

  assert.equal(reopened.componentRegistry.icons.size, 1);
  assert.equal(container.findAll((node) => node.type === 'COMPONENT').length, 1);
  assert.equal(figma.root.children.filter((page) => page.name === 'SlimeWorks UI Kit').length, 1);
});

test('buildPage 将图标和按钮实例添加到当前导出帧，而不是因页面变量跳过', async () => {
  const figma = createFigma();
  const plugin = loadPlugin(figma);
  const page = figma.currentPage;
  const warnings = [];
  const originalWarn = console.warn;
  console.warn = (...args) => warnings.push(args.join(' '));
  try {
    const result = await plugin.buildPage({
      name: '回归页', w: 400, h: 300,
      nodes: [usbIcon, actionNode('label', '保存')],
    }, [], 0, 0, page);
    assert.equal(result.created, 2);
    assert.equal(result.frame.children.filter((n) => n.type === 'INSTANCE').length, 2);
    assert.deepEqual(warnings, []);
  } finally {
    console.warn = originalWarn;
  }
});
