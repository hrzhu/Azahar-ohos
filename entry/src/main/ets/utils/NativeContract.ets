// Copyright 2026 Azahar for HarmonyOS NEXT Project
// SPDX-License-Identifier: GPL-3.0-or-later

/**
 * ArkTS-safe numeric constant mirrors of `export const enum` declarations in
 * `entry/src/main/cpp/types/libentry/Index.d.ts`.
 * Avoids strict-mode ArkTS compile issues without altering C++ ABI/contracts.
 */
export class EmulationStateValue {
  static readonly IDLE: number = 0;
  static readonly RUNNING: number = 1;
  static readonly PAUSED: number = 2;
  static readonly STOPPING: number = 3;
}

export class GraphicsBackendValue {
  static readonly GLES: number = 1;
  static readonly VULKAN: number = 2;
}

export class ResolutionFactorValue {
  static readonly NATIVE_1X: number = 1;
  static readonly HD_2X: number = 2;
}

export class LaunchErrorCodeValue {
  static readonly SUCCESS: number = 0;
  static readonly INVALID_ARGUMENT: number = 1;
  static readonly INVALID_FD: number = 2;
  static readonly FILE_NOT_FOUND: number = 3;
  static readonly SURFACE_NOT_READY: number = 4;
  static readonly ENCRYPTED_ROM: number = 5;
  static readonly CORRUPTED_OR_INVALID_FORMAT: number = 6;
  static readonly UNSUPPORTED_FORMAT: number = 7;
  static readonly GRAPHICS_INIT_FAILED: number = 8;
  static readonly BUSY_OR_INVALID_STATE: number = 9;
  static readonly INTERNAL_ERROR: number = 10;
}

export class Button3DSValue {
  static readonly A: number = 0;
  static readonly B: number = 1;
  static readonly X: number = 2;
  static readonly Y: number = 3;
  static readonly UP: number = 4;
  static readonly DOWN: number = 5;
  static readonly LEFT: number = 6;
  static readonly RIGHT: number = 7;
  static readonly L: number = 8;
  static readonly R: number = 9;
  static readonly ZL: number = 10;
  static readonly ZR: number = 11;
  static readonly START: number = 12;
  static readonly SELECT: number = 13;
  static readonly HOME: number = 14;
}

export class Analog3DSValue {
  static readonly CIRCLE_PAD: number = 0;
  static readonly C_STICK: number = 1;
}

export class ScreenLayoutModeValue {
  static readonly AUTO: number = 0;
  static readonly PORTRAIT_STACKED: number = 1;
  static readonly LANDSCAPE_SIDE_BY_SIDE: number = 2;
  static readonly LANDSCAPE_SINGLE_SCREEN: number = 3;
}

export class GamepadKeyCodeValue {
  static readonly DPAD_UP: number = 2012;
  static readonly DPAD_DOWN: number = 2013;
  static readonly DPAD_LEFT: number = 2014;
  static readonly DPAD_RIGHT: number = 2015;
  static readonly BUTTON_A: number = 2301;
  static readonly BUTTON_B: number = 2302;
  static readonly BUTTON_C: number = 2303;
  static readonly BUTTON_X: number = 2304;
  static readonly BUTTON_Y: number = 2305;
  static readonly BUTTON_Z: number = 2306;
  static readonly BUTTON_L1: number = 2307;
  static readonly BUTTON_R1: number = 2308;
  static readonly BUTTON_L2: number = 2309;
  static readonly BUTTON_R2: number = 2310;
  static readonly BUTTON_SELECT: number = 2311;
  static readonly BUTTON_START: number = 2312;
  static readonly BUTTON_MODE: number = 2313;
  static readonly BUTTON_THUMBL: number = 2314;
  static readonly BUTTON_THUMBR: number = 2315;
}

export class SaveStateErrorCodeValue {
  static readonly SUCCESS: number = 0;
  static readonly INVALID_SLOT: number = 1;
  static readonly NOT_RUNNING: number = 2;
  static readonly SLOT_NOT_FOUND: number = 3;
  static readonly BUILD_MISMATCH: number = 4;
  static readonly ASYNC_PENDING_TIMEOUT: number = 5;
  static readonly BUSY: number = 6;
  static readonly IO_ERROR: number = 7;
  static readonly INTERNAL_ERROR: number = 8;
}

