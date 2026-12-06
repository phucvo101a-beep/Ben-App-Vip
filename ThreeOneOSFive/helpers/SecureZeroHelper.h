#ifndef SecureZeroHelper_h
#define SecureZeroHelper_h

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Volatile memory wipe guaranteed not to be elided by compiler dead-store elimination.
void p3105_secure_zero(void *ptr, size_t len);

#ifdef __cplusplus
}
#endif

#endif /* SecureZeroHelper_h */
