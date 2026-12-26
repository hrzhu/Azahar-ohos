// Copyright 2026 Azahar for HarmonyOS NEXT Project
// SPDX-License-Identifier: GPL-3.0-or-later

import {
  APP_STORAGE_IS_DARK,
  APP_STORAGE_THEME_ID,
  getM3Palette,
  M3Palette
} from '../store/ThemeStore';
import {
  CiaBatchInspectResult,
  CiaBatchInstallSummary,
  CiaInspectItem,
  CiaInstallProgress,
  CiaItemOutcome,
  CiaPreviewTitle
} from '../utils/CiaInstaller';
import { formatFileSize } from '../utils/RomFormatUtil';
import { toDisplayImageUri } from '../utils/RomManager';

export type CiaSheetStage = 'inspecting' | 'confirm' | 'installing' | 'done';

/**
 * Multi-stage bottom sheet for inspecting, confirming, and installing .cia / .zcia / .bcia files.
 * Displays real-time native install progress without synthetic progress animations.
 */
@Component
export struct CiaInstallSheet {
  @Prop stage: CiaSheetStage = 'inspecting';
  @Prop inspectResult: CiaBatchInspectResult | null = null;
  @Prop progress: CiaInstallProgress | null = null;
  @Prop summary: CiaBatchInstallSummary | null = null;
  @Prop romNotice: string = '';
  @StorageProp(APP_STORAGE_THEME_ID) themeId: string = 'blue';
  @StorageProp(APP_STORAGE_IS_DARK) isDark: boolean = false;

  onConfirmInstall: () => void = () => {};
  onClose: () => void = () => {};

  private p(): M3Palette {
    return getM3Palette(this.themeId, this.isDark);
  }

  private getPrimaryIconPath(item: CiaInspectItem): string {
    for (let i: number = 0; i < item.titles.length; i++) {
      if (item.titles[i].iconCachePath.length > 0) {
        return item.titles[i].iconCachePath;
      }
    }
    return '';
  }

  private getPrimaryTitle(item: CiaInspectItem): string {
    if (item.titles.length > 0 && item.titles[0].title.length > 0) {
      return item.titles[0].title;
    }
    return item.fileName;
  }

  private getNeededBytesWithHeadroom(): number {
    if (this.inspectResult === null) {
      return 0;
    }
    return Math.ceil(this.inspectResult.totalRequiredBytes * 1.1);
  }

