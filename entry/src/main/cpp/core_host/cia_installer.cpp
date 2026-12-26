// Copyright 2026 Azahar for HarmonyOS NEXT Project
// SPDX-License-Identifier: GPL-3.0-or-later

#include "core_host/cia_installer.h"

#include <cctype>
#include <cstring>
#include <exception>
#include <iterator>
#include <memory>
#include <sys/stat.h>

#include <fmt/format.h>
#include <hilog/log.h>

#include "common/file_derived.h"
#include "common/file_util.h"
#include "common/scope_exit.h"
#include "common/tar_file.h"
#include "core/file_sys/cia_container.h"
#include "core/file_sys/ncch_container.h"
#include "core/file_sys/title_metadata.h"
#include "core/hle/service/am/am.h"
#include "core/hle/service/fs/archive.h"
#include "core/loader/loader.h"
#include "core/loader/smdh.h"
#include "core_host/core_runner.h"
#include "core_host/rom_loader_info.h"

#undef LOG_DOMAIN
#undef LOG_TAG
#define LOG_DOMAIN 0xD001
#define LOG_TAG "AzaharCia"

namespace AzaharOhos {

namespace {

constexpr uint32_t kTidHighApplication = 0x00040000;
constexpr uint32_t kTidHighDemo = 0x00040002;
constexpr uint32_t kTidHighUpdate = 0x0004000E;
constexpr uint32_t kTidHighDlc = 0x0004008C;

CiaTitleType ClassifyTitle(uint64_t tid) {
    switch (static_cast<uint32_t>(tid >> 32)) {
    case kTidHighApplication:
    case kTidHighDemo:
        return CiaTitleType::Application;
    case kTidHighUpdate:
        return CiaTitleType::Update;
    case kTidHighDlc:
        return CiaTitleType::Dlc;
    default:
        return CiaTitleType::Other;
    }
}

std::string BuildCiaFdUri(int fd, const std::string& file_name) {
    std::string safe = SanitizeRomFileName(file_name);
    const auto dot = safe.rfind('.');
    std::string ext = dot == std::string::npos ? "" : safe.substr(dot);
    for (char& c : ext) {
        c = static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
    }
    if (ext != ".cia" && ext != ".zcia" && ext != ".bcia") {
        // fd:// whitelist is extension based; content sniffing decides the real format.
        safe += ".cia";
    }
    return "fd://" + std::to_string(fd) + "/" + safe;
}

bool LoadSingleCia(std::unique_ptr<FileUtil::IOFileBase> file, CiaTitleInfo& out,
                   bool& out_compressed) {
    if (!file || !file->IsGood()) {
        return false;
    }
    out_compressed = FileUtil::Z3DSReadIOFile::GetUnderlyingFileMagic(file.get()) != std::nullopt;
    if (out_compressed) {
        file = std::make_unique<FileUtil::Z3DSReadIOFile>(std::move(file));
    }

    FileSys::CIAContainer container;
    if (container.Load(file.get()) != Loader::ResultStatus::Success) {
        return false;
    }
    const FileSys::TitleMetadata& tmd = container.GetTitleMetadata();
    out.title_id = tmd.GetTitleID();
    out.type = ClassifyTitle(out.title_id);
    out.version = tmd.GetTitleVersion();
    out.content_size = tmd.GetCombinedContentSize(container.GetHeader());
    out.encrypted = tmd.HasEncryptedContent(container.GetHeader());
    if (!out.encrypted && (out.title_id & Service::AM::TWL_TITLE_ID_FLAG) == 0) {
        for (std::size_t i = 0; i < tmd.GetContentCount(); ++i) {
            const u64 offset = container.GetContentOffset(i);
            NCCH_Header ncch{};
            const auto read = file->ReadAtBytes(&ncch, sizeof(ncch), offset);
            if (read != sizeof(ncch) || ncch.magic != FileUtil::MakeMagic('N', 'C', 'C', 'H')) {
                return false;
            }
            if (!ncch.no_crypto) {
                out.encrypted = true;
                break;
            }
        }
    }

    const auto& smdh = container.GetSMDH();
    if (smdh) {
        std::vector<uint8_t> raw(sizeof(Loader::SMDH));
        std::memcpy(raw.data(), smdh.get(), sizeof(Loader::SMDH));
        RomMetadata tmp{};
        if (FillMetadataFromSmdhBytes(raw, tmp)) {
            out.title = std::move(tmp.title);
            out.publisher = std::move(tmp.publisher);
            out.regions = std::move(tmp.regions);
            out.icon_rgba = std::move(tmp.icon_rgba);
        }
    }
    return true;
}

CiaInspectResult InspectUri(const std::string& uri) {
    CiaInspectResult res{};
    bool is_compressed = false;
    bool is_bundle = false;
    const Service::AM::InstallStatus check =
        Service::AM::CheckCIAToInstall(uri, is_compressed, is_bundle);
    // Upstream CheckCIAToInstall returns ErrorCannotCheckBundle for valid .bcia tar bundles
    // (deferring per-entry checks to the sub-file loop below).
    if (check != Service::AM::InstallStatus::Success &&
        !(is_bundle && check == Service::AM::InstallStatus::ErrorCannotCheckBundle)) {
        res.code = static_cast<CiaInstallCode>(check);
        return res;
    }
    res.is_compressed = is_compressed;
    res.is_bundle = is_bundle;

    if (is_bundle) {
        auto tar = FileUtil::TarArchive::OpenTarArchive(uri);
        if (!tar) {
            res.code = CiaInstallCode::ErrorCannotCheckBundle;
            return res;
        }
        for (const auto& f : tar->GetFileList()) {
            if (!f.name.ends_with(".cia") && !f.name.ends_with(".zcia")) {
                continue;
            }
            CiaTitleInfo info{};
            bool sub_compressed = false;
            if (!LoadSingleCia(tar->OpenSubFile(f), info, sub_compressed)) {
                res.code = CiaInstallCode::ErrorInvalid;
                return res;
            }
            res.titles.push_back(std::move(info));
        }
    } else {
        CiaTitleInfo info{};
        bool compressed = false;
        if (!LoadSingleCia(std::make_unique<FileUtil::IOFile>(uri, "rb"), info, compressed)) {
            res.code = CiaInstallCode::ErrorInvalid;
            return res;
        }
        res.titles.push_back(std::move(info));
    }

    if (res.titles.empty()) {
        res.code = CiaInstallCode::ErrorInvalid;
        return res;
    }
    for (const auto& t : res.titles) {
        res.total_content_size += t.content_size;
        if (t.encrypted) {
            res.code = CiaInstallCode::ErrorEncrypted;
            return res;
        }
    }
    res.ok = true;
    res.code = CiaInstallCode::Success;
    return res;
}

bool ValidateFd(int fd) {
    if (fd < 0) {
        return false;
    }
    struct stat st{};
    return ::fstat(fd, &st) == 0 && !S_ISDIR(st.st_mode) && st.st_size > 0;
}

std::string DescribeCode(CiaInstallCode code) {
    switch (code) {
    case CiaInstallCode::Success:
        return "";
    case CiaInstallCode::ErrorFailedToOpenFile:
        return "无法打开 CIA 文件";
    case CiaInstallCode::ErrorFileNotFound:
        return "CIA 文件不存在或授权已失效";
    case CiaInstallCode::ErrorAborted:
        return "安装被中止（写入失败，可能是存储空间不足）";
    case CiaInstallCode::ErrorInvalid:
        return "不是有效的 CIA 安装包，文件可能已损坏";
    case CiaInstallCode::ErrorEncrypted:
        return "该 CIA 已加密，请使用合法解密后的 CIA 文件";
    case CiaInstallCode::ErrorCannotCheckBundle:
        return "无法解析 CIA 合集包";
    case CiaInstallCode::ErrorBusy:
        return "游戏运行中或已有安装任务，请稍后再试";
    case CiaInstallCode::ErrorInternal:
    default:
        return "安装时发生内部错误";
    }
}

} // namespace

std::string FormatTitleId(uint64_t title_id) {
    return fmt::format("{:016X}", title_id);
}

bool ParseTitleId(const std::string& text, uint64_t& out) {
    if (text.empty() || text.size() > 16) {
        return false;
    }
    try {
        std::size_t idx = 0;
        out = std::stoull(text, &idx, 16);
        return idx == text.size();
    } catch (...) {
        return false;
    }
}

CiaInspectResult InspectCiaFd(int fd, const std::string& file_name) {
    CiaInspectResult res{};
    if (!ValidateFd(fd)) {
        res.code = CiaInstallCode::ErrorFailedToOpenFile;
        res.message = DescribeCode(res.code);
        return res;
    }
    try {
        res = InspectUri(BuildCiaFdUri(fd, file_name));
    } catch (const std::exception& ex) {
        OH_LOG_Print(LOG_APP, LOG_ERROR, LOG_DOMAIN, LOG_TAG, "InspectCia exception: %{public}s",
                     ex.what());
        res = {};
        res.code = CiaInstallCode::ErrorInvalid;
    } catch (...) {
        res = {};
        res.code = CiaInstallCode::ErrorInternal;
    }
    res.message = DescribeCode(res.code);
    return res;
}

CiaInstallResult InstallCiaFd(int fd, const std::string& file_name, const CiaProgressFn& progress) {
    CiaInstallResult out{};
    if (!ValidateFd(fd)) {
        out.code = CiaInstallCode::ErrorFailedToOpenFile;
        out.message = DescribeCode(out.code);
        return out;
    }

    auto& runner = CoreRunner::GetInstance();
    if (!runner.TryBeginExclusiveTask()) {
        out.code = CiaInstallCode::ErrorBusy;
        out.message = DescribeCode(out.code);
        return out;
    }
    SCOPE_EXIT({ runner.EndExclusiveTask(); });

    try {
        const std::string uri = BuildCiaFdUri(fd, file_name);
        const CiaInspectResult inspected = InspectUri(uri);
        out.titles = inspected.titles;
        if (!inspected.ok) {
            out.code = inspected.code;
            out.message = DescribeCode(out.code);
            return out;
        }

        uint32_t sub_index = 0;
        std::size_t last_done = 0;
        const Service::AM::InstallStatus status = Service::AM::InstallCIA(
            uri, [&](std::size_t done, std::size_t total) {
                if (done < last_done) {
                    ++sub_index;
                }
                last_done = done;
                if (progress) {
                    progress(static_cast<uint64_t>(done), static_cast<uint64_t>(total), sub_index);
                }
            });
        out.code = static_cast<CiaInstallCode>(status);
        if (status != Service::AM::InstallStatus::Success) {
            out.message = DescribeCode(out.code);
            OH_LOG_Print(LOG_APP, LOG_WARN, LOG_DOMAIN, LOG_TAG,
                         "InstallCIA failed: status=%{public}d", static_cast<int>(status));
            return out;
        }

        for (const auto& t : inspected.titles) {
            if (t.type != CiaTitleType::Application) {
                continue;
            }
            CiaInstalledApp app{};
            app.title_id = t.title_id;
            app.content_path = GetInstalledAppContentPath(t.title_id);
            out.installed_apps.push_back(std::move(app));
        }
        out.ok = true;
        OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG,
                     "CIA installed: titles=%{public}zu apps=%{public}zu", out.titles.size(),
                     out.installed_apps.size());
    } catch (const std::exception& ex) {
        OH_LOG_Print(LOG_APP, LOG_ERROR, LOG_DOMAIN, LOG_TAG, "InstallCia exception: %{public}s",
                     ex.what());
        out.ok = false;
        out.code = CiaInstallCode::ErrorInternal;
        out.message = DescribeCode(out.code);
    } catch (...) {
        out.ok = false;
        out.code = CiaInstallCode::ErrorInternal;
        out.message = DescribeCode(out.code);
    }
    return out;
}

