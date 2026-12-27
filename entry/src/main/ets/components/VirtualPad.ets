// Copyright 2026 Azahar for HarmonyOS NEXT Project
// SPDX-License-Identifier: GPL-3.0-or-later

import azaharNapi from 'libentry.so';
import { Analog3DSValue, Button3DSValue } from '../utils/NativeContract';
import { triggerLightHaptic } from '../utils/HapticUtil';

const STICK_DEADZONE_RATIO: number = 0.08;

@Component
export struct VirtualPad {
  @Prop isLandscape: boolean = false;
  @Prop padOpacity: number = 0.55;
  @Prop hapticEnabled: boolean = true;
  @Prop topAvoidVp: number = 12;
  @Prop bottomAvoidVp: number = 8;
  @Prop leftAvoidVp: number = 12;
  @Prop rightAvoidVp: number = 12;
  @Prop @Watch('onInteractiveChange') interactive: boolean = true;

  // Circle Pad visual & finger state
  @State stickOffsetX: number = 0;
  @State stickOffsetY: number = 0;
  @State stickActive: boolean = false;
  private stickFingerId: number = -1;

  // Per-control owned fingerId sets (isolates multi-touch points across controls)
  private dpadFingerIds: Set<number> = new Set<number>();
  private abxyFingerIds: Set<number> = new Set<number>();
  private singleBtnFingerIds: Map<number, Set<number>> = new Map<number, Set<number>>();
  private blowFingerIds: Set<number> = new Set<number>();

  // D-Pad visual & pressed states
  @State dpadUpPressed: boolean = false;
  @State dpadDownPressed: boolean = false;
  @State dpadLeftPressed: boolean = false;
  @State dpadRightPressed: boolean = false;

  // ABXY visual & pressed states
  @State btnAPressed: boolean = false;
  @State btnBPressed: boolean = false;
  @State btnXPressed: boolean = false;
  @State btnYPressed: boolean = false;

  // Shoulder & system buttons pressed states
  @State btnLPressed: boolean = false;
  @State btnRPressed: boolean = false;
  @State btnZLPressed: boolean = false;
  @State btnZRPressed: boolean = false;
  @State btnSelectPressed: boolean = false;
  @State btnStartPressed: boolean = false;
  @State btnHomePressed: boolean = false;
  @State isBlowing: boolean = false;

  aboutToDisappear(): void {
    this.releaseAllVirtualControls();
  }

  private onInteractiveChange(): void {
    if (!this.interactive) {
      this.releaseAllVirtualControls();
    }
  }

  private releaseAllVirtualControls(): void {
    this.dpadFingerIds.clear();
    this.abxyFingerIds.clear();
    this.singleBtnFingerIds.clear();
    this.blowFingerIds.clear();
    this.resetCirclePad();
    this.setDpadState(false, false, false, false);
    this.setAbxyState(false, false, false, false);
    this.applySingleButton(Button3DSValue.L, false);
    this.applySingleButton(Button3DSValue.R, false);
    this.applySingleButton(Button3DSValue.ZL, false);
    this.applySingleButton(Button3DSValue.ZR, false);
    this.applySingleButton(Button3DSValue.SELECT, false);
    this.applySingleButton(Button3DSValue.START, false);
    this.applySingleButton(Button3DSValue.HOME, false);
    this.applyBlowState(false);
  }

  private getCirclePadSize(): number {
    return this.isLandscape ? 108 : 116;
  }

  private getCirclePadKnobSize(): number {
    return this.isLandscape ? 44 : 48;
  }

  private getDpadSize(): number {
    return this.isLandscape ? 96 : 104;
  }

  private getAbxySize(): number {
    return this.isLandscape ? 122 : 134;
  }

  private getAbxyButtonSize(): number {
    return this.isLandscape ? 40 : 44;
  }

  private isTouchLifted(touchId: number, event: TouchEvent): boolean {
    if (event.type === TouchType.Cancel) {
      return true;
    }
    if (event.type !== TouchType.Up) {
      return false;
    }
    if (event.changedTouches !== undefined && event.changedTouches.length > 0) {
      for (let i: number = 0; i < event.changedTouches.length; i++) {
        if (event.changedTouches[i].id === touchId) {
          return true;
        }
      }
      return false;
    }
    return true;
  }

  private getSingleButtonFingerSet(button: number): Set<number> {
    let ids: Set<number> | undefined = this.singleBtnFingerIds.get(button);
    if (ids === undefined) {
      ids = new Set<number>();
      this.singleBtnFingerIds.set(button, ids);
    }
    return ids;
  }

