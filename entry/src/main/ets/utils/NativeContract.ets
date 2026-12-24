// Copyright 2026 Azahar for HarmonyOS NEXT Project
// SPDX-License-Identifier: GPL-3.0-or-later

/**
 * ArkTS-safe numeric constant mirrors of `EmulationState` and `LaunchErrorCode`
 * declared as `export const enum` in `entry/src/main/cpp/types/libentry/Index.d.ts`.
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

export function getBackendLabel(backend: number): string {
  return backend === GraphicsBackendValue.GLES ? 'OpenGL ES 3.2' : 'Vulkan';
}

export function getBackendShortLabel(backend: number): string {
  return backend === GraphicsBackendValue.GLES ? 'GLES 3.2' : 'Vulkan';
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
        : '文件已损坏或格式无效，请确认是否为合法未加密的 .3ds / .cci / .cxi / .3dsx 文件。';
    case LaunchErrorCodeValue.UNSUPPORTED_FORMAT:
      return detail.length > 0
        ? `暂不支持该文件格式：${detail}`
        : '暂不支持该文件格式，请导入未加密的 .3ds / .cci / .cxi / .3dsx 文件。';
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
