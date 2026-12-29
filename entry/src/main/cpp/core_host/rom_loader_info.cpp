// Copyright 2026 Azahar for HarmonyOS NEXT Project
// SPDX-License-Identifier: GPL-3.0-or-later

#include "core_host/rom_loader_info.h"

#include <algorithm>
#include <array>
#include <cctype>
#include <cstring>
#include <exception>
#include <map>
#include <sys/stat.h>
#include <unistd.h>

#include <fmt/format.h>
#include <hilog/log.h>

#include "common/file_derived.h"
#include "common/file_util.h"
#include "common/string_util.h"
#include "common/swap.h"
#include "core/file_sys/ncch_container.h"
#include "core/loader/loader.h"
#include "core/loader/smdh.h"

#undef LOG_DOMAIN
#undef LOG_TAG
#define LOG_DOMAIN 0xD001
#define LOG_TAG "AzaharLoader"

namespace AzaharOhos {

namespace {

#pragma pack(push, 1)
struct Raw3dsxHeader {
    uint32_t magic;
    uint16_t header_size;
    uint16_t reloc_hdr_size;
    uint32_t format_ver;
    uint32_t flags;
    uint32_t code_seg_size;
    uint32_t rodata_seg_size;
    uint32_t data_seg_size;
    uint32_t bss_size;
};
#pragma pack(pop)

// New 3DS FCRAM cap (128 MiB): guards against malformed/forged 3DSX/Z3DSX headers causing
// oversized allocations or 32-bit page-alignment overflow in Load3DSXFile.
constexpr uint64_t kMax3dsxProgramImageBytes = 128ULL * 1024ULL * 1024ULL;

bool Validate3dsxHeader(const Raw3dsxHeader& hdr, uint64_t total_size, bool is_compressed,
                        std::string& out_error) {
    const char* ext_label = is_compressed ? ".z3dsx" : ".3dsx";
    if (hdr.magic != FileUtil::MakeMagic('3', 'D', 'S', 'X') || hdr.header_size < 32 ||
        hdr.bss_size > hdr.data_seg_size) {
        out_error = std::string(ext_label) +
                    (is_compressed ? " 压缩数据或 3DSX 头部已损坏" : " 头部结构损坏或字段越界");
        return false;
    }

    auto align_page = [](uint32_t seg_size) -> uint64_t {
        return (static_cast<uint64_t>(seg_size) + 0xFFFULL) & ~0xFFFULL;
    };
    const uint64_t aligned_code = align_page(hdr.code_seg_size);
    const uint64_t aligned_rodata = align_page(hdr.rodata_seg_size);
    const uint64_t aligned_data = align_page(hdr.data_seg_size);
    if (aligned_code > 0xFFFFF000ULL || aligned_rodata > 0xFFFFF000ULL ||
        aligned_data > 0xFFFFF000ULL ||
        aligned_code + aligned_rodata + aligned_data > kMax3dsxProgramImageBytes) {
        out_error = std::string(ext_label) + " 段大小异常（超出 3DS 内存上限），文件可能已损坏";
        return false;
    }

    const uint64_t min_payload =
        static_cast<uint64_t>(hdr.header_size) +
        static_cast<uint64_t>(hdr.code_seg_size) +
        static_cast<uint64_t>(hdr.rodata_seg_size) +
        static_cast<uint64_t>(hdr.data_seg_size - hdr.bss_size);
    if (min_payload > total_size) {
        out_error = std::string(ext_label) +
                    (is_compressed ? " 文件不完整（段大小超出解压后总长度）"
                                   : " 文件不完整（段大小超出文件总长度）");
        return false;
    }
    return true;
}

std::string LowerExtension(const std::string& file_name) {
    const auto dot = file_name.rfind('.');
    if (dot == std::string::npos) {
        return "";
    }
    std::string ext = file_name.substr(dot);
    std::transform(ext.begin(), ext.end(), ext.begin(),
                   [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
    return ext;
}

std::string FilenameStem(const std::string& file_name) {
    const std::string base = SanitizeRomFileName(file_name);
    const auto dot = base.rfind('.');
    if (dot == std::string::npos || dot == 0) {
        return base;
    }
    return base.substr(0, dot);
}

std::string TrimWhitespaceAndLines(const std::string& raw, bool single_line) {
    std::string out;
    out.reserve(raw.size());
    bool prev_space = false;
    for (char ch : raw) {
        if (ch == '\0') {
            break;
        }
        if (ch == ' ' || ch == '\r' || ch == '\n' || ch == '\t' || ch == '\v' || ch == '\f') {
            if (single_line) {
                if (!out.empty() && !prev_space) {
                    out.push_back(' ');
                    prev_space = true;
                }
            } else if (ch == '\n') {
                out.push_back('\n');
                prev_space = false;
            } else if (ch == ' ') {
                out.push_back(' ');
                prev_space = true;
            }
            continue;
        }
        const unsigned char uch = static_cast<unsigned char>(ch);
        if (uch < 0x20) {
            continue;
        }
        out.push_back(ch);
        prev_space = false;
    }
    while (!out.empty() && (out.front() == ' ' || out.front() == '\n')) {
        out.erase(out.begin());
    }
    while (!out.empty() && (out.back() == ' ' || out.back() == '\n')) {
        out.pop_back();
    }
    return out;
}

template <std::size_t N>
std::string ExtractUtf16Field(const std::array<char16_t, N>& field) {
    auto end_it = std::find(field.begin(), field.end(), u'\0');
    if (end_it == field.begin()) {
        return "";
    }
    return TrimWhitespaceAndLines(Common::UTF16ToUTF8(std::u16string(field.begin(), end_it)), true);
}

void ExtractLocalizedSmdhStrings(const Loader::SMDH& smdh, std::string& out_title,
                                 std::string& out_publisher) {
    using Lang = Loader::SMDH::TitleLanguage;
    constexpr std::array<Lang, 6> kPreferredOrder = {
        Lang::SimplifiedChinese,
        Lang::TraditionalChinese,
        Lang::English,
        Lang::Japanese,
        Lang::Korean,
        Lang::French,
    };

    auto try_slot = [&](std::size_t idx) -> bool {
        if (idx >= smdh.titles.size()) {
            return false;
        }
        std::string long_t = ExtractUtf16Field(smdh.titles[idx].long_title);
        std::string short_t = ExtractUtf16Field(smdh.titles[idx].short_title);
        std::string chosen = !long_t.empty() ? long_t : short_t;
        if (chosen.empty()) {
            return false;
        }
        out_title = std::move(chosen);
        out_publisher = ExtractUtf16Field(smdh.titles[idx].publisher);
        return true;
    };

    for (Lang lang : kPreferredOrder) {
        if (try_slot(static_cast<std::size_t>(lang))) {
            return;
        }
    }
    for (std::size_t i = 0; i < smdh.titles.size(); ++i) {
        if (try_slot(i)) {
            return;
        }
    }
}

std::string FormatSmdhRegions(const Loader::SMDH& smdh) {
    using GameRegion = Loader::SMDH::GameRegion;
    static const std::map<GameRegion, const char*> kRegionNames = {
        {GameRegion::Japan, "Japan"},
        {GameRegion::NorthAmerica, "North America"},
        {GameRegion::Europe, "Europe"},
        {GameRegion::Australia, "Australia"},
        {GameRegion::China, "China"},
        {GameRegion::Korea, "Korea"},
        {GameRegion::Taiwan, "Taiwan"},
    };

    const std::vector<GameRegion> regions = smdh.GetRegions();
    if (regions.empty()) {
        return "";
    }
    const bool all_regions = std::all_of(kRegionNames.begin(), kRegionNames.end(),
                                         [&regions](const auto& kv) {
                                             return std::find(regions.begin(), regions.end(),
                                                              kv.first) != regions.end();
                                         });
    if (all_regions) {
        return "Region Free";
    }

    std::string out;
    for (const auto& reg : regions) {
        auto it = kRegionNames.find(reg);
        if (it == kRegionNames.end()) {
            continue;
        }
        if (!out.empty()) {
            out += " / ";
        }
        out += it->second;
    }
    return out;
}

std::vector<uint8_t> DecodeSmdhIconRgba8888(const Loader::SMDH& smdh) {
    const std::vector<u16> rgb565 = smdh.GetIcon(true); // 48x48 linear RGB565
    if (rgb565.size() != 48 * 48) {
        return {};
    }
    std::vector<uint8_t> rgba(48 * 48 * 4);
    for (std::size_t i = 0; i < rgb565.size(); ++i) {
        const uint16_t px = rgb565[i];
        const uint8_t r5 = static_cast<uint8_t>((px >> 11) & 0x1F);
        const uint8_t g6 = static_cast<uint8_t>((px >> 5) & 0x3F);
        const uint8_t b5 = static_cast<uint8_t>(px & 0x1F);

        rgba[i * 4 + 0] = static_cast<uint8_t>((r5 << 3) | (r5 >> 2));
        rgba[i * 4 + 1] = static_cast<uint8_t>((g6 << 2) | (g6 >> 4));
        rgba[i * 4 + 2] = static_cast<uint8_t>((b5 << 3) | (b5 >> 2));
        rgba[i * 4 + 3] = 0xFF;
    }
    return rgba;
}

std::string ResolveFormatLabel(Loader::FileType type, const std::string& display_name,
                               bool is_z3ds_compressed) {
    const std::string ext = LowerExtension(display_name);
    switch (type) {
    case Loader::FileType::THREEDSX:
        return (is_z3ds_compressed || ext == ".z3dsx") ? "Z3DSX" : "3DSX";
    case Loader::FileType::CXI:
        return (is_z3ds_compressed || ext == ".zcxi") ? "ZCXI" : "CXI";
    case Loader::FileType::CCI:
        if (is_z3ds_compressed || ext == ".zcci") {
            return "ZCCI";
        }
        return (ext == ".3ds") ? "3DS" : "CCI";
    case Loader::FileType::ELF:
        return "ELF";
    case Loader::FileType::CIA:
        return (is_z3ds_compressed || ext == ".zcia") ? "ZCIA" : "CIA";
    default:
        if (!ext.empty() && ext.size() > 1) {
            std::string upper = ext.substr(1);
            std::transform(upper.begin(), upper.end(), upper.begin(),
                           [](unsigned char c) { return static_cast<char>(std::toupper(c)); });
            return upper;
        }
        return "UNKNOWN";
    }
}

RomMetadata InspectRomInternal(const std::string& source_uri, const std::string& display_name,
                               bool parse_metadata) {
    RomMetadata meta{};
    meta.title = FilenameStem(display_name);

    try {
        FileUtil::IOFile file(source_uri, "rb");
        if (!file.IsOpen()) {
            const bool is_fd = source_uri.starts_with("fd://");
            meta.ok = false;
            meta.error_code =
                is_fd ? LaunchErrorCode::InvalidFd : LaunchErrorCode::FileNotFound;
            meta.error_message =
                is_fd ? "无法读取 ROM 文件句柄（fd 无效或权限已失效）"
                      : ("未找到 ROM 文件: " + display_name);
            return meta;
        }

        meta.file_size = file.GetSize();
        if (meta.file_size < 32) {
            meta.ok = false;
            meta.error_code = LaunchErrorCode::CorruptedOrInvalidFormat;
            meta.error_message = "ROM 文件体积异常或已损坏（小于最小头部长度）";
            return meta;
        }

        const std::string ext = LowerExtension(display_name);
        const bool is_z3ds = FileUtil::Z3DSReadIOFile::IsZ3DSIOFile(&file);
        Loader::FileType type = Loader::IdentifyFile(file);
        const Loader::FileType ext_type = Loader::GuessFromExtension(ext);
        if (type == Loader::FileType::Unknown) {
            const bool is_z3ds_cia =
                is_z3ds && FileUtil::Z3DSReadIOFile::GetUnderlyingFileMagic(&file) ==
                               FileUtil::MakeMagic('C', 'I', 'A', '\0');
            if (ext_type == Loader::FileType::CIA || ext == ".zcia" || ext == ".bcia" ||
                is_z3ds_cia) {
                meta.ok = false;
                meta.error_code = LaunchErrorCode::UnsupportedFormat;
                meta.error_message = ".cia 为安装包，需要先安装后才能运行";
                meta.format = is_z3ds ? "ZCIA" : "CIA";
                return meta;
            }
            meta.ok = false;
            meta.error_code = LaunchErrorCode::CorruptedOrInvalidFormat;
            meta.error_message =
                "无法识别 ROM 头部魔数或文件已损坏（仅支持未加密 .3ds / .cci / .zcci / .cxi / "
                ".zcxi / .3dsx / .z3dsx）";
            meta.format = ResolveFormatLabel(ext_type, display_name, is_z3ds);
            return meta;
        }

        meta.format = ResolveFormatLabel(type, display_name, is_z3ds);

        if (type == Loader::FileType::THREEDSX) {
            uint32_t raw_magic = 0;
            if (!file.Seek(0, SEEK_SET) || file.ReadBytes(&raw_magic, sizeof(raw_magic)) != sizeof(raw_magic)) {
                meta.ok = false;
                meta.error_code = LaunchErrorCode::CorruptedOrInvalidFormat;
                meta.error_message = "读取 .3dsx 头部失败，文件可能已损坏";
                return meta;
            }
            // Validate 3DSX header & segment bounds (both plain .3dsx and Z3DS-compressed .z3dsx)
            if (raw_magic == FileUtil::MakeMagic('3', 'D', 'S', 'X')) {
                Raw3dsxHeader hdr{};
                if (!file.Seek(0, SEEK_SET) || file.ReadBytes(&hdr, sizeof(hdr)) != sizeof(hdr)) {
                    meta.ok = false;
                    meta.error_code = LaunchErrorCode::CorruptedOrInvalidFormat;
                    meta.error_message = ".3dsx 头部结构损坏或字段越界";
                    return meta;
                }
                std::string hdr_err;
                if (!Validate3dsxHeader(hdr, meta.file_size, /*is_compressed=*/false, hdr_err)) {
                    meta.ok = false;
                    meta.error_code = LaunchErrorCode::CorruptedOrInvalidFormat;
                    meta.error_message = std::move(hdr_err);
                    return meta;
                }
            } else if (is_z3ds) {
                auto z3ds_file = std::make_unique<FileUtil::Z3DSReadIOFile>(file.OpenCopy());
                Raw3dsxHeader hdr{};
                if (!z3ds_file->IsGood() ||
                    z3ds_file->ReadAtBytes(&hdr, sizeof(hdr), 0) != sizeof(hdr)) {
                    meta.ok = false;
                    meta.error_code = LaunchErrorCode::CorruptedOrInvalidFormat;
                    meta.error_message = ".z3dsx 压缩数据或 3DSX 头部已损坏";
                    return meta;
                }
                std::string hdr_err;
                if (!Validate3dsxHeader(hdr, z3ds_file->GetSize(), /*is_compressed=*/true,
                                        hdr_err)) {
                    meta.ok = false;
                    meta.error_code = LaunchErrorCode::CorruptedOrInvalidFormat;
                    meta.error_message = std::move(hdr_err);
                    return meta;
                }
            }
            file.Close();

            if (parse_metadata) {
                auto loader = Loader::GetLoader(source_uri);
                if (loader) {
                    std::vector<u8> smdh_buf;
                    if (loader->ReadIcon(smdh_buf, false) == Loader::ResultStatus::Success &&
                        Loader::IsValidSMDH(smdh_buf)) {
                        Loader::SMDH smdh{};
                        std::memcpy(&smdh, smdh_buf.data(), sizeof(Loader::SMDH));
                        std::string smdh_title;
                        std::string smdh_pub;
                        ExtractLocalizedSmdhStrings(smdh, smdh_title, smdh_pub);
                        if (!smdh_title.empty()) {
                            meta.title = std::move(smdh_title);
                        }
                        meta.publisher = std::move(smdh_pub);
                        meta.regions = FormatSmdhRegions(smdh);
                        meta.icon_rgba = DecodeSmdhIconRgba8888(smdh);
                        if (!meta.icon_rgba.empty()) {
                            meta.icon_width = 48;
                            meta.icon_height = 48;
                        }
                    }
                }
            }

            meta.ok = true;
            meta.error_code = LaunchErrorCode::Success;
            return meta;
        }

        if (type == Loader::FileType::CCI || type == Loader::FileType::CXI) {
            file.Close();

            FileSys::NCCHContainer ncch(source_uri);
            const Loader::ResultStatus load_res = ncch.Load();
            if (load_res == Loader::ResultStatus::ErrorEncrypted) {
                meta.ok = false;
                meta.error_code = LaunchErrorCode::EncryptedRom;
                meta.error_message =
                    "不支持已加密的 ROM（ErrorEncrypted），请导入合法解密后的 .3ds / .cci / "
                    ".zcci / .cxi / .zcxi 文件";
                return meta;
            }
            if (load_res != Loader::ResultStatus::Success) {
                meta.ok = false;
                meta.error_code = LaunchErrorCode::CorruptedOrInvalidFormat;
                meta.error_message = "NCCH/NCSD 容器损坏或格式无效";
                return meta;
            }
            if (!ncch.ncch_header.is_executable) {
                meta.ok = false;
                meta.error_code = LaunchErrorCode::UnsupportedFormat;
                meta.error_message = "该文件不是可直接启动的 3DS 游戏主程序（可能为更新补丁或附加内容）";
                return meta;
            }

            u64_le prog_id = 0;
            if (ncch.ReadProgramId(prog_id) == Loader::ResultStatus::Success) {
                meta.program_id = fmt::format("{:016X}", static_cast<uint64_t>(prog_id));
            }
            meta.product_code = TrimWhitespaceAndLines(
                Common::StringFromFixedZeroTerminatedBuffer(
                    reinterpret_cast<const char*>(ncch.ncch_header.product_code),
                    sizeof(ncch.ncch_header.product_code)),
                true);

            if (parse_metadata) {
                std::vector<u8> smdh_buf;
                const Loader::ResultStatus icon_res = ncch.LoadSectionExeFS("icon", smdh_buf);
                if (icon_res == Loader::ResultStatus::ErrorEncrypted) {
                    meta.ok = false;
                    meta.error_code = LaunchErrorCode::EncryptedRom;
                    meta.error_message =
                        "不支持已加密的 ROM（ExeFS 已加密），请导入合法解密后的 .3ds / .cci / "
                        ".zcci / .cxi / .zcxi 文件";
                    return meta;
                }
                if (icon_res == Loader::ResultStatus::Success && Loader::IsValidSMDH(smdh_buf)) {
                    Loader::SMDH smdh{};
                    std::memcpy(&smdh, smdh_buf.data(), sizeof(Loader::SMDH));
                    std::string smdh_title;
                    std::string smdh_pub;
                    ExtractLocalizedSmdhStrings(smdh, smdh_title, smdh_pub);
                    if (!smdh_title.empty()) {
                        meta.title = std::move(smdh_title);
                    }
                    meta.publisher = std::move(smdh_pub);
                    meta.regions = FormatSmdhRegions(smdh);
                    meta.icon_rgba = DecodeSmdhIconRgba8888(smdh);
                    if (!meta.icon_rgba.empty()) {
                        meta.icon_width = 48;
                        meta.icon_height = 48;
                    }
                } else if (meta.title.empty() || meta.title == "rom") {
                    const std::string codeset_name = TrimWhitespaceAndLines(
                        Common::StringFromFixedZeroTerminatedBuffer(
                            reinterpret_cast<const char*>(ncch.exheader_header.codeset_info.name),
                            sizeof(ncch.exheader_header.codeset_info.name)),
                        true);
                    if (!codeset_name.empty()) {
                        meta.title = codeset_name;
                    }
                }
            }

            meta.ok = true;
            meta.error_code = LaunchErrorCode::Success;
            return meta;
        }

        if (type == Loader::FileType::ELF) {
            meta.ok = true;
            meta.error_code = LaunchErrorCode::Success;
            return meta;
        }

        meta.ok = false;
        meta.error_code = LaunchErrorCode::UnsupportedFormat;
        meta.error_message =
            "不支持的 ROM 文件类型（仅支持未加密 .3ds / .cci / .zcci / .cxi / .zcxi / .3dsx / "
            ".z3dsx）";
        return meta;
    } catch (const std::exception& ex) {
        OH_LOG_Print(LOG_APP, LOG_ERROR, LOG_DOMAIN, LOG_TAG,
                     "Exception while inspecting ROM '%{public}s': %{public}s",
                     display_name.c_str(), ex.what());
        meta.ok = false;
        meta.error_code = LaunchErrorCode::CorruptedOrInvalidFormat;
        meta.error_message = std::string("解析 ROM 头部异常: ") + ex.what();
        return meta;
    } catch (...) {
        meta.ok = false;
        meta.error_code = LaunchErrorCode::InternalError;
        meta.error_message = "解析 ROM 时发生未知内部错误";
        return meta;
    }
}

} // namespace

bool IsSupportedRomExtension(const std::string& file_name) {
    const std::string ext = LowerExtension(file_name);
    return ext == ".3ds" || ext == ".cci" || ext == ".zcci" || ext == ".cxi" || ext == ".zcxi" ||
           ext == ".3dsx" || ext == ".z3dsx";
}

std::string SanitizeRomFileName(const std::string& raw_name) {
    std::string base = raw_name;
    const auto qmark = base.find('?');
    if (qmark != std::string::npos) {
        base.resize(qmark);
    }
    const auto last_sep = base.find_last_of("/\\");
    if (last_sep != std::string::npos) {
        base = base.substr(last_sep + 1);
    }
    for (char& ch : base) {
        const unsigned char uch = static_cast<unsigned char>(ch);
        if (uch < 0x20 || ch == '/' || ch == '\\' || ch == ':') {
            ch = '_';
        }
    }
    if (base.empty()) {
        return "rom.cci";
    }
    return base;
}

std::string BuildFdRomUri(int fd, const std::string& file_name) {
    return "fd://" + std::to_string(fd) + "/" + SanitizeRomFileName(file_name);
}

LaunchResult ValidateRomSource(const std::string& source_uri, const std::string& display_name) {
    const RomMetadata inspected = InspectRomInternal(source_uri, display_name, false);
    LaunchResult out{};
    out.ok = inspected.ok;
    out.code = inspected.error_code;
    out.message = inspected.ok ? "OK" : inspected.error_message;
    return out;
}

RomMetadata ParseRomMetadataFromPath(const std::string& path) {
    const auto last_sep = path.find_last_of('/');
    const std::string name = last_sep == std::string::npos ? path : path.substr(last_sep + 1);
    return InspectRomInternal(path, SanitizeRomFileName(name), true);
}

bool FillMetadataFromSmdhBytes(const std::vector<uint8_t>& smdh_buf, RomMetadata& meta) {
    if (!Loader::IsValidSMDH(smdh_buf)) {
        return false;
    }
    Loader::SMDH smdh{};
    std::memcpy(&smdh, smdh_buf.data(), sizeof(Loader::SMDH));
    std::string smdh_title;
    std::string smdh_pub;
    ExtractLocalizedSmdhStrings(smdh, smdh_title, smdh_pub);
    if (!smdh_title.empty()) {
        meta.title = std::move(smdh_title);
    }
    meta.publisher = std::move(smdh_pub);
    meta.regions = FormatSmdhRegions(smdh);
    meta.icon_rgba = DecodeSmdhIconRgba8888(smdh);
    if (!meta.icon_rgba.empty()) {
        meta.icon_width = 48;
        meta.icon_height = 48;
    }
    return true;
}

RomMetadata ParseRomMetadataFromFd(int fd, const std::string& file_name) {
    RomMetadata meta{};
    const std::string safe_name = SanitizeRomFileName(file_name);
    meta.title = FilenameStem(safe_name);

    if (fd < 0) {
        meta.ok = false;
        meta.error_code = LaunchErrorCode::InvalidFd;
        meta.error_message = "传入的 ROM 文件描述符无效 (fd < 0)";
        return meta;
    }

    struct stat st{};
    if (::fstat(fd, &st) != 0) {
        meta.ok = false;
        meta.error_code = LaunchErrorCode::InvalidFd;
        meta.error_message = "ROM 文件描述符不可读或已关闭 (fstat 失败)";
        return meta;
    }
    if (S_ISDIR(st.st_mode)) {
        meta.ok = false;
        meta.error_code = LaunchErrorCode::InvalidFd;
        meta.error_message = "传入的文件描述符指向目录而非 ROM 文件";
        return meta;
    }
    if (st.st_size <= 0) {
        meta.ok = false;
        meta.error_code = LaunchErrorCode::CorruptedOrInvalidFormat;
        meta.error_message = "ROM 文件为空 (0 字节)";
        return meta;
    }

    // IOFile::Open("fd://<fd>/<name>") duplicates fd via dup(fd) and closes only its duplicated
    // stream handle, leaving the caller's fd completely intact.
    const std::string temp_uri = BuildFdRomUri(fd, safe_name);
    return InspectRomInternal(temp_uri, safe_name, true);
}

} // namespace AzaharOhos
