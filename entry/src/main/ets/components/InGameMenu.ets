// Copyright 2026 Azahar for HarmonyOS NEXT Project
// SPDX-License-Identifier: GPL-3.0-or-later

import {
  GamepadButtonBinding,
  SaveStateSlotInfo
} from 'libentry.so';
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

@Component
export struct InGameMenu {
  @Prop gameTitle: string = 'Azahar';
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
  @Prop asyncShaderCompilation: boolean = false;
  @Prop topAvoidVp: number = 12;
  @Prop bottomAvoidVp: number = 8;
  @Prop rightAvoidVp: number = 12;

  @Prop saveSlots: SaveStateSlotInfo[] = [];
  @Prop saveStateBusy: boolean = false;
  @Prop saveStateOp: string = 'idle';
  @Prop saveStateActiveSlot: number = -1;
  @Prop gamepadAvailable: boolean = false;
  @Prop gamepadConnectedCount: number = 0;
  @Prop activeGamepadName: string = '';
  @Prop gamepadBindings: GamepadButtonBinding[] = [];
  @Prop showGamepadMappingModal: boolean = false;
  @Prop capturingForButton: number = -1;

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
  onToggleAsyncShader: (enabled: boolean) => void = () => {};
  onOpenGamepadMapping: () => void = () => {};
  onCloseGamepadMapping: () => void = () => {};
  onStartCaptureButton: (button3ds: number) => void = () => {};
  onCancelCaptureButton: () => void = () => {};
  onAssignGamepadKey: (keyCode: number, button3ds: number) => void = () => {};
  onResetGamepadMapping: () => void = () => {};

  private getBoundKeysText(button3ds: number): string {
    const labels: string[] = [];
    for (let i: number = 0; i < this.gamepadBindings.length; i++) {
      if (this.gamepadBindings[i].button === button3ds) {
        labels.push(getGamepadKeyLabel(this.gamepadBindings[i].keyCode));
      }
    }
    return labels.length > 0 ? labels.join(' / ') : '未绑定';
  }

  private getGamepadSummaryText(): string {
    if (!this.gamepadAvailable) {
      return 'API 20 兼容模式：当前系统不支持 Game Controller Kit（已优雅降级）';
    }
    if (this.gamepadConnectedCount > 0) {
      const name: string = this.activeGamepadName.length > 0 ? this.activeGamepadName : '物理手柄';
      return `已连接 · ${name}` + (this.gamepadConnectedCount > 1 ? `（共 ${this.gamepadConnectedCount} 台）` : '');
    }
    return '未连接物理手柄（支持蓝牙 / USB 手柄即连即用）';
  }

  private isKeyBoundToButton(keyCode: number, button3ds: number): boolean {
    for (let i: number = 0; i < this.gamepadBindings.length; i++) {
      if (this.gamepadBindings[i].keyCode === keyCode && this.gamepadBindings[i].button === button3ds) {
        return true;
      }
    }
    return false;
  }

