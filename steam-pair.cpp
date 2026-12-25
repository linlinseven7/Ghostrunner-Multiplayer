// Ghostrunner Multiplayer
// Four-seat Steam lobby and continuous gameplay test. The game owns Steam initialization and callbacks.
#define NOMINMAX
#include <windows.h>
#include <imm.h>
#include <msctf.h>
#include <wrl/client.h>
#include <atomic>
#include <chrono>
#include <cwchar>
#include <optional>
#include "steam_api.h"
#include "isteamnetworkingsockets.h"
#include "isteamnetworkingutils.h"
#include "lobby.h"
#include "room-auth.h"
#include "room-events.h"
#include "route.h"
#include "gameplay.h"
#include "bridge.h"

namespace {
using namespace trial;
constexpr int kPort = 437;
constexpr int wrongPassword = 1437;
constexpr int removedByOwner = 1438;
constexpr ULONGLONG kWait = 20 * 60 * 1000;
enum class Step { Login, Creating, Publishing, Searching, Browsing, Invited, Joining, Checking, Active, Recovering, Finished };
Step step = Step::Login;
wchar_t logPath[32768], consolePath[32768];
ISteamNetworkingSockets* sockets;
ISteamNetworkingUtils* network;
ISteamMatchmaking* rooms;
ISteamUser* account;
ISteamUtils* utils;
ISteamFriends* friends;
std::atomic<Id> invitation{0};
Id invitedId, nextConsole, nextPing;
bool changed, filtered, postedPing, away;
std::string preferredMode;
RoomKey roomKey;
SteamAPICall_t browseRequest{};
Id browseStarted{};
// An explicit game directory can differ from the branch installed in Steam.
// Run.ps1 identifies that build from the verified Shipping executable.
int installedBuild{};
Id nextNames;
int preferredLevel;
// Preserve the room's selection rules independently of the host's advertised live map.
std::string preference() { return preferredMode + "|" + std::to_string(preferredLevel); }
Id returningMembers[slots]{};
bool returning(Id id) {
    return id && std::find(std::begin(returningMembers), std::end(returningMembers), id) != std::end(returningMembers);
}
char initialCode[10];
CSteamID lobby;
SteamAPICall_t request;
HSteamListenSocket listener;
// Use the SDK flat exports for CSteamID returns across the Win64 toolchain boundary.
using OwnerFn = uint64 (S_CALLTYPE*)(intptr_t, CSteamID);
using MemberFn = uint64 (S_CALLTYPE*)(intptr_t, CSteamID, int);
using IndexFn = uint64 (S_CALLTYPE*)(intptr_t, int);
using RemoveCallback = void (S_CALLTYPE*)(CCallbackBase*);
OwnerFn lobbyOwner;
MemberFn lobbyMember;
IndexFn lobbyIndex;
RemoveCallback removeCallback;
Id localId, startAt, requestAt, nextSearch, nextPoll, nextMembers;
bool host, selfTest, playing;
Room current, choices[maxRooms];
std::optional<Room> nextRound;
Id nextRoundCheck{};
bool repairListing{};
int choiceCount, queries, previousCount;
// Negotiate per Steam member. Older builds stay on their original packet set.
constexpr char heartbeatKey[] = "grc-heartbeat";
constexpr char visitKey[] = "grc-visit";
constexpr char removedKey[] = "grc-removed";
Id visit{};
// Steam's quick quality includes out-of-order packets. Prefer the separate
// incoming Dropped value from the local end-to-end section when available.
int localLossBasisPoints(std::string_view details) {
    details = details.substr(0,details.find("Primary router:"));
    const auto section = details.find("Current rates:");
    if (section == std::string_view::npos) return -1;
    details.remove_prefix(section);
    const auto end = details.find("Lifetime stats:");
    if (end == std::string_view::npos) return -1;
    details = details.substr(0,end);
    const auto quality = details.find("Quality:");
    if (quality == std::string_view::npos) return -1;
    details.remove_prefix(quality);
    details = details.substr(0,details.find('\n'));
    const auto dropped = details.find("Dropped:");
    if (dropped == std::string_view::npos) return -1;
    float percent{};
    char suffix{};
    const std::string value(details.substr(dropped + 8));
    if (std::sscanf(value.c_str(),"%f%c",&percent,&suffix) != 2 ||
        suffix != '%' || !(percent >= 0 && percent <= 100)) return -1;
    return int(percent * 100 + 0.5f);
}

// Steam's quick quality counts both loss and reordering. Keep it separate from Dropped.
int qualityBasisPoints(float quality) {
    return quality >= 0 && quality <= 1 ? int(quality * 10000 + 0.5f) : -1;
}

struct LinkHealth {
    Id nextProbe{}, lastPoll{}, lastAck{}, graceStart{}, lastSent{}, peerProbe{};
    Id nextSample{}, nextReport{}, suppressed{};
    int pendingBytes{};
    Id lastPacket{}, nextDetail{}, lastHeartbeatIn{}, lastHeartbeatOut{}, sampledAt{}, peakPollGap{};
    SteamNetworkingQuickConnectionStatus latest{};
    int peakPending{};
    SteamNetworkingMicroseconds peakQueue{};
    int ping = -1, lossBasisPoints = -1, detailLoss = -1;
    bool estimated{};
    bool enabled{}, congested{}, wasLoading{};
    Id recentAckAt{};
    unsigned consecutive{};
    bool confirmed() const { return consecutive >= 3; }

    void sample(int bytes) {
        pendingBytes = bytes;
        // Hysteresis keeps transient poses from repeatedly filling a draining queue.
        if (bytes >= 64*1024) congested = true;
        else if (bytes <= 16*1024) congested = false;
    }

    void measure(const SteamNetworkingQuickConnectionStatus& stats, Id now) {
        latest = stats;
        sampledAt = now;
        sample(stats.m_cbPendingReliable + stats.m_cbPendingUnreliable);
        peakPending = std::max(peakPending, pendingBytes);
        peakQueue = std::max(peakQueue, stats.m_usecQueueTime);
        ping = stats.m_nPing;
        const float quality = stats.m_flConnectionQualityLocal;
        if (!(quality >= 0 && quality < 1)) {
            lossBasisPoints = quality == 1 ? 0 : -1;
            estimated = false;
        } else {
            estimated = detailLoss < 0;
            lossBasisPoints = estimated ? int((1 - quality) * 10000 + 0.5f) : detailLoss;
        }
    }

    bool expired(Id now, bool loading) {
        if (!enabled) return false;
        // The game thread does not tick during a blocking map load.
        if (lastPoll) peakPollGap = std::max(peakPollGap,now-lastPoll);
        if (!lastPoll || now - lastPoll > 2000 || (wasLoading && !loading)) graceStart = now;
        wasLoading = loading;
        lastPoll = now;
        return now - std::max(lastAck,graceStart) >= (loading ? 30000u : 12000u);
    }

    std::string probe(Id now) {
        lastSent = now;
        std::string packet("H");
        packet.append(reinterpret_cast<const char*>(&lastSent),sizeof(Id));
        packet.append(reinterpret_cast<const char*>(&peerProbe),sizeof(Id));
        return packet;
    }

    bool receive(std::string_view packet, bool reliable, Id now) {
        if (!reliable || packet.size() != 1+2*sizeof(Id)) return false;
        Id sent{}, echo{};
        std::memcpy(&sent,packet.data()+1,sizeof(Id));
        std::memcpy(&echo,packet.data()+1+sizeof(Id),sizeof(Id));
        if (!sent || echo > lastSent) return false;
        enabled = true;
        lastHeartbeatIn = now;
        peerProbe = std::max(peerProbe,sent);
        // The echo is our own monotonic timestamp. A delayed burst or
        // one-way traffic cannot keep an unresponsive connection alive.
        if (echo > lastAck && echo <= now) {
            lastAck = echo;
            if (now-echo <= 2500 && (!recentAckAt || now-recentAckAt >= 500)) {
                consecutive = recentAckAt && now-recentAckAt <= 2200 ? consecutive+1 : 1;
                recentAckAt = now;
            }
        }
        return true;
    }
};

// Per physical connection. Success counts SDK acceptance, not remote delivery.
struct LinkTraffic {
    Id poseTx{}, poseRx{}, relayIn{}, relayDiscarded{}, relayTx{}, reliableTx{};
    Id ignored{}, limited{}, reliableBlocked{}, suppressedByQueue{};
    Id deferredLanes{}, coalesced{};
    size_t peakReliable{};
    const char* failedSend = "none";
    int sendResult{};
    size_t failedBytes{};

    void failed(const char* stage, EResult result, size_t bytes) {
        failedSend = stage;
        sendResult = int(result);
        failedBytes = bytes;
    }
};

constexpr Id recoveryWindow = 30000;
Id recoveryStarted{}, recoveryDeadline{};
unsigned recoveryAttempts{};

// Guests retain their verified game link while Steam settles the lobby owner.
// Only a settled, online roster may authorize management or a new connection.
constexpr Id ownerGrace = 6000;
constexpr Id ownerStable = 600;
constexpr Id returnWindow = 600000;
Id allowReturnUntil{};
bool returnOpen{};
enum class Authority { Confirmed, Offline, Grace, Rejoining };
struct Ownership {
    Authority state = Authority::Confirmed;
    Id since{}, candidate{}, observedAt{}, retryAt{};
    SteamAPICall_t join{};
    bool changedOwner{}, notify{};
    bool pending() const { return state != Authority::Confirmed; }
} authority;
std::deque<SteamAPICall_t> abandonedJoins;
std::atomic<bool> steamDisconnected{false};
bool online() { return account && !steamDisconnected.load() && account->BLoggedOn(); }
bool ownsRoom();

struct Link {
    HSteamNetConnection handle{};
    Id peer{}, since{};
    Handshake handshake{};
    RoomAuth auth{};
    RoomEvents events;
    std::deque<std::string> queue;
    bool overflow{};
    bool ready{};
    LinkHealth health;
    LinkTraffic flow;
    Tunnel tunnel;
    std::string pendingWire;
    RouteInfo route;
    RouteSamples samples;
    Id memberToken{}, checkSince{};
    bool routes{}, checking{}, rejoining{}, forcedSdr{};
    int via{};
};
Link links[slots - 1];
void line(const char* key, const char* text);
// Short frame stalls can leave several redundant transient updates for the same destination.
struct RelayPose {
    play::detail::Seq sequence{};
    std::string bytes;
    void offer(play::detail::Seq id, std::string_view packet) {
        if (id > sequence) {
            sequence = id;
            bytes.assign(packet);
        }
    }
};

struct PoseTimes {
    Id count{}, lastPoll{}, pollGap{}, sdkGap{}, queueDelay{};
    SteamNetworkingMicroseconds lastArrival{};
    void observe(Id now, SteamNetworkingMicroseconds arrived, SteamNetworkingMicroseconds readAt) {
        ++count;
        if (lastPoll && now > lastPoll) pollGap = std::max(pollGap, now - lastPoll);
        lastPoll = now;
        if (arrived <= 0) return;
        if (lastArrival && arrived > lastArrival) sdkGap = std::max(sdkGap, Id(arrived - lastArrival) / 1000);
        if (readAt > arrived) queueDelay = std::max(queueDelay, Id(readAt - arrived) / 1000);
        lastArrival = std::max(lastArrival, arrived);
    }
};

struct Lane {
    Id stamp{};
    play::Channel channel{false};
    std::string pose, received, info;
    PoseTimes times;
    RelayPose relay[slots+1];
};
Lane lanes[slots+1];
int seat;
const char* roles[] = {"", "host", "join", "3", "4"};
std::deque<std::string> events;
std::string location = "loading|0";
Id nextChat;

void emit(std::string record) {
    if (events.size() >= 256) {
        auto old = std::find_if(events.begin(), events.end(), [](const auto& e) {
            return e.compare(0, 5, "chat|") == 0 || e.compare(0, 6, "world|") == 0;
        });
        if (old != events.end()) events.erase(old);
        else events.pop_front();
    }
    events.emplace_back(std::move(record));
}

void resetLane(int index, Id stamp = 0) {
    // Guests share one host link even when another guest leaves or changes seats.
    const bool relayed = !host && seat > 1 && index > 1 && seat != index && lanes[index].stamp;
    bridge::clearSeat(index, relayed ? &links[0].flow.coalesced : nullptr);
    for (auto& lane : lanes) lane.relay[index] = RelayPose{};
    lanes[index] = Lane{};
    lanes[index].stamp = stamp;
    lanes[index].channel = play::Channel(seat == 1, index == 1);
}

void announce(int index, const std::string& info) {
    if (lanes[index].info == info) return;
    lanes[index].info = info;
    emit("info|" + std::string(roles[index]) + "|" + info + "\n");
}

void localInfo() {
    if (!seat) return;
    char name[97]{};
    if (!nickname(name, friends->GetPersonaName(), true)) std::strcpy(name, "Steam");
    announce(seat, std::to_string(localId) + "|" + std::to_string(installedBuild) + "|" + location + "|" + name);
}

void assignSeat(int index, Id stamp) {
    seat = index;
    resetLane(index, stamp);
    if (seat != 1) resetLane(1, 1);
    line("preference", preference().c_str());
    line("seat", roles[index]);
    localInfo();
}

int peerCount(bool verifiedOnly = false) {
    int count = 0;
    for (auto& link : links) if (link.ready && (!verifiedOnly || !link.checking)) ++count;
    return count;
}

bool queueReliable(Link& link, std::string_view bytes) {
    if (link.queue.size() >= 128) {
        link.overflow = true;
        return false;
    }
    link.queue.emplace_back(bytes);
    link.flow.peakReliable = std::max(link.flow.peakReliable,link.queue.size());
    return true;
}

void broadcast(std::string_view packet, int except) {
    for (int i = 2; i <= slots; ++i) {
        if (i != except && links[i-2].ready) queueReliable(links[i-2], packet);
    }
}

// The owner's connection authenticates the sender. The two random per-seat
// generations prevent delayed relay frames from reaching a replacement player.
std::string envelope(char kind, int from, int to) {
    std::string data{kind, char('0'+from), char('0'+to)};
    for (int s : {from, to}) data.append(reinterpret_cast<const char*>(&lanes[s].stamp), sizeof(Id));
    return data;
}
constexpr size_t envelopeSize = 3 + 2*sizeof(Id);

std::string memberPacket(int index) {
    return envelope('I', index, 1) + lanes[index].info;
}

void drainEvents(Link& link) {
    if (link.checking) return;
    const int index = host ? int(&link - links) + 2 : 1;
    while (link.events.take([&](const std::string& record) {
        if (record.compare(0, 10, "info|peer|") == 0) {
            announce(index, record.substr(10, record.size()-11));
            if (host) broadcast(memberPacket(index), index);
        } else if (record.compare(0, 5, "chat|") == 0) {
            emit("chat|" + std::string(roles[index]) + "|" + record.substr(5));
            if (host) broadcast(std::string("C") + char('0'+index) + record.substr(5,record.size()-6), index);
        }
        return true;
    })) {}
}

struct Traffic {
    Id sent{}, received{}, reliableSent{}, reliableReceived{}, skipped{}, dropped{}, invalidLocal{};
    Id lastPose{}, maxGap{}, nextReport{};
} traffic;

void line(const char* key, const char* text) {
    if (FILE* out = _wfopen(logPath, L"ab")) {
        std::fprintf(out, "%s=%s\n", key, text);
        std::fclose(out);
        if (std::strcmp(key, "traffic") && std::strcmp(key, "peer_traffic") && std::strcmp(key, "link_health")) changed = true;
    }
}
void number(const char* key, long long value) {
    char text[32];
    std::snprintf(text, sizeof(text), "%lld", value);
    line(key, text);
}

struct Incoming {
    std::atomic<HSteamNetConnection> handle{0};
    Id firstSeen = 0; // Only the probe thread accesses this timestamp.
};
std::atomic<HSteamListenSocket> activeListener{0}, routeListener{0};
Incoming pending[8];
class ConnectionCallback final : public CCallbackBase {
public:
    void Run(void* data) override {
        const auto& e = *static_cast<SteamNetConnectionStatusChangedCallback_t*>(data);
        const auto expected = activeListener.load();
        if (!e.m_info.m_hListenSocket ||
            (e.m_info.m_hListenSocket != expected && e.m_info.m_hListenSocket != routeListener.load()) ||
            e.m_info.m_eState != k_ESteamNetworkingConnectionState_Connecting) return;
        for (auto& slot : pending) {
            HSteamNetConnection empty = 0;
            if (slot.handle.compare_exchange_strong(empty, e.m_hConn)) return;
        }
        sockets->CloseConnection(e.m_hConn, 1000, "test busy", false);
    }
    void Run(void* data, bool, SteamAPICall_t) override { Run(data); }
    int GetCallbackSizeBytes() override { return sizeof(SteamNetConnectionStatusChangedCallback_t); }
} callback;

// Catch outages shorter than the roster polling interval. Steam's callback
// thread only signals a change. The game thread owns all lobby state.
class DisconnectCallback final : public CCallbackBase {
public:
    void Run(void*) override { steamDisconnected.store(true); }
    void Run(void* data, bool, SteamAPICall_t) override { Run(data); }
    int GetCallbackSizeBytes() override { return sizeof(SteamServersDisconnected_t); }
} disconnectCallback;

class InviteCallback final : public CCallbackBase {
public:
    void Run(void* data) override {
        const auto& event = *static_cast<GameLobbyJoinRequested_t*>(data);
        if (event.m_steamIDLobby.IsLobby()) invitation.store(event.m_steamIDLobby.ConvertToUint64());
    }
    void Run(void* data, bool, SteamAPICall_t) override { Run(data); }
    int GetCallbackSizeBytes() override { return sizeof(GameLobbyJoinRequested_t); }
} inviteCallback;

template<class Interface>
Interface* api(HMODULE dll, HSteamUser user, const char* name) {
    using Factory = void* (S_CALLTYPE*)(HSteamUser, const char*);
    auto get = reinterpret_cast<Factory>(GetProcAddress(dll, "SteamInternal_FindOrCreateUserInterface"));
    return get ? static_cast<Interface*>(get(user, name)) : nullptr;
}

void clearRoutes(bool release);
void closeLinks(bool drain = true) {
    clearRoutes(false);
    for (auto& slot : pending) {
        slot.firstSeen = 0;
        auto h = slot.handle.exchange(0);
        if (h) sockets->CloseConnection(h, 1000, "check over", false);
    }
    for (auto& link : links) {
        if (link.handle) sockets->CloseConnection(link.handle, 1000, "check over", drain && link.handshake.verifiedAt != 0);
        link = Link{};
    }
}

void resetGameplay() {
    bridge::clear();
    for (auto& lane : lanes) lane = Lane{};
    traffic = Traffic{};
    seat = 0;
    events.clear();
    emit("clear|all\n");
    nextChat = 0;
    browseRequest = 0;
}

// Steam omits full lobbies from searches. Advertise them separately.
struct FullListing {
    CSteamID id;
    SteamAPICall_t creating{};
    Id source{}, nextCheck{};
    std::string rules;

