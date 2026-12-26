import { AbilityConstant, Configuration, ConfigurationConstant, UIAbility, Want } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window } from '@kit.ArkUI';
import azaharNapi from 'libentry.so';
import { APP_STORAGE_IS_DARK, APP_STORAGE_THEME_ID, ThemeStore } from '../store/ThemeStore';

const DOMAIN = 0xD001;
const TAG = 'AzaharAbility';

export default class EntryAbility extends UIAbility {
  private syncColorMode(colorMode?: ConfigurationConstant.ColorMode): void {
    const isDark: boolean = colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
    AppStorage.setOrCreate<boolean>(APP_STORAGE_IS_DARK, isDark);
  }

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'Ability onCreate');
    AppStorage.setOrCreate<string>(APP_STORAGE_THEME_ID, 'blue');
    this.syncColorMode(this.context.config.colorMode);
    ThemeStore.getInstance().init(this.context).catch(() => {});
    try {
      const defaultRomPath: string =
        azaharNapi.initEnv(this.context.filesDir, this.context.resourceManager);
      AppStorage.setOrCreate<string>('azahar_default_rom_path', defaultRomPath);
      AppStorage.setOrCreate<string>('azahar_files_dir', this.context.filesDir);
      AppStorage.setOrCreate<string>('azahar_cache_dir', this.context.cacheDir);
      hilog.info(DOMAIN, TAG, 'Azahar sandbox ready, defaultRom=%{public}s', defaultRomPath);
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'Failed to initialize Azahar env: %{public}s', JSON.stringify(err));
    }
  }

  onConfigurationUpdate(newConfig: Configuration): void {
    this.syncColorMode(newConfig.colorMode);
  }

  onDestroy(): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'Ability onDestroy');
    try {
      azaharNapi.stopEmulation();
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'Error stopping emulation on destroy: %{public}s', JSON.stringify(err));
    }
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'Ability onWindowStageCreate');

    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        hilog.error(DOMAIN, TAG, 'Failed to load content. Cause: %{public}s', JSON.stringify(err));
        return;
      }
      hilog.info(DOMAIN, TAG, 'Succeeded in loading home page.');
    });

    try {
      this.context.getApplicationContext().setColorMode(ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET);
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'Failed to set colorMode. Cause: %{public}s', JSON.stringify(err));
    }
  }

  onWindowStageDestroy(): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'Ability onWindowStageDestroy');
  }

  onForeground(): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'Ability onForeground');
    try {
      azaharNapi.onAppForeground();
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'Error resuming emulation on foreground: %{public}s', JSON.stringify(err));
    }
  }

  onBackground(): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'Ability onBackground');
    try {
      azaharNapi.onAppBackground();
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'Error pausing emulation on background: %{public}s', JSON.stringify(err));
    }
  }
}