  private getSaveStateSectionSubtitle(): string {
    if (!this.saveStateBusy) {
      return '槽位 1 ~ 2';
    }
    const slotSuffix: string = this.saveStateActiveSlot > 0 ? `槽位 ${this.saveStateActiveSlot}` : '';
    if (this.saveStateOp === 'saving') {
      return `正在保存${slotSuffix}...`;
    }
    if (this.saveStateOp === 'loading') {
      return `正在读取${slotSuffix}...`;
    }
    if (this.saveStateOp === 'deleting') {
      return `正在删除${slotSuffix}...`;
    }
    return '处理中...';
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

  @Builder
  private sectionTitleBuilder(title: string, subtitle?: string, highlightSubtitle: boolean = false) {
    Row() {
      Text(title)
        .fontSize(13)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.azahar_text_secondary'))
      Blank()
      if (subtitle !== undefined && subtitle.length > 0) {
        Text(subtitle)
          .fontSize(11)
          .fontWeight(highlightSubtitle ? FontWeight.Medium : FontWeight.Normal)
          .fontColor(highlightSubtitle
            ? $r('app.color.azahar_accent')
            : $r('app.color.azahar_text_tertiary'))
      }
    }
    .width('100%')
    .padding({ left: 4, right: 4, top: 4, bottom: 2 })
  }

  @Builder
  private toggleRowBuilder(
    title: string,
    subtitle: string,
    isOn: boolean,
    onChange: (value: boolean) => void
  ) {
    Row({ space: 12 }) {
      Column({ space: 2 }) {
        Text(title)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.azahar_text_primary'))
        if (subtitle.length > 0) {
          Text(subtitle)
            .fontSize(11)
            .fontColor($r('app.color.azahar_text_secondary'))
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      Toggle({ type: ToggleType.Switch, isOn: isOn })
        .selectedColor($r('app.color.azahar_accent'))
        .onChange((checked: boolean) => {
          onChange(checked);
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
      .fontWeight(this.currentLayoutMode === mode ? FontWeight.Medium : FontWeight.Normal)
      .fontColor(this.currentLayoutMode === mode
        ? Color.White
        : $r('app.color.azahar_text_primary'))
      .backgroundColor(this.currentLayoutMode === mode
        ? $r('app.color.azahar_accent')
        : $r('app.color.azahar_input_bg'))
      .layoutWeight(1)
      .onClick(() => {
        this.onSelectLayoutMode(mode);
      })
  }

  @Builder
  private saveSlotRowBuilder(info: SaveStateSlotInfo) {
    Row({ space: 8 }) {
      // Slot badge
      Stack({ alignContent: Alignment.Center }) {
        Text(`${info.slot}`)
          .fontSize(13)
          .fontWeight(FontWeight.Bold)
          .fontColor(info.exists
            ? (info.status === 'outdated' ? $r('app.color.azahar_warning') : $r('app.color.azahar_accent'))
            : $r('app.color.azahar_text_tertiary'))
      }
      .width(30)
      .height(30)
      .borderRadius(8)
      .backgroundColor(info.exists
        ? (info.status === 'outdated' ? $r('app.color.azahar_warning_soft') : $r('app.color.azahar_accent_soft'))
        : $r('app.color.azahar_input_bg'))

      // Slot metadata
      Column({ space: 2 }) {
        Text(`槽位 ${info.slot}`)
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.azahar_text_primary'))

        if (this.saveStateBusy && this.saveStateActiveSlot === info.slot) {
          Text(this.getSlotActiveStatusText())
            .fontSize(11)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.azahar_accent'))
        } else if (!info.exists) {
          Text('空槽位')
            .fontSize(11)
            .fontColor($r('app.color.azahar_text_tertiary'))
        } else if (info.status === 'outdated') {
          Text('版本不兼容 (outdated)')
            .fontSize(11)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.azahar_warning'))
        } else {
          Text(formatSlotTimestamp(info.timestampMs))
            .fontSize(11)
            .fontColor($r('app.color.azahar_text_secondary'))
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      // Slot actions or inline loading indicator
      if (this.saveStateBusy && this.saveStateActiveSlot === info.slot) {
        Row({ space: 6 }) {
          LoadingProgress()
            .width(18)
            .height(18)
            .color($r('app.color.azahar_accent'))
          Text(this.getSlotActiveBadgeText())
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.azahar_accent'))
        }
        .height(28)
        .padding({ left: 6, right: 4 })
        .alignItems(VerticalAlign.Center)
        .accessibilityGroup(true)
        .accessibilityText(`槽位 ${info.slot}${this.getSlotActiveStatusText()}`)
      } else {
        Button('保存')
          .type(ButtonType.Capsule)
          .height(28)
          .padding({ left: 10, right: 10 })
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor(Color.White)
          .backgroundColor($r('app.color.azahar_accent'))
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
            ? $r('app.color.azahar_accent')
            : $r('app.color.azahar_text_tertiary'))
          .backgroundColor($r('app.color.azahar_input_bg'))
          .enabled(!this.saveStateBusy && this.isActiveSession && !this.isLaunching && info.exists && info.status !== 'outdated')
          .onClick(() => {
            this.onLoadSlot(info.slot);
          })

        if (info.exists) {
          Button('删')
            .type(ButtonType.Circle)
            .width(28)
            .height(28)
            .fontSize(11)
            .fontColor($r('app.color.azahar_danger'))
            .backgroundColor($r('app.color.azahar_danger_soft'))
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
    .backgroundColor($r('app.color.azahar_card_bg'))
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  private mainMenuContentBuilder() {
    Column({ space: 10 }) {
      // Header bar
      Row({ space: 10 }) {
        Column({ space: 2 }) {
          Text(this.gameTitle)
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.azahar_text_primary'))
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Row({ space: 6 }) {
            Text(this.isPaused ? '已暂停' : '运行中')
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.isPaused ? $r('app.color.azahar_warning') : $r('app.color.azahar_accent'))
            Text('·')
              .fontSize(11)
              .fontColor($r('app.color.azahar_text_tertiary'))
            Text(getBackendShortLabel(this.activeBackend))
              .fontSize(11)
              .fontColor($r('app.color.azahar_text_secondary'))
          }
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        Button({ type: ButtonType.Circle }) {
          Text('✕')
            .fontSize(14)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.azahar_text_secondary'))
        }
        .width(34)
        .height(34)
        .backgroundColor($r('app.color.azahar_input_bg'))
        .enabled(!this.saveStateBusy)
        .accessibilityText('关闭菜单并继续游戏')
        .onClick(() => {
          this.onResume();
        })
      }
      .width('100%')
      .padding({ left: 4, right: 4, bottom: 2 })

      Scroll() {
        Column({ space: 12 }) {
          // 1. Emulation Controls
          Column({ space: 8 }) {
            this.sectionTitleBuilder('模拟控制')

            Button('继续游戏')
              .type(ButtonType.Capsule)
              .width('100%')
              .height(42)
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor(Color.White)
              .backgroundColor($r('app.color.azahar_accent'))
              .enabled(!this.saveStateBusy)
              .onClick(() => {
                this.onResume();
              })

            Row({ space: 8 }) {
              Button(this.isPaused ? '恢复运行' : '暂停模拟')
                .type(ButtonType.Capsule)
                .height(36)
                .fontSize(13)
                .fontColor($r('app.color.azahar_text_primary'))
                .backgroundColor($r('app.color.azahar_card_bg'))
                .enabled(!this.saveStateBusy && this.isActiveSession && !this.isLaunching)
                .layoutWeight(1)
                .onClick(() => {
                  this.onTogglePause();
                })

              Button('重启游戏')
                .type(ButtonType.Capsule)
                .height(36)
                .fontSize(13)
                .fontColor($r('app.color.azahar_text_primary'))
                .backgroundColor($r('app.color.azahar_card_bg'))
                .enabled(!this.saveStateBusy && !this.isLaunching)
                .layoutWeight(1)
                .onClick(() => {
                  this.onRestart();
                })

              Button('退出到游戏库')
                .type(ButtonType.Capsule)
                .height(36)
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.azahar_danger'))
                .backgroundColor($r('app.color.azahar_danger_soft'))
                .enabled(!this.saveStateBusy)
                .layoutWeight(1.2)
                .onClick(() => {
                  this.onExit();
                })
            }
            .width('100%')
          }
          .width('100%')

          // 2. Save States (Slots 1 ~ 2)
          Column({ space: 6 }) {
            this.sectionTitleBuilder('即时存档', this.getSaveStateSectionSubtitle(), this.saveStateBusy)

            ForEach(this.saveSlots, (slot: SaveStateSlotInfo) => {
              this.saveSlotRowBuilder(slot)
            }, (slot: SaveStateSlotInfo) => `${slot.slot}_${slot.exists}_${slot.timestampMs}_${slot.status}`)
          }
          .width('100%')

          // 3. Display & Quick Toggles
          Column({ space: 8 }) {
            this.sectionTitleBuilder('画面与快捷开关')

            Column({ space: 10 }) {
              // Dual-screen layout presets
              Column({ space: 6 }) {
                Text(this.isLandscape ? '横屏双屏布局' : '竖屏双屏布局')
                  .fontSize(13)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.azahar_text_primary'))
                  .width('100%')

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

              Divider().color($r('app.color.azahar_divider'))

              this.toggleRowBuilder(
                '主副屏互换',
                '交换上屏与下屏位置（单屏聚焦下切换显示屏幕）',
                this.swapScreen,
                (checked: boolean) => {
                  this.onToggleSwapScreen(checked);
                }
              )

              Divider().color($r('app.color.azahar_divider'))

              // Graphics backend selector
              Column({ space: 6 }) {
                Text('图形渲染后端（切换将安全重启画面）')
                  .fontSize(13)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.azahar_text_primary'))
                  .width('100%')

                Row({ space: 8 }) {
                  Button('Vulkan')
                    .type(ButtonType.Capsule)
                    .height(34)
                    .fontSize(13)
                    .fontWeight(this.activeBackend === GraphicsBackendValue.VULKAN
                      ? FontWeight.Medium : FontWeight.Normal)
                    .fontColor(this.activeBackend === GraphicsBackendValue.VULKAN
                      ? Color.White : $r('app.color.azahar_text_primary'))
                    .backgroundColor(this.activeBackend === GraphicsBackendValue.VULKAN
                      ? $r('app.color.azahar_accent') : $r('app.color.azahar_input_bg'))
                    .enabled(!this.saveStateBusy && !this.isLaunching)
                    .layoutWeight(1)
                    .onClick(() => {
                      this.onSwitchBackend(GraphicsBackendValue.VULKAN);
                    })

                  Button('OpenGL ES 3.2')
                    .type(ButtonType.Capsule)
                    .height(34)
                    .fontSize(13)
                    .fontWeight(this.activeBackend === GraphicsBackendValue.GLES
                      ? FontWeight.Medium : FontWeight.Normal)
                    .fontColor(this.activeBackend === GraphicsBackendValue.GLES
                      ? Color.White : $r('app.color.azahar_text_primary'))
                    .backgroundColor(this.activeBackend === GraphicsBackendValue.GLES
                      ? $r('app.color.azahar_accent') : $r('app.color.azahar_input_bg'))
                    .enabled(!this.saveStateBusy && !this.isLaunching)
                    .layoutWeight(1)
                    .onClick(() => {
                      this.onSwitchBackend(GraphicsBackendValue.GLES);
                    })
                }
                .width('100%')
              }
              .width('100%')

              Divider().color($r('app.color.azahar_divider'))

              this.toggleRowBuilder(
                '音频静音',
                '实时静音或恢复 OHAudio 游戏声音输出',
                this.isMuted,
                (checked: boolean) => {
                  this.onToggleMute(checked);
                }
              )

              Divider().color($r('app.color.azahar_divider'))

              this.toggleRowBuilder(
                '显示虚拟按键',
                this.virtualPadAutoHidden ? '当前因连接物理手柄已自动隐藏，打开可手动重显' : '控制屏幕上虚拟手柄浮层的显隐',
                this.virtualPadShown,
                (checked: boolean) => {
                  this.onToggleVirtualPadVisible(checked);
                }
              )

              // Virtual pad opacity slider
              Column({ space: 4 }) {
                Row() {
                  Text('虚拟按键不透明度')
                    .fontSize(13)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.azahar_text_primary'))
                  Blank()
                  Text(`${Math.round(this.virtualPadOpacity * 100)}%`)
                    .fontSize(12)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.azahar_accent'))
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
                  .blockColor($r('app.color.azahar_accent'))
                  .selectedColor($r('app.color.azahar_accent'))
                  .trackColor($r('app.color.azahar_input_bg'))
                  .onChange((value: number) => {
                    this.onChangePadOpacity(value / 100);
                  })
              }
              .width('100%')

              Divider().color($r('app.color.azahar_divider'))

              this.toggleRowBuilder(
                '触感反馈',
                '按下虚拟按键时提供轻震动反馈',
                this.hapticFeedbackEnabled,
                (checked: boolean) => {
                  this.onToggleHaptic(checked);
                }
              )

              Divider().color($r('app.color.azahar_divider'))

              this.toggleRowBuilder(
                '连接手柄自动隐藏虚拟按键',
                '检测到物理手柄操作时自动隐藏虚拟浮层',
                this.autoHidePadOnGamepad,
                (checked: boolean) => {
                  this.onToggleAutoHideGamepad(checked);
                }
              )

              Divider().color($r('app.color.azahar_divider'))

              this.toggleRowBuilder(
                '显示 FPS 浮窗',
                '在角落轻量显示游戏帧率、速度与渲染后端',
                this.showFpsOverlay,
                (checked: boolean) => {
                  this.onToggleShowFps(checked);
                }
              )

              Divider().color($r('app.color.azahar_divider'))

              this.toggleRowBuilder(
                '异步着色器编译',
                isAsyncShaderEffective(this.activeBackend)
                  ? '减少新特效首次加载卡顿，首次触发时可能有极短暂画面闪烁；重启游戏后生效'
                  : '仅对 Vulkan 生效，当前 OpenGL ES 后端下不启用；重启游戏后生效',
                this.asyncShaderCompilation,
                (checked: boolean) => {
                  this.onToggleAsyncShader(checked);
                }
              )
            }
            .width('100%')
            .padding(12)
            .borderRadius(16)
            .backgroundColor($r('app.color.azahar_card_bg'))
          }
          .width('100%')

          // 4. Physical Gamepad Status & Key Mapping Entry
          Column({ space: 6 }) {
            this.sectionTitleBuilder('物理手柄')

            Column({ space: 10 }) {
              Row({ space: 8 }) {
                Stack()
                  .width(8)
                  .height(8)
                  .borderRadius(4)
                  .backgroundColor(this.gamepadConnectedCount > 0
                    ? '#10B981'
                    : (this.gamepadAvailable ? $r('app.color.azahar_text_tertiary') : $r('app.color.azahar_warning')))

                Text(this.getGamepadSummaryText())
                  .fontSize(13)
                  .lineHeight(18)
                  .fontColor($r('app.color.azahar_text_primary'))
                  .layoutWeight(1)
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)

              Button('手柄键位映射')
                .type(ButtonType.Capsule)
                .width('100%')
                .height(36)
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.azahar_accent'))
                .backgroundColor($r('app.color.azahar_accent_soft'))
                .onClick(() => {
                  this.onOpenGamepadMapping();
                })
            }
            .width('100%')
            .padding(12)
            .borderRadius(16)
            .backgroundColor($r('app.color.azahar_card_bg'))
          }
          .width('100%')
        }
        .width('100%')
        .padding({ bottom: 12 })
      }
      .layoutWeight(1)
      .scrollBar(BarState.Auto)
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private gamepadMappingContentBuilder() {
    Column({ space: 10 }) {
      // Sub-panel Header
      Row({ space: 8 }) {
        Button('‹ 返回')
          .type(ButtonType.Capsule)
          .height(32)
          .padding({ left: 12, right: 12 })
          .fontSize(13)
          .fontColor($r('app.color.azahar_text_primary'))
          .backgroundColor($r('app.color.azahar_input_bg'))
          .onClick(() => {
            this.onCloseGamepadMapping();
          })

        Text('手柄键位映射')
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.azahar_text_primary'))
          .layoutWeight(1)

        Button('恢复默认')
          .type(ButtonType.Capsule)
          .height(32)
          .padding({ left: 12, right: 12 })
          .fontSize(12)
          .fontColor($r('app.color.azahar_danger'))
          .backgroundColor($r('app.color.azahar_danger_soft'))
          .onClick(() => {
            this.onResetGamepadMapping();
          })
      }
      .width('100%')

      if (this.capturingForButton >= 0) {
        // Active binding picker + physical key capture banner
        Column({ space: 10 }) {
          Row() {
            Text(`正在绑定 3DS「${getButton3DSLabel(this.capturingForButton)}」`)
              .fontSize(14)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.azahar_accent'))
            Blank()
            Button('取消')
              .type(ButtonType.Capsule)
              .height(26)
              .padding({ left: 10, right: 10 })
              .fontSize(11)
              .fontColor($r('app.color.azahar_text_secondary'))
              .backgroundColor($r('app.color.azahar_input_bg'))
              .onClick(() => {
                this.onCancelCaptureButton();
              })
          }
          .width('100%')

          Text('请直接按下物理手柄上的目标按键，或从下方常见手柄键位中点选：')
            .fontSize(12)
            .lineHeight(17)
            .fontColor($r('app.color.azahar_text_secondary'))
            .width('100%')

          Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start }) {
            ForEach(COMMON_GAMEPAD_KEY_CODES, (keyCode: number) => {
              Button(getGamepadKeyLabel(keyCode))
                .type(ButtonType.Capsule)
                .height(30)
                .padding({ left: 10, right: 10 })
                .margin({ right: 6, bottom: 6 })
                .fontSize(11)
                .fontWeight(this.isKeyBoundToButton(keyCode, this.capturingForButton)
                  ? FontWeight.Bold : FontWeight.Normal)
                .fontColor(this.isKeyBoundToButton(keyCode, this.capturingForButton)
                  ? Color.White : $r('app.color.azahar_text_primary'))
                .backgroundColor(this.isKeyBoundToButton(keyCode, this.capturingForButton)
                  ? $r('app.color.azahar_accent') : $r('app.color.azahar_input_bg'))
                .onClick(() => {
                  this.onAssignGamepadKey(keyCode, this.capturingForButton);
                })
            }, (keyCode: number) => `${keyCode}`)
          }
          .width('100%')
        }
        .width('100%')
        .padding(12)
        .borderRadius(14)
        .backgroundColor($r('app.color.azahar_card_bg'))
        .border({ width: 1.5, color: $r('app.color.azahar_accent') })
      } else {
        Text('点击任意 3DS 按键即可重新绑定物理手柄键位，修改将实时保存。')
          .fontSize(12)
          .fontColor($r('app.color.azahar_text_secondary'))
          .width('100%')
      }

      Scroll() {
        Column({ space: 6 }) {
          ForEach(ALL_3DS_BUTTONS, (btn: number) => {
            Row({ space: 10 }) {
              Text(getButton3DSLabel(btn))
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.azahar_text_primary'))
                .layoutWeight(1)

              Text(this.getBoundKeysText(btn))
                .fontSize(12)
                .fontColor(this.capturingForButton === btn
                  ? $r('app.color.azahar_accent')
                  : $r('app.color.azahar_text_secondary'))
                .padding({ left: 10, right: 10, top: 4, bottom: 4 })
                .borderRadius(10)
                .backgroundColor(this.capturingForButton === btn
                  ? $r('app.color.azahar_accent_soft')
                  : $r('app.color.azahar_input_bg'))
            }
            .width('100%')
            .padding({ left: 12, right: 12, top: 10, bottom: 10 })
            .borderRadius(12)
            .backgroundColor($r('app.color.azahar_card_bg'))
            .onClick(() => {
              this.onStartCaptureButton(btn);
            })
          }, (btn: number) => `map_${btn}`)
        }
        .width('100%')
        .padding({ bottom: 12 })
      }
      .layoutWeight(1)
      .scrollBar(BarState.Auto)
    }
    .width('100%')
    .height('100%')
  }

  build() {
    Stack({ alignContent: this.isLandscape ? Alignment.End : Alignment.Center }) {
      // Translucent scrim backdrop: tap outside to dismiss & resume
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

      // Adaptive container: right drawer in landscape, centered rounded panel in portrait
      Column() {
        if (this.showGamepadMappingModal) {
          this.gamepadMappingContentBuilder()
        } else {
          this.mainMenuContentBuilder()
        }
      }
      .width(this.isLandscape ? 390 : '92%')
      .constraintSize(this.isLandscape
        ? { maxWidth: '82%' }
        : { maxWidth: 420, maxHeight: '84%' })
      .height(this.isLandscape ? '100%' : '82%')
      .padding({
        left: 14,
        right: this.isLandscape ? Math.max(14, this.rightAvoidVp) : 14,
        top: this.isLandscape ? Math.max(14, this.topAvoidVp) : 16,
        bottom: this.isLandscape ? Math.max(12, this.bottomAvoidVp) : 14,
      })
      .borderRadius(this.isLandscape
        ? { topLeft: 24, bottomLeft: 24 }
        : 24)
      .backgroundColor($r('app.color.azahar_page_bg'))
      .shadow({ radius: 24, color: '#40000000', offsetX: 0, offsetY: 6 })
    }
    .width('100%')
    .height('100%')
  }
}