    void withdraw() {
        if (id.IsValid()) {
            rooms->SetLobbyJoinable(id, false);
            rooms->LeaveLobby(id);
            id = CSteamID();
            number("full_listing", 0);
        }
        // A pending create cannot be cancelled. Drain the result even after leaving.
        source = nextCheck = 0;
        rules.clear();
    }
} fullListing;

void pauseAuthority(Authority state, Id now) {
    if (authority.state == state) return;
    if (!authority.pending() || authority.state == Authority::Offline) authority.since = now;
    authority.state = state;
    authority.notify = true;
    authority.candidate = authority.observedAt = 0;
    fullListing.withdraw();
    line("authority", state == Authority::Offline ? "offline" :
                      state == Authority::Rejoining ? "rejoining" : "grace");
}

void announceAuthority() {
    if (!authority.notify || authority.pending() || !seat) return;
    line("authority", authority.changedOwner ? "migrated" : "restored");
    authority.changedOwner = authority.notify = false;
}

void releaseRoom() {
    fullListing.withdraw();
    activeListener.store(0);
    clearRoutes(true);
    if (host && !authority.pending() && online() && lobby.IsValid() && lobbyOwner(reinterpret_cast<intptr_t>(rooms), lobby) == localId)
        rooms->SetLobbyJoinable(lobby, false);
    closeLinks();
    if (listener) sockets->CloseListenSocket(listener);
    listener = 0;
    if (lobby.IsValid()) {
        rooms->LeaveLobby(lobby);
        number("left_lobby", 1);
    }
    lobby = CSteamID();
    roomKey.clear();
    location = "loading|0";
    resetGameplay();
    current = Room{};
    nextRound.reset();
    nextRoundCheck = visit = 0;
    repairListing = false;
    if (authority.join) abandonedJoins.push_back(authority.join);
    authority = {};
    allowReturnUntil = 0;
    returnOpen = false;
    recoveryStarted = recoveryDeadline = 0;
    recoveryAttempts = 0;
    previousCount = choiceCount = 0;
    for (auto& id : returningMembers) id = 0;
    host = false;
    away = false;
    postedPing = false;
    nextPing = nextMembers = 0;
    DeleteFileW(consolePath);
}

void finish(const char* status, const char* result = "FAIL") {
    if (step == Step::Finished) return;
    step = Step::Finished;
    if (removeCallback) {
        removeCallback(&callback);
        removeCallback(&inviteCallback);
        removeCallback(&disconnectCallback);
    }
    releaseRoom();
    line("status", status);
    line("result", playing ? "DISCONNECTED" : result);
    number("probe_finished", 1);
}

bool readRequest() {
    HMODULE self;
    if (!GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                            reinterpret_cast<LPCWSTR>(&readRequest), &self)) return false;
    DWORD len = GetModuleFileNameW(self, logPath, 32768);
    if (!len || len >= 32740) return false;
    wchar_t* base = std::wcsrchr(logPath, L'\\');
    if (!base) return false;
    std::wcscpy(base + 1, L"result.log");
    constexpr wchar_t flag[] = L"-GhostrunnerSteamProbe=";
    const wchar_t* param = std::wcsstr(GetCommandLineW(), flag);
    if (!param || base - logPath < 33 || *(base - 33) != L'\\') return false;
    param += (sizeof(flag) / sizeof(wchar_t)) - 1;
    if (std::wcsncmp(param, base - 32, 32) != 0 || !std::wcschr(L" \t\"", param[32])) return false;
    std::wcscpy(consolePath, logPath);
    std::wcscpy(consolePath + (base - logPath) + 1, L"console.txt");
    std::wcscpy(base + 1, L"request.txt");
    FILE* input = _wfopen(logPath, L"rb");
    std::wcscpy(base + 1, L"result.log");
    if (!input) return false;
    char role[8]{}, build[8]{}, extra;
    int n = std::fscanf(input, "%7s %9s %7s %c", role, initialCode, build, &extra);
    std::fclose(input);
    selfTest = !std::strcmp(role, "self");
    if (n == 3) {
        if (!std::strcmp(build, "9002517")) installedBuild = 9002517;
        else if (!std::strcmp(build, "6504569")) installedBuild = 6504569;
        else return false;
    } else if (n != 2) return false;
    if (!isLabel(initialCode) || (!selfTest && std::strcmp(role, "host") &&
        std::strcmp(role, "join") && std::strcmp(role, "lobby"))) return false;
    number("capacity", slots);
    BOOL motion = TRUE;
    if (!SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION, 0, &motion, 0)) motion = TRUE;
    number("motion", motion ? 1 : 0);
    if (!bridge::open(base - 32)) return false;
    line("role", role);
    return true;
}

bool player(Id id) {
    CSteamID steam(id);
    return steam.IsValid() && steam.GetEUniverse() == k_EUniversePublic && steam.BIndividualAccount();
}

bool printable(std::string_view input, int maxChars, bool title) {
    if (input.empty() || input.size() > 128) return false;
    wchar_t text[128];
    int length = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, input.data(), int(input.size()), text, 128);
    if (!length || text[0] == ' ' || text[length - 1] == ' ') return false;
    int chars = 0;
    for (int i = 0; i < length; ++i) {
        wchar_t ch = text[i];
        if (ch < 32 || (ch >= 127 && ch <= 159) || (title && ch == '|') || (ch >= 0x2028 && ch <= 0x202e) ||
            (ch >= 0x2066 && ch <= 0x2069) || ch == 0xfeff) return false;
        if (ch < 0xdc00 || ch > 0xdfff) ++chars;
    }
    return chars <= maxChars;
}

Room scheduledRoom() {
    Room room = current;
    room.mode = preferredMode;
    room.level = preferredLevel;
    room.active = false;
    room.copyRound(*nextRound);
    return room;
}

void showRoom(int count, bool force = false) {
    if (count > current.capacity || (!force && count == previousCount)) return;
    previousCount = current.count = count;
    line("room", current.record().c_str());
    line("pending", nextRound ? scheduledRoom().record().c_str() : "none");
}

// Keep the advertised map separate from the starting mode. Delimit the two
// settings records before the optional fixed-size binary key.
void queueRoom(Link& link, std::string_view key = {}) {
    const int index = int(&link - links) + 2;
    auto packet = envelope('U', 1, index) + std::to_string(current.capacity) + "|" +
        std::to_string(current.count) + "|" + current.title + "|" + preference() + "|" +
        current.settings() + "\n" + (nextRound ? scheduledRoom().settings() : "-") + "\n";
    packet.append(key);
    queueReliable(link, packet);
}

void announceRoom(std::string_view key = {}) {
    line("preference", preference().c_str());
    showRoom(current.count, true);
    for (auto& link : links) if (link.ready) queueRoom(link, key);
}

bool receiveRoom(std::string_view packet) {
    const auto first = packet.find('\n');
    if (first == packet.npos) return false;
    auto fields = packet.substr(0, first);
    packet.remove_prefix(first + 1);
    const auto second = packet.find('\n');
    if (second == packet.npos) return false;
    const auto queued = packet.substr(0, second);
    const auto key = packet.substr(second + 1);
    Room live = current, target;
    if (!parseLevel(field(fields), slots, live.capacity) || live.capacity < 2 ||
        !parseLevel(field(fields), live.capacity, live.count) || live.count < 1) return false;
    live.title = field(fields);
    const auto mode = field(fields);
    const auto level = field(fields);
    if (!printable(live.title, 18, true) || !parseTarget(mode, level, target) || !parseSettings(fields, live)) return false;
    std::optional<Room> scheduled;
    if (queued != "-") {
        Room next = live;
        if (!parseSettings(queued, next) || next.active || next.mode != target.mode || next.level != target.level ||
            next.locked != live.locked || next.access != live.access || next.late != live.late ||
            next.teleport != live.teleport || next.sameRound(live)) return false;
        scheduled = next;
    }
    RoomKey replacement;
    if (!key.empty() && (!live.locked || key.size() != 32 || !replacement.set(key))) return false;
    if (live.locked && key.empty() && roomKey.empty()) return false;
    if (!live.locked || !key.empty()) roomKey.swap(replacement);
    current = live;
    preferredMode = target.mode;
    preferredLevel = target.level;
    nextRound = scheduled;
    line("preference", preference().c_str());
    showRoom(current.count, true);
    return true;
}

void search(Id now, const char* code = nullptr) {
    if (filtered && !code) line("search_scope", "public");
    filtered = code != nullptr;
    choiceCount = 0;
    rooms->AddRequestLobbyListDistanceFilter(k_ELobbyDistanceFilterWorldwide);
    rooms->AddRequestLobbyListStringFilter("grc-version", protocol, k_ELobbyComparisonEqual);
    rooms->AddRequestLobbyListResultCountFilter(maxRooms);
    if (selfTest) rooms->AddRequestLobbyListStringFilter("grc-kind", "self", k_ELobbyComparisonEqual);
    if (selfTest || code) rooms->AddRequestLobbyListStringFilter("grc-name", selfTest ? current.label : code, k_ELobbyComparisonEqual);
    if (step == Step::Active) {
        browseStarted = now;
        browseRequest = rooms->RequestLobbyList();
        line("browse_status", browseRequest ? "searching" : "search_failed");
        return;
    }
    request = rooms->RequestLobbyList();
    if (!request) return finish("search_request_failed");
    step = Step::Searching;
    requestAt = now;
    number("search_number", ++queries);
    line("status", "searching");
}

void reportRecovery(Id now, const char* event) {
    if (!recoveryDeadline) return;
    char text[144];
    std::snprintf(text,sizeof(text),"event=%s attempts=%u elapsed_ms=%llu",event,recoveryAttempts,
        now - recoveryStarted);
    line("recovery",text);
}

void browseAgain(Id now, const char* reason) {
    reportRecovery(now,reason);
    if (selfTest) return finish(reason);
    const bool retryInvite = current.access != "public" && !std::strcmp(reason, "bad_password");
    if (retryInvite) invitation.store(current.lobby);
    if (!std::strcmp(reason, "kicked")) {
        Id old = current.lobby;
        invitation.compare_exchange_strong(old, 0);
    }
    if (playing || host || lobby.IsValid()) line("session_ended", reason);
    if (!playing && step != Step::Recovering && std::strcmp(reason, "voluntary")) line("selection", reason);
    playing = false;
    releaseRoom();
    step = Step::Browsing;
    search(now);
}

