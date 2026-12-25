-- Each route has one BP_KillrunTimer. Its overlap consumes the start gate
-- and sets the initial time, so replay pickups only after that transition.
local startEvent = "BndEvt__Start Trigger_K2Node_ComponentBoundEvent_0_ActorBeginOverlapSignature__DelegateSignature"
local pickupEvent = "BndEvt__Box_K2Node_ComponentBoundEvent_0_ComponentBeginOverlapSignature__DelegateSignature"
local routeCounts = {18, 4, 65, 16, 19}
local blueprint = "/Game/Blueprints/LD_Blueprints/"
local function valid(obj)
    return obj and obj.IsValid and obj:IsValid()
end

local function placed(frame, class)
    local bp = StaticFindObject(blueprint .. class .. "." .. class .. "_C")
    local items, result = {}, {}
    if not valid(bp) then return result end
    frame.gameplay:GetAllActorsOfClass(frame.world, bp, items)
    for _, item in ipairs(items) do
        local actor = item:get()
        if valid(actor) and actor:HasAnyFlags(0x80000) and not actor:HasAnyFlags(0x10)
            and actor:GetClass():GetAddress() == bp:GetAddress() then
            result[#result+1] = actor
        end
    end
    return result
end

-- Route 3 has 65 pickups. Keep placed names, including UE's numeric suffix,
-- scoped to the streaming sublevel. Enumeration order differs between peers.
local function discover(frame)
    local actors, count = {}, 0
    local prefix = frame.map:lower():match("^(.+)_world$")
    for _, actor in ipairs(placed(frame, "BP_ExtraTimePickUp")) do
        local package = actor:GetOuter():GetFullName():lower():match("^level (/[a-z0-9_/]+)%.")
        local segment = package and (package == prefix .. "_world" and "0" or package:match("^" .. prefix .. "_sub(%d)$"))
        local suffix = actor:GetFName():ToString():match("^BP_ExtraTimePickUp([%d_]+)$")
        if segment and suffix then
            actors[segment .. "." .. suffix] = actor
            count = count + 1
        end
    end
    return actors, count
end

local function parse(payload, seat, room)
    if not seat or #payload > 900 then return end
    local to, from, target, route, attempt, active, tail = payload:match(
        "^T1 ([1-4]) race ([%w_]+) ([%w_]+) ([1-5]) ([%w_]+) ([01])(.*)$")
    if tonumber(to) ~= seat or #from > 96 or #target > 96 or #attempt > 96 then return end
    if tail ~= "" and (active ~= "1" or not room.timeballs or tail:sub(1,1) ~= " ") then return end
    local balls = {}
    for key in tail:gmatch("%S+") do
        if #key > 10 or not key:match("^%d%.%d*_?%d+$") then return end
        balls[key] = true
    end
    return {from=from, target=target, route=tonumber(route), attempt=attempt, active=active=="1", balls=balls}
end

return function(send, runID)
    local race, generation, inbox = nil, 0, {}

    local function clear()
        race, inbox = nil, {}
    end

    local function leave(peer)
        inbox[peer] = nil
        if race then
            race.links[peer], race.paired[peer] = nil, nil
            race.previous[peer], race.waiting[peer] = nil, nil
        end
    end

    local function receive(peer, payload, seat, room)
        if not peer or peer == seat or not room.connected or room.mode ~= "killrun"
            or not (room.countdown or room.timeballs) then return false end
        local packet = parse(payload, seat, room)
        if not packet then return false end
        -- The next gameplay frame validates both visits after processing new poses.
        inbox[peer] = packet
        return true
    end

    local function reset(frame)
        generation = generation + 1
        local previous = race and race.previous or {}
        if race then
            -- We can restart after sending the start but before the peer's
            -- first active reply. Remember their pre-start attempt as well.
            if race.active then
                for peer, link in pairs(race.links) do
                    if link.started then
                        previous[peer] = {attempt=race.waiting[peer], from=link.remote}
                    end
                end
            end
            for peer, attempt in pairs(race.paired) do previous[peer] = {attempt=attempt} end
        end
        race = {address=frame.world:GetAddress(), level=frame.level, route=frame.chapter.number,
            attempt=runID .. "_" .. generation, previous=previous, paired={}, waiting={}, links={},
            active=false, actors={}, taken={}, pending={}, nextScan=0, nextCheck=0}
    end

    local function trigger(frame)
        if not valid(race.timer) then
            if frame.now < (race.nextTimer or 0) then return end
            race.nextTimer = frame.now + 0.25
            local timers = placed(frame, "BP_KillrunTimer")
            if #timers ~= 1 then return end
            race.timer = timers[1]
        end
        local gate = race.timer["Start Trigger"]
        if not valid(gate) or not gate:GetActorEnableCollision() then return end
        race.timer[startEvent](race.timer, gate, frame.pawn)
        return frame.chapter.gameMode:GetIsActive()
    end

    local function collect(frame, room)
        for peer, packet in pairs(inbox) do
            local paired, previous = race.paired[peer], race.previous[peer]
            if packet.route ~= race.route or packet.target ~= frame.visit[peer] or packet.from ~= frame.peers[peer]
                or (paired and paired ~= packet.attempt) then
                inbox[peer] = nil
            elseif not packet.active then
                -- A fresh idle response to this visit means the peer is ready.
                race.previous[peer] = nil
                if room.countdown then race.waiting[peer] = packet.attempt end
                inbox[peer] = nil
            elseif previous and (packet.attempt == previous.attempt or packet.from == previous.from) then
                inbox[peer] = nil
            else
                if not race.active and room.countdown and trigger(frame) then
                    race.active, race.snapshot = true, nil
                end
                -- When starts are independent, retain only the latest snapshot per
                -- sender until we cross. A retry replaces their unclaimed bonuses.
                if race.active then
                    race.paired[peer] = packet.attempt
                    for key in pairs(packet.balls) do
                        if race.actors[key] and not race.taken[key] then race.pending[key] = true end
                    end
                    inbox[peer] = nil
                end
            end
        end
    end

    local function pickups(frame)
        if frame.now < race.nextCheck then return end
        race.nextCheck = frame.now + 0.04
        for key, actor in pairs(race.actors) do
            if not valid(actor) then
                race.actors[key], race.nextScan = nil, 0
            elseif not race.taken[key] then
                if race.pending[key] and not actor.bHidden and actor:GetActorEnableCollision()
                    and valid(actor.Box) and actor.Box:GetCollisionEnabled() ~= 0 then
                    actor[pickupEvent](actor, actor.Box, frame.pawn, frame.pawn.CapsuleComponent, 0, false, {})
                end
                if actor.bHidden and not actor:GetActorEnableCollision() then
                    race.taken[key], race.pending[key], race.snapshot = true, nil, nil
                end
            end
        end
    end

    local function publish(frame)
        if not race.snapshot then
            local words = {tostring(race.route), race.attempt, race.active and "1" or "0"}
            for key in pairs(race.taken) do words[#words+1] = key end
            race.snapshot = table.concat(words, " ")
        end
        for peer, remote in pairs(frame.peers) do
            local link = race.links[peer]
            local visit = frame.visit[peer]
            if not link or link.visit ~= visit or link.remote ~= remote then
                link = {visit=visit, remote=remote}
                race.links[peer] = link
            end
            if link.snapshot ~= race.snapshot or frame.now >= link.due then
                local message = table.concat({"T1",peer,"race",visit,remote,race.snapshot}, " ")
                local sent = send(message)
                if sent and race.active then link.started = true end
                link.snapshot = race.snapshot
                -- Pairing can be asymmetric. Refresh the snapshot on a slow heartbeat.
                local delay = not sent and 0.1 or not link.sent and 0.25 or 1
                link.sent, link.due = sent, frame.now + delay
            end
        end
    end

    local function update(frame, room)
        if room.mode ~= "killrun" or not (room.countdown or room.timeballs)
            or not frame.level or not frame.chapter or not frame.chapter.killRun then
            if race or next(inbox) then clear() end
            return
        end
        if not race or race.address ~= frame.world:GetAddress() or race.level ~= frame.level then
            race = nil
            reset(frame)
        elseif frame.restarted or (race.active and (frame.dead or not frame.chapter.active)) then
            reset(frame)
        end
        if frame.dead or not valid(frame.pawn) then inbox = {} return end
        if room.timeballs and frame.now >= race.nextScan then
            local actors, count = discover(frame)
            race.actors = actors
            race.nextScan = count == routeCounts[race.route] and math.huge or frame.now + 0.5
        end
        if not race.active and frame.chapter.active then
            race.active, race.snapshot = true, nil
        end
        collect(frame, room)
        if race.active and room.timeballs then pickups(frame) end
        publish(frame)
    end

    return {receive=receive, update=update, clear=clear, leave=leave}
end
