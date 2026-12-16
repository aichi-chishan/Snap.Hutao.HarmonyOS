const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { test } = require('node:test');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const root = path.resolve(__dirname, '../entry/src/main/ets');

function harness(available = true, supported = true) {
  const state = { mode: 1, level: 1, ambient: 0.5 };
  const storage = new Map([['materialMode', 1], ['materialLevel', 1]]);
  const uiMaterial = { Material: { empty: 'empty-material' }, ImmersiveStyle: { ULTRA_THIN: 0, THIN: 1, REGULAR: 2, THICK: 3 },
    isImmersiveMaterialSupported: () => supported,
    ImmersiveMaterial: class { constructor(options) { this.options = options; } } };
  const mocks = {
    '@kit.ArkUI': { uiMaterial, LengthMetrics: { vp: value => ({ value, unit: 'vp' }) } }, '@kit.BasicServicesKit': { deviceInfo: { apiAvailable: () => available } },
    '../data/prefs/PreferencesStore': { PreferencesStore: {
      getMaterialMode: () => state.mode, getMaterialLevel: () => state.level,
      setMaterialMode: value => state.mode = value, setMaterialLevel: value => state.level = value,
      setAmbientStrength: value => state.ambient = value,
    } }, './Logger': { Logger: { warn() {} } },
  };
  const source = fs.readFileSync(path.join(root, 'common/UiSurface.ets'), 'utf8');
  const compiled = ts.transpileModule(source, { reportDiagnostics: true,
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 } });
  assert.equal(compiled.diagnostics.length, 0);
  const module = { exports: {} };
  vm.runInNewContext(compiled.outputText, { module, exports: module.exports,
    AppStorage: { get: key => storage.get(key), setOrCreate: (key, value) => storage.set(key, value) },
    $r: name => name, Color: { Transparent: 'transparent' }, BlurStyle: { NONE: 'none', COMPONENT_THIN: 'thin',
      COMPONENT_REGULAR: 'regular', COMPONENT_THICK: 'thick', COMPONENT_ULTRA_THICK: 'ultra-thick' },
    ButtonStyleMode: { NORMAL: 'normal' }, ButtonType: { Normal: 'rectangle', Capsule: 'capsule' },
    HoverEffect: { Highlight: 'highlight' },
    require: id => { assert.ok(id in mocks, id); return mocks[id]; } });
  const node = { material: undefined, background: '', blur: undefined, effect: undefined, shadowValue: undefined, nativeCalls: 0,
    systemMaterial(value) { this.material = value; this.nativeCalls++; },
    backgroundColor(value) { this.background = value; },
    backgroundBlurStyle(value) { this.blur = value; this.effect = undefined; },
    backgroundEffect(value) { this.effect = value; this.blur = undefined; },
    shadow(value) { this.shadowValue = value; },
    menuSystemMaterial(value) { this.menuMaterial = value; },
    buttonStyle(value) { this.buttonStyleValue = value; this.background = 'system'; this.foreground = 'system'; },
    type(value) { this.buttonType = value; },
    fontSize(value) { this.buttonFontSize = value; },
    fontColor(value) { this.foreground = value; },
    border(value) { this.stroke = value; this.radius = value.radius ?? 0; },
    borderWidth(value) { this.stroke = { ...this.stroke, width: value }; },
    borderColor(value) { this.stroke = { ...this.stroke, color: value }; },
    borderRadius(value) { this.radius = value; },
    padding(value) { this.insets = value; },
    hoverEffect(value) { this.hover = value; },
  };
  return { ...module.exports, state, storage, node };
}

