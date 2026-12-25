-- Ghostrunner Multiplayer
-- Real-time playback must not rewind during bursts or keep an old delay across attempts.
do
    local buffer = dofile(scriptRoot .. "snapshots.lua")(0.065)
    local nextPose, x, peak = 0, -1, 0
    for ms=0,12000,5 do
        if ms >= nextPose then
            buffer.push({x=ms/10, y=0, z=0, speed=100, yaw=0, map="same", attempt=1},ms/1000)
            nextPose = ms + (ms%500==0 and 100 or 25)
        end
        local pose = buffer.sample(ms/1000)
        assert(pose.x>=x and pose.x<=ms/10+0.001)
        if ms>=1000 then assert(pose.x>x,"playback stopped between updates") end
        x, peak = pose.x, math.max(peak, buffer.bufferMs())
    end
    assert(peak>100 and peak<=140.001)
    local retry = {x=1201, y=0, z=0, map="same", attempt=2}
    buffer.push(retry,12.01)
    assert(buffer.sample(12.01)==retry and buffer.bufferMs()==65)
end

-- Lose two 40 Hz updates. Keep interpolating up to, but never past, the
-- newest known position. A prolonged outage must still stop there.
do
    local buffer = dofile(scriptRoot .. "snapshots.lua")(0.065)
    local previous, latest = -1, 0
    for ms = 0, 4000, 5 do
        if ms % 25 == 0 and ms ~= 1025 and ms ~= 1050 then
            latest = ms
            buffer.push({map="run", attempt=1, x=ms, y=1, z=88, yaw=0, speed=1000}, ms/1000)
        end
        local pose = buffer.sample(ms/1000)
        if ms >= 100 then
            assert(pose.x > previous and pose.x <= latest, "held, rewound or extrapolated during loss")
        end
        previous = pose.x
        if ms == 900 or ms == 4000 then assert(buffer.bufferMs() == 65) end
    end
    assert(buffer.sample(4.2).x == latest, "a long outage should stop at the newest sample")
    local respawn = {map="run", attempt=1, x=0, y=1, z=88}
    buffer.push(respawn, 4.3)
    assert(buffer.sample(4.3) == respawn and buffer.bufferMs() == 65)
end

-- Exercise the frame callback path with two live Lua instances and record real
-- transport output in increasing sequence order for the host and guest codecs.
host, peer = makeClient("wire_host", -123.25), makeClient("wire_peer", 400)
fromHost, fromPeer = nil, nil
local function checkpoint()
    capture("host", fromHost)
    capture("guest", fromPeer)
end
local function phase(action)
    frames()
    assert(host:visible() and peer:visible())
    assert(peer.display.action == action, action .. " expected, got " .. peer.display.action)
    checkpoint()
end
fromHost, fromPeer = host:advance(nil), peer:advance(nil)
checkpoint()
phase("none")
assert(host.log:find("motion=frame") and peer.log:find("motion=frame"))
assert(host.log:find("HUD joined: 加入方") and peer.log:find("HUD joined: 房主"))
assert(host.log:find("Peer avatar spawned") and peer.log:find("Peer avatar spawned"))
host.ping()
host.player.bInputActionCrouchHeldDown, host.player.bIsCrouching = true, true
phase("crouch")
assert(fromHost:match(" 1:%-123:0:28:%d+\n$"), fromHost)
host.grounded, host.verticalSpeed, host.player.bIsCrouching = false, 320, false
phase("jump")
host.verticalSpeed = -340
phase("jump")
host.grounded, host.verticalSpeed = true, 0
phase("crouch")
host.player.bIsSliding = true
phase("slide")
host.grounded, host.verticalSpeed, host.player.bIsSliding = false, -490, false
phase("slide")
host.grounded, host.verticalSpeed, host.player.bInputActionCrouchHeldDown = true, 0, false
host.guards[2].bIsAlive = false
host.player.bIsAttackingMelee = true
phase("none")
assert(not peer.guards[2].bIsAlive and peer.display.swing == 1)
host.player.bIsAttackingMelee = false
host:die(true)
phase("death")
host:die(false)
phase("none")
do
    local pawn = host.player
    local attempts = peer.display.attempt
    host.grounded, host.verticalSpeed = false, -150
    pawn.bIsGrapling = true
    phase("grapple")
    pawn.bOnZipline, pawn.bIsGrinding = true, true
    phase("zipline")
    pawn.bOnZipline, pawn.bIsGrapling = false, false
    phase("grind")
    pawn.bIsGrinding = false
    phase("none")
    for _, side in ipairs({"left", "right"}) do
        pawn.bWallOnLeft, pawn.bWallOnRight = side == "left", side == "right"
        pawn.bOnWall, pawn.bJumped, pawn.CurrentJumpType = true, false, 0
        phase("wall-" .. side)
        pawn.bOnWall, host.verticalSpeed = false, -300
        phase("none")
        pawn.bOnWall = true
        phase("wall-" .. side)
        pawn.bOnWall, pawn.bJumped, host.verticalSpeed = false, true, 480
        pawn.CurrentJumpType = side == "left" and 1 or 2
        for i = 1, 5 do
            fromHost, fromPeer = host:advance(fromPeer), peer:advance(fromHost)
            checkpoint()
        end
        assert(peer.display.action == "wall-jump-" .. side, peer.display.action)
        host.verticalSpeed = -180
        phase("jump")
        host.grounded, host.verticalSpeed = true, 0
        phase("none")
        host.grounded = false
    end
    pawn.bWallOnLeft, pawn.bWallOnRight = false, false
    host.grounded = true
    assert(peer.display.attempt == attempts and peer.display.swing == 1)
    print("Parkour transport PASS: grapple, cable, grind, both walls, drop, kick, air, land")
end
local beforeSeq = tonumber(fromHost:match("^P (%d+)"))
local time = 0
function host.player:GetVelocity() return {X = -60, Y = 80, Z = 0} end
function host.player:K2_GetActorRotation() return {Yaw = -57.25} end
function host.player:K2_GetActorLocation() return {X = -123.25 - 60 * time, Y = 80 * time, Z = 88} end
host.player.bIsDashing = true
for frame = 1, 240 do
    time = frame / 120
    fromHost, fromPeer = host:advance(fromPeer, 1/120), peer:advance(fromHost, 1/120)
end
assert(peer.display.dashing and peer.display.speed == 100 and peer.display.vx == -60 and peer.display.vy == 80)
assert(peer.display.x < -230 and peer.display.y > 140, "the peer did not follow the moving host")
local sent = tonumber(fromHost:match("^P (%d+)")) - beforeSeq
assert(sent >= 79 and sent <= 81, "unexpected number of poses over two seconds: " .. sent)
checkpoint()
host:setPlaying(false)
frames()
assert(fromHost:match("^X %d+\n$") and not peer:visible(), "menu transition should hide the host")
checkpoint()
host:setPlaying(true)
phase("none")
peer:setPlaying(false)
frames()
assert(fromPeer:match("^X %d+\n$") and not host:visible(), "menu transition should hide the guest")
checkpoint()
print("Steam frame callback PASS: 120 fps, " .. sent .. " poses in two seconds, role names, ping, crouch, jump, slide, kills, death, respawn and menu transitions")
