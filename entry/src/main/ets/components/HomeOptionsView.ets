// Copyright 2026 Azahar for HarmonyOS NEXT Project
// SPDX-License-Identifier: GPL-3.0-or-later

import {
  APP_STORAGE_IS_DARK,
  APP_STORAGE_THEME_ID,
  getM3Palette,
  getThemeLabel,
  M3Palette
} from '../store/ThemeStore';

/**
 * Home Options Tab modeled on upstream fragment_home_settings.xml + card_home_option.xml.
 * Strictly keeps Surong's own app logo (startIcon) and brand name.
 */
@Component
export struct HomeOptionsView {
  @Prop gameCount: number = 0;
  @Prop sandboxCount: number = 0;
  @Prop saveSummaryText: string = '';
  @Prop isImporting: boolean = false;
  @Prop topAvoidVp: number = 0;
  @StorageProp(APP_STORAGE_THEME_ID) themeId: string = 'blue';
  @StorageProp(APP_STORAGE_IS_DARK) isDark: boolean = false;

  onOpenSettings: () => void = () => {};
  onImportRoms: () => void = () => {};
  onOpenSaveData: () => void = () => {};
  onOpenSandbox: () => void = () => {};
  onOpenThemePicker: () => void = () => {};
  onOpenAbout: () => void = () => {};

  private p(): M3Palette {
    return getM3Palette(this.themeId, this.isDark);
  }

  @Builder
  private optionCardBuilder(
    icon: Resource,
    title: string,
    description: string,
    detail: string,
    enabled: boolean,
    onTap: () => void
  ) {
    Row({ space: 20 }) {
      Image(icon)
        .width(24)
        .height(24)
        .fillColor(this.p().onSurface)

      Column({ space: 4 }) {
        Text(title)
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.p().onSurface)
          .width('100%')

        Text(description)
          .fontSize(14)
          .lineHeight(19)
          .fontColor(this.p().onSurfaceVariant)
          .width('100%')

        if (detail.length > 0) {
          Text(detail)
            .fontSize(13)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.p().primary)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .margin({ top: 2 })
            .width('100%')
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .padding({ left: 24, right: 20, top: 14, bottom: 14 })
    .borderRadius(12)
    .backgroundColor(this.p().surfaceVariant)
    .opacity(enabled ? 1.0 : 0.6)
    .stateStyles({
      pressed: {
        .backgroundColor(this.p().surfacePressed)
      },
      normal: {
        .backgroundColor(this.p().surfaceVariant)
      }
    })
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      if (enabled) {
        onTap();
      }
    })
  }

  build() {
    Scroll() {
      Column() {
        // Centered 104x104vp Surong app logo (matching fragment_home_settings.xml logo_image)
        Column() {
          Image($r('app.media.startIcon'))
            .width(104)
            .height(104)
            .borderRadius(26)
            .objectFit(ImageFit.Cover)
            .accessibilityText('素荣 应用图标')
        }
        .width('100%')
        .padding({ top: this.topAvoidVp + 28, bottom: 28 })
        .alignItems(HorizontalAlign.Center)

        // Filled Material 3 option cards (matching card_home_option.xml)
        Column({ space: 16 }) {
          this.optionCardBuilder(
            $r('app.media.ic_settings'),
            '设置',
            '配置模拟器图形、音频、操控与数据设置项',
            '',
            true,
            () => {
              this.onOpenSettings();
            }
          )

          this.optionCardBuilder(
            $r('app.media.ic_add'),
            this.isImporting ? '正在导入应用...' : '添加应用',
            '选择本地未加密的 .3ds、.cci、.cxi 或 .3dsx 文件加入列表',
            this.gameCount > 0 ? `当前已索引 ${this.gameCount} 款本地应用` : '按原始位置直接读取，不复制进沙箱',
            !this.isImporting,
            () => {
              this.onImportRoms();
            }
          )

          this.optionCardBuilder(
            $r('app.media.ic_folder'),
            '存档与用户数据',
            '查看沙箱 sdmc / nand / states 存档并导出 .zip 备份',
            this.saveSummaryText,
            true,
            () => {
              this.onOpenSaveData();
            }
          )

          if (this.sandboxCount > 0) {
            this.optionCardBuilder(
              $r('app.media.ic_open'),
              '沙箱测试应用',
              '运行应用沙箱 roms 目录中的开发测试程序',
              `发现 ${this.sandboxCount} 个沙箱测试文件`,
              true,
              () => {
                this.onOpenSandbox();
              }
            )
          }

          this.optionCardBuilder(
            $r('app.media.ic_palette'),
            '主题',
            '更改应用程序的主题配色，浅色与深色自动跟随系统',
            `当前配色：${getThemeLabel(this.themeId)}`,
            true,
            () => {
              this.onOpenThemePicker();
            }
          )

          this.optionCardBuilder(
            $r('app.media.ic_info_outline'),
            '关于',
            '构建版本、纯离线单机说明、开源许可（GPLv3+）与致谢',
            '',
            true,
            () => {
              this.onOpenAbout();
            }
          )
        }
        .width('100%')
        .padding({ left: 12, right: 12, bottom: 20 })
      }
      .width('100%')
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
  }
}
