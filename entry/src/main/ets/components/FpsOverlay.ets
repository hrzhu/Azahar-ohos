// Copyright 2026 Azahar for HarmonyOS NEXT Project
// SPDX-License-Identifier: GPL-3.0-or-later

import { GraphicsBackendValue } from '../utils/NativeContract';

@Component
export struct FpsOverlay {
  @Prop gameFps: number = 0;
  @Prop emulationSpeed: number = 0;
  @Prop backend: number = GraphicsBackendValue.VULKAN;
  @Prop isPaused: boolean = false;

  private getBackendTag(): string {
    return this.backend === GraphicsBackendValue.GLES ? 'GLES' : 'VK';
  }

  private getSpeedColor(): string {
    if (this.isPaused) {
      return '#FBBF24';
    }
    if (this.emulationSpeed >= 95) {
      return '#6EE7B7';
    }
    if (this.emulationSpeed >= 70) {
      return '#7DD3FC';
    }
    return '#FCA5A5';
  }

  build() {
    Row({ space: 6 }) {
      Text(this.getBackendTag())
        .fontSize(10)
        .fontWeight(FontWeight.Bold)
        .fontColor('#FFFFFF')
        .backgroundColor(this.backend === GraphicsBackendValue.GLES ? '#660F766E' : '#66317AF7')
        .padding({ left: 5, right: 5, top: 1, bottom: 1 })
        .borderRadius(4)
        .focusable(false)

      Text(this.isPaused ? '已暂停' : `${this.gameFps.toFixed(1)} FPS`)
        .fontSize(11)
        .fontWeight(FontWeight.Medium)
        .fontColor('#F2FFFFFF')
        .focusable(false)

      if (!this.isPaused) {
        Text(`${Math.round(this.emulationSpeed)}%`)
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.getSpeedColor())
          .focusable(false)
      }
    }
    .padding({ left: 8, right: 9, top: 4, bottom: 4 })
    .borderRadius(14)
    .backgroundColor('#8014161A')
    .border({ width: 0.5, color: '#29FFFFFF' })
    .hitTestBehavior(HitTestMode.None)
    .focusable(false)
  }
}
