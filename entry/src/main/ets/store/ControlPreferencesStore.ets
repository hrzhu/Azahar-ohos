// Copyright 2026 Azahar for HarmonyOS NEXT Project
// SPDX-License-Identifier: GPL-3.0-or-later

import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { hilog } from '@kit.PerformanceAnalysisKit';
import azaharNapi, { GamepadButtonBinding } from 'libentry.so';
import {
  Button3DSValue,
  GraphicsBackendValue,
  ResolutionFactorValue,
  ScreenLayoutModeValue
} from '../utils/NativeContract';
import { EmulatedRegionValue, sanitizeRegionValue } from '../utils/SystemConfigCatalog';

const DOMAIN = 0xD001;
const TAG = 'AzaharControlPrefs';

const PREFS_NAME: string = 'surong_control_preferences';
const KEY_CONFIG_JSON: string = 'control_prefs_v1';

export const VIRTUAL_PAD_OPACITY_MIN: number = 0.25;
export const VIRTUAL_PAD_OPACITY_MAX: number = 0.90;
export const VIRTUAL_PAD_OPACITY_DEFAULT: number = 0.55;

export interface SavedGamepadBinding {
  keyCode: number;
  button: number;
}

export interface ControlPreferences {
  // System settings (country & language live in 3DS NAND Service::CFG directly)
  regionValue: number;
  applyRegionFreePatch: boolean;
  // Graphics settings
  graphicsBackend: number;
  resolutionFactor: number;
  frameLimitEnabled: boolean;
  spirvShaderGen: boolean;
  disableSpirvOptimizer: boolean;
  useDiskShaderCache: boolean;
  // Vulkan-only, applied by C++ at next Start/Restart. Default OFF (v1.0.8) for on-device A/B checks.
  asyncShaderCompilation: boolean;
  showFpsOverlay: boolean;
  // Audio settings (true = enabled, synced bidirectionally with in-game mute toggle)
  audioEnabled: boolean;
  // Controls & display settings
  portraitLayoutMode: number;
  landscapeLayoutMode: number;
  swapScreen: boolean;
  virtualPadOpacity: number;
  hapticFeedbackEnabled: boolean;
  autoHidePadOnGamepad: boolean;
  switchProFixEnabled: boolean;
  hasCustomGamepadMapping: boolean;
  gamepadBindings: SavedGamepadBinding[];
}

function clampOpacity(value: number): number {
  if (!Number.isFinite(value)) {
    return VIRTUAL_PAD_OPACITY_DEFAULT;
  }
  return Math.max(VIRTUAL_PAD_OPACITY_MIN, Math.min(VIRTUAL_PAD_OPACITY_MAX, value));
}

function sanitizeLayoutMode(value: number, fallback: number): number {
  if (value === ScreenLayoutModeValue.AUTO ||
    value === ScreenLayoutModeValue.PORTRAIT_STACKED ||
    value === ScreenLayoutModeValue.LANDSCAPE_SIDE_BY_SIDE ||
    value === ScreenLayoutModeValue.LANDSCAPE_SINGLE_SCREEN) {
    return value;
  }
  return fallback;
}

function isValidButton3DS(btn: number): boolean {
  return Number.isInteger(btn) && btn >= Button3DSValue.A && btn <= Button3DSValue.HOME;
}

function sanitizeGraphicsBackend(value: number): number {
  return value === GraphicsBackendValue.GLES
    ? GraphicsBackendValue.GLES
    : GraphicsBackendValue.VULKAN;
}

function sanitizeResolutionFactor(value: number): number {
  return value === ResolutionFactorValue.HD_2X
    ? ResolutionFactorValue.HD_2X
    : ResolutionFactorValue.NATIVE_1X;
}

