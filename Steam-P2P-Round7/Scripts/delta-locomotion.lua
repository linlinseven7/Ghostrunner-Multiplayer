-- Public Quaternius motions and lightweight poses for the friends' build.
local scripts = ... or assert(os.getenv("GHOSTRUNNER_COOP_SCRIPTS"))
local slideTracks = dofile(scripts .. "slide-tracks.lua")
local swordTracks = dofile(scripts .. "selected-sword-tracks.lua")
local parkour = dofile(scripts .. "parkour-tracks.lua")
local function wallJump(action)
    return action == "wall-jump-left" or action == "wall-jump-right"
end
local slideEntryTime, slideExitTime = 0.18, 0.28
local takeoffTime, landingTime = 0.25, 0.32

-- First frame of Quaternius UAL 1 Crouch_Idle_Loop (CC0), retargeted to Jack.
local crouchFrame = {
    -13.290, 3.300, 19.010, 0, 0, 0, 14.880, 0.060, 30.150, -5.970, -5.990, 31.720,
    0, 13.080, -0.010, -3.560, 26.220, -13.100, -12.160, -10.610, -42.610, -12.230, -3.740, -21.950,
    0, 0, 0, 1.990, -25.300, -12.320, -54.840, -5.490, -108.870, -0.410, -10.020, -7.900,
    2.810, 3.130, -11.350, -2.230, -5.170, -29.270, 25.770, -22.090, -125.540, -4.360, -22.820, 85.300,
    2.220, -1.020, 9.490, -0.530, -3.070, -76.140, 1.630, 9.950, 125.860, 17.160, 0.090, -24.350, -46.890,
}

local function clamp(value, low, high)
    return math.max(low, math.min(high, value))
end

