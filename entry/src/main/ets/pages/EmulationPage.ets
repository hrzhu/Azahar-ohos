// Copyright 2026 Azahar for HarmonyOS NEXT Project
// SPDX-License-Identifier: GPL-3.0-or-later

import { common } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { fileIo as fs } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import azaharNapi, {
  LaunchResult,
  RuntimeStats,
  ScreenLayoutMetrics
} from 'libentry.so';
import {
  ControlPreferences,
  ControlPreferencesStore,
  VIRTUAL_PAD_OPACITY_DEFAULT
} from '../store/ControlPreferencesStore';
import { GameLibraryStore } from '../store/GameLibraryStore';
import {
  EmulationStateValue,
  GraphicsBackendValue,
  LaunchErrorCodeValue,
  ScreenLayoutModeValue,
  getBackendShortLabel,
  getLaunchErrorMessage,
  getLaunchErrorTitle,
  isGamepadKeyCode,
  isUriAccessErrorCode
} from '../utils/NativeContract';
import { openRomReadOnlyFd, OpenRomFdResult } from '../utils/RomManager';
import { EmulationRouteParams } from './Index';
import { FpsOverlay } from '../components/FpsOverlay';
import { VirtualPad } from '../components/VirtualPad';

const DOMAIN = 0xD001;
const TAG = 'AzaharEmuPage';

class EmulationSurfaceController extends XComponentController {
  private readonly backendTag: string;
  private readonly backendId: number;
  private readonly onReady: (backendId: number, surfaceId: string, width: number, height: number) => void;
  private readonly onChanged: (width: number, height: number) => void;
  private readonly onDestroyed: () => void;

  constructor(
    backendTag: string,
    backendId: number,
    onReady: (backendId: number, surfaceId: string, width: number, height: number) => void,
    onChanged: (width: number, height: number) => void,
    onDestroyed: () => void
  ) {
    super();
    this.backendTag = backendTag;
    this.backendId = backendId;
    this.onReady = onReady;
    this.onChanged = onChanged;
    this.onDestroyed = onDestroyed;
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
    this.onChanged(width, height);
  }

  onSurfaceDestroyed(surfaceId: string): void {
    hilog.info(DOMAIN, TAG, '[%{public}s] onSurfaceDestroyed id=%{public}s',
      this.backendTag, surfaceId);
    azaharNapi.onSurfaceDestroyed(surfaceId);
    this.onDestroyed();
  }
}

@Entry
@Component
struct EmulationPage {
  @State gameTitle: string = 'Azahar';
  @State activeBackend: number = GraphicsBackendValue.VULKAN;
  @State runnerState: number = EmulationStateValue.IDLE;
  @State isMuted: boolean = false;
  @State systemFps: number = 0;
  @State gameFps: number = 0;
  @State emulationSpeed: number = 0;
  @State statusText: string = '正在准备渲染画面...';
  @State isLaunching: boolean = false;

  // Screen geometry, orientation & safe area insets (vp for UI, px for C++ XComponent)
  @State isLandscape: boolean = false;
  @State topAvoidVp: number = 12;
  @State bottomAvoidVp: number = 8;
  @State leftAvoidVp: number = 12;
  @State rightAvoidVp: number = 12;
  @State componentWidthVp: number = 0;
  @State componentHeightVp: number = 0;
  @State surfaceWidthPx: number = 0;
  @State surfaceHeightPx: number = 0;

  // Dual-screen layout & control preferences
  @State portraitLayoutMode: number = ScreenLayoutModeValue.AUTO;
  @State landscapeLayoutMode: number = ScreenLayoutModeValue.AUTO;
  @State swapScreen: boolean = false;
  @State effectiveLayoutMode: number = ScreenLayoutModeValue.PORTRAIT_STACKED;
  @State layoutMetrics: ScreenLayoutMetrics | null = null;
  @State virtualPadOpacity: number = VIRTUAL_PAD_OPACITY_DEFAULT;
  @State hapticFeedbackEnabled: boolean = true;
  @State autoHidePadOnGamepad: boolean = true;
  @State showFpsOverlay: boolean = true;

