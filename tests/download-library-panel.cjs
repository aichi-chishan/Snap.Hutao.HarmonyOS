// Run the production review handlers and status snapshots. Native prompts are controlled in memory.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { test } = require('node:test');
const vm = require('node:vm');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const root = path.resolve(__dirname, '../entry/src/main');
const read = file => fs.readFileSync(path.join(root, file), 'utf8').replaceAll('\r\n', '\n');
const controls = read('ets/components/LibraryDownloadControls.ets');
function compile(source) {
  const result = ts.transpileModule(source, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 }, reportDiagnostics: true,
  });
  assert.equal(result.diagnostics.length, 0);
  return result.outputText;
}
const model = {};
vm.runInNewContext(compile(read('ets/model/LibraryManifest.ets')), { exports: model });
const { LibraryAction: Action, LibraryPack: Pack, LibraryStatus } = model;
const methods = compile(controls.slice(0, controls.indexOf('  @Builder'))
  .replace('@Component\nexport struct', 'export class')
  .replace(/@(State|ObjectLink|Prop)\s+|@(Watch|StorageProp)\('[^']+'\)\s+/g, '') + '}');

function harness(locale = 'base') {
  const strings = JSON.parse(read(`resources/${locale}/element/download_library.json`)).string;
  const labels = new Map(strings.map(row => [row.name, row.value]));
  const resourceManager = { getStringSync(id, ...args) {
    let index = 0;
    return (labels.get(id) ?? id).replace(/%[ds]/g, () => String(args[index++]));
  } };
  const dialogs = [], toasts = [], started = [];
  const prompt = {
    showDialog(options) { return new Promise(resolve => dialogs.push({ options, choose: index => resolve({ index }) })); },
    showToast({ message }) { toasts.push(message.id); },
  };
  const exports = {};
  const dependencies = {
    '../common/UiSurface': { UiSurface: { dialogMaterial: () => 'dialog' } },
    '../model/LibraryManifest': model,
    '../viewmodel/DownloadLibraryViewModel': model,
  };
  vm.runInNewContext(methods, {
    exports, require: id => dependencies[id], $r: key => ({ id: key.split('.').at(-1) }),
  });
  const status = Object.assign(new LibraryStatus(), {
    phase: 'ready', revision: 27, pack: Pack.ART, total: 10000, savedCount: 200,
    shared: true, path: 'Download/' + 'very-long-folder-'.repeat(12), cacheCount: 9999, cacheBytes: 256 * 1048576,
  });
  Object.assign(status.art, { total: 7, savedCount: 1, networkBytes: 3 * 1048576 });
  const panel = new exports.LibraryDownloadControls();
  panel.active = true;
  panel.allowClear = true;
  panel.vm = {
    status, size: bytes => bytes / 1048576 + ' MiB', selected() { return this.status.totals(this.status.pack); },
    async manage(action, revision) { started.push([action, revision]); return true; },
  };
  panel.getUIContext = () => ({ getHostContext: () => ({ resourceManager }), getPromptAction: () => prompt });
  panel.aboutToAppear();
  return { panel, status, dialogs, toasts, started, clear: () => panel.run(Action.CLEAR_CACHE) };
}

for (const locale of ['base', 'en']) {
  test(`cache review names all groups and retained data before the long location (${locale})`, async () => {
    const h = harness(locale);
    const request = h.clear();
    await h.clear();
    assert.equal(h.dialogs.length, 1);
    const { options, choose } = h.dialogs[0];
    assert.equal(options.title.id, 'library_clear_all');
    const labels = JSON.parse(read(`resources/${locale}/element/download_library.json`)).string;
    assert.match(labels.find(row => row.name === options.title.id).value, /所有分组|all groups/);
    assert.equal(options.buttons[1].color.id, 'danger_text');
    assert.match(options.message, /9999.*256 MiB/);
    assert.match(options.message, /保留离线原图和导出文件|Offline originals and exports will be kept/);
    assert.ok(options.message.endsWith('\n' + h.status.path + ' / 缓存'));
    assert.deepEqual(h.started, []);
    h.panel.vm.status = h.status.copy();
    choose(1);
    await request;
    assert.deepEqual(h.started, [[Action.CLEAR_CACHE, 27]]);
    assert.equal(h.panel.reviewing, false);
  });
}

test('a refresh, range change, directory change or new cache estimate invalidates a pending confirmation', async () => {
  for (const change of [{ revision: 28 }, { pack: Pack.ICONS }, { path: 'Download/other' }, { shared: false },
    { cacheCount: 9998 }, { cacheBytes: 123 }, { saving: true }, { busy: true }]) {
    const h = harness();
    const request = h.clear();
    Object.assign(h.status, change);
    h.dialogs[0].choose(1);
    await request;
    assert.deepEqual(h.started, [], JSON.stringify(change));
    assert.deepEqual(h.toasts, ['storage_busy']);
    assert.equal(h.panel.reviewing, false);
  }
});

test('first use, an empty cache and cancelled or detached reviews cannot remove files', async () => {
  const h = harness();
  h.panel.allowClear = false;
  await h.clear();
  h.panel.allowClear = true;
  h.status.cacheCount = 0;
  await h.clear();
  assert.equal(h.dialogs.length, 0);
  h.status.cacheCount = 1;
  h.status.shared = false;
  h.status.path = '/private/never-display';
  const cancel = h.clear();
  assert.doesNotMatch(h.dialogs[0].options.message, /private|never-display/);
  assert.match(h.dialogs[0].options.message, /暂存于应用内/);
  h.dialogs[0].choose(0);
  await cancel;
  const stale = h.clear();
  h.panel.aboutToDisappear();
  h.panel.aboutToAppear();
  const fresh = h.clear();
  h.dialogs[1].choose(1);
  await stale;
  assert.equal(h.panel.reviewing, true);
  h.dialogs[2].choose(0);
  await fresh;
  assert.deepEqual(h.started, []);
  assert.deepEqual(h.toasts, []);
});

test('downloads still review only the selected group and verification needs no write confirmation', async () => {
  const h = harness();
  const request = h.panel.run(Action.DOWNLOAD);
  assert.match(h.dialogs[0].options.message, /立绘与名片.*1 \/ 7.*3 MiB/);
  assert.ok(h.dialogs[0].options.message.endsWith(' / 数据'));
  h.dialogs[0].choose(1);
  await request;
  await h.panel.run(Action.VERIFY);
  assert.equal(h.dialogs.length, 1);
  assert.deepEqual(h.started, [[Action.DOWNLOAD, 27], [Action.VERIFY, 27]]);
});

test('the full-width download location is locally selectable and totals can wrap independently', () => {
  const panel = read('ets/components/DownloadLibraryPanel.ets');
  const metric = panel.slice(panel.indexOf('  private metric('), panel.indexOf('  build()'));
  assert.match(metric, /FlexWrap\.Wrap/);
  assert.doesNotMatch(metric, /maxLines\(|minWidth:|\.layoutWeight\(/);
  const place = panel.slice(panel.indexOf('Button($r(\'app.string.common_refresh\')'), panel.indexOf('this.metric(true)'));
  assert.match(place, /\}\.width\('100%'\)\s+Text\(this\.vm\.status\.phase/);
  assert.match(place, /\.width\('100%'\).*WordBreak\.BREAK_ALL/);
  assert.match(place, /copyOption\(this\.vm\.status\.shared .*CopyOptions\.LocalDevice : CopyOptions\.None/);
  assert.doesNotMatch(place, /maxLines\(|textOverflow\(/);
  assert.doesNotMatch(controls.slice(controls.indexOf('  private actions()'), controls.indexOf('  private cacheAction()')),
    /LibraryAction\.CLEAR_CACHE/);
  assert.match(controls, /this\.actions\(\)\s+if \(this\.allowClear\) \{ this\.cacheAction\(\) \}/);
});