bool listenForPeers() {
    listener = sockets->CreateListenSocketP2P(kPort, 0, nullptr);
    if (!listener) return false;
    activeListener.store(listener);
    return true;
}

ELobbyType visibility(const Room& room) {
    if (room.access == "friends") return k_ELobbyTypeFriendsOnly;
    if (room.access == "private") return k_ELobbyTypePrivate;
    return k_ELobbyTypePublic;
}

void createRoom(Id now) {
    host = true;
    resetGameplay();
    preferredMode = current.mode;
    preferredLevel = current.level;
    if (!nickname(current.nickname, friends->GetPersonaName())) return browseAgain(now, "host_name_unavailable");
    if (!selfTest && !listenForPeers()) return browseAgain(now, "listen_failed");
    request = rooms->CreateLobby(visibility(current), current.capacity);
    if (!request) return browseAgain(now, "lobby_request_failed");
    step = Step::Creating;
    requestAt = now;
    line("status", "creating_lobby");
}

void initialize(Id now) {
    if (now - startAt > 60000) return finish("steam_login_timeout");
    auto dll = GetModuleHandleW(L"steam_api64.dll");
    if (!dll) return;
    using User = HSteamUser (S_CALLTYPE*)();
    auto currentUser = reinterpret_cast<User>(GetProcAddress(dll, "SteamAPI_GetHSteamUser"));
    HSteamUser user = currentUser ? currentUser() : 0;
    if (!user) return;
    account = api<ISteamUser>(dll, user, STEAMUSER_INTERFACE_VERSION);
    utils = api<ISteamUtils>(dll, 0, STEAMUTILS_INTERFACE_VERSION);
    if (!utils || !account || !account->BLoggedOn()) return;
    if (utils->GetAppID() != 1139900) return finish("wrong_game");
    number("app_id", utils->GetAppID());
    if (!installedBuild) {
        // The previous two-field launcher accepted the public executable only.
        installedBuild = 9002517;
        if (auto* apps = api<ISteamApps>(dll, user, STEAMAPPS_INTERFACE_VERSION)) {
            const int build = apps->GetAppBuildId();
            if (build > 0) installedBuild = build;
        }
    }
    number("game_build", installedBuild);
    lobbyOwner = reinterpret_cast<OwnerFn>(GetProcAddress(dll, "SteamAPI_ISteamMatchmaking_GetLobbyOwner"));
    lobbyMember = reinterpret_cast<MemberFn>(GetProcAddress(dll, "SteamAPI_ISteamMatchmaking_GetLobbyMemberByIndex"));
    lobbyIndex = reinterpret_cast<IndexFn>(GetProcAddress(dll, "SteamAPI_ISteamMatchmaking_GetLobbyByIndex"));
    rooms = api<ISteamMatchmaking>(dll, user, STEAMMATCHMAKING_INTERFACE_VERSION);
    sockets = api<ISteamNetworkingSockets>(dll, user, STEAMNETWORKINGSOCKETS_INTERFACE_VERSION);
    network = api<ISteamNetworkingUtils>(dll, 0, STEAMNETWORKINGUTILS_INTERFACE_VERSION);
    SteamNetworkingIdentity me{};
    if (!rooms || !network || !sockets || !lobbyOwner || !lobbyMember || !lobbyIndex || !sockets->GetIdentity(&me))
        return finish("steam_interfaces_unavailable");
    localId = me.GetSteamID64();
    if (!player(localId)) return finish("individual_required");
    network->InitRelayNetworkAccess();
    friends = api<ISteamFriends>(dll, user, STEAMFRIENDS_INTERFACE_VERSION);
    if (!friends) return finish("friends_unavailable");
    if (selfTest) {
        std::strcpy(current.label, initialCode);
        current.title = "Steam lobby test";
        current.mode = "classic";
        current.level = 6;
        return createRoom(now);
    }
    using Add = void (S_CALLTYPE*)(CCallbackBase*, int);
    auto add = reinterpret_cast<Add>(GetProcAddress(dll, "SteamAPI_RegisterCallback"));
    auto remove = reinterpret_cast<RemoveCallback>(GetProcAddress(dll, "SteamAPI_UnregisterCallback"));
    if (!add || !remove) return finish("callbacks_unavailable");
    add(&callback, SteamNetConnectionStatusChangedCallback_t::k_iCallback);
    add(&inviteCallback, GameLobbyJoinRequested_t::k_iCallback);
    add(&disconnectCallback, SteamServersDisconnected_t::k_iCallback);
    removeCallback = remove;
    search(now);
}

void publishPing(Id now) {
    if (postedPing || now < nextPing) return;
    nextPing = now + 3000;
    SteamNetworkPingLocation_t location{};
    if (network->GetLocalPingLocation(location) < 0) return;
    char value[k_cchMaxSteamNetworkingPingLocationString]{};
    network->ConvertPingLocationToString(location, value, sizeof(value));
    if (value[0]) postedPing = rooms->SetLobbyData(lobby, "grc-ping", value);
}

bool readRoom(CSteamID id, Room& room, bool fromSearch = false) {
    if (!id.IsValid() || !id.IsLobby() || id.GetEUniverse() != k_EUniversePublic) return false;
    auto value = [id](const char* key) { return rooms->GetLobbyData(id, key); };
    const char* version = value("grc-version");
    if (!version || std::strcmp(version, protocol)) return false;
    const char* purpose = value("grc-kind");
    if (!purpose) return false;
    const bool full = fromSearch && !selfTest && !std::strcmp(purpose, "full");
    if (!full && std::strcmp(purpose, selfTest ? "self" : "public")) return false;
    const char* name = value("grc-name");
    if (!isLabel(name)) return false;
    std::strcpy(room.label, name);
    if (!decimalId(value("grc-owner"), room.owner) || !player(room.owner)) return false;
    if (!nickname(room.nickname, value("grc-host"))) return false;
    const char* title = value("grc-title");
    if (!title || !printable(title, 18, true)) return false;
    room.title = title;
    const char* settings = value("grc-rules");
    if (!settings || !parseSettings(settings, room)) return false;
    const char* ping = value("grc-ping");
    SteamNetworkPingLocation_t location{};
    if (ping && *ping && network->ParsePingLocationString(ping, location)) {
        const int estimate = network->EstimatePingTimeFromLocalHost(location);
        if (estimate >= 0) room.ping = estimate;
    }
    room.lobby = id.ConvertToUint64();
    room.count = rooms->GetNumLobbyMembers(id);
    // The public full-room listing uses the same Steam limit as its game lobby.
    room.capacity = rooms->GetLobbyMemberLimit(id);
    if (room.capacity < 2 || room.capacity > slots || room.count < 1 || room.count > room.capacity) return false;
    if (full) {
        if (room.access != "public" || room.count != 1 || !decimalId(value("grc-full"), room.lobby)) return false;
        CSteamID game(room.lobby);
        if (!game.IsValid() || !game.IsLobby() || game == id || game.GetEUniverse() != k_EUniversePublic) return false;
        room.count = room.capacity;
    }
    return true;
}

struct Roster {
    Id members[slots]{};
    int count{};
    bool contains(Id playerId) const {
        for (int i = 0; i < count; ++i) if (members[i] == playerId) return true;
        return false;
    }
    bool refresh(Id owner = current.owner) {
        Roster snapshot;
        const int size = rooms->GetNumLobbyMembers(lobby);
        // A limit increase may reach Steam before the owner's reliable update.
        if (size < 1 || size > (host ? current.capacity : slots)) return false;
        for (int i = 0; i < size; ++i) {
            const auto id = lobbyMember(reinterpret_cast<intptr_t>(rooms), lobby, i);
            if (!player(id) || snapshot.contains(id)) return false;
            snapshot.members[snapshot.count++] = id;
        }
        if (!snapshot.contains(localId) || !snapshot.contains(owner)) return false;
        *this = snapshot;
        return true;
    }
} roster;

void publishVisit() {
    rooms->SetLobbyMemberData(lobby, visitKey, std::to_string(visit).c_str());
    rooms->SetLobbyMemberData(lobby, heartbeatKey, "1");
    rooms->SetLobbyMemberData(lobby, routeKey, routeListener.load() ? "1" : "0");
}

bool beginVisit() {
    if (BCryptGenRandom(nullptr, reinterpret_cast<PUCHAR>(&visit), sizeof(visit),
                        BCRYPT_USE_SYSTEM_PREFERRED_RNG) < 0 || !visit) return false;
    const auto port = sockets->CreateListenSocketP2P(routePort,0,nullptr);
    routeListener.store(port);
    if (!port) line("route_unavailable","listen_failed");
    publishVisit();
    return true;
}

// A visit outlives socket recovery and ownership changes. Leaving the lobby
// and joining it manually starts a new visit. No account IDs go in this list.
Id memberVisit(Id peer) {
    if (peer == localId) return visit;
    Id id{};
    decimalId(rooms->GetLobbyMemberData(lobby, CSteamID(peer), visitKey), id);
    return id;
}

bool removed(Id id) {
    if (!id) return false;
    const char* list = rooms->GetLobbyData(lobby, removedKey);
    return list && std::string_view(list).find("|" + std::to_string(id) + "|") != std::string_view::npos;
}

bool markRemoved(Id id) {
    std::string list = "|" + std::to_string(id) + "|";
    for (int i = 0; i < roster.count; ++i) {
        const auto other = memberVisit(roster.members[i]);
        if (other != id && removed(other)) list += std::to_string(other) + "|";
    }
    return rooms->SetLobbyData(lobby, removedKey, list.c_str());
}

int visibleMembers() {
    const char* list = rooms->GetLobbyData(lobby, removedKey);
    if (!list || !*list) return roster.count;
    int count = roster.count;
    for (int i = 0; i < roster.count; ++i) {
        if (removed(memberVisit(roster.members[i]))) --count;
    }
    return count;
}

bool publishRoom(CSteamID id, const std::string& rules) {
    const char* kind = id != lobby ? "full" : selfTest ? "self" : "public";
    char owner[24];
    std::snprintf(owner, sizeof(owner), "%llu", localId);
    return rooms->SetLobbyData(id, "grc-title", current.title.c_str()) &&
           rooms->SetLobbyData(id, "grc-rules", rules.c_str()) &&
           rooms->SetLobbyData(id, "grc-start", preference().c_str()) &&
           rooms->SetLobbyData(id, "grc-name", current.label) &&
           rooms->SetLobbyData(id, "grc-host", current.nickname) &&
           rooms->SetLobbyData(id, "grc-owner", owner) &&
           rooms->SetLobbyData(id, "grc-kind", kind) &&
           rooms->SetLobbyData(id, "grc-version", protocol);
}

void created(const LobbyCreated_t& result, Id now) {
    number("lobby_result", result.m_eResult);
    if (result.m_eResult != k_EResultOK) return browseAgain(now, "lobby_create_failed");
    lobby = CSteamID(result.m_ulSteamIDLobby);
    current.lobby = result.m_ulSteamIDLobby;
    current.owner = localId;
    if (!lobby.IsLobby() || rooms->GetLobbyMemberLimit(lobby) != current.capacity ||
        lobbyOwner(reinterpret_cast<intptr_t>(rooms), lobby) != localId || !roster.refresh())
        return browseAgain(now, "lobby_identity_failed");
    if (!publishRoom(lobby, current.settings()) || !rooms->SetLobbyJoinable(lobby, true))
        return browseAgain(now, "publish_failed");
    publishPing(now);
    if (!selfTest) {
        if (!beginVisit()) return browseAgain(now, "auth_failed");
        assignSeat(1, 1);
    }
    number("lobby_capacity", current.capacity);
    number("lobby_identity_confirmed", 1);
    line("status", "hosting");
    showRoom(roster.count);
    step = selfTest ? Step::Publishing : Step::Active;
    nextSearch = now + 2500;
}

void displayChoices(Id now) {
    number("list_begin", 1);
    for (int i = 0; i < choiceCount; ++i) {
        const auto& item = choices[i];
        line("candidate", (std::to_string(item.lobby) + "|" + item.record()).c_str());
    }
    number("list_end", choiceCount);
    if (step == Step::Active) {
        line("browse_status", choiceCount ? "select_room" : "no_rooms");
        return;
    }
    line("status", choiceCount ? "select_room" : "no_rooms");
    step = Step::Browsing;
    nextSearch = now + 7000;
}

void listReady(const LobbyMatchList_t& response, Id now) {
    choiceCount = 0;
    number("search_results", response.m_nLobbiesMatching);
    if (response.m_nLobbiesMatching > maxRooms) {
        if (step == Step::Active) return line("browse_status", "search_failed");
        return finish("invalid_search_results");
    }
    for (uint32 i = 0; i < response.m_nLobbiesMatching; ++i) {
        CSteamID id(lobbyIndex(reinterpret_cast<intptr_t>(rooms), int(i)));
        Room item;
        if (!readRoom(id, item, true) || item.access != "public") continue;
        if (!item.full() && item.active && !item.late) continue;
        if (selfTest) {
            if (id != lobby || !current.sameSettings(item) ||
                std::strcmp(item.nickname, current.nickname)) continue;
            number("own_room_visible", 1);
            return finish("complete", "SELF_PASS");
        }
        if (item.owner == localId || (step == Step::Active && item.lobby == current.lobby)) continue;
        // Steam can return both records during a transition. Prefer the open game.
        int index = 0;
        while (index < choiceCount && choices[index].lobby != item.lobby) ++index;
        if (index == choiceCount) choices[choiceCount++] = item;
        else if (!item.full()) choices[index] = item;
    }
    if (selfTest) {
        if (queries >= 4) return finish("own_room_not_returned", "SELF_INCONCLUSIVE");
        step = Step::Publishing;
        nextSearch = now + 5000;
        return;
    }
    if (filtered && !choiceCount) line("selection", "code_missing");
    displayChoices(now);
}

bool friendAllowed(const Room& room, Id peer) {
    return room.access != "friends" || friends->GetFriendRelationship(CSteamID(peer)) == k_EFriendRelationshipFriend;
}

void checkInvite(Id now) {
    Room invited;
    if (readRoom(CSteamID(invitedId), invited)) {
        if (invited.full()) return browseAgain(now, "full");
        if (invited.owner == localId || !friendAllowed(invited, invited.owner) ||
            (invited.active && !invited.late)) return browseAgain(now, "unavailable");
        choices[0] = invited;
        choiceCount = 1;
        filtered = true;
        line("selection", "invited");
        return displayChoices(now);
    }
    if (now - requestAt > 7000) browseAgain(now, "invitation_expired");
}

