// Copyright 2026 Azahar for HarmonyOS NEXT Project
// SPDX-License-Identifier: GPL-3.0-or-later

import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo as fs, fileShare, fileUri, picker } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import azaharNapi, { RomMetadata } from 'libentry.so';
import { GameEntry, GameLibraryStore, UpsertResult } from '../store/GameLibraryStore';
import {
  LaunchErrorCodeValue,
  getLaunchErrorMessage
} from './NativeContract';
import {
  extractFileNameFromUri,
  hashStringId,
  isCiaFileName,
  isSupportedRomFileName,
  normalizeFormatBadge,
  stripFileExtension
} from './RomFormatUtil';

const DOMAIN = 0xD001;
const TAG = 'AzaharRomMgr';

const ICON_CACHE_SUBDIR: string = 'rom_icons';
const EXPECTED_ICON_SIZE: number = 48;
const EXPECTED_ICON_BYTES: number = EXPECTED_ICON_SIZE * EXPECTED_ICON_SIZE * 4;

export interface InspectRomResult {
  entry: GameEntry | null;
  errorCode: number;
  errorMessage: string;
}

export interface ImportSummary {
  importedCount: number;
  updatedCount: number;
  failedMessages: string[];
  cancelled: boolean;
}

export interface RelinkRomResult {
  entry: GameEntry | null;
  cancelled: boolean;
  errorCode: number;
  errorMessage: string;
}

export interface OpenRomFdResult {
  ok: boolean;
  fd: number;
  file: fs.File | null;
  errorCode: number;
  errorMessage: string;
  uriAuthPersisted: boolean;
  uriPermissionExpired: boolean;
}

export interface SandboxRomItem {
  path: string;
  fileName: string;
  title: string;
  format: string;
  fileSize: number;
}

function ensureIconCacheDir(cacheDir: string): string {
  const dirPath: string = `${cacheDir}/${ICON_CACHE_SUBDIR}`;
  try {
    if (!fs.accessSync(dirPath)) {
      fs.mkdirSync(dirPath, true);
    }
  } catch (err) {
    hilog.warn(DOMAIN, TAG, 'mkdir icon cache dir failed: %{public}s', JSON.stringify(err));
  }
  return dirPath;
}

export function deleteIconCacheFile(iconCachePath: string): void {
  if (iconCachePath.length === 0) {
    return;
  }
  try {
    if (fs.accessSync(iconCachePath)) {
      fs.unlinkSync(iconCachePath);
    }
  } catch (err) {
    hilog.warn(DOMAIN, TAG, 'Failed to remove icon cache file: %{public}s', JSON.stringify(err));
  }
}

export function toDisplayImageUri(iconCachePath: string): string {
  if (iconCachePath.length === 0) {
    return '';
  }
  if (iconCachePath.startsWith('file://')) {
    return iconCachePath;
  }
  try {
    return fileUri.getUriFromPath(iconCachePath);
  } catch {
    return `file://${iconCachePath}`;
  }
}

