#pragma once

#ifndef __STDC_WANT_LIB_EXT1__
#define __STDC_WANT_LIB_EXT1__ 1
#endif

#include <array>
#include <cstddef>
#include <cstdint>
#include <string.h>

namespace phucvn::hardening {

__attribute__((always_inline, visibility("hidden")))
inline void secureWipe(void* ptr, std::size_t len) noexcept {
    if (!ptr || len == 0) return;
#if defined(__APPLE__)
    (void)memset_s(ptr, len, 0, len);
#else
    volatile std::uint8_t* p = static_cast<volatile std::uint8_t*>(ptr);
    while (len--) {
        *p++ = 0;
    }
#endif
    __asm__ __volatile__("" : : "r"(ptr) : "memory");
}

namespace detail {

constexpr std::uint64_t fnv1a64(
    const char* s,
    std::size_t len,
    std::uint64_t seed = 0xCBF29CE484222325ULL
) noexcept {
    std::uint64_t h = seed;
    for (std::size_t i = 0; i < len; ++i) {
        h ^= static_cast<std::uint8_t>(s[i]);
        h *= 0x100000001B3ULL;
    }
    return h;
}

constexpr std::uint64_t splitmix64(std::uint64_t& x) noexcept {
    std::uint64_t z = (x += 0x9E3779B97F4A7C15ULL);
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9ULL;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EBULL;
    return z ^ (z >> 31);
}

constexpr std::uint8_t rotl8(std::uint8_t v, unsigned s) noexcept {
    s &= 7u;
    return s == 0 ? v : static_cast<std::uint8_t>((v << s) | (v >> (8u - s)));
}

constexpr std::uint8_t rotr8(std::uint8_t v, unsigned s) noexcept {
    s &= 7u;
    return s == 0 ? v : static_cast<std::uint8_t>((v >> s) | (v << (8u - s)));
}

template <std::size_t N, std::uint64_t Seed>
struct CompileTimeCipher {
    std::array<std::uint8_t, N> data{};

    consteval CompileTimeCipher(const char (&plain)[N]) noexcept {
        std::uint64_t state = Seed ^ (N * 0x517CC1B727220A95ULL);
        for (std::size_t i = 0; i < N; ++i) {
            const std::uint64_t k = splitmix64(state);
            const std::uint8_t k0 = static_cast<std::uint8_t>(k & 0xFFu);
            const std::uint8_t k1 = static_cast<std::uint8_t>((k >> 8) & 0xFFu);
            const unsigned rot = static_cast<unsigned>(((k >> 16) % 7u) + 1u);
            std::uint8_t c = static_cast<std::uint8_t>(plain[i]) ^ k0;
            c = rotl8(c, rot);
            c ^= static_cast<std::uint8_t>(k1 + static_cast<std::uint8_t>(i * 13u));
            data[i] = c;
        }
    }
};

} // namespace detail

template <std::size_t N, std::uint64_t Seed>
class StackPlaintext {
public:
    __attribute__((always_inline, visibility("hidden")))
    explicit StackPlaintext(const detail::CompileTimeCipher<N, Seed>& cipher) noexcept {
        std::uint64_t state = Seed ^ (N * 0x517CC1B727220A95ULL);
        // Opaque predicate: (x * x + x) & 1 == 0 holds for every 64-bit integer
        volatile std::uint64_t opaque = ((Seed * Seed) + Seed) & 1ULL;
        for (std::size_t i = 0; i < N; ++i) {
            const std::uint64_t k = detail::splitmix64(state);
            const std::uint8_t k0 = static_cast<std::uint8_t>(k & 0xFFu);
            const std::uint8_t k1 = static_cast<std::uint8_t>((k >> 8) & 0xFFu);
            const unsigned rot = static_cast<unsigned>(((k >> 16) % 7u) + 1u);
            std::uint8_t b = cipher.data[i];
            if (opaque == 0ULL) {
                b ^= static_cast<std::uint8_t>(k1 + static_cast<std::uint8_t>(i * 13u));
                b = detail::rotr8(b, rot);
                b ^= k0;
            } else {
                b ^= 0xFFu;
            }
            buf_[i] = static_cast<char>(b);
        }
        buf_[N - 1] = '\0';
    }

    __attribute__((always_inline, visibility("hidden")))
    ~StackPlaintext() noexcept {
        secureWipe(buf_, sizeof(buf_));
    }

    StackPlaintext(const StackPlaintext&) = delete;
    StackPlaintext& operator=(const StackPlaintext&) = delete;

    __attribute__((always_inline, visibility("hidden")))
    const char* c_str() const noexcept {
        return buf_;
    }

    __attribute__((always_inline, visibility("hidden")))
    constexpr std::size_t length() const noexcept {
        return N > 0 ? N - 1 : 0;
    }

private:
    char buf_[N]{};
};

} // namespace phucvn::hardening

#define PHUCVN_BUILD_SEED(counter_val, line_val) \
    (phucvn::hardening::detail::fnv1a64(__TIME__ __FILE__, sizeof(__TIME__ __FILE__) - 1) ^ \
     (static_cast<std::uint64_t>(counter_val) * 0x9E3779B97F4A7C15ULL) ^ \
     (static_cast<std::uint64_t>(line_val) * 0xBF58476D1CE4E5B9ULL))

#define OBF_STR(lit) \
    ([&]() __attribute__((always_inline)) { \
        constexpr std::uint64_t _seed = PHUCVN_BUILD_SEED(__COUNTER__, __LINE__); \
        static constexpr phucvn::hardening::detail::CompileTimeCipher<sizeof(lit), _seed> _enc(lit); \
        return phucvn::hardening::StackPlaintext<sizeof(lit), _seed>(_enc); \
    }())
