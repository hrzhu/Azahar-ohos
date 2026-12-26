// Copyright 2026 Azahar for HarmonyOS NEXT Project
// SPDX-License-Identifier: GPL-3.0-or-later

import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN = 0xD001;
const TAG = 'SurongTheme';

const PREFS_NAME: string = 'surong_theme_preferences';
const KEY_THEME_ID: string = 'theme_color_v1';

export const APP_STORAGE_THEME_ID: string = 'surong_theme_id';
export const APP_STORAGE_IS_DARK: string = 'surong_is_dark';

export type ThemeColorId = 'blue' | 'cyan' | 'green' | 'red' | 'orange' | 'violet' | 'pink' | 'gray';

export interface ThemeOptionMeta {
  id: ThemeColorId;
  label: string;
  swatchHex: string;
}

export const THEME_OPTIONS: ThemeOptionMeta[] = [
  { id: 'blue', label: '经典蓝（默认）', swatchHex: '#154FE2' },
  { id: 'green', label: '青翠绿', swatchHex: '#1FAA59' },
  { id: 'cyan', label: '清透青', swatchHex: '#00A89B' },
  { id: 'violet', label: '紫罗兰', swatchHex: '#8215E2' },
  { id: 'orange', label: '活力橙', swatchHex: '#E26E15' },
  { id: 'red', label: '绯红', swatchHex: '#E21515' },
  { id: 'pink', label: '樱粉', swatchHex: '#E21556' },
  { id: 'gray', label: '极简灰', swatchHex: '#757575' },
];

export interface M3Palette {
  primary: string;
  onPrimary: string;
  primaryContainer: string;
  onPrimaryContainer: string;
  secondaryContainer: string;
  onSecondaryContainer: string;
  surface: string;
  surfaceContainer: string;
  surfaceVariant: string;
  surfacePressed: string;
  onSurface: string;
  onSurfaceVariant: string;
  outline: string;
  outlineVariant: string;
  error: string;
  errorContainer: string;
  onErrorContainer: string;
  warning: string;
  warningContainer: string;
}

const LIGHT_BLUE: M3Palette = {
  primary: '#154FE2',
  onPrimary: '#FFFFFF',
  primaryContainer: '#DCE1FF',
  onPrimaryContainer: '#001551',
  secondaryContainer: '#DEE1F9',
  onSecondaryContainer: '#161B2C',
  surface: '#FEFBFF',
  surfaceContainer: '#EEF0FA',
  surfaceVariant: '#E2E1EC',
  surfacePressed: '#E8EAF6',
  onSurface: '#1B1B1F',
  onSurfaceVariant: '#45464F',
  outline: '#767680',
  outlineVariant: '#C6C5D0',
  error: '#BA1A1A',
  errorContainer: '#FFDAD6',
  onErrorContainer: '#410002',
  warning: '#B45309',
  warningContainer: '#FEF3C7',
};

const DARK_BLUE: M3Palette = {
  primary: '#B7C4FF',
  onPrimary: '#002681',
  primaryContainer: '#0039B5',
  onPrimaryContainer: '#DCE1FF',
  secondaryContainer: '#424659',
  onSecondaryContainer: '#DEE1F9',
  surface: '#1B1B1F',
  surfaceContainer: '#23242B',
  surfaceVariant: '#45464F',
  surfacePressed: '#2C2E38',
  onSurface: '#E4E1E6',
  onSurfaceVariant: '#C6C5D0',
  outline: '#90909A',
  outlineVariant: '#45464F',
  error: '#FFB4AB',
  errorContainer: '#93000A',
  onErrorContainer: '#FFDAD6',
  warning: '#FBBF24',
  warningContainer: '#451A03',
};

const LIGHT_GREEN: M3Palette = {
  primary: '#1FAA59',
  onPrimary: '#FFFFFF',
  primaryContainer: '#C6F6D5',
  onPrimaryContainer: '#012D12',
  secondaryContainer: '#D4EDE1',
  onSecondaryContainer: '#1A3328',
  surface: '#FBFFFC',
  surfaceContainer: '#EAF3ED',
  surfaceVariant: '#E1ECE1',
  surfacePressed: '#DFEFE4',
  onSurface: '#1B1F1B',
  onSurfaceVariant: '#454F46',
  outline: '#768077',
  outlineVariant: '#C4CFC4',
  error: '#BA1A1A',
  errorContainer: '#FFDAD6',
  onErrorContainer: '#410002',
  warning: '#B45309',
  warningContainer: '#FEF3C7',
};