void joinRoom(const Room& target, std::string_view secret, Id now) {
    if (target.locked != !secret.empty() || (target.locked && !printable(secret, 32, false))) {
        line("selection", "password_required");
        return displayChoices(now);
    }
    current = target;
    preferredMode = current.mode;
    preferredLevel = current.level;
    if (!roomKey.setPassword(secret, current.label)) return browseAgain(now, "auth_failed");
    host = false;
    resetGameplay();
    request = rooms->JoinLobby(CSteamID(current.lobby));
    if (!request) return browseAgain(now, "unavailable");
    step = Step::Joining;
    requestAt = now;
    line("status", "joining_lobby");
}

bool configure(std::string_view body, Id now) {
    Room item;
    // Older local commands begin with the mode and use all four seats.
    if (body.size() >= 2 && body[1] == '|') {
        if (body.front() < '2' || body.front() > '0' + slots) return false;
        item.capacity = body.front() - '0';
        body.remove_prefix(2);
    }
    if (!parseRules(body, item) || !item.validRuleMode()) return false;
    const auto title = field(body);
    if (!printable(title, 18, true) || (!body.empty() && !printable(body, 32, false))) return false;
    if (initialCode[0]) {
        std::strcpy(item.label, initialCode);
        initialCode[0] = 0;
    } else {
        ULONG code;
        if (BCryptGenRandom(nullptr, reinterpret_cast<PUCHAR>(&code), sizeof(code), BCRYPT_USE_SYSTEM_PREFERRED_RNG) < 0) return false;
        std::snprintf(item.label, sizeof(item.label), "GR-%06lX", code & 0xFFFFFFUL);
    }
    item.title = title;
    item.locked = !body.empty();
    if (!roomKey.setPassword(body, item.label)) return false;
    current = item;
    createRoom(now);
    return true;
}

bool mapAllowsJoining(const Room& room, std::string_view mode, int level) {
    return room.active && room.late &&
        (mode == "any" || (room.mode == mode && (!level || room.level == level)));
}

bool updateLocation(std::string_view command) {
    if (!host || step != Step::Active || repairListing) return false;
    Room next = current;
    const bool menu = command == "menu";
    if (command.substr(0, 4) == "map|") {
        command.remove_prefix(4);
        auto mode = field(command);
        if (!parseTarget(mode, command, next)) return false;
        next.active = true;
    } else if (menu || command == "away") {
        next.active = false;
        next.mode = preferredMode;
        next.level = preferredLevel;
    } else return false;
    const bool open = menu || mapAllowsJoining(next, preferredMode, preferredLevel);
    if (current.sameSettings(next) && away == !open) return true;
    const bool full = peerCount() >= current.capacity - 1;
    const bool joinable = (open || returnOpen) && !full;
    const auto rules = next.settings();
    if ((!joinable && !rooms->SetLobbyJoinable(lobby, false)) ||
        !rooms->SetLobbyData(lobby, "grc-rules", rules.c_str()) ||
        (joinable && !rooms->SetLobbyJoinable(lobby, true))) return false;
    if (full && current.access == "public") {
        if (fullListing.id.IsValid() && !rooms->SetLobbyData(fullListing.id, "grc-rules", rules.c_str())) return false;
        fullListing.rules = rules;
    }
    away = !open;
    current = next;
    showRoom(visibleMembers(), true);
    return true;
}

EResult sendWire(HSteamNetConnection handle, std::string_view bytes, bool reliable) {
    return sockets->SendMessageToConnection(handle, bytes.data(), static_cast<uint32>(bytes.size()),
        reliable ? k_nSteamNetworkingSend_ReliableNoNagle : k_nSteamNetworkingSend_UnreliableNoDelay, nullptr);
}

EResult sendPacket(Link& link, std::string_view bytes, bool reliable) {
    if (!link.via) return sendWire(link.handle,bytes,reliable);
    if (reliable && !link.pendingWire.empty()) {
        auto result = sendWire(link.handle,link.pendingWire,true);
        if (result == k_EResultOK) link.pendingWire.clear();
        return result;
    }
    auto& tunnel = link.tunnel;
    std::string packet;
    if (!tunnel.seal(host,reliable,bytes,packet)) return k_EResultFail;
    auto result = sendWire(link.handle,packet,reliable);
    if (reliable && result == k_EResultLimitExceeded) {
        // Retry this exact sealed record before advancing the ordered stream.
        link.pendingWire = std::move(packet);
    }
    return result;
}

bool sendControl(Link& link, const char* stage, const void* bytes, size_t size) {
    const auto result = sendPacket(link,{static_cast<const char*>(bytes),size},true);
    if (result != k_EResultOK) link.flow.failed(stage,result,size);
    return result == k_EResultOK;
}

bool sendMember(Link& link) {
    return link.events.member(location) && link.events.flushMember([&](std::string_view bytes) {
        return queueReliable(link, bytes);
    });
}

bool browseCommand(std::string_view text, Id now) {
    if (browseRequest) return false;
    if (text == "refresh") {
        search(now);
        return true;
    }
    if (text.substr(0,5) == "find ") {
        const std::string code(text.substr(5));
        if (!isLabel(code.c_str())) return false;
        search(now, code.c_str());
        return true;
    }
    if (text.substr(0,7) != "switch ") return false;
    const auto split = text.find('|');
    const auto head = text.substr(0,split);
    if (head.size() > 42) return false;
    const Room* target = selection(("join " + std::string(head.substr(7))).c_str(), choices, choiceCount);
    const auto secret = split == text.npos ? std::string_view{} : text.substr(split+1);
    Room checked;
    if (!target || target->lobby == current.lobby || !readRoom(CSteamID(target->lobby), checked) ||
        !checked.sameSettings(*target) || (checked.active && !checked.late) || checked.access != "public") {
        line("selection", "stale");
        displayChoices(now);
    } else if (checked.full() || target->full()) {
        line("selection", "full");
        displayChoices(now);
    } else if (checked.locked != !secret.empty() || (checked.locked && !printable(secret, 32, false))) {
        line("selection", "password_required");
        displayChoices(now);
    } else {
        line("session_ended", "voluntary");
        playing = false;
        releaseRoom();
        joinRoom(checked, secret, now);
    }
    return true;
}

bool ownsRoom() {
    Roster live;
    return host && step == Step::Active && seat == 1 && localId && current.owner == localId &&
           lobby.IsValid() && lobby.ConvertToUint64() == current.lobby && !authority.pending() &&
           online() && lobbyOwner(reinterpret_cast<intptr_t>(rooms), lobby) == localId && live.refresh();
}

bool stableParty() {
    if (roster.count != peerCount(true) + 1) return false;
    for (const auto& link : links) {
        if (link.handle && (!link.ready || !roster.contains(link.peer) || link.queue.size() >= 126)) return false;
    }
    return true;
}

bool allInMenu() {
    if (current.active || location != "menu|0") return false;
    for (const auto& link : links) if (link.ready && !link.events.peerInMenu()) return false;
    return true;
}

// The game lobby is closed during a revision. Reapply all old fields on a
// partial Steam failure, then retry restoration without losing the party.
bool writeSettings(const Room& room, const std::string& start, bool open, bool limit, bool type) {
    bool ok = true;
    if (limit && !rooms->SetLobbyMemberLimit(lobby, room.capacity)) ok = false;
    if (type && !rooms->SetLobbyType(lobby, visibility(room))) ok = false;
    if (!rooms->SetLobbyData(lobby, "grc-title", room.title.c_str())) ok = false;
    if (!rooms->SetLobbyData(lobby, "grc-rules", room.settings().c_str())) ok = false;
    if (!rooms->SetLobbyData(lobby, "grc-start", start.c_str())) ok = false;
    return ok && ((!open && !returnOpen) || peerCount() >= room.capacity - 1 || rooms->SetLobbyJoinable(lobby, true));
}

const char* applyEdit(const Room& requested, std::string_view action, std::string_view password) {
    if (requested.capacity < roster.count || requested.capacity <= peerCount()) return "capacity";
    if (repairListing || !stableParty()) return "busy";
    const bool menu = allInMenu();
    if (!menu && (requested.mode != preferredMode || requested.level != preferredLevel)) return "not_menu";
    RoomSecret secret;
    RoomKey replacement;
    if (action == "set" && (!secret.derive(password, current.label) || !replacement.set(secret.view())))
        return "publish_failed";
    Room live = requested;
    live.count = roster.count;
    if (current.active) {
        live.active = true;
        live.mode = current.mode;
        live.level = current.level;
    }
    const bool defer = !menu && !requested.sameRound(current);
    if (defer) live.copyRound(current);
    const bool open = live.active ? mapAllowsJoining(live, requested.mode, requested.level) : !away;
    const bool limit = live.capacity != current.capacity;
    const bool type = live.access != current.access;
    const auto start = requested.mode + "|" + std::to_string(requested.level);
    if (!rooms->SetLobbyJoinable(lobby, false)) return "publish_failed";
    if (!writeSettings(live, start, open, limit, type)) {
        repairListing = !writeSettings(current, preference(), !away, limit, type);
        return "publish_failed";
    }
    if (action != "keep") roomKey.swap(replacement);
    preferredMode = requested.mode;
    preferredLevel = requested.level;
    current = live;
    away = !open;
    nextRound.reset();
    if (defer) nextRound = requested;
    fullListing.withdraw();
    if (current.access == "public" && peerCount() >= current.capacity - 1) fullListing.rules = current.settings();
    announceRoom(action == "set" ? secret.view() : std::string_view{});
    return defer ? "queued" : "edited";
}

const char* editRoom(std::string_view body) {
    Room requested = current;
    requested.active = false;
    if (!parseLevel(field(body), slots, requested.capacity) || requested.capacity < 2 ||
        !parseRules(body, requested) || !requested.validRuleMode() ||
        (requested.mode == "any" && preferredMode != "any")) return "invalid";
    requested.title = field(body);
    const auto action = field(body);
    if (!printable(requested.title, 18, true)) return "invalid";
    if (action == "set") {
        if (!printable(body, 32, false)) return "invalid";
        requested.locked = true;
    } else {
        if (!body.empty() || (action != "keep" && action != "clear")) return "invalid";
        if (action == "clear") requested.locked = false;
    }
    if (!roster.refresh()) return "busy";
    return applyEdit(requested, action, body);
}

void removeGuest(Link& link, Id now, const char* reason);

const char* kickMember(std::string_view body, Id now) {
    const auto role = field(body);
    Id id{};
    if (!decimalId(std::string(body).c_str(), id) || !player(id) || id == localId ||
        !roster.refresh() || !roster.contains(id)) return "stale_member";
    for (int i = 2; i <= slots; ++i) {
        Link& link = links[i-2];
        if (role != roles[i] || !link.handle || !link.ready || link.peer != id) continue;
        const Id token = memberVisit(id);
        if (!token) return "busy";
        for (int j = 0; j < roster.count; ++j) {
            const Id other = roster.members[j];
            if (other != id && memberVisit(other) == token) return "busy";
        }
        if (!markRemoved(token)) return "publish_failed";
        removeGuest(link, now, "kicked");
        return "kicked";
    }
    return "stale_member";
}

bool validInteraction(std::string_view body, int to) {
    return body.size() > 5 && body.size() <= 900 && body.substr(0,3) == "T1 " &&
        body[3] == '0' + to && body[4] == ' ' &&
        body.find_first_not_of("0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ_. ") == body.npos;
}

bool routeCommand(std::string_view text, Id now);
bool command(std::string_view text, Id now, bool console = false) {
    if (text.empty() || text.size() > 1024 || text.find_first_of("\n\r\0", 0, 3) != std::string_view::npos) return false;
    if (!console && (step == Step::Active || step == Step::Checking || step == Step::Recovering)) {
        if (authority.state != Authority::Offline && !online()) pauseAuthority(Authority::Offline,now);
        if (text.substr(0,6) == "route|") return !authority.pending() && routeCommand(text.substr(6),now);
        if (text == "leave") {
            browseAgain(now, "voluntary");
            return true;
        }
        if (step == Step::Active && (text == "refresh" || text.substr(0,5) == "find " || text.substr(0,7) == "switch "))
            return !authority.pending() && browseCommand(text, now);
        if (text.substr(0, 7) == "member|") {
            if (!memberLocation(text.substr(7))) return false;
            location = text.substr(7);
            localInfo();
            for (auto& link : links) if (link.ready && !sendMember(link)) return false;
            return true;
        }
        if (text.substr(0, 5) == "chat|") {
            if (!playing || !seat || nextChat > now + 1500 || !validChat(text.substr(5))) return false;
            for (auto& link : links) if (link.ready && link.queue.size() >= 126) return false;
            for (auto& link : links) {
                if (!link.ready) continue;
                if (!link.events.chat(text.substr(5), now, [&](std::string_view bytes) {
                    return queueReliable(link, bytes);
                })) return false;
            }
            nextChat = std::max(now, nextChat) + 500;
            return true;
        }
        if (playing && seat && text.substr(0,6) == "world|" && text.size() > 11) {
            const auto body = text.substr(6);
            const int target = body[3] - '0';
            if (target < 1 || target > slots || target == seat || !lanes[target].stamp || !validInteraction(body,target))
                return false;
            auto& link = links[host ? target-2 : 0];
            return link.ready && link.queue.size() < 96 &&
                queueReliable(link, envelope('T',seat,target) + std::string(body));
        }
        if (playing && text == "matched") {
            if (authority.pending() || (host && !ownsRoom())) return false;
            if (preferredLevel) {
                preferredLevel = 0;
                line("preference", preference().c_str());
                if (host && !rooms->SetLobbyData(lobby, "grc-start", preference().c_str()))
                    line("selection", "publish_failed");
            }
            return true;
        }
        if (!ownsRoom()) return false;
        if (text.substr(0, 5) == "edit|" || text.substr(0, 5) == "kick|") {
            const char* result = text.front() == 'e' ? editRoom(text.substr(5)) : kickMember(text.substr(5), now);
            line("management", result);
            return true;
        }
        if (text == "invite" && roster.count < current.capacity) {
            if (utils->IsOverlayEnabled()) friends->ActivateGameOverlayInviteDialog(lobby);
            else line("selection", "overlay_disabled");
            return true;
        }
        return updateLocation(text);
    }
    if (step != Step::Browsing || selfTest) return false;
    if (text == "refresh") {
        search(now);
        return true;
    }
    if (!console && text.substr(0, 7) == "create|") return configure(text.substr(7), now);
    if (!console && text.substr(0, 5) == "find ") {
        const std::string code(text.substr(5));
        if (!isLabel(code.c_str())) return false;
        search(now, code.c_str());
        return true;
    }
    const auto end = text.find('|');
    const auto head = text.substr(0, end);
    if (head.substr(0, 5) != "join " || head.size() > 40 || (console && end != text.npos)) return false;
    const auto selected = selection(std::string(head).c_str(), choices, choiceCount);
    if (selected && (selected->full() || rooms->GetNumLobbyMembers(CSteamID(selected->lobby)) >= selected->capacity)) {
        line("selection", "full");
        if (selected->full()) displayChoices(now);
        else search(now);
        return true;
    }
    if (!selected || (console && (selected->locked || selected->access != "public"))) {
        line("selection", "stale");
        displayChoices(now);
        return true;
    }
    joinRoom(*selected, end == text.npos ? std::string_view{} : text.substr(end+1), now);
    return true;
}

