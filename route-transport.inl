// Ghostrunner Multiplayer
// An auxiliary socket is either a temporary end-to-end test or one leg of
// a teammate forwarder. Once authorized, a live tunnel uses the same Link
// state machine as a normal room connection, including room authentication.
struct Auxiliary {
    HSteamNetConnection handle{}, onward{};
    Id peer{}, started{}, lastActivity{};
    Tunnel tunnel;
    RouteInfo route, onwardRoute;
    bool opened{}, connected{};
    int candidate{};
    struct PendingFrame {
        std::string bytes;
        Id since{};
    } pending[2];
    void close(const char* reason) {
        if (handle) sockets->CloseConnection(handle,1000,reason,false);
        if (onward) sockets->CloseConnection(onward,1000,reason,false);
        *this = Auxiliary{};
    }
};
Auxiliary inbound[8], tests[slots+1];
RouteTicket tickets[slots+1]; // guest uses index 1, host uses assigned seat
RouteSamples alternate[slots+1];
constexpr int directFailureLimit = 3;
struct Routing {
    Id rosterIds[slots+1]{}, testUntil{};
    int preferred{}, lastVia{}, failures{};
    bool forceSdr{};
    Id cooldown[slots+1]{};
    bool capable[slots+1]{}, failedTest[slots+1]{};
} routing;

void clearRoutes(bool release) {
    for (auto& a : inbound) a.close("route ended");
    for (auto& test : tests) test.close("test ended");
    routing.testUntil = 0;
    if (!release) return;
    auto port = routeListener.exchange(0);
    if (port) sockets->CloseListenSocket(port);
    for (auto& ticket : tickets) ticket.reset();
    for (auto& samples : alternate) samples = {};
    routing = {};
}

bool supportsRoutes(Id peer) {
    if (!routeListener.load() || !peer || !roster.contains(peer)) return false;
    const auto flag = rooms->GetLobbyMemberData(lobby,CSteamID(peer),routeKey);
    return flag && !std::strcmp(flag,"1");
}

void logPathChange(RouteInfo& route, const SteamNetConnectionInfo_t& info, int index, int via, const char* leg) {
    if (!route.update(info)) return;
    char pop[5]{}, record[144];
    if (route.pop) GetSteamNetworkingLocationPOPStringFromID(route.pop,pop);
    std::snprintf(record,sizeof(record),"seat=%d via=%d leg=%s path=%s pop=%s",index,via,leg,
        route.known && std::strcmp(route.kind,"steam") ? route.kind : "unknown",route.pop ? pop : "unconfirmed");
    line("route_change",record);
}

// The bundled SDK predates the name k_ESteamNetworkingConfig_P2P_Transport_ICE_Enable.
constexpr auto iceEnable = static_cast<ESteamNetworkingConfigValue>(104);

bool iceDisabled(HSteamNetConnection handle) {
    ESteamNetworkingConfigDataType type{};
    int32_t value = -1;
    size_t size = sizeof(value);
    const auto result = network->GetConfigValue(iceEnable,k_ESteamNetworkingConfig_Connection,
        handle,&type,&value,&size);
    return result == k_ESteamNetworkingGetConfigValue_OK && type == k_ESteamNetworkingConfig_Int32 &&
        size == sizeof(value) && value == 0;
}

HSteamNetConnection dial(Id id, int port, bool forceSdr = false) {
    SteamNetworkingIdentity identity{};
    identity.SetSteamID64(id);
    if (!forceSdr) return sockets->ConnectP2P(identity,port,0,nullptr);
    SteamNetworkingConfigValue_t option{};
    option.m_eValue = iceEnable;
    option.m_eDataType = k_ESteamNetworkingConfig_Int32;
    option.m_val.m_int32 = 0;
    return sockets->ConnectP2P(identity,port,1,&option);
}

void rememberPeer(int index, Id id) {
    if (routing.rosterIds[index] == id) return;
    tests[index].close("member changed");
    alternate[index] = {};
    if (routing.preferred == index) routing.preferred = 0;
    routing.rosterIds[index] = id;
    routing.capable[index] = supportsRoutes(id);
    routing.cooldown[index] = 0;
    routing.failedTest[index] = false;
}