  private isTouchInsideControl(t: TouchObject, event: TouchEvent): boolean {
    if (t.x < 0 || t.y < 0) {
      return false;
    }
    if (event.target !== undefined && event.target.area !== undefined) {
      const w: number = Number(event.target.area.width);
      const h: number = Number(event.target.area.height);
      if (Number.isFinite(w) && w > 0 && t.x > w) {
        return false;
      }
      if (Number.isFinite(h) && h > 0 && t.y > h) {
        return false;
      }
    }
    return true;
  }

  private getNewlyPressedTouches(event: TouchEvent): TouchObject[] {
    if (event.changedTouches !== undefined && event.changedTouches.length > 0) {
      const downOnly: TouchObject[] = [];
      for (let i: number = 0; i < event.changedTouches.length; i++) {
        const t: TouchObject = event.changedTouches[i];
        if (t.type === TouchType.Down) {
          downOnly.push(t);
        }
      }
      return downOnly.length > 0 ? downOnly : event.changedTouches;
    }
    // Never blindly claim all screen touches: only accept Down touches inside this control's bounds
    const localDown: TouchObject[] = [];
    for (let i: number = 0; i < event.touches.length; i++) {
      const t: TouchObject = event.touches[i];
      if (t.type === TouchType.Down && this.isTouchInsideControl(t, event)) {
        localDown.push(t);
      }
    }
    return localDown;
  }

  /**
   * Tracks only finger IDs that originated on this specific control so touches on other
   * controls (e.g. Circle Pad, bottom screen, or another button) never cause stuck keys
   * or cross-talk.
   */
  private updateOwnedTouches(ownedIds: Set<number>, event: TouchEvent): TouchObject[] {
    if (event.type === TouchType.Cancel) {
      ownedIds.clear();
      return [];
    }
    if (event.type === TouchType.Down) {
      const added: TouchObject[] = this.getNewlyPressedTouches(event);
      for (let i: number = 0; i < added.length; i++) {
        ownedIds.add(added[i].id);
      }
    } else if (event.type === TouchType.Up) {
      if (event.changedTouches !== undefined && event.changedTouches.length > 0) {
        for (let i: number = 0; i < event.changedTouches.length; i++) {
          ownedIds.delete(event.changedTouches[i].id);
        }
      } else {
        ownedIds.clear();
      }
    }

    if (ownedIds.size === 0) {
      return [];
    }

    const active: TouchObject[] = [];
    const presentIds: Set<number> = new Set<number>();
    for (let i: number = 0; i < event.touches.length; i++) {
      const t: TouchObject = event.touches[i];
      presentIds.add(t.id);
      if (ownedIds.has(t.id) && !this.isTouchLifted(t.id, event)) {
        active.push(t);
      }
    }

    // Prune any stale finger IDs no longer reported on screen
    const toRemove: number[] = [];
    ownedIds.forEach((id: number) => {
      if (!presentIds.has(id)) {
        toRemove.push(id);
      }
    });
    for (let i: number = 0; i < toRemove.length; i++) {
      ownedIds.delete(toRemove[i]);
    }
    return active;
  }

  // --------------------------------------------------------------------------
  // Circle Pad (tracks independent fingerId; up => +Y matching Azahar C++)
  // --------------------------------------------------------------------------
  private resetCirclePad(): void {
    this.stickFingerId = -1;
    this.stickOffsetX = 0;
    this.stickOffsetY = 0;
    this.stickActive = false;
    try {
      azaharNapi.setAnalogState(Analog3DSValue.CIRCLE_PAD, 0, 0);
    } catch {
      // Ignore native failure during teardown
    }
  }

  private updateCirclePadFromLocalPoint(localX: number, localY: number): void {
    const padSize: number = this.getCirclePadSize();
    const knobSize: number = this.getCirclePadKnobSize();
    const center: number = padSize / 2;
    const maxRadius: number = Math.max(1, (padSize - knobSize) / 2);

    let dx: number = localX - center;
    let dy: number = localY - center;
    const dist: number = Math.sqrt(dx * dx + dy * dy);
    if (dist > maxRadius) {
      const scale: number = maxRadius / dist;
      dx *= scale;
      dy *= scale;
    }

    this.stickOffsetX = dx;
    this.stickOffsetY = dy;

    const normDist: number = Math.min(1, dist / maxRadius);
    if (normDist < STICK_DEADZONE_RATIO) {
      azaharNapi.setAnalogState(Analog3DSValue.CIRCLE_PAD, 0, 0);
      return;
    }

    // Invert Y: ArkUI screen dy < 0 is UP, while Azahar AnalogDevice expects +1.0 for UP
    const nx: number = dx / maxRadius;
    const ny: number = -dy / maxRadius;
    azaharNapi.setAnalogState(Analog3DSValue.CIRCLE_PAD, nx, ny);
  }

