/**
 * ResinStatisticsService.ets
 * 树脂换算统计（对齐 Windows Snap.Hutao Remastered 养成页统计区）。
 *
 * 期望掉落和换算参数取自 Windows，天赋本和武器本按各自的材料系列计算次数。
 * - 世界等级期望掉落表：Model/Metadata/Item/MaterialDropDistribution.cs:10-33
 *   （MoraPerResin=50；BlossomOfWealth 期望 = 裸期望 + 20树脂×50，构造器 :21）
 * - 分类聚合规则：Service/Cultivation/CultivationResinStatisticsService.cs:18-123
 *   按材料 Rank 分桶：Rank 10=摩拉→藏金之花；100=经验书→启示之花（鸿蒙也计入单独的绿、蓝书需求，
 *   绿1000/蓝5000/紫20000 经验/本）；11101=Boss掉落（紫4星→世界BOSS、橙5星→周常BOSS）；
 *   其余 (Rank/1000)%10==3→天赋本、==5→武器突破本，四阶按 AlchemyCrafting.UnWeighted
 *   （Service/Cultivation/AlchemyCrafting.cs:10-13，橙×27+紫×9+蓝×3+绿）
 *   折算为绿色品质等效数量。
 * - 指标公式：ViewModel/Cultivation/ResinStatisticsItem.cs:47-111
 *   每组次数 = ceil(需求/期望)，分类总树脂 = 各组次数之和×单次树脂(花/本20、世界BOSS40、周常60)；
 *   脆弱树脂=ceil(总树脂/60)；自然恢复天数=ceil(总树脂/(1440/8))（1树脂/8分钟=180/天）；
 *   各分类附带产出摩拉 = 次数×期望摩拉 + 总树脂×50，从藏金之花摩拉需求中扣减
 *   （ViewModel/Cultivation/ResinStatistics.cs:96-104）。
 * - 今日可刷：Material.IsItemOfToday（Model/Metadata/Item/Material.cs:80-90，
 *   服务器时区-4h 取星期；周日天赋/武器本全开视为可刷），轮换表
 *   Model/Metadata/Item/MaterialIds.cs:25-73（周一四/二五/三六）。
 *
 * 已备齐的材料不计入缺口；库存余量按同系列配方向上合成。
 * 材料 id→分类用静态 id 段判定（鸿蒙 material_meta.json 无 Windows 的 Rank 字段）：
 * 202=摩拉；104001-104003=经验书；首领材料按品质区分（5→周常，4→世界，未知单列）；
 * 1043xx（除 104300/104319）=天赋书；114xxx=武器突破材料。
 */
import { WikiMetaService, MetaMaterial } from './WikiMetaService';
import { BackpackService } from './BackpackService';
import { CultivateEntry } from '../data/repo/CultivationRepo';
import { InventoryMaterialReference } from '../model/InventoryMaterialReference';
import { GameCalendarRules, RotationalMaterialSeries, ROTATIONAL_SERIES } from './GameCalendarRules';

/** 世界等级期望掉落（对齐 Windows MaterialDropDistribution） */
export class ResinDropDistribution {
  worldLevel: number = 9;
  /** 每次 20 树脂藏金之花期望摩拉（已含 +1000 贴补） */
  blossomOfWealth: number = 0;
  /** 每次 20 树脂启示之花期望经验 */
  blossomOfRevelation: number = 0;
  /** 每次 20 树脂天赋本期望绿色书数量 */
  talentBooks: number = 0;
  talentBooksMora: number = 0;
  /** 每次 20 树脂武器本期望绿色材料数量 */
  weaponAscension: number = 0;
  weaponAscensionMora: number = 0;
  /** 每次 40 树脂世界 BOSS 期望紫材料数量 */
  normalBoss: number = 0;
  normalBossMora: number = 0;
  /** 每次 60 树脂周常 BOSS 期望橙材料数量 */
  weeklyBoss: number = 0;
  weeklyBossMora: number = 0;

