// Copyright 2026 Azahar for HarmonyOS NEXT Project
// SPDX-License-Identifier: GPL-3.0-or-later

import { bundleManager, common } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN = 0xD001;
const TAG = 'AzaharAboutUI';

const UPSTREAM_REPO_URL: string = 'https://github.com/azahar-emu/azahar';
const UPSTREAM_VERSION_TAG: string = '2127.1.1';

interface CreditItem {
  name: string;
  role: string;
}

const OPEN_SOURCE_CREDITS: CreditItem[] = [
  { name: 'Azahar / Citra Project', role: '上游 3DS 模拟核心（Tag 2127.1.1，GPLv2+/GPLv3+）' },
  { name: 'FastInterp', role: '纯软件 ARM 解释器核心（无 JIT、兼容 W^X 安全内存）' },
  { name: 'Vulkan-Headers / glslang / SPIRV-Tools', role: 'Vulkan 图形接口与着色器编译管线' },
  { name: 'fmt / Boost / Crypto++ / Zstandard / SoundTouch', role: '基础 C++ 工具库、加密解密、存档压缩与音频处理' },
  { name: 'HarmonyOS NEXT NDK (OHAudio / NativeWindow)', role: '鸿蒙原生低延迟音频与图形窗口桥接能力' },
];

@Entry
@Component
struct AboutPage {
  @State versionName: string = '1.0.0';
  @State versionCode: number = 0;
  @State topAvoidVp: number = 0;
  @State bottomAvoidVp: number = 0;

  private mainWindow: window.Window | null = null;
  private avoidAreaHandler: ((options: window.AvoidAreaOptions) => void) | null = null;

  aboutToAppear(): void {
    this.setupAvoidArea();
    this.loadBundleVersion();
  }

  aboutToDisappear(): void {
    if (this.mainWindow !== null && this.avoidAreaHandler !== null) {
      try {
        this.mainWindow.off('avoidAreaChange', this.avoidAreaHandler);
      } catch {
        // Ignore listener cleanup errors
      }
      this.avoidAreaHandler = null;
    }
  }

  private getAbilityContext(): common.UIAbilityContext | null {
    try {
      return this.getUIContext().getHostContext() as common.UIAbilityContext;
    } catch {
      return null;
    }
  }

  private setupAvoidArea(): void {
    const ctx: common.UIAbilityContext | null = this.getAbilityContext();
    if (ctx === null) {
      return;
    }
    window.getLastWindow(ctx).then((win: window.Window) => {
      this.mainWindow = win;
      this.updateAvoidInsets(win);
      this.avoidAreaHandler = (options: window.AvoidAreaOptions) => {
        if (options.type === window.AvoidAreaType.TYPE_SYSTEM ||
          options.type === window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR) {
          this.updateAvoidInsets(win);
        }
      };
      win.on('avoidAreaChange', this.avoidAreaHandler);
    }).catch((err: Object) => {
      hilog.warn(DOMAIN, TAG, 'Failed to acquire main window: %{public}s', JSON.stringify(err));
    });
  }

