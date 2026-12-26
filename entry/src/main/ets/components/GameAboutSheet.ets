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
import {
  formatFileSize,
  formatLastPlayed,
  formatRegionsDisplay
} from '../utils/RomFormatUtil';

/**
 * Material 3 Game Properties Bottom Sheet modeled on upstream dialog_about_game.xml.
 */
@Component
export struct GameAboutSheet {
  @Prop entry: GameEntry;
  @Prop iconBroken: boolean = false;
  @StorageProp(APP_STORAGE_THEME_ID) themeId: string = 'blue';
  @StorageProp(APP_STORAGE_IS_DARK) isDark: boolean = false;

  onPlay: (entry: GameEntry) => void = () => {};
  onRelink: (entry: GameEntry) => void = () => {};
  onOpenSettings: () => void = () => {};
  onRemove: (entry: GameEntry) => void = () => {};

  private p(): M3Palette {
    return getM3Palette(this.themeId, this.isDark);
  }

  private hasCachedIcon(): boolean {
    return this.entry.iconCachePath.length > 0 && !this.iconBroken;
  }

  private getDisplayRegion(): string {
    const formatted: string = formatRegionsDisplay(this.entry.regions);
    return formatted.length > 0 ? formatted : '未知区域';
  }

  private getDisplayProgramId(): string {
    return this.entry.programId.length > 0 ? this.entry.programId : '0000000000000000';
  }

  build() {
    Column({ space: 16 }) {
      // Top section: Large 124x124vp rounded cover + game metadata list
      Row({ space: 16 }) {
        if (this.hasCachedIcon()) {
          Image(toDisplayImageUri(this.entry.iconCachePath))
            .width(120)
            .height(120)
            .borderRadius(16)
            .objectFit(ImageFit.Cover)
            .backgroundColor(this.p().surfaceVariant)
        } else {
          Image($r('app.media.no_icon'))
            .width(120)
            .height(120)
            .borderRadius(16)
            .objectFit(ImageFit.Contain)
            .padding(14)
            .backgroundColor(this.p().surfaceVariant)
        }

        Column({ space: 3 }) {
          Text(this.entry.title)
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .lineHeight(21)
            .fontColor(this.p().onSurface)
            .maxLines(3)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')

          if (this.entry.publisher.length > 0) {
            Text(this.entry.publisher)
              .fontSize(13)
              .fontColor(this.p().onSurfaceVariant)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }

          Text(`区域：${this.getDisplayRegion()}`)
            .fontSize(13)
            .fontColor(this.p().onSurfaceVariant)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })

          Text(`ID：${this.getDisplayProgramId()}`)
            .fontSize(12)
            .fontColor(this.p().onSurfaceVariant)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })

          Text(`文件：${this.entry.fileName}`)
            .fontSize(12)
            .fontColor(this.p().onSurfaceVariant)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })

          Text(`类型：${this.entry.format} · ${formatFileSize(this.entry.fileSize)}`)
            .fontSize(12)
            .fontColor(this.p().onSurfaceVariant)
            .maxLines(1)

          Text(`游玩：${formatLastPlayed(this.entry.lastPlayedAt)}`)
            .fontSize(12)
            .fontColor(this.p().onSurfaceVariant)
            .maxLines(1)
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)

      // Primary action bar matching dialog_about_game.xml horizontal_layout
      Row({ space: 8 }) {
        Button() {
          Row({ space: 8 }) {
            Image($r('app.media.ic_play'))
              .width(20)
              .height(20)
              .fillColor(this.p().onPrimary)
            Text('游玩')
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.p().onPrimary)
          }
        }
        .type(ButtonType.Capsule)
        .height(44)
        .layoutWeight(1)
        .backgroundColor(this.p().primary)
        .onClick(() => {
          this.onPlay(this.entry);
        })

        Button({ type: ButtonType.Circle }) {
          Image($r('app.media.ic_open'))
            .width(22)
            .height(22)
            .fillColor(this.p().onSecondaryContainer)
        }
        .width(44)
        .height(44)
        .backgroundColor(this.p().secondaryContainer)
        .accessibilityText('重新定位原文件')
        .onClick(() => {
          this.onRelink(this.entry);
        })

        Button({ type: ButtonType.Circle }) {
          Image($r('app.media.ic_settings'))
            .width(22)
            .height(22)
            .fillColor(this.p().onSecondaryContainer)
        }
        .width(44)
        .height(44)
        .backgroundColor(this.p().secondaryContainer)
        .accessibilityText('打开全局设置')
        .onClick(() => {
          this.onOpenSettings();
        })

        Button({ type: ButtonType.Circle }) {
          Image($r('app.media.ic_delete'))
            .width(22)
            .height(22)
            .fillColor(this.p().onErrorContainer)
        }
        .width(44)
        .height(44)
        .backgroundColor(this.p().errorContainer)
        .accessibilityText('从列表移除记录')
        .onClick(() => {
          this.onRemove(this.entry);
        })
      }
      .width('100%')

      // Secondary labeled tonal pills matching dialog_about_game.xml horizontal_flow_2
      Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start }) {
        Button() {
          Row({ space: 6 }) {
            Image($r('app.media.ic_open'))
              .width(16)
              .height(16)
              .fillColor(this.p().onSecondaryContainer)
            Text('重新定位原文件')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.p().onSecondaryContainer)
          }
          .padding({ left: 14, right: 14 })
        }
        .type(ButtonType.Capsule)
        .height(36)
        .margin({ right: 8, bottom: 8 })
        .backgroundColor(this.p().secondaryContainer)
        .onClick(() => {
          this.onRelink(this.entry);
        })

        Button() {
          Row({ space: 6 }) {
            Image($r('app.media.ic_settings'))
              .width(16)
              .height(16)
              .fillColor(this.p().onSecondaryContainer)
            Text('全局设置')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.p().onSecondaryContainer)
          }
          .padding({ left: 14, right: 14 })
        }
        .type(ButtonType.Capsule)
        .height(36)
        .margin({ right: 8, bottom: 8 })
        .backgroundColor(this.p().secondaryContainer)
        .onClick(() => {
          this.onOpenSettings();
        })

        Button() {
          Row({ space: 6 }) {
            Image($r('app.media.ic_delete'))
              .width(16)
              .height(16)
              .fillColor(this.p().onErrorContainer)
            Text('移除列表记录')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.p().onErrorContainer)
          }
          .padding({ left: 14, right: 14 })
        }
        .type(ButtonType.Capsule)
        .height(36)
        .margin({ right: 8, bottom: 8 })
        .backgroundColor(this.p().errorContainer)
        .onClick(() => {
          this.onRemove(this.entry);
        })
      }
      .width('100%')
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 8, bottom: 24 })
    .backgroundColor(this.p().surface)
  }
}