  constructor(worldLevel: number, rawWealth: number, revelation: number, talent: number,
    talentMora: number, weapon: number, weaponMora: number, normal: number,
    normalMora: number, weekly: number, weeklyMora: number) {
    this.worldLevel = worldLevel;
    // Windows 构造器把 20 树脂×50 摩拉贴补进藏金之花期望（MaterialDropDistribution.cs:21）
    this.blossomOfWealth = rawWealth + 20 * ResinStatisticsService.MORA_PER_RESIN;
    this.blossomOfRevelation = revelation;
    this.talentBooks = talent;
    this.talentBooksMora = talentMora;
    this.weaponAscension = weapon;
    this.weaponAscensionMora = weaponMora;
    this.normalBoss = normal;
    this.normalBossMora = normalMora;
    this.weeklyBoss = weekly;
    this.weeklyBossMora = weeklyMora;
  }
}

/** 分类 kind（对齐 Windows ResinStatisticsItemKind） */
export class ResinCategoryKind {
  static readonly WEALTH: number = 0;        // 藏金之花（摩拉）
  static readonly REVELATION: number = 1;    // 启示之花（经验书）
  static readonly TALENT: number = 2;        // 角色天赋素材（天赋本）
  static readonly WEAPON: number = 3;        // 武器突破素材（武器本）
  static readonly NORMAL_BOSS: number = 4;   // 世界 BOSS
  static readonly WEEKLY_BOSS: number = 5;   // 周常 BOSS
}

/** 单分类统计行（对齐 Windows ResinStatisticsItem 的展示字段） */
export class ResinCategoryRow {
  kind: number = 0;
  title: string = '';
  /** 单次副本树脂（花/本 20、世界 40、周常 60） */
  resinPerBlossom: number = 20;
  /** 副本次数 */
  runs: number = 0;
  /** 总树脂需求 */
  totalResin: number = 0;
  /** 脆弱树脂换算 */
  fragileResin: number = 0;
  /** 自然恢复天数 */
  days: number = 0;
  /** 需求量描述（摩拉/经验/绿书等效/材料个数） */
  demandText: string = '';
  demand: string = '';
}

/** Inventory, material tiers and boss rarity are independent of the chosen World Level. */
class ResinDemand {
  wealth: number = 0;
  experience: number = 0;
  talents: number[] = [];
  weapons: number[] = [];
  bosses: number = 0;
  weekly: number = 0;
}

/** EXP supplied by other books and the exact remaining EXP after direct stock and substitutions. */
export class ExperienceBookBalance {
  readonly credit: number;
  readonly missing: number;

  constructor(credit: number, missing: number) {
    this.credit = credit;
    this.missing = missing;
  }
}

/** 树脂统计结果（当前项目聚合） */
export class ResinStatisticsResult {
  basis: ResinDemand = new ResinDemand();
  worldLevel: number = 9;
  /** 有数据的分类行（顺序对齐 Windows ItemsSource：花→本→BOSS） */
  rows: ResinCategoryRow[] = [];
  totalResin: number = 0;
  totalFragile: number = 0;
  totalDays: number = 0;
  materialShortfalls: Map<number, number> = new Map<number, number>();
  experienceBooks: Map<number, ExperienceBookBalance> = new Map<number, ExperienceBookBalance>();
  unclassifiedBossIds: number[] = [];

  get incomplete(): boolean { return this.unclassifiedBossIds.length > 0; }
}

/** 聚合期间的材料累计 */
class MaterialAgg {
  count: number = 0;
}

export class ResinStatisticsService {
  /** 每树脂可换摩拉（Windows MaterialDropDistribution.MoraPerResin） */
  static readonly MORA_PER_RESIN: number = 50;
  /** 自然恢复速率：1 树脂 / 8 分钟（1440/8=180 每日，Windows ResinStatisticsItem.Days） */
  static readonly RESIN_PER_DAY: number = 180;
  /** 每本经验书折算经验（CultivationResinStatisticsService.cs:50-56） */
  static readonly EXP_GREEN: number = 1000;
  static readonly EXP_BLUE: number = 5000;
  static readonly EXP_PURPLE: number = 20000;

  private static readonly ID_MORA: number = 202;
  private static readonly ID_EXP_GREEN: number = 104001;
  private static readonly ID_EXP_BLUE: number = 104002;
  private static readonly ID_EXP_PURPLE: number = 104003;