const DARK_GREEN: M3Palette = {
  primary: '#A6F4C5',
  onPrimary: '#003919',
  primaryContainer: '#005227',
  onPrimaryContainer: '#C6F6D5',
  secondaryContainer: '#3B4B3F',
  onSecondaryContainer: '#D4EDE1',
  surface: '#1B1F1B',
  surfaceContainer: '#222823',
  surfaceVariant: '#454F46',
  surfacePressed: '#2C342D',
  onSurface: '#E2E6E1',
  onSurfaceVariant: '#C5D0C6',
  outline: '#8E998F',
  outlineVariant: '#454F46',
  error: '#FFB4AB',
  errorContainer: '#93000A',
  onErrorContainer: '#FFDAD6',
  warning: '#FBBF24',
  warningContainer: '#451A03',
};

const LIGHT_CYAN: M3Palette = {
  primary: '#008C80',
  onPrimary: '#FFFFFF',
  primaryContainer: '#DCFFFE',
  onPrimaryContainer: '#005148',
  secondaryContainer: '#DEF8F9',
  onSecondaryContainer: '#162C2C',
  surface: '#FBFFFF',
  surfaceContainer: '#EBF4F4',
  surfaceVariant: '#E1ECEB',
  surfacePressed: '#E0F0F0',
  onSurface: '#1B1F1F',
  onSurfaceVariant: '#454F4F',
  outline: '#76807F',
  outlineVariant: '#C4D0CF',
  error: '#BA1A1A',
  errorContainer: '#FFDAD6',
  onErrorContainer: '#410002',
  warning: '#B45309',
  warningContainer: '#FEF3C7',
};

const DARK_CYAN: M3Palette = {
  primary: '#80EDE4',
  onPrimary: '#003733',
  primaryContainer: '#00504A',
  onPrimaryContainer: '#DCFFFB',
  secondaryContainer: '#3C5153',
  onSecondaryContainer: '#DEF9F7',
  surface: '#1B1F1F',
  surfaceContainer: '#222828',
  surfaceVariant: '#454F4D',
  surfacePressed: '#2B3434',
  onSurface: '#E1E6E5',
  onSurfaceVariant: '#C5D0CF',
  outline: '#909A98',
  outlineVariant: '#454F4D',
  error: '#FFB4AB',
  errorContainer: '#93000A',
  onErrorContainer: '#FFDAD6',
  warning: '#FBBF24',
  warningContainer: '#451A03',
};

const LIGHT_RED: M3Palette = {
  primary: '#D41C1C',
  onPrimary: '#FFFFFF',
  primaryContainer: '#FFDCDC',
  onPrimaryContainer: '#510000',
  secondaryContainer: '#F9DEDE',
  onSecondaryContainer: '#2C1616',
  surface: '#FFFBFB',
  surfaceContainer: '#F7EDED',
  surfaceVariant: '#ECE1E1',
  surfacePressed: '#F2E4E4',
  onSurface: '#1F1B1B',
  onSurfaceVariant: '#4F4545',
  outline: '#807676',
  outlineVariant: '#D2C4C4',
  error: '#BA1A1A',
  errorContainer: '#FFDAD6',
  onErrorContainer: '#410002',
  warning: '#B45309',
  warningContainer: '#FEF3C7',
};

const DARK_RED: M3Palette = {
  primary: '#FFB7B7',
  onPrimary: '#690005',
  primaryContainer: '#93000A',
  onPrimaryContainer: '#FFDCDC',
  secondaryContainer: '#594242',
  onSecondaryContainer: '#F9DEDE',
  surface: '#1F1B1B',
  surfaceContainer: '#2A2323',
  surfaceVariant: '#4F4545',
  surfacePressed: '#342B2B',
  onSurface: '#E6E1E1',
  onSurfaceVariant: '#D0C5C5',
  outline: '#9A9090',
  outlineVariant: '#4F4545',
  error: '#FFB4AB',
  errorContainer: '#93000A',
  onErrorContainer: '#FFDAD6',
  warning: '#FBBF24',
  warningContainer: '#451A03',
};

const LIGHT_ORANGE: M3Palette = {
  primary: '#D9640E',
  onPrimary: '#FFFFFF',
  primaryContainer: '#FFECDC',
  onPrimaryContainer: '#512600',
  secondaryContainer: '#F9EADE',
  onSecondaryContainer: '#2C1E16',
  surface: '#FFFDFB',
  surfaceContainer: '#F7EFE9',
  surfaceVariant: '#ECE6E1',
  surfacePressed: '#F2E9E1',
  onSurface: '#1F1D1B',
  onSurfaceVariant: '#4F4A45',
  outline: '#807B76',
  outlineVariant: '#D2C8C0',
  error: '#BA1A1A',
  errorContainer: '#FFDAD6',
  onErrorContainer: '#410002',
  warning: '#B45309',
  warningContainer: '#FEF3C7',
};

