// Run the production series, snapshot logic and drawing methods with in-memory records and a recording Canvas.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const test = require('node:test');
const ts = require(process.env.TYPESCRIPT_PATH || '../ci/node_modules/typescript');
const { resources } = require('./helpers/daily-note-labels.cjs');
const root = path.resolve(__dirname, '../entry/src/main/ets');
const source = name => fs.readFileSync(path.join(root, name + '.ets'), 'utf8').replaceAll('\r\n', '\n');
const plain = value => JSON.parse(JSON.stringify(value));

class RecordingCanvas {
  width = 240;
  height = 108;
  dots = [];
  strokes = [];
  clearRect() { this.dots = []; this.strokes = []; }
  beginPath() { this.commands = []; }
  moveTo(x, y) { this.commands.push([x, y]); }
  lineTo(x, y) { this.commands.push([x, y]); }
  stroke() { this.strokes.push(this.commands); }
  arc(x, y, radius) { this.dots.push([x, y, radius]); }
  fill() {}
}

function harness(locale = 'en', records = [], avatars = [], banners = []) {
  const uid = '100000001';
  const strings = resources(locale);
  const modules = {
    'data/repo/GachaRepo': { GachaRepo: {
      findArchive: async id => id === uid ? { id: 7, uid, restoreVersion: 0 } : undefined,
      getItemsByArchive: async id => { assert.equal(id, 7); return records.map(row => ({ ...row, archiveId: id })); }
    } },
    'data/repo/SpiralAbyssRepo': { SpiralAbyssRepo: { listHistory: async () => [] } },
    'data/repo/RoleCombatRepo': { RoleCombatRepo: { visitHistory: async () => {} } },
    'data/repo/HardChallengeRepo': { HardChallengeRepo: { visitHistory: async () => true } },
    'common/Constants': { RegionUtil: { regionOfUid: () => 'cn_gf01' } },
    'common/Logger': { Logger: { warn(_tag, message) { throw new Error(message); } } },
    'service/GachaItemIdentityService': { GachaItemIdentityService: { forDisplay: async rows => rows } },
    'service/LocalizedGameDataService': { LocalizedGameDataService: { current: () => locale } },
    'service/UigfService': { UigfService: { timezoneOfUid: () => 8, normalizeTime: time =>
      new Date(time.replace(' ', 'T') + '+08:00').toISOString().slice(0, 19).replace('T', ' ') } },
    'service/WikiMetaService': { WikiMetaService: { getGachaEvents: async () => banners, getAvatars: async () => avatars } },
    'service/GachaHistoryService': { GachaHistoryService: { getInstance: () => ({ buildFromItems: async () => [] }) } },
    'service/WishHistoryService': {}, 'model/RoleCombat': {}, 'model/HardChallenge': {}
  };
  const load = name => {
    if (modules[name]) return modules[name];
    let code = source(name);
    if (name === 'components/AccountInsightsChart') {
      code = code.slice(0, code.indexOf('  @Builder')).replace('@Component\nexport struct', 'export class') + '}';
    }
    const out = ts.transpileModule(code, { reportDiagnostics: true, compilerOptions: {
      module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022, experimentalDecorators: true
    } });
    assert.equal(out.diagnostics.length, 0, name);
    const exports = modules[name] = {};
    vm.runInNewContext(out.outputText, { exports, require: id => load(path.posix.join(path.posix.dirname(name), id)),
      Prop() {}, State() {}, Watch: () => () => {}, StorageProp: () => () => {},
      CanvasRenderingContext2D: RecordingCanvas, RenderingContextSettings: class {},
      $r: (id, ...args) => id.startsWith('app.color.') ? { id } : strings(id, ...args)
    }, { filename: name + '.ets' });
    return exports;
  };
  return { uid, ...load('model/AccountInsights'), ...load('service/AccountInsightsService'),
    ...load('components/AccountInsightsChart') };
}

