export interface RuntimeStats {
  state: number;
  backend: number;
  surfaceReady: boolean;
  surfaceWidth: number;
  surfaceHeight: number;
  systemFps: number;
  gameFps: number;
  emulationSpeed: number;
  totalFrames: number;
  statusText: string;
  lastError: string;
}

export const add: (a: number, b: number) => number;
export const initEnv: (filesDir: string, resMgr?: Object) => string;
export const resolveTestRomPath: () => string;
export const listTestRoms: () => string[];
export const onSurfaceCreated: (surfaceId: string, width: number, height: number) => boolean;
export const onSurfaceChanged: (surfaceId: string, width: number, height: number) => void;
export const onSurfaceDestroyed: (surfaceId: string) => void;
export const setGraphicsBackend: (backend: number) => boolean;
export const startEmulation: (romPath: string) => boolean;
export const stopEmulation: () => void;
export const getRuntimeStats: () => RuntimeStats;
