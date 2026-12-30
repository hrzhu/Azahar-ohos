// Copyright 2026 Azahar for HarmonyOS NEXT Project
// SPDX-License-Identifier: GPL-3.0-or-later

import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { i18n } from '@kit.LocalizationKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { CheatEntryInfo } from 'libentry.so';

const DOMAIN = 0xD001;
const TAG = 'AzaharCheatsDb';

const RAWFILE_CHEATS_DB = 'cheats/3ds.json';
const RAWFILE_CHEATS_ZH = 'cheats/3ds_zh.json';

export interface BuiltInCheatEntry {
  enName: string;
  zhName: string;
  code: string;
}

export interface CheatListItem {
  key: string;
  enName: string;
  displayTitle: string;
  subtitle: string;
  code: string;
  comments: string;
  enabled: boolean;
  engineIndex: number;
  isBuiltIn: boolean;
}

export interface CheatCodeValidationResult {
  valid: boolean;
  normalizedCode: string;
  errorMessage: string;
}

/**
 * Returns true when the HarmonyOS system language is Chinese (zh-*), false otherwise.
 * Chinese mode displays translated titles from 3ds_zh.json with English subtitles;
 * non-Chinese mode displays original English titles from 3ds.json.
 */
export function isSystemLanguageChinese(): boolean {
  try {
    const lang: string = i18n.System.getSystemLanguage();
    return lang.toLowerCase().startsWith('zh');
  } catch (err) {
    hilog.warn(DOMAIN, TAG, 'getSystemLanguage failed: %{public}s', JSON.stringify(err));
    return false;
  }
}

function isHex8Token(token: string): boolean {
  if (token.length !== 8) {
    return false;
  }
  for (let i: number = 0; i < 8; i++) {
    const c: number = token.charCodeAt(i);
    const isDigit: boolean = c >= 48 && c <= 57;
    const isUpperHex: boolean = c >= 65 && c <= 70;
    const isLowerHex: boolean = c >= 97 && c <= 102;
    if (!isDigit && !isUpperHex && !isLowerHex) {
      return false;
    }
  }
  return true;
}

/**
 * Validates and normalizes Gateway / Action Replay cheat lines ("XXXXXXXX YYYYYYYY").
 */
export function validateGatewayCheatCode(rawCode: string, useChinese: boolean): CheatCodeValidationResult {
  const rawLines: string[] = rawCode.replace(/\r\n/g, '\n').replace(/\r/g, '\n').split('\n');
  const normalized: string[] = [];

  for (let i: number = 0; i < rawLines.length; i++) {
    const trimmed: string = rawLines[i].trim();
    if (trimmed.length === 0) {
      continue;
    }
    const parts: string[] = trimmed.split(/\s+/);
    if (parts.length !== 2 || !isHex8Token(parts[0]) || !isHex8Token(parts[1])) {
      return {
        valid: false,
        normalizedCode: '',
        errorMessage: useChinese
          ? `第 ${i + 1} 行格式无效，需为「XXXXXXXX YYYYYYYY」（两组 8 位十六进制）`
          : `Invalid syntax on line ${i + 1}: expected "XXXXXXXX YYYYYYYY"`,
      };
    }
    normalized.push(`${parts[0].toUpperCase()} ${parts[1].toUpperCase()}`);
  }

  if (normalized.length === 0) {
    return {
      valid: false,
      normalizedCode: '',
      errorMessage: useChinese ? '请输入至少一行作弊代码' : 'Please enter at least one cheat code line',
    };
  }

  return {
    valid: true,
    normalizedCode: normalized.join('\n'),
    errorMessage: '',
  };
}

/**
 * Lazy-loading offline manager for bundled FlagBrew/Sharkive 3ds.json and Chinese translations 3ds_zh.json.
 */
export class CheatDatabaseManager {
  private static instance: CheatDatabaseManager | null = null;

  private dbLoaded: boolean = false;
  private zhLoaded: boolean = false;
  private dbLoadPromise: Promise<void> | null = null;
  private zhLoadPromise: Promise<void> | null = null;

  // TitleID (16-char uppercase) -> list of { enName, code } in original order
  private titleMap: Map<string, BuiltInCheatEntry[]> = new Map();
  // English cheat name -> Simplified Chinese translation
  private zhMap: Map<string, string> = new Map();

  static getInstance(): CheatDatabaseManager {
    if (CheatDatabaseManager.instance === null) {
      CheatDatabaseManager.instance = new CheatDatabaseManager();
    }
    return CheatDatabaseManager.instance;
  }

