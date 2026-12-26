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
  deleteIconCacheFile,
  ImportSummary,
  importRomsWithPicker,
  listSandboxTestRoms,
  openRomReadOnlyFd,
  OpenRomFdResult,
  RelinkRomResult,
  relinkRomWithPicker,
  SandboxRomItem,
  toDisplayImageUri,
  tryRevokeReadPermission
} from '../utils/RomManager';
import {
  formatFileSize,
  formatLastPlayed
} from '../utils/RomFormatUtil';
import { LaunchErrorCodeValue } from '../utils/NativeContract';

const DOMAIN = 0xD001;
const TAG = 'AzaharLibraryUI';

export interface EmulationRouteParams {
  gameId: string;
  uri: string;
  fileName: string;
  title: string;
  isSandbox: boolean;
  uriAuthPersisted: boolean;
}

@Entry
@Component
struct Index {
  @State allEntries: GameEntry[] = [];
  @State displayEntries: GameEntry[] = [];
  @State sandboxRoms: SandboxRomItem[] = [];
  @State searchQuery: string = '';
  @State sortMode: LibrarySortMode = 'recent';
  @State isLoading: boolean = true;
  @State isImporting: boolean = false;
  @State topAvoidVp: number = 0;
  @State bottomAvoidVp: number = 0;
  @State brokenIconIds: string[] = [];
  @State showSandboxSheet: boolean = false;