export async function cacheIconRgbaAsPng(
  iconRgba: ArrayBuffer | null,
  width: number,
  height: number,
  cacheDir: string,
  entryId: string
): Promise<string> {
  if (iconRgba === null || cacheDir.length === 0) {
    return '';
  }
  const safeWidth: number = width > 0 ? width : EXPECTED_ICON_SIZE;
  const safeHeight: number = height > 0 ? height : EXPECTED_ICON_SIZE;
  const expectedBytes: number = safeWidth * safeHeight * 4;
  if (iconRgba.byteLength !== expectedBytes || (safeWidth === EXPECTED_ICON_SIZE && iconRgba.byteLength !== EXPECTED_ICON_BYTES)) {
    hilog.warn(DOMAIN, TAG, 'Unexpected icon buffer size: %{public}d (expected %{public}d)',
      iconRgba.byteLength, expectedBytes);
    return '';
  }

  const iconDir: string = ensureIconCacheDir(cacheDir);
  const outPath: string = `${iconDir}/${entryId}.png`;
  let pixelMap: image.PixelMap | null = null;
  let packer: image.ImagePacker | null = null;
  let outFile: fs.File | null = null;

  try {
    const initOpts: image.InitializationOptions = {
      size: { width: safeWidth, height: safeHeight },
      srcPixelFormat: image.PixelMapFormat.RGBA_8888,
      pixelFormat: image.PixelMapFormat.RGBA_8888,
      alphaType: image.AlphaType.OPAQUE,
      editable: false,
    };
    pixelMap = image.createPixelMapSync(iconRgba, initOpts);
    packer = image.createImagePacker();
    outFile = fs.openSync(
      outPath,
      fs.OpenMode.CREATE | fs.OpenMode.TRUNC | fs.OpenMode.READ_WRITE
    );
    const packOpts: image.PackingOption = {
      format: 'image/png',
      quality: 100,
    };
    await packer.packToFile(pixelMap, outFile.fd, packOpts);
    return outPath;
  } catch (err) {
    hilog.warn(DOMAIN, TAG, 'Failed to cache icon PNG: %{public}s', JSON.stringify(err));
    deleteIconCacheFile(outPath);
    return '';
  } finally {
    if (packer !== null) {
      try {
        await packer.release();
      } catch {
        // Ignore release error
      }
    }
    if (pixelMap !== null) {
      try {
        await pixelMap.release();
      } catch {
        // Ignore release error
      }
    }
    if (outFile !== null) {
      try {
        fs.closeSync(outFile);
      } catch {
        // Ignore close error
      }
    }
  }
}

const FOLDER_AUTH_SYSCAP: string = 'SystemCapability.FileManagement.AppFileService.FolderAuthorization';

function supportsFolderAuthorization(): boolean {
  try {
    return canIUse(FOLDER_AUTH_SYSCAP);
  } catch {
    return false;
  }
}

/**
 * Checks whether the URI already holds persistent read authorization, and if not,
 * attempts `fileShare.persistPermission`. Guarded by `canIUse` so devices without
 * `FolderAuthorization` (or returning error 801 / 201 / 13900001) gracefully fall
 * back to temporary picker access.
 */
export async function tryPersistReadPermission(uri: string): Promise<boolean> {
  if (!supportsFolderAuthorization()) {
    hilog.info(DOMAIN, TAG, 'FolderAuthorization SysCap unavailable; using temporary URI access');
    return false;
  }
  const policy: fileShare.PolicyInfo = {
    uri: uri,
    operationMode: fileShare.OperationMode.READ_MODE,
  };
  const policies: fileShare.PolicyInfo[] = [policy];

  try {
    const status: boolean[] = await fileShare.checkPersistentPermission(policies);
    if (status.length > 0 && status[0] === true) {
      return true;
    }
  } catch (err) {
    const bErr: BusinessError = err as BusinessError;
    hilog.info(DOMAIN, TAG, 'checkPersistentPermission unavailable: code=%{public}d', bErr.code ?? -1);
  }

  try {
    await fileShare.persistPermission(policies);
    hilog.info(DOMAIN, TAG, 'URI read permission persisted successfully');
    return true;
  } catch (err) {
    const bErr: BusinessError = err as BusinessError;
    hilog.info(DOMAIN, TAG,
      'persistPermission degraded to temporary URI access (code=%{public}d, msg=%{public}s)',
      bErr.code ?? -1, bErr.message ?? '');
    return false;
  }
}

/**
 * Attempts to activate persistent read authorization before opening a ROM URI.
 * Guarded by `canIUse` and never throws on unsupported devices or revoked URIs.
 */
export async function tryActivateReadPermission(uri: string, knownPersisted: boolean): Promise<boolean> {
  if (!knownPersisted || !supportsFolderAuthorization()) {
    return false;
  }
  const policies: fileShare.PolicyInfo[] = [{
    uri: uri,
    operationMode: fileShare.OperationMode.READ_MODE,
  }];
  try {
    await fileShare.activatePermission(policies);
    return true;
  } catch (err) {
    const bErr: BusinessError = err as BusinessError;
    hilog.info(DOMAIN, TAG, 'activatePermission failed (code=%{public}d, msg=%{public}s)',
      bErr.code ?? -1, bErr.message ?? '');
    return false;
  }
}

/**
 * Best-effort release of persistent read authorization when a library entry is removed.
 * Guarded by `canIUse`; swallows any error and never touches the underlying user file.
 */
