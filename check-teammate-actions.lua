-- Ghostrunner Multiplayer
-- Exercise the live gameplay entry point with two Trial3 clients in seats 1 and 3.
local scripts = scriptRoot or "Steam-P2P-Round7/Scripts/"
local roles = {[1]="host", [3]="3"}
local clients = {}
local function valid() return true end

local function setup(client, env, role, pc, gameplay, advance)
    local index = tonumber(role)
    local settings = {radar=true}
    local link = {generation=1, settings=settings, members={}, seats={}, driveFrame=true,
        session={connected=true, seat=roles[index], mode="classic", level=0, share=false}}
    for n, seat in pairs(roles) do
        link.seats[seat] = {seat=seat, id=tostring(n), identity={}, name="Runner"..n, mode="classic", level=5}
    end
    function link.command() return true end
    function link.publish(packet)
        local target = clients[tonumber(packet:sub(1,1))]
        target.packet = role .. packet:sub(2)
    end
    function link.receive()
        local packet = client.packet
        client.packet = nil
        return packet
    end

    local pawn = pc.Pawn
    client.link, client.pawn, client.x, client.speed = link, pawn, pawn:K2_GetActorLocation().X, 0
    client.stops, client.moves, client.soundLookups, client.assetLoads = 0, 0, 0, 0
    function pawn:K2_GetActorLocation() return {X=client.x, Y=0, Z=88} end
    function pawn:GetVelocity() return {X=client.speed, Y=0, Z=0} end
    pawn.bIsPlayerDead, pawn.CharacterMovement.IsValid = false, valid
    pawn.CapsuleComponent = {IsValid=valid, GetScaledCapsuleHalfHeight=function() return 88 end}
    function pawn.CharacterMovement:K2_FindFloor(point, out)
        assert(point.Z == 88)
        out.bWalkableFloor, out.FloorDist = not client.noFloor, client.floorDist or 2
    end
    function pawn.CharacterMovement:StopMovementImmediately() client.stops = client.stops + 1 end
    function pawn:K2_TeleportTo(point, rotation)
        assert(rotation.Yaw == 0)
        if client.blocked then return false end
        client.destination, client.moves = point, client.moves + 1
        return true
    end
    local controller = gameplay.GetPlayerController
    function gameplay:GetPlayerController(context, slot)
        if context == pawn:GetWorld() then return pc end
        return controller(self, context, slot)
    end
    function gameplay:IsGamePaused() return client.paused end

    local find, static, loadModule = env.FindFirstOf, env.StaticFindObject, env.dofile
    env.FindFirstOf = function(name)
        if name == "SoundManager" then
            client.soundLookups = client.soundLookups + 1
            return nil
        end
        return find(name)
    end
    env.StaticFindObject = function(path)
        if path:match("^/Game/Audio/") then
            client.assetLoads = client.assetLoads + 1
            return nil
        end
        return static(path)
    end
    env.LoadAsset = function(path)
        if path:match("^/Game/Audio/") then client.assetLoads = client.assetLoads + 1 end
        return nil
    end
    env.dofile = function(path)
        if path:match("teammate_native%.lua$") or path:match("teammate_overlay%.lua$") then
            return function(_, seat, options)
                assert(options == settings and seat ~= link.session.seat)
                return {clear=function() end, update=valid}
            end
        end
        if path:match("radar%.lua$") then
            return function()
                return {clear=function() end, update=function(world) client.radar = world end}
            end
        end
        return loadModule(path)
    end
    local tick = assert(loadfile(scripts.."main.lua", "bt", env))("session", scripts, role, nil, link)
    function client:tick()
        self.x = self.x + self.speed * 0.035
        advance(0.035)
        tick()
    end
end

-- Use the same fixture bootstrap boundary as check-gameplay-lua.py.
local file = assert(io.open("fixtures/steam-perf-trial3-check/verify-scope-trial3.lua", "r"))
local fixture = file:read("a")
file:close()
local marker = assert(fixture:find('    assert(loadfile(scripts .. "main.lua", "t", env))()', 1, true))
local makeClient = assert(load(fixture:sub(1, marker-1) .. [[
    setup(client, env, role, controller, gameplay, function(dt) localTime = localTime + dt end)
    function client:visible() return avatar and not avatar.hidden end
    return client
end
return makeClient
]], "@teammate-fixture", "t", setmetatable({scriptRoot=scripts, setup=setup}, {__index=_G})))()
local host, peer = makeClient("1", 0), makeClient("3", 600)
clients[1], clients[3] = host, peer
local function play(n)
    for _=1,n do peer:tick() host:tick() end