export class SaveStateSlotRange {
  static readonly MIN: number = 1;
  static readonly MAX: number = 2;
}

export class CiaInstallCodeValue {
  static readonly SUCCESS: number = 0;
  static readonly ERROR_FAILED_TO_OPEN_FILE: number = 1;
  static readonly ERROR_FILE_NOT_FOUND: number = 2;
  static readonly ERROR_ABORTED: number = 3;
  static readonly ERROR_INVALID: number = 4;
  static readonly ERROR_ENCRYPTED: number = 5;
  static readonly ERROR_CANNOT_CHECK_BUNDLE: number = 6;
  static readonly ERROR_BUSY: number = 7;
  static readonly ERROR_INTERNAL: number = 8;
}

export class CiaTitleTypeValue {
  static readonly APPLICATION: number = 0;
  static readonly UPDATE: number = 1;
  static readonly DLC: number = 2;
  static readonly OTHER: number = 3;
}

export function getCiaTitleTypeLabel(titleType: number): string {
  switch (titleType) {
    case CiaTitleTypeValue.APPLICATION:
      return '游戏本体';
    case CiaTitleTypeValue.UPDATE:
      return '更新补丁';
    case CiaTitleTypeValue.DLC:
      return '扩展内容 (DLC)';
    default:
      return '系统 / 附加内容';
  }
}

export function getCiaInstallErrorMessage(code: number, rawMessage?: string): string {
  const detail: string = rawMessage !== undefined ? rawMessage.trim() : '';
  switch (code) {
    case CiaInstallCodeValue.SUCCESS:
      return detail.length > 0 ? detail : '安装成功';
    case CiaInstallCodeValue.ERROR_FAILED_TO_OPEN_FILE:
      return detail.length > 0 ? detail : '无法打开 CIA 文件，请检查文件是否仍存在。';
    case CiaInstallCodeValue.ERROR_FILE_NOT_FOUND:
      return detail.length > 0 ? detail : 'CIA 文件不存在或访问授权已失效。';
    case CiaInstallCodeValue.ERROR_ABORTED:
      return detail.length > 0 ? detail : '安装被中止（写入失败，请检查设备剩余存储空间）。';
    case CiaInstallCodeValue.ERROR_INVALID:
      return detail.length > 0 ? detail : '不是有效的 CIA 安装包，文件可能已损坏。';
    case CiaInstallCodeValue.ERROR_ENCRYPTED:
      return '该 CIA 安装包已加密，请使用合法解密后的 .cia 文件。';
    case CiaInstallCodeValue.ERROR_CANNOT_CHECK_BUNDLE:
      return detail.length > 0 ? detail : '无法解析该 CIA 合集包。';
    case CiaInstallCodeValue.ERROR_BUSY:
      return '当前正在运行游戏或已有安装任务，请稍后再试。';
    default:
      return detail.length > 0 ? detail : '安装 CIA 时发生内部错误，请重试。';
  }
}

export function getBackendLabel(backend: number): string {
  return backend === GraphicsBackendValue.GLES ? 'OpenGL ES 3.2' : 'Vulkan';
}

export function getBackendShortLabel(backend: number): string {
  return backend === GraphicsBackendValue.GLES ? 'GLES 3.2' : 'Vulkan';
}

export function getResolutionFactorLabel(factor: number): string {
  return factor === ResolutionFactorValue.HD_2X ? '2x 高清' : '1x 原生（推荐）';
}

/**
 * Async shader compilation only takes effect on Vulkan. The C++ core forces it off on OpenGL ES
 * (upstream GL renderer does not consume the setting; no shared-context compile path is enabled).
 * Upstream RasterizerVulkan latches the value at init, so changes apply on the next start/restart.
 */
export const ASYNC_SHADER_REQUIRES_RESTART: boolean = true;

