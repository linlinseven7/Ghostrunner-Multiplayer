// Ghostrunner Multiplayer
#pragma once
#include <cstdint>
#include <cstring>
#include <cstdio>
#include <string>
#include <string_view>

namespace trial {
constexpr int slots = 4;
constexpr int maxRooms = 50;
constexpr char protocol[] = "GRC-Play-8-9002517-R5";
using Id = std::uint64_t;

struct Room {
    Id lobby = 0, owner = 0;
    char label[10]{}, nickname[97]{};
    int count = 0, capacity = slots;
    std::string title, mode = "any", access = "public";
    int level = 0, ping = -1;
    bool locked = false, share = true, late = true, consoles = true, pickups = true, active = false;
    bool collisions = false, panels = false, countdown = false, timeballs = false, teleport = false;

    bool full() const { return count >= capacity; }

    bool validRuleMode() const {
        // An active room advertises its live map, which can differ from the creation mode.
        return active || mode == "killrun" || (!countdown && !timeballs);
    }

    bool sameRound(const Room& other) const {
        return share == other.share &&
               consoles == other.consoles && pickups == other.pickups && collisions == other.collisions &&
               panels == other.panels && countdown == other.countdown && timeballs == other.timeballs;
    }

    void copyRound(const Room& other) {
        share = other.share;
        consoles = other.consoles;
        pickups = other.pickups;
        collisions = other.collisions;
        panels = other.panels;
        countdown = other.countdown;
        timeballs = other.timeballs;
    }

    bool sameRoom(const Room& other) const {
        return lobby == other.lobby && owner == other.owner && !std::strcmp(label, other.label) &&
               title == other.title && capacity == other.capacity && access == other.access && locked == other.locked &&
               late == other.late && teleport == other.teleport && sameRound(other);
    }

    bool sameSettings(const Room& other) const {
        return sameRoom(other) && mode == other.mode && level == other.level && active == other.active;
    }

    std::string rules() const {
        return access + (collisions ? "|collision" : "") + (panels ? "|panel" : "") +
               (countdown ? "|countdown" : "") + (timeballs ? "|timeball" : "") +
               (teleport ? "|teleport" : "") +
               "|" + (share ? "1" : "0") + "|" + (late ? "1" : "0") +
               "|" + (consoles ? "1" : "0") + "|" + (pickups ? "1" : "0");
    }

    std::string settings() const {
        return mode + "|" + std::to_string(level) + "|" + rules() +
               "|" + (locked ? "1" : "0") + "|" + (active ? "1" : "0");
    }

    std::string record() const {
        return std::string(label) + "|" + nickname + "|" + std::to_string(count) + "|" + title + "|" + mode +
               "|" + std::to_string(level) + "|" + (locked ? "1" : "0") + "|" + std::to_string(ping) +
               "|" + rules() + "|" + (active ? "1" : "0") + "|" + std::to_string(capacity);
    }
};

inline bool isLabel(const char* text) {
    return text && std::strlen(text) == 9 && std::strncmp(text, "GR-", 3) == 0 &&
           std::strspn(text + 3, "0123456789ABCDEF") == 6;
}

inline bool decimalId(const char* text, Id& id) {
    if (!text || !*text || *text == '0') return false;
    Id value = 0;
    for (const char* p = text; *p; ++p) {
        if (*p < '0' || *p > '9') return false;
        unsigned digit = *p - '0';
        if (value > (UINT64_MAX - digit) / 10) return false;
        value = value * 10 + digit;
    }
    id = value;
    return true;
}

inline std::string_view field(std::string_view& fields) {
    const auto end = fields.find('|');
    if (end == std::string_view::npos) return {};
    auto result = fields.substr(0, end);
    fields.remove_prefix(end + 1);
    return result;
}

inline bool parseLevel(std::string_view level, int maximum, int& out) {
    if (level.empty() || level.size() > 2 || (level.size() == 2 && level.front() == '0')) return false;
    int value = 0;
    for (char c : level) {
        if (c < '0' || c > '9') return false;
        value = value * 10 + c - '0';
    }
    if (value > maximum) return false;
    out = value;
    return true;
}

inline bool parseTarget(std::string_view mode, std::string_view level, Room& out) {
    if (mode != "any" && mode != "classic" && mode != "expert" && mode != "killrun") return false;
    if (!parseLevel(level, mode == "any" ? 0 : mode == "killrun" ? 5 : 17, out.level)) return false;
    out.mode = mode;
    return true;
}

inline bool parseFlag(std::string_view text, bool& flag) {
    if (text != "0" && text != "1") return false;
    flag = text == "1";
    return true;
}

inline bool parseRules(std::string_view& data, Room& out) {
    auto mode = field(data);
    auto level = field(data);
    out.access = field(data);
    // Optional tags have a fixed order. Older clients reject unknown tags
    // at the first boolean, and rooms with the feature off keep the old format.
    auto takeTag = [&data](std::string_view tag) {
        if (data.substr(0, tag.size()) != tag) return false;
        data.remove_prefix(tag.size());
        return true;
    };
    out.collisions = takeTag("collision|");
    out.panels = takeTag("panel|");
    out.countdown = takeTag("countdown|");
    out.timeballs = takeTag("timeball|");
    out.teleport = takeTag("teleport|");
    return (out.access == "public" || out.access == "friends" || out.access == "private") &&
           parseTarget(mode, level, out) && parseFlag(field(data), out.share) && parseFlag(field(data), out.late) &&
           parseFlag(field(data), out.consoles) && parseFlag(field(data), out.pickups);
}

inline bool parseSettings(std::string_view data, Room& out) {
    return parseRules(data, out) && parseFlag(field(data), out.locked) && parseFlag(data, out.active) &&
           out.validRuleMode();
}

// UI selection is valid only for this exact record from the last successful query.
inline const Room* selection(const char* text, const Room* rooms, int count) {
    char idText[21]{}, label[10]{}, extra;
    if (std::sscanf(text, "join %20[0-9] %9s %c", idText, label, &extra) != 2 || !isLabel(label)) return nullptr;
    Id id;
    if (!decimalId(idText, id)) return nullptr;
    for (int i = 0; i < count; ++i) {
        if (rooms[i].lobby == id && std::strcmp(rooms[i].label, label) == 0) return rooms + i;
    }
    return nullptr;
}

enum Kind : std::uint32_t { Ping = 1, Pong, Confirm };
struct Message {
    std::uint32_t magic;
    Kind kind;
    Id lobby, sender, stamp;
};
constexpr std::uint32_t signature = 0x41435247; // GRCA, also reject old direct connections.
static_assert(sizeof(Message) == 32);

// Each connection has an independent ordered reliable stream. The two clocks need not agree.
struct Handshake {
    Id sentAt = 0, peerStamp = 0, verifiedAt = 0;
    bool echoed = false;

    template<class Send>
    bool receive(const Message& m, Id lobby, Id peer, Id now, Send send) {
        if (!sentAt || m.magic != signature || m.lobby != lobby || m.sender != peer || !m.stamp) return false;
        switch (m.kind) {
            case Ping:
                if (peerStamp) return false;
                peerStamp = m.stamp;
                return send(Pong, m.stamp);
            case Pong:
                if (!peerStamp || echoed || m.stamp != sentAt) return false;
                echoed = true;
                return send(Confirm, peerStamp);
            case Confirm:
                if (!echoed || verifiedAt || m.stamp != sentAt) return false;
                verifiedAt = now;
                return true;
            default:
                return false;
        }
    }
};
} // namespace trial
