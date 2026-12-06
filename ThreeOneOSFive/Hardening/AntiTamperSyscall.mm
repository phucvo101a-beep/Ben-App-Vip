#include <sys/types.h>
#include <sys/param.h>
#include <sys/sysctl.h>
#include <sys/syscall.h>

#import <Foundation/Foundation.h>
#import <Security/Security.h>
#import <CommonCrypto/CommonCrypto.h>
#import <TargetConditionals.h>
#import <arpa/inet.h>
#import <fcntl.h>
#import <mach/arm/thread_status.h>
#import <mach/mach.h>
#import <mach-o/dyld.h>
#import <mach-o/dyld_images.h>
#import <mach-o/loader.h>
#import <netinet/in.h>
#import <sys/socket.h>
#import <unistd.h>

#import "AntiTamperSyscall.h"
#import "ObfuscatedString.hpp"
#import "ProtectedMemory.hpp"
#import "SilentTrap.hpp"

#include <array>
#include <atomic>
#include <cstdint>
#include <cstring>

#ifndef P_TRACED
#define P_TRACED 0x00000800
#endif

#if defined(DEBUG) && DEBUG
#define PHUCVN_RASP_RELEASE_ONLY 0
#else
#define PHUCVN_RASP_RELEASE_ONLY 1
#endif

using phucvn::hardening::ProtectedValue;
using phucvn::hardening::SilentTrap;
using phucvn::hardening::secureWipe;

