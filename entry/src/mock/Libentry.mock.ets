import {
  LaunchResult,
  RomMetadata,
  RuntimeStats,
  SaveDirectories,
  SaveStateResult,
  SaveStateSlotInfo
} from 'libentry.so';

const NativeMock: Record<string, Object> = {
  'add': (a: number, b: number): number => {
    return a + b;
  },
  'initEnv': (filesDir: string): string => {
    return `${filesDir}/roms/test.3dsx`;
  },
  'getSaveDirectories': (): SaveDirectories => {
    const dirs: SaveDirectories = {
      userDir: '/data/storage/el2/base/haps/entry/files/azahar/',
      sdmcDir: '/data/storage/el2/base/haps/entry/files/azahar/sdmc/',
      nandDir: '/data/storage/el2/base/haps/entry/files/azahar/nand/',
      statesDir: '/data/storage/el2/base/haps/entry/files/azahar/states/'
    };
    return dirs;
  },
  'resolveTestRomPath': (): string => {
    return '/data/storage/el2/base/haps/entry/files/roms/test.3dsx';
  },
  'listTestRoms': (): string[] => {
    return ['/data/storage/el2/base/haps/entry/files/roms/test.3dsx'];
  },
  'onSurfaceCreated': (): boolean => {
    return true;
  },
  'onSurfaceChanged': (): void => {
  },
  'onSurfaceDestroyed': (): void => {
  },
  'setGraphicsBackend': (): boolean => {
    return true;
  },
  'startEmulation': (): boolean => {
    return true;
  },
  'startEmulationPath': async (): Promise<LaunchResult> => {
    const res: LaunchResult = { ok: true, code: 0, message: 'OK' };
    return res;
  },
  'startEmulationFd': async (): Promise<LaunchResult> => {
    const res: LaunchResult = { ok: true, code: 0, message: 'OK' };
    return res;
  },
  'pauseEmulation': (): boolean => {
    return true;
  },
  'resumeEmulation': (): boolean => {
    return true;
  },
  'restartEmulation': async (): Promise<LaunchResult> => {
    const res: LaunchResult = { ok: true, code: 0, message: 'OK' };
    return res;
  },
  'requestStopEmulation': (): void => {
  },
  'stopEmulationAsync': async (): Promise<void> => {
  },
  'stopEmulation': (): void => {
  },
  'onAppBackground': (): void => {
  },
  'onAppForeground': (): void => {
  },
  'setAudioMuted': (): void => {
  },
  'isAudioMuted': (): boolean => {
    return false;
  },
  'setAudioPaused': (): void => {
  },
  'isAudioPaused': (): boolean => {
    return false;
  },
  'setAsyncShaderCompilation': (): void => {
  },
  'getAsyncShaderCompilation': (): boolean => {
    return false;
  },
  'setResolutionFactor': (): void => {
  },
  'getResolutionFactor': (): number => {
    return 1;
  },
  'setFrameLimitEnabled': (): void => {
  },
  'getFrameLimitEnabled': (): boolean => {
    return true;
  },
  'saveState': async (slot: number): Promise<SaveStateResult> => {
    const res: SaveStateResult = { ok: true, code: 0, message: `已保存至槽位 ${slot}` };
    return res;
  },
  'loadState': async (slot: number): Promise<SaveStateResult> => {
    const res: SaveStateResult = { ok: true, code: 0, message: `已读取槽位 ${slot}` };
    return res;
  },
  'deleteSaveState': (): boolean => {
    return true;
  },
  'listSaveStates': (): SaveStateSlotInfo[] => {
    return [];
  },
  'parseRomMetadata': (): RomMetadata => {
    const meta: RomMetadata = {
      ok: true,
      errorCode: 0,
      errorMessage: '',
      title: 'Mock Homebrew',
      publisher: 'Azahar',
      productCode: '',
      programId: '0000000000000000',
      format: '3DSX',
      regions: 'Region Free',
      fileSize: 1024,
      iconWidth: 0,
      iconHeight: 0,
      iconRgba: null
    };
    return meta;
  },
  'getRuntimeStats': (): RuntimeStats => {
    const stats: RuntimeStats = {
      state: 0,
      backend: 2,
      audioMuted: false,
      surfaceReady: true,
      surfaceWidth: 1080,
      surfaceHeight: 1920,
      systemFps: 0,
      gameFps: 0,
      emulationSpeed: 0,
      totalFrames: 0,
      statusText: 'Mock Ready',
      lastErrorCode: 0,
      lastError: '',
      gamepadConnectedCount: 0,
      activeGamepadName: '',
      lastGamepadInputMs: 0
    };
    return stats;
  }
};

export default NativeMock;
