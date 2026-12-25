-- Ghostrunner Multiplayer
-- Run from pair7 with Lua 5.4. Exercise the public interface and native callback
-- arguments, including streams with the same names from an abandoned world.
local create = dofile("Steam-P2P-Round7/Scripts/mechanisms.lua")
local simulation, player
local nextAddress = 0
local function object(properties)
    nextAddress = nextAddress + 1
    local obj = properties or {}
    obj.address = nextAddress
    function obj:IsValid() return not self.removed end
    function obj:GetAddress() return self.address end
    function obj:GetOuter() return self.outer end
    function obj:GetFName() return {ToString=function() return self.name end} end
    function obj:GetClass() return self.class end
    function obj:HasAnyFlags(flags) return self.placed and flags == 0x80000 end
    return obj
end

function FindAllOf() error("global scan") end
function FName(value) return value end
function StaticFindObject(path)
    local box = path:match(":PersistentLevel%.(TriggerBox%d+)$")
    if box then
        local prefix = player.world.PersistentLevel:GetFullName():sub(7)
        assert(path == prefix .. "." .. box)
        simulation.lookups = simulation.lookups + 1
        return player.boxes[box]
    end
    if path == "/Game/Blueprints/Triggers/Collectibles/BP_CollectibleUpdater.BP_CollectibleUpdater_C" then
        simulation.lookups = simulation.lookups + 1
        return object({name="BP_CollectibleUpdater_C"})
    end
    local panel = path:match("^/Game/Blueprints/Destructibles/([%w_]+)%.%1_C$")
    if panel then
        assert(panel == "BP_DestructiveTest" or panel == "BP_ColorSwitchDestructive")
        simulation.lookups = simulation.lookups + 1
        simulation.panelLookup = true
        return object({name=panel .. "_C"})
    end
    local class = assert(path:match("^/Game/Blueprints/LD_Blueprints/([%w_]+)%.%1_C$"), path)
    assert(class:match("^AccessPoint") or class == "Cyberspace_pickup", path)
    simulation.lookups = simulation.lookups + 1
    return object({name=class .. "_C"})
end