  // In-game menu & virtual pad visibility state
  @State menuVisible: boolean = false;
  @State virtualPadUserVisible: boolean = true;
  @State virtualPadAutoHidden: boolean = false;
  @State gamepadConnectedCount: number = 0;
  @State activeGamepadName: string = '';

  private safeTopPx: number = 0;
  private safeBottomPx: number = 0;
  private safeLeftPx: number = 0;
  private safeRightPx: number = 0;
  private manualShowPadTimestampMs: number = 0;
  private lastSeenGamepadInputMs: number = 0;

  private gameId: string = '';
  private romUri: string = '';
  private romFileName: string = '';
  private isSandbox: boolean = false;
  private uriAuthPersisted: boolean = false;

  private pollTimerId: number = -1;
  private mainWindow: window.Window | null = null;
  private avoidAreaHandler: ((options: window.AvoidAreaOptions) => void) | null = null;
  private windowSizeHandler: ((size: window.Size) => void) | null = null;
  private pendingAutoLaunch: boolean = true;
  private isExiting: boolean = false;
  private hasPlayedMarked: boolean = false;
  private errorDialogOpen: boolean = false;
  private activeScreenTouchFingerId: number = -1;

  private readonly libraryStore: GameLibraryStore = GameLibraryStore.getInstance();
  private readonly controlStore: ControlPreferencesStore = ControlPreferencesStore.getInstance();

  private vulkanCtrl: EmulationSurfaceController = new EmulationSurfaceController(
    'Vulkan',
    GraphicsBackendValue.VULKAN,
    (backendId: number, _surfaceId: string, width: number, height: number) => {
      this.handleSurfaceReady(backendId, width, height);
    },
    (width: number, height: number) => {
      this.handleSurfaceResized(width, height);
    },
    () => {
      this.releaseBottomScreenTouch();
      this.refreshStats();
    }
  );

  private glesCtrl: EmulationSurfaceController = new EmulationSurfaceController(
    'GLES3.2',
    GraphicsBackendValue.GLES,
    (backendId: number, _surfaceId: string, width: number, height: number) => {
      this.handleSurfaceReady(backendId, width, height);
    },
    (width: number, height: number) => {
      this.handleSurfaceResized(width, height);
    },
    () => {
      this.releaseBottomScreenTouch();
      this.refreshStats();
    }
  );

  aboutToAppear(): void {
    this.readRouteParams();
    try {
      azaharNapi.setGraphicsBackend(GraphicsBackendValue.VULKAN);
      this.activeBackend = GraphicsBackendValue.VULKAN;
      this.isMuted = azaharNapi.isAudioMuted();
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'Init backend/audio state failed: %{public}s', JSON.stringify(err));
    }

