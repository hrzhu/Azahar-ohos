// Copyright 2026 Azahar for HarmonyOS NEXT Project
// SPDX-License-Identifier: GPL-3.0-or-later

import { common } from '@kit.AbilityKit';
import { BusinessError, zlib } from '@kit.BasicServicesKit';
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import azaharNapi, { SaveDirectories } from 'libentry.so';
import {
  formatUserDirDisplayRoot,
  isPublicDownloadPath,
  PUBLIC_DISPLAY_ROOT,
  SANDBOX_DISPLAY_ROOT
} from './UserDataDirManager';

const DOMAIN = 0xD001;
const TAG = 'AzaharSaveBackup';

const COPY_CHUNK_BYTES: number = 64 * 1024;
const ICON_CACHE_SUBDIR: string = 'rom_icons';

export interface SaveDirStat {
  key: string;
  label: string;
  description: string;
  path: string;
  displayPath: string;
  exists: boolean;
  fileCount: number;
  totalBytes: number;
}

export interface SaveOverview {
  userDir: string;
  isPublicStorage: boolean;
  displayRoot: string;
  items: SaveDirStat[];
  totalFileCount: number;
  totalBytes: number;
}

export interface ExportSavesResult {
  ok: boolean;
  cancelled: boolean;
  empty: boolean;
  exportedFileName: string;
  exportedBytes: number;
  message: string;
}

interface DirStatsAccumulator {
  fileCount: number;
  totalBytes: number;
}

function stripTrailingSlash(path: string): string {
  let out: string = path;
  while (out.length > 1 && out.endsWith('/')) {
    out = out.substring(0, out.length - 1);
  }
  return out;
}

function formatShortDisplayPath(fullPath: string, fallbackSubdir: string): string {
  const clean: string = stripTrailingSlash(fullPath);
  if (isPublicDownloadPath(clean)) {
    return `${PUBLIC_DISPLAY_ROOT}/${fallbackSubdir}`;
  }
  const marker: string = '/files/surong';
  const idx: number = clean.indexOf(marker);
  if (idx >= 0) {
    return `应用沙箱${clean.substring(idx)}`;
  }
  return `${SANDBOX_DISPLAY_ROOT}/${fallbackSubdir}`;
}

function walkDirectoryStats(dirPath: string, acc: DirStatsAccumulator): void {
  const cleanDir: string = stripTrailingSlash(dirPath);
  try {
    if (!fs.accessSync(cleanDir)) {
      return;
    }
    const entries: string[] = fs.listFileSync(cleanDir);
    for (let i: number = 0; i < entries.length; i++) {
      const childPath: string = `${cleanDir}/${entries[i]}`;
      try {
        const st: fs.Stat = fs.statSync(childPath);
        if (st.isDirectory()) {
          walkDirectoryStats(childPath, acc);
        } else if (st.isFile()) {
          acc.fileCount += 1;
          acc.totalBytes += st.size > 0 ? st.size : 0;
        }
      } catch {
        // Ignore unreadable transient entry
      }
    }
  } catch (err) {
    hilog.warn(DOMAIN, TAG, 'Failed to scan save dir %{public}s: %{public}s',
      cleanDir, JSON.stringify(err));
  }
}

function buildSingleDirStat(
  key: string,
  label: string,
  description: string,
  rawPath: string
): SaveDirStat {
  const cleanPath: string = stripTrailingSlash(rawPath);
  let exists: boolean = false;
  const acc: DirStatsAccumulator = { fileCount: 0, totalBytes: 0 };
  if (cleanPath.length > 0) {
    try {
      exists = fs.accessSync(cleanPath);
      if (exists) {
        walkDirectoryStats(cleanPath, acc);
      }
    } catch {
      exists = false;
    }
  }
  return {
    key: key,
    label: label,
    description: description,
    path: cleanPath,
    displayPath: formatShortDisplayPath(cleanPath, key),
    exists: exists,
    fileCount: acc.fileCount,
    totalBytes: acc.totalBytes,
  };
}

