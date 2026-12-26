// Copyright 2026 Azahar for HarmonyOS NEXT Project
// SPDX-License-Identifier: GPL-3.0-or-later

import { bundleManager, common } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  APP_STORAGE_IS_DARK,
  APP_STORAGE_THEME_ID,
  getM3Palette,
  M3Palette
} from '../store/ThemeStore';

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

/**
 * About page modeled on upstream fragment_about.xml (centered app icon + 20vp-inset dividers + flat rows),
 * strictly preserving Surong's independent brand, icon, pure-offline compliance, and GPLv3+ attribution.
 */
@Entry
@Component
struct AboutPage {
  @State versionName: string = '1.0.0';
  @State versionCode: number = 0;
  @State topAvoidVp: number = 0;
  @State bottomAvoidVp: number = 0;

  @StorageProp(APP_STORAGE_THEME_ID) themeId: string = 'blue';
  @StorageProp(APP_STORAGE_IS_DARK) isDark: boolean = false;

  private mainWindow: window.Window | null = null;
  private avoidAreaHandler: ((options: window.AvoidAreaOptions) => void) | null = null;

  private p(): M3Palette {
    return getM3Palette(this.themeId, this.isDark);
  }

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
  private sectionDivider() {
    Divider()
      .color(this.p().outlineVariant)
      .margin({ left: 20, right: 20 })
  }

  private getVersionLine(): string {
    const codePart: string = this.versionCode > 0 ? ` (${this.versionCode})` : '';
    return `v${this.versionName}${codePart} · 上游基准 ${UPSTREAM_VERSION_TAG} · FastInterp ARM64`;
  }

  build() {
    Column() {
      // Material 3 Top App Bar (fragment_about.xml MaterialToolbar)
      Row({ space: 12 }) {
        Button({ type: ButtonType.Circle }) {
          Image($r('app.media.ic_back'))
            .width(24)
            .height(24)
            .fillColor(this.p().onSurface)
        }
        .width(42)
        .height(42)
        .backgroundColor(Color.Transparent)
        .accessibilityText('返回')
        .onClick(() => {
          this.navigateBack();
        })

        Text('关于')
          .fontSize(22)
          .fontWeight(FontWeight.Normal)
          .fontColor(this.p().onSurface)

        Blank()
      }
      .width('100%')
      .padding({ left: 8, right: 16, top: this.topAvoidVp + 6, bottom: 8 })
      .alignItems(VerticalAlign.Center)

      Scroll() {
        Column() {
          // Centered 104x104vp Surong app logo (never upstream Citra/Azahar logo)
          Column({ space: 10 }) {
            Image($r('app.media.startIcon'))
              .width(104)
              .height(104)
              .borderRadius(26)
              .objectFit(ImageFit.Cover)
              .accessibilityText('素荣 应用图标')

            Text('素荣')
              .fontSize(20)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.p().onSurface)
          }
          .width('100%')
          .padding({ top: 18, bottom: 24 })
          .alignItems(HorizontalAlign.Center)

          this.sectionDivider()

          // About & Non-official Port Declaration
          Column({ space: 6 }) {
            Text('关于素荣')
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.p().onSurface)
              .width('100%')

            Text('素荣（包名 com.hachi.surong）是基于上游 Azahar 开源项目（Tag 2127.1.1）的非官方 HarmonyOS NEXT 单机移植版本，与上游官方团队无隶属关系；采用 FastInterp 纯软件解释器，无 JIT 依赖。')
              .fontSize(14)
              .lineHeight(20)
              .fontColor(this.p().onSurfaceVariant)
              .width('100%')
          }
          .width('100%')
          .padding({ left: 32, right: 32, top: 16, bottom: 16 })

          this.sectionDivider()

          // Pure Offline Privacy & Compliance Statement
          Column({ space: 6 }) {
            Text('纯离线单机说明')
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.p().onSurface)
              .width('100%')

            Text('本应用完全离线运行，未申请网络权限，不会收集、存储、共享或上传任何个人隐私数据，不含第三方统计埋点或广告 SDK。您的本地游戏库索引与存档（sdmc / nand / states）仅保存在设备本地沙箱；应用不内置任何游戏 ROM、BIOS 或商业密钥。')
              .fontSize(14)
              .lineHeight(20)
              .fontColor(this.p().onSurfaceVariant)
              .width('100%')
          }
          .width('100%')
          .padding({ left: 32, right: 32, top: 16, bottom: 16 })

          this.sectionDivider()

          // Open Source License (GPLv3+)
          Column({ space: 6 }) {
            Text('许可证（GNU GPLv3+）')
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.p().onSurface)
              .width('100%')

            Text('本软件遵循 GNU 通用公共许可证第 3 版或更高版本（GNU GPLv3+）发布。作为 GPLv3+ 衍生工程，按协议要求在公开发布版本时同步提供完整对应源码。')
              .fontSize(14)
              .lineHeight(20)
              .fontColor(this.p().onSurfaceVariant)
              .width('100%')

            Text(UPSTREAM_REPO_URL)
              .fontSize(13)
              .fontColor(this.p().primary)
              .copyOption(CopyOptions.LocalDevice)
              .margin({ top: 4 })
              .width('100%')
          }
          .width('100%')
          .padding({ left: 32, right: 32, top: 16, bottom: 16 })
          .stateStyles({
            pressed: {
              .backgroundColor(this.p().surfacePressed)
            },
            normal: {
              .backgroundColor(this.p().surface)
            }
          })
          .onClick(() => {
            this.copyTextToClipboard(UPSTREAM_REPO_URL, '上游仓库地址');
          })

