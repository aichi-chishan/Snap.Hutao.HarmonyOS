/**
 * TowerMetadataService.ets
 * 深渊塔元数据解析（对齐 Windows SpiralAbyssMetadataContext + TowerWave）：
 *   - 渊月祝福：TowerSchedule（Id=scheduleId → BuffName/Descriptions）
 *   - 敌人波次：TowerSchedule.FloorIds → TowerFloor(Index) → LevelGroupId
 *     → TowerLevel(GroupId, Index=间号) → FirstWaves/SecondWaves（Type=波次语义，Monsters=怪物 describeId）
 *   - 怪物 describeId → name/icon（monster_meta，含 Windows MonsterDescribe.Normalize 归一表）
 * 数据：rawfile/metadata/{TowerSchedule,TowerFloor,TowerLevel,monster_meta}.json（本地打包）
 */
import { GameDataService } from './GameDataService';
import { ChallengePeriod } from '../model/ChallengePeriod';
import { SpiralAbyssData, SpiralAbyssFloor, SpiralAbyssLevel, SpiralAbyssBattle } from '../model/SpiralAbyss';
import { WikiMetaService } from './WikiMetaService';
import { Logger } from '../common/Logger';

const TAG: string = 'TowerMetadata';

/** 单波敌人视图 */
export class TowerWaveView {
  /** 波次语义描述（如"A组第一波：不同的组同时在场，各自分波独立"） */
  label: string = '';
  /** 出战怪物（名称+图标名已解析） */
  monsters: TowerMonsterView[] = [];
  /** 怪物等级 */
  monsterLevel: number = 0;
}

/** 单个怪物视图 */
export class TowerMonsterView {
  name: string = '';
  icon: string = '';
  count: number = 1;
  attackMonolith: boolean = false;
  affixes: TowerEffect[] = [];
}

/** 半场机关和怪物词缀均使用 Windows 的 NameDescription 结构。 */
export class TowerEffect {
  name: string = '';
  description: string = '';
}

/** 半场波次集合 */
export class ChamberWaves {
  upper: TowerWaveView[] = [];
  lower: TowerWaveView[] = [];
  upperGadget: TowerEffect = new TowerEffect();
  lowerGadget: TowerEffect = new TowerEffect();
  monsterLevel: number = 0;
}

/** 渊月祝福 */
export class TowerBuff {
  name: string = '';
  description: string = '';
  /** 渊月祝福全部条目（对齐 Windows 渲染 Descriptions 列表） */
  descriptions: string[] = [];
}

interface TowerScheduleRow {
  Id: number;
  Open: string;
  Close: string;
  FloorIds: number[];
  BuffName: string;
  Descriptions: string[];
}

interface TowerFloorRow {
  Id: number;
  Index: number;
  LevelGroupId: number;
  /** 地脉紊乱（每层增益，对齐 Windows FloorView.Disorders） */
  Descriptions?: string[];
  FirstDescriptions?: string[];
  SecondDescriptions?: string[];
}

interface TowerLevelRow {
  GroupId: number;
  Index: number;
  MonsterLevel: number;
  FirstWaves: TowerWaveRow[];
  SecondWaves: TowerWaveRow[];
  FirstGadget?: TowerEffectRow;
  SecondGadget?: TowerEffectRow;
}

interface TowerWaveRow {
  Type: number;
  Monsters: TowerMonsterRow[];
}

interface TowerMonsterRow {
  Id: number;
  Count: number;
  AttackMonolith?: boolean;
  Affixes?: TowerEffectRow[];
}

interface TowerEffectRow {
  Name: string;
  Description: string;
}

interface MonsterMetaRow {
  describeId: number;
  name: string;
  icon: string;
}

/** Windows MonsterDescribe.Normalize：塔怪 describeId 归一（强化体→本体） */
const NORMALIZE: Map<number, number> = new Map([
  [5020, 502], [5021, 502], [5040, 504], [5041, 504], [5070, 507], [5071, 507],
  [5102, 510], [5112, 511], [30121, 30111], [30123, 30113], [30126, 30116],
  [30605, 30603], [30606, 30604], [40632, 40613],
  [60402, 60401], [60403, 60401], [60404, 60401], [28021302, 80213],
]);

