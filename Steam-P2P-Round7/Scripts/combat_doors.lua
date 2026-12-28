-- Only encounter exits. The same class is also used by elevators and story gates.
-- Keys are the cooked sublevel and placed actor suffix, shared across game builds.
local exits = {
    ["01_01_sub8"] = "2",
    ["01_03_sub12"] = "3",
    ["01_03_sub16"] = "2",
    ["01_03_sub4"] = "01_2",
    ["01_04_sub1"] = "10 3 7",
    ["01_04_sub2"] = "01_2",
    ["01_04_sub4"] = "2",
    ["01_04_sub7"] = "5",
    ["01_04_sub9"] = "11",
    ["01_05_sub2"] = "3",
    ["01_05_sub4"] = "2",
    ["01_05_sub5"] = "2",
    ["01_05_sub6"] = "2",
    ["01_05_sub7"] = "61",
    ["02_01_sub4"] = "3",
    ["02_01_sub6"] = "2",
    ["02_01_sub8"] = "01_2",
    ["02_02_sub1"] = "1",
    ["02_02_sub2"] = "3",
    ["02_02_sub3"] = "2",
    ["02_02_sub4"] = "01_2",
    ["02_02_sub6"] = "2",
    ["02_03_sub2"] = "4",
    ["02_03_sub4"] = "01_2 2",
    ["03_01_sub1"] = "01_2",
    ["03_01_sub10"] = "11",
    ["03_01_sub5"] = "5",
    ["03_01_sub6"] = "6",
    ["03_01_sub7"] = "7",
    ["03_01_sub8"] = "9",
    ["03_01_sub9"] = "10",
    ["03_02_sub10"] = "5",
    ["03_02_sub12"] = "2",
    ["03_02_sub5"] = "01_2",
    ["03_02_sub7"] = "2",
    ["03_02_sub8"] = "2",
    ["03_02_sub9"] = "2",
    ["03_03_sub11"] = "2",
    ["03_03_sub2"] = "4",
    ["03_03_sub3"] = "2",
    ["03_03_sub4"] = "3",
    ["03_03_sub5"] = "2",
    ["03_03_sub6"] = "2",
    ["03_03_sub7"] = "2",
    ["03_03_sub9"] = "2",
    ["03_04_sub1"] = "2",
    ["03_04_sub2"] = "01_2",
    ["l_industrial_sub_02"] = "2",
    ["l_industrial_sub_03"] = "01_2",
    ["l_industrial_sub_04"] = "2",
    ["l_tutorial_designer"] = "5",
}

-- These five expert encounters lock on arrival, even when a teammate has
-- already cleared the group. The nearby stationary guns are separate actors.
local arrival = {
    ["03_01_sub1"] = {
        "BP_EnemyMeleeFrogger_2",
        "BP_EnemyMeleeSword3_2",
        "BP_EnemyShooterUzi2",
        "BP_EnemyShooterUzi_2",
        "BP_EnemyShooterWaves9_2",
    },
    ["03_01_sub10"] = {
        "BP_EnemyMeleeFrogger6_2",
        "BP_EnemyMeleeSword13_2",
        "BP_EnemyShooterClones_2",
        "BP_EnemyShooterPistol14_2",
        "BP_EnemyShooterPistol15",
        "BP_EnemyShooterPistol16",
        "BP_EnemyShooterUzi15_2",
    },
    ["03_01_sub6"] = {
        "BP_EnemyMeleeFrogger5_2",
        "BP_EnemyShooterPhaseShift_2",
        "BP_EnemyShooterShield_2",
        "BP_EnemyShooterUzi3_2",
    },
    ["03_01_sub8"] = {
        "BP_EnemyDrone4_2",
        "BP_EnemyDrone5",
        "BP_EnemyShooterShield2_2",
        "BP_EnemyShooterUzi11_2",
    },
    ["l_industrial_sub_04"] = {
        "BP_EnemyMeleeSword2",
        "BP_EnemyShooterPistol16",
    },
}

local function valid(object) return object and object:IsValid() end
local path = "/Game/Visual/Props/Doors/BP_Holo_Doors_01.BP_Holo_Doors_01_C:"

local function identify(door, level)
    local package = level:GetFullName():match("^Level (/Game/Levels/[%w_/]+)%.")
    local sub = package and package:match("[^/]+$"):lower()
    local allowed = exits[sub]
    if not allowed then return end
    local suffix = door:GetFName():ToString():match("^BP_Holo_Doors_([%d_]+)$")
    if suffix and (" " .. allowed .. " "):find(" " .. suffix .. " ", 1, true) then
        return sub, package
    end
end

-- Check actual local deaths after the normal kill replay. A packet alone,
-- an unloaded enemy, or an actor from a previous visit cannot complete a group.
local function cleared(scan, level, group, package)
    if not scan then return nil end
    for _, name in ipairs(group) do
        local entry = scan.enemies[package .. ":" .. name]
        local actor = entry and entry.actor
        local outer = valid(actor) and actor:GetOuter()
        if not valid(outer) or outer:GetAddress() ~= level then return nil end
        if actor.bIsAlive ~= false then return false end
    end
    return true
end

