// Copyright 2026 Azahar for HarmonyOS NEXT Project
// SPDX-License-Identifier: GPL-3.0-or-later

import { common } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { fileIo as fs } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import azaharNapi from 'libentry.so';
import {
  GameEntry,
  GameLibraryStore,
  LibrarySortMode,
  RemoveEntryResult
} from '../store/GameLibraryStore';
import { ControlPreferencesStore } from '../store/ControlPreferencesStore';
import {
  APP_STORAGE_ACTIVE_USER_DIR,
  APP_STORAGE_NEED_PUBLIC_SETUP
} from '../store/StoragePreferencesStore';
import {
  APP_STORAGE_IS_DARK,
  APP_STORAGE_THEME_ID,
  getM3Palette,
  M3Palette,
  ThemeStore
} from '../store/ThemeStore';
import {
  ensurePublicDownloadDirectory,
  EnsurePublicDirResult,
  waitForStartupPublicRestore
} from '../utils/UserDataDirManager';
import {
  backfillMissingRegions,
  deleteIconCacheFile,
  ImportSummary,
  importRomUris,
  listSandboxTestRoms,
  openRomReadOnlyFd,
  OpenRomFdResult,
  pickRomUris,
  RelinkRomResult,
  relinkRomWithPicker,
  SandboxRomItem,
  tryRevokeReadPermission
} from '../utils/RomManager';
import {
  CiaBatchInspectResult,
  CiaBatchInstallSummary,
  CiaInspectItem,
  CiaInstallProgress,
  CiaItemOutcome,
  cleanupCiaPreviewIcons,
  inspectCiaUris,
  installCiaBatch
} from '../utils/CiaInstaller';
import {
  extractFileNameFromUri,
  formatFileSize,
  isCiaFileName
} from '../utils/RomFormatUtil';
import { LaunchErrorCodeValue } from '../utils/NativeContract';
import { GameCard } from '../components/GameCard';
import { GameAboutSheet } from '../components/GameAboutSheet';
import { CiaInstallSheet, CiaSheetStage } from '../components/CiaInstallSheet';
import { HomeOptionsView } from '../components/HomeOptionsView';

const DOMAIN = 0xD001;
const TAG = 'AzaharLibraryUI';

const TAB_APPLICATIONS: number = 0;
const TAB_SEARCH: number = 1;
const TAB_OPTIONS: number = 2;

export interface EmulationRouteParams {
  gameId: string;
  uri: string;
  fileName: string;
  title: string;
  iconCachePath?: string;
  isSandbox: boolean;
  uriAuthPersisted: boolean;
}

@Entry
@Component
struct Index {
  @State activeTab: number = TAB_APPLICATIONS;
  @State allEntries: GameEntry[] = [];
  @State homeEntries: GameEntry[] = [];
  @State searchResults: GameEntry[] = [];
  @State sandboxRoms: SandboxRomItem[] = [];

  // Search tab state (matching SearchFragment)
  @State searchQuery: string = '';
  @State searchFilterChip: string = ''; // '' | 'recent' | 'added' | 'name'

  @State isLoading: boolean = true;
  @State isRefreshing: boolean = false;
  @State isImporting: boolean = false;
  @State topAvoidVp: number = 0;
  @State bottomAvoidVp: number = 0;
  @State brokenIconIds: string[] = [];

  // Bottom sheets
  @State showSandboxSheet: boolean = false;
  @State showAboutGameSheet: boolean = false;
  @State selectedGame: GameEntry | null = null;
  @State showCiaSheet: boolean = false;
  @State ciaStage: CiaSheetStage = 'inspecting';
  @State ciaInspectResult: CiaBatchInspectResult | null = null;
  @State ciaProgress: CiaInstallProgress | null = null;
  @State ciaSummary: CiaBatchInstallSummary | null = null;
  @State ciaRomNotice: string = '';

  @StorageProp(APP_STORAGE_THEME_ID) themeId: string = 'blue';
  @StorageProp(APP_STORAGE_IS_DARK) isDark: boolean = false;

  private mainWindow: window.Window | null = null;
  private isDisappeared: boolean = false;
  private readonly store: GameLibraryStore = GameLibraryStore.getInstance();
  private readonly themeStore: ThemeStore = ThemeStore.getInstance();
  private avoidAreaHandler: ((options: window.AvoidAreaOptions) => void) | null = null;
  private readonly gamesListScroller: Scroller = new Scroller();
  private lastLaunchClickMs: number = 0;

  private p(): M3Palette {
    return getM3Palette(this.themeId, this.isDark);
  }

  aboutToAppear(): void {
    this.setupAvoidArea();
    this.initializeLibrary();
  }

  aboutToDisappear(): void {
    this.isDisappeared = true;
    this.setKeepScreenOn(false);
    if (this.ciaInspectResult !== null) {
      cleanupCiaPreviewIcons(this.ciaInspectResult.validItems);
    }
    if (this.mainWindow !== null && this.avoidAreaHandler !== null) {
      try {
        this.mainWindow.off('avoidAreaChange', this.avoidAreaHandler);
      } catch {
        // Ignore listener cleanup errors
      }
      this.avoidAreaHandler = null;
    }
  }

  onPageShow(): void {
    if (!this.isLoading) {
      this.allEntries = this.store.getEntriesSnapshot();
      // Drop stale broken-icon IDs (e.g. after clearing library index in SettingsPage)
      if (this.brokenIconIds.length > 0) {
        const validIds: Set<string> = new Set<string>();
        for (let i: number = 0; i < this.allEntries.length; i++) {
          validIds.add(this.allEntries[i].id);
        }
        this.brokenIconIds = this.brokenIconIds.filter((id: string) => validIds.has(id));
      }
      this.rebuildVisibleLists();
      this.refreshSandboxRoms();
    }
  }