bool provision(Link& link, int index) {
    auto& ticket = tickets[index];
    if (ticket.key && ticket.guest == link.peer && ticket.visit == link.memberToken) return true;
    if (link.via) return false;
    RoomSecret secret;
    if (BCryptGenRandom(nullptr,secret.bytes,sizeof(secret.bytes),BCRYPT_USE_SYSTEM_PREFERRED_RNG)<0 ||
        !ticket.install(link.peer,link.memberToken,secret.view())) return false;
    return true;
}

bool usableMember(Id peer) {
    if (!peer || peer==localId || !roster.contains(peer)) return false;
    Id token = memberVisit(peer);
    return token && !removed(token);
}

bool suitable(int index) {
    const auto peer = routing.rosterIds[index];
    return index > 1 && index != seat && peer != current.owner && usableMember(peer) &&
        supportsRoutes(peer) && tickets[1].key && tickets[1].guest == localId && tickets[1].visit == visit;
}

const char* routeStatus(const RouteSamples::Summary& stats, Id now, bool testing) {
    if (stats.received && now-stats.last <= (testing ? 3000u : 15000u)) {
        if (stats.received >= 3 && stats.received*2 >= stats.sent) return "ok";
        return stats.sent >= 4 ? "busy" : "testing";
    }
    return testing ? "testing" : "offline";
}

int chooseHelper(Id now) {
    if (routing.forceSdr) return 0;
    if (routing.preferred > 1) {
        if (suitable(routing.preferred)) return routing.preferred;
        routing.preferred = 0;
    }
    if (routing.failures < directFailureLimit) return 0;
    routing.preferred = 0;
    int best = 0, cost = INT_MAX;
    for (int i=2; i<=slots; ++i) {
        if (!suitable(i) || now < routing.cooldown[i]) continue;
        const auto q = alternate[i].read(now);
        const std::string_view status = routeStatus(q,now,now < routing.testUntil);
        // Prefer live measurements, then untested candidates, then failed paths as a last resort.
        int score = 4000;
        if (routing.failedTest[i] || status == "busy" || (q.sent >= 4 && !q.received)) score = 8000;
        else if (status == "ok") score = q.ping + q.jitter + 1000*(q.sent-q.received)/q.sent;
        if (score < cost) { cost = score; best = i; }
    }
    return best;
}

void failedRoute(Id now) {
    if (routing.lastVia) {
        routing.cooldown[routing.lastVia] = now + 30000;
        // Keep the direct failures until verified, so a failed helper cannot restart the cycle.
        routing.preferred = routing.lastVia = 0;
    } else if (!routing.forceSdr && routing.failures < directFailureLimit) {
        ++routing.failures;
        number("route_failures",routing.failures);
        // Allow the next dial and verification even after three slow retries.
        // Only the three counted failures can extend this window.
        recoveryDeadline = std::max(recoveryDeadline,now + 20000);
    }
}

bool startTunnel(Tunnel& tunnel, Id helper) {
    auto& ticket = tickets[1];
    if (!ticket.key || ticket.guest != localId || ticket.visit != visit || ticket.generation == UINT32_MAX) return false;
    tunnel = Tunnel{&ticket,helper,++ticket.generation};
    return true;
}

std::string probePacket(char kind, Id stamp) {
    std::string data(1,kind);
    data.append(reinterpret_cast<const char*>(&stamp),sizeof(stamp));
    return data;
}

bool readProbe(RouteSamples& samples, std::string_view packet, Id now) {
    if (packet.size() != 1+sizeof(Id) || packet.front() != 'q') return false;
    Id stamp{};
    std::memcpy(&stamp,packet.data()+1,sizeof(stamp));
    samples.reply(stamp,now);
    return true;
}

bool sendProtected(HSteamNetConnection handle, Tunnel& tunnel, std::string_view payload, bool reliable) {
    std::string data;
    if (!tunnel.seal(host,reliable,payload,data)) return false;
    auto result = sendWire(handle,data,reliable);
    return result==k_EResultOK || (!reliable && (result==k_EResultIgnored || result==k_EResultLimitExceeded));
}

int activePath() { return host || !playing ? 0 : (links[0].via ? links[0].via : 1); }

