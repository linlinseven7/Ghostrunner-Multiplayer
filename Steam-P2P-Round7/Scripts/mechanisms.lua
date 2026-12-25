-- A wire id is the index of a placed actor in its campaign segment. Keep these
-- lists in wire order. No object path or function name comes from a packet.
local designs = {}
local fragmentClass = "BP_CollectibleUpdater"
local panelClass = "BP_DestructiveTest"
local colorPanelClass = "BP_ColorSwitchDestructive"
local function segment(rows, map, subPrefix)
    local design = {map=map, keys={}}
    for row in rows:gmatch("%S+") do designs[row] = design end
    return function(sub, class, names, repeated)
        local package = not sub and map or type(sub) == "number" and (subPrefix .. sub) or sub
        for name in names:gmatch("%S+") do
            local key = package .. ":" .. name
            local pickup = class == "Cyberspace_pickup" or class == fragmentClass
            local panel = class == panelClass or class == colorPanelClass
            design[#design + 1] = {class=class, package=package, repeated=repeated or false, pickup=pickup, panel=panel}
            if panel then design.hasPanels = true end
            design.keys[key] = #design
            if pickup then
                design.pickupMask = (design.pickupMask or 0) | (1 << (#design - 1))
            end
        end
    end
end

-- The world package can be shared by several chapters. Match both the native
-- sequence row and package. Exclude level-transition terminals and templates.
local tutorial = "/Game/Levels/Tutorial/"
-- In tutorial_bis (A Look Inside), each player must release the prisoner locally.
local add = segment("tutorial", tutorial .. "L_Tutorial_Persistant")
add(tutorial .. "Sub_Levels/L_Tutorial_Cinematic", "AccessPoint", "Button_Device_2")

local factory = "/Game/Levels/01_INDUSTRIAL/"
local climb = factory .. "01_01/"
add = segment("01_01 01_01_bis", climb .. "01_01_World", climb .. "SUB/01_01_SUB")
add(1, "AccessPoint", "AccessPoint12_2")
add(2, "AccessPointNew", "AccessPointNew2 AccessPointNew3 AccessPointNew_2")
add(4, "AccessPointNew", "AccessPointNew4_2", true)
add(4, "AccessPointNew", "AccessPointNew8_2")
add(5, "AccessPointNew", "AccessPointNew6_3")
add(6, "AccessPointNew", "AccessPointNew7_2")
add(8, "AccessPointNew", "AccessPointNew9_2")
add(9, "AccessPointNew", "AccessPointNew10_5")
add(10, "AccessPointNew", "AccessPointNew11_2")

local industrial = "/Game/Levels/Industrial/"
add = segment("01_02", industrial .. "L_Industrial_Persistant")
add(industrial .. "Sub_Levels/L_Industrial_Designer", "AccessPointNew", "AccessPointNew2_5 AccessPointNew_2")
local breathe = factory .. "01_03/"
add = segment("01_03 01_03_bis", breathe .. "01_03_world", breathe .. "SUB/01_03_SUB")
add(1, "AccessPointNew", "AccessPointNew5_4")
add(2, "AccessPointNew", "AccessPointNew2_2")
add(3, "AccessPointNew", "AccessPointNew3_2")
add(8, "AccessPointNew", "AccessPointNew4_2 AccessPointNew_2")
add(13, "AccessPointNew", "AccessPointNew7_2", true)
add(17, "AccessPointNew", "AccessPointNew6_2")
add = segment("01_03_vr1", "/Game/Maps/ragis_lvl_vr10_6")
add(nil, "AccessPoint", "AccessPoint2 AccessPoint4 AccessPoint5 AccessPoint6", true)
add(nil, "AccessPointNew", "AccessPointNew_2", true)

local road = factory .. "01_04/"
add = segment("01_04", road .. "01_04_World", road .. "SUB/01_04_SUB")
add(6, "AccessPointNew2", "AccessPointNew2_2")
local colorPanels = "BP_ColorSwitchDestructive2 BP_ColorSwitchDestructive3 BP_ColorSwitchDestructive_2"
add(6, colorPanelClass, colorPanels)
add(8, colorPanelClass, colorPanels)
add(10, panelClass, "BP_DestructiveTest7 BP_DestructiveTest8 BP_DestructiveTest9")

local function pickups(suffixes, class)
    class = class or "Cyberspace_pickup"
    for suffix in suffixes:gmatch("%S+") do
        add(nil, class, class .. suffix)
    end
end
local testLevels = "/Game/Levels/Test_Levels/Ld_test/"
add = segment("01_04_vr1", testLevels .. "01_04_Cyberspace")
pickups("_17 2 3 4 5 6 7 8 9 10 11 12 13 14 15_19 16 17 18 19 20 21 22 23 24 25 26 27_33 28 29 30 31 32 39")
-- Door3 disables these five boxes until their individual local puzzle steps.
local stagedRoadOrbs = {[15]=true, [16]=true, [17]=true, [18]=true, [21]=true}
local pickupRecords = {classic_01_04_vr1="road1", classic_01_04_vr2="road2", classic_03_02_vr1="reign1"}

local function chapterPickups(room, key)
    return room.progress and room.progress[pickupRecords[key]]
end
add = segment("01_04_vr2", "/Game/Maps/Force_Push_Tutorial")
pickups("_2 2 3 4 5_2 6_5 7_8 8_11")
local city = "/Game/Levels/02_CYBERCITY/"
local echoes = city .. "02_02/"
add = segment("02_02", echoes .. "02_02_world", echoes .. "SUB/02_02_SUB")
add(6, "AccessPointNew", "AccessPointNew_2", true)
add(6, "AccessPointNew2", "AccessPointNew2_2")
add = segment("02_02_vr1", "/Game/Maps/ragis_lvl_vr5")
designs["02_02_vr1"].classicOnly = true
pickups("_2 2 3 4 5 6 7 8 9 10 11 12 13", fragmentClass)
local faster = city .. "02_03/"
add = segment("02_03", faster .. "02_03_World", faster .. "SUB/02_03_SUB")
add(3, "AccessPoint", "AccessPoint4")
add(4, "AccessPointNew2", "AccessPointNew2_2")
add(5, "AccessPointNew2", "AccessPointNew3_86")
local fasterPanels = "BP_DestructiveTest17_4 BP_DestructiveTest2 BP_DestructiveTest3 BP_DestructiveTest5 BP_DestructiveTest7 BP_DestructiveTest_2"
add(3, panelClass, fasterPanels)
add = segment("02_03_boss 02_03_bis", faster .. "02_03_World", faster .. "SUB/02_03_SUB")
add(3, panelClass, fasterPanels)

local zone = "/Game/Levels/03_HIGHTECH/03_01/"
add = segment("03_01", zone .. "03_01_World", zone .. "SUB/03_01_SUB")
add(9, panelClass, "BP_DestructiveTest_2")
local reign = "/Game/Levels/03_HIGHTECH/03_02/"
add = segment("03_02 03_02_bis", reign .. "03_02_world", reign .. "Sub/03_02_SUB")
add(1, "AccessPointNew2", "AccessPointNew2_4")
add(1, panelClass, "BP_DestructiveTest2 BP_DestructiveTest3 BP_DestructiveTest4 BP_DestructiveTest_2")
add = segment("03_02_vr1", testLevels .. "Cyberspace_Bramki")
add(nil, "AccessPoint", "AccessPoint4_2", true)
pickups("33_2 34 35 36 37 38 40_2 41 42 43 45 46_2 47 48 49")

local things = "/Game/Levels/03_HIGHTECH/03_03/"
add = segment("03_03", things .. "03_03_World", things .. "SUB/03_03_SUB")
add(10, panelClass, "BP_DestructiveTest6 BP_DestructiveTest7 BP_DestructiveTest8")
add(12, panelClass, "BP_DestructiveTest2 BP_DestructiveTest3 BP_DestructiveTest4 BP_DestructiveTest5 BP_DestructiveTest_2")

local route = "/Game/Levels/KILLRUN/KILLRUN_05/Killrun_05_"
add = segment("route_05", route .. "World", route .. "SUB")
add(4, colorPanelClass, "BP_ColorSwitchDestructive_2")
local routeScope = "/bp_killrungamemode_c/route_05" .. designs.route_05.map:lower()

-- These placed TriggerBoxes are bound to the persistent Level Blueprint.
-- The holograms are visual props. The cooked event name for TriggerBox1 still
-- uses its editor name TriggerBox_6.
local function collision(box, beginId, endId, block, axis)
    local binding = box == 1 and "TriggerBox_6" or "TriggerBox" .. box
    local prefix = "BndEvt__" .. binding .. "_K2Node_ActorBoundEvent_"
    return {
        box=box, block=block, axis=axis, repeated=endId ~= nil,
        beginEvent=prefix .. beginId .. "_ActorBeginOverlapSignature__DelegateSignature",
        endEvent=endId and prefix .. endId .. "_ActorEndOverlapSignature__DelegateSignature",
    }
end
local function whiteCube(box, beginId, key)
    local spec = collision(box, beginId)
    spec.key = key .. "_ExecuteUbergraph_damian_vr4_RefProperty"
    return spec
end
designs["00_02_vr1"] = {
    map="/Game/Maps/damian_vr4", script="damian_vr4_C", ids={1, 2, 3, 4, 5},
    whiteCube(5, 5, "Cube166_889"),
    whiteCube(8, 7, "Cube182"),
    whiteCube(10, 10, "Cube186"),
    whiteCube(12, 12, "Cube372"),
    whiteCube(15, 15, "Cube432"),
}
designs["01_01_vr1"] = {
    map="/Game/Maps/ragis_lvl_vr9_2J", script="ragis_lvl_vr9_2J_C", ids={1, 2, 3},
    collision(1, 1, 4, "1_1_ExecuteUbergraph_ragis_lvl_vr9_2J_RefProperty", "Y"),
    collision(2, 5, 7, "2_ExecuteUbergraph_ragis_lvl_vr9_2J_RefProperty", "X"),
    collision(3, 6, 8, "3_ExecuteUbergraph_ragis_lvl_vr9_2J_RefProperty", "X"),
}

local function valid(object)
    return object and object.IsValid and object:IsValid()
end

local function identity(actor, class)
    if not valid(actor) or not actor:HasAnyFlags(0x00080000) or actor:HasAnyFlags(0x10)
        or actor:GetClass():GetFName():ToString() ~= class .. "_C" then return end
    local level = actor:GetOuter()
    local package = valid(level) and level:GetFullName():match("^Level (/[A-Za-z0-9_/]+)%.[A-Za-z0-9_]+:PersistentLevel$")
    if package then return package .. ":" .. actor:GetFName():ToString(), level:GetAddress(), package end
end

local function current(entry, world)
    if not entry or not valid(entry.actor) then return end
    local level
    if entry.stream then
        local owner = valid(entry.stream) and entry.stream:GetOuter()
        if not valid(owner) or owner:GetAddress() ~= world:GetAddress() then return end
        level = entry.stream.LoadedLevel
    else
        level = world.PersistentLevel
    end
    if valid(level) and level:GetAddress() == entry.address then return entry.actor end
end

-- Look up each Blueprint class once per world. UE4SS global object searches
-- are expensive. Only enumerate live actors of a class with missing entries.
local function discover(design, world, gameplay, class, blueprint, actors)
    local list, found = {}, {}
    gameplay:GetAllActorsOfClass(world, blueprint, list)
    for _, item in ipairs(list) do
        local actor = item:get()
        local key, address, package = identity(actor, class)
        local id = design.keys[key]
        if id and design[id] and design[id].class == class then
            local entry = {actor=actor, address=address}
            if package ~= design.map then
                entry.stream = gameplay:GetStreamingLevel(world, FName(package))
            end
            if current(entry, world) then
                if found[id] == nil then found[id] = entry else found[id] = false end
            end
        end
    end
    for id, entry in pairs(found) do actors[id] = entry end
end

local function requireBool(value, name)
    if type(value) ~= "boolean" then error("missing " .. name) end
    return value
end

local function discoverBoxes(design, world, actors)
    local level = world.PersistentLevel
    local script = level.LevelScriptActor
    if not valid(script) or script:GetClass():GetFName():ToString() ~= design.script then return end
    local path = design.map .. "." .. design.map:match("[^/]+$") .. ":PersistentLevel.TriggerBox"
    for id, spec in ipairs(design) do
        local box = StaticFindObject(path .. spec.box)
        if valid(box) and box:HasAnyFlags(0x80000) and not box:HasAnyFlags(0x10)
            and box:GetClass():GetFName():ToString() == "TriggerBox"
            and box:GetOuter():GetAddress() == level:GetAddress() then
            actors[id] = {actor=box, address=level:GetAddress()}
        end
    end
end

-- A step during another move may set isPlayerInTrigger without moving a brick.
-- Count the start of horizontal travel, including a reversal while standing on
-- the pad. The final vertical drop is local to the puzzle.
local function observeMove(spec, box, state, replayed)
    local script = box:GetOuter().LevelScriptActor
    local brick = script[spec.block]
    if not valid(brick) then return false end
    local position = brick:K2_GetActorLocation()[spec.axis]
    local delta = position - (state.position or position)
    state.position = position
    if replayed then
        state.direction = 0
        return true
    end
    if requireBool(script.CanActivateTriggers, "CanActivateTriggers") then
        state.direction = nil
    elseif math.abs(delta) > 0.01 then
        local direction = delta > 0 and 1 or -1
        local previous = state.direction
        state.direction = direction
        -- A remote BeginOverlap is counted before the first animation tick.
        return previous ~= 0 and previous ~= direction
    end
    return false
end

local function inspect(spec, actor)
    if spec.key then
        local script = actor:GetOuter().LevelScriptActor
        local key = script[spec.key]
        local mesh = valid(key) and key.SM_Key_Case
        if not valid(mesh) then return nil end
        return not requireBool(mesh:IsVisible(), "SM_Key_Case.IsVisible")
    end
    if spec.class == "Cyberspace_pickup" then
        -- PickedUp is broadcast before the fade sets "Picked Up". Treat the
        -- playing timeline as collected to absorb simultaneous touches.
        local picked = requireBool(actor["Picked Up"], "Picked Up")
        local fade = actor.Timeline_1
        return picked or (valid(fade) and fade:IsPlaying() == true) or false, picked
    end
    if spec.class == fragmentClass then
        -- A disabled, still visible fragment is waiting for its objective.
        local hidden = requireBool(actor.bHidden, "bHidden")
        local enabled = requireBool(actor:GetActorEnableCollision(), "GetActorEnableCollision")
        if hidden == enabled then return nil end
        return hidden
    end
    local used = requireBool(actor.bUsed, "bUsed")
    if not spec.repeated then return used end
    if spec.class == "AccessPoint" then
        return used, requireBool(actor.PointLight:IsVisible(), "PointLight.IsVisible")
    end
    return used, requireBool(actor["Ready to Use Again"], "Ready to Use Again")
end

local function press(actor)
    actor:InpActEvt_Interaction_K2Node_InputActionEvent_0({})
end

local overlap = "BndEvt__Box_K2Node_ComponentBoundEvent_0_ComponentBeginOverlapSignature__DelegateSignature"
local function apply(spec, actor, pawn, staged)
    if spec.box then
        if not valid(pawn) or not actor:GetActorEnableCollision()
            or actor.CollisionComponent:GetCollisionEnabled() == 0 then return false end
        local script = actor:GetOuter().LevelScriptActor
        if spec.repeated then
            if not script.CanActivateTriggers or not script["CanActivateTrigger" .. spec.box]
                or script["isPlayerInTrigger" .. spec.box] then return false end
        end
        script[spec.beginEvent](script, actor, pawn)
        if spec.endEvent then
            script[spec.endEvent](script, actor, pawn)
            return not script.CanActivateTriggers
        end
        return true
    end
    if spec.class == "Cyberspace_pickup" then
        local box = actor.Box
        if not valid(box) or not valid(pawn) or not valid(pawn.CapsuleComponent) then return false end
        if box:GetCollisionEnabled() == 0 then
            -- A staged pickup can run its own overlap once BeginPlay binds the local player.
            if not staged or actor.TurnOffAtBeginging ~= true then return false end
            local player = actor.PlayerRef
            if not valid(player) or player:GetAddress() ~= pawn:GetAddress() then return false end
        end
        -- Use the same path as a physical pickup. Its bound door updates the
        -- native counter, opens once and starts the level's follow-up events.
        actor[overlap](actor, box, pawn, pawn.CapsuleComponent, 0, false, {})
        return true
    end
    if spec.class == fragmentClass then
        -- The updater can already collide one frame before the level registers
        -- its objective. Use the same overlap as a local touch once it is ready.
        local trigger, box = actor.Trigger, actor.CollisionComponent
        if not valid(pawn) or not valid(trigger) or not valid(box) or box:GetCollisionEnabled() == 0 then return false end
        local objective = trigger.Objective
        if objective.Count ~= 13 or objective.State ~= 0 or not valid(objective.Ref)
            or objective.Ref:GetAddress() ~= trigger:GetAddress() then return false end
        actor:OnOverlapBegin(actor, pawn)
        return true
    end
    if not requireBool(actor.IsWorking, "IsWorking") then return false end
    if requireBool(actor["One Click"], "One Click") == spec.repeated then
        error("unexpected console repeat mode")
    end
    if spec.repeated and spec.class ~= "AccessPoint" and not actor["Ready to Use Again"] then return false end
    local original = requireBool(actor["Player In"], "Player In")
    actor["Player In"] = true
    local ok, err = pcall(press, actor)
    if valid(actor) then actor["Player In"] = original end
    if not ok then error(err) end
    return true
end

local function campaignDesign(row, mode)
    local design = designs[row]
    if row ~= "route_05" and design and (mode == "classic" or (mode == "expert" and not design.classicOnly)) then return design end
end

local function matchDesign(map, scope, room)
    if not scope then return end
    if scope == routeScope and map == designs.route_05.map then
        return designs.route_05, "killrun_route_05"
    end
    local mode, row, package = scope:match("^/bp_ghostrunnergamemode_c_(%a+)/([%w_]+)(/Game/[%w_/]+)$")
    -- Steam uses a separate GameMode in expert campaign maps. Only the
    -- panel Blueprints have been verified on this additional scope.
    if not mode and room.panels then
        local hardRow, hardMap = scope:match("^/bp_hardgamemode_c_expert/([%w_]+)(/Game/[%w_/]+)$")
        local hard = campaignDesign(hardRow, "expert")
        if hard and hard.hasPanels and hard.map == map and hardMap == map then
            return hard, "expert_" .. hardRow, true
        end
    end
    local design = campaignDesign(row, mode)
    if design and design.script and (mode ~= "classic" or not room.collisions) then return end
    if design and design.map == map and map == package then
        return design, mode .. "_" .. row
    end
end

-- Filter once per segment, keeping the original wire ids on mixed maps.
local function roomDesign(layout, room, panelsOnly)
    local design = {map=layout.map, keys=layout.keys, ids={}, consoles=room.consoles, pickups=room.pickups, panels=room.panels}
    if room.pickups and not panelsOnly then design.pickupMask = layout.pickupMask end
    for id, spec in ipairs(layout) do
        local rule = spec.panel and "panels" or spec.pickup and "pickups" or "consoles"
        if room[rule] and (not panelsOnly or spec.panel) then
            design[id] = spec
            design.ids[#design.ids + 1] = id
        end
    end
    return design
end

local function token(value)
    return type(value) == "string" and #value <= 96 and value ~= "0" and value:match("^[%w_]+$")
end

-- Each peer pair has its own visit tokens. Only device inputs depend on that
-- link. A validated pickup waits for the receiving world's puzzle to unlock.
local function baseline(link, states, design)
    link.sent, link.last, link.waiting, link.turns = {}, {}, {}, {}
    -- A pickup may have just happened while the peer was still respawning.
    -- The receiver filters ids from a surviving player's previous life.
    for id, state in pairs(states) do
        if not design[id].pickup and not design[id].panel then link.sent[id] = state.version end
    end
    link.cursor = 1
    link.vr = {}
end

local function packet(data, design)
    local events = {}
    for word in data:gmatch("%S+") do
        local id, version, tag = word:match("^([1-9]%d?)%.([1-9]%d*)(h?)$")
        id, version = tonumber(id), tonumber(version)
        local spec = design[id]
        if not spec or version > 999999 or (not spec.repeated and not spec.panel and version ~= 1) then return end
        if tag == "h" and not spec.pickup then return end
        events[#events + 1] = {id=id, version=version, historical=tag == "h"}
    end
    return events
end

local function accept(link, event, design, visitBalls, peer)
    local id = event.id
    local spec = design[id]
    if event.version <= (link.last[id] or 0) then return end
    link.last[id] = event.version
    if spec.pickup then
        local bit = 1 << (id - 1)
        if (visitBalls.applied & bit) ~= 0 then return end
        visitBalls.pending = visitBalls.pending | bit
        if event.historical then visitBalls.historyOnly = visitBalls.historyOnly | bit end
    elseif spec.panel then
        -- Every striker sends directly to all paired seats. Expiry can cancel
        -- a waiting hit even before the receiver loads the sublevel.
        event.peer, event.life = peer, link.remote
        link.waiting[id] = event.version % 2 == 1 and event or nil
    elseif spec.repeated then
        link.turns[#link.turns + 1] = event
    else
        link.waiting[id] = event
    end
    return true
end

local function ballIds(mask)
    if mask == 0 then return "-" end
    local ids, id = {}, 1
    while mask ~= 0 do
        if (mask & 1) ~= 0 then ids[#ids + 1] = id end
        mask, id = mask >> 1, id + 1
    end
    return table.concat(ids, ",")
end

local function countBalls(mask)
    local count = 0
    while mask ~= 0 do
        mask = mask & (mask - 1)
        count = count + 1
    end
    return count
end

return function(send, log, vrSync)
    local vr
    local design, segmentKey, worldAddress, seat
    local actors, states, history, links, received, reported, classes, retryAt
    local life, wasDead, nextSample = 0, false, 0
    local pickupHistory, pickupRecord, requests, visitBalls
    local requestId = 0
    local stats, lastCoverage, lastPickups
    local replies = {}

    -- Link teardown drops delivery metadata, but not the pending local effects.
    local function reportQueueReset(peer, link, reason)
        if not stats or wasDead then return end
        local cleared = 0
        for id in pairs(link.last) do cleared = cleared | (1 << (id - 1)) end
        cleared = cleared & design.pickupMask & ~visitBalls.applied
        if cleared == 0 then return end
        local retained = cleared & visitBalls.pending
        local dropped = cleared & ~retained
        stats.dirty = true
        log(string.format("[GhostrunnerCoop] BallsQueue segment=%s seat=%d life=%d peer=%d reason=%s"
            .. " clearedIds=%s retainedIds=%s dropped=%d droppedIds=%s\n",
            segmentKey, seat, life, peer, reason, ballIds(cleared), ballIds(retained),
            countBalls(dropped), ballIds(dropped)))
    end

    -- Summaries count confirmed Blueprint effects, not packets or collision
    -- attempts. Keep a bit per wire id so retries and duplicate peers stay cheap.
    local function reportBalls(now, reason)
        if not stats or (not reason and (not stats.dirty or now < stats.nextLog)) then return end
        local pending = visitBalls.pending
        if not stats.dirty and pending == 0 then return end
        local known = pickupRecord and pickupRecord.flags or pickupHistory and pickupHistory[segmentKey] or 0
        local confirmed = stats.replay | stats.live
        local failed = stats.failed & ~confirmed
        local peers = {}
        for peer = 1, 4 do
            local request = requests[peer]
            if request then
                peers[#peers + 1] = string.format("%d/%s/%d/%s", peer, request.id, request.tries,
                    request.retry and "waiting" or "received")
            end
        end
        log(string.format("[GhostrunnerCoop] Balls segment=%s seat=%d life=%d event=%s found=%d expected=%d"
            .. " recorded=%d ids=%s observed=%s requests=%d retries=%d replies=%d peers=%s received=%s"
            .. " success=%d replay=%s live=%s pending=%d pendingIds=%s missingIds=%s blockedIds=%s"
            .. " failed=%d failedIds=%s recoveredIds=%s requestSendFailed=%d liveSendFailed=%d invalid=%d\n",
            segmentKey, seat, life, reason or "update", countBalls(stats.found), countBalls(design.pickupMask),
            countBalls(known), ballIds(known), ballIds(stats.observed), stats.requests, stats.retries, stats.replies,
            #peers > 0 and table.concat(peers, ",") or "-", ballIds(stats.received),
            countBalls(confirmed), ballIds(stats.replay), ballIds(stats.live),
            countBalls(pending), ballIds(pending), ballIds(pending & ~stats.found),
            ballIds(pending & stats.blocked & stats.found), countBalls(failed), ballIds(failed),
            ballIds(stats.failed & confirmed), stats.requestSendFailed, stats.liveSendFailed, stats.invalid))
        stats.dirty, stats.nextLog = false, now + 1
    end

    local function startStats(now)
        stats = {dirty=true, nextLog=now, found=0, observed=0, received=0, replay=0, live=0,
            failed=0, blocked=0, requests=0, retries=0, replies=0, requestSendFailed=0, liveSendFailed=0, invalid=0}
    end

    -- One failed id per life, even if several seats request the same effect.
    -- An unavailable actor or disabled collision only counts as pending.
    local function failBall(id)
        local bit = 1 << (id - 1)
        if (stats.failed & bit) == 0 then
            stats.failed, stats.dirty = stats.failed | bit, true
        end
    end

    local function warn(id, err)
        if not reported[id] then
            reported[id] = true
            log("[GhostrunnerCoop] Interaction " .. segmentKey .. "/" .. id .. ": " .. tostring(err) .. "\n")
        end
    end

    local observe
    local function clear(travel, world)
        -- Travel can start between a native overlap and the next 50 ms sample.
        -- Only read already identified pickups still owned by the outgoing level.
        if travel and pickupRecord and not wasDead then
            for id, entry in pairs(actors) do
                if design[id].pickup and (visitBalls.applied & (1 << (id - 1))) == 0 then
                    local key, address = identity(entry.actor, design[id].class)
                    if address == entry.address and design.keys[key] == id then
                        local ok, err = pcall(observe, id, entry.actor)
                        if not ok then warn(id, err) end
                    end
                end
            end
        end
        if travel and vr then
            local sameWorld = valid(world) and world:GetAddress() == worldAddress
            vr.depart(sameWorld and world or nil, states)
        end
        reportBalls(0, travel and "travel" or "reset")
        stats = nil
        if vr then vr.cancel(not travel and valid(world) and world:GetAddress() == worldAddress) end
        vr = nil
        if travel then visitBalls, lastCoverage = nil, nil end
        design, segmentKey, worldAddress, seat = nil, nil, nil, nil
        actors, states, history, links, received, reported = {}, {}, {}, {}, 0, {}
        classes, retryAt, wasDead, nextSample = {}, {}, false, 0
        pickupHistory, pickupRecord, requests = nil, nil, {}
    end
    clear()

    -- Resolve at most one class per sample, and wait for its sublevel to
    -- load before looking for a class that may not exist in memory yet.
    local function discoverMissing(world, gameplay, now)
        if design.script then
            if now >= (retryAt.boxes or 0) then
                retryAt.boxes = now + 0.5
                for _, id in ipairs(design.ids) do
                    if not actors[id] then
                        discoverBoxes(design, world, actors)
                        break
                    end
                end
            end
            return
        end
        for _, id in ipairs(design.ids) do
            local spec = design[id]
            local class = spec.class
            if not actors[id] and now >= (retryAt[class] or 0) then
                local stream
                if spec.package ~= design.map then
                    stream = gameplay:GetStreamingLevel(world, FName(spec.package))
                end
                if spec.package == design.map or valid(stream) and valid(stream.LoadedLevel) then
                    retryAt[class] = now + 0.5
                    if not valid(classes[class]) then
                        local folder = spec.panel and "Destructibles/"
                            or class == fragmentClass and "Triggers/Collectibles/" or "LD_Blueprints/"
                        local path = "/Game/Blueprints/" .. folder .. class .. "." .. class .. "_C"
                        classes[class] = StaticFindObject(path)
                    end
                    if valid(classes[class]) then
                        discover(design, world, gameplay, class, classes[class], actors)
                        if spec.pickup then
                            local found = 0
                            for index, entry in pairs(actors) do
                                if entry then found = found | (1 << (index - 1)) end
                            end
                            found = found & design.pickupMask
                            if found ~= stats.found then stats.found, stats.dirty = found, true end
                        end
                    else
                        retryAt[class] = now + 5
                    end
                    return
                end
            end
        end
    end

    -- Query each occupied seat on entry, even before the pose handshake.
    -- A second read on pairing covers pickups between loading and live sync.
    local function requestBalls(visit, peers, now)
        for peer = 1, 4 do
            local mine, theirs = visit and visit[peer], peers and peers[peer]
            local request = requests[peer]
            if peer == seat or not token(mine) then
                if request then stats.dirty = true end
                requests[peer] = nil
            else
                if not request or request.visit ~= mine or (theirs and request.paired ~= theirs) then
                    requestId = requestId + 1
                    request = {id=tostring(requestId), visit=mine, paired=theirs, retry=now, delay=0.5, tries=0}
                    requests[peer] = request
                end
                if request.retry and now >= request.retry then
                    -- Back off when a relay is busy or the other build has no snapshot support.
                    request.retry = now + request.delay
                    request.delay = math.min(8, request.delay * 2)
                    if request.tries > 0 then stats.retries = stats.retries + 1 end
                    request.tries = request.tries + 1
                    stats.requests, stats.dirty = stats.requests + 1, true
                    if not send("T1 " .. peer .. " getballs " .. request.id .. " " .. segmentKey) then
                        stats.requestSendFailed = stats.requestSendFailed + 1
                    end
                end
            end
        end
    end

    -- Verify the sender before a map change, a lost pawn or a new pose can
    -- replace the link. Only update() can run the actual game events.
    local function receiveLive(peer, payload, link)
        local target, from, to, key, origin, destination, data = payload:match(
            "^T1 ([1-4]) ([%w_]+) ([%w_]+) ([%w_]+) (%d+) (%d+)(.*)$")
        origin, destination = tonumber(origin), tonumber(destination)
        if tonumber(target) ~= seat or from ~= link.peer or to ~= link.visit or key ~= segmentKey
            or origin < 1 or origin > 999999 or origin < link.remote
            or (destination ~= 0 and destination ~= life)
            or (data ~= "" and (destination == 0 or data:sub(1, 1) ~= " ")) then return false end
        local snapshot = vr and data:sub(1, 3) == " vr" and vr.parse(data)
        local events = snapshot and {} or packet(data, design)
        if not events then return false end
        if origin ~= link.remote then
            if link.remote ~= 0 then
                reportQueueReset(peer, link, "peer-life")
                baseline(link, states, design)
            end
            link.remote, link.reply = origin, true
        end
        if destination == 0 then link.reply = true else link.confirmed = true end
        if snapshot then
            vr.accept(link, snapshot)
            return true
        end
        -- A pose outage can renew both visit tokens without a respawn.
        -- Keep the last validated life per seat even while its link is absent.
        local sameLife = false
        if design.pickupMask then
            visitBalls.peerLives[peer] = origin
            -- A seat first seen after our checkpoint can relay the old pickups
            -- it just received. Its first life is also a survivor for those ids.
            if visitBalls.previous ~= 0 and not visitBalls.survivors[peer] then
                visitBalls.survivors[peer] = origin
            end
            sameLife = visitBalls.survivors[peer] == origin
        end
        for _, event in ipairs(events) do
            if not (sameLife or event.historical) or (visitBalls.previous & (1 << (event.id - 1))) == 0 then
                if accept(link, event, design, visitBalls, peer) and design[event.id].pickup then
                    stats.dirty = true
                end
            end
        end
        return true
    end

    local function queueHistory(mask)
        local fresh = mask & ~visitBalls.applied & ~visitBalls.previous
        if (mask & ~stats.received) ~= 0 then
            stats.received, stats.dirty = stats.received | mask, true
        end
        visitBalls.pending = visitBalls.pending | fresh
        visitBalls.historyOnly = visitBalls.historyOnly | fresh
    end

    local function receive(peer, payload, localSeat, room)
        if type(payload) ~= "string" or #payload > 900 or payload:find("[^%w_%. ]") then return false end
        -- The host can process a departure before draining the last guest's
        -- packets. Still require the same history and outstanding request/link.
        local canReceivePickups = room and room.pickups and room.pickupHistory
            and (room.connected or (localSeat == 1 and room.seat == "host" and room.code))
        local target, action, id, key, rest = payload:match("^T1 ([1-4]) (%a+) (%d+) ([%w_]+)(.*)$")
        if action == "getballs" or action == "balls" then
            if not peer or peer == localSeat or tonumber(target) ~= localSeat or #id > 12
                or not canReceivePickups then return false end
            if action == "getballs" then
                -- Respond even in the menu or another segment. Only locally known
                -- campaign pickup records can be read, never device or collision state.
                local mode, row = key:match("^(%a+)_([%w_]+)$")
                local layout = campaignDesign(row, mode)
                if not room.connected or rest ~= "" or not layout or not layout.pickupMask then return false end
                local record = chapterPickups(room, key)
                local mask = record and (not record.waiting and record.flags or 0) or room.pickupHistory[key] or 0
                local sent = send("T1 " .. peer .. " balls " .. id .. " " .. key .. " " .. mask)
                -- A collector can reply from another map or the menu. Rate-limit
                -- these independently of the current world's sampling loop.
                local clock = os.clock()
                local last = replies[peer]
                if not last or clock >= last.nextLog or last.sent ~= sent then
                    replies[peer] = {nextLog=clock + 1, sent=sent}
                    log(string.format("[GhostrunnerCoop] BallsReply segment=%s seat=%d peer=%d request=%s count=%d ids=%s queued=%d\n",
                        key, localSeat, peer, id, countBalls(mask), ballIds(mask), sent and 1 or 0))
                end
                return sent
            end
            local request = requests[peer]
            if not request or request.id ~= id or not request.retry or wasDead or key ~= segmentKey
                or seat ~= localSeat or pickupHistory ~= room.pickupHistory then return false end
            local mask = #rest <= 11 and tonumber(rest:match("^ (%d+)$"))
            if not mask or (mask & ~design.pickupMask) ~= 0 then
                stats.invalid, stats.dirty = stats.invalid + 1, true
                return false
            end
            stats.replies, stats.dirty = stats.replies + 1, true
            request.retry = nil
            queueHistory(mask)
            return true
        end
        local link = links[peer]
        if received >= 128 or not link or wasDead then return false end
        if design.pickupMask and (not canReceivePickups
            or seat ~= localSeat or pickupHistory ~= room.pickupHistory) then return false end
        received = received + 1
        return receiveLive(peer, payload, link)
    end

    local function pair(visit, peers, revived)
        for peer = 1, 4 do
            local mine, theirs = visit and visit[peer], peers and peers[peer]
            local link = links[peer]
            if peer == seat or not token(mine) or not token(theirs) then
                if link then reportQueueReset(peer, link, "unpaired") end
                links[peer] = nil
            elseif not link or link.visit ~= mine or link.peer ~= theirs then
                if link then reportQueueReset(peer, link, "visit") end
                link = {visit=mine, peer=theirs, remote=0}
                baseline(link, {}, design)
                links[peer] = link
            elseif revived then
                baseline(link, states, design)
                link.confirmed, link.reply, link.nextHello = false, false, nil
            end
        end
    end

    local function sendEvents(link, payload, sent)
        if send(payload) then
            for id, version in pairs(sent) do link.sent[id] = version end
            return true
        end
        if stats then
            for id in pairs(sent) do
                if design[id].pickup then
                    stats.liveSendFailed, stats.dirty = stats.liveSendFailed + 1, true
                    break
                end
            end
        end
        return false
    end

    local function sendTo(peer, link, now, world, gameplay)
        local prefix = table.concat({"T1", peer, link.visit, link.peer, segmentKey, life}, " ") .. " "
        if not link.confirmed and not link.reply then
            if not link.nextHello or now >= link.nextHello then
                if send(prefix .. "0") then link.nextHello = now + 0.5 end
            end
            return
        end
        local header = prefix .. link.remote
        if vr and vr.exchange(link, header, now, world, gameplay, states, history) then
            if link.reply and send(header) then link.reply = false end
            return
        end
        local payload, sent, cursor = header, {}, link.cursor
        local historyPayload, historyIds
        local function append(id, version)
            if version <= (link.sent[id] or 0) then return true end
            if design[id].panel then
                if version % 2 == 0 and not link.sent[id] then return true end
            elseif version <= (link.last[id] or 0) then return true end
            if design[id].class == fragmentClass and visitBalls.checkFragments then return true end
            local word = string.format(" %d.%d", id, version)
            -- A peer may have read our snapshot before this orb unlocked.
            -- Keep tagged history separate so older peers still parse live events.
            if design[id].pickup and (visitBalls.historyOnly & (1 << (id - 1))) ~= 0 then
                if not historyIds then historyPayload, historyIds = header, {} end
                if #historyPayload + #word + 1 > 900 then return false end
                historyPayload = historyPayload .. word .. "h"
                historyIds[id] = version
                return true
            end
            if #payload + #word > 900 then return false end
            payload = payload .. word
            sent[id] = version
            return true
        end

        -- Replay repeatable puzzle inputs in their original order.
        while history[cursor] do
            local turn = history[cursor]
            if not append(turn.id, turn.version) then break end
            cursor = cursor + 1
        end
        for _, id in ipairs(design.ids) do
            local state = states[id]
            if state and not design[id].repeated and state.version > 0 then
                if not append(id, state.version) then break end
            end
        end
        if (not link.reply and not next(sent)) or sendEvents(link, payload, sent) then
            link.cursor, link.reply = cursor, false
        end
        if historyIds then sendEvents(link, historyPayload, historyIds) end
    end

    -- Panel revisions belong to the striker, not the whole room. A remote
    -- animation can finish later and must never become a new local hit.
    local function panelState(state, active, replay)
        if state.active == active then return end
        if (active and not replay) or (not active and state.version % 2 == 1) then
            state.version = state.version + 1
        end
        state.active, state.replay, state.retry = active, replay, nil
    end

    function observe(id, actor, target, source)
        local spec = design[id]
        local state = states[id] or {version=0, active=false}
        if spec.panel then
            panelState(state, requireBool(actor:IsDestroyed(), "IsDestroyed"), target)
            states[id] = state
            return state
        end
        -- Echoes can reset the objective between samples without a dead frame.
        -- Other completed pickups can lose their mesh or flag during a fade.
        if state.version == 1 and (spec.key or spec.pickup)
            and (spec.class ~= fragmentClass or actor.bHidden) then return state end
        local active, signal, pressed
        if spec.block then
            pressed = observeMove(spec, actor, state, target)
        else
            active, signal = inspect(spec, actor)
            if active == nil then return end
            if spec.class == fragmentClass and not active then
                visitBalls.checkFragments = nil
                local bit = 1 << (id - 1)
                if (visitBalls.applied & bit) ~= 0 then
                    -- Only restore a previously confirmed fragment once it is collectible again.
                    visitBalls.applied = visitBalls.applied & ~bit
                    visitBalls.pending = visitBalls.pending | bit
                    visitBalls.historyOnly = visitBalls.historyOnly | bit
                    state.retry, stats.dirty = nil, true
                end
            end
            pressed = active and (not state.active or (state.signal ~= signal
                and (spec.class == "AccessPoint" or signal == false)))
        end
        if not spec.repeated then
            state.version = active and 1 or 0
            if active and spec.pickup then
                local bit = 1 << (id - 1)
                if (visitBalls.applied & bit) == 0 then
                    -- On the first sample after a checkpoint a finished orb
                    -- was retained. A new overlap starts with a playing fade.
                    if not states[id] and signal and (visitBalls.previous & bit) ~= 0 then
                        visitBalls.historyOnly = visitBalls.historyOnly | bit
                    end
                    -- Only attribute effects confirmed during that same native call.
                    source = source or "observed"
                    stats[source], stats.dirty = stats[source] | bit, true
                    if pickupRecord then
                        pickupRecord.collect(bit)
                    elseif pickupHistory then
                        pickupHistory[segmentKey] = (pickupHistory[segmentKey] or 0) | bit
                    end
                end
                visitBalls.applied = visitBalls.applied | bit
                visitBalls.pending = visitBalls.pending & ~bit
            end
        elseif pressed then
            if spec.block or not state.dormant then state.version = math.max(state.version + 1, target or 0) end
            history[#history + 1] = {id=id, version=state.version}
        end
        -- A console records the press one tick before RotateObjects changes
        -- its angle. Sample the board once the first animation step is visible.
        if vr and not spec.block then state.pressed = pressed end
        state.active, state.signal, state.dormant = active, signal, nil
        states[id] = state
        return state
    end

    local function replay(event, world, pawn, now)
        local id = event.id
        local state, spec = states[id], design[id]
        if not spec.panel and state and state.version >= event.version then return true end
        if spec.pickup and (visitBalls.applied & (1 << (id - 1))) ~= 0 then return true end
        local actor = current(actors[id], world)
        if not actor or not state or (state.retry and state.retry > now) then return false end

        -- Another seat (or the native checkpoint) may already have completed it.
        -- Recheck immediately before calling the Blueprint, even within one tick.
        state = observe(id, actor)
        if not state then return false end
        if spec.panel then
            if state.active then
                -- Coalesce simultaneous strikes. Once the first striker resets
                -- or respawns, hold the next hit until our own timer finishes.
                local last = state.replay
                if not last then return true end
                local source = links[last.peer]
                return source and source.remote == last.life and source.last[id] == last.version
            end
            if not actor:GetActorEnableCollision() or not valid(actor.Cube)
                or actor.Cube:GetCollisionEnabled() == 0 then return false end
            state.retry = now + 0.5
            actor:HitObject(1)
            if not current(actors[id], world) then return false end
            return observe(id, actor, event).active
        end
        if state.version >= event.version then return true end
        local source
        if spec.pickup then
            -- The previous overlap had half a second to produce a pickup or a fade.
            if state.retry then failBall(id) end
            local bit = 1 << (id - 1)
            local staged = segmentKey == "classic_01_04_vr1" and stagedRoadOrbs[id]
            if not apply(spec, actor, pawn, staged) then
                if (stats.blocked & bit) == 0 then
                    stats.blocked, stats.dirty = stats.blocked | bit, true
                end
                return false
            end
            stats.blocked = stats.blocked & ~bit
            source = (visitBalls.historyOnly & bit) ~= 0 and "replay" or "live"
        elseif not apply(spec, actor, pawn) then
            return false
        end
        state.retry = now + 0.5
        state = observe(id, actor, event.version, source)
        return state and state.version >= event.version
    end

    local function tryReplay(event, world, pawn, now)
        local ok, done = pcall(replay, event, world, pawn, now)
        if not ok then
            warn(event.id, done)
            if design[event.id].pickup then
                failBall(event.id)
                local state = states[event.id]
                if state then state.retry = now + 0.5 end
            end
        end
        return ok and done
    end

    local function replayTurn(world, pawn, now)
        local nextTurn
        for peer = 1, 4 do
            local link = links[peer]
            -- A turn can depend on blockers from an offer awaiting our reply.
            if vr and link and (link.vr.pending or link.vr.repair) then return end
            local queue = link and link.turns
            local turn = queue and queue[1]
            while turn and ((vr and vr.locked(turn.id))
                or (states[turn.id] and states[turn.id].version >= turn.version)) do
                table.remove(queue, 1)
                turn = queue[1]
            end
            -- A survivor may have more history than a recently respawned
            -- teammate. Start at the earliest available turn for that input.
            if turn and (not nextTurn or (turn.id == nextTurn.id and turn.version < nextTurn.version)) then
                nextTurn = turn
            end
        end
        if nextTurn then tryReplay(nextTurn, world, pawn, now) end
    end

    local function update(world, map, gameplay, now, dead, scope, localSeat, visit, peers, pawn, room)
        if not localSeat then
            if design then clear(false, world) end
            lastCoverage = nil
            return
        end
        if visitBalls and (not room.pickups or visitBalls.seat ~= localSeat or visitBalls.history ~= room.pickupHistory) then
            clear(false, world)
            visitBalls = nil
        end
        local layout, key, panelsOnly
        if room.consoles or room.pickups or room.collisions or room.panels then
            layout, key, panelsOnly = matchDesign(map, scope, room)
        end
        if scope and (scope ~= lastCoverage or room.pickups ~= lastPickups) then
            lastCoverage, lastPickups = scope, room.pickups
            if scope:find("_vr%d+/Game/") and (not room.pickups or not layout or not layout.pickupMask) then
                log(string.format("[GhostrunnerCoop] BallsCoverage scope=%s status=%s\n",
                    scope, room.pickups and "unmapped" or "disabled"))
            end
        end
        if not layout or not valid(world) then
            -- The native sequence can switch rows before the pre-load hook.
            local leavingBridge = vr and segmentKey == "classic_01_01_vr1"
                and scope == "/bp_ghostrunnergamemode_c_classic/01_01_vr2" .. design.map
            local leavingPanels = vr and segmentKey == "classic_01_03_vr1"
                and (scope == "/bp_ghostrunnergamemode_c_classic/01_03_bis" .. design.map
                    or scope == "/bp_ghostrunnergamemode_c_classic/01_03" .. design.map)
            local leavingPickups = pickupRecord and scope and valid(world) and world:GetAddress() == worldAddress
                and scope:match("^/bp_ghostrunnergamemode_c_classic/[%w_]+(/Game/[%w_/]+)$") == design.map
            if design then clear(leavingBridge or leavingPanels or leavingPickups, world) end
            return
        end
        if segmentKey ~= key or worldAddress ~= world:GetAddress() or seat ~= localSeat
            or pickupHistory ~= room.pickupHistory
            or (not layout.script and (design.consoles ~= room.consoles or design.pickups ~= room.pickups
                or design.panels ~= room.panels)) then
            clear(false, world)
            design = layout.script and layout or roomDesign(layout, room, panelsOnly)
            vr = vrSync and vrSync(key, localSeat, #design.ids)
            segmentKey, worldAddress, seat = key, world:GetAddress(), localSeat
            pickupHistory = room.pickupHistory
            pickupRecord = design.pickupMask and chapterPickups(room, key)
            -- A transient pawn loss rebuilds the links within the same life.
            -- A new life would advertise previously collected balls as fresh.
            local resume = design.pickupMask and visitBalls and visitBalls.world == worldAddress and visitBalls.key == key
            if not resume then life = life + 1 end
            if design.pickupMask and not resume then
                visitBalls = {world=worldAddress, key=key, history=pickupHistory, seat=seat,
                    applied=0, previous=0, pending=0, historyOnly=0, peerLives={}, survivors={}}
            end
            if design.pickupMask then startStats(now) end
        end
        if #design.ids == 0 then return end
        if dead then
            if not wasDead then
                reportBalls(now, "death")
                if vr then vr.cancel(true) end
                actors, history, received = {}, {}, 0
                -- Retain Echoes fragments for a local restore on reappearance.
                -- Other orbs still need fresh events after a checkpoint reset.
                if design.pickupMask then
                    visitBalls.previous = visitBalls.previous | visitBalls.applied
                    visitBalls.checkFragments = design[1] and design[1].class == fragmentClass
                    if not visitBalls.checkFragments then visitBalls.applied = 0 end
                    visitBalls.historyOnly = visitBalls.pending | visitBalls.applied
                    for peer, lastLife in pairs(visitBalls.peerLives) do
                        visitBalls.survivors[peer] = lastLife
                    end
                end
                -- Keep just the high-water marks of repeatable devices. A turn
                -- keeps the same revision when forwarded through a third seat.
                -- Native state is sampled anew on respawn.
                for id, state in pairs(states) do
                    local spec = design[id]
                    if state.version > 0 and spec.repeated then
                        states[id] = {version=state.version, active=false, dormant=true}
                    else
                        states[id] = nil
                    end
                end
                wasDead, retryAt, nextSample = true, {}, 0
                life = life + 1
                if stats then startStats(now) end
            end
            return
        end
        if wasDead and vr then
            vr = vrSync(key, localSeat, #design.ids, gameplay:GetTimeSeconds(world))
        end
        if vr and vr.busy() then
            local ok, err = pcall(vr.tick, world, gameplay, states)
            if not ok then
                warn("VR motion", err)
                vr.retry()
            end
        end
        if now < nextSample then return end
        nextSample = now + 0.05
        local ok, err = pcall(discoverMissing, world, gameplay, now)
        if not ok then warn("lookup", err) end
        for id, entry in pairs(actors) do
            local actor = current(entry, world)
            if actor then
                local sampled, reason = pcall(observe, id, actor)
                if not sampled then
                    warn(id, reason)
                    if design[id].pickup then failBall(id) end
                end
            else
                actors[id] = nil
                if design[id].panel and states[id] then panelState(states[id], false) end
                if design[id].pickup then
                    stats.found, stats.dirty = stats.found & ~(1 << (id - 1)), true
                end
            end
        end
        -- An unfinished Echoes objective resets at the checkpoint. A completed
        -- one retains all 13 even if the last overlap fell between samples.
        if design.pickupMask and visitBalls.checkFragments and visitBalls.applied == design.pickupMask then
            visitBalls.historyOnly = design.pickupMask
            visitBalls.checkFragments = nil
        end
        if pickupRecord then
            if pickupRecord.flags and not pickupRecord.waiting then queueHistory(pickupRecord.flags) end
        elseif design.pickupMask and pickupHistory then
            requestBalls(visit, peers, now)
        end
        pair(visit, peers, wasDead)
        wasDead, received = false, 0
        -- A late join may need all 33 pickups. Spread native effects across samples.
        local budget = 4
        if design.pickupMask and visitBalls.pending ~= 0 then
            for _, id in ipairs(design.ids) do
                if budget == 0 then break end
                local bit = 1 << (id - 1)
                if (visitBalls.pending & bit) ~= 0 and tryReplay({id=id, version=1}, world, pawn, now) then
                    budget = budget - 1
                end
            end
        end
        for _, link in pairs(links) do
            if next(link.waiting) then
                for _, id in ipairs(design.ids) do
                    if budget == 0 then break end
                    local event = link.waiting[id]
                    if event and tryReplay(event, world, pawn, now) then
                        link.waiting[id] = nil
                        budget = budget - 1
                    end
                end
            end
        end
        if vr then
            local applied, reason = pcall(vr.start, links, world, gameplay, states, room.progress)
            if not applied then
                warn("VR snapshot", reason)
                vr.retry()
            end
        end
        if not vr or not vr.busy() then replayTurn(world, pawn, now) end
        for peer, link in pairs(links) do sendTo(peer, link, now, world, gameplay) end
        if stats then reportBalls(now) end
    end

    return {update=update, receive=receive, clear=clear}
end
