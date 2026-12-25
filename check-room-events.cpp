// Ghostrunner Multiplayer
// Standalone executable. Exercise the same Lua exports and game-thread state
// as SteamCheck.dll, substituting a capture function only at the P2P boundary.
#undef NDEBUG
#include "steam-pair.cpp"
#include <cassert>
#include <vector>

namespace {
constexpr Id testRoom = 109775242900333706ULL;
constexpr Id ownerId = 76561197960265740ULL;
constexpr Id guestId = ownerId + 1;
constexpr Handshake ownerSession{101, 202, 300, true};
constexpr Handshake guestSession{202, 101, 310, true};
using Packets = std::vector<std::string>;

auto capture(Packets& packets) {
    return [&packets](std::string_view bytes) {
        assert(!bytes.empty() && bytes.front() == 'R');
        packets.emplace_back(bytes);
        return true;
    };
}

std::string take(RoomEvents& endpoint) {
    std::string line;
    endpoint.take([&](std::string_view event) {
        line = event;
        return true;
    });
    return line;
}

void connectivity() {
    LinkHealth legacy, hostSide, guestSide;
    assert(!legacy.expired(1000,false) && !legacy.expired(121000,false));
    hostSide.enabled = true;
    // The two monotonic clocks deliberately have unrelated origins.
    for (Id t=1000; t<=60000; t+=1000) {
        const auto request = hostSide.probe(t);
        assert(!guestSide.receive(request,false,t+75000));
        assert(guestSide.receive(request,true,t+75000));
        assert(hostSide.receive(guestSide.probe(t+75000),true,t));
        assert(!hostSide.expired(t,false) && !guestSide.expired(t+75000,false));
    }
    LinkHealth loading = hostSide;
    for (Id t=61000; t<=72000; t+=1000) {
        // The host still receives packets, but the guest receives no new probes.
        hostSide.probe(t);
        assert(hostSide.receive(guestSide.probe(t+75000),true,t));
        assert(hostSide.expired(t,false)==(t>=72000));
        assert(guestSide.expired(t+75000,false)==(t>=71000));
        assert(!loading.expired(t,true));
    }
    assert(hostSide.lastHeartbeatIn==72000 && hostSide.lastAck==60000);
    LinkHealth loaded = loading;
    for (Id t=73000; t<=90000; t+=1000) {
        assert(loading.expired(t,true)==(t>=90000));
        // A 20s map load ended before the first fresh echo could arrive.
        assert(!loaded.expired(t,t<80000));
    }
    assert(!loading.expired(140000,false)); // first frame after a blocking load
    assert(loading.peakPollGap==50000 && loading.lastAck==60000 && loading.graceStart==140000);
    assert(loaded.lastAck==60000 && loaded.graceStart==80000);
    for (Id t=141000; t<=152000; t+=1000) assert(loading.expired(t,false)==(t==152000));
    assert(!hostSide.receive("H",true,72000));
    LinkHealth fresh;
    assert(!fresh.receive(guestSide.probe(150000),true,75000));
    Link slow;
    slow.health.sample(512*1024);
    assert(sendPose(slow,"pose",false,sendPacket) && slow.queue.empty() && slow.health.suppressed==1);
    assert(queueReliable(slow,"kill") && queueReliable(slow,"chat"));
    assert(slow.queue.size()==2 && slow.queue.front()=="kill" && slow.queue.back()=="chat");
    slow.health.sample(32*1024);
    assert(slow.health.congested);
    slow.health.sample(16*1024);
    assert(!slow.health.congested);
    current.capacity = 4;
    returningMembers[2] = guestId;
    assert(availableSeat(guestId)==&links[1]);
    returningMembers[1] = guestId+2;
    assert(availableSeat(guestId+1)==&links[2]);
    returningMembers[1] = 0;
    links[1].handle = 123;
    links[1].peer = guestId;
    assert(!availableSeat(guestId) && availableSeat(guestId+1)==&links[0]);
    links[1] = Link{};
    returningMembers[2] = 0;
    recoveryDeadline = 31000;
    step = Step::Active;
    peerLost(5000,"connection_ended");
    assert(step==Step::Recovering && requestAt==5000);
    assert(retryRecovery(10000,"receive_failed") && recoveryDeadline==31000 && requestAt==10000);
    assert(!retryRecovery(31000,"connection_ended"));
    connected(31000);
    assert(!recoveryDeadline && !retryRecovery(32000,"connection_ended"));
    playing=false;
    step=Step::Login;
    std::puts("Connectivity PASS: legacy, idle, asymmetric loss, load grace, pressure, stable seat, bounded retries");
}

void packetFlow() {
    host = true;
    seat = 1;
    resetLane(1,1);
    resetLane(2,102);
    resetLane(3,103);
    auto& target = links[0];
    target.ready = true;
    auto& flow = target.flow;
    auto& health = target.health;
    auto offer = [](int seq) {
        bridge::detail::outgoing[2].put("P " + std::to_string(seq) +
            " /GhostrunnerCoop/Scoped/h/g/progress/0/Game/Level 1 2 3 0 0 1 0 1 0 0 0 0 0 - e688bfe4b8bb -\n");
    };
    Packets sent;
    EResult result = k_EResultOK;
    auto send = [&](const Link& destination, std::string_view packet, bool reliable) {
        assert(&destination == &target);
        assert(reliable == (packet.front() != 'G' || packet[envelopeSize] != 'D'));
        sent.emplace_back(packet);
        return result;
    };
    offer(1);
    assert(!flushLink(target,100,send) && sent.size()==1 && flow.reliableTx==1);
    const auto heartbeat = health.probe(1000);
    assert(queueReliable(target,heartbeat));
    offer(2);
    assert(!flushLink(target,1000,send) && sent.size()==3 && sent[1]==heartbeat);
    assert(sent[2].find(envelope('G',1,2)+"D 2 1 ")==0);
    assert(flow.poseTx==1 && health.suppressed==0 && health.lastHeartbeatOut==1000);

    // A full Steam send buffer keeps the FIFO head for the next tick exactly once.
    assert(queueReliable(target,"first") && queueReliable(target,"second"));
    result = k_EResultLimitExceeded;
    offer(3);
    assert(!flushLink(target,1100,send) && target.queue.size()==2 && sent.size()==4 && sent.back()=="first");
    assert(flow.reliableBlocked==1 && flow.suppressedByQueue==1 && flow.poseTx==1 && flow.peakReliable==2);
    result = k_EResultOK;
    assert(!flushLink(target,1110,send) && target.queue.empty() && sent.size()==6);
    assert(sent[4]=="first" && sent[5]=="second" && flow.reliableTx==4);

    result = k_EResultIgnored;
    offer(4);
    assert(!flushLink(target,1200,send));
    result = k_EResultLimitExceeded;
    offer(5);
    assert(!flushLink(target,1250,send));
    assert(flow.ignored==1 && flow.limited==1 && flow.poseTx==1 && traffic.dropped==2);
    const auto forwarded = envelope('G',3,2)+"D 5 1 1 2 3 0 0 1 0 1 0 0 0 0 0 e58aa0e585a5e696b9 -\n";
    assert(acceptFrame(links[1],forwarded,false,1300));
    result = k_EResultOK;
    assert(!flushLink(target,1300,send) && sent.back()==forwarded);
    assert(flow.relayIn==1 && flow.relayTx==1 && flow.poseTx==1);
    result = k_EResultNoConnection;
    offer(6);
    const auto poseError = flushLink(target,1350,send);
    assert(poseError && std::string_view(poseError)=="send_failed");
    assert(flow.sendResult==k_EResultNoConnection && std::string_view(flow.failedSend)=="pose");
    assert(flow.failedBytes==sent.back().size() && flow.poseTx==1);
    assert(acceptFrame(links[1],envelope('G',3,2)+"D 6 1 1 2 3 0 0 1 0 1 0 0 0 0 0 e58aa0e585a5e696b9 -\n",false,1400));
    const auto relayError = flushLink(target,1400,send);
    assert(relayError && std::string_view(relayError)=="send_failed");
    assert(std::string_view(flow.failedSend)=="relay" && flow.relayIn==2 && flow.relayTx==1);
    assert(queueReliable(target,health.probe(2000)));
    result = k_EResultInvalidState;
    const auto heartbeatError = flushLink(target,2000,send);
    assert(heartbeatError && std::string_view(heartbeatError)=="send_failed");
    assert(flow.sendResult==k_EResultInvalidState && std::string_view(flow.failedSend)=="heartbeat");
    assert(health.lastHeartbeatOut==1000 && target.queue.size()==1);

    // A deferred slot may be overwritten before the queue drains. Count the
    // actual replacement separately from the number of polls over budget.
    for (int i=1; i<96; ++i) assert(queueReliable(target,"backlog"));
    result = k_EResultLimitExceeded;
    offer(7);
    assert(!flushLink(target,2100,send) && flow.deferredLanes==1 && localCoalesced(target)==0);
    offer(8);
    assert(!flushLink(target,2200,send) && flow.deferredLanes==2 && flow.coalesced==0);
    assert(localCoalesced(target)==1 && localCoalesced(links[1])==0);
    result = k_EResultOK;
    assert(!flushLink(target,2300,send) && localCoalesced(target)==1);
    assert(!flushLink(target,2400,send) && flow.coalesced==1 && flow.suppressedByQueue==2);
    assert(localCoalesced(target)==1);
    offer(9);
    assert(!flushLink(target,2500,send) && localCoalesced(target)==1 && flow.suppressedByQueue==3);
    target = Link{};
    resetGameplay();
    host = false;
    std::puts("Packet flow PASS: same-tick heartbeat, FIFO pressure, SDK drops, relay, fatal send reasons");
}

void validation() {
    assert(std::string_view(protocol) == "GRC-Multiplayer-1.1");
    Handshake handshake{101};
    assert(!handshake.receive({0x41435247, Ping, testRoom, guestId, 202}, testRoom, guestId, 300,
                              [](Kind, Id) { assert(false); return false; }));
    assert(!handshake.receive({0x33435247, Ping, testRoom, guestId, 202}, testRoom, guestId, 300,
                              [](Kind, Id) { assert(false); return false; }));
    assert(!handshake.receive({0x38435247, Ping, testRoom, guestId, 202}, testRoom, guestId, 300,
                              [](Kind, Id) { assert(false); return false; }));
    assert(!handshake.receive({0x39435247, Ping, testRoom, guestId, 202}, testRoom, guestId, 300,
                              [](Kind, Id) { assert(false); return false; }));
    Room listing;
    assert(listing.consoles && listing.pickups && !listing.collisions && !listing.panels && !listing.teleport);
    std::string_view tagged = "classic|2|public|collision|1|1|0|0|Title|pw|123";
    assert(parseRules(tagged, listing) && tagged == "Title|pw|123");
    assert(listing.collisions && !listing.consoles && !listing.pickups);
    assert(listing.settings() == "classic|2|public|collision|1|1|0|0|0|0");
    Room guest;
    assert(parseSettings(listing.settings(), guest) && guest.sameSettings(listing));
    assert(guest.record() == "||0||classic|2|0|-1|public|collision|1|1|0|0|0|4");
    assert(parseSettings("classic|2|public|1|1|0|0|0|0", guest));
    assert(!guest.collisions && !guest.sameRoom(listing));
    listing.panels = true;
    assert(listing.settings() == "classic|2|public|collision|panel|1|1|0|0|0|0");
    assert(parseSettings(listing.settings(), guest) && guest.sameSettings(listing));
    assert(guest.record() == "||0||classic|2|0|-1|public|collision|panel|1|1|0|0|0|4");
    guest.panels = false;
    assert(!guest.sameRoom(listing));
    for (const char* tags : {"", "countdown|", "timeball|", "countdown|timeball|"}) {
        const std::string rules = std::string("killrun|5|friends|panel|") + tags + "0|1|0|0";
        const std::string create = rules + "|Title|pw";
        std::string_view body = create;
        Room race;
        assert(parseRules(body, race) && race.validRuleMode() && body == "Title|pw");
        assert(race.panels && race.countdown == (rules.find("countdown") != rules.npos));
        assert(race.timeballs == (rules.find("timeball") != rules.npos));
        assert(race.settings() == rules + "|0|0");
        assert(parseSettings(race.settings(), guest) && guest.sameSettings(race));
        guest.countdown = !race.countdown;
        assert(!guest.sameRoom(race));
        guest = race;
        guest.timeballs = !race.timeballs;
        assert(!guest.sameRoom(race));
    }
    assert(!configure("4|expert|0|public|countdown|1|1|0|0|Title|", 1));
    assert(!parseSettings("classic|0|public|timeball|1|1|0|0|0|0", guest));
    assert(parseSettings("classic|3|public|countdown|timeball|1|1|0|0|0|1", guest));
    assert(!parseSettings("killrun|0|public|timeball|countdown|1|1|0|0|0|0", guest));
    assert(!parseSettings("killrun|0|public|timeball|timeball|1|1|0|0|0|0", guest));
    assert(parseSettings("killrun|0|public|panel|countdown|timeball|teleport|1|1|0|0|0|0", guest));
    assert(guest.teleport && guest.settings() == "killrun|0|public|panel|countdown|timeball|teleport|1|1|0|0|0|0");
    assert(!parseSettings("classic|0|public|teleport|panel|1|1|0|0|0|0", guest));
    assert(!parseSettings("expert|0|public|teleport|teleport|1|1|0|0|0|0", guest));
    std::string_view panelOnly = "killrun|5|private|panel|1|0|0|1|Title|pw|123";
    assert(parseRules(panelOnly, guest) && panelOnly == "Title|pw|123");
    assert(guest.panels && !guest.collisions && !guest.consoles && guest.pickups);
    assert(!guest.countdown && !guest.timeballs);
    assert(parseSettings("classic|2|public|1|1|0|0|0|0", guest) && !guest.panels);
    assert(!parseSettings("classic|2|public|panel|panel|1|1|0|0|0|0", guest));
    assert(!parseSettings("classic|2|public|panel|collision|1|1|0|0|0|0", guest));
    assert(!parseSettings("classic|2|public|collision|collision|1|1|0|0|0|0", guest));
    for (const char* flags : {"0|0", "0|1", "1|0", "1|1"}) {
        const std::string rules = std::string("expert|6|friends|0|1|") + flags;
        const std::string input = rules + "|Title|pw|123";
        std::string_view body = input;
        Room requested, joined;
        assert(parseRules(body, requested) && body == "Title|pw|123");
        assert(!requested.share && requested.late);
        assert(requested.consoles == (flags[0] == '1') && requested.pickups == (flags[2] == '1'));
        requested.locked = true;
        assert(requested.settings() == rules + "|1|0");
        assert(parseSettings(requested.settings(), joined) && joined.sameSettings(requested));
        assert(joined.record() == std::string("||0||expert|6|1|-1|friends|0|1|") + flags + "|0|4");
        joined.consoles = !requested.consoles;
        assert(!joined.sameRoom(requested));
        joined = requested;
        joined.pickups = !requested.pickups;
        assert(!joined.sameRoom(requested));
    }
    for (const char* flags : {"1|0", "1|0|1", "1|0|2|1", "1|0|1|x", "1|0|1|1|0"}) {
        assert(!parseSettings(std::string("classic|0|public|") + flags + "|0|0", listing));
    }
    listing = Room{};
    Room changedMap = listing;
    changedMap.mode = "classic";
    changedMap.level = 6;
    changedMap.active = true;
    assert(listing.sameRoom(changedMap) && !listing.sameSettings(changedMap));
    changedMap.capacity = 3;
    assert(!listing.sameRoom(changedMap));
    changedMap.capacity = listing.capacity;
    changedMap.locked = true;
    assert(!listing.sameRoom(changedMap));
    changedMap = listing;
    changedMap.owner = guestId;
    assert(!listing.sameRoom(changedMap));
    returningMembers[1] = guestId;
    assert(returning(guestId) && !returning(ownerId) && !returning(0));
    returningMembers[1] = 0;
    assert(!returning(guestId));
    assert(!parseTarget("killrun", "6", listing) && !parseTarget("any", "1", listing));
    for (const char* mode : {"any", "classic", "expert", "killrun"}) {
        const int limit = std::string_view(mode) == "any" ? 0 : std::string_view(mode) == "killrun" ? 5 : 17;
        for (int level = 0; level <= 18; ++level)
            assert(memberLocation(std::string(mode) + "|" + std::to_string(level)) == (level <= limit));
    }
    assert(memberLocation("menu|0") && memberLocation("loading|0"));
    for (const auto* value : {"", "x|1", "menu|1", "loading|17", "any|-1", "classic|00",
                              "expert|18", "expert|1|", "classic|1\n", "killrun|", "menu", "map|any|0"})
        assert(!memberLocation(value));
    assert(validChat(u8"队友 | Steam | 🙂") && validChat(std::string(240, 'a')));
    assert(!validChat(std::string(241, 'a')) && !validChat(std::string("a\0b", 3)));
    for (const auto* value : {"", " ", "a\tb", "a\rb", "a\nb", "\x7f", "\xC2\x89", "\xC0\x80",
                              "\xE4\xB8", u8"a\u2028b", u8"a\u202Eb", u8"a\u2066b", u8"\u3000", u8"\u2002"})
        assert(!validChat(value));
    char name[97];
    assert(nickname(name, "A|\nB") && std::string_view(name) == u8"A\uff5cB");
    assert(nickname(name, "|") && std::string_view(name) == u8"\uff5c");
    assert(nickname(name, u8" \r\nA|\u202EB", true) && std::string_view(name) == "A|B");
    assert(nickname(name, (std::string(29, 'n') + u8"🙂").c_str(), true) && std::strlen(name) == 29);
}

void orderedTraffic(int ownerBuild, int guestBuild) {
    RoomEvents owner, guest;
    Packets packets;
    const auto send = capture(packets);
    auto fail = [](std::string_view) { return false; };
    assert(!owner.member("classic|2"));
    owner.enter(testRoom, ownerId, "A|a", ownerBuild);
    guest.enter(testRoom, guestId, "B", guestBuild);
    assert(owner.member("classic|2") && owner.member("expert|3"));
    assert(!owner.chat("offline", 1, send) && !owner.flushMember(send) && packets.empty());
    assert(!owner.connect(guestId, Handshake{101, 202}, "B"));
    assert(!owner.chat("before confirm", 1, send) && packets.empty());
    assert(owner.connect(guestId, ownerSession, "B") && guest.connect(ownerId, guestSession, "A|a"));
    assert(!owner.chat("retry", 100, fail) && !owner.chat("bad\nchat", 100, send));
    assert(owner.flushMember(send) && owner.flushMember(send) && packets.size() == 1);
    assert(!owner.chat("failed", 100, fail) && owner.chat(u8"到达|3", 100, send));
    assert(owner.chat("second", 100, send) && owner.chat("third", 100, send) && owner.chat("fourth", 100, send));
    assert(!owner.chat("rate", 599, send) && owner.chat("fifth", 600, send) && packets.size() == 6);
    assert(!guest.receive(packets[0], false, 600) && !guest.receive(packets[1], true, 600));
    assert(!guest.receive("R", true, 600) && !guest.receive(packets[0] + "|", true, 600));
    auto corrupted = packets[0];
    corrupted[40] = '0'; // Invalid build ID with a leading zero.
    assert(!guest.receive(corrupted, true, 600));
    corrupted = packets[0];
    corrupted[1] ^= 1;
    assert(!guest.receive(corrupted, true, 600));
    corrupted = packets[0];
    corrupted[4] = 2; // A chat in place of the first location cannot introduce the peer.
    assert(!guest.receive(corrupted, true, 600));
    corrupted = packets[0];
    corrupted[16] ^= 1;
    assert(guest.receive(corrupted, true, 600)); // Different Steam ID, ignored.
    assert(guest.receive(packets[0], true, 600));
    assert(!guest.receive(packets[1] + "\n", true, 600));
    for (const auto& packet : packets) assert(guest.receive(packet, true, 600));
    assert(guest.receive(packets[1], true, 600)); // duplicate
    assert(!guest.take(fail) && take(guest) == "clear|all\n");
    const auto ownerInfo = "76561197960265740|" + std::to_string(ownerBuild) + "|expert|3|";
    const auto guestInfo = "76561197960265741|" + std::to_string(guestBuild) + "|";
    assert(take(guest) == "info|self|" + guestInfo + "loading|0|B\n");
    assert(take(guest) == "info|peer|" + ownerInfo + "A|a\n");
    assert(take(guest) == u8"chat|到达|3\n");
    for (const auto* text : {"second", "third", "fourth", "fifth"})
        assert(take(guest) == std::string("chat|") + text + "\n");
    assert(take(guest).empty());
    guest.refreshName(ownerId, "a|A");
    assert(take(guest) == "info|peer|" + ownerInfo + "a|A\n");
    guest.refreshName(ownerId, "a|A");
    assert(take(guest).empty());
    packets.clear();
    assert(guest.member("killrun|5") && guest.chat("reply", 700, send) && packets.size() == 2);
    for (const auto& packet : packets) assert(owner.receive(packet, true, 700));
    assert(take(owner) == "clear|all\n");
    assert(take(owner) == "info|self|" + ownerInfo + "A|a\n");
    assert(take(owner) == "info|peer|" + guestInfo + "killrun|5|B\n");
    assert(take(owner) == "chat|reply\n" && take(owner).empty());
}

void isolation() {
    RoomEvents owner, guest;
    owner.enter(testRoom, ownerId, "A", 6504569);
    guest.enter(testRoom, guestId, "B", 9002517);
    assert(owner.connect(guestId, ownerSession, "B") && guest.connect(ownerId, guestSession, "A"));
    Packets previous;
    assert(owner.chat("stale", 100, capture(previous)));
    for (const auto& packet : previous) assert(guest.receive(packet, true, 100));
    // The same Steam ID can change builds only after a fresh handshake.
    assert(owner.member("classic|2") && owner.flushMember(capture(previous)));
    auto switched = previous.back();
    const auto version = switched.find("6504569|classic|2");
    assert(version != std::string::npos);
    switched.replace(version, 7, "9002517");
    assert(!guest.receive(switched, true, 150));
    assert(guest.receive(previous.back(), true, 150));
    assert(take(guest) == "clear|all\n");
    guest.disconnect();
    assert(!guest.receive(previous.back(), true, 200) && !guest.chat("offline", 200, capture(previous)));
    assert(guest.member("classic|17"));
    assert(take(guest) == "clear|peer\n");
    assert(take(guest) == "info|self|76561197960265741|9002517|classic|17|B\n");
    assert(take(guest).empty());
    guest.refreshName(guestId, "B", true); // Later Steam ownership transfer.
    assert(take(guest) == "info|self|76561197960265741|9002517|classic|17|B\n");
    owner.disconnect();
    assert(take(owner) == "clear|all\n");
    assert(take(owner) == "info|self|76561197960265740|6504569|classic|2|A\n" && take(owner).empty());
    owner.enter(testRoom, ownerId, "A", 9002517);
    assert(guest.connect(ownerId, Handshake{404, 303, 500, true}, "A"));
    assert(owner.connect(guestId, Handshake{303, 404, 500, true}, "B"));
    for (const auto& packet : previous) assert(guest.receive(packet, true, 600));
    Packets currentPackets;
    assert(guest.flushMember(capture(currentPackets)) && currentPackets.size() == 1);
    assert(owner.receive(currentPackets.front(), true, 600));
    assert(take(owner) == "clear|all\n");
    assert(take(owner) == "info|self|76561197960265740|9002517|loading|0|A\n");
    assert(take(owner) == "info|peer|76561197960265741|9002517|classic|17|B\n");
    assert(take(guest) == "info|self|76561197960265741|9002517|classic|17|B\n" && take(guest).empty());
    currentPackets.clear();
    assert(owner.flushMember(capture(currentPackets)) && currentPackets.size() == 1);
    assert(guest.receive(currentPackets.front(), true, 600));
    assert(take(guest) == "info|peer|76561197960265740|9002517|loading|0|A\n" && take(guest).empty());
    guest.enter(testRoom + 1, guestId, "B", 9002517);
    assert(guest.connect(ownerId, guestSession, "A"));
    for (const auto& packet : previous) assert(guest.receive(packet, true, 700));
    assert(take(guest) == "clear|all\n");
    assert(take(guest) == "info|self|76561197960265741|9002517|loading|0|B\n" && take(guest).empty());
    guest.leave();
    assert(take(guest) == "clear|all\n" && !guest.member("menu|0") && take(guest).empty());
}

void boundedQueue() {
    RoomEvents owner, guest;
    owner.enter(testRoom, ownerId, "A", 9002517);
    guest.enter(testRoom, guestId, "B", 9002517);
    assert(owner.connect(guestId, ownerSession, "B") && guest.connect(ownerId, guestSession, "A"));
    for (int i = 0; i < 100; ++i) {
        Id now = 1000 + i * 500;
        assert(owner.chat(std::to_string(i), now, [&](std::string_view packet) {
            return guest.receive(packet, true, now);
        }));
    }
    assert(take(guest) == "clear|all\n");
    assert(take(guest) == "info|self|76561197960265741|9002517|loading|0|B\n");
    assert(take(guest) == "info|peer|76561197960265740|9002517|loading|0|A\n");
    for (int i = 39; i < 100; ++i) assert(take(guest) == "chat|" + std::to_string(i) + "\n");
    assert(take(guest).empty());
    for (int i = 0; i < 65; ++i) {
        assert(owner.chat("batch", 100000 + i * 500, [&](std::string_view packet) {
            return guest.receive(packet, true, 200000);
        }));
        assert(take(guest) == (i < 64 ? "chat|batch\n" : ""));
    }
    assert(owner.chat("resume", 150000, [&](std::string_view packet) {
        return guest.receive(packet, true, 200250);
    }));
    assert(take(guest) == "chat|resume\n");
}

void luaPipes() {
    wchar_t token[33]{};
    std::swprintf(token, 33, L"%032lx", GetCurrentProcessId());
    assert(bridge::open(token));
    const auto openPipe = [&](const wchar_t* suffix) {
        std::wstring name = std::wstring(L"\\\\.\\pipe\\GRC6-") + token + suffix;
        HANDLE pipe = CreateFileW(name.c_str(), GENERIC_READ | GENERIC_WRITE, 0, nullptr, OPEN_EXISTING, 0, nullptr);
        assert(pipe != INVALID_HANDLE_VALUE);
        return pipe;
    };
    HANDLE tx = openPipe(L"-tx"), rx = openPipe(L"-rx");
    auto submit = [&](std::string_view line) {
        DWORD written{};
        assert(WriteFile(tx, line.data(), static_cast<DWORD>(line.size()), &written, nullptr) && written == line.size());
        return SteamCommand(nullptr);
    };
    auto read = [&]() {
        DWORD size{}, read{};
        assert(ReadFile(rx, &size, sizeof(size), &read, nullptr) && read == sizeof(size));
        assert(size && size <= play::maxLine);
        std::string line(size, '\0');
        assert(ReadFile(rx, line.data(), size, &read, nullptr) && read == size && line.back() == '\n');
        return line;
    };
    step = Step::Active;
    resetGameplay();
    assert(!submit("chat|not verified\n") && !submit("member|bad|3\n"));
    assert(submit("member|menu|0\n") && location == "menu|0");
    assert(!command("member|classic|2", 100, true) && !command("chat|test", 100, true));
    assert(SteamRoomEvent(nullptr) && read() == "clear|all\n");
    host = true;
    seat = 1;
    resetLane(1,1);
    RoomEvents guests[3];
    for (int i=2; i<=4; ++i) {
        auto& link = links[i-2];
        auto& other = guests[i-2];
        auto id = guestId+i-2;
        resetLane(i,100+i);
        link.events.enter(testRoom,ownerId,"A",9002517);
        other.enter(testRoom,id,"B",9002517);
        assert(link.events.connect(id,ownerSession,"B") && other.connect(ownerId,guestSession,"A"));
        link.ready = true;
        assert(other.chat("one|1",500,[&](std::string_view packet) { return acceptFrame(link,packet,true,500); }));
        assert(SteamRoomEvent(nullptr) && read() == "info|" + std::string(roles[i]) + "|" +
            std::to_string(id) + "|9002517|loading|0|B\n");
        assert(SteamRoomEvent(nullptr) && read() == "chat|" + std::string(roles[i]) + "|one|1\n");
        assert(acceptFrame(link,envelope('G',i,1)+"X 1\n",true,501));
        assert(acceptFrame(link,envelope('G',i,1)+"X 2\n",true,502));
        assert(!acceptFrame(link,envelope('G',i==2?3:2,1)+"X 3\n",true,503));
        std::string pose = std::to_string(i)+"X 18\n";
        DWORD written{};
        assert(WriteFile(tx,pose.data(),DWORD(pose.size()),&written,nullptr) && SteamOffer(nullptr));
    }
    assert(peerCount()==3);
    playing = true;
    assert(localLossBasisPoints("Current rates:\n Quality: 98% Dropped: 1.25% WeirdSeq: 0.75%\n Lifetime stats:") == 125);
    assert(localLossBasisPoints("Current rates:\n Lifetime stats:\n Quality: Dropped: 16%") < 0);
    assert(localLossBasisPoints("Current rates:\n Quality: Dropped: 110%\n Lifetime stats:") < 0);
    assert(localLossBasisPoints("Current rates:\n Quality: ???\n Lifetime stats:\n Quality: Dropped: 3%") < 0);
    assert(SteamNetStats(nullptr) && read()=="2 -1 -1 0\n3 -1 -1 0\n4 -1 -1 0\n");
    auto measured = nowMs();
    for (auto& link: links) {
        link.health.lastPacket=measured;
        link.health.nextSample=measured+250;
    }
    SteamNetworkingQuickConnectionStatus stats{};
    stats.m_nPing=53;
    stats.m_flConnectionQualityLocal = 1;
    stats.m_flConnectionQualityRemote = .843f;
    stats.m_cbPendingReliable = 122;
    stats.m_cbPendingUnreliable = 48;
    stats.m_usecQueueTime = 9700;
    links[0].health.measure(stats,measured);
    auto& health = links[0].health;
    assert(qualityBasisPoints(health.latest.m_flConnectionQualityLocal)==10000);
    assert(qualityBasisPoints(health.latest.m_flConnectionQualityRemote)==8430);
    assert(qualityBasisPoints(-1)==-1 && qualityBasisPoints(1.1f)==-1);
    assert(health.peakPending==170 && health.peakQueue==9700);
    stats.m_cbPendingReliable = stats.m_cbPendingUnreliable = stats.m_usecQueueTime = 0;
    health.measure(stats,measured);
    assert(health.pendingBytes==0 && health.peakPending==170 && health.peakQueue==9700);
    reportLink(links[0],measured);
    assert(!health.peakPending && !health.peakQueue);
    stats.m_nPing=81;
    stats.m_flConnectionQualityLocal = .968f;
    links[1].health.measure(stats,measured);
    stats.m_nPing=109;
    links[2].health.detailLoss=125;
    links[2].health.measure(stats,measured);
    assert(SteamNetStats(nullptr) && read()=="2 53 0 0\n3 81 320 1\n4 109 125 0\n");
    host=false;
    assert(SteamNetStats(nullptr) && read()=="1 53 0 0\n");
    links[0].health.lastPacket=measured-3100;
    assert(SteamNetStats(nullptr) && read()=="1 -1 -1 0\n");
    links[0].ready=false;
    assert(!SteamNetStats(nullptr));
    links[0].ready=true;
    host=true;
    stats.m_nPing=-1;
    stats.m_flConnectionQualityLocal=-1;
    links[2].health.measure(stats,measured);
    assert(links[2].health.lossBasisPoints==-1 && links[2].health.ping==-1);
    std::puts("Network HUD PASS: Steam loss, estimates, stale/unknown, host and guest via local pipe");
    assert(submit("chat|all\n"));
    location = "expert|9";
    for (auto& link : links) assert(sendMember(link));
    for (int i=2; i<=4; ++i) {
        std::string pose;
        assert(bridge::detail::outgoing[i].take(pose) && pose=="X 18\n");
        assert(SteamTake(nullptr) && read() == std::to_string(i)+"X 2\n");
    }
    assert(!SteamTake(nullptr));
    assert(links[0].queue.front()[0]=='I' && links[0].queue[1]=="C3one|1");
    auto& target=links[2].queue;
    target.clear();
    const auto relay = envelope('G',2,4);
    LinkHealth remote;
    assert(!acceptFrame(links[1],remote.probe(222),false,500));
    assert(acceptFrame(links[1],remote.probe(223),true,501));
    assert(links[1].health.enabled && !links[0].health.enabled && !links[2].health.enabled);
    assert(remote.receive(links[1].health.probe(502),true,224));
    assert(acceptFrame(links[1],remote.probe(225),true,503) && links[1].health.lastAck==502);
    const std::string tail = " 3 400.000 0.000 88.000 0.000 0 1 0 1 0.0 0.0 0.0 0.0 0 e58aa0e585a5e696b9 -\n";
    for (int n : {4, 8, 5}) assert(acceptFrame(links[0],relay+"D "+std::to_string(n)+tail,false,510));
    assert(links[2].flow.relayIn==3 && links[2].flow.relayDiscarded==2);
    assert(lanes[2].relay[4].bytes == relay+"D 8"+tail);
    assert(lanes[2].relay[3].bytes.empty() && target.empty());
    resetLane(4,104);
    assert(lanes[2].relay[4].bytes.empty());
    assert(acceptFrame(links[0],relay+"D 9"+tail,false,515));
    auto world = envelope('W',2,4)+"W1 4 v1 v2 classic_01_04_vr1 1 0";
    assert(!command("world|W1 4 v1 v2 classic_01_04_vr1 1 0",520));
    assert(!acceptFrame(links[0],world,true,520) && target.empty());
    const std::string press = "T1 4 v1 v2 classic_01_04 1 1 1.1";
    const auto button = envelope('T',2,4) + press;
    const std::string race = "T1 4 race from_1 to_1 3 run_2 1 1.10_30 2._6";
    assert(command("world|"+race,520) && target.back()==envelope('T',1,4)+race);
    target.clear();
    assert(acceptFrame(links[0],envelope('T',2,4)+race,true,520));
    assert(target.size()==1 && target.front()==envelope('T',2,4)+race);
    target.clear();
    assert(!acceptFrame(links[0],envelope('T',2,4)+"W1 4 v1 v2 classic_01_04 1 1 1.1.1",true,520));
    assert(!command("world|T1 1 v1 v2 classic_01_04 1 0",520));
    assert(!acceptFrame(links[0],button,false,520));
    assert(!acceptFrame(links[0],envelope('T',2,3)+press,true,520));
    assert(!acceptFrame(links[0],button+"\n",true,520));
    assert(!acceptFrame(links[0],button+std::string(900,'a'),true,520));
    target.resize(128);
    assert(acceptFrame(links[0],button,true,520));
    assert(links[2].overflow && !links[0].overflow);
    links[2].overflow=false;
    target.clear();
    assert(target.empty() && command("world|"+press,520));
    assert(target.size()==1 && target.back()==envelope('T',1,4)+press);
    target.clear();
    assert(acceptFrame(links[0],button,true,520));
    assert(target.size()==1 && target.front()==button && lanes[2].relay[4].bytes==relay+"D 9"+tail);
    target.clear();
    assert(acceptFrame(links[0],envelope('G',2,4)+"X 91\n",true,520));
    assert(target.size()==1 && target.back().substr(envelopeSize)=="X 91\n");
    assert(lanes[2].relay[4].bytes.empty());
    PoseTimes times;
    times.observe(30, 25000, 30000);
    times.observe(180, 100000, 180000);
    assert(times.count==2 && times.pollGap==150 && times.sdkGap==75 && times.queueDelay==80);
    assert(!acceptFrame(links[0],world,false,520));
    host=false;
    seat=4;
    resetLane(2);
    assert(acceptFrame(links[0],links[0].queue[0],true,525) && lanes[3].stamp == 103);
    resetLane(2,102);
    assert(!acceptFrame(links[0],world,true,530));
    assert(acceptFrame(links[0],button,true,530));
    assert(events.back()=="world|join|"+press+"\n");
    assert(acceptFrame(links[0],target.back(),true,530));
    assert(SteamTake(nullptr) && read()=="2X 91\n");
    const auto beforeLeave = localCoalesced(links[0]);
    bridge::detail::outgoing[2].put("X 10\n");
    bridge::detail::outgoing[2].put("X 11\n");
    assert(localCoalesced(links[0])==beforeLeave+1);
    assert(acceptFrame(links[0],"L2",true,540) && events.back()=="clear|join\n");
    assert(localCoalesced(links[0])==beforeLeave+1);
    resetLane(2,800);
    assert(localCoalesced(links[0])==beforeLeave+1);
    assert(acceptFrame(links[0],world,true,550) && events.back()=="clear|join\n");
    assert(acceptFrame(links[0],button,true,550) && events.back()=="clear|join\n");
    assert(acceptFrame(links[0],target.back(),true,550) && !SteamTake(nullptr));
    assert(acceptFrame(links[0],envelope('G',2,4)+"X 1\n",true,560));
    assert(SteamTake(nullptr) && read()=="2X 1\n");
    CloseHandle(rx);
    CloseHandle(tx);
    CloseHandle(bridge::detail::rx);
    CloseHandle(bridge::detail::tx);
}
} // namespace

int main() {
    connectivity();
    packetFlow();
    validation();
    orderedTraffic(12345678, 9002517); // Unknown positive build IDs remain valid.
    orderedTraffic(9002517, 6504569);
    orderedTraffic(6504569, 9002517);
    orderedTraffic(6504569, 6504569);
    isolation();
    std::puts("Build exchange PASS: 9002517 and 6504569 both ways, 6504569 pair, unknown ID, build change on reconnect");
    boundedQueue();
    luaPipes();
    std::puts("Room events PASS: four seats, directed relays, stale seat epochs, verified links, UTF-8, raw pipes, ordered chat, retries, rate cap, reconnect, queue, Lua exports");
}
