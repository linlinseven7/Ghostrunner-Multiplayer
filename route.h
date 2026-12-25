// Ghostrunner Multiplayer
#pragma once
#include <array>
#include "room-auth.h"

namespace trial {
constexpr int routePort = 438;
constexpr char routeKey[] = "grc-routes";
constexpr Id probeTimeout = 1500;

// Only completed probes and expired requests count in the success rate.
struct RouteSamples {
    struct Probe { Id sent{}; int ms = -1; };
    std::array<Probe, 20> probes{};
    unsigned cursor{};
    Id next{};
    void sent(Id now, bool testing) {
        probes[cursor++ % probes.size()] = {now, -1};
        next = now + (testing ? 300 : 1000);
    }
    void reply(Id stamp, Id now) {
        if (!stamp || now < stamp || now-stamp > probeTimeout) return;
        for (auto& sample : probes)
            if (sample.sent == stamp && sample.ms < 0) sample.ms = int(now-stamp);
    }
    struct Summary {
        int ping = -1, jitter = -1, received{}, sent{};
        Id last{};
    };
    Summary read(Id now) const {
        Summary out;
        int total = 0, delta = 0, previous = -1;
        for (unsigned i = 0; i < probes.size(); ++i) {
            const auto& sample = probes[(cursor+i) % probes.size()];
            if (!sample.sent || now-sample.sent > 30000) continue;
            if (sample.ms < 0 && now-sample.sent < probeTimeout) continue;
            ++out.sent;
            if (sample.ms < 0) continue;
            if (previous >= 0) delta += std::abs(previous-sample.ms);
            previous = sample.ms;
            out.last = sample.sent;
            ++out.received;
            total += sample.ms;
        }
        if (out.received) out.ping = total/out.received;
        if (out.received > 1) out.jitter = delta/(out.received-1);
        return out;
    }
};

// The owner gives a separate, random ticket to each authenticated guest on
// its normal Steam connection. A helper only copies opaque envelopes.
struct RouteTicket {
    Id guest{}, visit{};
    uint32 generation{};
    uint64 opened{};
    RoomSecret secret;
    BCRYPT_KEY_HANDLE key{};
    RouteTicket() = default;
    RouteTicket(const RouteTicket&) = delete;
    ~RouteTicket() { reset(); }
    void reset() {
        if (key) BCryptDestroyKey(key);
        key = nullptr;
        guest = visit = generation = opened = 0;
        SecureZeroMemory(secret.bytes,sizeof(secret.bytes));
    }
    bool install(Id id, Id token, std::string_view secret) {
        if (!id || !token || secret.size() != 32) return false;
        if (key && guest == id && visit == token && secret == this->secret.view()) return true;
        BCRYPT_KEY_HANDLE result{};
        if (BCryptGenerateSymmetricKey(BCRYPT_AES_GCM_ALG_HANDLE, &result, nullptr, 0,
            reinterpret_cast<PUCHAR>(const_cast<char*>(secret.data())), 32, 0) < 0) return false;
        reset();
        guest = id;
        visit = token;
        std::memcpy(this->secret.bytes,secret.data(),secret.size());
        key = result;
        return true;
    }

    // Concurrent tests can arrive out of order. Never accept the same
    // opening twice, or let an old request replace a more recent path.
    bool accept(uint32 next, bool join) {
        if (!next || (join && next <= generation)) return false;
        if (next > generation) {
            unsigned distance = next-generation;
            opened = distance < 64 ? opened << distance : 0;
            generation = next;
        }
        unsigned distance = generation-next;
        if (distance >= 64 || (opened & (1ull << distance))) return false;
        opened |= 1ull << distance;
        return true;
    }
};

struct RouteHeader {
    Id guest, helper;
    uint32 generation, channel;
    uint64 sequence;
};
static_assert(sizeof(RouteHeader) == 32);
constexpr size_t routeOverhead = sizeof(RouteHeader) + 16;

// Generation increments on the guest for each new path. Separate counters
// for ordered and transient traffic allow poses to overtake reliable data.
struct Tunnel {
    RouteTicket* ticket{};
    Id helper{};
    uint32 generation{};
    uint64 tx[2]{}, rx[2]{};

    bool transform(bool encrypt, const RouteHeader& header, std::string_view data, PUCHAR tag, PUCHAR out) const {
        BCRYPT_AUTHENTICATED_CIPHER_MODE_INFO auth;
        BCRYPT_INIT_AUTH_MODE_INFO(auth);
        uint32 nonce[] = {header.generation, header.channel, uint32(header.sequence)};
        auth.pbNonce = reinterpret_cast<PUCHAR>(nonce);
        auth.cbNonce = sizeof(nonce);
        auth.pbAuthData = reinterpret_cast<PUCHAR>(const_cast<RouteHeader*>(&header));
        auth.cbAuthData = sizeof(header);
        auth.pbTag = tag;
        auth.cbTag = 16;
        ULONG count{};
        auto input = reinterpret_cast<PUCHAR>(const_cast<char*>(data.data()));
        auto op = encrypt ? BCryptEncrypt : BCryptDecrypt;
        return ticket && ticket->key && !data.empty() && data.size() < 65536 &&
            op(ticket->key,input,ULONG(data.size()),&auth,nullptr,0,out,ULONG(data.size()),&count,0) >= 0 &&
            count == data.size();
    }

    bool seal(bool owner, bool reliable, std::string_view message, std::string& packet) {
        if (!ticket || !generation || tx[reliable] >= UINT32_MAX) return false;
        RouteHeader h{ticket->guest,helper,generation,uint32(owner)*2u+uint32(reliable),++tx[reliable]};
        packet.assign(reinterpret_cast<const char*>(&h),sizeof(h));
        packet.resize(routeOverhead + message.size());
        auto ptr = reinterpret_cast<PUCHAR>(packet.data());
        return transform(true,h,message,ptr+sizeof(h),ptr+routeOverhead);
    }
    bool open(bool owner, bool reliable, std::string_view packet, std::string& message) {
        if (!ticket || packet.size() <= routeOverhead || packet.size() > 65536) return false;
        RouteHeader h{};
        std::memcpy(&h,packet.data(),sizeof(h));
        if (h.guest != ticket->guest || h.helper != helper || h.generation != generation ||
            h.channel != uint32(!owner)*2u+uint32(reliable) || h.sequence > UINT32_MAX) return false;
        auto tag = reinterpret_cast<PUCHAR>(const_cast<char*>(packet.data()+sizeof(h)));
        message.resize(packet.size()-routeOverhead);
        if (!transform(false,h,packet.substr(routeOverhead),tag,reinterpret_cast<PUCHAR>(message.data()))) return false;
        if (h.sequence <= rx[reliable]) {
            message.clear();
            return !reliable;
        }
        if (reliable && h.sequence != rx[1]+1) return false;
        rx[reliable] = h.sequence;
        return true;
    }
};

struct RouteInfo {
    SteamNetworkingPOPID pop{};
    const char* kind = "steam";
    bool known{};
    bool update(const SteamNetConnectionInfo_t& info) {
        const char* next = info.m_idPOPRelay ? "sdr" :
            info.m_addrRemote.IsIPv6AllZeros() ? "steam" : "direct";
        if (known && info.m_idPOPRelay == pop && !std::strcmp(kind,next)) return false;
        pop = info.m_idPOPRelay;
        kind = next;
        known = true;
        return true;
    }
};
} // namespace trial
