// Copyright 2026 Azahar for HarmonyOS NEXT Project
// SPDX-License-Identifier: GPL-3.0-or-later

import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN = 0xD001;
const TAG = 'SurongStoragePrefs';

const PREFS_NAME: string = 'surong_storage_preferences';
const KEY_PUBLIC_DIR_URI: string = 'public_dir_uri_v1';
const KEY_PUBLIC_DIR_PATH: string = 'public_dir_path_v1';
const KEY_USER_DECLINED_PUBLIC: string = 'user_declined_public_v1';

export const APP_STORAGE_ACTIVE_USER_DIR: string = 'surong_active_user_dir';
export const APP_STORAGE_IS_PUBLIC_STORAGE: string = 'surong_is_public_storage';
export const APP_STORAGE_NEED_PUBLIC_SETUP: string = 'surong_need_public_setup';
export const APP_STORAGE_PUBLIC_ERROR_HINT: string = 'surong_public_error_hint';

export interface StoragePreferences {
  publicDirUri: string;
  publicDirPath: string;
  userDeclinedPublic: boolean;
}

export class StoragePreferencesStore {
  private static instance: StoragePreferencesStore | null = null;
  private prefs: preferences.Preferences | null = null;
  private initialized: boolean = false;
  private state: StoragePreferences = {
    publicDirUri: '',
    publicDirPath: '',
    userDeclinedPublic: false,
  };

  static getInstance(): StoragePreferencesStore {
    if (StoragePreferencesStore.instance === null) {
      StoragePreferencesStore.instance = new StoragePreferencesStore();
    }
    return StoragePreferencesStore.instance;
  }

  initSync(context: common.Context): StoragePreferences {
    if (this.initialized && this.prefs !== null) {
      return this.getSnapshot();
    }
    try {
      const options: preferences.Options = { name: PREFS_NAME };
      this.prefs = preferences.getPreferencesSync(context, options);
      const rawUri: preferences.ValueType = this.prefs.getSync(KEY_PUBLIC_DIR_URI, '');
      const rawPath: preferences.ValueType = this.prefs.getSync(KEY_PUBLIC_DIR_PATH, '');
      const rawDeclined: preferences.ValueType = this.prefs.getSync(KEY_USER_DECLINED_PUBLIC, false);
      this.state = {
        publicDirUri: typeof rawUri === 'string' ? rawUri.trim() : '',
        publicDirPath: typeof rawPath === 'string' ? rawPath.trim() : '',
        userDeclinedPublic: rawDeclined === true,
      };
      this.initialized = true;
      hilog.info(DOMAIN, TAG, 'Loaded storage prefs: hasPublicPath=%{public}s declined=%{public}s',
        this.state.publicDirPath.length > 0 ? 'true' : 'false',
        this.state.userDeclinedPublic ? 'true' : 'false');
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'initSync storage prefs failed: %{public}s', JSON.stringify(err));
    }
    return this.getSnapshot();
  }

  async init(context: common.Context): Promise<StoragePreferences> {
    return this.initSync(context);
  }

  getSnapshot(): StoragePreferences {
    return {
      publicDirUri: this.state.publicDirUri,
      publicDirPath: this.state.publicDirPath,
      userDeclinedPublic: this.state.userDeclinedPublic,
    };
  }

  async savePublicDir(uri: string, path: string): Promise<void> {
    this.state.publicDirUri = uri.trim();
    this.state.publicDirPath = path.trim();
    this.state.userDeclinedPublic = false;
    if (this.prefs === null) {
      return;
    }
    try {
      this.prefs.putSync(KEY_PUBLIC_DIR_URI, this.state.publicDirUri);
      this.prefs.putSync(KEY_PUBLIC_DIR_PATH, this.state.publicDirPath);
      this.prefs.putSync(KEY_USER_DECLINED_PUBLIC, false);
      await this.prefs.flush();
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'Failed to persist public dir prefs: %{public}s', JSON.stringify(err));
    }
  }

  async setUserDeclinedPublic(declined: boolean): Promise<void> {
    this.state.userDeclinedPublic = declined;
    if (this.prefs === null) {
      return;
    }
    try {
      this.prefs.putSync(KEY_USER_DECLINED_PUBLIC, declined);
      await this.prefs.flush();
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'Failed to persist declined flag: %{public}s', JSON.stringify(err));
    }
  }
}