/** WaveType → 中文描述（对齐 Windows SH.ModelMetadataTowerWaveType*） */
const WAVE_LABELS: Map<number, string> = new Map([
  [0, '本间怪物'],
  [1, '第一波'], [2, '第二波'], [3, '第三波'], [4, '第四波'],
  [10, 'A组：不同的组同时在场，各自分波独立'],
  [11, 'A组第一波：不同的组同时在场，各自分波独立'],
  [12, 'A组第二波：不同的组同时在场，各自分波独立'],
  [13, 'A组第三波：不同的组同时在场，各自分波独立'],
  [20, 'B组：不同的组同时在场，各自分波独立'],
  [21, 'B组第一波：不同的组同时在场，各自分波独立'],
  [22, 'B组第二波：不同的组同时在场，各自分波独立'],
  [23, 'B组第三波：不同的组同时在场，各自分波独立'],
  [30, 'C组：不同的组同时在场，各自分波独立'],
  [31, 'C组第一波：不同的组同时在场，各自分波独立'],
  [32, 'C组第二波：不同的组同时在场，各自分波独立'],
  [33, 'C组第三波：不同的组同时在场，各自分波独立'],
  [40, 'D组：不同的组同时在场，各自分波独立'],
  [41, 'D组第一波：不同的组同时在场，各自分波独立'],
  [42, 'D组第二波：不同的组同时在场，各自分波独立'],
  [43, 'D组第三波：不同的组同时在场，各自分波独立'],
  [99, '压制：增援怪物'],
  [999, '附加：增援怪物'],
]);

export class TowerMetadataService {
  private static schedules: Map<number, TowerScheduleRow> | undefined = undefined;
  private static floorsBySchedule: Map<number, TowerFloorRow[]> | undefined = undefined;
  private static levelsByGroup: Map<number, TowerLevelRow[]> | undefined = undefined;
  private static monsterMap: Map<number, MonsterMetaRow> | undefined = undefined;
  private static loading: Promise<void> | undefined = undefined;

  /** 预加载（幂等；页面 load 前调用一次，之后同步方法可用） */
  static preload(): Promise<void> {
    if (TowerMetadataService.loading === undefined) {
      TowerMetadataService.loading = TowerMetadataService.loadAll().catch((e: Error) => {
        Logger.warn(TAG, `preload fail: ${e.message}`);
        TowerMetadataService.loading = undefined;
      });
    }
    return TowerMetadataService.loading;
  }

  private static async loadAll(): Promise<void> {
    const read = async (file: string): Promise<string> => {
      return GameDataService.readMetadataFile(file);
    };
    const schedules: TowerScheduleRow[] = JSON.parse(await read('TowerSchedule.json')) as TowerScheduleRow[];
    const floors: TowerFloorRow[] = JSON.parse(await read('TowerFloor.json')) as TowerFloorRow[];
    const levels: TowerLevelRow[] = JSON.parse(await read('TowerLevel.json')) as TowerLevelRow[];
    const monsters: MonsterMetaRow[] = JSON.parse(await read('monster_meta.json')) as MonsterMetaRow[];

    TowerMetadataService.schedules = new Map();
    for (const sc of schedules) {
      TowerMetadataService.schedules.set(sc.Id, sc);
    }
    TowerMetadataService.floorsBySchedule = new Map();
    for (const fl of floors) {
      for (const sc of schedules) {
        if (sc.FloorIds.indexOf(fl.Id) >= 0) {
          let list: TowerFloorRow[] | undefined = TowerMetadataService.floorsBySchedule.get(sc.Id);
          if (list === undefined) {
            list = [];
            TowerMetadataService.floorsBySchedule.set(sc.Id, list);
          }
          list.push(fl);
        }
      }
    }
    TowerMetadataService.levelsByGroup = new Map();
    for (const lv of levels) {
      let list: TowerLevelRow[] | undefined = TowerMetadataService.levelsByGroup.get(lv.GroupId);
      if (list === undefined) {
        list = [];
        TowerMetadataService.levelsByGroup.set(lv.GroupId, list);
      }
      list.push(lv);
    }
    TowerMetadataService.monsterMap = new Map();
    for (const mo of monsters) {
      if (mo.describeId > 0 && !TowerMetadataService.monsterMap.has(mo.describeId)) {
        TowerMetadataService.monsterMap.set(mo.describeId, mo);
      }
    }
    Logger.info(TAG, `tower meta loaded: schedules=${schedules.length} floors=${floors.length} levels=${levels.length}`);
  }

