/**
 * Emulation thread state machine values (`RuntimeStats.state`):
 * - 0: Idle
 * - 1: Running
 * - 2: Paused
 * - 3: Stopping
 */
export const enum EmulationState {
  Idle = 0,
  Running = 1,
  Paused = 2,
  Stopping = 3,
}

/**
 * Structured ROM launch / validation error codes (`LaunchResult.code`, `RomMetadata.errorCode`,
 * `RuntimeStats.lastErrorCode`):
 */
export const enum LaunchErrorCode {
  Success = 0,
  InvalidArgument = 1,
  InvalidFd = 2,
  FileNotFound = 3,
  SurfaceNotReady = 4,
  EncryptedRom = 5,
  CorruptedOrInvalidFormat = 6,
  UnsupportedFormat = 7,
  GraphicsInitFailed = 8,
  BusyOrInvalidState = 9,
  InternalError = 10,
}

/**
 * Canonical 3DS button identifiers (`setButtonState`, `setGamepadButtonMapping`).
 */
export const enum Button3DS {
  A = 0,
  B = 1,
  X = 2,
  Y = 3,
  Up = 4,
  Down = 5,
  Left = 6,
  Right = 7,
  L = 8,
  R = 9,
  ZL = 10,
  ZR = 11,
  Start = 12,
  Select = 13,
  Home = 14,
}

/**
 * Canonical 3DS analog stick identifiers (`setAnalogState`).
 */
export const enum Analog3DS {
  CirclePad = 0,
  CStick = 1,
}

/**
 * Dual-screen mobile layout presets (`setScreenLayout`, `ScreenLayoutMetrics.layoutMode` / `effectiveMode`).
 */
export const enum ScreenLayoutMode {
  Auto = 0,
  PortraitStacked = 1,
  LandscapeSideBySide = 2,
  LandscapeSingleScreen = 3,
}

/**
 * Standard HarmonyOS physical gamepad key codes (`setGamepadButtonMapping`, `getGamepadButtonMapping`).
 */
export const enum GamepadKeyCode {
  DpadUp = 2012,
  DpadDown = 2013,
  DpadLeft = 2014,
  DpadRight = 2015,
  ButtonA = 2301,
  ButtonB = 2302,
  ButtonC = 2303,
  ButtonX = 2304,
  ButtonY = 2305,
  ButtonZ = 2306,
  ButtonL1 = 2307,
  ButtonR1 = 2308,
  ButtonL2 = 2309,
  ButtonR2 = 2310,
  ButtonSelect = 2311,
  ButtonStart = 2312,
  ButtonMode = 2313,
  ButtonThumbL = 2314,
  ButtonThumbR = 2315,
}

/**
 * Structured Save State error codes (`SaveStateResult.code`).
 */
export const enum SaveStateErrorCode {
  Success = 0,
  InvalidSlot = 1,
  NotRunning = 2,
  SlotNotFound = 3,
  BuildMismatch = 4,
  AsyncPendingTimeout = 5,
  Busy = 6,
  IoError = 7,
  InternalError = 8,
}

export interface SaveDirectories {
  userDir: string;
  sdmcDir: string;
  nandDir: string;
  statesDir: string;
  logDir: string;
}

export interface DirectoryProbeResult {
  ok: boolean;
  errnoCode: number;
  stage: string;
  message: string;
}

export interface SwitchUserDirResult {
  ok: boolean;
  userDir: string;
  message: string;
}

export interface LaunchResult {
  ok: boolean;
  code: number;
  message: string;
}

export interface SafeAreaInsets {
  top: number;
  bottom: number;
  left: number;
  right: number;
}

export interface ScreenRectMetrics {
  left: number;
  top: number;
  width: number;
  height: number;
  visible: boolean;
}

export interface ScreenLayoutMetrics {
  surfaceWidth: number;
  surfaceHeight: number;
  layoutMode: number;
  effectiveMode: number;
  swapScreen: boolean;
  safeArea: SafeAreaInsets;
  topScreen: ScreenRectMetrics;
  bottomScreen: ScreenRectMetrics;
}

export interface GamepadStatus {
  /** True when Game Controller Kit (libohgame_controller.z.so, API 21+) loaded at runtime */
  available: boolean;
  connectedCount: number;
  activeDeviceName: string;
  /** Unix epoch timestamp (ms) of the last physical gamepad button or non-deadzone axis input */
  lastInputTimestampMs: number;
}

export interface GamepadButtonBinding {
  keyCode: number;
  button: number;
}

export interface GamepadLastKeyEvent {
  keyCode: number;
  seq: number;
}

export interface SaveStateResult {
  ok: boolean;
  code: number;
  message: string;
}

export interface SaveStateSlotInfo {
  slot: number;
  exists: boolean;
  timestampMs: number;
  /** 'empty' | 'ok' | 'outdated' */
  status: string;
}

export interface CheatEntryInfo {
  index: number;
  name: string;
  code: string;
  comments: string;
  enabled: boolean;
}

