import { RuntimeStats } from 'libentry.so';

const NativeMock: Record<string, Object> = {
  'add': (a: number, b: number): number => {
    return a + b;
  },
  'initEnv': (filesDir: string): string => {
    return `${filesDir}/roms/test.3dsx`;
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
  'stopEmulation': (): void => {
  },
  'getRuntimeStats': (): RuntimeStats => {
    const stats: RuntimeStats = {
      state: 0,
      backend: 2,
      surfaceReady: true,
      surfaceWidth: 1080,
      surfaceHeight: 1920,
      systemFps: 0,
      gameFps: 0,
      emulationSpeed: 0,
      totalFrames: 0,
      statusText: 'Mock Ready',
      lastError: ''
    };
    return stats;
  }
};

export default NativeMock;