          this.sectionDivider()

          // Open Source Credits
          Column({ space: 8 }) {
            Text('开源依赖致谢')
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.p().onSurface)
              .width('100%')

            ForEach(OPEN_SOURCE_CREDITS, (item: CreditItem) => {
              Column({ space: 2 }) {
                Text(item.name)
                  .fontSize(14)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.p().onSurface)
                  .width('100%')
                Text(item.role)
                  .fontSize(12)
                  .lineHeight(18)
                  .fontColor(this.p().onSurfaceVariant)
                  .width('100%')
              }
              .width('100%')
              .padding({ top: 2, bottom: 2 })
            }, (item: CreditItem) => item.name)
          }
          .width('100%')
          .padding({ left: 32, right: 32, top: 16, bottom: 16 })

          this.sectionDivider()

          // Build Version (click to copy matching fragment_about.xml button_build_hash)
          Column({ space: 6 }) {
            Text('构建版本')
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.p().onSurface)
              .width('100%')

            Text(this.getVersionLine())
              .fontSize(14)
              .fontColor(this.p().onSurfaceVariant)
              .width('100%')
          }
          .width('100%')
          .padding({ left: 32, right: 32, top: 16, bottom: 16 })
          .stateStyles({
            pressed: {
              .backgroundColor(this.p().surfacePressed)
            },
            normal: {
              .backgroundColor(this.p().surface)
            }
          })
          .onClick(() => {
            this.copyTextToClipboard(this.getVersionLine(), '构建版本信息');
          })

          this.sectionDivider()

          // Bottom centered GitHub icon button (copies upstream URL offline; never opens browser)
          Row() {
            Button() {
              Row({ space: 8 }) {
                Image($r('app.media.ic_github'))
                  .width(22)
                  .height(22)
                  .fillColor(this.p().onSurface)
                Text('复制上游仓库地址')
                  .fontSize(13)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.p().onSurface)
              }
              .padding({ left: 16, right: 18 })
            }
            .type(ButtonType.Capsule)
            .height(40)
            .backgroundColor(this.p().surfaceVariant)
            .onClick(() => {
              this.copyTextToClipboard(UPSTREAM_REPO_URL, '上游仓库地址');
            })
          }
          .width('100%')
          .justifyContent(FlexAlign.Center)
          .padding({ top: 16, bottom: this.bottomAvoidVp + 24 })
        }
        .width('100%')
      }
      .width('100%')
      .layoutWeight(1)
      .scrollBar(BarState.Auto)
      .edgeEffect(EdgeEffect.Spring)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.p().surface)
  }
}