namespace {

constexpr int kSysGetPid    = 20;
constexpr int kSysPtrace    = 26;
constexpr int kPtDenyAttach = 31;
constexpr int kSysClose     = 6;
constexpr int kSysAccess    = 33;
constexpr int kSysFcntl     = 92;
constexpr int kSysSocket    = 97;
constexpr int kSysConnect   = 98;
constexpr int kSysSysctl    = 202;

// Sideload / Ad-hoc builds use cryptid == 0; set true only for FairPlay App Store builds.
constexpr bool kRequireFairPlayCryptId = false;

// ---------------------------------------------------------------------------
// 1. ARM64 Inline Syscall Dispatcher (svc #0x80)
// ---------------------------------------------------------------------------
__attribute__((always_inline, visibility("hidden")))
inline int64_t rawSyscall6(
    int number,
    int64_t a0 = 0,
    int64_t a1 = 0,
    int64_t a2 = 0,
    int64_t a3 = 0,
    int64_t a4 = 0,
    int64_t a5 = 0,
    int* outErrno = nullptr
) noexcept {
#if defined(__aarch64__) && !TARGET_OS_SIMULATOR
    const int64_t v0 = a0, v1 = a1, v2 = a2, v3 = a3, v4 = a4, v5 = a5;
    const int64_t sysno = static_cast<int64_t>(number);

    register int64_t x0 __asm__("x0") = v0;
    register int64_t x1 __asm__("x1") = v1;
    register int64_t x2 __asm__("x2") = v2;
    register int64_t x3 __asm__("x3") = v3;
    register int64_t x4 __asm__("x4") = v4;
    register int64_t x5 __asm__("x5") = v5;
    register int64_t x16 __asm__("x16") = sysno;
    uint32_t carry = 0;

    __asm__ __volatile__(
        "svc #0x80\n"
        "cset %w[carry], cs\n"
        : "+r"(x0), [carry] "=r"(carry)
        : "r"(x1), "r"(x2), "r"(x3), "r"(x4), "r"(x5), "r"(x16)
        : "cc", "memory"
    );

    if (outErrno) {
        *outErrno = carry ? static_cast<int>(x0) : 0;
    }
    return carry ? -1 : x0;
#else
    (void)number; (void)a0; (void)a1; (void)a2; (void)a3; (void)a4; (void)a5;
    if (outErrno) *outErrno = 0;
    return 0;
#endif
}

// ---------------------------------------------------------------------------
// 2. Mach-O Export Trie Symbol Resolver by FNV-1a Hash (no dlsym calls)
// ---------------------------------------------------------------------------
__attribute__((always_inline, visibility("hidden")))
constexpr uint64_t hashSymbol(const char* name) noexcept {
    uint64_t h = 0xCBF29CE484222325ULL;
    while (*name) {
        h ^= static_cast<uint8_t>(*name++);
        h *= 0x100000001B3ULL;
    }
    return h;
}

__attribute__((always_inline, visibility("hidden")))
inline uint64_t readUleb128(const uint8_t*& p, const uint8_t* end) noexcept {
    uint64_t result = 0;
    unsigned shift = 0;
    while (p < end && shift < 64) {
        const uint8_t byte = *p++;
        result |= static_cast<uint64_t>(byte & 0x7Fu) << shift;
        if ((byte & 0x80u) == 0) break;
        shift += 7;
    }
    return result;
}

__attribute__((noinline, visibility("hidden")))
void* walkExportTrieForHash(
    const uint8_t* start,
    const uint8_t* cur,
    const uint8_t* end,
    uint64_t targetHash,
    const struct mach_header_64* hdr,
    std::array<char, 256>& nameBuf,
    size_t depth
) noexcept {
    if (!cur || cur < start || cur >= end || depth >= nameBuf.size() - 1) return nullptr;

    const uint64_t terminalSize = readUleb128(cur, end);
    if (terminalSize > static_cast<uint64_t>(end - cur)) return nullptr;
    const uint8_t* children = cur + terminalSize;

    if (terminalSize != 0) {
        nameBuf[depth] = '\0';
        if (hashSymbol(nameBuf.data()) == targetHash) {
            const uint8_t* info = cur;
            const uint64_t flags = readUleb128(info, children);
            if ((flags & EXPORT_SYMBOL_FLAGS_REEXPORT) == 0 &&
                (flags & EXPORT_SYMBOL_FLAGS_STUB_AND_RESOLVER) == 0 &&
                (flags & EXPORT_SYMBOL_FLAGS_KIND_MASK) == EXPORT_SYMBOL_FLAGS_KIND_REGULAR) {
                const uint64_t offset = readUleb128(info, children);
                return reinterpret_cast<void*>(
                    reinterpret_cast<uintptr_t>(hdr) + static_cast<uintptr_t>(offset)
                );
            }
        }
    }

    if (children >= end) return nullptr;
    const uint8_t childCount = *children++;
    const uint8_t* p = children;
    for (uint8_t i = 0; i < childCount && p < end; ++i) {
        size_t pos = depth;
        while (p < end && *p != '\0') {
            if (pos < nameBuf.size() - 1) {
                nameBuf[pos++] = static_cast<char>(*p);
            }
            ++p;
        }
        if (p >= end) break;
        ++p; // skip null terminator
        const uint64_t childOffset = readUleb128(p, end);
        if (childOffset > 0 && childOffset < static_cast<uint64_t>(end - start)) {
            void* found = walkExportTrieForHash(
                start, start + childOffset, end, targetHash, hdr, nameBuf, pos
            );
            if (found) return found;
        }
    }
    return nullptr;
}

__attribute__((always_inline, visibility("hidden")))
inline void* resolveSymbolInImageByHash(const struct mach_header_64* hdr, uint64_t symHash) noexcept {
    if (!hdr || hdr->magic != MH_MAGIC_64) return nullptr;

    uintptr_t textVmAddr = 0;
    uintptr_t linkeditVmAddr = 0;
    uintptr_t linkeditFileOff = 0;
    uintptr_t linkeditFileSize = 0;
    uint32_t exportsOff = 0;
    uint32_t exportsSize = 0;

    const uint8_t* cmdPtr = reinterpret_cast<const uint8_t*>(hdr) + sizeof(struct mach_header_64);
    for (uint32_t i = 0; i < hdr->ncmds; ++i) {
        const auto* lc = reinterpret_cast<const struct load_command*>(cmdPtr);
        if (lc->cmdsize < sizeof(struct load_command)) break;
        if (lc->cmd == LC_SEGMENT_64) {
            const auto* seg = reinterpret_cast<const struct segment_command_64*>(cmdPtr);
            if (std::strcmp(seg->segname, SEG_TEXT) == 0) {
                textVmAddr = static_cast<uintptr_t>(seg->vmaddr);
            } else if (std::strcmp(seg->segname, SEG_LINKEDIT) == 0) {
                linkeditVmAddr = static_cast<uintptr_t>(seg->vmaddr);
                linkeditFileOff = static_cast<uintptr_t>(seg->fileoff);
                linkeditFileSize = static_cast<uintptr_t>(seg->filesize);
            }
        } else if (lc->cmd == LC_DYLD_EXPORTS_TRIE) {
            const auto* ldc = reinterpret_cast<const struct linkedit_data_command*>(cmdPtr);
            exportsOff = ldc->dataoff;
            exportsSize = ldc->datasize;
        } else if (lc->cmd == LC_DYLD_INFO_ONLY || lc->cmd == LC_DYLD_INFO) {
            const auto* dyldInfo = reinterpret_cast<const struct dyld_info_command*>(cmdPtr);
            if (exportsOff == 0 && dyldInfo->export_size > 0) {
                exportsOff = dyldInfo->export_off;
                exportsSize = dyldInfo->export_size;
            }
        }
        cmdPtr += lc->cmdsize;
    }

    if (exportsOff == 0 || exportsSize == 0 || linkeditVmAddr == 0 || textVmAddr == 0 ||
        exportsOff < linkeditFileOff ||
        static_cast<uint64_t>(exportsOff - linkeditFileOff) + exportsSize > linkeditFileSize) {
        return nullptr;
    }

    const uintptr_t slide = reinterpret_cast<uintptr_t>(hdr) - textVmAddr;
    const uintptr_t startAddr = slide + linkeditVmAddr + (static_cast<uintptr_t>(exportsOff) - linkeditFileOff);
    const uint8_t* start = reinterpret_cast<const uint8_t*>(startAddr);
    const uint8_t* end = start + exportsSize;

    std::array<char, 256> buf{};
    return walkExportTrieForHash(start, start, end, symHash, hdr, buf, 0);
}

// ---------------------------------------------------------------------------
// 3. Anti-Debug Checks (Release-only #if !DEBUG so Xcode LLDB works in Debug)
// ---------------------------------------------------------------------------
__attribute__((always_inline, visibility("hidden")))
inline void enforcePtraceDenyAttach() noexcept {
#if PHUCVN_RASP_RELEASE_ONLY
    int err = 0;
    (void)rawSyscall6(kSysPtrace, kPtDenyAttach, 0, 0, 0, 0, 0, &err);
#endif
}

__attribute__((always_inline, visibility("hidden")))
inline bool checkSysctlTraced() noexcept {
#if PHUCVN_RASP_RELEASE_ONLY && defined(__aarch64__) && !TARGET_OS_SIMULATOR
    int err = 0;
    const int64_t pid = rawSyscall6(kSysGetPid, 0, 0, 0, 0, 0, 0, &err);
    if (pid <= 0) return false;

    int mib[4] = { CTL_KERN, KERN_PROC, KERN_PROC_PID, static_cast<int>(pid) };
    struct kinfo_proc info{};
    info.kp_proc.p_flag = 0;
    size_t sz = sizeof(info);

    const int64_t rc = rawSyscall6(
        kSysSysctl,
        reinterpret_cast<int64_t>(mib),
        4,
        reinterpret_cast<int64_t>(&info),
        reinterpret_cast<int64_t>(&sz),
        0,
        0,
        &err
    );
    if (rc != 0 || sz < sizeof(info.kp_proc)) return false;
    return (info.kp_proc.p_flag & P_TRACED) != 0;
#else
    return false;
#endif
}

__attribute__((always_inline, visibility("hidden")))
inline bool checkDebuggerExceptionPorts() noexcept {
#if PHUCVN_RASP_RELEASE_ONLY && !TARGET_OS_SIMULATOR
    mach_msg_type_number_t count = 0;
    exception_mask_t masks[EXC_TYPES_COUNT]{};
    mach_port_t ports[EXC_TYPES_COUNT]{};
    exception_behavior_t behaviors[EXC_TYPES_COUNT]{};
    thread_state_flavor_t flavors[EXC_TYPES_COUNT]{};

    // Chi kiem tra EXC_MASK_BREAKPOINT de tranh false-positive tu crash reporter dung BAD_ACCESS
    const kern_return_t kr = task_get_exception_ports(
        mach_task_self(),
        EXC_MASK_BREAKPOINT,
        masks,
        &count,
        ports,
        behaviors,
        flavors
    );
    if (kr != KERN_SUCCESS) return false;

    bool suspicious = false;
    for (mach_msg_type_number_t i = 0; i < count; ++i) {
        if (MACH_PORT_VALID(ports[i])) {
            suspicious = true;
            mach_port_deallocate(mach_task_self(), ports[i]);
        }
    }
    return suspicious;
#else
    return false;
#endif
}

__attribute__((always_inline, visibility("hidden")))
inline bool checkHardwareDebugRegisters() noexcept {
#if PHUCVN_RASP_RELEASE_ONLY && defined(__aarch64__) && !TARGET_OS_SIMULATOR
    thread_act_array_t threads = nullptr;
    mach_msg_type_number_t threadCount = 0;
    if (task_threads(mach_task_self(), &threads, &threadCount) != KERN_SUCCESS || !threads) {
        return false;
    }

    bool detected = false;
    for (mach_msg_type_number_t t = 0; t < threadCount; ++t) {
        arm_debug_state64_t dbg{};
        mach_msg_type_number_t stateCount = ARM_DEBUG_STATE64_COUNT;
        if (thread_get_state(
                threads[t],
                ARM_DEBUG_STATE64,
                reinterpret_cast<thread_state_t>(&dbg),
                &stateCount
            ) == KERN_SUCCESS) {
            for (int i = 0; i < 16; ++i) {
                if ((dbg.__bcr[i] & 0x1ULL) != 0ULL || (dbg.__wcr[i] & 0x1ULL) != 0ULL) {
                    detected = true;
                    break;
                }
            }
            if ((dbg.__mdscr_el1 & 0x1ULL) != 0ULL) {
                detected = true;
            }
        }
        mach_port_deallocate(mach_task_self(), threads[t]);
    }
    vm_deallocate(
        mach_task_self(),
        reinterpret_cast<vm_address_t>(threads),
        threadCount * sizeof(thread_t)
    );
    return detected;
#else
    return false;
#endif
}

// ---------------------------------------------------------------------------
// 4. Anti-CPU Tracing / Frida Stalker (5-sample min + 3-streak watchdog rule)
// ---------------------------------------------------------------------------
std::atomic<uint32_t> gTimingAnomalyStreak{0};

__attribute__((always_inline, visibility("hidden")))
inline bool checkInstructionTimingAnomaly() noexcept {
#if PHUCVN_RASP_RELEASE_ONLY && defined(__aarch64__) && !TARGET_OS_SIMULATOR
    uint64_t freq = 24000000ULL;
    __asm__ __volatile__("mrs %0, cntfrq_el0\n" : "=r"(freq) : : "memory");
    if (freq == 0) freq = 24000000ULL;

    uint64_t minDeltaTicks = UINT64_MAX;
    for (int sample = 0; sample < 5; ++sample) {
        uint64_t t0 = 0, t1 = 0;
        __asm__ __volatile__(
            "isb\n"
            "mrs %0, cntvct_el0\n"
            : "=r"(t0)
            :
            : "memory"
        );

        volatile uint64_t acc = 0x31059911ULL ^ static_cast<uint64_t>(sample);
        for (uint32_t i = 1; i <= 128; ++i) {
            acc = (acc ^ (acc << 7)) + i * 0x9E37u;
        }

        __asm__ __volatile__(
            "isb\n"
            "mrs %0, cntvct_el0\n"
            : "=r"(t1)
            : "r"(acc)
            : "memory"
        );

        const uint64_t deltaTicks = (t1 >= t0) ? (t1 - t0) : 0;
        if (deltaTicks < minDeltaTicks) {
            minDeltaTicks = deltaTicks;
        }
    }

    const uint64_t minDeltaNs = (minDeltaTicks * 1000000000ULL) / freq;
    return minDeltaNs > 2500000ULL;
#else
    return false;
#endif
}

__attribute__((always_inline, visibility("hidden")))
inline bool checkTimingWithWatchdogStreak() noexcept {
    if (checkInstructionTimingAnomaly()) {
        const uint32_t streak = gTimingAnomalyStreak.fetch_add(1u, std::memory_order_relaxed) + 1u;
        return streak >= 3u;
    }
    gTimingAnomalyStreak.store(0u, std::memory_order_relaxed);
    return false;
}

// ---------------------------------------------------------------------------
// 5. Anti-Hook, Prologue (arm64/arm64e PACIBSP), __TEXT Hash & Dyld Scan
// ---------------------------------------------------------------------------
__attribute__((always_inline, visibility("hidden")))
inline bool isPacOrBtiPrologue(uint32_t insn) noexcept {
    // PACIBSP (0xD503237F), PACIASP (0xD503233F), BTI variants (0xD503241F..0xD50324DF)
    return insn == 0xD503237Fu || insn == 0xD503233Fu || (insn & 0xFFFFFF3Fu) == 0xD503241Fu;
}

__attribute__((always_inline, visibility("hidden")))
inline bool isHookedArm64Prologue(const void* fnPtr) noexcept {
#if defined(__aarch64__) && !TARGET_OS_SIMULATOR
    if (!fnPtr) return false;
    const uint32_t* insns = reinterpret_cast<const uint32_t*>(fnPtr);
    const size_t start = isPacOrBtiPrologue(insns[0]) ? 1u : 0u;

    // 1. Entry unconditional B imm26 ngay tai dau ham (sau PACIBSP neu co)
    if ((insns[start] & 0xFC000000u) == 0x14000000u) {
        return true;
    }

    // 2. Kiem tra 4 instruction dau tien [0..3]
    for (size_t i = 0; i < 4u; ++i) {
        // BRK #imm
        if ((insns[i] & 0xFFE0001Fu) == 0xD4200000u) {
            return true;
        }
        // LDR X16/X17, #imm + BR X16/X17
        if (i + 1u < 4u) {
            const bool isLdrX16 = (insns[i] & 0xFF00001Fu) == 0x58000010u;
            const bool isLdrX17 = (insns[i] & 0xFF00001Fu) == 0x58000011u;
            const bool isBrX16 = (insns[i + 1u] == 0xD61F0200u);
            const bool isBrX17 = (insns[i + 1u] == 0xD61F0220u);
            if ((isLdrX16 && isBrX16) || (isLdrX17 && isBrX17)) {
                return true;
            }
        }
        // ADRP Xd, #imm + ADD Xd, Xd, #imm12 + BR Xd (inline trampoline tren arm64/arm64e)
        if (i + 2u < 4u) {
            const uint32_t a = insns[i];
            const uint32_t b = insns[i + 1u];
            const uint32_t c = insns[i + 2u];
            if ((a & 0x9F000000u) == 0x90000000u) {
                const uint32_t xd = a & 0x1Fu;
                const bool isAddSame = (b & 0xFF800000u) == 0x91000000u &&
                                       ((b & 0x1Fu) == xd) &&
                                       (((b >> 5) & 0x1Fu) == xd);
                const bool isBrSame = (c & 0xFFFFFC1Fu) == 0xD61F0000u &&
                                      (((c >> 5) & 0x1Fu) == xd);
                if (isAddSame && isBrSame) {
                    return true;
                }
            }
        }
    }
#else
    (void)fnPtr;
#endif
    return false;
}

__attribute__((always_inline, visibility("hidden")))
inline bool computeMainTextSectionSha256(
    std::array<uint8_t, CC_SHA256_DIGEST_LENGTH>& outDigest
) noexcept {
    const auto* hdr = reinterpret_cast<const struct mach_header_64*>(_dyld_get_image_header(0));
    if (!hdr || hdr->magic != MH_MAGIC_64) return false;

    const intptr_t slide = _dyld_get_image_vmaddr_slide(0);
    const uint8_t* cmdPtr = reinterpret_cast<const uint8_t*>(hdr) + sizeof(struct mach_header_64);
    for (uint32_t i = 0; i < hdr->ncmds; ++i) {
        const auto* lc = reinterpret_cast<const struct load_command*>(cmdPtr);
        if (lc->cmdsize < sizeof(struct load_command)) break;
        if (lc->cmd == LC_SEGMENT_64) {
            const auto* seg = reinterpret_cast<const struct segment_command_64*>(cmdPtr);
            if (std::strcmp(seg->segname, SEG_TEXT) == 0) {
                const auto* sects = reinterpret_cast<const struct section_64*>(
                    cmdPtr + sizeof(struct segment_command_64)
                );
                for (uint32_t s = 0; s < seg->nsects; ++s) {
                    if (std::strcmp(sects[s].sectname, SECT_TEXT) == 0 && sects[s].size > 0) {
                        const uint8_t* codePtr = reinterpret_cast<const uint8_t*>(
                            static_cast<uintptr_t>(sects[s].addr) + static_cast<uintptr_t>(slide)
                        );
                        CC_SHA256(codePtr, static_cast<CC_LONG>(sects[s].size), outDigest.data());
                        return true;
                    }
                }
            }
        }
        cmdPtr += lc->cmdsize;
    }
    return false;
}

__attribute__((always_inline, visibility("hidden")))
inline bool checkBlacklistedDyldImages() noexcept {
    task_dyld_info_data_t dyldInfo{};
    mach_msg_type_number_t count = TASK_DYLD_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_DYLD_INFO, reinterpret_cast<task_info_t>(&dyldInfo), &count) != KERN_SUCCESS ||
        dyldInfo.all_image_info_addr == 0) {
        return false;
    }

    const auto* infos = reinterpret_cast<const struct dyld_all_image_infos*>(
        static_cast<uintptr_t>(dyldInfo.all_image_info_addr)
    );
    if (!infos || !infos->infoArray || infos->infoArrayCount == 0 || infos->infoArrayCount >= 4096) {
        return false;
    }

    const auto b1 = OBF_STR("FridaGadget");
    const auto b2 = OBF_STR("frida-agent");
    const auto b3 = OBF_STR("Substrate");
    const auto b4 = OBF_STR("ElleKit");
    const auto b5 = OBF_STR("Substitute");
    const auto b6 = OBF_STR("flexdecrypt");
    const auto b7 = OBF_STR("SSLKillSwitch");
    const auto b8 = OBF_STR("bfdecrypt");
    const auto b9 = OBF_STR("iGameGod");

    const char* needles[] = {
        b1.c_str(), b2.c_str(), b3.c_str(), b4.c_str(), b5.c_str(),
        b6.c_str(), b7.c_str(), b8.c_str(), b9.c_str()
    };

    for (uint32_t i = 0; i < infos->infoArrayCount; ++i) {
        const char* path = infos->infoArray[i].imageFilePath;
        if (!path) continue;
        for (const char* n : needles) {
            if (strcasestr(path, n) != nullptr) {
                return true;
            }
        }
    }
    return false;
}

