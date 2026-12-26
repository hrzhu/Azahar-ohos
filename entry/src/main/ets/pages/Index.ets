// Copyright 2026 Azahar for HarmonyOS NEXT Project
// SPDX-License-Identifier: GPL-3.0-or-later

import { common } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { fileIo as fs } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  GameEntry,
  GameLibraryStore,
  LibrarySortMode,
  RemoveEntryResult
} from '../store/GameLibraryStore';
import { ControlPreferencesStore } from '../store/ControlPreferencesStore';
import {
  APP_STORAGE_IS_DARK,
  APP_STORAGE_THEME_ID,
  getM3Palette,
  M3Palette,
  THEME_OPTIONS,
  ThemeColorId,
  ThemeOptionMeta,
  ThemeStore
} from '../store/ThemeStore';
import {
  backfillMissingRegions,
  deleteIconCacheFile,
  ImportSummary,
  importRomsWithPicker,
  listSandboxTestRoms,
  openRomReadOnlyFd,
  OpenRomFdResult,
  RelinkRomResult,
  relinkRomWithPicker,
  SandboxRomItem,
  tryRevokeReadPermission
} from '../utils/RomManager';
import { formatFileSize } from '../utils/RomFormatUtil';
import { inspectSaveDirectories, SaveOverview } from '../utils/SaveBackupUtil';
import { LaunchErrorCodeValue } from '../utils/NativeContract';
import { GameCard } from '../components/GameCard';
import { GameAboutSheet } from '../components/GameAboutSheet';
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
  @State saveSummaryText: string = '';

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
  @State showThemeSheet: boolean = false;

  @StorageProp(APP_STORAGE_THEME_ID) themeId: string = 'blue';
  @StorageProp(APP_STORAGE_IS_DARK) isDark: boolean = false;

  private mainWindow: window.Window | null = null;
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
      this.rebuildVisibleLists();
      this.refreshSandboxRoms();
      this.refreshSaveSummary();
    }
  }

  onBackPress(): boolean {
    if (this.showAboutGameSheet) {
      this.showAboutGameSheet = false;
      return true;
    }
    if (this.showThemeSheet) {
      this.showThemeSheet = false;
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

  private setupAvoidArea(): void {
    const ctx: common.UIAbilityContext | null = this.getAbilityContext();
    if (ctx === null) {
      return;
    }
    window.getLastWindow(ctx).then((win: window.Window) => {
      this.mainWindow = win;
      try {
        win.setWindowLayoutFullScreen(false);
        win.setWindowSystemBarEnable(['status', 'navigation']);
      } catch {
        // Ignore system bar error
      }
      this.updateAvoidInsets(win);
      this.avoidAreaHandler = (options: window.AvoidAreaOptions) => {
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
      ]);
      this.allEntries = this.store.getEntriesSnapshot();
      this.rebuildVisibleLists();
    }
    this.refreshSandboxRoms();
    this.refreshSaveSummary();
    this.isLoading = false;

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

  private refreshSaveSummary(): void {
    try {
      const ov: SaveOverview = inspectSaveDirectories();
      this.saveSummaryText = ov.totalFileCount > 0
        ? `共 ${ov.totalFileCount} 个存档文件 · ${formatFileSize(ov.totalBytes)}`
        : '暂无游戏存档数据';
    } catch {
      this.saveSummaryText = '';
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
    this.refreshSaveSummary();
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
    if (this.isImporting) {
      return;
    }
    const ctx: common.UIAbilityContext | null = this.getAbilityContext();
    if (ctx === null) {
      return;
    }
    this.isImporting = true;
    try {
      const summary: ImportSummary = await importRomsWithPicker(ctx, this.getCacheDir());
      if (summary.cancelled) {
        return;
      }
      this.allEntries = this.store.getEntriesSnapshot();
      this.rebuildVisibleLists();

      const okTotal: number = summary.importedCount + summary.updatedCount;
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
    } finally {
      this.isImporting = false;
    }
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
            this.executeRemoveEntry(entry);
          },
        },
      });
    } catch {
      this.executeRemoveEntry(entry);
    }
  }

  private async executeRemoveEntry(entry: GameEntry): Promise<void> {
    this.showAboutGameSheet = false;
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
    this.showToast('已移除应用记录');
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
      this.refreshSaveSummary();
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
        // Android fragment_games.xml centered notice + quick import action for HarmonyOS picker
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

          Text('请点击下方按钮或前往底部「选项」页选择本地未加密的 .3ds、.cci、.cxi 或 .3dsx 合法备份文件。ROM 将按原始位置直接读取，不会复制进应用沙箱。')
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
            `${entry.id}_${entry.uri}_${entry.regions}_${entry.publisher}_${entry.lastPlayedAt}_${entry.uriInvalid ? '1' : '0'}_${entry.iconCachePath}`)
        }
        .width('100%')
        .height('100%')
        .padding({ left: 10, right: 10, top: this.topAvoidVp + 12, bottom: 16 })
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
      }
    }
    .onRefreshing(() => {
      this.handleRefreshLibrary();
    })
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
            `search_${entry.id}_${entry.regions}_${entry.lastPlayedAt}_${entry.uriInvalid ? '1' : '0'}`)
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
        saveSummaryText: this.saveSummaryText,
        isImporting: this.isImporting,
        topAvoidVp: this.topAvoidVp,
        onOpenSettings: () => {
          this.navigateToSettings();
        },
        onImportRoms: () => {
          this.handleImportRom();
        },
        onOpenSaveData: () => {
          this.navigateToSettings();
        },
        onOpenSandbox: () => {
          this.showSandboxSheet = true;
        },
        onOpenThemePicker: () => {
          this.showThemeSheet = true;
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
  private themePickerSheetBuilder() {
    Column({ space: 12 }) {
      Text('选择主题配色')
        .fontSize(18)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.p().onSurface)
        .width('100%')

      Text('复刻 Android 原版 Material 3 主题色板，浅色与深色模式自动跟随系统切换。')
        .fontSize(13)
        .fontColor(this.p().onSurfaceVariant)
        .width('100%')

      List({ space: 6 }) {
        ForEach(THEME_OPTIONS, (opt: ThemeOptionMeta) => {
          ListItem() {
            Row({ space: 14 }) {
              Stack()
                .width(26)
                .height(26)
                .borderRadius(13)
                .backgroundColor(opt.swatchHex)
                .border({ width: 1.5, color: this.p().outlineVariant })

              Text(opt.label)
                .fontSize(15)
                .fontWeight(this.themeId === opt.id ? FontWeight.Bold : FontWeight.Normal)
                .fontColor(this.p().onSurface)
                .layoutWeight(1)

              if (this.themeId === opt.id) {
                Text('✓')
                  .fontSize(17)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(this.p().primary)
              }
            }
            .width('100%')
            .padding({ left: 14, right: 14, top: 12, bottom: 12 })
            .borderRadius(12)
            .backgroundColor(this.themeId === opt.id
              ? this.p().secondaryContainer
              : Color.Transparent)
            .onClick(() => {
              this.themeStore.setThemeId(opt.id as ThemeColorId).catch(() => {});
              this.showThemeSheet = false;
            })
          }
        }, (opt: ThemeOptionMeta) => opt.id)
      }
      .width('100%')
      .layoutWeight(1)
    }
    .width('100%')
    .height('100%')
    .padding({ left: 16, right: 16, top: 16, bottom: 24 })
    .backgroundColor(this.p().surface)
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
      .bindSheet($$this.showThemeSheet, this.themePickerSheetBuilder(), {
        height: SheetSize.MEDIUM,
        showClose: false,
        dragBar: true,
        backgroundColor: this.p().surface,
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
