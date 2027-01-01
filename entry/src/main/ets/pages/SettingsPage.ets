// Copyright 2026 Azahar for HarmonyOS NEXT Project
// SPDX-License-Identifier: GPL-3.0-or-later

import { bundleManager, common } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import azaharNapi from 'libentry.so';
import {
  ControlPreferences,
  ControlPreferencesStore,
  VIRTUAL_PAD_OPACITY_DEFAULT,
  VIRTUAL_PAD_OPACITY_MAX,
  VIRTUAL_PAD_OPACITY_MIN
} from '../store/ControlPreferencesStore';
import { GameEntry, GameLibraryStore } from '../store/GameLibraryStore';
import {
  APP_STORAGE_IS_PUBLIC_STORAGE,
  APP_STORAGE_PUBLIC_ERROR_HINT
} from '../store/StoragePreferencesStore';
import {
  APP_STORAGE_IS_DARK,
  APP_STORAGE_THEME_ID,
  getM3Palette,
  getThemeLabel,
  M3Palette,
  THEME_OPTIONS,
  ThemeColorId,
  ThemeOptionMeta,
  ThemeStore
} from '../store/ThemeStore';
import {
  GraphicsBackendValue,
  ResolutionFactorValue,
  ScreenLayoutModeValue,
  isAsyncShaderEffective
} from '../utils/NativeContract';
import {
  DEFAULT_SYSTEM_COUNTRY_CODE,
  DEFAULT_SYSTEM_LANGUAGE_CODE,
  EmulatedRegionValue,
  SYSTEM_LANGUAGE_OPTIONS,
  SYSTEM_REGION_OPTIONS,
  SystemOptionItem,
  filterSystemCountries,
  getSystemCountryLabel,
  getSystemLanguageLabel,
  getSystemRegionLabel
} from '../utils/SystemConfigCatalog';
import { formatFileSize } from '../utils/RomFormatUtil';
import { tryRevokeReadPermission } from '../utils/RomManager';
import {
  clearIconCacheDirectory,
  ExportSavesResult,
  exportSavesAsZip,
  inspectSaveDirectories,
  SaveDirStat,
  SaveOverview
} from '../utils/SaveBackupUtil';
import {
  ensurePublicDownloadDirectory,
  EnsurePublicDirResult,
  PUBLIC_DISPLAY_ROOT,
  SANDBOX_DISPLAY_ROOT
} from '../utils/UserDataDirManager';

const DOMAIN = 0xD001;
const TAG = 'AzaharSettingsUI';

type SettingsDialogType = '' | 'region' | 'country' | 'language' | 'backend' | 'resolution' | 'layout' | 'theme';

interface RadioOption {
  key: string;
  label: string;
  swatchHex?: string;
}

interface SectionHeaderParams {
  title: string;
  subtitle: string;
}

interface ValueRowParams {
  title: string;
  description: string;
  valueText: string;
  onTap: () => void;
  isDanger: boolean;
  busy: boolean;
}

interface SwitchRowParams {
  title: string;
  description: string;
  isOn: boolean;
  onChange: (checked: boolean) => void;
}

@Entry
@Component
struct SettingsPage {
  @State regionValue: number = EmulatedRegionValue.AUTO_SELECT;
  @State applyRegionFreePatch: boolean = true;
  @State systemCountryCode: number = DEFAULT_SYSTEM_COUNTRY_CODE;
  @State systemLanguage: number = DEFAULT_SYSTEM_LANGUAGE_CODE;
  @State countrySearchQuery: string = '';

  @State graphicsBackend: number = GraphicsBackendValue.VULKAN;
  @State resolutionFactor: number = ResolutionFactorValue.NATIVE_1X;
  @State frameLimitEnabled: boolean = true;
  @State spirvShaderGen: boolean = true;
  @State disableSpirvOptimizer: boolean = true;
  @State useDiskShaderCache: boolean = true;
  @State asyncShaderCompilation: boolean = false;
  @State showFpsOverlay: boolean = true;

  @State audioEnabled: boolean = true;

  @State defaultLayoutMode: number = ScreenLayoutModeValue.AUTO;
  @State virtualPadOpacity: number = VIRTUAL_PAD_OPACITY_DEFAULT;
  @State hapticFeedbackEnabled: boolean = true;
  @State autoHidePadOnGamepad: boolean = true;
  @State switchProFixEnabled: boolean = true;

  @State saveOverview: SaveOverview = {
    userDir: '',
    isPublicStorage: false,
    displayRoot: SANDBOX_DISPLAY_ROOT,
    items: [],
    totalFileCount: 0,
    totalBytes: 0,
  };
  @State isSwitchingStorage: boolean = false;
  @State isExporting: boolean = false;
  @State isClearingLibrary: boolean = false;
  @State libraryEntryCount: number = 0;
  @State appVersionLabel: string = 'v1.0.2';
  @State activeDialog: SettingsDialogType = '';

  @State topAvoidVp: number = 0;
  @State bottomAvoidVp: number = 0;

  @StorageProp(APP_STORAGE_THEME_ID) themeId: string = 'blue';
  @StorageProp(APP_STORAGE_IS_DARK) isDark: boolean = false;
  @StorageProp(APP_STORAGE_IS_PUBLIC_STORAGE) isPublicStorage: boolean = false;
  @StorageProp(APP_STORAGE_PUBLIC_ERROR_HINT) publicStorageErrorHint: string = '';

  private mainWindow: window.Window | null = null;
  private isDisappeared: boolean = false;
  private avoidAreaHandler: ((options: window.AvoidAreaOptions) => void) | null = null;
  private readonly controlStore: ControlPreferencesStore = ControlPreferencesStore.getInstance();
  private readonly libraryStore: GameLibraryStore = GameLibraryStore.getInstance();
  private readonly themeStore: ThemeStore = ThemeStore.getInstance();

  private p(): M3Palette {
    return getM3Palette(this.themeId, this.isDark);
  }

  aboutToAppear(): void {
    this.setupAvoidArea();
    this.loadAppVersion();
    this.loadSettingsAndStats();
  }

  onPageShow(): void {
    this.syncFromStores();
    this.refreshSaveOverview();
  }

  aboutToDisappear(): void {
    this.isDisappeared = true;
    if (this.mainWindow !== null && this.avoidAreaHandler !== null) {
      try {
        this.mainWindow.off('avoidAreaChange', this.avoidAreaHandler);
      } catch {
        // Ignore listener cleanup errors
      }
      this.avoidAreaHandler = null;
    }
  }

  onBackPress(): boolean {
    if (this.activeDialog.length > 0) {
      this.closeDialog();
      return true;
    }
    return false;
  }

  private closeDialog(): void {
    this.activeDialog = '';
    this.countrySearchQuery = '';
  }