  onBackPress(): boolean {
    if (this.showCiaSheet) {
      if (this.ciaStage === 'inspecting' || this.ciaStage === 'installing') {
        this.showToast('CIA 正在安装，请等待完成');
        return true;
      }
      this.closeCiaSheet();
      return true;
    }
    if (this.showAboutGameSheet) {
      this.showAboutGameSheet = false;
      return true;
    }
    if (this.showSandboxSheet) {
      this.showSandboxSheet = false;
      return true;
    }
    if (this.activeTab !== TAB_APPLICATIONS) {
      this.activeTab = TAB_APPLICATIONS;
      return true;
    }
    return false;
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

  private getFilesDir(): string {
    const stored: string | undefined = AppStorage.get<string>('azahar_files_dir');
    if (stored !== undefined && stored.length > 0) {
      return stored;
    }
    const ctx: common.UIAbilityContext | null = this.getAbilityContext();
    return ctx !== null ? ctx.filesDir : '';
  }

  private getActiveUserDir(): string {
    const stored: string | undefined = AppStorage.get<string>(APP_STORAGE_ACTIVE_USER_DIR);
    if (stored !== undefined && stored.length > 0) {
      return stored;
    }
    return this.getFilesDir();
  }

  private setKeepScreenOn(on: boolean): void {
    if (this.mainWindow === null) {
      return;
    }
    try {
      this.mainWindow.setWindowKeepScreenOn(on).catch(() => {});
    } catch {
      // Ignore keepScreenOn failure
    }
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
      try {
        win.setWindowLayoutFullScreen(false).catch(() => {});
        win.setWindowSystemBarEnable(['status', 'navigation']).catch(() => {});
      } catch {
        // Ignore system bar error
      }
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

  private async initializeLibrary(): Promise<void> {
    const ctx: common.UIAbilityContext | null = this.getAbilityContext();
    if (ctx !== null) {
      await Promise.all([
        this.store.init(ctx),
        ControlPreferencesStore.getInstance().init(ctx),
        this.themeStore.init(ctx),
        waitForStartupPublicRestore(),
      ]);
      this.allEntries = this.store.getEntriesSnapshot();
      this.rebuildVisibleLists();
    }
    this.refreshSandboxRoms();
    this.isLoading = false;

    // One-step automatic setup of public Download/素荣 directory (DocumentPickerMode.DOWNLOAD)
    // when not yet mounted; gracefully stays in sandbox if declined or unsupported.
    if (ctx !== null && !this.isDisappeared && AppStorage.get<boolean>(APP_STORAGE_NEED_PUBLIC_SETUP) === true) {
      ensurePublicDownloadDirectory(ctx, false).then((res: EnsurePublicDirResult) => {
        if (!this.isDisappeared && res.ok) {
          hilog.info(DOMAIN, TAG, 'Auto-mounted public Download directory: %{public}s', res.userDir);
        }
      }).catch(() => {});
    }

    // Silently backfill regions / publisher metadata for entries imported before v1.0.11
    if (this.allEntries.length > 0) {
      backfillMissingRegions(this.allEntries).then((updated: GameEntry[]) => {
        this.allEntries = updated;
        this.rebuildVisibleLists();
      }).catch(() => {});
    }
  }

  private refreshSandboxRoms(): void {
    try {
      this.sandboxRoms = listSandboxTestRoms();
    } catch {
      this.sandboxRoms = [];
    }
  }

  private rebuildVisibleLists(): void {
    // Applications tab: sorted by recent played then added (default order)
    this.homeEntries = this.store.filterAndSort(this.allEntries, '', 'recent');

    // Search tab: matches Android SearchFragment (empty prompt when query & chip are both unset)
    const trimmedQuery: string = this.searchQuery.trim();
    if (trimmedQuery.length === 0 && this.searchFilterChip.length === 0) {
      this.searchResults = [];
      return;
    }
    let sortMode: LibrarySortMode = 'recent';
    if (this.searchFilterChip === 'name') {
      sortMode = 'name';
    } else if (this.searchFilterChip === 'added') {
      sortMode = 'added';
    }
    let base: GameEntry[] = this.allEntries;
    if (this.searchFilterChip === 'recent') {
      const playedOnly: GameEntry[] = this.allEntries.filter((e: GameEntry) => e.lastPlayedAt > 0);
      base = playedOnly.length > 0 ? playedOnly : this.allEntries;
    }
    this.searchResults = this.store.filterAndSort(base, trimmedQuery, sortMode);
  }

  private handleRefreshLibrary(): void {
    this.isRefreshing = true;
    this.allEntries = this.store.getEntriesSnapshot();
    this.refreshSandboxRoms();
    backfillMissingRegions(this.allEntries).then((updated: GameEntry[]) => {
      this.allEntries = updated;
      this.rebuildVisibleLists();
      this.isRefreshing = false;
    }).catch(() => {
      this.rebuildVisibleLists();
      this.isRefreshing = false;
    });
  }

  private showToast(message: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({
        message: message,
        duration: 2400,
      });
    } catch {
      // Ignore toast failure during page transition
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

  private async handleImportRom(): Promise<void> {
    if (this.isImporting || this.showCiaSheet) {
      return;
    }
    const ctx: common.UIAbilityContext | null = this.getAbilityContext();
    if (ctx === null) {
      return;
    }
    this.isImporting = true;
    try {
      const pickedUris: string[] = await pickRomUris(ctx, true, true);
      if (pickedUris.length === 0) {
        return;
      }

      const romUris: string[] = [];
      const ciaUris: string[] = [];
      for (let i: number = 0; i < pickedUris.length; i++) {
        const uri: string = pickedUris[i];
        const fileName: string = extractFileNameFromUri(uri);
        if (isCiaFileName(fileName)) {
          ciaUris.push(uri);
        } else {
          romUris.push(uri);
        }
      }

      let romNotice: string = '';
      if (romUris.length > 0) {
        const summary: ImportSummary = await importRomUris(romUris, this.getCacheDir());
        this.allEntries = this.store.getEntriesSnapshot();
        this.rebuildVisibleLists();

        const okTotal: number = summary.importedCount + summary.updatedCount;
        if (ciaUris.length === 0) {
          if (summary.failedMessages.length === 0) {
            if (summary.importedCount > 0 && summary.updatedCount > 0) {
              this.showToast(`已添加 ${summary.importedCount} 款、更新 ${summary.updatedCount} 款应用`);
            } else if (summary.importedCount > 0) {
              this.showToast(`已添加 ${summary.importedCount} 款应用`);
            } else {
              this.showToast(`已更新 ${summary.updatedCount} 条应用记录`);
            }
            if (okTotal > 0) {
              this.activeTab = TAB_APPLICATIONS;
            }
          } else {
            const header: string = okTotal > 0 ? `成功处理 ${okTotal} 个文件，以下文件未导入：\n\n` : '';
            const body: string = summary.failedMessages.slice(0, 5).join('\n\n');
            const extra: string = summary.failedMessages.length > 5
              ? `\n\n……另有 ${summary.failedMessages.length - 5} 个文件失败`
              : '';
            this.showInfoDialog(okTotal > 0 ? '部分文件未导入' : '导入失败', header + body + extra);
          }
          return;
        }

        if (okTotal > 0 && summary.failedMessages.length === 0) {
          romNotice = `同时选中的 ${okTotal} 款普通 ROM 已加入应用列表`;
        } else if (okTotal > 0) {
          romNotice = `同时选中的普通 ROM：已导入 ${okTotal} 款，${summary.failedMessages.length} 个未导入`;
        } else if (summary.failedMessages.length > 0) {
          romNotice = `同时选中的 ${summary.failedMessages.length} 个非 CIA 文件未能导入`;
        }
      }

      if (ciaUris.length > 0) {
        this.ciaInspectResult = null;
        this.ciaProgress = null;
        this.ciaSummary = null;
        this.ciaRomNotice = romNotice;
        this.ciaStage = 'inspecting';
        this.showCiaSheet = true;

        try {
          const inspectRes: CiaBatchInspectResult = await inspectCiaUris(
            ciaUris,
            this.getActiveUserDir(),
            this.getCacheDir(),
            this.getFilesDir()
          );
          this.ciaInspectResult = inspectRes;
          this.ciaStage = 'confirm';
        } catch (err) {
          hilog.error(DOMAIN, TAG, 'inspectCiaUris failed: %{public}s', JSON.stringify(err));
          this.ciaStage = 'confirm';
          this.closeCiaSheet();
          this.showInfoDialog('解析 CIA 安装包失败', '解析所选 .cia 安装包时发生异常，请确认文件完整后重试。');
        }
      }
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'handleImportRom failed: %{public}s', JSON.stringify(err));
      if (this.ciaStage === 'inspecting') {
        this.ciaStage = 'confirm';
        this.closeCiaSheet();
      }
      this.showToast('导入文件失败，请重试');
    } finally {
      this.isImporting = false;
    }
  }

  private async handleConfirmCiaInstall(): Promise<void> {
    if (this.ciaStage !== 'confirm' || this.ciaInspectResult === null) {
      return;
    }
    if (this.ciaInspectResult.validItems.length === 0 || this.ciaInspectResult.spaceInsufficient) {
      return;
    }

    const targets: CiaInspectItem[] = this.ciaInspectResult.validItems;
    this.ciaStage = 'installing';
    this.ciaProgress = {
      fileIndex: 0,
      fileCount: targets.length,
      fileName: targets[0].fileName,
      displayTitle: targets[0].titles.length > 0 ? targets[0].titles[0].title : targets[0].fileName,
      subIndex: 0,
      bytesDone: 0,
      bytesTotal: targets[0].totalContentSize,
      filePercent: 0,
      overallPercent: 0,
    };
    this.setKeepScreenOn(true);
    try {
      const summary: CiaBatchInstallSummary = await installCiaBatch(
        targets,
        this.getCacheDir(),
        (prog: CiaInstallProgress) => {
          this.ciaProgress = prog;
        }
      );
      this.ciaSummary = summary;
      this.allEntries = this.store.getEntriesSnapshot();
      this.rebuildVisibleLists();
      if (summary.libraryAddedCount > 0 || summary.libraryUpdatedCount > 0) {
        this.activeTab = TAB_APPLICATIONS;
      }
      this.ciaStage = 'done';
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'installCiaBatch threw unexpectedly: %{public}s', JSON.stringify(err));
      const failedOutcomes: CiaItemOutcome[] = [];
      for (let i: number = 0; i < targets.length; i++) {
        const item: CiaInspectItem = targets[i];
        failedOutcomes.push({
          fileName: item.fileName,
          title: item.titles.length > 0 ? item.titles[0].title : item.fileName,
          ok: false,
          detail: '安装过程中发生未预期异常，请重试',
          addedToLibrary: false,
          updatedLibrary: false,
        });
      }
      this.ciaSummary = {
        outcomes: failedOutcomes,
        succeededCount: 0,
        failedCount: targets.length,
        libraryAddedCount: 0,
        libraryUpdatedCount: 0,
        nonAppInstalledCount: 0,
      };
      this.allEntries = this.store.getEntriesSnapshot();
      this.rebuildVisibleLists();
      this.ciaStage = 'done';
    } finally {
      this.setKeepScreenOn(false);
    }
  }

  private closeCiaSheet(): void {
    if (this.ciaStage === 'inspecting' || this.ciaStage === 'installing') {
      return;
    }
    if (this.ciaInspectResult !== null) {
      cleanupCiaPreviewIcons(this.ciaInspectResult.validItems);
    }
    this.showCiaSheet = false;
    this.ciaInspectResult = null;
    this.ciaProgress = null;
    this.ciaSummary = null;
    this.ciaRomNotice = '';
  }

  private async handleRelinkEntry(entry: GameEntry): Promise<void> {
    const ctx: common.UIAbilityContext | null = this.getAbilityContext();
    if (ctx === null) {
      return;
    }
    const res: RelinkRomResult = await relinkRomWithPicker(ctx, this.getCacheDir(), entry);
    if (res.cancelled) {
      return;
    }
    if (res.entry === null) {
      this.showInfoDialog('重新定位失败', res.errorMessage);
      return;
    }
    this.brokenIconIds = this.brokenIconIds.filter((id: string) => id !== entry.id);
    this.allEntries = this.store.getEntriesSnapshot();
    this.rebuildVisibleLists();
    if (this.selectedGame !== null && this.selectedGame.id === entry.id) {
      this.selectedGame = res.entry;
    }
    this.showToast('已更新文件位置与授权');
  }

  private confirmRemoveEntry(entry: GameEntry): void {
    if (entry.installedTitleId.length > 0) {
      try {
        this.getUIContext().showAlertDialog({
          title: '移除已安装应用',
          message: `「${entry.title}」是通过 .cia 安装至内置虚拟 SD 卡的应用。\n\n• 卸载并释放空间：删除已安装的游戏内容（含更新与 DLC），保留游戏存档。\n• 仅移除记录：仅从列表中移除索引，保留已安装内容与存档。`,
          autoCancel: true,
          alignment: DialogAlignment.Center,
          buttons: [
            {
              value: '卸载并释放空间',
              fontColor: this.p().error,
              action: () => {
                this.executeRemoveEntry(entry, true);
              },
            },
            {
              value: '仅移除记录',
              fontColor: this.p().primary,
              action: () => {
                this.executeRemoveEntry(entry, false);
              },
            },
            {
              value: '取消',
              fontColor: this.p().onSurfaceVariant,
              action: () => {},
            },
          ],
        });
      } catch {
        this.executeRemoveEntry(entry, false);
      }
      return;
    }

    try {
      this.getUIContext().showAlertDialog({
        title: '移除应用记录',
        message: `仅从应用列表中移除「${entry.title}」的索引与图标缓存，不会删除本地磁盘上的原文件。`,
        autoCancel: true,
        alignment: DialogAlignment.Center,
        primaryButton: {
          value: '取消',
          fontColor: this.p().onSurfaceVariant,
          action: () => {},
        },
        secondaryButton: {
          value: '移除记录',
          fontColor: this.p().error,
          action: () => {
            this.executeRemoveEntry(entry, false);
          },
        },
      });
    } catch {
      this.executeRemoveEntry(entry, false);
    }
  }

  private async executeRemoveEntry(entry: GameEntry, uninstallCia: boolean): Promise<void> {
    this.showAboutGameSheet = false;
    if (uninstallCia && entry.installedTitleId.length > 0) {
      const ok: boolean = azaharNapi.uninstallTitle(entry.installedTitleId);
      if (!ok) {
        this.showToast('卸载 CIA 内容失败，请确认当前没有正在运行的游戏');
        return;
      }
    }
    const result: RemoveEntryResult = await this.store.removeEntry(entry.id);
    if (result.removed !== null) {
      if (!result.removed.isSandbox && result.removed.uriAuthPersisted) {
        await tryRevokeReadPermission(result.removed.uri, true);
      }
      if (result.removed.iconCachePath.length > 0) {
        deleteIconCacheFile(result.removed.iconCachePath);
      }
    }
    this.brokenIconIds = this.brokenIconIds.filter((id: string) => id !== entry.id);
    this.allEntries = result.entries;
    this.rebuildVisibleLists();
    this.showToast(uninstallCia ? '已卸载应用并释放空间' : '已移除应用记录');
  }

  private promptMissingInstalledCiaDialog(entry: GameEntry): void {
    try {
      this.getUIContext().showAlertDialog({
        title: '已安装内容缺失',
        message: `「${entry.title}」的已安装 CIA 内容不存在，可能已被卸载或清理。请通过「+」重新安装对应的 .cia 文件，或从列表中移除此记录。`,
        autoCancel: true,
        alignment: DialogAlignment.Center,
        primaryButton: {
          value: '取消',
          fontColor: this.p().onSurfaceVariant,
          action: () => {},
        },
        secondaryButton: {
          value: '移除记录',
          fontColor: this.p().error,
          action: () => {
            this.executeRemoveEntry(entry, false);
          },
        },
      });
    } catch {
      this.showToast('已安装 CIA 内容缺失，请重新安装');
    }
  }

  private promptInvalidEntryDialog(entry: GameEntry): void {
    try {
      this.getUIContext().showAlertDialog({
        title: '无法访问原文件',
        message: `「${entry.title}」可能已被移动、删除，或系统临时授权已失效。请重新定位原文件以恢复访问，或仅移除列表记录。`,
        autoCancel: true,
        alignment: DialogAlignment.Center,
        buttons: [
          {
            value: '重新定位',
            fontColor: this.p().primary,
            action: () => {
              this.handleRelinkEntry(entry);
            },
          },
          {
            value: '移除记录',
            fontColor: this.p().error,
            action: () => {
              this.confirmRemoveEntry(entry);
            },
          },
          {
            value: '取消',
            fontColor: this.p().onSurfaceVariant,
            action: () => {},
          },
        ],
      });
    } catch {
      this.showToast('无法访问原文件，请长按卡片重新定位');
    }
  }

  private async handleLaunchEntry(entry: GameEntry): Promise<void> {
    // 1000ms double-click guard matching upstream GameAdapter.kt
    const now: number = Date.now();
    if (now - this.lastLaunchClickMs < 900) {
      return;
    }
    this.lastLaunchClickMs = now;

    if (entry.installedTitleId.length > 0) {
      let launchUri: string = entry.uri;
      let exists: boolean = false;
      try {
        exists = fs.accessSync(launchUri);
      } catch {
        exists = false;
      }
      if (!exists) {
        const resolved: string = azaharNapi.getInstalledAppContentPath(entry.installedTitleId);
        if (resolved.length > 0) {
          launchUri = resolved;
          this.allEntries = await this.store.updateEntryUri(entry.id, resolved);
          this.rebuildVisibleLists();
        } else {
          this.allEntries = await this.store.markUriInvalid(entry.id, true);
          this.rebuildVisibleLists();
          this.promptMissingInstalledCiaDialog(entry);
          return;
        }
      } else if (entry.uriInvalid) {
        this.allEntries = await this.store.markUriInvalid(entry.id, false);
        this.rebuildVisibleLists();
      }
      this.navigateToEmulation({
        gameId: entry.id,
        uri: launchUri,
        fileName: entry.fileName,
        title: entry.title,
        iconCachePath: entry.iconCachePath,
        isSandbox: true,
        uriAuthPersisted: true,
      });
      return;
    }

    if (entry.uriInvalid) {
      this.promptInvalidEntryDialog(entry);
      return;
    }

    if (entry.isSandbox) {
      this.navigateToEmulation({
        gameId: entry.id,
        uri: entry.uri,
        fileName: entry.fileName,
        title: entry.title,
        iconCachePath: entry.iconCachePath,
        isSandbox: true,
        uriAuthPersisted: true,
      });
      return;
    }

    const probe: OpenRomFdResult = await openRomReadOnlyFd(entry.uri, entry.uriAuthPersisted, false);
    if (!probe.ok) {
      if (probe.errorCode === LaunchErrorCodeValue.INVALID_FD ||
        probe.errorCode === LaunchErrorCodeValue.FILE_NOT_FOUND ||
        probe.uriPermissionExpired) {
        this.allEntries = await this.store.markUriInvalid(entry.id, true);
        this.rebuildVisibleLists();
        this.promptInvalidEntryDialog(entry);
      } else {
        this.showInfoDialog('无法打开文件', probe.errorMessage);
      }
      return;
    }

    if (probe.file !== null) {
      try {
        fs.closeSync(probe.file);
      } catch {
        // Ignore close error
      }
    }

    if (entry.uriInvalid) {
      this.allEntries = await this.store.markUriInvalid(entry.id, false);
      this.rebuildVisibleLists();
    }

    this.navigateToEmulation({
      gameId: entry.id,
      uri: entry.uri,
      fileName: entry.fileName,
      title: entry.title,
      iconCachePath: entry.iconCachePath,
      isSandbox: false,
      uriAuthPersisted: probe.uriAuthPersisted,
    });
  }

  private handleLaunchSandboxItem(item: SandboxRomItem): void {
    this.showSandboxSheet = false;
    this.navigateToEmulation({
      gameId: '',
      uri: item.path,
      fileName: item.fileName,
      title: item.title,
      iconCachePath: '',
      isSandbox: true,
      uriAuthPersisted: true,
    });
  }

  private navigateToEmulation(params: EmulationRouteParams): void {
    try {
      this.getUIContext().getRouter().pushUrl({
        url: 'pages/EmulationPage',
        params: params,
      }).catch((err: Object) => {
        hilog.error(DOMAIN, TAG, 'Router push EmulationPage failed: %{public}s', JSON.stringify(err));
        this.showToast('打开模拟页面失败');
      });
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'Router exception: %{public}s', JSON.stringify(err));
      this.showToast('打开模拟页面失败');
    }
  }