end
local link, room = host.link, host.link.session
local function denied(fragment, seat, id)
    local moves = host.moves
    local ok, reason = link.teleport(seat or "3", id or "3")
    assert(ok == false and reason:find(fragment, 1, true), tostring(reason))
    assert(host.moves == moves and host.stops == moves)
end

play(20)
assert(host.radar and host.soundLookups == 0 and host.assetLoads == 0)
-- Measure the in-game actor on each client, including a change while standing still.
assert(host:visible() and peer:visible())
peer.x = 110
play(12)
assert(host:visible() and peer:visible(), "110 cm boundary should be visible")
peer.x = 109
play(12)
assert(not host:visible() and not peer:visible(), "old profiles should hide nearby avatars")
link.settings.hideNear = false
play(1)
assert(host:visible() and not peer:visible(), "visibility must change only on the local client")
peer.x = 0
play(12)
assert(host:visible() and not peer:visible(), "a shared checkpoint should respect each preference")
link.settings.hideNear = true
play(1)
assert(not host:visible(), "reenabling proximity hiding left the avatar visible")
link.settings.hideNear = false
play(1)
assert(host:visible())
peer.row = "01_03_vr1"
play(12)
assert(not host:visible(), "different areas must hide nearby avatars")
peer.row = "01_03"
play(12)
assert(host:visible())
for _=1,60 do host:tick() end
assert(not host:visible(), "disabling proximity hiding kept a stale avatar")
peer.x = 600
play(20)
assert(host:visible() and peer:visible(), "the models did not return after recovery")
print("PASS proximity visibility: 110 cm, separate preferences, overlap, live toggles, area isolation and stale recovery")

link.settings.radar = false
play(1)
assert(not host.radar)
link.settings.radar = true
denied("房主")
room.teleport, host.paused = true, true
assert(link.teleport("3", "3") and host.destination.X == peer.x and host.stops == 1)
host.paused = false
denied("队友已变更", "host", "1")
denied("队友已变更", "3", "4")
local identity = link.seats["3"].identity
link.seats["3"].identity = {}
denied("队友已变更")
link.seats["3"].identity = identity
link.seats["3"].mode = "loading"
denied("区域")
link.seats["3"].mode = "classic"
host.row = "01_03_vr1"
denied("区域")
play(12)
denied("区域")
host.row = "01_03"
play(12)
assert(link.teleport("3") and host.radar)
for _, key in ipairs({"noFloor", "blocked"}) do
    host[key] = true
    denied("落点")
    host[key] = false
end
host.floorDist = 48
denied("落点")
host.floorDist = nil
host:die(true)
denied("复活")
host:die(false)
host.grounded = false
denied("站稳")
host.grounded, peer.grounded = true, false
play(1)
denied("站稳")
peer.grounded = true
peer:die(true)
play(1)
denied("复活")
peer:die(false)
play(12)
for _=1,8 do host:tick() end
denied("过期")
play(8)
assert(link.teleport("3"))
room.teleport = false
denied("房主")
print("PASS teleport permission, selected identity, pause, VR row, floor, collision, death, ground and stale data")

peer.speed = 240
play(30)
peer.speed = 720
play(30)
peer.pawn.bIsAttackingMelee = true
play(10)
peer.pawn.bIsAttackingMelee, peer.pawn.bIsSliding, peer.speed = false, true, 500
play(10)
peer.pawn.bIsSliding = false
host.row, peer.row, peer.speed = "01_03_vr1", "01_03_vr1", 350
play(24)
for _=1,8 do host:tick() end

for _, client in ipairs({host, peer}) do
    assert(client.soundLookups == 0, "SoundManager lookup survived teammate sound removal")
    assert(client.assetLoads == 0, "teammate sound asset load survived sound removal")
end
play(8)
room.teleport = true
assert(link.teleport("3") and math.abs(host.destination.X - peer.x) < 0.01,
    "teleport still works after movement and animation updates")
link.beforeLoad()
denied("切换")
print("PASS teammate sound removal, movement, attack, slide, VR animation, teleport and stale cleanup")
