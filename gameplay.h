// Ghostrunner Multiplayer
#pragma once
#include <cstddef>
#include <cstdint>
#include <string>
#include <string_view>

namespace play {
inline constexpr std::size_t maxLine = 32768;
inline constexpr std::string_view hostName = "e688bfe4b8bb";
inline constexpr std::string_view guestName = "e58aa0e585a5e696b9";

// A reliable P/X line is its own revision, keyed by its original monotonic Lua sequence.
// A transient position carries the sequence of its reliable base instead of the level
// and kill page. Only one base can be active on a connection at a time.
namespace detail {
using Text = std::string_view;
using Seq = std::uint64_t;

inline Text take(Text& text, char separator) {
    const auto split = text.find(separator);
    if (split == Text::npos) return {};
    const auto field = text.substr(0, split);
    text.remove_prefix(split + 1);
    return field;
}

inline bool digits(Text field, unsigned width, Seq limit, Seq* output = nullptr) {
    if (field.empty() || field.size() > width) return false;
    Seq value = 0;
    for (char c : field) {
        if (c < '0' || c > '9') return false;
        value = 10 * value + (c - '0');
    }
    if (value > limit) return false;
    if (output) *output = value;
    return true;
}

inline bool sequence(Text field, Seq& value) {
    return !field.empty() && field.front() != '0' && digits(field, 15, 999999999999999ULL, &value);
}

inline bool decimal(Text field, unsigned limit, bool integerOnly = false) {
    if (!field.empty() && field.front() == '-') field.remove_prefix(1);
    const auto point = field.find('.');
    Seq whole, fraction;
    if (!digits(field.substr(0, point), 8, limit, &whole)) return false;
    if (point == Text::npos) return true;
    return !integerOnly && digits(field.substr(point + 1), 3, 999, &fraction) && (whole < limit || fraction == 0);
}

inline bool identifier(Text field) {
    if (field.empty()) return false;
    for (char c : field) {
        if (!(c >= 'a' && c <= 'z') && !(c >= 'A' && c <= 'Z') &&
            !(c >= '0' && c <= '9') && c != '_') return false;
    }
    return true;
}

inline bool path(Text text) {
    if (text.empty() || text.front() != '/') return false;
    text.remove_prefix(1);
    unsigned parts = 1;
    while (text.find('/') != Text::npos) {
        if (!identifier(take(text, '/'))) return false;
        ++parts;
    }
    return parts >= 2 && identifier(text);
}

inline bool scope(Text text) {
    constexpr Text prefix = "/GhostrunnerCoop/Scoped/";
    if (text.size() > 512 || text.substr(0, prefix.size()) != prefix) return false;
    text.remove_prefix(prefix.size());
    const auto visit = take(text, '/');
    const auto peer = take(text, '/');
    if (visit.size() > 96 || peer.size() > 96 || !identifier(visit) || !identifier(peer) ||
        take(text, '/') != "progress") return false;
    const auto split = text.find('/');
    if (split == Text::npos) return false;
    const auto age = text.substr(0, split);
    return digits(age, 9, 999999999) && (age == "0" || age.front() != '0') && path(text.substr(split));
}

inline bool page(Text text) {
    if (text == "-") return true;
    for (unsigned count = 0; count < 256; ++count) {
        const auto comma = text.find(',');
        auto key = text.substr(0, comma);
        if (key.size() > 120 || !path(take(key, ':')) || !identifier(key)) return false;
        if (comma == Text::npos) return true;
        text.remove_prefix(comma + 1);
    }
    return false;
}

inline bool ping(Text text) {
    if (text == "-") return true;
    const auto id = take(text, ':');
    if (!digits(id, 9, 999999999) || id.front() == '0') return false;
    for (unsigned i = 0; i < 3; ++i) {
        if (!decimal(take(text, ':'), 10000000, true)) return false;
    }
    return digits(text, 3, 100) && text.front() != '0';
}

inline std::size_t padding(Text field) {
    const auto index = field.find_first_not_of('0');
    return index == Text::npos ? field.size() - 1 : index;
}

struct Frame {
    Seq id = 0, revision = 0;
    Text map, kills, motion, hud;
};

// P seq scope <13 motion fields> kills name ping
// D seq base-seq <13 motion fields> name ping
// X seq
inline bool parse(Text line, bool full, bool fromHost, Frame& out) {
    if (line.empty() || line.size() > maxLine || line.back() != '\n' || (!full && line.size() >= 1200)) return false;
    line.remove_suffix(1);
    const Text kind = take(line, ' ');
    if (kind == "X") return full && sequence(line, out.id);
    if (kind != (full ? "P" : "D") || !sequence(take(line, ' '), out.id)) return false;
    const auto base = take(line, ' ');
    if (full) {
        if (!scope(base)) return false;
        out.map = base;
    } else if (!sequence(base, out.revision) || out.id <= out.revision) return false;

    const auto motion = line;
    for (unsigned bound : {10000000, 10000000, 10000000, 360}) {
        if (!decimal(take(line, ' '), bound)) return false;
    }
    if (!digits(take(line, ' '), 4, 6000)) return false;
    const auto grounded = take(line, ' ');
    const auto swing = take(line, ' ');
    const auto attempt = take(line, ' ');
    if ((grounded != "0" && grounded != "1") || !digits(swing, 9, 999999999) ||
        !digits(attempt, 9, 999999999) || padding(swing) + padding(attempt) > 8) return false;
    for (unsigned bound : {6000, 6000, 90, 180}) {
        if (!decimal(take(line, ' '), bound)) return false;
    }
    const auto dash = take(line, ' ');
    if (dash != "0" && dash != "1") return false;
    out.motion = motion.substr(0, motion.size() - line.size());
    if (full) out.kills = take(line, ' ');
    out.hud = line;
    return take(line, ' ') == (fromHost ? hostName : guestName) && ping(line);
}
} // namespace detail
class Channel {
    struct Base {
        detail::Seq revision = 0, sequence = 0;
        std::string map, kills;

