local componentSpace = 1
local unitScale = {X = 1, Y = 1, Z = 1}
local identity = {Translation = {X = 0, Y = 0, Z = 0}, Rotation = {X = 0, Y = 0, Z = 0, W = 1},
    Scale3D = unitScale}
local scripts, room = ...
scripts = scripts or assert(os.getenv("GHOSTRUNNER_COOP_SCRIPTS"))
local slideTracks = dofile(scripts .. "slide-tracks.lua")
local quaterniusTracks = dofile(scripts .. "quaternius-tracks.lua")
local quaterniusMotion = dofile(scripts .. "quaternius-motion.lua")
local deltaTracks = assert(loadfile(scripts .. "delta-tracks.lua"))(scripts)
local deltaLocomotion = assert(loadfile(scripts .. "delta-locomotion.lua"))(scripts)
local swordTracks = dofile(scripts .. "selected-sword-tracks.lua")
local slideEntrySeconds, slideExitSeconds = 0.18, 0.28
local crouchEntrySeconds, crouchExitSeconds = 0.24, 0.26
local checkMotion = os.getenv("GHOSTRUNNER_COOP_MOTION_CHECK") == "1"
local allowPreview = os.getenv("GHOSTRUNNER_COOP_DELTA_TEST") == "1"

local function loadCrouchTracks()
    local load = loadfile(scripts .. "crouch-tracks.lua")
    if not load then return end
    local ok, tracks = pcall(load)
    if not ok or type(tracks) ~= "table" or type(tracks.bones) ~= "table" then return end
    if #tracks.bones ~= #slideTracks.bones then return end
    for index, name in ipairs(slideTracks.bones) do
        if tracks.bones[index] ~= name then return end
    end
    for _, key in ipairs({"entry", "idle", "walk", "walkBack", "walkLeft", "walkRight", "exit"}) do
        local clip = tracks[key]
        local optional = key == "walkBack" or key == "walkLeft" or key == "walkRight"
        if clip or not optional then
            if type(clip) ~= "table" or type(clip.duration) ~= "number" or clip.duration <= 0
                or type(clip.frames) ~= "table" or #clip.frames < 2 then return end
            for _, row in ipairs(clip.frames) do
                if type(row) ~= "table" or #row ~= #tracks.bones * 3 + 1 then return end
                for _, value in ipairs(row) do
                    if type(value) ~= "number" or not (math.abs(value) <= 360) then return end
                end
            end
        end
    end
    return tracks
end

local crouchTracks = loadCrouchTracks()

local function valid(object) return object and object:IsValid() end

local function asset(path)
    local value = StaticFindObject(path)
    return valid(value) and value or LoadAsset(path)
end

local function copyRotation(rot)
    return {Pitch = rot.Pitch, Yaw = rot.Yaw, Roll = rot.Roll}
end

-- Each offset is expressed in the mesh's reference orientation. Convert it
-- through the current parent so the engine stores the corresponding local pose.
local function offsetBone(rig, mathLibrary, bone, delta, parentDelta)
    -- Full-body tracks are ordered parent first. Carry their component-space
    -- deltas down the chain instead of reading the parent back from Unreal.
    local combined = parentDelta and copyRotation(mathLibrary:ComposeRotators(delta, parentDelta))
    -- PoseableMesh stores the child relative to its parent. An unchanged
    -- offset therefore follows a moving parent without another component write.
    local previous = bone.offset
    if previous and previous.Pitch == delta.Pitch and previous.Yaw == delta.Yaw
        and previous.Roll == delta.Roll then return combined end
    local posed = mathLibrary:ComposeRotators(bone.rest, combined or delta)
    if bone.parent and not combined then
        local parent = rig:GetBoneRotationByName(bone.parent, componentSpace)
        local currentFromRest = mathLibrary:ComposeRotators(bone.inverseParent, copyRotation(parent))
        posed = mathLibrary:ComposeRotators(copyRotation(posed), copyRotation(currentFromRest))
    end
    rig:SetBoneRotationByName(bone.name, copyRotation(posed), componentSpace)
    if not bone.sharedArm then bone.offset = delta end
    return combined
end

local function currentOffset(rig, mathLibrary, bone, component)
    -- Preserve the engine's canonical Euler representation near a pitch pole.
    if not component and bone.offset and math.abs(bone.offset.Pitch) < 89 then return bone.offset end
    component = component or copyRotation(rig:GetBoneRotationByName(bone.name, componentSpace))
    local parent = copyRotation(rig:GetBoneRotationByName(bone.parent, componentSpace))
    local parentDelta = mathLibrary:ComposeRotators(bone.inverseParent, parent)
    local offsetFromRest = mathLibrary:ComposeRotators(copyRotation(mathLibrary:NegateRotator(bone.rest)), component)
    return copyRotation(mathLibrary:ComposeRotators(copyRotation(offsetFromRest),
        copyRotation(mathLibrary:NegateRotator(copyRotation(parentDelta)))))
end

local boneParents = {
    {"spine_01", "Pelvis"}, {"thigh_l", "Pelvis"}, {"thigh_r", "Pelvis"},
    {"calf_l", "thigh_l"}, {"calf_r", "thigh_r"}, {"upperarm_l", "clavicle_l"},
    {"upperarm_r", "clavicle_r"}, {"lowerarm_l", "upperarm_l"},
    {"lowerarm_r", "upperarm_r"}, {"hand_r", "lowerarm_r"},
}

local function vector(x, y, z)
    return {X = x, Y = y, Z = z}
end

local function difference(a, b)
    return vector(a.X - b.X, a.Y - b.Y, a.Z - b.Z)
end

local function dot(a, b)
    return a.X * b.X + a.Y * b.Y + a.Z * b.Z
end

local function cross(a, b)
    return vector(a.Y * b.Z - a.Z * b.Y, a.Z * b.X - a.X * b.Z, a.X * b.Y - a.Y * b.X)
end

local function unit(a)
    local length = math.sqrt(dot(a, a))
    return length > 0.0001 and vector(a.X / length, a.Y / length, a.Z / length) or vector(0, 0, 0)
end

local function rotation(pitch, yaw, roll)
    return {Pitch = pitch, Yaw = yaw, Roll = roll}
end

-- Arm rotations from the selected Quaternius recovery stills, fitted to Jack's sword mount.
local idleGrip = {
    ["crouch-idle"] = { -- C2 frame 44 at 24 fps (zero-based)
        upperarm_l = rotation(-44.825, -15.609, -2.686),
        lowerarm_l = rotation(-10.883, 6.830, 1.561),
        hand_l = rotation(10.739, 18.412, -2.703),
        upperarm_r = rotation(25.080, -16.874, 1.140),
        lowerarm_r = rotation(8.987, -10.634, -11.521),
        hand_r = rotation(-27.898, 7.666, -20.428),
    },
    ["stand-idle"] = { -- S2 frame 44 at 24 fps (zero-based)
        upperarm_l = rotation(-26.646, 15.269, -21.811),
        lowerarm_l = rotation(-9.520, 3.642, -1.667),
        hand_l = rotation(8.743, 15.028, -6.672),
        upperarm_r = rotation(31.193, -29.335, -12.700),
        lowerarm_r = rotation(6.636, -0.554, -21.122),
        hand_r = rotation(-27.631, 8.123, -20.803),
    },
}