test('custom cards stay readable and immediately change glass level without unsupported native material', () => {
  const h = harness();
  new h.CardSurfaceModifier(1, 0).applyNormalAttribute(h.node);
  assert.equal(h.node.material, 'empty-material');
  assert.equal(h.node.effect.radius, 12);
  new h.CardSurfaceModifier(1, 2).applyNormalAttribute(h.node);
  assert.equal(h.node.material, 'empty-material');
  assert.equal(h.node.effect.radius, 24);
  new h.CardSurfaceModifier(0, 2).applyNormalAttribute(h.node);
  assert.equal(h.node.material, 'empty-material');
  assert.equal(h.node.background, 'transparent', 'the effect owns the only tinted layer');
  assert.equal(h.node.effect.color, 'app.color.card_surface');
  assert.equal(h.node.effect.radius, 16);
  assert.equal(h.node.blur, undefined, 'do not add another preset material mask');
  assert.equal(h.node.shadowValue.radius, 8);
  new h.CardSurfaceModifier(1, 1).applyNormalAttribute(h.node);
  assert.equal(h.node.material, 'empty-material');
  assert.equal(h.node.effect.radius, 18);
  assert.equal(h.node.effect.color, 'app.color.card_glass');
  assert.equal(h.node.stroke.color, 'app.color.card_stroke');
  assert.equal(h.node.radius, h.UiSurface.CARD_RADIUS);
  assert.equal(h.node.background, 'transparent');
  assert.equal(h.node.shadowValue.radius, 8);
});

test('settings publish the new value before synchronizing legacy ambient settings', () => {
  const h = harness();
  h.UiSurface.setMode(0);
  assert.equal(h.storage.get('materialMode'), 0);
  assert.equal(h.state.ambient, 0);
  h.UiSurface.setMode(1);
  assert.equal(h.state.ambient, 0.5);
  h.UiSurface.setLevel(2);
  assert.equal(h.storage.get('materialLevel'), 2);
  assert.equal(h.state.ambient, 1);
});

test('action buttons use themed text and compact frosted or accent surfaces when the role changes', () => {
  const { AppButtonModifier, node } = harness();
  new AppButtonModifier(1, 2).applyNormalAttribute(node);
  assert.equal(node.buttonStyleValue, 'normal');
  assert.equal(node.buttonType, 'rectangle');
  assert.equal(node.buttonFontSize, 13);
  assert.equal(node.foreground, 'app.color.text_primary');
  assert.equal(node.background, 'transparent');
  assert.equal(node.effect.color, 'app.color.control_glass');
  assert.equal(node.effect.radius, 12);
  assert.equal(node.stroke.color, 'app.color.control_stroke');
  assert.equal(node.radius, AppButtonModifier.CORNER_RADIUS);
  assert.equal(node.insets.left, 12);
  assert.equal(node.hover, 'highlight');
  assert.equal(node.shadowValue.radius, 0);

  new AppButtonModifier(1, 2, true).applyNormalAttribute(node);
  assert.equal(node.background, 'app.color.app_primary');
  assert.equal(node.foreground, 'app.color.on_accent');
  assert.equal(node.effect, undefined, 'switching to primary clears the previous frosted effect');
  assert.equal(node.stroke.width, 0);
  assert.equal(node.shadowValue.radius, 0);
  assert.equal(node.radius, AppButtonModifier.CORNER_RADIUS, 'changing the border must not reset the corner radius');

  new AppButtonModifier(0, 2).applyNormalAttribute(node);
  assert.equal(node.background, 'transparent');
  assert.equal(node.effect.radius, 6);
  assert.equal(node.effect.color, 'app.color.control_surface');
  assert.equal(node.stroke.width, 0.5);
  new AppButtonModifier(0, 2, false, true).applyNormalAttribute(node);
  assert.equal(node.buttonType, 'capsule', 'explicit capsule variants keep their native shape');
  new AppButtonModifier(0, 2).applyNormalAttribute(node);
  assert.equal(node.buttonType, 'rectangle');
  assert.equal(node.radius, AppButtonModifier.CORNER_RADIUS);
});

test('native controls and Select menus explicitly disable application-default immersive material', () => {
  const h = harness();
  new h.SelectMaterialModifier(1, 2).applyNormalAttribute(h.node);
  assert.equal(h.node.menuMaterial.options.style, 3, 'menu uses the overlay tier');
  assert.equal(h.node.material.options.style, 2, 'closed select stays a control');
  assert.equal(h.node.effect.radius, 12);
  new h.SelectMaterialModifier(0, 2).applyNormalAttribute(h.node);
  assert.equal(h.node.material, 'empty-material');
  assert.equal(h.node.menuMaterial, 'empty-material');
  new h.ControlMaterialModifier(1, 0).applyNormalAttribute(h.node);
  assert.equal(h.node.material.options.style, 0);
  new h.ControlMaterialModifier(0, 0).applyNormalAttribute(h.node);
  assert.equal(h.node.material, 'empty-material');
});