  private mainWindow: window.Window | null = null;
  private readonly store: GameLibraryStore = GameLibraryStore.getInstance();
  private avoidAreaHandler: ((options: window.AvoidAreaOptions) => void) | null = null;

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
      this.applyFilterAndSort();
      this.refreshSandboxRoms();
    }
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
      ]);
      this.allEntries = this.store.getEntriesSnapshot();
      this.sortMode = this.store.getSortMode();
      this.applyFilterAndSort();
    }
    this.refreshSandboxRoms();
    this.isLoading = false;
  }

  private refreshSandboxRoms(): void {
    try {
      this.sandboxRoms = listSandboxTestRoms();
    } catch {
      this.sandboxRoms = [];
    }
  }

  private applyFilterAndSort(): void {
    this.displayEntries = this.store.filterAndSort(this.allEntries, this.searchQuery, this.sortMode);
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
          fontColor: $r('app.color.azahar_accent'),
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
      this.applyFilterAndSort();

      const okTotal: number = summary.importedCount + summary.updatedCount;
      if (summary.failedMessages.length === 0) {
        if (summary.importedCount > 0 && summary.updatedCount > 0) {
          this.showToast(`已导入 ${summary.importedCount} 个、更新 ${summary.updatedCount} 个游戏`);
        } else if (summary.importedCount > 0) {
          this.showToast(`已导入 ${summary.importedCount} 个游戏`);
        } else {
          this.showToast(`已更新 ${summary.updatedCount} 个游戏记录`);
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

  private async handleSortChange(mode: LibrarySortMode): Promise<void> {
    if (this.sortMode === mode) {
      return;
    }
    this.sortMode = mode;
    this.applyFilterAndSort();
    await this.store.setSortMode(mode);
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
    this.applyFilterAndSort();
    this.showToast('已更新文件位置与授权');
  }

  private confirmRemoveEntry(entry: GameEntry): void {
    try {
      this.getUIContext().showAlertDialog({
        title: '移除游戏记录',
        message: `仅从游戏库列表中移除「${entry.title}」的索引与图标缓存，不会删除本地磁盘上的原文件。`,
        autoCancel: true,
        alignment: DialogAlignment.Center,
        primaryButton: {
          value: '取消',
          fontColor: $r('app.color.azahar_text_secondary'),
          action: () => {},
        },
        secondaryButton: {
          value: '移除记录',
          fontColor: $r('app.color.azahar_danger'),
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
    this.applyFilterAndSort();
    this.showToast('已移除游戏记录');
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
            fontColor: $r('app.color.azahar_accent'),
            action: () => {
              this.handleRelinkEntry(entry);
            },
          },
          {
            value: '移除记录',
            fontColor: $r('app.color.azahar_danger'),
            action: () => {
              this.confirmRemoveEntry(entry);
            },
          },
          {
            value: '取消',
            fontColor: $r('app.color.azahar_text_secondary'),
            action: () => {},
          },
        ],
      });
    } catch {
      this.showToast('无法访问原文件，请点击菜单重新定位');
    }
  }

  private async handleLaunchEntry(entry: GameEntry): Promise<void> {
    if (entry.isSandbox) {
      this.navigateToEmulation({
        gameId: entry.id,
        uri: entry.uri,
        fileName: entry.fileName,
        title: entry.title,
        isSandbox: true,
        uriAuthPersisted: true,
      });
      return;
    }

    // Quick access probe so expired URIs guide the user straight to relink instead of flashing a blank page
    const probe: OpenRomFdResult = await openRomReadOnlyFd(entry.uri, entry.uriAuthPersisted, false);
    if (!probe.ok) {
      if (probe.errorCode === LaunchErrorCodeValue.INVALID_FD ||
        probe.errorCode === LaunchErrorCodeValue.FILE_NOT_FOUND ||
        probe.uriPermissionExpired) {
        this.allEntries = await this.store.markUriInvalid(entry.id, true);
        this.applyFilterAndSort();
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
      this.applyFilterAndSort();
    }

    this.navigateToEmulation({
      gameId: entry.id,
      uri: entry.uri,
      fileName: entry.fileName,
      title: entry.title,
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

  private getBadgeBgColor(format: string): ResourceColor {
    const upper: string = format.toUpperCase();
    if (upper === '3DS') {
      return $r('app.color.azahar_badge_3ds');
    }
    if (upper === 'CCI') {
      return $r('app.color.azahar_badge_cci');
    }
    if (upper === 'CXI') {
      return $r('app.color.azahar_badge_cxi');
    }
    return $r('app.color.azahar_badge_3dsx');
  }

  private getBadgeTextColor(format: string): ResourceColor {
    const upper: string = format.toUpperCase();
    if (upper === '3DS') {
      return $r('app.color.azahar_badge_3ds_text');
    }
    if (upper === 'CCI') {
      return $r('app.color.azahar_badge_cci_text');
    }
    if (upper === 'CXI') {
      return $r('app.color.azahar_badge_cxi_text');
    }
    return $r('app.color.azahar_badge_3dsx_text');
  }

  private hasValidCachedIcon(entry: GameEntry): boolean {
    return entry.iconCachePath.length > 0 && this.brokenIconIds.indexOf(entry.id) < 0;
  }

  private markIconBroken(id: string): void {
    if (this.brokenIconIds.indexOf(id) < 0) {
      this.brokenIconIds = this.brokenIconIds.concat([id]);
    }
  }

  @Builder
  private entryMenuBuilder(entry: GameEntry) {
    Menu() {
      MenuItem({ content: '重新定位原文件' })
        .onClick(() => {
          this.handleRelinkEntry(entry);
        })
      MenuItem({ content: '移除记录' })
        .contentFontColor($r('app.color.azahar_danger'))
        .onClick(() => {
          this.confirmRemoveEntry(entry);
        })
    }
  }

  @Builder
  private gameIconBuilder(entry: GameEntry) {
    if (this.hasValidCachedIcon(entry)) {
      Image(toDisplayImageUri(entry.iconCachePath))
        .width(56)
        .height(56)
        .borderRadius(12)
        .objectFit(ImageFit.Cover)
        .backgroundColor($r('app.color.azahar_input_bg'))
        .accessibilityText(`${entry.title} 图标`)
        .onError(() => {
          this.markIconBroken(entry.id);
        })
    } else {
      Column({ space: 2 }) {
        Text(entry.format)
          .fontSize(13)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.getBadgeTextColor(entry.format))
          .maxLines(1)
        Text('ROM')
          .fontSize(9)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.getBadgeTextColor(entry.format))
          .opacity(0.75)
      }
      .width(56)
      .height(56)
      .borderRadius(12)
      .justifyContent(FlexAlign.Center)
      .alignItems(HorizontalAlign.Center)
      .backgroundColor(this.getBadgeBgColor(entry.format))
    }
  }

  @Builder
  private gameRowBuilder(entry: GameEntry) {
    Row({ space: 12 }) {
      this.gameIconBuilder(entry)

      Column({ space: 4 }) {
        Text(entry.title)
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .lineHeight(21)
          .fontColor(entry.uriInvalid
            ? $r('app.color.azahar_text_secondary')
            : $r('app.color.azahar_text_primary'))
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')

        Row({ space: 8 }) {
          Text(entry.format)
            .fontSize(10)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.getBadgeTextColor(entry.format))
            .backgroundColor(this.getBadgeBgColor(entry.format))
            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
            .borderRadius(4)

          Text(formatFileSize(entry.fileSize))
            .fontSize(12)
            .fontColor($r('app.color.azahar_text_secondary'))

          Text('·')
            .fontSize(12)
            .fontColor($r('app.color.azahar_text_tertiary'))

          Text(formatLastPlayed(entry.lastPlayedAt))
            .fontSize(12)
            .fontColor($r('app.color.azahar_text_secondary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        if (entry.uriInvalid) {
          Text('原文件授权已失效 · 点击重新定位')
            .fontSize(11)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.azahar_warning'))
            .backgroundColor($r('app.color.azahar_warning_soft'))
            .padding({ left: 8, right: 8, top: 2, bottom: 2 })
            .borderRadius(6)
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      Button({ type: ButtonType.Circle }) {
        Text('⋮')
          .fontSize(20)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.azahar_text_secondary'))
      }
      .width(36)
      .height(36)
      .backgroundColor(Color.Transparent)
      .accessibilityText(`${entry.title} 更多操作`)
      .bindMenu(this.entryMenuBuilder(entry))
    }
    .width('100%')
    .padding({ left: 12, right: 8, top: 12, bottom: 12 })
    .borderRadius(16)
    .backgroundColor($r('app.color.azahar_card_bg'))
    .stateStyles({
      pressed: {
        .backgroundColor($r('app.color.azahar_card_pressed'))
      },
      normal: {
        .backgroundColor($r('app.color.azahar_card_bg'))
      }
    })
    .bindContextMenu(this.entryMenuBuilder(entry), ResponseType.LongPress)
    .onClick(() => {
      if (entry.uriInvalid) {
        this.promptInvalidEntryDialog(entry);
      } else {
        this.handleLaunchEntry(entry);
      }
    })
  }

  @Builder
  private sandboxSheetBuilder() {
    Column({ space: 12 }) {
      Text('沙箱测试文件')
        .fontSize(18)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.azahar_text_primary'))
        .width('100%')

      Text('仅用于开发验证内置或已推送至应用沙箱 roms 目录的测试程序。')
        .fontSize(12)
        .fontColor($r('app.color.azahar_text_secondary'))
        .width('100%')

      List({ space: 8 }) {
        ForEach(this.sandboxRoms, (item: SandboxRomItem) => {
          ListItem() {
            Row({ space: 12 }) {
              Text(item.format)
                .fontSize(11)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.getBadgeTextColor(item.format))
                .backgroundColor(this.getBadgeBgColor(item.format))
                .width(44)
                .height(44)
                .borderRadius(10)
                .textAlign(TextAlign.Center)

              Column({ space: 2 }) {
                Text(item.title)
                  .fontSize(15)
                  .fontWeight(FontWeight.Medium)
                  .lineHeight(20)
                  .fontColor($r('app.color.azahar_text_primary'))
                  .maxLines(2)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                Text(`${item.fileName} · ${formatFileSize(item.fileSize)}`)
                  .fontSize(12)
                  .fontColor($r('app.color.azahar_text_secondary'))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)

              Text('运行')
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.azahar_accent'))
            }
            .width('100%')
            .padding(12)
            .borderRadius(14)
            .backgroundColor($r('app.color.azahar_card_bg'))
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
    .padding({ left: 16, right: 16, top: 20, bottom: 24 })
    .backgroundColor($r('app.color.azahar_page_bg'))
  }

  @Builder
  private emptyStateBuilder() {
    Column({ space: 14 }) {
      Column() {
        Text('3DS')
          .fontSize(20)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.azahar_accent'))
      }
      .width(68)
      .height(68)
      .borderRadius(20)
      .justifyContent(FlexAlign.Center)
      .alignItems(HorizontalAlign.Center)
      .backgroundColor($r('app.color.azahar_accent_soft'))

      Text(this.searchQuery.trim().length > 0 ? '未找到匹配的游戏' : '游戏库为空')
        .fontSize(18)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.azahar_text_primary'))

      Text(this.searchQuery.trim().length > 0
        ? '请尝试其他关键词或清空搜索框。'
        : '点击「导入 ROM」选择本地未加密的 .3ds、.cci、.cxi 或 .3dsx 合法备份文件。ROM 将按原始位置直接读取，不会复制进应用沙箱。')
        .fontSize(13)
        .lineHeight(20)
        .fontColor($r('app.color.azahar_text_secondary'))
        .textAlign(TextAlign.Center)
        .width('86%')

      if (this.searchQuery.trim().length === 0) {
        Row({ space: 12 }) {
          Button('导入 ROM')
            .type(ButtonType.Capsule)
            .height(42)
            .padding({ left: 24, right: 24 })
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor(Color.White)
            .backgroundColor($r('app.color.azahar_accent'))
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
              .fontColor($r('app.color.azahar_text_primary'))
              .backgroundColor($r('app.color.azahar_card_bg'))
              .onClick(() => {
                this.showSandboxSheet = true;
              })
          }
        }
        .margin({ top: 4 })
      }
    }
    .width('100%')
    .layoutWeight(1)
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
    .padding({ left: 16, right: 16, bottom: 40 })
  }

  build() {
    Column({ space: 12 }) {
      // Top Title & Primary Action Bar
      Row({ space: 12 }) {
        Column({ space: 2 }) {
          Text('Azahar')
            .fontSize(26)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.azahar_text_primary'))
          Text(`本地游戏库 · ${this.allEntries.length} 款 · 离线单机`)
            .fontSize(12)
            .fontColor($r('app.color.azahar_text_secondary'))
        }
        .alignItems(HorizontalAlign.Start)

        Blank()

        Button() {
          Row({ space: 6 }) {
            if (this.isImporting) {
              LoadingProgress()
                .width(16)
                .height(16)
                .color(Color.White)
            }
            Text(this.isImporting ? '导入中' : '导入 ROM')
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor(Color.White)
          }
          .padding({ left: 16, right: 16 })
        }
        .type(ButtonType.Capsule)
        .height(38)
        .backgroundColor($r('app.color.azahar_accent'))
        .enabled(!this.isImporting)
        .onClick(() => {
          this.handleImportRom();
        })

        Button({ type: ButtonType.Circle }) {
          SymbolGlyph($r('sys.symbol.gearshape'))
            .fontSize(20)
            .fontColor([$r('app.color.azahar_text_primary')])
        }
        .width(38)
        .height(38)
        .backgroundColor($r('app.color.azahar_card_bg'))
        .accessibilityText('打开设置')
        .onClick(() => {
          this.navigateToSettings();
        })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      // Search & Sort Controls
      Column({ space: 8 }) {
        Search({ value: this.searchQuery, placeholder: '搜索游戏名称、文件名或格式' })
          .width('100%')
          .height(40)
          .backgroundColor($r('app.color.azahar_input_bg'))
          .placeholderColor($r('app.color.azahar_text_secondary'))
          .fontColor($r('app.color.azahar_text_primary'))
          .searchIcon({ color: $r('app.color.azahar_text_secondary') })
          .onChange((value: string) => {
            this.searchQuery = value;
            this.applyFilterAndSort();
          })

        Row({ space: 8 }) {
          Button('最近游玩')
            .type(ButtonType.Capsule)
            .height(30)
            .fontSize(12)
            .fontWeight(this.sortMode === 'recent' ? FontWeight.Medium : FontWeight.Normal)
            .fontColor(this.sortMode === 'recent'
              ? $r('app.color.azahar_accent')
              : $r('app.color.azahar_text_secondary'))
            .backgroundColor(this.sortMode === 'recent'
              ? $r('app.color.azahar_accent_soft')
              : $r('app.color.azahar_card_bg'))
            .onClick(() => {
              this.handleSortChange('recent');
            })

          Button('按名称')
            .type(ButtonType.Capsule)
            .height(30)
            .fontSize(12)
            .fontWeight(this.sortMode === 'name' ? FontWeight.Medium : FontWeight.Normal)
            .fontColor(this.sortMode === 'name'
              ? $r('app.color.azahar_accent')
              : $r('app.color.azahar_text_secondary'))
            .backgroundColor(this.sortMode === 'name'
              ? $r('app.color.azahar_accent_soft')
              : $r('app.color.azahar_card_bg'))
            .onClick(() => {
              this.handleSortChange('name');
            })

          Blank()

          if (this.sandboxRoms.length > 0 && this.allEntries.length > 0) {
            Button(`沙箱测试 (${this.sandboxRoms.length})`)
              .type(ButtonType.Capsule)
              .height(30)
              .fontSize(12)
              .fontColor($r('app.color.azahar_text_secondary'))
              .backgroundColor($r('app.color.azahar_card_bg'))
              .onClick(() => {
                this.showSandboxSheet = true;
              })
          }
        }
        .width('100%')
      }
      .width('100%')

      // Content Area
      if (this.isLoading) {
        Column({ space: 8 }) {
          LoadingProgress()
            .width(32)
            .height(32)
            .color($r('app.color.azahar_accent'))
          Text('正在加载游戏库...')
            .fontSize(13)
            .fontColor($r('app.color.azahar_text_secondary'))
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
      } else if (this.displayEntries.length === 0) {
        this.emptyStateBuilder()
      } else {
        List({ space: 10 }) {
          ForEach(this.displayEntries, (entry: GameEntry) => {
            ListItem() {
              this.gameRowBuilder(entry)
            }
          }, (entry: GameEntry) =>
            `${entry.id}_${entry.uri}_${entry.lastPlayedAt}_${entry.uriInvalid ? '1' : '0'}_${entry.iconCachePath}`)
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
        .contentEndOffset(16)
      }
    }
    .width('100%')
    .height('100%')
    .padding({
      left: 16,
      right: 16,
      top: 12 + this.topAvoidVp,
      bottom: Math.max(8, this.bottomAvoidVp),
    })
    .backgroundColor($r('app.color.azahar_page_bg'))
    .bindSheet($$this.showSandboxSheet, this.sandboxSheetBuilder(), {
      height: SheetSize.MEDIUM,
      showClose: true,
      dragBar: true,
      backgroundColor: $r('app.color.azahar_page_bg'),
    })
  }
}