__attribute__((always_inline, visibility("hidden")))
inline bool checkSystemPrologues() noexcept {
    // Quet truc tiep cac dylib thuc thi (tranh libSystem.B.dylib chi la re-export)
    const auto libC      = OBF_STR("/libsystem_c.dylib");
    const auto libKernel = OBF_STR("/libsystem_kernel.dylib");
    const auto libDyld   = OBF_STR("/libdyld.dylib");

    const uint32_t count = _dyld_image_count();
    for (uint32_t i = 0; i < count; ++i) {
        const char* imgName = _dyld_get_image_name(i);
        if (!imgName) continue;

        if (std::strstr(imgName, libC.c_str()) != nullptr) {
            const auto* hdr = reinterpret_cast<const struct mach_header_64*>(_dyld_get_image_header(i));
            void* pSysctl = resolveSymbolInImageByHash(hdr, hashSymbol("_sysctl"));
            if (isHookedArm64Prologue(pSysctl)) return true;
        } else if (std::strstr(imgName, libKernel.c_str()) != nullptr) {
            const auto* hdr = reinterpret_cast<const struct mach_header_64*>(_dyld_get_image_header(i));
            void* pRawSysctl = resolveSymbolInImageByHash(hdr, hashSymbol("___sysctl"));
            if (isHookedArm64Prologue(pRawSysctl)) return true;
        } else if (std::strstr(imgName, libDyld.c_str()) != nullptr) {
            const auto* hdr = reinterpret_cast<const struct mach_header_64*>(_dyld_get_image_header(i));
            void* pDlopen = resolveSymbolInImageByHash(hdr, hashSymbol("_dlopen"));
            if (isHookedArm64Prologue(pDlopen)) return true;
        }
    }
    return false;
}

