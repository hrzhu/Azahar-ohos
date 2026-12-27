// Copyright 2026 Azahar for HarmonyOS NEXT Project
// SPDX-License-Identifier: GPL-3.0-or-later

import {
  GamepadButtonBinding,
  SaveStateSlotInfo
} from 'libentry.so';
import {
  APP_STORAGE_IS_DARK,
  APP_STORAGE_THEME_ID,
  getM3Palette,
  M3Palette
} from '../store/ThemeStore';
import {
  ALL_3DS_BUTTONS,
  COMMON_GAMEPAD_KEY_CODES,
  GraphicsBackendValue,
  ScreenLayoutModeValue,
  getBackendShortLabel,
  isAsyncShaderEffective,
  getButton3DSLabel,
  getGamepadKeyLabel
} from '../utils/NativeContract';
import { toDisplayImageUri } from '../utils/RomManager';

function padTwo(n: number): string {
  return n < 10 ? `0${n}` : `${n}`;
}

function formatSlotTimestamp(timestampMs: number): string {
  if (!Number.isFinite(timestampMs) || timestampMs <= 0) {
    return '已保存';
  }
  const d: Date = new Date(timestampMs);
  const month: string = padTwo(d.getMonth() + 1);
  const day: string = padTwo(d.getDate());
  const hour: string = padTwo(d.getHours());
  const min: string = padTwo(d.getMinutes());
  const sec: string = padTwo(d.getSeconds());
  return `${month}-${day} ${hour}:${min}:${sec}`;
}

interface DrawerActionRowParams {
  icon: Resource;
  label: string;
  trailingText: string;
  highlighted: boolean;
  isDanger: boolean;
  enabled: boolean;
  onTap: () => void;
}

interface InlineSwitchRowParams {
  title: string;
  subtitle: string;
  isOn: boolean;
  onChange: (value: boolean) => void;
}

/**
 * Left-side Material 3 Navigation Drawer modeled on upstream fragment_emulation.xml
 * (NavigationView + header_in_game.xml + menu_in_game.xml).
 */
@Component
export struct InGameMenu {
  @Prop gameTitle: string = '素荣';
  @Prop gameIconPath: string = '';
  @Prop isLandscape: boolean = false;
  @Prop isPaused: boolean = true;
  @Prop isActiveSession: boolean = false;
  @Prop isLaunching: boolean = false;
  @Prop activeBackend: number = GraphicsBackendValue.VULKAN;
  @Prop isMuted: boolean = false;
  @Prop currentLayoutMode: number = ScreenLayoutModeValue.AUTO;
  @Prop swapScreen: boolean = false;
  @Prop virtualPadShown: boolean = true;
  @Prop virtualPadAutoHidden: boolean = false;
  @Prop virtualPadOpacity: number = 0.55;
  @Prop hapticFeedbackEnabled: boolean = true;
  @Prop autoHidePadOnGamepad: boolean = true;
  @Prop showFpsOverlay: boolean = true;
  @Prop spirvShaderGen: boolean = true;
  @Prop disableSpirvOptimizer: boolean = true;
  @Prop useDiskShaderCache: boolean = true;
  @Prop asyncShaderCompilation: boolean = false;
  @Prop topAvoidVp: number = 12;
  @Prop bottomAvoidVp: number = 8;
  @Prop leftAvoidVp: number = 12;
  @Prop rightAvoidVp: number = 12;

  @Prop saveSlots: SaveStateSlotInfo[] = [];
  @Prop saveStateBusy: boolean = false;
  @Prop saveStateOp: string = 'idle';
  @Prop saveStateActiveSlot: number = -1;
  @Prop gamepadAvailable: boolean = false;
  @Prop gamepadConnectedCount: number = 0;
  @Prop activeGamepadName: string = '';
  @Prop switchProFixEnabled: boolean = true;
  @Prop gamepadBindings: GamepadButtonBinding[] = [];
  @Prop showGamepadMappingModal: boolean = false;
  @Prop capturingForButton: number = -1;