  private navigateToSettings(): void {
    try {
      this.getUIContext().getRouter().pushUrl({
        url: 'pages/SettingsPage',
      }).catch((err: Object) => {
        hilog.error(DOMAIN, TAG, 'Router push SettingsPage failed: %{public}s', JSON.stringify(err));
        this.showToast('打开设置页面失败');
      });
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'Router exception: %{public}s', JSON.stringify(err));
      this.showToast('打开设置页面失败');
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

  private markIconBroken(id: string): void {
    if (this.brokenIconIds.indexOf(id) < 0) {
      this.brokenIconIds = this.brokenIconIds.concat([id]);
    }
  }

  private isIconBroken(id: string): boolean {
    return this.brokenIconIds.indexOf(id) >= 0;
  }

  private openGameProperties(entry: GameEntry): void {
    this.selectedGame = entry;
    this.showAboutGameSheet = true;
  }

  private handleSelectTab(tabIdx: number): void {
    if (this.activeTab === tabIdx) {
      // Android MainActivity re-selection conveniences
      if (tabIdx === TAB_APPLICATIONS) {
        this.gamesListScroller.scrollTo({ xOffset: 0, yOffset: 0, animation: true });
      } else if (tabIdx === TAB_OPTIONS) {
        this.navigateToSettings();
      }
      return;
    }
    this.activeTab = tabIdx;
    if (tabIdx === TAB_OPTIONS) {
      this.refreshSandboxRoms();
    }
  }

  private handleToggleSearchChip(chipId: string): void {
    if (this.searchFilterChip === chipId) {
      this.searchFilterChip = '';
    } else {
      this.searchFilterChip = chipId;
    }
    this.rebuildVisibleLists();
  }

  // --------------------------------------------------------------------------
  // Tab 1: Applications (Exact Android GamesFragment)
  // --------------------------------------------------------------------------
  @Builder
  private applicationsTabBuilder() {
    Stack({ alignContent: Alignment.BottomEnd }) {
      Refresh({ refreshing: $$this.isRefreshing }) {
        if (this.isLoading) {
          Column({ space: 10 }) {
            LoadingProgress()
              .width(34)
              .height(34)
              .color(this.p().primary)
            Text('正在加载应用列表...')
              .fontSize(14)
              .fontColor(this.p().onSurfaceVariant)
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Center)
          .alignItems(HorizontalAlign.Center)
        } else if (this.homeEntries.length === 0) {
          Column({ space: 16 }) {
            Image($r('app.media.no_icon'))
              .width(68)
              .height(68)
              .objectFit(ImageFit.Contain)
              .opacity(0.65)

            Text('应用列表为空')
              .fontSize(18)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.p().onSurface)

            Text('请点击右下角「+」按钮或下方按钮选择本地未加密的 .3ds、.cci、.cxi、.3dsx 文件直接读取，或选择 .cia 安装包（支持游戏本体、更新与 DLC）安装至内置虚拟 SD 卡。')
              .fontSize(14)
              .lineHeight(21)
              .fontColor(this.p().onSurfaceVariant)
              .textAlign(TextAlign.Center)
              .width('82%')

            Row({ space: 12 }) {
              Button() {
                Row({ space: 8 }) {
                  if (this.isImporting) {
                    LoadingProgress()
                      .width(16)
                      .height(16)
                      .color(this.p().onPrimary)
                  } else {
                    Image($r('app.media.ic_add'))
                      .width(20)
                      .height(20)
                      .fillColor(this.p().onPrimary)
                  }
                  Text(this.isImporting ? '正在导入...' : '添加应用')
                    .fontSize(14)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.p().onPrimary)
                }
                .padding({ left: 20, right: 22 })
              }
              .type(ButtonType.Capsule)
              .height(42)
              .backgroundColor(this.p().primary)
              .enabled(!this.isImporting)
              .onClick(() => {
                this.handleImportRom();
              })

              if (this.sandboxRoms.length > 0) {
                Button(`沙箱测试 (${this.sandboxRoms.length})`)
                  .type(ButtonType.Capsule)
                  .height(42)
                  .padding({ left: 18, right: 18 })
                  .fontSize(14)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.p().onSecondaryContainer)
                  .backgroundColor(this.p().secondaryContainer)
                  .onClick(() => {
                    this.showSandboxSheet = true;
                  })
              }
            }
            .margin({ top: 4 })
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Center)
          .alignItems(HorizontalAlign.Center)
          .padding({ left: 16, right: 16, top: this.topAvoidVp, bottom: 24 })
        } else {
          List({ space: 10, scroller: this.gamesListScroller }) {
            ForEach(this.homeEntries, (entry: GameEntry) => {
              ListItem() {
                GameCard({
                  entry: entry,
                  iconBroken: this.isIconBroken(entry.id),
                  onLaunch: (target: GameEntry) => {
                    this.handleLaunchEntry(target);
                  },
                  onLongPress: (target: GameEntry) => {
                    this.openGameProperties(target);
                  },
                  onIconError: (id: string) => {
                    this.markIconBroken(id);
                  },
                })
              }
            }, (entry: GameEntry) =>
              `${entry.id}_${entry.uri}_${entry.title}_${entry.regions}_${entry.publisher}_${entry.lastPlayedAt}_${entry.uriInvalid ? '1' : '0'}_${entry.iconCachePath}`)
          }
          .width('100%')
          .height('100%')
          .padding({ left: 10, right: 10, top: this.topAvoidVp + 12, bottom: 88 })
          .scrollBar(BarState.Off)
          .edgeEffect(EdgeEffect.Spring)
        }
      }
      .onRefreshing(() => {
        this.handleRefreshLibrary();
      })
      .width('100%')
      .height('100%')