test('equal banner counts merge into query pools while raw banners and anonymous period fields are preserved', async () => {
  const types = [301, 400, 301, 400, 302, 302, 302, 302, 1000, 2000, 20011, 20012, 20021, 20022];
  const records = types.map((gachaType, index) => Object.freeze({
    gachaType, gachaId: String(index + 1), time: index % 2 ? '2026-11-10 12:00:00' : '2026-09-10 12:00:00',
    name: 'item', rankType: 3, itemId: 11001, itemType: '武器'
  }));
  const h = harness('en', records);
  const bundle = await h.AccountInsightsService.getInstance().build(h.uid);
  const [months, normal, odeMonths, odes] = bundle.series;
  assert.deepEqual(plain(bundle.failedSources), []);
  assert.deepEqual(plain(months.points.map(p => p.period)), ['2026-09', '2026-11']);
  assert.equal(odeMonths.summary.total, 6);
  assert.deepEqual(plain(normal.points.map(p => [p.poolType, p.value])), [[301, 4], [302, 4]]);
  assert.deepEqual(plain(odes.points.map(p => [p.poolType, p.value])), [[1000, 1], [2000, 5]]);
  assert.equal(normal.summary.total, 8);
  assert.equal(normal.summary.latest, null);
  assert.equal(odes.summary.latestChangeFromPrevious, null);
  assert.deepEqual(records.map(row => row.gachaType), types);
  const text = h.AccountInsightsService.anonymousJson(bundle);
  assert.ok(!text.includes(h.uid));
  const snapshot = JSON.parse(text);
  assert.deepEqual(snapshot.series[1].periods, [{ period: '角色活动祈愿', value: 4 }, { period: '武器活动祈愿', value: 4 }]);
  assert.equal(snapshot.series[3].kind, 'category_distribution');
  const pools = snapshot.hu_tao_computed_gacha_statistics.pools;
  assert.equal(pools.find(pool => pool.pool === 'beyond_event').total_wishes, odes.points[1].value);
  const chart = new h.AccountInsightsChart();
  chart.series = normal;
  assert.equal(chart.pointLabel(normal.points[0]), 'Character Event Wish');
  assert.equal(chart.barWidth(normal.points[0]), '100%');
  assert.equal(chart.barWidth(new h.InsightPoint('empty', 0)), '0%');
  assert.equal(chart.barWidth(new h.InsightPoint('small', 0.04)), '1%');
});

test('featured identities merge translated names, keep unknown names and disambiguate equal labels without sharing IDs', async () => {
  const rows = [[10000046, '胡桃'], [10000046, 'Hu Tao'], [10000999, '同名'], [10000998, '同名'],
    [10000997, '存档原名'], [10000003, '非 UP'], [10000046, '无期次依据']];
  const records = rows.map(([itemId, name], i) => Object.freeze({ itemId, name, itemType: '角色', rankType: 5,
    gachaType: i % 2 ? 400 : 301, gachaId: String(i + 1), time: i === 6 ? '2026-12-19 12:00:00' : '2026-12-01 12:00:00' }));
  const banners = [301, 400].map(type => ({ type, from: Date.parse('2026-12-01T00:00:00Z'),
    to: Date.parse('2026-12-03T00:00:00Z'), upOrange: [10000046, 10000999, 10000998, 10000997] }));
  const avatars = [{ id: 10000046, name: '胡桃' }];
  const h = harness('zh_Hans', records, avatars, banners);
  const service = h.AccountInsightsService.getInstance();
  const bundle = await service.build(h.uid);
  const chart = new h.AccountInsightsChart();
  chart.series = bundle.featuredChart;
  assert.equal(chart.series.summary.total, 5);
  assert.equal(chart.series.points.length, 4);
  assert.deepEqual(plain(chart.series.points[0]), { period: '胡桃', avatarId: 10000046, value: 2 });
  assert.equal(chart.series.points.find(p => p.avatarId === 10000997).period, '存档原名');
  const twins = chart.series.points.filter(p => p.period === '同名');
  assert.deepEqual(plain(twins.map(p => p.avatarId)), [10000998, 10000999]);
  assert.notEqual(chart.pointLabel(twins[0]), chart.pointLabel(twins[1]));
  const key = h.AccountInsightsChart.pointKey;
  assert.equal(key(twins[0], 2), key(twins[0], 3));
  assert.notEqual(key(twins[0], 2), key(twins[1], 2));
  for (const includePoints of [true, false]) {
    const text = h.AccountInsightsService.anonymousJson(bundle, includePoints);
    assert.doesNotMatch(text, /100000001|10000046|1000099[789]|avatarId|gachaId|poolType|fallbackSeason/);
    assert.equal(JSON.parse(text).series.length, 2);
  }
  avatars[0].name = 'Hu Tao';
  const next = await service.build(h.uid);
  assert.equal(next.featuredChart.points[0].period, 'Hu Tao');
  assert.equal(next.featuredChart.points[0].value, 2);
  assert.equal(bundle.featuredChart.points[0].period, '胡桃');
  assert.equal(records[1].name, 'Hu Tao');
});