  private handleCirclePadTouch(event: TouchEvent): void {
    if (!this.interactive) {
      this.resetCirclePad();
      return;
    }
    if (event.type === TouchType.Cancel) {
      this.resetCirclePad();
      return;
    }

    if (event.type === TouchType.Down) {
      if (this.stickFingerId < 0) {
        const list: TouchObject[] = this.getNewlyPressedTouches(event);
        if (list.length > 0) {
          const finger: TouchObject = list[0];
          this.stickFingerId = finger.id;
          this.stickActive = true;
          triggerLightHaptic(this.hapticEnabled);
          this.updateCirclePadFromLocalPoint(finger.x, finger.y);
        }
      }
      return;
    }

    if (event.type === TouchType.Move) {
      if (this.stickFingerId < 0) {
        return;
      }
      for (let i: number = 0; i < event.touches.length; i++) {
        if (event.touches[i].id === this.stickFingerId) {
          this.updateCirclePadFromLocalPoint(event.touches[i].x, event.touches[i].y);
          return;
        }
      }
      return;
    }

    if (event.type === TouchType.Up) {
      if (this.stickFingerId >= 0 && this.isTouchLifted(this.stickFingerId, event)) {
        this.resetCirclePad();
      }
    }
  }

  // --------------------------------------------------------------------------
  // D-Pad (supports 4-way, sliding direction switch & diagonals)
  // --------------------------------------------------------------------------
  private setDpadState(up: boolean, down: boolean, left: boolean, right: boolean): void {
    let anyNewPress: boolean = false;
    if (up !== this.dpadUpPressed) {
      this.dpadUpPressed = up;
      azaharNapi.setButtonState(Button3DSValue.UP, up);
      if (up) {
        anyNewPress = true;
      }
    }
    if (down !== this.dpadDownPressed) {
      this.dpadDownPressed = down;
      azaharNapi.setButtonState(Button3DSValue.DOWN, down);
      if (down) {
        anyNewPress = true;
      }
    }
    if (left !== this.dpadLeftPressed) {
      this.dpadLeftPressed = left;
      azaharNapi.setButtonState(Button3DSValue.LEFT, left);
      if (left) {
        anyNewPress = true;
      }
    }
    if (right !== this.dpadRightPressed) {
      this.dpadRightPressed = right;
      azaharNapi.setButtonState(Button3DSValue.RIGHT, right);
      if (right) {
        anyNewPress = true;
      }
    }
    if (anyNewPress) {
      triggerLightHaptic(this.hapticEnabled);
    }
  }

  private handleDpadTouch(event: TouchEvent): void {
    if (!this.interactive) {
      this.dpadFingerIds.clear();
      this.setDpadState(false, false, false, false);
      return;
    }
    const active: TouchObject[] = this.updateOwnedTouches(this.dpadFingerIds, event);
    if (active.length === 0) {
      this.setDpadState(false, false, false, false);
      return;
    }

    const size: number = this.getDpadSize();
    const center: number = size / 2;
    const deadRadius: number = size * 0.10;
    const axisThreshold: number = size * 0.16;

    let up: boolean = false;
    let down: boolean = false;
    let left: boolean = false;
    let right: boolean = false;

    for (let i: number = 0; i < active.length; i++) {
      const dx: number = active[i].x - center;
      const dy: number = active[i].y - center;
      const dist: number = Math.sqrt(dx * dx + dy * dy);
      if (dist < deadRadius) {
        continue;
      }
      if (dy < -axisThreshold) {
        up = true;
      } else if (dy > axisThreshold) {
        down = true;
      }
      if (dx < -axisThreshold) {
        left = true;
      } else if (dx > axisThreshold) {
        right = true;
      }
      // If near diagonal boundary without exceeding threshold, pick dominant axis
      if (!up && !down && !left && !right) {
        if (Math.abs(dx) >= Math.abs(dy)) {
          if (dx > 0) {
            right = true;
          } else {
            left = true;
          }
        } else {
          if (dy > 0) {
            down = true;
          } else {
            up = true;
          }
        }
      }
    }
    this.setDpadState(up, down, left, right);
  }

