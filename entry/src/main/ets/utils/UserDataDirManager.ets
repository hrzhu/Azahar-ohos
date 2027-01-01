// Copyright 2026 Azahar for HarmonyOS NEXT Project
// SPDX-License-Identifier: GPL-3.0-or-later

import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileShare, fileUri, picker } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import azaharNapi, {
  DirectoryProbeResult,
  SaveDirectories,
  SwitchUserDirResult
} from 'libentry.so';
import {
  APP_STORAGE_ACTIVE_USER_DIR,
  APP_STORAGE_IS_PUBLIC_STORAGE,
  APP_STORAGE_NEED_PUBLIC_SETUP,
  APP_STORAGE_PUBLIC_ERROR_HINT,
  StoragePreferences,
  StoragePreferencesStore
} from '../store/StoragePreferencesStore';

const DOMAIN = 0xD001;
const TAG = 'SurongUserDir';

const FOLDER_AUTH_SYSCAP: string = 'SystemCapability.FileManagement.AppFileService.FolderAuthorization';

export const PUBLIC_DISPLAY_ROOT: string = '我的手机/Download/素荣3DS';
export const SANDBOX_DISPLAY_ROOT: string = '应用沙箱/files/surong';

export interface EnsurePublicDirResult {
  ok: boolean;
  cancelled: boolean;
  userDir: string;
  uri: string;
  message: string;
}

let inFlightEnsure: Promise<EnsurePublicDirResult> | null = null;
let inFlightStartupRestore: Promise<boolean> | null = null;

function stripTrailingSlashes(path: string): string {
  let out: string = path.trim();
  while (out.length > 1 && out.endsWith('/')) {
    out = out.substring(0, out.length - 1);
  }
  return out;
}

function supportsFolderAuthorization(): boolean {
  try {
    return canIUse(FOLDER_AUTH_SYSCAP);
  } catch {
    return false;
  }
}

export function isPublicDownloadPath(path: string): boolean {
  const clean: string = stripTrailingSlashes(path);
  return clean.indexOf('/Download/') >= 0;
}

export function formatUserDirDisplayRoot(userDir: string): string {
  return isPublicDownloadPath(userDir) ? PUBLIC_DISPLAY_ROOT : SANDBOX_DISPLAY_ROOT;
}

export function syncActiveStorageAppState(
  needPublicSetup: boolean,
  errorHint: string = ''
): string {
  let activeUserDir: string = '';
  try {
    const dirs: SaveDirectories = azaharNapi.getSaveDirectories();
    activeUserDir = stripTrailingSlashes(dirs.userDir);
  } catch (err) {
    hilog.warn(DOMAIN, TAG, 'getSaveDirectories failed while syncing state: %{public}s', JSON.stringify(err));
  }
  const isPublic: boolean = isPublicDownloadPath(activeUserDir);
  AppStorage.setOrCreate<string>(APP_STORAGE_ACTIVE_USER_DIR, activeUserDir);
  AppStorage.setOrCreate<boolean>(APP_STORAGE_IS_PUBLIC_STORAGE, isPublic);
  AppStorage.setOrCreate<boolean>(APP_STORAGE_NEED_PUBLIC_SETUP, needPublicSetup && !isPublic);
  AppStorage.setOrCreate<string>(APP_STORAGE_PUBLIC_ERROR_HINT, isPublic ? '' : errorHint);
  return activeUserDir;
}

export async function tryPersistDirPermission(uri: string): Promise<boolean> {
  if (uri.length === 0 || !supportsFolderAuthorization()) {
    return false;
  }
  const mode: number = fileShare.OperationMode.READ_MODE | fileShare.OperationMode.WRITE_MODE;
  const policies: fileShare.PolicyInfo[] = [{ uri: uri, operationMode: mode }];
  try {
    const persisted: boolean[] = await fileShare.checkPersistentPermission(policies);
    if (persisted.length > 0 && persisted[0] === true) {
      return true;
    }
  } catch (err) {
    const bErr: BusinessError = err as BusinessError;
    hilog.info(DOMAIN, TAG, 'checkPersistentPermission skipped (code=%{public}d)', bErr.code ?? -1);
  }
  try {
    await fileShare.persistPermission(policies);
    hilog.info(DOMAIN, TAG, 'Public Download directory URI permission persisted');
    return true;
  } catch (err) {
    const bErr: BusinessError = err as BusinessError;
    hilog.info(DOMAIN, TAG,
      'persistPermission non-fatal for DOWNLOAD dir (code=%{public}d, msg=%{public}s)',
      bErr.code ?? -1, bErr.message ?? '');
    return false;
  }
}

