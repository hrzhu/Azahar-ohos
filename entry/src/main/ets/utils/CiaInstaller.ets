// Copyright 2026 Azahar for HarmonyOS NEXT Project
// SPDX-License-Identifier: GPL-3.0-or-later

import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo as fs, statfs } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import azaharNapi, {
  CiaInspectResult,
  CiaInstallResult,
  CiaInstalledApp,
  CiaTitleInfo,
  RomMetadata
} from 'libentry.so';
import { GameEntry, GameLibraryStore, UpsertResult } from '../store/GameLibraryStore';
import {
  CiaInstallCodeValue,
  CiaTitleTypeValue,
  getCiaInstallErrorMessage,
  getCiaTitleTypeLabel
} from './NativeContract';
import {
  extractFileNameFromUri,
  formatCiaVersion,
  stripFileExtension
} from './RomFormatUtil';
import { cacheIconRgbaAsPng, deleteIconCacheFile } from './RomManager';

const DOMAIN = 0xD001;
const TAG = 'AzaharCiaMgr';

const SPACE_SAFETY_MULTIPLIER: number = 1.1;

export interface CiaPreviewTitle {
  titleId: string;
  titleType: number;
  typeLabel: string;
  version: number;
  versionLabel: string;
  contentSize: number;
  title: string;
  publisher: string;
  regions: string;
  iconCachePath: string;
}

export interface CiaInspectItem {
  uri: string;
  fileName: string;
  ok: boolean;
  errorCode: number;
  errorMessage: string;
  isCompressed: boolean;
  isBundle: boolean;
  totalContentSize: number;
  titles: CiaPreviewTitle[];
}

export interface CiaBatchInspectResult {
  validItems: CiaInspectItem[];
  invalidItems: CiaInspectItem[];
  totalRequiredBytes: number;
  freeBytes: number;
  spaceInsufficient: boolean;
}

export interface CiaInstallProgress {
  fileIndex: number;
  fileCount: number;
  fileName: string;
  displayTitle: string;
  subIndex: number;
  bytesDone: number;
  bytesTotal: number;
  filePercent: number;
  overallPercent: number;
}

export interface CiaItemOutcome {
  fileName: string;
  title: string;
  ok: boolean;
  detail: string;
  addedToLibrary: boolean;
  updatedLibrary: boolean;
}

export interface CiaBatchInstallSummary {
  outcomes: CiaItemOutcome[];
  succeededCount: number;
  failedCount: number;
  libraryAddedCount: number;
  libraryUpdatedCount: number;
  nonAppInstalledCount: number;
}

export function cleanupCiaPreviewIcons(items: CiaInspectItem[]): void {
  for (let i: number = 0; i < items.length; i++) {
    const titles: CiaPreviewTitle[] = items[i].titles;
    for (let j: number = 0; j < titles.length; j++) {
      if (titles[j].iconCachePath.length > 0) {
        deleteIconCacheFile(titles[j].iconCachePath);
      }
    }
  }
}

async function queryFreeSpaceBytes(targetDir: string, fallbackDir: string = ''): Promise<number> {
  const candidates: string[] = [];
  if (targetDir.length > 0) {
    candidates.push(targetDir);
  }
  if (fallbackDir.length > 0 && fallbackDir !== targetDir) {
    candidates.push(fallbackDir);
  }
  for (let i: number = 0; i < candidates.length; i++) {
    try {
      const free: number = await statfs.getFreeSize(candidates[i]);
      if (Number.isFinite(free) && free >= 0) {
        return free;
      }
    } catch (err) {
      const bErr: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'statfs.getFreeSize failed for %{public}s (code=%{public}d)',
        candidates[i], bErr.code ?? -1);
    }
  }
  return -1;
}