void consoleCommand(Id now) {
    if (now < nextConsole) return;
    nextConsole = now + 240;
    FILE* f = _wfopen(consolePath, L"rb");
    if (!f) return;
    char buffer[81]{};
    const auto n = std::fread(buffer, 1, sizeof(buffer), f);
    std::fclose(f);
    if (!DeleteFileW(consolePath) || n == sizeof(buffer)) return;
    std::string_view input(buffer, n);
    while (!input.empty() && (input.back() == '\r' || input.back() == '\n')) input.remove_suffix(1);
    command(input, now, true);
}

void entered(const LobbyEnter_t& result, Id now) {
    number("lobby_response", result.m_EChatRoomEnterResponse);
    if (result.m_EChatRoomEnterResponse == k_EChatRoomEnterResponseFull) return browseAgain(now, "full");
    if (result.m_EChatRoomEnterResponse != k_EChatRoomEnterResponseSuccess) {
        return browseAgain(now, "unavailable");
    }
    lobby = CSteamID(result.m_ulSteamIDLobby);
    if (result.m_ulSteamIDLobby != current.lobby || !lobby.IsLobby()) return browseAgain(now, "lobby_mismatch");
    if (!beginVisit()) return browseAgain(now, "auth_failed");
    step = Step::Checking;
    requestAt = now;
    line("status", "checking_members");
}

template<class T>
bool readResult(T& result, SteamAPICall_t call = request) {
    bool failed = false;
    return utils->GetAPICallResult(call, &result, sizeof(T), T::k_iCallback, &failed) && !failed;
}

void pollFullListing(Id now) {
    auto& entry = fullListing;
    if (entry.id.IsValid() || now < entry.nextCheck) return;
    if (!entry.creating) {
        if (entry.rules.empty() || !ownsRoom()) return;
        entry.source = current.lobby;
        entry.creating = rooms->CreateLobby(k_ELobbyTypeInvisible, current.capacity);
        if (!entry.creating) {
            line("full_listing_error", "request");
            entry.nextCheck = now + 15000;
            return;
        }
    }
    bool failed = false;
    entry.nextCheck = now + 200;
    if (!utils->IsAPICallCompleted(entry.creating, &failed)) return;
    LobbyCreated_t result{};
    const bool created = !failed && readResult(result, entry.creating) && result.m_eResult == k_EResultOK;
    entry.creating = 0;
    CSteamID id(result.m_ulSteamIDLobby);
    if (!created || !id.IsValid() || !id.IsLobby() || id == lobby) {
        line("full_listing_error", "create");
        number("full_listing_result", result.m_eResult);
        entry.nextCheck = now + 15000;
        return;
    }
    if (!entry.source || entry.source != current.lobby || !playing || !ownsRoom() || current.access != "public") {
        rooms->LeaveLobby(id);
        return;
    }
    if (lobbyOwner(reinterpret_cast<intptr_t>(rooms), id) != localId ||
        !rooms->SetLobbyData(id, "grc-full", std::to_string(entry.source).c_str()) || !publishRoom(id, entry.rules)) {
        rooms->LeaveLobby(id);
        line("full_listing_error", "publish");
        entry.nextCheck = now + 15000;
        return;
    }
    const char* ping = rooms->GetLobbyData(lobby, "grc-ping");
    if (ping && *ping) rooms->SetLobbyData(id, "grc-ping", ping);
    entry.id = id;
    number("full_listing", 1);
}

void pollRequest(Id now) {
    if (now - requestAt > 35000) return finish("steam_request_timeout");
    bool failed = false;
    if (!utils->IsAPICallCompleted(request, &failed)) return;
    if (failed) return finish("steam_request_failed");
    if (step == Step::Creating) {
        LobbyCreated_t result{};
        if (!readResult(result)) return finish("create_result_unavailable");
        created(result, now);
    } else if (step == Step::Searching) {
        LobbyMatchList_t result{};
        if (!readResult(result)) return finish("search_result_unavailable");
        listReady(result, now);
    } else {
        LobbyEnter_t result{};
        if (!readResult(result)) return finish("join_result_unavailable");
        entered(result, now);
    }
}

Link* availableSeat(Id peer);
#include "route-transport.inl"

bool retryRecovery(Id now, const char* reason) {
    if (!recoveryDeadline || now >= recoveryDeadline) return false;
    reportRecovery(now,reason);
    if (recoveryAttempts && std::strcmp(reason,"route_switch")) failedRoute(now);
    closeLinks(false);
    if (seat) resetGameplay();
    step = Step::Recovering;
    requestAt = now;
    line("retry_reason",reason);
    line("status","recovering");
    return true;
}

void connectHost(Id now) {
    if (now - requestAt > 12000) return browseAgain(now, "member_data_timeout");
    Room joined;
    if (!readRoom(lobby, joined)) return;
    if (!(returning(joined.owner) ? joined.sameRoom(current) : joined.sameSettings(current)) ||
        (!recoveryDeadline && !friendAllowed(joined, joined.owner)) ||
        lobbyOwner(reinterpret_cast<intptr_t>(rooms), lobby) != current.owner || current.owner == localId)
        return browseAgain(now, "owner_changed");
    if (!roster.refresh()) return;
    const char* start = rooms->GetLobbyData(lobby, "grc-start");
    if (!start) return;
    std::string_view spec(start);
    const auto mode = field(spec);
    Room rule;
    if (!parseTarget(mode, spec, rule)) return;
    preferredMode = rule.mode;
    preferredLevel = rule.level;
    current = joined;
    // Wait for the owner to assign a stable seat after authentication.
    number("lobby_identity_confirmed", 1);
    showRoom(roster.count);
    if (recoveryDeadline) ++recoveryAttempts;
    int via = chooseHelper(now);
    Tunnel tunnel;
    if (via && !startTunnel(tunnel,routing.rosterIds[via])) via = 0;
    const bool fallback = routing.failures >= directFailureLimit;
    const bool forceSdr = routing.forceSdr || (fallback && !via);
    routing.lastVia = via;
    if (fallback) line("route_fallback",via ? "teammate" : "sdr");
    number("route_attempt_via",via);
    auto handle = via ? dial(tunnel.helper,routePort) : dial(current.owner,kPort,forceSdr);
    if (!handle) {
        if (!retryRecovery(now, "connect_failed")) browseAgain(now, "connect_failed");
        return;
    }
    links[0] = Link{handle, current.owner, now};
    links[0].via = via;
    links[0].forcedSdr = forceSdr;
    links[0].tunnel = tunnel;
    step = Step::Active;
    line("status", "connecting");
}

Link* availableSeat(Id peer) {
    Link* previous = nullptr;
    Link* empty = nullptr;
    Link* spare = nullptr;
    // The limit is a member count. A live member keeps seat 4 even after
    // shrinking the room to two people.
    int occupied = 0;
    for (int i = 0; i < slots - 1; ++i) {
        auto& link = links[i];
        if (link.peer == peer) return nullptr;
        if (link.handle) {
            ++occupied;
            continue;
        }
        // A member reconnecting from the same lobby still occupies a Steam slot.
        if (returningMembers[i+1] == peer) previous = &link;
        else if (!empty && !returningMembers[i+1]) empty = &link;
        else if (!spare && !roster.contains(returningMembers[i+1])) spare = &link;
    }
    if (occupied >= current.capacity - 1) return nullptr;
    if (previous) return previous;
    return empty ? empty : spare;
}

void acceptIncoming(Id now) {
    for (auto& slot : pending) {
        auto h = slot.handle.load();
        if (!h) continue;
        if (authority.pending() || !online() || (host && !ownsRoom())) return;
        if (!slot.firstSeen) slot.firstSeen = now;
        SteamNetConnectionInfo_t info{};
        const bool valid = sockets->GetConnectionInfo(h,&info) &&
            info.m_eState == k_ESteamNetworkingConnectionState_Connecting;
        const bool auxiliary = info.m_hListenSocket && info.m_hListenSocket==routeListener.load();
        const Id peer = info.m_identityRemote.GetSteamID64();
        const Id token = valid && roster.contains(peer) ? memberVisit(peer) : 0;
        if (valid && !token && now-slot.firstSeen < 1800) continue;
        slot.firstSeen = 0;
        slot.handle.store(0);
        const char* rejected = nullptr;
        Link* empty = nullptr;
        if (!valid || !token || !player(peer) || peer==localId) rejected = "invalid_member";
        else if (removed(token)) rejected = "kicked";
        else if (auxiliary) {
            if (acceptAuxiliary(h,peer,now)) continue;
            rejected = "route_unavailable";
        } else if (!host || info.m_hListenSocket!=listener || repairListing) rejected = "unavailable";
        else if (!retireStale(peer,token,now)) rejected = "duplicate_live";
        else if (!returning(peer) && (away || !friendAllowed(current,peer))) rejected = "join_restricted";
        else if (!(empty = availableSeat(peer))) rejected = "no_seat";
        else if (sockets->AcceptConnection(h)!=k_EResultOK) rejected = "accept_failed";
        if (rejected) {
            sockets->CloseConnection(h, removed(token) ? removedByOwner : 1000,rejected,false);
            line("reject_reason",rejected);
            number("rejected_connection",1);
            continue;
        }
        *empty = Link{h,peer,now};
        empty->memberToken = token;
        if (!playing) line("status", "connecting");
    }
}

void connected(Id now);

void confirmLink(Link& link, Id now) {
    // An authenticated handshake can still fail heartbeat verification.
    // Keep the seat eligible for retries until the link is usable.
    for (auto& id : returningMembers) if (id == link.peer) id = 0;
    link.checking = false;
    drainEvents(link);
    const auto sample = link.samples.read(now);
    int ping = link.routes ? sample.ping : link.health.ping;
    if (ping>=0) number("steam_rtt_ms",ping);
    if (!host) routing.failures = 0;
    if (host && link.rejoining) number("rejoined_seat",int(&link-links)+2);
    number("verified_rounds",link.health.consecutive);
    connected(now);
}

void verifyLink(Link& link, Id now) {
    link.routes = link.via || supportsRoutes(link.peer);
    const char* version = rooms->GetLobbyMemberData(lobby,CSteamID(link.peer),heartbeatKey);
    link.health.enabled = link.routes || (version && !std::strcmp(version,"1"));
    if (!link.health.enabled) return confirmLink(link,now);
    link.checking = true;
    link.checkSince = now;
    if (!playing) line("status","verifying");
}

const char* checkHealth(Link& link, Id now) {
    auto& health = link.health;
    if (now >= health.nextSample) {
        health.nextSample = now + 250;
        SteamNetworkingQuickConnectionStatus stats{};
        if (sockets->GetQuickConnectionStatus(link.handle, &stats)) {
            // Request the larger text report only on imperfect links, at most once per two seconds.
            if (now >= health.nextDetail && stats.m_flConnectionQualityLocal >= 0 && stats.m_flConnectionQualityLocal < 1) {
                health.nextDetail = now + 2000;
                char details[16384];
                health.detailLoss = sockets->GetDetailedConnectionStatus(link.handle,details,sizeof(details)) == 0
                    ? localLossBasisPoints(details) : -1;
            } else if (stats.m_flConnectionQualityLocal == 1 || stats.m_flConnectionQualityLocal < 0) {
                health.detailLoss = -1;
            }
            health.measure(stats,now);
        } else {
            health.ping = health.lossBasisPoints = -1;
            health.detailLoss = -1;
            health.estimated = false;
        }
    }
    if (now >= health.nextProbe) {
        health.nextProbe = now + 1000;
        if (!health.enabled) {
            const char* version = rooms->GetLobbyMemberData(lobby,CSteamID(link.peer),heartbeatKey);
            health.enabled = version && std::strcmp(version,"1") == 0;
        }
        // A heartbeat must neither displace a reliable game event nor overtake a seat assignment.
        if (health.enabled && link.queue.size() < 96) queueReliable(link,health.probe(now));
    }
    const bool loading = location=="loading|0" || link.events.peerLoading();
    if (health.expired(now,loading)) return "heartbeat_timeout";
    if (link.routes && now>=link.samples.next) {
        link.samples.sent(now,now<routing.testUntil);
        sendPacket(link,probePacket('Q',now),false);
    }
    if (link.checking) {
        Id verifyBy = std::max(link.checkSince,health.graceStart) + (loading ? 15000u : 6500u);
        if (recoveryDeadline && recoveryAttempts <= directFailureLimit + 1) {
            // Blocking loads reset heartbeat grace. Bound each check, and let its timeout
            // count as a failed dial before the room recovery timer can expire.
            verifyBy = std::min(verifyBy,link.checkSince + recoveryWindow);
            recoveryDeadline = std::max(recoveryDeadline,verifyBy + 1000);
        }
        // Reliable messages alone cannot certify the realtime pose path.
        const auto q = link.samples.read(now);
        const bool realTime = !link.routes ||
            (q.received>=2 && q.received*2>=q.sent && now-q.last<=2200);
        if (health.confirmed() && now-health.recentAckAt<=2200 && realTime) confirmLink(link,now);
        else if (now >= verifyBy) return "verification_timeout";
    }
    return nullptr;
}

bool sendsLane(const Link& link, int index) {
    return index != seat && lanes[index].stamp && (!host || index == (&link - links) + 2);
}

Id localCoalesced(const Link& link) {
    // During a prolonged backlog, a link may close before the slot is consumed.
    Id count = link.flow.coalesced;
    for (int i = 1; i <= slots; ++i) {
        if (sendsLane(link,i)) count += bridge::detail::outgoing[i].pendingReplacements();
    }
    return count;
}