    this.loadControlPreferences();
    this.enterImmersiveAndRotationMode();
    this.startStatsPolling();
  }

  onPageShow(): void {
    if (!this.menuVisible) {
      this.requestRootFocus();
    }
  }

  aboutToDisappear(): void {
    this.stopStatsPolling();
    this.releaseBottomScreenTouch();
    try {
      azaharNapi.resetAllInputs();
    } catch {
      // Ignore input reset failure during teardown
    }
    if (!this.isExiting) {
      this.stopEmulationSafely();
    }
    this.restoreWindowAndOrientation();
  }

  onBackPress(): boolean {
    if (this.menuVisible) {
      this.closeMenuAndResume();
      return true;
    }
    this.openMenuAndPause();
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

  private async loadControlPreferences(): Promise<void> {
    const ctx: common.UIAbilityContext | null = this.getAbilityContext();
    if (ctx === null) {
      return;
    }
    const prefs: ControlPreferences = await this.controlStore.init(ctx);
    this.portraitLayoutMode = prefs.portraitLayoutMode;
    this.landscapeLayoutMode = prefs.landscapeLayoutMode;
    this.swapScreen = prefs.swapScreen;
    this.virtualPadOpacity = prefs.virtualPadOpacity;
    this.hapticFeedbackEnabled = prefs.hapticFeedbackEnabled;
    this.autoHidePadOnGamepad = prefs.autoHidePadOnGamepad;
    this.showFpsOverlay = prefs.showFpsOverlay;

    this.controlStore.replayGamepadMappingToNative();
    this.applyScreenLayoutToNative();
  }

  private enterImmersiveAndRotationMode(): void {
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

      // Allow dynamic portrait/landscape rotation while respecting system rotation lock
      try {
        win.setPreferredOrientation(window.Orientation.AUTO_ROTATION_UNSPECIFIED).catch(() => {
          try {
            win.setPreferredOrientation(window.Orientation.AUTO_ROTATION_RESTRICTED).catch(() => {});
          } catch {
            // Ignore fallback orientation failure
          }
        });
      } catch (err) {
        hilog.warn(DOMAIN, TAG, 'setPreferredOrientation failed: %{public}s', JSON.stringify(err));
      }

      try {
        const props: window.WindowProperties = win.getWindowProperties();
        if (props.windowRect.width > 0 && props.windowRect.height > 0) {
          this.isLandscape = props.windowRect.width > props.windowRect.height;
        }
      } catch {
        // Ignore window properties read failure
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

      this.windowSizeHandler = (size: window.Size) => {
        if (size.width > 0 && size.height > 0) {
          this.isLandscape = size.width > size.height;
          this.updateAvoidInsets(win);
        }
      };
      win.on('windowSizeChange', this.windowSizeHandler);
    }).catch((err: Object) => {
      hilog.warn(DOMAIN, TAG, 'getLastWindow failed: %{public}s', JSON.stringify(err));
    });
  }

  private restoreWindowAndOrientation(): void {
    if (this.mainWindow !== null) {
      if (this.avoidAreaHandler !== null) {
        try {
          this.mainWindow.off('avoidAreaChange', this.avoidAreaHandler);
        } catch {
          // Ignore
        }
        this.avoidAreaHandler = null;
      }
      if (this.windowSizeHandler !== null) {
        try {
          this.mainWindow.off('windowSizeChange', this.windowSizeHandler);
        } catch {
          // Ignore
        }
        this.windowSizeHandler = null;
      }
      try {
        this.mainWindow.setPreferredOrientation(window.Orientation.UNSPECIFIED).catch(() => {});
      } catch {
        // Ignore
      }
      try {
        this.mainWindow.setWindowSystemBarEnable(['status', 'navigation']);
        this.mainWindow.setWindowLayoutFullScreen(false);
      } catch {
        // Ignore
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

      const cutoutTopPx: number = cutout.topRect.height > 0
        ? (cutout.topRect.top + cutout.topRect.height)
        : 0;
      const cutoutBottomPx: number = cutout.bottomRect.height > 0 ? cutout.bottomRect.height : 0;
      const cutoutLeftPx: number = cutout.leftRect.width > 0
        ? (cutout.leftRect.left + cutout.leftRect.width)
        : 0;
      const cutoutRightPx: number = cutout.rightRect.width > 0 ? cutout.rightRect.width : 0;

      // In immersive mode system bar is hidden; still protect against top/side cutouts and bottom gesture pill
      const topPx: number = Math.max(cutoutTopPx, sys.topRect.height > 0 && cutoutTopPx === 0 ? 0 : cutoutTopPx);
      const bottomPx: number = Math.max(cutoutBottomPx, nav.bottomRect.height);
      const leftPx: number = Math.max(cutoutLeftPx, nav.leftRect.width);
      const rightPx: number = Math.max(cutoutRightPx, nav.rightRect.width);

      this.safeTopPx = Math.max(0, Math.round(topPx));
      this.safeBottomPx = Math.max(0, Math.round(bottomPx));
      this.safeLeftPx = Math.max(0, Math.round(leftPx));
      this.safeRightPx = Math.max(0, Math.round(rightPx));

      this.topAvoidVp = Math.max(8, uiCtx.px2vp(this.safeTopPx));
      this.bottomAvoidVp = Math.max(8, uiCtx.px2vp(this.safeBottomPx));
      this.leftAvoidVp = Math.max(10, uiCtx.px2vp(this.safeLeftPx));
      this.rightAvoidVp = Math.max(10, uiCtx.px2vp(this.safeRightPx));

      this.applyScreenLayoutToNative();
    } catch {
      this.safeTopPx = 0;
      this.safeBottomPx = 0;
      this.safeLeftPx = 0;
      this.safeRightPx = 0;
      this.topAvoidVp = 12;
      this.bottomAvoidVp = 8;
      this.leftAvoidVp = 12;
      this.rightAvoidVp = 12;
    }
  }

  private getCurrentDesiredLayoutMode(): number {
    return this.isLandscape ? this.landscapeLayoutMode : this.portraitLayoutMode;
  }

  private applyScreenLayoutToNative(): void {
    try {
      const mode: number = this.getCurrentDesiredLayoutMode();
      const metrics: ScreenLayoutMetrics = azaharNapi.setScreenLayout(
        mode,
        this.swapScreen,
        this.safeTopPx,
        this.safeBottomPx,
        this.safeLeftPx,
        this.safeRightPx
      );
      this.layoutMetrics = metrics;
      this.effectiveLayoutMode = metrics.effectiveMode;
      if (metrics.surfaceWidth > 0 && metrics.surfaceHeight > 0) {
        this.surfaceWidthPx = metrics.surfaceWidth;
        this.surfaceHeightPx = metrics.surfaceHeight;
      }
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'setScreenLayout failed: %{public}s', JSON.stringify(err));
    }
  }

  private handleSwapScreenToggle(): void {
    this.swapScreen = !this.swapScreen;
    this.releaseBottomScreenTouch();
    this.applyScreenLayoutToNative();
    this.controlStore.setSwapScreen(this.swapScreen).catch(() => {});
  }

  private requestRootFocus(): void {
    try {
      this.getUIContext().getFocusController().requestFocus('azahar_emu_root');
    } catch {
      // Ignore focus request errors before mount
    }
  }

  /**
   * Complete physical gamepad focus isolation:
   * While the in-game menu is closed, consume all gamepad D-Pad and button KeyEvents
   * at the root container before ArkUI focus traversal or back-navigation can act on them.
   * Game Controller Kit in C++ continues receiving physical gamepad input directly.
   */
  private handleRootKeyEvent(event: KeyEvent): boolean {
    if (!this.menuVisible && isGamepadKeyCode(event.keyCode)) {
      event.stopPropagation();
      return true;
    }
    return false;
  }

  /**
   * Converts XComponent-local vp touch coordinates to exact XComponent physical pixel (px)
   * coordinates matching `ScreenLayoutMetrics.bottomScreen` in C++.
   */
  private mapLocalVpToSurfacePx(localX: number, localY: number): [number, number] {
    const surfW: number = this.surfaceWidthPx > 0
      ? this.surfaceWidthPx
      : (this.layoutMetrics !== null ? this.layoutMetrics.surfaceWidth : 0);
    const surfH: number = this.surfaceHeightPx > 0
      ? this.surfaceHeightPx
      : (this.layoutMetrics !== null ? this.layoutMetrics.surfaceHeight : 0);

    if (this.componentWidthVp > 0 && this.componentHeightVp > 0 && surfW > 0 && surfH > 0) {
      const px: number = (localX * surfW) / this.componentWidthVp;
      const py: number = (localY * surfH) / this.componentHeightVp;
      return [px, py];
    }

    try {
      const uiCtx = this.getUIContext();
      return [uiCtx.vp2px(localX), uiCtx.vp2px(localY)];
    } catch {
      return [localX, localY];
    }
  }

  private findTouchById(touches: TouchObject[], id: number): TouchObject | null {
    for (let i: number = 0; i < touches.length; i++) {
      if (touches[i].id === id) {
        return touches[i];
      }
    }
    return null;
  }

  private handleViewportTouch(event: TouchEvent): void {
    if (this.menuVisible || this.isExiting || !this.isActiveSession() || this.isPaused()) {
      this.releaseBottomScreenTouch();
      return;
    }

    const type: TouchType = event.type;
    if (type === TouchType.Down) {
      if (this.activeScreenTouchFingerId >= 0) {
        return;
      }
      const candidates: TouchObject[] =
        (event.changedTouches !== undefined && event.changedTouches.length > 0)
          ? event.changedTouches
          : event.touches;
      for (let i: number = 0; i < candidates.length; i++) {
        const pt: TouchObject = candidates[i];
        const mapped: [number, number] = this.mapLocalVpToSurfacePx(pt.x, pt.y);
        const hit: boolean = azaharNapi.touchDown(mapped[0], mapped[1]);
        if (hit) {
          this.activeScreenTouchFingerId = pt.id;
          break;
        }
      }
      return;
    }

    if (type === TouchType.Move) {
      if (this.activeScreenTouchFingerId < 0) {
        return;
      }
      const activePt: TouchObject | null = this.findTouchById(
        event.touches,
        this.activeScreenTouchFingerId
      );
      if (activePt !== null) {
        const mapped: [number, number] = this.mapLocalVpToSurfacePx(activePt.x, activePt.y);
        azaharNapi.touchMove(mapped[0], mapped[1]);
      }
      return;
    }

    if (type === TouchType.Up || type === TouchType.Cancel) {
      if (this.activeScreenTouchFingerId < 0) {
        return;
      }
      if (type === TouchType.Cancel) {
        this.releaseBottomScreenTouch();
        return;
      }
      const lifted: TouchObject | null =
        (event.changedTouches !== undefined && event.changedTouches.length > 0)
          ? this.findTouchById(event.changedTouches, this.activeScreenTouchFingerId)
          : null;
      if (lifted !== null || this.findTouchById(event.touches, this.activeScreenTouchFingerId) === null) {
        this.releaseBottomScreenTouch();
      }
    }
  }

  private releaseBottomScreenTouch(): void {
    if (this.activeScreenTouchFingerId >= 0) {
      this.activeScreenTouchFingerId = -1;
      try {
        azaharNapi.touchUp();
      } catch {
        // Ignore touchUp failure during teardown
      }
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
      this.gamepadConnectedCount = stats.gamepadConnectedCount;
      this.activeGamepadName = stats.activeGamepadName;
      if (stats.surfaceWidth > 0 && stats.surfaceHeight > 0) {
        this.surfaceWidthPx = stats.surfaceWidth;
        this.surfaceHeightPx = stats.surfaceHeight;
      }
      this.evaluateGamepadAutoHide(stats.gamepadConnectedCount, stats.lastGamepadInputMs);
    } catch {
      // Ignore stats error during teardown
    }
  }

  private evaluateGamepadAutoHide(connectedCount: number, lastInputMs: number): void {
    if (connectedCount <= 0) {
      if (this.virtualPadAutoHidden) {
        this.virtualPadAutoHidden = false;
      }
      return;
    }

    if (!this.autoHidePadOnGamepad) {
      if (this.virtualPadAutoHidden) {
        this.virtualPadAutoHidden = false;
      }
      return;
    }

    if (lastInputMs > 0 &&
      lastInputMs > this.manualShowPadTimestampMs &&
      lastInputMs !== this.lastSeenGamepadInputMs) {
      this.lastSeenGamepadInputMs = lastInputMs;
      if (!this.virtualPadAutoHidden && this.virtualPadUserVisible) {
        this.virtualPadAutoHidden = true;
        this.showToast('已连接手柄，自动隐藏虚拟按键');
      }
    }
  }

  private showToast(message: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({
        message: message,
        duration: 1800,
      });
    } catch {
      // Ignore toast failure during page transition
    }
  }

  private isVirtualPadVisible(): boolean {
    return this.virtualPadUserVisible && !this.virtualPadAutoHidden;
  }

  private handleSurfaceReady(backendId: number, width: number, height: number): void {
    if (this.isExiting || backendId !== this.activeBackend) {
      return;
    }
    this.surfaceWidthPx = width;
    this.surfaceHeightPx = height;
    this.isLandscape = width > height;
    this.applyScreenLayoutToNative();
    this.refreshStats();
    if (this.pendingAutoLaunch) {
      this.pendingAutoLaunch = false;
      this.launchCurrentRom();
    }
  }

  private handleSurfaceResized(width: number, height: number): void {
    this.surfaceWidthPx = width;
    this.surfaceHeightPx = height;
    this.isLandscape = width > height;
    this.releaseBottomScreenTouch();
    this.applyScreenLayoutToNative();
    this.refreshStats();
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
          await this.libraryStore.markUriInvalid(this.gameId, true);
        }
        this.showLaunchErrorDialog(opened.errorCode, opened.errorMessage);
        return;
      }
      try {
        launchRes = azaharNapi.startEmulationFd(opened.fd, this.romFileName);
      } finally {
        try {
          fs.closeSync(opened.file);
        } catch {
          // Ignore close error
        }
      }
    }

    this.applyScreenLayoutToNative();
    this.refreshStats();
    if (!launchRes.ok) {
      if (this.gameId.length > 0 && isUriAccessErrorCode(launchRes.code) && !this.isSandbox) {
        await this.libraryStore.markUriInvalid(this.gameId, true);
      }
      this.showLaunchErrorDialog(launchRes.code, launchRes.message);
      return;
    }

    if (!this.hasPlayedMarked && this.gameId.length > 0) {
      this.hasPlayedMarked = true;
      await this.libraryStore.markPlayed(this.gameId);
    }
  }

  private openMenuAndPause(): void {
    this.releaseBottomScreenTouch();
    try {
      azaharNapi.resetAllInputs();
      if (this.runnerState === EmulationStateValue.RUNNING) {
        azaharNapi.pauseEmulation();
      }
    } catch {
      // Ignore pause error
    }
    this.refreshStats();
    this.menuVisible = true;
  }

  private closeMenuAndResume(): void {
    this.menuVisible = false;
    try {
      if (this.runnerState === EmulationStateValue.PAUSED) {
        azaharNapi.resumeEmulation();
      }
    } catch {
      // Ignore resume error
    }
    this.refreshStats();
    this.requestRootFocus();
  }

  private handleSwitchBackend(targetBackend: number): void {
    if (this.activeBackend === targetBackend ||
      this.isExiting ||
      this.runnerState === EmulationStateValue.STOPPING) {
      return;
    }
    hilog.info(DOMAIN, TAG, 'Switching backend to %{public}s (recreating XComponent Surface)',
      getBackendShortLabel(targetBackend));
    this.menuVisible = false;
    this.releaseBottomScreenTouch();
    this.stopEmulationSafely();
    this.pendingAutoLaunch = true;
    azaharNapi.setGraphicsBackend(targetBackend);
    this.activeBackend = targetBackend;
    this.statusText = `正在切换至 ${getBackendShortLabel(targetBackend)}...`;
  }

  private stopEmulationSafely(): void {
    try {
      azaharNapi.resetAllInputs();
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
    this.menuVisible = false;
    this.pendingAutoLaunch = false;
    this.releaseBottomScreenTouch();
    this.stopStatsPolling();
    this.stopEmulationSafely();
    if (this.gameId.length > 0) {
      this.libraryStore.markPlayed(this.gameId).catch(() => {});
    }
    this.restoreWindowAndOrientation();
    try {
      this.getUIContext().getRouter().back();
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'Router back failed: %{public}s', JSON.stringify(err));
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
    Stack({ alignContent: Alignment.TopStart }) {
      // Fullscreen dual-backend XComponent viewport with accurate bottom-screen touch mapping
      Stack() {
        if (this.activeBackend === GraphicsBackendValue.VULKAN) {
          XComponent({
            type: XComponentType.SURFACE,
            controller: this.vulkanCtrl,
          })
            .id('azahar_emu_xcomponent_vk')
            .width('100%')
            .height('100%')
            .focusable(false)
        } else {
          XComponent({
            type: XComponentType.SURFACE,
            controller: this.glesCtrl,
          })
            .id('azahar_emu_xcomponent_gles')
            .width('100%')
            .height('100%')
            .focusable(false)
        }
      }
      .width('100%')
      .height('100%')
      .focusable(false)
      .onAreaChange((_oldVal: Area, newVal: Area) => {
        const w: number = Number(newVal.width);
        const h: number = Number(newVal.height);
        if (Number.isFinite(w) && Number.isFinite(h) && w > 0 && h > 0) {
          const prevLandscape: boolean = this.isLandscape;
          this.componentWidthVp = w;
          this.componentHeightVp = h;
          this.isLandscape = w > h;
          if (prevLandscape !== this.isLandscape) {
            this.applyScreenLayoutToNative();
          }
        }
      })
      .onTouch((event: TouchEvent) => {
        this.handleViewportTouch(event);
      })

      // Multi-touch virtual gamepad overlay (transparent pass-through on empty space)
      if (this.isVirtualPadVisible()) {
        VirtualPad({
          isLandscape: this.isLandscape,
          padOpacity: this.virtualPadOpacity,
          hapticEnabled: this.hapticFeedbackEnabled,
          topAvoidVp: this.topAvoidVp,
          bottomAvoidVp: this.bottomAvoidVp,
          leftAvoidVp: this.leftAvoidVp,
          rightAvoidVp: this.rightAvoidVp,
          interactive: !this.menuVisible,
        })
      }

      // Top-left lightweight FPS & backend overlay pill
      if (this.showFpsOverlay) {
        Column() {
          FpsOverlay({
            gameFps: this.gameFps,
            emulationSpeed: this.emulationSpeed,
            backend: this.activeBackend,
            isPaused: this.isPaused(),
          })
        }
        .position({ left: this.leftAvoidVp, top: this.topAvoidVp })
        .hitTestBehavior(HitTestMode.None)
        .focusable(false)
      }

      // Top-right non-intrusive floating controls (menu trigger + single-screen swap button)
      Row({ space: 8 }) {
        if (this.effectiveLayoutMode === ScreenLayoutModeValue.LANDSCAPE_SINGLE_SCREEN) {
          Button(this.swapScreen ? '切上屏' : '切下屏')
            .type(ButtonType.Capsule)
            .height(34)
            .padding({ left: 12, right: 12 })
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor('#F2FFFFFF')
            .backgroundColor('#8814161A')
            .border({ width: 1, color: '#33FFFFFF' })
            .focusable(false)
            .accessibilityText('切换主副屏幕')
            .onClick(() => {
              this.handleSwapScreenToggle();
            })
        }

        Button({ type: ButtonType.Circle }) {
          Text('☰')
            .fontSize(15)
            .fontWeight(FontWeight.Bold)
            .fontColor('#F2FFFFFF')
        }
        .width(36)
        .height(36)
        .backgroundColor('#8814161A')
        .border({ width: 1, color: '#33FFFFFF' })
        .focusable(false)
        .accessibilityText('打开游戏菜单')
        .onClick(() => {
          this.openMenuAndPause();
        })
      }
      .position({ right: this.rightAvoidVp, top: this.topAvoidVp })
      .focusable(false)
    }
    .id('azahar_emu_root')
    .width('100%')
    .height('100%')
    .backgroundColor(Color.Black)
    .focusable(true)
    .defaultFocus(true)
    .onKeyPreIme((event: KeyEvent): boolean => this.handleRootKeyEvent(event))
    .onKeyEventDispatch((event: KeyEvent): boolean => this.handleRootKeyEvent(event))
    .onKeyEvent((event: KeyEvent): boolean => this.handleRootKeyEvent(event))
    .onFocusAxisEvent((_event: FocusAxisEvent): void => {
      // Swallow joystick focus-axis navigation during active emulation
    })
  }
}
