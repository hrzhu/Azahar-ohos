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

export interface SaveDirectories {
  userDir: string;
  sdmcDir: string;
  nandDir: string;
}

export interface LaunchResult {
  ok: boolean;
  code: number;
  message: string;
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
}

export const add: (a: number, b: number) => number;
export const initEnv: (filesDir: string, resMgr?: Object) => string;
export const getSaveDirectories: () => SaveDirectories;
export const resolveTestRomPath: () => string;
export const listTestRoms: () => string[];

export const onSurfaceCreated: (surfaceId: string, width: number, height: number) => boolean;
export const onSurfaceChanged: (surfaceId: string, width: number, height: number) => void;
export const onSurfaceDestroyed: (surfaceId: string) => void;
export const setGraphicsBackend: (backend: number) => boolean;

export const startEmulation: (romPath: string) => boolean;
export const startEmulationPath: (romPath: string) => LaunchResult;
export const startEmulationFd: (fd: number, fileName: string) => LaunchResult;
export const pauseEmulation: () => boolean;
export const resumeEmulation: () => boolean;
export const restartEmulation: () => LaunchResult;
export const stopEmulation: () => void;

export const onAppBackground: () => void;
export const onAppForeground: () => void;

export const setAudioMuted: (muted: boolean) => void;
export const isAudioMuted: () => boolean;
export const setAudioPaused: (paused: boolean) => void;
export const isAudioPaused: () => boolean;

export const parseRomMetadata: (fd: number, fileName: string) => RomMetadata;
export const getRuntimeStats: () => RuntimeStats;
