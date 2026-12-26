// Copyright 2026 Azahar for HarmonyOS NEXT Project
// SPDX-License-Identifier: GPL-3.0-or-later

#pragma once

#include <cstdint>
#include <functional>
#include <string>
#include <vector>

namespace AzaharOhos {

/// Mirrors Service::AM::InstallStatus (0~6) plus OHOS host-side codes.
enum class CiaInstallCode : int32_t {
    Success = 0,
    ErrorFailedToOpenFile = 1,
    ErrorFileNotFound = 2,
    ErrorAborted = 3,
    ErrorInvalid = 4,
    ErrorEncrypted = 5,
    ErrorCannotCheckBundle = 6,
    ErrorBusy = 7,
    ErrorInternal = 8,
};

/// Classification of a title by the high 32 bits of its title ID.
enum class CiaTitleType : int32_t {
    Application = 0, // 00040000
    Update = 1,      // 0004000E
    Dlc = 2,         // 0004008C
    Other = 3,       // system / DSiWare / demos etc.
};

struct CiaTitleInfo {
    uint64_t title_id{0};
    CiaTitleType type{CiaTitleType::Other};
    uint16_t version{0};
    uint64_t content_size{0};
    bool encrypted{false};
    std::string title;
    std::string publisher;
    std::string regions;
    std::vector<uint8_t> icon_rgba; // 48x48 RGBA_8888, empty if absent
};

struct CiaInspectResult {
    bool ok{false};
    CiaInstallCode code{CiaInstallCode::Success};
    std::string message;
    bool is_compressed{false};
    bool is_bundle{false};
    uint64_t total_content_size{0};
    std::vector<CiaTitleInfo> titles;
};

struct CiaInstalledApp {
    uint64_t title_id{0};
    std::string content_path;
};

struct CiaInstallResult {
    bool ok{false};
    CiaInstallCode code{CiaInstallCode::Success};
    std::string message;
    std::vector<CiaTitleInfo> titles;
    std::vector<CiaInstalledApp> installed_apps;
};

/// (bytes_done, bytes_total, sub_file_index) — sub_file_index increments inside .bcia bundles.
using CiaProgressFn = std::function<void(uint64_t, uint64_t, uint32_t)>;

/// Reads CIA / ZCIA / BCIA headers (TMD + SMDH) without installing. `fd` is never closed.
CiaInspectResult InspectCiaFd(int fd, const std::string& file_name);

/// Installs a CIA from `fd` into the emulated SDMC/NAND. Blocking; call on a worker thread.
/// `fd` is never closed. Rejected with ErrorBusy while an emulation session is active.
CiaInstallResult InstallCiaFd(int fd, const std::string& file_name, const CiaProgressFn& progress);

/// Returns the bootable content (.app) path of an installed application, or "" if missing.
std::string GetInstalledAppContentPath(uint64_t title_id);

/// Removes installed content of the application plus its update and DLC titles (save data kept).
/// Returns true if at least the base application content was removed or was already absent.
bool UninstallTitle(uint64_t title_id);

std::string FormatTitleId(uint64_t title_id);
bool ParseTitleId(const std::string& text, uint64_t& out);

} // namespace AzaharOhos