__attribute__((always_inline, visibility("hidden")))
inline bool checkLocalFridaPorts() noexcept {
#if PHUCVN_RASP_RELEASE_ONLY && defined(__aarch64__) && !TARGET_OS_SIMULATOR
    constexpr uint16_t kPorts[2] = { 27042, 27043 };
    for (uint16_t port : kPorts) {
        int err = 0;
        const int64_t fd = rawSyscall6(kSysSocket, AF_INET, SOCK_STREAM, 0, 0, 0, 0, &err);
        if (fd < 0) continue;

        (void)rawSyscall6(kSysFcntl, fd, F_SETFL, O_NONBLOCK, 0, 0, 0, &err);

        struct sockaddr_in addr{};
        addr.sin_len = sizeof(addr);
        addr.sin_family = AF_INET;
        addr.sin_port = htons(port);
        addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);

        const int64_t rc = rawSyscall6(
            kSysConnect,
            fd,
            reinterpret_cast<int64_t>(&addr),
            sizeof(addr),
            0, 0, 0,
            &err
        );
        (void)rawSyscall6(kSysClose, fd, 0, 0, 0, 0, 0, &err);

        if (rc == 0) {
            return true;
        }
    }
#endif
    return false;
}

__attribute__((always_inline, visibility("hidden")))
inline bool checkMachOSignatureAndCodeResources() noexcept {
#if PHUCVN_RASP_RELEASE_ONLY && !TARGET_OS_SIMULATOR
    const auto* hdr = reinterpret_cast<const struct mach_header_64*>(_dyld_get_image_header(0));
    if (!hdr || hdr->magic != MH_MAGIC_64) return true;

    bool hasCodeSig = false;
    bool cryptInvalid = false;

    const uint8_t* cmdPtr = reinterpret_cast<const uint8_t*>(hdr) + sizeof(struct mach_header_64);
    for (uint32_t i = 0; i < hdr->ncmds; ++i) {
        const auto* lc = reinterpret_cast<const struct load_command*>(cmdPtr);
        if (lc->cmdsize < sizeof(struct load_command)) break;
        if (lc->cmd == LC_CODE_SIGNATURE) {
            const auto* cs = reinterpret_cast<const struct linkedit_data_command*>(cmdPtr);
            hasCodeSig = (cs->datasize > 0);
        } else if (lc->cmd == LC_ENCRYPTION_INFO_64) {
            const auto* enc = reinterpret_cast<const struct encryption_info_command_64*>(cmdPtr);
            if constexpr (kRequireFairPlayCryptId) {
                if (enc->cryptid == 0) cryptInvalid = true;
            }
        }
        cmdPtr += lc->cmdsize;
    }

    if (!hasCodeSig || cryptInvalid) return true;

    @autoreleasepool {
        NSBundle* mainBundle = [NSBundle mainBundle];
        NSString* bundlePath = [mainBundle bundlePath];
        if (!bundlePath.length) return true;

        const auto codeSigPath = OBF_STR("_CodeSignature/CodeResources");
        NSString* resPath = [bundlePath stringByAppendingPathComponent:@(codeSigPath.c_str())];
        int err = 0;
        if (rawSyscall6(
                kSysAccess,
                reinterpret_cast<int64_t>(resPath.fileSystemRepresentation),
                R_OK, 0, 0, 0, 0, &err
            ) != 0) {
            return true;
        }
    }
#endif
    return false;
}

