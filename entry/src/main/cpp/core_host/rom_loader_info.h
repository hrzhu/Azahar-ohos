// Copyright 2026 Azahar for HarmonyOS NEXT Project
// SPDX-License-Identifier: GPL-3.0-or-later

#pragma once

#include <cstdint>
#include <string>
#include <vector>

namespace AzaharOhos {

enum class LaunchErrorCode : int32_t {
    Success = 0,
    InvalidArgument = 1,
    InvalidFd = 2,
    FileNotFound = 3,
    SurfaceNotReady = 4,
    EncryptedRom = 5,
    CorruptedOrInvalidFormat = 6,
    UnsupportedFormat = 7,
    GraphicsInitFailed = 8,
    BusyOrInvalidState = 9,
    InternalError = 10,
};

struct LaunchResult {
    bool ok{false};
    LaunchErrorCode code{LaunchErrorCode::Success};
    std::string message;
};

struct RomMetadata {
    bool ok{false};
    LaunchErrorCode error_code{LaunchErrorCode::Success};
    std::string error_message;
    std::string title;
    std::string publisher;
    std::string product_code;
    std::string program_id{"0000000000000000"};
    std::string format;
    std::string regions;
    uint64_t file_size{0};
    int32_t icon_width{0};
    int32_t icon_height{0};
    std::vector<uint8_t> icon_rgba; // 48x48 RGBA_8888 (9216 bytes) when SMDH icon exists; empty otherwise
};

/// Returns true if filename carries one of the supported ROM extensions
/// (.3ds/.cci/.zcci/.cxi/.zcxi/.3dsx/.z3dsx).
bool IsSupportedRomExtension(const std::string& file_name);

/// Strips directory separators / control chars so a filename is safe inside fd://<fd>/<name>.
std::string SanitizeRomFileName(const std::string& raw_name);

/// Builds an Azahar FileUtil-compatible fd://<fd>/<sanitized_name> URI preserving extension.
std::string BuildFdRomUri(int fd, const std::string& file_name);

/// Fast header & encryption check for both sandbox paths and fd:// URIs. Never throws.
LaunchResult ValidateRomSource(const std::string& source_uri, const std::string& display_name);

/// Parses ROM header metadata & 48x48 RGBA_8888 SMDH icon from a read-only fd without closing fd.
/// Gracefully falls back when SMDH is absent (e.g. minimal .3dsx homebrew) and never throws.
RomMetadata ParseRomMetadataFromFd(int fd, const std::string& file_name);

/// Parses metadata from an app-sandbox absolute path (e.g. installed CIA content `.app`).
RomMetadata ParseRomMetadataFromPath(const std::string& path);

/// Fills title / publisher / regions / 48x48 icon from a raw SMDH buffer. Returns false if invalid.
bool FillMetadataFromSmdhBytes(const std::vector<uint8_t>& smdh_buf, RomMetadata& meta);

} // namespace AzaharOhos
