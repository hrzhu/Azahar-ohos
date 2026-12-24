// Copyright 2026 Azahar for HarmonyOS NEXT Project
// SPDX-License-Identifier: GPL-3.0-or-later

import { common } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { fileIo as fs } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import azaharNapi, { LaunchResult, RuntimeStats } from 'libentry.so';
import { GameLibraryStore } from '../store/GameLibraryStore';
import {
  EmulationStateValue,
  GraphicsBackendValue,
  LaunchErrorCodeValue,
  getBackendShortLabel,
  getLaunchErrorMessage,
  getLaunchErrorTitle,
  isUriAccessErrorCode
} from '../utils/NativeContract';
import { openRomReadOnlyFd, OpenRomFdResult } from '../utils/RomManager';
import { EmulationRouteParams } from './Index';

const DOMAIN = 0xD001;
const TAG = 'AzaharEmuPage';

class EmulationSurfaceController extends XComponentController {
  private readonly backendTag: string;
  private readonly backendId: number;
  private readonly onReady: (backendId: number, surfaceId: string, width: number, height: number) => void;
  private readonly onChanged: () => void;

  constructor(
    backendTag: string,
    backendId: number,
    onReady: (backendId: number, surfaceId: string, width: number, height: number) => void,
    onChanged: () => void
  ) {
    super();
    this.backendTag = backendTag;
    this.backendId = backendId;
    this.onReady = onReady;
    this.onChanged = onChanged;
  }

  onSurfaceCreated(surfaceId: string): void {
    const rect: SurfaceRect = this.getXComponentSurfaceRect();
    const width: number = Math.max(1, Math.round(rect.surfaceWidth));
    const height: number = Math.max(1, Math.round(rect.surfaceHeight));
    hilog.info(DOMAIN, TAG, '[%{public}s] onSurfaceCreated id=%{public}s %{public}dx%{public}d',
      this.backendTag, surfaceId, width, height);
    azaharNapi.onSurfaceCreated(surfaceId, width, height);
    this.onReady(this.backendId, surfaceId, width, height);
  }

  onSurfaceChanged(surfaceId: string, rect: SurfaceRect): void {
    const width: number = Math.max(1, Math.round(rect.surfaceWidth));
    const height: number = Math.max(1, Math.round(rect.surfaceHeight));
    hilog.info(DOMAIN, TAG, '[%{public}s] onSurfaceChanged id=%{public}s %{public}dx%{public}d',
      this.backendTag, surfaceId, width, height);
    azaharNapi.onSurfaceChanged(surfaceId, width, height);
    this.onChanged();
  }

  onSurfaceDestroyed(surfaceId: string): void {
    hilog.info(DOMAIN, TAG, '[%{public}s] onSurfaceDestroyed id=%{public}s',
      this.backendTag, surfaceId);
    azaharNapi.onSurfaceDestroyed(surfaceId);
    this.onChanged();
  }
}

@Entry
@Component
struct EmulationPage {
  @State gameTitle: string = 'Azahar';
  @State activeBackend: number = GraphicsBackendValue.VULKAN;
  @State runnerState: number = EmulationStateValue.IDLE;
  @State isMuted: boolean = false;
  @State toolbarExpanded: boolean = true;
  @State systemFps: number = 0;
  @State gameFps: number = 0;
  @State emulationSpeed: number = 0;
  @State statusText: string = '正在准备渲染画面...';
  @State topAvoidVp: number = 12;
  @State bottomAvoidVp: number = 8;
  @State sideAvoidVp: number = 12;
  @State isLaunching: boolean = false;

  private gameId: string = '';
  private romUri: string = '';
  private romFileName: string = '';
  private isSandbox: boolean = false;
  private uriAuthPersisted: boolean = false;

  private pollTimerId: number = -1;
  private mainWindow: window.Window | null = null;
  private avoidAreaHandler: ((options: window.AvoidAreaOptions) => void) | null = null;
  private pendingAutoLaunch: boolean = true;
  private isExiting: boolean = false;
  private hasPlayedMarked: boolean = false;
  private errorDialogOpen: boolean = false;

  private readonly store: GameLibraryStore = GameLibraryStore.getInstance();

  private vulkanCtrl: EmulationSurfaceController = new EmulationSurfaceController(
    'Vulkan',
    GraphicsBackendValue.VULKAN,
    (backendId: number) => {
      this.handleSurfaceReady(backendId);
    },
    () => {
      this.refreshStats();
    }
  );