export async function tryActivateDirPermission(uri: string): Promise<boolean> {
  if (uri.length === 0 || !supportsFolderAuthorization()) {
    return false;
  }
  const mode: number = fileShare.OperationMode.READ_MODE | fileShare.OperationMode.WRITE_MODE;
  const policies: fileShare.PolicyInfo[] = [{ uri: uri, operationMode: mode }];
  try {
    await fileShare.activatePermission(policies);
    hilog.info(DOMAIN, TAG, 'Activated persisted public Download directory URI permission');
    return true;
  } catch (err) {
    const bErr: BusinessError = err as BusinessError;
    hilog.info(DOMAIN, TAG,
      'activatePermission non-fatal for DOWNLOAD dir (code=%{public}d, msg=%{public}s)',
      bErr.code ?? -1, bErr.message ?? '');
    return false;
  }
}

/**
 * Best-effort async restore during cold start when a previously persisted public Download path
 * failed the synchronous POSIX probe (e.g., permission needs `activatePermission` after reboot).
 */
export async function tryRestorePublicDirectoryOnStartup(context: common.Context): Promise<boolean> {
  const store: StoragePreferencesStore = StoragePreferencesStore.getInstance();
  const prefs: StoragePreferences = await store.init(context);
  if (prefs.publicDirPath.length === 0) {
    return false;
  }

  if (prefs.publicDirUri.length > 0) {
    await tryActivateDirPermission(prefs.publicDirUri);
  }

  let probe: DirectoryProbeResult;
  try {
    probe = azaharNapi.probeDirectoryWritable(prefs.publicDirPath);
  } catch (err) {
    hilog.warn(DOMAIN, TAG, 'Startup async probe threw: %{public}s', JSON.stringify(err));
    syncActiveStorageAppState(!prefs.userDeclinedPublic, '');
    return false;
  }

  if (!probe.ok) {
    hilog.info(DOMAIN, TAG,
      'Saved public dir not directly writable on cold start (stage=%{public}s errno=%{public}d); will refresh via DOWNLOAD picker',
      probe.stage, probe.errnoCode);
    syncActiveStorageAppState(!prefs.userDeclinedPublic, '');
    return false;
  }

  try {
    const sw: SwitchUserDirResult = azaharNapi.switchUserDirectory(prefs.publicDirPath);
    if (sw.ok) {
      syncActiveStorageAppState(false, '');
      hilog.info(DOMAIN, TAG, 'Restored public Download user directory after activatePermission: %{public}s',
        sw.userDir);
      return true;
    }
    hilog.warn(DOMAIN, TAG, 'switchUserDirectory failed during startup restore: %{public}s', sw.message);
  } catch (err) {
    hilog.warn(DOMAIN, TAG, 'switchUserDirectory threw during startup restore: %{public}s', JSON.stringify(err));
  }
  syncActiveStorageAppState(!prefs.userDeclinedPublic, '');
  return false;
}

/**
 * Starts the async startup restore once and records the in-flight promise so `Index.ets`
 * can await it before deciding whether to invoke `DocumentPickerMode.DOWNLOAD`.
 */
export function beginStartupPublicRestore(context: common.Context): Promise<boolean> {
  if (inFlightStartupRestore !== null) {
    return inFlightStartupRestore;
  }
  const task: Promise<boolean> = tryRestorePublicDirectoryOnStartup(context).finally(() => {
    inFlightStartupRestore = null;
  });
  inFlightStartupRestore = task;
  return task;
}

export async function waitForStartupPublicRestore(): Promise<void> {
  if (inFlightStartupRestore !== null) {
    try {
      await inFlightStartupRestore;
    } catch {
      // Ignore startup restore failure; AppStorage reflects final fallback state
    }
  }
}