std::string routeSnapshot(Id now) {
    const bool testing = now < routing.testUntil;
    const char* phase = testing ? "testing" : host ? "host" : playing ? "stable" :
        links[0].checking ? "checking" : "recovering";
    std::string out = routing.preferred ? std::to_string(routing.preferred) : "auto";
    if (routing.forceSdr) out = "sdr";
    const auto path = activePath();
    out += "|" + std::to_string(path) + "|" + phase + "|";
    for (int i=1; i<=slots; ++i) {
        if (i == seat || (host && i == 1)) continue;
        auto& link = links[host ? i-2 : 0];
        const bool active = host ? link.ready : i == path;
        if (host && !active) continue;
        if (!host && i > 1 && !active && !routing.rosterIds[i]) continue;
        const auto& samples = active ? link.samples : alternate[i];
        const auto q = samples.read(now);
        const char* kind = active ? (link.via ? "via" : link.route.kind) : i == 1 ? tests[i].route.kind : "via";
        if (active && link.forcedSdr && !routing.forceSdr && !link.route.pop) kind = "unconfirmed";
        const char* status = routeStatus(q,now,testing || (active && link.routes && !q.sent));
        if (!active && (routing.failedTest[i] || (i>1 && (!routing.capable[i] || !tickets[1].key)))) status = "offline";
        char row[100];
        std::snprintf(row,sizeof(row),"%d,%s,%d,%d,%d,%d,%s;",i,kind,q.ping,q.jitter,q.received,q.sent,status);
        out += row;
    }
    return out + "\n";
}

void peerLost(Id now, const char* reason);
bool routeCommand(std::string_view text, Id now) {
    if (!host && (text == "auto" || text == "sdr")) {
        const bool force = text == "sdr";
        const bool inRoom = step == Step::Active && seat && (playing || links[0].checking);
        if (force && !inRoom && !recoveryDeadline) return false;
        routing.preferred = 0;
        line("route_preference",force ? "sdr" : "auto");
        routing.forceSdr = force;
        routing.failures = 0;
        // The active link may have been forced by automatic recovery.
        if (links[0].handle && links[0].forcedSdr != force) peerLost(now,"route_switch");
        return true;
    }
    if (!playing || !seat || step != Step::Active) return false;
    if (text == "test") {
        if (now < routing.testUntil) return false;
        routing.testUntil = now+9000;
        for (auto& link : links) if (!link.checking) link.samples = {};
        for (int i=1; !host && i<=slots; ++i) {
            alternate[i] = {};
            routing.failedTest[i] = false;
            if (i == activePath() || i == seat || !tickets[1].key) continue;
            if (i > 1 && !suitable(i)) continue;
            const auto peer = i == 1 ? current.owner : routing.rosterIds[i];
            auto& test = tests[i];
            test.close("retest");
            if (!startTunnel(test.tunnel,i == 1 ? 0 : peer)) continue;
            test.peer = peer;
            test.candidate = i;
            test.started = now;
            test.handle = dial(peer,routePort);
            if (!test.handle) number("probe_dial_failed",i);
        }
        line("route_test","started");
        return true;
    }
    if (host || text.size()!=1 || text.front()<'1' || text.front()>'4') return false;
    const int id = text.front()-'0';
    if (id == seat || (id > 1 && !suitable(id))) return false;
    if (id != activePath()) {
        const auto q = alternate[id].read(now);
        if (routing.failedTest[id] || std::strcmp(routeStatus(q,now,now < routing.testUntil),"ok")) return false;
    }
    const bool redial = links[0].forcedSdr || id != activePath();
    routing.forceSdr = false;
    routing.preferred = id;
    number("route_preference",id);
    if (redial && links[0].handle) peerLost(now,"route_switch");
    return true;
}

int directHelper(Id peer) {
    for (int i=2; i<=slots; ++i) {
        const auto& link = links[i-2];
        if (link.peer == peer && link.ready && !link.checking && !link.via && link.routes &&
            link.memberToken == memberVisit(peer)) return i;
    }
    return 0;
}

bool retireStale(Id peer, Id token, Id now) {
    for (auto& old : links) {
        if (!old.handle || old.peer != peer) continue;
        SteamNetConnectionInfo_t info{};
        const bool ended = !sockets->GetConnectionInfo(old.handle,&info) ||
            info.m_eState == k_ESteamNetworkingConnectionState_ClosedByPeer ||
            info.m_eState == k_ESteamNetworkingConnectionState_ProblemDetectedLocally;
        const auto& health = old.health;
        const auto progress = std::max({old.since,health.graceStart,health.lastAck});
        const bool stalled = !old.ready ? now-old.since >= 6000 :
            health.enabled && location!="loading|0" && !old.events.peerLoading() &&
            now-progress >= 4500 && health.lastPoll && now-health.lastPoll < 2000;
        if (!ended && !stalled && old.memberToken == token) return false;
        removeGuest(old,now,"stale_replaced");
    }
    return true;
}