test('shell keeps glass while native dialogs check both API availability and hardware support', () => {
  const h = harness();
  new h.ShellSurfaceModifier(1, -1).applyNormalAttribute(h.node);
  assert.equal(h.node.material, 'empty-material');
  assert.equal(h.node.effect.radius, 16);
  assert.equal(h.node.effect.color, 'app.color.nav_surface');
  assert.equal(h.node.background, 'transparent');
  assert.equal(h.node.shadowValue.radius, 0, 'adjoining shell surfaces must not paint shadows over each other');
  new h.ShellSurfaceModifier(1, 2).applyNormalAttribute(h.node);
  assert.equal(h.node.material, 'empty-material');
  assert.equal(h.node.effect.radius, 22);
  assert.equal(h.UiSurface.material(h.SurfaceClass.OVERLAY_MODAL, 1, 2).options.style, 3);
  const noHardware = harness(true, false);
  assert.equal(noHardware.UiSurface.dialogMaterial(), 'empty-material');
  const unsupported = harness(false);
  new unsupported.CardSurfaceModifier(1, 2).applyNormalAttribute(unsupported.node);
  assert.equal(unsupported.node.nativeCalls, 0);
  assert.equal(unsupported.node.background, 'transparent');
  assert.equal(unsupported.node.effect.color, 'app.color.card_glass');
});