struct BaselineTextHash {
    std::array<uint8_t, CC_SHA256_DIGEST_LENGTH> digest{};
    bool initialized = false;
};

__attribute__((visibility("hidden")))
ProtectedValue<BaselineTextHash>& baselineHashStore() noexcept {
    static ProtectedValue<BaselineTextHash> store(BaselineTextHash{});
    return store;
}

std::atomic<bool> gWatchdogStarted{false};

// Duong kiem tra 1 (nhung inline vao constructor, bootstrap va watchdog)
__attribute__((always_inline, visibility("hidden")))
inline uint32_t inlinePathOneEvaluate(bool checkNetwork, bool trackTimingStreak) noexcept {
    volatile uint64_t s = 0x3105A1B2C3D4E5F6ULL;
    uint32_t state = (((s * s) + s) & 1ULL) == 0ULL ? 0x11u : 0x99u;
    uint32_t mask = 0;

    while (state != 0xFFu) {
        switch (state) {
            case 0x11u:
                if (checkSysctlTraced()) mask |= 0x01u;
                if (checkDebuggerExceptionPorts()) mask |= 0x02u;
                if (checkHardwareDebugRegisters()) mask |= 0x04u;
                state = 0x22u;
                break;
            case 0x22u:
                if (trackTimingStreak && checkTimingWithWatchdogStreak()) mask |= 0x08u;
                if (checkBlacklistedDyldImages()) mask |= 0x10u;
                if (checkSystemPrologues()) mask |= 0x20u;
                state = 0x33u;
                break;
            case 0x33u: {
                std::array<uint8_t, CC_SHA256_DIGEST_LENGTH> cur{};
                if (!computeMainTextSectionSha256(cur)) {
                    mask |= 0x40u;
                } else {
                    BaselineTextHash ref = baselineHashStore().get();
                    if (!ref.initialized) {
                        BaselineTextHash next{};
                        next.digest = cur;
                        next.initialized = true;
                        baselineHashStore().set(next);
                    } else if (std::memcmp(cur.data(), ref.digest.data(), cur.size()) != 0) {
                        mask |= 0x80u;
                    }
                    secureWipe(&ref, sizeof(ref));
                }
                secureWipe(cur.data(), cur.size());
                state = checkNetwork ? 0x44u : 0x55u;
                break;
            }
            case 0x44u:
                if (checkLocalFridaPorts()) mask |= 0x100u;
                state = 0x55u;
                break;
            case 0x55u:
                if (checkMachOSignatureAndCodeResources()) mask |= 0x200u;
                state = 0xFFu;
                break;
            default:
                mask |= 0x400u;
                state = 0xFFu;
                break;
        }
    }

    if (mask != 0u) {
        SilentTrap::shared().recordTamper(mask);
    }
    return mask;
}