export function isAsyncShaderEffective(backend: number): boolean {
  return backend === GraphicsBackendValue.VULKAN;
}

export function getLayoutModeLabel(mode: number): string {
  switch (mode) {
    case ScreenLayoutModeValue.PORTRAIT_STACKED:
      return '竖屏上下排列';
    case ScreenLayoutModeValue.LANDSCAPE_SIDE_BY_SIDE:
      return '横屏左右并排';
    case ScreenLayoutModeValue.LANDSCAPE_SINGLE_SCREEN:
      return '横屏单屏聚焦';
    default:
      return '自动适配';
  }
}

export const ALL_3DS_BUTTONS: number[] = [
  Button3DSValue.A,
  Button3DSValue.B,
  Button3DSValue.X,
  Button3DSValue.Y,
  Button3DSValue.UP,
  Button3DSValue.DOWN,
  Button3DSValue.LEFT,
  Button3DSValue.RIGHT,
  Button3DSValue.L,
  Button3DSValue.R,
  Button3DSValue.ZL,
  Button3DSValue.ZR,
  Button3DSValue.START,
  Button3DSValue.SELECT,
  Button3DSValue.HOME,
];

export const COMMON_GAMEPAD_KEY_CODES: number[] = [
  GamepadKeyCodeValue.BUTTON_A,
  GamepadKeyCodeValue.BUTTON_B,
  GamepadKeyCodeValue.BUTTON_X,
  GamepadKeyCodeValue.BUTTON_Y,
  GamepadKeyCodeValue.BUTTON_Z,
  GamepadKeyCodeValue.DPAD_UP,
  GamepadKeyCodeValue.DPAD_DOWN,
  GamepadKeyCodeValue.DPAD_LEFT,
  GamepadKeyCodeValue.DPAD_RIGHT,
  GamepadKeyCodeValue.BUTTON_L1,
  GamepadKeyCodeValue.BUTTON_R1,
  GamepadKeyCodeValue.BUTTON_L2,
  GamepadKeyCodeValue.BUTTON_R2,
  GamepadKeyCodeValue.BUTTON_START,
  GamepadKeyCodeValue.BUTTON_SELECT,
  GamepadKeyCodeValue.BUTTON_MODE,
  GamepadKeyCodeValue.BUTTON_C,
  GamepadKeyCodeValue.BUTTON_THUMBL,
  GamepadKeyCodeValue.BUTTON_THUMBR,
];

export function isGamepadKeyCode(keyCode: number): boolean {
  return (keyCode >= GamepadKeyCodeValue.DPAD_UP && keyCode <= 2016) ||
    (keyCode >= 2300 && keyCode <= 2325);
}

export function getButton3DSLabel(button: number): string {
  switch (button) {
    case Button3DSValue.A:
      return 'A';
    case Button3DSValue.B:
      return 'B';
    case Button3DSValue.X:
      return 'X';
    case Button3DSValue.Y:
      return 'Y';
    case Button3DSValue.UP:
      return '十字键 上';
    case Button3DSValue.DOWN:
      return '十字键 下';
    case Button3DSValue.LEFT:
      return '十字键 左';
    case Button3DSValue.RIGHT:
      return '十字键 右';
    case Button3DSValue.L:
      return 'L 肩键';
    case Button3DSValue.R:
      return 'R 肩键';
    case Button3DSValue.ZL:
      return 'ZL 扳机';
    case Button3DSValue.ZR:
      return 'ZR 扳机';
    case Button3DSValue.START:
      return 'Start';
    case Button3DSValue.SELECT:
      return 'Select';
    case Button3DSValue.HOME:
      return 'Home';
    default:
      return `按键 #${button}`;
  }
}

export function isSwitchProGamepadName(deviceName?: string): boolean {
  if (deviceName === undefined || deviceName.length === 0) {
    return false;
  }
  return deviceName.indexOf('Pro Controller') >= 0;
}

