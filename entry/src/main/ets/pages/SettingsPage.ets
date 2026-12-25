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
  GraphicsBackendValue,
  ResolutionFactorValue,
  ScreenLayoutModeValue,
  isAsyncShaderEffective
} from '../utils/NativeContract';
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

const DOMAIN = 0xD001;
const TAG = 'AzaharSettingsUI';

@Entry
@Component
struct SettingsPage {
  @State graphicsBackend: number = GraphicsBackendValue.VULKAN;
  @State resolutionFactor: number = ResolutionFactorValue.NATIVE_1X;
  @State frameLimitEnabled: boolean = true;
  @State asyncShaderCompilation: boolean = false;
  @State showFpsOverlay: boolean = true;

  @State audioEnabled: boolean = true;

  @State defaultLayoutMode: number = ScreenLayoutModeValue.AUTO;
  @State virtualPadOpacity: number = VIRTUAL_PAD_OPACITY_DEFAULT;
  @State hapticFeedbackEnabled: boolean = true;
  @State autoHidePadOnGamepad: boolean = true;

  @State saveOverview: SaveOverview = {
    userDir: '',
    items: [],
    totalFileCount: 0,
    totalBytes: 0,
  };
  @State isExporting: boolean = false;
  @State isClearingLibrary: boolean = false;
  @State libraryEntryCount: number = 0;
  @State appVersionLabel: string = '1.0.0';

  @State topAvoidVp: number = 0;
  @State bottomAvoidVp: number = 0;

