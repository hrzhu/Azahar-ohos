// Copyright 2026 Azahar for HarmonyOS NEXT Project
// SPDX-License-Identifier: GPL-3.0-or-later

import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN = 0xD001;
const TAG = 'AzaharStore';

const PREFS_NAME: string = 'azahar_game_library';
const KEY_ENTRIES_JSON: string = 'entries_v1';
const KEY_SORT_MODE: string = 'sort_mode_v1';

export type LibrarySortMode = 'recent' | 'name';

export interface GameEntry {
  id: string;
  uri: string;
  fileName: string;
  title: string;
  publisher: string;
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
}

export interface UpsertResult {
  entries: GameEntry[];
  updatedExisting: boolean;
  replacedIconPath: string;
}

export interface RemoveEntryResult {
  entries: GameEntry[];
  removed: GameEntry | null;
}

function sanitizeEntry(raw: Partial<GameEntry>): GameEntry | null {
  if (raw.uri === undefined || raw.uri.length === 0) {
    return null;
  }
  const fileName: string = raw.fileName !== undefined && raw.fileName.length > 0 ? raw.fileName : 'rom';
  const entry: GameEntry = {
    id: raw.id !== undefined && raw.id.length > 0 ? raw.id : raw.uri,
    uri: raw.uri,
    fileName: fileName,
    title: raw.title !== undefined && raw.title.length > 0 ? raw.title : fileName,
    publisher: raw.publisher ?? '',
    format: raw.format ?? 'ROM',
    productCode: raw.productCode ?? '',
    programId: raw.programId ?? '',
    fileSize: typeof raw.fileSize === 'number' && Number.isFinite(raw.fileSize) ? raw.fileSize : 0,
    iconCachePath: raw.iconCachePath ?? '',
    lastPlayedAt: typeof raw.lastPlayedAt === 'number' && Number.isFinite(raw.lastPlayedAt)
      ? raw.lastPlayedAt
      : 0,
    addedAt: typeof raw.addedAt === 'number' && Number.isFinite(raw.addedAt) ? raw.addedAt : 0,
    uriInvalid: raw.uriInvalid === true,
    uriAuthPersisted: raw.uriAuthPersisted === true,
    isSandbox: raw.isSandbox === true,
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
          const item: GameEntry | null = sanitizeEntry(parsed[i]);
          if (item !== null) {
            loaded.push(item);
          }
        }
      }
      this.entries = loaded;

      const savedSort: string = this.prefs.getSync(KEY_SORT_MODE, 'recent') as string;
      this.sortMode = savedSort === 'name' ? 'name' : 'recent';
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
    const existingIdx: number = this.entries.findIndex((item: GameEntry) => item.uri === incoming.uri);
    let updatedExisting: boolean = false;
    let replacedIconPath: string = '';

    if (existingIdx >= 0) {
      updatedExisting = true;
      const old: GameEntry = this.entries[existingIdx];
      if (old.iconCachePath.length > 0 && old.iconCachePath !== incoming.iconCachePath) {
        replacedIconPath = old.iconCachePath;
      }
      const merged: GameEntry = {
        id: old.id,
        uri: incoming.uri,
        fileName: incoming.fileName,
        title: incoming.title,
        publisher: incoming.publisher,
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
      };
      this.entries[existingIdx] = merged;
    } else {
      this.entries.push(incoming);
    }

    await this.persistEntries();
    return {
      entries: this.getEntriesSnapshot(),
      updatedExisting: updatedExisting,
      replacedIconPath: replacedIconPath,
    };
  }

  async relinkEntry(oldId: string, newData: GameEntry): Promise<UpsertResult> {
    const oldIdx: number = this.entries.findIndex((item: GameEntry) => item.id === oldId);
    const duplicateIdx: number = this.entries.findIndex(
      (item: GameEntry) => item.uri === newData.uri && item.id !== oldId
    );
    let replacedIconPath: string = '';

    if (oldIdx < 0) {
      return await this.upsertEntry(newData);
    }

    const old: GameEntry = this.entries[oldIdx];
    if (old.iconCachePath.length > 0 && old.iconCachePath !== newData.iconCachePath) {
      replacedIconPath = old.iconCachePath;
    }

    const merged: GameEntry = {
      id: old.id,
      uri: newData.uri,
      fileName: newData.fileName,
      title: newData.title,
      publisher: newData.publisher,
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
    };

    if (duplicateIdx >= 0) {
      const dup: GameEntry = this.entries[duplicateIdx];
      merged.lastPlayedAt = Math.max(merged.lastPlayedAt, dup.lastPlayedAt);
      this.entries[oldIdx] = merged;
      this.entries.splice(duplicateIdx, 1);
    } else {
      this.entries[oldIdx] = merged;
    }

    await this.persistEntries();
    return {
      entries: this.getEntriesSnapshot(),
      updatedExisting: true,
      replacedIconPath: replacedIconPath,
    };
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