  private glesCtrl: EmulationSurfaceController = new EmulationSurfaceController(
    'GLES3.2',
    GraphicsBackendValue.GLES,
    (backendId: number) => {
      this.handleSurfaceReady(backendId);
    },
    () => {
      this.refreshStats();
    }
  );

  aboutToAppear(): void {
    this.readRouteParams();
    // Default to Vulkan (2) when entering EmulationPage
    try {
      azaharNapi.setGraphicsBackend(GraphicsBackendValue.VULKAN);
      this.activeBackend = GraphicsBackendValue.VULKAN;
      this.isMuted = azaharNapi.isAudioMuted();
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'Init backend/audio state failed: %{public}s', JSON.stringify(err));
    }

    this.enterImmersiveMode();
    this.startStatsPolling();
  }

  aboutToDisappear(): void {
    this.stopStatsPolling();
    if (!this.isExiting) {
      this.stopEmulationSafely();
    }
    this.restoreSystemBars();
  }

  onBackPress(): boolean {
    this.safeExit();
    return true;
  }

  private getAbilityContext(): common.UIAbilityContext | null {
    try {
      return this.getUIContext().getHostContext() as common.UIAbilityContext;
    } catch {
      return null;
    }
  }

  private readRouteParams(): void {
    try {
      const raw: Object = this.getUIContext().getRouter().getParams();
      if (raw !== undefined && raw !== null) {
        const params: EmulationRouteParams = raw as EmulationRouteParams;
        this.gameId = params.gameId ?? '';
        this.romUri = params.uri ?? '';
        this.romFileName = params.fileName ?? '';
        this.gameTitle = params.title !== undefined && params.title.length > 0 ? params.title : 'Azahar';
        this.isSandbox = params.isSandbox === true;
        this.uriAuthPersisted = params.uriAuthPersisted === true;
      }
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'Failed to read route params: %{public}s', JSON.stringify(err));
    }
  }

  private enterImmersiveMode(): void {
    const ctx: common.UIAbilityContext | null = this.getAbilityContext();
    if (ctx === null) {
      return;
    }
    window.getLastWindow(ctx).then((win: window.Window) => {
      this.mainWindow = win;
      try {
        win.setWindowLayoutFullScreen(true);
        win.setWindowSystemBarEnable([]);
      } catch (err) {
        hilog.warn(DOMAIN, TAG, 'setWindowLayoutFullScreen/SystemBar failed: %{public}s', JSON.stringify(err));
      }
      this.updateAvoidInsets(win);
      this.avoidAreaHandler = (options: window.AvoidAreaOptions) => {
        if (options.type === window.AvoidAreaType.TYPE_CUTOUT ||
          options.type === window.AvoidAreaType.TYPE_SYSTEM ||
          options.type === window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR) {
          this.updateAvoidInsets(win);
        }
      };
      win.on('avoidAreaChange', this.avoidAreaHandler);
    }).catch((err: Object) => {
      hilog.warn(DOMAIN, TAG, 'getLastWindow failed: %{public}s', JSON.stringify(err));
    });
  }

  private restoreSystemBars(): void {
    if (this.mainWindow !== null) {
      if (this.avoidAreaHandler !== null) {
        try {
          this.mainWindow.off('avoidAreaChange', this.avoidAreaHandler);
        } catch {
          // Ignore error
        }
        this.avoidAreaHandler = null;
      }
      try {
        this.mainWindow.setWindowSystemBarEnable(['status', 'navigation']);
        this.mainWindow.setWindowLayoutFullScreen(false);
      } catch {
        // Ignore error
      }
      this.mainWindow = null;
    }
  }

  private updateAvoidInsets(win: window.Window): void {
    try {
      const uiCtx = this.getUIContext();
      const cutout: window.AvoidArea = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_CUTOUT);
      const nav: window.AvoidArea = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR);
      const sys: window.AvoidArea = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
      const topPx: number = Math.max(cutout.topRect.height, sys.topRect.height > 0 ? Math.min(cutout.topRect.height, sys.topRect.height) : 0);
      const bottomPx: number = nav.bottomRect.height;
      const sidePx: number = Math.max(cutout.leftRect.width, cutout.rightRect.width);
      this.topAvoidVp = Math.max(8, uiCtx.px2vp(topPx));
      this.bottomAvoidVp = Math.max(6, uiCtx.px2vp(bottomPx));
      this.sideAvoidVp = Math.max(12, uiCtx.px2vp(sidePx));
    } catch {
      this.topAvoidVp = 12;
      this.bottomAvoidVp = 8;
      this.sideAvoidVp = 12;
    }
  }

  private startStatsPolling(): void {
    this.stopStatsPolling();
    this.refreshStats();
    this.pollTimerId = setInterval(() => {
      this.refreshStats();
    }, 500);
  }

  private stopStatsPolling(): void {
    if (this.pollTimerId !== -1) {
      clearInterval(this.pollTimerId);
      this.pollTimerId = -1;
    }
  }

  private refreshStats(): void {
    try {
      const stats: RuntimeStats = azaharNapi.getRuntimeStats();
      this.runnerState = stats.state;
      this.isMuted = azaharNapi.isAudioMuted();
      this.systemFps = stats.systemFps;
      this.gameFps = stats.gameFps;
      this.emulationSpeed = stats.emulationSpeed;
      this.statusText = stats.statusText;
    } catch {
      // Ignore stats error during teardown
    }
  }

  private handleSurfaceReady(backendId: number): void {
    if (this.isExiting || backendId !== this.activeBackend) {
      return;
    }
    this.refreshStats();
    if (this.pendingAutoLaunch) {
      this.pendingAutoLaunch = false;
      this.launchCurrentRom();
    }
  }

  private async launchCurrentRom(): Promise<void> {
    if (this.isExiting || this.isLaunching) {
      return;
    }
    this.isLaunching = true;
    try {
      await this.launchCurrentRomInner();
    } finally {
      this.isLaunching = false;
    }
  }

  private async launchCurrentRomInner(): Promise<void> {
    if (this.isExiting) {
      return;
    }
    if (this.romUri.length === 0) {
      this.showLaunchErrorDialog(LaunchErrorCodeValue.INVALID_ARGUMENT, '缺少有效的 ROM 路径参数。');
      return;
    }

    let launchRes: LaunchResult;
    if (this.isSandbox) {
      launchRes = azaharNapi.startEmulationPath(this.romUri);
    } else {
      const opened: OpenRomFdResult = await openRomReadOnlyFd(
        this.romUri,
        this.uriAuthPersisted,
        false
      );
      if (!opened.ok || opened.file === null) {
        if (this.gameId.length > 0 && opened.uriPermissionExpired) {
          await this.store.markUriInvalid(this.gameId, true);
        }
        this.showLaunchErrorDialog(opened.errorCode, opened.errorMessage);
        return;
      }
      try {
        // CoreRunner::StartWithFd duplicates fd internally via dup(fd); safe to close right after return
        launchRes = azaharNapi.startEmulationFd(opened.fd, this.romFileName);
      } finally {
        try {
          fs.closeSync(opened.file);
        } catch {
          // Ignore close error
        }
      }
    }

    this.refreshStats();
    if (!launchRes.ok) {
      if (this.gameId.length > 0 && isUriAccessErrorCode(launchRes.code) && !this.isSandbox) {
        await this.store.markUriInvalid(this.gameId, true);
      }
      this.showLaunchErrorDialog(launchRes.code, launchRes.message);
      return;
    }

    if (!this.hasPlayedMarked && this.gameId.length > 0) {
      this.hasPlayedMarked = true;
      await this.store.markPlayed(this.gameId);
    }
  }

  private handleTogglePause(): void {
    if (this.runnerState === EmulationStateValue.RUNNING) {
      azaharNapi.pauseEmulation();
    } else if (this.runnerState === EmulationStateValue.PAUSED) {
      azaharNapi.resumeEmulation();
    }
    this.refreshStats();
  }

  private async handleRestart(): Promise<void> {
    if (this.isLaunching || this.isExiting || this.runnerState === EmulationStateValue.STOPPING) {
      return;
    }
    this.isLaunching = true;
    try {
      // CoreRunner::Restart() preserves active_owned_fd_ (fd:// dup) and IOFile seeks to 0 on reopen
      const res: LaunchResult = azaharNapi.restartEmulation();
      if (res.ok) {
        this.refreshStats();
        this.showToast('已重启模拟');
        return;
      }
      // Fallback: if session fd is unavailable, reopen URI cleanly and restart via startEmulationFd
      if (res.code === LaunchErrorCodeValue.BUSY_OR_INVALID_STATE ||
        res.code === LaunchErrorCodeValue.INVALID_FD) {
        azaharNapi.stopEmulation();
        await this.launchCurrentRomInner();
        return;
      }
      this.showLaunchErrorDialog(res.code, res.message);
    } finally {
      this.isLaunching = false;
      this.refreshStats();
    }
  }

  private handleToggleMute(): void {
    const nextMuted: boolean = !this.isMuted;
    azaharNapi.setAudioMuted(nextMuted);
    this.isMuted = azaharNapi.isAudioMuted();
    this.showToast(this.isMuted ? '已静音' : '已恢复音频');
  }

  private handleSwitchBackend(targetBackend: number): void {
    if (this.activeBackend === targetBackend ||
      this.isExiting ||
      this.runnerState === EmulationStateValue.STOPPING) {
      return;
    }
    hilog.info(DOMAIN, TAG, 'Switching backend to %{public}s (recreating XComponent Surface)',
      getBackendShortLabel(targetBackend));
    this.stopEmulationSafely();
    this.pendingAutoLaunch = true;
    azaharNapi.setGraphicsBackend(targetBackend);
    // Changing activeBackend recreates the XComponent Surface cleanly to avoid BufferQueue residue
    this.activeBackend = targetBackend;
    this.statusText = `正在切换至 ${getBackendShortLabel(targetBackend)}...`;
  }

  private stopEmulationSafely(): void {
    try {
      azaharNapi.stopEmulation();
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'Error stopping emulation: %{public}s', JSON.stringify(err));
    }
  }

  private safeExit(): void {
    if (this.isExiting) {
      return;
    }
    this.isExiting = true;
    this.pendingAutoLaunch = false;
    this.stopStatsPolling();
    this.stopEmulationSafely();
    this.restoreSystemBars();
    try {
      this.getUIContext().getRouter().back();
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'Router back failed: %{public}s', JSON.stringify(err));
    }
  }

  private showToast(message: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({
        message: message,
        duration: 1800,
      });
    } catch {
      // Ignore
    }
  }

  private showLaunchErrorDialog(code: number, rawMessage: string): void {
    if (this.errorDialogOpen || this.isExiting) {
      return;
    }
    this.errorDialogOpen = true;
    const title: string = getLaunchErrorTitle(code);
    const message: string = getLaunchErrorMessage(code, rawMessage);
    const otherBackend: number = this.activeBackend === GraphicsBackendValue.VULKAN
      ? GraphicsBackendValue.GLES
      : GraphicsBackendValue.VULKAN;

    try {
      if (code === LaunchErrorCodeValue.GRAPHICS_INIT_FAILED) {
        this.getUIContext().showAlertDialog({
          title: title,
          message: message,
          autoCancel: false,
          alignment: DialogAlignment.Center,
          primaryButton: {
            value: '返回游戏库',
            fontColor: $r('app.color.azahar_text_secondary'),
            action: () => {
              this.errorDialogOpen = false;
              this.safeExit();
            },
          },
          secondaryButton: {
            value: `切换 ${getBackendShortLabel(otherBackend)}`,
            fontColor: $r('app.color.azahar_accent'),
            action: () => {
              this.errorDialogOpen = false;
              this.handleSwitchBackend(otherBackend);
            },
          },
        });
      } else {
        this.getUIContext().showAlertDialog({
          title: title,
          message: message,
          autoCancel: false,
          alignment: DialogAlignment.Center,
          confirm: {
            value: '返回游戏库',
            fontColor: $r('app.color.azahar_accent'),
            action: () => {
              this.errorDialogOpen = false;
              this.safeExit();
            },
          },
        });
      }
    } catch {
      this.errorDialogOpen = false;
      this.safeExit();
    }
  }

  private isPaused(): boolean {
    return this.runnerState === EmulationStateValue.PAUSED;
  }

  private isActiveSession(): boolean {
    return this.runnerState === EmulationStateValue.RUNNING ||
      this.runnerState === EmulationStateValue.PAUSED;
  }

  build() {
    Stack({ alignContent: Alignment.Top }) {
      // Fullscreen dual-backend XComponent viewport (recreates Surface on backend switch)
      if (this.activeBackend === GraphicsBackendValue.VULKAN) {
        XComponent({
          type: XComponentType.SURFACE,
          controller: this.vulkanCtrl,
        })
          .id('azahar_emu_xcomponent_vk')
          .width('100%')
          .height('100%')
      } else {
        XComponent({
          type: XComponentType.SURFACE,
          controller: this.glesCtrl,
        })
          .id('azahar_emu_xcomponent_gles')
          .width('100%')
          .height('100%')
      }

      // Collapsible Top Verification Toolbar
      Column({ space: 6 }) {
        if (this.toolbarExpanded) {
          Column({ space: 8 }) {
            // Row 1: Safe exit, game title, collapse toggle
            Row({ space: 8 }) {
              Button('退出')
                .type(ButtonType.Capsule)
                .height(30)
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor(Color.White)
                .backgroundColor('#55E84026')
                .onClick(() => {
                  this.safeExit();
                })

              Text(this.gameTitle)
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor(Color.White)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)

              Button('收起 ▲')
                .type(ButtonType.Capsule)
                .height(28)
                .fontSize(11)
                .fontColor('#CCFFFFFF')
                .backgroundColor('#33FFFFFF')
                .onClick(() => {
                  this.getUIContext().animateTo({ duration: 180, curve: Curve.EaseOut }, () => {
                    this.toolbarExpanded = false;
                  });
                })
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)

            // Row 2: Live telemetry status strip
            Row({ space: 8 }) {
              Text(getBackendShortLabel(this.activeBackend))
                .fontSize(10)
                .fontWeight(FontWeight.Bold)
                .fontColor('#FFFFFF')
                .backgroundColor('#55317AF7')
                .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                .borderRadius(4)

              Text(`Game ${this.gameFps.toFixed(1)} · Sys ${this.systemFps.toFixed(1)} FPS`)
                .fontSize(11)
                .fontColor('#E5FFFFFF')

              Text(`${this.emulationSpeed.toFixed(0)}%`)
                .fontSize(11)
                .fontWeight(FontWeight.Medium)
                .fontColor('#7DD3FC')

              Blank()

              Text(this.isLaunching ? '加载中...' : (this.isPaused() ? '已暂停' : (this.isActiveSession() ? '运行中' : '空闲')))
                .fontSize(11)
                .fontColor('#B3FFFFFF')
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)

            // Row 3: Phase 2 controls (Pause/Resume, Restart, Mute, Backend switch)
            Row({ space: 6 }) {
              Button(this.isPaused() ? '继续' : '暂停')
                .type(ButtonType.Capsule)
                .height(30)
                .fontSize(12)
                .fontColor(Color.White)
                .backgroundColor(this.isPaused() ? '#66317AF7' : '#33FFFFFF')
                .enabled(this.isActiveSession() && !this.isLaunching)
                .layoutWeight(1)
                .onClick(() => {
                  this.handleTogglePause();
                })

              Button('重启')
                .type(ButtonType.Capsule)
                .height(30)
                .fontSize(12)
                .fontColor(Color.White)
                .backgroundColor('#33FFFFFF')
                .enabled(!this.isLaunching && this.runnerState !== EmulationStateValue.STOPPING)
                .layoutWeight(1)
                .onClick(() => {
                  this.handleRestart();
                })

              Button(this.isMuted ? '已静音' : '音频开')
                .type(ButtonType.Capsule)
                .height(30)
                .fontSize(12)
                .fontColor(Color.White)
                .backgroundColor(this.isMuted ? '#55D97706' : '#33FFFFFF')
                .layoutWeight(1)
                .onClick(() => {
                  this.handleToggleMute();
                })

              Button(this.activeBackend === GraphicsBackendValue.VULKAN ? '切 GLES' : '切 VK')
                .type(ButtonType.Capsule)
                .height(30)
                .fontSize(12)
                .fontColor(Color.White)
                .backgroundColor('#44317AF7')
                .enabled(!this.isLaunching && this.runnerState !== EmulationStateValue.STOPPING)
                .layoutWeight(1)
                .onClick(() => {
                  const target: number = this.activeBackend === GraphicsBackendValue.VULKAN
                    ? GraphicsBackendValue.GLES
                    : GraphicsBackendValue.VULKAN;
                  this.handleSwitchBackend(target);
                })
            }
            .width('100%')
          }
          .width('100%')
          .padding({ left: 12, right: 12, top: 10, bottom: 10 })
          .borderRadius(14)
          .backgroundColor('#B314161A')
        } else {
          // Collapsed compact pill showing FPS & backend
          Row({ space: 8 }) {
            Text(`${getBackendShortLabel(this.activeBackend)} · ${this.gameFps.toFixed(0)} FPS · ${this.emulationSpeed.toFixed(0)}%`)
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontColor('#E5FFFFFF')
            Text('▼ 工具栏')
              .fontSize(11)
              .fontColor('#B3FFFFFF')
          }
          .padding({ left: 12, right: 12, top: 6, bottom: 6 })
          .borderRadius(16)
          .backgroundColor('#8C14161A')
          .onClick(() => {
            this.getUIContext().animateTo({ duration: 180, curve: Curve.EaseOut }, () => {
              this.toolbarExpanded = true;
            });
          })
        }
      }
      .width('100%')
      .padding({
        left: this.sideAvoidVp,
        right: this.sideAvoidVp,
        top: this.topAvoidVp,
      })
      .alignItems(HorizontalAlign.Center)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Color.Black)
  }
}
