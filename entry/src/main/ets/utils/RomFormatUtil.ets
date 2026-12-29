// Copyright 2026 Azahar for HarmonyOS NEXT Project
// SPDX-License-Identifier: GPL-3.0-or-later

import { fileUri } from '@kit.CoreFileKit';

const SUPPORTED_EXTENSIONS: string[] = ['.3ds', '.cci', '.zcci', '.cxi', '.zcxi', '.3dsx', '.z3dsx'];
const CIA_EXTENSIONS: string[] = ['.cia', '.zcia', '.bcia'];

export function formatFileSize(bytes: number): string {
  if (!Number.isFinite(bytes) || bytes <= 0) {
    return '0 B';
  }
  const units: string[] = ['B', 'KB', 'MB', 'GB'];
  let value: number = bytes;
  let unitIdx: number = 0;
  while (value >= 1024 && unitIdx < units.length - 1) {
    value /= 1024;
    unitIdx += 1;
  }
  if (unitIdx === 0) {
    return `${Math.round(value)} ${units[unitIdx]}`;
  }
  const decimals: number = value >= 100 ? 0 : (value >= 10 ? 1 : 2);
  return `${value.toFixed(decimals)} ${units[unitIdx]}`;
}

export function formatLastPlayed(timestampMs: number): string {
  if (!Number.isFinite(timestampMs) || timestampMs <= 0) {
    return '尚未游玩';
  }
  const now: number = Date.now();
  const diffMs: number = Math.max(0, now - timestampMs);
  const diffMin: number = Math.floor(diffMs / 60000);
  if (diffMin < 1) {
    return '刚刚游玩';
  }
  if (diffMin < 60) {
    return `${diffMin} 分钟前`;
  }
  const diffHours: number = Math.floor(diffMin / 60);
  if (diffHours < 24) {
    return `${diffHours} 小时前`;
  }
  const diffDays: number = Math.floor(diffHours / 24);
  if (diffDays < 7) {
    return `${diffDays} 天前`;
  }
  const d: Date = new Date(timestampMs);
  const year: number = d.getFullYear();
  const month: string = (d.getMonth() + 1).toString().padStart(2, '0');
  const day: string = d.getDate().toString().padStart(2, '0');
  return `${year}-${month}-${day}`;
}

export function getLowerExtension(fileName: string): string {
  const clean: string = fileName.split('?')[0];
  const dotIdx: number = clean.lastIndexOf('.');
  if (dotIdx < 0 || dotIdx === clean.length - 1) {
    return '';
  }
  return clean.substring(dotIdx).toLowerCase();
}

export function isSupportedRomFileName(fileName: string): boolean {
  const ext: string = getLowerExtension(fileName);
  return SUPPORTED_EXTENSIONS.indexOf(ext) >= 0;
}

export function isCiaFileName(fileName: string): boolean {
  const ext: string = getLowerExtension(fileName);
  return CIA_EXTENSIONS.indexOf(ext) >= 0;
}

export function formatCiaVersion(version: number): string {
  if (!Number.isFinite(version) || version < 0) {
    return '';
  }
  const major: number = (version >> 10) & 0x3F;
  const minor: number = (version >> 4) & 0x3F;
  const micro: number = version & 0xF;
  return `v${major}.${minor}.${micro}`;
}

export function extractFileNameFromUri(uri: string): string {
  try {
    const parsed: fileUri.FileUri = new fileUri.FileUri(uri);
    const name: string = parsed.name;
    if (name.length > 0) {
      return safeDecodeURIComponent(name);
    }
  } catch {
    // Fallback to string parsing for non-standard or raw paths
  }
  const withoutQuery: string = uri.split('?')[0];
  const lastSlash: number = Math.max(withoutQuery.lastIndexOf('/'), withoutQuery.lastIndexOf('\\'));
  const rawName: string = lastSlash >= 0 ? withoutQuery.substring(lastSlash + 1) : withoutQuery;
  return safeDecodeURIComponent(rawName);
}

export function safeDecodeURIComponent(value: string): string {
  try {
    return decodeURIComponent(value);
  } catch {
    return value;
  }
}

export function normalizeFormatBadge(format: string, fileName: string): string {
  const trimmed: string = format.trim().toUpperCase();
  if (trimmed.length > 0 && trimmed !== 'UNKNOWN') {
    return trimmed;
  }
  const ext: string = getLowerExtension(fileName);
  if (ext.length > 1) {
    return ext.substring(1).toUpperCase();
  }
  return 'ROM';
}

export function stripFileExtension(fileName: string): string {
  const dotIdx: number = fileName.lastIndexOf('.');
  if (dotIdx <= 0) {
    return fileName;
  }
  return fileName.substring(0, dotIdx);
}

export function formatRegionsDisplay(rawRegions: string): string {
  const trimmed: string = rawRegions.trim();
  if (trimmed.length === 0) {
    return '';
  }
  const tokens: string[] = trimmed.split(/\s*[\/|,]\s*/);
  const translated: string[] = [];
  for (let i: number = 0; i < tokens.length; i++) {
    const tok: string = tokens[i].trim();
    if (tok.length === 0) {
      continue;
    }
    const lower: string = tok.toLowerCase();
    if (lower === 'japan') {
      translated.push('日本');
    } else if (lower === 'north america') {
      translated.push('北美');
    } else if (lower === 'europe') {
      translated.push('欧洲');
    } else if (lower === 'australia') {
      translated.push('澳大利亚');
    } else if (lower === 'china') {
      translated.push('中国大陆');
    } else if (lower === 'korea') {
      translated.push('韩国');
    } else if (lower === 'taiwan') {
      translated.push('中国台湾');
    } else if (lower === 'region free') {
      translated.push('不限区域');
    } else {
      translated.push(tok);
    }
  }
  return translated.join('、');
}

/**
 * Deterministic 32-bit FNV-1a hash formatted as fixed 8-char hex string.
 * Safe for use as Preferences entry IDs and PNG icon cache file names.
 */
export function hashStringId(input: string): string {
  let hash: number = 0x811c9dc5;
  for (let i: number = 0; i < input.length; i++) {
    hash ^= input.charCodeAt(i);
    hash = Math.imul(hash, 0x01000193) >>> 0;
  }
  return hash.toString(16).padStart(8, '0');
}
