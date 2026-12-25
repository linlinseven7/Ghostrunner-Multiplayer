// Ghostrunner Multiplayer
#include "lobby.h"
#include <cassert>
#include <deque>

using namespace trial;
namespace {
constexpr Id roomId = 109775242900333706ULL;
constexpr Id owner = 76561197960265740ULL;
struct Endpoint {
    Id id;
    Id peer;
    Handshake session;
    std::deque<Message> inbox;
    void start(Endpoint& target, Id now) {
        session.sentAt = now;
        target.inbox.push_back({signature, Ping, roomId, id, now});
    }
    void receive(Endpoint& target, Id now) {
        if (inbox.empty()) return;
        Message data = inbox.front();
        inbox.pop_front();
        assert(session.receive(data, roomId, peer, now, [&](Kind kind, Id stamp) {
            target.inbox.push_back({signature, kind, roomId, id, stamp});
            return true;
        }));
    }
};

void threeVisitors() {
    Endpoint hosts[3]{}, visitors[3]{};
    for (int i = 0; i < 3; ++i) {
        Id visitor = owner + i + 1;
        hosts[i] = Endpoint{owner, visitor};
        visitors[i] = Endpoint{visitor, owner};
        hosts[i].start(visitors[i], 1000);
        visitors[i].start(hosts[i], 9000 + i);
    }
    for (int tick = 1; tick <= 8; ++tick) {
        for (int i = 0; i < 3; ++i) {
            if (tick < i + 1) continue;
            hosts[i].receive(visitors[i], 1000 + 23 * tick);
            visitors[i].receive(hosts[i], 9000 + 20 * tick);
        }
    }
    for (int i = 0; i < 3; ++i) {
        assert(hosts[i].session.verifiedAt && visitors[i].session.verifiedAt);
        assert(hosts[i].inbox.empty() && visitors[i].inbox.empty());
        assert(hosts[i].session.peerStamp == 9000 + i);
    }
}

void incorrectMessages() {
    Handshake state{123};
    auto accept = [&](Message message) {
        return state.receive(message, roomId, owner, 500, [](Kind, Id) { return true; });
    };
    assert(!accept({signature, Ping, roomId + 1, owner, 888}));
    assert(!accept({signature, Ping, roomId, owner + 1, 888}));
    assert(!accept({signature, Pong, roomId, owner, 123}));
    assert(!accept({signature, Confirm, roomId, owner, 123}));
    assert(!accept({signature + 1, Ping, roomId, owner, 888}));
    assert(accept({signature, Ping, roomId, owner, 888}));
    assert(!accept({signature, Ping, roomId, owner, 888}));
    assert(!accept({signature, Pong, roomId, owner, 888}));
    assert(accept({signature, Pong, roomId, owner, 123}));
    assert(!accept({signature, Confirm, roomId, owner, 888}));
    assert(!state.verifiedAt);
    assert(accept({signature, Confirm, roomId, owner, 123}));
    assert(!accept({signature, Confirm, roomId, owner, 123}));
}
} // namespace
int main() {
    Room rooms[2] = {{roomId, owner, "GR-A12B5C"}, {roomId + 1, owner + 1, "GR-A12B5C"}};
    assert(selection("join 109775242900333707 GR-A12B5C", rooms, 2) == rooms + 1);
    assert(!selection("join 109775242900333707 GR-A12B5C", rooms, 1));
    assert(!selection("join 109775242900333706 GR-FFFFFF", rooms, 2));
    assert(!selection("join 109775242900333706 GR-A12B5C more", rooms, 2));
    assert(!selection("join 109775242900333706 GR-A12B5C", rooms, 0));
    Id value;
    assert(!decimalId("18446744073709551616", value));
    assert(!decimalId("01", value));
    assert(!decimalId("-9", value));
    assert(!decimalId("2E4", value));
    threeVisitors();
    incorrectMessages();
    std::puts("Round 6 PASS: exact 64-bit selection, stale/invalid IDs, 3 independent pair handshakes, order, identity and lobby mismatch");
}