  static publishedPeriods(): ChallengePeriod[] {
    const schedules: Map<number, TowerScheduleRow> | undefined = TowerMetadataService.schedules;
    if (schedules === undefined) { return []; }
    return Array.from(schedules.values()).map((row: TowerScheduleRow): ChallengePeriod =>
      new ChallengePeriod(row.Id, Date.parse(row.Open), Date.parse(row.Close), row.BuffName));
  }

  static preview(period: ChallengePeriod): SpiralAbyssData {
    const data: SpiralAbyssData = new SpiralAbyssData();
    data.scheduleId = period.scheduleId;
    data.startTime = period.startTime;
    data.endTime = period.endTime;
    data.floors = TowerMetadataService.periodFloors(period.scheduleId, []);
    return data;
  }

  /** Windows 先按公告期次建楼层和房间，再把玩家战绩挂到对应编号上。 */
  static periodFloors(scheduleId: number, records: SpiralAbyssFloor[]): SpiralAbyssFloor[] {
    const published: TowerFloorRow[] = TowerMetadataService.floorsBySchedule?.get(scheduleId) ?? [];
    if (published.length === 0) {
      return records.slice().sort((a: SpiralAbyssFloor, b: SpiralAbyssFloor): number => b.index - a.index);
    }
    const floors: SpiralAbyssFloor[] = [];
    for (const row of published) {
      const played: SpiralAbyssFloor | undefined = records.find((item: SpiralAbyssFloor): boolean => item.index === row.Index);
      const floor: SpiralAbyssFloor = new SpiralAbyssFloor();
      floor.index = row.Index;
      floor.hasRecord = played !== undefined;
      floor.star = played?.star ?? 0;
      floor.maxStar = played?.maxStar ?? 0;
      floor.icon = played?.icon ?? '';
      floor.isUnlock = played?.isUnlock ?? false;
      for (const chamber of TowerMetadataService.levelsByGroup?.get(row.LevelGroupId) ?? []) {
        const record: SpiralAbyssLevel | undefined = played?.levels.find((item: SpiralAbyssLevel): boolean => item.index === chamber.Index);
        if (record !== undefined) {
          floor.levels.push(record);
          continue;
        }
        const level: SpiralAbyssLevel = new SpiralAbyssLevel();
        level.index = chamber.Index;
        for (let half: number = 1; half <= 2; half++) {
          const battle: SpiralAbyssBattle = new SpiralAbyssBattle();
          battle.index = half;
          level.battles.push(battle);
        }
        floor.levels.push(level);
      }
      if (floor.levels.length === 0 && played !== undefined) { floor.levels = played.levels.slice(); }
      floor.levels.sort((a: SpiralAbyssLevel, b: SpiralAbyssLevel): number => a.index - b.index);
      floors.push(floor);
    }
    return floors.sort((a: SpiralAbyssFloor, b: SpiralAbyssFloor): number => b.index - a.index);
  }

  /** 渊月祝福（scheduleId → BuffName + 全部 Descriptions，展示前逐条清洗） */
  static buffOf(scheduleId: number): TowerBuff {
    const out: TowerBuff = new TowerBuff();
    const sc: TowerScheduleRow | undefined = TowerMetadataService.schedules?.get(scheduleId);
    if (sc !== undefined) {
      out.name = sc.BuffName;
      for (const d of sc.Descriptions) {
        out.descriptions.push(WikiMetaService.cleanText(d));
      }
      out.description = out.descriptions.length > 0 ? out.descriptions[0] : '';
    }
    return out;
  }