local function aim(mathLibrary, from, toward, limit)
    local start, finish = unit(from), unit(toward)
    local angle = math.deg(math.acos(math.max(-1, math.min(1, dot(start, finish)))))
    local axis = unit(cross(start, finish))
    if dot(axis, axis) == 0 then return rotation(0, 0, 0) end
    return copyRotation(mathLibrary:RotatorFromAxisAndAngle(axis, math.min(angle, limit or 180)))
end

local function rotate(mathLibrary, direction, rot)
    local x = mathLibrary:GetForwardVector(rot)
    local y = mathLibrary:GetRightVector(rot)
    local z = mathLibrary:GetUpVector(rot)
    return vector(direction.X * x.X + direction.Y * y.X + direction.Z * z.X,
        direction.X * x.Y + direction.Y * y.Y + direction.Z * z.Y,
        direction.X * x.Z + direction.Y * y.Z + direction.Z * z.Z)
end

local function boneNames(rig)
    local names, lowerNames = {}, {}
    for index = 0, rig:GetNumBones() - 1 do
        local name = rig:GetBoneName(index)
        local label = name:ToString()
        names[label], lowerNames[label:lower()] = name, name
    end
    names.head = lowerNames.head
    return names, lowerNames
end

local function prepareBones(rig, mathLibrary, names, lowerNames)
    local bones = {}
    -- The animation tracks share the same reference pose during setup.
    local restPose = {}
    local function joint(pose, name)
        if not pose[name] then
            pose[name] = {rest = copyRotation(rig:GetBoneRotationByName(name, componentSpace))}
        end
        return pose[name]
    end
    local function addBone(label, parentLabel, live)
        local bone, parent = lowerNames[label:lower()], lowerNames[parentLabel:lower()]
        if not bone or not parent then return nil end
        -- Grip setup moves each finger before reading its next joint.
        local pose = live and {} or restPose
        local child, base = joint(pose, bone), joint(pose, parent)
        if not base.inverse then base.inverse = copyRotation(mathLibrary:NegateRotator(base.rest)) end
        -- All track sets driving a joint share its last applied local offset.
        if not child.name then
            child.name, child.parent, child.inverseParent = bone, parent, base.inverse
            if not live then child.offset = rotation(0, 0, 0) end
        end
        return child
    end
    for _, entry in ipairs(boneParents) do
        bones[entry[1]] = assert(addBone(entry[1], entry[2]), "Peer animation bone unavailable: " .. entry[1])
    end
    local function point(name)
        local p = rig:GetBoneLocationByName(names[name], componentSpace)
        return vector(p.X, p.Y, p.Z)
    end
    return bones, point, addBone
end

local function prepareGrip(rig, mathLibrary, names, point, addBone)
    local grip = vector(0, 0, 0)
    if not (names.index_01_r and names.middle_01_r and names.pinky_01_r) then return grip end

    local index, pinky = point("index_01_r"), point("pinky_01_r")
    local palmDirection = unit(difference(point("middle_01_r"), point("hand_r")))
    local knuckles = difference(index, pinky)
    local inward = unit(cross(palmDirection, knuckles))
    local palm = vector((index.X + pinky.X) * 0.5, (index.Y + pinky.Y) * 0.5, (index.Z + pinky.Z) * 0.5)
    local center = vector(palm.X + 3 * inward.X + 2 * palmDirection.X,
        palm.Y + 3 * inward.Y + 2 * palmDirection.Y, palm.Z + 3 * inward.Z + 2 * palmDirection.Z)
    local function curlFinger(finger, angles)
        local parent = "hand_r"
        local hinge
        for index = 1, 3 do
            local label = string.format("%s_0%d_r", finger, index)
            local bone = addBone(label, parent, true)
            if not bone then break end
            local nextBone = string.format("%s_0%d_r", finger, index + 1)
            local direction = names[nextBone] and difference(point(nextBone), point(label))
                or difference(point(label), point(parent))
            local delta
            if finger == "thumb" then
                delta = aim(mathLibrary, direction, difference(center, point(label)), angles[index])
            else
                -- The middle and distal joints keep turning around the knuckle axis, past the palm normal.
                hinge = hinge or unit(cross(direction, inward))
                delta = copyRotation(mathLibrary:RotatorFromAxisAndAngle(hinge, angles[index]))
            end
            offsetBone(rig, mathLibrary, bone, delta)
            parent = label
        end
    end
    curlFinger("index", {42, 62, 24})
    curlFinger("middle", {45, 67, 26})
    curlFinger("ring", {48, 69, 27})
    curlFinger("pinky", {50, 72, 28})
    curlFinger("thumb", {28, 24, 15})

    local socket = rig:GetBoneTransformByName(names.Weapon_r, componentSpace)
    local localCenter = mathLibrary:InverseTransformLocation(socket, center)
    -- The handle mesh extends along +Y from the sword guard. Place its grip in the palm.
    return vector(localCenter.X, localCenter.Y - 8, localCenter.Z)
end

local function attachSword(actor, rig, bone, grip, bladeRotation, parts)
    local class = StaticFindObject("/Script/Engine.SkeletalMeshComponent")
    local folder = "/Game/Visual/Characters/Hero_Swords/Parts/"
    for _, part in ipairs({"SK_Katana_Handle", "SK_Katana_Blade"}) do
        local mesh = asset(folder .. part .. "." .. part)
        if valid(mesh) then
            local component = parts and parts[part] or actor:AddComponentByClass(class, false, identity, false)
            if valid(component) then
                component:SetCollisionEnabled(0)
                component:SetSkeletalMesh(mesh, true)
                component:K2_AttachToComponent(rig, bone, 2, 2, 2, false)
                component:K2_SetRelativeLocation(grip, false, {}, true)
                component:K2_SetRelativeRotation(bladeRotation, false, {}, true)
                component:SetRelativeScale3D(unitScale)
            end
        end
    end
end

local guardForearm = {0.14, 0.98, 0.05}

local function legPose(mathLibrary, point, side, thighDirection, calfDirection)
    local thigh, calf, foot = point("thigh_" .. side), point("calf_" .. side), point("foot_" .. side)
    local thighRotation = aim(mathLibrary, difference(calf, thigh), vector(table.unpack(thighDirection)))
    local unrotate = copyRotation(mathLibrary:NegateRotator(thighRotation))
    local calfRotation = aim(mathLibrary, difference(foot, calf),
        rotate(mathLibrary, vector(table.unpack(calfDirection)), unrotate))
    return thighRotation, calfRotation