  private getAbilityContext(): common.UIAbilityContext | null {
    try {
      return this.getUIContext().getHostContext() as common.UIAbilityContext;
    } catch {
      return null;
    }
  }

  private getCacheDir(): string {
    const stored: string | undefined = AppStorage.get<string>('azahar_cache_dir');
    if (stored !== undefined && stored.length > 0) {
      return stored;
    }
    const ctx: common.UIAbilityContext | null = this.getAbilityContext();
    return ctx !== null ? ctx.cacheDir : '';
  }

  private setupAvoidArea(): void {
    const ctx: common.UIAbilityContext | null = this.getAbilityContext();
    if (ctx === null) {
      return;
    }
    window.getLastWindow(ctx).then((win: window.Window) => {
      if (this.isDisappeared) {
        return;
      }
      this.mainWindow = win;
      this.updateAvoidInsets(win);
      this.avoidAreaHandler = (options: window.AvoidAreaOptions) => {
        if (this.isDisappeared) {
          return;
        }
        if (options.type === window.AvoidAreaType.TYPE_SYSTEM ||
          options.type === window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR) {
          this.updateAvoidInsets(win);
        }
      };
      win.on('avoidAreaChange', this.avoidAreaHandler);
    }).catch((err: Object) => {
      hilog.warn(DOMAIN, TAG, 'Failed to acquire main window: %{public}s', JSON.stringify(err));
    });
  }