bool acceptAuxiliary(HSteamNetConnection handle, Id peer, Id now) {
    if (!supportsRoutes(peer) || peer == current.owner ||
        (!host && (!playing || links[0].via || !links[0].routes))) return false;
    int count = 0;
    Auxiliary* empty = nullptr;
    for (auto& a : inbound) {
        if (a.peer == peer) ++count;
        if (!a.handle) empty = &a;
    }
    if (!empty || count >= slots || sockets->AcceptConnection(handle) != k_EResultOK) return false;
    *empty = Auxiliary{handle,0,peer,now,now};
    if (!host) {
        empty->onward = dial(current.owner,routePort);
        if (!empty->onward) {
            empty->close("owner unavailable");
            line("route_forward","dial_failed");
        } else line("route_forward","started");
    }
    return true;
}

bool readPayload(Link& link, SteamNetworkingMessage_t* m, bool reliable, std::string& plain, std::string_view& data) {
    if (m->m_cbSize <= 0 || m->m_cbSize > 65536) return false;
    data = {static_cast<const char*>(m->m_pData),size_t(m->m_cbSize)};
    if (!link.via) return true;
    if (!link.tunnel.open(host,reliable,data,plain)) return false;
    data = plain;
    return true;
}

bool openRoute(Auxiliary& a, std::string_view wire, Id now) {
    if (wire.size() <= routeOverhead || !ownsRoom()) return false;
    RouteHeader h{};
    std::memcpy(&h,wire.data(),sizeof(h));
    const int helper = h.helper ? directHelper(h.helper) : 0;
    if (h.helper ? !helper || h.helper != a.peer || h.guest == h.helper : h.guest != a.peer) return false;
    if (!usableMember(h.guest)) return false;
    for (int i=2; i<=slots; ++i) {
        auto& ticket = tickets[i];
        if (!ticket.key || ticket.guest != h.guest || ticket.visit != memberVisit(h.guest)) continue;
        a.tunnel = Tunnel{&ticket,h.helper,h.generation};
        std::string operation;
        if (!a.tunnel.open(true,true,wire,operation) || (operation!="J" && operation!="T") ||
            !ticket.accept(h.generation,operation=="J")) return false;
        a.opened = true;
        a.candidate = i;
        if (operation=="T") return true;
        if (!helper || repairListing || !retireStale(h.guest,ticket.visit,now) ||
            returningMembers[i-1]!=h.guest || availableSeat(h.guest)!=&links[i-2]) return false;
        auto& link = links[i-2];
        link = Link{a.handle,h.guest,now};
        link.memberToken = ticket.visit;
        link.via = helper;
        link.tunnel = a.tunnel;
        link.routes = true;
        a = Auxiliary{}; // transfer ownership, including queued handshake records
        number("route_join_via",helper);
        return true;
    }
    return false;
}

bool auxiliaryPacket(Auxiliary& a, bool onward, bool reliable, std::string_view data, Id now) {
    if (data.size() <= routeOverhead || data.size() > 65536) return false;
    if (a.onward) {
        RouteHeader h{};
        std::memcpy(&h,data.data(),sizeof(h));
        if (h.guest!=a.peer || h.helper!=localId || h.channel!=uint32(onward)*2+uint32(reliable)) return false;
        // A helper can only copy between the requesting member and our owner.
        auto result = sendWire(onward ? a.handle : a.onward,data,reliable);
        if (reliable && result==k_EResultLimitExceeded) {
            a.pending[onward] = {std::string(data),now};
            return true;
        }
        return result==k_EResultOK || (!reliable && (result==k_EResultIgnored || result==k_EResultLimitExceeded));
    }
    if (!a.opened) return !reliable || openRoute(a,data,now);
    std::string plain;
    if (reliable || !a.tunnel.open(host,false,data,plain)) return false;
    if (plain.empty()) return true;
    if (!host) return readProbe(alternate[a.candidate],plain,now);
    if (plain.size()!=1+sizeof(Id) || plain.front()!='Q') return false;
    plain.front()='q';
    return sendProtected(a.handle,a.tunnel,plain,false);
}

