local scripts = assert(scriptRoot)
local map = "/Game/Levels/01_INDUSTRIAL/01_03/01_03_world"
local otherMap = "/Game/Levels/01_INDUSTRIAL/01_04/01_04_World"
local address = 0

local function object(name, fields)
    address = address + 1
    local id = address
    local value = fields or {}
    function value:IsValid() return not self.invalid end
    function value:GetAddress() return id end
    function value:GetFName() return {ToString = function() return name end} end
    return value
end

local function makeClient(role, position, diagnostic)
    local file, tick, localTime = {}, nil, 0
    local client = { searches = 0, logs = {}, row = "01_03", expert = false, map = map, playing = true, grounded = true, verticalSpeed = 0 }
    local instance = object("GameManager")
    function instance:GetIsHardMode() return client.expert end
    local sequence = object("LevelSequenceManager")
    function sequence:GetOuter() return instance end
    function sequence:GetCurrentLevel() return {ToString = function() return client.row end} end
    local mode = object("GameMode")
    function mode:GetClass() return object("BP_GhostrunnerGameMode_C") end
    local mesh = object("Mesh")
    function mesh:GetFullName() return "Mesh Mock" end
    local world, level, avatar
    local function spawnAvatar()
        avatar = object("Avatar", {SkeletalMeshComponent = {SetSkeletalMesh = function() end}})
        function avatar:SetActorHiddenInGame(value) self.hidden = value end
        function avatar:SetActorEnableCollision() end
        function avatar:K2_SetActorLocationAndRotation() end
        return avatar
    end
    local pawnClass = object("BP_PlayerCharacter_C")
    local function makePawn(x)
        local player = object("Player", {CharacterMovement = { IsMovingOnGround = function() return client.grounded end }})
        function player:GetWorld() return world end
        function player:GetClass() return pawnClass end
        function player:K2_GetActorLocation() return {X = x, Y = 0, Z = 88} end
        function player:K2_GetActorRotation() return {Yaw = 0} end
        function player:GetVelocity() return {X = 0, Y = 0, Z = client.verticalSpeed} end
        return player
    end
    local player = makePawn(position)
    local controller = object("PlayerControllerOML", {Pawn = player})
    function controller:GetControlRotation() return {Pitch = 0, Yaw = 0} end
    local viewport = object("GameViewportClient")
    local owner = object("LocalPlayer", {PlayerController = controller, ViewportClient = viewport})
    local controllerClass = object("controller_class")
    function controller:IsA(class) return class == controllerClass end
    controller.Player = owner
    function client:changeController(invalidate)
        controller.invalid = invalidate
        controller = object("PlayerControllerOML", {Pawn = player, Player = owner,
            GetControlRotation = controller.GetControlRotation, IsA = controller.IsA})
        owner.PlayerController = controller
    end
    function client:replaceLocalPlayer(x, viewportState)
        -- Keep the old owner, controller and pawn valid across the switch.
        if viewportState == "missing" then
            owner.ViewportClient = nil
        elseif viewportState == "invalid" then
            viewport.invalid = true
            viewport = object("GameViewportClient")
        end
        owner = object("LocalPlayer", {ViewportClient = viewport})
        player = makePawn(x)
        self:changeController(false)
    end
    function client:otherController(present)
        owner.PlayerController = present and object('other',{IsA = function() return false end}) or controller
    end
    function client:setPawn(present) controller.Pawn = present and player or nil end
    function client:hasOwner(present) controller.Player = present and owner or nil end
    function client:setPlaying(present) self.playing = present; controller.Pawn = present and player or nil end
    local gameplay = object("GameplayStatics")
    function gameplay:GetPlayerController(context, index)
        assert(context == viewport and context:IsValid() and index == 0, "expected the active viewport and primary player")
        return owner.PlayerController
    end
    function gameplay:GetRealTimeSeconds() return localTime end
    function gameplay:GetGameMode() return mode end
    function gameplay:GetGameInstance() return instance end
    local boss = object("Boss")
    local function enemy(name)
        local actor = object(name, { bIsAlive = true })
        function actor:GetOuter() return level end
        function actor:HasAnyFlags() return true end
        function actor:IsA() return false end
        function actor:KillEnemy() self.bIsAlive = false end
        return actor
    end
    function client:enter(package, row, expert)
        if not world or package ~= self.map then
            world = object("World", { SpawnActor = spawnAvatar })
            function world:GetFullName() return "World " .. package .. ".Map" end
            level = object("PersistentLevel")
            function level:GetFullName() return "Level " .. package .. ".Map:PersistentLevel" end
            world.PersistentLevel = level
            avatar = nil
        end
        self.map, self.row, self.expert = package, row, expert
        self.guards = {}
        self:addGuards(6)
    end

    function client:addGuards(count)
        for index = #self.guards + 1, count do self.guards[index] = enemy("Guard" .. index) end
    end

    function client:die(value) player.bIsPlayerDead = value end
    client:enter(map, "01_03", false)

    local env = setmetatable({}, {__index = _G})
    env.Key = {V = 86}
    env.RegisterKeyBind = function() end
    env.os = {clock = function() return localTime end, remove = function() end, getenv = function(name)
        if name == "GHOSTRUNNER_COOP_TRIAL" and diagnostic then return "1" end
        if name == "GHOSTRUNNER_COOP_DIR" then return "session" end
        if name == "GHOSTRUNNER_COOP_SCRIPTS" then return scripts end
        if name == "GHOSTRUNNER_COOP_RUN_ID" then return role end
    end}
    env.io = {open = function(path, modeString)
        if modeString == "rb" and not file[path] then return nil end
        return {
            read = function() return file[path] end,
            write = function(_, first, last) file[path] = first .. last end,
            close = function() end
        }
    end}
    env.dofile = function(path)
        if path:match("animation%.lua$") then
            return function() return function(pose) client.display = pose end end
        end
        if path:match("native%-sword%.lua$") then return function() end end
        return assert(loadfile(path, "t", env))()
    end
    env.loadfile = function(path)
        assert(path:match("animation%.lua$"))
        return function() return env.dofile(path) end
    end
    env.FindFirstOf = function(class)
        assert(class == 'PlayerControllerOML')
        client.searches = client.searches + 1
        return client.playing and controller
    end
    env.FindAllOf = function(class)
        if class == "LevelSequenceManager" then return {sequence} end
        if class == "EnemyBaseCharacter" then return client.guards end
        return {}
    end
    env.StaticFindObject = function(path)
        if path:match("Ghostrunner%.PlayerControllerOML$") then return controllerClass end
        if path:match("GameplayStatics$") then return gameplay end
        if path:match("BossBaseCharacter$") then return boss end
        return mesh
    end
    env.LoopAsync = function(_, fn) tick = fn end
    env.ExecuteInGameThread = function(fn) fn() end
    env.print = function(message)
        if message:match("Timing calls") then table.insert(client.logs, message) end
        assert(not message:match(":%d+:"), message)
    end
    assert(loadfile(scripts .. "main.lua", "t", env))()

    function client:advance(remotePacket, dt)
        file["session/remote.txt"] = remotePacket
        localTime = localTime + (dt or 0.06)
        tick()
        return file["session/local.txt"]
    end
    function client:visible() return avatar and not avatar.hidden end
    return client
