// Ghostrunner Multiplayer
#pragma once
#include <windows.h>
#include <algorithm>
#include <charconv>
#include <deque>
#include <utility>
#include "lobby.h"

namespace trial {
inline bool controlCharacter(wchar_t ch) {
    return ch < 32 || (ch >= 127 && ch <= 159) || ch == 0x061c || ch == 0x200e || ch == 0x200f ||
           (ch >= 0x2028 && ch <= 0x202e) || (ch >= 0x2066 && ch <= 0x2069) || ch == 0xfeff;
}

// Listing records have fields after the name. An info event ends with the raw name.
inline bool nickname(char (&name)[97], const char* input, bool allowPipe = false) {
    if (!input || !*input) return false;
    wchar_t text[256];
    if (!MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, input, -1, text, 256)) return false;
    int n = 0;
    for (int i = 0; text[i] && n < 30; ++i) {
        wchar_t ch = text[i];
        if (controlCharacter(ch) || (ch == ' ' && !n)) continue;
        text[n++] = !allowPipe && ch == L'|' ? L'\uff5c' : ch;
    }
    if (n && text[n-1] >= 0xd800 && text[n-1] <= 0xdbff) --n;
    text[n] = 0;
    return n && WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, text, -1, name, sizeof(name), nullptr, nullptr);
}

inline bool memberLocation(std::string_view value) {
    const auto mode = field(value);
    if (mode == "menu" || mode == "loading") return value == "0";
    Room target;
    return parseTarget(mode, value, target);
}

constexpr int maxChatBytes = 240;
inline bool validChat(std::string_view value) {
    if (value.empty() || value.size() > maxChatBytes) return false;
    wchar_t text[maxChatBytes];
    int length = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, value.data(), int(value.size()), text, maxChatBytes);
    bool visible = false;
    for (int i = 0; i < length; ++i) {
        if (controlCharacter(text[i])) return false;
        const wchar_t ch = text[i];
        if (ch != ' ' && ch != 0xa0 && ch != 0x1680 && (ch < 0x2000 || ch > 0x200a) &&
            ch != 0x202f && ch != 0x205f && ch != 0x3000) visible = true;
    }
    return visible;
}

// All producers and the Lua reader run on the game thread. The Steam callbacks
// only stage connection handles, never records. The gameplay slot is independent.
class RoomEvents {
    struct Member {
        Id id{};
        std::string name, location;
        int build{};
    } self, peer;
    enum class Type : std::uint32_t { Location = 1, Chat };
    static constexpr std::uint32_t magic = 0x324d4f52; // ROM2 on Win64
    struct Header {
        std::uint32_t marker;
        Type type;
        Id lobby, sender, stamp, sequence;
    };
    static_assert(sizeof(Header) == 40);
    static constexpr size_t capacity = 64;
    static constexpr Id sendInterval = 500, receiveInterval = 250;
    Id room{}, sendStamp{}, receiveStamp{}, sent{}, received{};
    Id nextSend{}, nextReceive{};
    bool pending = false;
    std::deque<std::string> events;

    void enqueue(std::string line) {
        // One clear and one update per seat are reserved. On a stalled Lua
        // reader keep the latest 64 records without evicting either identity.
        if (events.size() == capacity) {
            auto oldest = std::find_if(events.begin(), events.end(), [](const auto& event) {
                return event.compare(0, 5, "chat|") == 0;
            });
            events.erase(oldest);
        }
        events.push_back(std::move(line));
    }

    void info(const Member& user) {
        if (!user.id || user.location.empty()) return;
        std::string_view prefix = &user == &self ? "info|self|" : "info|peer|";
        std::string line(prefix);
        line += std::to_string(user.id) + "|" + std::to_string(user.build) + "|" + user.location + "|" + user.name + "\n";
        for (auto& queued : events) {
            if (queued.compare(0, prefix.size(), prefix) == 0) {
                queued = std::move(line);
                return;
            }
        }
        enqueue(std::move(line));
    }

    static std::string displayName(Id id, const char* steamName) {
        char name[97];
        return nickname(name, steamName, true) ? std::string(name) : std::to_string(id);
    }