  @Builder
  private inspectingBuilder() {
    Column({ space: 14 }) {
      LoadingProgress()
        .width(38)
        .height(38)
        .color(this.p().primary)
      Text('正在解析 CIA 安装包...')
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.p().onSurface)
      Text('正在检查文件完整性、加密状态与剩余存储空间')
        .fontSize(13)
        .fontColor(this.p().onSurfaceVariant)
        .textAlign(TextAlign.Center)
    }
    .width('100%')
    .layoutWeight(1)
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
  }

  @Builder
  private validItemCardBuilder(item: CiaInspectItem) {
    Row({ space: 12 }) {
      if (this.getPrimaryIconPath(item).length > 0) {
        Image(toDisplayImageUri(this.getPrimaryIconPath(item)))
          .width(48)
          .height(48)
          .borderRadius(8)
          .objectFit(ImageFit.Cover)
          .backgroundColor(this.p().surfaceVariant)
          .accessibilityText(`${this.getPrimaryTitle(item)} 图标`)
      } else {
        Image($r('app.media.no_icon'))
          .width(48)
          .height(48)
          .borderRadius(8)
          .objectFit(ImageFit.Contain)
          .padding(6)
          .backgroundColor(this.p().surfaceVariant)
          .accessibilityText('默认 CIA 图标')
      }

      Column({ space: 4 }) {
        Text(this.getPrimaryTitle(item))
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .lineHeight(20)
          .fontColor(this.p().onSurface)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')

        if (item.isBundle && item.titles.length > 1) {
          Text(`合集包 · 含 ${item.titles.length} 项内容 · ${formatFileSize(item.totalContentSize)}`)
            .fontSize(12)
            .fontColor(this.p().primary)
            .width('100%')
          ForEach(item.titles, (sub: CiaPreviewTitle) => {
            Text(`• ${sub.typeLabel} · ${sub.title} (${sub.titleId})`)
              .fontSize(12)
              .fontColor(this.p().onSurfaceVariant)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
          }, (sub: CiaPreviewTitle, idx: number) => `${sub.titleId}_${idx}`)
        } else if (item.titles.length === 1) {
          Row({ space: 6 }) {
            Text(item.titles[0].typeLabel)
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.p().onSecondaryContainer)
              .backgroundColor(this.p().secondaryContainer)
              .padding({ left: 7, right: 7, top: 2, bottom: 2 })
              .borderRadius(6)

            if (item.titles[0].versionLabel.length > 0) {
              Text(item.titles[0].versionLabel)
                .fontSize(12)
                .fontColor(this.p().onSurfaceVariant)
            }

            if (item.isCompressed) {
              Text('ZCIA')
                .fontSize(11)
                .fontColor(this.p().onSurfaceVariant)
            }

            Text(formatFileSize(item.totalContentSize))
              .fontSize(12)
              .fontColor(this.p().onSurfaceVariant)
          }
          .width('100%')

          Text(`ID：${item.titles[0].titleId} · ${item.fileName}`)
            .fontSize(11)
            .fontColor(this.p().onSurfaceVariant)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .padding(12)
    .borderRadius(12)
    .backgroundColor(this.p().surface)
    .border({ width: 1, color: this.p().outlineVariant })
    .alignItems(VerticalAlign.Top)
  }

  @Builder
  private invalidItemCardBuilder(item: CiaInspectItem) {
    Column({ space: 4 }) {
      Row({ space: 8 }) {
        Text(item.fileName)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.p().onErrorContainer)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)

        Text('无法安装')
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.p().error)
      }
      .width('100%')

      Text(item.errorMessage)
        .fontSize(12)
        .lineHeight(18)
        .fontColor(this.p().onErrorContainer)
        .width('100%')
    }
    .width('100%')
    .padding(12)
    .borderRadius(12)
    .backgroundColor(this.p().errorContainer)
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  private confirmBuilder() {
    Column({ space: 12 }) {
      Column({ space: 4 }) {
        Text('安装 CIA 安装包')
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.p().onSurface)
          .width('100%')

        if (this.inspectResult !== null) {
          Text(this.inspectResult.validItems.length > 0
            ? `已检测到 ${this.inspectResult.validItems.length} 个可安装包，将安装至内置虚拟 SD 卡。`
            : '所选文件均无法安装，请查看下方原因。')
            .fontSize(13)
            .fontColor(this.p().onSurfaceVariant)
            .width('100%')
        }
      }
      .width('100%')

      if (this.romNotice.length > 0) {
        Text(this.romNotice)
          .fontSize(12)
          .lineHeight(18)
          .fontColor(this.p().onSecondaryContainer)
          .backgroundColor(this.p().secondaryContainer)
          .padding({ left: 12, right: 12, top: 8, bottom: 8 })
          .borderRadius(10)
          .width('100%')
      }

      if (this.inspectResult !== null && this.inspectResult.validItems.length > 0) {
        if (this.inspectResult.spaceInsufficient) {
          Column({ space: 4 }) {
            Text('存储空间不足')
              .fontSize(13)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.p().onErrorContainer)
            Text(`预计需要约 ${formatFileSize(this.getNeededBytesWithHeadroom())}，当前设备剩余 ${formatFileSize(this.inspectResult.freeBytes)}，请清理空间后再试。`)
              .fontSize(12)
              .lineHeight(18)
              .fontColor(this.p().onErrorContainer)
          }
          .width('100%')
          .padding(12)
          .borderRadius(10)
          .backgroundColor(this.p().errorContainer)
          .alignItems(HorizontalAlign.Start)
        } else {
          Text(this.inspectResult.freeBytes >= 0
            ? `预计占用约 ${formatFileSize(this.inspectResult.totalRequiredBytes)} · 设备剩余 ${formatFileSize(this.inspectResult.freeBytes)}`
            : `预计占用约 ${formatFileSize(this.inspectResult.totalRequiredBytes)}`)
            .fontSize(12)
            .fontColor(this.p().onSurfaceVariant)
            .backgroundColor(this.p().surfaceVariant)
            .padding({ left: 12, right: 12, top: 8, bottom: 8 })
            .borderRadius(10)
            .width('100%')
        }
      }

      if (this.inspectResult !== null) {
        List({ space: 8 }) {
          ForEach(this.inspectResult.validItems, (item: CiaInspectItem) => {
            ListItem() {
              this.validItemCardBuilder(item)
            }
          }, (item: CiaInspectItem, idx: number) => `valid_${idx}_${item.uri}`)

          ForEach(this.inspectResult.invalidItems, (item: CiaInspectItem) => {
            ListItem() {
              this.invalidItemCardBuilder(item)
            }
          }, (item: CiaInspectItem, idx: number) => `invalid_${idx}_${item.uri}`)
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Auto)
        .edgeEffect(EdgeEffect.Spring)
      }

      Row({ space: 10 }) {
        Button('取消')
          .type(ButtonType.Capsule)
          .height(44)
          .layoutWeight(1)
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.p().onSecondaryContainer)
          .backgroundColor(this.p().secondaryContainer)
          .onClick(() => {
            this.onClose();
          })

        Button('开始安装')
          .type(ButtonType.Capsule)
          .height(44)
          .layoutWeight(1)
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.p().onPrimary)
          .backgroundColor(this.p().primary)
          .enabled(this.inspectResult !== null &&
            this.inspectResult.validItems.length > 0 &&
            !this.inspectResult.spaceInsufficient)
          .opacity((this.inspectResult !== null &&
            this.inspectResult.validItems.length > 0 &&
            !this.inspectResult.spaceInsufficient) ? 1.0 : 0.45)
          .onClick(() => {
            this.onConfirmInstall();
          })
      }
      .width('100%')
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private installingBuilder() {
    Column({ space: 14 }) {
      Text('正在安装 CIA')
        .fontSize(18)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.p().onSurface)
        .width('100%')

      Text('安装期间请保持应用在前台并亮屏，切勿强制退出应用。')
        .fontSize(12)
        .lineHeight(18)
        .fontColor(this.p().warning)
        .backgroundColor(this.p().warningContainer)
        .padding({ left: 12, right: 12, top: 8, bottom: 8 })
        .borderRadius(10)
        .width('100%')

      if (this.progress !== null) {
        Column({ space: 10 }) {
          Row() {
            Text(`第 ${this.progress.fileIndex + 1} / ${this.progress.fileCount} 个文件`)
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.p().primary)
            Blank()
            Text(`${this.progress.filePercent}%`)
              .fontSize(13)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.p().onSurface)
          }
          .width('100%')

          Text(this.progress.displayTitle)
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .lineHeight(22)
            .fontColor(this.p().onSurface)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')

          Text(this.progress.fileName)
            .fontSize(12)
            .fontColor(this.p().onSurfaceVariant)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')

          Progress({ value: this.progress.filePercent, total: 100, type: ProgressType.Linear })
            .width('100%')
            .height(8)
            .color(this.p().primary)
            .backgroundColor(this.p().outlineVariant)

          Text(this.progress.bytesTotal > 0
            ? `${formatFileSize(this.progress.bytesDone)} / ${formatFileSize(this.progress.bytesTotal)}`
            : '正在写入虚拟 SD 卡...')
            .fontSize(12)
            .fontColor(this.p().onSurfaceVariant)
            .width('100%')
        }
        .width('100%')
        .padding(14)
        .borderRadius(12)
        .backgroundColor(this.p().surfaceVariant)

        if (this.progress.fileCount > 1) {
          Column({ space: 6 }) {
            Row() {
              Text('总体进度')
                .fontSize(12)
                .fontColor(this.p().onSurfaceVariant)
              Blank()
              Text(`${this.progress.overallPercent}%`)
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.p().onSurface)
            }
            .width('100%')

            Progress({ value: this.progress.overallPercent, total: 100, type: ProgressType.Linear })
              .width('100%')
              .height(6)
              .color(this.p().primary)
              .backgroundColor(this.p().outlineVariant)
          }
          .width('100%')
          .padding({ left: 4, right: 4 })
        }
      }

      Blank()

      Text('正在写入游戏内容，完成后将自动更新列表...')
        .fontSize(12)
        .fontColor(this.p().onSurfaceVariant)
        .textAlign(TextAlign.Center)
        .width('100%')
    }
    .width('100%')
    .height('100%')
  }

  private getDoneHeadline(): string {
    if (this.summary === null) {
      return '安装完成';
    }
    if (this.summary.failedCount === 0) {
      return '安装完成';
    }
    if (this.summary.succeededCount > 0) {
      return '部分文件安装完成';
    }
    return '安装失败';
  }

  private getDoneSummaryLine(): string {
    if (this.summary === null) {
      return '';
    }
    const parts: string[] = [];
    if (this.summary.libraryAddedCount > 0) {
      parts.push(`新增 ${this.summary.libraryAddedCount} 款应用`);
    }
    if (this.summary.libraryUpdatedCount > 0) {
      parts.push(`更新 ${this.summary.libraryUpdatedCount} 款应用`);
    }
    if (this.summary.nonAppInstalledCount > 0) {
      parts.push(`安装 ${this.summary.nonAppInstalledCount} 项更新 / DLC`);
    }
    if (this.summary.failedCount > 0) {
      parts.push(`${this.summary.failedCount} 个失败`);
    }
    return parts.length > 0 ? parts.join('，') : '已完成处理';
  }

  @Builder
  private doneBuilder() {
    Column({ space: 12 }) {
      Column({ space: 4 }) {
        Text(this.getDoneHeadline())
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.p().onSurface)
          .width('100%')

        Text(this.getDoneSummaryLine())
          .fontSize(13)
          .fontColor(this.p().onSurfaceVariant)
          .width('100%')
      }
      .width('100%')

      if (this.summary !== null) {
        List({ space: 8 }) {
          ForEach(this.summary.outcomes, (item: CiaItemOutcome) => {
            ListItem() {
              Column({ space: 4 }) {
                Row({ space: 8 }) {
                  Text(item.title)
                    .fontSize(14)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.p().onSurface)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .layoutWeight(1)

                  Text(item.ok ? '成功' : '失败')
                    .fontSize(11)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(item.ok ? this.p().onPrimaryContainer : this.p().onErrorContainer)
                    .backgroundColor(item.ok ? this.p().primaryContainer : this.p().errorContainer)
                    .padding({ left: 8, right: 8, top: 2, bottom: 2 })
                    .borderRadius(6)
                }
                .width('100%')

                Text(item.detail)
                  .fontSize(12)
                  .lineHeight(18)
                  .fontColor(this.p().onSurfaceVariant)
                  .width('100%')
              }
              .width('100%')
              .padding(12)
              .borderRadius(12)
              .backgroundColor(this.p().surface)
              .border({ width: 1, color: this.p().outlineVariant })
              .alignItems(HorizontalAlign.Start)
            }
          }, (item: CiaItemOutcome, idx: number) => `out_${idx}_${item.fileName}`)
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Auto)
        .edgeEffect(EdgeEffect.Spring)
      }

      Button('完成')
        .type(ButtonType.Capsule)
        .height(44)
        .width('100%')
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.p().onPrimary)
        .backgroundColor(this.p().primary)
        .onClick(() => {
          this.onClose();
        })
    }
    .width('100%')
    .height('100%')
  }

  build() {
    Column() {
      if (this.stage === 'inspecting') {
        this.inspectingBuilder()
      } else if (this.stage === 'confirm') {
        this.confirmBuilder()
      } else if (this.stage === 'installing') {
        this.installingBuilder()
      } else {
        this.doneBuilder()
      }
    }
    .width('100%')
    .height('100%')
    .padding({ left: 16, right: 16, top: 12, bottom: 24 })
    .backgroundColor(this.p().surface)
  }
}