export async function tryRevokeReadPermission(uri: string, knownPersisted: boolean): Promise<void> {
  if (uri.length === 0 || !knownPersisted || !supportsFolderAuthorization()) {
    return;
  }
  const policies: fileShare.PolicyInfo[] = [{
    uri: uri,
    operationMode: fileShare.OperationMode.READ_MODE,
  }];
  try {
    await fileShare.deactivatePermission(policies);
  } catch (err) {
    const bErr: BusinessError = err as BusinessError;
    hilog.info(DOMAIN, TAG, 'deactivatePermission ignored (code=%{public}d)', bErr.code ?? -1);
  }
  try {
    await fileShare.revokePermission(policies);
  } catch (err) {
    const bErr: BusinessError = err as BusinessError;
    hilog.info(DOMAIN, TAG, 'revokePermission ignored (code=%{public}d)', bErr.code ?? -1);
  }
}

export async function pickRomUris(
  context: common.UIAbilityContext,
  multiSelect: boolean,
  includeCia: boolean = true
): Promise<string[]> {
  try {
    const options: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
    options.selectMode = picker.DocumentSelectMode.FILE;
    options.maxSelectNumber = multiSelect ? 50 : 1;
    options.fileSuffixFilters = includeCia
      ? [
        '3DS 应用与安装包|.3ds,.cci,.zcci,.cxi,.zcxi,.3dsx,.z3dsx,.cia,.zcia,.bcia',
        '3DS 安装包|.cia,.zcia,.bcia',
        '所有文件 (*.*)|.*',
      ]
      : [
        '3DS ROM|.3ds,.cci,.zcci,.cxi,.zcxi,.3dsx,.z3dsx',
        '所有文件 (*.*)|.*',
      ];
    const documentPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
    const uris: string[] = await documentPicker.select(options);
    return Array.isArray(uris) ? uris : [];
  } catch (err) {
    const bErr: BusinessError = err as BusinessError;
    hilog.info(DOMAIN, TAG, 'DocumentViewPicker cancelled or closed (code=%{public}d)', bErr.code ?? -1);
    return [];
  }
}

export async function inspectAndBuildGameEntry(
  uri: string,
  cacheDir: string,
  isSandbox: boolean = false,
  preferredId?: string
): Promise<InspectRomResult> {
  const fileName: string = extractFileNameFromUri(uri);
  if (!isSandbox && !isSupportedRomFileName(fileName)) {
    const unsupportedMsg: string = isCiaFileName(fileName)
      ? '.cia / .zcia / .bcia 为安装包，请通过「+」按钮直接安装，不可作为普通 ROM 导入或重新定位。'
      : getLaunchErrorMessage(LaunchErrorCodeValue.UNSUPPORTED_FORMAT);
    return {
      entry: null,
      errorCode: LaunchErrorCodeValue.UNSUPPORTED_FORMAT,
      errorMessage: unsupportedMsg,
    };
  }
  let file: fs.File | null = null;
  let meta: RomMetadata | null = null;

  try {
    file = fs.openSync(uri, fs.OpenMode.READ_ONLY);
    meta = azaharNapi.parseRomMetadata(file.fd, fileName);
  } catch (err) {
    const bErr: BusinessError = err as BusinessError;
    hilog.warn(DOMAIN, TAG, 'Failed to open/parse ROM uri=%{public}s code=%{public}d',
      fileName, bErr.code ?? -1);
    return {
      entry: null,
      errorCode: LaunchErrorCodeValue.INVALID_FD,
      errorMessage: getLaunchErrorMessage(LaunchErrorCodeValue.INVALID_FD),
    };
  } finally {
    if (file !== null) {
      try {
        fs.closeSync(file);
      } catch {
        // Ignore close error
      }
      file = null;
    }
  }

  if (meta === null) {
    return {
      entry: null,
      errorCode: LaunchErrorCodeValue.INTERNAL_ERROR,
      errorMessage: getLaunchErrorMessage(LaunchErrorCodeValue.INTERNAL_ERROR),
    };
  }

  if (!meta.ok) {
    return {
      entry: null,
      errorCode: meta.errorCode,
      errorMessage: getLaunchErrorMessage(meta.errorCode, meta.errorMessage),
    };
  }

  // Only persist URI read permission after validation succeeds so invalid/encrypted files
  // never leak persistent URI quota.
  const authPersisted: boolean = isSandbox ? true : await tryPersistReadPermission(uri);

  const entryId: string = preferredId !== undefined && preferredId.length > 0
    ? preferredId
    : `rom_${hashStringId(uri)}`;
  const iconCachePath: string = await cacheIconRgbaAsPng(
    meta.iconRgba,
    meta.iconWidth,
    meta.iconHeight,
    cacheDir,
    entryId
  );

  const fallbackTitle: string = stripFileExtension(fileName);
  const resolvedTitle: string = meta.title.trim().length > 0 ? meta.title.trim() : fallbackTitle;
  const entry: GameEntry = {
    id: entryId,
    uri: uri,
    fileName: fileName,
    title: resolvedTitle,
    publisher: meta.publisher.trim(),
    regions: meta.regions.trim(),
    format: normalizeFormatBadge(meta.format, fileName),
    productCode: meta.productCode.trim(),
    programId: meta.programId.trim(),
    fileSize: meta.fileSize,
    iconCachePath: iconCachePath,
    lastPlayedAt: 0,
    addedAt: Date.now(),
    uriInvalid: false,
    uriAuthPersisted: authPersisted,
    isSandbox: isSandbox,
    installedTitleId: '',
  };

  return {
    entry: entry,
    errorCode: LaunchErrorCodeValue.SUCCESS,
    errorMessage: '',
  };
}

