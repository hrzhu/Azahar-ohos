// Copyright 2026 Azahar for HarmonyOS NEXT Project
// SPDX-License-Identifier: GPL-3.0-or-later

import {
  APP_STORAGE_IS_DARK,
  APP_STORAGE_THEME_ID,
  getM3Palette,
  M3Palette
} from '../store/ThemeStore';

interface OptionCardParams {
  icon: Resource;
  title: string;
  description: string;
  detail: string;
  enabled: boolean;
  onTap: () => void;
}

/**
 * Home Options Tab: centered Surong logo + filled option cards.
 * Theme and Save Data management live inside SettingsPage to avoid duplication.
 */
@Component
export struct HomeOptionsView {
  @Prop gameCount: number = 0;
  @Prop sandboxCount: number = 0;
  @Prop isImporting: boolean = false;
  @Prop topAvoidVp: number = 0;
  @StorageProp(APP_STORAGE_THEME_ID) themeId: string = 'blue';
  @StorageProp(APP_STORAGE_IS_DARK) isDark: boolean = false;

  onOpenSettings: () => void = () => {};
  onImportRoms: () => void = () => {};
  onOpenSandbox: () => void = () => {};
  onOpenAbout: () => void = () => {};

  private p(): M3Palette {
    return getM3Palette(this.themeId, this.isDark);
  }

  @Builder
  private optionCardBuilder(params: OptionCardParams) {
    Row({ space: 20 }) {
      Image(params.icon)
        .width(24)
        .height(24)
        .fillColor(this.p().onSurface)

      Column({ space: 4 }) {
        Text(params.title)
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.p().onSurface)
          .width('100%')

        Text(params.description)
          .fontSize(14)
          .lineHeight(19)
          .fontColor(this.p().onSurfaceVariant)
          .width('100%')

        if (params.detail.length > 0) {
          Text(params.detail)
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
    .opacity(params.enabled ? 1.0 : 0.6)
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
      if (params.enabled) {
        params.onTap();
      }
    })
  }

  build() {
    Scroll() {
      Column() {
        // Centered 104x104vp Surong app logo
        Column() {
          Image($r('app.media.startIcon'))
            .width(104)
            .height(104)
            .borderRadius(26)
            .objectFit(ImageFit.Cover)
            .accessibilityText('素荣3DS 应用图标')
        }
        .width('100%')
        .padding({ top: this.topAvoidVp + 28, bottom: 28 })
        .alignItems(HorizontalAlign.Center)

        // Filled option cards (Settings, Add Applications, optional Sandbox, About)
        Column({ space: 16 }) {
          this.optionCardBuilder({
            icon: $r('app.media.ic_settings'),
            title: '设置',
            description: '配置图形、音频、操控、主题与存档数据管理',
            detail: '',
            enabled: true,
            onTap: () => {
              this.onOpenSettings();
            },
          })

          this.optionCardBuilder({
            icon: $r('app.media.ic_add'),
            title: this.isImporting ? '正在处理应用...' : '添加应用',
            description: '选择本地未加密的 .3ds、.cci、.zcci、.cxi、.zcxi、.3dsx、.z3dsx 文件加入列表，或选择 .cia 安装包安装',
            detail: this.gameCount > 0 ? `当前已索引 ${this.gameCount} 款应用` : 'ROM 按原位置直读；.cia 安装至虚拟 SD 卡',
            enabled: !this.isImporting,
            onTap: () => {
              this.onImportRoms();
            },
          })

          if (this.sandboxCount > 0) {
            this.optionCardBuilder({
              icon: $r('app.media.ic_open'),
              title: '沙箱测试应用',
              description: '运行应用沙箱 roms 目录中的开发测试程序',
              detail: `发现 ${this.sandboxCount} 个沙箱测试文件`,
              enabled: true,
              onTap: () => {
                this.onOpenSandbox();
              },
            })
          }

          this.optionCardBuilder({
            icon: $r('app.media.ic_info_outline'),
            title: '关于',
            description: '构建版本、离线合规声明、开源许可（GPLv3+）与源码',
            detail: '',
            enabled: true,
            onTap: () => {
              this.onOpenAbout();
            },
          })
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