export function getGamepadKeyLabel(
  keyCode: number,
  deviceName?: string,
  switchProFixEnabled: boolean = true
): string {
  if (switchProFixEnabled && isSwitchProGamepadName(deviceName)) {
    switch (keyCode) {
      case GamepadKeyCodeValue.DPAD_UP:
        return '十字键 ↑';
      case GamepadKeyCodeValue.DPAD_DOWN:
        return '十字键 ↓';
      case GamepadKeyCodeValue.DPAD_LEFT:
        return '十字键 ←';
      case GamepadKeyCodeValue.DPAD_RIGHT:
        return '十字键 →';
      case GamepadKeyCodeValue.BUTTON_B:
        return 'A';
      case GamepadKeyCodeValue.BUTTON_A:
        return 'B';
      case GamepadKeyCodeValue.BUTTON_Y:
        return 'X';
      case GamepadKeyCodeValue.BUTTON_C:
        return 'Y';
      case GamepadKeyCodeValue.BUTTON_X:
        return 'L';
      case GamepadKeyCodeValue.BUTTON_MODE:
        return 'R';
      case GamepadKeyCodeValue.BUTTON_L1:
        return 'ZL';
      case GamepadKeyCodeValue.BUTTON_R1:
        return 'ZR';
      case GamepadKeyCodeValue.BUTTON_L2:
        return '- (减号)';
      case GamepadKeyCodeValue.BUTTON_R2:
        return '+ (加号)';
      case GamepadKeyCodeValue.BUTTON_SELECT:
        return 'L3 (左摇杆按下)';
      case GamepadKeyCodeValue.BUTTON_START:
        return 'R3 (右摇杆按下)';
      case GamepadKeyCodeValue.BUTTON_THUMBL:
        return '截图键';
      default:
        return `键码 ${keyCode}`;
    }
  }
  switch (keyCode) {
    case GamepadKeyCodeValue.DPAD_UP:
      return 'D-Pad ↑';
    case GamepadKeyCodeValue.DPAD_DOWN:
      return 'D-Pad ↓';
    case GamepadKeyCodeValue.DPAD_LEFT:
      return 'D-Pad ←';
    case GamepadKeyCodeValue.DPAD_RIGHT:
      return 'D-Pad →';
    case GamepadKeyCodeValue.BUTTON_A:
      return 'A / ✕';
    case GamepadKeyCodeValue.BUTTON_B:
      return 'B / ○';
    case GamepadKeyCodeValue.BUTTON_C:
      return 'C 键';
    case GamepadKeyCodeValue.BUTTON_X:
      return 'X / □';
    case GamepadKeyCodeValue.BUTTON_Y:
      return 'Y / △';
    case GamepadKeyCodeValue.BUTTON_Z:
      return 'Z 键';
    case GamepadKeyCodeValue.BUTTON_L1:
      return 'L1 / LB';
    case GamepadKeyCodeValue.BUTTON_R1:
      return 'R1 / RB';
    case GamepadKeyCodeValue.BUTTON_L2:
      return 'L2 / LT';
    case GamepadKeyCodeValue.BUTTON_R2:
      return 'R2 / RT';
    case GamepadKeyCodeValue.BUTTON_SELECT:
      return 'Select / View';
    case GamepadKeyCodeValue.BUTTON_START:
      return 'Start / Menu';
    case GamepadKeyCodeValue.BUTTON_MODE:
      return 'Home / Mode';
    case GamepadKeyCodeValue.BUTTON_THUMBL:
      return 'L3 (左摇杆按下)';
    case GamepadKeyCodeValue.BUTTON_THUMBR:
      return 'R3 (右摇杆按下)';
    default:
      return `键码 ${keyCode}`;
  }
}