async function executeEnsurePublicDownloadDirectory(
  context: common.UIAbilityContext,
  userInitiated: boolean
): Promise<EnsurePublicDirResult> {
  const store: StoragePreferencesStore = StoragePreferencesStore.getInstance();
  await store.init(context);

  let uris: string[] = [];
  try {
    const saveOptions: picker.DocumentSaveOptions = new picker.DocumentSaveOptions();
    saveOptions.pickerMode = picker.DocumentPickerMode.DOWNLOAD;
    const documentPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
    uris = await documentPicker.save(saveOptions);
  } catch (err) {
    const bErr: BusinessError = err as BusinessError;
    hilog.warn(DOMAIN, TAG, 'DocumentViewPicker(DOWNLOAD) cancelled or failed (code=%{public}d, msg=%{public}s)',
      bErr.code ?? -1, bErr.message ?? '');
    if (!userInitiated) {
      await store.setUserDeclinedPublic(true);
    }
    const activeDir: string = syncActiveStorageAppState(false, '');
    return {
      ok: false,
      cancelled: true,
      userDir: activeDir,
      uri: '',
      message: '未启用公共目录，当前继续使用应用沙箱存储。',
    };
  }

  if (!Array.isArray(uris) || uris.length === 0 || uris[0].length === 0) {
    if (!userInitiated) {
      await store.setUserDeclinedPublic(true);
    }
    const activeDir: string = syncActiveStorageAppState(false, '');
    return {
      ok: false,
      cancelled: true,
      userDir: activeDir,
      uri: '',
      message: '未启用公共目录，当前继续使用应用沙箱存储。',
    };
  }

  const dirUri: string = uris[0];
  let dirPath: string = '';
  try {
    const uriObj: fileUri.FileUri = new fileUri.FileUri(dirUri);
    dirPath = stripTrailingSlashes(uriObj.path);
  } catch (err) {
    hilog.error(DOMAIN, TAG, 'Failed to parse DOWNLOAD dir URI=%{public}s err=%{public}s',
      dirUri, JSON.stringify(err));
    const hint: string = '无法解析系统下载目录路径，已自动回退至应用沙箱。';
    const activeDir: string = syncActiveStorageAppState(false, hint);
    return {
      ok: false,
      cancelled: false,
      userDir: activeDir,
      uri: dirUri,
      message: hint,
    };
  }

  if (!dirPath.startsWith('/')) {
    const hint: string = '系统下载目录路径格式异常，已自动回退至应用沙箱。';
    const activeDir: string = syncActiveStorageAppState(false, hint);
    return {
      ok: false,
      cancelled: false,
      userDir: activeDir,
      uri: dirUri,
      message: hint,
    };
  }

  hilog.info(DOMAIN, TAG, 'DOWNLOAD picker resolved uri=%{public}s -> path=%{public}s', dirUri, dirPath);

  await tryPersistDirPermission(dirUri);
  await tryActivateDirPermission(dirUri);

  let probe: DirectoryProbeResult;
  try {
    probe = azaharNapi.probeDirectoryWritable(dirPath);
  } catch (err) {
    hilog.error(DOMAIN, TAG, 'probeDirectoryWritable threw for %{public}s: %{public}s',
      dirPath, JSON.stringify(err));
    const hint: string = '公共目录读写校验异常，已自动回退至应用沙箱。';
    const activeDir: string = syncActiveStorageAppState(false, hint);
    return {
      ok: false,
      cancelled: false,
      userDir: activeDir,
      uri: dirUri,
      message: hint,
    };
  }

  if (!probe.ok) {
    const hint: string = `当前系统限制公共目录原生读写（${probe.stage} errno=${probe.errnoCode}），已自动回退至应用沙箱。`;
    hilog.warn(DOMAIN, TAG, 'Public Download POSIX probe failed: %{public}s', hint);
    const activeDir: string = syncActiveStorageAppState(false, hint);
    return {
      ok: false,
      cancelled: false,
      userDir: activeDir,
      uri: dirUri,
      message: hint,
    };
  }

  let sw: SwitchUserDirResult;
  try {
    sw = azaharNapi.switchUserDirectory(dirPath);
  } catch (err) {
    hilog.error(DOMAIN, TAG, 'switchUserDirectory threw: %{public}s', JSON.stringify(err));
    const hint: string = '切换数据目录失败，当前继续使用应用沙箱。';
    const activeDir: string = syncActiveStorageAppState(false, hint);
    return {
      ok: false,
      cancelled: false,
      userDir: activeDir,
      uri: dirUri,
      message: hint,
    };
  }

  if (!sw.ok) {
    const hint: string = sw.message.length > 0 ? sw.message : '切换数据目录失败，请确认游戏已停止后重试。';
    const activeDir: string = syncActiveStorageAppState(false, hint);
    return {
      ok: false,
      cancelled: false,
      userDir: activeDir,
      uri: dirUri,
      message: hint,
    };
  }

  await store.savePublicDir(dirUri, dirPath);
  const activeDir: string = syncActiveStorageAppState(false, '');
  hilog.info(DOMAIN, TAG, 'Public Download user directory active: %{public}s', activeDir);
  return {
    ok: true,
    cancelled: false,
    userDir: activeDir,
    uri: dirUri,
    message: `已启用公共目录：${PUBLIC_DISPLAY_ROOT}`,
  };
}

/**
 * Acquires the app's public Download folder (`我的手机/Download/素荣3DS`, underlying
 * `Download/com.hachi.surong`) via `DocumentPickerMode.DOWNLOAD` without folder-picker UI,
 * verifies native C++ POSIX read/write/mkdir/rename/opendir capability, and switches
 * CoreRunner's user directory + log backend to it.
 */
export function ensurePublicDownloadDirectory(
  context: common.UIAbilityContext,
  userInitiated: boolean
): Promise<EnsurePublicDirResult> {
  if (inFlightEnsure !== null) {
    return inFlightEnsure;
  }
  const task: Promise<EnsurePublicDirResult> = executeEnsurePublicDownloadDirectory(context, userInitiated)
    .finally(() => {
      inFlightEnsure = null;
    });
  inFlightEnsure = task;
  return task;
}