  // --------------------------------------------------------------------------
  // ABXY Diamond (supports thumb rolling multi-key & independent multi-finger)
  // 3DS layout: Top=X, Bottom=B, Left=Y, Right=A
  // --------------------------------------------------------------------------
  private setAbxyState(a: boolean, b: boolean, x: boolean, y: boolean): void {
    let anyNewPress: boolean = false;
    if (a !== this.btnAPressed) {
      this.btnAPressed = a;
      azaharNapi.setButtonState(Button3DSValue.A, a);
      if (a) {
        anyNewPress = true;
      }
    }
    if (b !== this.btnBPressed) {
      this.btnBPressed = b;
      azaharNapi.setButtonState(Button3DSValue.B, b);
      if (b) {
        anyNewPress = true;
      }
    }
    if (x !== this.btnXPressed) {
      this.btnXPressed = x;
      azaharNapi.setButtonState(Button3DSValue.X, x);
      if (x) {
        anyNewPress = true;
      }
    }
    if (y !== this.btnYPressed) {
      this.btnYPressed = y;
      azaharNapi.setButtonState(Button3DSValue.Y, y);
      if (y) {
        anyNewPress = true;
      }
    }
    if (anyNewPress) {
      triggerLightHaptic(this.hapticEnabled);
    }
  }

  private handleAbxyTouch(event: TouchEvent): void {
    if (!this.interactive) {
      this.abxyFingerIds.clear();
      this.setAbxyState(false, false, false, false);
      return;
    }
    const active: TouchObject[] = this.updateOwnedTouches(this.abxyFingerIds, event);
    if (active.length === 0) {
      this.setAbxyState(false, false, false, false);
      return;
    }

    const size: number = this.getAbxySize();
    const btnSize: number = this.getAbxyButtonSize();
    const half: number = size / 2;
    const halfBtn: number = btnSize / 2;
    // Generous hit radius allows comfortable thumb rolling across adjacent keys (e.g. Y+B)
    const hitRadiusSq: number = (halfBtn * 1.28) * (halfBtn * 1.28);

    const xCx: number = half;
    const xCy: number = halfBtn;
    const bCx: number = half;
    const bCy: number = size - halfBtn;
    const yCx: number = halfBtn;
    const yCy: number = half;
    const aCx: number = size - halfBtn;
    const aCy: number = half;

    let a: boolean = false;
    let b: boolean = false;
    let x: boolean = false;
    let y: boolean = false;

    for (let i: number = 0; i < active.length; i++) {
      const px: number = active[i].x;
      const py: number = active[i].y;
      if ((px - aCx) * (px - aCx) + (py - aCy) * (py - aCy) <= hitRadiusSq) {
        a = true;
      }
      if ((px - bCx) * (px - bCx) + (py - bCy) * (py - bCy) <= hitRadiusSq) {
        b = true;
      }
      if ((px - xCx) * (px - xCx) + (py - xCy) * (py - xCy) <= hitRadiusSq) {
        x = true;
      }
      if ((px - yCx) * (px - yCx) + (py - yCy) * (py - yCy) <= hitRadiusSq) {
        y = true;
      }
    }

    this.setAbxyState(a, b, x, y);
  }

  // --------------------------------------------------------------------------
  // Single Multi-Touch Buttons (L, R, ZL, ZR, Select, Start, Home) & Mic Blow
  // --------------------------------------------------------------------------
  private getSingleButtonPressed(button: number): boolean {
    switch (button) {
      case Button3DSValue.L:
        return this.btnLPressed;
      case Button3DSValue.R:
        return this.btnRPressed;
      case Button3DSValue.ZL:
        return this.btnZLPressed;
      case Button3DSValue.ZR:
        return this.btnZRPressed;
      case Button3DSValue.SELECT:
        return this.btnSelectPressed;
      case Button3DSValue.START:
        return this.btnStartPressed;
      case Button3DSValue.HOME:
        return this.btnHomePressed;
      default:
        return false;
    }
  }

  private setSingleButtonVisual(button: number, pressed: boolean): void {
    switch (button) {
      case Button3DSValue.L:
        this.btnLPressed = pressed;
        break;
      case Button3DSValue.R:
        this.btnRPressed = pressed;
        break;
      case Button3DSValue.ZL:
        this.btnZLPressed = pressed;
        break;
      case Button3DSValue.ZR:
        this.btnZRPressed = pressed;
        break;
      case Button3DSValue.SELECT:
        this.btnSelectPressed = pressed;
        break;
      case Button3DSValue.START:
        this.btnStartPressed = pressed;
        break;
      case Button3DSValue.HOME:
        this.btnHomePressed = pressed;
        break;
      default:
        break;
    }
  }

