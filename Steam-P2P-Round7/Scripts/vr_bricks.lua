-- ragis_lvl_vr9_2J. Distances are relative to each track's TargetPointN_0,
-- in tenths of a unit. The receiving build supplies its own absolute anchors.
local bricks = {}
local suffix = "_ExecuteUbergraph_ragis_lvl_vr9_2J_RefProperty"
local names = {"1_1", "2", "3"}
local axes = {"Y", "X", "X"}
local signs = {1, -1, 1}
-- Wire distance -> native TargetPoint suffix. The last two on track 1
-- are numbered in reverse spatial order.
local stops = {
    {[0]=0, [8000]=1, [12000]=2, [16000]=4, [28000]=3},
    {[0]=0, [12000]=1, [16000]=2},
    {[0]=0, [12000]=1},
}
local limits = {28000, 16000, 12000}
local flags = {"has1moved", "has2moved", "3movedEND", "pos1locked", "pos2locked",
               "pos3locked", "3MovedBlockedFromBehind"}
local locks = 0x38 -- pos1locked, pos2locked, pos3locked
local barriers = {"kill_volume7", "SM_VR_Puzzle_01_den2_59"}

local function ref(sc, key)
    local actor = sc[key .. suffix]
    if actor and actor:IsValid() then return actor end
end

local function solved(v)
    return v[1] == 16000 and v[2] == 12000 and v[3] == 12000
end

-- Destroyed level actors can remain valid until garbage collection.
local function passageClear(sc)
    for _, key in ipairs(barriers) do
        local actor = ref(sc, key)
        if actor and actor:GetActorEnableCollision() then return false end
    end
    return true
end

function bricks.capture(sc, states)
    local v, motion, drop = {}, 0, 0
    for i, key in ipairs(names) do
        local actor, origin = ref(sc, key), ref(sc, "TargetPoint" .. i .. "_0")
        if not actor or not origin then return end
        local a, b = actor:K2_GetActorLocation(), origin:K2_GetActorLocation()
        v[i] = math.floor((a[axes[i]] - b[axes[i]]) * signs[i] * 10 + 0.5)
        if i == 1 then drop = math.floor((b.Z - a.Z) * 10 + 0.5) end
        local direction = states[i].direction
        -- The row can advance between regular samples, even on the first
        -- frame of a move. Use the last observed coordinate in that case.
        local previous = states[i].position
        if previous and math.abs(a[axes[i]] - previous) > 0.01 then
            direction = a[axes[i]] > previous and 1 or -1
        end
        if not sc.CanActivateTriggers and direction and direction ~= 0 then
            motion = i * 2 - (direction == signs[i] and 1 or 0)
        end
    end
    if solved(v) then
        -- A last horizontal tick can line up all three tracks just before
        -- the Blueprint checks its locks and opens the passage.
        if sc.CanActivateTriggers or not passageClear(sc) then return end
        if drop == 4000 and not bricks.finished(sc) then return end
        motion = 0
    elseif not sc.CanActivateTriggers and motion == 0 then
        -- The first animation tick has not given us a signed velocity yet.
        return
    end
    local bits = 0
    for i, flag in ipairs(flags) do
        if sc[flag] then bits = bits | (1 << (i - 1)) end
    end
    v[4], v[5], v[6] = motion, drop, bits
    return v
end

-- A correct horizontal combination starts a four-second descent. Only the
-- three final anchors prove that the native movement has actually finished.
function bricks.finished(sc)
    for i, key in ipairs(names) do
        local actor, target = ref(sc, key), ref(sc, "TargetPoint" .. i .. "_d")
        if not actor or not target then return false end
        local a, b = actor:K2_GetActorLocation(), target:K2_GetActorLocation()
        if math.abs(a.X - b.X) > 0.1 or math.abs(a.Y - b.Y) > 0.1
            or math.abs(a.Z - b.Z) > 0.1 then return false end
    end
    return true
end

function bricks.restore(sc, bits)
    return bricks.apply(sc, bricks.decode({16000, 12000, 12000, 0, 4000, bits}), 0)
end

-- A single pad moves at a time. A pass through an intermediate stop is
-- disambiguated by the signed motion, including reversals on a held pad.
local function destination(v, id, outbound)
    if id == 1 then
        if v[3] == 12000 then
            if v[1] <= 8000 then return outbound and 8000 or 0 end
            return outbound and 28000 or 16000
        end
        if not outbound then return 0 end
        return v[2] == 16000 and 12000 or 28000
    end
    if not outbound then return 0 end
    if id == 2 and v[1] == 16000 then return 12000 end
    return limits[id]
end