function createDefaultPreferences(): ControlPreferences {
  return {
    regionValue: EmulatedRegionValue.AUTO_SELECT,
    applyRegionFreePatch: true,
    graphicsBackend: GraphicsBackendValue.VULKAN,
    resolutionFactor: ResolutionFactorValue.NATIVE_1X,
    frameLimitEnabled: true,
    spirvShaderGen: true,
    disableSpirvOptimizer: true,
    useDiskShaderCache: true,
    asyncShaderCompilation: false,
    showFpsOverlay: true,
    audioEnabled: true,
    portraitLayoutMode: ScreenLayoutModeValue.AUTO,
    landscapeLayoutMode: ScreenLayoutModeValue.AUTO,
    swapScreen: false,
    virtualPadOpacity: VIRTUAL_PAD_OPACITY_DEFAULT,
    hapticFeedbackEnabled: true,
    autoHidePadOnGamepad: true,
    switchProFixEnabled: true,
    hasCustomGamepadMapping: false,
    gamepadBindings: [],
  };
}

function cloneBindings(src: SavedGamepadBinding[]): SavedGamepadBinding[] {
  const out: SavedGamepadBinding[] = [];
  for (let i: number = 0; i < src.length; i++) {
    out.push({ keyCode: src[i].keyCode, button: src[i].button });
  }
  return out;
}

function sanitizePreferences(raw: Partial<ControlPreferences>): ControlPreferences {
  const def: ControlPreferences = createDefaultPreferences();
  const bindings: SavedGamepadBinding[] = [];
  if (Array.isArray(raw.gamepadBindings)) {
    for (let i: number = 0; i < raw.gamepadBindings.length; i++) {
      const item: SavedGamepadBinding = raw.gamepadBindings[i];
      if (item !== undefined && item !== null &&
        typeof item.keyCode === 'number' && Number.isInteger(item.keyCode) && item.keyCode > 0 &&
        typeof item.button === 'number' && isValidButton3DS(item.button)) {
        bindings.push({ keyCode: item.keyCode, button: item.button });
      }
    }
  }

  return {
    regionValue: typeof raw.regionValue === 'number'
      ? sanitizeRegionValue(raw.regionValue)
      : def.regionValue,
    applyRegionFreePatch: raw.applyRegionFreePatch !== false,
    graphicsBackend: typeof raw.graphicsBackend === 'number'
      ? sanitizeGraphicsBackend(raw.graphicsBackend)
      : def.graphicsBackend,
    resolutionFactor: typeof raw.resolutionFactor === 'number'
      ? sanitizeResolutionFactor(raw.resolutionFactor)
      : def.resolutionFactor,
    frameLimitEnabled: raw.frameLimitEnabled !== false,
    spirvShaderGen: raw.spirvShaderGen !== false,
    disableSpirvOptimizer: raw.disableSpirvOptimizer !== false,
    useDiskShaderCache: raw.useDiskShaderCache !== false,
    asyncShaderCompilation: raw.asyncShaderCompilation === true,
    showFpsOverlay: raw.showFpsOverlay !== false,
    audioEnabled: raw.audioEnabled !== false,
    portraitLayoutMode: typeof raw.portraitLayoutMode === 'number'
      ? sanitizeLayoutMode(raw.portraitLayoutMode, def.portraitLayoutMode)
      : def.portraitLayoutMode,
    landscapeLayoutMode: typeof raw.landscapeLayoutMode === 'number'
      ? sanitizeLayoutMode(raw.landscapeLayoutMode, def.landscapeLayoutMode)
      : def.landscapeLayoutMode,
    swapScreen: raw.swapScreen === true,
    virtualPadOpacity: typeof raw.virtualPadOpacity === 'number'
      ? clampOpacity(raw.virtualPadOpacity)
      : def.virtualPadOpacity,
    hapticFeedbackEnabled: raw.hapticFeedbackEnabled !== false,
    autoHidePadOnGamepad: raw.autoHidePadOnGamepad !== false,
    switchProFixEnabled: raw.switchProFixEnabled !== false,
    hasCustomGamepadMapping: raw.hasCustomGamepadMapping === true,
    gamepadBindings: bindings,
  };
}