std::string GetInstalledAppContentPath(uint64_t title_id) {
    try {
        const auto media = Service::AM::GetTitleMediaType(title_id);
        const std::string path = Service::AM::GetTitleContentPath(media, title_id, 0);
        if (!path.empty() && FileUtil::Exists(path)) {
            return path;
        }
    } catch (...) {
    }
    return "";
}

bool UninstallTitle(uint64_t title_id) {
    auto& runner = CoreRunner::GetInstance();
    if (!runner.TryBeginExclusiveTask()) {
        return false;
    }
    SCOPE_EXIT({ runner.EndExclusiveTask(); });

    std::vector<uint64_t> related = {title_id};
    if (static_cast<uint32_t>(title_id >> 32) == kTidHighApplication) {
        const uint64_t low = title_id & 0xFFFFFFFFULL;
        related.push_back((static_cast<uint64_t>(kTidHighUpdate) << 32) | low);
        related.push_back((static_cast<uint64_t>(kTidHighDlc) << 32) | low);
    }
    bool base_ok = false;
    for (std::size_t i = 0; i < related.size(); ++i) {
        const uint64_t tid = related[i];
        const auto media = Service::AM::GetTitleMediaType(tid);
        const std::string content_dir = Service::AM::GetTitlePath(media, tid) + "content/";
        if (!FileUtil::Exists(content_dir)) {
            if (i == 0) {
                base_ok = true;
            }
            continue;
        }
        const Result res = Service::AM::UninstallProgram(media, tid);
        if (i == 0) {
            base_ok = res.IsSuccess();
        }
        OH_LOG_Print(LOG_APP, LOG_INFO, LOG_DOMAIN, LOG_TAG,
                     "UninstallProgram %{public}s -> %{public}s", FormatTitleId(tid).c_str(),
                     res.IsSuccess() ? "ok" : "failed");
    }
    return base_ok;
}

} // namespace AzaharOhos
