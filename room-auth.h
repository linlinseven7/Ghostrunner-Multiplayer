// Ghostrunner Multiplayer
#pragma once
#include <windows.h>
#include <bcrypt.h>
#include <string_view>
#include <utility>
#include "lobby.h"

namespace trial {
// R5 members may take over a room whose password changed while they were
// connected. Only the room-specific HMAC key travels on the verified Steam
// link, never the new password, and neither belongs in Steam lobby metadata.
struct RoomSecret {
    UCHAR bytes[32]{};
    ~RoomSecret() { SecureZeroMemory(bytes, sizeof(bytes)); }
    std::string_view view() const { return {reinterpret_cast<const char*>(bytes), sizeof(bytes)}; }
    bool derive(std::string_view password, const char* label) {
        if (password.empty() || password.size() > UINT32_MAX || !isLabel(label)) return false;
        const std::string scope = std::string("GRC-R5|") + label;
        return BCryptHash(BCRYPT_HMAC_SHA256_ALG_HANDLE, reinterpret_cast<PUCHAR>(const_cast<char*>(password.data())),
                          static_cast<ULONG>(password.size()), reinterpret_cast<PUCHAR>(const_cast<char*>(scope.data())),
                          static_cast<ULONG>(scope.size()), bytes, sizeof(bytes)) >= 0;
    }
};

// Keep the keyed HMAC state for the lifetime of this lobby, including a change
// of owner. Each proof still uses a fresh transcript and a separate hash.
class RoomKey {
    BCRYPT_HASH_HANDLE handle = nullptr;
public:
    RoomKey() = default;
    RoomKey(const RoomKey&) = delete;
    RoomKey& operator=(const RoomKey&) = delete;
    ~RoomKey() { clear(); }

    void clear() {
        if (handle) BCryptDestroyHash(handle);
        handle = nullptr;
    }
    bool empty() const { return !handle; }
    void swap(RoomKey& other) { std::swap(handle, other.handle); }
    bool setPassword(std::string_view password, const char* label) {
        if (password.empty()) return set({});
        RoomSecret secret;
        return secret.derive(password, label) && set(secret.view());
    }
    bool set(std::string_view password) {
        clear();
        if (password.empty()) return true;
        if (password.size() > UINT32_MAX) return false;
        auto* bytes = reinterpret_cast<PUCHAR>(const_cast<char*>(password.data()));
        return BCryptCreateHash(BCRYPT_HMAC_SHA256_ALG_HANDLE, &handle, nullptr, 0, bytes,
                                static_cast<ULONG>(password.size()), 0) >= 0;
    }
    bool sign(PUCHAR data, ULONG size, UCHAR* digest) const {
        BCRYPT_HASH_HANDLE proof = nullptr;
        if (!handle || BCryptDuplicateHash(handle, &proof, nullptr, 0, 0) < 0) return false;
        const bool ok = BCryptHashData(proof, data, size, 0) >= 0 && BCryptFinishHash(proof, digest, 32, 0) >= 0;
        BCryptDestroyHash(proof);
        return ok;
    }
};

// One instance per authenticated Steam link in a locked room. Pass only reliable
// messages here until ready, then start the normal Ping/Pong/Confirm handshake.
struct RoomAuth {
    bool started = false;
    bool ready = false;
    bool rejected = false;

private:
    enum class Kind : std::uint32_t { Challenge = 1, Proof, Accept, Reject };
    struct Packet {
        std::uint32_t magic = 0x37415247; // GRA7, Win64 little endian
        Kind kind = Kind::Challenge;
        Id lobby{}, owner{}, guest{};
        UCHAR data[32]{};
    } challenge;
    static_assert(sizeof(Packet) == 64);
    enum class Waiting { None, Challenge, Proof, Answer } waiting = Waiting::None;

    // Include both nonces and a direction tag. Even a repeated host challenge
    // cannot reuse an earlier acceptance against a new guest connection.
    struct Transcript {
        Packet request;
        UCHAR guestNonce[16];
    } transcript{};
    static_assert(sizeof(Transcript) == 80);

    bool sign(Kind kind, const RoomKey& key, UCHAR* digest) {
        transcript.request = challenge;
        transcript.request.kind = kind;
        return key.sign(reinterpret_cast<PUCHAR>(&transcript), sizeof(transcript), digest);
    }

    static bool equal(const UCHAR* a, const UCHAR* b) {
        volatile unsigned diff = 0;
        for (int i = 0; i < 32; ++i) diff |= a[i] ^ b[i];
        return diff == 0;
    }

public:
    template<class Send>
    bool start(bool host, Id lobby, Id owner, Id guest, const RoomKey& key, Send send) {
        if (started || !lobby || !owner || !guest || owner == guest || key.empty())
            return false;
        started = true;
        challenge.lobby = lobby;
        challenge.owner = owner;
        challenge.guest = guest;
        if (!host) {
            waiting = Waiting::Challenge;
            return true;
        }
        if (BCryptGenRandom(nullptr, challenge.data, 32, BCRYPT_USE_SYSTEM_PREFERRED_RNG) < 0 ||
            !send(&challenge, sizeof(challenge))) return false;
        waiting = Waiting::Proof;
        return true;
    }

    template<class Send>
    bool receive(const void* bytes, size_t size, const RoomKey& key, Send send) {
        const auto expected = waiting;
        waiting = Waiting::None; // A failed attempt consumes the challenge.
        if (!bytes || key.empty() || expected == Waiting::None) return false;
        struct Proof { Packet packet; UCHAR nonce[16]; };
        static_assert(sizeof(Proof) == 80);
        if (size != (expected == Waiting::Proof ? sizeof(Proof) : sizeof(Packet))) return false;
        Packet incoming;
        std::memcpy(&incoming, bytes, sizeof(incoming));
        if (incoming.magic != challenge.magic || incoming.lobby != challenge.lobby ||
            incoming.owner != challenge.owner || incoming.guest != challenge.guest) return false;
        if (expected == Waiting::Challenge) {
            if (incoming.kind != Kind::Challenge) return false;
            challenge = incoming;
            Proof proof{challenge, {}};
            proof.packet.kind = Kind::Proof;
            if (BCryptGenRandom(nullptr, proof.nonce, sizeof(proof.nonce), BCRYPT_USE_SYSTEM_PREFERRED_RNG) < 0)
                return false;
            std::memcpy(transcript.guestNonce, proof.nonce, sizeof(proof.nonce));
            if (!sign(Kind::Proof, key, proof.packet.data) || !send(&proof, sizeof(proof))) return false;
            waiting = Waiting::Answer;
            return true;
        }
        if (expected == Waiting::Proof) {
            if (incoming.kind != Kind::Proof) return false;
            std::memcpy(transcript.guestNonce, static_cast<const UCHAR*>(bytes) + sizeof(Packet), sizeof(transcript.guestNonce));
            Packet answer = challenge;
            UCHAR digest[32];
            if (!sign(Kind::Proof, key, digest)) return false;
            if (!equal(digest, incoming.data)) {
                rejected = true;
                answer.kind = Kind::Reject;
                send(&answer, sizeof(answer));
                return false;
            }
            answer.kind = Kind::Accept;
            ready = sign(Kind::Accept, key, answer.data) && send(&answer, sizeof(answer));
            return ready;
        }
        if (incoming.kind == Kind::Reject) {
            rejected = equal(challenge.data, incoming.data);
            return false;
        }
        UCHAR digest[32];
        ready = incoming.kind == Kind::Accept && sign(Kind::Accept, key, digest) && equal(digest, incoming.data);
        return ready;
    }
};
} // namespace trial