export class ControlPreferencesStore {
  private static instance: ControlPreferencesStore | null = null;
  private prefs: preferences.Preferences | null = null;
  private config: ControlPreferences = createDefaultPreferences();
  private initialized: boolean = false;

  static getInstance(): ControlPreferencesStore {
    if (ControlPreferencesStore.instance === null) {
      ControlPreferencesStore.instance = new ControlPreferencesStore();
    }
    return ControlPreferencesStore.instance;
  }

  async init(context: common.Context): Promise<ControlPreferences> {
    if (this.initialized && this.prefs !== null) {
      return this.getSnapshot();
    }
    try {
      this.prefs = await preferences.getPreferences(context, PREFS_NAME);
      const rawJson: string = this.prefs.getSync(KEY_CONFIG_JSON, '') as string;
      if (rawJson.length > 0) {
        const parsed: Partial<ControlPreferences> = JSON.parse(rawJson) as Partial<ControlPreferences>;
        this.config = sanitizePreferences(parsed);
      } else {
        this.config = createDefaultPreferences();
      }
      this.initialized = true;
      this.replaySwitchProFixToNative();
      hilog.info(DOMAIN, TAG,
        'Loaded control prefs: portrait=%{public}d landscape=%{public}d swap=%{public}s opacity=%{public}.2f customPad=%{public}s (%{public}d)',
        this.config.portraitLayoutMode,
        this.config.landscapeLayoutMode,
        String(this.config.swapScreen),
        this.config.virtualPadOpacity,
        String(this.config.hasCustomGamepadMapping),
        this.config.gamepadBindings.length);
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'Failed to init ControlPreferencesStore: %{public}s', JSON.stringify(err));
      this.config = createDefaultPreferences();
    }
    return this.getSnapshot();
  }

  getSnapshot(): ControlPreferences {
    return {
      regionValue: this.config.regionValue,
      applyRegionFreePatch: this.config.applyRegionFreePatch,
      graphicsBackend: this.config.graphicsBackend,
      resolutionFactor: this.config.resolutionFactor,
      frameLimitEnabled: this.config.frameLimitEnabled,
      spirvShaderGen: this.config.spirvShaderGen,
      disableSpirvOptimizer: this.config.disableSpirvOptimizer,
      useDiskShaderCache: this.config.useDiskShaderCache,
      asyncShaderCompilation: this.config.asyncShaderCompilation,
      showFpsOverlay: this.config.showFpsOverlay,
      audioEnabled: this.config.audioEnabled,
      portraitLayoutMode: this.config.portraitLayoutMode,
      landscapeLayoutMode: this.config.landscapeLayoutMode,
      swapScreen: this.config.swapScreen,
      virtualPadOpacity: this.config.virtualPadOpacity,
      hapticFeedbackEnabled: this.config.hapticFeedbackEnabled,
      autoHidePadOnGamepad: this.config.autoHidePadOnGamepad,
      switchProFixEnabled: this.config.switchProFixEnabled,
      hasCustomGamepadMapping: this.config.hasCustomGamepadMapping,
      gamepadBindings: cloneBindings(this.config.gamepadBindings),
    };
  }

  private async persist(): Promise<void> {
    if (this.prefs === null) {
      return;
    }
    try {
      this.prefs.putSync(KEY_CONFIG_JSON, JSON.stringify(this.config));
      await this.prefs.flush();
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'Failed to persist control preferences: %{public}s', JSON.stringify(err));
    }
  }

  async setRegionValue(region: number): Promise<ControlPreferences> {
    this.config.regionValue = sanitizeRegionValue(region);
    await this.persist();
    return this.getSnapshot();
  }

  async setApplyRegionFreePatch(enabled: boolean): Promise<ControlPreferences> {
    this.config.applyRegionFreePatch = enabled;
    await this.persist();
    return this.getSnapshot();
  }

  async setGraphicsBackend(backend: number): Promise<ControlPreferences> {
    this.config.graphicsBackend = sanitizeGraphicsBackend(backend);
    await this.persist();
    return this.getSnapshot();
  }

  async setResolutionFactor(factor: number): Promise<ControlPreferences> {
    this.config.resolutionFactor = sanitizeResolutionFactor(factor);
    await this.persist();
    return this.getSnapshot();
  }

  async setFrameLimitEnabled(enabled: boolean): Promise<ControlPreferences> {
    this.config.frameLimitEnabled = enabled;
    await this.persist();
    return this.getSnapshot();
  }

  async setSpirvShaderGen(enabled: boolean): Promise<ControlPreferences> {
    this.config.spirvShaderGen = enabled;
    await this.persist();
    return this.getSnapshot();
  }

  async setDisableSpirvOptimizer(enabled: boolean): Promise<ControlPreferences> {
    this.config.disableSpirvOptimizer = enabled;
    await this.persist();
    return this.getSnapshot();
  }

  async setUseDiskShaderCache(enabled: boolean): Promise<ControlPreferences> {
    this.config.useDiskShaderCache = enabled;
    await this.persist();
    return this.getSnapshot();
  }

  async setAudioEnabled(enabled: boolean): Promise<ControlPreferences> {
    this.config.audioEnabled = enabled;
    await this.persist();
    return this.getSnapshot();
  }

  async setPortraitLayoutMode(mode: number): Promise<ControlPreferences> {
    this.config.portraitLayoutMode = sanitizeLayoutMode(mode, ScreenLayoutModeValue.AUTO);
    await this.persist();
    return this.getSnapshot();
  }

  async setLandscapeLayoutMode(mode: number): Promise<ControlPreferences> {
    this.config.landscapeLayoutMode = sanitizeLayoutMode(mode, ScreenLayoutModeValue.AUTO);
    await this.persist();
    return this.getSnapshot();
  }

  async setSwapScreen(swap: boolean): Promise<ControlPreferences> {
    this.config.swapScreen = swap;
    await this.persist();
    return this.getSnapshot();
  }

  async setVirtualPadOpacity(opacity: number): Promise<ControlPreferences> {
    this.config.virtualPadOpacity = clampOpacity(opacity);
    await this.persist();
    return this.getSnapshot();
  }

  async setHapticFeedbackEnabled(enabled: boolean): Promise<ControlPreferences> {
    this.config.hapticFeedbackEnabled = enabled;
    await this.persist();
    return this.getSnapshot();
  }

  async setAutoHidePadOnGamepad(enabled: boolean): Promise<ControlPreferences> {
    this.config.autoHidePadOnGamepad = enabled;
    await this.persist();
    return this.getSnapshot();
  }

  async setSwitchProFixEnabled(enabled: boolean): Promise<ControlPreferences> {
    this.config.switchProFixEnabled = enabled;
    this.replaySwitchProFixToNative();
    await this.persist();
    return this.getSnapshot();
  }

  replaySwitchProFixToNative(): void {
    try {
      azaharNapi.setSwitchProFixEnabled(this.config.switchProFixEnabled);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'Failed to sync switchProFixEnabled: %{public}s', JSON.stringify(err));
    }
  }

  async setShowFpsOverlay(show: boolean): Promise<ControlPreferences> {
    this.config.showFpsOverlay = show;
    await this.persist();
    return this.getSnapshot();
  }

  async setAsyncShaderCompilation(enabled: boolean): Promise<ControlPreferences> {
    this.config.asyncShaderCompilation = enabled;
    await this.persist();
    return this.getSnapshot();
  }

  /**
   * Replays the persisted async shader compilation preference to C++. Must run before the
   * emulation session starts, since upstream RasterizerVulkan reads it only at init.
   */
  replayAsyncShaderToNative(): void {
    try {
      azaharNapi.setAsyncShaderCompilation(this.config.asyncShaderCompilation);
      hilog.info(DOMAIN, TAG, 'Replayed asyncShaderCompilation=%{public}s to native',
        String(this.config.asyncShaderCompilation));
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'Failed to replay async shader preference: %{public}s', JSON.stringify(err));
    }
  }

  /**
   * Replays all persisted core settings (graphics backend, resolution factor, frame limiter,
   * async shaders, audio mute, and custom gamepad bindings) to C++ before starting a session.
   */
  replayAllCorePreferencesToNative(applyBackend: boolean = true): void {
    try {
      azaharNapi.setRegionValue(this.config.regionValue);
      azaharNapi.setApplyRegionFreePatch(this.config.applyRegionFreePatch);
      if (applyBackend) {
        azaharNapi.setGraphicsBackend(this.config.graphicsBackend);
      }
      azaharNapi.setResolutionFactor(this.config.resolutionFactor);
      azaharNapi.setFrameLimitEnabled(this.config.frameLimitEnabled);
      azaharNapi.setSpirvShaderGen(this.config.spirvShaderGen);
      azaharNapi.setDisableSpirvOptimizer(this.config.disableSpirvOptimizer);
      azaharNapi.setUseDiskShaderCache(this.config.useDiskShaderCache);
      azaharNapi.setAsyncShaderCompilation(this.config.asyncShaderCompilation);
      azaharNapi.setAudioMuted(!this.config.audioEnabled);
      hilog.info(DOMAIN, TAG,
        'Replayed core prefs: region=%{public}d regionFree=%{public}s backend=%{public}d res=%{public}dx frameLimit=%{public}s asyncShader=%{public}s audio=%{public}s',
        this.config.regionValue,
        String(this.config.applyRegionFreePatch),
        this.config.graphicsBackend,
        this.config.resolutionFactor,
        String(this.config.frameLimitEnabled),
        String(this.config.asyncShaderCompilation),
        String(this.config.audioEnabled));
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'Failed to replay core preferences: %{public}s', JSON.stringify(err));
    }
    this.replaySwitchProFixToNative();
    this.replayGamepadMappingToNative();
  }

  async saveGamepadBindings(bindings: GamepadButtonBinding[]): Promise<ControlPreferences> {
    const clean: SavedGamepadBinding[] = [];
    for (let i: number = 0; i < bindings.length; i++) {
      const b: GamepadButtonBinding = bindings[i];
      if (Number.isInteger(b.keyCode) && b.keyCode > 0 && isValidButton3DS(b.button)) {
        clean.push({ keyCode: b.keyCode, button: b.button });
      }
    }
    this.config.hasCustomGamepadMapping = true;
    this.config.gamepadBindings = clean;
    await this.persist();
    return this.getSnapshot();
  }

  async clearCustomGamepadBindings(): Promise<ControlPreferences> {
    this.config.hasCustomGamepadMapping = false;
    this.config.gamepadBindings = [];
    await this.persist();
    return this.getSnapshot();
  }

  /**
   * Replays persisted custom physical gamepad button bindings to the C++ OhosGamepad layer.
   */
  replayGamepadMappingToNative(): void {
    try {
      if (!this.config.hasCustomGamepadMapping) {
        return;
      }
      // Clear any native bindings that are no longer in the saved custom map
      const currentNative: GamepadButtonBinding[] = azaharNapi.getGamepadButtonMapping();
      const savedKeySet: Set<number> = new Set<number>();
      for (let i: number = 0; i < this.config.gamepadBindings.length; i++) {
        savedKeySet.add(this.config.gamepadBindings[i].keyCode);
      }
      for (let i: number = 0; i < currentNative.length; i++) {
        if (!savedKeySet.has(currentNative[i].keyCode)) {
          azaharNapi.setGamepadButtonMapping(currentNative[i].keyCode, -1);
        }
      }
      for (let i: number = 0; i < this.config.gamepadBindings.length; i++) {
        const item: SavedGamepadBinding = this.config.gamepadBindings[i];
        azaharNapi.setGamepadButtonMapping(item.keyCode, item.button);
      }
      hilog.info(DOMAIN, TAG, 'Replayed %{public}d custom gamepad bindings to native',
        this.config.gamepadBindings.length);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'Failed to replay gamepad mapping: %{public}s', JSON.stringify(err));
    }
  }
}
