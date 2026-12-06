#pragma once

#include "ObfuscatedString.hpp"

#include <array>
#include <cstddef>
#include <cstdint>
#include <os/lock.h>
#include <stdlib.h>
#include <type_traits>

namespace phucvn::hardening {

__attribute__((visibility("hidden")))
std::uint64_t currentPoisonDelta() noexcept;

template <typename T>
class ProtectedValue {
    static_assert(std::is_trivially_copyable_v<T>, "ProtectedValue<T> requires trivially copyable type");

public:
    __attribute__((always_inline, visibility("hidden")))
    explicit ProtectedValue(const T& initial = T{}) noexcept {
        set(initial);
    }

    __attribute__((always_inline, visibility("hidden")))
    ~ProtectedValue() noexcept {
        os_unfair_lock_lock(&lock_);
        secureWipe(shareA_.data(), shareA_.size());
        secureWipe(shareB_.data(), shareB_.size());
        secureWipe(&sessionNonce_, sizeof(sessionNonce_));
        os_unfair_lock_unlock(&lock_);
    }

    ProtectedValue(const ProtectedValue&) = delete;
    ProtectedValue& operator=(const ProtectedValue&) = delete;

    __attribute__((always_inline, visibility("hidden")))
    void set(const T& value) noexcept {
        std::array<std::uint8_t, sizeof(T)> raw{};
        std::array<std::uint8_t, sizeof(T)> mask{};
        __builtin_memcpy(raw.data(), &value, sizeof(T));

        os_unfair_lock_lock(&lock_);
        arc4random_buf(&sessionNonce_, sizeof(sessionNonce_));
        arc4random_buf(mask.data(), mask.size());

        const std::uint64_t twist = mixNonce(sessionNonce_);
        for (std::size_t i = 0; i < sizeof(T); ++i) {
            const std::uint8_t k = static_cast<std::uint8_t>((twist >> ((i & 7u) * 8u)) ^ (i * 29u));
            shareA_[i] = mask[i];
            shareB_[i] = raw[i] ^ mask[i] ^ k;
        }
        os_unfair_lock_unlock(&lock_);

        secureWipe(raw.data(), raw.size());
        secureWipe(mask.data(), mask.size());
    }

    __attribute__((always_inline, visibility("hidden")))
    T get() noexcept {
        std::array<std::uint8_t, sizeof(T)> raw{};
        std::array<std::uint8_t, sizeof(T)> nextMask{};

        os_unfair_lock_lock(&lock_);
        const std::uint64_t twist = mixNonce(sessionNonce_);
        const std::uint64_t poison = currentPoisonDelta();

        for (std::size_t i = 0; i < sizeof(T); ++i) {
            const std::uint8_t k = static_cast<std::uint8_t>((twist >> ((i & 7u) * 8u)) ^ (i * 29u));
            const std::uint8_t p = static_cast<std::uint8_t>((poison >> ((i & 7u) * 8u)) & 0xFFu);
            raw[i] = shareA_[i] ^ shareB_[i] ^ k ^ p;
        }

        arc4random_buf(&sessionNonce_, sizeof(sessionNonce_));
        arc4random_buf(nextMask.data(), nextMask.size());
        const std::uint64_t nextTwist = mixNonce(sessionNonce_);
        for (std::size_t i = 0; i < sizeof(T); ++i) {
            const std::uint8_t nk = static_cast<std::uint8_t>((nextTwist >> ((i & 7u) * 8u)) ^ (i * 29u));
            shareA_[i] = nextMask[i];
            shareB_[i] = raw[i] ^ nextMask[i] ^ nk;
        }
        os_unfair_lock_unlock(&lock_);

        T out{};
        __builtin_memcpy(&out, raw.data(), sizeof(T));
        secureWipe(raw.data(), raw.size());
        secureWipe(nextMask.data(), nextMask.size());
        return out;
    }

private:
    __attribute__((always_inline, visibility("hidden")))
    static std::uint64_t mixNonce(std::uint64_t x) noexcept {
        x ^= 0xA0761D6478BD642FULL;
        x *= 0xE7037ED1A0B428DBULL;
        return x ^ (x >> 32);
    }

    os_unfair_lock lock_ = OS_UNFAIR_LOCK_INIT;
    std::uint64_t sessionNonce_ = 0;
    std::array<std::uint8_t, sizeof(T)> shareA_{};
    std::array<std::uint8_t, sizeof(T)> shareB_{};
};

template <std::size_t MaxBytes>
class ProtectedBuffer {
public:
    __attribute__((visibility("hidden")))
    ProtectedBuffer() noexcept = default;