return function(tracks)
    local index = {}
    for joint, entry in ipairs(tracks.bones) do index[entry[1]] = (joint - 1) * 3 end
    local fields = #tracks.bones * 3 + 1
    local neutral = {}
    for field = 1, fields do neutral[field] = 0 end

    local function still(label, row)
        return {label = label, duration = 1, frames = {row, row}}
    end

    local recovery = swordTracks.S2.frames
    local stand = still("Sword Regular B recovery", recovery[#recovery])
    local crouch = still("Crouch Idle", crouchFrame)
    local slide = {}
    for key, clip in pairs(slideTracks) do
        if key ~= "bones" then
            local frames = {}
            for frame, source in ipairs(clip.frames) do
                local row = {table.unpack(stand.frames[1])}
                for joint, bone in ipairs(slideTracks.bones) do
                    local target = assert(index[bone], bone)
                    for axis = 1, 3 do row[target + axis] = source[(joint - 1) * 3 + axis] end
                end
                row[fields] = source[#source]
                frames[frame] = row
            end
            slide[key] = {label = "Slide " .. key, duration = clip.duration, frames = frames}
        end
    end

    local gaitRow, aimRow = {}, {table.unpack(neutral)}
    local gait, aim = still("Directional gait", gaitRow), still("View aim", aimRow)
    local aimLayers = {{clip = aim, weight = 1}}
    tracks.aimBones = {neck_01 = true, head = true}

    local previous, actionSince, slideExited, landed, lastTime, slidePhase, phase, moving
    local wallPhase, alreadyAirborne

    local function reset()
        previous, actionSince, slideExited, landed, lastTime = nil, nil, nil, nil, nil
        slidePhase, phase, moving = 0, 0, false
        wallPhase, alreadyAirborne = 0, false
    end

    local function draw(key, clip, progress)
        return {key = key, clip = clip, progress = progress}
    end

    local function gaitSample(pose, speed, elapsed, crouched)
        local base = (crouched and crouch or stand).frames[1]
        for field = 1, fields do gaitRow[field] = base[field] end
        local run = crouched and clamp((speed - 180) / 310, 0, 1) or clamp((speed - 270) / 530, 0, 1)
        local pace = clamp(speed / (crouched and 165 or 240), 0.55, 2.8)
        phase = (phase + elapsed * pace) % 1
        local vx, vy = pose.vx, pose.vy
        local heading = vx and vy and vx * vx + vy * vy > 1
            and math.atan(vy, vx) - math.rad(pose.yaw or 0) or 0
        local stride = math.sin(phase * 2 * math.pi)
        local forward, lateral = math.cos(heading), math.sin(heading)
        local reach = crouched and (13 + 11 * run) or (22 + 22 * run)
        local function step(side, wave)
            local thigh = index["thigh_" .. side]
            local calf = index["calf_" .. side]
            local foot = index["foot_" .. side]
            gaitRow[thigh + 1] = base[thigh + 1] + wave * lateral * reach * 0.55
            gaitRow[thigh + 3] = base[thigh + 3] - wave * forward * reach
            local lift = math.max(0, wave) * (crouched and 16 or 22 + 20 * run)
            gaitRow[calf + 3] = base[calf + 3] + lift
            gaitRow[foot + 3] = base[foot + 3] - lift * 0.45
        end
        step("l", stride)
        step("r", -stride)
        gaitRow[index.spine_02 + 2] = base[index.spine_02 + 2] + stride * (3 + 4 * run)
        gaitRow[index.spine_02 + 3] = base[index.spine_02 + 3] - 5 * run
        gaitRow[fields] = base[fields] + math.abs(stride) * (crouched and 2 or 4)
        return draw(crouched and "crouch-move" or "stand-move", gait, 0)
    end

    local function sample(pose, now, cutting)
        if not pose then reset() return end
        local action, speed = pose.action or "none", pose.speed or 0
        local elapsed = clamp(now - (lastTime or now), 0, 0.1)
        lastTime = now
        if action ~= previous then
            if action == "none" or action == "jump" then
                -- Leaving a wall or a ride has already supplied the takeoff.
                if previous == "grapple" or parkour[previous] then
                    alreadyAirborne = not pose.grounded
                    if pose.grounded and action == "none" and wallJump(previous) then landed = now end
                end
            else
                alreadyAirborne, landed, slideExited = false, nil, nil
            end
            wallPhase = 0
            if action == "slide" then slideExited, slidePhase = nil, 0 end
            if previous == "slide" and pose.grounded and action == "none" then slideExited = now end
            if previous == "jump" and pose.grounded and action == "none" then landed = now end
            previous, actionSince = action, now
        end
        local age = now - actionSince
        if pose.grounded and alreadyAirborne then
            if action == "none" then landed = now end
            alreadyAirborne = false
        end
        if action == "grapple" then
            local progress = (age / parkour.grappleLow.duration) % 1
            local hook = draw(action, parkour.grappleLow, progress)
            hook.secondary, hook.secondaryProgress = parkour.grappleHigh, progress
            hook.weight = clamp(((pose.pitch or 0) + 14) / 79, 0, 1)
            return hook
        end
        local clip = parkour[action]
        if clip then
            if action == "wall-left" or action == "wall-right" then
                wallPhase = (wallPhase + elapsed * clamp(speed / 850, 0.66, 1.35) / clip.duration) % 1
                return draw(action, clip, wallPhase)
            end
            if wallJump(action) then return draw(action, clip, age / clip.duration) end
            return draw(action, clip, (age / clip.duration) % 1)
        end
        if action == "death" then return draw("death", tracks.death, age / tracks.death.duration) end
        if action == "climb" or action == "climb-low" then
            local duration = action == "climb-low" and 0.45 or tracks.climb.duration
            return draw(action, tracks.climb, age / duration)
        end
        if action == "slide" then
            if not pose.grounded then return draw("slide-fall", slide.loop, slidePhase) end
            if age < slideEntryTime then return draw("slide-start", slide.entry, age / slideEntryTime) end
            slidePhase = ((age - slideEntryTime) / slide.loop.duration) % 1
            return draw("slide-loop", slide.loop, slidePhase)
        end
        if pose.dashing then return end
        if not pose.grounded then
            slideExited, landed, moving = nil, nil, false
            if action == "crouch" then return draw("crouch-fall", crouch, 0) end
            if alreadyAirborne and (action == "jump" or action == "none") then
                return draw("jump-air", tracks.jumpAir, (age / tracks.jumpAir.duration) % 1)
            end
            if action == "jump" or (action == "none" and cutting) then
                if age < takeoffTime then return draw("jump-start", tracks.jumpStart, age / takeoffTime) end
                return draw("jump-air", tracks.jumpAir, ((age - takeoffTime) / tracks.jumpAir.duration) % 1)
            end
            return
        end
        if action == "crouch" then
            slideExited, landed = nil, nil
        elseif action == "none" then
            if slideExited and now - slideExited < slideExitTime then
                return draw("slide-end", slide.exit, (now - slideExited) / slideExitTime)
            end
            if landed and now - landed < landingTime then
                return draw("jump-land", tracks.jumpLand, (now - landed) / landingTime)
            end
        else
            return
        end
        moving = speed >= (moving and 24 or 42)
        if moving then return gaitSample(pose, speed, elapsed, action == "crouch") end
        phase = 0
        if action == "crouch" then return draw("crouch-idle", crouch, 0) end
        return draw("stand-idle", stand, 0)
    end

    local function sampleAim(pose)
        if not pose or not pose.grounded or pose.dashing
            or (pose.action and pose.action ~= "none" and pose.action ~= "crouch") then return {} end
        local pitch, yaw = clamp(pose.pitch or 0, -75, 75), clamp(pose.aimYaw or 0, -85, 85)
        aimRow[index.neck_01 + 2], aimRow[index.neck_01 + 3] = yaw * 0.35, -pitch * 0.32
        aimRow[index.head + 2], aimRow[index.head + 3] = yaw * 0.45, -pitch * 0.48
        return aimLayers
    end

    reset()
    return {reset = reset, sample = sample, sampleAim = sampleAim}
end
