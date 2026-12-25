-- Ghostrunner Multiplayer
-- Use the production gameplay loop with two mock players and immutable room options.
host, peer = makeClient("lobby_host", 0), makeClient("lobby_peer", 400)
fromHost, fromPeer = nil, nil
local function room(mode, number, share, swap)
    host:changeRoom(swap and "join" or "host", mode, number, share)
    peer:changeRoom(swap and "host" or "join", mode, number, share)
    fromHost, fromPeer = nil, nil
end
local function enterBoth(package, row, expert)
    host:enter(package, row, expert)
    peer:enter(package, row, expert)
    frames()
end
local function blocked()
    assert(not host:visible() and not peer:visible())
    assert(fromHost:match("^X ") and fromPeer:match("^X "), "wrong room must suppress gameplay")
end
-- Loading and resuming can both occur between two host location polls.
do
    local gameplay, instance, sequence, mode = object(), object(), object(), object()
    local row = "01_01"
    function gameplay:GetGameInstance() return instance end
    function gameplay:GetGameMode() return mode end
    function instance:GetIsHardMode() return false end
    function mode:GetClass() return object("BP_GhostrunnerGameMode_C") end
    function sequence:GetOuter() return instance end
    function sequence:GetCurrentLevel() return object(row):GetFName() end
    local searches = 0
    local env = setmetatable({FindAllOf = function(class)
        assert(class == "LevelSequenceManager")
        searches = searches + 1
        return {sequence}
    end}, {__index = _G})
    local waiting = {connected=false, seat="host", mode="classic", level=3}
    local reports = {}
    local transport = {location=function(kind, number) table.insert(reports, kind .. "/" .. number) end}
    local scope = assert(loadfile(scriptRoot .. "scope.lua", "bt", env))()("map_check", waiting, transport)
    local world = object()
    local start = "/Game/Levels/01_INDUSTRIAL/01_01/01_01_World"
    local vr = "/Game/Maps/ragis_lvl_vr9_2J"
    transport.loading = true
    scope.update(world, start, gameplay, 1, false)
    assert(#reports == 0, "location sent during loading")
    transport.loading, transport.generation = false, 1
    scope.update(world, start, gameplay, 2, false)
    assert(#reports == 1 and reports[1] == "classic/3")
    row, world, transport.generation = "01_01_VR1", object(), 2
    scope.update(world, vr, gameplay, 3, false)
    scope.update(world, vr, gameplay, 4, false)
    assert(#reports == 2 and reports[2] == "classic/3", "same chapter transition failed to reopen joining")
    transport.generation = 3
    scope.update(world, vr, gameplay, 5, false)
    scope.update(world, vr, gameplay, 6, false)
    assert(#reports == 3 and reports[3] == "classic/3", "same map reload should refresh once")
    waiting.connected, transport.loading, row = true, true, "01_02"
    scope.update(world, start, gameplay, 7, false)
    assert(#reports == 3, "full listing changed during loading")
    transport.loading, transport.generation = false, 4
    scope.update(world, start, gameplay, 8, false)
    scope.update(world, start, gameplay, 9, false)
    assert(#reports == 4 and reports[4] == "classic/4", "full listing did not update after loading")
    assert(searches == 1, "repeated global scan on travel within one game instance")
    local old = instance
    function sequence:GetOuter() return old end
    instance = object()
    function instance:GetIsHardMode() return false end
    transport.generation = 5
    for i = 0, 10 do
        assert(not scope.update(world, start, gameplay, 10 + i/60, false), "stale sequence matched")
    end
    assert(searches == 2, "missing manager caused per-frame global scans")
    sequence = object()
    function sequence:GetOuter() return instance end
    function sequence:GetCurrentLevel() return object("01_01"):GetFName() end
    assert(scope.update(world, start, gameplay, 10.3, false) and searches == 3)
end
host.ping()
many(20, host)
assert(host.searches == 0 and host.scans == 0 and host.published == 0)
host:changeRoom("host", "classic", 5, true)
host.room.connected = false
many(90, host)
assert(#host.locations == 1 and host.locations[1] == "classic/5")
assert(host.searches == 1, "waiting room should reuse its controller")
host:enter(otherMap, "01_04", true)
many(60, host)
assert(#host.locations == 2 and host.locations[2] == "expert/6")
assert(#host.notices == 1 and host.notices[1]:find("经典") and host.notices[1]:find("5"), "waiting host needs a warning")
host:enter(otherMap, "unknown_row", false)
many(60, host)
assert(#host.locations == 3 and host.locations[3] == "any/0")
host:enter(map, "01_03", false)
assert(host.published == 0 and host.scans == 0)
host.notices = {}
room("classic", 6, true)
host:setPlaying(false)
host:advance(nil)
assert(host.room.hint:find("经典") and host.room.hint:find("6"))
host:setPlaying(true)
many(18, host)
frames()
blocked()
assert(#host.notices == 1 and host.notices[1]:find("6") and host.scans == 0)
frames()
assert(#host.notices == 1, "repeat warning")
host:enter(otherMap, "01_04", false)
frames()
host:enter(map, "01_03", false)
frames()
blocked() -- arriving alone must not unlock progression
assert(not host.room.matched and not peer.room.matched)
enterBoth(otherMap, "01_04", true)
blocked()
enterBoth(otherMap, "01_04", false)
assert(host:visible() and peer:visible() and host.badge == "session/Hud/host" and peer.badge == "session/Hud/join")
assert(not fromHost:match(" 1:"), "offline ping leaked")
enterBoth(map, "01_03", false)
assert(host:visible() and peer:visible(), "same-mode progression should work after both players meet")
enterBoth(map, "01_03", true)
blocked()
enterBoth(map, "01_03", false)
host.ping()
host.guards[1].bIsAlive = false
frames()
assert(not peer.guards[1].bIsAlive and hasKill(fromHost, map, 1) and fromHost:match(" 1:"))
local oldScope = fromHost:match("Scoped/([^/]+)")
local attempts = host.published
host:changeRoom()
peer:changeRoom()
host:advance(nil)
peer:advance(nil)
assert(not host:visible() and not peer:visible() and not host.badge and not peer.badge)
assert(not host.display and host.published == attempts, "disconnected gameplay persisted")
room("any", 0, true, true)
enterBoth(map, "01_03", false)
assert(host:visible() and peer:visible() and host.badge == "session/Hud/join" and peer.badge == "session/Hud/host")
assert(fromHost:match("Scoped/([^/]+)") ~= oldScope and fromHost:match(" %-%s*$"))
assert(host.guards[1].bIsAlive and peer.guards[1].bIsAlive, "a previous room's kills replayed")
local scans = host.scans
room("expert", 0, false)
enterBoth(map, "01_03", true)
host.guards[2].bIsAlive = false
peer.guards[3].bIsAlive = false
frames()
assert(host:visible() and peer:visible() and host.scans == scans)
assert(peer.guards[2].bIsAlive and host.guards[3].bIsAlive and not hasKill(fromHost, map, 2))
local forged = fromPeer:gsub(" %- e58a", " " .. map .. ":Guard4 e58a")
assert(hasKill(forged, map, 4))
host:advance(forged)
assert(host.guards[4].bIsAlive, "disabled inbound kills must be ignored")
local tutorial = "/Game/Levels/Tutorial/L_Tutorial_Persistant"
room("classic", 2, true)
enterBoth(tutorial, "Tutorial", false)
blocked()
enterBoth(tutorial, "tutorial_BIS", false)
assert(host:visible() and peer:visible())
room("classic", 3, true)
enterBoth("/Game/Levels/Cyberspace/Furrashu_Tutorial/furasshu_tutorial", "01_01_VR2", false)
assert(host:visible() and peer:visible())
room("killrun", 4, false)
enterBoth(map, "01_03", false)
blocked()
host.race, peer.race = true, true
enterBoth("/Game/Levels/KILLRUN/KILLRUN_01/Killrun_01_World", "Killrun_01", false)
blocked()
enterBoth("/Game/Levels/KILLRUN/KILLRUN_04/KILLRUN_04_WORLD", "Killrun_02", false)
blocked()
enterBoth("/Game/Levels/KILLRUN/KILLRUN_02/KILLRUN_02_WORLD", "Killrun_04", false)
assert(host:visible() and peer:visible())
enterBoth("/Game/Levels/KILLRUN/KILLRUN_05/Killrun_05_World", "Killrun_05", false)
assert(host:visible() and peer:visible())
print("Round 7 sessions PASS: offline, map reload, room changes, seat and HUD, campaign/route gating, progress, warning, kill opt-out")

local function placeGuards(client, package, names)
    local level = object("Level")
    function level:GetFullName()
        return "Level " .. package .. "." .. package:match("[^/]+$") .. ":PersistentLevel"
    end
    local stream = object("Stream", {LoadedLevel = level})
    function stream:GetOuter() return client.player:GetWorld() end
    client.streams = client.streams or {}
    client.streams[package] = stream
    for i, name in pairs(names) do
        local guard = client.guards[i]
        function guard:GetOuter() return level end
        guard.GetFName = object(name).GetFName
    end
end

-- Awakening and A Look Inside share the tutorial map and its designer sublevel.
do
    local designer = "/Game/Levels/Tutorial/Sub_Levels/L_Tutorial_Designer"
    local target, neighbor = "BP_EnemyShooterPistol19_30", "BP_EnemyShooterPistol2_5"
    local targetKey, neighborKey = designer .. ":" .. target, designer .. ":" .. neighbor
    local function encounter(row, chapter)
        room("classic", chapter, true)
        for _, client in ipairs({host, peer}) do
            client:load(tutorial, row, false)
            placeGuards(client, designer, {target, neighbor})
        end
        frames()
        assert(host:visible() and peer:visible())
    end
    host, peer = makeClient("lobby_host", 0), makeClient("lobby_peer", 400)
    encounter("Tutorial", 1)
    host.guards[1].bIsAlive, host.guards[2].bIsAlive = false, false
    frames()
    assert(not fromHost:find(targetKey, 1, true), "Awakening route guard was shared")
    assert(peer.guards[1].bIsAlive and not peer.guards[2].bIsAlive, "wrong guard killed on peer")

    -- An older peer can still include the guard alongside regular kills.
    local legacy, count = host:advance(fromPeer):gsub(neighborKey, targetKey .. "," .. neighborKey)
    assert(count == 1)
    fromPeer = peer:advance(legacy)
    host.guards[1].bIsAlive = true
    frames()
    assert(host.guards[1].bIsAlive and peer.guards[1].bIsAlive, "old packet or checkpoint replay killed route guard")
    -- Let the peer resume as the longer-running player, so it sends its stored history back.
    fromHost, fromPeer = many(90, host), many(130, peer)
    frames()
    assert(fromPeer:find(neighborKey, 1, true) and not fromPeer:find(targetKey, 1, true),
        "reconnect should send only the ordinary guard")
    assert(host.guards[1].bIsAlive and peer.guards[1].bIsAlive)
    encounter("Tutorial_BIS", 2)
    peer.guards[1].bIsAlive = false
    frames()
    assert(not host.guards[1].bIsAlive, "Awakening exception leaked into the second chapter")
end
print("Round 7 Awakening PASS: local route guard, shared neighbor, legacy packet, checkpoint, reconnect and second chapter")

-- Place each route drone first and one shared enemy last as a control.
local function checkRouteDrones(targets, neighbor)
    local control = #targets + 1
    local delayed = peer.guards
    peer.guards = {}
    frames()
    assert(host:visible() and peer:visible())
    for i = 1, control do host.guards[i].bIsAlive = false end
    fromHost = host:advance(fromPeer)
    assert(fromHost:find(" " .. neighbor .. " ", 1, true), "expected only " .. neighbor .. " on the wire")

    -- A previous build can report all drones before either sublevel finishes loading.
    local oldKills = table.concat(targets, ",") .. "," .. neighbor
    local legacy = fromHost:gsub(neighbor, oldKills)
    fromPeer = peer:advance(legacy)
    peer.guards = delayed
    for i = 1, #targets do host.guards[i].bIsAlive = true end
    frames()
    frames()
    assert(not peer.guards[control].bIsAlive, "late arrival missed the shared enemy")
    fromHost, fromPeer = many(90, host), many(130, peer)
    frames()
    assert(fromPeer:find(" " .. neighbor .. " ", 1, true), "reconnect included a route drone")
    for i = 1, #targets do
        assert(host.guards[i].bIsAlive and peer.guards[i].bIsAlive, "route drone replayed: " .. targets[i])
        peer.guards[i].bIsAlive = false
    end
    frames()
    for i = 1, #targets do assert(host.guards[i].bIsAlive, "guest kill removed a host route drone") end

    peer:die(true)
    frames()
    for i = 1, control do peer.guards[i].bIsAlive = true end
    peer:die(false)
    frames()
    for i = 1, #targets do assert(peer.guards[i].bIsAlive, "checkpoint replayed " .. targets[i]) end
    assert(not peer.guards[control].bIsAlive, "checkpoint lost the shared kill")
end

-- The two expert chapters load all four drones in the same designer sublevel.
do
    local designer = "/Game/Levels/Tutorial/Sub_Levels/L_Tutorial_Designer"
    local function checkChapter(row, number, names, neighbor)
        host, peer = makeClient("lobby_host", 0), makeClient("lobby_peer", 400)
        room("expert", number, true)
        local targets = {}
        for i, name in ipairs(names) do targets[i] = designer .. ":" .. name end
        names[#names + 1] = neighbor
        for _, client in ipairs({host, peer}) do
            client:load(tutorial, row, true)
            placeGuards(client, designer, names)
        end
        checkRouteDrones(targets, designer .. ":" .. neighbor)
    end
    checkChapter("Tutorial", 1, {"BP_EnemyDrone_2"}, "BP_EnemyDrone6_0")
    checkChapter("tutorial_BIS", 2, {"BP_EnemyDrone6_0", "BP_EnemyDrone7_2"}, "BP_EnemyDrone_2")
end
print("Round 8 expert tutorial PASS: separate route drones in the same world")

do
    local city = "/Game/Levels/02_CYBERCITY/02_01/"
    local first, third = city .. "Sub/02_01_SUB1", city .. "Sub/02_01_SUB3"
    local neighbor = third .. ":BP_EnemyDrone13_4"
    host, peer = makeClient("lobby_host", 0), makeClient("lobby_peer", 400)
    room("classic", 9, true)
    for _, client in ipairs({host, peer}) do
        client:load(city .. "02_01_world", "02_01", false)
        placeGuards(client, first, {"BP_EnemyDrone8"})
        placeGuards(client, third, {[2] = "BP_EnemyDrone10", [3] = "BP_EnemyDrone11", [4] = "BP_EnemyDrone13_4"})
    end
    checkRouteDrones({first .. ":BP_EnemyDrone8", third .. ":BP_EnemyDrone10", third .. ":BP_EnemyDrone11"}, neighbor)
end
print("Round 7 Dharma City PASS: both seats, three route drones, ordinary drone, late loading, legacy packet and reconnect")

do
    local echoes = "/Game/Levels/02_CYBERCITY/02_02/"
    local first = echoes .. "SUB/02_02_SUB1"
    local third, sixth = echoes .. "SUB/02_02_SUB3", echoes .. "SUB/02_02_SUB6"
    host, peer = makeClient("lobby_host", 0), makeClient("lobby_peer", 400)
    room("classic", 10, true)
    for _, client in ipairs({host, peer}) do
        client:load(echoes .. "02_02_world", "02_02", false)
        placeGuards(client, first, {[6] = "BP_EnemyDrone4"})
        placeGuards(client, third, {"BP_EnemyDrone2", "BP_EnemyDrone_2"})
        placeGuards(client, sixth, {[3] = "BP_EnemyDrone7", [4] = "BP_EnemyDrone8", [5] = "BP_EnemyDrone9"})
    end
    checkRouteDrones({
        third .. ":BP_EnemyDrone2", third .. ":BP_EnemyDrone_2",
        sixth .. ":BP_EnemyDrone7", sixth .. ":BP_EnemyDrone8", sixth .. ":BP_EnemyDrone9",
    }, first .. ":BP_EnemyDrone4")
end
print("Round 7 Echoes PASS: both seats, five route drones, ordinary drone, late loading, legacy packet and reconnect")

do
    local faster = "/Game/Levels/02_CYBERCITY/02_03/"
    local first, second = faster .. "SUB/02_03_SUB1", faster .. "SUB/02_03_SUB2"
    host, peer = makeClient("lobby_host", 0), makeClient("lobby_peer", 400)
    room("classic", 11, true)
    for _, client in ipairs({host, peer}) do
        client:load(faster .. "02_03_World", "02_03", false)
        placeGuards(client, first, {"BP_EnemyDrone_2", "BP_EnemyDrone2", "BP_EnemyDrone3"})
        placeGuards(client, second, {[4] = "BP_EnemyDrone4_2"})
    end
    checkRouteDrones({first .. ":BP_EnemyDrone_2", first .. ":BP_EnemyDrone2", first .. ":BP_EnemyDrone3"},
        second .. ":BP_EnemyDrone4_2")
end
print("Round 7 Faster PASS: three local drones, shared drone, late loading, legacy packet, reconnect and checkpoint")

do
    local zone = "/Game/Levels/03_HIGHTECH/03_01/"
    local seventh = zone .. "SUB/03_01_SUB7"
    host, peer = makeClient("lobby_host", 0), makeClient("lobby_peer", 400)
    room("classic", 13, true)
    for _, client in ipairs({host, peer}) do
        client:load(zone .. "03_01_World", "03_01", false)
        placeGuards(client, seventh, {"BP_EnemyDrone2", "BP_EnemyDrone_2", "BP_EnemyShooterPistol7"})
    end
    checkRouteDrones({seventh .. ":BP_EnemyDrone2", seventh .. ":BP_EnemyDrone_2"}, seventh .. ":BP_EnemyShooterPistol7")
end
print("Round 7 Forbidden Zone PASS: two local drones, shared guard, late loading, legacy packet, reconnect and checkpoint")

do
    local things = "/Game/Levels/03_HIGHTECH/03_03/"
    local second, ninth = things .. "SUB/03_03_SUB2", things .. "SUB/03_03_SUB9"
    host, peer = makeClient("lobby_host", 0), makeClient("lobby_peer", 400)
    room("classic", 15, true)
    for _, client in ipairs({host, peer}) do
        client:load(things .. "03_03_World", "03_03", false)
        placeGuards(client, second, {"BP_EnemyDrone7_2", "BP_EnemyDrone8"})
        placeGuards(client, ninth, {[3] = "BP_EnemyDrone3"})
    end
    checkRouteDrones({second .. ":BP_EnemyDrone7_2", second .. ":BP_EnemyDrone8"}, ninth .. ":BP_EnemyDrone3")
end
print("Round 7 Things You Wouldn't Believe PASS: two local drones, shared drone, late loading, legacy packet, reconnect and checkpoint")

-- Keep one game in its current world while the other starts a fresh process.
for _, promoted in ipairs({false, true}) do
    host, peer = makeClient("lobby_host", 0), makeClient("lobby_peer", 400)
    room("classic", 5, true, promoted)
    enterBoth(map, "01_03", false)
    assert(host.room.matched and peer.room.matched)
    enterBoth(otherMap, "01_04", false)
    host.ping()
    host.guards[1].bIsAlive = false
    frames()
    assert(host:visible() and not peer.guards[1].bIsAlive)
    local owner, visitor = promoted and peer or host, promoted and host or peer
    assert(#owner.locations == 2 and owner.locations[1] == "classic/5" and owner.locations[2] == "classic/6")
    assert(#visitor.locations == 0, "only the host reports the full room map")
    local beforeDrop = #host.locations
    local visit, published = fromHost:match("Scoped/([^/]+)"), host.published
    host:changeRoom("host", "classic", 0, true)
    host.room.connected = false
    many(40, host)
    assert(not host:visible() and not host.badge and host.published == published)
    assert(#host.locations == beforeDrop + 1 and host.locations[#host.locations] == "classic/6" and #host.notices == 0)

    peer = makeClient("lobby_peer", 400)
    peer:enter(otherMap, "01_04", false)
    room("classic", 6, true)
    frames()
    assert(host:visible() and peer:visible() and host.badge == "session/Hud/host" and peer.badge == "session/Hud/join")
    assert(fromHost:match("Scoped/([^/]+)") ~= visit and fromHost:match(" %-%s*$") and not fromHost:match(" 1:"))
    assert(not host.guards[1].bIsAlive and peer.guards[1].bIsAlive, "rejoin replayed an earlier kill")
    host.guards[2].bIsAlive = false
    peer.guards[3].bIsAlive = false
    frames()
    assert(not peer.guards[2].bIsAlive and not host.guards[3].bIsAlive, "rejoin lost new kills")
end
print("Round 7 rejoin PASS: retained host, promoted guest, current map, fresh peer, HUD and new kills")

-- Each world reload creates new actors. Only a room-wide menu reset ends the
-- shared campaign, even with the same row, address and persistent actor names.
local function loadSix(client, expert)
    client:load(otherMap, "01_04", expert)
    client:addGuards(22)
end
local function startSix(expert)
    host, peer = makeClient("lobby_host", 0), makeClient("lobby_peer", 400)
    room(expert and "expert" or "classic", 6, true)
    loadSix(host, expert)
    loadSix(peer, expert)
    frames()
    for i = 1, 11 do
        host.guards[i].bIsAlive = false
        peer.guards[i + 11].bIsAlive = false
    end
    for _ = 1, 4 do frames() end
    for i = 1, 22 do
        assert(not host.guards[i].bIsAlive and not peer.guards[i].bIsAlive, "initial sync lost a kill")
    end
end
local function cleanSix(label)
    for _ = 1, 6 do
        frames()
        for i = 1, 22 do
            assert(host.guards[i].bIsAlive and peer.guards[i].bIsAlive, label .. ": replayed Guard" .. i)
        end
        assert(not fromHost:find(":Guard") and not fromPeer:find(":Guard"), label .. ": stale wire kills")
    end
    assert(host:visible() and peer:visible(), label .. ": failed to reunite")
    host.guards[1].bIsAlive, peer.guards[21].bIsAlive = false, false
    frames()
    assert(not peer.guards[1].bIsAlive and not host.guards[21].bIsAlive, label .. ": no new kills")
end
local function resetAtMenu()
    host:menu()
    peer:menu()
    -- The lobby tests exercise the host decision and delivery of this event.
    for _, client in ipairs({host, peer}) do
        client.room.killRound = (client.room.killRound or 0) + 1
    end
end
local function restoredSix(label)
    for _ = 1, 10 do frames() end
    assert(host:visible() and peer:visible(), label .. ": missing partner")
    for i = 1, 22 do
        assert(not host.guards[i].bIsAlive and not peer.guards[i].bIsAlive, label .. ": missed Guard" .. i)
    end
end
for _, expert in ipairs({false, true}) do
    startSix(expert)
    local restarting, staying = peer, host
    if expert then restarting, staying = host, peer end
    if expert then fromPeer = many(270, peer) end
    loadSix(restarting, expert)
    restoredSix("pause restart")
    restarting:addGuards(24)
    staying:addGuards(24)
    frames()
    frames()
    assert(host.guards[23].bIsAlive and peer.guards[24].bIsAlive)
    host.guards[23].bIsAlive, peer.guards[24].bIsAlive = false, false
    for _ = 1, 4 do frames() end
    assert(not peer.guards[23].bIsAlive and not host.guards[24].bIsAlive, "restart lost new kills")
    restarting:menu()
    frames()
    loadSix(restarting, expert)
    restoredSix("one player went to the menu")
    loadSix(host, expert)
    loadSix(peer, expert)
    restoredSix("both restarted directly")
end
-- Both players saw a local kill, but their last packets were lost during travel.
startSix(false)
host:addGuards(24)
peer:addGuards(24)
frames()
frames()
host.guards[23].bIsAlive, peer.guards[24].bIsAlive = false, false
for _ = 1, 6 do host:advance(fromPeer) peer:advance(fromHost) end
assert(host.guards[24].bIsAlive and peer.guards[23].bIsAlive)
for _, client in ipairs({host,peer}) do
    loadSix(client, false)
    client:addGuards(24)
end
restoredSix("reload with pending kills")
assert(not host.guards[24].bIsAlive and not peer.guards[23].bIsAlive, "missing last kills on simultaneous reload")

room("classic", 6, false)
loadSix(host, false)
loadSix(peer, false)
frames()
host.guards[5].bIsAlive = false
frames()
loadSix(peer, false)
frames()
host.guards[6].bIsAlive = false
frames()
assert(peer.guards[5].bIsAlive and peer.guards[6].bIsAlive, "restart enabled sharing")
startSix(false)
for _, client in ipairs({host, peer}) do client:load("/Game/Maps/Force_Push_Tutorial", "01_04_VR2", false) end
frames()
loadSix(host, false)
fromHost = many(270, host)
loadSix(peer, false)
restoredSix("summary restart after VR2")

local oldPeer = fromPeer
host:enter(otherMap, "MainMenu", false)
local leaving = host:advance(fromPeer)
assert(leaving:match("^X ") and #host.notices == 0, "returning to menu advertised a bogus chapter")
resetAtMenu()
frames()
loadSix(peer, false)
fromPeer = many(270, peer)
loadSix(host, false)
cleanSix("menu reselect")
fromHost = host:advance(oldPeer)
frames()
assert(host.guards[2].bIsAlive and host.guards[22].bIsAlive, "late previous-round packet")

startSix(true)
resetAtMenu()
loadSix(host, true)
frames()
loadSix(host, true)
frames()
loadSix(peer, true)
cleanSix("staggered expert menu reselect")
host:die(true)
frames()
host.guards[1].bIsAlive, host.guards[21].bIsAlive = true, true
host:die(false)
frames()
assert(not host.guards[1].bIsAlive and not host.guards[21].bIsAlive, "checkpoint lost kills")
host:setPawn(false)
frames()
host:setPawn(true)
frames()
fromHost, fromPeer = many(90, host), many(90, peer)
host.guards[1].bIsAlive, peer.guards[21].bIsAlive = true, true
frames()
assert(not host.guards[1].bIsAlive and not peer.guards[21].bIsAlive, "temporary loss cleared this round")
peer.guards[2].bIsAlive = false
frames()
assert(not host.guards[2].bIsAlive, "new kills after recovery")
-- The first player can make new progress before the other one finishes loading.
resetAtMenu()
loadSix(peer, true)
frames()
peer.guards[4].bIsAlive = false
frames()
assert(host.guards[4].bIsAlive, "the new round sent progress back to the old round")
loadSix(host, true)
frames()
assert(not host.guards[4].bIsAlive and host.guards[1].bIsAlive and peer.guards[1].bIsAlive,
    "a late arrival must receive only the resident's current-round progress")

-- Entering or leaving a lesson normally keeps the chapter pairing. Even when
-- both clients skip the menu tick, selecting the same saved segment starts clean.
room("classic", 5, true)
local function loadBoth(package, row)
    host:load(package, row, false)
    peer:load(package, row, false)
    frames()
    assert(host:visible() and peer:visible())
end
loadBoth(map, "01_03")
local function roundOf(line) return line:match("Scoped/([^/]+)_%d+/") end
local first = assert(roundOf(fromHost))
loadBoth("/Game/Maps/damian_vr4", "01_03_VR1")
assert(roundOf(fromHost) == first, "lesson started another round")
loadBoth(map, "01_03_bis")
assert(roundOf(fromHost) == first, "BIS lost the chapter round")
host.guards[2].bIsAlive = false
frames()
assert(not peer.guards[2].bIsAlive, "BIS failed to sync")
resetAtMenu()
loadBoth(map, "01_03_bis")
assert(roundOf(fromHost) ~= first and host.guards[2].bIsAlive and peer.guards[2].bIsAlive,
    "missed menu tick leaked the previous BIS kills")
-- A previous proposal can still be in flight when one player retries immediately.
for _, exchanges in ipairs({2, 3}) do
    startSix(false)
    resetAtMenu()
    loadSix(host, false)
    loadSix(peer, false)
    for _ = 1, exchanges do fromHost, fromPeer = host:advance(fromPeer), peer:advance(fromHost) end
    assert(not host.badge and not peer.badge)
    loadSix(host, false)
    cleanSix("second restart after " .. exchanges .. " exchanges")
end
startSix(false)
resetAtMenu()
loadSix(host, false)
loadSix(peer, false)
fromHost = host:advance(nil)
fromPeer = peer:advance(fromHost)
fromHost = host:advance(fromPeer)
assert(not host.badge and not peer.badge)
loadSix(host, false)
cleanSix("second restart with asymmetric handshake")

-- The first visible frame should already have a functioning two-way kill channel.
for _, delay in ipairs({0, 3, 12}) do
    host, peer = makeClient("lobby_host", 0), makeClient("lobby_peer", 400)
    room("classic", 6, true)
    loadSix(host, false)
    loadSix(peer, false)
    local toHost, toPeer, started = {}, {}, false
    for i = 1, 180 do
        local input = i - delay - 1
        toPeer[i] = host:advance(toHost[input], 1/60)
        toHost[i] = peer:advance(toPeer[input], 1/60)
        if not started and host:visible() and peer:visible() then
            host.guards[1].bIsAlive, peer.guards[2].bIsAlive = false, false
            started = true
        end
    end
    assert(started and not host.guards[2].bIsAlive and not peer.guards[1].bIsAlive,
        "first visible kills lost with delay " .. delay)
end
print("Round 8 rounds PASS: 22 kills, host/guest restart, partial menu, both restart, summary, all menu, expert, delayed packet, checkpoint, VR, BIS and loss")

-- Players on either side of a cyberspace detour occupy the same physical map.
-- Keep the native row on the wire and the per-segment combat streams separate.
do
    host, peer = makeClient("lobby_host", 0), makeClient("lobby_peer", 400)
    for _, rows in ipairs({{"01_01","01_01_bis"}, {"01_03","01_03_bis"},
                          {"02_03_boss","02_03_bis"}, {"03_02","03_02_bis"}}) do
        room("classic", 0, true)
        host:load(map, rows[1], false)
        peer:load(map, rows[2], false)
        frames()
        assert(host:visible() and peer:visible() and host.badge and peer.badge, "hidden return " .. rows[2])
        assert(fromHost:find("/"..rows[1].."/") and fromPeer:find("/"..rows[2].."/"))
        host.guards[1].bIsAlive = false
        frames()
        assert(peer.guards[1].bIsAlive, "cross-segment kill")
    end
    for _,rows in ipairs({{"01_01_vr1","01_01_bis"}, {"01_01","01_01_vr1"},
                          {"02_03","02_03_bis"}, {"tutorial","tutorial_bis"},
                          {"01_03","01_01_bis"}, {"01_01","01_01_bis",true}}) do
        room("any", 0, true)
        host:load(map, rows[1], rows[3] or false)
        peer:load(map, rows[2], rows[3] or false)
        frames()
        assert(not host:visible() and not peer:visible(), "leaked return " .. rows[1])
    end
    host:load(map, "01_01", false)
    peer:load(otherMap, "01_01_bis", false)
    frames()
    assert(not host:visible() and not peer:visible())
    print("PASS classic return avatars and HUD, isolated worlds, VR, modes and combat")
end
