// Copyright 2026 Azahar for HarmonyOS NEXT Project
// SPDX-License-Identifier: GPL-3.0-or-later

import { GameEntry } from '../store/GameLibraryStore';
import {
  APP_STORAGE_IS_DARK,
  APP_STORAGE_THEME_ID,
  getM3Palette,
  M3Palette
} from '../store/ThemeStore';
import { toDisplayImageUri } from '../utils/RomManager';
import { formatFileSize, formatRegionsDisplay } from '../utils/RomFormatUtil';

@Component
export struct GameCard {
  @Prop entry: GameEntry;
  @Prop iconBroken: boolean = false;
  @StorageProp(APP_STORAGE_THEME_ID) themeId: string = 'blue';
  @StorageProp(APP_STORAGE_IS_DARK) isDark: boolean = false;

  onLaunch: (entry: GameEntry) => void = () => {};
  onLongPress: (entry: GameEntry) => void = () => {};
  onIconError: (id: string) => void = () => {};

  private p(): M3Palette {
    return getM3Palette(this.themeId, this.isDark);
  }

  private getRegionOrFormatLine(): string {
    const localizedRegion: string = formatRegionsDisplay(this.entry.regions);
    if (localizedRegion.length > 0) {
      return localizedRegion;
    }
    return `${this.entry.format} · ${formatFileSize(this.entry.fileSize)}`;
  }

  private hasCachedIcon(): boolean {
    return this.entry.iconCachePath.length > 0 && !this.iconBroken;
  }

  build() {
    Row({ space: 10 }) {
      // 75x75vp rounded game icon matching Android card_game.xml (falls back to Android no_icon.png)
      if (this.hasCachedIcon()) {
        Image(toDisplayImageUri(this.entry.iconCachePath))
          .width(75)
          .height(75)
          .borderRadius(8)
          .objectFit(ImageFit.Cover)
          .backgroundColor(this.p().surfaceVariant)
          .accessibilityText(`${this.entry.title} 封面`)
          .onError(() => {
            this.onIconError(this.entry.id);
          })
      } else {
        Image($r('app.media.no_icon'))
          .width(75)
          .height(75)
          .borderRadius(8)
          .objectFit(ImageFit.Contain)
          .padding(6)
          .backgroundColor(this.p().surfaceVariant)
          .accessibilityText(`${this.entry.title} 默认封面`)
      }

      // Vertically centered 3-line stack: Title (marquee), Publisher, Region
      Column({ space: 2 }) {
        Text(this.entry.title)
          .fontSize(15)
          .fontWeight(FontWeight.Normal)
          .lineHeight(20)
          .fontColor(this.entry.uriInvalid ? this.p().onSurfaceVariant : this.p().onSurface)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.MARQUEE })
          .marqueeOptions({
            start: true,
            fromStart: true,
            step: 4,
            loop: -1,
            delay: 3000,
            fadeout: true,
          })
          .width('100%')

        if (this.entry.publisher.length > 0) {
          Text(this.entry.publisher)
            .fontSize(13)
            .lineHeight(18)
            .fontColor(this.p().onSurfaceVariant)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }

        Text(this.getRegionOrFormatLine())
          .fontSize(13)
          .lineHeight(18)
          .fontColor(this.p().onSurfaceVariant)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')

        if (this.entry.uriInvalid) {
          Text(this.entry.installedTitleId.length > 0
            ? '已安装内容缺失 · 请重新安装 CIA'
            : '原文件授权已失效 · 点击重新定位')
            .fontSize(11)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.p().warning)
            .backgroundColor(this.p().warningContainer)
            .padding({ left: 8, right: 8, top: 2, bottom: 2 })
            .borderRadius(6)
            .margin({ top: 2 })
        }
      }
      .layoutWeight(1)
      .justifyContent(FlexAlign.Center)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .padding(8)
    .borderRadius(10)
    .backgroundColor(this.p().surface)
    .border({ width: 1, color: this.p().outlineVariant })
    .stateStyles({
      pressed: {
        .backgroundColor(this.p().surfacePressed)
      },
      normal: {
        .backgroundColor(this.p().surface)
      }
    })
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      this.onLaunch(this.entry);
    })
    .gesture(
      LongPressGesture({ repeat: false, duration: 420 })
        .onAction(() => {
          this.onLongPress(this.entry);
        })
    )
  }
}