export interface RomMetadata {
  ok: boolean;
  errorCode: number;
  errorMessage: string;
  title: string;
  publisher: string;
  productCode: string;
  programId: string;
  format: string;
  regions: string;
  fileSize: number;
  iconWidth: number;
  iconHeight: number;
  /** 48x48 RGBA_8888 pixel buffer (9216 bytes) when SMDH icon is present, otherwise null */
  iconRgba: ArrayBuffer | null;
}

export interface RuntimeStats {
  state: number;
  backend: number;
  audioMuted: boolean;
  surfaceReady: boolean;
  surfaceWidth: number;
  surfaceHeight: number;
  systemFps: number;
  gameFps: number;
  emulationSpeed: number;
  totalFrames: number;
  statusText: string;
  lastErrorCode: number;
  lastError: string;
  gamepadConnectedCount: number;
  activeGamepadName: string;
  lastGamepadInputMs: number;
}

export const add: (a: number, b: number) => number;
export const initEnv: (filesDir: string, resMgr?: Object, userDirOverride?: string) => string;
export const probeDirectoryWritable: (dirPath: string) => DirectoryProbeResult;
export const switchUserDirectory: (newUserDir: string) => SwitchUserDirResult;
export const getSaveDirectories: () => SaveDirectories;
export const resolveTestRomPath: () => string;
export const listTestRoms: () => string[];

export const onSurfaceCreated: (surfaceId: string, width: number, height: number) => boolean;
export const onSurfaceChanged: (surfaceId: string, width: number, height: number) => void;
export const onSurfaceDestroyed: (surfaceId: string) => void;
export const setGraphicsBackend: (backend: number) => boolean;

export const startEmulation: (romPath: string) => boolean;
export const startEmulationPath: (romPath: string) => Promise<LaunchResult>;
export const startEmulationFd: (fd: number, fileName: string) => Promise<LaunchResult>;
export const pauseEmulation: () => boolean;
export const resumeEmulation: () => boolean;
export const restartEmulation: () => Promise<LaunchResult>;
export const requestStopEmulation: () => void;
export const stopEmulationAsync: () => Promise<void>;
export const stopEmulation: () => void;

export const onAppBackground: () => void;
export const onAppForeground: () => void;

export const setAudioMuted: (muted: boolean) => void;
export const isAudioMuted: () => boolean;
export const setAudioPaused: (paused: boolean) => void;
export const isAudioPaused: () => boolean;

/**
 * Async shader compilation preference (Vulkan only; forced off on OpenGL ES).
 * Upstream RasterizerVulkan reads it once at init, so changes apply on the next start/restart.
 */
export const setAsyncShaderCompilation: (enabled: boolean) => void;
export const getAsyncShaderCompilation: () => boolean;

/**
 * Internal resolution scaling factor (1 or 2, default 1). Applies on the next start/restart.
 */
export const setResolutionFactor: (factor: number) => void;
export const getResolutionFactor: () => number;

/**
 * Frame limiter toggle (default true = 100% speed, false = unlimited).
 */
export const setFrameLimitEnabled: (enabled: boolean) => void;
export const getFrameLimitEnabled: () => boolean;

/**
 * SPIR-V shader generation, optimizer bypass, and disk shader cache toggles.
 * All default true; apply on the next start/restart.
 */
export const setSpirvShaderGen: (enabled: boolean) => void;
export const getSpirvShaderGen: () => boolean;
export const setDisableSpirvOptimizer: (enabled: boolean) => void;
export const getDisableSpirvOptimizer: () => boolean;
export const setUseDiskShaderCache: (enabled: boolean) => void;
export const getUseDiskShaderCache: () => boolean;

/**
 * 3DS emulated hardware region (-1 = Auto-Select, 0 = JPN, 1 = USA, 2 = EUR, 3 = AUS,
 * 4 = CHN, 5 = KOR, 6 = TWN). Applies on the next start/restart.
 */
export const setRegionValue: (region: number) => void;
export const getRegionValue: () => number;

/**
 * Apply region-free SMDH patch to installed applications (default true).
 * Applies on the next start/restart.
 */
export const setApplyRegionFreePatch: (enabled: boolean) => void;
export const getApplyRegionFreePatch: () => boolean;

/**
 * 3DS NAND System Config Savegame (Service::CFG) language & country accessors.
 * Reads/writes the active NANDDir directly; mutations require Idle state.
 * Language codes: 0..11 (JP, EN, FR, DE, IT, ES, ZH, KO, NL, PT, RU, TW).
 * Country codes: 1..186 (133 valid 3DS countries, default 49 = United States).
 */
export const getSystemLanguage: () => number;
export const setSystemLanguage: (language: number) => boolean;
export const getSystemCountryCode: () => number;
export const setSystemCountryCode: (countryCode: number) => boolean;
/**
 * Checks whether the current NAND country code is valid for `region` (bit 0) and any
 * linked SecureInfo_A console region (bit 1). Returns 0 when compatible.
 */
export const getCountryCompatibility: (region: number) => number;

export const setButtonState: (button: number, pressed: boolean) => void;
export const setAnalogState: (analog: number, x: number, y: number) => void;
export const setMicBlowing: (active: boolean) => void;
export const resetAllInputs: () => void;
export const touchDown: (x: number, y: number) => boolean;
export const touchMove: (x: number, y: number) => boolean;
export const touchUp: () => void;

