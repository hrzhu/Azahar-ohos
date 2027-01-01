// Copyright 2026 Azahar for HarmonyOS NEXT Project
// SPDX-License-Identifier: GPL-3.0-or-later

import { common } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { fileIo as fs } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import azaharNapi, {
  CheatEntryInfo,
  GamepadButtonBinding,
  GamepadLastKeyEvent,
  GamepadStatus,
  LaunchResult,
  RuntimeStats,
  SaveStateResult,
  SaveStateSlotInfo,
  ScreenLayoutMetrics
} from 'libentry.so';
import {
  BuiltInCheatEntry,
  CheatDatabaseManager,
  CheatListItem,
  isSystemLanguageChinese
} from '../utils/CheatDatabaseManager';
import {
  ControlPreferences,
  ControlPreferencesStore,
  VIRTUAL_PAD_OPACITY_DEFAULT
} from '../store/ControlPreferencesStore';
import { GameLibraryStore } from '../store/GameLibraryStore';
import {
  APP_STORAGE_IS_DARK,
  APP_STORAGE_THEME_ID,
  getM3Palette,
  M3Palette
} from '../store/ThemeStore';
import {
  EmulationStateValue,
  GraphicsBackendValue,
  LaunchErrorCodeValue,
  SaveStateSlotRange,
  ScreenLayoutModeValue,
  getBackendShortLabel,
  getButton3DSLabel,
  getGamepadKeyLabel,
  getLaunchErrorMessage,
  getLaunchErrorTitle,
  getSaveStateErrorMessage,
  isGamepadKeyCode,
  isAsyncShaderEffective,
  isUriAccessErrorCode
} from '../utils/NativeContract';
import { openRomReadOnlyFd, OpenRomFdResult, toDisplayImageUri } from '../utils/RomManager';
import { EmulationRouteParams } from './Index';
import { FpsOverlay } from '../components/FpsOverlay';
import { InGameMenu } from '../components/InGameMenu';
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
  @State gameTitle: string = '素荣3DS';
  @State gameIconPath: string = '';
  @State loadingIconBroken: boolean = false;
  @State activeBackend: number = GraphicsBackendValue.VULKAN;
  @StorageProp(APP_STORAGE_THEME_ID) themeId: string = 'blue';
  @StorageProp(APP_STORAGE_IS_DARK) isDark: boolean = false;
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
  @State switchProFixEnabled: boolean = true;
  @State showFpsOverlay: boolean = true;
  @State spirvShaderGen: boolean = true;
  @State disableSpirvOptimizer: boolean = true;
  @State useDiskShaderCache: boolean = true;
  @State asyncShaderCompilation: boolean = false;

  // In-game menu, save states & gamepad mapping state
  @State menuVisible: boolean = false;
  @State virtualPadUserVisible: boolean = true;
  @State virtualPadAutoHidden: boolean = false;
  @State gamepadAvailable: boolean = false;
  @State gamepadConnectedCount: number = 0;
  @State activeGamepadName: string = '';
  @State saveSlots: SaveStateSlotInfo[] = [];
  @State saveStateBusy: boolean = false;
  @State saveStateOp: string = 'idle';
  @State saveStateActiveSlot: number = -1;
  @State gamepadBindings: GamepadButtonBinding[] = [];
  @State showGamepadMappingModal: boolean = false;
  @State capturingForButton: number = -1;
  @State activeTitleId: string = '';
  @State cheatsList: CheatListItem[] = [];
  @State cheatsLoading: boolean = false;
  @State cheatsUseChinese: boolean = true;
  @State builtInCheatsCount: number = 0;
  @State showCheatsPanel: boolean = false;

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
  private capturePollTimerId: number = -1;
  private captureBaselineSeq: number = 0;
  private mainWindow: window.Window | null = null;
  private avoidAreaHandler: ((options: window.AvoidAreaOptions) => void) | null = null;
  private windowSizeHandler: ((size: window.Size) => void) | null = null;
  private pendingAutoLaunch: boolean = true;
  private hasLaunchedOnce: boolean = false;
  private isDisappeared: boolean = false;
  private isExiting: boolean = false;
  private hasPlayedMarked: boolean = false;
  private errorDialogOpen: boolean = false;
  private activeScreenTouchFingerId: number = -1;

  private readonly libraryStore: GameLibraryStore = GameLibraryStore.getInstance();
  private readonly controlStore: ControlPreferencesStore = ControlPreferencesStore.getInstance();
  private readonly cheatDb: CheatDatabaseManager = CheatDatabaseManager.getInstance();
  private builtInCheatsCache: BuiltInCheatEntry[] = [];
  private builtInCheatsLoadedTitleId: string = '';
  private builtInCheatsLoadedChinese: boolean = false;
  private prefsReady: Promise<void> | null = null;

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
    const initialPrefs: ControlPreferences = this.controlStore.getSnapshot();
    this.activeBackend = initialPrefs.graphicsBackend;
    this.isMuted = !initialPrefs.audioEnabled;
    try {
      azaharNapi.setGraphicsBackend(initialPrefs.graphicsBackend);
      azaharNapi.setAudioMuted(!initialPrefs.audioEnabled);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'Init backend/audio state failed: %{public}s', JSON.stringify(err));
    }

    this.prefsReady = this.loadControlPreferences();
    this.enterImmersiveAndRotationMode();
    this.startStatsPolling();
  }

  onPageShow(): void {
    if (!this.menuVisible) {
      this.requestRootFocus();
    }
  }

  aboutToDisappear(): void {
    this.isDisappeared = true;
    this.stopStatsPolling();
    this.stopCapturePolling();
    this.releaseBottomScreenTouch();
    try {
      azaharNapi.resetAllInputs();
    } catch {
      // Ignore input reset failure during teardown
    }
    if (!this.isExiting) {
      this.stopEmulationNonBlocking();
    }
    this.restoreWindowAndOrientation();
  }

  onBackPress(): boolean {
    if (this.menuVisible) {
      if (this.saveStateBusy) {
        this.showToast(this.getSaveStateBusyToast());
        return true;
      }
      if (this.capturingForButton >= 0) {
        this.stopCapturePolling();
        this.capturingForButton = -1;
        return true;
      }
      if (this.showGamepadMappingModal) {
        this.stopCapturePolling();
        this.showGamepadMappingModal = false;
        return true;
      }
      if (this.showCheatsPanel) {
        this.showCheatsPanel = false;
        return true;
      }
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
        this.gameTitle = params.title !== undefined && params.title.length > 0 ? params.title : '素荣3DS';
        this.gameIconPath = params.iconCachePath ?? '';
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
    this.switchProFixEnabled = prefs.switchProFixEnabled;
    this.showFpsOverlay = prefs.showFpsOverlay;
    this.spirvShaderGen = prefs.spirvShaderGen;
    this.disableSpirvOptimizer = prefs.disableSpirvOptimizer;
    this.useDiskShaderCache = prefs.useDiskShaderCache;
    this.asyncShaderCompilation = prefs.asyncShaderCompilation;
    this.isMuted = !prefs.audioEnabled;

    // Replay all persisted core preferences (backend, resolution, frame limit, async shaders,
    // audio mute, gamepad mapping) before the first Start: C++ latches them in ApplyCoreSettings().
    const backendChanged: boolean = this.activeBackend !== prefs.graphicsBackend;
    this.controlStore.replayAllCorePreferencesToNative(true);
    if (backendChanged) {
      this.activeBackend = prefs.graphicsBackend;
      this.pendingAutoLaunch = true;
    }
    this.applyScreenLayoutToNative();
  }

  private enterImmersiveAndRotationMode(): void {
    const ctx: common.UIAbilityContext | null = this.getAbilityContext();
    if (ctx === null) {
      return;
    }
    window.getLastWindow(ctx).then((win: window.Window) => {
      if (this.isDisappeared || this.isExiting) {
        this.restoreWindowInstance(win);
        return;
      }
      this.mainWindow = win;
      try {
        win.setWindowLayoutFullScreen(true).catch(() => {});
        win.setWindowSystemBarEnable([]).catch(() => {});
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
        if (this.isDisappeared || this.isExiting) {
          return;
        }
        if (options.type === window.AvoidAreaType.TYPE_CUTOUT ||
          options.type === window.AvoidAreaType.TYPE_SYSTEM ||
          options.type === window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR) {
          this.updateAvoidInsets(win);
        }
      };
      win.on('avoidAreaChange', this.avoidAreaHandler);

      this.windowSizeHandler = (size: window.Size) => {
        if (this.isDisappeared || this.isExiting) {
          return;
        }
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

  private restoreWindowInstance(win: window.Window): void {
    try {
      win.setPreferredOrientation(window.Orientation.UNSPECIFIED).catch(() => {});
    } catch {
      // Ignore
    }
    try {
      win.setWindowSystemBarEnable(['status', 'navigation']).catch(() => {});
      win.setWindowLayoutFullScreen(false).catch(() => {});
    } catch {
      // Ignore
    }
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
      this.restoreWindowInstance(this.mainWindow);
      this.mainWindow = null;
    }
  }

  // Center overlays inside a tall top safe-area band (status bar / cutout) instead of covering game content.
  // Extra horizontal inset so overlays in the top band clear the screen's rounded corners.
  private getTopBarSideInsetVp(itemHeightVp: number): number {
    return this.topAvoidVp >= itemHeightVp + 4 ? 18 : 0;
  }

  private getTopBarOffsetVp(itemHeightVp: number): number {
    if (this.topAvoidVp >= itemHeightVp + 4) {
      return (this.topAvoidVp - itemHeightVp) / 2;
    }
    return this.topAvoidVp;
  }

  private updateAvoidInsets(win: window.Window): void {
    try {
      const uiCtx = this.getUIContext();
      const cutout: window.AvoidArea = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_CUTOUT);
      const nav: window.AvoidArea = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR);

      const cutoutTopPx: number = cutout.topRect.height > 0
        ? (cutout.topRect.top + cutout.topRect.height)
        : 0;
      const cutoutBottomPx: number = cutout.bottomRect.height > 0 ? cutout.bottomRect.height : 0;
      const cutoutLeftPx: number = cutout.leftRect.width > 0
        ? (cutout.leftRect.left + cutout.leftRect.width)
        : 0;
      const cutoutRightPx: number = cutout.rightRect.width > 0 ? cutout.rightRect.width : 0;

      // In immersive fullscreen mode the status bar is hidden; top inset only avoids display cutouts,
      // while bottom/side insets also protect against the navigation gesture indicator.
      const topPx: number = cutoutTopPx;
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
    // Support live physical gamepad key capture when binding inside the mapping sub-panel
    if (this.menuVisible && this.showGamepadMappingModal && this.capturingForButton >= 0) {
      if (event.type === KeyType.Down && isGamepadKeyCode(event.keyCode)) {
        const targetBtn: number = this.capturingForButton;
        hilog.info(DOMAIN, TAG, '[MapCapture] ArkUI KeyEvent captured key=%{public}d for btn3ds=%{public}d',
          event.keyCode, targetBtn);
        this.assignGamepadKeyBinding(event.keyCode, targetBtn);
        event.stopPropagation();
        return true;
      }
      if (isGamepadKeyCode(event.keyCode)) {
        event.stopPropagation();
        return true;
      }
    }
    if (!this.menuVisible && isGamepadKeyCode(event.keyCode)) {
      if (event.type === KeyType.Down || event.type === KeyType.Up) {
        try {
          azaharNapi.dispatchGamepadKeyEvent(event.keyCode, event.type === KeyType.Down);
        } catch {
          // Ignore dispatch failure during teardown
        }
      }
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
    if (this.isExiting || this.isDisappeared || backendId !== this.activeBackend) {
      return;
    }
    this.surfaceWidthPx = width;
    this.surfaceHeightPx = height;
    this.isLandscape = width > height;
    this.applyScreenLayoutToNative();
    this.refreshStats();
    // Auto-launch initially or cleanly recover if the system recreated the XComponent surface
    // while a session was already active (CoreRunner stopped the old surface session safely).
    if (this.pendingAutoLaunch ||
      (this.hasLaunchedOnce && !this.isActiveSession() && !this.isLaunching)) {
      this.pendingAutoLaunch = false;
      this.launchCurrentRom().catch(() => {});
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
    if (this.isExiting || this.isDisappeared) {
      return;
    }
    if (this.romUri.length === 0) {
      this.showLaunchErrorDialog(LaunchErrorCodeValue.INVALID_ARGUMENT, '缺少有效的 ROM 路径参数。');
      return;
    }

    // Ensure all persisted core preferences (backend, resolution, frame limit, async shaders,
    // audio, layout, gamepad mapping) reach C++ before the session starts.
    if (this.prefsReady !== null) {
      try {
        await this.prefsReady;
      } catch {
        // Fall back to native defaults if preferences failed to load
      }
    }
    if (this.isExiting || this.isDisappeared) {
      return;
    }
    const latestPrefs: ControlPreferences = this.controlStore.getSnapshot();
    if (this.activeBackend !== latestPrefs.graphicsBackend) {
      this.pendingAutoLaunch = true;
      azaharNapi.setGraphicsBackend(latestPrefs.graphicsBackend);
      this.activeBackend = latestPrefs.graphicsBackend;
      return;
    }
    this.controlStore.replayAllCorePreferencesToNative(false);

    let launchRes: LaunchResult;
    if (this.isSandbox) {
      launchRes = await azaharNapi.startEmulationPath(this.romUri);
    } else {
      const opened: OpenRomFdResult = await openRomReadOnlyFd(
        this.romUri,
        this.uriAuthPersisted,
        false
      );
      if (this.isExiting || this.isDisappeared) {
        if (opened.file !== null) {
          try {
            fs.closeSync(opened.file);
          } catch {
            // Ignore close error
          }
        }
        return;
      }
      if (!opened.ok || opened.file === null) {
        if (this.gameId.length > 0 && opened.uriPermissionExpired) {
          await this.libraryStore.markUriInvalid(this.gameId, true);
        }
        if (!this.isExiting && !this.isDisappeared) {
          this.showLaunchErrorDialog(opened.errorCode, opened.errorMessage);
        }
        return;
      }
      try {
        launchRes = await azaharNapi.startEmulationFd(opened.fd, this.romFileName);
      } finally {
        try {
          fs.closeSync(opened.file);
        } catch {
          // Ignore close error
        }
      }
    }

    if (this.isExiting || this.isDisappeared) {
      if (launchRes.ok) {
        this.stopEmulationNonBlocking();
      }
      return;
    }

    this.applyScreenLayoutToNative();
    this.refreshStats();
    if (!launchRes.ok) {
      if (this.gameId.length > 0 && isUriAccessErrorCode(launchRes.code) && !this.isSandbox) {
        await this.libraryStore.markUriInvalid(this.gameId, true);
      }
      if (!this.isExiting && !this.isDisappeared) {
        this.showLaunchErrorDialog(launchRes.code, launchRes.message);
      }
      return;
    }

    this.hasLaunchedOnce = true;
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
    this.showGamepadMappingModal = false;
    this.showCheatsPanel = false;
    this.capturingForButton = -1;
    this.refreshStats();
    this.refreshSaveStatesAndGamepad();
    this.refreshCheatsAsync().catch(() => {});
    this.menuVisible = true;
  }

  private closeMenuAndResume(): void {
    if (this.saveStateBusy) {
      this.showToast(this.getSaveStateBusyToast());
      return;
    }
    this.stopCapturePolling();
    this.showGamepadMappingModal = false;
    this.showCheatsPanel = false;
    this.capturingForButton = -1;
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

  private buildEmptySaveSlots(): SaveStateSlotInfo[] {
    const out: SaveStateSlotInfo[] = [];
    for (let slot: number = SaveStateSlotRange.MIN; slot <= SaveStateSlotRange.MAX; slot++) {
      out.push({
        slot: slot,
        exists: false,
        timestampMs: 0,
        status: 'empty',
      });
    }
    return out;
  }

  private refreshSaveStatesAndGamepad(): void {
    try {
      const slots: SaveStateSlotInfo[] = azaharNapi.listSaveStates();
      this.saveSlots = slots.length > 0 ? slots : this.buildEmptySaveSlots();
    } catch {
      this.saveSlots = this.buildEmptySaveSlots();
    }

    try {
      const status: GamepadStatus = azaharNapi.getGamepadStatus();
      this.gamepadAvailable = status.available;
      this.gamepadConnectedCount = status.connectedCount;
      this.activeGamepadName = status.activeDeviceName;
    } catch {
      this.gamepadAvailable = false;
    }

    try {
      this.gamepadBindings = azaharNapi.getGamepadButtonMapping();
    } catch {
      this.gamepadBindings = [];
    }
  }

  private syncCheatsFromEngine(): void {
    try {
      const engineCheats: CheatEntryInfo[] = azaharNapi.getCheats();
      this.cheatsList = this.cheatDb.mergeCheats(
        engineCheats,
        this.builtInCheatsCache,
        this.cheatsUseChinese
      );
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'syncCheatsFromEngine failed: %{public}s', JSON.stringify(err));
    }
  }

  private async refreshCheatsAsync(): Promise<void> {
    let tid: string = '';
    try {
      tid = azaharNapi.getActiveTitleId();
    } catch {
      tid = '';
    }
    const useChinese: boolean = isSystemLanguageChinese();
    this.activeTitleId = tid;
    this.cheatsUseChinese = useChinese;

    const needsDbLoad: boolean = tid.length > 0 &&
      (this.builtInCheatsLoadedTitleId !== tid || this.builtInCheatsLoadedChinese !== useChinese);

    if (tid.length === 0) {
      this.builtInCheatsCache = [];
      this.builtInCheatsCount = 0;
      this.builtInCheatsLoadedTitleId = '';
      this.syncCheatsFromEngine();
      return;
    }

    if (needsDbLoad) {
      const ctx: common.UIAbilityContext | null = this.getAbilityContext();
      if (ctx !== null) {
        this.cheatsLoading = true;
        try {
          const loaded: BuiltInCheatEntry[] =
            await this.cheatDb.getBuiltInCheats(ctx, tid, useChinese);
          if (this.isDisappeared || this.isExiting) {
            return;
          }
          this.builtInCheatsCache = loaded;
          this.builtInCheatsCount = loaded.length;
          this.builtInCheatsLoadedTitleId = tid;
          this.builtInCheatsLoadedChinese = useChinese;
        } finally {
          this.cheatsLoading = false;
        }
      }
    }

    this.syncCheatsFromEngine();
  }

  private handleToggleCheat(item: CheatListItem, enabled: boolean): void {
    try {
      if (item.engineIndex >= 0) {
        azaharNapi.setCheatEnabled(item.engineIndex, enabled);
      } else if (enabled) {
        const newIdx: number = azaharNapi.addCheat(item.enName, item.code, item.comments, true);
        if (newIdx < 0) {
          this.showToast(this.cheatsUseChinese ? '启用作弊码失败（代码格式无效）' : 'Failed to enable cheat');
          return;
        }
      }
      this.syncCheatsFromEngine();
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'handleToggleCheat failed: %{public}s', JSON.stringify(err));
      this.showToast(this.cheatsUseChinese ? '切换作弊码失败' : 'Failed to toggle cheat');
    }
  }

  private handleDisableAllCheats(): void {
    try {
      azaharNapi.setAllCheatsEnabled(false);
      this.syncCheatsFromEngine();
      this.showToast(this.cheatsUseChinese ? '已关闭全部作弊码' : 'All cheats disabled');
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'handleDisableAllCheats failed: %{public}s', JSON.stringify(err));
    }
  }

  private handleAddCheat(name: string, code: string, comments: string): boolean {
    try {
      const idx: number = azaharNapi.addCheat(name, code, comments, true);
      if (idx >= 0) {
        this.syncCheatsFromEngine();
        this.showToast(this.cheatsUseChinese ? '已添加并启用作弊码' : 'Cheat added and enabled');
        return true;
      }
      return false;
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'handleAddCheat failed: %{public}s', JSON.stringify(err));
      return false;
    }
  }

  private handleUpdateCheat(
    engineIndex: number,
    name: string,
    code: string,
    comments: string,
    enabled: boolean
  ): boolean {
    try {
      const ok: boolean = azaharNapi.updateCheat(engineIndex, name, code, comments, enabled);
      if (ok) {
        this.syncCheatsFromEngine();
        this.showToast(this.cheatsUseChinese ? '已保存作弊码修改' : 'Cheat updated');
      }
      return ok;
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'handleUpdateCheat failed: %{public}s', JSON.stringify(err));
      return false;
    }
  }

  private handleRemoveCheat(engineIndex: number): void {
    try {
      if (azaharNapi.removeCheat(engineIndex)) {
        this.syncCheatsFromEngine();
        this.showToast(this.cheatsUseChinese ? '已删除作弊码' : 'Cheat removed');
      }
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'handleRemoveCheat failed: %{public}s', JSON.stringify(err));
    }
  }

  private handleMenuTogglePause(): void {
    if (this.saveStateBusy) {
      this.showToast(this.getSaveStateBusyToast());
      return;
    }
    try {
      if (this.runnerState === EmulationStateValue.RUNNING) {
        azaharNapi.pauseEmulation();
      } else if (this.runnerState === EmulationStateValue.PAUSED) {
        azaharNapi.resumeEmulation();
      }
    } catch {
      // Ignore pause/resume failure
    }
    this.refreshStats();
  }

  private confirmRestartEmulation(): void {
    if (this.saveStateBusy || this.isLaunching || this.isExiting ||
      this.runnerState === EmulationStateValue.STOPPING) {
      return;
    }
    try {
      this.getUIContext().showAlertDialog({
        title: '重启游戏',
        message: '确定要重新启动当前游戏吗？未保存的游戏进度将会丢失。',
        autoCancel: true,
        alignment: DialogAlignment.Center,
        primaryButton: {
          value: '取消',
          fontColor: $r('app.color.azahar_text_secondary'),
          action: () => {},
        },
        secondaryButton: {
          value: '重启',
          fontColor: $r('app.color.azahar_danger'),
          action: () => {
            this.executeRestartEmulation();
          },
        },
      });
    } catch {
      this.executeRestartEmulation();
    }
  }

  private async executeRestartEmulation(): Promise<void> {
    if (this.isLaunching || this.isExiting || this.isDisappeared ||
      this.runnerState === EmulationStateValue.STOPPING) {
      return;
    }
    this.isLaunching = true;
    this.menuVisible = false;
    this.showGamepadMappingModal = false;
    this.showCheatsPanel = false;
    this.capturingForButton = -1;
    this.releaseBottomScreenTouch();
    try {
      const res: LaunchResult = await azaharNapi.restartEmulation();
      if (this.isExiting || this.isDisappeared) {
        if (res.ok) {
          this.stopEmulationNonBlocking();
        }
        return;
      }
      if (res.ok) {
        this.applyScreenLayoutToNative();
        this.refreshStats();
        this.requestRootFocus();
        this.showToast('已重启游戏');
        return;
      }
      if (res.code === LaunchErrorCodeValue.BUSY_OR_INVALID_STATE ||
        res.code === LaunchErrorCodeValue.INVALID_FD) {
        azaharNapi.stopEmulation();
        await this.launchCurrentRomInner();
        if (!this.isExiting && !this.isDisappeared) {
          this.requestRootFocus();
        }
        return;
      }
      this.showLaunchErrorDialog(res.code, res.message);
    } finally {
      this.isLaunching = false;
      if (!this.isExiting && !this.isDisappeared) {
        this.refreshStats();
      }
    }
  }

  private handleSaveSlotRequest(slot: number, overwrite: boolean): void {
    if (this.saveStateBusy) {
      return;
    }
    if (overwrite) {
      try {
        this.getUIContext().showAlertDialog({
          title: `覆盖槽位 ${slot}`,
          message: `槽位 ${slot} 已有即时存档，确定要覆盖保存当前进度吗？`,
          autoCancel: true,
          alignment: DialogAlignment.Center,
          primaryButton: {
            value: '取消',
            fontColor: $r('app.color.azahar_text_secondary'),
            action: () => {},
          },
          secondaryButton: {
            value: '覆盖保存',
            fontColor: $r('app.color.azahar_accent'),
            action: () => {
              this.executeSaveState(slot);
            },
          },
        });
        return;
      } catch {
        // Fallback to direct save if dialog fails
      }
    }
    this.executeSaveState(slot);
  }

  private getSaveStateBusyToast(): string {
    if (this.saveStateOp === 'saving') {
      return `正在保存槽位 ${this.saveStateActiveSlot}，请稍候`;
    }
    if (this.saveStateOp === 'loading') {
      return `正在读取槽位 ${this.saveStateActiveSlot}，请稍候`;
    }
    return '正在处理即时存档，请稍候';
  }

  private async executeSaveState(slot: number): Promise<void> {
    if (this.saveStateBusy || this.isExiting) {
      return;
    }
    this.saveStateBusy = true;
    this.saveStateOp = 'saving';
    this.saveStateActiveSlot = slot;
    try {
      const res: SaveStateResult = await azaharNapi.saveState(slot);
      if (!this.isExiting) {
        this.showToast(getSaveStateErrorMessage(res.code, res.message));
      }
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'saveState(%{public}d) threw: %{public}s', slot, JSON.stringify(err));
      if (!this.isExiting) {
        this.showToast('保存即时存档失败');
      }
    } finally {
      this.saveStateBusy = false;
      this.saveStateOp = 'idle';
      this.saveStateActiveSlot = -1;
      if (!this.isExiting) {
        this.refreshStats();
        this.refreshSaveStatesAndGamepad();
      }
    }
  }

  private async executeLoadState(slot: number): Promise<void> {
    if (this.saveStateBusy || this.isExiting) {
      return;
    }
    this.saveStateBusy = true;
    this.saveStateOp = 'loading';
    this.saveStateActiveSlot = slot;
    try {
      const res: SaveStateResult = await azaharNapi.loadState(slot);
      if (!this.isExiting) {
        this.showToast(getSaveStateErrorMessage(res.code, res.message));
      }
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'loadState(%{public}d) threw: %{public}s', slot, JSON.stringify(err));
      if (!this.isExiting) {
        this.showToast('读取即时存档失败');
      }
    } finally {
      this.saveStateBusy = false;
      this.saveStateOp = 'idle';
      this.saveStateActiveSlot = -1;
      if (!this.isExiting) {
        this.refreshStats();
        this.refreshSaveStatesAndGamepad();
      }
    }
  }

  private confirmDeleteSaveState(slot: number): void {
    if (this.saveStateBusy) {
      return;
    }
    try {
      this.getUIContext().showAlertDialog({
        title: `删除槽位 ${slot} 存档`,
        message: `确定要删除槽位 ${slot} 的即时存档吗？删除后无法恢复。`,
        autoCancel: true,
        alignment: DialogAlignment.Center,
        primaryButton: {
          value: '取消',
          fontColor: $r('app.color.azahar_text_secondary'),
          action: () => {},
        },
        secondaryButton: {
          value: '删除',
          fontColor: $r('app.color.azahar_danger'),
          action: () => {
            this.executeDeleteSaveState(slot);
          },
        },
      });
    } catch {
      this.executeDeleteSaveState(slot);
    }
  }

  private executeDeleteSaveState(slot: number): void {
    if (this.saveStateBusy) {
      return;
    }
    this.saveStateBusy = true;
    this.saveStateOp = 'deleting';
    this.saveStateActiveSlot = slot;
    try {
      const ok: boolean = azaharNapi.deleteSaveState(slot);
      this.showToast(ok ? `已删除槽位 ${slot} 存档` : `槽位 ${slot} 无可删除的存档`);
    } catch {
      this.showToast('删除即时存档失败');
    } finally {
      this.saveStateBusy = false;
      this.saveStateOp = 'idle';
      this.saveStateActiveSlot = -1;
      this.refreshSaveStatesAndGamepad();
    }
  }

  private handleSelectLayoutMode(mode: number): void {
    if (this.isLandscape) {
      this.landscapeLayoutMode = mode;
      this.controlStore.setLandscapeLayoutMode(mode).catch(() => {});
    } else {
      this.portraitLayoutMode = mode;
      this.controlStore.setPortraitLayoutMode(mode).catch(() => {});
    }
    this.releaseBottomScreenTouch();
    this.applyScreenLayoutToNative();
  }

  private handleSetSwapScreen(swap: boolean): void {
    if (this.swapScreen === swap) {
      return;
    }
    this.swapScreen = swap;
    this.releaseBottomScreenTouch();
    this.applyScreenLayoutToNative();
    this.controlStore.setSwapScreen(swap).catch(() => {});
  }

  private handleSetAudioMuted(muted: boolean): void {
    try {
      azaharNapi.setAudioMuted(muted);
      this.isMuted = azaharNapi.isAudioMuted();
      this.controlStore.setAudioEnabled(!this.isMuted).catch(() => {});
    } catch {
      // Ignore audio toggle failure
    }
  }

  private handleSetVirtualPadVisible(visible: boolean): void {
    this.virtualPadUserVisible = visible;
    if (visible) {
      // Override gamepad auto-hide using current timestamp so manual re-show stays active until newer input
      this.virtualPadAutoHidden = false;
      this.manualShowPadTimestampMs = Math.max(Date.now(), this.lastSeenGamepadInputMs);
    }
  }

  private handleChangePadOpacity(opacity: number): void {
    this.virtualPadOpacity = opacity;
    this.controlStore.setVirtualPadOpacity(opacity).catch(() => {});
  }

  private handleSetHapticEnabled(enabled: boolean): void {
    this.hapticFeedbackEnabled = enabled;
    this.controlStore.setHapticFeedbackEnabled(enabled).catch(() => {});
  }

  private handleSetAutoHideOnGamepad(enabled: boolean): void {
    this.autoHidePadOnGamepad = enabled;
    if (!enabled) {
      this.virtualPadAutoHidden = false;
    }
    this.controlStore.setAutoHidePadOnGamepad(enabled).catch(() => {});
  }

  private handleSetShowFpsOverlay(show: boolean): void {
    this.showFpsOverlay = show;
    this.controlStore.setShowFpsOverlay(show).catch(() => {});
  }

  private handleSetSpirvShaderGen(enabled: boolean): void {
    if (this.spirvShaderGen === enabled) {
      return;
    }
    this.spirvShaderGen = enabled;
    try {
      azaharNapi.setSpirvShaderGen(enabled);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'setSpirvShaderGen failed: %{public}s', JSON.stringify(err));
    }
    this.controlStore.setSpirvShaderGen(enabled).catch(() => {});
    this.showToast('已保存，重启游戏后生效');
  }

  private handleSetDisableSpirvOptimizer(enabled: boolean): void {
    if (this.disableSpirvOptimizer === enabled) {
      return;
    }
    this.disableSpirvOptimizer = enabled;
    try {
      azaharNapi.setDisableSpirvOptimizer(enabled);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'setDisableSpirvOptimizer failed: %{public}s', JSON.stringify(err));
    }
    this.controlStore.setDisableSpirvOptimizer(enabled).catch(() => {});
    this.showToast('已保存，重启游戏后生效');
  }

  private handleSetUseDiskShaderCache(enabled: boolean): void {
    if (this.useDiskShaderCache === enabled) {
      return;
    }
    this.useDiskShaderCache = enabled;
    try {
      azaharNapi.setUseDiskShaderCache(enabled);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'setUseDiskShaderCache failed: %{public}s', JSON.stringify(err));
    }
    this.controlStore.setUseDiskShaderCache(enabled).catch(() => {});
    this.showToast('已保存，重启游戏后生效');
  }

  /**
   * Upstream RasterizerVulkan latches async_shader_compilation at init, so the toggle is
   * persisted + forwarded to C++ now and takes effect on the next restart/launch.
   */
  private handleSetAsyncShader(enabled: boolean): void {
    this.asyncShaderCompilation = enabled;
    try {
      azaharNapi.setAsyncShaderCompilation(enabled);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'setAsyncShaderCompilation failed: %{public}s', JSON.stringify(err));
    }
    this.controlStore.setAsyncShaderCompilation(enabled).catch(() => {});
    if (!isAsyncShaderEffective(this.activeBackend)) {
      this.showToast('已保存，仅对 Vulkan 后端生效');
    } else {
      this.showToast('已保存，重启游戏后生效');
    }
  }

  private startCapturePolling(): void {
    this.stopCapturePolling();
    try {
      const baseline: GamepadLastKeyEvent = azaharNapi.getLastPressedGamepadKey();
      this.captureBaselineSeq = baseline.seq;
    } catch {
      this.captureBaselineSeq = 0;
    }
    this.capturePollTimerId = setInterval(() => {
      if (this.isDisappeared || !this.menuVisible || !this.showGamepadMappingModal ||
        this.capturingForButton < 0) {
        this.stopCapturePolling();
        return;
      }
      try {
        const latest: GamepadLastKeyEvent = azaharNapi.getLastPressedGamepadKey();
        if (latest.seq > this.captureBaselineSeq && latest.keyCode > 0) {
          const targetBtn: number = this.capturingForButton;
          this.captureBaselineSeq = latest.seq;
          hilog.info(DOMAIN, TAG,
            '[MapCapture] Native Gamepad captured key=%{public}d seq=%{public}d for btn3ds=%{public}d',
            latest.keyCode, latest.seq, targetBtn);
          this.assignGamepadKeyBinding(latest.keyCode, targetBtn);
        }
      } catch {
        // Ignore poll errors
      }
    }, 80);
  }

  private stopCapturePolling(): void {
    if (this.capturePollTimerId !== -1) {
      clearInterval(this.capturePollTimerId);
      this.capturePollTimerId = -1;
    }
  }

  private assignGamepadKeyBinding(keyCode: number, button3ds: number): void {
    this.stopCapturePolling();
    try {
      const ok: boolean = azaharNapi.setGamepadButtonMapping(keyCode, button3ds);
      if (ok) {
        const updated: GamepadButtonBinding[] = azaharNapi.getGamepadButtonMapping();
        this.gamepadBindings = updated;
        this.controlStore.saveGamepadBindings(updated).catch(() => {});
        hilog.info(DOMAIN, TAG,
          'Bound physical key=%{public}d -> btn3ds=%{public}d (total=%{public}d)',
          keyCode, button3ds, updated.length);
        this.showToast(
          `已将 ${getGamepadKeyLabel(keyCode, this.activeGamepadName, this.switchProFixEnabled)} 绑定至 ${getButton3DSLabel(button3ds)}`
        );
      } else {
        this.showToast('键位映射设置失败');
      }
    } catch {
      this.showToast('键位映射设置失败');
    }
    this.capturingForButton = -1;
  }

  private handleResetGamepadMapping(): void {
    this.stopCapturePolling();
    try {
      azaharNapi.resetGamepadMapping();
      this.gamepadBindings = azaharNapi.getGamepadButtonMapping();
      this.controlStore.clearCustomGamepadBindings().catch(() => {});
      this.capturingForButton = -1;
      this.showToast('已恢复默认手柄键位映射');
    } catch {
      this.showToast('恢复默认映射失败');
    }
  }

  private handleSwitchBackend(targetBackend: number): void {
    if (this.saveStateBusy ||
      this.activeBackend === targetBackend ||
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
    this.controlStore.setGraphicsBackend(targetBackend).catch(() => {});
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

  private stopEmulationNonBlocking(): void {
    try {
      azaharNapi.resetAllInputs();
      azaharNapi.requestStopEmulation();
      azaharNapi.stopEmulationAsync().catch((err: Object) => {
        hilog.error(DOMAIN, TAG, 'stopEmulationAsync failed: %{public}s', JSON.stringify(err));
      });
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'Error requesting emulation stop: %{public}s', JSON.stringify(err));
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
    this.stopEmulationNonBlocking();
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

  private p(): M3Palette {
    return getM3Palette(this.themeId, this.isDark);
  }

  private confirmExitEmulation(): void {
    if (this.saveStateBusy) {
      this.showToast(this.getSaveStateBusyToast());
      return;
    }
    try {
      this.getUIContext().showAlertDialog({
        title: '退出游戏',
        message: '确定要关闭当前游戏并返回应用列表吗？未保存的进度将会丢失。',
        autoCancel: true,
        alignment: DialogAlignment.Center,
        primaryButton: {
          value: '取消',
          fontColor: this.p().onSurfaceVariant,
          action: () => {},
        },
        secondaryButton: {
          value: '退出',
          fontColor: this.p().error,
          action: () => {
            this.safeExit();
          },
        },
      });
    } catch {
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
      if (this.isVirtualPadVisible() && this.isActiveSession()) {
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

      // Android fragment_emulation.xml #loading_indicator Material 3 Loading Card
      if (!this.isActiveSession() && !this.errorDialogOpen && !this.isExiting) {
        Stack({ alignContent: Alignment.Center }) {
          Row({ space: 18 }) {
            if (this.gameIconPath.length > 0 && !this.loadingIconBroken) {
              Image(toDisplayImageUri(this.gameIconPath))
                .width(64)
                .height(64)
                .borderRadius(12)
                .objectFit(ImageFit.Cover)
                .backgroundColor(this.p().surfaceVariant)
                .onError(() => {
                  this.loadingIconBroken = true;
                })
            } else {
              Image($r('app.media.no_icon'))
                .width(64)
                .height(64)
                .borderRadius(12)
                .objectFit(ImageFit.Contain)
                .padding(6)
                .backgroundColor(this.p().surfaceVariant)
            }

            Column({ space: 6 }) {
              Text(this.gameTitle)
                .fontSize(16)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.p().onSurface)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width(196)

              Text(this.statusText.length > 0 ? this.statusText : '正在加载...')
                .fontSize(13)
                .fontColor(this.p().onSurfaceVariant)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width(196)

              LoadingProgress()
                .width(24)
                .height(24)
                .color(this.p().primary)
                .margin({ top: 4 })
            }
            .alignItems(HorizontalAlign.Start)
          }
          .padding(22)
          .borderRadius(16)
          .backgroundColor(this.p().surface)
          .border({ width: 1, color: this.p().outlineVariant })
          .shadow({ radius: 20, color: '#40000000', offsetX: 0, offsetY: 4 })
        }
        .width('100%')
        .height('100%')
        .hitTestBehavior(HitTestMode.None)
        .focusable(false)
      }

      // Top-right lightweight performance overlay (VK / GL + FPS only)
      if (this.showFpsOverlay && this.isActiveSession()) {
        Column() {
          FpsOverlay({
            gameFps: this.gameFps,
            backend: this.activeBackend,
            isPaused: this.isPaused(),
          })
        }
        .position({ right: this.rightAvoidVp + this.getTopBarSideInsetVp(24), top: this.getTopBarOffsetVp(24) })
        .hitTestBehavior(HitTestMode.None)
        .focusable(false)
      }

      // Top-left single-screen quick swap trigger (only in landscape single-screen mode)
      if (!this.menuVisible && this.effectiveLayoutMode === ScreenLayoutModeValue.LANDSCAPE_SINGLE_SCREEN) {
        Button({ type: ButtonType.Circle }) {
          Image($r('app.media.ic_splitscreen'))
            .width(18)
            .height(18)
            .fillColor('#F2FFFFFF')
            .focusable(false)
        }
        .width(34)
        .height(34)
        .backgroundColor('#6614161A')
        .border({ width: 0.8, color: '#33FFFFFF' })
        .focusable(false)
        .accessibilityText('切换主副屏幕')
        .position({ left: this.leftAvoidVp + 18, top: this.getTopBarOffsetVp(34) })
        .onClick(() => {
          this.handleSwapScreenToggle();
        })
      }

      // Left-side Material 3 In-Game Navigation Drawer
      if (this.menuVisible) {
        InGameMenu({
          gameTitle: this.gameTitle,
          gameIconPath: this.gameIconPath,
          isLandscape: this.isLandscape,
          isPaused: this.isPaused(),
          isActiveSession: this.isActiveSession(),
          isLaunching: this.isLaunching,
          activeBackend: this.activeBackend,
          isMuted: this.isMuted,
          currentLayoutMode: this.getCurrentDesiredLayoutMode(),
          swapScreen: this.swapScreen,
          virtualPadShown: this.isVirtualPadVisible(),
          virtualPadAutoHidden: this.virtualPadAutoHidden,
          virtualPadOpacity: this.virtualPadOpacity,
          hapticFeedbackEnabled: this.hapticFeedbackEnabled,
          autoHidePadOnGamepad: this.autoHidePadOnGamepad,
          showFpsOverlay: this.showFpsOverlay,
          spirvShaderGen: this.spirvShaderGen,
          disableSpirvOptimizer: this.disableSpirvOptimizer,
          useDiskShaderCache: this.useDiskShaderCache,
          asyncShaderCompilation: this.asyncShaderCompilation,
          topAvoidVp: this.topAvoidVp,
          bottomAvoidVp: this.bottomAvoidVp,
          leftAvoidVp: this.leftAvoidVp,
          rightAvoidVp: this.rightAvoidVp,
          saveSlots: this.saveSlots,
          saveStateBusy: this.saveStateBusy,
          saveStateOp: this.saveStateOp,
          saveStateActiveSlot: this.saveStateActiveSlot,
          gamepadAvailable: this.gamepadAvailable,
          gamepadConnectedCount: this.gamepadConnectedCount,
          activeGamepadName: this.activeGamepadName,
          switchProFixEnabled: this.switchProFixEnabled,
          gamepadBindings: this.gamepadBindings,
          showGamepadMappingModal: this.showGamepadMappingModal,
          capturingForButton: this.capturingForButton,
          activeTitleId: this.activeTitleId,
          cheatsList: this.cheatsList,
          cheatsLoading: this.cheatsLoading,
          cheatsUseChinese: this.cheatsUseChinese,
          builtInCheatsCount: this.builtInCheatsCount,
          showCheatsPanel: this.showCheatsPanel,
          onResume: () => {
            this.closeMenuAndResume();
          },
          onTogglePause: () => {
            this.handleMenuTogglePause();
          },
          onRestart: () => {
            this.confirmRestartEmulation();
          },
          onExit: () => {
            this.confirmExitEmulation();
          },
          onSaveSlot: (slot: number, overwrite: boolean) => {
            this.handleSaveSlotRequest(slot, overwrite);
          },
          onLoadSlot: (slot: number) => {
            this.executeLoadState(slot);
          },
          onDeleteSlot: (slot: number) => {
            this.confirmDeleteSaveState(slot);
          },
          onSelectLayoutMode: (mode: number) => {
            this.handleSelectLayoutMode(mode);
          },
          onToggleSwapScreen: (swap: boolean) => {
            this.handleSetSwapScreen(swap);
          },
          onSwitchBackend: (backend: number) => {
            this.handleSwitchBackend(backend);
          },
          onToggleMute: (muted: boolean) => {
            this.handleSetAudioMuted(muted);
          },
          onToggleVirtualPadVisible: (visible: boolean) => {
            this.handleSetVirtualPadVisible(visible);
          },
          onChangePadOpacity: (opacity: number) => {
            this.handleChangePadOpacity(opacity);
          },
          onToggleHaptic: (enabled: boolean) => {
            this.handleSetHapticEnabled(enabled);
          },
          onToggleAutoHideGamepad: (enabled: boolean) => {
            this.handleSetAutoHideOnGamepad(enabled);
          },
          onToggleSpirvShaderGen: (enabled: boolean) => {
            this.handleSetSpirvShaderGen(enabled);
          },
          onToggleDisableSpirvOptimizer: (enabled: boolean) => {
            this.handleSetDisableSpirvOptimizer(enabled);
          },
          onToggleUseDiskShaderCache: (enabled: boolean) => {
            this.handleSetUseDiskShaderCache(enabled);
          },
          onToggleAsyncShader: (enabled: boolean) => {
            this.handleSetAsyncShader(enabled);
          },
          onToggleShowFps: (show: boolean) => {
            this.handleSetShowFpsOverlay(show);
          },
          onOpenGamepadMapping: () => {
            this.refreshSaveStatesAndGamepad();
            this.stopCapturePolling();
            this.capturingForButton = -1;
            this.showGamepadMappingModal = true;
          },
          onCloseGamepadMapping: () => {
            this.stopCapturePolling();
            this.capturingForButton = -1;
            this.showGamepadMappingModal = false;
          },
          onStartCaptureButton: (button3ds: number) => {
            this.capturingForButton = button3ds;
            this.startCapturePolling();
            this.requestRootFocus();
          },
          onCancelCaptureButton: () => {
            this.stopCapturePolling();
            this.capturingForButton = -1;
          },
          onAssignGamepadKey: (keyCode: number, button3ds: number) => {
            this.assignGamepadKeyBinding(keyCode, button3ds);
          },
          onResetGamepadMapping: () => {
            this.handleResetGamepadMapping();
          },
          onOpenCheats: () => {
            this.showGamepadMappingModal = false;
            this.showCheatsPanel = true;
            this.refreshCheatsAsync().catch(() => {});
          },
          onCloseCheats: () => {
            this.showCheatsPanel = false;
          },
          onToggleCheat: (item: CheatListItem, enabled: boolean) => {
            this.handleToggleCheat(item, enabled);
          },
          onDisableAllCheats: () => {
            this.handleDisableAllCheats();
          },
          onAddCheat: (name: string, code: string, comments: string): boolean => {
            return this.handleAddCheat(name, code, comments);
          },
          onUpdateCheat: (
            engineIndex: number,
            name: string,
            code: string,
            comments: string,
            enabled: boolean
          ): boolean => {
            return this.handleUpdateCheat(engineIndex, name, code, comments, enabled);
          },
          onRemoveCheat: (engineIndex: number) => {
            this.handleRemoveCheat(engineIndex);
          },
        })
      }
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
