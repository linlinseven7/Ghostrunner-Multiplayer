local function start(path, scripts, steamToken, steamName, transport)
local function report(message)
    print(message)
    local log = io.open(path .. "/gameplay.log", "ab")
    if log then
        log:write(string.format("%.3f ", os.clock()), message)
        log:close()
    end
end
local setupAnimation = assert(loadfile(scripts .. "animation.lua"))(scripts, path)
local setupNativeSword = dofile(scripts .. "native-sword.lua")
local trial = os.getenv("GHOSTRUNNER_COOP_TRIAL") == "1"
-- A running Steam client does not inherit the launcher's environment.
if steamToken and not trial then
    local marker = io.open(path .. "/motion-mode.txt", "rb")
    if marker then
        marker:close()
        trial = true
    end
end
local newCombat = dofile(scripts .. "kills.lua")
local frameAvailable = EngineTickAvailable and type(LoopInGameThreadAfterFrames) == "function"
local motionMode = frameAvailable and (steamToken or os.getenv("GHOSTRUNNER_COOP_MOTION_MODE") == "frame") and "frame" or "snapshot"
local runID = steamToken or os.getenv("GHOSTRUNNER_COOP_RUN_ID") or (os.time() .. "_" .. tostring({}):gsub("%W", ""))
local newScope, classicSegment = dofile(scripts .. "scope.lua")
local newTeammate = dofile(scripts .. "teammate_hud_state.lua")
local strictTeammate = steamToken ~= nil or os.getenv("GHOSTRUNNER_COOP_NATIVE_TEAMMATE") == "1"
local newBadge = strictTeammate and dofile(scripts .. "teammate_native.lua")
local newSnapshots = dofile(scripts .. "snapshots.lua")
local newOverlay = dofile(scripts .. "teammate_overlay.lua")
local settings = transport.settings
local roles = {"host", "join", "3", "4"}
local indices = {host=1, join=2, ["3"]=3, ["4"]=4}
local nearRates, distantRates = {30, 60, 120}, {20, 30, 60}
local frame, frameStats
local function measureFrame(clock, cost)
    if not frameStats then
        frameStats = {since=clock, last=clock, deltas={}, long=0, severe=0, peak=0, total=0}
        return
    end
    local stats = frameStats
    local ms = (clock - stats.last) * 1000
    stats.last = clock
    local deltas = stats.deltas
    deltas[#deltas+1] = ms
    if ms > 33.33 then stats.long = stats.long + 1 end
    if ms > 50 then stats.severe = stats.severe + 1 end
    stats.peak = math.max(stats.peak, cost)
    stats.total = stats.total + cost
    local elapsed = clock - stats.since
    if elapsed < 5 then return end
    table.sort(deltas)
    local n = #deltas
    report(string.format("[GhostrunnerCoop] Frame players=%d ticks=%d Hz=%.1f p95ms=%.2f p99ms=%.2f maxMs=%.2f over33=%d over50=%d updateAvgMs=%.3f updateMaxMs=%.2f\n",
        frame.players, n, n / elapsed, deltas[math.ceil(n*0.95)], deltas[math.ceil(n*0.99)],
        deltas[n], stats.long, stats.severe, stats.total/n, stats.peak))
    frameStats = nil
end
local sharedCombat = transport.seats and {}
local function valid(object)
    return object and object.IsValid and object:IsValid()
end

-- In 4.25 components must exist when the actor registers with the world.
-- The synchronous callback runs only for our own SkeletalMeshActor spawn.
local spawning, legacyAvatar
local function createPeerActor(world, class, location, rotation)
    if legacyAvatar == nil then
        legacyAvatar = not valid(StaticFindObject("/Script/Engine.Actor:AddComponentByClass"))
        if legacyAvatar then
            NotifyOnNewObject("/Script/Engine.SkeletalMeshActor", function(actor)
                local parts = spawning
                if not parts or actor:GetClass():GetAddress() ~= parts.class then return end
                spawning = nil
                parts.owner = actor:GetAddress()
                local function make(path)
                    local kind = StaticFindObject(path)
                    assert(valid(kind), "Missing peer component " .. path)
                    local component = StaticConstructObject(kind, actor, 0, 0, 0, nil, false, false, nil)
                    assert(valid(component), "Could not create " .. path)
                    return component
                end
                parts.rig = make("/Script/Engine.PoseableMeshComponent")
                parts.sampler = make("/Script/Engine.SkeletalMeshComponent")
                parts.SK_Katana_Handle = make("/Script/Engine.SkeletalMeshComponent")
                parts.SK_Katana_Blade = make("/Script/Engine.SkeletalMeshComponent")
                parts.badge = make("/Script/UMG.WidgetComponent")
            end)
        end
    end
    if not legacyAvatar then return world:SpawnActor(class, location, rotation) end
    local parts = {class=class:GetAddress()}
    spawning = parts
    local ok, actor = pcall(function() return world:SpawnActor(class, location, rotation) end)
    spawning = nil
    if not ok then error(actor) end
    if not valid(actor) or parts.owner ~= actor:GetAddress() or not valid(parts.badge) then
        if valid(actor) then actor:K2_DestroyActor() end
        error("Peer components were not registered during spawn")
    end
    parts.badge:SetVisibility(false, false)
    parts.sampler:SetComponentTickEnabled(false)
    return actor, parts
end

local function newPeer(transport, remoteSeat)
local timings, profile
if trial or remoteSeat then
    timings = {}
    profile = function(name, elapsed)
        local ms = elapsed * 1000
        local metric = timings[name]
        if not metric then
            metric = {calls = 0, total = 0, peak = 0}
            timings[name] = metric
        end
        metric.calls = metric.calls + 1
        metric.total = metric.total + ms
        metric.peak = math.max(metric.peak, ms)
    end
end
local combat = newCombat(profile, sharedCombat)
local snapshots = newSnapshots(0.065)
local teammate = newTeammate()
local teammateView = newOverlay(transport.hud, remoteSeat, settings)
local nativeTeammate = newBadge and not transport.session and newBadge(path, nil, settings, transport.importTexture)
local badges = {}
local useHeadAnchor = strictTeammate or os.getenv("GHOSTRUNNER_COOP_HEAD_ANCHOR") == "1"
local scope = newScope(runID)
local session, roomNumber, nextLocationAt = nil, 0, 0
local checkMovement = os.getenv("GHOSTRUNNER_COOP_MOTION_CHECK") == "1"
local nextModeCheck, nextPositionAt = 0, 0
local statsSince, published, received, shown, blended, moved = nil, 0, 0, 0, 0, 0
local lastShownAt, movingFrames, holds, displayIntervals
local sceneTime, onEdge, animationAction, animationSwing, animationGeneration
local animationRate, animationCredit, lastAnimationFrame
local animationPhase = ((indices[remoteSeat] or 1) - 1) / 4
local gaps, lastFresh
local teammateFrame
local seq = 0
local remoteSeq = 0
local remoteTime = 0
local lastInbound
local lastNameHex, lastNickname
local lastSteamName, steamNickname
local remotePose
local avatar
local avatarWorld
local avatarYawOffset
local hidden = true
local target
local bodyYaw, bodyYawAt, bodyGeneration
local spawnFailed = false
local lastError
local activeWorld, activeLoad
local cachedController, nextControllerSearch = nil, 0
local gameplay
local animateAvatar, headPosition
local swing, wasAttacking = 0, false
local previousLocalAction, previousPeerAction
local posturePawn, crouchedWhileHeld, leftGroundWhileCrouched
local combatIntervalSeconds = 0.05
local lastCombatAt
local attempt, kills = 0, "-"
local sharedPeer, combatPeer
local activeScope
local maxLine = 32768
local displayNameWire = steamName or os.getenv("GHOSTRUNNER_COOP_NAME_HEX") or "5465616d6d617465"
local pingRequested, ownPing, pingID = false, nil, 0

-- The relay keeps these two decimal strings. Their leading zeroes carry the
-- action, while legacy clients still read the same swing and attempt counters.
local actions = {"slide", "crouch", "wall-left", "wall-right", "climb", "climb-low", "jump", "death",
    "grapple", "zipline", "grind", "wall-jump-left", "wall-jump-right"}
-- Existing Steam relays allow only eight action zeroes. Two optional trailing
-- zeroes on the one-decimal velocities carry a subtype without changing their
-- values. Older peers still see an ordinary airborne pose or jump.
local travel = {
    [9]  = {base=0, x="0", y=""},
    [10] = {base=0, x="", y="0"},
    [11] = {base=0, x="0", y="0"},
    [12] = {base=7, x="0", y=""},
    [13] = {base=7, x="", y="0"},
}
local function travelAction(base, vx, vy)
    if (base ~= 0 and base ~= 7) or not vx or not vy then return base end
    local x = vx:match("%.%d0$") and 1 or 0
    local y = vy:match("%.%d0$") and 2 or 0
    local subtype = x + y
    if base == 0 and subtype > 0 then return 8 + subtype end
    if base == 7 and (subtype == 1 or subtype == 2) then return 11 + subtype end
    return base
end
local function encodeAction(action, attack, life)
    attack, life = tostring(attack), tostring(life)
    if action == 1 and #life < 9 then return attack, "0" .. life end
    local attackZeroes = math.max(0, math.min(9 - #attack, action))
    local lifeZeroes = math.max(0, math.min(9 - #life, action - attackZeroes))
    return string.rep("0", attackZeroes) .. attack, string.rep("0", lifeZeroes) .. life
end

local climbMontages = {
    ["1hk_climb_low_Montage"] = 6,
    ["1hk_climb_normal_Montage"] = 5,
    ["Climb_1hand_Montage"] = 5,
}

local function activeHandClimb(hands)
    local anim = valid(hands) and hands:GetAnimInstance()
    local montage = valid(anim) and anim:GetCurrentActiveMontage()
    if valid(montage) then return climbMontages[montage:GetFName():ToString()] end
end

local wall
local function readAction(pawn, dead, grounded, verticalSpeed, now, dash)
    local pawnAddress = pawn:GetAddress()
    local previousAction = posturePawn == pawnAddress and previousLocalAction
    local crouchHeld = pawn.bInputActionCrouchHeldDown == true
    if dead or not crouchHeld or posturePawn ~= pawnAddress then
        crouchedWhileHeld, leftGroundWhileCrouched = false, false
    end
    if dead or posturePawn ~= pawnAddress or (wall and now < wall.time) then wall = nil end
    posturePawn = pawnAddress
    if dead then return 8 end
    local climbingWall = pawn.bIsClimbingWall == true
    -- An active ledge climb plays a hand montage without setting the wall-climb flag.
    if climbingWall or not grounded then
        local climb = activeHandClimb(pawn.HandMeshComponent) or activeHandClimb(pawn.HandMeshRef)
        if climb or climbingWall then
            wall = nil
            return climb or (previousAction == 6 and 6 or 5)
        end
    end
    if pawn.bOnZipline == true or pawn.bIsGrinding == true or pawn.bIsGrapling == true then
        wall = nil
        if pawn.bOnZipline == true then return 10 end
        if pawn.bIsGrinding == true then return 11 end
        return 9
    end
    if pawn.bOnWall == true and (pawn.bWallOnLeft or pawn.bWallOnRight) then
        local side = pawn.bWallOnLeft and 3 or 4
        wall = {side=side, time=now, vertical=verticalSpeed, jumped=pawn.bJumped, kind=pawn.CurrentJumpType}
        return side
    end
    if grounded or dash or pawn.bIsSliding then wall = nil end
    if wall then
        -- AnyWall (0) is also the default jump type. Require a fresh impulse
        -- after actual wall contact, never a stale enum on a free fall.
        if wall.kickAt then
            if now - wall.kickAt < 0.34 then return wall.side + 9 end
            wall = nil
            return 7
        elseif now - wall.time > 0.12 then
            wall = nil
        elseif verticalSpeed > 100 then
            local kind = pawn.CurrentJumpType
            local wallJump = (kind == 1 or kind == 2) and kind ~= wall.kind
            if wallJump or (pawn.bJumped and not wall.jumped) or verticalSpeed - wall.vertical > 100 then
                wall.kickAt = now
                return wall.side + 9
            end
        end
    end
    if pawn.bIsSliding == true then return 1 end
    if not grounded then
        -- Leaving an edge can clear the stance flags before the player lands.
        leftGroundWhileCrouched = crouchedWhileHeld or (crouchHeld and pawn.bIsCrouching == true)
        if previousAction == 7 or previousAction == 12 or previousAction == 13 or verticalSpeed > 100 then return 7 end
        if previousAction == 1 then return 1 end
        return leftGroundWhileCrouched and 2 or 0
    end
    if pawn.bIsCrouching == true then
        if crouchHeld then crouchedWhileHeld = true end
        return 2
    end
    if leftGroundWhileCrouched then return 2 end
    return 0
end

local function publish(state)
    seq = seq + 1
    transport.publish(string.format(state, seq) .. "\n")
    if profile then published = published + 1 end
end

local function receive(now)
    local data = transport.receive()
    if not data or #data > maxLine or data == lastInbound then return end
    local inactive = tonumber(data:match("^X (%d+)\n$"))
    if inactive and inactive > remoteSeq then
        remoteSeq, lastInbound = inactive, data
        remotePose = nil
        return
    end

    local id, map, x, y, z, yaw, speed, grounded, attack, attempt, extra = data:match(
        "^P (%d+) (%S+) ([%d.-]+) ([%d.-]+) ([%d.-]+) ([%d.-]+) (%d+) ([01]) (%d+) (%d+) ([^\r\n]+)\n$")
    id, x, y, z, yaw = tonumber(id), tonumber(x), tonumber(y), tonumber(z), tonumber(yaw)
    if not id or id <= remoteSeq or not (x and y and z and yaw) then return end
    local vx, vy, pitch, aimYaw, dash, details = extra:match("^([%d.-]+) ([%d.-]+) ([%d.-]+) ([%d.-]+) ([01]) (.+)$")
    details = details or extra
    local kills, nameHex, pingWire = details:match("^(%S+) ([a-f0-9]+) (%S+)$")
    kills = kills or details:match("^%S+$")
    if not kills then return end
    if nameHex ~= lastNameHex then
        lastNameHex = nameHex
        lastNickname = nameHex and nameHex:gsub("..", function(byte) return string.char(tonumber(byte, 16)) end)
    end
    local ping
    if pingWire and pingWire ~= "-" then
        local pingNumber, px, py, pz, ticks = pingWire:match("^(%d+):(-?%d+):(-?%d+):(-?%d+):(%d+)$")
        if not pingNumber then return end
        ping = {id = tonumber(pingNumber), x = tonumber(px), y = tonumber(py), z = tonumber(pz),
            remaining = tonumber(ticks) / 10}
    end
    remoteSeq, remoteTime, lastInbound = id, now, data
    local action = #attack - #attack:match("^0*(%d+)$") + #attempt - #attempt:match("^0*(%d+)$")
    action = travelAction(action, vx, vy)
    remotePose = {map = map, x = x, y = y, z = z, yaw = yaw, speed = tonumber(speed), grounded = grounded == "1",
        swing = tonumber(attack), attempt = tonumber(attempt), kills = kills, action = actions[action] or "none",
        vx = tonumber(vx), vy = tonumber(vy), pitch = tonumber(pitch), aimYaw = tonumber(aimYaw), dashing = dash == "1",
        nickname = lastNickname, ping = ping}
    if remoteSeat then
        local member = transport.members.peer
        remotePose.receivedAt, remotePose.identity = now, member.identity or member.id
    end
    return true
end

local function sampleMotion(controller, pawn, location, dead, now)
    local facing, velocity = pawn:K2_GetActorRotation(), pawn:GetVelocity()
    local speed = math.min(6000, math.floor(math.sqrt(velocity.X * velocity.X + velocity.Y * velocity.Y) + 0.5))
    local view = controller:GetControlRotation()
    local pitch = math.max(-90, math.min(90, (view.Pitch + 180) % 360 - 180))
    local aimYaw = (view.Yaw - facing.Yaw + 180) % 360 - 180
    local vx = math.max(-6000, math.min(6000, velocity.X))
    local vy = math.max(-6000, math.min(6000, velocity.Y))
    local grounded = pawn.CharacterMovement:IsMovingOnGround()
    local dash = pawn.bIsDashing == true or pawn.bIsDashingInAir == true
    local action = readAction(pawn, dead, grounded, velocity.Z or 0, now, dash)
    local capsule = pawn.CapsuleComponent
    local halfHeight = valid(capsule) and capsule:GetScaledCapsuleHalfHeight() or 88
    -- Transmit a standing-height center so the display rig can lower on its own.
    local standingZ = location.Z + 88 - halfHeight
    if checkMovement and action ~= previousLocalAction then
        print(string.format("[GhostrunnerCoop] Local action=%s time=%.3f speed=%d capsule=%.1f\n",
            actions[action] or "none", now, speed, halfHeight))
    end
    local subtype = travel[action]
    return {
        action=action, pawn=posturePawn, crouched=crouchedWhileHeld, airCrouch=leftGroundWhileCrouched, wall=wall,
        position=string.format(" %.3f %.3f %.3f %.3f %d %d ", location.X, location.Y, standingZ,
            facing.Yaw, speed, grounded and 1 or 0),
        velocity=string.format(" %.1f%s %.1f%s %.1f %.1f %d ", vx, subtype and subtype.x or "",
            vy, subtype and subtype.y or "", pitch, aimYaw, dash and 1 or 0),
    }
end

local function publishPose(wireScope, controller, pawn, location, dead, now)
    if not wireScope then
        publish("X %d")
        return
    end
    local motion = frame and frame.motion
    if not motion then
        motion = sampleMotion(controller, pawn, location, dead, now)
        if frame then frame.motion = motion end
    end
    -- Hand over posture history when a different peer becomes the first sender.
    previousLocalAction, posturePawn = motion.action, motion.pawn
    crouchedWhileHeld, leftGroundWhileCrouched = motion.crouched, motion.airCrouch
    wall = motion.wall
    local subtype = travel[motion.action]
    local wireSwing, wireAttempt = encodeAction(subtype and subtype.base or motion.action, swing, attempt)
    local ping = "-"
    if ownPing and ownPing.untilAt > now then
        ping = string.format("%d:%.0f:%.0f:%.0f:%d", ownPing.id, ownPing.x, ownPing.y, ownPing.z,
            math.ceil((ownPing.untilAt - now) * 10))
    end
    publish("P %d " .. wireScope .. motion.position .. wireSwing .. " " .. wireAttempt .. motion.velocity
        .. kills .. " " .. displayNameWire .. " " .. ping)
end

local function resetStats(now)
    statsSince, published, received, shown, blended, moved = now, 0, 0, 0, 0, 0
    lastShownAt, movingFrames, holds, displayIntervals = nil, 0, 0, {}
    if profile then timings, gaps = {}, {} end
    if not now then lastFresh = nil end
end

local function checkTrial(now)
    if trial and now >= nextModeCheck then
        nextModeCheck = now + 0.5
        local file = io.open(path .. "/motion-mode.txt", "rb")
        if file then
            local requested = (file:read("*l") or ""):match("^%s*(%w+)%s*$")
            file:close()
            if (requested == "snapshot" or (requested == "frame" and frameAvailable)) and requested ~= motionMode then
                motionMode = requested
                resetStats(now)
                print("[GhostrunnerCoop] Motion mode " .. motionMode .. "\n")
            end
        end
    end
    if statsSince and now - statsSince >= 5 then
        local elapsed = now - statsSince
        table.sort(displayIntervals)
        local p95 = displayIntervals[math.ceil(#displayIntervals * 0.95)] or 0
        local motion = string.format("[GhostrunnerCoop] Motion %s %.3fs tx=%d rx=%d shown=%d blended=%d moved=%d active=%d holds=%d displayP95ms=%.2f\n",
            motionMode, elapsed, published, received, shown, blended, moved, movingFrames, holds, p95)
        local parts = {}
        for _, name in ipairs({"findPC", "scope", "sample", "scan", "apply", "animation", "nameplate", "mesh", "rig"}) do
            local metric = timings[name]
            if not metric then
                parts[#parts + 1] = name .. "=0/0/0"
            else
                parts[#parts + 1] = string.format("%s=%d/%.2f/%.2f", name, metric.calls, metric.total, metric.peak)
            end
        end
        local timing = "[GhostrunnerCoop] Timing calls/totalMs/maxMs " .. table.concat(parts, " ") .. "\n"
        if remoteSeat then
            table.sort(gaps)
            local metrics = string.format("[GhostrunnerCoop] Peer seat=%s gapP95ms=%.1f gapMaxMs=%.1f bufferMs=%.1f\n",
                remoteSeat, gaps[math.ceil(#gaps*0.95)] or 0, gaps[#gaps] or 0, snapshots.bufferMs())
            report(metrics .. motion .. timing)
        else
            print(motion)
            print(timing)
        end
        resetStats(now)
    end
end

local function setVisible(visible)
    if valid(avatar) and hidden == visible then
        avatar:SetActorHiddenInGame(not visible)
        hidden = not visible
    end
end

local function spawnAvatar(pawn, world, location, rotation)
    local bodyPath = "/Game/Visual/Characters/Ghostrunner/SK_Ghostrunner_01_NoHood.SK_Ghostrunner_01_NoHood"
    local started = profile and os.clock()
    local mesh = StaticFindObject(bodyPath)
    if not valid(mesh) then mesh = LoadAsset(bodyPath) end
    -- The player blueprint turns the mesh -90 degrees relative to the pawn.
    avatarYawOffset = -90
    if not valid(mesh) and valid(pawn.Mesh) then
        mesh = pawn.Mesh.SkeletalMesh
        avatarYawOffset = pawn.Mesh.RelativeRotation.Yaw
    end
    if not valid(mesh) then error("A mesh for the peer avatar could not be loaded.") end

    local class = StaticFindObject("/Script/Engine.SkeletalMeshActor")
    if not valid(class) then error("SkeletalMeshActor class is unavailable.") end
    local actor, parts = createPeerActor(world, class, location, rotation)
    if not valid(actor) then error("Could not spawn a SkeletalMeshActor.") end
    avatar = actor
    avatar:SetActorHiddenInGame(true)
    hidden = true
    avatar:SetActorEnableCollision(false)
    local component = avatar.SkeletalMeshComponent
    component:SetSkeletalMesh(mesh, true)
    if profile then
        profile("mesh", os.clock() - started)
        started = os.clock()
    end
    local ok, update, anchor = pcall(setupAnimation, avatar, component, mesh, setupNativeSword, parts)
    if profile then profile("rig", os.clock() - started) end
    if ok then animateAvatar, headPosition = update, anchor
    else report("[GhostrunnerCoop] Peer animation: " .. tostring(update) .. "\n") end
    report("[GhostrunnerCoop] Peer avatar spawned using " .. mesh:GetFullName() .. "\n")
end

local function displayAvatar(pose, interpolated, now)
    local looking = pose.grounded and not pose.dashing and (pose.action == "none" or pose.action == "crouch")
    if not bodyYaw or bodyGeneration ~= pose.generation or not looking or now - bodyYawAt > 0.25 then
        bodyYaw = pose.yaw
    else
        local turn = (pose.yaw - bodyYaw + 180) % 360 - 180
        local step = math.max(0, now - bodyYawAt)
        local remaining = math.max(-90, math.min(90, turn * math.exp(-step / 0.090)))
        bodyYaw = (pose.yaw - remaining + 180) % 360 - 180
    end
    bodyYawAt, bodyGeneration = now, pose.generation
    local yaw = bodyYaw + avatarYawOffset
    local z = pose.z - 88
    local changed = not target or target.X ~= pose.x or target.Y ~= pose.y or target.Z ~= z or target.Yaw ~= yaw
    if changed then
        target = {X = pose.x, Y = pose.y, Z = z, Yaw = yaw}
        avatar:K2_SetActorLocationAndRotation({X = pose.x, Y = pose.y, Z = z}, {Pitch = 0, Yaw = yaw, Roll = 0}, false, {}, true)
    end
    if profile then
        if lastShownAt and now > lastShownAt then
            displayIntervals[#displayIntervals + 1] = (now - lastShownAt) * 1000
            if changed then moved = moved + 1 end
        end
        shown = shown + 1
        if interpolated then blended = blended + 1 end
        if remotePose.speed > 50 or not remotePose.grounded then
            movingFrames = movingFrames + 1
            if not interpolated then holds = holds + 1 end
        end
    end
    lastShownAt = now
end

local function updateAnimation(displayPose, now)
    if not animateAvatar then return end
    -- Accumulate fractional poses on the render clock. A long frame can pay
    -- for a shorter one at the cap, but never replay a backlog after a hitch.
    local previous = lastAnimationFrame
    lastAnimationFrame = now
    if previous then
        animationCredit = animationCredit + (now - previous) * animationRate
        if animationCredit >= 1 then
            animationCredit = math.min(animationCredit - 1, 1)
        elseif animationAction == displayPose.action and animationSwing == displayPose.swing
            and animationGeneration == displayPose.generation then
            return
        end
    else
        -- Spread routine writes across seats. Action changes bypass the wait.
        animationCredit = animationPhase
    end
    animationGeneration = displayPose.generation
    animationAction, animationSwing = displayPose.action, displayPose.swing
    local animationPose = displayPose
    if bodyYaw and bodyGeneration == displayPose.generation then
        animationPose = setmetatable({
            aimYaw = ((displayPose.aimYaw or 0) + displayPose.yaw - bodyYaw + 180) % 360 - 180,
        }, {__index = displayPose})
    end
    local started = profile and os.clock()
    local ok, result = pcall(animateAvatar, animationPose, now)
    if profile then profile("animation", os.clock() - started) end
    if not ok then
        animateAvatar, headPosition = nil, nil
        report("[GhostrunnerCoop] Peer animation: " .. tostring(result) .. "\n")
    elseif result == false then
        -- Rig setup samples the sword on consecutive engine frames, even at a shared spawn.
        lastAnimationFrame = nil
    end
end

local function displayFrame()
    if transport.loading or activeLoad ~= transport.generation then return end
    if motionMode ~= "frame" or not sceneTime or not valid(avatar) or not valid(gameplay) then return end
    local now = gameplay:GetRealTimeSeconds(avatar)
    if now < sceneTime or now - sceneTime > 0.1 or now == lastShownAt then return end
    local pose, interpolated = snapshots.sample(now)
    if pose then
        displayAvatar(pose, interpolated, now)
        updateAnimation(pose, now)
        if teammateFrame then teammateFrame(now, pose) end
    end
end

local function playerController(clock, waiting)
    if cachedController and not valid(cachedController) then
        cachedController, nextControllerSearch = nil, 0
    end
    if clock < nextControllerSearch then return cachedController end
    nextControllerSearch = clock + 0.25
    -- An old LocalPlayer may still refer to its old controller after a level load.
    -- Use the loaded world for initial acquisition, then the active viewport.
    local context = transport.world
    if cachedController and (activeWorld or waiting) then
        local player = cachedController.Player
        context = valid(player) and player.ViewportClient
    end
    if valid(context) then
        if not valid(gameplay) then gameplay = StaticFindObject("/Script/Engine.Default__GameplayStatics") end
        local current = valid(gameplay) and gameplay:GetPlayerController(context, 0)
        if valid(current) then
            if cachedController and current:GetAddress() == cachedController:GetAddress() then return current end
            local class = StaticFindObject("/Script/Ghostrunner.PlayerControllerOML")
            if valid(class) and current:IsA(class) then
                cachedController = current
                return current
            end
        end
    end
    local started = profile and os.clock()
    local controller = FindFirstOf("PlayerControllerOML")
    local elapsed = profile and os.clock() - started
    cachedController = valid(controller) and controller or nil
    return cachedController, elapsed
end

local function changeRoom(room)
    if session and session.seat == "host" and not session.connected and activeLoad == transport.generation then
        combat.finishWaiting()
    end
    sceneTime, teammateFrame, target = nil, nil, nil
    setVisible(false)
    if animateAvatar then animateAvatar() end
    if nativeTeammate then nativeTeammate.clear() end
    teammateView.clear()
    nativeTeammate = nil
    activeWorld, cachedController, nextControllerSearch, nextLocationAt = nil, nil, 0, 0
    activeScope, sharedPeer, combatPeer, lastCombatAt, kills, attempt = nil, nil, nil, nil, "-", 0
    -- Room edits replace the Lua session but keep the native channel's sent sequence.
    remoteSeq, remoteTime, lastInbound, remotePose = 0, 0, nil, nil
    lastNameHex, lastNickname, lastError = nil, nil, nil
    lastSteamName, steamNickname = nil, nil
    bodyYaw, bodyYawAt, bodyGeneration = nil, nil, nil
    swing, wasAttacking, spawnFailed = 0, false, false
    pingRequested, ownPing, pingID = false, nil, 0
    snapshots.reset()
    resetStats(nil)
    -- A new peer gets a fresh handshake and its own outgoing queue.
    combat, teammate = newCombat(profile, sharedCombat), newTeammate()
    roomNumber = roomNumber + 1
    scope = room.seat and newScope(runID .. "_" .. (remoteSeat or "") .. roomNumber, room, transport)
    if room.connected then
        displayNameWire = room.seat == "host" and "e688bfe4b8bb" or "e58aa0e585a5e696b9"
    end
    session = room
end

local function syncTeammate(fallback)
    local member = transport.members and transport.members.peer
    if session and newBadge then
        local seat = member and member.seat
        if not indices[seat] then seat = session.seat == "host" and "join" or "host" end
        if not badges[seat] then
            -- The HUD folders are named for the viewer. Hud/join contains the host's digit 1.
            local folder = seat == "host" and "join" or seat == "join" and "host" or seat
            badges[seat] = newBadge(path .. "/Hud/" .. folder, seat, settings, transport.importTexture)
        end
        if nativeTeammate and nativeTeammate ~= badges[seat] then nativeTeammate.clear() end
        nativeTeammate = badges[seat]
    end
    local name = member and member.name
    if lastSteamName ~= name then
        lastSteamName, steamNickname = name, nil
        if type(name) == "string" and utf8.len(name) then
            local clean = name:gsub("%c", " ")
            if clean:find("%S") then steamNickname = clean end
        end
    end
    return steamNickname or fallback or "Teammate"
end

local function beforeLoad()
    -- Drop Unreal references before the old world is torn down. Scope keeps chapter history.
    cachedController, gameplay, avatar, avatarWorld, target, nextControllerSearch = nil, nil, nil, nil, nil, 0
    sceneTime, teammateFrame, animateAvatar, headPosition = nil, nil, nil, nil
    onEdge, animationAction, animationSwing = nil, nil, nil
    badges, nativeTeammate, hidden = {}, nil, true
    bodyYaw, bodyYawAt, bodyGeneration = nil, nil, nil
    remotePose, ownPing, pingRequested = nil, nil, false
    teammateView.clear()
    snapshots.reset()
    resetStats(nil)
    combat.sample(nil, nil, 0, false)
end

local function step()
    if session ~= transport.session then changeRoom(transport.session) end
    local clock = os.clock()
    local waiting = session and not session.connected
    if waiting then
        if session.seat ~= "host" or not transport.location then return end
        if clock < nextLocationAt then
            if frame then frame.waiting = true end
            return
        end
        nextLocationAt = clock + 0.25
    end
    if transport.loading then return end
    if activeLoad ~= transport.generation then
        activeLoad = transport.generation
        cachedController, nextControllerSearch, avatarWorld = nil, 0, nil
    end
    local pc, pawn, world, map, playing, searchTime
    if frame and frame.sampled then
        pc, pawn, world, map, playing = frame.pc, frame.pawn, frame.world, frame.map, frame.playing
        cachedController, nextControllerSearch = pc, frame.nextSearch
    else
        pc, searchTime = playerController(clock, waiting)
        pawn = pc and pc.Pawn
        world = valid(pawn) and pawn:GetWorld()
        map = valid(world) and world:GetFullName():match("^World (/[A-Za-z0-9_/]+)%.")
        playing = map and pawn:GetClass():GetFName():ToString() == "BP_PlayerCharacter_C"
        if frame then
            frame.pc, frame.pawn, frame.world, frame.map = pc, pawn, world, map
            frame.playing, frame.sampled, frame.nextSearch = playing, true, nextControllerSearch
        end
    end
    if waiting then
        if playing then
            if not valid(gameplay) then gameplay = StaticFindObject("/Script/Engine.Default__GameplayStatics") end
            local now, dead = gameplay:GetRealTimeSeconds(pawn), pawn.bIsPlayerDead
            local level, killRun, restarted = scope.update(world, map, gameplay, now, dead, frame)
            if frame then frame.restarted = restarted end
            if level and not killRun and sharedCombat and sharedCombat.hostKills then
                combat.sample(world, map, now, dead, gameplay, level, false)
            end
            if frame then
                -- Preserve the order of console inputs while the host waits for teammates.
                frame.gameplay, frame.now, frame.dead, frame.level = gameplay, now, dead, level
            end
        else
            scope.update(nil, nil)
        end
        return
    end
    if not playing then
        sceneTime = nil
        teammateFrame = nil
        if nativeTeammate then nativeTeammate.clear() end
        teammateView.clear()
        pingRequested, ownPing = false, nil
        if activeWorld then
            cachedController, nextControllerSearch = nil, 0
            publish("X %d")
            setVisible(false)
            activeWorld, target, wasAttacking = nil, nil, false
            previousLocalAction, previousPeerAction = nil, nil
            posturePawn, crouchedWhileHeld, leftGroundWhileCrouched = nil, false, false
            remotePose = nil
            snapshots.reset()
            resetStats(nil)
            combat.sample(nil, nil, 0, false)
            scope.update(nil, nil)
            activeScope, sharedPeer, combatPeer, kills = nil, nil, nil, "-"
            if animateAvatar then animateAvatar() end
        end
        return
    end

    local worldAddress = frame and frame.address or world:GetAddress()
    if avatarWorld ~= worldAddress then
        avatar, target, spawnFailed, animateAvatar, headPosition = nil, nil, false, nil, nil
        avatarWorld, activeWorld = worldAddress, nil
    end
    if activeWorld ~= worldAddress then
        report("[GhostrunnerCoop] Tracking player in " .. map .. "\n")
        activeWorld = worldAddress
        statsSince = nil
        nextControllerSearch = 0
        lastCombatAt = nil
        previousLocalAction, previousPeerAction = nil, nil
        posturePawn, crouchedWhileHeld, leftGroundWhileCrouched = nil, false, false
        remotePose = nil
        activeScope, sharedPeer, combatPeer, kills = nil, nil, nil, "-"
        combat.sample(nil, nil, 0, false)
        sceneTime = nil
        snapshots.reset()
        nextModeCheck, nextPositionAt = 0, 0
    end

    local location, now, dead, attacking
    if frame and frame.now then
        gameplay, location, now, dead, attacking = frame.gameplay, frame.location, frame.now, frame.dead, frame.attacking
    else
        location = pawn:K2_GetActorLocation()
        if not valid(gameplay) then gameplay = StaticFindObject("/Script/Engine.Default__GameplayStatics") end
        now = gameplay:GetRealTimeSeconds(pawn)
        dead = pawn.bIsPlayerDead
        attacking = not dead and pawn.bIsAttackingMelee
        if frame then
            frame.gameplay, frame.location, frame.now = gameplay, location, now
            frame.address, frame.dead, frame.attacking = worldAddress, dead, attacking
        end
    end
    if profile then
        if not statsSince then resetStats(now) end
        checkTrial(now)
        if searchTime then profile("findPC", searchTime) end
    end
    if attacking and not wasAttacking then swing = swing + 1 end
    wasAttacking = attacking

    local started = profile and os.clock()
    local level, killRun, restarted, reset = scope.update(world, map, gameplay, now, dead, frame)
    if frame and restarted then frame.restarted = true end
    if profile then profile("scope", os.clock() - started) end
    local interval = 0.025
    local updatePosition = now >= nextPositionAt
    local fresh = receive(now)
    -- A brief outage should not renegotiate a visit and hide both players.
    -- Only hold an already matched teammate in the same level. X clears immediately.
    local stale = now - remoteTime > 1
    local hold = frame and sharedPeer and level == activeScope and not restarted and now - remoteTime <= 2
    local recentPose = (not stale or hold) and remotePose or nil
    if sharedPeer and not recentPose then scope.renew() end
    local peerVisit, matchingPeer, resident, otherScope, paired = scope.match(recentPose, now)
    local sharingChanged = paired ~= combatPeer
    if level ~= activeScope or sharingChanged or restarted then
        combat.connect(false)
        combatPeer, lastCombatAt, kills = paired, nil, "-"
    end
    if level ~= activeScope or matchingPeer ~= sharedPeer or restarted then
        if level ~= activeScope or restarted then wall = nil end
        lastFresh = nil
        activeScope, sharedPeer = level, matchingPeer
        snapshots.reset()
        previousPeerAction = nil
        ownPing = nil
    end

    if level and (not session or session.share) and (not lastCombatAt or now - lastCombatAt >= combatIntervalSeconds) then
        local _, revived
        if profile then started = os.clock() end
        attempt, _, revived = combat.sample(world, map, now, dead, gameplay, level, killRun, restarted, reset)
        if profile then profile("sample", os.clock() - started) end
        if revived then
            scope.renew(true)
            if frame then frame.restarted = true end
            peerVisit, matchingPeer, resident, otherScope = scope.match(recentPose, now)
            sharedPeer, combatPeer, kills, ownPing, previousPeerAction = nil, nil, "-", nil, nil
            snapshots.reset()
        end
        -- Deaths observed up to this point belong to the local play before meeting up.
        if combatPeer then
            if sharingChanged then combat.connect(true, resident) end
            if profile then started = os.clock() end
            if not stale then combat.apply(recentPose, dead, killRun) end
            if profile then profile("apply", os.clock() - started) end
            kills = combat.outgoing(now)
        end
        lastCombatAt = now
    elseif not level then
        combat.sample(nil, nil, 0, false)
    end
    if frame and level then
        local index = indices[remoteSeat]
        frame.level = level
        frame.visit[index] = scope.visit()
        if not stale and combatPeer then
            frame.peers[index] = combatPeer
            frame.targets[remoteSeat] = recentPose
        end
    end
    if matchingPeer and fresh then
        if profile then
            if lastFresh and now > lastFresh then gaps[#gaps + 1] = (now - lastFresh) * 1000 end
            lastFresh, received = now, received + 1
        end
        snapshots.push(remotePose, now)
    end
    if pingRequested then
        pingRequested = false
        if matchingPeer and not dead and pawn.CharacterMovement:IsMovingOnGround() and not gameplay:IsGamePaused(world) then
            local capsule = pawn.CapsuleComponent
            if valid(capsule) then
                pingID = pingID + 1
                ownPing = {id = pingID, x = location.X, y = location.Y,
                    z = location.Z - capsule:GetScaledCapsuleHalfHeight() + 28, untilAt = now + 10}
                if trial then print("[GhostrunnerCoop] HUD meeting point sent\n") end
            end
        end
    end
    if updatePosition then
        -- Retain the phase after a late frame, without sending a burst of duplicate poses.
        local cadence = math.max(nextPositionAt, now - interval)
        nextPositionAt = cadence + (math.floor((now - cadence) / interval) + 1) * interval
        publishPose(scope.encode(peerVisit), pc, pawn, location, dead, now)
    end

    if not matchingPeer then
        teammate.update(now, {scope = level, otherScope = otherScope})
        teammateFrame = nil
        if nativeTeammate then nativeTeammate.clear() end
        teammateView.clear()
        previousPeerAction, onEdge = nil, nil
        if sceneTime and animateAvatar then animateAvatar() end
        sceneTime = nil
        setVisible(false)
        target = nil
        snapshots.reset()
        return
    end
    local displayPose, interpolated = snapshots.sample(now)
    if not displayPose then return end
    if frame then frame.poses[remoteSeat] = displayPose end
    local nickname = syncTeammate(recentPose.nickname)
    local hudInput = {scope = level, peer = matchingPeer, otherScope = otherScope, resident = resident, ready = true,
        nickname = nickname, location = {x = location.X, y = location.Y, z = location.Z}}
    local hud = teammate.update(now, hudInput)
    if recentPose.ping then
        teammate.setPing(now, level, recentPose.ping, matchingPeer)
        local markers = teammate.update(now, hudInput)
        hud.ping = markers.ping
    end
    local function describe(drawTime, onscreen, distanceCm, heightCm)
        hudInput.onscreen, hudInput.height = onscreen, heightCm / 100
        local state = teammate.update(drawTime, hudInput)
        local mode = state.mode
        if not mode then return end
        local height = state.height == "up" and " ↑" or state.height == "down" and " ↓" or ""
        local distance = string.format("%d m%s", math.floor(distanceCm / 100 + 0.5), height)
        return {kind = mode == "edge" and "arrow" or mode,
            label = mode == "name" and nickname or nil, distance = distance}
    end
    local function updateTeammateView(drawTime, pose)
        if teammateView.due and not teammateView.due(drawTime) then return end
        local ping = hud.ping
        if ping then
            ping.label = nickname .. " 的会合点"
        elseif ownPing and ownPing.untilAt > drawTime then
            ping = {x = ownPing.x, y = ownPing.y, z = ownPing.z, label = "已标记会合点", own = true}
        end
        local anchor, head, rig, headBone
        if useHeadAnchor and target and not hidden and headPosition then
            head, rig, headBone = headPosition()
        end
        if head then
            local yaw = math.rad(target.Yaw)
            local c, s = math.cos(yaw), math.sin(yaw)
            anchor = {X = target.X + c * head.X - s * head.Y, Y = target.Y + s * head.X + c * head.Y,
                Z = target.Z + head.Z}
        end
        local finishOverlay
        local function drawOverlay(raise)
            local own
            if remoteSeat and ping and not ping.own and ownPing and ownPing.untilAt > drawTime then
                own = {x=ownPing.x, y=ownPing.y, z=ownPing.z, label="已标记会合点"}
            end
            local plateRaise
            onEdge, finishOverlay, plateRaise = teammateView.update(pc, pose, location, drawTime, describe,
                hud.toast and hud.toast.text, ping, anchor, raise, own, frame, true,
                not dead and not stale and pose.action ~= "death" and rig)
            return onEdge, plateRaise
        end
        if nativeTeammate then
            local dx, dy, dz = pose.x - location.X, pose.y - location.Y, pose.z - location.Z
            local badgeStarted = profile and os.clock()
            local ready = nativeTeammate.update(avatar, world, pc, rig, headBone, nickname,
                math.sqrt(dx * dx + dy * dy + dz * dz), drawTime, pose.action == "death", dz, drawOverlay)
            if finishOverlay then finishOverlay(ready) end
            if profile then profile("nameplate", os.clock() - badgeStarted) end
            if ready or finishOverlay then return end
        end
        drawOverlay()
    end
    teammateFrame = updateTeammateView
    if hud.joined then report("[GhostrunnerCoop] HUD joined: " .. nickname .. "\n") end
    if spawnFailed then
        updateTeammateView(now, displayPose)
        return
    end
    if checkMovement and displayPose.action ~= previousPeerAction then
        print(string.format("[GhostrunnerCoop] Peer action=%s time=%.3f speed=%.0f\n",
            displayPose.action, now, displayPose.speed))
        previousPeerAction = displayPose.action
    end

    -- A character's location is its capsule center. A standalone mesh's origin is at its feet.
    local desired = {X = displayPose.x, Y = displayPose.y, Z = displayPose.z - 88}
    if not valid(avatar) then
        -- A mesh, poseable component and sword are expensive to initialize together.
        -- Only defer visual setup. Visits, kills and incoming poses have already advanced.
        if frame and frame.spawned then return end
        if frame then frame.spawned = true end
        sceneTime = nil
        local ok, err = pcall(spawnAvatar, pawn, world, desired, {Pitch = 0, Yaw = displayPose.yaw, Roll = 0})
        if not ok then
            spawnFailed = true
            report("[GhostrunnerCoop] " .. tostring(err) .. "\n")
            return
        end
    end
    if not sceneTime then lastAnimationFrame = nil end
    sceneTime = now
    if motionMode == "snapshot" then displayAvatar(displayPose, interpolated, now) end
    local dx = desired.X - location.X
    local dy = desired.Y - location.Y
    local dz = desired.Z + 88 - location.Z
    local distanceSq = dx * dx + dy * dy + dz * dz
    local hideNear = not settings or settings.hideNear ~= false
    setVisible(not hideNear or distanceSq >= 110 * 110)
    local quality = settings and settings.animation or 2
    if hidden or onEdge or distanceSq > 8000 * 8000 then
        animationRate = 10
    elseif distanceSq > 3000 * 3000 then
        animationRate = distantRates[quality]
    else
        animationRate = nearRates[quality]
    end
    if motionMode == "snapshot" then
        updateAnimation(displayPose, now)
        updateTeammateView(now, displayPose)
    end
end

return {
    step=step, display=displayFrame, resetStats=resetStats, beforeLoad=beforeLoad,
    ping=function() pingRequested = true end,
    clear=function() changeRoom({connected=false}) end,
}
end

local lanes, active, inbox = {}, {}, {}
local currentRoom, currentLoad
local radar, mechanisms, killrun, teammateActions, loadedAt, doors
if transport.seats then
    transport.gameplayLog = report
    doors = dofile(scripts .. "combat_doors.lua")(sharedCombat, report)
    local function sendWorld(payload)
        return transport.command("world|" .. payload)
    end
    local vrSync = dofile(scripts .. "vr_sync.lua")(scripts, sendWorld, report)
    mechanisms = dofile(scripts .. "mechanisms.lua")(sendWorld, report, vrSync)
    killrun = dofile(scripts .. "killrun.lua")(sendWorld, runID)
    teammateActions = dofile(scripts .. "teammate_actions.lua")(transport, report)
    function transport.teleport(seat, selectedId)
        return teammateActions.teleport(frame, seat, selectedId)
    end
    function transport.interaction(role, payload)
        local room = transport.session
        if payload:sub(6,10) == "race " then
            return killrun.receive(indices[role], payload, indices[room.seat], room)
        end
        return mechanisms.receive(indices[role], payload, indices[room.seat], room)
    end
    function transport.beforeLoad()
        loadedAt = nil
        doors.clear()
        mechanisms.clear(true, frame and frame.world)
        frame, frameStats = nil, nil
        sharedCombat.scan, sharedCombat.remote = nil, nil
        killrun.clear()
        radar.clear(true)
        for _, lane in pairs(lanes) do lane.peer.beforeLoad() end
    end
    function transport.afterLoad(inMenu)
        if not inMenu and transport.session.seat then loadedAt = os.clock() end
    end
    radar = dofile(scripts .. "radar.lua")(path, transport.importTexture)
else
    active[1] = newPeer(transport)
end

function transport.rally()
    if not transport.chatOpen then
        for _, peer in ipairs(active) do peer.ping() end
    end
end
if not transport.driveFrame then RegisterKeyBind(Key.V, transport.rally) end

-- Each remote player has an independent visit, snapshot buffer, animation
-- and kill queue. New seats start with the host's confirmed campaign progress.
local function makeLane(index, role)
    local link = setmetatable({members={}}, {__index=transport})
    function link.publish(line) return transport.publish(index .. line) end
    function link.receive()
        local data = inbox[index]
        inbox[index] = nil
        return data
    end
    return {peer=newPeer(link, role), link=link}
end

local function setSegment(member, row, pending)
    if member.segment == row and member.segmentPending == pending then return end
    member.segment, member.segmentPending = row, pending
    transport.segmentsChanged = true
end

-- The menu has no pawn, so observe scoped packets before the actor update.
-- Never turn a stale VR destination into a trip to the chapter entrance.
local function observeSegment(member, packet)
    if member.mode ~= "classic" then
        setSegment(member, nil)
        member.segmentAt = nil
    elseif packet or not member.segmentAt or os.clock() - member.segmentAt > 2 then
        setSegment(member, classicSegment(member.level, nil, packet))
        if packet then member.segmentAt = os.clock() end
    end
end

local function preparePeers()
    local room = transport.session
    if currentLoad ~= transport.generation or currentRoom ~= room then
        sharedCombat.scan, sharedCombat.remote, frameStats = nil, nil, nil
        local sameHost = currentRoom and room.code and room.code == currentRoom.code
            and currentRoom.seat == "host" and room.seat == "host"
        if currentLoad ~= transport.generation or not sameHost then
            mechanisms.clear(currentLoad ~= transport.generation, frame and frame.world)
            killrun.clear()
        end
        radar.clear(currentLoad ~= transport.generation)
        currentLoad, currentRoom = transport.generation, room
    end
    sharedCombat.hostKills = room.seat == "host" and room.share and transport.hostKills or nil
    active, inbox = {}, {}
    while true do
        local data = transport.receive()
        if not data then break end
        local index = tonumber(data:sub(1,1))
        if roles[index] then inbox[index] = data:sub(2) end
    end
    for index, role in ipairs(roles) do
        local member = room.connected and role ~= room.seat and transport.seats[role]
        -- Keep publishing the host's current chapter while its room is empty.
        local waiting = not room.connected and room.seat == "host" and index == 2
        local lane = lanes[index]
        if member or waiting then
            if not lane then
                lane = makeLane(index, role)
                lanes[index] = lane
            end
            local identity = member and member.identity or member and member.id or "waiting"
            if lane.room ~= room or lane.identity ~= identity then
                if lane.identity and lane.identity ~= identity then killrun.leave(index) end
                if lane.room == room then lane.peer.clear() end
                lane.room, lane.identity = room, identity
                lane.link.session = room
            end
            if member then observeSegment(member, inbox[index]) end
            lane.link.members.peer = member
            active[#active+1] = lane.peer
        elseif lane and lane.room then
            killrun.leave(index)
            lane.peer.clear()
            lane.room, lane.identity, lane.link.members.peer = nil, nil, nil
        end
    end
    if not frame or frame.players ~= #active + 1 then frameStats = nil end
    frame = {poses={}, targets={}, visit={}, peers={}, players=#active + 1,
        room=room, load=currentLoad, round=room.killRound}
end

local function step()
    if transport.loading then return end
    if transport.seats then preparePeers() end
    for _, peer in ipairs(active) do peer.step() end
    if frame then doors.update(frame, currentRoom) end
    if frame and not frame.waiting then
        local me = transport.seats[currentRoom.seat]
        if me and frame.chapter then
            if me.mode == "classic" then
                local row = frame.chapter.mode == "classic" and frame.chapter.row or nil
                setSegment(me, classicSegment(me.level, row))
            else
                setSegment(me, nil)
            end
        end
        if loadedAt and frame.level then
            -- Start after the native map load. Pairing and avatar setup can complete later.
            report(string.format("[GhostrunnerCoop] Resume map=%s generation=%d scopeReadyMs=%.1f\n",
                frame.map, currentLoad, (os.clock() - loadedAt) * 1000))
            loadedAt = nil
        end
        mechanisms.update(frame.world, frame.map, frame.gameplay, frame.now, frame.dead,
            frame.level and frame.chapter.deviceScope, indices[currentRoom.seat], frame.visit, frame.peers, frame.pawn, currentRoom)
        killrun.update(frame, currentRoom)
        local radarWorld = (not settings or settings.radar ~= false) and currentRoom.connected and frame.now and frame.world
        radar.update(radarWorld, frame.pc, frame.location, frame.poses, frame.now)
    end
end

report("[GhostrunnerCoop] Steam v1.2.1 gameplay ready (40 Hz, adaptive 65-140 ms)\n")
report("[GhostrunnerCoop] EngineTick available " .. tostring(not not frameAvailable) .. ", motion=" .. motionMode .. ", diagnostics=" .. tostring(trial) .. "\n")

local lastError
local function updateSession()
    if not transport.seats then currentRoom = transport.session end
    local ok, err = pcall(step)
    if not ok and lastError ~= tostring(err) then
        lastError = tostring(err)
        report("[GhostrunnerCoop] " .. lastError .. "\n")
    end
end

if frameAvailable then
    local sessionInterval = 1 / 60
    local nextStepAt = 0
    local function runFrame()
        if transport.loading then return end
        local clock = os.clock()
        if clock >= nextStepAt or currentRoom ~= transport.session or transport.rosterChanged then
            local phase = math.max(nextStepAt, clock - sessionInterval)
            nextStepAt = phase + (math.floor((clock - phase) / sessionInterval) + 1) * sessionInterval
            updateSession()
        end
        local ok, err = pcall(function()
            for _, peer in ipairs(active) do peer.display() end
        end)
        if frame and frame.now and currentRoom.connected then
            measureFrame(clock, (os.clock() - clock) * 1000)
        else
            frameStats = nil
        end
        if not ok then
            report("[GhostrunnerCoop] Frame update disabled: " .. tostring(err) .. "\n")
            frameAvailable, motionMode = false, "snapshot"
            for _, peer in ipairs(active) do peer.resetStats(nil) end
        end
    end
    if transport.driveFrame then return runFrame end
    LoopInGameThreadAfterFrames(1, runFrame)
elseif transport.driveFrame then
    return updateSession
else
    LoopInGameThreadWithDelay(8, updateSession)
end
end

return start(...)
