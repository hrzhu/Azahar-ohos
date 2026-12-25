// Copyright 2026 Azahar for HarmonyOS NEXT Project
// SPDX-License-Identifier: GPL-3.0-or-later

import { vibrator } from '@kit.SensorServiceKit';

const MIN_HAPTIC_INTERVAL_MS: number = 16;
const LIGHT_HAPTIC_DURATION_MS: number = 12;

let lastHapticTimestampMs: number = 0;

/**
 * Triggers a crisp, short haptic tap for virtual gamepad feedback.
 * Protected with `canIUse('SystemCapability.Sensors.MiscDevice')` and `try/catch`
 * so devices without a vibrator or restricted environments never crash.
 */
export function triggerLightHaptic(enabled: boolean): void {
  if (!enabled) {
    return;
  }
  const now: number = Date.now();
  if (now - lastHapticTimestampMs < MIN_HAPTIC_INTERVAL_MS) {
    return;
  }
  lastHapticTimestampMs = now;

  try {
    if (!canIUse('SystemCapability.Sensors.MiscDevice')) {
      return;
    }
    vibrator.startVibration(
      {
        type: 'time',
        duration: LIGHT_HAPTIC_DURATION_MS,
      },
      {
        id: 0,
        usage: 'touch',
      }
    ).catch(() => {
      // Ignore asynchronous vibrator failures gracefully
    });
  } catch {
    // Ignore synchronous capability or permission errors gracefully
  }
}