const DARK_ORANGE: M3Palette = {
  primary: '#FFCBB7',
  onPrimary: '#542100',
  primaryContainer: '#8C3D00',
  onPrimaryContainer: '#FFEBDC',
  secondaryContainer: '#594A42',
  onSecondaryContainer: '#F9E6DE',
  surface: '#1F1D1B',
  surfaceContainer: '#292421',
  surfaceVariant: '#4F4A45',
  surfacePressed: '#342E2A',
  onSurface: '#E6E3E1',
  onSurfaceVariant: '#D0CAC5',
  outline: '#9A9490',
  outlineVariant: '#4F4A45',
  error: '#FFB4AB',
  errorContainer: '#93000A',
  onErrorContainer: '#FFDAD6',
  warning: '#FBBF24',
  warningContainer: '#451A03',
};

const LIGHT_VIOLET: M3Palette = {
  primary: '#8215E2',
  onPrimary: '#FFFFFF',
  primaryContainer: '#F4DCFF',
  onPrimaryContainer: '#2C0051',
  secondaryContainer: '#EFE0F9',
  onSecondaryContainer: '#24162C',
  surface: '#FEFBFF',
  surfaceContainer: '#F3ECF8',
  surfaceVariant: '#E7E1EC',
  surfacePressed: '#EDE4F5',
  onSurface: '#1E1B1F',
  onSurfaceVariant: '#4B454F',
  outline: '#7A7680',
  outlineVariant: '#CCC4D2',
  error: '#BA1A1A',
  errorContainer: '#FFDAD6',
  onErrorContainer: '#410002',
  warning: '#B45309',
  warningContainer: '#FEF3C7',
};

const DARK_VIOLET: M3Palette = {
  primary: '#DAB7FF',
  onPrimary: '#350068',
  primaryContainer: '#5A00B5',
  onPrimaryContainer: '#F4DCFF',
  secondaryContainer: '#52425D',
  onSecondaryContainer: '#EFE0F9',
  surface: '#1F1B1F',
  surfaceContainer: '#28222B',
  surfaceVariant: '#4F454F',
  surfacePressed: '#342C38',
  onSurface: '#E6E4E6',
  onSurfaceVariant: '#D0C6D0',
  outline: '#9A909A',
  outlineVariant: '#4F454F',
  error: '#FFB4AB',
  errorContainer: '#93000A',
  onErrorContainer: '#FFDAD6',
  warning: '#FBBF24',
  warningContainer: '#451A03',
};

const LIGHT_PINK: M3Palette = {
  primary: '#D41553',
  onPrimary: '#FFFFFF',
  primaryContainer: '#FFDCE6',
  onPrimaryContainer: '#510023',
  secondaryContainer: '#F9DEE9',
  onSecondaryContainer: '#2C1620',
  surface: '#FFFBFC',
  surfaceContainer: '#F8ECF0',
  surfaceVariant: '#ECE1E4',
  surfacePressed: '#F4E5EA',
  onSurface: '#1F1B1C',
  onSurfaceVariant: '#4F4547',
  outline: '#807679',
  outlineVariant: '#D2C2C7',
  error: '#BA1A1A',
  errorContainer: '#FFDAD6',
  onErrorContainer: '#410002',
  warning: '#B45309',
  warningContainer: '#FEF3C7',
};

const DARK_PINK: M3Palette = {
  primary: '#FFB7C5',
  onPrimary: '#650023',
  primaryContainer: '#8E0035',
  onPrimaryContainer: '#FFDCE6',
  secondaryContainer: '#594249',
  onSecondaryContainer: '#F9DEE6',
  surface: '#1F1B1C',
  surfaceContainer: '#2A2225',
  surfaceVariant: '#4F4547',
  surfacePressed: '#352B2F',
  onSurface: '#E6E1E2',
  onSurfaceVariant: '#D0C5C8',
  outline: '#9A9093',
  outlineVariant: '#4F4547',
  error: '#FFB4AB',
  errorContainer: '#93000A',
  onErrorContainer: '#FFDAD6',
  warning: '#FBBF24',
  warningContainer: '#451A03',
};