    template<class Send>
    bool publish(Type type, std::string_view value, Send send) {
        Header header{magic, type, room, self.id, sendStamp, sent + 1};
        std::string packet(reinterpret_cast<const char*>(&header), sizeof(header));
        packet.append(value);
        if (!send(packet)) return false;
        ++sent;
        return true;
    }

public:
    void leave() {
        *this = RoomEvents{};
        events.emplace_back("clear|all\n");
    }

    void enter(Id lobby, Id id, const char* name, int build) {
        leave();
        room = lobby;
        self = {id, displayName(id, name), "loading|0", build};
        info(self);
    }

    void disconnect() {
        const bool clearAll = !events.empty() && events.front() == "clear|all\n";
        events.clear();
        events.emplace_back(clearAll ? "clear|all\n" : "clear|peer\n");
        peer = Member{};
        info(self);
    }

    bool connect(Id id, const Handshake& handshake, const char* name) {
        if (!room || !self.id || !id || id == self.id || peer.id ||
            !handshake.verifiedAt || !handshake.sentAt || !handshake.peerStamp) return false;
        peer = {id, displayName(id, name), {}};
        sendStamp = handshake.peerStamp;
        receiveStamp = handshake.sentAt;
        sent = received = nextSend = nextReceive = 0;
        pending = true;
        info(self);
        return true;
    }

    void refreshName(Id id, const char* name, bool force = false) {
        Member& user = id == self.id ? self : peer;
        if (!id || id != user.id) return;
        auto display = displayName(id, name);
        if (!force && display == user.name) return;
        user.name = std::move(display);
        info(user);
    }

    bool peerLoading() const { return peer.location == "loading|0"; }
    bool peerInMenu() const { return peer.location == "menu|0"; }

    bool member(std::string_view location) {
        if (!room || !memberLocation(location)) return false;
        if (self.location != location) {
            self.location = location;
            pending = true;
            info(self);
        }
        return true;
    }

    template<class Send>
    bool flushMember(Send send) {
        if (!peer.id) return false;
        if (pending) {
            const auto location = std::to_string(self.build) + "|" + self.location;
            pending = !publish(Type::Location, location, send);
        }
        return !pending;
    }

    template<class Send>
    bool chat(std::string_view text, Id now, Send send) {
        // Allow a burst of four, then refill one slot every 500 ms.
        if (nextSend > now + 3 * sendInterval || !validChat(text) || !flushMember(send) ||
            !publish(Type::Chat, text, send)) return false;
        nextSend = std::max(now, nextSend) + sendInterval;
        return true;
    }

    bool receive(std::string_view packet, bool reliable, Id now) {
        if (!peer.id || !reliable || packet.size() <= sizeof(Header) ||
            packet.size() > sizeof(Header) + maxChatBytes) return false;
        Header header{};
        std::memcpy(&header, packet.data(), sizeof(header));
        if (header.marker != magic) return false;
        // Stale reliable messages from an earlier lobby or link have no effect.
        if (header.lobby != room || header.sender != peer.id || header.stamp != receiveStamp ||
            header.sequence <= received) return true;
        if (header.sequence != received + 1) return false;
        packet.remove_prefix(sizeof(header));
        if (header.type == Type::Location) {
            int build{};
            const auto version = field(packet);
            if (version.empty() || version.front() == '0') return false;
            const auto end = version.data() + version.size();
            auto parsed = std::from_chars(version.data(), end, build);
            if (parsed.ec != std::errc{} || parsed.ptr != end || build <= 0 ||
                (peer.build && build != peer.build) || !memberLocation(packet)) return false;
            if (peer.location != packet) {
                peer.build = build;
                peer.location = packet;
                info(peer);
            }
        } else if (header.type == Type::Chat) {
            if (peer.location.empty() || !validChat(packet)) return false;
            // Steam may deliver a delayed batch together after a level load.
            if (nextReceive <= now + (capacity - 1) * receiveInterval) {
                enqueue("chat|" + std::string(packet) + "\n");
                nextReceive = std::max(now, nextReceive) + receiveInterval;
            }
        } else return false;
        ++received;
        return true;
    }

    template<class Write>
    bool take(Write write) {
        if (events.empty() || !write(events.front())) return false;
        events.pop_front();
        return true;
    }
};
} // namespace trial