function bricks.decode(v)
    if #v ~= 6 or v[4] > 6 or v[5] < 0 or v[5] > 4000 or v[6] > 127 then return end
    local id = (v[4] + 1) // 2
    for i = 1, 3 do
        if v[i] < 0 or v[i] > limits[i] or (id ~= i and not stops[i][v[i]]) then return end
    end
    if v[5] > 0 and (not solved(v) or id ~= 0) then return end
    if solved(v) and (id ~= 0 or v[6] & locks ~= locks) then return end
    local plan = {values=v, id=id, moving=id ~= 0 or (solved(v) and v[5] < 4000)}
    if id > 0 then
        plan.goal = destination(v, id, v[4] % 2 == 1)
        -- A final inherited move can only engage its own lock.
        local target = {v[1], v[2], v[3]}
        target[id] = plan.goal
        local finalLocks = v[6] | (1 << (id + 2))
        if solved(target) then
            if finalLocks & locks ~= locks then return end
            plan.finalLocks = finalLocks
        end
    elseif solved(v) then
        plan.finalLocks = v[6]
    end
    return plan
end

-- The same six track values are used for a live handoff and for a VR1
-- departure. Store numbers only: the next visit owns different UE actors.
function bricks.departure(value)
    if #value > 42 then return end
    local revision, fields = value:match("^b([1-9]%d*)p(%d+p%d+p%d+p%d+p%d+p%d+)$")
    if not revision or #revision > 6 then return end
    local values = {}
    for word in fields:gmatch("%d+") do
        if #word > 5 then return end
        values[#values + 1] = tonumber(word)
    end
    if not bricks.decode(values) then return end
    return {revision=tonumber(revision), values=values, wire=value, drop=solved(values) and values[5] or nil}
end

-- Different visitors can be continuing the same inherited move. Compare
-- progress only on the same track, with the same blockers and endpoint.
function bricks.ahead(current, plan)
    if not plan.moving then return false end
    local id, v = plan.id, plan.values
    if id == 0 then return solved(current) and current[5] >= v[5] end
    for i = 1, 3 do
        if i ~= id and current[i] ~= v[i] then return false end
    end
    if current[4] == 0 then return current[id] == plan.goal end
    if current[4] ~= v[4] or current[6] ~= v[6] then return false end
    return destination(current, id, v[4] % 2 == 1) == plan.goal
        and math.abs(plan.goal - current[id]) <= math.abs(plan.goal - v[id])
end

function bricks.cancel(sc, plan)
    if plan.locked then sc.CanActivateTriggers = true end
end

-- The level removes both blockers as the descent begins. End_Puzzle
-- handles the visual effects separately and cannot open the route itself.
local function unlock(sc)
    for _, key in ipairs(barriers) do
        local actor = ref(sc, key)
        if actor and not actor:IsActorBeingDestroyed() then actor:K2_DestroyActor() end
    end
    if not passageClear(sc) then return false end
    sc:End_Puzzle()
    return true
end

function bricks.apply(sc, plan, elapsed)
    local v, id = plan.values, plan.id
    local drop, done = v[5], true
    local pos = {v[1], v[2], v[3]}
    if id > 0 then
        local distance = plan.goal - pos[id]
        local step = elapsed * sc.MoveSpeedInverted * 10
        done = step >= math.abs(distance)
        pos[id] = done and plan.goal or pos[id] + (distance > 0 and step or -step)
        if done and solved(pos) then
            drop = math.min(4000, (elapsed - math.abs(distance) / (sc.MoveSpeedInverted * 10)) * 1000)
        end
    elseif solved(pos) then
        drop = math.min(4000, drop + 1000 * elapsed)
    end
    local complete = done and solved(pos)
    if complete then done = drop >= 4000 end
    if not plan.started then
        for i, flag in ipairs(flags) do sc[flag] = v[6] & (1 << (i - 1)) ~= 0 end
        plan.started = true
    end
    if not done then
        plan.locked = not complete
        sc.CanActivateTriggers = false
    end
    for i, key in ipairs(names) do
        local a = assert(ref(sc, key), key)
        -- Native blocker tests use the exact XYZ, including sub-unit offsets
        -- perpendicular to the track. Only interpolate between actual stops.
        local stop = drop == 4000 and "d" or stops[i][pos[i]]
        local keyName = "TargetPoint" .. i .. "_" .. (stop or 0)
        local anchor = assert(ref(sc, keyName), keyName):K2_GetActorLocation()
        local p = {X=anchor.X, Y=anchor.Y, Z=anchor.Z}
        if not stop then p[axes[i]] = anchor[axes[i]] + signs[i] * pos[i] / 10 end
        if drop < 4000 then p.Z = p.Z - i * drop / 10 end
        assert(a:K2_SetActorLocation(p, false, {}, true), "VR brick move failed")
    end
    if complete and done and not bricks.finished(sc) then return false end
    if complete and not plan.unlocked then
        sc.pos1locked, sc.pos2locked, sc.pos3locked = true, true, true
        sc.CanActivateTriggers = false
        plan.locked = nil
        if not unlock(sc) then return false end
        plan.unlocked = true
    end
    if done then
        if id > 0 then
            sc["pos" .. id .. "locked"] = pos[id] == (id == 1 and 16000 or 12000)
        end
        sc.CanActivateTriggers = not complete
        plan.locked = nil
    end
    return done
end

return bricks