test('UI surface calls read observable settings and homepage cards share the same material path', () => {
  for (const dir of ['components', 'pages']) {
    for (const name of fs.readdirSync(path.join(root, dir)).filter(name => name.endsWith('.ets'))) {
      const source = fs.readFileSync(path.join(root, dir, name), 'utf8');
      assert.doesNotMatch(source, /new (?:Card|Shell|Overlay)SurfaceModifier\(\)/, name);
    }
  }
  const index = fs.readFileSync(path.join(root, 'pages/Index.ets'), 'utf8');
  assert.match(index, /new ShellSurfaceModifier\(this\.materialModeNum, this\.materialLevelNum\)/);
  assert.match(index, /barBackgroundBlurStyle\(this\.materialEffect\(\)\.materialType === hdsMaterial\.MaterialType\.NONE/);
  const press = fs.readFileSync(path.join(root, 'components/PressCard.ets'), 'utf8');
  assert.match(press, /new CardSurfaceModifier\(this\.surfaceMode, this\.surfaceLevel/);
  assert.doesNotMatch(press, /\.backgroundEffect\(/);
});

test('shell uses one continuous backdrop and wallpaper stays sharp like the Windows reference', () => {
  const index = fs.readFileSync(path.join(root, 'pages/Index.ets'), 'utf8');
  const shell = index.slice(index.indexOf('  wideShell() {'), index.indexOf('  shellBackdrop() {'));
  const backdrop = index.slice(index.indexOf('  shellBackdrop() {'), index.indexOf('  topBar() {'));
  const sideNav = index.slice(index.indexOf('  sideNav() {'), index.indexOf('  navItemHome('));
  const rootStack = index.slice(index.indexOf('  build() {'),index.indexOf('  phoneShell() {'));
  assert.ok(rootStack.includes('WallpaperLayer('));
  assert.ok(rootStack.indexOf('WallpaperLayer(')<rootStack.indexOf('this.wideShell()'));
  assert.ok(rootStack.indexOf('WallpaperLayer(')<rootStack.indexOf('this.phoneShell()'));
  assert.doesNotMatch(shell,/WallpaperLayer\(/);
  assert.ok(shell.indexOf('this.shellBackdrop()') < shell.indexOf('this.topBar()'));
  assert.match(shell, /\.padding\(\{ top: this\.topAvoidVp \}\)/, 'keep the verified status-bar inset on the foreground');
  assert.equal((backdrop.match(/\.attributeModifier\(this\.panelMaterial\(\)\)/g) || []).length, 2);
  assert.match(backdrop, /\.height\(this\.topAvoidVp \+ \(this\.isWide \? 40 : 44\)\)/);
  assert.match(backdrop, /\.layoutWeight\(1\)/, 'the sidebar backdrop occupies only the height below the top strip');
  assert.match(backdrop, /HitTestMode\.BLOCK_DESCENDANTS/, 'decorative materials cannot consume control touches');
  assert.doesNotMatch(sideNav, /\.attributeModifier\(this\.panelMaterial\(\)\)|\.backgroundBlurStyle\(/);
  const wallpaper = fs.readFileSync(path.join(root, 'components/WallpaperLayer.ets'), 'utf8');
  assert.doesNotMatch(wallpaper, /\.blur\(|\.saturate\(|\.brightness\(/);
  assert.match(wallpaper, /\.opacity\(this\.imgOpacity\)/);
  for (const theme of ['base', 'dark']) {
    const colors = JSON.parse(fs.readFileSync(path.join(root, `../resources/${theme}/element/color.json`), 'utf8')).color;
    for (const name of ['nav_surface', 'nav_selected']) {
      const value = colors.find(item => item.name === name)?.value;
      assert.match(value, /^#[0-9a-f]{8}$/i);
      const alpha = parseInt(value.slice(1, 3), 16);
      if (name === 'nav_surface') assert.ok(alpha >= 96 && alpha <= 144, theme + ' nav stays translucent on bright wallpaper');
      else assert.ok(alpha > 0 && alpha <= 45, theme + ' selection does not obscure the shell');
    }
  }
});

test('settings rows use a single inset, native active state and no extra blur on their host', () => {
  const h = harness();
  for (const selected of [false, true, false]) {
    new h.InsetSurfaceModifier(selected).applyNormalAttribute(h.node);
    assert.equal(h.node.effect, undefined);
    assert.equal(h.node.shadowValue, undefined);
    assert.equal(h.node.background, selected ? 'app.color.app_primary_bg' : 'app.color.card_inner_tint');
    assert.equal(h.node.stroke.color, selected ? 'app.color.app_primary' : 'app.color.inset_stroke');
    assert.equal(h.node.radius, h.UiSurface.INSET_RADIUS);
  }
  const settings = fs.readFileSync(path.join(root, 'pages/SettingPage.ets'), 'utf8');
  for (const id of ['appearance', 'storage', 'verification', 'ai', 'account', 'home', 'other']) {
    const start = settings.indexOf('private ' + id + 'SettingsGroup()');
    assert.ok(start >= 0, id);
    const section = settings.slice(start, settings.indexOf('\n  }', start));
    assert.equal((section.match(/new CardSurfaceModifier\(/g) || []).length, 1, id);
    assert.ok(section.includes("this.groupPositions.set('" + id + "'"), 'relative anchor belongs to the section');
  }
  const choices = fs.readFileSync(path.join(root, 'components/AppearanceChoices.ets'), 'utf8');
  assert.match(settings, /MaterialChoice\(\)/);
  assert.match(choices, /accessibilitySelected\(this.materialLevelNum === value\)/);
  assert.match(choices, /accessibilitySelected\(this.materialModeNum === value\)/);
  assert.match(choices, /UiSurface\.setMode\(/);
  assert.match(choices, /UiSurface\.setLevel\(/);
  assert.match(choices, /\.width\(this\.stacked \? '100%' : '49%'\)/);
  assert.match(choices, /Number\(area.width\)[\s\S]*width < 400/);
});

test('all glass tiers distinguish buttons from surfaces, keep muted text readable and share edge metrics', () => {
  const { UiSurface: surface, SurfaceClass } = harness();
  for (const mode of [0, 1]) {
    for (const level of [-1, 0, 1, 2]) {
      const control = surface.controlEffect(mode, level);
      const card = surface.surfaceEffect(SurfaceClass.CONTENT_SURFACE, mode, level);
      const overlay = surface.surfaceEffect(SurfaceClass.OVERLAY_MODAL, mode, level);
      assert.ok(0 < control.radius && control.radius < card.radius && card.radius < overlay.radius);
    }
  }
  assert.equal(surface.scrollEdge(true).fadingEdgeLength.value, 10);
  assert.equal(surface.scrollEdge().fadingEdgeLength.value, 20);
  assert.equal(surface.scrollEdge(), surface.scrollEdge(false));
  const rgb = value => value.slice(-6).match(/../g).map(x => parseInt(x, 16));
  function tint(value, bg) {
    const a = parseInt(value.slice(1, 3), 16) / 255;
    return rgb(value).map((v, i) => v * a + bg[i] * (1 - a));
  }
  function luminance(c) {
    const v = c.map(x => x / 255).map(x => x <= 0.04045 ? x / 12.92 : ((x + 0.055) / 1.055) ** 2.4);
    return 0.2126 * v[0] + 0.7152 * v[1] + 0.0722 * v[2];
  }
  for (const theme of ['base', 'dark']) {
    const entries = JSON.parse(fs.readFileSync(path.join(root, '../resources', theme, 'element/color.json'))).color;
    const colors = Object.fromEntries(entries.map(c => [c.name, c.value]));
    for (const image of [[0,0,0],[255,255,255]]) {
      for (const [ink,surface] of [['image_foreground','image_scrim'],['image_foreground','reward_badge_scrim'],
        ['ann_time_blue','ann_time_surface'],['ann_time_red','ann_time_surface'],['image_foreground','ann_time_surface']]) {
        const a = luminance(rgb(colors[ink])), b = luminance(tint(colors[surface],image));
        assert.ok((a + 0.05)/(b + 0.05) >= 4.5,[theme,ink,surface,image[0]].join(' '));
      }
    }
    for (const name of ['card_surface', 'card_glass', 'sheet_material_tint']) {
      const backdrop = theme === 'dark' ? [165, 165, 165] : [100, 100, 100];
      const card = tint(colors[name], backdrop);
      for (const [ink, bg] of [['text_primary', card], ['text_secondary', card],
        ['danger_text',card],['success_text',card],['notice_text',card],
        ['success_text',tint(colors.success_bg,card)],['notice_text',tint(colors.notice_bg,card)],
        ['five_star_text',tint(colors.card_inner_tint,card)],['four_star_text',tint(colors.card_inner_tint,card)],
        ['three_star_text',tint(colors.card_inner_tint,card)],
        ['five_star_text',tint('#33'+colors.five_star.slice(-6),card)],
        ['four_star_text',tint('#33'+colors.four_star.slice(-6),card)],
        ['three_star_text',tint('#33'+colors.three_star.slice(-6),card)],
        ['text_primary', tint(colors.control_glass, card)], ['on_accent', rgb(colors.app_primary)]]) {
        const a = luminance(bg), b = luminance(rgb(colors[ink]));
        const ratio = (Math.max(a, b) + 0.05) / (Math.min(a, b) + 0.05);
        assert.ok(ratio >= 4.5, [theme, name, ink, ratio].join(' '));
      }
    }
  }
});

test('bounded home, roster, filter and sheet scroll owners enable the shared ArkUI edge treatment', () => {
  for (const [file, minimum] of Object.entries({ 'pages/Index': 3, 'pages/CharacterPage': 3, 'pages/GachaLogPage': 3,
    'components/HomeSignInCard': 1, 'components/HomeCalendarCard': 2, 'components/HomeAnnouncementCard': 1,
    'components/CharacterFilterBox': 2, 'components/CharacterSkillSheet': 1, 'pages/WikiAvatarPage': 3,
    'pages/WikiMonsterPage': 3, 'pages/WikiWeaponPage': 3, 'pages/BackpackPage': 2, 'pages/AchievementPage': 2 })) {
    const source = fs.readFileSync(path.join(root, file + '.ets'), 'utf8');
    assert.ok((source.match(/\.fadingEdge\([^,]+, UiSurface\.scrollEdge\(/g) || []).length >= minimum, file);
  }
});

test('each ArkUI sheet has its own anchor, including character talents and all four note surfaces', () => {
  for (const dir of ['components', 'pages']) {
    for (const name of fs.readdirSync(path.join(root, dir)).filter(name => name.endsWith('.ets'))) {
      const source = fs.readFileSync(path.join(root, dir, name), 'utf8').replaceAll('\r\n', '\n');
      // Strip the argument list of each bindSheet. Two consecutive modifiers on a node replace one another.
      const hosts = source.replace(/\.bindSheet\(\$\$this\.\w+,[\s\S]*?\}\)(?=\s*(?:\n|$))/g, '.sheet()');
      assert.doesNotMatch(hosts, /\.sheet\(\)\s*\.sheet\(\)/, name);
      if (name === 'CharacterPage.ets') {
        assert.match(source, /Scroll\(this.detailScroller\)[\s\S]*?\.bindSheet\(\$\$this.showSkillSheet[\s\S]*?\n  build\(\)/);
      }
      if (name === 'DailyNotePage.ets') {
        assert.equal((source.match(/\.bindSheet\(/g) || []).length, 4);
        assert.match(source, /this.toolbarActions\(\)[\s\S]*?\.bindSheet\(\$\$this.showCardBackground[\s\S]*?this.noteWaterfall\(\)/);
      }
    }
  }
});

test('the native fade exposes the frosted card without a second mask or a gesture-intercepting overlay', () => {
  const { UiSurface }=harness();
  for (const [mode,level,expected] of [[0,-1,20],[1,-1,22],[1,0,14],[1,1,22],[1,2,28]]) {
    assert.equal(UiSurface.scrollEdge(false,mode,level).fadingEdgeLength.value,expected);
    assert.equal(UiSurface.scrollEdge(true,mode,level).fadingEdgeLength.value,10);
  }
  const page=fs.readFileSync(path.join(root,'pages/Index.ets'),'utf8');
  const panes=page.slice(page.indexOf('  homeTabWide()'),page.indexOf('// Windows UniformPanel',page.indexOf('  homeTabWide()')));
  assert.equal((panes.match(/\.fadingEdge\(true, UiSurface\.scrollEdge\(false, this.materialModeNum, this.materialLevelNum\)\)/g)||[]).length,2);
  assert.equal((panes.match(/\.nestedScroll\(\{ scrollForward: NestedScrollMode.SELF_FIRST, scrollBackward: NestedScrollMode.SELF_FIRST/g)||[]).length,2);
  assert.match(panes,/new CardSurfaceModifier\(/);
  assert.doesNotMatch(panes,/linearGradientBlur\(|ScrollBlurModifier|activityEdges\(|\.backgroundEffect\(|\.onDidScroll\(/);
});

test('native inputs share a readable field and a focus outline without sampling the card twice', () => {
  const { FieldSurfaceModifier, node, UiSurface } = harness();
  const field = new FieldSurfaceModifier(1,2);
  field.applyNormalAttribute(node);
  assert.equal(node.background,'app.color.field_glass');
  assert.equal(node.radius,UiSurface.CONTROL_RADIUS);
  assert.equal(node.effect,undefined);
  field.applyFocusedAttribute(node);
  assert.equal(node.stroke.color,'app.color.app_primary');
  new FieldSurfaceModifier(1,0).applyNormalAttribute(node);
  assert.equal(node.stroke.color,'app.color.field_stroke');
  assert.equal(node.background,'app.color.field_surface');
  for (const dir of ['components','pages']) {
    for (const name of fs.readdirSync(path.join(root,dir)).filter(n=>n.endsWith('.ets'))) {
      const source=fs.readFileSync(path.join(root,dir,name),'utf8');
      const inputs=(source.match(/^\s*(?:TextInput|TextArea|Search)\(\{/gm)||[]).length;
      if (inputs) assert.equal((source.match(/new FieldSurfaceModifier\(/g)||[]).length,inputs,name);
    }
  }
});

test('native sheets own their material; normal and unsupported systems receive a full tinted blur', () => {
  const enabled = harness().UiSurface;
  assert.equal(enabled.overlayBlur(1,2),undefined);
  assert.equal(enabled.overlayTint(1,2),undefined);
  assert.equal(enabled.overlayBlur(0,2),'thick');
  assert.equal(enabled.overlayTint(0,2),'app.color.sheet_material_tint');
  for (const api of [harness(false).UiSurface,harness(true,false).UiSurface]) {
    assert.equal(api.overlayBlur(1,2),'ultra-thick');
    assert.equal(api.overlayTint(1,2),'app.color.sheet_material_tint');
  }
  for(const dir of ['pages','components']) {
    for(const name of fs.readdirSync(path.join(root,dir)).filter(file=>file.endsWith('.ets'))) {
      const file=fs.readFileSync(path.join(root,dir,name),'utf8');
      const panels=(file.match(/\.bind(?:Sheet|Popup)\(/g)||[]).length;
      assert.equal((file.match(/UiSurface\.overlayBlur\(/g)||[]).length,panels,name);
      assert.equal((file.match(/UiSurface\.overlayTint\(/g)||[]).length,panels,name);
    }
  }
});

test('selected view glyphs use accent ink, and an empty backpack has one accessible primary action',()=>{
  const achievements=fs.readFileSync(path.join(root,'pages/AchievementPage.ets'),'utf8');
  const switcher=achievements.slice(achievements.indexOf('  viewButton('),achievements.indexOf('  archiveSelector('));
  assert.match(switcher,/sys\.symbol\.list_bullet/);
  assert.match(switcher,/sys\.symbol\.square_grid_2x2/);
  assert.match(switcher,/app\.color\.on_accent/);
  assert.match(switcher,/accessibilitySelected/);
  const bag=fs.readFileSync(path.join(root,'pages/BackpackPage.ets'),'utf8');
  const first=bag.slice(bag.indexOf('private firstArchive('),bag.indexOf('  categoryTab('));
  for (const field of ['bag_empty','bag_header_hint','bag_create_title','CardSurfaceModifier']) assert.ok(first.includes(field));
  assert.equal((first.match(/this\.openSheet\('create'\)/g)||[]).length,1);
});

test('image badges use their own foreground and calendar tags use the matching semantic color pair',()=>{
  const read=name=>fs.readFileSync(path.join(root,name+'.ets'),'utf8');
  const expected={'pages/SpiralAbyssPage':1,'pages/HardChallengePage':1,'pages/RoleCombatPage':2,
    'pages/GachaLogPage':1,'components/WishRefreshDialog':1};
  for(const [page,count] of Object.entries(expected)){
    const source=read(page);
    const badges=source.match(/\.fontColor\(\$r\('app.color.image_foreground'\)\)[^;]{0,320}?\.backgroundColor\(\$r\('app.color.image_scrim'\)\)/g)??[];
    assert.equal(badges.length,count,page);
    assert.doesNotMatch(source,/fontColor\(Color\.White\)/);
  }
  assert.match(read('pages/HardChallengePage'),/Text\('★'\)[^;]{0,100}on_accent[^;]{0,160}app_primary'/);
  assert.match(read('pages/CalendarPage'),/ActCalendarType\.CARD_POOL \? \$r\('app.color.on_accent'\) : \$r\('app.color.notice_text'\)[\s\S]{0,240}app.color.notice_bg/);
  assert.match(read('pages/SignInPage'),/app.color.success_text[\s\S]{0,180}app.color.success_bg/);
  assert.match(read('components/AnnouncementTile'),/app.color.ann_time_surface/);
  assert.doesNotMatch(read('components/HomeActCard'),/fontColor\(Color\.White\)/);
});

test('wiki descriptions stay on material, image captions stay readable and narrow art retains both ascension previews',()=>{
  const page=kind=>fs.readFileSync(path.join(root,'pages/Wiki'+kind+'Page.ets'),'utf8');
  const weapon=page('Weapon'),monster=page('Monster');
  const detail=weapon.slice(weapon.indexOf('  detailPanel()'),weapon.indexOf('  weaponProfile()'));
  const art=weapon.slice(weapon.indexOf('  weaponProfile()'),weapon.indexOf('  materialsCard()'));
  assert.match(detail,/this\.weaponProfile\(\)[\s\S]*Text\(this\.current!\.description\)[\s\S]*CardSurfaceModifier[\s\S]*this\.baseValueCard\(\)/);
  assert.match(art,/Scroll\(\)[\s\S]*ascensionIcon\(false\)[\s\S]*ascensionIcon\(true\)[\s\S]*UiSurface\.scrollEdge\(true\)/);
  assert.match(art,/\.aspectRatio\(2\)/);
  assert.equal((art.match(/app.color.image_scrim/g)??[]).length,2);
  assert.equal((art.match(/app.color.image_foreground/g)??[]).length,2);
  const profile=monster.slice(monster.indexOf('  monsterProfile()'),monster.indexOf('  resistanceCard()'));
  assert.match(profile,/WikiDetailText\(\{ plainText: this\.current!\.description, markupText: this\.current!\.descriptionMarkup \}\)[\s\S]*affixes[\s\S]*new CardSurfaceModifier/);
  const paragraph=fs.readFileSync(path.join(root,'components/WikiDetailText.ets'),'utf8');
  assert.match(paragraph,/@Builder\s+export function WikiDetailText\(\$\$: WikiDetailTextOptions\)/);
  assert.match(paragraph,/Text\(\)\s*\{[\s\S]*detailParts\(\$\$\.plainText, \$\$\.markupText\)/);
  assert.match(paragraph,/Span\(part\.text\)\.fontColor\(\$r\('app\.color\.app_primary_text'\)\)/);
  assert.match(paragraph,/\.fontColor\(\$r\('app\.color\.text_secondary'\)\)[\s\S]*\.copyOption\(CopyOptions\.InApp\)/);
  assert.doesNotMatch(paragraph,/\.backgroundColor\(|#[a-f0-9]{6}/i);
  for (const kind of ['Avatar','Weapon','Monster']) {
    const source=page(kind);
    assert.match(source,/WikiSourceNote\(\)/);
    assert.match(source,/sys.symbol.chevron_up/);
    if(kind!=='Monster')assert.match(source,/type: ToggleType.Switch, isOn: this\.curPromoted/);
  }
});

test('vertical fading edges follow observed material settings and leave the toolbar outside the scrollable viewport',()=>{
  const paths=[];
  for (const dir of ['components','pages']) {
    for(const name of fs.readdirSync(path.join(root,dir)).filter(n=>n.endsWith('.ets'))) {
      const source=fs.readFileSync(path.join(root,dir,name),'utf8');
      assert.doesNotMatch(source,/\.fadingEdge\([^,\n]+,\s*UiSurface\.scrollEdge\(\)\)/,name+' must react to material changes');
      for(const [,mode,level] of source.matchAll(/UiSurface\.scrollEdge\(false, this\.(\w+), this\.(\w+)\)/g)) {
        for(const [key,field] of [['materialMode',mode],['materialLevel',level]]) {
          assert.match(source,new RegExp("@Storage(?:Link|Prop)\\('"+key+"'\\)[^\\n]*\\b"+field+"\\b"),name+' '+field);
        }
        paths.push(name);
      }
    }
  }
  for (const file of ['WindowsImportPanel','CharacterArchivePanel','CultivationDraftEditor','CultivationPage',
    'WikiWeaponPage','UserPage','SignInPage','LaunchGamePage','GachaLogPage','ChallengePeriodRail']) {
    assert.ok(paths.includes(file+'.ets'),file);
  }
  for (const name of ['UserPage','SignInPage']) {
    const source=fs.readFileSync(path.join(root,'pages',name+'.ets'),'utf8');
    assert.match(source,/this\.header\(\)[\s\S]+?Scroll\(\)[\s\S]+?\.layoutWeight\(1\)\s*\.align\(Alignment\.Top\)\s*\.fadingEdge\(/,name);
  }
  console.log('Material-aware vertical fades='+paths.length);
});