        void replace(const detail::Frame& frame) {
            revision = sequence = frame.id;
            map = frame.map;
            kills = frame.kills;
        }
    } sent, received;
    bool localHost, remoteHost;
    std::string transient;

public:
    explicit Channel(bool host) : Channel(host, !host) {}
    Channel(bool host, bool peerHost) : localHost(host), remoteHost(peerHost) {}

    template<class Send>
    bool publish(std::string_view line, Send send) {
        detail::Frame frame;
        if (!detail::parse(line, true, localHost, frame)) return false;
        if (frame.id <= sent.sequence) return true;
        if (!sent.revision || frame.map != sent.map || frame.kills != sent.kills) {
            if (!frame.map.empty() && !detail::page(frame.kills)) return false;
            if (!send(line, true)) return false;
            sent.replace(frame);
            return true;
        }
        if (!frame.map.empty()) {
            transient = "D ";
            transient += std::to_string(frame.id);
            transient += ' ';
            transient += std::to_string(sent.revision);
            transient += ' ';
            transient += frame.motion;
            transient += frame.hud;
            transient += '\n';
            if (!send(transient, false)) return false;
        }
        sent.sequence = frame.id;
        return true;
    }

    bool receive(std::string_view bytes, bool reliable, std::string& line) {
        line.clear();
        detail::Frame frame;
        if (!detail::parse(bytes, reliable, remoteHost, frame)) return false;
        if (reliable && !frame.map.empty() && !detail::page(frame.kills)) return false;
        if (frame.id <= received.sequence) return true;
        if (reliable) {
            received.replace(frame);
            line = bytes;
            return true;
        }
        // A newer transient may overtake a fragmented reliable message. Do not advance
        // sequence until its exact base arrives; the next valid pose resumes immediately.
        if (frame.revision != received.revision || received.map.empty()) return true;
        line = "P ";
        line += std::to_string(frame.id);
        line += ' ';
        line += received.map;
        line += ' ';
        line += frame.motion;
        line += received.kills;
        line += ' ';
        line += frame.hud;
        line += '\n';
        if (line.size() > maxLine) {
            line.clear();
            return false;
        }
        received.sequence = frame.id;
        return true;
    }
};
} // namespace play