  /** Same-kind stock has already been consumed. Spend only the surplus, once, in stable tier order. */
  private static applyExperience(aggs: Map<number, MaterialAgg>, remaining: Map<number, number>,
    books: Map<number, ExperienceBookBalance>): number {
    const ids: number[] = [ResinStatisticsService.ID_EXP_GREEN, ResinStatisticsService.ID_EXP_BLUE,
      ResinStatisticsService.ID_EXP_PURPLE];
    const amounts: number[] = [ResinStatisticsService.EXP_GREEN, ResinStatisticsService.EXP_BLUE,
      ResinStatisticsService.EXP_PURPLE];
    let available: number = 0;
    for (let i: number = 0; i < ids.length; i++) {
      available += (remaining.get(ids[i]) ?? 0) * amounts[i];
    }
    let total: number = 0;
    for (let i: number = 0; i < ids.length; i++) {
      const need: MaterialAgg | undefined = aggs.get(ids[i]);
      const experience: number = (need?.count ?? 0) * amounts[i];
      const credit: number = Math.min(available, experience);
      available -= credit;
      const missing: number = experience - credit;
      total += missing;
      books.set(ids[i], new ExperienceBookBalance(credit, missing));
      // The list still counts whole books. Rounding must not increase the EXP used for run estimates.
      if (need !== undefined) { need.count = Math.ceil(missing / amounts[i]); }
    }
    return total;
  }

  /** 世界等级 5-9 期望掉落（数值取自 MaterialDropDistribution.cs:12-16） */
  static distributions(): ResinDropDistribution[] {
    const list: ResinDropDistribution[] = [];
    list.push(new ResinDropDistribution(5, 52000, 102500, 7.8, 2050, 16.708, 2200, 2.2, 4450, 1.0, 7600));
    list.push(new ResinDropDistribution(6, 60000, 122500, 10.12, 2375, 16.708, 2200, 2.2, 4725, 1.55, 8000));
    list.push(new ResinDropDistribution(7, 60000, 122500, 10.12, 2375, 16.708, 2200, 2.56, 5200, 2.1, 8100));
    list.push(new ResinDropDistribution(8, 60000, 122500, 10.12, 2375, 16.708, 2200, 2.56, 6000, 2.4, 8100));
    list.push(new ResinDropDistribution(9, 60000, 122500, 10.12, 2375, 16.708, 2200, 3, 6000, 2.4, 8100));
    return list;
  }

  static distributionOf(worldLevel: number): ResinDropDistribution {
    const all: ResinDropDistribution[] = ResinStatisticsService.distributions();
    for (const d of all) {
      if (d.worldLevel === worldLevel) {
        return d;
      }
    }
    return all[all.length - 1];
  }

  /** 材料轮换日：1=周一四 2=周二五 3=周三六 0=非轮换/未知（对齐 Windows MaterialIds 轮换表） */
  static dayPairOf(itemId: number): number {
    return GameCalendarRules.materialDayPair(itemId);
  }

  /** 当日是否可刷（dow=Date.getDay()，0=周日；周日全开对齐 Windows treatSundayAsTrue） */
  static isItemOfToday(itemId: number, dow: number): boolean {
    const pair: number = ResinStatisticsService.dayPairOf(itemId);
    if (pair === 0) {
      return false;
    }
    if (dow === 0) {
      return true;
    }
    const todayPair: number = dow <= 3 ? dow : dow - 3;
    return todayPair === pair;
  }

  /** Windows AlchemyCrafting. A surplus can offset higher tiers in the same family. */
  private static weightedDemand(series: RotationalMaterialSeries, aggs: Map<number, MaterialAgg>,
    remaining: Map<number, number>): number {
    const highestTier: number = series.isTalent() ? 2 : 3;
    let demand: number = 0;
    for (let tier: number = highestTier; tier >= 0; tier--) {
      const id: number = series.highestId - highestTier + tier;
      const delta: number = (aggs.get(id)?.count ?? 0) - (remaining.get(id) ?? 0);
      demand = Math.max(0, demand + delta * Math.pow(3, tier));
    }
    return demand;
  }

  private static isBossDrop(id: number): boolean {
    // 113021 is Dream Solvent, a conversion reagent.
    return id >= 113001 && id <= 113099 && id !== 113021;
  }