end

local function blendRotation(from, to, alpha)
    return rotation(from.Pitch + ((to.Pitch - from.Pitch + 180) % 360 - 180) * alpha,
        from.Yaw + ((to.Yaw - from.Yaw + 180) % 360 - 180) * alpha,
        from.Roll + ((to.Roll - from.Roll + 180) % 360 - 180) * alpha)
end

-- Grip the line with the free hand. Curl toward the palm around the knuckle
-- axis in reference space, independently of arm motion and the sword socket.
local function lineGrip(mathLibrary, names, point, addBone)
    local fingers = {}
    if not (names.index_01_l and names.middle_01_l and names.pinky_01_l) then return fingers end
    local across = difference(point("index_01_l"), point("pinky_01_l"))
    local palm = difference(point("middle_01_l"), point("hand_l"))
    local inward = unit(cross(across, palm))
    for _, finger in ipairs({"index", "middle", "ring", "pinky", "thumb"}) do
        local parent = "hand_l"
        local angles = finger == "thumb" and {28, 23, 12} or {42, 64, 28}
        local axis
        for i, angle in ipairs(angles) do
            local name = finger .. "_0" .. i .. "_l"
            local bone = addBone(name, parent)
            if not bone then break end
            if not axis then
                local second = finger .. "_02_l"
                if not names[second] then break end
                local direction = difference(point(second), point(name))
                local toward = finger == "thumb" and difference(point("middle_01_l"), point(name)) or inward
                axis = unit(cross(direction, toward))
                if dot(axis, axis) == 0 then break end
            end
            local closed = mathLibrary:RotatorFromAxisAndAngle(axis, angle)
            fingers[#fingers+1] = {bone=bone, closed=copyRotation(closed)}
            parent = name
        end
    end
    return fingers
end

local function smoothstep(t)
    t = math.max(0, math.min(1, t))
    return t * t * (3 - 2 * t)
end

local function swordStance(pose)
    local action = pose.action
    if pose.dashing or (action ~= "none" and action ~= "jump" and action ~= "crouch") then return end
    if not pose.grounded then return "J2" end
    if action == "crouch" then return "C2" end
    return "S2"
end

local function sampleTrack(clip, progress)
    local cursor = math.max(0, math.min(1, progress)) * (#clip.frames - 1)
    local index = math.floor(cursor) + 1
    return clip.frames[index], clip.frames[math.min(index + 1, #clip.frames)], cursor % 1
end

local function trackRotation(row, joint)
    local i = (joint - 1) * 3
    return rotation(row[i + 1], row[i + 2], row[i + 3])
end

local function crouchDirection(pose, lastX, lastY, previous)
    if not lastX or not pose.x or not pose.y or not pose.yaw then return previous end
    local dx, dy = pose.x - lastX, pose.y - lastY
    local distanceSquared = dx * dx + dy * dy
    if distanceSquared < 0.09 or distanceSquared > 160 * 160 then return previous end
    local yaw = math.rad(pose.yaw)
    local cosine, sine = math.cos(yaw), math.sin(yaw)
    local forward, right = dx * cosine + dy * sine, -dx * sine + dy * cosine
    local lateral = previous == "walkLeft" or previous == "walkRight"
    if math.abs(right) > math.abs(forward) * (lateral and 0.85 or 1.18) then
        return right > 0 and "walkRight" or "walkLeft"
    end
    return forward >= 0 and "walk" or "walkBack"
end

local function slideSample(action, age, leaving)
    if action == "slide" then
        if age <= slideEntrySeconds then
            return "entry", slideTracks.entry, age / slideEntrySeconds, smoothstep(age / 0.11)
        end
        return "loop", slideTracks.loop, ((age - slideEntrySeconds) / slideTracks.loop.duration) % 1, 1
    end
    if leaving and age < slideExitSeconds then
        return "exit", slideTracks.exit, age / slideExitSeconds, 1 - smoothstep((age - 0.08) / 0.20)
    end
end

local function crouchSample(state, pose, action, age, elapsed, now, transitionFrom, rigZ)
    state.direction = crouchDirection(pose, state.x, state.y, state.direction)
    state.x, state.y = pose.x, pose.y
    local key, progress
    if action == "crouch" then
        if age < crouchEntrySeconds then
            key, progress = "entry", age / crouchEntrySeconds
        else
            local moving = pose.speed >= (state.walking and 18 or 35)
            state.walking = moving
            key = moving and (crouchTracks[state.direction] and state.direction or "walk") or "idle"
        end
    elseif state.leaving and pose.grounded and age < crouchExitSeconds then
        key, progress = "exit", age / crouchExitSeconds
    end
    if key ~= state.key then
        state.key, state.since, state.from, state.fromZ = key, now, state.drawn or transitionFrom, rigZ
        if key == "entry" or key == "idle" or not key then state.walkTime = 0 end
        if checkMotion and key then
            print(string.format("[GhostrunnerCoop] Crouch tracks phase=%s time=%.3f speed=%.0f\n", key, now, pose.speed))
        end
    end
    if not key then state.drawn = nil; return end
    local clip = crouchTracks[key]
    if not progress then
        if key == "idle" then
            progress = ((now - state.since) / clip.duration) % 1
        else
            local speed = type(clip.speed) == "number" and clip.speed > 0 and clip.speed or 170
            state.walkTime = (state.walkTime + elapsed * math.max(0.5, math.min(2.2, pose.speed / speed))) % clip.duration
            progress = state.walkTime / clip.duration
        end
    end
    return key, clip, progress, smoothstep((now - state.since) / 0.10)
end

-- Directions are in mesh space: +Y is forward and -X is the right side.
local movement = {
    slide = {legs = {{0.24, 0.90, -0.36}, {0.12, -0.62, -0.78}, {-0.15, 0.96, -0.22}, {-0.08, 0.94, -0.32}},
        torso = rotation(0, 0, 26), upperLeft = 19, lowerLeft = -28, floor = true},
    crouch = {legs = {{0.20, 0.64, -0.73}, {0.10, -0.57, -0.83}, {-0.20, 0.64, -0.73}, {-0.10, -0.57, -0.83}},
        torso = rotation(0, 0, -18), upperLeft = 8, lowerLeft = -16, stride = 0.38, floor = true},
    ["wall-left"] = {legs = {{0.50, 0.52, -0.65}, {0.50, -0.52, -0.65}, {-0.26, -0.32, -0.91}, {-0.08, -0.60, -0.79}},
        torso = rotation(19, -6, -12), upperLeft = 30, lowerLeft = -32, stride = 0.65},
    ["wall-right"] = {legs = {{0.26, -0.32, -0.91}, {0.08, -0.60, -0.79}, {-0.50, 0.52, -0.65}, {-0.50, -0.52, -0.65}},
        torso = rotation(-19, 6, -12), upperLeft = -14, lowerLeft = -22, stride = 0.65},
    climb = {legs = {{0.18, 0.70, -0.69}, {0.10, -0.55, -0.82}, {-0.21, 0.45, -0.86}, {-0.12, -0.61, -0.78}},
        torso = rotation(0, 0, -30), upperLeft = 8, lowerLeft = -30},
}
movement["climb-low"] = movement.climb

-- Mesh forward is +Y and the sword hand is on the -X side.
-- Each arm has an upper-arm direction, a forearm direction and an optional blade direction.
local function preparePoses(rig, mathLibrary, names, point)
    local bladeDirection = names.Weapon_r and rotate(mathLibrary, vector(0, -1, 0),
        copyRotation(rig:GetBoneRotationByName(names.Weapon_r, componentSpace)))
    local function arm(side, shoulder, forearm, blade)
        local upper = "upperarm_" .. side
        local lower = "lowerarm_" .. side
        local hand = "hand_" .. side
        local naturalUpper = difference(point(lower), point(upper))
        local naturalLower = difference(point(hand), point(lower))
        local upperRot = aim(mathLibrary, naturalUpper, vector(table.unpack(shoulder)))
        local untwist = copyRotation(mathLibrary:NegateRotator(upperRot))
        local lowerRot = aim(mathLibrary, naturalLower, rotate(mathLibrary, vector(table.unpack(forearm)), untwist))
        local wrist = rotation(0, 0, 0)
        if blade and bladeDirection then
            local forearmRot = mathLibrary:ComposeRotators(lowerRot, upperRot)
            local inverse = copyRotation(mathLibrary:NegateRotator(copyRotation(forearmRot)))
            wrist = aim(mathLibrary, bladeDirection, rotate(mathLibrary, vector(table.unpack(blade)), inverse), 50)
        end
        return upperRot, lowerRot, wrist
    end
    local function pose(spine, leftShoulder, leftForearm, rightShoulder, rightForearm, blade)
        local leftUpper, leftLower = arm("l", leftShoulder, leftForearm)
        local rightUpper, rightLower, wrist = arm("r", rightShoulder, rightForearm, blade)
        return {spine, leftUpper, leftLower, rightUpper, rightLower, wrist}
    end
    local idle = pose(rotation(0, 0, 0), {0.25, 0.02, -1}, {0.10, 0.34, -1},
        {-0.28, 0.02, -1}, guardForearm, {0.96, 0.28, 0.08})
    local windup = pose(rotation(0, 19, -6), {0.32, 0.15, -1}, {0.09, 0.58, -0.78},
        {-0.85, -0.37, 0.25}, {-0.04, 0.62, 0.79}, {-0.86, -0.38, 0.37})
    local cut = pose(rotation(0, -8, 7), {0.35, -0.12, -1}, {0.10, 0.33, -1},
        {-0.22, 0.95, -0.08}, {0.38, 0.90, -0.12}, {0.28, 0.93, 0.24})
    local follow = pose(rotation(0, -29, 6), {0.39, -0.31, -1}, {0.15, 0.09, -1},
        {0.04, 0.93, -0.41}, {0.83, 0.39, -0.37}, {0.91, 0.26, -0.31})
    return idle, {{0.11, windup}, {0.21, cut}, {0.30, follow}, {0.49, idle}}
end

-- The same body can be spawned for each seat and after each map change.
-- Keep only computed vectors/rotations, never a mesh, rig or world reference.
local reference
local function referencePoses(body, rig, mathLibrary, names, point)
    local key = body:GetFullName()
    if not reference or reference.key ~= key then
        local points = {}
        local function restPoint(name)
            if not points[name] then points[name] = point(name) end
            return points[name]
        end
        local idle, stages = preparePoses(rig, mathLibrary, names, restPoint)
        local legs, floor = {}, nil
        if names.foot_l and names.foot_r then
            for key, style in pairs(movement) do
                local directions = style.legs
                local leftThigh, leftCalf = legPose(mathLibrary, restPoint, "l", directions[1], directions[2])
                local rightThigh, rightCalf = legPose(mathLibrary, restPoint, "r", directions[3], directions[4])
                legs[key] = {thigh_l = leftThigh, thigh_r = rightThigh, calf_l = leftCalf, calf_r = rightCalf}
            end
            floor = math.min(restPoint("foot_l").Z, restPoint("foot_r").Z)
        end
        reference = {key = key, idle = idle, stages = stages, legs = legs, floor = floor}
    end
    return reference.idle, reference.stages, reference.legs, reference.floor
end

local function swingPose(idle, stages, from, elapsed)
    if not elapsed then return idle end
    local time = 0
    for _, stage in ipairs(stages) do
        if elapsed < stage[1] then
            local t = math.max(0, (elapsed - time) / (stage[1] - time))
            local alpha = t * t * (3 - 2 * t)
            local pose = {}
            for index, a in ipairs(from) do
                pose[index] = blendRotation(a, stage[2][index], alpha)
            end
            return pose
        end
        time, from = stage[1], stage[2]
    end
    return idle
end

return function(actor, source, body, setupNativeSword, parts)
    local class = StaticFindObject("/Script/Engine.PoseableMeshComponent")
    local mathLibrary = StaticFindObject("/Script/Engine.Default__KismetMathLibrary")
    local rig = parts and parts.rig or actor:AddComponentByClass(class, false, identity, true)
    if not valid(rig) then error("Could not create the peer animation component") end
    rig:SetSkeletalMesh(body, true)
    if parts then
        assert(rig:K2_AttachToComponent(source, FName("None"), 2, 2, 2, false), "Peer rig attachment failed")
    else
        actor:FinishAddComponent(rig, false, identity)
    end
    -- UE4SS can leave the scale in the FTransform argument at zero.
    rig:SetRelativeScale3D(unitScale)
    rig:SetCollisionEnabled(0)
    rig:SetComponentTickEnabled(true)
    rig.VisibilityBasedAnimTickOption = 0
    rig:SetVisibility(false, false)

    local bones, names, lowerNames, point, addBone, native, pending, cachedHead
    local donorBones, donorUpper, donorFrom, donorOn, donorZ
    local donorFinished, guardWrist
    local donor = quaterniusMotion(quaterniusTracks)
    local delta = deltaLocomotion(deltaTracks)
    local deltaBones, deltaKey, deltaSince, deltaGeneration, deltaFrom, deltaFromZ, deltaLast, deltaApplied, deltaLogged
    local deltaLastZ, swordCount, slash, slashLast
    local idlePitch, idleAimYaw, idleSwing, idleUntil
    local previewKey, previewSince, nextPreviewCheck = nil, nil, 0
    local neutral = rotation(0, 0, 0)
    local componentDeltas = {root = neutral}
    local fingers, gripWeight = nil, 0
    local phase, previousTime = 0, nil
    local lastSwing, swingAt, swingFrom, lastPose, idle, stages
    local action, startedAt, footRestZ, rigZ = "none", 0, nil, 0
    local legsByAction, lastOffsets, transitionFrom = {}, {}, {}
    local hasSlide, leavingSlide, lastSlidePhase, lastSlidePose, exitFrom, slideTransitionFrom, feetNeedReset
    local crouch = {direction = "walk", walkTime = 0}
    local transitionZ = 0
    local nativeSwordMount = rotation(0, 180, -90)
    local function setRigHeight(height)
        if height ~= rigZ then
            rig:K2_SetRelativeLocation(vector(0, 0, height), false, {}, true)
            rigZ = height
        end
    end

    local function captureDonorOffsets()
        local offsets = {}
        for _, entry in ipairs(quaterniusTracks.bones) do
            local name = entry[1]
            offsets[name] = currentOffset(rig, mathLibrary, donorBones[name])
        end
        return offsets
    end

    local function drawDonor(clip, progress, weight, upperOnly, restoreLower)
        local first, last, fraction = sampleTrack(clip, progress)
        for index, entry in ipairs(quaterniusTracks.bones) do
            local name = entry[1]
            if not upperOnly or donorUpper[name] then
                local offset = clip == quaterniusTracks.guard and name == "hand_r" and guardWrist
                    and currentOffset(rig, mathLibrary, donorBones[name], guardWrist)
                    or blendRotation(trackRotation(first, index), trackRotation(last, index), fraction)
                if weight < 1 then offset = blendRotation(donorFrom[name], offset, weight) end
                offsetBone(rig, mathLibrary, donorBones[name], offset)
            elseif restoreLower and not bones[name] then
                offsetBone(rig, mathLibrary, donorBones[name], neutral)
            end
        end
        return first[#first] + (last[#last] - first[#first]) * fraction
    end

    local function updateSlash(pose, now)
        local stance = swordStance(pose)
        if not stance or (swordCount and pose.swing < swordCount) then
            -- Blend grip and traversal from the last visible sword pose.
            if not stance and slashLast then
                deltaLast, deltaLastZ = slashLast, rigZ
            end
            slash, slashLast = nil, nil
        elseif swordCount and pose.swing > swordCount then
            local clip = swordTracks[stance]
            local useLegs = not clip.upperOnly and (stance ~= "S2" or pose.speed < 42)
            slash = {key = stance, clip = clip, start = now, from = slashLast or (deltaApplied and deltaLast),
                height = rigZ, legs = useLegs and 1 or 0, previousTime = now, count = pose.swing}
        end
        swordCount = pose.swing
        if slash and now - slash.start >= slash.clip.duration then
            slash, slashLast, idlePitch = nil, nil, nil
        end
    end

    local function blendJoint(name, from, to, weight)
        -- The overhead reach crosses the shoulder's Euler pole. Keep the hand
        -- in front of the chest while aiming and while entering/leaving the pose.
        if name == "upperarm_l" and weight > 0 and weight < 1 then
            return copyRotation(mathLibrary:RLerp(from, to, weight, true))
        end
        return blendRotation(from, to, weight)
    end

    local function drawDelta(sample, pose, now)
        local changed = deltaKey ~= sample.key
        if changed then
            deltaKey, deltaSince, deltaFromZ = sample.key, now, deltaApplied and deltaLastZ or rigZ
            deltaFrom = deltaApplied and deltaLast or nil
            if not deltaFrom then
                deltaFrom = {}
                for _, entry in ipairs(deltaTracks.bones) do
                    local name = entry[1]
                    if deltaBones[name] then deltaFrom[name] = currentOffset(rig, mathLibrary, deltaBones[name]) end
                end
            end
        end
        local weight = smoothstep((now - deltaSince) / 0.10)
        local grip = native and idleGrip[sample.key == "crouch-fall" and "crouch-idle" or sample.key]
        if sample.key == "stand-idle" then
            local pitch, yaw = pose.pitch or 0, pose.aimYaw or 0
            -- Re-entering idle must finish both the body blend and the grip
            -- blend, even if the view and swing count match the previous idle.
            if changed or idleSwing ~= pose.swing then
                idlePitch, idleAimYaw = nil, nil
                idleSwing, idleUntil = pose.swing, now + 0.92
            end
            if not slash and idlePitch
                and math.abs(pitch - idlePitch) < 0.15 and math.abs(yaw - idleAimYaw) < 0.15 then
                if native then native.ready(now) end
                return
            end
            -- Only cache a tick that writes the fully recovered pose, even
            -- when a long gap falls between the body and hand blend ends.
            if not slash and now > idleUntil then idlePitch, idleAimYaw = pitch, yaw end
        else
            idlePitch, idleAimYaw = nil, nil
        end
        local first, last, fraction = sampleTrack(sample.clip, sample.progress)
        local second, secondLast, secondFraction
        if sample.secondary then
            second, secondLast, secondFraction = sampleTrack(sample.secondary, sample.secondaryProgress)
        end
        local aimLayers = sample.aimLayers or (not sample.preview and delta.sampleAim(pose))
        local visualHeight = first[#first] + (last[#last] - first[#first]) * fraction
        if second then
            local height = second[#second] + (secondLast[#second] - second[#second]) * secondFraction
            visualHeight = visualHeight + (height - visualHeight) * sample.weight
        end
        local cut, cutLast, cutFraction, cutIn, cutOut, legWeight
        if slash then
            local age = now - slash.start
            cut, cutLast, cutFraction = sampleTrack(slash.clip, age / slash.clip.duration)
            cutIn = smoothstep(age / 0.10)
            cutOut = smoothstep((slash.clip.duration - age) / 0.18)
            if not slash.clip.upperOnly then
                local useLegs = swordStance(pose) == slash.key and (slash.key ~= "S2" or pose.speed < 42)
                local step = (now - slash.previousTime) / 0.10
                slash.legs = useLegs and math.min(1, slash.legs + step) or math.max(0, slash.legs - step)
                slash.previousTime = now
            end
            legWeight = cutOut * slash.legs
            slashLast = {}
        end
        deltaLast = {}
        for index, entry in ipairs(deltaTracks.bones) do
            local name = entry[1]
            local bone = deltaBones[name]
            if bone then
                local offset = grip and grip[name]
                    or blendRotation(trackRotation(first, index), trackRotation(last, index), fraction)
                if second then
                    local alternative = blendRotation(trackRotation(second, index), trackRotation(secondLast, index), secondFraction)
                    offset = blendJoint(name, offset, alternative, sample.weight)
                end
                if aimLayers and deltaTracks.aimBones and deltaTracks.aimBones[name] then
                    for _, layer in ipairs(aimLayers) do
                        local direction = blendRotation(neutral, trackRotation(layer.clip.frames[1], index), layer.weight)
                        offset = copyRotation(mathLibrary:ComposeRotators(offset, direction))
                    end
                end
                if weight < 1 then offset = blendJoint(name, deltaFrom[name], offset, weight) end
                deltaLast[name] = offset
                if cut and (legWeight > 0 or donorUpper[name]) then
                    local lower = not donorUpper[name]
                    local influence = lower and legWeight or cutOut
                    -- On a retrigger, start from the last rendered cut before blending to the new one.
                    local start = slash.from and slash.from[name] or offset
                    local target = blendRotation(trackRotation(cut, index), trackRotation(cutLast, index), cutFraction)
                    offset = blendJoint(name, offset, blendJoint(name, start, target, cutIn), influence)
                end
                if slashLast then slashLast[name] = offset end
                componentDeltas[name] = offsetBone(rig, mathLibrary, bone, offset, componentDeltas[entry[2]])
            end
        end
        deltaLastZ = deltaFromZ + (visualHeight - deltaFromZ) * weight
        local height = deltaLastZ
        if cut and legWeight > 0 then
            local floor = cut[#cut] + (cutLast[#cutLast] - cut[#cut]) * cutFraction
            local cutHeight = slash.height + (floor - slash.height) * cutIn
            height = height + (cutHeight - height) * legWeight
        end
        setRigHeight(height)
        if native then
            -- A swing started on a ride retains the arm through dismount.
            native.apply(pose.swing, now, true, "none", true, slash ~= nil or sample.preview == true)
        end
        if checkMotion and cut and not slash.logged and cutIn > 0 then
            slash.logged = true
            print(string.format("[GhostrunnerCoop] Sword rendered=%s swing=%d action=%s grounded=%s\n",
                slash.key, slash.count, pose.action, tostring(pose.grounded)))
        end
        -- Confirm application after the transition has put real clip data on the mesh.
        if checkMotion and deltaLogged ~= sample.key and weight >= 1 then
            deltaLogged = sample.key
            local label = sample.secondary and sample.weight >= 0.5 and sample.secondary.label or sample.clip.label
            print(string.format("[GhostrunnerCoop] Delta rendered=%s asset=%s speed=%.0f\n",
                sample.key, label or sample.key, pose.speed))
        end
        deltaApplied = true
        lastSwing, swingAt, lastPose = pose.swing, nil, nil
    end

    local function previewSample(now)
        if not allowPreview then return end
        if now >= nextPreviewCheck then
            nextPreviewCheck = now + 0.2
            local file = io.open((room or os.getenv("GHOSTRUNNER_COOP_DIR")) .. "/delta-clip.txt", "r")
            local key = file and file:read("*l")
            if file then file:close() end
            if key ~= previewKey then previewKey, previewSince = key, now end
        end
        local clip = previewKey and deltaTracks.clips[previewKey]
        if not clip then return end
        local progress = (now - previewSince) / math.max(clip.duration, 0.2)
        if previewKey:find("_IdleAO", 1, true) then
            return {key = "preview:" .. previewKey, clip = deltaTracks.clips.Melee_M_Knife_3P_idleBsse,
                progress = 0, preview = true, aimLayers = {{clip = clip, weight = 1}}}
        end
        return {key = "preview:" .. previewKey, clip = clip, progress = progress % 1, preview = true}
    end

    local function update(pose, now)
        cachedHead = nil
        if not pose then
            -- Treat the first pose after map changes or network idle as a baseline.
            lastSwing, swingAt, previousTime, lastPose = nil, nil, nil, nil
            action, startedAt, lastOffsets, transitionFrom, transitionZ = "none", 0, {}, {}, rigZ
            leavingSlide, lastSlidePhase, lastSlidePose, exitFrom, slideTransitionFrom = nil, nil, nil, nil, nil
            crouch = {direction = "walk", walkTime = 0}
            donor.reset()
            donorFinished = nil
            delta.reset()
            deltaKey, deltaGeneration, deltaLogged = nil, nil, nil
            swordCount, slash, slashLast = nil, nil, nil
            idlePitch, idleAimYaw, idleSwing = nil, nil, nil
            if native then native.reset() end
            return
        end
        if not bones then
            if not previousTime then
                -- Enumerate the mesh during the existing one-tick wait for its rest pose.
                names, lowerNames = boneNames(rig)
                previousTime, pending = now, true
                return false
            end
            if not names.head then names, lowerNames = boneNames(rig) end
            bones, point, addBone = prepareBones(rig, mathLibrary, names, lowerNames)
            fingers = lineGrip(mathLibrary, names, point, addBone)
            lowerNames = nil
            idle, stages, legsByAction, footRestZ = referencePoses(body, rig, mathLibrary, names, point)
            bones.foot_l, bones.foot_r = addBone("foot_l", "calf_l"), addBone("foot_r", "calf_r")
            donorBones, donorUpper = {}, {}
            for _, entry in ipairs(quaterniusTracks.bones) do
                local name, parent = table.unpack(entry)
                donorBones[name] = assert(addBone(name, parent), "Quaternius animation bone unavailable: " .. name)
                donorUpper[name] = not (name == "Pelvis" or name:match("^thigh_")
                    or name:match("^calf_") or name:match("^foot_"))
            end
            deltaBones = {}
            for _, entry in ipairs(deltaTracks.bones) do
                local name, parent = table.unpack(entry)
                deltaBones[name] = addBone(name, parent)
            end
            hasSlide = bones.foot_l and bones.foot_r
            if checkMotion and hasSlide then print("[GhostrunnerCoop] UAL2 slide tracks ready (7 joints)\n") end
            if checkMotion and crouchTracks and hasSlide then print("[GhostrunnerCoop] Crouch tracks ready (7 joints)\n") end
            if setupNativeSword then
                local ok, result = pcall(setupNativeSword, actor, rig, names, mathLibrary, parts and parts.sampler)
                if ok then
                    native = result
                    -- The original sword animation can overwrite these three joints.
                    for _, name in ipairs({"upperarm_r", "lowerarm_r", "hand_r"}) do
                        bones[name].sharedArm, bones[name].offset = true, nil
                    end
                    source:SetVisibility(false, false)
                else print("[GhostrunnerCoop] Original sword setup: " .. tostring(result) .. "\n") end
            end
        end
        if pending then
            if native then
                local ok, ready = pcall(native.ready, now)
                if ok and not ready then return false end
                if not ok then
                    print("[GhostrunnerCoop] Original sword sampling: " .. tostring(ready) .. "\n")
                    native = nil
                end
            end
            if native then
                local ok, err = pcall(function()
                    offsetBone(rig, mathLibrary, bones.upperarm_r, idle[4])
                    offsetBone(rig, mathLibrary, bones.lowerarm_r, idle[5])
                    native.alignArm(nativeSwordMount, function(direction)
                        return aim(mathLibrary, direction, vector(table.unpack(guardForearm)))
                    end)
                end)
                if not ok then
                    print("[GhostrunnerCoop] Original sword alignment: " .. tostring(err) .. "\n")
                    if native.stopSampling then native.stopSampling() end
                    native = nil
                end
            end
            pending = false
            if names.Weapon_r then
                -- Both original sword parts use this offset from Weapon_r in the live player.
                local grip, edge = vector(0, 0, 3.2), nativeSwordMount
                if not native then
                    local posed, result = pcall(prepareGrip, rig, mathLibrary, names, point, addBone)
                    if posed then grip = result
                    else grip = vector(0, 0, 0)
                        print("[GhostrunnerCoop] Peer grip: " .. tostring(result) .. "\n")
                    end
                    edge = rotation(180, 0, 0)
                end
                local attached, err = pcall(attachSword, actor, rig, names.Weapon_r, grip, edge, parts)
                if not attached then print("[GhostrunnerCoop] Peer sword: " .. tostring(err) .. "\n") end
            end
            addBone = nil
            rig:SetVisibility(true, false)
            source:SetVisibility(false, false)
            if native then print("[GhostrunnerCoop] Original sword tracks ready (19 bones, idle / R1)\n") end
        end
        local elapsed = math.max(0, math.min(now - (previousTime or now), 0.15))
        previousTime = now
        local targetGrip = pose.action == "zipline" and 1 or (pose.action == "grapple" and 0.65 or 0)
        if targetGrip ~= gripWeight then
            local step = elapsed / 0.12
            gripWeight = gripWeight + math.max(-step, math.min(step, targetGrip - gripWeight))
            for _, finger in ipairs(fingers) do
                offsetBone(rig, mathLibrary, finger.bone, blendRotation(neutral, finger.closed, gripWeight))
            end
        end
        if deltaGeneration ~= pose.generation then
            delta.reset()
            deltaKey, deltaGeneration, deltaLogged = nil, pose.generation, nil
            deltaApplied, deltaLast = false, nil
            swordCount, slash, slashLast = nil, nil, nil
            if native then native.reset() end
        end
        local deltaSample = previewSample(now)
        if deltaSample then
            swordCount, slash, slashLast = pose.swing, nil, nil
        else
            updateSlash(pose, now)
            deltaSample = delta.sample(pose, now, slash ~= nil)
        end
        if deltaSample then
            if donorOn then donor.reset() end
            donorOn = false
            drawDelta(deltaSample, pose, now)
            return
        end
        if deltaApplied then
            for _, entry in ipairs(deltaTracks.bones) do
                local name = entry[1]
                if deltaBones[name] and not bones[name] then
                    offsetBone(rig, mathLibrary, deltaBones[name], neutral)
                end
            end
            lastOffsets, transitionFrom, transitionZ = deltaLast, deltaLast, rigZ
            feetNeedReset, lastPose = true, nil
            deltaApplied, deltaKey, deltaLogged = false, nil, nil
        end
        local donorKey, donorClip, donorProgress, donorBlend, donorChanged, upperOnly = donor.sample(pose, now)
        local donorWeight = smoothstep(donorBlend)
        if donorClip and donorChanged then
            donorFrom, donorZ = captureDonorOffsets(), rigZ
            donorFinished = nil
            if not donorOn and native then
                -- Use the existing sword socket and finger grip across donor animations.
                native.reset()
                native.apply(pose.swing, now, false, "none")
                guardWrist = guardWrist or copyRotation(rig:GetBoneRotationByName(names.hand_r, componentSpace))
            end
            if checkMotion then
                print(string.format("[GhostrunnerCoop] Quaternius %s (%s) time=%.3f\n",
                    donorKey, donorClip.label, now))
            end
        elseif not donorClip and donorOn then
            lastOffsets = captureDonorOffsets()
            -- Bones only driven by donor clips must return to their reference pose.
            for _, entry in ipairs(quaterniusTracks.bones) do
                local name = entry[1]
                if not bones[name] then offsetBone(rig, mathLibrary, donorBones[name], neutral) end
            end
            action, startedAt, transitionFrom, transitionZ = "none", now, lastOffsets, rigZ
            feetNeedReset, lastPose = true, nil
            if native then native.reset() end
        end
        if donorClip and not upperOnly then
            donorOn = true
            lastSwing, swingAt, lastPose = pose.swing, nil, nil
            if native then native.ready(now) end
            if donorFinished then return end
            local height = drawDonor(donorClip, donorProgress, donorWeight)
            setRigHeight(donorZ + (height - donorZ) * donorWeight)
            donorFinished = donorProgress >= 1 and donorWeight >= 1
            return
        end
        donorOn = donorClip ~= nil
        local nextAction = pose.action or "none"
        if crouchTracks and hasSlide and nextAction == "crouch" and not pose.grounded then nextAction = "none" end
        if nextAction ~= action then
            leavingSlide = action == "slide" and nextAction == "none" and pose.grounded
            crouch.leaving = action == "crouch" and nextAction == "none" and pose.grounded
            exitFrom = leavingSlide and lastSlidePose or nil
            action, startedAt, transitionFrom, transitionZ = nextAction, now, lastOffsets, rigZ
            lastOffsets = {}
        end
        local age = now - startedAt
        local style = movement[action]
        local slidePhase, slideClip, slideProgress, slideWeight
        if hasSlide and pose.grounded then
            slidePhase, slideClip, slideProgress, slideWeight = slideSample(action, age, leavingSlide)
        elseif hasSlide and action == "slide" then
            style = nil
        end
        local crouchPhase, crouchClip, crouchProgress, crouchBridge
        if crouchTracks and hasSlide then
            crouchPhase, crouchClip, crouchProgress, crouchBridge =
                crouchSample(crouch, pose, action, age, elapsed, now, transitionFrom, rigZ)
        end
        local blend = smoothstep(age / (style and 0.10 or 0.14))
        if slidePhase ~= lastSlidePhase then
            slideTransitionFrom = lastSlidePose
            if checkMotion and slidePhase then
                print(string.format("[GhostrunnerCoop] UAL2 slide phase=%s time=%.3f speed=%.0f\n", slidePhase, now, pose.speed))
            end
            lastSlidePhase = slidePhase
        end
        local current = swingPose(idle, stages, swingFrom, swingAt and now - swingAt)
        if lastSwing and pose.swing > lastSwing then
            swingFrom, swingAt = current, now
        end
        lastSwing = pose.swing
        if current == idle and swingAt and now - swingAt >= stages[#stages][1] then swingAt = nil end
        local running = pose.grounded and pose.speed >= 90
        local moving = running or not pose.grounded or style ~= nil or slidePhase ~= nil or crouchPhase ~= nil or blend < 1
        local stepping = running or (style and style.stride and pose.speed >= 90)
        if stepping then phase = (phase + elapsed * math.min(3, 1.25 + pose.speed / 900) * 2 * math.pi) % (2 * math.pi) end
        if not swingAt and not moving and lastPose == "idle" then
            if native then native.apply(pose.swing, now, false, "none") end
            return
        end
        lastPose = not moving and not swingAt and "idle" or "active"

        local stride = stepping and math.sin(phase) or 0
        local pace = stepping and math.min(1, pose.speed / 650) or 0
        local airborne = not pose.grounded
        local function drawBone(name, offset)
            offsetBone(rig, mathLibrary, bones[name], offset)
            lastOffsets[name] = offset
        end
        local function bend(name, pitch, yaw, roll)
            local offset = rotation(pitch, yaw, roll)
            if transitionFrom[name] and blend < 1 then offset = blendRotation(transitionFrom[name], offset, blend) end
            drawBone(name, offset)
        end
        local function upperBody(index, name, yaw, roll)
            local joint = current[index]
            bend(name, joint.Pitch, joint.Yaw + (yaw or 0), joint.Roll + (roll or 0))
        end
        local baseTorso
        if style then
            local torso = style.torso
            baseTorso = rotation(current[1].Pitch + torso.Pitch, current[1].Yaw + torso.Yaw, current[1].Roll + torso.Roll)
        else
            baseTorso = rotation(current[1].Pitch, current[1].Yaw + 6 * stride * pace,
                current[1].Roll + (airborne and 9 or 10 * pace))
        end
        local legOffsets = style and legsByAction[action]
        local function leg(name, airborneRoll, gait)
            local offset = legOffsets and legOffsets[name]
            if offset then
                return rotation(offset.Pitch, offset.Yaw, offset.Roll + gait * (style.stride or 0))
            end
            return rotation(0, 0, airborne and airborneRoll or gait)
        end
        local base = {
            spine_01 = baseTorso,
            thigh_l = leg("thigh_l", -27, -42 * stride * pace),
            thigh_r = leg("thigh_r", 11, 42 * stride * pace),
            calf_l = leg("calf_l", 24, math.max(0, stride) * 55 * pace),
            calf_r = leg("calf_r", 28, math.max(0, -stride) * 55 * pace),
        }
        local desiredRigZ = 0
        if slidePhase then
            feetNeedReset = true
            local first, last, mix = sampleTrack(slideClip, slideProgress)
            local frame = {}
            local bridge = smoothstep(age / 0.08)
            local from = transitionFrom
            if slidePhase == "loop" then
                bridge, from = smoothstep((age - slideEntrySeconds) / 0.08), slideTransitionFrom or transitionFrom
            elseif slidePhase == "exit" then
                from = exitFrom or transitionFrom
            end
            for index, name in ipairs(slideTracks.bones) do
                local fallback = base[name] or rotation(0, 0, 0)
                local offset = blendRotation(trackRotation(first, index), trackRotation(last, index), mix)
                if slidePhase == "entry" then
                    offset = blendRotation(from[name] or fallback, offset, slideWeight)
                elseif slidePhase == "exit" then
                    offset = blendRotation(from[name] or offset, offset, bridge)
                    offset = blendRotation(fallback, offset, slideWeight)
                else
                    offset = blendRotation(from[name] or offset, offset, bridge)
                end
                drawBone(name, offset)
                frame[name] = offset
            end
            local z = first[#first] + (last[#last] - first[#first]) * mix
            if slidePhase == "entry" then
                desiredRigZ = transitionZ + (z - transitionZ) * slideWeight
            elseif slidePhase == "exit" then
                desiredRigZ = (transitionZ + (z - transitionZ) * bridge) * slideWeight
            else
                local loopFrom = from.z or z
                desiredRigZ = loopFrom + (z - loopFrom) * bridge
            end
            frame.z = desiredRigZ
            lastSlidePose = frame
        elseif crouchPhase then
            feetNeedReset = true
            local first, last, mix = sampleTrack(crouchClip, crouchProgress)
            local frame = {}
            local release = crouchPhase == "exit" and smoothstep((crouchProgress - 0.60) / 0.40) or 0
            for index, name in ipairs(crouchTracks.bones) do
                local fallback = base[name] or rotation(0, 0, 0)
                local offset = blendRotation(trackRotation(first, index), trackRotation(last, index), mix)
                if name == "spine_01" then
                    -- Keep the original swing layered over the donor's torso rotation.
                    offset = rotation(offset.Pitch + current[1].Pitch, offset.Yaw + current[1].Yaw,
                        offset.Roll + current[1].Roll)
                end
                offset = blendRotation(crouch.from[name] or fallback, offset, crouchBridge)
                if release > 0 then offset = blendRotation(offset, fallback, release) end
                drawBone(name, offset)
                frame[name] = offset
            end
            local soleZ = first[#first] + (last[#last] - first[#first]) * mix
            desiredRigZ = (crouch.fromZ + (soleZ - crouch.fromZ) * crouchBridge) * (1 - release)
            crouch.drawn = frame
            lastSlidePose = nil
        else
            for _, name in ipairs(slideTracks.bones) do
                local offset = base[name] or rotation(0, 0, 0)
                if base[name] or (feetNeedReset and bones[name]) then
                    bend(name, offset.Pitch, offset.Yaw, offset.Roll)
                end
            end
            if blend >= 1 then feetNeedReset = false end
            lastSlidePose = nil
        end
        if not slidePhase and not crouchPhase and style and style.floor and footRestZ then
            local feetZ = math.min(point("foot_l").Z, point("foot_r").Z)
            desiredRigZ = math.min(0, footRestZ - feetZ)
        end
        if not slidePhase and not crouchPhase then desiredRigZ = transitionZ + (desiredRigZ - transitionZ) * blend end
        setRigHeight(desiredRigZ)
        local swingTime = swingAt and now - swingAt
        local motionWeight = swingTime and math.max(1 - swingTime / 0.07,
            (swingTime - 0.36) / (stages[#stages][1] - 0.36), 0) or 1
        local armPace = pace * motionWeight
        local armStride = stride * armPace
        upperBody(2, "upperarm_l", 0, style and style.upperLeft or -22 * armStride)
        upperBody(3, "lowerarm_l", 0, style and style.lowerLeft or -23 * armPace)
        if donorClip then
            drawDonor(donorClip, donorProgress, donorWeight, true, true)
        elseif native then
            local clip = action
            if action == "crouch" then
                local speed = pose.speed
                if speed >= 435 then clip = "crouch-run"
                elseif speed >= 90 then clip = "crouch-walk" end
            end
            native.apply(pose.swing, now, moving or swingAt ~= nil, clip)
        else
            upperBody(4, "upperarm_r", 0, 12 * armStride)
            upperBody(5, "lowerarm_r", 0, -8 * armPace)
            upperBody(6, "hand_r")
        end
    end

    local function headPosition()
        if names and names.head and not pending and valid(rig) then
            if not cachedHead then
                cachedHead = point("head")
                cachedHead.Z = cachedHead.Z + rigZ
            end
            return cachedHead, rig, names.head
        end
    end

    return update, headPosition
end