bool pumpLeg(Auxiliary& a, bool onward, Id now) {
    const auto handle = onward ? a.onward : a.handle;
    auto& blocked = a.pending[onward];
    if (!blocked.bytes.empty()) {
        auto result = sendWire(onward ? a.handle : a.onward,blocked.bytes,true);
        if (result==k_EResultLimitExceeded && now-blocked.since<5000) return true;
        if (result!=k_EResultOK) {
            number("route_send_failed",result);
            return false;
        }
        blocked.bytes.clear();
    }
    // Never consume a later frame while its predecessor is backpressured.
    for (int i=0; i<64 && blocked.bytes.empty(); ++i) {
        SteamNetworkingMessage_t* m = nullptr;
        const int count = sockets->ReceiveMessagesOnConnection(handle,&m,1);
        if (count<=0) return count==0;
        const bool reliable = (m->m_nFlags & k_nSteamNetworkingSend_Reliable)!=0;
        const bool ok = m->m_cbSize>0 && auxiliaryPacket(a,onward,reliable,
            {static_cast<const char*>(m->m_pData),size_t(m->m_cbSize)},now);
        m->Release();
        if (!ok || !a.handle) return ok;
        a.lastActivity = now;
    }
    return true;
}

bool routeSocket(HSteamNetConnection h, Id peer, RouteInfo& route, int index, const char* leg, bool& ready) {
    SteamNetConnectionInfo_t info{};
    if (!sockets->GetConnectionInfo(h,&info) || info.m_eState == k_ESteamNetworkingConnectionState_ClosedByPeer ||
        info.m_eState == k_ESteamNetworkingConnectionState_ProblemDetectedLocally) {
        number("route_end_reason",info.m_eEndReason);
        return false;
    }
    if (info.m_eState!=k_ESteamNetworkingConnectionState_Connected) ready = false;
    else {
        if (info.m_identityRemote.GetSteamID64()!=peer) return false;
        logPathChange(route,info,index,0,leg);
    }
    return true;
}

const char* pumpAuxiliary(Auxiliary& a, bool test, bool checkRoster, Id now) {
    if (checkRoster) {
        if (!usableMember(a.peer)) return "member_left";
        if (a.onward && (!playing || links[0].via || !usableMember(current.owner))) return "helper_offline";
        if (host && a.opened && (!usableMember(a.tunnel.ticket->guest) ||
            (a.tunnel.helper && !directHelper(a.peer)))) return "ticket_expired";
    }
    if (now-a.started > 12000 && !a.onward) return "test_timeout";
    if (a.onward && now-a.lastActivity > 35000) return "relay_idle";
    if (!a.connected || checkRoster) {
        bool ready = true;
        if (!routeSocket(a.handle,a.peer,a.route,a.candidate,test?"test":"incoming",ready) ||
            (a.onward && !routeSocket(a.onward,current.owner,a.onwardRoute,1,"forward",ready))) return "leg_closed";
        if (!ready) return now-a.started > 8000 ? "leg_timeout" : nullptr;
        a.connected = true;
    }
    if (test) {
        if (!a.opened && !sendProtected(a.handle,a.tunnel,"T",true)) return "probe_open_failed";
        a.opened = true;
        auto& samples = alternate[a.candidate];
        if (now>=samples.next) {
            samples.sent(now,true);
            sendProtected(a.handle,a.tunnel,probePacket('Q',now),false);
        }
    }
    if (!pumpLeg(a,false,now) || (a.onward && !pumpLeg(a,true,now))) return "invalid_or_failed_forward";
    return nullptr;
}

void pumpRoutes(Id now, bool checkRoster) {
    if (checkRoster && !host) {
        for (int i=2; i<=slots; ++i) if (routing.rosterIds[i])
            routing.capable[i] = suitable(i);
    }
    for (auto& a : inbound) if (a.handle) {
        if (auto failure = pumpAuxiliary(a,false,checkRoster,now)) {
            line("route_close",failure);
            a.close(failure);
        }
    }
    if (!routing.testUntil) return;
    if (now >= routing.testUntil) {
        for (int i=1; !host && i<=slots; ++i) {
            if (i==seat || i==activePath()) continue;
            const auto stats = alternate[i].read(now);
            if (!stats.received || now-stats.last>3000) routing.failedTest[i] = true;
        }
        routing.testUntil = 0;
        auto result = routeSnapshot(now);
        result.pop_back();
        line("route_test_result",result.c_str());
        for (auto& test : tests) test.close("test finished");
        return;
    }
    for (auto& a : tests) if (a.handle) {
        if (auto failure = pumpAuxiliary(a,true,checkRoster,now)) {
            routing.failedTest[a.candidate] = true;
            line("probe_close",failure);
            a.close(failure);
        }
    }
}