export async function importRomUris(
  uris: string[],
  cacheDir: string
): Promise<ImportSummary> {
  if (uris.length === 0) {
    return {
      importedCount: 0,
      updatedCount: 0,
      failedMessages: [],
      cancelled: true,
    };
  }

  const store: GameLibraryStore = GameLibraryStore.getInstance();
  let importedCount: number = 0;
  let updatedCount: number = 0;
  const failedMessages: string[] = [];

  for (let i: number = 0; i < uris.length; i++) {
    const uri: string = uris[i];
    const displayName: string = extractFileNameFromUri(uri);
    const inspected: InspectRomResult = await inspectAndBuildGameEntry(uri, cacheDir, false);
    if (inspected.entry === null) {
      failedMessages.push(`${displayName}：${inspected.errorMessage}`);
      continue;
    }

    const res: UpsertResult = await store.upsertEntry(inspected.entry);
    for (let j: number = 0; j < res.replacedIconPaths.length; j++) {
      deleteIconCacheFile(res.replacedIconPaths[j]);
    }
    if (res.updatedExisting) {
      updatedCount += 1;
    } else {
      importedCount += 1;
    }
  }

  return {
    importedCount: importedCount,
    updatedCount: updatedCount,
    failedMessages: failedMessages,
    cancelled: false,
  };
}

export async function importRomsWithPicker(
  context: common.UIAbilityContext,
  cacheDir: string
): Promise<ImportSummary> {
  const uris: string[] = await pickRomUris(context, true, false);
  return await importRomUris(uris, cacheDir);
}

export async function relinkRomWithPicker(
  context: common.UIAbilityContext,
  cacheDir: string,
  targetEntry: GameEntry
): Promise<RelinkRomResult> {
  const uris: string[] = await pickRomUris(context, false, false);
  if (uris.length === 0) {
    return {
      entry: null,
      cancelled: true,
      errorCode: LaunchErrorCodeValue.SUCCESS,
      errorMessage: '',
    };
  }

  const inspected: InspectRomResult = await inspectAndBuildGameEntry(
    uris[0],
    cacheDir,
    false,
    targetEntry.id
  );
  if (inspected.entry === null) {
    return {
      entry: null,
      cancelled: false,
      errorCode: inspected.errorCode,
      errorMessage: inspected.errorMessage,
    };
  }

  const store: GameLibraryStore = GameLibraryStore.getInstance();
  const res: UpsertResult = await store.relinkEntry(targetEntry.id, inspected.entry);
  for (let i: number = 0; i < res.replacedIconPaths.length; i++) {
    deleteIconCacheFile(res.replacedIconPaths[i]);
  }
  // Release persistent read permission on the replaced old URI if no other entry still references it
  if (!targetEntry.isSandbox &&
    targetEntry.uriAuthPersisted &&
    targetEntry.uri.length > 0 &&
    targetEntry.uri !== inspected.entry.uri) {
    const stillReferenced: boolean = res.entries.some((item: GameEntry) => item.uri === targetEntry.uri);
    if (!stillReferenced) {
      await tryRevokeReadPermission(targetEntry.uri, true);
    }
  }
  const updated: GameEntry | undefined = res.entries.find((item: GameEntry) => item.id === targetEntry.id);
  return {
    entry: updated ?? inspected.entry,
    cancelled: false,
    errorCode: LaunchErrorCodeValue.SUCCESS,
    errorMessage: '',
  };
}