  @State expandedSection: string = 'savestates'; // '' | 'savestates' | 'overlay' | 'layout' | 'graphics'
  @State iconLoadFailed: boolean = false;

  @StorageProp(APP_STORAGE_THEME_ID) themeId: string = 'blue';
  @StorageProp(APP_STORAGE_IS_DARK) isDark: boolean = false;

  onResume: () => void = () => {};
  onTogglePause: () => void = () => {};
  onRestart: () => void = () => {};
  onExit: () => void = () => {};
  onSaveSlot: (slot: number, overwrite: boolean) => void = () => {};
  onLoadSlot: (slot: number) => void = () => {};
  onDeleteSlot: (slot: number) => void = () => {};
  onSelectLayoutMode: (mode: number) => void = () => {};
  onToggleSwapScreen: (swap: boolean) => void = () => {};
  onSwitchBackend: (backend: number) => void = () => {};
  onToggleMute: (muted: boolean) => void = () => {};
  onToggleVirtualPadVisible: (visible: boolean) => void = () => {};
  onChangePadOpacity: (opacity: number) => void = () => {};
  onToggleHaptic: (enabled: boolean) => void = () => {};
  onToggleAutoHideGamepad: (enabled: boolean) => void = () => {};
  onToggleShowFps: (show: boolean) => void = () => {};
  onToggleSpirvShaderGen: (enabled: boolean) => void = () => {};
  onToggleDisableSpirvOptimizer: (enabled: boolean) => void = () => {};
  onToggleUseDiskShaderCache: (enabled: boolean) => void = () => {};
  onToggleAsyncShader: (enabled: boolean) => void = () => {};
  onOpenGamepadMapping: () => void = () => {};
  onCloseGamepadMapping: () => void = () => {};
  onStartCaptureButton: (button3ds: number) => void = () => {};
  onCancelCaptureButton: () => void = () => {};
  onAssignGamepadKey: (keyCode: number, button3ds: number) => void = () => {};
  onResetGamepadMapping: () => void = () => {};

  private p(): M3Palette {
    return getM3Palette(this.themeId, this.isDark);
  }

  private toggleSection(section: string): void {
    this.expandedSection = this.expandedSection === section ? '' : section;
  }

  private getBoundKeysText(button3ds: number): string {
    const labels: string[] = [];
    for (let i: number = 0; i < this.gamepadBindings.length; i++) {
      if (this.gamepadBindings[i].button === button3ds) {
        labels.push(
          getGamepadKeyLabel(
            this.gamepadBindings[i].keyCode,
            this.activeGamepadName,
            this.switchProFixEnabled
          )
        );
      }
    }
    return labels.length > 0 ? labels.join(' / ') : '未绑定';
  }

  private getGamepadSummaryText(): string {
    if (!this.gamepadAvailable) {
      return 'API 20 兼容模式：当前系统不支持 Game Controller Kit';
    }
    if (this.gamepadConnectedCount > 0) {
      const name: string = this.activeGamepadName.length > 0 ? this.activeGamepadName : '物理手柄';
      return `已连接 · ${name}` + (this.gamepadConnectedCount > 1 ? `（共 ${this.gamepadConnectedCount} 台）` : '');
    }
    return '未连接物理手柄（蓝牙 / USB 即连即用）';
  }

  private isKeyBoundToButton(keyCode: number, button3ds: number): boolean {
    for (let i: number = 0; i < this.gamepadBindings.length; i++) {
      if (this.gamepadBindings[i].keyCode === keyCode && this.gamepadBindings[i].button === button3ds) {
        return true;
      }
    }
    return false;
  }

  private getSlotActiveStatusText(): string {
    if (this.saveStateOp === 'loading') {
      return '正在读取...';
    }
    if (this.saveStateOp === 'deleting') {
      return '正在删除...';
    }
    return '正在保存...';
  }

  private getSlotActiveBadgeText(): string {
    if (this.saveStateOp === 'loading') {
      return '读取中';
    }
    if (this.saveStateOp === 'deleting') {
      return '删除中';
    }
    return '保存中';
  }

