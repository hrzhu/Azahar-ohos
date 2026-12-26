// Copyright 2026 Azahar for HarmonyOS NEXT Project
// SPDX-License-Identifier: GPL-3.0-or-later

import { GraphicsBackendValue } from '../utils/NativeContract';

/**
 * Lightweight performance overlay modeled on Android fragment_emulation.xml
 * (#performance_overlay_show_text): clean white shadowed text without heavy pill chrome.
 */
@Component
export struct FpsOverlay {
  @Prop gameFps: number = 0;
  @Prop emulationSpeed: number = 0;
  @Prop backend: number = GraphicsBackendValue.VULKAN;
  @Prop isPaused: boolean = false;

  private getBackendLabel(): string {
    return this.backend === GraphicsBackendValue.GLES ? 'GLES' : 'Vulkan';
  }

  private getOverlayLine(): string {
    if (this.isPaused) {
      return `已暂停 | ${this.getBackendLabel()}`;
    }
    return `FPS: ${this.gameFps.toFixed(1)} | ${Math.round(this.emulationSpeed)}% | ${this.getBackendLabel()}`;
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
