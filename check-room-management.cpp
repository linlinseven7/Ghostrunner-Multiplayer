// Ghostrunner Multiplayer
// Exercise the real command, packet, recovery and lobby paths offline.
#undef NDEBUG
#define NOMINMAX
#include <windows.h>
#include <cassert>
#include <map>
#include <vector>
#include "steam_api.h"
#include "isteamnetworkingsockets.h"
#include "isteamnetworkingutils.h"
#include "lobby.h"

using namespace trial;
constexpr Id lobbyId = 109775242900333706ULL;
constexpr Id ownerId = 76561197960265740ULL;
constexpr Id guestId = ownerId + 1;
constexpr Id otherId = ownerId + 2;

struct TestLobby {
    Id owner = ownerId;
    std::vector<Id> members{ownerId};
    std::map<std::string, std::string> fields;
    std::map<Id, std::map<std::string, std::string>> memberData;
    ELobbyType type{};
    bool joinable{};
    int limit{}, leaves{}, failWrites{};
    SteamAPICall_t CreateLobby(ELobbyType value, int count) {
        type = value;
        limit = count;
        return 1;
    }
    void LeaveLobby(CSteamID) { ++leaves; }
    bool SetLobbyType(CSteamID, ELobbyType value) { type = value; return true; }
    bool SetLobbyMemberLimit(CSteamID, int count) { limit = count; return true; }
    bool SetLobbyJoinable(CSteamID, bool value) { joinable = value; return true; }
    int GetLobbyMemberLimit(CSteamID) { return limit; }
    int GetNumLobbyMembers(CSteamID) { return int(members.size()); }
    const char* GetLobbyData(CSteamID, const char* key) { return fields[key].c_str(); }
    bool SetLobbyData(CSteamID, const char* key, const char* value) {
        if (failWrites && !std::strcmp(key, "grc-start")) {
            --failWrites;
            return false;
        }
        fields[key] = value;
        return true;
    }
    bool DeleteLobbyData(CSteamID, const char* key) { return fields.erase(key) != 0; }
    const char* GetLobbyMemberData(CSteamID, CSteamID id, const char* key) {
        return memberData[id.ConvertToUint64()][key].c_str();
    }
    void SetLobbyMemberData(CSteamID, const char* key, const char* value);
    void AddRequestLobbyListDistanceFilter(ELobbyDistanceFilter) {}
    void AddRequestLobbyListResultCountFilter(int) {}
    void AddRequestLobbyListStringFilter(const char*, const char*, ELobbyComparison) {}
    SteamAPICall_t RequestLobbyList() { return 2; }
    bool RequestLobbyData(CSteamID) { return true; }
    int rejoins{};
    SteamAPICall_t JoinLobby(CSteamID id) {
        assert(id.ConvertToUint64() == lobbyId);
        return 3 + rejoins++;
    }
} testLobby;

struct TestSockets {
    SteamNetConnectionInfo_t info{};
    int closed{}, accepted{}, sent{}, reads{}, closedListeners{};
    bool loseSend{};
    bool GetIdentity(SteamNetworkingIdentity*) { return false; }
    bool GetConnectionInfo(HSteamNetConnection, SteamNetConnectionInfo_t* out) { *out = info; return true; }
    bool GetQuickConnectionStatus(HSteamNetConnection, SteamNetworkingQuickConnectionStatus*) { return false; }
    int GetDetailedConnectionStatus(HSteamNetConnection, char*, int) { return -1; }
    HSteamListenSocket CreateListenSocketP2P(int port, int, const void*) { return port == 437 ? 23 : 24; }
    bool CloseListenSocket(HSteamListenSocket) { ++closedListeners; return true; }
    bool forcedSdr{};
    HSteamNetConnection ConnectP2P(const SteamNetworkingIdentity&, int port, int count, const SteamNetworkingConfigValue_t* options) {
        forcedSdr = port == 437 && count == 1 && options && options->m_eValue == 104 &&
            options->m_eDataType == k_ESteamNetworkingConfig_Int32 && options->m_val.m_int32 == 0;
        return 42;
    }
    bool CloseConnection(HSteamNetConnection, int why, const char*, bool) { closed = why; return true; }
    EResult AcceptConnection(HSteamNetConnection) { ++accepted; return k_EResultOK; }
    EResult SendMessageToConnection(HSteamNetConnection, const void*, uint32, int, int64*) {
        ++sent;
        return loseSend ? k_EResultFail : k_EResultOK;
    }
    int ReceiveMessagesOnConnection(HSteamNetConnection, SteamNetworkingMessage_t**, int) { ++reads; return 0; }
} testSockets;