-- The box spans both sides of a holo door. Its local Y axis crosses the
-- threshold. Measure the exit sign at Close Door, not from the map axes.
local function side(door, location)
    if not location then return end
    local origin, normal = door:K2_GetActorLocation(), door:GetActorRightVector()
    local distance = (location.X-origin.X)*normal.X + (location.Y-origin.Y)*normal.Y
        + (location.Z-origin.Z)*normal.Z
    if math.abs(distance) > 20 then return distance > 0 and 1 or -1 end
end

return function(shared, report)
    local hooks, pending, tracked = {}, {}, {}
    local scope, world, round, code, wasDead, retryAt, attempts, lastScan, pawn

    local function clear()
        scope, world, retryAt, lastScan, pawn = nil, nil, nil, nil, nil
        pending, tracked = {}, {}
    end

    local function currentLevel(door)
        if not valid(door) then return end
        local level = door:GetOuter()
        local owner = valid(level) and level.OwningWorld
        if valid(owner) and owner:GetAddress() == world then return level end
    end

    local function observe(event, door)
        if not scope then return end
        local level = currentLevel(door)
        if not level then return end
        local sub, package = identify(door, level)
        if not sub then return end
        local id = door:GetAddress()
        local item = tracked[id]
        if not item or item.level ~= level:GetAddress() or item.package ~= package then
            item = {door=door, sub=sub, package=package, level=level:GetAddress()}
        end
        -- Close Door is followed by Lock, even while the player is still
        -- overlapping the box. Keep the crossing until a local respawn.
        if event == "Close Door" then
            item.passed, item.respawnAt = true, nil
            item.exitSide = valid(pawn) and side(door, pawn:K2_GetActorLocation())
            tracked[id], pending[id] = item, nil
        elseif item.passed and not item.respawnAt then
            return
        elseif event == "Unlock" or arrival[sub] then
            item.locked, item.waiting = event == "Lock", nil
            pending[id], tracked[id] = item, item
        end
    end

    local function bind(now, row)
        attempts = attempts + 1
        retryAt = nil
        for _, event in ipairs({"Close Door", "Lock", "Unlock"}) do
            if not valid(hooks[event]) then
                local fn = path .. event
                local object = StaticFindObject(fn)
                if not valid(object) then
                    -- Keep a slow retry for late streams only in chapters with exits.
                    if row and (row == "tutorial" or row:match("_bis$") or row:match("^%d%d_%d%d$")) then
                        retryAt = now + math.min(attempts, 5)
                    end
                    return
                end
                RegisterHook(fn, function(context)
                    observe(event, context:get())
                end)
                hooks[event] = object
            end
        end
    end

    local function reconcile(id, item, frame)
        local door = item.door
        local level = currentLevel(door)
        if not level or level:GetAddress() ~= item.level then
            tracked[id] = nil
            return
        end
        if door["Door Opened"] ~= false then return end
        if item.passed then
            if not item.respawnAt or not item.exitSide then return end
            if side(door, frame.location) ~= -item.exitSide or not valid(door.Box)
                or not door.Box:IsOverlappingActor(frame.pawn) then
                -- A checkpoint can put us well before the encounter. Retry
                -- only on an existing kill scan, never scan for nearby doors.
                item.waiting, pending[id] = true, item
                return
            end
        end
        local group = arrival[item.sub]
        if group and frame.chapter.mode == "expert" then
            local scan = shared.scan
            if scan and (scan.scope ~= scope or scan.world ~= world
                or (item.respawnAt and (not scan.time or scan.time < item.respawnAt))) then scan = nil end
            if not cleared(scan, item.level, group, item.package) then
                -- The final replay can arrive after Lock without another event.
                item.waiting, pending[id] = true, item
                return
            end
            if (item.locked or item.passed) and door["Door Locked"] == true then
                door:Unlock()
                -- Unlock fires its own callback. Handle its overlap just once below.
                pending[id] = nil
                report("[GhostrunnerCoop] Restored encounter unlock " .. item.sub .. "\n")
            end
        end
        -- Unlock changes the lights. Only a fresh BeginOverlap normally lifts the door.
        if door["Door Locked"] == false and door["Door Opened"] == false
            and valid(door.Box) and door.Box:IsOverlappingActor(frame.pawn) then
            door["Open Door"](door)
            door:Fade()
            report("[GhostrunnerCoop] Opened occupied exit " .. item.sub .. "\n")
        end
    end

    local function update(frame, room)
        if not room.connected or not room.share or not frame.level or not frame.chapter
            or frame.chapter.killRun or not frame.now or not frame.address or not frame.pawn or not RegisterHook then
            if scope then clear() end
            return
        end
        if world ~= frame.address or scope ~= frame.level or round ~= room.killRound or code ~= room.code then
            clear()
            world, scope, round, code = frame.address, frame.level, room.killRound, room.code
            wasDead, attempts = frame.dead, 0
            bind(frame.now, frame.chapter.row)
        elseif retryAt and frame.now >= retryAt then
            bind(frame.now, frame.chapter.row)
        end
        pawn = frame.pawn
        if frame.dead then wasDead = true return end
        if wasDead then
            wasDead = false
            for id, item in pairs(tracked) do
                item.waiting, item.respawnAt = nil, frame.now
                pending[id] = item
            end
        end
        if not next(pending) then return end
        local refreshed = lastScan ~= shared.scan
        for id, item in pairs(pending) do
            if not item.waiting or refreshed then
                pending[id] = nil
                reconcile(id, item, frame)
            end
        end
        lastScan = next(pending) and shared.scan or nil
    end
    return {update=update, clear=clear}
end