export function inspectSaveDirectories(): SaveOverview {
  let dirs: SaveDirectories = {
    userDir: '',
    sdmcDir: '',
    nandDir: '',
    statesDir: '',
    logDir: '',
  };
  try {
    dirs = azaharNapi.getSaveDirectories();
  } catch (err) {
    hilog.warn(DOMAIN, TAG, 'getSaveDirectories failed: %{public}s', JSON.stringify(err));
  }

  const sdmc: SaveDirStat = buildSingleDirStat(
    'sdmc',
    'sdmc/（原生存档）',
    '游戏内正常保存的 SD 卡进度与扩展数据',
    dirs.sdmcDir
  );
  const nand: SaveDirStat = buildSingleDirStat(
    'nand',
    'nand/（系统数据）',
    '3DS 系统区域存档与共享配置数据',
    dirs.nandDir
  );
  const states: SaveDirStat = buildSingleDirStat(
    'states',
    'states/（即时存档）',
    '悬浮菜单 1~2 号快捷即时存档槽位',
    dirs.statesDir
  );
  const log: SaveDirStat = buildSingleDirStat(
    'log',
    'log/（运行日志）',
    '运行诊断日志（surong_log.txt），便于问题排查',
    dirs.logDir
  );

  const cleanUserDir: string = stripTrailingSlash(dirs.userDir);
  const items: SaveDirStat[] = [sdmc, nand, states, log];
  return {
    userDir: cleanUserDir,
    isPublicStorage: isPublicDownloadPath(cleanUserDir),
    displayRoot: formatUserDirDisplayRoot(cleanUserDir),
    items: items,
    totalFileCount: sdmc.fileCount + nand.fileCount + states.fileCount + log.fileCount,
    totalBytes: sdmc.totalBytes + nand.totalBytes + states.totalBytes + log.totalBytes,
  };
}

function padTwo(n: number): string {
  return n < 10 ? `0${n}` : `${n}`;
}

function buildBackupZipFileName(): string {
  const now: Date = new Date();
  const y: string = `${now.getFullYear()}`;
  const m: string = padTwo(now.getMonth() + 1);
  const d: string = padTwo(now.getDate());
  const hh: string = padTwo(now.getHours());
  const mm: string = padTwo(now.getMinutes());
  const ss: string = padTwo(now.getSeconds());
  return `surong_saves_${y}${m}${d}_${hh}${mm}${ss}.zip`;
}

function safeUnlink(filePath: string): void {
  if (filePath.length === 0) {
    return;
  }
  try {
    if (fs.accessSync(filePath)) {
      fs.unlinkSync(filePath);
    }
  } catch {
    // Ignore cleanup error
  }
}

/**
 * Packages non-empty sandbox save directories (sdmc/, nand/, states/) into a temporary .zip
 * archive via `@kit.BasicServicesKit` `zlib.compressFiles` (@since 12) and lets the user save
 * it to any public folder via `DocumentViewPicker.save()` (@since 9, zero extra permissions).
 * Never modifies or deletes original sandbox save files.
 */
