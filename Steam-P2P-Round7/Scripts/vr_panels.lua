-- ragis_lvl_vr10_6. The wire order follows the two puzzles, not the actor IDs.
local panelIds = {7, 3, 5, 12, 4, 11, 2, 8}
local initial = {0, 0, 0, 0, 27000, 0, 18000, 18000}
local buttons = {"AccessPoint2", "AccessPoint4", "AccessPoint5", "AccessPoint6", "AccessPointNew_2"}
local flags = {"Small1Connected", "Small2Connected", "Small3Connected", "IsRoom1Complete", "IsRoom2Complete"}
local suffix = "_ExecuteUbergraph_ragis_lvl_vr10_6_RefProperty"

local function valid(object)
    return object and object.IsValid and object:IsValid()
end

-- Resolve the current level's actors on each call. Plans contain only Lua data.
local function actors(sc)
    if not valid(sc) then return end
    local refs, keys = {}, {}
    for _, id in ipairs(panelIds) do
        local actor = sc["BP_Panel_Type_" .. id .. suffix]
        if not valid(actor) then return end
        refs[id] = actor
    end
    for i, name in ipairs(buttons) do
        local key = sc[name .. suffix]
        if not valid(key) or type(key.IsWorking) ~= "boolean" then return end
        keys[i] = key
    end
    return refs, keys
end

local function capture(sc)
    local refs = actors(sc)
    if not refs then return nil end
    local values, mask = {}, 0
    for i, id in ipairs(panelIds) do
        -- Euler pitch folds at 90 degrees. The forward vector retains the quadrant.
        local f = refs[id]:GetActorForwardVector()
        if not f or type(f.X) ~= "number" or type(f.Z) ~= "number"
            or not (math.abs(f.X) <= 1.001 and math.abs(f.Z) <= 1.001)
            or (f.X == 0 and f.Z == 0) then return nil end
        values[i] = math.floor(math.deg(math.atan(f.Z, f.X)) * 100 + 0.5) % 36000
    end
    for i, name in ipairs(flags) do
        local value = sc[name]
        if type(value) ~= "boolean" then return nil end
        if value then mask = mask | (1 << (i - 1)) end
    end
    values[9] = mask
    return values
end

local function decode(values)
    if type(values) ~= "table" then return nil end
    local count = 0
    for i, value in pairs(values) do
        if math.type(i) ~= "integer" or i < 1 or i > 9
            or math.type(value) ~= "integer" or value < 0 or value >= (i == 9 and 32 or 36000) then return nil end
        count = count + 1
    end
    if count ~= 9 then return nil end
    local plan = {start={}, target={}, mask=values[9], duration=0}
    for i, id in ipairs(panelIds) do
        local angle = values[i]
        -- Keep a 360-degree target unwrapped until rendering the final frame.
        local remaining = (-angle) % 9000
        plan.start[id] = angle / 100
        plan.target[id] = (angle + remaining) / 100
        plan.duration = math.max(plan.duration, remaining / 4500)
    end
    plan.moving = plan.duration > 0
    return plan
end