const LIGHT_GRAY: M3Palette = {
  primary: '#5E5E5E',
  onPrimary: '#FFFFFF',
  primaryContainer: '#E8E8E8',
  onPrimaryContainer: '#1E1E1E',
  secondaryContainer: '#E2E2E2',
  onSecondaryContainer: '#2B2B2B',
  surface: '#FAFAFA',
  surfaceContainer: '#EFEFEF',
  surfaceVariant: '#E4E4E4',
  surfacePressed: '#EAEAEA',
  onSurface: '#1E1E1E',
  onSurfaceVariant: '#4A4A4A',
  outline: '#767676',
  outlineVariant: '#CACACA',
  error: '#BA1A1A',
  errorContainer: '#FFDAD6',
  onErrorContainer: '#410002',
  warning: '#B45309',
  warningContainer: '#FEF3C7',
};

const DARK_GRAY: M3Palette = {
  primary: '#C8C8C8',
  onPrimary: '#242424',
  primaryContainer: '#424242',
  onPrimaryContainer: '#E8E8E8',
  secondaryContainer: '#4E4E4E',
  onSecondaryContainer: '#EDEDED',
  surface: '#1B1B1B',
  surfaceContainer: '#242424',
  surfaceVariant: '#424242',
  surfacePressed: '#2F2F2F',
  onSurface: '#E4E4E4',
  onSurfaceVariant: '#C6C6C6',
  outline: '#909090',
  outlineVariant: '#454545',
  error: '#FFB4AB',
  errorContainer: '#93000A',
  onErrorContainer: '#FFDAD6',
  warning: '#FBBF24',
  warningContainer: '#451A03',
};

export function sanitizeThemeId(raw: string): ThemeColorId {
  switch (raw) {
    case 'cyan':
    case 'green':
    case 'red':
    case 'orange':
    case 'violet':
    case 'pink':
    case 'gray':
      return raw;
    default:
      return 'blue';
  }
}

export function getThemeLabel(themeId: string): string {
  const id: ThemeColorId = sanitizeThemeId(themeId);
  for (let i: number = 0; i < THEME_OPTIONS.length; i++) {
    if (THEME_OPTIONS[i].id === id) {
      return THEME_OPTIONS[i].label;
    }
  }
  return '经典蓝（默认）';
}

export function getM3Palette(themeId: string, isDark: boolean): M3Palette {
  const id: ThemeColorId = sanitizeThemeId(themeId);
  switch (id) {
    case 'green':
      return isDark ? DARK_GREEN : LIGHT_GREEN;
    case 'cyan':
      return isDark ? DARK_CYAN : LIGHT_CYAN;
    case 'red':
      return isDark ? DARK_RED : LIGHT_RED;
    case 'orange':
      return isDark ? DARK_ORANGE : LIGHT_ORANGE;
    case 'violet':
      return isDark ? DARK_VIOLET : LIGHT_VIOLET;
    case 'pink':
      return isDark ? DARK_PINK : LIGHT_PINK;
    case 'gray':
      return isDark ? DARK_GRAY : LIGHT_GRAY;
    default:
      return isDark ? DARK_BLUE : LIGHT_BLUE;
  }
}

export class ThemeStore {
  private static instance: ThemeStore | null = null;
  private prefs: preferences.Preferences | null = null;
  private themeId: ThemeColorId = 'blue';
  private initialized: boolean = false;

  static getInstance(): ThemeStore {
    if (ThemeStore.instance === null) {
      ThemeStore.instance = new ThemeStore();
    }
    return ThemeStore.instance;
  }

  async init(context: common.Context): Promise<ThemeColorId> {
    if (this.initialized && this.prefs !== null) {
      AppStorage.setOrCreate<string>(APP_STORAGE_THEME_ID, this.themeId);
      return this.themeId;
    }
    try {
      this.prefs = await preferences.getPreferences(context, PREFS_NAME);
      const saved: string = this.prefs.getSync(KEY_THEME_ID, 'blue') as string;
      this.themeId = sanitizeThemeId(saved);
      this.initialized = true;
      AppStorage.setOrCreate<string>(APP_STORAGE_THEME_ID, this.themeId);
      hilog.info(DOMAIN, TAG, 'Loaded M3 theme=%{public}s', this.themeId);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'Failed to init ThemeStore: %{public}s', JSON.stringify(err));
      this.themeId = 'blue';
      AppStorage.setOrCreate<string>(APP_STORAGE_THEME_ID, this.themeId);
    }
    return this.themeId;
  }

  getThemeId(): ThemeColorId {
    return this.themeId;
  }

  async setThemeId(id: ThemeColorId): Promise<void> {
    this.themeId = sanitizeThemeId(id);
    AppStorage.setOrCreate<string>(APP_STORAGE_THEME_ID, this.themeId);
    if (this.prefs === null) {
      return;
    }
    try {
      this.prefs.putSync(KEY_THEME_ID, this.themeId);
      await this.prefs.flush();
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'Failed to persist themeId: %{public}s', JSON.stringify(err));
    }
  }
}