test('empty, zero and missing samples produce matching full and compact summaries, including signed deltas', () => {
  const h = harness('zh_Hans');
  const series = values => new h.InsightSeries(h.InsightSource.Challenge, 'duration', '秒',
    values.map((n, i) => h.InsightPoint.season('', i + 1, n)), h.InsightDirection.LowerIsBetter, true, 5);
  const bundle = new h.InsightBundle();
  bundle.series = [series([]), series([0]), series([1, 8, NaN, null, Infinity, -1, 2]), series([10, 12])];
  bundle.featuredChart = new h.InsightSeries(h.InsightSource.Wish, 'featured', '抽',
    [new h.InsightPoint('A', 4)], h.InsightDirection.Neutral, false);
  assert.equal(bundle.charts().length, 5);
  const full = JSON.parse(h.AccountInsightsService.anonymousJson(bundle)).series;
  const compact = JSON.parse(h.AccountInsightsService.anonymousJson(bundle, false)).series;
  assert.equal(full.length, 4);
  assert.deepEqual(full.map(s => s.summary), compact.map(s => s.summary));
  assert.ok(compact.every(s => !('periods' in s)));
  assert.deepEqual(full[0].summary, { recorded_period_count: 0, latest: null, minimum: null, maximum: null,
    average: null, latest_change_from_previous: null });
  assert.equal(full[1].summary.latest, 0);
  assert.equal(full[1].summary.latest_change_from_previous, null);
  assert.deepEqual(full[2].summary, { recorded_period_count: 3, latest: 2, minimum: 1, maximum: 8,
    average: 3.67, latest_change_from_previous: -6 });
  assert.equal(full[2].direction, 'lower_is_better');
  assert.equal(full[2].difficulty, 5);
  assert.deepEqual(full[2].periods[2], { period: '第 7 期', value: 2 });
  const chart = new h.AccountInsightsChart();
  chart.series = bundle.series[2];
  assert.ok(chart.metricLabel().includes('难度 5'));
  assert.equal(chart.pointLabel(chart.series.points[2]), '第 7 期');
  assert.equal(chart.delta(), '-6');
  chart.series = bundle.series[3];
  assert.equal(chart.delta(), '+2');
});

test('Canvas centers single points and redraws on size, palette and same-length data changes', () => {
  const h = harness(), chart = new h.AccountInsightsChart();
  const series = values => new h.InsightSeries(h.InsightSource.Abyss, 'stars', '星',
    values.map((n, i) => new h.InsightPoint(String(i), n)), h.InsightDirection.HigherIsBetter);
  chart.getUIContext = () => ({ getHostContext: () => ({ resourceManager: {
    getColorSync: id => id.endsWith('app_primary') ? (chart.isDarkMode ? 2 : 1) : 0
  } }) });
  chart.series = series([0]);
  chart.draw();
  assert.equal(chart.plot.dots.length, 0);
  chart.ready = true;
  chart.draw();
  assert.deepEqual(chart.plot.dots, [[120, 101, 4.5]]);
  assert.equal(chart.plot.strokes.length, 1, 'grid only');
  chart.series = series([0, 0, 0]);
  chart.draw();
  assert.deepEqual(chart.plot.strokes[1], [[7, 101], [120, 101], [233, 101]]);
  assert.equal(chart.plot.fillStyle, 1);
  chart.series = series([4, 8, 0]);
  chart.plot.width = 420;
  chart.isDarkMode = true;
  chart.draw();
  assert.deepEqual(chart.plot.strokes[1], [[7, 54], [210, 7], [413, 101]]);
  assert.equal(chart.plot.fillStyle, 2);
  assert.equal(chart.plot.dots.length, 3);
  chart.series = series([]);
  chart.draw();
  assert.equal(chart.plot.dots.length, 0);
  assert.equal(chart.plot.strokes.length, 0);
});

test('chart values remain readable without the canvas and failed sources remain visible with no data', () => {
  const card = source('components/AccountInsightsChart'), page = source('pages/AccountInsightsPage');
  assert.match(card, /Canvas\(this\.plot\)[\s\S]*?accessibilityLevel\('no'\)/);
  assert.match(card, /if \(this\.detailsOpen\) \{ this\.values\(\) \}/);
  assert.match(card, /Text\(this\.pointLabel\(point\)\)[\s\S]*?Text\(this\.amount\(point\.value\)\)[\s\S]*?accessibilityGroup\(true\)/);
  assert.match(card, /@StorageProp\('isDarkMode'\) @Watch\('draw'\)/);
  assert.match(page, /this\.sourceWarnings\(\)\s*if \(this\.bundle === undefined/);
  assert.match(page, /JSON\.stringify\(series\.points\)/);
  assert.match(page, /Number\(area\.width\) >= 840/);
});