void reportLink(Link& link, Id now, const char* reason = nullptr) {
    auto& health = link.health;
    auto& flow = link.flow;
    const auto& stats = health.latest;
    int state = health.sampledAt ? int(stats.m_eState) : -1;
    int endReason = 0;
    if (reason && link.handle) {
        // A send may fail between connection polls. Query before closing or clearing the link.
        SteamNetConnectionInfo_t info{};
        const bool valid = sockets->GetConnectionInfo(link.handle,&info);
        state = valid ? int(info.m_eState) : -1;
        endReason = valid ? info.m_eEndReason : -1;
    }
    const auto age = [now](Id time) -> long long {
        return time && now >= time ? static_cast<long long>(now-time) : -1;
    };
    char status[1536];
    std::snprintf(status,sizeof(status),
        "seat=%d heartbeat=%d ack_age_ms=%lld pending_bytes=%d reliable_queue=%zu suppressed=%llu ping_ms=%d loss_bp=%d estimated=%d"
        " state=%d link_age_ms=%lld sample_age_ms=%lld local_quality_bp=%d remote_quality_bp=%d"
        " out_pps=%.1f in_pps=%.1f out_bytes_s=%.0f in_bytes_s=%.0f send_rate_bytes_s=%d"
        " pending_rel=%d pending_unrel=%d unacked_bytes=%d queue_us=%lld peak_pending=%d peak_queue_us=%lld peak_reliable_queue=%zu"
        " pose_tx=%llu pose_rx=%llu relay_in=%llu relay_discarded=%llu relay_tx=%llu reliable_ok=%llu"
        " ignored=%llu limited=%llu reliable_blocked=%llu suppressed_queue=%llu"
        " deferred_lanes=%llu local_coalesced=%llu timeout_age_ms=%lld"
        " peak_poll_gap_ms=%llu packet_age_ms=%lld heartbeat_in_age_ms=%lld heartbeat_out_age_ms=%lld via=%d path=%s rounds=%u",
        host ? int(&link-links)+2 : 1, int(health.enabled), age(health.lastAck),
        health.pendingBytes, link.queue.size(), health.suppressed, health.ping, health.lossBasisPoints, int(health.estimated),
        state, age(link.since), age(health.sampledAt), health.sampledAt ? qualityBasisPoints(stats.m_flConnectionQualityLocal) : -1,
        health.sampledAt ? qualityBasisPoints(stats.m_flConnectionQualityRemote) : -1,
        stats.m_flOutPacketsPerSec, stats.m_flInPacketsPerSec, stats.m_flOutBytesPerSec, stats.m_flInBytesPerSec,
        stats.m_nSendRateBytesPerSecond, stats.m_cbPendingReliable, stats.m_cbPendingUnreliable, stats.m_cbSentUnackedReliable,
        stats.m_usecQueueTime, health.peakPending, health.peakQueue, flow.peakReliable,
        flow.poseTx, flow.poseRx, flow.relayIn, flow.relayDiscarded, flow.relayTx, flow.reliableTx,
        flow.ignored, flow.limited, flow.reliableBlocked, flow.suppressedByQueue,
        flow.deferredLanes, localCoalesced(link), age(std::max(health.lastAck,health.graceStart)),
        health.peakPollGap, age(health.lastPacket), age(health.lastHeartbeatIn), age(health.lastHeartbeatOut),link.via,link.route.kind,health.consecutive);
    if (reason) {
        const auto used = std::strlen(status);
        std::snprintf(status+used,sizeof(status)-used,
            " reason=%s end_reason=%d ready=%d loading=%d peer_loading=%d send_stage=%s send_result=%d send_bytes=%zu",
            reason, endReason, int(link.ready), int(location=="loading|0"), int(link.events.peerLoading()),
            flow.failedSend, flow.sendResult, flow.failedBytes);
    }
    line(reason ? "link_failure" : "link_health",status);
    health.peakPending = 0;
    health.peakQueue = 0;
    health.peakPollGap = 0;
    flow.peakReliable = link.queue.size();
}

void reportTraffic(Link& link, Id now) {
    auto& health = link.health;
    if (now >= health.nextReport) {
        health.nextReport = now + 5000;
        reportLink(link,now);
    }
    if (now < traffic.nextReport) return;
    traffic.nextReport = now + 5000;
    char text[320];
    std::snprintf(text, sizeof(text),
        "elapsed_ms=%llu rtt_ms=%d tx=%llu rx=%llu reliable_tx=%llu reliable_rx=%llu skipped=%llu dropped=%llu invalid_local=%llu max_gap_ms=%llu pending_bytes=%d",
        now - link.handshake.verifiedAt, health.ping, traffic.sent, traffic.received, traffic.reliableSent,
        traffic.reliableReceived, traffic.skipped, traffic.dropped, traffic.invalidLocal, traffic.maxGap,
        health.pendingBytes);
    line("traffic", text);
    traffic.maxGap = 0;
    for (int i = 1; i <= slots; ++i) {
        if (i == seat || !lanes[i].stamp) continue;
        auto& times = lanes[i].times;
        std::snprintf(text, sizeof(text),
            "seat=%d poses=%llu max_gap_ms=%llu sdk_gap_ms=%llu read_delay_ms=%llu",
            i, times.count, times.pollGap, times.sdkGap, times.queueDelay);
        line("peer_traffic", text);
        times.count = times.pollGap = times.sdkGap = times.queueDelay = 0;
    }
}

template<class Send>
bool sendPose(Link& link, std::string_view bytes, bool relay, Send& send) {
    auto& flow = link.flow;
    if (link.health.congested || !link.queue.empty()) {
        ++link.health.suppressed;
        if (!link.queue.empty()) ++flow.suppressedByQueue;
        return true;
    }
    const auto result = send(link,bytes,false);
    if (result == k_EResultOK) {
        if (relay) ++flow.relayTx;
        else ++flow.poseTx;
        return true;
    }
    if (result == k_EResultIgnored || result == k_EResultLimitExceeded) {
        if (result == k_EResultIgnored) ++flow.ignored;
        else ++flow.limited;
        ++traffic.dropped;
        return true;
    }
    flow.failed(relay ? "relay" : "pose",result,bytes.size());
    return false;
}

void connected(Id now) {
    reportRecovery(now,"connected");
    recoveryDeadline = 0;
    playing = true;
    number("verified_peers",peerCount(true));
    line("status", "playing");
    line("result", "CONNECTED");
    announceAuthority();
}

bool acceptFrame(Link& link, std::string_view data, bool reliable, Id now,
                 SteamNetworkingMicroseconds arrived = 0, SteamNetworkingMicroseconds readAt = 0) {
    if (data.size() < 2) return false;
    const char kind = data[0];
    const int index = int(&link - links) + 2;
    if (!host && !seat) {
        if (!reliable) return true;
        const int assigned = data[1] - '0';
        if (kind != 'S' || data.size() != 2 || assigned < 2 || assigned > slots) return false;
        assignSeat(assigned, link.handshake.peerStamp);
        link.ready = true;
        link.rejoining = recoveryDeadline!=0;
        verifyLink(link,now);
        return sendMember(link);
    }
    if (kind == 'K' && reliable && !host && link.ready && !link.via && data.size()==33) {
        if (!tickets[1].install(localId,visit,data.substr(1))) line("route_unavailable","ticket_failed");
        link.routes = true;
        return true;
    }
    if ((kind=='Q' || kind=='q') && link.ready && !reliable && data.size()==1+sizeof(Id)) {
        if (kind=='q') return readProbe(link.samples,data,now);
        std::string reply(data);
        reply.front()='q';
        sendPacket(link,reply,false);
        return true;
    }
    if (kind == 'H') return link.ready && link.health.receive(data,reliable,now);
    if (kind == 'R') {
        if (!link.events.receive(data, reliable, now)) return false;
        drainEvents(link);
        return true;
    }
    const int from = data[1] - '0';
    if (from < 1 || from > slots || from == seat || (host && from != index)) return false;
    if (!host && reliable && from >= 2) {
        if (kind == 'L' && data.size() == 2) {
            rememberPeer(from,0);
            resetLane(from);
            emit("clear|" + std::string(roles[from]) + "\n");
            return true;
        }
        if (kind == 'C' && lanes[from].stamp && validChat(data.substr(2))) {
            emit("chat|" + std::string(roles[from]) + "|" + std::string(data.substr(2)) + "\n");
            return true;
        }
    }
    if (data.size() <= envelopeSize) return false;
    const int to = data[2] - '0';
    Id sourceStamp{}, targetStamp{};
    std::memcpy(&sourceStamp, data.data()+3, sizeof(Id));
    std::memcpy(&targetStamp, data.data()+3+sizeof(Id), sizeof(Id));
    auto body = data.substr(envelopeSize);
    if (!host && reliable && kind == 'I' && from >= 2 && sourceStamp && to == 1) {
        if (body.size() > 160 || body.find_first_of("\r\n\0",0,3) != body.npos) return false;
        auto fields = body;
        Id id{}, build{};
        if (!decimalId(std::string(field(fields)).c_str(),id) || !player(id) || id == localId ||
            !decimalId(std::string(field(fields)).c_str(),build) || build > INT_MAX) return false;
        const std::string mode(field(fields));
        const std::string level(field(fields));
        if (!memberLocation(mode + "|" + level) || fields.empty()) return false;
        if (lanes[from].stamp != sourceStamp) resetLane(from,sourceStamp);
        rememberPeer(from,id);
        announce(from,std::string(body));
        return true;
    }
    if (to < 1 || to > slots || to == from || (!host && to != seat)) return false;
    if (!sourceStamp || !targetStamp || lanes[from].stamp != sourceStamp || lanes[to].stamp != targetStamp) return true;
    if (kind == 'U') {
        return !host && reliable && from == 1 && link.ready && link.handshake.verifiedAt &&
               link.peer == current.owner && receiveRoom(body);
    }
    if (kind == 'T') {
        if (!reliable || !validInteraction(body,to)) return false;
        if (to != seat) {
            auto& recipient = links[to-2];
            // Overflow belongs to the congested destination, never its healthy sender.
            if (recipient.ready) queueReliable(recipient, data);
            return true;
        }
        emit("world|" + std::string(roles[from]) + "|" + std::string(body) + "\n");
        return true;
    }
    if (kind != 'G') return false;
    if (to != seat) {
        play::detail::Frame frame;
        if (!play::detail::parse(body,reliable,false,frame) ||
            (reliable && !frame.map.empty() && !play::detail::page(frame.kills))) return false;
        auto& recipient = links[to-2];
        if (recipient.ready) {
            auto& relay = lanes[from].relay[to];
            if (!reliable) {
                ++recipient.flow.relayIn;
                if (frame.id <= relay.sequence || !relay.bytes.empty()) ++recipient.flow.relayDiscarded;
                relay.offer(frame.id, data);
            } else {
                if (frame.id >= relay.sequence) {
                    if (!relay.bytes.empty()) ++recipient.flow.relayDiscarded;
                    relay.bytes.clear();
                    relay.sequence = frame.id;
                }
                queueReliable(recipient, data);
            }
        }
        return true;
    }
    auto& lane = lanes[from];
    if (!lane.channel.receive(body,reliable,lane.received)) return false;
    if (lane.received.empty()) {
        ++traffic.skipped;
    } else {
        bridge::detail::incoming[from].put(lane.received);
        ++traffic.received;
        if (reliable) ++traffic.reliableReceived;
        if (lane.received[0] == 'P') lane.times.observe(now, arrived, readAt);
        else {
            lane.times.lastPoll = 0;
            lane.times.lastArrival = 0;
        }
        if (traffic.lastPose) traffic.maxGap = std::max(traffic.maxGap, now - traffic.lastPose);
        traffic.lastPose = now;
    }
    return true;
}

const char* exchange(Link& link, Id now) {
    SteamNetworkingMessage_t* messages[32];
    const int count = sockets->ReceiveMessagesOnConnection(link.handle, messages, 32);
    if (count < 0) return "receive_failed";
    const auto readAt = count > 0 ? network->GetLocalTimestamp() : 0;
    bool ok = true;
    for (int i = 0; i < count; ++i) {
        auto* m = messages[i];
        const bool reliable = (m->m_nFlags & k_nSteamNetworkingSend_Reliable) != 0;
        std::string plain;
        std::string_view data;
        if (ok) ok = readPayload(link,m,reliable,plain,data);
        if (ok && !data.empty()) {
            if (!reliable && data.front()=='G') ++link.flow.poseRx;
            ok = data.size()<=play::maxLine+envelopeSize && acceptFrame(link,data,reliable,now,m->m_usecTimeReceived,readAt);
        }
        m->Release();
    }
    if (!ok) return link.via ? "route_invalid" : "invalid_gameplay";
    if (count > 0) link.health.lastPacket = now;
    if (!link.ready) return now - link.handshake.verifiedAt > 12000 ? "seat_timeout" : nullptr;
    if (link.overflow) return "queue_full";
    drainEvents(link);
    return checkHealth(link,now);
}

// Run after all inbound queues and this frame's local sampling, regardless of seat order.
template<class Send>
const char* flushLink(Link& link, Id now, Send send) {
    if (link.overflow) return "queue_full";
    // Stage only this tick's poses. A heartbeat queued by checkHealth can drain in
    // the same flush and should not cost a position update on an otherwise idle link.
    std::string poses[slots+1];
    for (int i = 1; i <= slots; ++i) {
        if (!sendsLane(link,i)) continue;
        auto& lane = lanes[i];
        if (link.queue.size() >= 96) {
            ++link.flow.deferredLanes;
            continue;
        }
        if (!bridge::detail::outgoing[i].take(lane.pose, &link.flow.coalesced)) continue;
        bool attempted = false;
        bool accepted = lane.channel.publish(lane.pose, [&](std::string_view bytes, bool reliable) {
            attempted = true;
            auto packet = envelope('G',seat,i);
            packet.append(bytes);
            if (reliable) {
                if (!queueReliable(link,packet)) return false;
                ++traffic.reliableSent;
            } else poses[i] = std::move(packet);
            ++traffic.sent;
            return true;
        });
        if (!accepted && attempted) return "send_failed";
        if (!accepted && !traffic.invalidLocal++) number("invalid_local_size", lane.pose.size());
    }
    // Keep ordered events in the application queue rather than saturating Steam.
    int budget = link.health.congested ? 1 : 16;
    while (!link.queue.empty() && budget-- > 0) {
        const auto& packet = link.queue.front();
        const auto result = send(link,packet,true);
        if (result == k_EResultLimitExceeded) {
            ++link.flow.reliableBlocked;
            break;
        }
        const bool heartbeat = !packet.empty() && packet.front() == 'H';
        if (result != k_EResultOK) {
            link.flow.failed(heartbeat ? "heartbeat" : "reliable",result,packet.size());
            return "send_failed";
        }
        if (heartbeat) link.health.lastHeartbeatOut = now;
        ++link.flow.reliableTx;
        link.queue.pop_front();
    }
    for (const auto& pose : poses) {
        if (!pose.empty() && !sendPose(link,pose,false,send)) return "send_failed";
    }
    if (host && link.queue.empty()) {
        const int to = int(&link - links) + 2;
        for (int from = 2; from <= slots; ++from) {
            auto& bytes = lanes[from].relay[to].bytes;
            if (bytes.empty()) continue;
            if (!sendPose(link,bytes,true,send)) return "send_failed";
            bytes.clear();
        }
    }
    return nullptr;
}