struct TestSteam {
    void InitRelayNetworkAccess() {}
    ESteamNetworkingGetConfigValueResult GetConfigValue(ESteamNetworkingConfigValue, ESteamNetworkingConfigScope,
            intptr_t, ESteamNetworkingConfigDataType*, void*, size_t*) {
        return k_ESteamNetworkingGetConfigValue_BadValue;
    }
    SteamNetworkingMicroseconds GetLocalTimestamp() { return 0; }
    float GetLocalPingLocation(SteamNetworkPingLocation_t&) { return -1; }
    void ConvertPingLocationToString(const SteamNetworkPingLocation_t&, char*, int) {}
    bool ParsePingLocationString(const char*, SteamNetworkPingLocation_t&) { return false; }
    int EstimatePingTimeFromLocalHost(const SteamNetworkPingLocation_t&) { return -1; }
    const char* GetPersonaName() { return "Steam Player"; }
    const char* GetFriendPersonaName(CSteamID) { return "Teammate"; }
    bool RequestUserInformation(CSteamID, bool) { return true; }
    EFriendRelationship GetFriendRelationship(CSteamID) { return k_EFriendRelationshipNone; }
    void ActivateGameOverlayInviteDialog(CSteamID) {}
    bool IsOverlayEnabled() { return true; }
    uint32 GetAppID() { return 1139900; }
    bool online = true, complete{};
    Id entered = lobbyId;
    EChatRoomEnterResponse response = k_EChatRoomEnterResponseSuccess;
    bool BLoggedOn() { return online; }
    CSteamID GetSteamID();

    bool GetAPICallResult(SteamAPICall_t call, void* data, int length, int callback, bool*) {
        if (call < 3 || !complete) return false;
        assert(callback == LobbyEnter_t::k_iCallback && length == sizeof(LobbyEnter_t));
        auto& result = *static_cast<LobbyEnter_t*>(data);
        result.m_ulSteamIDLobby = entered;
        result.m_EChatRoomEnterResponse = response;
        return true;
    }
    bool IsAPICallCompleted(SteamAPICall_t call, bool*) { return call >= 3 && complete; }
} testSteam;

#define ISteamMatchmaking TestLobby
#define ISteamNetworkingSockets TestSockets
#define ISteamNetworkingUtils TestSteam
#define ISteamFriends TestSteam
#define ISteamUtils TestSteam
#define ISteamUser TestSteam
#include "steam-pair.cpp"

CSteamID TestSteam::GetSteamID() { return CSteamID(localId); }

void TestLobby::SetLobbyMemberData(CSteamID, const char* key, const char* value) {
    memberData[localId][key] = value;
}