      // Default-enabled floating action button (FAB) for quick ROM import
      if (!this.isLoading) {
        Button({ type: ButtonType.Normal }) {
          if (this.isImporting) {
            LoadingProgress()
              .width(24)
              .height(24)
              .color(this.p().onPrimaryContainer)
          } else {
            Image($r('app.media.ic_add'))
              .width(26)
              .height(26)
              .fillColor(this.p().onPrimaryContainer)
          }
        }
        .width(56)
        .height(56)
        .borderRadius(16)
        .backgroundColor(this.p().primaryContainer)
        .shadow({ radius: 12, color: '#33000000', offsetX: 0, offsetY: 4 })
        .margin({ right: 16, bottom: 16 })
        .enabled(!this.isImporting)
        .accessibilityText('添加应用')
        .onClick(() => {
          this.handleImportRom();
        })
      }
    }
    .width('100%')
    .layoutWeight(1)
  }

  // --------------------------------------------------------------------------
  // Tab 2: Search (Exact Android SearchFragment)
  // --------------------------------------------------------------------------
  @Builder
  private searchFilterChipBuilder(chipId: string, label: string) {
    Button(label)
      .type(ButtonType.Capsule)
      .height(34)
      .padding({ left: 16, right: 16 })
      .fontSize(13)
      .fontWeight(this.searchFilterChip === chipId ? FontWeight.Medium : FontWeight.Normal)
      .fontColor(this.searchFilterChip === chipId
        ? this.p().onSecondaryContainer
        : this.p().onSurfaceVariant)
      .backgroundColor(this.searchFilterChip === chipId
        ? this.p().secondaryContainer
        : this.p().surface)
      .border({
        width: this.searchFilterChip === chipId ? 0 : 1,
        color: this.p().outlineVariant,
      })
      .onClick(() => {
        this.handleToggleSearchChip(chipId);
      })
  }

  @Builder
  private searchTabBuilder() {
    Column() {
      // 56vp full-pill filled Material 3 search card (fragment_search.xml frame_search)
      Row({ space: 14 }) {
        Image($r('app.media.ic_search'))
          .width(24)
          .height(24)
          .fillColor(this.p().onSurfaceVariant)

        TextInput({ text: this.searchQuery, placeholder: '搜索应用' })
          .layoutWeight(1)
          .height('100%')
          .backgroundColor(Color.Transparent)
          .fontSize(16)
          .fontColor(this.p().onSurface)
          .placeholderColor(this.p().onSurfaceVariant)
          .padding({ left: 0, right: 0 })
          .onChange((val: string) => {
            this.searchQuery = val;
            this.rebuildVisibleLists();
          })

        if (this.searchQuery.length > 0) {
          Button({ type: ButtonType.Circle }) {
            Image($r('app.media.ic_clear'))
              .width(20)
              .height(20)
              .fillColor(this.p().onSurfaceVariant)
          }
          .width(34)
          .height(34)
          .backgroundColor(Color.Transparent)
          .accessibilityText('清空搜索')
          .onClick(() => {
            this.searchQuery = '';
            this.rebuildVisibleLists();
          })
        }
      }
      .width('100%')
      .height(54)
      .padding({ left: 20, right: 12 })
      .borderRadius(27)
      .backgroundColor(this.p().surfaceVariant)
      .margin({ top: this.topAvoidVp + 12 })
      .alignItems(VerticalAlign.Center)

      // Horizontal filter chips row (fragment_search.xml chip_group)
      Scroll() {
        Row({ space: 10 }) {
          this.searchFilterChipBuilder('recent', '最近游玩')
          this.searchFilterChipBuilder('added', '最近添加')
          this.searchFilterChipBuilder('name', '按名称 A-Z')
        }
        .padding({ top: 10, bottom: 10 })
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')

      // MaterialDivider
      Divider()
        .color(this.p().outlineVariant)
        .strokeWidth(1)
        .width('100%')

      // Search results or centered Android magnifying glass empty view
      if (this.searchResults.length === 0) {
        Column({ space: 10 }) {
          Image($r('app.media.ic_search'))
            .width(72)
            .height(72)
            .fillColor(this.p().onSurfaceVariant)
            .opacity(0.6)

          Text(this.searchQuery.trim().length > 0 || this.searchFilterChip.length > 0
            ? '未找到匹配的应用'
            : '搜索和筛选应用')
            .fontSize(20)
            .fontWeight(FontWeight.Normal)
            .fontColor(this.p().onSurface)
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
        .padding({ bottom: 32 })
      } else {
        List({ space: 10 }) {
          ForEach(this.searchResults, (entry: GameEntry) => {
            ListItem() {
              GameCard({
                entry: entry,
                iconBroken: this.isIconBroken(entry.id),
                onLaunch: (target: GameEntry) => {
                  this.handleLaunchEntry(target);
                },
                onLongPress: (target: GameEntry) => {
                  this.openGameProperties(target);
                },
                onIconError: (id: string) => {
                  this.markIconBroken(id);
                },
              })
            }
            }, (entry: GameEntry) =>
              `search_${entry.id}_${entry.uri}_${entry.title}_${entry.regions}_${entry.publisher}_${entry.lastPlayedAt}_${entry.uriInvalid ? '1' : '0'}_${entry.iconCachePath}`)
        }
        .width('100%')
        .layoutWeight(1)
        .padding({ top: 10, bottom: 16 })
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
      }
    }
    .width('100%')
    .layoutWeight(1)
    .padding({ left: 16, right: 16 })
  }

  // --------------------------------------------------------------------------
  // Tab 3: Options (Exact Android HomeSettingsFragment)
  // --------------------------------------------------------------------------
  @Builder
  private optionsTabBuilder() {
    Column() {
      HomeOptionsView({
        gameCount: this.allEntries.length,
        sandboxCount: this.sandboxRoms.length,
        isImporting: this.isImporting,
        topAvoidVp: this.topAvoidVp,
        onOpenSettings: () => {
          this.navigateToSettings();
        },
        onImportRoms: () => {
          this.handleImportRom();
        },
        onOpenSandbox: () => {
          this.showSandboxSheet = true;
        },
        onOpenAbout: () => {
          this.navigateToAbout();
        },
      })
    }
    .width('100%')
    .layoutWeight(1)
  }

  // --------------------------------------------------------------------------
  // Bottom Navigation Bar (Exact Material 3 NavigationBarView, labelVisibilityMode="selected")
  // --------------------------------------------------------------------------
  @Builder
  private navTabItemBuilder(
    tabIndex: number,
    label: string,
    selectedIcon: Resource,
    unselectedIcon: Resource
  ) {
    Column({ space: 4 }) {
      Stack({ alignContent: Alignment.Center }) {
        Image(this.activeTab === tabIndex ? selectedIcon : unselectedIcon)
          .width(24)
          .height(24)
          .fillColor(this.activeTab === tabIndex
            ? this.p().onSecondaryContainer
            : this.p().onSurfaceVariant)
      }
      .width(64)
      .height(32)
      .borderRadius(16)
      .backgroundColor(this.activeTab === tabIndex
        ? this.p().secondaryContainer
        : Color.Transparent)

      if (this.activeTab === tabIndex) {
        Text(label)
          .fontSize(12)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.p().onSurface)
          .maxLines(1)
      }
    }
    .layoutWeight(1)
    .height(64)
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
    .accessibilityText(label)
    .onClick(() => {
      this.handleSelectTab(tabIndex);
    })
  }

  @Builder
  private bottomNavigationBarBuilder() {
    Column() {
      Row() {
        this.navTabItemBuilder(
          TAB_APPLICATIONS,
          '应用',
          $r('app.media.ic_controller'),
          $r('app.media.ic_controller_outline')
        )
        this.navTabItemBuilder(
          TAB_SEARCH,
          '搜索',
          $r('app.media.ic_search'),
          $r('app.media.ic_search')
        )
        this.navTabItemBuilder(
          TAB_OPTIONS,
          '选项',
          $r('app.media.ic_more'),
          $r('app.media.ic_more')
        )
      }
      .width('100%')
      .padding({ top: 8, bottom: 4 })
    }
    .width('100%')
    .padding({ bottom: Math.max(8, this.bottomAvoidVp) })
    .backgroundColor(this.p().surfaceContainer)
  }

  // --------------------------------------------------------------------------
  // Sheets: Game About Sheet, Theme Picker Sheet, Sandbox Test ROMs Sheet
  // --------------------------------------------------------------------------
  @Builder
  private aboutGameSheetBuilder() {
    if (this.selectedGame !== null) {
      GameAboutSheet({
        entry: this.selectedGame,
        iconBroken: this.isIconBroken(this.selectedGame.id),
        onPlay: (target: GameEntry) => {
          this.showAboutGameSheet = false;
          this.handleLaunchEntry(target);
        },
        onRelink: (target: GameEntry) => {
          this.handleRelinkEntry(target);
        },
        onOpenSettings: () => {
          this.showAboutGameSheet = false;
          this.navigateToSettings();
        },
        onRemove: (target: GameEntry) => {
          this.confirmRemoveEntry(target);
        },
      })
    }
  }

  @Builder
  private ciaSheetBuilder() {
    CiaInstallSheet({
      stage: this.ciaStage,
      inspectResult: this.ciaInspectResult,
      progress: this.ciaProgress,
      summary: this.ciaSummary,
      romNotice: this.ciaRomNotice,
      onConfirmInstall: () => {
        this.handleConfirmCiaInstall().catch((err: Object) => {
          hilog.error(DOMAIN, TAG, 'handleConfirmCiaInstall unhandled: %{public}s', JSON.stringify(err));
        });
      },
      onClose: () => {
        this.closeCiaSheet();
      },
    })
  }

  @Builder
  private sandboxSheetBuilder() {
    Column({ space: 12 }) {
      Text('沙箱测试文件')
        .fontSize(18)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.p().onSurface)
        .width('100%')

      Text('仅用于开发验证内置或已推送至应用沙箱 roms 目录的测试程序。')
        .fontSize(12)
        .fontColor(this.p().onSurfaceVariant)
        .width('100%')

      List({ space: 8 }) {
        ForEach(this.sandboxRoms, (item: SandboxRomItem) => {
          ListItem() {
            Row({ space: 12 }) {
              Image($r('app.media.no_icon'))
                .width(44)
                .height(44)
                .borderRadius(8)
                .objectFit(ImageFit.Contain)
                .padding(4)
                .backgroundColor(this.p().surfaceVariant)

              Column({ space: 2 }) {
                Text(item.title)
                  .fontSize(15)
                  .fontWeight(FontWeight.Medium)
                  .lineHeight(20)
                  .fontColor(this.p().onSurface)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                Text(`${item.format} · ${formatFileSize(item.fileSize)}`)
                  .fontSize(12)
                  .fontColor(this.p().onSurfaceVariant)
                  .maxLines(1)
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)

              Text('运行')
                .fontSize(13)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.p().primary)
            }
            .width('100%')
            .padding(10)
            .borderRadius(10)
            .backgroundColor(this.p().surface)
            .border({ width: 1, color: this.p().outlineVariant })
            .onClick(() => {
              this.handleLaunchSandboxItem(item);
            })
          }
        }, (item: SandboxRomItem) => item.path)
      }
      .width('100%')
      .layoutWeight(1)
    }
    .width('100%')
    .height('100%')
    .padding({ left: 16, right: 16, top: 16, bottom: 24 })
    .backgroundColor(this.p().surface)
  }

  build() {
    Column() {
      Column() {
        if (this.activeTab === TAB_APPLICATIONS) {
          this.applicationsTabBuilder()
        } else if (this.activeTab === TAB_SEARCH) {
          this.searchTabBuilder()
        } else {
          this.optionsTabBuilder()
        }
      }
      .width('100%')
      .layoutWeight(1)
      .bindSheet($$this.showCiaSheet, this.ciaSheetBuilder(), {
        height: SheetSize.LARGE,
        showClose: false,
        dragBar: false,
        backgroundColor: this.p().surface,
        onWillDismiss: (action: DismissSheetAction) => {
          if (this.ciaStage === 'inspecting' || this.ciaStage === 'installing') {
            this.showToast('CIA 正在安装，请等待完成');
            return;
          }
          if (this.ciaInspectResult !== null) {
            cleanupCiaPreviewIcons(this.ciaInspectResult.validItems);
          }
          this.ciaInspectResult = null;
          this.ciaProgress = null;
          this.ciaSummary = null;
          this.ciaRomNotice = '';
          action.dismiss();
        },
      })

      Column() {
        this.bottomNavigationBarBuilder()
      }
      .width('100%')
      .bindSheet($$this.showSandboxSheet, this.sandboxSheetBuilder(), {
        height: SheetSize.MEDIUM,
        showClose: true,
        dragBar: true,
        backgroundColor: this.p().surface,
      })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.p().surface)
    .bindSheet($$this.showAboutGameSheet, this.aboutGameSheetBuilder(), {
      height: SheetSize.FIT_CONTENT,
      showClose: false,
      dragBar: true,
      backgroundColor: this.p().surface,
    })
  }
}