  private updateAvoidInsets(win: window.Window): void {
    try {
      const uiCtx = this.getUIContext();
      const sysArea: window.AvoidArea = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
      const navArea: window.AvoidArea = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR);
      const topPx: number = sysArea.topRect.height;
      const bottomPx: number = Math.max(sysArea.bottomRect.height, navArea.bottomRect.height);
      this.topAvoidVp = uiCtx.px2vp(topPx);
      this.bottomAvoidVp = uiCtx.px2vp(bottomPx);
    } catch {
      this.topAvoidVp = 0;
      this.bottomAvoidVp = 0;
    }
  }

  private loadBundleVersion(): void {
    try {
      const info: bundleManager.BundleInfo =
        bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      if (info.versionName !== undefined && info.versionName.length > 0) {
        this.versionName = info.versionName;
      }
      if (typeof info.versionCode === 'number' && info.versionCode > 0) {
        this.versionCode = info.versionCode;
      }
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'getBundleInfoForSelfSync failed: %{public}s', JSON.stringify(err));
      this.versionName = '1.0.0';
      this.versionCode = 0;
    }
  }

  private showToast(message: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({
        message: message,
        duration: 2000,
      });
    } catch {
      // Ignore toast failure
    }
  }

  private copyTextToClipboard(text: string, label: string): void {
    try {
      const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
      pasteboard.getSystemPasteboard().setData(data).then(() => {
        this.showToast(`已复制${label}`);
      }).catch(() => {
        this.showToast('可长按文本手动复制');
      });
    } catch {
      this.showToast('可长按文本手动复制');
    }
  }

  private navigateBack(): void {
    try {
      this.getUIContext().getRouter().back();
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'Router back failed: %{public}s', JSON.stringify(err));
    }
  }

  @Builder
  private sectionHeaderBuilder(title: string) {
    Text(title)
      .fontSize(13)
      .fontWeight(FontWeight.Medium)
      .fontColor($r('app.color.azahar_text_secondary'))
      .width('100%')
      .padding({ left: 12, right: 12, top: 6, bottom: 4 })
  }

  build() {
    Column() {
      // Top navigation bar
      Row({ space: 10 }) {
        Button({ type: ButtonType.Circle }) {
          Text('‹')
            .fontSize(24)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.azahar_text_primary'))
            .offset({ y: -1 })
        }
        .width(38)
        .height(38)
        .backgroundColor($r('app.color.azahar_card_bg'))
        .accessibilityText('返回设置')
        .onClick(() => {
          this.navigateBack();
        })

        Text('关于')
          .fontSize(22)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.azahar_text_primary'))

        Blank()
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: this.topAvoidVp + 10, bottom: 10 })
      .alignItems(VerticalAlign.Center)

      Scroll() {
        Column({ space: 12 }) {
          // App Identity Header Card
          Column({ space: 10 }) {
            Image($r('app.media.layered_image'))
              .width(72)
              .height(72)
              .borderRadius(18)
              .objectFit(ImageFit.Cover)
              .accessibilityText('素荣 应用图标')

            Text('素荣')
              .fontSize(22)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.azahar_text_primary'))

            Text(this.versionCode > 0
              ? `版本 ${this.versionName} (${this.versionCode})`
              : `版本 ${this.versionName}`)
              .fontSize(13)
              .fontColor($r('app.color.azahar_text_secondary'))

            Text('HarmonyOS NEXT 纯离线单机版 · FastInterp 无 JIT')
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.azahar_accent'))
              .backgroundColor($r('app.color.azahar_accent_soft'))
              .padding({ left: 12, right: 12, top: 4, bottom: 4 })
              .borderRadius(12)
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 24, bottom: 22 })
          .borderRadius(18)
          .backgroundColor($r('app.color.azahar_card_bg'))
          .alignItems(HorizontalAlign.Center)

          // Pure Offline Privacy & Compliance Card
          Column({ space: 4 }) {
            this.sectionHeaderBuilder('纯离线单机说明')

            Column({ space: 8 }) {
              Text('零联网 · 零数据收集 · 纯本地运行')
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.azahar_text_primary'))
                .width('100%')

              Text('本应用完全离线运行，未申请网络权限，不会收集、存储、共享或向任何服务器上传您的个人隐私数据，不含第三方统计埋点或广告 SDK。')
                .fontSize(13)
                .lineHeight(20)
                .fontColor($r('app.color.azahar_text_secondary'))
                .width('100%')

              Text('您的本地游戏库索引、操控偏好及游戏存档（sdmc / nand / states）均仅保存在设备本地应用沙箱中。应用不内置任何游戏 ROM、BIOS 或商业密钥，仅用于运行您合法持有的本地备份文件或开源自制程序。')
                .fontSize(13)
                .lineHeight(20)
                .fontColor($r('app.color.azahar_text_secondary'))
                .width('100%')
            }
            .width('100%')
            .padding(14)
            .borderRadius(16)
            .backgroundColor($r('app.color.azahar_card_bg'))
          }
          .width('100%')

          // Open Source License (GPLv3+) Card
          Column({ space: 4 }) {
            this.sectionHeaderBuilder('开源许可声明（GPLv3+）')

            Column({ space: 10 }) {
              Text(`基于上游 Azahar ${UPSTREAM_VERSION_TAG} 移植`)
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.azahar_text_primary'))
                .width('100%')

              Text('本软件遵循 GNU 通用公共许可证第 3 版或更高版本（GNU GPLv3+）发布。您有权在遵守 GPLv3+ 条款的前提下获取、修改并重新分发对应衍生源代码。')
                .fontSize(13)
                .lineHeight(20)
                .fontColor($r('app.color.azahar_text_secondary'))
                .width('100%')

              Divider().color($r('app.color.azahar_divider'))

              // Upstream Repository URL (plain/copyable text only; never launches browser offline)
              Column({ space: 6 }) {
                Row() {
                  Text(`上游仓库（Tag ${UPSTREAM_VERSION_TAG}）`)
                    .fontSize(13)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.azahar_text_primary'))
                  Blank()
                  Button('复制地址')
                    .type(ButtonType.Capsule)
                    .height(26)
                    .padding({ left: 10, right: 10 })
                    .fontSize(11)
                    .fontColor($r('app.color.azahar_accent'))
                    .backgroundColor($r('app.color.azahar_accent_soft'))
                    .onClick(() => {
                      this.copyTextToClipboard(UPSTREAM_REPO_URL, '上游仓库地址');
                    })
                }
                .width('100%')
                .alignItems(VerticalAlign.Center)

                Text(UPSTREAM_REPO_URL)
                  .fontSize(12)
                  .fontColor($r('app.color.azahar_text_secondary'))
                  .copyOption(CopyOptions.LocalDevice)
                  .width('100%')
                  .padding({ left: 10, right: 10, top: 8, bottom: 8 })
                  .borderRadius(10)
                  .backgroundColor($r('app.color.azahar_input_bg'))
              }
              .width('100%')

              Text('衍生项目说明：素荣（包名 com.hachi.surong）是基于上游 Azahar 开源项目的非官方 HarmonyOS NEXT 移植版本，与上游官方团队无隶属关系；作为 GPLv3+ 衍生工程，按协议要求在公开发布版本时同步提供完整对应源码。')
                .fontSize(12)
                .lineHeight(18)
                .fontColor($r('app.color.azahar_text_secondary'))
                .width('100%')
            }
            .width('100%')
            .padding(14)
            .borderRadius(16)
            .backgroundColor($r('app.color.azahar_card_bg'))
          }
          .width('100%')

          // Open Source Credits Card
          Column({ space: 4 }) {
            this.sectionHeaderBuilder('核心开源依赖致谢')

            Column({ space: 4 }) {
              ForEach(OPEN_SOURCE_CREDITS, (item: CreditItem, index: number) => {
                Column() {
                  Column({ space: 2 }) {
                    Text(item.name)
                      .fontSize(14)
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.azahar_text_primary'))
                    Text(item.role)
                      .fontSize(12)
                      .lineHeight(17)
                      .fontColor($r('app.color.azahar_text_secondary'))
                  }
                  .width('100%')
                  .alignItems(HorizontalAlign.Start)
                  .padding({ top: 8, bottom: 8 })

                  if (index < OPEN_SOURCE_CREDITS.length - 1) {
                    Divider().color($r('app.color.azahar_divider'))
                  }
                }
                .width('100%')
              }, (item: CreditItem) => item.name)
            }
            .width('100%')
            .padding({ left: 14, right: 14, top: 4, bottom: 4 })
            .borderRadius(16)
            .backgroundColor($r('app.color.azahar_card_bg'))
          }
          .width('100%')
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 4, bottom: this.bottomAvoidVp + 24 })
      }
      .width('100%')
      .layoutWeight(1)
      .scrollBar(BarState.Auto)
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.azahar_page_bg'))
  }
}