local gameplay = {}
function gameplay:GetAllActorsOfClass(world, class, out)
    assert(world == player.world)
    simulation.scans = simulation.scans + 1
    for _, instance in ipairs(player.classes[class.name] or {}) do
        out[#out + 1] = {get=function() return instance end}
    end
end
function gameplay:GetStreamingLevel(world, package)
    for _, stream in ipairs(player.classes.LevelStreaming or {}) do
        if stream.package == package and stream.outer == world then return stream end
    end
end

local function level(package)
    local path = package .. "." .. package:match("[^/]+$") .. ":PersistentLevel"
    return object({GetFullName=function() return "Level " .. path end})
end

local function start(row, map)
    simulation = {
        map=map, scope="/bp_ghostrunnergamemode_c_classic/" .. row .. map,
        now=0, players={}, outgoing={}, sent={}, scans=0, lookups=0,
        rules={consoles=true, pickups=true},
    }
end

local function join(seat)
    local member = {
        seat=seat, visit="p" .. seat, classes={}, actors={}, logs={}, ballLogs={}, presses={},
        world=object({PersistentLevel=level(simulation.map)}),
        pawn=object({CapsuleComponent=object()}), online=true, doors=0,
    }
    member.room = setmetatable({connected=true, pickupHistory={}}, {
        __index=function(_, key) return simulation.rules[key] end
    })
    local function send(payload)
        assert(#payload <= 900 and not payload:find("[\r\n]"))
        if member.blocked then return false end
        local message = {sender=seat, payload=payload}
        table.insert(simulation.outgoing, message)
        table.insert(simulation.sent, message)
        return true
    end
    local function log(line)
        local entries = line:find("[GhostrunnerCoop] Balls", 1, true) and member.ballLogs or member.logs
        table.insert(entries, line)
    end
    local root = "Steam-P2P-Round7/Scripts/"
    local boards = simulation.syncVR and dofile(root .. "vr_sync.lua")(root, send, log)
    if simulation.progress then
        local roles = {"host","join","3","4"}
        member.room.seat = roles[seat]
        member.room.progress = dofile(root .. "vr_progress.lua")(member.room, nil, send, log, roles, dofile(root .. "vr_bricks.lua"))
    end
    member.sync = create(send, log, boards)
    simulation.players[seat] = member
    return member
end

local function register(member, class, instance)
    local entries = member.classes[class] or {}
    member.classes[class] = entries
    table.insert(entries, instance)
end

local function actor(member, class, name, package)
    local instance = object({
        class=object({name=class .. "_C"}), name=name, outer=member.world.PersistentLevel,
        placed=true, uses=0,
    })
    if package then
        instance.outer = level(package)
        instance.stream = object({outer=member.world, package=package, LoadedLevel=instance.outer})
        register(member, "LevelStreaming", instance.stream)
    end
    register(member, class .. "_C", instance)
    table.insert(member.actors, instance)
    return instance
end

local function tick(count)
    for _ = 1, count do
        simulation.now = simulation.now + 0.1
        for _, member in pairs(simulation.players) do
            if member.online then
                player = member
                local visit, peers = {}, {}
                for id, other in pairs(simulation.players) do
                    if member ~= other and other.online then
                        visit[id] = member.visit .. "_to_" .. id
                        if (member.scope or simulation.scope) == (other.scope or simulation.scope) and not member.unpaired then
                            peers[id] = other.visit .. "_to_" .. member.seat
                        end
                    end
                end
                for _, instance in ipairs(member.actors) do
                    if instance.finish and instance.finish <= simulation.now then
                        instance.finish = nil
                        instance:finishAction()
                    end
                end
                if simulation.progress then
                    local seats, count = {}, 0
                    for _, other in pairs(simulation.players) do
                        if other.online then
                            local mode, number = "classic", simulation.level or 3
                            if other.scope == "loading" then mode, number = "loading", 0
                            elseif other.scope == "menu" then mode, number = "menu", 0
                            elseif other.scope == "01_02" then number = 4
                            elseif other.scope == "expert" then mode = "expert" end
                            seats[other.room.seat] = {identity=other, id=tostring(other.seat), mode=mode, level=number}
                            count = count + 1
                        end
                    end
                    for _, record in pairs(member.room.progress) do
                        record.update(member.room, seats, simulation.count or count, simulation.now)
                    end
                    member.seats = seats
                end
                member.sync.update(member.world, simulation.map, gameplay, simulation.now, member.dead,
                    member.scope or simulation.scope, member.seat, visit, peers, member.pawn, member.room)
            end
        end
        for _, message in ipairs(simulation.outgoing) do
            for id, member in pairs(simulation.players) do
                if member.online and id ~= message.sender then
                    local key = message.payload:match("^T1 [1-4] (%w+) ")
                    local record = simulation.progress and member.room.progress[key]
                    if record then
                        local role = simulation.players[message.sender].room.seat
                        record.receive(member.room, member.seats, role, message.payload)
                    else
                        member.sync.receive(message.sender, message.payload, member.seat, member.room)
                        if simulation.duplicate then
                            member.sync.receive(message.sender, message.payload, member.seat, member.room)
                        end
                    end
                end
            end
        end
        simulation.outgoing = {}
    end
end

local overlap = "BndEvt__Box_K2Node_ComponentBoundEvent_0_ComponentBeginOverlapSignature__DelegateSignature"
local function ball(member, suffix)
    local pickup = actor(member, "Cyberspace_pickup", "Cyberspace_pickup" .. suffix)
    pickup.Box = object({GetCollisionEnabled=function() return 1 end})
    pickup.Timeline_1 = object({IsPlaying=function() return pickup.finish ~= nil end})
    pickup["Picked Up"] = false
    pickup[overlap] = function(self, box, pawn, capsule, index, sweep, hit)
        assert(box == self.Box and pawn == member.pawn and capsule == pawn.CapsuleComponent)
        assert(index == 0 and sweep == false and type(hit) == "table")
        self.uses = self.uses + 1
        member.doors = member.doors + 1
        self.finish = simulation.now + 0.3
    end
    function pickup:finishAction() self["Picked Up"] = true end
    function pickup:touch() self[overlap](self, self.Box, member.pawn, member.pawn.CapsuleComponent, 0, false, {}) end
    return pickup
end

local function console(member, name, class, package, single)
    local button = actor(member, class, name, package)
    button.bUsed, button.IsWorking, button.lit = false, true, false
    button["Player In"], button["One Click"], button["Ready to Use Again"] = false, single or false, true
    button.PointLight = {IsVisible=function() return button.lit end}
    function button:InpActEvt_Interaction_K2Node_InputActionEvent_0(key)
        assert(self["Player In"] and self.IsWorking and type(key) == "table")
        if self.fault then error("simulated native error") end
        self.uses, self.bUsed = self.uses + 1, true
        self.lit, self.IsWorking, self["Ready to Use Again"] = not self.lit, false, false
        if not single then self.finish = simulation.now + 0.8 end
        table.insert(member.presses, self.name)
    end
    function button:finishAction() self.IsWorking, self["Ready to Use Again"] = true, true end
    function button:press()
        self["Player In"] = true
        self:InpActEvt_Interaction_K2Node_InputActionEvent_0({})
        self["Player In"] = false
    end
    return button
end

-- The cell release is a personal story trigger in A Look Inside. Awakening
-- uses the same world and actor, but a separate sequence row.
local function cellButton(member)
    return console(member, "Button_Device_2", "AccessPoint",
        "/Game/Levels/Tutorial/Sub_Levels/L_Tutorial_Cinematic", true)
end
for _, mode in ipairs({"classic", "expert"}) do
    local map = "/Game/Levels/Tutorial/L_Tutorial_Persistant"
    start("tutorial_bis", map)
    simulation.scope = simulation.scope:gsub("classic", mode)
    local host, guest = join(1), join(2)
    local first, second = cellButton(host), cellButton(guest)
    tick(5)
    first:press()
    tick(5)
    assert(first.uses == 1 and second.uses == 0, "cell release reached teammate in " .. mode)
    local oldEvent = "T1 2 p1_to_2 p2_to_1 " .. mode .. "_tutorial_bis 1 1 1.1"
    assert(not guest.sync.receive(1, oldEvent))
    local late = cellButton(join(3))
    tick(5)
    assert(second.uses == 0 and late.uses == 0 and #simulation.sent == 0)
    second:press()
    tick(5)
    assert(second.uses == 1 and late.uses == 0)
    assert(simulation.scans == 0 and simulation.lookups == 0)
    start("tutorial", map)
    simulation.scope = simulation.scope:gsub("classic", mode)
    first, second = cellButton(join(1)), cellButton(join(2))
    tick(5)
    first:press()
    tick(5)
    assert(second.uses == 1, "first chapter changed")
end
print("PASS classic/expert cell release local only, old event, late join, shared world row isolation")

local vr = "/Game/Levels/Test_Levels/Ld_test/01_04_Cyberspace"
start("01_04_vr1", vr)
simulation.duplicate = true
local a, b, c = join(1), join(2), join(3)
local first, second, third = ball(a, "_17"), ball(b, "_17"), ball(c, "_17")
local template = ball(c, "_17")
template.placed = false
tick(5)
first:touch()
second:touch()
tick(10)
assert(first.uses == 1 and second.uses == 1 and third.uses == 1 and template.uses == 0)
local d = join(4)
local late = ball(d, "_17")
tick(8)
assert(late["Picked Up"] and d.doors == 1 and #d.logs == 0)
for _, member in ipairs({a, b, c, d}) do
    assert(member.doors == 1 and #member.logs == 0)
end
local sent = #simulation.sent
tick(25)
assert(#simulation.sent == sent, "synchronized peers should be silent")

-- A survivor's old snapshot cannot restore pickups lost on local death.
local stale = "T1 2 p1_to_2 p2_to_1 classic_01_04_vr1 1 1 1.1"
a.unpaired, b.unpaired = true, true
tick(2)
b.dead = true
tick(2)
second["Picked Up"], b.dead = false, false
tick(8)
b.sync.receive(1, stale)
tick(5)
assert(second.uses == 1 and not second["Picked Up"])
a.unpaired, b.unpaired = false, false
a.visit, b.visit = "p1_reconnected", "p2_reconnected"
tick(12)
assert(second.uses == 1 and not second["Picked Up"], "survivor replayed a checkpoint pickup")
local nextBall = ball(a, "2")
local fresh = ball(b, "2")
nextBall:touch()
tick(20)
assert(fresh["Picked Up"] and fresh.uses == 1)
print("PASS four seats, concurrent pickup, delayed fade, duplicate events, late join and respawn")

start("01_04_vr1", vr)
a = join(1)
for suffix in ("_17 2 3 4 5 6 7 8 9 10 11 12 13 14 15_19 16 17 18 19 20 21 22 23 24 25 26 27_33 28 29 30 31 32 39"):gmatch("%S+") do
    ball(a, suffix):touch()
end
tick(8)
b = join(2)
for _, instance in ipairs(a.actors) do ball(b, instance.name:sub(#"Cyberspace_pickup" + 1)) end
a.blocked = true
tick(15)
assert(b.doors == 0)
a.blocked = false
tick(15)
assert(b.doors == 33 and #b.logs == 0)
print("PASS progress before pairing, full 33-ball snapshot and queue retries")

-- Already in the same room, but the second seat is still in the chapter.
-- Simulate an expired pickup flag and lose both the first reply and the
-- live delivery. The collector stays in VR throughout.
for _, collector in ipairs({1, 3}) do
    start("01_04_vr1", vr)
    local early, entrant = join(collector), join(2)
    entrant.scope, entrant.unpaired = "outside", true
    local old, last = ball(early, "_17"), ball(early, "39")
    local copy = ball(entrant, "_17")
    tick(6)
    old:touch()
    last:touch()
    tick(12)
    old["Picked Up"] = false
    early.sync.clear() -- transient loss of the local pawn, same world
    tick(3)
    assert(entrant.doors == 0 and early.doors == 2)
    local receive = entrant.sync.receive
    local dropped = false
    function entrant.sync.receive(peer, payload, ...)
        if payload:find(" balls ", 1, true) and not dropped then
            dropped = true
            return false
        end
        return receive(peer, payload, ...)
    end
    entrant.scope, entrant.visit = nil, "entered"
    simulation.duplicate = false
    tick(3)
    assert(dropped and entrant.doors == 0)
    simulation.duplicate = true
    tick(12)
    assert(copy.uses == 1 and entrant.doors == 1)
    local delayed = ball(entrant, "39")
    delayed.Box.GetCollisionEnabled = function() return 0 end
    tick(9)
    assert(delayed.uses == 0)
    local progress = table.concat(entrant.ballLogs)
    assert(progress:find("requests=2 retries=1 replies=1", 1, true))
    assert(progress:find("received=1,33 success=1 replay=1 live=- pending=1 pendingIds=33 missingIds=33", 1, true))
    assert(progress:find("missingIds=- blockedIds=33 failed=0", 1, true))
    assert(table.concat(early.ballLogs):find("recorded=2 ids=1,33 observed=1,33", 1, true))
    entrant.dead = true
    tick(2)
    entrant.dead = false
    delayed.Box.GetCollisionEnabled = function() return 1 end
    tick(8)
    assert(delayed.uses == 1, "death lost a pending pickup")
    entrant.unpaired = false
    tick(15)
    assert(entrant.doors == 2 and delayed.uses == 1 and early.doors == 2)
    assert(#entrant.logs == 0 and #early.logs == 0)
    local count = #simulation.sent
    tick(35)
    assert(#simulation.sent == count)
end
print("PASS late VR entry: host/guest collector stays, missing reply, pre-pair, delayed collision, duplicate live events")

-- Door3 has seven open pickups and five placed behind local puzzle steps.
-- The receiver stays at the door without activating any of those steps.
for _, mode in ipairs({"live", "snapshot", "expert"}) do
    start("01_04_vr1", vr)
    simulation.duplicate = true
    if mode == "expert" then simulation.scope = simulation.scope:gsub("classic", "expert") end
    local sender = join(1)
    local staged = {[15]=true, [16]=true, [17]=true, [18]=true, [21]=true}
    local function addDoor(member)
        for id = 15, 26 do
            local pickup = ball(member, id == 15 and "15_19" or tostring(id))
            pickup.TurnOffAtBeginging, pickup.PlayerRef = staged[id] or false, member.pawn
            if member ~= sender and staged[id] then pickup.Box.GetCollisionEnabled = function() return 0 end end
        end
    end
    addDoor(sender)
    if mode == "snapshot" then
        for _, source in ipairs(sender.actors) do source:touch() end
        tick(8)
        sender.scope = "outside"
    end
    local follower = join(2)
    addDoor(follower)
    local first, second, ordinary = follower.actors[1], follower.actors[2], follower.actors[5]
    first.PlayerRef, second.TurnOffAtBeginging = sender.pawn, false
    ordinary.TurnOffAtBeginging = true
    ordinary.Box.GetCollisionEnabled = function() return 0 end
    tick(8)
    if mode ~= "snapshot" then
        for _, source in ipairs(sender.actors) do source:touch() end
    end
    tick(12)
    assert(first.uses == 0 and second.uses == 0 and ordinary.uses == 0, "unready or unrelated pickup")
    first.PlayerRef, second.TurnOffAtBeginging = follower.pawn, true
    ordinary.Box.GetCollisionEnabled = function() return 1 end
    tick(12)
    local expected = mode == "expert" and 7 or 12
    assert(follower.doors == expected, mode .. " Door3 count " .. follower.doors)
    for _, pickup in ipairs(follower.actors) do pickup.Box.GetCollisionEnabled = function() return 1 end end
    tick(12)
    assert(follower.doors == 12 and #follower.logs == 0)
    for _, pickup in ipairs(follower.actors) do assert(pickup.uses == 1) end
end
print("PASS classic Road Door3: all twelve without local switches, delayed initialization, duplicate and expert isolation")

-- One pickup is also in the join snapshot. The other arrived live only.
-- Both must outlive their sender's visit, even with no further replies.
do
    start("01_04_vr1", vr)
    local sender = join(1)
    local prior, live = ball(sender, "15_19"), ball(sender, "18")
    prior:touch()
    tick(8)
    local follower = join(2)
    local stored, recent = ball(follower, "15_19"), ball(follower, "18")
    local function disabled() return 0 end
    stored.Box.GetCollisionEnabled, recent.Box.GetCollisionEnabled = disabled, disabled
    tick(20)
    live:touch()
    tick(20)
    assert(table.concat(follower.ballLogs):find("blockedIds=15,18 failed=0", 1, true))
    sender.scope = "outside"
    sender.blocked = true
    tick(15)
    local entries = table.concat(follower.ballLogs)
    local count = #follower.ballLogs
    tick(30)
    assert(#follower.ballLogs == count)
    stored.Box.GetCollisionEnabled = function() return 1 end
    tick(12)
    assert(stored.uses == 1 and recent.uses == 0)
    recent.Box.GetCollisionEnabled = function() return 1 end
    tick(12)
    assert(recent.uses == 1 and follower.doors == 2, "lost live pickup after sender left VR")
    local reset = assert(entries:find("peer=1 reason=unpaired clearedIds=15,18 retainedIds=15,18 dropped=0 droppedIds=-", 1, true))
    assert(entries:find("pending=2 pendingIds=15,18 missingIds=- blockedIds=15,18 failed=0", reset, true))
    assert(table.concat(follower.ballLogs):find("success=2 replay=15 live=18 pending=0", 1, true))
end
print("PASS live and snapshot pickups wait for separate unlocks after peer travel")

-- A room event arrives between samples. No sender is left to answer a second
-- request. Only the receiver's current visit can finish the five staged orbs.
for _, transition in ipairs({"unpaired", "pawn", "death", "travel", "new room", "disabled", "new seat"}) do
    start("01_04_vr1", vr)
    simulation.duplicate = true
    local sender, follower = join(3), join(1)
    for _, suffix in ipairs({"15_19", "16", "17", "18", "21"}) do
        ball(sender, suffix)
        ball(follower, suffix).Box.GetCollisionEnabled = function() return 0 end
    end
    tick(12)
    for _, source in ipairs(sender.actors) do source:touch() end
    tick(1)
    assert(simulation.sent[#simulation.sent].payload:find("15.1 16.1 17.1 18.1 21.1", 1, true))
    sender.online = false
    if transition == "pawn" then follower.sync.clear()
    elseif transition == "death" then follower.dead = true
    elseif transition == "travel" then follower.sync.clear(true)
    elseif transition == "new room" then follower.room.pickupHistory = {}
    elseif transition == "disabled" then simulation.rules.pickups = false
    elseif transition == "new seat" then follower.seat = 2 end
    tick(4)
    follower.dead = false
    simulation.rules.pickups = true
    tick(10)
    assert(follower.doors == 0 and not next(follower.room.pickupHistory))
    local keep = transition == "unpaired" or transition == "pawn" or transition == "death"
    for i, copy in ipairs(follower.actors) do
        copy.Box.GetCollisionEnabled = function() return 1 end
        tick(12)
        assert(copy.uses == (keep and 1 or 0) and follower.doors == (keep and i or 0), transition .. " id=" .. tostring(i))
    end
end
print("PASS five staged pickups on the last packet, pawn loss, respawn, travel and room isolation")

-- The lobby can read the last guest's disconnect before draining that batch
-- of already authenticated events. The host is still playing in the same room.
do
    start("01_04_vr1", vr)
    local host, guest = join(1), join(2)
    local first, second = ball(host, "15_19"), ball(host, "18")
    host.room.seat, host.room.code = "host", "test834"
    guest.blocked = true
    tick(8)
    guest.online, host.room.connected = false, false
    local live = "T1 1 p2_to_1 p1_to_2 classic_01_04_vr1 1 1 15.1"
    local snapshot = "T1 1 balls 1 classic_01_04_vr1 " .. (1 << 17)
    local function deliver(payload) return host.sync.receive(2, payload, 1, host.room) end
    assert(not deliver("T1 1 getballs 3 classic_01_04_vr1"))
    assert(not deliver(live:gsub("p2_to_1", "stale")))
    assert(not deliver(snapshot:gsub("balls 1", "balls 2")))
    local old = host.room.pickupHistory
    host.room.pickupHistory = {}
    assert(not deliver(live) and not deliver(snapshot))
    host.room.pickupHistory = old
    assert(deliver(live) and deliver(snapshot), "lost the last guest's queued pickups")
    tick(6)
    assert(first.uses == 1 and second.uses == 1 and host.doors == 2)
    assert(not deliver(live) and not deliver(snapshot))
end
print("PASS host accepts the last guest's in-flight live and snapshot events once")

-- A collector already left VR. The host's first reply to a third seat is
-- empty because the host has yet to unlock the orb received by snapshot.
do
    start("01_04_vr1", vr)
    simulation.duplicate = true
    local first = join(2)
    ball(first, "15_19"):touch()
    tick(8)
    first.scope = "outside"
    local host = join(1)
    local locked = ball(host, "15_19")
    local live = ball(host, "18")
    locked.Box.GetCollisionEnabled = function() return 0 end
    tick(12)
    first.online = false
    local third = join(3)
    local late, recent = ball(third, "15_19"), ball(third, "18")
    tick(12)
    assert(locked.uses == 0 and late.uses == 0)
    locked.Box.GetCollisionEnabled = function() return 1 end
    live:touch()
    tick(1)
    host.scope = "outside"
    tick(20)
    assert(locked.uses == 1 and late.uses == 1, "late relay after empty snapshot")
    assert(live.uses == 1 and recent.uses == 1, "missed live pickup alongside a delayed relay")
end
print("PASS a delayed snapshot reaches a third player after the collector leaves")

-- At different checkpoints the first player may keep a collected orb while
-- the second has to collect it again. Only a new touch should affect both.
for _, fresh in ipairs({false, true}) do
    start("01_04_vr1", vr)
    local a, b = join(1), join(2)
    local x, y = ball(a, "15_19"), ball(b, "15_19")
    tick(6)
    x:touch()
    tick(9)
    a.dead, b.dead = true, true
    tick(2)
    y["Picked Up"], a.dead = false, false
    if fresh then
        x["Picked Up"] = false
        x:touch()
    end
    tick(8)
    b.dead = false
    tick(15)
    assert(y.uses == (fresh and 2 or 1) and y["Picked Up"] == fresh, "retained pickup vs new touch")
end
print("PASS different checkpoint progress and a fresh pickup while another player respawns")

-- Echoes uses a native objective, not a Cyberspace_pickup door. The two
-- similarly named updaters are distinct. Each overlap increments the objective.
do
    local map, key = "/Game/Maps/ragis_lvl_vr5", "classic_02_02_vr1"
    local function fragments(seat)
        local member = join(seat)
        member.trigger = object({Objective={Count=13, State=0}})
        member.trigger.Objective.Ref = member.trigger
        member.count = 0
        for id = 1, 13 do
            local suffix = id == 1 and "_2" or tostring(id)
            local item = actor(member, "BP_CollectibleUpdater", "BP_CollectibleUpdater" .. suffix)
            item.Trigger, item.bHidden, item.enabled = member.trigger, false, true
            function item:GetActorEnableCollision() return self.enabled end
            item.CollisionComponent = object({GetCollisionEnabled=function() return item.enabled and 1 or 0 end})
            function item:OnOverlapBegin(overlapped, other)
                assert(overlapped == self and other == member.pawn)
                assert(self.Trigger.Objective.Count == 13 and self.enabled and not self.bHidden)
                self.bHidden, self.enabled = true, false
                self.uses, member.count = self.uses + 1, member.count + 1
            end
            function item:touch() self:OnOverlapBegin(self, member.pawn) end
        end
        return member
    end
    start("02_02_vr1", map)
    simulation.rules.consoles, simulation.duplicate = false, true
    local host, guest = fragments(1), fragments(2)
    tick(8)
    host.actors[1]:touch()
    guest.actors[2]:touch()
    tick(6)
    assert(host.count == 2 and guest.count == 2, "Echoes lost one of the first two fragments")
    host.actors[3]:touch()
    guest.actors[3]:touch()
    for id = 4, 13 do guest.actors[id]:touch() end
    tick(12)
    assert(host.count == 13 and guest.count == 13 and guest.room.pickupHistory[key] == 8191)
    host.scope, guest.scope = "outside", "outside"
    local late = fragments(4)
    late.trigger.Objective.Count = 0
    tick(8)
    assert(late.count == 0 and not next(late.room.pickupHistory) and #late.logs == 0)
    host.online, guest.online = false, false
    late.trigger.Objective.Count = 13
    late.actors[13].enabled = false
    tick(1)
    assert(late.count == 4, "unbounded replay")
    tick(8)
    assert(late.count == 12)
    late.actors[13].enabled = true
    tick(12)
    for _, member in ipairs({host, guest, late}) do
        assert(member.count == 13 and #member.logs == 0 and member.room.pickupHistory[key] == 8191)
        for _, item in ipairs(member.actors) do assert(item.uses == 1) end
    end
    assert(simulation.lookups == 3 and simulation.scans == 3)
    assert(not late.sync.receive(1, "T1 4 getballs 2 expert_02_02_vr1", 4, late.room))
    assert(table.concat(late.ballLogs):find("found=13 expected=13 recorded=13", 1, true))

    -- A checkpoint restart can happen between samples or reset the fragments
    -- only after the first live sample. The original peer has left by then.
    for _, reset in ipairs({"between samples", "after respawn", "pawn", "travel", "new room", "disabled"}) do
        start("02_02_vr1", map)
        local collector, back = fragments(1), fragments(2)
        tick(6)
        back.actors[1]:touch()
        for id = 2, 12 do collector.actors[id]:touch() end
        tick(10)
        assert(back.count == 12)
        collector.online = false
        if reset == "after respawn" then
            back.dead = true
            tick(2)
            back.dead = false
            tick(2)
        elseif reset == "pawn" then back.sync.clear()
        elseif reset == "travel" then back.sync.clear(true)
        elseif reset == "new room" then back.room.pickupHistory = {}
        elseif reset == "disabled" then simulation.rules.pickups = false end
        for _, item in ipairs(back.actors) do item.enabled, item.bHidden = true, false end
        back.count, back.trigger.Objective.Count = 0, 0
        tick(4)
        assert(back.count == 0 and #back.logs == 0)
        simulation.rules.pickups, back.trigger.Objective.Count = true, 13
        local restore = reset == "between samples" or reset == "after respawn" or reset == "pawn"
        tick(1)
        assert(back.count == (restore and 4 or 0), "first recovery batch: " .. reset)
        tick(10)
        assert(back.count == (restore and 12 or 0) and back.actors[13].uses == 0, reset)
        if restore then
            for id = 1, 12 do assert(back.actors[id].uses == 2) end
            back.actors[13]:touch()
            tick(6)
            assert(back.count == 13 and back.room.pickupHistory[key] == 8191)
        end
    end
    print("PASS Echoes checkpoint: unsampled restart, delayed reset, no peer, room and travel isolation")

    -- Late joins and rebuilt links must not double-count a restored fragment.
    for _, transition in ipairs({"late", "pawn", "late live", "late respawn"}) do
        start("02_02_vr1", map)
        local sender, back = fragments(1), fragments(2)
        tick(6)
        sender.actors[1]:touch()
        tick(10)
        assert(back.count == 1)
        back.dead = true
        tick(2)
        back.actors[1].enabled, back.actors[1].bHidden, back.count, back.dead = true, false, 0, false
        tick(10)
        assert(back.count == 1 and back.actors[1].uses == 2)
        if transition == "pawn" then
            sender.sync.clear()
            sender.visit = "recovered"
        else
            local later = fragments(3)
            if transition == "late respawn" then
                later.actors[1].enabled = false
                tick(12)
                assert(later.count == 0)
                later.dead = true
                tick(2)
                later.dead, later.actors[1].enabled = false, true
            end
            if transition == "late live" then
                local receive = later.sync.receive
                later.sync.receive = function(peer, payload, ...)
                    if payload:find(" balls ", 1, true) then return false end
                    return receive(peer, payload, ...)
                end
            end
            tick(14)
            assert(later.count == 1)
            later.actors[2]:touch()
        end
        tick(12)
        assert(back.actors[1].uses == 2 and back.actors[1].bHidden, "duplicate replay: " .. transition)
        if transition ~= "pawn" then assert(back.count == 2 and back.actors[2].uses == 1) end
    end
    print("PASS checkpoint survives a late join, lost snapshot and survivor pawn rebuild")

    for _, stagger in ipairs({false, true}) do
        start("02_02_vr1", map)
        local a, b = fragments(1), fragments(2)
        tick(6)
        a.actors[1]:touch()
        tick(8)
        a.dead, b.dead = true, true
        tick(2)
        for _, member in ipairs({a, b}) do
            member.actors[1].enabled, member.actors[1].bHidden, member.count = true, false, 0
        end
        a.dead = false
        a.actors[1]:touch()
        if stagger then tick(8) end
        b.dead = false
        tick(12)
        assert(b.actors[1].uses == 2 and b.count == 1, "fresh pickup during respawn handshake")
    end
    print("PASS fresh pickup on the first frame or before the other player respawns")

    -- An already completed objective keeps all updaters hidden after a
    -- checkpoint. Recover only the missing fragments on the other player's side.
    for _, timing in ipairs({"immediate", "sampled", "pawn", "late actor"}) do
        start("02_02_vr1", map)
        local done, partial = fragments(1), fragments(2)
        tick(8)
        for id = 1, 12 do done.actors[id]:touch() end
        tick(10)
        assert(partial.count == 12)
        partial.dead = true
        done.actors[13]:touch()
        if timing == "sampled" then tick(6) end
        done.dead = true
        tick(2)
        if timing == "pawn" then done.sync.clear() end
        local updaters = done.classes.BP_CollectibleUpdater_C
        if timing == "late actor" then table.remove(updaters) end
        for _, item in ipairs(partial.actors) do item.enabled, item.bHidden = true, false end
        partial.count, done.dead, partial.dead = 0, false, false
        if timing == "late actor" then
            tick(6)
            updaters[13] = done.actors[13]
        end
        tick(16)
        assert(partial.actors[13].uses == 1 and partial.count == 13, "incomplete recovery: " .. timing)
        for id = 1, 12 do assert(partial.actors[id].uses == 2) end
        assert(done.count == 13)
    end
    print("PASS Echoes restores twelve fragments and accepts the missing thirteenth once")

    for _, mode in ipairs({"expert", "disabled"}) do
        start("02_02_vr1", map)
        if mode == "expert" then simulation.scope = simulation.scope:gsub("classic", "expert")
        else simulation.rules.pickups = false end
        fragments(1).actors[1]:touch()
        local waiting = fragments(2)
        tick(10)
        assert(waiting.count == 0 and simulation.scans == 0 and #simulation.sent == 0)
    end
end
print("PASS Echoes 13 fragments: native objective readiness, duplicate touches, late snapshot, classic only and room rule")

-- A rejected request, unconfirmed pickup, and Lua error must be distinguishable
-- from a missing actor. Retries do not inflate confirmed or failed ids.
start("01_04_vr1", vr)
a = join(1)
ball(a, "_17"):touch()
ball(a, "2"):touch()
tick(6)
b = join(2)
b.blocked, b.unpaired = true, true
first, second = ball(b, "_17"), ball(b, "2")
local realTouch = first[overlap]
first[overlap] = function() end
second[overlap] = function() error("overlap failed") end
tick(3)
assert(table.concat(b.ballLogs):find("requestSendFailed=1", 1, true))
b.blocked = false
simulation.duplicate = true
tick(28)
local attempts = table.concat(b.ballLogs)
assert(attempts:find("success=0 replay=- live=- pending=2", 1, true))
assert(attempts:find("failed=2 failedIds=1,2", 1, true))
assert(#b.logs == 1 and b.logs[1]:find("overlap failed", 1, true))
assert(table.concat(a.ballLogs):find("count=2 ids=1,2 queued=1", 1, true))
first[overlap], second[overlap] = realTouch, realTouch
tick(16)
assert(b.doors == 2 and table.concat(b.ballLogs):find("success=2 replay=1,2 live=- pending=0", 1, true))
assert(table.concat(b.ballLogs):find("failed=0 failedIds=- recoveredIds=1,2", 1, true))
local logCount = #b.ballLogs
tick(50)
assert(#b.ballLogs == logCount, "idle pickup diagnostics should be silent")
print("PASS pickup logging: queue failure, unconfirmed and failed calls, confirmed retry, silent idle")

-- A local touch after a silent Blueprint callback is observed, never
-- attributed to replay. A live queue error is separate from getballs.
start("01_04_vr1", vr)
a, b = join(1), join(2)
first, second = ball(a, "_17"), ball(b, "_17")
tick(17)
b.blocked = true
second:touch()
tick(18)
assert(a.doors == 0 and b.doors == 1)
assert(table.concat(b.ballLogs):match("requestSendFailed=0 liveSendFailed=[1-9]"))
b.blocked = false
tick(12)
assert(a.doors == 1 and table.concat(a.ballLogs):find("success=1 replay=- live=1", 1, true))

start("01_04_vr1", vr)
a = join(1)
ball(a, "_17"):touch()
tick(6)
b = join(2)
b.unpaired = true
second = ball(b, "_17")
realTouch = second[overlap]
second[overlap] = function() end
tick(18)
second[overlap] = realTouch
second:touch()
tick(12)
assert(b.doors == 1)
local lastLog = b.ballLogs[#b.ballLogs]
assert(lastLog:find("observed=1 ", 1, true) and lastLog:find("success=0 replay=-", 1, true))
assert(lastLog:find("failed=1 failedIds=1 recoveredIds=-", 1, true))
print("PASS pickup logging: live send failure, retry and local touch after unconfirmed replay")

start("other_vr1", "/Game/Maps/Unknown")
a = join(1)
tick(30)
assert(#a.ballLogs == 1 and a.ballLogs[1]:find("status=unmapped", 1, true))
simulation.rules.pickups, simulation.rules.consoles = false, false
tick(10)
assert(#a.ballLogs == 2 and a.ballLogs[2]:find("status=disabled", 1, true))
assert(simulation.scans == 0 and #simulation.sent == 0)

-- Once both checkpoints restore a ball, another real touch must still sync.
start("01_04_vr1", vr)
a, b = join(1), join(2)
first, second = ball(a, "_17"), ball(b, "_17")
tick(6)
first:touch()
tick(8)
a.dead, b.dead = true, true
tick(2)
first["Picked Up"], second["Picked Up"] = false, false
a.dead, b.dead = false, false
tick(10)
assert(first.uses == 1 and second.uses == 1 and not second["Picked Up"])
first:touch()
tick(12)
assert(first.uses == 2 and second.uses == 2 and second["Picked Up"])
print("PASS after checkpoint respawn: live recollection without stale replay")

-- An old reply must not cross segments, visits or a room reset.
start("01_04_vr1", vr)
a, b = join(1), join(2)
a.scope, b.unpaired = "outside", true
local unclaimed = ball(b, "_17")
a.blocked = true
tick(2)
local function respond(id, key, mask)
    return b.sync.receive(1, "T1 2 balls " .. id .. " " .. key .. " " .. mask, 2, b.room)
end
local key = "classic_01_04_vr1"
assert(not respond(1, "expert_01_04_vr1", 1))
assert(not respond(1, "classic_01_04_vr2", 1))
assert(not respond(1, key, 1 << 33))
assert(not respond(1, key, "x"))
b.sync.clear()
assert(table.concat(b.ballLogs):find("invalid=2", 1, true))
tick(2)
assert(not respond(1, key, 1))
assert(respond(2, key, 1))
b.room.pickupHistory = {}
tick(10)
assert(unclaimed.uses == 0 and not respond(2, key, 1))
print("PASS stale pickup reply, invalid mask, wrong difficulty, room reset and segment isolation")

start("01_03_vr1", "/Game/Maps/ragis_lvl_vr10_6")
a, b = join(1), join(2)
local function puzzle(member)
    return console(member, "AccessPoint2", "AccessPoint"), console(member, "AccessPointNew_2", "AccessPointNew")
end
local left, center = puzzle(a)
local right, other = puzzle(b)
tick(6)
left:press()
right:press()
tick(12)
assert(left.uses == 1 and right.uses == 1)
center:press()
tick(12)
left:press()
tick(12)
center:press()
tick(12)
assert(right.uses == 2 and other.uses == 2 and not right.lit and not right["Player In"])
c = join(3)
local delayed, cooldown = puzzle(c)
delayed.IsWorking = false
tick(10)
assert(delayed.uses == 0 and cooldown.uses == 0)
delayed.IsWorking = true
tick(30)
assert(table.concat(c.presses, " ") == "AccessPoint2 AccessPointNew_2 AccessPoint2 AccessPointNew_2")
assert(#c.logs == 0 and delayed.uses == 2 and cooldown.uses == 2)
b.dead = true
tick(3)
right.bUsed, other.bUsed, b.dead = false, false, false
tick(8)
assert(right.uses == 2 and other.uses == 2)
left:press()
tick(15)
assert(left.uses == 3 and delayed.uses == 3 and right.uses == 3 and right.lit)
print("PASS repeated toggles, cooldown, conflict, ordered puzzle history and third-party respawn")

local city = "/Game/Levels/02_CYBERCITY/"
local echo = city .. "02_02/"
local sub = echo .. "SUB/02_02_SUB"
start("02_02", echo .. "02_02_world")
a, b = join(1), join(2)
local wallA = actor(a, "BP_TogglableWall", "BP_TogglableWall2", sub .. "3")
local boardA = actor(a, "BP_Hack_Billboard_V3", "BP_Hack_Billboard_V3_2", sub .. "2")
local abandoned = console(b, "AccessPointNew2_2", "AccessPointNew2", sub .. "6", true)
abandoned.stream.outer = object()
local onceA = console(a, "AccessPointNew2_2", "AccessPointNew2", sub .. "6", true)
local onceB = console(b, "AccessPointNew2_2", "AccessPointNew2", sub .. "6", true)
tick(6)
sent = #simulation.sent
wallA.enabled, boardA.IsOnStartPosition = true, false
tick(10)
assert(#simulation.sent == sent and #b.presses == 0)
onceB.fault = true
onceA:press()
tick(10)
assert(onceB.uses == 0 and not onceB["Player In"] and #b.logs == 1 and b.logs[1]:find("simulated native error"))
onceB.fault = false
onceB.stream.LoadedLevel = nil
tick(8)
assert(onceB.uses == 0 and abandoned.uses == 0)
onceB.stream.LoadedLevel = onceB.outer
tick(10)
assert(onceB.uses == 1 and not onceB["Player In"] and abandoned.uses == 0)
print("PASS walls and billboards stay local, streamed console unload, stale world, native error and retry")

local road = "/Game/Levels/01_INDUSTRIAL/01_04/"
do
    local function panel(member, sub, class, name)
        local instance = actor(member, class or "BP_ColorSwitchDestructive", name or "BP_ColorSwitchDestructive2",
            road .. "SUB/01_04_SUB" .. sub)
        instance.Cube = object({GetCollisionEnabled=function() return 3 end})
        function instance:IsDestroyed() return self.broken == true end
        function instance:GetActorEnableCollision() return not self.disabled end
        function instance:HitObject(value)
            assert(value == 1 and not self.broken and not self.disabled)
            self.uses, self.broken = self.uses + 1, true
        end
        return instance
    end

    start("01_04", road .. "01_04_World")
    simulation.rules, simulation.duplicate = {panels=true}, true
    local host, guest, third = join(1), join(2), join(3)
    local h, g, t = panel(host, 6), panel(guest, 6), panel(third, 6)
    local other = panel(guest, 8)
    local normal = panel(host, 10, "BP_DestructiveTest", "BP_DestructiveTest8")
    local remote = panel(guest, 10, "BP_DestructiveTest", "BP_DestructiveTest8")
    remote.disabled = true
    t.stream.LoadedLevel = nil
    h:HitObject(1)
    normal:HitObject(1)
    tick(10)
    assert(g.uses == 1 and t.uses == 0 and other.uses == 0 and remote.uses == 0)
    h.broken, g.broken = false, false
    tick(3)
    t.stream.LoadedLevel, remote.disabled = t.outer, false
    tick(10)
    assert(t.uses == 0 and remote.uses == 1, "expired hit or lost delayed hit")
    local fourth = join(4)
    local f = panel(fourth, 6)
    local late = panel(fourth, 10, "BP_DestructiveTest", "BP_DestructiveTest8")
    tick(10)
    assert(f.uses == 0 and late.uses == 1)
    f:HitObject(1)
    tick(10)
    assert(h.uses == 2 and g.uses == 2 and t.uses == 1 and f.uses == 1 and other.uses == 0)
    guest.dead = true
    g.broken = false
    tick(4)
    guest.dead = false
    tick(12)
    assert(g.uses == 3 and h.uses == 2 and remote.uses == 1, "respawn replay or echo")
    assert(#host.logs + #guest.logs + #third.logs + #fourth.logs == 0)

    start("01_04", road .. "01_04_World")
    simulation.rules = {consoles=true, panels=false}
    host, guest = join(1), join(2)
    h, g = panel(host, 6), panel(guest, 6)
    h:HitObject(1)
    tick(10)
    assert(not guest.sync.receive(1, "T1 2 p1_to_2 p2_to_1 classic_01_04 1 1 2.1"))
    assert(g.uses == 0 and not simulation.panelLookup)
    start("01_04", road .. "01_04_World")
    simulation.scope = "/bp_hardgamemode_c_expert/01_04" .. simulation.map
    simulation.rules = {panels=true, consoles=true}
    host, guest = join(1), join(2)
    h, g = panel(host, 6), panel(guest, 6)
    h:HitObject(1)
    tick(10)
    assert(g.uses == 1 and simulation.lookups == 2, "native expert GameMode")

    -- A stale stream can outlive the hit timer. Expiry from the striker
    -- must win over an earlier observation on any other seat.
    for _, unload in ipairs({false, true}) do
        start("01_04", road .. "01_04_World")
        simulation.rules = {panels=true}
        host, guest, third = join(1), join(2), join(3)
        h, g, t = panel(host, 6), panel(guest, 6), panel(third, 6)
        t.stream.LoadedLevel = nil
        g:HitObject(1)
        tick(10)
        assert(h.uses == 1 and t.uses == 0)
        if unload then g.stream.LoadedLevel = nil else g.broken = false end
        tick(1)
        h.broken, t.stream.LoadedLevel = false, t.outer
        tick(10)
        assert(t.uses == 0, "expired hit across peers or unloaded source")
        local newcomer = panel(join(4), 6)
        newcomer:HitObject(1)
        tick(12)
        assert(h.uses == 2 and t.uses == 1 and newcomer.uses == 1, "pre-pair hit lost")
        h.broken, t.broken, newcomer.broken = false, false, false
        tick(5)
        third.dead = true
        tick(3)
        third.dead = false
        t:HitObject(1)
        tick(12)
        assert(h.uses == 3 and newcomer.uses == 2, "pre-pair hit lost after respawn")
    end
    -- The third seat's timer runs late. Never drop a new hit on the next cycle.
    for _, nextHit in ipairs({"same", "teammate", "respawn"}) do
        start("01_04", road .. "01_04_World")
        simulation.rules, simulation.duplicate = {panels=true}, true
        host, guest, third = join(1), join(2), join(3)
        h, g, t = panel(host, 6), panel(guest, 6), panel(third, 6)
        tick(5)
        h:HitObject(1)
        tick(20)
        host.dead, h.broken = nextHit == "respawn", false
        tick(5)
        g.broken = false
        tick(1)
        host.dead = false
        if nextHit == "teammate" then g:HitObject(1) else h:HitObject(1) end
        tick(4)
        assert(t.uses == 1)
        t.broken = false
        tick(5)
        assert(t.uses == 2, "second strike lost before local reset: " .. nextHit)
    end
    print("PASS circuit panels: separate streams, 4 seats, duplicate, timer expiry, repeat, late, respawn, off")
end

local function terminal(member)
    return console(member, "AccessPointNew2_2", "AccessPointNew2", road .. "SUB/01_04_SUB6", true)
end
start("01_04", road .. "01_04_World")
a = join(1)
first = terminal(a)
local fan = actor(a, "BP_TogglableFan", "BP_TogglableFan2", road .. "SUB/01_04_SUB8")
first:press()
fan.enabled = true
tick(10)
assert(#simulation.sent == 0)
a.blocked = true
simulation.duplicate = true
b, c, d = join(2), join(3), join(4)
local fourth
second, third, fourth = terminal(b), terminal(c), terminal(d)
fourth.stream.LoadedLevel = nil
tick(12)
assert(second.uses == 0 and third.uses == 0)
a.blocked = false
tick(12)
assert(second.uses == 1 and third.uses == 1 and fourth.uses == 0)
fourth.stream.LoadedLevel = fourth.outer
tick(15)
for _, message in ipairs(simulation.sent) do
    assert(message.payload:match("^T1 ") and not message.payload:match(" %d+%.%d+%."))
    assert(not message.payload:match(" %d+%.") or message.payload:match(" 1%.1$"))
end
local quiet, scans, lookups = #simulation.sent, simulation.scans, simulation.lookups
fan.enabled = false
tick(200)
assert(scans == 4 and lookups == 4 and scans == simulation.scans and lookups == simulation.lookups)
assert(quiet == #simulation.sent and fourth.uses == 1 and first.uses == 1)
for _, member in ipairs({a,b,c,d}) do assert(#member.logs == 0 and #member.presses == 1) end
print("PASS four seats, solo host, blocked send, duplicate press, late stream, fan stays local and cached idle")

start("01_04", road .. "01_04_World")
a, b = join(1), join(2)
local untouched = terminal(b)
tick(6)
local header = "T1 2 p1_to_2 p2_to_1 classic_01_04 1 1 "
stale = header .. "1.1"
for _, bad in ipairs({"1.1 34.1", "1.1 1.0", "1.2", "1.1 0.1", "1.999999", "1.1.1",
    "1.1\n", "1.1" .. string.rep(" ", 901), "1.1 1.B", "1.1 1.1.1"}) do
    b.sync.receive(1, header .. bad)
end
b.sync.receive(1, stale:gsub("T1", "W1"))
b.sync.receive(1, stale:gsub("p2_to_1", "old_visit"))
b.sync.receive(1, stale:gsub(" 2 ", " 3 "))
b.sync.receive(1, stale:gsub("classic", "expert"))
b.sync.receive(3, stale)
tick(10)
assert(untouched.uses == 0)
b.sync.receive(1, stale)
b.sync.clear()
b.visit = "retry"
tick(8)
b.sync.receive(1, stale)
tick(5)
assert(untouched.uses == 0)
local previousScans = simulation.scans
a.scope, b.scope = simulation.scope:gsub("01_04/", "01_04_vr2/",1), simulation.scope:gsub("01_04/", "unknown/",1)
tick(12)
assert(not b.sync.receive(1, stale))
assert(simulation.scans == previousScans and untouched.uses == 0 and #b.logs == 0)
print("PASS invalid or legacy packets, wrong visits, seats, rows, difficulty, restart and map unload")

start("01_01", "/Game/Levels/01_INDUSTRIAL/01_01/01_01_World")
simulation.scope = simulation.scope:gsub("classic", "expert")
a, b = join(1), join(2)
local function climb(member)
    return console(member, "AccessPointNew4_2", "AccessPointNew", "/Game/Levels/01_INDUSTRIAL/01_01/SUB/01_01_SUB4")
end
local x, y = climb(a), climb(b)
tick(8)
x:press()
tick(14)
y:press()
tick(14)
assert(x.uses==2 and y.uses==2 and not x.lit and not y.lit and #a.logs==0 and #b.logs==0)
print("PASS expert Climb, repeatable console in both directions")

start("01_04_vr2", "/Game/Maps/Force_Push_Tutorial")
a, b = join(1), join(2)
local boost, mirror = ball(a, "8_11"), ball(b, "8_11")
tick(5)
b.pawn.removed = true
boost:touch()
tick(5)
assert(mirror.uses == 0)
b.pawn.removed = false
tick(8)
assert(mirror.uses == 1 and mirror["Picked Up"])
local mixed = "/Game/Levels/Test_Levels/Ld_test/Cyberspace_Bramki"
for _, consoles in ipairs({true, false}) do
    for _, pickups in ipairs({true, false}) do
        start("03_02_vr1", mixed)
        simulation.rules = {consoles=consoles, pickups=pickups}
        simulation.duplicate = true
        a, b = join(1), join(2)
        local gateA = console(a, "AccessPoint4_2", "AccessPoint")
        local gateB = console(b, "AccessPoint4_2", "AccessPoint")
        local orbA, orbB = ball(a, "49"), ball(b, "49")
        tick(5)
        gateA:press()
        orbB:touch()
        tick(12)
        assert(gateA.uses == 1 and orbB.uses == 1 and b.doors == 1)
        assert(gateB.uses == (consoles and 1 or 0))
        assert(orbA.uses == (pickups and 1 or 0) and a.doors == orbA.uses)
        local expected = (consoles and 1 or 0) + (pickups and 1 or 0)
        assert(simulation.lookups == 2 * expected)
        if expected == 0 then assert(#simulation.sent == 0 and simulation.scans == 0) end
        for _, message in ipairs(simulation.sent) do
            for id in message.payload:gmatch(" (%d+)%.") do
                assert((id == "1" and consoles) or (id == "16" and pickups), message.payload)
            end
        end
        -- A stale peer must not be able to trigger a disabled action.
        if not consoles then b.sync.receive(1, "T1 2 p1_to_2 p2_to_1 classic_03_02_vr1 1 1 1.1") end
        if not pickups then a.sync.receive(2, "T1 1 p2_to_1 p1_to_2 classic_03_02_vr1 1 1 16.1") end
        c = join(3)
        local gateC = console(c, "AccessPoint4_2", "AccessPoint")
        local orbC = ball(c, "49")
        tick(16)
        assert(gateB.uses == (consoles and 1 or 0) and gateC.uses == gateB.uses)
        assert(orbA.uses == (pickups and 1 or 0) and orbC.uses == orbA.uses)
        assert(#a.logs == 0 and #b.logs == 0 and #c.logs == 0)
    end
end
for _, entry in ipairs({{"01_04_vr1", vr, "pickups"}, {"01_04", road .. "01_04_World", "consoles"}}) do
    start(entry[1], entry[2])
    a, b = join(1), join(2)
    tick(5)
    assert(#simulation.sent > 0)
    local before = #simulation.sent
    simulation.rules[entry[3]] = false
    tick(5)
    assert(#simulation.sent == before and not b.sync.receive(1, stale))
end
print("PASS four rule combinations, local actions, wire IDs, disabled events, late join and idle maps")
print("PASS delayed pawn, Force Push and mixed console/pickup events in the gate puzzle")

-- The collector can be gone before a third player enters the puzzle. A
-- chapter survivor who never saw the actors must still be able to restore them.
for _, area in ipairs({
    {6, "01_04_vr1", vr, "_17", "39", 1, 1 << 32},
    {6, "01_04_vr2", "/Game/Maps/Force_Push_Tutorial", "_2", "8_11", 1, 128},
    {14, "03_02_vr1", mixed, "33_2", "49", 2, 32768},
}) do
    local number, row, map, firstId, lastId, low, high = table.unpack(area)
    start(row, map)
    simulation.level, simulation.progress = number, true
    simulation.rules = {pickups=true}
    local keeper, early = join(1), join(2)
    keeper.scope = "entry"
    local first, last = ball(early,firstId), ball(early,lastId)
    tick(4)
    if number == 14 then
        local reign = keeper.room.progress.reign1
        assert(not reign.receive(keeper.room, keeper.seats, "join", "T1 1 reign1 1 1"), "accepted console as orb")
    end
    first:touch()
    tick(4)
    early.blocked = true
    last:touch()
    tick(4)
    early.sync.clear(true)
    early.scope, early.blocked = "return", false
    tick(10)
    early.online = false
    keeper.scope = "loading"
    tick(3)
    keeper.scope = "entry"
    local visitor = join(3)
    local left, right = ball(visitor,firstId), ball(visitor,lastId)
    tick(15)
    assert(left.uses==1 and right.uses==1, row.." lost pickups after the collector left")
    local packet
    for _, m in ipairs(simulation.sent) do
        if m.sender==1 and m.payload:match("^T1 3 %w+ %d+ "..(low | high).."$") then packet=m.payload end
    end
    assert(packet and visitor.doors==2)
    visitor.sync.clear(true)
    visitor.scope, keeper.scope = "01_02", "expert"
    tick(5)
    local fresh = join(4)
    local new = ball(fresh,firstId)
    tick(12)
    assert(new.uses==0, row.." carried over to a new chapter visit")
    local key = packet:match("^T1 3 (%w+) ")
    assert(not visitor.room.progress[key].receive(visitor.room,visitor.seats,"host",packet))
    print("PASS chapter pickups: disconnected collector, loading, replay, all left and stale packet",row)
end

-- Same-frame pickups in two clients must survive out-of-order host echoes.
-- Also cover the last overlap immediately followed by a world load.
do
    start("01_04_vr2", "/Game/Maps/Force_Push_Tutorial")
    simulation.level, simulation.progress, simulation.rules = 6, true, {pickups=true}
    local host, a, b = join(1), join(2), join(3)
    host.scope = "entry"
    local first, last = ball(a, "_2"), ball(b, "8_11")
    tick(4)
    local progress = host.room.progress
    assert(not progress.road2.receive(host.room,host.seats,"join","T1 1 road2 1 256"))
    first:touch()
    last:touch()
    -- The row can change one tick before the pre-load callback.
    b.scope = "/bp_ghostrunnergamemode_c_classic/01_04" .. simulation.map
    tick(1)
    b.sync.clear(true)
    b.scope = "return"
    tick(12)
    assert(progress.road2.flags == 129 and a.room.progress.road2.flags == 129, "lost final overlap")
    assert(a.room.progress.road2.receive(a.room,a.seats,"host","T1 2 road2 1 1"))
    assert(a.room.progress.road2.flags == 129)
    assert(not progress.road1.flags and not progress.reign1.flags)
    simulation.rules.pickups = false
    assert(not progress.road2.receive(host.room,host.seats,"join","T1 1 road2 1 4"))
    assert(progress.road2.flags == 129)
    print("PASS simultaneous chapter pickups, last overlap, delayed echo, disabled rule and invalid IDs")
end

local function vrMember(seat)
    local member = join(seat)
    local map = simulation.map:match("[^/]+$")
    member.boxes = {}
    member.script = object({class=object({name=map .. "_C"})})
    member.world.PersistentLevel.LevelScriptActor = member.script
    return member
end

local function trigger(member, number, beginId, beginAction, endId)
    local name = "TriggerBox" .. number
    local box = object({name=name, placed=true, outer=member.world.PersistentLevel,
        class=object({name="TriggerBox"}), GetActorEnableCollision=function() return true end,
        CollisionComponent={GetCollisionEnabled=function() return 1 end}})
    member.boxes[name] = box
    local prefix = "BndEvt__" .. (number == 1 and "TriggerBox_6" or name) .. "_K2Node_ActorBoundEvent_"
    local function bind(id, event, action)
        member.script[prefix .. id .. "_Actor" .. event .. "OverlapSignature__DelegateSignature"] =
            function(script, actor, pawn)
                assert(script == member.script and actor == box and pawn == member.pawn)
                action(script)
            end
    end
    bind(beginId, "Begin", function(script)
        table.insert(member.presses, number)
        beginAction(script)
    end)
    if endId then
        bind(endId, "End", function(script) script["isPlayerInTrigger" .. number] = false end)
    end
end

local function tower(seat)
    local member = vrMember(seat)
    member.keys = {}
    for id, row in ipairs({{5,5,"Cube166_889"},{8,7,"Cube182"},{10,10,"Cube186"},
            {12,12,"Cube372"},{15,15,"Cube432"}}) do
        local mesh = object({visible=true, IsVisible=function(self) return self.visible end})
        member.keys[id] = mesh
        member.script[row[3] .. "_ExecuteUbergraph_damian_vr4_RefProperty"] = object({SM_Key_Case=mesh})
        trigger(member, row[1], row[2], function() mesh.visible = false end)
    end
    return member
end
start("00_02_vr1", "/Game/Maps/damian_vr4")
local runner, follower = tower(1), tower(2)
tick(5)
assert(simulation.lookups == 0 and #simulation.sent == 0)
simulation.rules, simulation.duplicate = {collisions=true}, true
follower.scope = simulation.scope:gsub("_classic/", "_expert/")
tick(5)
assert(simulation.lookups == 5 and not follower.sync.receive(1, "T1 2 p1_to_2 p2_to_1 classic_00_02_vr1 1 1 1.1"))
for _, mesh in ipairs(runner.keys) do mesh.visible = false end
tick(2)
for _, mesh in ipairs(runner.keys) do mesh.removed = true end
follower.scope = nil
local third = tower(3)
third.keys[3].visible = false
tick(15)
assert(table.concat(follower.presses, ",") == "5,8,10,12,15")
assert(table.concat(third.presses, ",") == "5,8,12,15")
assert(#runner.presses == 0 and #runner.logs + #follower.logs + #third.logs == 0)
assert(simulation.scans == 0 and simulation.lookups == 15)
print("PASS classic tower: five keys, destroyed meshes, late peer, duplicate, expert and disabled isolation")

local function bricks(seat)
    local member = vrMember(seat)
    local script = member.script
    script.CanActivateTriggers = true
    member.positions = {}
    for id, key in ipairs({"1_1", "2", "3"}) do
        local position = {X=0,Y=0,Z=0}
        member.positions[id] = position
        script[key .. "_ExecuteUbergraph_ragis_lvl_vr9_2J_RefProperty"] =
            object({K2_GetActorLocation=function() return position end})
        script["CanActivateTrigger" .. id] = true
        trigger(member, id, ({1,5,6})[id], function(s)
            assert(s.CanActivateTriggers and not s["isPlayerInTrigger" .. id])
            s["isPlayerInTrigger" .. id], s.CanActivateTriggers = true, false
        end, ({4,7,8})[id])
    end
    return member
end
start("01_01_vr1", "/Game/Maps/ragis_lvl_vr9_2J")
simulation.rules, simulation.duplicate = {collisions=true}, true
runner, follower = bricks(1), bricks(2)
follower.script.CanActivateTriggers = false
tick(4)
for _, member in ipairs({runner, follower}) do member.script.isPlayerInTrigger3 = true end
tick(2)
for _, member in ipairs({runner, follower}) do member.script.isPlayerInTrigger3 = false end
for _, id in ipairs({1,3,1,2}) do
    local pos, axis = runner.positions[id], id == 1 and "Y" or "X"
    runner.script.CanActivateTriggers = false
    pos[axis] = 100 - pos[axis]
    tick(3)
    runner.script.CanActivateTriggers = true
    tick(1)
end
assert(#follower.presses == 0)
local late = bricks(4)
for i, id in ipairs({1,3,1,2}) do
    for _, m in ipairs({follower,late}) do m.script.CanActivateTriggers = true end
    tick(5)
    for _, m in ipairs({follower,late}) do
        assert(#m.presses == i and m.presses[i] == id and m.script["isPlayerInTrigger" .. id] == false)
        local pos, axis = m.positions[id], id == 1 and "Y" or "X"
        pos[axis] = 100 - pos[axis]
        pos.Z = pos.Z - 10
    end
    tick(3)
end
tick(10)
assert(#runner.presses == 0 and #runner.logs + #follower.logs + #late.logs == 0)
assert(#late.presses == 4 and #follower.presses == 4 and simulation.scans == 0)
print("PASS classic Climb: all three pads, busy queue, ordered reversals, duplicate, late replay and no echo")

-- The two position-aware puzzles must not replay old button presses into
-- a freshly loaded board. Use the production snapshot codec and handshake.
local vrRoot = "Steam-P2P-Round7/Scripts/"
local function track(seat)
    local member = bricks(seat)
    local sc = member.script
    local suffix = "_ExecuteUbergraph_ragis_lvl_vr9_2J_RefProperty"
    sc.MoveSpeedInverted = 400
    member.world.created = simulation.now
    for i, k in ipairs({"1_1","2","3"}) do
        local trackStops = {
            {[0]=0,800,1200,2800,1600,d=1600},
            {[0]=0,-1200,-1600,d=-1200},
            {[0]=0,1200,d=1200},
        }
        for key, distance in pairs(trackStops[i]) do
            local point = {X=0, Y=0, Z=key == "d" and -400 * i or 0}
            point[i == 1 and "Y" or "X"] = distance
            if i == 1 and key == 4 then point.X, point.Y = -0.002, 1599.999 end
            sc["TargetPoint" .. i .. "_" .. key .. suffix] =
                object({K2_GetActorLocation=function() return point end})
        end
        sc[k .. suffix].K2_SetActorLocation = function(_, at)
            local p = member.positions[i]
            p.X, p.Y, p.Z = at.X, at.Y, at.Z
            return true
        end
    end
    local function barrier(key)
        local actor = object({removedFromWorld=false})
        function actor:IsActorBeingDestroyed() return self.removedFromWorld end
        function actor:GetActorEnableCollision() return not self.removedFromWorld end
        function actor:K2_DestroyActor()
            assert(not self.removedFromWorld and sc.pos1locked and sc.pos2locked and sc.pos3locked)
            if self.blocked then return end
            self.removedFromWorld = true
        end
        sc[key .. suffix] = actor
        return actor
    end
    member.hazard = barrier("kill_volume7")
    member.cover = barrier("SM_VR_Puzzle_01_den2_59")
    -- The native end event only plays the effects. Both actors must already
    -- have been removed by the level's three-lock branch.
    function sc:End_Puzzle()
        assert(member.hazard.removedFromWorld and member.cover.removedFromWorld, "bridge still lethal or covered at End_Puzzle")
        member.ends = (member.ends or 0) + 1
    end
    return member
end

function gameplay:GetTimeSeconds(world) return simulation.now - world.created end
start("01_01_vr1", "/Game/Maps/ragis_lvl_vr9_2J")
simulation.rules, simulation.duplicate, simulation.syncVR = {collisions=true}, true, true
local early = track(3)
tick(3)
early.script.CanActivateTriggers = false
early.positions[3].X = 1200
tick(2)
early.script.CanActivateTriggers = true
tick(4)
local other = track(1)
other.blocked = true
tick(3)
other.blocked = false
tick(8)
assert(other.positions[3].X == 1200 and #other.presses == 0)
other.online = false
tick(2)
early.script.CanActivateTriggers = false
early.positions[1].Y = 400
tick(4)
other.visit, other.online = "retry", true
tick(4)
assert(other.positions[1].Y >= 400 and other.positions[1].Y < 800)
assert(not other.script.CanActivateTriggers and #other.presses == 0)
local sample
for _, sent in ipairs(simulation.sent) do
    if sent.sender == 3 and sent.payload:find(" vr1 ", 1, true) then sample = sent.payload end
end
assert(sample and not sample:find("[^%w_%. ]"))
assert(not other.sync.receive(3, sample:gsub("retry","old"), 1, other.room))
assert(not other.sync.receive(3, sample:gsub(" vr1 .*"," vr1 100 1 0 1 99999 0 12000 1 0 0"), 1, other.room))
early.positions[1].Y = 800
early.script.CanActivateTriggers = true
tick(12)
assert(other.positions[1].Y == 800 and other.script.CanActivateTriggers)
assert(other.sync.receive(3, sample, 1, other.room))
tick(3)
assert(other.positions[1].Y == 800 and #early.presses + #other.presses == 0)
simulation.rules.collisions = false
tick(2)
assert(not other.sync.receive(3, sample, 1, other.room))
local slider = dofile(vrRoot .. "vr_bricks.lua")
assert(slider.decode({7000,16000,0,1,0,0}).goal == 12000)
assert(slider.decode({20000,0,12000,2,0,0}).goal == 16000)
assert(slider.decode({16000,3000,12000,3,0,40}).goal == 12000)
assert(slider.decode({16000,12000,12000,2500,0,0}) == nil)
local blocked = assert(slider.decode({24000,0,12000,2,0,32}))
assert(slider.apply(other.script, blocked, 3))
assert(other.positions[1].X == -0.002 and other.positions[1].Y == 1599.999)
local finish = assert(slider.decode({16000,12000,12000,0,2500,56}))
assert(not slider.apply(other.script, finish, 0) and other.positions[3].Z == -750)
assert(other.hazard.removedFromWorld and other.cover.removedFromWorld and other.ends == 1, "inherited descent still lethal")
assert(slider.apply(other.script, finish, 1.5) and other.positions[3].Z == -1200 and other.ends == 1)
assert(not slider.decode({16000,12000,12000,0,4000,40}), "unlocked from partial locks")
assert(not slider.decode({16000,3000,12000,3,0,0}), "unlocked from a turn without the other locks")
local panels = dofile(vrRoot .. "vr_panels.lua")
local linked = assert(panels.decode({9000,9000,9000,9000,31500,9000,22500,22500,15}))
assert(linked.duration == 1 and linked.target[2] == 270 and linked.target[8] == 270 and linked.target[4] == 360)
assert(not panels.decode({9000,9000,9000,9000,36000,9000,22500,22500,15}))
print("PASS VR board snapshots: reconnect, blocked send, duplicate, stale visit, bounds, blockers, drop and linked wrap")

-- Two residents can send the same revision at slightly different phases.
-- A third player must continue once, including across retransmission.
local function startTracks()
    start("01_01_vr1", "/Game/Maps/ragis_lvl_vr9_2J")
    simulation.rules, simulation.syncVR = {collisions=true}, true
    local a, b = track(1), track(2)
    a.unpaired, b.unpaired = true, true
    tick(4)
    return a, b
end
local function move(member, id, distance)
    member.script.CanActivateTriggers = false
    member.positions[id][id == 1 and "Y" or "X"] = distance
end
local first, second = startTracks()
move(first, 1, 880)
move(second, 1, 800)
tick(2)
first.unpaired, second.unpaired = false, false
local third = track(3)
tick(6)
local lastY = third.positions[1].Y
assert(lastY >= 800)
for _ = 1, 65 do
    tick(1)
    assert(third.positions[1].Y >= lastY)
    lastY = third.positions[1].Y
end
assert(lastY == 2800 and #third.presses == 0)
first, second = startTracks()
move(first, 1, 2800)
move(second, 3, 1200)
tick(2)
first.script.CanActivateTriggers, second.script.CanActivateTriggers = true, true
first.unpaired, second.unpaired = false, false
tick(9)
assert(first.positions[1].Y == 2800 and second.positions[1].Y == 2800 and second.positions[3].X == 0)
assert(#first.presses + #second.presses == 0)
-- Both remaining players have already followed the original host. A new
-- visit with conflicting local turns must still elect one board.
first, second = startTracks()
first.unpaired, second.unpaired = false, false
third = track(3)
tick(10)
first.online = false
second.unpaired, third.unpaired = true, true
tick(2)
move(second, 1, 2800)
move(third, 3, 1200)
tick(2)
second.script.CanActivateTriggers, third.script.CanActivateTriggers = true, true
second.unpaired, third.unpaired = false, false
second.visit, third.visit = "retry2", "retry3"
tick(10)
assert(second.positions[1].Y == 2800 and third.positions[1].Y == 2800 and third.positions[3].X == 0)

first, second = startTracks()
move(first, 1, 400)
tick(2)
first.unpaired, second.unpaired = false, false
local block = second.script["1_1_ExecuteUbergraph_ragis_lvl_vr9_2J_RefProperty"]
local write = block.K2_SetActorLocation
block.K2_SetActorLocation = function()
    block.K2_SetActorLocation = write
    return false
end
tick(10)
assert(second.positions[1].Y >= 400 and second.positions[1].Y < 2800)
simulation.rules.collisions = false
tick(1)
assert(second.positions[1].Y == 2800 and second.script.CanActivateTriggers)
-- An identical default offer from another late entrant cannot supersede
-- the board already in place when the resident started sampling.
start("01_01_vr1", "/Game/Maps/ragis_lvl_vr9_2J")
simulation.rules, simulation.syncVR = {collisions=true}, true
third = track(3)
third.positions[3].X = 1200
tick(10)
first, second = track(1), track(2)
tick(10)
assert(first.positions[3].X == 1200 and second.positions[3].X == 1200)

-- A live turn received during bootstrap needs the snapshot's blockers.
first, second = startTracks()
move(first, 3, 1200)
tick(2)
first.script.CanActivateTriggers = true
first.unpaired, second.unpaired = false, false
tick(2)
second.blocked = true
tick(1)
move(first, 1, 400)
tick(3)
assert(#second.presses == 0)
second.blocked = false
tick(5)
assert(second.positions[3].X == 1200 and #second.presses == 1 and second.presses[1] == 1)
-- A failed later frame has already merged the source revision. Retry
-- from that source even if the receiver has been in the level longer.
first, second = startTracks()
second.world.created = simulation.now
move(second, 1, 400)
tick(2)
first.unpaired, second.unpaired = false, false
tick(6)
assert(first.positions[1].Y >= 400)
block = first.script["1_1_ExecuteUbergraph_ragis_lvl_vr9_2J_RefProperty"]
write = block.K2_SetActorLocation
block.K2_SetActorLocation = function()
    block.K2_SetActorLocation = write
    return false
end
second.positions[1].Y = 2800
second.script.CanActivateTriggers = true
tick(10)
assert(first.positions[1].Y == 2800 and first.script.CanActivateTriggers)
move(second, 3, 1200)
tick(6)
assert(#first.presses == 1 and first.presses[1] == 3)
print("PASS VR multi-peer single continuation, divergent visits, native write retry and interrupted move")

-- A late player sees the completed bridge after the solver has travelled on.
do
    local function travel(member, scope)
        member.sync.clear(true)
        member.visit = member.visit .. "x"
        member.scope = scope
    end
    local function nativeSolve(member)
        local sc = member.script
        sc.CanActivateTriggers = false
        sc.pos1locked, sc.pos2locked, sc.pos3locked = true, true, true
        member.positions[1].Y, member.positions[2].X, member.positions[3].X = 1600, -1200, 1200
        for i, point in ipairs(member.positions) do point.Z = -400 * i end
        member.hazard:K2_DestroyActor()
        member.cover:K2_DestroyActor()
        sc:End_Puzzle()
    end
    start("01_01_vr1", "/Game/Maps/ragis_lvl_vr9_2J")
    simulation.rules, simulation.syncVR = {collisions=true}, true
    simulation.progress = true
    local solver, entrant = track(1), track(2)
    travel(entrant, "01_01")
    tick(4)
    nativeSolve(solver)
    tick(4)
    travel(solver, "loading")
    travel(entrant, "loading")
    tick(3)
    travel(solver, "01_01_vr2")
    tick(3)
    entrant.cover.blocked = true
    travel(entrant, nil)
    tick(3)
    assert(entrant.hazard.removedFromWorld and not entrant.ends and not entrant.cover.removedFromWorld)
    entrant.dead = true
    tick(2)
    entrant.cover.blocked = nil
    entrant.dead = false
    tick(20)
    assert(entrant.ends == 1 and entrant.positions[3].Z == -1200, "late VR1 entrant missed the completed bridge after travel to VR2")
    assert(entrant.positions[1].Z == -400 and entrant.positions[2].Z == -800 and #entrant.presses == 0)
    entrant.dead = true
    tick(2)
    entrant.dead = false
    tick(8)
    assert(entrant.ends == 1 and entrant.hazard.removedFromWorld and entrant.cover.removedFromWorld, "respawn repeated bridge effects")
    travel(solver, "menu")
    travel(entrant, "01_01_bis")
    tick(4)
    local latePlayer = track(3)
    tick(12)
    assert(latePlayer.ends == 1 and latePlayer.positions[3].Z == -1200)
    travel(entrant, "expert")
    travel(latePlayer, "01_02")
    simulation.count = 4
    tick(4)
    assert(solver.room.progress.climb.flags)
    simulation.count = 3
    tick(8)
    assert(not solver.room.progress.climb.flags and not entrant.room.progress.climb.flags and not latePlayer.room.progress.climb.flags)
    local fresh = track(4)
    tick(8)
    assert(not fresh.ends and fresh.positions[3].Z == 0 and fresh.hazard:GetActorEnableCollision() and fresh.cover:GetActorEnableCollision())

    -- A guest can also finish while the host is still outside VR1.
    start("01_01_vr1", "/Game/Maps/ragis_lvl_vr9_2J")
    simulation.rules, simulation.syncVR, simulation.progress = {collisions=true}, true, true
    entrant, solver = track(1), track(2)
    travel(entrant, "01_01")
    tick(4)
    solver.blocked = true
    nativeSolve(solver)
    tick(4)
    travel(solver, "01_01_vr2")
    solver.blocked = false
    tick(16)
    local report
    for _, message in ipairs(simulation.sent) do
        if message.sender == 2 and message.payload:find("climb") then report = message.payload end
    end
    assert(report and entrant.room.progress.climb.flags)
    solver.online = false
    travel(entrant, nil)
    tick(8)
    assert(entrant.ends == 1 and entrant.positions[3].Z == -1200)
    travel(entrant, "01_02")
    tick(5)
    solver.online = true
    tick(5)
    assert(not entrant.room.progress.climb.receive(entrant.room, entrant.seats, "join", report))
    assert(not entrant.room.progress.climb.flags and not solver.room.progress.climb.flags)
    print("PASS Climb bridge: VR2, simultaneous load, guest solve, retry, solo, late member, exit, stale report")

    start("01_01_vr1", "/Game/Maps/ragis_lvl_vr9_2J")
    simulation.rules, simulation.syncVR, simulation.progress = {collisions=true}, true, true
    solver, entrant = track(1), track(2)
    tick(4)
    assert(not slider.apply(solver.script, assert(slider.decode({16000,12000,12000,0,3000,59})), 0))
    tick(2)
    assert(not solver.room.progress.climb.flags, "saved before descent finished")
    assert(slider.apply(solver.script, assert(slider.decode({16000,12000,12000,0,4000,59})), 0))
    tick(5)
    assert(not entrant.ends and not entrant.script.CanActivateTriggers, "overwrote a native move")
    entrant.script.CanActivateTriggers = true
    tick(25)
    assert(entrant.ends == 1)
    local checkpoint = #simulation.sent
    tick(100)
    for i = checkpoint + 1, #simulation.sent do
        assert(not simulation.sent[i].payload:find(" vrget"), "polling after bridge completed")
    end
    travel(solver, "menu")
    travel(entrant, "menu")
    solver.blocked = true
    tick(4)
    assert(not solver.room.progress.climb.flags and entrant.room.progress.climb.waiting)
    solver.blocked = false
    travel(entrant, "01_01_vr2")
    tick(5)
    assert(not entrant.room.progress.climb.flags and not entrant.room.progress.climb.waiting)
    print("PASS Climb descent, idle sync, missed clear and new run")

    -- Steam updates the sequence row before replacing the old world.
    local function leaveBridge(member)
        member.scope = "/bp_ghostrunnergamemode_c_classic/01_01_vr2" .. simulation.map
        tick(2)
        travel(member, "loading")
        tick(3)
        travel(member, "01_01_vr2")
        tick(4)
    end

    local function bridgeVisitors(leader)
        start("01_01_vr1", "/Game/Maps/ragis_lvl_vr9_2J")
        simulation.rules, simulation.syncVR, simulation.progress = {collisions=true}, true, true
        local early, late = track(leader), track(3 - leader)
        travel(late, "01_01")
        tick(4)
        return early, late
    end

    do
        local aligned, observer = bridgeVisitors(1)
        local record = aligned.room.progress.climb
        assert(not record.receive(aligned.room, aligned.seats, "join", "T1 1 climb 1 40"))
        assert(not record.receive(aligned.room, aligned.seats, "join", "T1 1 climb 1 b1p16000p12000p12000p0p4000p40"))
        aligned.positions[1].Y, aligned.positions[2].X, aligned.positions[3].X = 1600, -1200, 1200
        for i, point in ipairs(aligned.positions) do point.Z = -400 * i end
        tick(3)
        assert(not record.flags, "coordinates alone unlocked a bridge")
        aligned.script.pos1locked, aligned.script.pos2locked, aligned.script.pos3locked = true, true, true
        aligned.script.CanActivateTriggers = false
        tick(3)
        leaveBridge(aligned)
        travel(observer, nil)
        tick(15)
        assert(not record.flags and not record.pose and observer.hazard:GetActorEnableCollision() and observer.cover:GetActorEnableCollision())
        print("PASS Climb native passage, missing locks, lethal aligned pose, retry and respawn")
    end

    do
        local solver, late = bridgeVisitors(1)
        nativeSolve(solver)
        leaveBridge(solver)
        assert(solver.room.progress.climb.flags == 56, "lost the solved state on the last frame")
        travel(late, nil)
        tick(10)
        assert(late.ends == 1 and late.positions[3].Z == -1200)

        solver, late = bridgeVisitors(2)
        solver.positions[1].Y, solver.positions[3].X = 1600, 1200
        solver.script.pos1locked, solver.script.pos3locked = true, true
        tick(3)
        move(solver, 2, -400)
        tick(2)
        leaveBridge(solver)
        travel(late, nil)
        tick(15)
        assert(not late.ends and late.hazard:GetActorEnableCollision() and late.cover:GetActorEnableCollision())
        tick(10)
        assert(late.ends == 1 and late.positions[1].Z < 0 and late.positions[1].Z > -400)
        tick(45)
        assert(late.ends == 1 and late.room.progress.climb.flags == 56)
        print("PASS Climb final-frame departure and final inherited turn opens once at descent")
    end

    do
        local host, guest = bridgeVisitors(1)
        local record = host.room.progress.climb
        assert(not slider.apply(host.script, assert(slider.decode({16000,12000,12000,0,1500,56})), 0))
        tick(2)
        leaveBridge(host)
        assert(record.pose and record.pose.values[5] == 1500)
        -- A different visitor reports a newer revision of an earlier turn.
        assert(not record.receive(host.room, host.seats, "join", "T1 1 climb 1 b2p8000p0p12000p0p0p32"))
        assert(not record.receive(host.room, host.seats, "join", "T1 1 climb 1 b2p16000p12000p12000p0p500p56"))
        record.depart({8000,0,12000,0,0,32})
        assert(record.pose.values[5] == 1500)
        travel(guest, nil)
        tick(35)
        assert(guest.ends == 1 and record.flags == 56)
        print("PASS Climb confirmed descent survives concurrent departures")
    end

    do
        local function duringDescent(delay)
            local host, late = bridgeVisitors(1)
            host.blocked = delay
            assert(not slider.apply(host.script, assert(slider.decode({16000,12000,12000,0,1500,56})), 0))
            tick(2)
            leaveBridge(host)
            assert(host.room.progress.climb.pose.wire == "b1p16000p12000p12000p0p1500p56")
            travel(late, nil)
            return host, late
        end

        local function checkPassage(late, reason)
            assert(late.positions[3].Z == -1200 and not late.hazard:GetActorEnableCollision()
                and not late.cover:GetActorEnableCollision() and late.ends == 1
                and late.room.progress.climb.flags == 56, reason)
        end

        for _, barrier in ipairs({"hazard", "cover"}) do
            local host, late = duringDescent(false)
            late[barrier].blocked = true
            tick(3)
            late.dead = true
            tick(2)
            assert(late[barrier]:GetActorEnableCollision() and not late.room.progress.climb.flags)
            late[barrier].blocked, late.dead = nil, false
            tick(120)
            checkPassage(late, "respawn lost the inherited unlock of " .. barrier)
            assert(host.room.progress.climb.flags == 56)
        end

        local host, late = duringDescent(false)
        tick(3)
        host.room.progress.climb.depart({16000,12000,12000,0,3000,56})
        tick(60)
        checkPassage(late, "a newer descent repeated the same unlock")

        host, late = bridgeVisitors(1)
        host.positions[1].Y, host.positions[3].X = 1600, 1200
        host.script.pos1locked, host.script.pos3locked = true, true
        tick(3)
        move(host, 2, -400)
        tick(2)
        leaveBridge(host)
        late.hazard.blocked = true
        travel(late, nil)
        tick(25)
        late.dead = true
        tick(2)
        late.hazard.blocked, late.dead = nil, false
        tick(120)
        checkPassage(late, "respawn lost an inherited final horizontal move")

        host, late = duringDescent(true)
        tick(4)
        move(late, 3, 1200)
        tick(2)
        late.script.pos3locked, late.script.CanActivateTriggers = true, true
        tick(4)
        assert(not late.room.progress.climb.pose and late.hazard:GetActorEnableCollision())
        host.blocked = false
        tick(120)
        checkPassage(late, "a local turn hid the delayed descent")
        print("PASS Climb inherited unlock survives respawn and a local turn before confirmation")
    end

    do
        local function awaitingHost()
            local host, guest = bridgeVisitors(1)
            move(host, 3, 1200)
            host.script.CanActivateTriggers, host.script.pos3locked = true, true
            tick(4)
            leaveBridge(host)
            assert(host.room.progress.climb.pose.wire == "b1p0p0p12000p0p0p32")
            host.blocked = true
            travel(guest, "menu")
            tick(4)
            travel(guest, nil)
            tick(4)
            assert(guest.room.progress.climb.waiting)
            nativeSolve(guest)
            leaveBridge(guest)
            return host, guest
        end
        local host, guest = awaitingHost()
        host.blocked = false
        tick(120)
        assert(host.room.progress.climb.flags == 56 and guest.room.progress.climb.flags == 56
            and not host.room.progress.climb.pose and not guest.room.progress.climb.pose,
            "the host's partial pose hid a final-frame solve")

        host, guest = awaitingHost()
        travel(host, "menu")
        travel(guest, "menu")
        tick(5)
        travel(guest, "01_01")
        tick(4)
        assert(not guest.room.progress.climb.receive(guest.room, guest.seats, "host", "T1 2 climb 1 56"))
        host.blocked = false
        tick(120)
        assert(not guest.room.progress.climb.waiting and not guest.room.progress.climb.flags
            and not host.room.progress.climb.flags and not guest.room.progress.climb.pose)
        print("PASS Climb waiting final-frame solve supersedes partial progress only in the same visit")
    end

    local early, late = bridgeVisitors(1)
    move(early, 1, 420)
    tick(2)
    leaveBridge(early)
    travel(late, nil)
    tick(1)
    assert(late.positions[1].Y == 420 and not late.script.CanActivateTriggers, "VR1 lost the last moving pose on VR2 travel")
    tick(65)
    assert(late.positions[1].Y == 2800 and late.script.CanActivateTriggers and not late.ends)
    assert(#late.presses == 0 and not late.room.progress.climb.flags)
    travel(early, "menu")
    tick(4)
    local newcomer = track(3)
    tick(15)
    assert(newcomer.positions[1].Y == 2800, "an old chapter snapshot replaced a live resident")
    travel(late, "menu")
    travel(newcomer, "menu")
    tick(6)
    assert(not early.room.progress.climb.pose and not late.room.progress.climb.pose)
    assert(not early.room.progress.climb.receive(early.room, early.seats, "join", "T1 1 climb 1 b1p4200p0p0p1p0p0"))

    early, late = bridgeVisitors(2)
    assert(not slider.apply(early.script, assert(slider.decode({16000,12000,12000,0,2100,56})), 0))
    tick(3)
    early.blocked = true
    leaveBridge(early)
    assert(not late.room.progress.climb.flags and not late.room.progress.climb.pose)
    early.blocked = false
    tick(10)
    travel(late, nil)
    tick(1)
    assert(late.positions[1].Z == -210 and late.positions[2].Z == -420 and late.positions[3].Z == -630)
    tick(30)
    assert(late.ends == 1 and late.positions[3].Z == -1200 and late.room.progress.climb.flags == 56)
    assert(not late.room.progress.climb.pose and not early.room.progress.climb.pose)
    assert(not late.room.progress.climb.receive(late.room, late.seats, "join", "T1 1 climb 1 b2p4200p0p0p1p0p0"))
    assert(late.room.progress.climb.flags == 56)

    early, late = bridgeVisitors(2)
    move(early, 3, 1200)
    early.script.CanActivateTriggers = true
    early.script.pos3locked = true
    tick(4)
    travel(early, "01_01_vr2")
    tick(10)
    travel(late, nil)
    tick(6)
    assert(late.positions[3].X == 1200 and late.script.pos3locked and late.script.CanActivateTriggers)
    assert(not late.ends and #late.presses == 0)
    assert(not late.room.progress.climb.receive(late.room, late.seats, "join", "T1 1 climb 1 b2p80000p0p0p1p0p0"))
    move(late, 1, 400)
    tick(3)
    leaveBridge(late)
    local freshArrival = track(3)
    tick(30)
    assert(freshArrival.positions[1].Y == 800 and freshArrival.positions[3].X == 1200)
    assert(not freshArrival.ends and freshArrival.script.CanActivateTriggers)
    -- A second visitor can leave during continuation. The next person must
    -- start at that later position, not replay the first visitor's motion.
    early, late = bridgeVisitors(1)
    move(early, 1, 500)
    tick(2)
    leaveBridge(early)
    travel(late, nil)
    tick(10)
    local midway = late.positions[1].Y
    assert(midway > 500 and midway < 2800)
    leaveBridge(late)
    local thirdVisitor = track(3)
    tick(3)
    assert(thirdVisitor.positions[1].Y >= midway, "lost progress when departing during continuation")

    -- A native write may fail partway through the remaining movement.
    early, late = bridgeVisitors(1)
    move(early, 1, 600)
    tick(2)
    leaveBridge(early)
    travel(late, nil)
    tick(3)
    local block = late.script["2_ExecuteUbergraph_ragis_lvl_vr9_2J_RefProperty"]
    local write = block.K2_SetActorLocation
    block.K2_SetActorLocation = function()
        block.K2_SetActorLocation = write
        return false
    end
    tick(75)
    assert(late.positions[1].Y == 2800 and late.script.CanActivateTriggers, "checkpoint did not retry a partial move")

    -- Two departures can be queued before the first retry reaches the host.
    early, late = bridgeVisitors(2)
    early.blocked = true
    move(early, 1, 600)
    tick(2)
    leaveBridge(early)
    travel(early, nil)
    early.positions[1].Y = 2800
    early.script.CanActivateTriggers = true
    tick(3)
    leaveBridge(early)
    early.blocked = false
    tick(12)
    travel(late, nil)
    tick(3)
    assert(late.positions[1].Y == 2800, "guest retry lost the latest of two exits")
    print("PASS Climb VR2 departure: moving, descent, static, blockers, retry, live resident and chapter reset")

    -- A newer guest report can arrive after another visitor has already
    -- inherited an older stop. Leaving again must not publish that stale stop.
    early, late = bridgeVisitors(1)
    move(early, 3, 1200)
    early.script.pos3locked = true
    early.script.CanActivateTriggers = true
    tick(3)
    leaveBridge(early)
    travel(late, nil)
    tick(5)
    late.blocked = true
    move(late, 1, 800)
    tick(2)
    late.script.CanActivateTriggers = true
    tick(2)
    leaveBridge(late)
    thirdVisitor = track(3)
    tick(6)
    assert(thirdVisitor.positions[3].X == 1200 and thirdVisitor.positions[1].Y == 0)
    late.blocked = false
    tick(15)
    assert(thirdVisitor.positions[1].Y == 800, "late pose ignored after old inheritance")
    leaveBridge(thirdVisitor)
    assert(early.room.progress.climb.pose.values[1] == 8000, "old inheritance overwrote newer pose")

    thirdVisitor.positions[1].Y, thirdVisitor.positions[3].X = 0, 0
    travel(thirdVisitor, nil)
    tick(4)
    assert(thirdVisitor.positions[1].Y == 800)
    move(thirdVisitor, 1, 400)
    tick(2)
    assert(thirdVisitor.room.progress.climb.receive(thirdVisitor.room, thirdVisitor.seats, "host", "T1 3 climb 1 b3p8000p0p12000p0p0p32"))
    move(thirdVisitor, 1, 0)
    tick(2)
    thirdVisitor.script.CanActivateTriggers = true
    tick(3)
    leaveBridge(thirdVisitor)
    tick(10)
    assert(early.room.progress.climb.pose.values[1] == 0, "new local turn lost after delayed offer")

    early, late = bridgeVisitors(2)
    travel(early, "menu")
    tick(4)
    late.blocked = true
    travel(early, nil)
    tick(4)
    move(early, 1, 500)
    tick(3)
    leaveBridge(early)
    late.blocked = false
    tick(80)
    travel(late, nil)
    tick(15)
    assert(late.positions[1].Y > 500, "departure lost during delayed host confirmation")

    early, late = bridgeVisitors(1)
    move(early, 1, 420)
    tick(2)
    move(early, 1, 460)
    leaveBridge(early)
    travel(late, nil)
    tick(1)
    assert(late.positions[1].Y == 460, "last step between samples lost")
    early, late = bridgeVisitors(1)
    move(early, 1, 40)
    leaveBridge(early)
    travel(late, nil)
    tick(1)
    assert(late.positions[1].Y == 40, "first movement at exit lost")
    print("PASS Climb late revision, delayed host confirmation and final sample")

    -- An empty bootstrap from another new arrival carries no progress.
    early, late = bridgeVisitors(1)
    move(early, 3, 1200)
    early.script.CanActivateTriggers = true
    early.script.pos3locked = true
    tick(3)
    leaveBridge(early)
    local left, right = track(3), track(4)
    tick(100)
    assert(left.positions[3].X == 1200 and right.positions[3].X == 1200, "simultaneous empty visitors blocked restoration")

    -- The guest continued the same motion further while its offer was blocked.
    early, late = bridgeVisitors(1)
    move(early, 1, 420)
    tick(2)
    leaveBridge(early)
    travel(late, nil)
    tick(45)
    late.blocked = true
    leaveBridge(late)
    thirdVisitor = track(3)
    tick(4)
    late.blocked = false
    tick(7)
    assert(thirdVisitor.positions[1].Y >= 2180, "older moving snapshot continued after newer report")
    leaveBridge(thirdVisitor)
    assert(early.room.progress.climb.pose.values[1] >= 21800, "inherited movement rewound the newer report")
    print("PASS Climb simultaneous arrivals and newer moving offer")

    -- A delayed report of the same move must never pull the next player
    -- backwards. Both visitors continue from the first departure.
    early, late = bridgeVisitors(1)
    move(early, 1, 420)
    tick(2)
    leaveBridge(early)
    travel(late, nil)
    tick(6)
    late.blocked = true
    leaveBridge(late)
    thirdVisitor = track(3)
    tick(35)
    late.blocked = false
    for _ = 1, 40 do
        local previous = thirdVisitor.positions[1].Y
        tick(1)
        assert(thirdVisitor.positions[1].Y >= previous, "same motion rewound on delayed revision")
    end
    assert(thirdVisitor.positions[1].Y == 2800)
    assert(slider.ahead({16000,12000,12000,0,2200,56}, slider.decode({16000,12000,12000,0,900,56})))
    assert(not slider.ahead({16000,12000,12000,0,900,56}, slider.decode({16000,12000,12000,0,2200,56})))
    print("PASS Climb delayed motion monotonicity")

    -- After all seats leave, the host's reset may arrive after delayed
    -- progress from the old epoch. Even guests with only "open" must fence it.
    for _, known in ipairs({true, false}) do
        early, late = bridgeVisitors(1)
        early.blocked = not known
        move(early, 3, 1200)
        early.script.CanActivateTriggers = true
        early.script.pos3locked = true
        tick(4)
        leaveBridge(early)
        early.blocked = true
        travel(early, "menu")
        travel(late, "menu")
        tick(5)
        travel(late, nil)
        tick(2)
        assert(not late.room.progress.climb.receive(late.room, late.seats, "host", "T1 2 climb 1 b1p0p0p12000p0p0p32"))
        early.blocked = false
        tick(65)
        assert(late.positions[3].X == 0 and not late.room.progress.climb.pose)
        leaveBridge(late)
        assert(not early.room.progress.climb.pose)
    end
    print("PASS Climb stale host pose before a new epoch announcement")

    -- A reset received while everyone is in the menu is valid for the next
    -- run. Do not fence off the fresh epoch just because the menu stays open.
    early, late = bridgeVisitors(1)
    travel(early, "menu")
    travel(late, "menu")
    tick(10)
    travel(early, nil)
    travel(late, "01_01")
    tick(6)
    move(early, 1, 400)
    tick(2)
    leaveBridge(early)
    travel(late, nil)
    tick(4)
    assert(late.positions[1].Y >= 400, "new epoch rejected after menu")

    early, late = bridgeVisitors(2)
    travel(early, "menu")
    tick(4)
    late.blocked = true
    travel(early, nil)
    tick(4)
    move(early, 1, 500)
    tick(3)
    leaveBridge(early)
    travel(early, "menu")
    tick(6)
    late.blocked = false
    tick(80)
    travel(late, nil)
    tick(15)
    assert(late.positions[1].Y > 500, "new pose lost on guest exit while host stayed in chapter")
    print("PASS Climb next visit and pending guest report with host still present")

end

-- A Breathe room finishes independently, even while its neighbor is turning.
do
    local function makeBoard(seat)
        local member = join(seat)
        local sc = object({Small1Connected=false, Small2Connected=false, Small3Connected=false,
            IsRoom1Complete=false, IsRoom2Complete=false})
        member.world.PersistentLevel.LevelScriptActor = sc
        member.world.created = simulation.now
        local suffix = "_ExecuteUbergraph_ragis_lvl_vr10_6_RefProperty"
        local angles = {0,0,0,0,270,0,180,180}
        local keys = {}
        for i, id in ipairs({7,3,5,12,4,11,2,8}) do
            local panel = object()
            function panel:GetActorForwardVector()
                local a = math.rad(angles[i])
                return {X=math.cos(a), Z=math.sin(a)}
            end
            function panel:K2_SetActorRotation(rotation)
                if member.fail == i then return false end
                angles[i] = rotation.Pitch
                return true
            end
            sc["BP_Panel_Type_" .. id .. suffix] = panel
        end
        for i, key in ipairs({"AccessPoint2","AccessPoint4","AccessPoint5","AccessPoint6","AccessPointNew_2"}) do
            keys[i] = console(member, key, i == 5 and "AccessPointNew" or "AccessPoint")
            sc[key .. suffix] = keys[i]
        end
        function sc:SwitchAllPanelsOff() end
        function sc:ActivateGenerators()
            self.IsRoom1Complete = angles[1] == 90 and angles[2] == 90 and angles[3] == 90
            self.IsRoom2Complete = angles[4] == 90 and angles[5] == 270 and angles[6] == 90
                and angles[7] == 90 and angles[8] == 0
        end
        member.script, member.angles, member.keys = sc, angles, keys
        return member
    end
    local function travel(member, scope)
        member.sync.clear(true)
        member.visit = member.visit .. "x"
        member.scope = scope
    end
    start("01_03_vr1", "/Game/Maps/ragis_lvl_vr10_6")
    simulation.level, simulation.syncVR, simulation.progress = 5, true, true
    simulation.rules = {consoles=true, collisions=false}
    local host, guest = makeBoard(1), makeBoard(2)
    travel(host, "01_03")
    tick(5)
    local saved = host.room.progress
    assert(not saved.climb and not saved.breathe1.flags and not saved.breathe2.flags)
    guest.angles[1], guest.angles[2], guest.angles[3], guest.angles[7] = 90,90,90,225
    guest.script:ActivateGenerators()
    tick(5)
    assert(saved.breathe1.flags == 21 and not saved.breathe2.flags)
    travel(guest, "01_03_bis")
    host.angles[5] = 45
    travel(host, nil)
    tick(5)
    assert(host.angles[1] == 0 and host.angles[5] == 45)
    host.angles[5], host.fail = 90, 2
    tick(3)
    assert(not host.script.IsRoom1Complete)
    host.fail, host.angles[5] = nil, 135
    tick(5)
    assert(host.angles[5] == 135 and not host.script.IsRoom1Complete)
    host.angles[5] = 180
    tick(5)
    assert(host.script.IsRoom1Complete and host.angles[5] == 180 and not host.script.IsRoom2Complete)
    assert(not host.keys[1].IsWorking and not host.keys[5].IsWorking and host.keys[2].IsWorking)
    host.angles[4],host.angles[5],host.angles[6],host.angles[7],host.angles[8] = 90,270,90,90,0
    host.script:ActivateGenerators()
    tick(5)
    assert(saved.breathe2.flags == 468)
    travel(host, "menu")
    tick(4)
    local late = makeBoard(3)
    tick(8)
    assert(late.script.IsRoom1Complete and late.script.IsRoom2Complete and #late.presses == 0)
    for _, button in ipairs(late.keys) do assert(not button.IsWorking) end
    travel(guest, "01_02")
    travel(late, "loading")
    tick(3)
    assert(saved.breathe1.flags and saved.breathe2.flags)
    travel(late, "expert")
    tick(4)
    assert(not saved.breathe1.flags and not saved.breathe2.flags)
    local nextRun = makeBoard(4)
    tick(6)
    assert(not nextRun.script.IsRoom1Complete and not nextRun.script.IsRoom2Complete)
    assert(not saved.breathe2.receive(host.room, host.seats, "4", "T1 1 breathe2 1 468"))
    assert(not saved.breathe2.receive(host.room, host.seats, "4", "T1 1 breathe2 2 1024"))
    print("PASS Breathe: partial, mid-turn, failed write retry, host and guest, BIS, late seat, exit, stale record")

    start("01_03_vr1", "/Game/Maps/ragis_lvl_vr10_6")
    simulation.level, simulation.syncVR, simulation.progress = 5, true, true
    simulation.rules = {consoles=true}
    host, guest = makeBoard(1), makeBoard(2)
    travel(host, "01_03")
    tick(5)
    saved = host.room.progress
    host.blocked = true
    travel(host, "menu")
    travel(guest, "menu")
    tick(5)
    travel(guest, nil)
    tick(3)
    guest.angles[1], guest.angles[2], guest.angles[3] = 90,90,90
    guest.script:ActivateGenerators()
    tick(4)
    travel(guest, "01_03_bis")
    host.blocked = false
    tick(70)
    assert(saved.breathe1.flags == 21 and guest.room.progress.breathe1.flags == 21)
    late = makeBoard(3)
    tick(5)
    assert(late.script.IsRoom1Complete)
    print("PASS Breathe: fresh local completion survives delayed epoch announcement after leaving VR")

    -- In-range angles which the Blueprint does not accept must not stall either side.
    travel(late, "01_03")
    travel(host, nil)
    host.angles[7] = 90
    assert(saved.breathe2.receive(host.room, host.seats, "join", "T1 1 breathe2 2 0"))
    tick(5)
    assert(host.script.IsRoom1Complete and not host.script.IsRoom2Complete)
    assert(host.angles[7] == 90 and not saved.breathe2.flags)
    assert(not saved.breathe2.receive(host.room, host.seats, "join", "T1 1 breathe2 2 0"))
    host.angles[4],host.angles[5],host.angles[6],host.angles[8] = 90,270,90,0
    host.script:ActivateGenerators()
    tick(6)
    assert(saved.breathe2.flags == 468 and guest.room.progress.breathe2.flags == 468)
    print("PASS Breathe: rejected angle rollback, sibling retained and later completion accepted")

    start("01_03_vr1", "/Game/Maps/ragis_lvl_vr10_6")
    simulation.level, simulation.syncVR, simulation.progress = 5, true, true
    simulation.rules = {consoles=true}
    host, guest = makeBoard(1), makeBoard(2)
    travel(host, "01_03")
    tick(5)
    saved = host.room.progress
    assert(saved.breathe1.receive(host.room, host.seats, "join", "T1 1 breathe1 1 0"))
    tick(5)
    assert(not guest.room.progress.breathe1.flags)
    guest.angles[1], guest.angles[2], guest.angles[3] = 90,90,90
    guest.script:ActivateGenerators()
    tick(10)
    assert(saved.breathe1.flags == 21)
    assert(not saved.breathe1.receive(host.room, host.seats, "join", "T1 1 breathe1 1 0"))
    assert(not saved.breathe1.receive(host.room, host.seats, "join", "T1 1 breathe1 1 7r0"))
    assert(saved.breathe1.flags == 21)
    travel(guest, "01_03_bis")
    late = makeBoard(3)
    tick(5)
    assert(late.script.IsRoom1Complete)
    print("PASS Breathe: guest corrects an unverified offer while the host is outside VR")

    -- An unacknowledged completion from the previous visit must not be rebased.
    guest.blocked, host.blocked = true, true
    travel(guest, nil)
    guest.angles[4],guest.angles[5],guest.angles[6],guest.angles[7],guest.angles[8] = 90,270,90,90,0
    guest.script:ActivateGenerators()
    tick(5)
    assert(guest.room.progress.breathe2.flags == 468 and not saved.breathe2.flags)
    travel(guest, "menu")
    travel(host, "menu")
    travel(late, "menu")
    tick(4)
    travel(guest, "01_03")
    guest.blocked, host.blocked = false, false
    tick(65)
    assert(not saved.breathe2.flags and not guest.room.progress.breathe2.flags)
    print("PASS Breathe: unacknowledged previous result discarded on full departure")

    local function visitors(driver)
        start("01_03_vr1", "/Game/Maps/ragis_lvl_vr10_6")
        simulation.level, simulation.syncVR, simulation.progress = 5, true, true
        simulation.rules = {consoles=true}
        local first, second = makeBoard(driver), makeBoard(3 - driver)
        travel(second, "01_03")
        tick(5)
        return first, second
    end

    -- The sequence row can change while the old VR level is still loaded.
    guest, host = visitors(2)
    guest.keys[1]:press()
    tick(2)
    guest.angles[1] = 48
    guest.scope = "/bp_ghostrunnergamemode_c_classic/01_03_bis" .. simulation.map
    tick(3)
    travel(host, nil)
    tick(2) -- both console classes must be resolved before the first write
    assert(host.angles[1] == 48, "lost Breathe mid-turn departure")
    assert(not host.keys[1].IsWorking and #host.presses == 0)
    tick(3)
    local midway = host.angles[1]
    assert(midway > 48 and midway < 90)
    travel(host, "01_03_bis")
    tick(3)
    late = makeBoard(3)
    tick(3)
    assert(late.angles[1] >= midway and late.angles[1] < 90, "second departure lost continuation")
    tick(10)
    assert(late.angles[1] == 90 and late.script.Small1Connected and late.keys[1].IsWorking)
    assert(#late.presses == 0 and not late.script.IsRoom1Complete)
    travel(late, "01_03")
    tick(3)
    saved = host.room.progress.breathe
    assert(saved.pose.values[1] == 9000)
    local oldPose = saved.pose.wire
    local finalVisitor = makeBoard(4)
    tick(5)
    assert(finalVisitor.angles[1] == 90 and finalVisitor.script.Small1Connected)
    assert(not saved.receive(host.room, host.seats, "join", "T1 1 breathe 1 0"))
    assert(not saved.receive(host.room, host.seats, "join", "T1 1 breathe 1 b9p36000p0p0p0p0p0p0p0p0"))
    assert(not saved.receive(host.room, host.seats, "join", "T1 1 breathe 1 b9p0p0p0p0p0p0p0p0p8"))
    for _, member in pairs(simulation.players) do travel(member, "menu") end
    tick(3)
    assert(not saved.pose)
    travel(host, nil)
    host.angles[1] = 0
    tick(3)
    assert(not saved.receive(host.room, host.seats, "join", "T1 1 breathe 1 " .. oldPose))
    assert(host.angles[1] == 0 and not saved.pose)
    print("PASS Breathe: 48 to 90 across BIS, repeated departures, static pose, malformed packet and chapter reset")

    -- Room one's lock survives a linked wrap in room two, even if a
    -- stationary panel write fails during the first frame.
    host, guest = visitors(1)
    host.angles[1], host.angles[2], host.angles[3] = 90, 90, 90
    host.angles[4], host.angles[5], host.angles[6], host.angles[8] = 90, 315, 90, 225
    host.script:ActivateGenerators()
    host.script.Small1Connected, host.script.Small2Connected, host.script.Small3Connected = true, true, true
    tick(3)
    travel(host, "01_03_bis")
    tick(3)
    travel(guest, nil)
    tick(2)
    assert(guest.script.IsRoom1Complete)
    guest.fail = 6
    tick(2)
    guest.fail = nil
    tick(2)
    assert(guest.angles[5] > 315 and guest.angles[8] > 225)
    assert(guest.angles[6] == 90 and guest.script.Small1Connected and guest.script.Small3Connected)
    tick(12)
    assert(guest.angles[5] == 0 and guest.angles[8] == 270)
    assert(guest.script.IsRoom1Complete and not guest.keys[1].IsWorking and guest.keys[3].IsWorking)
    assert(not guest.script.IsRoom2Complete and #guest.presses == 0)
    print("PASS Breathe: independent room lock, linked wrap and interrupted native write")

    host, guest = visitors(1)
    host.angles[1], host.angles[6] = 48, 90
    tick(2)
    travel(host, "01_03_bis")
    tick(3)
    travel(guest, nil)
    guest.fail = 6
    tick(5)
    travel(guest, "01_03_bis")
    tick(5)
    late = makeBoard(3)
    tick(20)
    assert(late.angles[1] == 90 and late.angles[6] == 90, "partial write poisoned the next visit")
    late.keys[1]:press()
    tick(2)
    late.angles[1], late.script.Small1Connected = 180, false
    tick(12)
    finalVisitor = makeBoard(4)
    tick(24)
    assert(finalVisitor.angles[1] == 180 and late.angles[1] == 180 and #finalVisitor.presses == 0)
    print("PASS Breathe: failed departure preserves saved pose, live resident outranks an older departure")

    host, guest = visitors(1)
    host.angles[1] = 48
    tick(2)
    travel(host, "01_03_bis")
    tick(3)
    travel(guest, nil)
    tick(6)
    local before = guest.angles[1]
    local pose = guest.room.progress.breathe
    assert(pose.receive(guest.room, guest.seats, "host", "T1 2 breathe 1 b2p5000p0p0p0p27000p0p18000p18000p0"))
    tick(1)
    assert(guest.angles[1] > before)
    assert(pose.receive(guest.room, guest.seats, "host", "T1 2 breathe 1 b3p8600p0p0p0p27000p0p18000p18000p0"))
    tick(1)
    assert(guest.angles[1] == 86)
    tick(3)
    assert(guest.angles[1] == 90 and guest.keys[1].IsWorking)
    print("PASS Breathe: newer revisions, same turn monotonicity and key release")

    host, guest = visitors(1)
    host.angles[1], host.angles[2], host.angles[3] = 90, 48, 48
    host.script.Small1Connected = true
    tick(2)
    guest.fail = 3
    travel(guest, nil)
    tick(4)
    assert(guest.angles[2] == 48 and guest.angles[3] == 0, "expected an interrupted live write")
    travel(host, "01_03_bis")
    guest.fail = nil
    tick(2)
    travel(guest, "01_03_bis")
    tick(8)
    late = makeBoard(3)
    tick(25)
    assert(late.angles[2] == 90 and late.angles[3] == 90 and late.script.IsRoom1Complete,
        "partial live write replaced the departing peer's pose")

    host, guest = visitors(1)
    host.angles[1], host.angles[2], host.angles[3] = 90, 70, 70
    host.script.Small1Connected = true
    tick(3)
    host.angles[2], host.angles[3] = 90, 90
    host.script:ActivateGenerators()
    host.scope = "/bp_ghostrunnergamemode_c_classic/01_03_bis" .. simulation.map
    tick(5)
    travel(guest, nil)
    tick(24)
    assert(host.room.progress.breathe1.flags == 21 and guest.script.IsRoom1Complete,
        "room completed on the exit frame was lost")

    host, guest = visitors(1)
    host.keys[1]:press()
    tick(1)
    host.angles[1] = 3
    host.scope = "/bp_ghostrunnergamemode_c_classic/01_03_bis" .. simulation.map
    tick(5)
    travel(guest, nil)
    tick(24)
    assert(guest.angles[1] == 90 and guest.script.Small1Connected, "exit during a button press lost the turn")
    print("PASS Breathe: interrupted live writes, final unlock and first turn frame on departure")
end