  private applySingleButton(button: number, pressed: boolean): void {
    const prev: boolean = this.getSingleButtonPressed(button);
    if (prev === pressed) {
      return;
    }
    this.setSingleButtonVisual(button, pressed);
    try {
      azaharNapi.setButtonState(button, pressed);
    } catch {
      // Ignore native failure during teardown
    }
    if (pressed) {
      triggerLightHaptic(this.hapticEnabled);
    }
  }

  private getFaceButtonPressed(label: string): boolean {
    switch (label) {
      case 'A':
        return this.btnAPressed;
      case 'B':
        return this.btnBPressed;
      case 'X':
        return this.btnXPressed;
      case 'Y':
        return this.btnYPressed;
      default:
        return false;
    }
  }

  private handleSingleButtonTouch(button: number, event: TouchEvent): void {
    const owned: Set<number> = this.getSingleButtonFingerSet(button);
    if (!this.interactive) {
      owned.clear();
      this.applySingleButton(button, false);
      return;
    }
    const activeCount: number = this.updateOwnedTouches(owned, event).length;
    this.applySingleButton(button, activeCount > 0);
  }

  private applyBlowState(active: boolean): void {
    if (this.isBlowing === active) {
      return;
    }
    this.isBlowing = active;
    try {
      azaharNapi.setMicBlowing(active);
    } catch {
      // Ignore native failure during teardown
    }
    if (active) {
      triggerLightHaptic(this.hapticEnabled);
    }
  }

  private handleBlowTouch(event: TouchEvent): void {
    if (!this.interactive) {
      this.blowFingerIds.clear();
      this.applyBlowState(false);
      return;
    }
    const activeCount: number = this.updateOwnedTouches(this.blowFingerIds, event).length;
    this.applyBlowState(activeCount > 0);
  }