end

local steady = makeClient("steady",0,true)
local function many(n, client)
    local packet
    for _=1,n do packet = (client or steady):advance(nil,1/60) end
    return packet
end
assert(many(1))
local before = steady.searches
assert(many(3600))
print((baseline and 'baseline' or 'candidate') .. ' controller lookups, 60s after acquisition',steady.searches-before)
if not baseline then
    assert(steady.searches == before)
    assert(#steady.logs>=11)
    assert(steady.logs[1]:match("findPC=1/"), "initial acquisition missing")
    local line = steady.logs[#steady.logs]
    print(line)
    assert(line:match('findPC=0/0/0') and line:match('scope=[1-9]') and line:match('scan=[1-9]') and not line:match('trace='))
    steady:changeController(false)
    many(17)
    assert(steady.searches==before,'new controller should come directly from local player')
    steady:changeController(true)
    many(1)
    assert(steady.searches==before+1,'invalid controller not immediately reacquired')
    steady:otherController(true)
    many(18)
    assert(steady.searches==before+2,'not a gameplay controller, expected lookup')
    steady:otherController(false)
    steady:setPawn(false)
    assert(many(1):match('^X '),'no X when pawn missing')
    steady:setPawn(true)
    assert(many(2):match('^P '),'no recovery after pawn change')
    steady:hasOwner(false)
    before=steady.searches
    many(60)
    assert(steady.searches>before and steady.searches<=before+5,'owner fallback polling frequency')
    steady:hasOwner(true)
    steady:setPlaying(false)
    before=steady.searches
    assert(many(180):match('^X '))
    assert(steady.searches - before<=13,'menu search not throttled')
    steady:setPlaying(true)
    assert(many(18):match('^P '),'no recovery after menu')
    for _, state in ipairs({"active", "missing", "invalid"}) do
        local switching = makeClient("swap", 111)
        assert(many(3, switching):match("^P %d+ %S+ 111%.000 "))
        local initialSearches = switching.searches
        switching:replaceLocalPlayer(999, state)
        assert(many(18, switching):match("^P %d+ %S+ 999%.000 "), "stale pawn after LocalPlayer replacement, viewport " .. state)
        local expected = state == "active" and 0 or 1
        assert(switching.searches == initialSearches + expected, "unexpected controller searches, viewport " .. state)
    end
    local plain = makeClient('plain',0)
    many(450, plain)
    assert(#plain.logs==0,'diagnostic messages emitted without opt-in')
end
local host, peer = makeClient("host", 0), makeClient("peer", 400)
local fromHost, fromPeer
local function frames()
    for _ = 1, 8 do
        fromHost, fromPeer = host:advance(fromPeer), peer:advance(fromHost)
        assert(fromHost and fromPeer)
    end
end
local function apart()
    assert(not host:visible() and not peer:visible(), "different scopes must hide both avatars")
    assert(fromHost:match(" %- [a-f0-9]+ %-%s*$") and fromPeer:match(" %- [a-f0-9]+ %-%s*$"), "different scopes must suppress kills")
end

local function hasKill(packet, package, index)
    return packet:find(package .. ":Guard" .. index, 1, true) ~= nil
end

peer:enter(map, "01_03", true)
frames()
apart()
host.guards[1].bIsAlive = false
peer.guards[2].bIsAlive = false
frames()
apart()
assert(peer.guards[1].bIsAlive and host.guards[2].bIsAlive, "expert and classic must stay isolated")

peer:enter(map, "01_03_bis", false)
frames()
apart()
assert(peer.guards[1].bIsAlive, "a different row can reuse the same world without receiving its kills")
peer:enter(otherMap, "01_04", false)
frames()
apart()
assert(peer.guards[1].bIsAlive, "an identically named actor from a different package must stay alive")

peer:enter(map, "01_03", false)
frames()
assert(host:visible() and peer:visible(), "matching visits should allow peer rendering")
assert(hasKill(fromHost, map, 1) and not peer.guards[1].bIsAlive, "the resident's earlier solo kill must catch the arrival up")
assert(not hasKill(fromPeer, map, 2) and host.guards[2].bIsAlive, "the arrival's expert kill must stay in expert")
assert(peer.guards[2].bIsAlive, "expert history must not replay in classic")

host.guards[3].bIsAlive = false
peer.guards[4].bIsAlive = false
frames()
assert(hasKill(fromHost, map, 3) and not peer.guards[3].bIsAlive, "new host kill must reach the peer")
assert(hasKill(fromPeer, map, 4) and not host.guards[4].bIsAlive, "new peer kill must reach the host")
assert(not hasKill(fromPeer, map, 1) and not hasKill(fromHost, map, 4), "received kills must not echo back")

host:enter(otherMap, "01_04", false)
frames()
apart()
peer.guards[5].bIsAlive = false
host.guards[6].bIsAlive = false
frames()
apart()
assert(host.guards[5].bIsAlive and peer.guards[6].bIsAlive, "solo kills must not affect the other location")

host:enter(map, "01_03", false)
frames()
assert(host:visible() and peer:visible())
assert(hasKill(fromPeer, map, 5) and not host.guards[5].bIsAlive, "the join client can be the resident on the next visit")
assert(not hasKill(fromHost, otherMap, 6) and host.guards[6].bIsAlive and peer.guards[6].bIsAlive,
    "the moving player's other-map kill must stay in its own map")

host:enter(map, "01_03_bis", false)
frames()
apart()
peer:enter(otherMap, "01_04", false)
frames()
apart()
peer.guards[2].bIsAlive = false
frames()
apart()
host:enter(otherMap, "01_04", false)
frames()
assert(hasKill(fromPeer, otherMap, 2) and not host.guards[2].bIsAlive, "the resident's other-map history must catch up the arrival")
assert(not host.guards[6].bIsAlive, "the arrival retains the same map's own solo history from an earlier visit")
assert(not hasKill(fromHost, otherMap, 6) and peer.guards[6].bIsAlive,
    "the arrival must not send its own past solo history to the resident")

host.guards[4].bIsAlive = false
frames()
assert(hasKill(fromHost, otherMap, 4) and not peer.guards[4].bIsAlive, "a new arrival kill still syncs after catch-up")
host:enter(map, "01_03_bis", false)
peer:enter(map, "01_03_bis", true)
frames()
apart()
host:enter(otherMap, "01_04", false)
peer:enter(otherMap, "01_04", false)
frames()
assert(host:visible() and peer:visible(), "near-simultaneous arrivals still connect normally")
assert(not hasKill(fromHost, otherMap, 6) and peer.guards[6].bIsAlive,
    "without an established resident, neither player should publish its solo history")

host, peer = makeClient("large_host", 0), makeClient("large_peer", 400)
fromHost, fromPeer = nil, nil
host:addGuards(258)
peer:enter(otherMap, "01_04", false)
frames()
for _, guard in ipairs(host.guards) do guard.bIsAlive = false end
frames()
apart()
peer:enter(map, "01_03", false)
peer:addGuards(258)
-- Replay is throttled to one native kill per combat tick in both versions.
for _ = 1, 40 do frames() end
for index, guard in ipairs(peer.guards) do
    assert(not guard.bIsAlive, "paginated resident history should deliver Guard" .. index)
end
host.grounded, host.verticalSpeed = false, 600
frames()
assert(peer.display.action == "jump", "the upward launch must reach the matching peer")
host.verticalSpeed = -400
frames()
assert(peer.display.action == "jump", "the jump persists down to the landing")
host.grounded, host.verticalSpeed = true, 0
frames()
assert(peer.display.action == "none" and peer.display.grounded, "landing resets the action")
host:die(true)
frames()
assert(peer.display.action == "death", "a death updates only the corresponding player's model")
assert(host.display.action ~= "death", "the remote player's pose stays alive")
host:die(false)
frames()
assert(peer.display.action == "none", "respawn clears the previous death pose")
print("Scope regression passed for one-way catch-up, both arrival roles, live kills, exact scope isolation, history, jump and death.")