  private static hasBossQuality(item: MetaMaterial | undefined): boolean {
    return item?.r === 4 || item?.r === 5;
  }

  /** One localized catalog for both the displayed stock and the cached resin projection.
   * Standalone estimates only need the backpack catalog if a required boss rarity is missing. */
  static async planningMaterials(required?: Map<number, number>): Promise<Map<number, MetaMaterial>> {
    const wiki: Map<number, MetaMaterial> = await WikiMetaService.getMaterials()
      .catch((): Map<number, MetaMaterial> => new Map<number, MetaMaterial>());
    if (required !== undefined) {
      let needsFallback: boolean = false;
      for (const id of required.keys()) {
        if (ResinStatisticsService.isBossDrop(id) && !ResinStatisticsService.hasBossQuality(wiki.get(id))) {
          needsFallback = true;
          break;
        }
      }
      if (!needsFallback) { return wiki; }
    }
    const fallback: Map<number, MetaMaterial> = await BackpackService.cultivationMaterialMetadata()
      .catch((): Map<number, MetaMaterial> => new Map<number, MetaMaterial>());
    if (fallback.size === 0) { return wiki; }
    // Neither shared cache is writable by a project. Keep valid localized fields on partial rows.
    let materials: Map<number, MetaMaterial> = wiki;
    fallback.forEach((reference: MetaMaterial, id: number): void => {
      const item: MetaMaterial | undefined = wiki.get(id);
      const fillRank: boolean = ResinStatisticsService.isBossDrop(id) ?
        !ResinStatisticsService.hasBossQuality(item) && ResinStatisticsService.hasBossQuality(reference) :
        (item?.r ?? 0) <= 0 && reference.r > 0;
      const fillName: boolean = !item?.n && !!reference.n;
      const fillIcon: boolean = !item?.i && !!reference.i;
      if (item !== undefined && !fillRank && !fillName && !fillIcon) { return; }
      if (materials === wiki) { materials = new Map<number, MetaMaterial>(wiki); }
      if (item === undefined) {
        materials.set(id, reference);
      } else {
        const resolved: MetaMaterial = new MetaMaterial();
        resolved.n = item.n || reference.n;
        resolved.i = item.i || reference.i;
        resolved.canonicalName = item.canonicalName || reference.canonicalName;
        resolved.r = fillRank ? reference.r : item.r;
        resolved.d = item.d;
        resolved.e = item.e;
        materials.set(id, resolved);
      }
    });
    return materials;
  }

  /**
   * 聚合当前项目全部未完成材料并折算树脂需求。
   * entries：当前项目的全部培养条目（含材料清单）。
   */
  static async compute(entries: CultivateEntry[], dist: ResinDropDistribution,
    inventory: Map<number, number> = new Map<number, number>()): Promise<ResinStatisticsResult> {
    const required: Map<number, number> = new Map<number, number>();
    for (const entry of entries) {
      for (const item of entry.items) {
        if (item.finished) {
          continue;
        }
        if (item.itemId <= 0 && item.name.length === 0) {
          continue;
        }
        required.set(item.itemId, (required.get(item.itemId) ?? 0) + item.count);
      }
    }
    const materials: Map<number, MetaMaterial> | null =
      required.size > 0 ? await ResinStatisticsService.planningMaterials(required) : null;
    return ResinStatisticsService.fromRequirements(required, dist, inventory, materials);
  }