  // --------------------------------------------------------------------------
  // Drawer Item Builders (single object-literal param for ArkUI reactive updates)
  // --------------------------------------------------------------------------
  @Builder
  private drawerActionRowBuilder(params: DrawerActionRowParams) {
    Row({ space: 14 }) {
      Image(params.icon)
        .width(22)
        .height(22)
        .fillColor(params.isDanger
          ? this.p().error
          : (params.highlighted ? this.p().onSecondaryContainer : this.p().onSurfaceVariant))

      Text(params.label)
        .fontSize(14)
        .fontWeight(params.highlighted ? FontWeight.Bold : FontWeight.Medium)
        .fontColor(params.isDanger
          ? this.p().error
          : (params.highlighted ? this.p().onSecondaryContainer : this.p().onSurface))
        .layoutWeight(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })

      if (params.trailingText.length > 0) {
        Text(params.trailingText)
          .fontSize(12)
          .fontColor(params.highlighted ? this.p().onSecondaryContainer : this.p().onSurfaceVariant)
      }
    }
    .width('100%')
    .height(48)
    .padding({ left: 16, right: 16 })
    .borderRadius(24)
    .backgroundColor(params.highlighted ? this.p().secondaryContainer : Color.Transparent)
    .opacity(params.enabled ? 1.0 : 0.45)
    .stateStyles({
      pressed: {
        .backgroundColor(params.highlighted ? this.p().secondaryContainer : this.p().surfacePressed)
      },
      normal: {
        .backgroundColor(params.highlighted ? this.p().secondaryContainer : Color.Transparent)
      }
    })
    .alignItems(VerticalAlign.Center)
    .accessibilityText(params.label)
    .onClick(() => {
      if (params.enabled) {
        params.onTap();
      }
    })
  }

  @Builder
  private inlineSwitchRowBuilder(params: InlineSwitchRowParams) {
    Row({ space: 10 }) {
      Column({ space: 2 }) {
        Text(params.title)
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.p().onSurface)
        if (params.subtitle.length > 0) {
          Text(params.subtitle)
            .fontSize(11)
            .lineHeight(15)
            .fontColor(this.p().onSurfaceVariant)
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      Toggle({ type: ToggleType.Switch, isOn: params.isOn })
        .selectedColor(this.p().primary)
        .accessibilityText(params.title)
        .onChange((checked: boolean) => {
          params.onChange(checked);
        })
    }
    .width('100%')
    .padding({ top: 6, bottom: 6 })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  private layoutChipBuilder(label: string, mode: number) {
    Button(label)
      .type(ButtonType.Capsule)
      .height(32)
      .fontSize(12)
      .fontWeight(this.currentLayoutMode === mode ? FontWeight.Bold : FontWeight.Normal)
      .fontColor(this.currentLayoutMode === mode ? this.p().onPrimary : this.p().onSurface)
      .backgroundColor(this.currentLayoutMode === mode ? this.p().primary : this.p().surface)
      .border({
        width: this.currentLayoutMode === mode ? 0 : 1,
        color: this.p().outlineVariant,
      })
      .layoutWeight(1)
      .onClick(() => {
        this.onSelectLayoutMode(mode);
      })
  }

  @Builder
  private saveSlotRowBuilder(info: SaveStateSlotInfo) {
    Row({ space: 8 }) {
      Column({ space: 2 }) {
        Text(`槽位 ${info.slot}`)
          .fontSize(13)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.p().onSurface)

        if (this.saveStateBusy && this.saveStateActiveSlot === info.slot) {
          Text(this.getSlotActiveStatusText())
            .fontSize(11)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.p().primary)
        } else if (!info.exists) {
          Text('空槽位')
            .fontSize(11)
            .fontColor(this.p().outline)
        } else if (info.status === 'outdated') {
          Text('版本不兼容')
            .fontSize(11)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.p().warning)
        } else {
          Text(formatSlotTimestamp(info.timestampMs))
            .fontSize(11)
            .fontColor(this.p().onSurfaceVariant)
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      if (this.saveStateBusy && this.saveStateActiveSlot === info.slot) {
        Row({ space: 5 }) {
          LoadingProgress()
            .width(16)
            .height(16)
            .color(this.p().primary)
          Text(this.getSlotActiveBadgeText())
            .fontSize(11)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.p().primary)
        }
      } else {
        Button('保存')
          .type(ButtonType.Capsule)
          .height(28)
          .padding({ left: 10, right: 10 })
          .fontSize(11)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.p().onPrimary)
          .backgroundColor(this.p().primary)
          .enabled(!this.saveStateBusy && this.isActiveSession && !this.isLaunching)
          .onClick(() => {
            this.onSaveSlot(info.slot, info.exists);
          })

        Button('读取')
          .type(ButtonType.Capsule)
          .height(28)
          .padding({ left: 10, right: 10 })
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor(info.exists && info.status !== 'outdated'
            ? this.p().onSecondaryContainer
            : this.p().outline)
          .backgroundColor(this.p().surface)
          .border({ width: 1, color: this.p().outlineVariant })
          .enabled(!this.saveStateBusy && this.isActiveSession && !this.isLaunching && info.exists && info.status !== 'outdated')
          .onClick(() => {
            this.onLoadSlot(info.slot);
          })

        if (info.exists) {
          Button({ type: ButtonType.Circle }) {
            Image($r('app.media.ic_delete'))
              .width(14)
              .height(14)
              .fillColor(this.p().onErrorContainer)
          }
          .width(28)
          .height(28)
          .backgroundColor(this.p().errorContainer)
          .enabled(!this.saveStateBusy)
          .accessibilityText(`删除槽位 ${info.slot} 存档`)
          .onClick(() => {
            this.onDeleteSlot(info.slot);
          })
        }
      }
    }
    .width('100%')
    .padding({ left: 10, right: 10, top: 8, bottom: 8 })
    .borderRadius(12)
    .backgroundColor(this.p().surface)
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  private mainDrawerContentBuilder() {
    Column({ space: 6 }) {
      // Header matching upstream header_in_game.xml (48x48 game icon + title)
      Row({ space: 14 }) {
        if (this.gameIconPath.length > 0 && !this.iconLoadFailed) {
          Image(toDisplayImageUri(this.gameIconPath))
            .width(48)
            .height(48)
            .borderRadius(10)
            .objectFit(ImageFit.Cover)
            .backgroundColor(this.p().surfaceVariant)
            .onError(() => {
              this.iconLoadFailed = true;
            })
        } else {
          Image($r('app.media.no_icon'))
            .width(48)
            .height(48)
            .borderRadius(10)
            .objectFit(ImageFit.Contain)
            .padding(4)
            .backgroundColor(this.p().surfaceVariant)
        }

        Column({ space: 2 }) {
          Text(this.gameTitle)
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.p().onSurface)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })

          Text(`${this.isPaused ? '已暂停' : '运行中'} · ${getBackendShortLabel(this.activeBackend)}`)
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.p().primary)
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 6, bottom: 10 })

      Divider().color(this.p().outlineVariant).margin({ left: 12, right: 12 })

      Scroll() {
        Column({ space: 2 }) {
          // 1. Primary Resume item (active Material 3 pill)
          this.drawerActionRowBuilder({
            icon: $r('app.media.ic_play'),
            label: '继续模拟',
            trailingText: '',
            highlighted: true,
            isDanger: false,
            enabled: !this.saveStateBusy,
            onTap: () => {
              this.onResume();
            },
          })

          // 2. Pause / Unpause
          this.drawerActionRowBuilder({
            icon: this.isPaused ? $r('app.media.ic_play') : $r('app.media.ic_pause'),
            label: this.isPaused ? '恢复运行' : '暂停模拟',
            trailingText: '',
            highlighted: false,
            isDanger: false,
            enabled: !this.saveStateBusy && this.isActiveSession && !this.isLaunching,
            onTap: () => {
              this.onTogglePause();
            },
          })

          // 3. Save States accordion (Slots 1 ~ 2)
          this.drawerActionRowBuilder({
            icon: $r('app.media.ic_save'),
            label: '即时存档',
            trailingText: this.expandedSection === 'savestates' ? '▲' : '槽位 1~2 ▼',
            highlighted: false,
            isDanger: false,
            enabled: true,
            onTap: () => {
              this.toggleSection('savestates');
            },
          })

          if (this.expandedSection === 'savestates') {
            Column({ space: 6 }) {
              ForEach(this.saveSlots, (slot: SaveStateSlotInfo) => {
                this.saveSlotRowBuilder(slot)
              }, (slot: SaveStateSlotInfo) => `${slot.slot}_${slot.exists}_${slot.timestampMs}_${slot.status}`)
            }
            .width('100%')
            .padding(8)
            .borderRadius(14)
            .backgroundColor(this.p().surfaceVariant)
            .margin({ top: 2, bottom: 4 })
          }

          // 4. Overlay & Gamepad Controls accordion
          this.drawerActionRowBuilder({
            icon: $r('app.media.ic_controller_outline'),
            label: '操控覆盖层与手柄',
            trailingText: this.expandedSection === 'overlay' ? '▲' : '▼',
            highlighted: false,
            isDanger: false,
            enabled: true,
            onTap: () => {
              this.toggleSection('overlay');
            },
          })

          if (this.expandedSection === 'overlay') {
            Column({ space: 6 }) {
              this.inlineSwitchRowBuilder({
                title: '显示虚拟按键',
                subtitle: this.virtualPadAutoHidden ? '已因手柄自动隐藏，打开可手动重显' : '',
                isOn: this.virtualPadShown,
                onChange: (checked: boolean) => {
                  this.onToggleVirtualPadVisible(checked);
                },
              })

              Column({ space: 2 }) {
                Row() {
                  Text('虚拟按键不透明度')
                    .fontSize(12)
                    .fontColor(this.p().onSurface)
                  Blank()
                  Text(`${Math.round(this.virtualPadOpacity * 100)}%`)
                    .fontSize(12)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(this.p().primary)
                }
                .width('100%')

                Slider({
                  value: Math.round(this.virtualPadOpacity * 100),
                  min: 25,
                  max: 90,
                  step: 5,
                  style: SliderStyle.OutSet,
                })
                  .width('100%')
                  .blockColor(this.p().primary)
                  .selectedColor(this.p().primary)
                  .trackColor(this.p().surface)
                  .onChange((val: number) => {
                    this.onChangePadOpacity(val / 100);
                  })
              }
              .width('100%')

              this.inlineSwitchRowBuilder({
                title: '触感反馈',
                subtitle: '',
                isOn: this.hapticFeedbackEnabled,
                onChange: (checked: boolean) => {
                  this.onToggleHaptic(checked);
                },
              })

              this.inlineSwitchRowBuilder({
                title: '连接手柄自动隐藏',
                subtitle: '',
                isOn: this.autoHidePadOnGamepad,
                onChange: (checked: boolean) => {
                  this.onToggleAutoHideGamepad(checked);
                },
              })

              Text(this.getGamepadSummaryText())
                .fontSize(11)
                .fontColor(this.p().onSurfaceVariant)
                .width('100%')
                .padding({ top: 2 })

              Button('手柄键位映射')
                .type(ButtonType.Capsule)
                .width('100%')
                .height(34)
                .fontSize(12)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.p().onSecondaryContainer)
                .backgroundColor(this.p().secondaryContainer)
                .onClick(() => {
                  this.onOpenGamepadMapping();
                })
            }
            .width('100%')
            .padding(10)
            .borderRadius(14)
            .backgroundColor(this.p().surfaceVariant)
            .margin({ top: 2, bottom: 4 })
          }

          // 5. Screen Layout accordion
          this.drawerActionRowBuilder({
            icon: this.isLandscape
              ? $r('app.media.ic_fit_screen')
              : $r('app.media.ic_portrait_fit_screen'),
            label: this.isLandscape ? '横屏屏幕布局' : '竖屏屏幕布局',
            trailingText: this.expandedSection === 'layout' ? '▲' : '▼',
            highlighted: false,
            isDanger: false,
            enabled: true,
            onTap: () => {
              this.toggleSection('layout');
            },
          })

          if (this.expandedSection === 'layout') {
            Column({ space: 6 }) {
              Row({ space: 6 }) {
                this.layoutChipBuilder('自动', ScreenLayoutModeValue.AUTO)
                this.layoutChipBuilder('竖屏上下', ScreenLayoutModeValue.PORTRAIT_STACKED)
              }
              .width('100%')

              Row({ space: 6 }) {
                this.layoutChipBuilder('横屏并排', ScreenLayoutModeValue.LANDSCAPE_SIDE_BY_SIDE)
                this.layoutChipBuilder('单屏聚焦', ScreenLayoutModeValue.LANDSCAPE_SINGLE_SCREEN)
              }
              .width('100%')
            }
            .width('100%')
            .padding(10)
            .borderRadius(14)
            .backgroundColor(this.p().surfaceVariant)
            .margin({ top: 2, bottom: 4 })
          }

          // 6. Swap Screens quick toggle
          this.drawerActionRowBuilder({
            icon: $r('app.media.ic_splitscreen'),
            label: '交换主副屏幕',
            trailingText: this.swapScreen ? '已交换' : '',
            highlighted: false,
            isDanger: false,
            enabled: true,
            onTap: () => {
              this.onToggleSwapScreen(!this.swapScreen);
            },
          })

          // 7. Quick Graphics & Audio settings accordion
          this.drawerActionRowBuilder({
            icon: $r('app.media.ic_settings'),
            label: '图形与音频设置',
            trailingText: this.expandedSection === 'graphics' ? '▲' : '▼',
            highlighted: false,
            isDanger: false,
            enabled: true,
            onTap: () => {
              this.toggleSection('graphics');
            },
          })

          if (this.expandedSection === 'graphics') {
            Column({ space: 6 }) {
              Text('图形 API（切换将安全重启画面）')
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.p().onSurface)
                .width('100%')

              Row({ space: 6 }) {
                Button('Vulkan')
                  .type(ButtonType.Capsule)
                  .height(32)
                  .fontSize(12)
                  .fontWeight(this.activeBackend === GraphicsBackendValue.VULKAN
                    ? FontWeight.Bold : FontWeight.Normal)
                  .fontColor(this.activeBackend === GraphicsBackendValue.VULKAN
                    ? this.p().onPrimary : this.p().onSurface)
                  .backgroundColor(this.activeBackend === GraphicsBackendValue.VULKAN
                    ? this.p().primary : this.p().surface)
                  .enabled(!this.saveStateBusy && !this.isLaunching)
                  .layoutWeight(1)
                  .onClick(() => {
                    this.onSwitchBackend(GraphicsBackendValue.VULKAN);
                  })

                Button('OpenGL ES 3.2')
                  .type(ButtonType.Capsule)
                  .height(32)
                  .fontSize(12)
                  .fontWeight(this.activeBackend === GraphicsBackendValue.GLES
                    ? FontWeight.Bold : FontWeight.Normal)
                  .fontColor(this.activeBackend === GraphicsBackendValue.GLES
                    ? this.p().onPrimary : this.p().onSurface)
                  .backgroundColor(this.activeBackend === GraphicsBackendValue.GLES
                    ? this.p().primary : this.p().surface)
                  .enabled(!this.saveStateBusy && !this.isLaunching)
                  .layoutWeight(1)
                  .onClick(() => {
                    this.onSwitchBackend(GraphicsBackendValue.GLES);
                  })
              }
              .width('100%')

              this.inlineSwitchRowBuilder({
                title: '音频静音',
                subtitle: '',
                isOn: this.isMuted,
                onChange: (checked: boolean) => {
                  this.onToggleMute(checked);
                },
              })

              this.inlineSwitchRowBuilder({
                title: '显示性能浮层',
                subtitle: '',
                isOn: this.showFpsOverlay,
                onChange: (checked: boolean) => {
                  this.onToggleShowFps(checked);
                },
              })

              this.inlineSwitchRowBuilder({
                title: '启用 SPIR-V 着色器',
                subtitle: '使用 SPIR-V 模拟着色器（重启后生效）',
                isOn: this.spirvShaderGen,
                onChange: (checked: boolean) => {
                  this.onToggleSpirvShaderGen(checked);
                },
              })

              this.inlineSwitchRowBuilder({
                title: '禁用 SPIR-V 优化器',
                subtitle: '跳过优化以减少卡顿（重启后生效）',
                isOn: this.disableSpirvOptimizer,
                onChange: (checked: boolean) => {
                  this.onToggleDisableSpirvOptimizer(checked);
                },
              })

              this.inlineSwitchRowBuilder({
                title: '磁盘着色器缓存',
                subtitle: '缓存着色器到本地磁盘（重启后生效）',
                isOn: this.useDiskShaderCache,
                onChange: (checked: boolean) => {
                  this.onToggleUseDiskShaderCache(checked);
                },
              })

              this.inlineSwitchRowBuilder({
                title: '异步着色器编译',
                subtitle: isAsyncShaderEffective(this.activeBackend)
                  ? '重启游戏后生效'
                  : '仅 Vulkan 后端生效',
                isOn: this.asyncShaderCompilation,
                onChange: (checked: boolean) => {
                  this.onToggleAsyncShader(checked);
                },
              })
            }
            .width('100%')
            .padding(10)
            .borderRadius(14)
            .backgroundColor(this.p().surfaceVariant)
            .margin({ top: 2, bottom: 4 })
          }

          Divider().color(this.p().outlineVariant).margin({ left: 12, right: 12, top: 6, bottom: 6 })

          // 8. Restart Game
          this.drawerActionRowBuilder({
            icon: $r('app.media.ic_restore'),
            label: '重启游戏',
            trailingText: '',
            highlighted: false,
            isDanger: false,
            enabled: !this.saveStateBusy && !this.isLaunching,
            onTap: () => {
              this.onRestart();
            },
          })

          // 9. Exit Game
          this.drawerActionRowBuilder({
            icon: $r('app.media.ic_exit'),
            label: '退出游戏',
            trailingText: '',
            highlighted: false,
            isDanger: true,
            enabled: !this.saveStateBusy,
            onTap: () => {
              this.onExit();
            },
          })
        }
        .width('100%')
        .padding({ bottom: 16 })
      }
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private gamepadMappingContentBuilder() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Button({ type: ButtonType.Circle }) {
          Image($r('app.media.ic_back'))
            .width(20)
            .height(20)
            .fillColor(this.p().onSurface)
        }
        .width(36)
        .height(36)
        .backgroundColor(Color.Transparent)
        .accessibilityText('返回抽屉菜单')
        .onClick(() => {
          this.onCloseGamepadMapping();
        })

        Text('手柄键位映射')
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.p().onSurface)
          .layoutWeight(1)

        Button('重置')
          .type(ButtonType.Capsule)
          .height(30)
          .padding({ left: 12, right: 12 })
          .fontSize(12)
          .fontColor(this.p().onErrorContainer)
          .backgroundColor(this.p().errorContainer)
          .onClick(() => {
            this.onResetGamepadMapping();
          })
      }
      .width('100%')

      if (this.capturingForButton >= 0) {
        Column({ space: 8 }) {
          Row() {
            Text(`正在绑定 3DS「${getButton3DSLabel(this.capturingForButton)}」`)
              .fontSize(13)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.p().primary)
            Blank()
            Button('取消')
              .type(ButtonType.Capsule)
              .height(26)
              .padding({ left: 10, right: 10 })
              .fontSize(11)
              .fontColor(this.p().onSurfaceVariant)
              .backgroundColor(this.p().surface)
              .onClick(() => {
                this.onCancelCaptureButton();
              })
          }
          .width('100%')

          Text('按下物理手柄目标按键，或直接点选下方键位：')
            .fontSize(12)
            .fontColor(this.p().onSurfaceVariant)
            .width('100%')

          Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start }) {
            ForEach(COMMON_GAMEPAD_KEY_CODES, (keyCode: number) => {
              Button(getGamepadKeyLabel(keyCode, this.activeGamepadName, this.switchProFixEnabled))
                .type(ButtonType.Capsule)
                .height(28)
                .padding({ left: 10, right: 10 })
                .margin({ right: 6, bottom: 6 })
                .fontSize(11)
                .fontWeight(this.isKeyBoundToButton(keyCode, this.capturingForButton)
                  ? FontWeight.Bold : FontWeight.Normal)
                .fontColor(this.isKeyBoundToButton(keyCode, this.capturingForButton)
                  ? this.p().onPrimary : this.p().onSurface)
                .backgroundColor(this.isKeyBoundToButton(keyCode, this.capturingForButton)
                  ? this.p().primary : this.p().surface)
                .onClick(() => {
                  this.onAssignGamepadKey(keyCode, this.capturingForButton);
                })
            }, (keyCode: number) => `${keyCode}`)
          }
          .width('100%')
        }
        .width('100%')
        .padding(10)
        .borderRadius(12)
        .backgroundColor(this.p().surfaceVariant)
        .border({ width: 1.5, color: this.p().primary })
      } else {
        Text('点击任意 3DS 按键重新绑定物理手柄键位。')
          .fontSize(12)
          .fontColor(this.p().onSurfaceVariant)
          .width('100%')
          .padding({ left: 6, right: 6 })
      }

      Scroll() {
        Column({ space: 6 }) {
          ForEach(ALL_3DS_BUTTONS, (btn: number) => {
            Row({ space: 10 }) {
              Text(getButton3DSLabel(btn))
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.p().onSurface)
                .layoutWeight(1)

              Text(this.getBoundKeysText(btn))
                .fontSize(12)
                .fontColor(this.capturingForButton === btn
                  ? this.p().onSecondaryContainer
                  : this.p().onSurfaceVariant)
                .padding({ left: 10, right: 10, top: 4, bottom: 4 })
                .borderRadius(10)
                .backgroundColor(this.capturingForButton === btn
                  ? this.p().secondaryContainer
                  : this.p().surfaceVariant)
            }
            .width('100%')
            .padding({ left: 12, right: 12, top: 10, bottom: 10 })
            .borderRadius(10)
            .backgroundColor(this.p().surface)
            .border({ width: 1, color: this.p().outlineVariant })
            .onClick(() => {
              this.onStartCaptureButton(btn);
            })
          }, (btn: number) => `map_${btn}`)
        }
        .width('100%')
        .padding({ bottom: 14 })
      }
      .layoutWeight(1)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
  }

  build() {
    Stack({ alignContent: Alignment.Start }) {
      // Translucent scrim backdrop: tap outside to close drawer & resume
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#80000000')
        .onClick(() => {
          if (this.saveStateBusy) {
            return;
          }
          if (this.showGamepadMappingModal) {
            this.onCloseGamepadMapping();
          } else {
            this.onResume();
          }
        })

      // Left-anchored Material 3 Navigation Drawer
      Column() {
        if (this.showGamepadMappingModal) {
          this.gamepadMappingContentBuilder()
        } else {
          this.mainDrawerContentBuilder()
        }
      }
      .width(304)
      .constraintSize({ maxWidth: '84%' })
      .height('100%')
      .padding({
        left: Math.max(12, this.leftAvoidVp),
        right: 12,
        top: Math.max(16, this.topAvoidVp + 6),
        bottom: Math.max(12, this.bottomAvoidVp),
      })
      .borderRadius({ topRight: 20, bottomRight: 20 })
      .backgroundColor(this.p().surface)
      .shadow({ radius: 24, color: '#4D000000', offsetX: 4, offsetY: 0 })
    }
    .width('100%')
    .height('100%')
  }
}
