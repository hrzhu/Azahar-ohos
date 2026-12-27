// Copyright 2026 Azahar for HarmonyOS NEXT Project
// SPDX-License-Identifier: GPL-3.0-or-later

import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN = 0xD001;
const TAG = 'AzaharStore';

const PREFS_NAME: string = 'surong_game_library';
const KEY_ENTRIES_JSON: string = 'entries_v1';
const KEY_SORT_MODE: string = 'sort_mode_v1';

export type LibrarySortMode = 'recent' | 'added' | 'name';

export interface GameEntry {
  id: string;
  uri: string;
  fileName: string;
  title: string;
  publisher: string;
  regions: string;
  format: string;
  productCode: string;
  programId: string;
  fileSize: number;
  iconCachePath: string;
  lastPlayedAt: number;
  addedAt: number;
  uriInvalid: boolean;
  uriAuthPersisted: boolean;
  isSandbox: boolean;
  /** Non-empty 16-char uppercase hex Title ID when installed from a CIA into virtual SD/NAND. */
  installedTitleId: string;
}

export interface UpsertResult {
  entries: GameEntry[];
  updatedExisting: boolean;
  replacedIconPaths: string[];
}

export interface RemoveEntryResult {
  entries: GameEntry[];
  removed: GameEntry | null;
}

function asString(value: Object | undefined | null, fallback: string): string {
  return typeof value === 'string' ? value : fallback;
}

function asNonEmptyString(value: Object | undefined | null, fallback: string): string {
  return typeof value === 'string' && value.length > 0 ? value : fallback;
}

function sanitizeEntry(raw: Partial<GameEntry> | null | undefined): GameEntry | null {
  if (raw === null || raw === undefined || typeof raw !== 'object') {
    return null;
  }
  if (typeof raw.uri !== 'string' || raw.uri.length === 0) {
    return null;
  }
  const fileName: string = asNonEmptyString(raw.fileName, 'rom');
  const entry: GameEntry = {
    id: asNonEmptyString(raw.id, raw.uri),
    uri: raw.uri,
    fileName: fileName,
    title: asNonEmptyString(raw.title, fileName),
    publisher: asString(raw.publisher, ''),
    regions: asString(raw.regions, ''),
    format: asNonEmptyString(raw.format, 'ROM'),
    productCode: asString(raw.productCode, ''),
    programId: asString(raw.programId, ''),
    fileSize: typeof raw.fileSize === 'number' && Number.isFinite(raw.fileSize) ? raw.fileSize : 0,
    iconCachePath: asString(raw.iconCachePath, ''),
    lastPlayedAt: typeof raw.lastPlayedAt === 'number' && Number.isFinite(raw.lastPlayedAt)
      ? raw.lastPlayedAt
      : 0,
    addedAt: typeof raw.addedAt === 'number' && Number.isFinite(raw.addedAt) ? raw.addedAt : 0,
    uriInvalid: raw.uriInvalid === true,
    uriAuthPersisted: raw.uriAuthPersisted === true,
    isSandbox: raw.isSandbox === true,
    installedTitleId: typeof raw.installedTitleId === 'string'
      ? raw.installedTitleId.trim().toUpperCase()
      : '',
  };
  return entry;
}

export class GameLibraryStore {
  private static instance: GameLibraryStore | null = null;
  private prefs: preferences.Preferences | null = null;
  private entries: GameEntry[] = [];
  private sortMode: LibrarySortMode = 'recent';
  private initialized: boolean = false;

  static getInstance(): GameLibraryStore {
    if (GameLibraryStore.instance === null) {
      GameLibraryStore.instance = new GameLibraryStore();
    }
    return GameLibraryStore.instance;
  }