  private async readRawfileText(ctx: common.UIAbilityContext, path: string): Promise<string> {
    try {
      const bytes: Uint8Array = await ctx.resourceManager.getRawFileContent(path);
      const decoder: util.TextDecoder = util.TextDecoder.create('utf-8', { ignoreBOM: true });
      return decoder.decodeToString(bytes);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'readRawfileText(%{public}s) failed: %{public}s',
        path, JSON.stringify(err));
      return '';
    }
  }

  private async ensureMainDbLoaded(ctx: common.UIAbilityContext): Promise<void> {
    if (this.dbLoaded) {
      return;
    }
    if (this.dbLoadPromise !== null) {
      return this.dbLoadPromise;
    }
    this.dbLoadPromise = this.loadMainDbInternal(ctx).finally(() => {
      this.dbLoadPromise = null;
    });
    return this.dbLoadPromise;
  }

  private async loadMainDbInternal(ctx: common.UIAbilityContext): Promise<void> {
    try {
      const jsonText: string = await this.readRawfileText(ctx, RAWFILE_CHEATS_DB);
      if (jsonText.length === 0) {
        return;
      }
      const parsed: Record<string, Record<string, string[]>> =
        JSON.parse(jsonText) as Record<string, Record<string, string[]>>;
      const map: Map<string, BuiltInCheatEntry[]> = new Map();

      const titleIds: string[] = Object.keys(parsed);
      for (let i: number = 0; i < titleIds.length; i++) {
        const rawTid: string = titleIds[i];
        const normTid: string = rawTid.trim().toUpperCase();
        const cheatRecord: Record<string, string[]> = parsed[rawTid];
        if (cheatRecord === undefined || cheatRecord === null) {
          continue;
        }
        const names: string[] = Object.keys(cheatRecord);
        const list: BuiltInCheatEntry[] = [];
        for (let j: number = 0; j < names.length; j++) {
          const enName: string = names[j];
          const codeLines: string[] = cheatRecord[enName];
          if (!Array.isArray(codeLines) || codeLines.length === 0) {
            continue;
          }
          list.push({
            enName: enName,
            zhName: '',
            code: codeLines.join('\n'),
          });
        }
        if (list.length > 0) {
          map.set(normTid, list);
        }
      }

      this.titleMap = map;
      this.dbLoaded = true;
      hilog.info(DOMAIN, TAG, 'Loaded built-in 3ds.json: %{public}d titles', map.size);
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'Failed to load %{public}s: %{public}s',
        RAWFILE_CHEATS_DB, JSON.stringify(err));
    }
  }

  private async ensureZhMapLoaded(ctx: common.UIAbilityContext): Promise<void> {
    if (this.zhLoaded) {
      return;
    }
    if (this.zhLoadPromise !== null) {
      return this.zhLoadPromise;
    }
    this.zhLoadPromise = this.loadZhMapInternal(ctx).finally(() => {
      this.zhLoadPromise = null;
    });
    return this.zhLoadPromise;
  }

  private async loadZhMapInternal(ctx: common.UIAbilityContext): Promise<void> {
    try {
      const jsonText: string = await this.readRawfileText(ctx, RAWFILE_CHEATS_ZH);
      if (jsonText.length === 0) {
        return;
      }
      const parsed: Record<string, string> = JSON.parse(jsonText) as Record<string, string>;
      const map: Map<string, string> = new Map();
      const keys: string[] = Object.keys(parsed);
      for (let i: number = 0; i < keys.length; i++) {
        const k: string = keys[i];
        const v: string = parsed[k];
        if (typeof v === 'string' && v.trim().length > 0) {
          const cleanV: string = v.trim();
          map.set(k, cleanV);
          const trimmedK: string = k.trim();
          if (trimmedK.length > 0 && !map.has(trimmedK)) {
            map.set(trimmedK, cleanV);
          }
        }
      }
      this.zhMap = map;
      this.zhLoaded = true;
      hilog.info(DOMAIN, TAG, 'Loaded built-in 3ds_zh.json: %{public}d translations', map.size);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'Failed to load %{public}s (falling back to English): %{public}s',
        RAWFILE_CHEATS_ZH, JSON.stringify(err));
    }
  }

  public async getBuiltInCheats(
    ctx: common.UIAbilityContext,
    titleId: string,
    useChinese: boolean
  ): Promise<BuiltInCheatEntry[]> {
    const normTid: string = titleId.trim().toUpperCase();
    if (normTid.length === 0) {
      return [];
    }
    await this.ensureMainDbLoaded(ctx);
    if (useChinese) {
      await this.ensureZhMapLoaded(ctx);
    }
    const rawList: BuiltInCheatEntry[] | undefined = this.titleMap.get(normTid);
    if (rawList === undefined || rawList.length === 0) {
      return [];
    }
    const out: BuiltInCheatEntry[] = [];
    for (let i: number = 0; i < rawList.length; i++) {
      const item: BuiltInCheatEntry = rawList[i];
      const zh: string = useChinese ? (this.zhMap.get(item.enName) ?? '') : '';
      out.push({
        enName: item.enName,
        zhName: zh,
        code: item.code,
      });
    }
    return out;
  }

  public lookupChineseName(enName: string): string {
    return this.zhMap.get(enName) ?? this.zhMap.get(enName.trim()) ?? '';
  }

  private normalizeCodeForCompare(rawCode: string): string {
    const rawLines: string[] = rawCode.replace(/\r\n/g, '\n').replace(/\r/g, '\n').split('\n');
    const out: string[] = [];
    for (let i: number = 0; i < rawLines.length; i++) {
      const trimmed: string = rawLines[i].trim();
      if (trimmed.length === 0) {
        continue;
      }
      out.push(trimmed.replace(/\s+/g, ' ').toUpperCase());
    }
    return out.join('\n');
  }

  /**
   * Merges runtime CheatEngine entries with built-in Sharkive entries for the current title.
   * Ordering is stable: custom/external entries appear first, followed by built-in entries
   * in their original Sharkive order (so toggling a built-in cheat never causes row jumping).
   * An engine entry is matched to a built-in entry only when both trimmed name and normalized
   * code match, so custom cheats reusing a built-in name with different code keep edit/delete.
   */
  public mergeCheats(
    engineCheats: CheatEntryInfo[],
    builtInCheats: BuiltInCheatEntry[],
    useChinese: boolean
  ): CheatListItem[] {
    const builtInCodeByName: Map<string, string> = new Map();
    for (let i: number = 0; i < builtInCheats.length; i++) {
      const normName: string = builtInCheats[i].enName.trim();
      if (!builtInCodeByName.has(normName)) {
        builtInCodeByName.set(normName, this.normalizeCodeForCompare(builtInCheats[i].code));
      }
    }

    const engineByName: Map<string, CheatEntryInfo> = new Map();
    const customItems: CheatListItem[] = [];

    for (let i: number = 0; i < engineCheats.length; i++) {
      const ec: CheatEntryInfo = engineCheats[i];
      const normName: string = ec.name.trim();
      const builtInCode: string | undefined = builtInCodeByName.get(normName);
      const isExactBuiltInMatch: boolean = builtInCode !== undefined &&
        !engineByName.has(normName) &&
        this.normalizeCodeForCompare(ec.code) === builtInCode;

      if (isExactBuiltInMatch) {
        engineByName.set(normName, ec);
      } else {
        const zh: string = useChinese ? this.lookupChineseName(ec.name) : '';
        const hasDistinctZh: boolean = useChinese && zh.length > 0 && zh !== ec.name;
        customItems.push({
          key: `custom_${ec.index}_${ec.name}`,
          enName: ec.name,
          displayTitle: hasDistinctZh ? zh : ec.name,
          subtitle: hasDistinctZh ? ec.name : '',
          code: ec.code,
          comments: ec.comments,
          enabled: ec.enabled,
          engineIndex: ec.index,
          isBuiltIn: false,
        });
      }
    }

    const builtInItems: CheatListItem[] = [];
    for (let i: number = 0; i < builtInCheats.length; i++) {
      const bi: BuiltInCheatEntry = builtInCheats[i];
      const normName: string = bi.enName.trim();
      const matched: CheatEntryInfo | undefined = engineByName.get(normName);
      const hasDistinctZh: boolean = useChinese && bi.zhName.length > 0 && bi.zhName !== bi.enName;
      builtInItems.push({
        key: `builtin_${i}_${bi.enName}`,
        enName: bi.enName,
        displayTitle: hasDistinctZh ? bi.zhName : bi.enName,
        subtitle: hasDistinctZh ? bi.enName : '',
        code: matched !== undefined ? matched.code : bi.code,
        comments: matched !== undefined ? matched.comments : '',
        enabled: matched !== undefined ? matched.enabled : false,
        engineIndex: matched !== undefined ? matched.index : -1,
        isBuiltIn: true,
      });
    }

    return customItems.concat(builtInItems);
  }
}
