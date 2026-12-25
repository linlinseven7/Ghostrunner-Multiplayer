local handsRoot = "/Game/Visual/Characters/FFP_View_Models/GhostRunner_VM_Hands/"
local clips = {
    {key = "idle", name = "H19_1hk_idle_02", count = 1, length = 0, required = true},
    {key = "swing", name = "H10_1hk_att_sword_R1", count = 31, length = 0.99997, required = true},
    {key = "slide", name = "H19_1hk_slide_idle_02", count = 12, loop = true},
    {key = "crouch", name = "H19_1hk_crouch_idle_02", count = 8, loop = true},
    {key = "crouch-walk", name = "H19_1hk_crouch_walk_02", count = 10, loop = true},
    {key = "crouch-run", name = "H19_1hk_crouch_run_02", count = 10, loop = true},
    {key = "wall-left", name = "H19_1hk_run_wall_L", count = 12, loop = true},
    {key = "wall-right", name = "H19_1hk_run_wall_R", count = 12, loop = true},
    {key = "climb", name = "H01_1hk_climb_normal", count = 16},
    {key = "climb-low", name = "H01_1hk_climb_low", count = 14},
}
local bones = {
    {"upperarm_r", "clavicle_r"}, {"lowerarm_r", "upperarm_r"}, {"hand_r", "lowerarm_r"},
}
for _, finger in ipairs({"index", "middle", "pinky", "ring", "thumb"}) do
    local parent = "hand_r"
    for index = 1, 3 do
        local name = string.format("%s_0%d_r", finger, index)
        bones[#bones + 1] = {name, parent, gripJoint = index == 2 and finger ~= "thumb"}
        parent = name
    end
end
bones[#bones + 1] = {"Weapon_r", "hand_r"}

local cache
local unitScale = {X = 1, Y = 1, Z = 1}
local identity = {Translation = {X = 0, Y = 0, Z = 0}, Rotation = {X = 0, Y = 0, Z = 0, W = 1},
    Scale3D = unitScale}
local parentBoneSpace, componentSpace = 3, 1
local sweepDuration = 0.68
local entryBlend, recovery = 0.08, 0.17
local checkGuard = os.getenv("GHOSTRUNNER_COOP_GUARD_CHECK") == "1"

local function asset(path)
    local object = StaticFindObject(path)
    if object:IsValid() then return object end
    object = LoadAsset(path)
    assert(object and object:IsValid(), "Original sword asset unavailable: " .. path)
    return object
end

local function capture(source, names, checkGrip)
    local frame = {}
    for index, bone in ipairs(bones) do
        local transform = source:GetSocketTransform(names[bone[1]], parentBoneSpace)
        local p, q = transform.Translation, transform.Rotation
        local norm = q.X ^ 2 + q.Y ^ 2 + q.Z ^ 2 + q.W ^ 2
        assert(norm > 0.9 and norm < 1.1, "Invalid sword track for " .. bone[1])
        -- The unposed hand has valid unit quaternions too. On the four middle
        -- knuckles |w| is about 0.99 at rest and 0.77-0.82 in the idle grip.
        if checkGrip and bone.gripJoint then
            assert(math.abs(q.W) < 0.94, "Open sword hand at " .. bone[1])
        end
        frame[index] = {{X = p.X, Y = p.Y, Z = p.Z}, {X = q.X, Y = q.Y, Z = q.Z, W = q.W}}
    end
    if checkGrip then
        -- Weapon_r sits 11 cm from the wrist in the grip, 20 cm at rest.
        local mount = frame[#bones][1]
        local reach = mount.X ^ 2 + mount.Y ^ 2 + mount.Z ^ 2
        assert(reach > 6 ^ 2 and reach < 16 ^ 2, "Sword mount outside the grip")
    end
    return frame
end

local function bake(actor, names, sampler)
    local mesh = "SK_GhostRunner_VM_Hands"
    local hands = asset(handsRoot .. mesh .. "." .. mesh)
    local class = StaticFindObject("/Script/Engine.SkeletalMeshComponent")
    local source = sampler or actor:AddComponentByClass(class, false, identity, true)
    assert(source:IsValid(), "Sword animation sampler unavailable")
    source:SetVisibility(false, false)
    source:SetHiddenInGame(true, false)
    source:SetCastShadow(false)
    source:SetSkeletalMesh(hands, true)
    if sampler then
        assert(source:K2_AttachToComponent(actor.SkeletalMeshComponent, FName("None"), 2, 2, 2, false),
            "Sword sampler attachment failed")
    else
        actor:FinishAddComponent(source, false, identity)
    end
    source:SetRelativeScale3D(unitScale)
    source:SetCollisionEnabled(0)
    source.VisibilityBasedAnimTickOption = 0
    source:SetComponentTickEnabled(true)
    local sets, index, frame = {}, 1, 0
    local entry, lastPoll
    local gripRetries = 0
    local function readNext(clip)
        if frame == 0 then
            local animation = asset(handsRoot .. "Animations/" .. clip.name .. "." .. clip.name)
            local length = clip.length or animation.SequenceLength
            assert(type(length) == "number" and length >= 0 and (length > 0 or clip.count == 1), "invalid duration")
            entry = {animation = animation, length = length, frames = {}}
            source:PlayAnimation(entry.animation, false)
            source:Stop()
        else
            entry.frames[frame] = capture(source, names, clip.key == "idle")
        end
        if frame == clip.count then
            sets[clip.key] = {frames = entry.frames, length = entry.length, loop = clip.loop}
            if not clip.required then
                print(string.format("[GhostrunnerCoop] Original motion tracks ready %s (%s, %.3fs)\n",
                    clip.key, clip.name, entry.length))
            end
            index, frame = index + 1, 0
        else
            local time = clip.count == 1 and 0 or frame * entry.length / (clip.count - (clip.loop and 0 or 1))
            if time >= entry.length and time > 0 then time = time - 0.0001 end
            source:SetPosition(time, false)
            frame = frame + 1
        end
    end
    local function stop()
        if source:IsValid() then source:SetComponentTickEnabled(false) end
        index = #clips + 1
    end
    return sets, function(now)
        if now == lastPoll or index > #clips then return end
        lastPoll = now
        -- The engine refreshes the paused sample on the intervening game tick.
        local clip = clips[index]
        local ok, err = pcall(readNext, clip)
        if not ok then
            if clip.key == "idle" and frame == 1 and gripRetries < 8 then
                -- Wait for the paused mesh to refresh. Restart playback once
                -- if the original evaluation was missed during level load.
                gripRetries = gripRetries + 1
                if gripRetries == 1 then
                    print("[GhostrunnerCoop] Waiting for sword grip: " .. tostring(err) .. "\n")
                elseif gripRetries == 4 then
                    frame = 0
                end
                return
            end
            if clip.required then
                stop()
                error(err)
            end
            print("[GhostrunnerCoop] Motion sampling " .. clip.key .. ": " .. tostring(err) .. "\n")
            index, frame = index + 1, 0
        end
        if index > #clips then
            stop()
            cache = sets
        end
    end, stop
end

local function blendFrame(from, to, alpha)
    if alpha <= 0 then return from end
    if alpha >= 1 then return to end
    local frame = {}
    local function lerp(a, b) return a + (b - a) * alpha end
    for index, a in ipairs(from) do
        local b = to[index]
        local p1, p2, q1, q2 = a[1], b[1], a[2], b[2]
        local sign = q1.X * q2.X + q1.Y * q2.Y + q1.Z * q2.Z + q1.W * q2.W < 0 and -1 or 1
        local x, y = lerp(q1.X, sign * q2.X), lerp(q1.Y, sign * q2.Y)
        local z, w = lerp(q1.Z, sign * q2.Z), lerp(q1.W, sign * q2.W)
        local length = math.sqrt(x * x + y * y + z * z + w * w)
        frame[index] = {{X = lerp(p1.X, p2.X), Y = lerp(p1.Y, p2.Y), Z = lerp(p1.Z, p2.Z)},
            {X = x / length, Y = y / length, Z = z / length, W = w / length}}
    end
    return frame
end

local function smooth(value)
    local t = math.max(0, math.min(1, value))
    return t * t * (3 - 2 * t)
end

local function sampleClip(clip, elapsed)
    local frames = clip.frames
    local fraction = elapsed / clip.length
    if not clip.loop and fraction >= 1 then return frames[#frames] end
    local cursor = (clip.loop and fraction % 1 or fraction) * (#frames - (clip.loop and 0 or 1))
    local offset = math.floor(cursor)
    return blendFrame(frames[offset + 1], frames[(offset + 1) % #frames + 1], cursor - offset)
end

local function rotationOnly(q)
    return {Translation = identity.Translation, Rotation = {X = q.X, Y = q.Y, Z = q.Z, W = q.W}, Scale3D = unitScale}
end

return function(actor, rig, names, mathLibrary, sampler)
    for _, bone in ipairs(bones) do
        assert(names[bone[1]] and names[bone[2]]
            and rig:GetParentBone(names[bone[1]]):ToString() == bone[2], "Incompatible peer bone: " .. bone[1])
    end
    local tracks, poll, stop = cache
    if not tracks then tracks, poll, stop = bake(actor, names, sampler) end
    local armAlignment = {}
    local guardPose
    local lastFrame, swingFrom, swingAt, previous, active
    local motionKey, motionAt, motionFrom, motionFrame
    local guardChecked = not checkGuard
    return {
        ready = function(now)
            if poll then poll(now) end
            return tracks.swing ~= nil
        end,
        stopSampling = stop,
        alignArm = function(mountRotation, aimGuardForearm)
            local originalIdle = tracks.idle.frames[1]
            local weapon = rotationOnly(originalIdle[#bones][2])
            local mount = mathLibrary:MakeTransform(identity.Translation, mountRotation, unitScale)
            local swordFromHand = mathLibrary:ComposeTransforms(mount, weapon)
            local inverseMount = mathLibrary:InvertTransform(swordFromHand)
            -- The blade extends along mesh -Y. These axes match the first-person
            -- guard in the peer mesh's coordinate system (+Y forward, -X right).
            local guard = mathLibrary:MakeRotFromYZ(
                {X = -0.985, Y = -0.142, Z = -0.098}, {X = 0.165, Y = -0.940, Z = -0.298})
            local sword = mathLibrary:MakeTransform(identity.Translation, guard, unitScale)
            local hand = mathLibrary:ComposeTransforms(inverseMount, sword)
            local upperArm, forearm
            for index = 1, 3 do
                local bone, parent = table.unpack(bones[index])
                local parentRotation = rotationOnly(rig:GetBoneTransformByName(names[parent], componentSpace).Rotation)
                local target = index == 3 and hand
                    or rotationOnly(rig:GetBoneTransformByName(names[bone], componentSpace).Rotation)
                local localTarget = mathLibrary:MakeRelativeTransform(target, parentRotation)
                local aligned = mathLibrary:MakeRelativeTransform(localTarget, rotationOnly(originalIdle[index][2]))
                armAlignment[index] = rotationOnly(aligned.Rotation)
                if index == 1 then upperArm = target end
                if index == 2 then forearm = target end
            end

            -- Aim the elbow-to-wrist span from the first-person track. The
            -- third-person reference rotations alone do not set that span.
            local span = mathLibrary:TransformDirection(forearm, originalIdle[3][1])
            local correction = mathLibrary:MakeTransform(identity.Translation, aimGuardForearm(span), unitScale)
            local levelForearm = mathLibrary:ComposeTransforms(forearm, correction)
            guardPose = {table.unpack(originalIdle)}
            local function setGuardJoint(index, component, parent)
                local relative = mathLibrary:MakeRelativeTransform(component, parent)
                local sample = mathLibrary:ComposeTransforms(mathLibrary:InvertTransform(armAlignment[index]), relative)
                guardPose[index] = {originalIdle[index][1], rotationOnly(sample.Rotation).Rotation}
            end
            setGuardJoint(2, levelForearm, upperArm)
            setGuardJoint(3, hand, levelForearm)
        end,
        reset = function()
            previous, swingAt, active, lastFrame = nil, nil, true, nil
            motionKey, motionAt, motionFrom, motionFrame = nil, nil, nil, nil
        end,
        apply = function(swing, now, moving, motion, useDonorArm, useSelectedSlash)
            if poll then poll(now) end
            local guard = guardPose or tracks.idle.frames[1]
            local cut = tracks.swing.frames
            local clip = tracks[motion]
            local key = clip or motion
            if key ~= motionKey then
                motionKey, motionAt, motionFrom = key, now, motionFrame or guard
            end
            local time = now - (motionAt or now)
            local idle = clip and sampleClip(clip, time) or guard
            if motionFrom then idle = blendFrame(motionFrom, idle, smooth(time / (clip and 0.10 or 0.14))) end
            motionFrame = idle
            -- Match the current locomotion arm at the start of a cut and again
            -- at the end of recovery. Only the attack itself uses the FP arm.
            if useSelectedSlash then swingAt = nil end
            local newSwing = not useSelectedSlash and previous and swing > previous
            if useDonorArm and (swingAt or newSwing) then
                idle = {table.unpack(idle)}
                for index = 1, 3 do
                    local bone, parent = table.unpack(bones[index])
                    local component = rig:GetBoneTransformByName(names[bone], componentSpace)
                    local parentTransform = rig:GetBoneTransformByName(names[parent], componentSpace)
                    local localPose = mathLibrary:MakeRelativeTransform(component, parentTransform)
                    if armAlignment[index] then
                        localPose = mathLibrary:ComposeTransforms(mathLibrary:InvertTransform(armAlignment[index]), localPose)
                    end
                    local position, angle = localPose.Translation, localPose.Rotation
                    idle[index] = {{X = position.X, Y = position.Y, Z = position.Z}, rotationOnly(angle).Rotation}
                end
            end
            local frame = idle
            if newSwing then
                swingFrom = (swingAt or not useDonorArm) and lastFrame or idle
                swingAt = now
            end
            previous = swing
            if swingAt then
                local elapsed = now - swingAt
                if elapsed < sweepDuration then
                    local cursor = math.max(0, elapsed * (#cut - 1) / sweepDuration)
                    local index = math.floor(cursor) + 1
                    frame = blendFrame(cut[index], cut[math.min(#cut, index + 1)], cursor % 1)
                    frame = blendFrame(swingFrom, frame, smooth(elapsed / entryBlend))
                elseif elapsed < sweepDuration + recovery then
                    frame = blendFrame(cut[#cut], idle, smooth((elapsed - sweepDuration) / recovery))
                else
                    swingAt = nil
                end
            end
            if not guardChecked and guardPose and lastFrame == guardPose and frame == guardPose and not moving then
                local elbow = rig:GetSocketTransform(names.lowerarm_r, 2).Translation
                local x, y, z = elbow.X, elbow.Y, elbow.Z
                local wrist = rig:GetSocketTransform(names.hand_r, 2).Translation
                local forward = wrist.Y - y
                local horizontal = math.sqrt((wrist.X - x)^2 + forward^2)
                local pitch = math.deg(math.atan(wrist.Z - z, horizontal))
                print(string.format("[GhostrunnerCoop] Rendered guard forearm pitch=%.2f wrist-elbow Z=%.2f forward=%.2f\n",
                    pitch, wrist.Z - z, forward))
                guardChecked = true
            end
            if not moving and not active and not swingAt and lastFrame == frame then return end
            -- The donor controls the arm. The 15 finger joints and sword socket
            -- already follow the hand in local space while the grip is unchanged.
            if useDonorArm and not swingAt and lastFrame == frame then
                active = moving
                return
            end
            local transforms = {clavicle_r = rig:GetBoneTransformByName(names.clavicle_r, componentSpace)}
            for index, bone in ipairs(bones) do
                if useDonorArm and not swingAt and index <= 3 then
                    transforms[bone[1]] = rig:GetBoneTransformByName(names[bone[1]], componentSpace)
                else
                    local sample = frame[index]
                    local localPose = {Translation = sample[1], Rotation = sample[2], Scale3D = unitScale}
                    if armAlignment[index] then
                        localPose = mathLibrary:ComposeTransforms(armAlignment[index], localPose)
                    end
                    local transform = mathLibrary:ComposeTransforms(localPose, transforms[bone[2]])
                    rig:SetBoneTransformByName(names[bone[1]], transform, componentSpace)
                    transforms[bone[1]] = transform
                end
            end
            lastFrame, active = frame, moving
        end,
    }
end