  /** Same calculation for a freshly loaded project and for an adjustment to its cached aggregate. */
  static fromRequirements(required: Map<number, number>, dist: ResinDropDistribution,
    inventory: Map<number, number>, materials: Map<number, MetaMaterial> | null): ResinStatisticsResult {
    const aggs: Map<number, MaterialAgg> = new Map<number, MaterialAgg>();
    required.forEach((count: number, id: number): void => {
      const agg: MaterialAgg = new MaterialAgg();
      agg.count = count;
      aggs.set(id, agg);
    });
    // 同材料先扣库存；仅同系列低阶余量按3:1向上合成，不跨系列抵扣。
    const remaining: Map<number, number> = new Map<number, number>();
    inventory.forEach((count: number, id: number) => {
      const need: MaterialAgg | undefined = aggs.get(id);
      const used: number = Math.min(need?.count ?? 0, count);
      if (need !== undefined) {
        need.count -= used;
      }
      remaining.set(id, count - used);
    });
    for (const pair of InventoryMaterialReference.CRAFTING_PAIRS) {
      const lower: number = pair[0];
      const higher: number = pair[1];
      const available: number = remaining.get(lower) ?? 0;
      const crafted: number = Math.floor(available / 3);
      if (crafted === 0) { continue; }
      const need: MaterialAgg | undefined = aggs.get(higher);
      const used: number = Math.min(crafted, need?.count ?? 0);
      if (need !== undefined) { need.count -= used; }
      remaining.set(lower, available - crafted * 3);
      remaining.set(higher, (remaining.get(higher) ?? 0) + crafted - used);
    }
    // 分类累计（对齐 CultivationResinStatisticsService.GetResinStatisticsAsync）
    const rawWealth: number = aggs.get(ResinStatisticsService.ID_MORA)?.count ?? 0;
    const books: Map<number, ExperienceBookBalance> = new Map<number, ExperienceBookBalance>();
    const expRaw: number = ResinStatisticsService.applyExperience(aggs, remaining, books);

    // 同系列各阶可合成并共用一场掉落。即使开放日相同，不同系列也要分别挑战。
    const talentDemands: number[] = [];
    const weaponDemands: number[] = [];
    for (const series of ROTATIONAL_SERIES) {
      const demand: number = ResinStatisticsService.weightedDemand(series, aggs, remaining);
      if (demand <= 0) { continue; }
      if (series.isTalent()) { talentDemands.push(demand); }
      else { weaponDemands.push(demand); }
    }
    // 图鉴仅列出首领可能掉落的材料，无法据此区分同场掉落。两类首领各自沿用原汇总。
    let normalBossCount: number = 0;
    let weeklyBossCount: number = 0;
    const unclassified: number[] = [];

    aggs.forEach((agg: MaterialAgg, id: number) => {
      if (agg.count <= 0 || !ResinStatisticsService.isBossDrop(id)) { return; }
      const quality: number = materials?.get(id)?.r ?? 0;
      if (quality === 5) { weeklyBossCount += agg.count; }
      else if (quality === 4) { normalBossCount += agg.count; }
      else { unclassified.push(id); }
    });

    const basis: ResinDemand = new ResinDemand();
    basis.wealth = rawWealth;
    basis.experience = expRaw;
    basis.talents = talentDemands;
    basis.weapons = weaponDemands;
    basis.bosses = normalBossCount;
    basis.weekly = weeklyBossCount;
    const result: ResinStatisticsResult = ResinStatisticsService.estimate(basis, dist);
    result.experienceBooks = books;
    result.unclassifiedBossIds = unclassified;
    aggs.forEach((agg: MaterialAgg, id: number) => result.materialShortfalls.set(id, agg.count));
    return result;
  }

  /** Change only the projected drop rates. A previous snapshot may still be displayed until publication. */
  static forWorldLevel(snapshot: ResinStatisticsResult, worldLevel: number): ResinStatisticsResult {
    const result: ResinStatisticsResult =
      ResinStatisticsService.estimate(snapshot.basis, ResinStatisticsService.distributionOf(worldLevel));
    result.materialShortfalls = new Map<number, number>(snapshot.materialShortfalls);
    result.experienceBooks = new Map<number, ExperienceBookBalance>(snapshot.experienceBooks);
    result.unclassifiedBossIds = snapshot.unclassifiedBossIds.slice();
    return result;
  }