  async init(context: common.Context): Promise<void> {
    if (this.initialized && this.prefs !== null) {
      return;
    }
    try {
      this.prefs = await preferences.getPreferences(context, PREFS_NAME);
      const rawJson: string = this.prefs.getSync(KEY_ENTRIES_JSON, '[]') as string;
      const parsed: Partial<GameEntry>[] = JSON.parse(rawJson) as Partial<GameEntry>[];
      const loaded: GameEntry[] = [];
      if (Array.isArray(parsed)) {
        for (let i: number = 0; i < parsed.length; i++) {
          try {
            const item: GameEntry | null = sanitizeEntry(parsed[i]);
            if (item !== null) {
              loaded.push(item);
            }
          } catch (entryErr) {
            hilog.warn(DOMAIN, TAG, 'Skipped malformed library entry at index %{public}d: %{public}s',
              i, JSON.stringify(entryErr));
          }
        }
      }
      this.entries = loaded;

      const savedSort: string = this.prefs.getSync(KEY_SORT_MODE, 'recent') as string;
      if (savedSort === 'name' || savedSort === 'added') {
        this.sortMode = savedSort;
      } else {
        this.sortMode = 'recent';
      }
      this.initialized = true;
      hilog.info(DOMAIN, TAG, 'Loaded %{public}d library entries (sort=%{public}s)',
        this.entries.length, this.sortMode);
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'Failed to init GameLibraryStore: %{public}s', JSON.stringify(err));
      this.entries = [];
      this.sortMode = 'recent';
    }
  }

  getEntriesSnapshot(): GameEntry[] {
    return this.entries.slice();
  }

  getSortMode(): LibrarySortMode {
    return this.sortMode;
  }

  async setSortMode(mode: LibrarySortMode): Promise<void> {
    this.sortMode = mode;
    if (this.prefs === null) {
      return;
    }
    try {
      this.prefs.putSync(KEY_SORT_MODE, mode);
      await this.prefs.flush();
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'Failed to persist sort mode: %{public}s', JSON.stringify(err));
    }
  }

  private async persistEntries(): Promise<void> {
    if (this.prefs === null) {
      hilog.warn(DOMAIN, TAG, 'Preferences not initialized; skipping persist');
      return;
    }
    try {
      const serialized: string = JSON.stringify(this.entries);
      this.prefs.putSync(KEY_ENTRIES_JSON, serialized);
      await this.prefs.flush();
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'Failed to persist library entries: %{public}s', JSON.stringify(err));
    }
  }

  async upsertEntry(incoming: GameEntry): Promise<UpsertResult> {
    const existingIdx: number = this.entries.findIndex((item: GameEntry) => {
      if (item.uri === incoming.uri) {
        return true;
      }
      return incoming.installedTitleId.length > 0 &&
        item.installedTitleId === incoming.installedTitleId;
    });
    let updatedExisting: boolean = false;
    const replacedIconPaths: string[] = [];

    if (existingIdx >= 0) {
      updatedExisting = true;
      const old: GameEntry = this.entries[existingIdx];
      // Only mark old icon for deletion when incoming actually provides a different replacement icon
      if (incoming.iconCachePath.length > 0 &&
        old.iconCachePath.length > 0 &&
        old.iconCachePath !== incoming.iconCachePath) {
        replacedIconPaths.push(old.iconCachePath);
      }
      const merged: GameEntry = {
        id: old.id,
        uri: incoming.uri,
        fileName: incoming.fileName,
        title: incoming.title,
        publisher: incoming.publisher,
        regions: incoming.regions,
        format: incoming.format,
        productCode: incoming.productCode,
        programId: incoming.programId,
        fileSize: incoming.fileSize,
        iconCachePath: incoming.iconCachePath.length > 0 ? incoming.iconCachePath : old.iconCachePath,
        lastPlayedAt: Math.max(old.lastPlayedAt, incoming.lastPlayedAt),
        addedAt: old.addedAt > 0 ? old.addedAt : incoming.addedAt,
        uriInvalid: false,
        uriAuthPersisted: incoming.uriAuthPersisted,
        isSandbox: incoming.isSandbox,
        installedTitleId: incoming.installedTitleId.length > 0
          ? incoming.installedTitleId
          : old.installedTitleId,
      };
      this.entries[existingIdx] = merged;
    } else {
      this.entries.push(incoming);
    }

    await this.persistEntries();
    return {
      entries: this.getEntriesSnapshot(),
      updatedExisting: updatedExisting,
      replacedIconPaths: replacedIconPaths,
    };
  }

  async relinkEntry(oldId: string, newData: GameEntry): Promise<UpsertResult> {
    const oldIdx: number = this.entries.findIndex((item: GameEntry) => item.id === oldId);
    const duplicateIdx: number = this.entries.findIndex(
      (item: GameEntry) => item.uri === newData.uri && item.id !== oldId
    );
    const replacedIconPaths: string[] = [];

    if (oldIdx < 0) {
      return await this.upsertEntry(newData);
    }

    const old: GameEntry = this.entries[oldIdx];
    // Only mark old icon for deletion when newData provides a different non-empty replacement icon
    if (newData.iconCachePath.length > 0 &&
      old.iconCachePath.length > 0 &&
      old.iconCachePath !== newData.iconCachePath) {
      replacedIconPaths.push(old.iconCachePath);
    }

    const merged: GameEntry = {
      id: old.id,
      uri: newData.uri,
      fileName: newData.fileName,
      title: newData.title,
      publisher: newData.publisher,
      regions: newData.regions,
      format: newData.format,
      productCode: newData.productCode,
      programId: newData.programId,
      fileSize: newData.fileSize,
      iconCachePath: newData.iconCachePath.length > 0 ? newData.iconCachePath : old.iconCachePath,
      lastPlayedAt: Math.max(old.lastPlayedAt, newData.lastPlayedAt),
      addedAt: old.addedAt > 0 ? old.addedAt : newData.addedAt,
      uriInvalid: false,
      uriAuthPersisted: newData.uriAuthPersisted,
      isSandbox: newData.isSandbox,
      installedTitleId: newData.installedTitleId,
    };

    if (duplicateIdx >= 0) {
      const dup: GameEntry = this.entries[duplicateIdx];
      merged.lastPlayedAt = Math.max(merged.lastPlayedAt, dup.lastPlayedAt);
      if (merged.iconCachePath.length === 0 && dup.iconCachePath.length > 0) {
        merged.iconCachePath = dup.iconCachePath;
      } else if (dup.iconCachePath.length > 0 &&
        dup.iconCachePath !== merged.iconCachePath &&
        replacedIconPaths.indexOf(dup.iconCachePath) < 0) {
        replacedIconPaths.push(dup.iconCachePath);
      }
      this.entries[oldIdx] = merged;
      this.entries.splice(duplicateIdx, 1);
    } else {
      this.entries[oldIdx] = merged;
    }

    await this.persistEntries();
    return {
      entries: this.getEntriesSnapshot(),
      updatedExisting: true,
      replacedIconPaths: replacedIconPaths,
    };
  }

  async updateMetadataFields(
    id: string,
    publisher: string,
    regions: string,
    productCode: string,
    programId: string
  ): Promise<GameEntry[]> {
    const idx: number = this.entries.findIndex((item: GameEntry) => item.id === id);
    if (idx < 0) {
      return this.getEntriesSnapshot();
    }
    const cur: GameEntry = this.entries[idx];
    let changed: boolean = false;
    if (publisher.length > 0 && cur.publisher !== publisher) {
      cur.publisher = publisher;
      changed = true;
    }
    if (regions.length > 0 && cur.regions !== regions) {
      cur.regions = regions;
      changed = true;
    }
    if (productCode.length > 0 && cur.productCode !== productCode) {
      cur.productCode = productCode;
      changed = true;
    }
    if (programId.length > 0 && cur.programId !== programId) {
      cur.programId = programId;
      changed = true;
    }
    if (changed) {
      await this.persistEntries();
    }
    return this.getEntriesSnapshot();
  }

  async markPlayed(id: string): Promise<GameEntry[]> {
    const idx: number = this.entries.findIndex((item: GameEntry) => item.id === id);
    if (idx >= 0) {
      this.entries[idx].lastPlayedAt = Date.now();
      this.entries[idx].uriInvalid = false;
      await this.persistEntries();
    }
    return this.getEntriesSnapshot();
  }

  async markUriInvalid(id: string, invalid: boolean): Promise<GameEntry[]> {
    const idx: number = this.entries.findIndex((item: GameEntry) => item.id === id);
    if (idx >= 0 && this.entries[idx].uriInvalid !== invalid) {
      this.entries[idx].uriInvalid = invalid;
      await this.persistEntries();
    }
    return this.getEntriesSnapshot();
  }

  async updateEntryUri(id: string, newUri: string): Promise<GameEntry[]> {
    const idx: number = this.entries.findIndex((item: GameEntry) => item.id === id);
    if (idx >= 0 && newUri.length > 0 &&
      (this.entries[idx].uri !== newUri || this.entries[idx].uriInvalid)) {
      this.entries[idx].uri = newUri;
      this.entries[idx].uriInvalid = false;
      await this.persistEntries();
    }
    return this.getEntriesSnapshot();
  }

  async updateAuthPersisted(id: string, persisted: boolean): Promise<GameEntry[]> {
    const idx: number = this.entries.findIndex((item: GameEntry) => item.id === id);
    if (idx >= 0 && this.entries[idx].uriAuthPersisted !== persisted) {
      this.entries[idx].uriAuthPersisted = persisted;
      await this.persistEntries();
    }
    return this.getEntriesSnapshot();
  }

  async removeEntry(id: string): Promise<RemoveEntryResult> {
    const idx: number = this.entries.findIndex((item: GameEntry) => item.id === id);
    if (idx < 0) {
      return { entries: this.getEntriesSnapshot(), removed: null };
    }
    const removed: GameEntry = this.entries[idx];
    this.entries.splice(idx, 1);
    await this.persistEntries();
    return { entries: this.getEntriesSnapshot(), removed: removed };
  }

  async clearAllEntries(): Promise<GameEntry[]> {
    const previous: GameEntry[] = this.entries.slice();
    this.entries = [];
    await this.persistEntries();
    return previous;
  }

  filterAndSort(entries: GameEntry[], query: string, sortMode: LibrarySortMode): GameEntry[] {
    const trimmed: string = query.trim().toLowerCase();
    const filtered: GameEntry[] = trimmed.length === 0
      ? entries.slice()
      : entries.filter((item: GameEntry) => {
        return item.title.toLowerCase().indexOf(trimmed) >= 0 ||
          item.publisher.toLowerCase().indexOf(trimmed) >= 0 ||
          item.regions.toLowerCase().indexOf(trimmed) >= 0 ||
          item.fileName.toLowerCase().indexOf(trimmed) >= 0 ||
          item.format.toLowerCase().indexOf(trimmed) >= 0 ||
          item.productCode.toLowerCase().indexOf(trimmed) >= 0;
      });

    filtered.sort((a: GameEntry, b: GameEntry) => {
      if (sortMode === 'name') {
        const cmp: number = a.title.localeCompare(b.title);
        if (cmp !== 0) {
          return cmp;
        }
        return b.addedAt - a.addedAt;
      }
      if (sortMode === 'added') {
        if (a.addedAt !== b.addedAt) {
          return b.addedAt - a.addedAt;
        }
        return a.title.localeCompare(b.title);
      }
      // Recent played first, then most recently added
      if (a.lastPlayedAt !== b.lastPlayedAt) {
        return b.lastPlayedAt - a.lastPlayedAt;
      }
      if (a.addedAt !== b.addedAt) {
        return b.addedAt - a.addedAt;
      }
      return a.title.localeCompare(b.title);
    });
    return filtered;
  }
}