const char* pollLink(Link& link, Id now) {
    auto& handshake = link.handshake;
    SteamNetConnectionInfo_t info{};
    if (!sockets->GetConnectionInfo(link.handle, &info)) return "connection_missing";
    if (info.m_eState == k_ESteamNetworkingConnectionState_ClosedByPeer ||
        info.m_eState == k_ESteamNetworkingConnectionState_ProblemDetectedLocally) {
        number("end_reason", info.m_eEndReason);
        if (!host && !link.via && info.m_eEndReason == removedByOwner) return "kicked";
        return !link.via && info.m_eEndReason == wrongPassword ? "bad_password" : "connection_ended";
    }
    if (link.via && (!usableMember(link.tunnel.helper) ||
        (host && (directHelper(link.tunnel.helper)!=link.via || memberVisit(link.peer)!=link.memberToken ||
                  removed(link.memberToken))))) return "route_unavailable";
    if (info.m_eState==k_ESteamNetworkingConnectionState_Connected) {
        const bool hadPop = link.route.pop != 0;
        const bool firstPath = !link.route.known;
        logPathChange(link.route,info,host?int(&link-links)+2:1,link.via,"game");
        if (!host && link.forcedSdr && !link.route.pop) {
            if (!info.m_addrRemote.IsIPv6AllZeros()) return "route_sdr_direct";
            // Some Steam clients hide the POP. Require an effective per-link ICE override.
            if (firstPath || hadPop) {
                if (!iceDisabled(link.handle)) return "route_sdr_unconfirmed";
                line("route_sdr","ice_disabled_pop_unconfirmed");
            }
        }
    }
    if (handshake.verifiedAt) return exchange(link, now);
    if (now-link.since > (recoveryDeadline ? (link.via ? 9000u : 5500u) : 45000u)) return "connection_timeout";
    if (info.m_eState != k_ESteamNetworkingConnectionState_Connected) return nullptr;
    if (info.m_identityRemote.GetSteamID64() != (link.via ? link.tunnel.helper : link.peer) || link.peer==localId ||
        (host && info.m_hListenSocket != (link.via ? routeListener.load() : listener)) ||
        !roster.contains(link.peer)) return "peer_identity_mismatch";
    if (!host && link.via && !link.tunnel.tx[1] && !sendControl(link,"route_open","J",1)) return "route_open_failed";
    // Both validators return false for a rejected packet and for a failed reply.
    auto controlFailure = [&link](const char* reason) {
        return link.flow.sendResult ? "send_failed" : reason;
    };
    if (current.locked && !link.auth.ready) {
        auto sendAuth = [&link](const void* bytes, size_t length) {
            return sendControl(link,"auth",bytes,length);
        };
        if (!link.auth.started) {
            if (!playing) line("status", "checking_password");
            if (!link.auth.start(host, current.lobby, current.owner, host ? link.peer : localId, roomKey, sendAuth))
                return controlFailure("auth_failed");
        }
        SteamNetworkingMessage_t* packet = nullptr;
        const int received = sockets->ReceiveMessagesOnConnection(link.handle, &packet, 1);
        if (received < 0) return "receive_failed";
        if (!received) return nullptr;
        std::string plain;
        std::string_view bytes;
        const bool valid = (packet->m_nFlags & k_nSteamNetworkingSend_Reliable) &&
            readPayload(link,packet,true,plain,bytes) && link.auth.receive(bytes.data(),bytes.size(),roomKey,sendAuth);
        packet->Release();
        if (!valid) return link.auth.rejected ? "bad_password" : controlFailure("auth_failed");
        if (!link.auth.ready) return nullptr;
    }
    auto send = [&link](Kind kind, Id stamp) {
        Message data{signature, kind, current.lobby, localId, stamp};
        return sendControl(link,"handshake",&data,sizeof(data));
    };
    if (!handshake.sentAt) {
        number("peer_identity_confirmed", 1);
        number("connected_after_ms", now - link.since);
        if (!playing) line("status", "testing");
        // The echoed challenge also scopes room events to this connection.
        if (BCryptGenRandom(nullptr, reinterpret_cast<PUCHAR>(&handshake.sentAt), sizeof(handshake.sentAt),
                            BCRYPT_USE_SYSTEM_PREFERRED_RNG) < 0 || !handshake.sentAt) return "ping_failed";
        if (!send(Ping, handshake.sentAt)) return "send_failed";
    }
    // Read one handshake message at a time. A peer may already have queued its
    // first reliable gameplay record immediately behind its confirmation.
    SteamNetworkingMessage_t* message = nullptr;
    const int count = sockets->ReceiveMessagesOnConnection(link.handle, &message, 1);
    if (count < 0) return "receive_failed";
    if (!count) return nullptr;
    const bool reliable = (message->m_nFlags & k_nSteamNetworkingSend_Reliable) != 0;
    std::string plain;
    std::string_view bytes;
    bool ok = readPayload(link,message,reliable,plain,bytes);
    if (ok && reliable && bytes.size()==sizeof(Message)) {
        Message data{};
        std::memcpy(&data,bytes.data(),sizeof(data));
        ok = handshake.receive(data,current.lobby,link.peer,now,send);
    } else {
        // Unreliable poses or probes can overtake final confirmation.
        ok = ok && !reliable && bytes.size()<1200 && (bytes.empty() || bytes.front()=='G' || bytes.front()=='Q');
    }
    message->Release();
    if (!ok) return controlFailure("invalid_exchange");
    if (!handshake.verifiedAt) return nullptr;
    Room confirmed;
    const bool rejoining = host ? returning(link.peer) : recoveryDeadline != 0;
    if (!online() || authority.pending() || (away && !rejoining) || !readRoom(lobby, confirmed) ||
        !(rejoining ? confirmed.sameRoom(current) : confirmed.sameSettings(current)) ||
        (!rejoining && !friendAllowed(current, link.peer)) ||
        lobbyOwner(reinterpret_cast<intptr_t>(rooms), lobby) != current.owner || !roster.refresh() || !roster.contains(link.peer))
        return "room_changed_during_check";
    const CSteamID teammate(link.peer);
    friends->RequestUserInformation(teammate, true);
    link.events.enter(current.lobby,localId,friends->GetPersonaName(),installedBuild);
    if (!link.events.connect(link.peer, handshake, friends->GetFriendPersonaName(teammate))) return "invalid_exchange";
    number("two_way_confirmed", 1);
    if (host) {
        const int index = int(&link - links) + 2;
        resetLane(index,handshake.sentAt);
        link.ready = true;
        queueReliable(link,std::string("S") + char('0'+index));
        link.rejoining = rejoining;
        verifyLink(link,now);
        if (link.routes && !link.via) {
            if (provision(link,index)) queueReliable(link,std::string("K")+std::string(tickets[index].secret.view()));
            else line("route_unavailable","ticket_failed");
        }
        if (!sendMember(link)) return "send_failed";
        if (nextRound) queueRoom(link);
        for (int i = 2; i <= slots; ++i) {
            if (i != index && !lanes[i].info.empty()) queueReliable(link,memberPacket(i));
        }
        if (peerCount() >= current.capacity - 1) {
            rooms->SetLobbyJoinable(lobby,false);
            if (current.access == "public") fullListing.rules = current.settings();
        }
    }
    SteamNetworkingQuickConnectionStatus stats{};
    if (!link.via && sockets->GetQuickConnectionStatus(link.handle,&stats) && stats.m_nPing>=0)
        number("first_hop_rtt_ms",stats.m_nPing);
    if (info.m_idPOPRelay) {
        char text[5]{};
        GetSteamNetworkingLocationPOPStringFromID(info.m_idPOPRelay, text);
        line("relay_pop", text);
    } else line("relay_pop", "unconfirmed");
    traffic.nextReport = now + 5000;
    return nullptr;
}

// JoinLobby cannot be cancelled. Drain late results without resurrecting a room
// the player left, or evicting them from a subsequent visit to the same lobby.
void drainAbandonedJoins() {
    for (auto call = abandonedJoins.begin(); call != abandonedJoins.end();) {
        bool failed = false;
        if (!utils->IsAPICallCompleted(*call,&failed)) { ++call; continue; }
        LobbyEnter_t result{};
        if (!failed && readResult(result,*call) && result.m_EChatRoomEnterResponse == k_EChatRoomEnterResponseSuccess &&
            result.m_ulSteamIDLobby != current.lobby && CSteamID(result.m_ulSteamIDLobby).IsLobby())
            rooms->LeaveLobby(CSteamID(result.m_ulSteamIDLobby));
        call = abandonedJoins.erase(call);
    }
}

bool rejoinLobby(Id now) {
    if (!authority.join) {
        if (now < authority.retryAt) return false;
        authority.retryAt = now + 2000;
        authority.join = rooms->JoinLobby(lobby);
        if (!authority.join) return false;
        line("recovery_lobby","requested");
    }
    bool failed = false;
    if (!utils->IsAPICallCompleted(authority.join,&failed)) return false;
    LobbyEnter_t result{};
    const auto call = authority.join;
    authority.join = 0;
    if (failed || !readResult(result,call)) return false;
    const auto response = result.m_EChatRoomEnterResponse;
    number("recovery_lobby_response",response);
    if (response == k_EChatRoomEnterResponseDoesntExist || response == k_EChatRoomEnterResponseBanned) {
        browseAgain(now, response == k_EChatRoomEnterResponseBanned ? "kicked" : "unavailable");
        return false;
    }
    if (response != k_EChatRoomEnterResponseSuccess) return false;
    if (result.m_ulSteamIDLobby != current.lobby) {
        const CSteamID unexpected(result.m_ulSteamIDLobby);
        if (unexpected.IsValid() && unexpected.IsLobby()) rooms->LeaveLobby(unexpected);
        browseAgain(now,"lobby_mismatch");
        return false;
    }
    if (removed(visit)) {
        browseAgain(now,"kicked");
        return false;
    }
    publishVisit();
    // A successful rejoin still needs a stable roster, without a second
    // "lost owner" message between reconnecting and the final outcome.
    authority.state = Authority::Grace;
    authority.candidate = authority.observedAt = 0;
    authority.retryAt = now + 2000;
    return true;
}

// Keep the last complete roster until the local member and the Steam owner are
// present in one snapshot. Offline time does not consume the online retry budget.
bool observeLobby(Id now, Id& owner) {
    if (!online()) {
        pauseAuthority(Authority::Offline,now);
        return false;
    }
    if (removed(visit)) {
        browseAgain(now,"kicked");
        return false;
    }
    if (authority.state == Authority::Offline) {
        if (account->GetSteamID().ConvertToUint64() != localId) {
            browseAgain(now,"lobby_mismatch");
            return false;
        }
        if (authority.join) abandonedJoins.push_back(authority.join);
        authority.join = 0;
        pauseAuthority(Authority::Rejoining,now);
        authority.retryAt = now;
        if (recoveryDeadline) recoveryDeadline = now + recoveryWindow;
        if (step == Step::Checking) requestAt = now;
    }
    if (authority.pending() && now - authority.since >= recoveryWindow) {
        browseAgain(now,"recovery_timeout");
        return false;
    }
    if (authority.state == Authority::Rejoining && !rejoinLobby(now)) return false;
    owner = lobbyOwner(reinterpret_cast<intptr_t>(rooms),lobby);
    Roster live;
    if (!owner || !live.refresh(owner)) {
        pauseAuthority(Authority::Grace,now);
        authority.candidate = 0;
        if (now - authority.since >= ownerGrace && now >= authority.retryAt) {
            pauseAuthority(Authority::Rejoining,now);
            rejoinLobby(now);
        }
        return false;
    }
    if (owner != current.owner) pauseAuthority(Authority::Grace,now);
    for (const auto& link : links) {
        if (!link.ready || link.checking || live.contains(link.peer)) continue;
        pauseAuthority(Authority::Grace,now);
        if (now - authority.since < ownerGrace && owner == current.owner) return false;
    }
    if (authority.pending()) {
        if (authority.candidate != owner) {
            authority.candidate = owner;
            authority.observedAt = now;
            return false;
        }
        const Id required = owner == current.owner ? ownerStable : ownerGrace;
        if (now - authority.observedAt < required) return false;
        // A re-entering client must not act on a recycled or stale listing.
        Room fresh;
        if (!readRoom(lobby,fresh) || std::strcmp(current.label,fresh.label)) return false;
        if (owner == current.owner && fresh.owner != owner) return false;
    }
    roster = live;
    if (owner == current.owner) {
        if (authority.pending() && host && !repairListing) {
            if (peerCount() >= current.capacity - 1) {
                if (current.access == "public") fullListing.rules = current.settings();
            } else if (!away || returnOpen) {
                rooms->SetLobbyJoinable(lobby,true);
            }
        }
        authority.state = Authority::Confirmed;
        if (!recoveryDeadline) announceAuthority();
    }
    return true;
}

void recoverRoom(Id now) {
    // P2P can close before Steam updates either the roster or the lobby owner.
    // A guest may take over only after Steam confirms both changes.
    Id owner{};
    if (!observeLobby(now,owner)) return;
    if (now >= recoveryDeadline) return browseAgain(now, "recovery_timeout");
    if (owner!=current.owner) {
        const bool keepSdr = routing.forceSdr && owner != localId;
        routing = {};
        routing.forceSdr = keepSdr;
        for (auto& ticket : tickets) ticket.reset();
        for (auto& sample : alternate) sample = {};
    }
    if (owner != localId) {
        if (owner == current.owner && now - requestAt < 2200) return;
        Room updated;
        Room expected = current;
        expected.owner = owner;
        if (!readRoom(lobby,updated) || !updated.sameRoom(expected)) return;
        if (host) {
            activeListener.store(0);
            if (listener) sockets->CloseListenSocket(listener);
            listener = 0;
            repairListing = false;
            away = false;
        }
        if (owner != current.owner) authority.changedOwner = true;
        authority.state = Authority::Confirmed;
        current = updated;
        host = false;
        step = Step::Checking;
        requestAt = now;
        connectHost(now);
        return;
    }
    if (!online() || lobbyOwner(reinterpret_cast<intptr_t>(rooms),lobby) != localId) return;
    authority.state = Authority::Confirmed;
    if (!rooms->SetLobbyJoinable(lobby, false)) return browseAgain(now, "publish_failed");
    if (!host) {
        authority.changedOwner = true;
        host = true;
        current.owner = localId;
        if (!nickname(current.nickname, friends->GetPersonaName())) return browseAgain(now, "host_name_unavailable");
        if (!listenForPeers()) return browseAgain(now, "listen_failed");
        current.ping = -1;
        rooms->DeleteLobbyData(lobby, "grc-ping");
    }
    // The group may have moved past the starting chapter. Wait for the local
    // menu/map report before publishing an open slot under the original rules.
    away = true;
    current.active = false;
    current.mode = preferredMode;
    current.level = preferredLevel;
    if (!publishRoom(lobby, current.settings())) return browseAgain(now, "publish_failed");
    publishPing(now);
    reportRecovery(now,"became_host");
    recoveryDeadline = 0;
    step = Step::Active;
    nextMembers = now + 200;
    assignSeat(1,1);
    showRoom(roster.count, true);
    announceAuthority();
    number("room_retained", 1);
    line("status", "hosting");
}