export const setScreenLayout: (
  mode: number,
  swapScreen: boolean,
  safeTop?: number,
  safeBottom?: number,
  safeLeft?: number,
  safeRight?: number
) => ScreenLayoutMetrics;
export const setSafeAreaInsets: (
  top: number,
  bottom: number,
  left: number,
  right: number
) => ScreenLayoutMetrics;
export const getScreenLayoutMetrics: () => ScreenLayoutMetrics;

export const getGamepadStatus: () => GamepadStatus;
export const setGamepadButtonMapping: (physicalKeyCode: number, button: number) => boolean;
export const getGamepadButtonMapping: () => GamepadButtonBinding[];
export const resetGamepadMapping: () => void;
export const dispatchGamepadKeyEvent: (keyCode: number, pressed: boolean) => void;
export const getLastPressedGamepadKey: () => GamepadLastKeyEvent;
export const setSwitchProFixEnabled: (enabled: boolean) => void;
export const isSwitchProFixEnabled: () => boolean;

export const saveState: (slot: number) => Promise<SaveStateResult>;
export const loadState: (slot: number) => Promise<SaveStateResult>;
export const deleteSaveState: (slot: number) => boolean;
export const listSaveStates: () => SaveStateSlotInfo[];

export const parseRomMetadata: (fd: number, fileName: string) => RomMetadata;
/** Parses metadata from an app-sandbox absolute path (e.g. installed CIA `.app` content). */
export const parseRomMetadataPath: (path: string) => RomMetadata;

/**
 * CIA install result codes (`CiaInspectResult.code`, `CiaInstallResult.code`).
 * 0~6 mirror upstream Service::AM::InstallStatus.
 */
export const enum CiaInstallCode {
  Success = 0,
  ErrorFailedToOpenFile = 1,
  ErrorFileNotFound = 2,
  ErrorAborted = 3,
  ErrorInvalid = 4,
  ErrorEncrypted = 5,
  ErrorCannotCheckBundle = 6,
  ErrorBusy = 7,
  ErrorInternal = 8,
}

/** 0: application (00040000), 1: update (0004000E), 2: DLC (0004008C), 3: other */
export const enum CiaTitleType {
  Application = 0,
  Update = 1,
  Dlc = 2,
  Other = 3,
}

export interface CiaTitleInfo {
  /** 16-digit uppercase hex title ID */
  titleId: string;
  titleType: number;
  version: number;
  contentSize: number;
  title: string;
  publisher: string;
  regions: string;
  iconWidth: number;
  iconHeight: number;
  iconRgba: ArrayBuffer | null;
}

export interface CiaInspectResult {
  ok: boolean;
  code: number;
  message: string;
  isCompressed: boolean;
  isBundle: boolean;
  totalContentSize: number;
  titles: CiaTitleInfo[];
}

export interface CiaInstalledApp {
  titleId: string;
  /** Bootable `.app` path inside the app sandbox; empty if not resolved */
  contentPath: string;
}

export interface CiaInstallResult {
  ok: boolean;
  code: number;
  message: string;
  titles: CiaTitleInfo[];
  installedApps: CiaInstalledApp[];
}

/** Reads CIA/ZCIA/BCIA headers without installing. Never closes `fd`. */
export const inspectCia: (fd: number, fileName: string) => CiaInspectResult;
/**
 * Installs a CIA into the emulated SD card / NAND on a worker thread. `fd` is duplicated
 * natively, so callers may close it after the promise resolves. Rejected while a game is running.
 */
export const installCia: (
  fd: number,
  fileName: string,
  onProgress?: (done: number, total: number, subIndex: number) => void
) => Promise<CiaInstallResult>;
export const getInstalledAppContentPath: (titleId: string) => string;
/** Removes installed content of the app plus its update/DLC. Save data is kept. */
export const uninstallTitle: (titleId: string) => boolean;

/** Active emulation session 16-digit uppercase hex Title ID, or empty string when idle. */
export const getActiveTitleId: () => string;
/** Lists cheats currently loaded in Azahar's CheatEngine for the active game. */
export const getCheats: () => CheatEntryInfo[];
/** Toggles a cheat by engine index and persists to cheats/<TitleID>.txt. */
export const setCheatEnabled: (index: number, enabled: boolean) => boolean;
/** Enables or disables all cheats currently in CheatEngine and persists. */
export const setAllCheatsEnabled: (enabled: boolean) => boolean;
/** Validates and adds a Gateway/AR cheat to CheatEngine; returns new engine index or -1 on error. */
export const addCheat: (name: string, code: string, comments: string, enabled: boolean) => number;
/** Updates an existing cheat at engine index and persists. */
export const updateCheat: (
  index: number,
  name: string,
  code: string,
  comments: string,
  enabled: boolean
) => boolean;
/** Removes an existing cheat at engine index and persists. */
export const removeCheat: (index: number) => boolean;

export const getRuntimeStats: () => RuntimeStats;