local function connect(sc, refs, first, second, third)
    sc.Small1Connected, sc.Small2Connected, sc.Small3Connected = first, second, third
    local left, right = {refs[3]}, {refs[4]}
    if first then left[#left + 1] = refs[5] end
    if second then right[#right + 1] = refs[8] end
    if third then right[#right + 1] = refs[2] end
    sc.PanelsToRotate_MW1, sc.PanelsToRotate_MW2 = left, right
end

local function cancel(sc, plan)
    if not plan or not plan.working then return end
    if valid(sc) and sc:GetAddress() == plan.owner then
        for i, name in ipairs(buttons) do
            local key = sc[name .. suffix]
            if valid(key) then key.IsWorking = plan.working[i] end
        end
    end
    plan.working = nil
end

local function apply(sc, plan, elapsed)
    if plan.done then return true end
    assert(elapsed >= 0 and elapsed < math.huge, "invalid VR panel time")
    local refs, keys = actors(sc)
    assert(refs and (not plan.owner or sc:GetAddress() == plan.owner), "VR panel level no longer ready")
    local finished = elapsed >= plan.duration
    local firstFrame = not plan.applied
    if not finished and not plan.working then
        -- The Blueprint changes link membership only when a turn finishes.
        plan.owner, plan.working = sc:GetAddress(), {}
        for i, key in ipairs(keys) do plan.working[i] = key.IsWorking end
        for _, key in ipairs(keys) do key.IsWorking = false end
        connect(sc, refs, (plan.mask & 1) ~= 0, (plan.mask & 2) ~= 0, (plan.mask & 4) ~= 0)
    end
    for _, id in ipairs(panelIds) do
        local start, target = plan.start[id], plan.target[id]
        if firstFrame or start ~= target then
            local angle = finished and target or math.min(start + elapsed * 45, target)
            local rotation = {Roll=-90, Pitch=angle % 360, Yaw=0}
            assert(refs[id]:K2_SetActorRotation(rotation, true), "VR panel rotation failed")
        end
    end
    plan.applied = true
    if not finished then return false end

    local target = plan.target
    connect(sc, refs, target[7] % 180 == 90, target[11] % 180 == 90, target[12] % 180 == 90)
    -- Release temporary locks first so the Blueprint owns the solved-room locks.
    cancel(sc, plan)
    sc:SwitchAllPanelsOff()
    sc:ActivateGenerators()
    -- Direct generator activation does not run the console's post-use lock.
    if sc.IsRoom1Complete then keys[1].IsWorking, keys[5].IsWorking = false, false end
    if sc.IsRoom2Complete then keys[2].IsWorking, keys[3].IsWorking, keys[4].IsWorking = false, false, false end
    assert((plan.mask & 8) == 0 or sc.IsRoom1Complete, "VR room 1 did not settle")
    assert((plan.mask & 16) == 0 or sc.IsRoom2Complete, "VR room 2 did not settle")
    plan.done = true
    return true
end

-- Completed rooms use independent quarter-turn records, two bits per panel.
local rooms = {
    {key="breathe1", bit=8, first=1, last=3, links=1},
    {key="breathe2", bit=16, first=4, last=8, links=6},
}

-- Ignore an untouched visit. Once a player turns back to the starting pose,
-- keep it as a real change. Only the unsolved side belongs in a departure.
local function partial(values, changed)
    if (values[9] & 24) == 24 then return end
    local mask = values[9] & 7
    local result = {}
    for _, room in ipairs(rooms) do
        local solved = (values[9] & room.bit) ~= 0
        if solved then mask = mask & ~room.links end
        for i = room.first, room.last do
            result[i] = solved and initial[i] or values[i]
            if result[i] ~= initial[i] then changed = true end
        end
    end
    result[9] = mask
    if changed then return result end
end

-- A later report may describe an earlier frame of this same forward turn.
-- Compare distances to the same stop, including the 360-to-zero wrap.
local function ahead(current, plan)
    if not plan.moving then return false end
    for i, id in ipairs(panelIds) do
        local target = plan.target[id] * 100
        local remaining = target - math.floor(plan.start[id] * 100 + 0.5)
        if (target - current[i]) % 36000 > remaining then return false end
    end
    return true
end

local function completed(sc)
    return (sc.IsRoom1Complete and 8 or 0) | (sc.IsRoom2Complete and 16 or 0)
end

local function locked(mask, button)
    local bit = (button == 1 or button == 5) and 8 or 16
    return (mask & bit) ~= 0
end

local function remember(values, progress)
    for _, room in ipairs(rooms) do
        local record = progress[room.key]
        if record and (values[9] & room.bit) ~= 0 and (not record.flags or record.waiting) then
            local packed = 0
            for i = room.first, room.last do
                if values[i] % 9000 ~= 0 then return false end
                packed = packed * 4 + values[i] // 9000
            end
            record.complete(packed)
        end
    end
    return true
end

-- A late same-visit snapshot may predate the room record. Keep the solved
-- side while allowing the other side to continue its normal turn sequence.
local function overlay(values, progress)
    local changed = false
    for _, room in ipairs(rooms) do
        local record = progress[room.key]
        if record and record.flags and not record.waiting and (values[9] & room.bit) == 0 then
            local packed = record.flags
            for i = room.last, room.first, -1 do
                values[i], packed = (packed % 4) * 9000, packed // 4
            end
            local links = room.bit == 8 and (values[1] // 9000 & 1)
                or ((values[6] // 9000 & 1) << 1) | ((values[4] // 9000 & 1) << 2)
            values[9] = (values[9] & ~room.links) | links | room.bit
            changed = true
        end
    end
    return changed
end

local function savedMask(progress)
    local mask = 0
    for _, room in ipairs(rooms) do
        local record = progress[room.key]
        if record.flags and not record.waiting then mask = mask | room.bit end
    end
    return mask
end

local function restore(sc, values, progress)
    local target = {table.unpack(values)}
    overlay(target, progress)
    local plan = decode(target)
    -- Require the existing locks to survive. Validate each new lock separately
    -- so one bad offer cannot suppress a correct result on the opposite side.
    plan.mask = values[9]
    apply(sc, plan, 0)
    local missing = (target[9] & 24) & ~completed(sc)
    if missing ~= 0 then
        for _, room in ipairs(rooms) do
            if (missing & room.bit) ~= 0 then progress[room.key].reject() end
        end
        overlay(values, progress)
        apply(sc, decode(values), 0)
    end
    local result = completed(sc)
    for _, room in ipairs(rooms) do
        if (result & room.bit) ~= 0 then progress[room.key].unverified = nil end
    end
    return result
end

return {
    savedMask=savedMask, restore=restore, partial=partial, ahead=ahead,
    capture=capture, decode=decode, apply=apply, cancel=cancel,
    completed=completed, locked=locked, remember=remember, overlay=overlay,
}