__attribute__((constructor, used, visibility("hidden")))
void p3105_early_constructor() noexcept {
    enforcePtraceDenyAttach();
    (void)inlinePathOneEvaluate(false, false);
}

} // namespace

extern "C" void p3105_rasp_bootstrap(void) {
    enforcePtraceDenyAttach();
    (void)inlinePathOneEvaluate(false, false);

    bool expected = false;
    if (gWatchdogStarted.compare_exchange_strong(expected, true, std::memory_order_acq_rel)) {
        dispatch_queue_t q = dispatch_get_global_queue(QOS_CLASS_UTILITY, 0);
        dispatch_async(q, ^{
            while (true) {
                const uint32_t jitter = 4u + arc4random_uniform(5u);
                sleep(jitter);
                (void)inlinePathOneEvaluate(true, true);
            }
        });
    }
}

// Duong kiem tra 2: doc lap, inline truc tiep khi lay SHA-256 __TEXT,__text cho SecCoreBridge
extern "C" bool p3105_rasp_copy_text_hash_and_guard(
    uint8_t* outDigest32,
    uint32_t outLen,
    uint32_t* outMask
) {
    if (!outDigest32 || outLen < CC_SHA256_DIGEST_LENGTH) {
        if (outMask) *outMask = 0x800u;
        return false;
    }

    uint32_t mask = 0u;
    if (checkSysctlTraced()) mask |= 0x01u;
    if (checkDebuggerExceptionPorts()) mask |= 0x02u;
    if (checkHardwareDebugRegisters()) mask |= 0x04u;
    if (checkBlacklistedDyldImages()) mask |= 0x10u;
    if (checkSystemPrologues()) mask |= 0x20u;
    if (checkMachOSignatureAndCodeResources()) mask |= 0x200u;

    std::array<uint8_t, CC_SHA256_DIGEST_LENGTH> digest{};
    const bool hashed = computeMainTextSectionSha256(digest);
    if (!hashed) {
        mask |= 0x40u;
    }

    if (mask != 0u) {
        SilentTrap::shared().recordTamper(mask);
    }

    // Neu da bi danh dau tamper, am tham lam sai lech SHA-256 bang poisonDelta
    const uint64_t poison = SilentTrap::shared().poisonDelta();
    if (poison != 0ULL) {
        for (size_t i = 0; i < digest.size(); ++i) {
            digest[i] ^= static_cast<uint8_t>((poison >> ((i & 7u) * 8u)) & 0xFFu);
        }
    }

    std::memcpy(outDigest32, digest.data(), digest.size());
    secureWipe(digest.data(), digest.size());

    if (outMask) {
        *outMask = mask | (SilentTrap::shared().isCompromised() ? 0x1000u : 0u);
    }
    return hashed;
}

// Duong kiem tra 3: inline guard bo sung tai cac diem xac thuc ticket/license
extern "C" uint32_t p3105_rasp_inline_guard(void) {
    uint32_t mask = 0u;
    if (checkSysctlTraced()) mask |= 0x01u;
    if (checkDebuggerExceptionPorts()) mask |= 0x02u;
    if (checkSystemPrologues()) mask |= 0x20u;
    if (checkLocalFridaPorts()) mask |= 0x100u;
    if (mask != 0u) {
        SilentTrap::shared().recordTamper(mask);
    }
    return mask | (SilentTrap::shared().isCompromised() ? 0x1000u : 0u);
}