  private mainWindow: window.Window | null = null;
  private avoidAreaHandler: ((options: window.AvoidAreaOptions) => void) | null = null;
  private readonly controlStore: ControlPreferencesStore = ControlPreferencesStore.getInstance();
  private readonly libraryStore: GameLibraryStore = GameLibraryStore.getInstance();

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
    if (this.mainWindow !== null && this.avoidAreaHandler !== null) {
      try {
        this.mainWindow.off('avoidAreaChange', this.avoidAreaHandler);
      } catch {
        // Ignore listener cleanup errors
      }
      this.avoidAreaHandler = null;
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

  private loadAppVersion(): void {
    try {
      const info: bundleManager.BundleInfo =
        bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      if (info.versionName !== undefined && info.versionName.length > 0) {
        this.appVersionLabel = `v${info.versionName}`;
      }
    } catch {
      this.appVersionLabel = 'v1.0.0';
    }
  }

  private async loadSettingsAndStats(): Promise<void> {
    const ctx: common.UIAbilityContext | null = this.getAbilityContext();
    if (ctx !== null) {
      await Promise.all([
        this.controlStore.init(ctx),
        this.libraryStore.init(ctx),
      ]);
    }
    this.syncFromStores();
    this.refreshSaveOverview();
  }

  private syncFromStores(): void {
    const prefs: ControlPreferences = this.controlStore.getSnapshot();
    this.graphicsBackend = prefs.graphicsBackend;
    this.resolutionFactor = prefs.resolutionFactor;
    this.frameLimitEnabled = prefs.frameLimitEnabled;
    this.asyncShaderCompilation = prefs.asyncShaderCompilation;
    this.showFpsOverlay = prefs.showFpsOverlay;
    this.audioEnabled = prefs.audioEnabled;
    this.defaultLayoutMode = prefs.portraitLayoutMode === prefs.landscapeLayoutMode
      ? prefs.portraitLayoutMode
      : prefs.landscapeLayoutMode;
    this.virtualPadOpacity = prefs.virtualPadOpacity;
    this.hapticFeedbackEnabled = prefs.hapticFeedbackEnabled;
    this.autoHidePadOnGamepad = prefs.autoHidePadOnGamepad;
    this.libraryEntryCount = this.libraryStore.getEntriesSnapshot().length;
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

  private async handleSelectBackend(backend: number): Promise<void> {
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
      ? '已设为 2x 高清（下次启动生效）'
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
          `已将沙箱内的非空存档打包导出为：\n${result.exportedFileName}（${formatFileSize(result.exportedBytes)}）\n\n可在系统「文件管理」对应目录中查看。沙箱原存档保持不变。`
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
      this.showToast('本地游戏库索引已为空');
      return;
    }
    try {
      this.getUIContext().showAlertDialog({
        title: '清空本地游戏库索引',
        message: `将移除全部 ${this.libraryEntryCount} 条游戏记录、释放已保存的 URI 访问授权并清理图标缓存。\n\n此操作不会删除您设备磁盘上的原 ROM 文件，也不会删除游戏存档。`,
        autoCancel: true,
        alignment: DialogAlignment.Center,
        primaryButton: {
          value: '取消',
          fontColor: $r('app.color.azahar_text_secondary'),
          action: () => {},
        },
        secondaryButton: {
          value: '确认清空',
          fontColor: $r('app.color.azahar_danger'),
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
      this.showToast('已清空本地游戏库索引');
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'executeClearLibraryIndex failed: %{public}s', JSON.stringify(err));
      this.showToast('清空游戏库索引失败');
    } finally {
      this.isClearingLibrary = false;
    }
  }

  @Builder
  private sectionHeaderBuilder(title: string, subtitle?: string) {
    Row() {
      Text(title)
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.azahar_text_secondary'))
      Blank()
      if (subtitle !== undefined && subtitle.length > 0) {
        Text(subtitle)
          .fontSize(12)
          .fontColor($r('app.color.azahar_text_tertiary'))
      }
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 6, bottom: 4 })
  }

  @Builder
  private toggleRowBuilder(
    title: string,
    subtitle: string,
    isOn: boolean,
    onChange: (checked: boolean) => void
  ) {
    Row({ space: 12 }) {
      Column({ space: 3 }) {
        Text(title)
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.azahar_text_primary'))
        if (subtitle.length > 0) {
          Text(subtitle)
            .fontSize(12)
            .lineHeight(17)
            .fontColor($r('app.color.azahar_text_secondary'))
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      Toggle({ type: ToggleType.Switch, isOn: isOn })
        .selectedColor($r('app.color.azahar_accent'))
        .onChange((checked: boolean) => {
          onChange(checked);
        })
    }
    .width('100%')
    .padding({ top: 10, bottom: 10 })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  private optionChipBuilder(label: string, selected: boolean, onClick: () => void) {
    Button(label)
      .type(ButtonType.Capsule)
      .height(34)
      .fontSize(13)
      .fontWeight(selected ? FontWeight.Medium : FontWeight.Normal)
      .fontColor(selected ? Color.White : $r('app.color.azahar_text_primary'))
      .backgroundColor(selected ? $r('app.color.azahar_accent') : $r('app.color.azahar_input_bg'))
      .layoutWeight(1)
      .onClick(() => {
        onClick();
      })
  }

  @Builder
  private saveDirRowBuilder(stat: SaveDirStat) {
    Row({ space: 10 }) {
      Column({ space: 2 }) {
        Text(stat.label)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.azahar_text_primary'))
        Text(stat.description)
          .fontSize(11)
          .fontColor($r('app.color.azahar_text_secondary'))
        Text(stat.displayPath)
          .fontSize(10)
          .fontColor($r('app.color.azahar_text_tertiary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      Column({ space: 2 }) {
        Text(stat.fileCount > 0 ? `${stat.fileCount} 个文件` : '暂无文件')
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor(stat.fileCount > 0
            ? $r('app.color.azahar_text_primary')
            : $r('app.color.azahar_text_tertiary'))
        Text(stat.fileCount > 0 ? formatFileSize(stat.totalBytes) : '0 B')
          .fontSize(11)
          .fontColor($r('app.color.azahar_text_secondary'))
      }
      .alignItems(HorizontalAlign.End)
    }
    .width('100%')
    .padding({ top: 8, bottom: 8 })
    .alignItems(VerticalAlign.Center)
  }

  build() {
    Column() {
      // Native-style top navigation bar
      Row({ space: 10 }) {
        Button({ type: ButtonType.Circle }) {
          Text('‹')
            .fontSize(24)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.azahar_text_primary'))
            .offset({ y: -1 })
        }
        .width(38)
        .height(38)
        .backgroundColor($r('app.color.azahar_card_bg'))
        .accessibilityText('返回游戏库')
        .onClick(() => {
          this.navigateBack();
        })

        Text('设置')
          .fontSize(22)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.azahar_text_primary'))

        Blank()
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: this.topAvoidVp + 10, bottom: 10 })
      .alignItems(VerticalAlign.Center)

      Scroll() {
        Column({ space: 12 }) {
          // 1. Graphics Section
          Column({ space: 4 }) {
            this.sectionHeaderBuilder('图形', '部分选项下次启动游戏生效')

            Column({ space: 4 }) {
              // Graphics Backend
              Column({ space: 8 }) {
                Column({ space: 2 }) {
                  Text('渲染后端')
                    .fontSize(15)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.azahar_text_primary'))
                  Text('默认使用 Vulkan；如遇个别游戏画面异常可切回 OpenGL ES 3.2。')
                    .fontSize(12)
                    .lineHeight(17)
                    .fontColor($r('app.color.azahar_text_secondary'))
                }
                .width('100%')
                .alignItems(HorizontalAlign.Start)

                Row({ space: 8 }) {
                  this.optionChipBuilder(
                    'Vulkan（默认）',
                    this.graphicsBackend === GraphicsBackendValue.VULKAN,
                    () => {
                      this.handleSelectBackend(GraphicsBackendValue.VULKAN);
                    }
                  )
                  this.optionChipBuilder(
                    'OpenGL ES 3.2',
                    this.graphicsBackend === GraphicsBackendValue.GLES,
                    () => {
                      this.handleSelectBackend(GraphicsBackendValue.GLES);
                    }
                  )
                }
                .width('100%')
              }
              .width('100%')
              .padding({ top: 10, bottom: 10 })

              Divider().color($r('app.color.azahar_divider'))

              // Internal Resolution
              Column({ space: 8 }) {
                Column({ space: 2 }) {
                  Text('内部分辨率')
                    .fontSize(15)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.azahar_text_primary'))
                  Text('1x 原生优先保证 FastInterp 帧率与温控；2x 高清提升清晰度。')
                    .fontSize(12)
                    .lineHeight(17)
                    .fontColor($r('app.color.azahar_text_secondary'))
                }
                .width('100%')
                .alignItems(HorizontalAlign.Start)

                Row({ space: 8 }) {
                  this.optionChipBuilder(
                    '1x 原生（推荐）',
                    this.resolutionFactor === ResolutionFactorValue.NATIVE_1X,
                    () => {
                      this.handleSelectResolution(ResolutionFactorValue.NATIVE_1X);
                    }
                  )
                  this.optionChipBuilder(
                    '2x 高清',
                    this.resolutionFactor === ResolutionFactorValue.HD_2X,
                    () => {
                      this.handleSelectResolution(ResolutionFactorValue.HD_2X);
                    }
                  )
                }
                .width('100%')
              }
              .width('100%')
              .padding({ top: 10, bottom: 10 })

              Divider().color($r('app.color.azahar_divider'))

              this.toggleRowBuilder(
                '帧率限制',
                '默认开启，可稳定 3DS 原始运行节奏并有效控制发热与功耗',
                this.frameLimitEnabled,
                (checked: boolean) => {
                  this.handleToggleFrameLimit(checked);
                }
              )

              Divider().color($r('app.color.azahar_divider'))

              this.toggleRowBuilder(
                '异步着色器编译',
                isAsyncShaderEffective(this.graphicsBackend)
                  ? '仅对 Vulkan 生效，减少首次特效加载卡顿（重启游戏后生效）'
                  : '仅对 Vulkan 生效（当前 OpenGL ES 3.2 下自动关闭）',
                this.asyncShaderCompilation,
                (checked: boolean) => {
                  this.handleToggleAsyncShader(checked);
                }
              )

              Divider().color($r('app.color.azahar_divider'))

              this.toggleRowBuilder(
                '显示 FPS 性能浮窗',
                '在画面角落半透明显示实时帧率与当前渲染后端',
                this.showFpsOverlay,
                (checked: boolean) => {
                  this.handleToggleShowFps(checked);
                }
              )
            }
            .width('100%')
            .padding({ left: 14, right: 14, top: 4, bottom: 4 })
            .borderRadius(16)
            .backgroundColor($r('app.color.azahar_card_bg'))
          }
          .width('100%')

          // 2. Audio Section
          Column({ space: 4 }) {
            this.sectionHeaderBuilder('音频')

            Column() {
              this.toggleRowBuilder(
                '启用音频',
                '通过 OHAudio 低延迟输出游戏音频，与游戏内静音开关实时同步',
                this.audioEnabled,
                (checked: boolean) => {
                  this.handleToggleAudio(checked);
                }
              )
            }
            .width('100%')
            .padding({ left: 14, right: 14, top: 4, bottom: 4 })
            .borderRadius(16)
            .backgroundColor($r('app.color.azahar_card_bg'))
          }
          .width('100%')

          // 3. Controls & Display Section
          Column({ space: 4 }) {
            this.sectionHeaderBuilder('操控与显示')

            Column({ space: 4 }) {
              // Default Dual-screen Layout Preference
              Column({ space: 8 }) {
                Column({ space: 2 }) {
                  Text('默认双屏布局偏好')
                    .fontSize(15)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.azahar_text_primary'))
                  Text('与游戏内悬浮菜单共享，进入模拟页后自动应用。')
                    .fontSize(12)
                    .fontColor($r('app.color.azahar_text_secondary'))
                }
                .width('100%')
                .alignItems(HorizontalAlign.Start)

                Row({ space: 8 }) {
                  this.optionChipBuilder(
                    '自动',
                    this.defaultLayoutMode === ScreenLayoutModeValue.AUTO,
                    () => {
                      this.handleSelectDefaultLayout(ScreenLayoutModeValue.AUTO);
                    }
                  )
                  this.optionChipBuilder(
                    '竖屏上下',
                    this.defaultLayoutMode === ScreenLayoutModeValue.PORTRAIT_STACKED,
                    () => {
                      this.handleSelectDefaultLayout(ScreenLayoutModeValue.PORTRAIT_STACKED);
                    }
                  )
                }
                .width('100%')

                Row({ space: 8 }) {
                  this.optionChipBuilder(
                    '横屏并排',
                    this.defaultLayoutMode === ScreenLayoutModeValue.LANDSCAPE_SIDE_BY_SIDE,
                    () => {
                      this.handleSelectDefaultLayout(ScreenLayoutModeValue.LANDSCAPE_SIDE_BY_SIDE);
                    }
                  )
                  this.optionChipBuilder(
                    '横屏单屏聚焦',
                    this.defaultLayoutMode === ScreenLayoutModeValue.LANDSCAPE_SINGLE_SCREEN,
                    () => {
                      this.handleSelectDefaultLayout(ScreenLayoutModeValue.LANDSCAPE_SINGLE_SCREEN);
                    }
                  )
                }
                .width('100%')
              }
              .width('100%')
              .padding({ top: 10, bottom: 10 })

              Divider().color($r('app.color.azahar_divider'))

              // Virtual Pad Opacity Slider
              Column({ space: 6 }) {
                Row() {
                  Text('虚拟按键不透明度')
                    .fontSize(15)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.azahar_text_primary'))
                  Blank()
                  Text(`${Math.round(this.virtualPadOpacity * 100)}%`)
                    .fontSize(13)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.azahar_accent'))
                }
                .width('100%')

                Slider({
                  value: Math.round(this.virtualPadOpacity * 100),
                  min: Math.round(VIRTUAL_PAD_OPACITY_MIN * 100),
                  max: Math.round(VIRTUAL_PAD_OPACITY_MAX * 100),
                  step: 5,
                  style: SliderStyle.OutSet,
                })
                  .blockColor($r('app.color.azahar_accent'))
                  .selectedColor($r('app.color.azahar_accent'))
                  .trackColor($r('app.color.azahar_input_bg'))
                  .onChange((val: number) => {
                    this.handleChangePadOpacity(val / 100);
                  })
              }
              .width('100%')
              .padding({ top: 10, bottom: 6 })

              Divider().color($r('app.color.azahar_divider'))

              this.toggleRowBuilder(
                '触感反馈（轻震动）',
                '按下虚拟按键时提供轻量震动反馈',
                this.hapticFeedbackEnabled,
                (checked: boolean) => {
                  this.handleToggleHaptic(checked);
                }
              )

              Divider().color($r('app.color.azahar_divider'))

              this.toggleRowBuilder(
                '连接物理手柄自动隐藏虚拟按键',
                '检测到蓝牙或 USB 手柄输入时自动隐藏屏幕按键浮层',
                this.autoHidePadOnGamepad,
                (checked: boolean) => {
                  this.handleToggleAutoHideGamepad(checked);
                }
              )
            }
            .width('100%')
            .padding({ left: 14, right: 14, top: 4, bottom: 4 })
            .borderRadius(16)
            .backgroundColor($r('app.color.azahar_card_bg'))
          }
          .width('100%')

          // 4. Data Management Section
          Column({ space: 4 }) {
            this.sectionHeaderBuilder(
              '数据管理',
              this.saveOverview.totalFileCount > 0
                ? `共 ${this.saveOverview.totalFileCount} 个文件 · ${formatFileSize(this.saveOverview.totalBytes)}`
                : '沙箱存档为空'
            )

            Column({ space: 4 }) {
              // Save Directories Overview
              ForEach(this.saveOverview.items, (stat: SaveDirStat, index: number) => {
                Column() {
                  this.saveDirRowBuilder(stat)
                  if (index < this.saveOverview.items.length - 1) {
                    Divider().color($r('app.color.azahar_divider'))
                  }
                }
                .width('100%')
              }, (stat: SaveDirStat) => `${stat.key}_${stat.fileCount}_${stat.totalBytes}`)

              Divider().color($r('app.color.azahar_divider'))

              // Export Backup Button
              Column({ space: 8 }) {
                Button() {
                  Row({ space: 8 }) {
                    if (this.isExporting) {
                      LoadingProgress()
                        .width(16)
                        .height(16)
                        .color(Color.White)
                    }
                    Text(this.isExporting ? '正在打包导出...' : '导出存档备份 (.zip)')
                      .fontSize(14)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(Color.White)
                  }
                }
                .type(ButtonType.Capsule)
                .width('100%')
                .height(40)
                .backgroundColor($r('app.color.azahar_accent'))
                .enabled(!this.isExporting)
                .onClick(() => {
                  this.handleExportSaves();
                })

                Text('将非空的 sdmc、nand 与 states 目录打包为 .zip 备份并保存至您指定的公共目录，不会修改或删除沙箱原存档。')
                  .fontSize(11)
                  .lineHeight(16)
                  .fontColor($r('app.color.azahar_text_secondary'))
                  .width('100%')
              }
              .width('100%')
              .padding({ top: 10, bottom: 10 })

              Divider().color($r('app.color.azahar_divider'))

              // Clear Local Game Library Index
              Row({ space: 12 }) {
                Column({ space: 3 }) {
                  Text('清空本地游戏库索引')
                    .fontSize(15)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.azahar_danger'))
                  Text(`当前已索引 ${this.libraryEntryCount} 款游戏 · 仅清除列表与图标缓存，不删除磁盘原 ROM`)
                    .fontSize(12)
                    .lineHeight(17)
                    .fontColor($r('app.color.azahar_text_secondary'))
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)

                Button(this.isClearingLibrary ? '清空中' : '清空')
                  .type(ButtonType.Capsule)
                  .height(32)
                  .padding({ left: 14, right: 14 })
                  .fontSize(13)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.azahar_danger'))
                  .backgroundColor($r('app.color.azahar_danger_soft'))
                  .enabled(!this.isClearingLibrary && this.libraryEntryCount > 0)
                  .onClick(() => {
                    this.confirmClearLibraryIndex();
                  })
              }
              .width('100%')
              .padding({ top: 10, bottom: 10 })
              .alignItems(VerticalAlign.Center)
            }
            .width('100%')
            .padding({ left: 14, right: 14, top: 4, bottom: 4 })
            .borderRadius(16)
            .backgroundColor($r('app.color.azahar_card_bg'))
          }
          .width('100%')

          // 5. About & Compliance Section
          Column({ space: 4 }) {
            this.sectionHeaderBuilder('关于与合规')

            Row({ space: 12 }) {
              Column({ space: 3 }) {
                Text('关于 Azahar')
                  .fontSize(15)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.azahar_text_primary'))
                Text('离线单机说明、开源许可声明（GPLv3+）与致谢')
                  .fontSize(12)
                  .fontColor($r('app.color.azahar_text_secondary'))
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)

              Text(this.appVersionLabel)
                .fontSize(13)
                .fontColor($r('app.color.azahar_text_secondary'))

              Text('›')
                .fontSize(20)
                .fontColor($r('app.color.azahar_text_tertiary'))
            }
            .width('100%')
            .padding({ left: 14, right: 14, top: 14, bottom: 14 })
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
            .onClick(() => {
              this.navigateToAbout();
            })
          }
          .width('100%')
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 4, bottom: this.bottomAvoidVp + 24 })
      }
      .width('100%')
      .layoutWeight(1)
      .scrollBar(BarState.Auto)
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.azahar_page_bg'))
  }
}