namespace {
RoomEvents participants[slots+1];

void createParty() {
    releaseRoom();
    testLobby = TestLobby{};
    testSteam = TestSteam{};
    testSockets = TestSockets{};
    localId = ownerId;
    step = Step::Browsing;
    playing = false;
    std::strcpy(initialCode, "GR-ABC123");
    assert(command("create|4|classic|0|public|1|1|1|1|Team|", 100));
    LobbyCreated_t result{};
    result.m_eResult = k_EResultOK;
    result.m_ulSteamIDLobby = lobbyId;
    created(result, 150);
    assert(ownsRoom() && visit && current.count == 1 && testLobby.joinable);
    assert(!current.teleport && command("member|menu|0", 200));
}

void moveMember(int index, std::string_view destination) {
    auto& peer = participants[index];
    assert(peer.member(destination));
    assert(peer.flushMember([&](std::string_view bytes) {
        return acceptFrame(links[index-2], bytes, true, 260);
    }));
}

void addMember(int index, Id id) {
    testLobby.members.push_back(id);
    testLobby.memberData[id][visitKey] = std::to_string(950 + index);
    assert(roster.refresh());
    showRoom(roster.count);
    auto& link = links[index-2];
    link = Link{};
    link.handle = 40 + index;
    link.handshake = Handshake{Id(100+index), Id(200+index), 210, true};
    link.peer = id;
    link.ready = playing = true;
    resetLane(index, link.handshake.sentAt);
    link.events.enter(lobbyId, ownerId, "Host", 9002517);
    assert(link.events.connect(id, link.handshake, "Teammate"));
    auto& peer = participants[index];
    peer.enter(lobbyId, id, "Teammate", 9002517);
    assert(peer.connect(ownerId, Handshake{Id(200+index), Id(100+index), 220, true}, "Host"));
    moveMember(index, "menu|0");
}

bool keyMatches(std::string_view password) {
    RoomKey expected;
    UCHAR sample[] = {1, 2, 3}, actual[32], reference[32];
    assert(expected.setPassword(password, current.label));
    assert(roomKey.sign(sample, sizeof(sample), actual) && expected.sign(sample, sizeof(sample), reference));
    return std::memcmp(reference, actual, 32) == 0;
}

void switchToGuest(const Room& before) {
    closeLinks();
    resetGameplay();
    host = false;
    listener = 0;
    activeListener.store(0);
    current = before;
    preferredMode = "classic";
    preferredLevel = 0;
    nextRound.reset();
    roomKey.clear();
    localId = guestId;
    assert(decimalId(testLobby.memberData[localId][visitKey].c_str(), visit));
    assignSeat(4, 104);
    links[0].handle = 44;
    links[0].ready = playing = true;
    links[0].peer = ownerId;
    links[0].handshake = Handshake{204, 104, 300, true};
}

void outageWithHealthyPeers() {
    createParty();
    addMember(2,guestId);
    addMember(3,otherId);
    addMember(4,otherId+1);
    const auto rules = testLobby.fields;
    const auto originalVisit = visit;
    testSteam.online = false;
    assert(!ownsRoom() && !command("invite",300));
    assert(!command("edit|4|expert|1|private|0|0|0|0|Wrong|keep|",301));
    assert(!command("kick|2|" + std::to_string(guestId),302));
    assert(!command("map|classic|2",303) && !command("matched",304));
    assert(!command("refresh",305) && !command("route|auto",306));
    assert(testLobby.fields == rules && !testSockets.closed && peerCount(true) == 3);
    assert(command("chat|stay online",400));
    for (Id t : {500,1500,2500}) {
        active(t);
        assert(step == Step::Active && playing && authority.state == Authority::Offline);
        for (auto& link : links) assert(!flushLink(link,t,sendPacket));
    }
    assert(testSockets.reads >= 9 && testSockets.sent >= 3);
    testSteam.online = true;
    active(3500);
    assert(testLobby.rejoins == 1 && authority.pending() && !ownsRoom());
    testSteam.complete = true;
    active(3700);
    assert(!ownsRoom() && authority.pending());
    active(4300);
    assert(ownsRoom() && peerCount(true) == 3 && !testSockets.closed);
    assert(fullListing.rules == current.settings());
    assert(visit == originalVisit && testLobby.memberData[ownerId][visitKey] == std::to_string(originalVisit));
    testLobby.members = {guestId,guestId,otherId};
    active(4600);
    assert(!ownsRoom() && roster.count == 4 && playing);
    testLobby.members = {ownerId,guestId,otherId,otherId+1};
    active(4800);
    active(5500);
    assert(ownsRoom() && !testSockets.closed);
    std::puts("Outage PASS: instant command guard, four seats, send/receive, same visit, invalid roster, no teardown");
}

void ownershipGrace() {
    createParty();
    addMember(2,guestId);
    switchToGuest(current);
    testSockets.closed = 0;
    testLobby.owner = guestId;
    testLobby.members = {guestId};
    active(500);
    active(3600);
    assert(authority.pending() && playing && !host && links[0].ready && !testSockets.closed);
    testLobby.owner = ownerId;
    testLobby.members = {ownerId,guestId};
    active(3800);
    active(4500);
    assert(!authority.pending() && !host && playing && !testSockets.closed);
    testLobby.members.clear();
    active(4800);
    testLobby.owner = guestId;
    testLobby.members = {guestId};
    active(5000);
    active(10799);
    assert(!host && playing && !ownsRoom());
    active(11000);
    assert(host && ownsRoom() && current.owner == guestId && !playing && seat == 1);
    assert(returning(ownerId) && !testLobby.joinable);
    active(11200);
    assert(returnOpen && testLobby.joinable && returning(ownerId));
    active(11000 + returnWindow);
    assert(!returnOpen && !returning(ownerId) && !testLobby.joinable);
    std::puts("Grace PASS: transient owner change retained socket, sustained 6s promoted once, bounded return window");
}

void reconnectAfterSteam() {
    createParty();
    addMember(2,guestId);
    const auto oldVisit = visit;
    testSteam.online = false;
    testSockets.loseSend = true;
    assert(command("chat|last message",500));
    SteamFlush(nullptr);
    assert(!playing && !ownsRoom() && !links[0].handle && authority.pending());
    active(347000);
    assert(!ownsRoom() && !testLobby.rejoins && step == Step::Active);
    testSteam.online = true;
    active(347300);
    assert(!ownsRoom() && testLobby.rejoins == 1 && authority.join);
    testLobby.owner = guestId;
    testLobby.fields["grc-owner"] = std::to_string(guestId);
    testSteam.complete = true;
    testSockets.loseSend = false;
    active(347500);
    active(353500);
    assert(visit == oldVisit && !host && !ownsRoom() && !listener && !activeListener.load());
    assert(current.owner == guestId && links[0].peer == guestId && recoveryDeadline);
    assert(!seat && authority.changedOwner);
    testLobby.memberData[guestId][heartbeatKey] = "0";
    auto& link = links[0];
    link.handshake = Handshake{310,410,353800,true};
    link.events.enter(lobbyId,ownerId,"A",6504569);
    assert(link.events.connect(guestId,link.handshake,"B"));
    assert(acceptFrame(link,"S2",true,354000));
    assert(seat == 2 && playing && !ownsRoom() && !authority.notify);
    std::puts("Rejoin PASS: send_failed, 347s outage, exact lobby and visit, listener retired, original host verified as seat 2");
}

void retryDuringVerification() {
    createParty();
    addMember(2,guestId);
    auto& link = links[0];
    away = true;
    returningMembers[1] = guestId;
    testLobby.memberData[guestId][heartbeatKey] = "1";
    link.rejoining = true;
    verifyLink(link,500);
    assert(link.checking && returning(guestId));
    removeGuest(link,3600,"verification_timeout");
    assert(returning(guestId) && !link.ready);
    link.peer = guestId;
    link.handle = 45;
    link.ready = link.rejoining = true;
    verifyLink(link,3900);
    confirmLink(link,4300);
    assert(playing && !link.checking && !returning(guestId));
    std::puts("Verification PASS: return eligibility survives timeout and ends on confirmation");
}

void cancelledRejoin() {
    for (auto failure : {"leave", "kicked", "expired", "mismatch", "timeout", "full"}) {
        createParty();
        testSteam.online = false;
        active(500);
        testSteam.online = true;
        active(900);
        assert(!ownsRoom() && authority.join);
        if (!std::strcmp(failure,"leave")) {
            assert(command("leave",1000) && !abandonedJoins.empty());
            testSteam.complete = true;
            drainAbandonedJoins();
            assert(abandonedJoins.empty() && testLobby.leaves == 2);
        } else {
            testSteam.complete = true;
            if (!std::strcmp(failure,"expired")) testSteam.response = k_EChatRoomEnterResponseDoesntExist;
            if (!std::strcmp(failure,"mismatch")) testSteam.entered = lobbyId+1;
            if (!std::strcmp(failure,"kicked")) testLobby.fields[removedKey] = "|" + std::to_string(visit) + "|";
            if (!std::strcmp(failure,"timeout")) testSteam.complete = false;
            if (!std::strcmp(failure,"full")) testSteam.response = k_EChatRoomEnterResponseFull;
            active(1200);
            if (step == Step::Active) {
                assert(!ownsRoom());
                active(13000);
                active(31000);
            }
            testSteam.complete = true;
            drainAbandonedJoins();
        }
        assert(step == Step::Searching && !host && !lobby.IsValid() && !playing && !authority.pending());
    }
    std::puts("Cleanup PASS: voluntary leave with late reply, kick, deletion, wrong lobby, timeout, full, no resurrection");
}

void forcedSdrMigration() {
    createParty();
    addMember(2,otherId);
    addMember(4,guestId);
    switchToGuest(current);
    playing = false;
    links[0].checking = true;
    assert(command("route|sdr",500) && step == Step::Recovering && routing.forceSdr);
    testLobby.owner = otherId;
    testLobby.members = {guestId,otherId};
    testLobby.fields["grc-owner"] = std::to_string(otherId);
    recoverRoom(600);
    assert(step == Step::Recovering && current.owner == ownerId);
    recoverRoom(600 + ownerGrace);
    assert(current.owner == otherId && links[0].peer == otherId);
    assert(routing.forceSdr && testSockets.forcedSdr && !links[0].via);
    assert(command("route|auto",700 + ownerGrace) && step == Step::Recovering && !routing.forceSdr);
    recoverRoom(3100 + ownerGrace);
    assert(links[0].peer == otherId && !testSockets.forcedSdr);
    std::puts("SDR PASS: first verification, owner migration and cancellation during connection");
}

void helperSelection() {
    createParty();
    addMember(2,otherId);
    addMember(3,otherId+1);
    addMember(4,guestId);
    switchToGuest(current);
    routeListener.store(24);
    assert(tickets[1].install(localId,visit,std::string(32,'x')));
    for (int i=2; i<=3; ++i) {
        const auto id = otherId+i-2;
        testLobby.memberData[id][routeKey] = "1";
        rememberPeer(i,id);
    }
    routing.failures = 2;
    assert(!chooseHelper(11000));
    routing.failures = 3;
    auto sample = [](int index, Id stamp, Id delay) {
        alternate[index].sent(stamp,true);
        alternate[index].reply(stamp,stamp+delay);
    };
    sample(2,1000,10);
    sample(2,1300,10);
    assert(!std::strcmp(routeStatus(alternate[2].read(1400),1400,false),"testing"));
    sample(2,1600,10);
    for (Id stamp : {10000,10300,10600}) sample(3,stamp,80);
    assert(chooseHelper(11000)==2);
    routing.failedTest[2] = true;
    assert(chooseHelper(11000)==3);
    routing.failedTest[2] = false;
    assert(chooseHelper(17000)==3);
    for (Id stamp : {11200,11500,11800,12100}) alternate[2].sent(stamp,true);
    assert(chooseHelper(14000)==3);
    alternate[3] = {};
    assert(chooseHelper(14000)==3);
    routing.cooldown[3] = 16000;
    assert(chooseHelper(14000)==2);
    std::puts("Routes PASS: partial replies, latency, failures, stale samples, loss and cooldown");
}

void recoveryFallback(bool helper) {
    createParty();
    if (helper) addMember(2,otherId);
    addMember(4,guestId);
    switchToGuest(current);
    if (helper) {
        routeListener.store(24);
        assert(tickets[1].install(localId,visit,std::string(32,'x')));
        testLobby.memberData[otherId][routeKey] = "1";
        rememberPeer(2,otherId);
    }
    Id now = 400;
    confirmLink(links[0],now);
    peerLost(++now,"connection_ended");
    assert(!routing.failures);
    for (int attempt=1; attempt<=3; ++attempt) {
        now += 2300;
        recoverRoom(now);
        assert(links[0].peer==ownerId && !links[0].via && !testSockets.forcedSdr);
        now += 5501;
        peerLost(now,"connection_timeout");
        assert(routing.failures==attempt && step==Step::Recovering);
    }
    now += 2300;
    recoverRoom(now);
    assert(recoveryAttempts==4 && recoveryDeadline>now+9000);
    if (helper) {
        assert(links[0].via==2 && links[0].tunnel.helper==otherId && !testSockets.forcedSdr);
        peerLost(++now,"route_unavailable");
        now += 2300;
        recoverRoom(now);
    }
    assert(!routing.forceSdr && links[0].forcedSdr && testSockets.forcedSdr && !links[0].via);
    const auto deadline = recoveryDeadline;
    peerLost(++now,"route_sdr_direct");
    assert(routing.failures==3 && deadline==recoveryDeadline);
    now += 2300;
    recoverRoom(now);
    assert(testSockets.forcedSdr);
    assignSeat(4,104);
    confirmLink(links[0],++now);
    assert(!routing.failures && !recoveryDeadline && links[0].forcedSdr);
    peerLost(++now,"connection_ended");
    recoverRoom(now+2300);
    assert(!links[0].via && !testSockets.forcedSdr && recoveryAttempts==1);
    std::puts(helper ? "Routes PASS: three failures, helper, unavailable helper to SDR" :
                       "Routes PASS: three failures, forced SDR, bounded retries and verified reset");
}

void kickAndRejoin() {
    createParty();
    addMember(2, otherId);
    addMember(4, guestId);
    const auto kick = "kick|4|" + std::to_string(guestId);
    assert(!command(kick, 300, true));
    testLobby.owner = otherId;
    assert(!command(kick, 301) && !command("edit|4|expert|1|private|0|0|0|0|Wrong|keep|", 302));
    testLobby.owner = ownerId;
    assert(command("kick|join|" + std::to_string(guestId), 305));
    assert(command("kick|4|" + std::to_string(ownerId), 306));
    assert(command("kick|4|18446744073709551616", 307));
    assert(peerCount() == 2 && !testSockets.closed);
    returningMembers[3] = guestId;
    assert(command(kick, 310) && !returning(guestId));
    assert(links[0].ready && !links[2].handle && !lanes[4].stamp && current.count == 2);
    assert(links[0].queue.back() == "L4" && events.back() == "clear|4\n");
    assert(testSockets.closed == removedByOwner && removed(954) && !removed(952));
    testSockets.info.m_identityRemote.SetSteamID64(guestId);
    testSockets.info.m_hListenSocket = listener;
    testSockets.info.m_eState = k_ESteamNetworkingConnectionState_Connecting;
    pending[0].handle.store(45);
    acceptIncoming(320);
    assert(!testSockets.accepted && testSockets.closed == removedByOwner);
    testLobby.memberData[guestId][visitKey] = "777";
    pending[0].handle.store(46);
    acceptIncoming(330);
    assert(testSockets.accepted == 1);
    testLobby.memberData[guestId][visitKey] = "954";
    switchToGuest(current);
    invitation.store(lobbyId);
    peerLost(350, "connection_ended");
    assert(step == Step::Searching && !playing && !recoveryDeadline && !invitation.load());
    assert(testLobby.leaves == 1 && !lobby.IsValid());
    std::puts("Kick PASS: authority, exact Steam ID and seat, survivor, visit denial, manual return, no recovery");
}

void editAndMigrate() {
    createParty();
    addMember(4, guestId);
    const auto original = current;
    const std::string edit = "edit|2|killrun|3|friends|panel|countdown|timeball|teleport|0|1|0|0|New|set|hidden|value";
    assert(command("edit|2|killrun|2|friends|0|1|0|0|Room|set|", 301));
    assert(command("edit|2|killrun|2|friends|0|1|0|0|Room|clear|bad", 302));
    assert(command("edit|2|classic|2|private|countdown|0|1|0|0|Room|keep|", 303));
    assert(!current.locked && current.title == "Team");
    testLobby.failWrites = 2;
    assert(command(edit, 304) && current.sameSettings(original) && roomKey.empty());
    assert(testLobby.type == k_ELobbyTypePublic && testLobby.limit == 4 && !testLobby.joinable && repairListing);
    active(500);
    assert(testLobby.joinable && !repairListing && testLobby.fields["grc-title"] == "Team");
    assert(command(edit, 550) && current.locked && keyMatches("hidden|value") && !keyMatches("hidden"));
    assert(current.mode == "killrun" && current.level == 3 && current.teleport && !nextRound);
    assert(testLobby.type == k_ELobbyTypeFriendsOnly && current.capacity == 2 && !testLobby.joinable);
    assert(!availableSeat(otherId) && links[2].ready && seat == 1);
    assert(command("world|T1 4 test", 560));
    for (const auto& entry : testLobby.fields) assert(entry.second.find("hidden|value") == std::string::npos);
    const auto update = links[2].queue.front();
    assert(update[0] == 'U' && update.find("hidden|value") == std::string::npos);
    assert(!acceptFrame(links[2], envelope('U', 4, 1) + update.substr(envelopeSize), true, 570));
    switchToGuest(original);
    auto& link = links[0];
    assert(!command(edit, 590) && !command("kick|4|" + std::to_string(guestId), 591));
    assert(!acceptFrame(link, update, false, 600));
    assert(!acceptFrame(link, update.substr(0, update.size()-1), true, 610));
    auto stale = update;
    stale[3 + sizeof(Id)] ^= 1;
    assert(acceptFrame(link, stale, true, 620) && current.sameSettings(original) && roomKey.empty());
    assert(acceptFrame(link, update, true, 630) && keyMatches("hidden|value"));
    assert(current.title == "New" && current.locked && current.teleport && current.count == 2);
    testLobby.owner = guestId;
    testLobby.members = {guestId};
    routing.forceSdr = true;
    peerLost(700, "lobby_members_changed");
    assert(!ownsRoom() && authority.pending() && routing.forceSdr);
    recoverRoom(700+ownerGrace);
    assert(!routing.forceSdr);
    assert(ownsRoom() && current.owner == guestId && keyMatches("hidden|value") && current.count == 1);
    assert(command("member|menu|0", 710) && command("menu", 720));
    assert(command("edit|4|expert|1|public|1|1|1|0|Promoted|clear|", 730));
    assert(current.title == "Promoted" && !current.locked && roomKey.empty() && current.mode == "expert");
    assert(testLobby.type == k_ELobbyTypePublic && testLobby.limit == 4 && testLobby.joinable);
    std::puts("Edit PASS: invalid input, rollback/retry, sparse seat, private key, reliable update, promotion and unlock");
}

void delayedRules() {
    createParty();
    addMember(2, otherId);
    addMember(4, guestId);
    assert(command("edit|2|classic|0|public|1|1|1|1|Small|keep|", 300));
    assert(current.capacity == 4 && current.title == "Team");
    moveMember(2, "loading|0");
    assert(command("edit|3|expert|3|public|1|1|1|1|Denied|keep|", 320));
    assert(current.mode == "classic" && current.title == "Team");
    assert(command("member|classic|7", 330) && command("map|classic|7", 340));
    moveMember(4, "classic|7");
    const auto before = current;
    assert(command("edit|3|classic|0|private|panel|teleport|0|0|0|0|Playing|keep|", 350));
    assert(nextRound && current.sameRound(before) && current.teleport && !current.late && !testLobby.joinable);
    assert(current.level == 7 && preferredLevel == 0 && scheduledRoom().level == 0 && !nextRound->share);
    const auto pendingUpdate = links[2].queue.back();
    assert(command("member|menu|0", 360) && command("menu", 370));
    moveMember(4, "menu|0");
    active(600);
    assert(nextRound && current.share && current.pickups);
    moveMember(2, "menu|0");
    active(850);
    assert(!nextRound && !current.share && current.panels && !current.pickups && !current.consoles);
    const auto activated = links[2].queue.back();
    switchToGuest(before);
    assert(acceptFrame(links[0], pendingUpdate, true, 900) && nextRound && current.share && current.teleport);
    assert(acceptFrame(links[0], activated, true, 901) && !nextRound && !current.share && current.panels);
    createParty();
    assert(command("member|classic|1", 1000) && command("map|classic|1", 1010));
    assert(command("edit|3|classic|0|public|0|1|0|0|Solo|keep|", 1020) && nextRound && current.share);
    assert(command("member|menu|0", 1030) && command("menu", 1040));
    active(1200);
    assert(!nextRound && !current.share && current.title == "Solo");
    std::puts("Rules PASS: capacity guard, loading veto, live switches, preferred level, all-menu and solo activation");
}
} // namespace

int main(int argc, char** argv) {
    if (argc > 1) assert(MultiByteToWideChar(CP_UTF8,0,argv[1],-1,logPath,32768));
    rooms = &testLobby;
    account = &testSteam;
    network = &testSteam;
    sockets = &testSockets;
    friends = &testSteam;
    utils = &testSteam;
    lobbyOwner = [](intptr_t, CSteamID) -> uint64 { return testLobby.owner; };
    lobbyMember = [](intptr_t, CSteamID, int index) -> uint64 { return testLobby.members.at(index); };
    outageWithHealthyPeers();
    ownershipGrace();
    reconnectAfterSteam();
    retryDuringVerification();
    cancelledRejoin();
    kickAndRejoin();
    editAndMigrate();
    delayedRules();
    helperSelection();
    recoveryFallback(false);
    recoveryFallback(true);
    forcedSdrMigration();
    releaseRoom();
}