  private updateAvoidInsets(win: window.Window): void {
    try {
      const uiCtx = this.getUIContext();
      const sysArea: window.AvoidArea = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
      const navArea: window.AvoidArea = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR);
      const topPx: number = sysArea.topRect.height;
      const bottomPx: number = Math.max(sysArea.bottomRect.height, navArea.bottomRect.height);
      this.topAvoidVp = uiCtx.px2vp(topPx);
      this.bottomAvoidVp = uiCtx.px2vp(bottomPx);
    } catch {
      this.topAvoidVp = 0;
      this.bottomAvoidVp = 0;
    }
  }

  private loadAppVersion(): void {
    try {
      const info: bundleManager.BundleInfo =
        bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      if (info.versionName !== undefined && info.versionName.length > 0) {
        this.appVersionLabel = `v${info.versionName}`;
      }
    } catch {
      this.appVersionLabel = 'v1.0.2';
    }
  }

  private async loadSettingsAndStats(): Promise<void> {
    const ctx: common.UIAbilityContext | null = this.getAbilityContext();
    if (ctx !== null) {
      await Promise.all([
        this.controlStore.init(ctx),
        this.libraryStore.init(ctx),
        this.themeStore.init(ctx),
      ]);
    }
    this.syncFromStores();
    this.refreshSaveOverview();
  }

  private syncFromStores(): void {
    const prefs: ControlPreferences = this.controlStore.getSnapshot();
    this.regionValue = prefs.regionValue;
    this.applyRegionFreePatch = prefs.applyRegionFreePatch;
    this.graphicsBackend = prefs.graphicsBackend;
    this.resolutionFactor = prefs.resolutionFactor;
    this.frameLimitEnabled = prefs.frameLimitEnabled;
    this.spirvShaderGen = prefs.spirvShaderGen;
    this.disableSpirvOptimizer = prefs.disableSpirvOptimizer;
    this.useDiskShaderCache = prefs.useDiskShaderCache;
    this.asyncShaderCompilation = prefs.asyncShaderCompilation;
    this.showFpsOverlay = prefs.showFpsOverlay;
    this.audioEnabled = prefs.audioEnabled;
    this.defaultLayoutMode = prefs.portraitLayoutMode === prefs.landscapeLayoutMode
      ? prefs.portraitLayoutMode
      : prefs.landscapeLayoutMode;
    this.virtualPadOpacity = prefs.virtualPadOpacity;
    this.hapticFeedbackEnabled = prefs.hapticFeedbackEnabled;
    this.autoHidePadOnGamepad = prefs.autoHidePadOnGamepad;
    this.switchProFixEnabled = prefs.switchProFixEnabled;
    this.libraryEntryCount = this.libraryStore.getEntriesSnapshot().length;
    this.refreshSystemConfigFromNative();
  }

  private refreshSystemConfigFromNative(): void {
    try {
      this.systemCountryCode = azaharNapi.getSystemCountryCode();
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'getSystemCountryCode failed: %{public}s', JSON.stringify(err));
    }
    try {
      this.systemLanguage = azaharNapi.getSystemLanguage();
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'getSystemLanguage failed: %{public}s', JSON.stringify(err));
    }
  }

  private checkCountryCompatibility(region: number): void {
    try {
      const flags: number = azaharNapi.getCountryCompatibility(region);
      if (flags === 0) {
        return;
      }
      let message: string = '';
      if ((flags & 1) !== 0) {
        message += `当前所选国家/地区（${getSystemCountryLabel(this.systemCountryCode)}）与模拟区域（${getSystemRegionLabel(region)}）不匹配，部分游戏可能会拒绝运行或出现地区异常。`;
      }
      if ((flags & 2) !== 0) {
        if (message.length > 0) {
          message += '\n\n';
        }
        message += '当前所选国家/地区与关联的 3DS 系统信息（SecureInfo_A）区域不匹配。';
      }
      if (message.length > 0) {
        this.showInfoDialog('区域不匹配提示', message);
      }
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'getCountryCompatibility failed: %{public}s', JSON.stringify(err));
    }
  }

  private async handleSelectRegion(region: number): Promise<void> {
    this.closeDialog();
    if (this.regionValue === region) {
      return;
    }
    this.regionValue = region;
    try {
      azaharNapi.setRegionValue(region);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'setRegionValue failed: %{public}s', JSON.stringify(err));
    }
    await this.controlStore.setRegionValue(region);
    this.showToast(`已设模拟区域为 ${getSystemRegionLabel(region)}（下次启动生效）`);
    this.checkCountryCompatibility(region);
  }

  private async handleToggleApplyRegionFreePatch(enabled: boolean): Promise<void> {
    if (this.applyRegionFreePatch === enabled) {
      return;
    }
    this.applyRegionFreePatch = enabled;
    try {
      azaharNapi.setApplyRegionFreePatch(enabled);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'setApplyRegionFreePatch failed: %{public}s', JSON.stringify(err));
    }
    await this.controlStore.setApplyRegionFreePatch(enabled);
  }

  private handleSelectCountry(countryCode: number): void {
    this.closeDialog();
    if (this.systemCountryCode === countryCode) {
      return;
    }
    let ok: boolean = false;
    try {
      ok = azaharNapi.setSystemCountryCode(countryCode);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'setSystemCountryCode failed: %{public}s', JSON.stringify(err));
    }
    if (!ok) {
      this.showToast('保存国家/地区失败，请确认游戏已停止后重试');
      this.refreshSystemConfigFromNative();
      return;
    }
    this.systemCountryCode = countryCode;
    this.refreshSaveOverview();
    this.showToast(`已设国家/地区为 ${getSystemCountryLabel(countryCode)}（下次启动生效）`);
    this.checkCountryCompatibility(this.regionValue);
  }

  private handleSelectLanguage(language: number): void {
    this.closeDialog();
    if (this.systemLanguage === language) {
      return;
    }
    let ok: boolean = false;
    try {
      ok = azaharNapi.setSystemLanguage(language);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'setSystemLanguage failed: %{public}s', JSON.stringify(err));
    }
    if (!ok) {
      this.showToast('保存系统语言失败，请确认游戏已停止后重试');
      this.refreshSystemConfigFromNative();
      return;
    }
    this.systemLanguage = language;
    this.refreshSaveOverview();
    this.showToast(`已设系统语言为 ${getSystemLanguageLabel(language)}（下次启动生效）`);
  }

  private refreshSaveOverview(): void {
    this.saveOverview = inspectSaveDirectories();
  }

  private showToast(message: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({
        message: message,
        duration: 2200,
      });
    } catch {
      // Ignore toast failure
    }
  }

  private showInfoDialog(title: string, message: string): void {
    try {
      this.getUIContext().showAlertDialog({
        title: title,
        message: message,
        autoCancel: true,
        alignment: DialogAlignment.Center,
        confirm: {
          value: '知道了',
          fontColor: this.p().primary,
          action: () => {},
        },
      });
    } catch {
      this.showToast(message);
    }
  }

  private navigateBack(): void {
    try {
      this.getUIContext().getRouter().back();
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'Router back failed: %{public}s', JSON.stringify(err));
    }
  }

  private navigateToAbout(): void {
    try {
      this.getUIContext().getRouter().pushUrl({
        url: 'pages/AboutPage',
      }).catch((err: Object) => {
        hilog.error(DOMAIN, TAG, 'Router push AboutPage failed: %{public}s', JSON.stringify(err));
        this.showToast('打开关于页失败');
      });
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'Router exception: %{public}s', JSON.stringify(err));
      this.showToast('打开关于页失败');
    }
  }

  private getBackendDisplayValue(): string {
    return this.graphicsBackend === GraphicsBackendValue.GLES ? 'OpenGL ES 3.2' : 'Vulkan（默认）';
  }

  private getResolutionDisplayValue(): string {
    return this.resolutionFactor === ResolutionFactorValue.HD_2X
      ? '2 倍（800×480）'
      : '原生 1x（400×240，推荐）';
  }

  private getLayoutDisplayValue(): string {
    switch (this.defaultLayoutMode) {
      case ScreenLayoutModeValue.PORTRAIT_STACKED:
        return '竖屏上下排列';
      case ScreenLayoutModeValue.LANDSCAPE_SIDE_BY_SIDE:
        return '横屏左右并排';
      case ScreenLayoutModeValue.LANDSCAPE_SINGLE_SCREEN:
        return '横屏单屏聚焦';
      default:
        return '自动（随屏幕方向自适应）';
    }
  }

  private async handleSelectBackend(backend: number): Promise<void> {
    this.activeDialog = '';
    if (this.graphicsBackend === backend) {
      return;
    }
    this.graphicsBackend = backend;
    try {
      azaharNapi.setGraphicsBackend(backend);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'setGraphicsBackend failed: %{public}s', JSON.stringify(err));
    }
    await this.controlStore.setGraphicsBackend(backend);
    this.showToast(backend === GraphicsBackendValue.GLES
      ? '已切换至 OpenGL ES 3.2（下次启动生效）'
      : '已切换至 Vulkan（下次启动生效）');
  }

  private async handleSelectResolution(factor: number): Promise<void> {
    this.activeDialog = '';
    if (this.resolutionFactor === factor) {
      return;
    }
    this.resolutionFactor = factor;
    try {
      azaharNapi.setResolutionFactor(factor);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'setResolutionFactor failed: %{public}s', JSON.stringify(err));
    }
    await this.controlStore.setResolutionFactor(factor);
    this.showToast(factor === ResolutionFactorValue.HD_2X
      ? '已设为 2 倍（800×480，下次启动生效）'
      : '已设为 1x 原生（下次启动生效）');
  }

  private async handleToggleFrameLimit(enabled: boolean): Promise<void> {
    if (this.frameLimitEnabled === enabled) {
      return;
    }
    this.frameLimitEnabled = enabled;
    try {
      azaharNapi.setFrameLimitEnabled(enabled);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'setFrameLimitEnabled failed: %{public}s', JSON.stringify(err));
    }
    await this.controlStore.setFrameLimitEnabled(enabled);
  }

  private async handleToggleSpirvShaderGen(enabled: boolean): Promise<void> {
    if (this.spirvShaderGen === enabled) {
      return;
    }
    this.spirvShaderGen = enabled;
    try {
      azaharNapi.setSpirvShaderGen(enabled);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'setSpirvShaderGen failed: %{public}s', JSON.stringify(err));
    }
    await this.controlStore.setSpirvShaderGen(enabled);
  }

  private async handleToggleDisableSpirvOptimizer(enabled: boolean): Promise<void> {
    if (this.disableSpirvOptimizer === enabled) {
      return;
    }
    this.disableSpirvOptimizer = enabled;
    try {
      azaharNapi.setDisableSpirvOptimizer(enabled);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'setDisableSpirvOptimizer failed: %{public}s', JSON.stringify(err));
    }
    await this.controlStore.setDisableSpirvOptimizer(enabled);
  }

  private async handleToggleUseDiskShaderCache(enabled: boolean): Promise<void> {
    if (this.useDiskShaderCache === enabled) {
      return;
    }
    this.useDiskShaderCache = enabled;
    try {
      azaharNapi.setUseDiskShaderCache(enabled);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'setUseDiskShaderCache failed: %{public}s', JSON.stringify(err));
    }
    await this.controlStore.setUseDiskShaderCache(enabled);
  }

  private async handleToggleAsyncShader(enabled: boolean): Promise<void> {
    if (this.asyncShaderCompilation === enabled) {
      return;
    }
    this.asyncShaderCompilation = enabled;
    try {
      azaharNapi.setAsyncShaderCompilation(enabled);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'setAsyncShaderCompilation failed: %{public}s', JSON.stringify(err));
    }
    await this.controlStore.setAsyncShaderCompilation(enabled);
    if (!isAsyncShaderEffective(this.graphicsBackend)) {
      this.showToast('已保存，该开关仅对 Vulkan 后端生效');
    }
  }

  private async handleToggleShowFps(enabled: boolean): Promise<void> {
    if (this.showFpsOverlay === enabled) {
      return;
    }
    this.showFpsOverlay = enabled;
    await this.controlStore.setShowFpsOverlay(enabled);
  }

  private async handleToggleAudio(enabled: boolean): Promise<void> {
    if (this.audioEnabled === enabled) {
      return;
    }
    this.audioEnabled = enabled;
    try {
      azaharNapi.setAudioMuted(!enabled);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'setAudioMuted failed: %{public}s', JSON.stringify(err));
    }
    await this.controlStore.setAudioEnabled(enabled);
  }

  private async handleSelectDefaultLayout(mode: number): Promise<void> {
    this.activeDialog = '';
    if (this.defaultLayoutMode === mode) {
      return;
    }
    this.defaultLayoutMode = mode;
    await this.controlStore.setPortraitLayoutMode(mode);
    await this.controlStore.setLandscapeLayoutMode(mode);
  }

  private handleChangePadOpacity(value: number): void {
    const clamped: number = Math.max(VIRTUAL_PAD_OPACITY_MIN, Math.min(VIRTUAL_PAD_OPACITY_MAX, value));
    this.virtualPadOpacity = clamped;
    this.controlStore.setVirtualPadOpacity(clamped).catch(() => {});
  }

  private async handleToggleHaptic(enabled: boolean): Promise<void> {
    if (this.hapticFeedbackEnabled === enabled) {
      return;
    }
    this.hapticFeedbackEnabled = enabled;
    await this.controlStore.setHapticFeedbackEnabled(enabled);
  }

  private async handleToggleAutoHideGamepad(enabled: boolean): Promise<void> {
    if (this.autoHidePadOnGamepad === enabled) {
      return;
    }
    this.autoHidePadOnGamepad = enabled;
    await this.controlStore.setAutoHidePadOnGamepad(enabled);
  }

  private async handleToggleSwitchProFix(enabled: boolean): Promise<void> {
    if (this.switchProFixEnabled === enabled) {
      return;
    }
    this.switchProFixEnabled = enabled;
    await this.controlStore.setSwitchProFixEnabled(enabled);
  }

  private async handleTapStorageDirectory(): Promise<void> {
    if (this.isSwitchingStorage) {
      return;
    }
    if (this.isPublicStorage) {
      this.showInfoDialog(
        '公共数据存储目录',
        `当前目录：${PUBLIC_DISPLAY_ROOT}\n实际路径：${this.saveOverview.userDir}\n\n可在系统「文件管理 → 浏览 → 我的手机 → Download → 素荣3DS」中直接访问：\n• sdmc/：游戏原生存档与已安装 CIA\n• nand/：系统数据\n• states/：即时存档\n• log/：运行日志（surong_log.txt）\n• cheats/、load/、shaders/、config/\n\n卸载应用不会清除此目录中的存档与日志。`
      );
      return;
    }

    const ctx: common.UIAbilityContext | null = this.getAbilityContext();
    if (ctx === null) {
      return;
    }
    this.isSwitchingStorage = true;
    try {
      const res: EnsurePublicDirResult = await ensurePublicDownloadDirectory(ctx, true);
      this.refreshSystemConfigFromNative();
      this.refreshSaveOverview();
      if (res.ok) {
        this.showToast(`已切换至公共目录：${PUBLIC_DISPLAY_ROOT}`);
      } else if (res.cancelled) {
        this.showToast('已取消切换，继续使用应用沙箱');
      } else {
        this.showInfoDialog('无法启用公共目录', res.message);
      }
    } finally {
      this.isSwitchingStorage = false;
    }
  }

  private async handleExportSaves(): Promise<void> {
    if (this.isExporting) {
      return;
    }
    const ctx: common.UIAbilityContext | null = this.getAbilityContext();
    if (ctx === null) {
      return;
    }
    this.isExporting = true;
    try {
      const result: ExportSavesResult = await exportSavesAsZip(ctx, this.getCacheDir());
      if (result.cancelled) {
        this.showToast('已取消导出');
        return;
      }
      if (result.empty) {
        this.showInfoDialog('暂无可导出存档', result.message);
        return;
      }
      if (result.ok) {
        this.showInfoDialog(
          '导出存档备份成功',
          `已将当前目录内的非空存档打包导出为：\n${result.exportedFileName}（${formatFileSize(result.exportedBytes)}）\n\n可在系统「文件管理」对应目录中查看。原存档保持不变。`
        );
      } else {
        this.showInfoDialog('导出失败', result.message);
      }
    } finally {
      this.isExporting = false;
      this.refreshSaveOverview();
    }
  }

  private confirmClearLibraryIndex(): void {
    if (this.isClearingLibrary) {
      return;
    }
    if (this.libraryEntryCount === 0) {
      this.showToast('本地应用库索引已为空');
      return;
    }
    try {
      this.getUIContext().showAlertDialog({
        title: '清空本地应用库索引',
        message: `将移除全部 ${this.libraryEntryCount} 条应用记录、释放已保存的 URI 访问授权并清理图标缓存。\n\n此操作不会删除设备磁盘上的原 ROM 文件，也不会卸载已安装的 CIA 内容或删除游戏存档。`,
        autoCancel: true,
        alignment: DialogAlignment.Center,
        primaryButton: {
          value: '取消',
          fontColor: this.p().onSurfaceVariant,
          action: () => {},
        },
        secondaryButton: {
          value: '确认清空',
          fontColor: this.p().error,
          action: () => {
            this.executeClearLibraryIndex();
          },
        },
      });
    } catch {
      this.executeClearLibraryIndex();
    }
  }

  private async executeClearLibraryIndex(): Promise<void> {
    if (this.isClearingLibrary) {
      return;
    }
    this.isClearingLibrary = true;
    try {
      const removedEntries: GameEntry[] = await this.libraryStore.clearAllEntries();
      for (let i: number = 0; i < removedEntries.length; i++) {
        const entry: GameEntry = removedEntries[i];
        if (!entry.isSandbox && entry.uriAuthPersisted) {
          await tryRevokeReadPermission(entry.uri, true);
        }
      }
      clearIconCacheDirectory(this.getCacheDir());
      this.libraryEntryCount = 0;
      this.showToast('已清空本地应用库索引');
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'executeClearLibraryIndex failed: %{public}s', JSON.stringify(err));
      this.showToast('清空应用库索引失败');
    } finally {
      this.isClearingLibrary = false;
    }
  }

  private getDialogTitle(): string {
    if (this.activeDialog === 'region') {
      return '模拟区域';
    }
    if (this.activeDialog === 'language') {
      return '系统语言';
    }
    if (this.activeDialog === 'backend') {
      return '图形 API';
    }
    if (this.activeDialog === 'resolution') {
      return '内部分辨率';
    }
    if (this.activeDialog === 'layout') {
      return '默认屏幕布局';
    }
    if (this.activeDialog === 'theme') {
      return '主题配色';
    }
    return '';
  }

  private getDialogOptions(): RadioOption[] {
    if (this.activeDialog === 'region') {
      const out: RadioOption[] = [];
      for (let i: number = 0; i < SYSTEM_REGION_OPTIONS.length; i++) {
        const opt: SystemOptionItem = SYSTEM_REGION_OPTIONS[i];
        out.push({ key: String(opt.code), label: opt.label });
      }
      return out;
    }
    if (this.activeDialog === 'language') {
      const out: RadioOption[] = [];
      for (let i: number = 0; i < SYSTEM_LANGUAGE_OPTIONS.length; i++) {
        const opt: SystemOptionItem = SYSTEM_LANGUAGE_OPTIONS[i];
        out.push({ key: String(opt.code), label: opt.label });
      }
      return out;
    }
    if (this.activeDialog === 'backend') {
      return [
        { key: String(GraphicsBackendValue.VULKAN), label: 'Vulkan（默认）' },
        { key: String(GraphicsBackendValue.GLES), label: 'OpenGL ES 3.2' },
      ];
    }
    if (this.activeDialog === 'resolution') {
      return [
        { key: String(ResolutionFactorValue.NATIVE_1X), label: '原生 1x（400×240，推荐）' },
        { key: String(ResolutionFactorValue.HD_2X), label: '2 倍高清（800×480）' },
      ];
    }
    if (this.activeDialog === 'layout') {
      return [
        { key: String(ScreenLayoutModeValue.AUTO), label: '自动（随屏幕方向自适应）' },
        { key: String(ScreenLayoutModeValue.PORTRAIT_STACKED), label: '竖屏上下排列' },
        { key: String(ScreenLayoutModeValue.LANDSCAPE_SIDE_BY_SIDE), label: '横屏左右并排' },
        { key: String(ScreenLayoutModeValue.LANDSCAPE_SINGLE_SCREEN), label: '横屏单屏聚焦' },
      ];
    }
    if (this.activeDialog === 'theme') {
      const out: RadioOption[] = [];
      for (let i: number = 0; i < THEME_OPTIONS.length; i++) {
        const opt: ThemeOptionMeta = THEME_OPTIONS[i];
        out.push({ key: opt.id, label: opt.label, swatchHex: opt.swatchHex });
      }
      return out;
    }
    return [];
  }

  private getDialogSelectedKey(): string {
    if (this.activeDialog === 'region') {
      return String(this.regionValue);
    }
    if (this.activeDialog === 'language') {
      return String(this.systemLanguage);
    }
    if (this.activeDialog === 'backend') {
      return String(this.graphicsBackend);
    }
    if (this.activeDialog === 'resolution') {
      return String(this.resolutionFactor);
    }
    if (this.activeDialog === 'layout') {
      return String(this.defaultLayoutMode);
    }
    if (this.activeDialog === 'theme') {
      return this.themeId;
    }
    return '';
  }

  private handleDialogSelect(key: string): void {
    if (this.activeDialog === 'region') {
      this.handleSelectRegion(Number(key));
      return;
    }
    if (this.activeDialog === 'language') {
      this.handleSelectLanguage(Number(key));
      return;
    }
    if (this.activeDialog === 'backend') {
      this.handleSelectBackend(Number(key));
      return;
    }
    if (this.activeDialog === 'resolution') {
      this.handleSelectResolution(Number(key));
      return;
    }
    if (this.activeDialog === 'layout') {
      this.handleSelectDefaultLayout(Number(key));
      return;
    }
    if (this.activeDialog === 'theme') {
      this.themeStore.setThemeId(key as ThemeColorId).catch(() => {});
      this.activeDialog = '';
    }
  }

  // --------------------------------------------------------------------------
  // Material 3 Flat Preference Builders (single object-literal param for ArkUI updates)
  // --------------------------------------------------------------------------
  @Builder
  private sectionHeaderBuilder(params: SectionHeaderParams) {
    Column({ space: 2 }) {
      Text(params.title)
        .fontSize(14)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.p().primary)
        .width('100%')

      if (params.subtitle.length > 0) {
        Text(params.subtitle)
          .fontSize(12)
          .fontColor(this.p().onSurfaceVariant)
          .width('100%')
      }
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 18, bottom: 6 })
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  private valueRowBuilder(params: ValueRowParams) {
    Row({ space: 12 }) {
      Column({ space: 4 }) {
        Text(params.title)
          .fontSize(16)
          .fontWeight(FontWeight.Normal)
          .lineHeight(22)
          .fontColor(params.isDanger ? this.p().error : this.p().onSurface)
          .width('100%')

        if (params.description.length > 0) {
          Text(params.description)
            .fontSize(13)
            .lineHeight(18)
            .fontColor(this.p().onSurfaceVariant)
            .width('100%')
        }

        if (params.valueText.length > 0) {
          Text(params.valueText)
            .fontSize(13)
            .fontWeight(FontWeight.Bold)
            .fontColor(params.isDanger ? this.p().error : this.p().onSurface)
            .margin({ top: 2 })
            .width('100%')
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      if (params.busy) {
        LoadingProgress()
          .width(20)
          .height(20)
          .color(this.p().primary)
      }
    }
    .width('100%')
    .constraintSize({ minHeight: 72 })
    .padding({ left: 16, right: 16, top: 12, bottom: 12 })
    .backgroundColor(this.p().surface)
    .stateStyles({
      pressed: {
        .backgroundColor(this.p().surfacePressed)
      },
      normal: {
        .backgroundColor(this.p().surface)
      }
    })
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      if (!params.busy) {
        params.onTap();
      }
    })
  }

  @Builder
  private switchRowBuilder(params: SwitchRowParams) {
    Row({ space: 16 }) {
      Column({ space: 4 }) {
        Text(params.title)
          .fontSize(16)
          .fontWeight(FontWeight.Normal)
          .lineHeight(22)
          .fontColor(this.p().onSurface)
          .width('100%')

        if (params.description.length > 0) {
          Text(params.description)
            .fontSize(13)
            .lineHeight(18)
            .fontColor(this.p().onSurfaceVariant)
            .width('100%')
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      Toggle({ type: ToggleType.Switch, isOn: params.isOn })
        .selectedColor(this.p().primary)
        .accessibilityText(params.title)
        .onChange((checked: boolean) => {
          params.onChange(checked);
        })
    }
    .width('100%')
    .constraintSize({ minHeight: 72 })
    .padding({ left: 16, right: 16, top: 12, bottom: 12 })
    .backgroundColor(this.p().surface)
    .stateStyles({
      pressed: {
        .backgroundColor(this.p().surfacePressed)
      },
      normal: {
        .backgroundColor(this.p().surface)
      }
    })
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      params.onChange(!params.isOn);
    })
  }

  @Builder
  private saveDirRowBuilder(stat: SaveDirStat) {
    Row({ space: 12 }) {
      Column({ space: 2 }) {
        Text(stat.label)
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.p().onSurface)
        Text(stat.description)
          .fontSize(12)
          .fontColor(this.p().onSurfaceVariant)
        Text(stat.displayPath)
          .fontSize(11)
          .fontColor(this.p().outline)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      Column({ space: 2 }) {
        Text(stat.fileCount > 0 ? `${stat.fileCount} 个文件` : '暂无文件')
          .fontSize(12)
          .fontWeight(FontWeight.Bold)
          .fontColor(stat.fileCount > 0 ? this.p().onSurface : this.p().outline)
        Text(stat.fileCount > 0 ? formatFileSize(stat.totalBytes) : '0 B')
          .fontSize(12)
          .fontColor(this.p().onSurfaceVariant)
      }
      .alignItems(HorizontalAlign.End)
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 10, bottom: 10 })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  private countryPickerDialogOverlay() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#80000000')
        .onClick(() => {
          this.closeDialog();
        })

      Column({ space: 8 }) {
        Text('国家/地区')
          .fontSize(20)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.p().onSurface)
          .width('100%')
          .padding({ left: 24, right: 24, top: 22, bottom: 2 })

        Column() {
          Row({ space: 8 }) {
            TextInput({
              text: this.countrySearchQuery,
              placeholder: '搜索国家或地区（如 中国 / 日本 / 美国）',
            })
              .layoutWeight(1)
              .height(40)
              .fontSize(14)
              .fontColor(this.p().onSurface)
              .placeholderColor(this.p().onSurfaceVariant)
              .backgroundColor(Color.Transparent)
              .onChange((val: string) => {
                this.countrySearchQuery = val;
              })

            if (this.countrySearchQuery.length > 0) {
              Button({ type: ButtonType.Circle }) {
                Image($r('app.media.ic_clear'))
                  .width(18)
                  .height(18)
                  .fillColor(this.p().onSurfaceVariant)
              }
              .width(32)
              .height(32)
              .backgroundColor(Color.Transparent)
              .accessibilityText('清除搜索')
              .onClick(() => {
                this.countrySearchQuery = '';
              })
            }
          }
          .width('100%')
          .padding({ left: 14, right: 10 })
          .borderRadius(20)
          .backgroundColor(this.p().surfaceVariant)
          .alignItems(VerticalAlign.Center)
        }
        .width('100%')
        .padding({ left: 20, right: 20 })

        if (filterSystemCountries(this.countrySearchQuery).length === 0) {
          Column() {
            Text('未找到匹配的国家/地区')
              .fontSize(14)
              .fontColor(this.p().onSurfaceVariant)
          }
          .width('100%')
          .height(120)
          .justifyContent(FlexAlign.Center)
          .alignItems(HorizontalAlign.Center)
        } else {
          List() {
            ForEach(filterSystemCountries(this.countrySearchQuery), (opt: SystemOptionItem) => {
              ListItem() {
                Row({ space: 16 }) {
                  Stack({ alignContent: Alignment.Center }) {
                    if (this.systemCountryCode === opt.code) {
                      Stack()
                        .width(10)
                        .height(10)
                        .borderRadius(5)
                        .backgroundColor(this.p().primary)
                    }
                  }
                  .width(20)
                  .height(20)
                  .borderRadius(10)
                  .border({
                    width: 2,
                    color: this.systemCountryCode === opt.code
                      ? this.p().primary
                      : this.p().outline,
                  })

                  Text(opt.label)
                    .fontSize(15)
                    .fontColor(this.p().onSurface)
                    .layoutWeight(1)
                }
                .width('100%')
                .padding({ left: 24, right: 24, top: 13, bottom: 13 })
                .stateStyles({
                  pressed: {
                    .backgroundColor(this.p().surfacePressed)
                  },
                  normal: {
                    .backgroundColor(Color.Transparent)
                  }
                })
                .onClick(() => {
                  this.handleSelectCountry(opt.code);
                })
              }
            }, (opt: SystemOptionItem) => `country_${opt.code}`)
          }
          .width('100%')
          .height(340)
          .scrollBar(BarState.Auto)
          .edgeEffect(EdgeEffect.Spring)
        }

        Row() {
          Blank()
          Button('取消')
            .type(ButtonType.Normal)
            .backgroundColor(Color.Transparent)
            .fontColor(this.p().primary)
            .fontSize(14)
            .fontWeight(FontWeight.Bold)
            .padding({ left: 16, right: 16, top: 10, bottom: 10 })
            .onClick(() => {
              this.closeDialog();
            })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 2, bottom: 14 })
      }
      .width('86%')
      .constraintSize({ maxWidth: 380 })
      .borderRadius(28)
      .backgroundColor(this.p().surfaceContainer)
      .shadow({ radius: 24, color: '#40000000', offsetX: 0, offsetY: 8 })
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private singleChoiceDialogOverlay() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#80000000')
        .onClick(() => {
          this.activeDialog = '';
        })

      Column({ space: 6 }) {
        Text(this.getDialogTitle())
          .fontSize(20)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.p().onSurface)
          .width('100%')
          .padding({ left: 24, right: 24, top: 22, bottom: 10 })

        Scroll() {
          Column() {
            ForEach(this.getDialogOptions(), (opt: RadioOption) => {
              Row({ space: 16 }) {
                Stack({ alignContent: Alignment.Center }) {
                  if (this.getDialogSelectedKey() === opt.key) {
                    Stack()
                      .width(10)
                      .height(10)
                      .borderRadius(5)
                      .backgroundColor(this.p().primary)
                  }
                }
                .width(20)
                .height(20)
                .borderRadius(10)
                .border({
                  width: 2,
                  color: this.getDialogSelectedKey() === opt.key
                    ? this.p().primary
                    : this.p().outline,
                })

                if (opt.swatchHex !== undefined && opt.swatchHex.length > 0) {
                  Stack()
                    .width(20)
                    .height(20)
                    .borderRadius(10)
                    .backgroundColor(opt.swatchHex)
                    .border({ width: 1, color: this.p().outlineVariant })
                }

                Text(opt.label)
                  .fontSize(15)
                  .fontColor(this.p().onSurface)
                  .layoutWeight(1)
              }
              .width('100%')
              .padding({ left: 24, right: 24, top: 13, bottom: 13 })
              .stateStyles({
                pressed: {
                  .backgroundColor(this.p().surfacePressed)
                },
                normal: {
                  .backgroundColor(Color.Transparent)
                }
              })
              .onClick(() => {
                this.handleDialogSelect(opt.key);
              })
            }, (opt: RadioOption) => `${this.activeDialog}_${opt.key}`)
          }
          .width('100%')
        }
        .constraintSize({ maxHeight: 340 })
        .scrollBar(BarState.Auto)

        Row() {
          Blank()
          Button('取消')
            .type(ButtonType.Normal)
            .backgroundColor(Color.Transparent)
            .fontColor(this.p().primary)
            .fontSize(14)
            .fontWeight(FontWeight.Bold)
            .padding({ left: 16, right: 16, top: 10, bottom: 10 })
            .onClick(() => {
              this.activeDialog = '';
            })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 6, bottom: 14 })
      }
      .width('86%')
      .constraintSize({ maxWidth: 360 })
      .borderRadius(28)
      .backgroundColor(this.p().surfaceContainer)
      .shadow({ radius: 24, color: '#40000000', offsetX: 0, offsetY: 8 })
    }
    .width('100%')
    .height('100%')
  }

  build() {
    Stack() {
      Column() {
        // Material 3 Top App Bar (activity_settings.xml MaterialToolbar)
        Row({ space: 12 }) {
          Button({ type: ButtonType.Circle }) {
            Image($r('app.media.ic_back'))
              .width(24)
              .height(24)
              .fillColor(this.p().onSurface)
          }
          .width(42)
          .height(42)
          .backgroundColor(Color.Transparent)
          .accessibilityText('返回')
          .onClick(() => {
            this.navigateBack();
          })

          Text('设置')
            .fontSize(22)
            .fontWeight(FontWeight.Normal)
            .fontColor(this.p().onSurface)

          Blank()
        }
        .width('100%')
        .padding({ left: 8, right: 16, top: this.topAvoidVp + 6, bottom: 8 })
        .alignItems(VerticalAlign.Center)

        Scroll() {
          Column() {
            // 0. System Section (Region, Region-Free Patch, Country, Language)
            this.sectionHeaderBuilder({
              title: '系统',
              subtitle: '写入 3DS 模拟区域与 NAND 系统配置，下次启动游戏后生效',
            })

            this.valueRowBuilder({
              title: '模拟区域',
              description: '模拟 3DS 主机硬件发行区域；默认自动选择，按游戏与语言智能匹配',
              valueText: getSystemRegionLabel(this.regionValue),
              onTap: () => {
                this.activeDialog = 'region';
              },
              isDanger: false,
              busy: false,
            })

            this.switchRowBuilder({
              title: '解除区域锁（应用全区补丁）',
              description: '为已安装应用自动应用全区补丁，解除锁区限制（默认开启，下次启动生效）',
              isOn: this.applyRegionFreePatch,
              onChange: (checked: boolean) => {
                this.handleToggleApplyRegionFreePatch(checked);
              },
            })

            this.valueRowBuilder({
              title: '国家/地区',
              description: '写入 3DS 系统配置存档，影响游戏内地区特性与国旗标识',
              valueText: getSystemCountryLabel(this.systemCountryCode),
              onTap: () => {
                this.countrySearchQuery = '';
                this.activeDialog = 'country';
              },
              isDanger: false,
              busy: false,
            })

            this.valueRowBuilder({
              title: '系统语言',
              description: '决定支持多语言的 3DS 游戏启动后默认显示的语言',
              valueText: getSystemLanguageLabel(this.systemLanguage),
              onTap: () => {
                this.activeDialog = 'language';
              },
              isDanger: false,
              busy: false,
            })

            Divider().color(this.p().outlineVariant).margin({ left: 16, right: 16 })

            // 1. Graphics Section
            this.sectionHeaderBuilder({
              title: '图形与渲染器',
              subtitle: '部分选项需重启或下次启动游戏后生效',
            })

            this.valueRowBuilder({
              title: '图形 API',
              description: '默认使用 Vulkan；如遇个别游戏画面异常可切回 OpenGL ES 3.2',
              valueText: this.getBackendDisplayValue(),
              onTap: () => {
                this.activeDialog = 'backend';
              },
              isDanger: false,
              busy: false,
            })

            this.valueRowBuilder({
              title: '内部分辨率',
              description: '1x 原生优先保障 FastInterp 帧率与温控；2 倍提升清晰度',
              valueText: this.getResolutionDisplayValue(),
              onTap: () => {
                this.activeDialog = 'resolution';
              },
              isDanger: false,
              busy: false,
            })

            this.switchRowBuilder({
              title: '运行速度限制',
              description: '启用后将模拟速度限制在 100% 原始节奏，有效控制发热与功耗',
              isOn: this.frameLimitEnabled,
              onChange: (checked: boolean) => {
                this.handleToggleFrameLimit(checked);
              },
            })

            this.switchRowBuilder({
              title: '启用 SPIR-V 着色器',
              description: '使用 SPIR-V 而不是 GLSL 模拟 PICA 着色器（下次启动生效）',
              isOn: this.spirvShaderGen,
              onChange: (checked: boolean) => {
                this.handleToggleSpirvShaderGen(checked);
              },
            })

            this.switchRowBuilder({
              title: '禁用 SPIR-V 优化器',
              description: '跳过 SPIR-V 优化阶段以显著减少着色器编译卡顿（下次启动生效）',
              isOn: this.disableSpirvOptimizer,
              onChange: (checked: boolean) => {
                this.handleToggleDisableSpirvOptimizer(checked);
              },
            })

            this.switchRowBuilder({
              title: '磁盘着色器缓存',
              description: '将已编译的着色器缓存到本地磁盘以减少后续卡顿（下次启动生效）',
              isOn: this.useDiskShaderCache,
              onChange: (checked: boolean) => {
                this.handleToggleUseDiskShaderCache(checked);
              },
            })

            this.switchRowBuilder({
              title: '启用异步着色器编译',
              description: isAsyncShaderEffective(this.graphicsBackend)
                ? '在后台编译 Vulkan 着色器以减少首次特效卡顿（重启游戏后生效）'
                : '仅对 Vulkan 生效（当前 OpenGL ES 3.2 下自动关闭）',
              isOn: this.asyncShaderCompilation,
              onChange: (checked: boolean) => {
                this.handleToggleAsyncShader(checked);
              },
            })

            this.switchRowBuilder({
              title: '显示性能统计浮层',
              description: '在画面右上角轻量显示当前图形后端（VK / GL）与实时 FPS',
              isOn: this.showFpsOverlay,
              onChange: (checked: boolean) => {
                this.handleToggleShowFps(checked);
              },
            })

            Divider().color(this.p().outlineVariant).margin({ left: 16, right: 16 })

            // 2. Audio Section
            this.sectionHeaderBuilder({ title: '音频', subtitle: '' })

            this.switchRowBuilder({
              title: '启用音频输出',
              description: '通过鸿蒙 OHAudio 低延迟输出游戏音频，与游戏内静音开关实时同步',
              isOn: this.audioEnabled,
              onChange: (checked: boolean) => {
                this.handleToggleAudio(checked);
              },
            })

            Divider().color(this.p().outlineVariant).margin({ left: 16, right: 16 })

            // 3. Controls & Layout Section
            this.sectionHeaderBuilder({ title: '操控与布局', subtitle: '' })

            this.valueRowBuilder({
              title: '默认双屏布局',
              description: '与游戏内侧边抽屉菜单共享，进入模拟页后自动应用',
              valueText: this.getLayoutDisplayValue(),
              onTap: () => {
                this.activeDialog = 'layout';
              },
              isDanger: false,
              busy: false,
            })

            // Virtual Pad Opacity Slider (flat Material 3 item)
            Column({ space: 6 }) {
              Row() {
                Text('虚拟按键不透明度')
                  .fontSize(16)
                  .fontColor(this.p().onSurface)
                Blank()
                Text(`${Math.round(this.virtualPadOpacity * 100)}%`)
                  .fontSize(13)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(this.p().primary)
              }
              .width('100%')

              Slider({
                value: Math.round(this.virtualPadOpacity * 100),
                min: Math.round(VIRTUAL_PAD_OPACITY_MIN * 100),
                max: Math.round(VIRTUAL_PAD_OPACITY_MAX * 100),
                step: 5,
                style: SliderStyle.OutSet,
              })
                .blockColor(this.p().primary)
                .selectedColor(this.p().primary)
                .trackColor(this.p().surfaceVariant)
                .onChange((val: number) => {
                  this.handleChangePadOpacity(val / 100);
                })
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: 12, bottom: 10 })

            this.switchRowBuilder({
              title: '触感反馈',
              description: '按下虚拟按键时提供轻量震动反馈',
              isOn: this.hapticFeedbackEnabled,
              onChange: (checked: boolean) => {
                this.handleToggleHaptic(checked);
              },
            })

            this.switchRowBuilder({
              title: '连接物理手柄自动隐藏虚拟按键',
              description: '检测到蓝牙或 USB 手柄输入时自动隐藏屏幕按键浮层',
              isOn: this.autoHidePadOnGamepad,
              onChange: (checked: boolean) => {
                this.handleToggleAutoHideGamepad(checked);
              },
            })

            this.switchRowBuilder({
              title: '修复华为 Switch Pro 手柄默认映射',
              description: '默认开启，自动修正当前系统下 Switch Pro 手柄的默认键位错位；因右肩键 R 与 Home 键存在按键冲突，截图键将映射为 Home 键。若后续华为修复此 bug，可关闭该设置',
              isOn: this.switchProFixEnabled,
              onChange: (checked: boolean) => {
                this.handleToggleSwitchProFix(checked);
              },
            })

            Divider().color(this.p().outlineVariant).margin({ left: 16, right: 16 })

            // 4. Appearance Theme Section
            this.sectionHeaderBuilder({ title: '主题', subtitle: '' })

            this.valueRowBuilder({
              title: '主题配色',
              description: '选择界面主题配色，浅色与深色模式自动跟随系统',
              valueText: getThemeLabel(this.themeId),
              onTap: () => {
                this.activeDialog = 'theme';
              },
              isDanger: false,
              busy: false,
            })

            Divider().color(this.p().outlineVariant).margin({ left: 16, right: 16 })

            // 5. Data Management Section
            this.sectionHeaderBuilder({
              title: '数据管理',
              subtitle: this.saveOverview.totalFileCount > 0
                ? `${this.saveOverview.displayRoot} · 共 ${this.saveOverview.totalFileCount} 个文件（${formatFileSize(this.saveOverview.totalBytes)}）`
                : `${this.saveOverview.displayRoot} · 当前目录为空`,
            })

            this.valueRowBuilder({
              title: this.isSwitchingStorage ? '正在启用公共目录...' : '数据存储目录',
              description: this.isPublicStorage
                ? '已在系统「文件管理」公开，可直接导入/导出存档、即时存档与日志；卸载应用会保留目录数据'
                : (this.publicStorageErrorHint.length > 0
                  ? `${this.publicStorageErrorHint} 点此重试启用公共目录。`
                  : `当前处于应用沙箱，点击一键切换至 ${PUBLIC_DISPLAY_ROOT}`),
              valueText: this.isPublicStorage
                ? `${PUBLIC_DISPLAY_ROOT}（公共存储）`
                : `${SANDBOX_DISPLAY_ROOT}（沙箱降级）`,
              onTap: () => {
                this.handleTapStorageDirectory();
              },
              isDanger: false,
              busy: this.isSwitchingStorage,
            })

            ForEach(this.saveOverview.items, (stat: SaveDirStat) => {
              this.saveDirRowBuilder(stat)
            }, (stat: SaveDirStat) => `${stat.key}_${stat.displayPath}_${stat.fileCount}_${stat.totalBytes}`)

            this.valueRowBuilder({
              title: this.isExporting ? '正在打包导出存档...' : '导出存档备份 (.zip)',
              description: '将非空的 sdmc、nand 与 states 目录打包为 .zip 导出，便于整包分享或异机备份，不修改原存档',
              valueText: '',
              onTap: () => {
                this.handleExportSaves();
              },
              isDanger: false,
              busy: this.isExporting,
            })

            this.valueRowBuilder({
              title: this.isClearingLibrary ? '正在清空应用库索引...' : '清空本地应用库索引',
              description: `当前已索引 ${this.libraryEntryCount} 款应用 · 仅清除列表与图标缓存，不删除磁盘原 ROM 文件`,
              valueText: '',
              onTap: () => {
                this.confirmClearLibraryIndex();
              },
              isDanger: true,
              busy: this.isClearingLibrary,
            })

            Divider().color(this.p().outlineVariant).margin({ left: 16, right: 16 })

            // 6. About Section
            this.sectionHeaderBuilder({ title: '关于与合规', subtitle: '' })

            this.valueRowBuilder({
              title: '关于素荣3DS',
              description: '离线单机声明、非官方移植说明、开源许可（GPLv3+）与致谢',
              valueText: this.appVersionLabel,
              onTap: () => {
                this.navigateToAbout();
              },
              isDanger: false,
              busy: false,
            })
          }
          .width('100%')
          .padding({ bottom: this.bottomAvoidVp + 24 })
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Auto)
        .edgeEffect(EdgeEffect.Spring)
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.p().surface)

      if (this.activeDialog === 'country') {
        this.countryPickerDialogOverlay()
      } else if (this.activeDialog.length > 0) {
        this.singleChoiceDialogOverlay()
      }
    }
    .width('100%')
    .height('100%')
  }
}