void peerLost(Id now, const char* reason) {
    for (auto& link : links) if (link.handle) reportLink(link,now,reason);
    if (!online()) pauseAuthority(Authority::Offline,now);
    if (!host && (!std::strcmp(reason, "kicked") || (online() && removed(visit)))) return browseAgain(now, "kicked");
    const std::string_view error(reason);
    if (!playing && !host && !(links[0].checking && !recoveryDeadline)) {
        if ((error=="connection_ended" || error=="connection_missing" || error=="connection_timeout" ||
             error=="receive_failed" || error=="send_failed" || error=="seat_timeout" ||
             error=="heartbeat_timeout" || error=="verification_timeout" || error.substr(0,6)=="route_" ||
             error=="peer_left" || error=="lobby_members_changed" || links[0].via) && retryRecovery(now,reason)) return;
        return browseAgain(now, reason);
    }
    // Losing the original connection starts recovery, it is not a failed redial.
    routing.failures = 0;
    if (!host && routing.lastVia && error!="route_switch") failedRoute(now);
    if (!std::strcmp(reason,"invalid_gameplay")) return browseAgain(now, reason);
    recoveryStarted = now;
    recoveryDeadline = now + recoveryWindow;
    recoveryAttempts = 0;
    playing = false;
    // Reconnect previously announced members even if the new owner is playing
    // with late joins disabled. Membership and the password are still verified.
    for (int i = 1; i <= slots; ++i) {
        auto info = std::string_view(lanes[i].info);
        Id id{};
        returningMembers[i-1] = i != seat && decimalId(std::string(field(info)).c_str(), id) ? id : 0;
    }
    // Seat 1 may not have sent its roster packet yet.
    if (!host && seat > 1) returningMembers[0] = current.owner;
    returnOpen = false;
    allowReturnUntil = now + returnWindow;
    fullListing.withdraw();
    // A stalled socket can have hundreds of KB of obsolete poses queued.
    closeLinks(false);
    resetGameplay();
    step = Step::Recovering;
    requestAt = now;
    line("peer_disconnected", reason);
    line("status", "recovering");
    recoverRoom(now);
}

void removeGuest(Link& link, Id now, const char* reason) {
    reportLink(link,now,reason);
    const int index = int(&link - links) + 2;
    const bool confirmed = link.ready;
    const bool announced = confirmed && !link.checking;
    const bool kicked = !std::strcmp(reason, "kicked");
    if (kicked) {
        for (auto& id : returningMembers) if (id == link.peer) id = 0;
    } else if (announced && std::strcmp(reason,"invalid_gameplay")) {
        returningMembers[index-1] = link.peer;
        allowReturnUntil = now + returnWindow;
    }
    line("peer_error",reason);
    number("peer_error_seat",index);
    const int code = kicked ? removedByOwner : link.auth.rejected ? wrongPassword : 1000;
    sockets->CloseConnection(link.handle, code, kicked ? "removed by host" : "peer left", link.auth.rejected);
    link = Link{};
    if (confirmed) {
        fullListing.withdraw();
        resetLane(index);
        if (announced) {
            broadcast(std::string("L") + char('0' + index), index);
            emit("clear|" + std::string(roles[index]) + "\n");
        }
        if (!online()) pauseAuthority(Authority::Offline,now);
        else if (!authority.pending() && !ownsRoom()) pauseAuthority(Authority::Grace,now);
        const bool managing = ownsRoom();
        if (managing && !away && !repairListing) rooms->SetLobbyJoinable(lobby,true);
        if (kicked) showRoom(visibleMembers(), true);
        number("verified_peers",peerCount(true));
        if (!peerCount(true)) {
            playing = false;
            line("peer_disconnected",reason);
            number("room_retained",1);
            if (managing && !std::strcmp(reason,"send_failed")) line("authority","restored");
        }
    }
    line("status",playing ? "playing" : "hosting");
}

// Even a full/late-join-disabled lobby must admit a previous player's Steam
// session again. acceptIncoming still enforces the returning ID and room key.
void refreshReturns(Id now) {
    if (!host) return;
    bool missing = false;
    for (auto& id : returningMembers) {
        if (!id || roster.contains(id)) continue;
        if (now >= allowReturnUntil) id = 0;
        else missing = true;
    }
    const bool reopen = missing && roster.count < current.capacity;
    if (reopen == returnOpen || repairListing) return;
    if (rooms->SetLobbyJoinable(lobby,reopen || (!away && peerCount() < current.capacity - 1)))
        returnOpen = reopen;
}

void active(Id now) {
    if (browseRequest) {
        bool failed = false;
        if (utils->IsAPICallCompleted(browseRequest,&failed)) {
            LobbyMatchList_t list{};
            if (!failed && readResult(list,browseRequest)) listReady(list,now);
            else line("browse_status","search_failed");
            browseRequest = 0;
        } else if (now-browseStarted > 12000) {
            browseRequest = 0;
            line("browse_status","search_failed");
        }
    }
    const bool checkRoster = now >= nextMembers;
    if (checkRoster) {
        nextMembers = now + 200;
        Id owner{};
        const bool settled = observeLobby(now,owner);
        if (step != Step::Active) return;
        if (settled && owner != current.owner) return peerLost(now, "lobby_members_changed");
        if (settled) {
            refreshReturns(now);
            showRoom(visibleMembers());
            if (host && repairListing) repairListing = !writeSettings(current, preference(), !away, true, true);
            if (now >= nextNames) {
                nextNames = now + 1000;
                localInfo();
                for (auto& link : links) if (link.ready) {
                    link.events.refreshName(link.peer, friends->GetFriendPersonaName(CSteamID(link.peer)));
                    drainEvents(link);
                }
            }
        }
    }
    if (!authority.pending()) {
        if (host && !playing) publishPing(now);
        acceptIncoming(now);
    }
    pumpRoutes(now,checkRoster && !authority.pending());
    for (auto& link : links) {
        if (!link.handle) continue;
        if (authority.pending() && (!link.ready || link.checking)) continue;
        const char* failure = !roster.contains(link.peer) ? "peer_left" :
            link.handshake.verifiedAt && (!checkRoster || authority.pending()) ? exchange(link,now) : pollLink(link,now);
        if (failure) {
            if (!host) return peerLost(now,failure);
            removeGuest(link,now,failure);
        }
    }
    if (host && nextRound && now >= nextRoundCheck && allInMenu() && stableParty()) {
        nextRoundCheck = now + 200;
        if (!ownsRoom() || !roster.refresh() || !stableParty()) return;
        const auto result = applyEdit(scheduledRoom(), "keep", {});
        if (!std::strcmp(result, "publish_failed")) {
            line("management", result);
            nextRoundCheck = now + 2000;
        }
    }
}
Id nowMs() {
    using namespace std::chrono;
    return duration_cast<milliseconds>(steady_clock::now().time_since_epoch()).count();
}
} // namespace

// The Windows text service may own the candidate even when IMM reports
// an empty composition string. Only inspect the game's current document.
static bool composingText() {
    using Microsoft::WRL::ComPtr;
    const HMODULE tsf = GetModuleHandleW(L"msctf.dll");
    if (!tsf) return false;
    const auto getManager = reinterpret_cast<decltype(&TF_GetThreadMgr)>(
        GetProcAddress(tsf, "TF_GetThreadMgr"));
    ComPtr<ITfThreadMgr> manager;
    ComPtr<ITfDocumentMgr> document;
    ComPtr<ITfContext> context;
    ComPtr<ITfContextComposition> compositions;
    ComPtr<IEnumITfCompositionView> views;
    if (!getManager || FAILED(getManager(&manager)) || !manager ||
        FAILED(manager->GetFocus(&document)) || !document ||
        FAILED(document->GetTop(&context)) || !context ||
        FAILED(context.As(&compositions)) || !compositions ||
        FAILED(compositions->EnumCompositions(&views)) || !views) return false;
    ComPtr<ITfCompositionView> current;
    ULONG count = 0;
    return views->Next(1, &current, &count) == S_OK && count == 1;
}

// Lua passes true. Returning one result preserves it, zero results means false.
extern "C" __declspec(dllexport) int SteamChatForeground(void*) {
    const HWND window = GetForegroundWindow();
    DWORD process{};
    return window && GetWindowThreadProcessId(window, &process) && process == GetCurrentProcessId();
}

extern "C" __declspec(dllexport) int SteamChatKeyDown(void*) {
    return ((GetAsyncKeyState(VK_RETURN) | GetAsyncKeyState(VK_ESCAPE)) & 0x8000) != 0;
}

extern "C" __declspec(dllexport) int SteamChatImeBusy(void*) {
    if (!SteamChatForeground(nullptr)) return 1;
    const HWND focused = GetFocus();
    if (!focused || GetWindowThreadProcessId(focused, nullptr) != GetCurrentThreadId()) return 0;
    if (composingText()) return 1;
    const HIMC context = ImmGetContext(focused);
    if (!context) return 0;
    const LONG length = ImmGetCompositionStringW(context, GCS_COMPSTR, nullptr, 0);
    ImmReleaseContext(focused, context);
    return length > 0 ? 1 : 0;
}

extern "C" __declspec(dllexport) int SteamFlush(void*) {
    if (step != Step::Active) return 0;
    const auto now = nowMs();
    for (auto& link : links) {
        if (!link.ready || (authority.pending() && link.checking)) continue;
        if (const char* failure = flushLink(link,now,sendPacket)) {
            if (!host) {
                peerLost(now, failure);
                break;
            }
            removeGuest(link,now,failure);
        } else reportTraffic(link, now);
    }
    return 0;
}

extern "C" __declspec(dllexport) int SteamCheckTick(void*) {
    if (step == Step::Finished) return 1;
    const Id now = nowMs();
    if (!startAt) {
        startAt = now;
        if (!readRequest()) { finish("request_invalid"); return 1; }
        line("status", "waiting_for_steam");
        return 0;
    }
    if (now < nextPoll) return 0;
    nextPoll = now + (step == Step::Active ? (playing ? 5 : 10) : 120);
    if (selfTest && now - startAt >= kWait) { finish("probe_timeout"); return 1; }
    if (steamDisconnected.exchange(false) &&
        (step == Step::Active || step == Step::Recovering || step == Step::Checking)) {
        pauseAuthority(Authority::Offline,now);
        nextMembers = now + 200;
    }
    if (!abandonedJoins.empty()) drainAbandonedJoins();
    if (recoveryDeadline && now >= recoveryDeadline && authority.state != Authority::Offline && online()) {
        if (links[0].handle) reportLink(links[0],now,"recovery_timeout");
        browseAgain(now,"recovery_timeout");
        return 0;
    }
    switch (step) {
        case Step::Login: initialize(now); break;
        case Step::Creating:
        case Step::Searching:
        case Step::Joining: pollRequest(now); break;
        case Step::Publishing: if (now >= nextSearch) search(now); break;
        case Step::Browsing:
            if (const Id incoming = invitation.exchange(0)) {
                invitedId = incoming;
                if (!rooms->RequestLobbyData(CSteamID(incoming))) { line("selection", "invitation_expired"); break; }
                step = Step::Invited;
                requestAt = now;
                line("status", "fetching_invitation");
                break;
            }
            consoleCommand(now);
            if (step == Step::Browsing && !filtered && !choiceCount && now >= nextSearch) search(now);
            break;
        case Step::Invited: checkInvite(now); break;
        case Step::Checking: {
            Id owner{};
            if (!observeLobby(now,owner)) break;
            if (owner != current.owner) peerLost(now,"lobby_members_changed");
            else connectHost(now);
            break;
        }
        case Step::Active: active(now); break;
        case Step::Recovering: recoverRoom(now); break;
        case Step::Finished: break;
    }
    if (step != Step::Finished) pollFullListing(now);
    return step == Step::Finished ? 1 : 0;
}

// UI and gameplay run on the game thread, and use the same ordered local pipe.
extern "C" __declspec(dllexport) int SteamCommand(void*) {
    const auto packet = bridge::detail::readPacket();
    if (packet.empty()) return 0;
    bool accepted = command(packet.substr(0, packet.size()-1), nowMs());
    SecureZeroMemory(const_cast<char*>(packet.data()), packet.size());
    return accepted ? 1 : 0;
}

extern "C" __declspec(dllexport) int SteamChanges(void*) {
    if (!changed) return 0;
    changed = false;
    return 1;
}

// One cached snapshot per HUD refresh. Use the local pipe only, never a P2P probe.
extern "C" __declspec(dllexport) int SteamRoutes(void*) {
    if (step!=Step::Active && step!=Step::Checking && step!=Step::Recovering) return 0;
    return bridge::detail::writePacket(routeSnapshot(nowMs())) ? 1 : 0;
}

extern "C" __declspec(dllexport) int SteamNetStats(void*) {
    if (step != Step::Active || !playing) return 0;
    const Id now = nowMs();
    std::string snapshot;
    for (int i = 0; i < (host ? slots - 1 : 1); ++i) {
        const auto& link = links[i];
        if (!link.ready) continue;
        const auto& health = link.health;
        const bool fresh = health.lastPacket && now - health.lastPacket <= 3000 && now < health.nextSample + 1000;
        char row[64];
        int ping = health.ping, loss = health.lossBasisPoints;
        if (link.via) {
            auto q = link.samples.read(now);
            ping = q.ping;
            loss = q.sent ? 10000*(q.sent-q.received)/q.sent : -1;
        }
        std::snprintf(row,sizeof(row),"%d %d %d %d\n",host ? i+2 : 1, fresh ? ping : -1,
            fresh ? loss : -1, int(fresh && (link.via || health.estimated)));
        snapshot += row;
    }
    return !snapshot.empty() && bridge::detail::writePacket(snapshot) ? 1 : 0;
}

extern "C" __declspec(dllexport) int SteamRoomEvent(void*) {
    if (events.empty() || !bridge::detail::writePacket(events.front())) return 0;
    events.pop_front();
    return 1;
}