  /** 某期某层的地脉紊乱（对齐 Windows FloorView.Disorders；无数据返回空集合） */
  static floorDisorders(scheduleId: number, floorIndex: number, half: number = 0): string[] {
    const out: string[] = [];
    if (TowerMetadataService.floorsBySchedule === undefined) {
      return out;
    }
    for (const fl of TowerMetadataService.floorsBySchedule.get(scheduleId) ?? []) {
      if (fl.Index === floorIndex) {
        const descriptions: string[] | undefined = half === 1 ? fl.FirstDescriptions
          : half === 2 ? fl.SecondDescriptions : fl.Descriptions;
        for (const d of descriptions ?? []) {
          out.push(WikiMetaService.cleanText(d));
        }
        break;
      }
    }
    return out;
  }

  /** 某期某层某间的敌人波次（无元数据返回空集合） */
  static wavesOf(scheduleId: number, floorIndex: number, chamberIndex: number): ChamberWaves {
    const out: ChamberWaves = new ChamberWaves();
    if (TowerMetadataService.schedules === undefined || TowerMetadataService.floorsBySchedule === undefined
      || TowerMetadataService.levelsByGroup === undefined || TowerMetadataService.monsterMap === undefined) {
      return out;
    }
    const sc: TowerScheduleRow | undefined = TowerMetadataService.schedules.get(scheduleId);
    if (sc === undefined) {
      return out;
    }
    let targetFloor: TowerFloorRow | undefined = undefined;
    for (const fl of TowerMetadataService.floorsBySchedule.get(scheduleId) ?? []) {
      if (fl.Index === floorIndex) {
        targetFloor = fl;
        break;
      }
    }
    if (targetFloor === undefined) {
      return out;
    }
    const lvList: TowerLevelRow[] | undefined = TowerMetadataService.levelsByGroup.get(targetFloor.LevelGroupId);
    if (lvList === undefined) {
      return out;
    }
    let targetLevel: TowerLevelRow | undefined = undefined;
    for (const lv of lvList) {
      if (lv.Index === chamberIndex) {
        targetLevel = lv;
        break;
      }
    }
    if (targetLevel === undefined) {
      return out;
    }
    out.monsterLevel = targetLevel.MonsterLevel;
    out.upperGadget = TowerMetadataService.effect(targetLevel.FirstGadget);
    out.lowerGadget = TowerMetadataService.effect(targetLevel.SecondGadget);
    out.upper = TowerMetadataService.toWaveViews(targetLevel.FirstWaves ?? [], targetLevel.MonsterLevel);
    out.lower = TowerMetadataService.toWaveViews(targetLevel.SecondWaves ?? [], targetLevel.MonsterLevel);
    return out;
  }

  private static effect(row: TowerEffectRow | undefined): TowerEffect {
    const effect: TowerEffect = new TowerEffect();
    effect.name = WikiMetaService.cleanText(row?.Name ?? '').trim();
    const description: string = (row?.Description ?? '').replace(/<br\s*\/?>/gi, '\n').replace(/\\n/g, '\n');
    effect.description = WikiMetaService.cleanText(description).trim();
    return effect;
  }

  private static toWaveViews(waves: TowerWaveRow[], monsterLevel: number): TowerWaveView[] {
    const out: TowerWaveView[] = [];
    for (const w of waves) {
      const view: TowerWaveView = new TowerWaveView();
      view.label = WAVE_LABELS.get(w.Type) ?? '本间怪物';
      view.monsterLevel = monsterLevel;
      // 同名敌人可能拥有不同词缀或攻击目标。数量按每条元数据的 Count 展示。
      for (const mo of w.Monsters ?? []) {
        const normId: number = NORMALIZE.get(mo.Id) ?? mo.Id;
        const meta: MonsterMetaRow | undefined = TowerMetadataService.monsterMap?.get(normId);
        const monster: TowerMonsterView = new TowerMonsterView();
        monster.name = meta?.name || `未知魔物 ${normId}`;
        monster.icon = meta?.icon ?? '';
        monster.count = mo.Count > 0 ? mo.Count : 1;
        monster.attackMonolith = mo.AttackMonolith === true;
        for (const row of mo.Affixes ?? []) {
          const affix: TowerEffect = TowerMetadataService.effect(row);
          if (affix.name.length > 0 || affix.description.length > 0) { monster.affixes.push(affix); }
        }
        view.monsters.push(monster);
      }
      out.push(view);
    }
    return out;
  }
}
