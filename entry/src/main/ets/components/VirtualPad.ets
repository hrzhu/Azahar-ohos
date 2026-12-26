// Copyright 2026 Azahar for HarmonyOS NEXT Project
// SPDX-License-Identifier: GPL-3.0-or-later

import azaharNapi from 'libentry.so';
import { Analog3DSValue, Button3DSValue } from '../utils/NativeContract';
import { triggerLightHaptic } from '../utils/HapticUtil';

const STICK_DEADZONE_RATIO: number = 0.08;

/**
 * Multi-touch virtual 3DS gamepad overlay rendered using upstream Android Azahar
 * button/dpad/stick drawables (GPLv3+) with 8-way D-Pad sprite rotation matching
 * InputOverlayDrawableDpad.kt.
 */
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

  onSwapScreen: () => void = () => {};

  // Circle Pad visual & finger state
  @State stickOffsetX: number = 0;
  @State stickOffsetY: number = 0;
  @State stickActive: boolean = false;
  private stickFingerId: number = -1;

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
  @State btnSwapPressed: boolean = false;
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
    this.btnSwapPressed = false;
    this.applyBlowState(false);
  }

  private getCirclePadSize(): number {
    return this.isLandscape ? 104 : 112;
  }

  private getCirclePadKnobSize(): number {
    return this.isLandscape ? 58 : 62;
  }

  private getDpadSize(): number {
    return this.isLandscape ? 94 : 102;
  }

  private getAbxySize(): number {
    return this.isLandscape ? 124 : 136;
  }

  private getAbxyButtonSize(): number {
    return this.isLandscape ? 42 : 46;
  }

  private getUtilityCircleSize(): number {
    return this.isLandscape ? 36 : 40;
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

  private getRemainingActiveTouches(event: TouchEvent): TouchObject[] {
    if (event.type === TouchType.Cancel) {
      return [];
    }
    const active: TouchObject[] = [];
    for (let i: number = 0; i < event.touches.length; i++) {
      const t: TouchObject = event.touches[i];
      if (!this.isTouchLifted(t.id, event)) {
        active.push(t);
      }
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
    const maxRadius: number = Math.max(1, (padSize - knobSize * 0.65) / 2);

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
        const list: TouchObject[] =
          (event.changedTouches !== undefined && event.changedTouches.length > 0)
            ? event.changedTouches
            : event.touches;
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
      this.setDpadState(false, false, false, false);
      return;
    }
    const active: TouchObject[] = this.getRemainingActiveTouches(event);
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

  /**
   * Matches Android InputOverlayDrawableDpad.kt 8-way sprite selection & rotation.
   */
  private getDpadDrawable(): Resource {
    const up: boolean = this.dpadUpPressed;
    const down: boolean = this.dpadDownPressed;
    const left: boolean = this.dpadLeftPressed;
    const right: boolean = this.dpadRightPressed;

    if ((up && left && !right) || (up && right && !left) ||
      (down && left && !right) || (down && right && !left)) {
      return $r('app.media.dpad_pressed_two_directions');
    }
    if (up || down || left || right) {
      return $r('app.media.dpad_pressed_one_direction');
    }
    return $r('app.media.dpad');
  }

  private getDpadRotateAngle(): number {
    const up: boolean = this.dpadUpPressed;
    const down: boolean = this.dpadDownPressed;
    const left: boolean = this.dpadLeftPressed;
    const right: boolean = this.dpadRightPressed;

    // Two directions (default sprite highlights Up + Left at 0 deg)
    if (up && left && !right) {
      return 0;
    }
    if (up && right && !left) {
      return 90;
    }
    if (down && right && !left) {
      return 180;
    }
    if (down && left && !right) {
      return 270;
    }
    // Single direction (default sprite highlights Up at 0 deg)
    if (up && !left && !right) {
      return 0;
    }
    if (right && !up && !down) {
      return 90;
    }
    if (down && !left && !right) {
      return 180;
    }
    if (left && !up && !down) {
      return 270;
    }
    return 0;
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
      this.setAbxyState(false, false, false, false);
      return;
    }
    const active: TouchObject[] = this.getRemainingActiveTouches(event);
    if (active.length === 0) {
      this.setAbxyState(false, false, false, false);
      return;
    }

    const size: number = this.getAbxySize();
    const btnSize: number = this.getAbxyButtonSize();
    const half: number = size / 2;
    const halfBtn: number = btnSize / 2;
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
  // Single Multi-Touch Buttons (L, R, ZL, ZR, Select, Start, Home), Swap & Blow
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

  private handleSingleButtonTouch(button: number, event: TouchEvent): void {
    if (!this.interactive) {
      this.applySingleButton(button, false);
      return;
    }
    const activeCount: number = this.getRemainingActiveTouches(event).length;
    this.applySingleButton(button, activeCount > 0);
  }

  private handleSwapTouch(event: TouchEvent): void {
    if (!this.interactive) {
      this.btnSwapPressed = false;
      return;
    }
    const activeCount: number = this.getRemainingActiveTouches(event).length;
    const nowPressed: boolean = activeCount > 0;
    if (nowPressed && !this.btnSwapPressed) {
      triggerLightHaptic(this.hapticEnabled);
      this.onSwapScreen();
    }
    this.btnSwapPressed = nowPressed;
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
      this.applyBlowState(false);
      return;
    }
    const activeCount: number = this.getRemainingActiveTouches(event).length;
    this.applyBlowState(activeCount > 0);
  }

  // --------------------------------------------------------------------------
  // Authentic Android Drawable Builders
  // --------------------------------------------------------------------------
  @Builder
  private shoulderSpriteBuilder(
    normalImg: Resource,
    pressedImg: Resource,
    button: number,
    pressed: boolean,
    compact: boolean
  ) {
    Stack({ alignContent: Alignment.Center }) {
      Image(pressed ? pressedImg : normalImg)
        .width(compact ? 48 : 60)
        .height(compact ? 30 : 34)
        .objectFit(ImageFit.Contain)
        .focusable(false)
    }
    .width(compact ? 52 : 64)
    .height(compact ? 34 : 38)
    .hitTestBehavior(HitTestMode.Block)
    .focusable(false)
    .onTouch((event: TouchEvent) => {
      this.handleSingleButtonTouch(button, event);
    })
  }

  @Builder
  private circlePadBuilder() {
    Stack({ alignContent: Alignment.Center }) {
      Image($r('app.media.stick_main_range'))
        .width(this.getCirclePadSize())
        .height(this.getCirclePadSize())
        .objectFit(ImageFit.Contain)
        .focusable(false)

      Image(this.stickActive
        ? $r('app.media.stick_main_pressed')
        : $r('app.media.stick_main'))
        .width(this.getCirclePadKnobSize())
        .height(this.getCirclePadKnobSize())
        .objectFit(ImageFit.Contain)
        .translate({ x: this.stickOffsetX, y: this.stickOffsetY })
        .focusable(false)
    }
    .width(this.getCirclePadSize())
    .height(this.getCirclePadSize())
    .hitTestBehavior(HitTestMode.Block)
    .focusable(false)
    .onTouch((event: TouchEvent) => {
      this.handleCirclePadTouch(event);
    })
  }

  @Builder
  private dpadBuilder() {
    Stack({ alignContent: Alignment.Center }) {
      Image(this.getDpadDrawable())
        .width(this.getDpadSize())
        .height(this.getDpadSize())
        .objectFit(ImageFit.Contain)
        .rotate({ angle: this.getDpadRotateAngle() })
        .focusable(false)
    }
    .width(this.getDpadSize())
    .height(this.getDpadSize())
    .hitTestBehavior(HitTestMode.Block)
    .focusable(false)
    .onTouch((event: TouchEvent) => {
      this.handleDpadTouch(event);
    })
  }

  @Builder
  private faceSpriteBuilder(normalImg: Resource, pressedImg: Resource, pressed: boolean) {
    Image(pressed ? pressedImg : normalImg)
      .width(this.getAbxyButtonSize())
      .height(this.getAbxyButtonSize())
      .objectFit(ImageFit.Contain)
      .scale({ x: pressed ? 0.94 : 1.0, y: pressed ? 0.94 : 1.0 })
      .focusable(false)
  }

  @Builder
  private abxyDiamondBuilder() {
    Stack() {
      // Top: X
      Column() {
        this.faceSpriteBuilder(
          $r('app.media.button_x'),
          $r('app.media.button_x_pressed'),
          this.btnXPressed
        )
      }
      .position({ x: (this.getAbxySize() - this.getAbxyButtonSize()) / 2, y: 0 })
      .focusable(false)

      // Bottom: B
      Column() {
        this.faceSpriteBuilder(
          $r('app.media.button_b'),
          $r('app.media.button_b_pressed'),
          this.btnBPressed
        )
      }
      .position({
        x: (this.getAbxySize() - this.getAbxyButtonSize()) / 2,
        y: this.getAbxySize() - this.getAbxyButtonSize(),
      })
      .focusable(false)

      // Left: Y
      Column() {
        this.faceSpriteBuilder(
          $r('app.media.button_y'),
          $r('app.media.button_y_pressed'),
          this.btnYPressed
        )
      }
      .position({ x: 0, y: (this.getAbxySize() - this.getAbxyButtonSize()) / 2 })
      .focusable(false)

      // Right: A
      Column() {
        this.faceSpriteBuilder(
          $r('app.media.button_a'),
          $r('app.media.button_a_pressed'),
          this.btnAPressed
        )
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
    .onTouch((event: TouchEvent) => {
      this.handleAbxyTouch(event);
    })
  }

  @Builder
  private utilityCircleButtonBuilder(
    normalImg: Resource,
    pressedImg: Resource,
    button: number,
    pressed: boolean
  ) {
    Stack({ alignContent: Alignment.Center }) {
      Image(pressed ? pressedImg : normalImg)
        .width(this.getUtilityCircleSize())
        .height(this.getUtilityCircleSize())
        .objectFit(ImageFit.Contain)
        .scale({ x: pressed ? 0.94 : 1.0, y: pressed ? 0.94 : 1.0 })
        .focusable(false)
    }
    .width(this.getUtilityCircleSize() + 4)
    .height(this.getUtilityCircleSize() + 4)
    .hitTestBehavior(HitTestMode.Block)
    .focusable(false)
    .onTouch((event: TouchEvent) => {
      this.handleSingleButtonTouch(button, event);
    })
  }

  @Builder
  private blowCircleButtonBuilder() {
    Stack({ alignContent: Alignment.Center }) {
      Image(this.isBlowing
        ? $r('app.media.button_blow_pressed')
        : $r('app.media.button_blow'))
        .width(this.getUtilityCircleSize())
        .height(this.getUtilityCircleSize())
        .objectFit(ImageFit.Contain)
        .scale({ x: this.isBlowing ? 0.94 : 1.0, y: this.isBlowing ? 0.94 : 1.0 })
        .focusable(false)
    }
    .width(this.getUtilityCircleSize() + 4)
    .height(this.getUtilityCircleSize() + 4)
    .accessibilityText('模拟吹气')
    .hitTestBehavior(HitTestMode.Block)
    .focusable(false)
    .onTouch((event: TouchEvent) => {
      this.handleBlowTouch(event);
    })
  }

  @Builder
  private swapCircleButtonBuilder() {
    Stack({ alignContent: Alignment.Center }) {
      Image(this.btnSwapPressed
        ? $r('app.media.button_swap_pressed')
        : $r('app.media.button_swap'))
        .width(this.getUtilityCircleSize())
        .height(this.getUtilityCircleSize())
        .objectFit(ImageFit.Contain)
        .scale({ x: this.btnSwapPressed ? 0.94 : 1.0, y: this.btnSwapPressed ? 0.94 : 1.0 })
        .focusable(false)
    }
    .width(this.getUtilityCircleSize() + 4)
    .height(this.getUtilityCircleSize() + 4)
    .accessibilityText('交换主副屏幕')
    .hitTestBehavior(HitTestMode.Block)
    .focusable(false)
    .onTouch((event: TouchEvent) => {
      this.handleSwapTouch(event);
    })
  }

  @Builder
  private systemRowBuilder() {
    Row({ space: 10 }) {
      this.utilityCircleButtonBuilder(
        $r('app.media.button_select'),
        $r('app.media.button_select_pressed'),
        Button3DSValue.SELECT,
        this.btnSelectPressed
      )
      this.utilityCircleButtonBuilder(
        $r('app.media.button_home'),
        $r('app.media.button_home_pressed'),
        Button3DSValue.HOME,
        this.btnHomePressed
      )
      this.blowCircleButtonBuilder()
      this.swapCircleButtonBuilder()
      this.utilityCircleButtonBuilder(
        $r('app.media.button_start'),
        $r('app.media.button_start_pressed'),
        Button3DSValue.START,
        this.btnStartPressed
      )
    }
    .hitTestBehavior(HitTestMode.Transparent)
    .focusable(false)
  }

  @Builder
  private portraitLayoutBuilder() {
    Column({ space: 8 }) {
      // Transparent upper area keeps both 3DS screens completely unobstructed & touchable
      Blank()
        .hitTestBehavior(HitTestMode.Transparent)
        .focusable(false)

      // Shoulder row (L / ZL on left, ZR / R on right)
      Row() {
        Row({ space: 6 }) {
          this.shoulderSpriteBuilder(
            $r('app.media.button_l'),
            $r('app.media.button_l_pressed'),
            Button3DSValue.L,
            this.btnLPressed,
            false
          )
          this.shoulderSpriteBuilder(
            $r('app.media.button_zl'),
            $r('app.media.button_zl_pressed'),
            Button3DSValue.ZL,
            this.btnZLPressed,
            true
          )
        }
        .hitTestBehavior(HitTestMode.Transparent)
        .focusable(false)

        Blank()
          .hitTestBehavior(HitTestMode.Transparent)
          .focusable(false)

        Row({ space: 6 }) {
          this.shoulderSpriteBuilder(
            $r('app.media.button_zr'),
            $r('app.media.button_zr_pressed'),
            Button3DSValue.ZR,
            this.btnZRPressed,
            true
          )
          this.shoulderSpriteBuilder(
            $r('app.media.button_r'),
            $r('app.media.button_r_pressed'),
            Button3DSValue.R,
            this.btnRPressed,
            false
          )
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

      // Bottom utility row: Select / Home / Blow / Swap / Start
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
      // Top shoulders (offset below top-left FPS text and top-right Drawer trigger)
      Row() {
        Row({ space: 6 }) {
          this.shoulderSpriteBuilder(
            $r('app.media.button_l'),
            $r('app.media.button_l_pressed'),
            Button3DSValue.L,
            this.btnLPressed,
            false
          )
          this.shoulderSpriteBuilder(
            $r('app.media.button_zl'),
            $r('app.media.button_zl_pressed'),
            Button3DSValue.ZL,
            this.btnZLPressed,
            true
          )
        }
        .hitTestBehavior(HitTestMode.Transparent)
        .focusable(false)

        Blank()
          .hitTestBehavior(HitTestMode.Transparent)
          .focusable(false)

        Row({ space: 6 }) {
          this.shoulderSpriteBuilder(
            $r('app.media.button_zr'),
            $r('app.media.button_zr_pressed'),
            Button3DSValue.ZR,
            this.btnZRPressed,
            true
          )
          this.shoulderSpriteBuilder(
            $r('app.media.button_r'),
            $r('app.media.button_r_pressed'),
            Button3DSValue.R,
            this.btnRPressed,
            false
          )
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

      // Bottom edge-hugging controls: Left (Circle Pad + D-Pad), Right (ABXY)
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
      .margin({ top: 4 })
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
