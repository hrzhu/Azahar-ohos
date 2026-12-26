// Copyright 2026 Azahar for HarmonyOS NEXT Project
// SPDX-License-Identifier: GPL-3.0-or-later

import { GraphicsBackendValue } from '../utils/NativeContract';

/**
 * Compact top-right performance overlay displaying only backend tag (VK / GL) and FPS.
 */
@Component
export struct FpsOverlay {
  @Prop gameFps: number = 0;
  @Prop backend: number = GraphicsBackendValue.VULKAN;
  @Prop isPaused: boolean = false;

  private getBackendTag(): string {
    return this.backend === GraphicsBackendValue.GLES ? 'GL' : 'VK';
  }

  private getOverlayLine(): string {
    if (this.isPaused) {
      return `${this.getBackendTag()} 已暂停`;
    }
    return `${this.getBackendTag()} ${this.gameFps.toFixed(1)} FPS`;
  }

  build() {
    Text(this.getOverlayLine())
      .fontSize(12)
      .fontWeight(FontWeight.Medium)
      .fontColor('#FFFFFF')
      .textShadow({
        radius: 3,
        color: '#E6000000',
        offsetX: 0,
        offsetY: 1,
      })
      .padding({ left: 4, right: 4, top: 2, bottom: 2 })
      .hitTestBehavior(HitTestMode.None)
      .focusable(false)
  }
}