export async function inspectCiaUris(
  uris: string[],
  targetDir: string,
  cacheDir: string,
  fallbackFilesDir: string = ''
): Promise<CiaBatchInspectResult> {
  const validItems: CiaInspectItem[] = [];
  const invalidItems: CiaInspectItem[] = [];
  let totalRequiredBytes: number = 0;
  const sessionTag: string = `${Date.now().toString(16)}`;

  for (let i: number = 0; i < uris.length; i++) {
    const uri: string = uris[i];
    const fileName: string = extractFileNameFromUri(uri);
    let file: fs.File | null = null;
    let raw: CiaInspectResult | null = null;

    try {
      file = fs.openSync(uri, fs.OpenMode.READ_ONLY);
      raw = azaharNapi.inspectCia(file.fd, fileName);
    } catch (err) {
      const bErr: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'inspectCia failed for %{public}s (code=%{public}d)',
        fileName, bErr.code ?? -1);
      invalidItems.push({
        uri: uri,
        fileName: fileName,
        ok: false,
        errorCode: CiaInstallCodeValue.ERROR_FAILED_TO_OPEN_FILE,
        errorMessage: getCiaInstallErrorMessage(CiaInstallCodeValue.ERROR_FAILED_TO_OPEN_FILE),
        isCompressed: false,
        isBundle: false,
        totalContentSize: 0,
        titles: [],
      });
      continue;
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

    if (raw === null || !raw.ok) {
      const code: number = raw !== null ? raw.code : CiaInstallCodeValue.ERROR_INTERNAL;
      const msg: string = getCiaInstallErrorMessage(code, raw !== null ? raw.message : '');
      invalidItems.push({
        uri: uri,
        fileName: fileName,
        ok: false,
        errorCode: code,
        errorMessage: msg,
        isCompressed: raw !== null && raw.isCompressed,
        isBundle: raw !== null && raw.isBundle,
        totalContentSize: 0,
        titles: [],
      });
      continue;
    }

    const previewTitles: CiaPreviewTitle[] = [];
    for (let j: number = 0; j < raw.titles.length; j++) {
      const t: CiaTitleInfo = raw.titles[j];
      let iconPath: string = '';
      if (t.iconRgba !== null && cacheDir.length > 0) {
        iconPath = await cacheIconRgbaAsPng(
          t.iconRgba,
          t.iconWidth,
          t.iconHeight,
          cacheDir,
          `cia_preview_${sessionTag}_${i}_${j}`
        );
      }
      const resolvedTitle: string = t.title.trim().length > 0
        ? t.title.trim()
        : stripFileExtension(fileName);
      previewTitles.push({
        titleId: t.titleId,
        titleType: t.titleType,
        typeLabel: getCiaTitleTypeLabel(t.titleType),
        version: t.version,
        versionLabel: formatCiaVersion(t.version),
        contentSize: t.contentSize,
        title: resolvedTitle,
        publisher: t.publisher.trim(),
        regions: t.regions.trim(),
        iconCachePath: iconPath,
      });
    }

    const contentBytes: number = raw.totalContentSize > 0 ? raw.totalContentSize : 0;
    totalRequiredBytes += contentBytes;
    validItems.push({
      uri: uri,
      fileName: fileName,
      ok: true,
      errorCode: CiaInstallCodeValue.SUCCESS,
      errorMessage: '',
      isCompressed: raw.isCompressed,
      isBundle: raw.isBundle,
      totalContentSize: contentBytes,
      titles: previewTitles,
    });
  }

  const freeBytes: number = await queryFreeSpaceBytes(targetDir, fallbackFilesDir);
  const neededWithHeadroom: number = Math.ceil(totalRequiredBytes * SPACE_SAFETY_MULTIPLIER);
  const spaceInsufficient: boolean =
    freeBytes >= 0 && totalRequiredBytes > 0 && freeBytes < neededWithHeadroom;

  return {
    validItems: validItems,
    invalidItems: invalidItems,
    totalRequiredBytes: totalRequiredBytes,
    freeBytes: freeBytes,
    spaceInsufficient: spaceInsufficient,
  };
}

function findMatchingCiaTitle(titles: CiaTitleInfo[], titleId: string): CiaTitleInfo | null {
  for (let i: number = 0; i < titles.length; i++) {
    if (titles[i].titleId === titleId) {
      return titles[i];
    }
  }
  return null;
}

function resolveDisplayTitleForItem(item: CiaInspectItem): string {
  for (let i: number = 0; i < item.titles.length; i++) {
    if (item.titles[i].titleType === CiaTitleTypeValue.APPLICATION && item.titles[i].title.length > 0) {
      return item.titles[i].title;
    }
  }
  if (item.titles.length > 0 && item.titles[0].title.length > 0) {
    return item.titles[0].title;
  }
  return stripFileExtension(item.fileName);
}