export async function openRomReadOnlyFd(
  uri: string,
  knownPersisted: boolean,
  isSandbox: boolean
): Promise<OpenRomFdResult> {
  let activePersisted: boolean = isSandbox ? true : false;
  if (!isSandbox && knownPersisted) {
    activePersisted = await tryActivateReadPermission(uri, true);
  }

  try {
    const file: fs.File = fs.openSync(uri, fs.OpenMode.READ_ONLY);
    return {
      ok: true,
      fd: file.fd,
      file: file,
      errorCode: LaunchErrorCodeValue.SUCCESS,
      errorMessage: '',
      uriAuthPersisted: activePersisted,
      uriPermissionExpired: false,
    };
  } catch (err) {
    const bErr: BusinessError = err as BusinessError;
    hilog.warn(DOMAIN, TAG, 'openRomReadOnlyFd failed: code=%{public}d msg=%{public}s',
      bErr.code ?? -1, bErr.message ?? '');
    return {
      ok: false,
      fd: -1,
      file: null,
      errorCode: LaunchErrorCodeValue.INVALID_FD,
      errorMessage: getLaunchErrorMessage(LaunchErrorCodeValue.INVALID_FD),
      uriAuthPersisted: activePersisted,
      uriPermissionExpired: !isSandbox,
    };
  }
}

export async function backfillMissingRegions(entries: GameEntry[]): Promise<GameEntry[]> {
  const store: GameLibraryStore = GameLibraryStore.getInstance();
  let updatedAny: boolean = false;
  for (let i: number = 0; i < entries.length; i++) {
    const item: GameEntry = entries[i];
    if (item.uriInvalid || item.isSandbox) {
      continue;
    }
    if (item.regions.length > 0 && item.publisher.length > 0) {
      continue;
    }
    const opened: OpenRomFdResult = await openRomReadOnlyFd(item.uri, item.uriAuthPersisted, false);
    if (!opened.ok || opened.file === null) {
      continue;
    }
    try {
      const meta: RomMetadata = azaharNapi.parseRomMetadata(opened.fd, item.fileName);
      if (meta.ok) {
        const reg: string = meta.regions.trim();
        const pub: string = meta.publisher.trim();
        const prod: string = meta.productCode.trim();
        const prog: string = meta.programId.trim();
        if (reg.length > 0 || pub.length > 0) {
          await store.updateMetadataFields(item.id, pub, reg, prod, prog);
          updatedAny = true;
        }
      }
    } catch {
      // Ignore single-entry metadata backfill error
    } finally {
      try {
        fs.closeSync(opened.file);
      } catch {
        // Ignore close error
      }
    }
  }
  return store.getEntriesSnapshot();
}

export function listSandboxTestRoms(): SandboxRomItem[] {
  const paths: string[] = azaharNapi.listTestRoms();
  const items: SandboxRomItem[] = [];
  for (let i: number = 0; i < paths.length; i++) {
    const p: string = paths[i];
    const fileName: string = extractFileNameFromUri(p);
    let size: number = 0;
    try {
      const st: fs.Stat = fs.statSync(p);
      size = st.size;
    } catch {
      size = 0;
    }
    items.push({
      path: p,
      fileName: fileName,
      title: stripFileExtension(fileName),
      format: normalizeFormatBadge('', fileName),
      fileSize: size,
    });
  }
  return items;
}