  // --------------------------------------------------------------------------
  // Sub-builders
  // --------------------------------------------------------------------------
  @Builder
  private shoulderButtonBuilder(label: string, button: number, compact: boolean) {
    Stack({ alignContent: Alignment.Center }) {
      Text(label)
        .fontSize(compact ? 11 : 12)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.getSingleButtonPressed(button) ? '#FFFFFF' : '#E6FFFFFF')
        .focusable(false)
    }
    .width(compact ? 48 : 58)
    .height(compact ? 30 : 32)
    .borderRadius(14)
    .backgroundColor(this.getSingleButtonPressed(button) ? '#CC317AF7' : '#731C2026')
    .border({ width: 1.2, color: this.getSingleButtonPressed(button) ? '#FFFFFFFF' : '#59FFFFFF' })
    .scale({
      x: this.getSingleButtonPressed(button) ? 0.95 : 1.0,
      y: this.getSingleButtonPressed(button) ? 0.95 : 1.0,
    })
    .hitTestBehavior(HitTestMode.Block)
    .focusable(false)
    .accessibilityText(`${label} 键`)
    .onTouch((event: TouchEvent) => {
      this.handleSingleButtonTouch(button, event);
    })
  }

  @Builder
  private circlePadBuilder() {
    Stack({ alignContent: Alignment.Center }) {
      // Outer circular track (rounded Stack avoids SDK 26 Circle.fill/stroke compatibility warnings)
      Stack()
        .width(this.getCirclePadSize())
        .height(this.getCirclePadSize())
        .borderRadius(this.getCirclePadSize() / 2)
        .backgroundColor(this.stickActive ? '#551E242E' : '#40181C22')
        .border({ width: 1.5, color: this.stickActive ? '#B3FFFFFF' : '#4DFFFFFF' })
        .focusable(false)

      // Subtle inner ring guide
      Stack()
        .width(this.getCirclePadSize() * 0.56)
        .height(this.getCirclePadSize() * 0.56)
        .borderRadius(this.getCirclePadSize() * 0.28)
        .backgroundColor(Color.Transparent)
        .border({ width: 1, color: '#26FFFFFF' })
        .focusable(false)

      // Draggable thumb nub
      Stack()
        .width(this.getCirclePadKnobSize())
        .height(this.getCirclePadKnobSize())
        .borderRadius(this.getCirclePadKnobSize() / 2)
        .backgroundColor(this.stickActive ? '#CC317AF7' : '#99D8E0EB')
        .border({ width: 1.5, color: '#CCFFFFFF' })
        .translate({ x: this.stickOffsetX, y: this.stickOffsetY })
        .focusable(false)
    }
    .width(this.getCirclePadSize())
    .height(this.getCirclePadSize())
    .hitTestBehavior(HitTestMode.Block)
    .focusable(false)
    .accessibilityText('摇杆')
    .onTouch((event: TouchEvent) => {
      this.handleCirclePadTouch(event);
    })
  }

  @Builder
  private dpadBuilder() {
    Stack({ alignContent: Alignment.Center }) {
      // Cross arms visual
      Column() {
        // Up arm
        Stack({ alignContent: Alignment.Center }) {
          Text('▲')
            .fontSize(10)
            .fontColor(this.dpadUpPressed ? '#FFFFFF' : '#B3FFFFFF')
            .focusable(false)
        }
        .width(this.getDpadSize() * 0.34)
        .height(this.getDpadSize() * 0.34)
        .borderRadius({ topLeft: 8, topRight: 8 })
        .backgroundColor(this.dpadUpPressed ? '#CC317AF7' : '#661C2026')
        .border({ width: 1, color: this.dpadUpPressed ? '#FFFFFFFF' : '#4DFFFFFF' })
        .focusable(false)

        Row() {
          // Left arm
          Stack({ alignContent: Alignment.Center }) {
            Text('▲')
              .fontSize(10)
              .fontColor(this.dpadLeftPressed ? '#FFFFFF' : '#B3FFFFFF')
              .rotate({ angle: 270 })
              .focusable(false)
          }
          .width(this.getDpadSize() * 0.34)
          .height(this.getDpadSize() * 0.32)
          .borderRadius({ topLeft: 8, bottomLeft: 8 })
          .backgroundColor(this.dpadLeftPressed ? '#CC317AF7' : '#661C2026')
          .border({ width: 1, color: this.dpadLeftPressed ? '#FFFFFFFF' : '#4DFFFFFF' })
          .focusable(false)

          // Center pivot
          Stack()
            .width(this.getDpadSize() * 0.32)
            .height(this.getDpadSize() * 0.32)
            .backgroundColor('#661C2026')
            .focusable(false)

          // Right arm
          Stack({ alignContent: Alignment.Center }) {
            Text('▲')
              .fontSize(10)
              .fontColor(this.dpadRightPressed ? '#FFFFFF' : '#B3FFFFFF')
              .rotate({ angle: 90 })
              .focusable(false)
          }
          .width(this.getDpadSize() * 0.34)
          .height(this.getDpadSize() * 0.32)
          .borderRadius({ topRight: 8, bottomRight: 8 })
          .backgroundColor(this.dpadRightPressed ? '#CC317AF7' : '#661C2026')
          .border({ width: 1, color: this.dpadRightPressed ? '#FFFFFFFF' : '#4DFFFFFF' })
          .focusable(false)
        }
        .focusable(false)

        // Down arm
        Stack({ alignContent: Alignment.Center }) {
          Text('▲')
            .fontSize(10)
            .fontColor(this.dpadDownPressed ? '#FFFFFF' : '#B3FFFFFF')
            .rotate({ angle: 180 })
            .focusable(false)
        }
        .width(this.getDpadSize() * 0.34)
        .height(this.getDpadSize() * 0.34)
        .borderRadius({ bottomLeft: 8, bottomRight: 8 })
        .backgroundColor(this.dpadDownPressed ? '#CC317AF7' : '#661C2026')
        .border({ width: 1, color: this.dpadDownPressed ? '#FFFFFFFF' : '#4DFFFFFF' })
        .focusable(false)
      }
      .alignItems(HorizontalAlign.Center)
      .focusable(false)
    }
    .width(this.getDpadSize())
    .height(this.getDpadSize())
    .hitTestBehavior(HitTestMode.Block)
    .focusable(false)
    .accessibilityText('十字方向键')
    .onTouch((event: TouchEvent) => {
      this.handleDpadTouch(event);
    })
  }

  @Builder
  private faceKeyCircleBuilder(label: string, accentHex: string) {
    Stack({ alignContent: Alignment.Center }) {
      Text(label)
        .fontSize(this.isLandscape ? 15 : 16)
        .fontWeight(FontWeight.Bold)
        .fontColor('#FFFFFF')
        .focusable(false)
    }
    .width(this.getAbxyButtonSize())
    .height(this.getAbxyButtonSize())
    .borderRadius(this.getAbxyButtonSize() / 2)
    .backgroundColor(this.getFaceButtonPressed(label) ? accentHex : '#731C2026')
    .border({ width: 1.5, color: this.getFaceButtonPressed(label) ? '#FFFFFFFF' : accentHex })
    .scale({
      x: this.getFaceButtonPressed(label) ? 0.94 : 1.0,
      y: this.getFaceButtonPressed(label) ? 0.94 : 1.0,
    })
    .focusable(false)
  }

  @Builder
  private abxyDiamondBuilder() {
    Stack() {
      // Top: X
      Column() {
        this.faceKeyCircleBuilder('X', '#CC3B82F6')
      }
      .position({ x: (this.getAbxySize() - this.getAbxyButtonSize()) / 2, y: 0 })
      .focusable(false)

      // Bottom: B
      Column() {
        this.faceKeyCircleBuilder('B', '#CCF59E0B')
      }
      .position({
        x: (this.getAbxySize() - this.getAbxyButtonSize()) / 2,
        y: this.getAbxySize() - this.getAbxyButtonSize(),
      })
      .focusable(false)

      // Left: Y
      Column() {
        this.faceKeyCircleBuilder('Y', '#CC10B981')
      }
      .position({ x: 0, y: (this.getAbxySize() - this.getAbxyButtonSize()) / 2 })
      .focusable(false)

      // Right: A
      Column() {
        this.faceKeyCircleBuilder('A', '#CCEF4444')
      }
      .position({
        x: this.getAbxySize() - this.getAbxyButtonSize(),
        y: (this.getAbxySize() - this.getAbxyButtonSize()) / 2,
      })
      .focusable(false)
    }
    .width(this.getAbxySize())
    .height(this.getAbxySize())
    .hitTestBehavior(HitTestMode.Block)
    .focusable(false)
    .accessibilityText('A B X Y 按键区')
    .onTouch((event: TouchEvent) => {
      this.handleAbxyTouch(event);
    })
  }

  @Builder
  private systemPillBuilder(label: string, button: number) {
    Stack({ alignContent: Alignment.Center }) {
      Text(label)
        .fontSize(11)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.getSingleButtonPressed(button) ? '#FFFFFF' : '#E6FFFFFF')
        .focusable(false)
    }
    .height(28)
    .padding({ left: 12, right: 12 })
    .borderRadius(14)
    .backgroundColor(this.getSingleButtonPressed(button) ? '#CC317AF7' : '#731C2026')
    .border({ width: 1, color: this.getSingleButtonPressed(button) ? '#FFFFFFFF' : '#4DFFFFFF' })
    .scale({
      x: this.getSingleButtonPressed(button) ? 0.95 : 1.0,
      y: this.getSingleButtonPressed(button) ? 0.95 : 1.0,
    })
    .hitTestBehavior(HitTestMode.Block)
    .focusable(false)
    .accessibilityText(`${label} 键`)
    .onTouch((event: TouchEvent) => {
      this.handleSingleButtonTouch(button, event);
    })
  }

  @Builder
  private blowButtonBuilder() {
    Row({ space: 4 }) {
      Text(this.isBlowing ? '💨 吹气中' : '吹气')
        .fontSize(11)
        .fontWeight(FontWeight.Bold)
        .fontColor('#FFFFFF')
        .focusable(false)
    }
    .height(28)
    .padding({ left: 12, right: 12 })
    .borderRadius(14)
    .backgroundColor(this.isBlowing ? '#E606B6D4' : '#73164E63')
    .border({ width: 1.2, color: this.isBlowing ? '#FFFFFFFF' : '#8022D3EE' })
    .scale({ x: this.isBlowing ? 0.96 : 1.0, y: this.isBlowing ? 0.96 : 1.0 })
    .hitTestBehavior(HitTestMode.Block)
    .focusable(false)
    .accessibilityText('模拟吹气')
    .onTouch((event: TouchEvent) => {
      this.handleBlowTouch(event);
    })
  }

  @Builder
  private systemRowBuilder() {
    Row({ space: 8 }) {
      this.systemPillBuilder('Select', Button3DSValue.SELECT)
      this.systemPillBuilder('Home', Button3DSValue.HOME)
      this.blowButtonBuilder()
      this.systemPillBuilder('Start', Button3DSValue.START)
    }
    .hitTestBehavior(HitTestMode.Transparent)
    .focusable(false)
  }

  @Builder
  private portraitLayoutBuilder() {
    Column({ space: 10 }) {
      // Transparent upper area keeps both 3DS screens completely unobstructed & touchable
      Blank()
        .hitTestBehavior(HitTestMode.Transparent)
        .focusable(false)

      // Shoulder row (L / ZL on left, ZR / R on right)
      Row() {
        Row({ space: 6 }) {
          this.shoulderButtonBuilder('L', Button3DSValue.L, false)
          this.shoulderButtonBuilder('ZL', Button3DSValue.ZL, true)
        }
        .hitTestBehavior(HitTestMode.Transparent)
        .focusable(false)

        Blank()
          .hitTestBehavior(HitTestMode.Transparent)
          .focusable(false)

        Row({ space: 6 }) {
          this.shoulderButtonBuilder('ZR', Button3DSValue.ZR, true)
          this.shoulderButtonBuilder('R', Button3DSValue.R, false)
        }
        .hitTestBehavior(HitTestMode.Transparent)
        .focusable(false)
      }
      .width('100%')
      .hitTestBehavior(HitTestMode.Transparent)
      .focusable(false)

      // Main thumb row: Left = Circle Pad + D-Pad, Right = ABXY Diamond
      Row() {
        Column({ space: 8 }) {
          this.circlePadBuilder()
          this.dpadBuilder()
        }
        .alignItems(HorizontalAlign.Center)
        .hitTestBehavior(HitTestMode.Transparent)
        .focusable(false)

        Blank()
          .hitTestBehavior(HitTestMode.Transparent)
          .focusable(false)

        Column() {
          this.abxyDiamondBuilder()
        }
        .justifyContent(FlexAlign.Center)
        .hitTestBehavior(HitTestMode.Transparent)
        .focusable(false)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .hitTestBehavior(HitTestMode.Transparent)
      .focusable(false)

      // Bottom utility row: Select / Home / Blow / Start
      Row() {
        this.systemRowBuilder()
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)
      .hitTestBehavior(HitTestMode.Transparent)
      .focusable(false)
    }
    .width('100%')
    .height('100%')
    .padding({
      left: Math.max(12, this.leftAvoidVp),
      right: Math.max(12, this.rightAvoidVp),
      bottom: Math.max(10, this.bottomAvoidVp + 2),
      top: this.topAvoidVp,
    })
    .hitTestBehavior(HitTestMode.Transparent)
    .focusable(false)
  }

  @Builder
  private landscapeLayoutBuilder() {
    Column() {
      // Top shoulders (offset below top-left FPS capsule and top-right Menu button)
      Row() {
        Row({ space: 6 }) {
          this.shoulderButtonBuilder('L', Button3DSValue.L, false)
          this.shoulderButtonBuilder('ZL', Button3DSValue.ZL, true)
        }
        .hitTestBehavior(HitTestMode.Transparent)
        .focusable(false)

        Blank()
          .hitTestBehavior(HitTestMode.Transparent)
          .focusable(false)

        Row({ space: 6 }) {
          this.shoulderButtonBuilder('ZR', Button3DSValue.ZR, true)
          this.shoulderButtonBuilder('R', Button3DSValue.R, false)
        }
        .hitTestBehavior(HitTestMode.Transparent)
        .focusable(false)
      }
      .width('100%')
      .margin({ top: 38 })
      .hitTestBehavior(HitTestMode.Transparent)
      .focusable(false)

      Blank()
        .hitTestBehavior(HitTestMode.Transparent)
        .focusable(false)

      // Bottom edge-hugging controls: Left (Circle Pad + D-Pad), Center (Utility pills), Right (ABXY)
      Row() {
        Row({ space: 10 }) {
          this.circlePadBuilder()
          this.dpadBuilder()
        }
        .alignItems(VerticalAlign.Bottom)
        .hitTestBehavior(HitTestMode.Transparent)
        .focusable(false)

        Blank()
          .hitTestBehavior(HitTestMode.Transparent)
          .focusable(false)

        this.abxyDiamondBuilder()
      }
      .width('100%')
      .alignItems(VerticalAlign.Bottom)
      .hitTestBehavior(HitTestMode.Transparent)
      .focusable(false)

      Row() {
        this.systemRowBuilder()
      }
      .width('100%')
      .margin({ top: 6 })
      .justifyContent(FlexAlign.Center)
      .hitTestBehavior(HitTestMode.Transparent)
      .focusable(false)
    }
    .width('100%')
    .height('100%')
    .padding({
      left: Math.max(14, this.leftAvoidVp),
      right: Math.max(14, this.rightAvoidVp),
      top: Math.max(6, this.topAvoidVp),
      bottom: Math.max(8, this.bottomAvoidVp),
    })
    .hitTestBehavior(HitTestMode.Transparent)
    .focusable(false)
  }

  build() {
    Stack() {
      if (this.isLandscape) {
        this.landscapeLayoutBuilder()
      } else {
        this.portraitLayoutBuilder()
      }
    }
    .width('100%')
    .height('100%')
    .opacity(this.padOpacity)
    .hitTestBehavior(HitTestMode.Transparent)
    .focusable(false)
  }
}
