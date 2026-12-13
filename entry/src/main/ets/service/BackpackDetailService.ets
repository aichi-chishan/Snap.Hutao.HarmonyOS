import { util } from '@kit.ArkTS';
import { AppContextProvider } from '../common/AppContext';
import { BundledText } from '../data/local/BundledText';
import { BackpackItem, BackpackItemDetails } from '../model/BackpackData';
import { LocalePolicy } from '../model/LocalePolicy';
import { LocalizedGameDataService } from './LocalizedGameDataService';
import { WikiMetaService, WikiWeaponMeta } from './WikiMetaService';

class BackpackAttributeLabels {
  properties: Record<string, string> = {};
  slots: Record<string, string> = {};
  weapons: Record<string, string> = {};
  effect: string = '';
}

class BackpackAttributes {
  main: Record<string, number> = {};
  levels: Record<string, Record<string, number>> = {};
  pieces: Record<string, number[]> = {};
  labels: Record<string, BackpackAttributeLabels> = {};
}

class MaterialText {
  type: string = '';
  text: string = '';
}

/** Read-only display projection. The import/export path never depends on optional game descriptions. */
export class BackpackDetailService {
  private static attributes: Promise<BackpackAttributes> | undefined = undefined;
  private static materialLocale: string = '';
  private static materials: Promise<Record<string, MaterialText>> | undefined = undefined;

  private static async read(name: string): Promise<Object> {
    const path: string = `backpack/${name}.json`;
    const bytes: Uint8Array = name.startsWith('materials/') ? await BundledText.read(path) :
      await AppContextProvider.getResourceManager().getRawFileContent(path);
    return JSON.parse(util.TextDecoder.create('utf-8').decodeToString(bytes)) as Object;
  }

  private static table(): Promise<BackpackAttributes> {
    if (BackpackDetailService.attributes === undefined) {
      BackpackDetailService.attributes = BackpackDetailService.read('attributes')
        .then((data: Object): BackpackAttributes => data as BackpackAttributes)
        .catch((): BackpackAttributes => {
          BackpackDetailService.attributes = undefined;
          return new BackpackAttributes();
        });
    }
    return BackpackDetailService.attributes;
  }

  /** Only open a material language file after selecting a material. Retain at most one language. */
  private static materialTable(locale: string): Promise<Record<string, MaterialText>> {
    if (BackpackDetailService.materialLocale !== locale || BackpackDetailService.materials === undefined) {
      const request: Promise<Record<string, MaterialText>> = BackpackDetailService.read(`materials/${locale}`)
        .then((data: Object): Record<string, MaterialText> => data as Record<string, MaterialText>)
        .catch((): Record<string, MaterialText> => {
          if (BackpackDetailService.materials === request) { BackpackDetailService.materials = undefined; }
          const empty: Record<string, MaterialText> = {};
          return empty;
        });
      BackpackDetailService.materialLocale = locale;
      BackpackDetailService.materials = request;
    }
    return BackpackDetailService.materials;
  }

  static async fillMainStats(items: BackpackItem[], locale: string): Promise<void> {
    const table: BackpackAttributes = await BackpackDetailService.table();
    const labels: BackpackAttributeLabels | undefined = table.labels[LocalePolicy.resourceLocale(locale)];
    if (labels === undefined) { return; }
    // Multiple instances frequently have identical rolls. Compute their common main stat once.
    const formatted: Map<string, string> = new Map<string, string>();
    for (const item of items) {
      if (item.kind !== 'reliquary') { continue; }
      const type: number | undefined = table.main[String(item.mainPropId)];
      if (type === undefined) { continue; }
      const key: string = `${item.rarity}:${item.level}:${type}`;
      let text: string | undefined = formatted.get(key);
      if (text === undefined) {
        const name: string = labels.properties[String(type)] ?? '';
        const value: number | undefined = table.levels[`${item.rarity}:${item.level}`]?.[String(type)];
        text = name;
        if (name && value !== undefined && Number.isFinite(value) && value > 0) {
          const flat: boolean = type === 2 || type === 5 || type === 8 || type === 28;
          text = `${name} ${flat ? value.toFixed(0) : (value * 100).toFixed(1) + '%'}`;
        }
        formatted.set(key, text);
      }
      item.mainStat = text;
    }
  }

  static async describe(item: BackpackItem, locale: string): Promise<BackpackItemDetails> {
    const result: BackpackItemDetails = new BackpackItemDetails();
    const language: string = LocalePolicy.resourceLocale(locale);
    if (item.kind === 'material') {
      const display: string[] = await LocalizedGameDataService.itemDescriptions('material_meta.json', item.itemId, locale);
      if (LocalizedGameDataService.current() !== locale) { return result; }
      const materials: Record<string, MaterialText> = await BackpackDetailService.materialTable(language);
      const details: MaterialText | undefined = materials[String(item.itemId)];
      result.type = WikiMetaService.cleanText(details?.type ?? '');
      result.description = WikiMetaService.cleanText(display[0] || details?.text || '');
      return result;
    }
    if (item.kind !== 'weapon' && item.kind !== 'reliquary') { return result; }
    const table: BackpackAttributes = await BackpackDetailService.table();
    const labels: BackpackAttributeLabels | undefined = table.labels[language];
    if (item.kind === 'weapon') {
      const weapon: WikiWeaponMeta | undefined = WikiMetaService.weaponOf(item.itemId);
      result.type = labels?.weapons[String(item.weaponType)] ?? '';
      result.description = WikiMetaService.cleanText(weapon?.description ?? '');
      return result;
    }
    result.type = labels?.slots[String(item.equipType)] ?? '';
    const text: string[] = await LocalizedGameDataService.itemDescriptions('Reliquary.json', item.itemId, locale);
    result.description = WikiMetaService.cleanText(text[0] ?? '');
    if (item.setId <= 0) { return result; }
    const effects: string[] = await LocalizedGameDataService.itemDescriptions('ReliquarySet.json', item.setId, locale);
    const counts: number[] = table.pieces[String(item.setId)] ?? [];
    for (let i: number = 0; i < effects.length; i++) {
      const description: string = WikiMetaService.cleanText(effects[i]);
      if (!description) { continue; }
      const label: string = counts[i] > 0 && labels !== undefined ? labels.effect.replace('{0}', String(counts[i])) : '';
      result.setEffects.push(label ? `${label} · ${description}` : description);
    }
    return result;
  }
}