  private static estimate(basis: ResinDemand, dist: ResinDropDistribution): ResinStatisticsResult {
    const result: ResinStatisticsResult = new ResinStatisticsResult();
    result.basis = basis;
    result.worldLevel = dist.worldLevel;

    const revelationRow: ResinCategoryRow | null =
      ResinStatisticsService.buildRow(ResinCategoryKind.REVELATION, '启示之花', 20, [basis.experience], dist.blossomOfRevelation);
    const talentRow: ResinCategoryRow | null =
      ResinStatisticsService.buildRow(ResinCategoryKind.TALENT, '角色天赋素材', 20, basis.talents, dist.talentBooks);
    const weaponRow: ResinCategoryRow | null =
      ResinStatisticsService.buildRow(ResinCategoryKind.WEAPON, '武器突破素材', 20, basis.weapons, dist.weaponAscension);
    const normalRow: ResinCategoryRow | null =
      ResinStatisticsService.buildRow(ResinCategoryKind.NORMAL_BOSS, '世界 BOSS', 40, [basis.bosses], dist.normalBoss);
    const weeklyRow: ResinCategoryRow | null =
      ResinStatisticsService.buildRow(ResinCategoryKind.WEEKLY_BOSS, '周常 BOSS', 60, [basis.weekly], dist.weeklyBoss);

    // 其他分类的附产摩拉从藏金之花需求中扣减（ResinStatistics.RefreshBlossomOfWealth）
    const miscMora: number = ResinStatisticsService.moraOf(revelationRow, 0)
      + ResinStatisticsService.moraOf(talentRow, dist.talentBooksMora)
      + ResinStatisticsService.moraOf(weaponRow, dist.weaponAscensionMora)
      + ResinStatisticsService.moraOf(normalRow, dist.normalBossMora)
      + ResinStatisticsService.moraOf(weeklyRow, dist.weeklyBossMora);
    const wealthDemand: number = Math.max(0, basis.wealth - miscMora);
    const wealthRow: ResinCategoryRow | null =
      ResinStatisticsService.buildRow(ResinCategoryKind.WEALTH, '藏金之花', 20, [wealthDemand], dist.blossomOfWealth);

    const ordered: (ResinCategoryRow | null)[] =
      [wealthRow, revelationRow, talentRow, weaponRow, normalRow, weeklyRow];
    for (const row of ordered) {
      if (row !== null) {
        result.rows.push(row);
        result.totalResin += row.totalResin;
      }
    }
    result.totalFragile = Math.ceil(result.totalResin / 60);
    result.totalDays = Math.ceil(result.totalResin / ResinStatisticsService.RESIN_PER_DAY);
    return result;
  }

  /** 每组单独取整，各组在同一分类行展示总需求和总次数。 */
  private static buildRow(kind: number, title: string, resinPerBlossom: number, demands: number[],
    expectation: number): ResinCategoryRow | null {
    if (expectation <= 0) { return null; }
    const row: ResinCategoryRow = new ResinCategoryRow();
    let totalDemand: number = 0;
    for (const demand of demands) {
      if (demand <= 0) { continue; }
      totalDemand += demand;
      row.runs += Math.ceil(demand / expectation);
    }
    if (row.runs === 0) { return null; }
    row.kind = kind;
    row.title = title;
    row.resinPerBlossom = resinPerBlossom;
    row.totalResin = row.runs * resinPerBlossom;
    row.fragileResin = Math.ceil(row.totalResin / 60);
    row.days = Math.ceil(row.totalResin / ResinStatisticsService.RESIN_PER_DAY);
    const amount: string = ResinStatisticsService.formatNumber(totalDemand);
    row.demand = amount;
    if (kind === ResinCategoryKind.TALENT) { row.demandText = `${amount} 本（绿书等效）`; }
    else if (kind === ResinCategoryKind.WEAPON) { row.demandText = `${amount} 个（绿材等效）`; }
    else if (kind === ResinCategoryKind.NORMAL_BOSS || kind === ResinCategoryKind.WEEKLY_BOSS) {
      row.demandText = `× ${amount}`;
    } else { row.demandText = amount; }
    return row;
  }

  /** 分类附产摩拉 = 次数×期望摩拉 + 总树脂×50（ResinStatisticsItem.Mora） */
  private static moraOf(row: ResinCategoryRow | null, expectationMora: number): number {
    if (row === null) {
      return 0;
    }
    return row.runs * expectationMora + row.totalResin * ResinStatisticsService.MORA_PER_RESIN;
  }

  /** 千分位格式化（整数） */
  static formatNumber(n: number): string {
    const v: number = Math.round(n);
    const s: string = Math.abs(v).toString();
    let out: string = '';
    for (let i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 === 0) {
        out += ',';
      }
      out += s.charAt(i);
    }
    return (v < 0 ? '-' : '') + out;
  }
}