export async function exportSavesAsZip(
  context: common.UIAbilityContext,
  cacheDir: string
): Promise<ExportSavesResult> {
  const overview: SaveOverview = inspectSaveDirectories();
  const nonEmptyDirs: string[] = [];
  for (let i: number = 0; i < overview.items.length; i++) {
    const item: SaveDirStat = overview.items[i];
    if (item.key !== 'log' && item.exists && item.fileCount > 0 && item.path.length > 0) {
      nonEmptyDirs.push(item.path);
    }
  }

  if (nonEmptyDirs.length === 0) {
    return {
      ok: false,
      cancelled: false,
      empty: true,
      exportedFileName: '',
      exportedBytes: 0,
      message: '当前暂无可导出的存档数据（sdmc、nand 与 states 目录均为空）。',
    };
  }

  const resolvedCacheDir: string = stripTrailingSlash(cacheDir.length > 0 ? cacheDir : context.cacheDir);
  const zipFileName: string = buildBackupZipFileName();
  const tmpZipPath: string = `${resolvedCacheDir}/${zipFileName}`;
  safeUnlink(tmpZipPath);

  let srcFile: fs.File | null = null;
  let dstFile: fs.File | null = null;

  try {
    const compressOptions: zlib.Options = {
      level: zlib.CompressLevel.COMPRESS_LEVEL_DEFAULT_COMPRESSION,
      memLevel: zlib.MemLevel.MEM_LEVEL_DEFAULT,
      strategy: zlib.CompressStrategy.COMPRESS_STRATEGY_DEFAULT_STRATEGY,
    };
    await zlib.compressFiles(nonEmptyDirs, tmpZipPath, compressOptions);

    const zipStat: fs.Stat = fs.statSync(tmpZipPath);
    const zipBytes: number = zipStat.size;

    const saveOptions: picker.DocumentSaveOptions = new picker.DocumentSaveOptions();
    saveOptions.newFileNames = [zipFileName];
    saveOptions.fileSuffixChoices = ['ZIP 压缩包|.zip'];
    saveOptions.pickerMode = picker.DocumentPickerMode.DEFAULT;

    const documentPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
    let savedUris: string[] = [];
    try {
      savedUris = await documentPicker.save(saveOptions);
    } catch (pickerErr) {
      const bErr: BusinessError = pickerErr as BusinessError;
      hilog.info(DOMAIN, TAG, 'DocumentViewPicker.save cancelled or closed (code=%{public}d)', bErr.code ?? -1);
      return {
        ok: false,
        cancelled: true,
        empty: false,
        exportedFileName: zipFileName,
        exportedBytes: 0,
        message: '已取消导出存档备份。',
      };
    }

    if (!Array.isArray(savedUris) || savedUris.length === 0 || savedUris[0].length === 0) {
      return {
        ok: false,
        cancelled: true,
        empty: false,
        exportedFileName: zipFileName,
        exportedBytes: 0,
        message: '已取消导出存档备份。',
      };
    }

    const targetUri: string = savedUris[0];
    srcFile = fs.openSync(tmpZipPath, fs.OpenMode.READ_ONLY);
    dstFile = fs.openSync(targetUri, fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);

    const buffer: ArrayBuffer = new ArrayBuffer(COPY_CHUNK_BYTES);
    let offset: number = 0;
    while (true) {
      const bytesRead: number = fs.readSync(srcFile.fd, buffer, { offset: offset, length: COPY_CHUNK_BYTES });
      if (bytesRead <= 0) {
        break;
      }
      fs.writeSync(dstFile.fd, buffer, { length: bytesRead });
      offset += bytesRead;
    }

    hilog.info(DOMAIN, TAG, 'Exported save backup %{public}s (%{public}d bytes)', zipFileName, zipBytes);
    return {
      ok: true,
      cancelled: false,
      empty: false,
      exportedFileName: zipFileName,
      exportedBytes: zipBytes,
      message: `已成功导出存档备份：${zipFileName}`,
    };
  } catch (err) {
    const bErr: BusinessError = err as BusinessError;
    hilog.error(DOMAIN, TAG, 'exportSavesAsZip failed: code=%{public}d msg=%{public}s',
      bErr.code ?? -1, bErr.message ?? JSON.stringify(err));
    return {
      ok: false,
      cancelled: false,
      empty: false,
      exportedFileName: zipFileName,
      exportedBytes: 0,
      message: '导出存档备份失败，请确认目标存储空间充足后重试。',
    };
  } finally {
    if (srcFile !== null) {
      try {
        fs.closeSync(srcFile);
      } catch {
        // Ignore close error
      }
    }
    if (dstFile !== null) {
      try {
        fs.closeSync(dstFile);
      } catch {
        // Ignore close error
      }
    }
    safeUnlink(tmpZipPath);
  }
}

export function clearIconCacheDirectory(cacheDir: string): void {
  if (cacheDir.length === 0) {
    return;
  }
  const iconDir: string = `${stripTrailingSlash(cacheDir)}/${ICON_CACHE_SUBDIR}`;
  try {
    if (!fs.accessSync(iconDir)) {
      return;
    }
    const entries: string[] = fs.listFileSync(iconDir);
    for (let i: number = 0; i < entries.length; i++) {
      safeUnlink(`${iconDir}/${entries[i]}`);
    }
  } catch (err) {
    hilog.warn(DOMAIN, TAG, 'clearIconCacheDirectory failed: %{public}s', JSON.stringify(err));
  }
}