export async function installCiaBatch(
  items: CiaInspectItem[],
  cacheDir: string,
  onProgress: (progress: CiaInstallProgress) => void
): Promise<CiaBatchInstallSummary> {
  const store: GameLibraryStore = GameLibraryStore.getInstance();
  const outcomes: CiaItemOutcome[] = [];
  let succeededCount: number = 0;
  let failedCount: number = 0;
  let libraryAddedCount: number = 0;
  let libraryUpdatedCount: number = 0;
  let nonAppInstalledCount: number = 0;

  const totalFiles: number = items.length;
  for (let i: number = 0; i < totalFiles; i++) {
    const item: CiaInspectItem = items[i];
    const displayTitle: string = resolveDisplayTitleForItem(item);
    const subCount: number = Math.max(1, item.titles.length);

    onProgress({
      fileIndex: i,
      fileCount: totalFiles,
      fileName: item.fileName,
      displayTitle: displayTitle,
      subIndex: 0,
      bytesDone: 0,
      bytesTotal: item.totalContentSize,
      filePercent: 0,
      overallPercent: totalFiles > 0 ? Math.round((i / totalFiles) * 100) : 0,
    });

    let file: fs.File | null = null;
    let res: CiaInstallResult | null = null;
    try {
      file = fs.openSync(item.uri, fs.OpenMode.READ_ONLY);
      res = await azaharNapi.installCia(
        file.fd,
        item.fileName,
        (done: number, total: number, subIndex: number) => {
          const clampedSub: number = Math.min(subIndex, subCount - 1);
          const subFraction: number = total > 0 ? Math.min(1, Math.max(0, done / total)) : 0;
          const fileFraction: number = item.isBundle && subCount > 1
            ? Math.min(1, (clampedSub + subFraction) / subCount)
            : subFraction;
          const filePercent: number = Math.min(100, Math.round(fileFraction * 100));
          const overallPercent: number = totalFiles > 0
            ? Math.min(100, Math.round(((i + fileFraction) / totalFiles) * 100))
            : filePercent;
          onProgress({
            fileIndex: i,
            fileCount: totalFiles,
            fileName: item.fileName,
            displayTitle: displayTitle,
            subIndex: subIndex,
            bytesDone: done,
            bytesTotal: total,
            filePercent: filePercent,
            overallPercent: overallPercent,
          });
        }
      );
    } catch (err) {
      const bErr: BusinessError = err as BusinessError;
      hilog.error(DOMAIN, TAG, 'installCia threw for %{public}s: code=%{public}d',
        item.fileName, bErr.code ?? -1);
      failedCount += 1;
      outcomes.push({
        fileName: item.fileName,
        title: displayTitle,
        ok: false,
        detail: getCiaInstallErrorMessage(CiaInstallCodeValue.ERROR_FAILED_TO_OPEN_FILE),
        addedToLibrary: false,
        updatedLibrary: false,
      });
      continue;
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

    if (res === null || !res.ok) {
      const code: number = res !== null ? res.code : CiaInstallCodeValue.ERROR_INTERNAL;
      const errMsg: string = getCiaInstallErrorMessage(code, res !== null ? res.message : '');
      failedCount += 1;
      outcomes.push({
        fileName: item.fileName,
        title: displayTitle,
        ok: false,
        detail: errMsg,
        addedToLibrary: false,
        updatedLibrary: false,
      });
      continue;
    }

    onProgress({
      fileIndex: i,
      fileCount: totalFiles,
      fileName: item.fileName,
      displayTitle: displayTitle,
      subIndex: subCount - 1,
      bytesDone: item.totalContentSize,
      bytesTotal: item.totalContentSize,
      filePercent: 100,
      overallPercent: totalFiles > 0 ? Math.min(100, Math.round(((i + 1) / totalFiles) * 100)) : 100,
    });

    succeededCount += 1;
    let itemAdded: boolean = false;
    let itemUpdated: boolean = false;
    let resolvedAppCount: number = 0;

    const installedApps: CiaInstalledApp[] = res.installedApps;
    for (let a: number = 0; a < installedApps.length; a++) {
      const app: CiaInstalledApp = installedApps[a];
      const contentPath: string = app.contentPath.length > 0
        ? app.contentPath
        : azaharNapi.getInstalledAppContentPath(app.titleId);
      if (contentPath.length === 0) {
        hilog.warn(DOMAIN, TAG, 'Installed app %{public}s has no bootable content path', app.titleId);
        continue;
      }

      const meta: RomMetadata = azaharNapi.parseRomMetadataPath(contentPath);
      const ciaTitle: CiaTitleInfo | null = findMatchingCiaTitle(res.titles, app.titleId);
      const entryId: string = `cia_${app.titleId}`;

      let iconCachePath: string = '';
      if (meta.ok && meta.iconRgba !== null) {
        iconCachePath = await cacheIconRgbaAsPng(
          meta.iconRgba,
          meta.iconWidth,
          meta.iconHeight,
          cacheDir,
          entryId
        );
      } else if (ciaTitle !== null && ciaTitle.iconRgba !== null) {
        iconCachePath = await cacheIconRgbaAsPng(
          ciaTitle.iconRgba,
          ciaTitle.iconWidth,
          ciaTitle.iconHeight,
          cacheDir,
          entryId
        );
      }

      const metaTitle: string = meta.ok ? meta.title.trim() : '';
      const ciaName: string = ciaTitle !== null ? ciaTitle.title.trim() : '';
      const finalTitle: string = metaTitle.length > 0
        ? metaTitle
        : (ciaName.length > 0 ? ciaName : displayTitle);
      const finalPublisher: string = (meta.ok && meta.publisher.trim().length > 0)
        ? meta.publisher.trim()
        : (ciaTitle !== null ? ciaTitle.publisher.trim() : '');
      const finalRegions: string = (meta.ok && meta.regions.trim().length > 0)
        ? meta.regions.trim()
        : (ciaTitle !== null ? ciaTitle.regions.trim() : '');
      const finalProductCode: string = meta.ok ? meta.productCode.trim() : '';
      const finalSize: number = (meta.ok && meta.fileSize > 0)
        ? meta.fileSize
        : (ciaTitle !== null ? ciaTitle.contentSize : item.totalContentSize);

      const entry: GameEntry = {
        id: entryId,
        uri: contentPath,
        fileName: item.fileName,
        title: finalTitle,
        publisher: finalPublisher,
        regions: finalRegions,
        format: 'CIA',
        productCode: finalProductCode,
        programId: app.titleId,
        fileSize: finalSize,
        iconCachePath: iconCachePath,
        lastPlayedAt: 0,
        addedAt: Date.now(),
        uriInvalid: false,
        uriAuthPersisted: true,
        isSandbox: true,
        installedTitleId: app.titleId,
      };

      const upsertRes: UpsertResult = await store.upsertEntry(entry);
      for (let iIdx: number = 0; iIdx < upsertRes.replacedIconPaths.length; iIdx++) {
        deleteIconCacheFile(upsertRes.replacedIconPaths[iIdx]);
      }
      resolvedAppCount += 1;
      if (upsertRes.updatedExisting) {
        libraryUpdatedCount += 1;
        itemUpdated = true;
      } else {
        libraryAddedCount += 1;
        itemAdded = true;
      }
    }

    let updateCount: number = 0;
    let dlcCount: number = 0;
    let otherCount: number = 0;
    for (let tIdx: number = 0; tIdx < res.titles.length; tIdx++) {
      const tType: number = res.titles[tIdx].titleType;
      if (tType === CiaTitleTypeValue.UPDATE) {
        updateCount += 1;
        nonAppInstalledCount += 1;
      } else if (tType === CiaTitleTypeValue.DLC) {
        dlcCount += 1;
        nonAppInstalledCount += 1;
      } else if (tType === CiaTitleTypeValue.OTHER) {
        otherCount += 1;
        nonAppInstalledCount += 1;
      }
    }

    let detail: string = '';
    if (resolvedAppCount > 0) {
      const extras: number = updateCount + dlcCount + otherCount;
      if (extras > 0) {
        detail = itemUpdated
          ? `已更新游戏本体并安装 ${extras} 项更新 / DLC`
          : `已安装游戏本体并加入列表，同时安装 ${extras} 项更新 / DLC`;
      } else {
        detail = itemUpdated ? '已重新安装并更新应用列表记录' : '已安装并加入应用列表';
      }
    } else if (updateCount > 0 && dlcCount === 0) {
      const ver: string = item.titles.length > 0 ? item.titles[0].versionLabel : '';
      detail = ver.length > 0
        ? `更新补丁（${ver}）已安装，启动游戏本体时自动生效`
        : '更新补丁已安装，启动游戏本体时自动生效';
    } else if (dlcCount > 0 && updateCount === 0) {
      detail = '扩展内容 (DLC) 已安装，启动游戏本体时自动生效';
    } else if (updateCount > 0 && dlcCount > 0) {
      detail = `已安装 ${updateCount} 项更新补丁与 ${dlcCount} 项 DLC，启动游戏本体时自动生效`;
    } else {
      detail = '内容已安装至虚拟 SD 卡 / NAND';
    }

    outcomes.push({
      fileName: item.fileName,
      title: displayTitle,
      ok: true,
      detail: detail,
      addedToLibrary: itemAdded,
      updatedLibrary: itemUpdated,
    });
  }

  return {
    outcomes: outcomes,
    succeededCount: succeededCount,
    failedCount: failedCount,
    libraryAddedCount: libraryAddedCount,
    libraryUpdatedCount: libraryUpdatedCount,
    nonAppInstalledCount: nonAppInstalledCount,
  };
}