    __attribute__((visibility("hidden")))
    ~ProtectedBuffer() noexcept {
        clear();
    }

    ProtectedBuffer(const ProtectedBuffer&) = delete;
    ProtectedBuffer& operator=(const ProtectedBuffer&) = delete;

    __attribute__((visibility("hidden")))
    bool store(const void* data, std::size_t len) noexcept {
        if (!data || len > MaxBytes) return false;
        const auto* src = static_cast<const std::uint8_t*>(data);

        os_unfair_lock_lock(&lock_);
        arc4random_buf(&nonce_, sizeof(nonce_));
        arc4random_buf(shareA_.data(), MaxBytes);
        for (std::size_t i = 0; i < MaxBytes; ++i) {
            const std::uint8_t b = (i < len) ? src[i] : 0u;
            const std::uint8_t k = static_cast<std::uint8_t>((nonce_ >> ((i & 7u) * 8u)) ^ (i * 43u));
            shareB_[i] = b ^ shareA_[i] ^ k;
        }
        lengthEnc_ = len ^ (nonce_ & 0xFFFFULL);
        os_unfair_lock_unlock(&lock_);
        return true;
    }

    template <typename Fn>
    __attribute__((always_inline, visibility("hidden")))
    auto withDecryptedSecret(Fn&& fn) noexcept {
        std::array<std::uint8_t, MaxBytes> stackBuf{};
        std::array<std::uint8_t, MaxBytes> nextMask{};
        std::size_t plainLen = 0;

        os_unfair_lock_lock(&lock_);
        plainLen = lengthEnc_ ^ (nonce_ & 0xFFFFULL);
        if (plainLen > MaxBytes) plainLen = 0;

        const std::uint64_t poison = currentPoisonDelta();
        for (std::size_t i = 0; i < plainLen; ++i) {
            const std::uint8_t k = static_cast<std::uint8_t>((nonce_ >> ((i & 7u) * 8u)) ^ (i * 43u));
            const std::uint8_t p = static_cast<std::uint8_t>((poison >> ((i & 7u) * 8u)) & 0xFFu);
            stackBuf[i] = shareA_[i] ^ shareB_[i] ^ k ^ p;
        }

        std::uint64_t nextNonce = 0;
        arc4random_buf(&nextNonce, sizeof(nextNonce));
        arc4random_buf(nextMask.data(), MaxBytes);
        for (std::size_t i = 0; i < MaxBytes; ++i) {
            const std::uint8_t b = (i < plainLen) ? stackBuf[i] : 0u;
            const std::uint8_t nk = static_cast<std::uint8_t>((nextNonce >> ((i & 7u) * 8u)) ^ (i * 43u));
            shareA_[i] = nextMask[i];
            shareB_[i] = b ^ nextMask[i] ^ nk;
        }
        nonce_ = nextNonce;
        lengthEnc_ = plainLen ^ (nextNonce & 0xFFFFULL);
        os_unfair_lock_unlock(&lock_);

        if constexpr (std::is_void_v<decltype(fn(stackBuf.data(), plainLen))>) {
            fn(stackBuf.data(), plainLen);
            secureWipe(stackBuf.data(), stackBuf.size());
            secureWipe(nextMask.data(), nextMask.size());
        } else {
            auto res = fn(stackBuf.data(), plainLen);
            secureWipe(stackBuf.data(), stackBuf.size());
            secureWipe(nextMask.data(), nextMask.size());
            return res;
        }
    }

    __attribute__((visibility("hidden")))
    void clear() noexcept {
        os_unfair_lock_lock(&lock_);
        secureWipe(shareA_.data(), shareA_.size());
        secureWipe(shareB_.data(), shareB_.size());
        secureWipe(&nonce_, sizeof(nonce_));
        lengthEnc_ = 0;
        os_unfair_lock_unlock(&lock_);
    }

private:
    os_unfair_lock lock_ = OS_UNFAIR_LOCK_INIT;
    std::uint64_t nonce_ = 0;
    std::size_t lengthEnc_ = 0;
    std::array<std::uint8_t, MaxBytes> shareA_{};
    std::array<std::uint8_t, MaxBytes> shareB_{};
};

} // namespace phucvn::hardening