export function getSaveStateErrorMessage(code: number, rawMessage?: string): string {
  const detail: string = rawMessage !== undefined ? rawMessage.trim() : '';
  switch (code) {
    case SaveStateErrorCodeValue.SUCCESS:
      return detail.length > 0 ? detail : '操作成功';
    case SaveStateErrorCodeValue.INVALID_SLOT:
      return '存档槽位无效（仅支持 1 ~ 2 号槽位）';
    case SaveStateErrorCodeValue.NOT_RUNNING:
      return '当前没有进行中的游戏会话，无法存取即时存档';
    case SaveStateErrorCodeValue.SLOT_NOT_FOUND:
      return '该槽位暂无即时存档';
    case SaveStateErrorCodeValue.BUILD_MISMATCH:
      return '该即时存档来自不兼容的核心版本，无法读取';
    case SaveStateErrorCodeValue.ASYNC_PENDING_TIMEOUT:
      return '核心正忙，即时存档超时，请稍后重试';
    case SaveStateErrorCodeValue.BUSY:
      return '已有即时存档任务正在执行，请稍候';
    case SaveStateErrorCodeValue.IO_ERROR:
      return detail.length > 0 ? detail : '读写即时存档文件失败';
    default:
      return detail.length > 0 ? detail : '即时存档操作失败，请重试';
  }
}

export function isUriAccessErrorCode(code: number): boolean {
  return code === LaunchErrorCodeValue.INVALID_FD || code === LaunchErrorCodeValue.FILE_NOT_FOUND;
}

export function getLaunchErrorTitle(code: number): string {
  switch (code) {
    case LaunchErrorCodeValue.ENCRYPTED_ROM:
      return 'ROM 已加密';
    case LaunchErrorCodeValue.CORRUPTED_OR_INVALID_FORMAT:
    case LaunchErrorCodeValue.UNSUPPORTED_FORMAT:
      return '文件无法识别';
    case LaunchErrorCodeValue.INVALID_FD:
    case LaunchErrorCodeValue.FILE_NOT_FOUND:
      return '无法访问原文件';
    case LaunchErrorCodeValue.GRAPHICS_INIT_FAILED:
      return '图形后端初始化失败';
    case LaunchErrorCodeValue.SURFACE_NOT_READY:
      return '渲染画面未就绪';
    case LaunchErrorCodeValue.BUSY_OR_INVALID_STATE:
      return '模拟状态忙';
    default:
      return '启动失败';
  }
}

export function getLaunchErrorMessage(code: number, rawMessage?: string): string {
  const detail: string = rawMessage !== undefined ? rawMessage.trim() : '';
  switch (code) {
    case LaunchErrorCodeValue.ENCRYPTED_ROM:
      return '该 ROM 为加密镜像，请使用已解密的本地备份文件。';
    case LaunchErrorCodeValue.CORRUPTED_OR_INVALID_FORMAT:
      return detail.length > 0
        ? `文件损坏或格式无效：${detail}`
        : '文件已损坏或格式无效，请确认是否为合法未加密的 .3ds / .cci / .zcci / .cxi / .zcxi / .3dsx / .z3dsx 或 .cia 文件。';
    case LaunchErrorCodeValue.UNSUPPORTED_FORMAT:
      return detail.length > 0
        ? `暂不支持直接运行该文件：${detail}`
        : '暂不支持该文件格式，请导入未加密的 .3ds / .cci / .zcci / .cxi / .zcxi / .3dsx / .z3dsx 或 .cia 文件。';
    case LaunchErrorCodeValue.INVALID_FD:
    case LaunchErrorCodeValue.FILE_NOT_FOUND:
      return '无法打开原 ROM 文件，可能已被移动、删除或临时授权已失效。可尝试「重新定位」或「移除记录」。';
    case LaunchErrorCodeValue.GRAPHICS_INIT_FAILED:
      return detail.length > 0
        ? `当前图形后端初始化失败，建议切换至另一后端重试。\n${detail}`
        : '当前图形后端初始化失败，建议切换至另一后端（Vulkan / OpenGL ES 3.2）重试。';
    case LaunchErrorCodeValue.SURFACE_NOT_READY:
      return '渲染画面尚未准备就绪，请稍候重试。';
    case LaunchErrorCodeValue.BUSY_OR_INVALID_STATE:
      return detail.length > 0 ? detail : '当前模拟器处于过渡状态，请稍候再试。';
    case LaunchErrorCodeValue.INVALID_ARGUMENT:
      return detail.length > 0 ? detail : '启动参数无效。';
    default:
      return detail.length > 0 ? detail : '启动模拟时发生内部错误，请重试。';
  }
}
