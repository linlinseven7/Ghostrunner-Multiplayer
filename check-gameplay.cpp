// Ghostrunner Multiplayer
#include "gameplay.h"
#include <cassert>
#include <cstdio>

#ifdef NDEBUG
#error Tests require active assertions
#endif

namespace {
using std::string;
using std::string_view;
using play::Channel;
const string entry = "/GhostrunnerCoop/Scoped/host_1/guest_2/progress/2300/bp_runner_classic/01_04/Game/Levels/First/L_A";
const string next = "/GhostrunnerCoop/Scoped/host_2/0/progress/0/bp_runner_classic/01_05/Game/Levels/Next/L_B";
const string motion = "-10000000.000 11.100 0.000 360.000 6000 0 000000003 2 6000.0 -5999.9 -90.0 179.9 1";
const string beacon = "9:10000000:-10000000:0:100";
const string key = "/Game/Levels/First/Stream:Enemy_1";

string pose(unsigned seq, const string& map = entry, const string& kills = "-", bool host = true) {
    return "P " + std::to_string(seq) + " " + map + " " + motion + " " + kills + " " +
        string(host ? play::hostName : play::guestName) + " " + beacon + "\n";
}

struct Packet {
    string bytes;
    bool reliable;
};

Packet send(Channel& src, const string& line, bool reliable) {
    Packet packet;
    assert(src.publish(line, [&](string_view bytes, bool mode) {
        packet = {string(bytes), mode};
        return true;
    }));
    assert(packet.reliable == reliable && !packet.bytes.empty());
    assert(packet.bytes.size() < (reliable ? play::maxLine + 1 : 1200));
    if (reliable) assert(packet.bytes == line);
    return packet;
}

void expect(Channel& dst, const Packet& packet, const string& expected) {
    string result = "old";
    assert(dst.receive(packet.bytes, packet.reliable, result));
    assert(result == expected);
}

void ordering() {
    Channel host(true), guest(false);
    const auto first = send(host, pose(1), true);
    const auto early = send(host, pose(2), false);
    expect(guest, early, "");
    expect(guest, first, pose(1));
    expect(guest, early, pose(2));
    const auto late = send(host, pose(3), false);
    const auto update = send(host, pose(4, entry, key), true);
    const auto newer = send(host, pose(5, entry, key), false);
    assert(newer.bytes.find(key) == string::npos && newer.bytes.find(entry) == string::npos);
    expect(guest, newer, "");
    expect(guest, update, pose(4, entry, key));
    expect(guest, late, "");
    expect(guest, first, "");
    expect(guest, send(host, pose(6, entry, key), false), pose(6, entry, key));
    const auto change = send(host, pose(7, next), true);
    expect(guest, change, pose(7, next));
    expect(guest, newer, "");
    expect(guest, update, "");
    const auto delayed = send(host, pose(8, next), false);
    expect(guest, send(host, "X 9\n", true), "X 9\n");
    expect(guest, delayed, "");
    auto unexpected = [](string_view, bool) { assert(false); return false; };
    assert(host.publish("X 10\n", unexpected));
    assert(host.publish(pose(8), unexpected));
    expect(guest, send(host, pose(11, next), true), pose(11, next));
    const string ack = "/GhostrunnerCoop/Scoped/host_2/guest_4/progress/900/bp_runner_classic/01_05/Game/Levels/Next/L_B";
    expect(guest, send(host, pose(12, ack), true), pose(12, ack));
    const string reply = pose(1, ack, "-", false);
    expect(host, send(guest, reply, true), reply);
    const auto stopped = send(guest, "X 2\n", true);
    expect(host, stopped, "X 2\n");
    expect(host, stopped, "");
}

void pages() {
    Channel host(true), guest(false);
    string full;
    for (unsigned index = 0; index < 256; ++index) {
        string id = "/Game/Levels/Test:Enemy_" + std::to_string(index) + '_';
        id.resize(120, 'a');
        full += (index ? "," : "") + id;
    }
    assert(full.size() == 256 * 121 - 1);
    const auto reliable = send(host, pose(1, entry, full), true);
    expect(guest, reliable, pose(1, entry, full));
    for (unsigned seq = 2; seq < 12; ++seq) {
        const auto transient = send(host, pose(seq, entry, full), false);
        if (seq % 3 != 0) expect(guest, transient, pose(seq, entry, full));
    }
    expect(guest, send(host, pose(12, entry, key), true), pose(12, entry, key));
    expect(guest, send(host, pose(13, entry, full), true), pose(13, entry, full));
    assert(!host.publish(pose(14, entry, full + "," + key), [](string_view, bool) { assert(false); return true; }));
    assert(!host.publish(pose(14, entry, key), [](string_view, bool reliable) { assert(reliable); return false; }));
    expect(guest, send(host, pose(14, entry, key), true), pose(14, entry, key));
    assert(!host.publish(pose(15, entry, key), [](string_view, bool reliable) { assert(!reliable); return false; }));
    expect(guest, send(host, pose(15, entry, key), false), pose(15, entry, key));
}

void rejected() {
    Channel host(true), guest(false);
    auto bad = [&](const string& packet) {
        string line = "old";
        assert(!guest.receive(packet, true, line) && line.empty());
        assert(!host.publish(packet, [](string_view, bool) { assert(false); return true; }));
    };
    auto altered = [&](const string& find, const string& replacement) {
        auto packet = pose(1);
        const auto pos = packet.find(find);
        assert(pos != string::npos);
        packet.replace(pos, find.size(), replacement);
        bad(packet);
    };
    for (const auto& line : {"", "X 0\n", "X 1000000000000000\n", "X 01\n", "X 7 \n", "X 7", "P 1\n", "P 1   \n"}) bad(line);
    bad(string(play::maxLine + 1, 'a'));
    bad(pose(1) + "X 2\n");
    bad(pose(1, entry, "-", false));
    bad(pose(1, "//Game/World"));
    bad(pose(1, entry + "/" + string(512, 'a')));
    for (const string& page : {"", "-,", "../Game/Stream:Enemy", "/Game/Map:", "/Game:Enemy", "/Game/Map:Enemy,", "/Game/Map:Enemy:x"}) bad(pose(1, entry, page));
    bad(pose(1, entry, key + string(100, 'b')));
    altered("progress/2300", "progress/-1");
    altered("host_1", "host.1");
    altered("11.100", "11.1001");
    altered("11.100", "NaN");
    altered("10000000.000", "10000000.001");
    altered("360.000", "360.001");
    altered("6000 0", "6001 0");
    altered("6000 0", "6000 2");
    altered("000000003", "0000000003");
    altered("000000003 2", "000000003 02");
    altered("-5999.9", "-6000.1");
    altered("-90.0", "-90.1");
    altered("179.9", "180.1");
    altered("179.9 1", "179.9 2");
    altered(beacon, "1:1:2:3:0");
    altered(beacon, "1:1:2:3:101");
    altered(beacon, "1:1:2:3.3:80");
    altered(beacon, "1:1:2:10000001:1");
    string line;
    const auto baseline = send(host, pose(1), true);
    const auto update = send(host, pose(2), false);
    assert(!guest.receive(baseline.bytes, false, line));
    assert(!guest.receive(update.bytes, true, line));
    assert(!guest.receive("X 3\n", false, line));
    assert(!guest.receive("D 2 2 " + motion + " " + string(play::hostName) + " -\n", false, line));
    expect(guest, baseline, pose(1));
    expect(guest, update, pose(2));
}
} // namespace

int main() {
    ordering();
    pages();
    rejected();
    std::puts("Round 6 gameplay codec PASS: bidirectional, delayed bases, stale poses, X, level and ACK change, 256-key pages, send retries, range/role checks");
}
