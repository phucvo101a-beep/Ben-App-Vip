#pragma once

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Initializes early runtime guards and starts the background RASP watchdog.
void p3105_rasp_bootstrap(void);

/// Independent inline guard + __TEXT,__text SHA-256 extraction into a caller-provided 32-byte buffer.
/// On tamper detection, mixes SilentTrap poison into outDigest32 and records violation bits in outMask.
bool p3105_rasp_copy_text_hash_and_guard(
    uint8_t* outDigest32,
    uint32_t outLen,
    uint32_t* outMask
);

/// Secondary independent inline guard for license and verification call sites.
uint32_t p3105_rasp_inline_guard(void);

#ifdef __cplusplus
}
#endif
