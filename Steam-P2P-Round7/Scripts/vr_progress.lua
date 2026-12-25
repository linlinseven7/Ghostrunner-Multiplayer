-- Chapter records outlive individual VR visits. The host owns each epoch.
-- Puzzle solutions are atomic, while pickups from different players accumulate.
local puzzles = {
    road1 = {level=6, rule="pickups", label="Road VR1", max=(1 << 33) - 1},
    road2 = {level=6, rule="pickups", label="Road VR2", max=255},
    -- Wire id 1 is a console, never a collectible.
    reign1 = {level=14, rule="pickups", label="Reign VR1", max=0xfffe},
    climb = {level=3, rule="collisions", label="Climb bridge", max=127},
    breathe = {level=5, rule="consoles", label="Breathe panels"},
    breathe1 = {level=5, rule="consoles", label="Breathe room 1", max=63},
    breathe2 = {level=5, rule="consoles", label="Breathe room 2", max=1023},
}

-- Eight angles in hundredths of a degree and the three link bits only.
-- A departure cannot assert completion or replace a room's verified lock.
local function panelDeparture(value)
    if #value > 57 then return end
    local revision, fields = value:match("^b([1-9]%d*)p(%d+p%d+p%d+p%d+p%d+p%d+p%d+p%d+p[0-7])$")
    if not revision or #revision > 6 then return end
    local values = {}
    for word in fields:gmatch("%d+") do
        if #word > 5 or tonumber(word) >= 36000 then return end
        values[#values + 1] = tonumber(word)
    end
    return {revision=tonumber(revision), values=values, wire=value}
end

-- A verified three-lock descent outranks every six-digit move revision.
-- Concurrent departures can only advance it until the chapter is cleared.
local function poseRank(pose)
    if not pose then return 0 end
    if pose.drop then return 1000000 + pose.drop end
    return pose.revision
end

local function newRecord(key, puzzle, send, log, roles, bridge)
    local pickups = puzzle.rule == "pickups"
    local departure = key == "climb" and bridge.departure or key == "breathe" and panelDeparture
    local prefix = "[GhostrunnerCoop] " .. puzzle.label
    local pattern = "^T1 ([1-4]) " .. key .. " ([1-9]%d*) (%w+)$"
    local record = {}
    local epoch, active, pending = 0, false, nil
    local offered, participants = {}, {}
    local session, owner, held, heldExit, rejected, unconfirmed

    local function inChapter(member)
        return member.mode == "classic" and member.level == puzzle.level
    end

    local function uncertain(member)
        return member.mode == "loading" or member.mode == "any"
    end

    local function packet(target, value)
        return "T1 " .. target .. " " .. key .. " " .. epoch .. " " .. value
    end

    local function saved()
        return record.flags or (record.pose and record.pose.wire)
    end

    local function clear()
        record.pose, unconfirmed = nil, nil
        active, epoch, record.flags, pending = false, math.max(epoch, 1) + 1, nil, nil
        heldExit, record.waiting, rejected, record.unverified = nil, nil, nil, nil
        participants, offered = {}, {}
        log(prefix .. " cleared: all players left\n")
    end

    -- Quarantine only the angles which failed the level's own completion check.
    function record.reject()
        rejected, record.flags, pending, offered = record.flags, nil, nil, {}
        record.unverified = nil
        log(prefix .. " rejected by level: " .. rejected .. "\n")
    end

    if pickups then
        function record.collect(bits)
            -- A late guest may touch an orb before the host confirms this visit.
            if record.waiting or heldExit then
                unconfirmed = (unconfirmed or 0) | bits
                return
            end
            local merged = (record.flags or 0) | bits
            if record.flags == merged then return end
            record.flags, pending, offered = merged, true, {}
        end
    elseif departure then
        function record.depart(values)
            if record.waiting or heldExit then
                -- Keep a new visit separate from a quarantined previous run.
                local pose = assert(departure("b1p" .. table.concat(values, "p")))
                if poseRank(pose) >= poseRank(unconfirmed) then unconfirmed = pose end
                return
            end
            if record.flags then return end
            local revision = record.pose and record.pose.revision + 1 or 1
            local fields = table.concat(values, "p")
            if record.pose and table.concat(record.pose.values, "p") == fields then return end
            if revision > 999999 then return end
            local wire = "b" .. revision .. "p" .. fields
            local pose = assert(departure(wire))
            if poseRank(pose) < poseRank(record.pose) then return end
            record.pose = pose
            pending, offered = true, {}
            log(prefix .. " saved on exit: " .. wire .. "\n")
        end
    end

    function record.complete(flags)
        if record.flags and not record.waiting then return end
        record.unverified = nil
        if heldExit and session and session.seat == "host" then
            clear()
            active = true
        end
        record.flags, record.pose, record.waiting, pending, unconfirmed = flags, nil, nil, true, nil
        offered = {}
        log(prefix .. " completed locally\n")
    end

    -- Observe each roster transition, even if a single drain includes both
    -- the last departure and the first arrival of the next run.
    function record.observe(room, seats, expected, defer)
        local host = room.seat == "host"
        if host and heldExit and not defer then
            -- A new visit may already have begun during ownership recovery.
            local fresh = pickups and unconfirmed
            clear()
            if fresh then record.collect(fresh) end
        end
        if not host then
            local me = seats[room.seat]
            if not me or uncertain(me) then return end
            if inChapter(me) then
                if departure then active = true end
                return
            end
            -- After leaving the chapter, wait for a fresh host snapshot.
            record.waiting = true
            if not saved() and not unconfirmed and not (pickups and held) and not departure then return end
        end
        local count, away = 0, true
        for role, member in pairs(seats) do
            count = count + 1
            if inChapter(member) then
                if not host then
                    if departure then active = true end
                    return
                end
                if not active then offered = {} end
                active, away = true, false
                participants[role] = member.identity
            elseif uncertain(member) then
                away = false
            end
        end
        if away and seats.host and count == expected and (active or saved() or (pickups and (unconfirmed or held))) then
            -- The game keeps running while ownership is uncertain. Quarantine
            -- the old result immediately, even if we become the new host.
            if host and not defer then
                clear()
            else
                if not host then active = false end
                -- Even before the first host snapshot (epoch zero), these
                -- bits belong to the visit that just ended.
                if pickups then record.flags, held = nil, nil end
                heldExit, record.waiting, pending, unconfirmed = true, true, nil, nil
            end
        end
    end

    -- The disconnect log can precede the last authenticated world events
    -- in the same drain. Never carry an old seat into a new connection.
    function record.disconnect(seats)
        local departed = {}
        for role, member in pairs(seats) do
            if participants[role] == member.identity then departed[role] = member end
        end
        return departed
    end

    function record.receive(room, seats, role, payload, defer, departed)
        local peer = seats[role]
        if not room.connected and room.seat == "host" and not peer and departed then
            peer = departed[role]
        elseif not room.connected then
            return false
        end
        if not room[puzzle.rule] or not peer or role == room.seat then return false end
        local target, round, value = payload:match(pattern)
        if not target or roles[tonumber(target)] ~= room.seat or #round > 9 then return false end
        round = tonumber(round)
        local pose = departure and value:sub(1,1) == "b" and departure(value) or nil
        if key == "breathe" and not pose and value ~= "open" then return false end
        local replacement, prior = value:match("^(%d+)r(%d+)$")
        if prior then
            if role == "host" or puzzle.rule ~= "consoles" or #prior > 4 then return false end
            value, prior = replacement, tonumber(prior)
            if prior > puzzle.max then return false end
        end
        local flags = #value <= (pickups and 10 or 4) and tonumber(value:match("^%d+$"))
        if pickups and flags and (flags == 0 or (flags & ~puzzle.max) ~= 0) then return false end
        if value ~= "open" and not pose and (not flags or flags > puzzle.max) then return false end
        -- A completed bridge must include all three native position locks.
        if key == "climb" and flags and flags & 0x38 ~= 0x38 then return false end
        if flags and flags == rejected and round == epoch then return false end
        if role == "host" then
            if owner == peer.id and (round < epoch or ((pickups or departure) and heldExit and round == epoch)) then return false end
            if defer then
                local rank = flags and math.huge or poseRank(pose)
                if not held or held.owner ~= peer.identity or round > held.round or (round == held.round and rank >= held.rank) then
                    held = {owner=peer.identity, round=round, payload=payload, rank=rank}
                end
                return true
            end
            if epoch > 0 and round ~= epoch then
                -- A guest may already have solved on the new visit and moved
                -- to the return segment before the host announces its epoch.
                -- Leaving the chapter marks any older local result as waiting.
                local me = seats[room.seat]
                if pending and not record.waiting and me and inChapter(me) and (pickups or not flags) then
                    offered = {}
                else
                    record.flags, record.pose, pending = nil, nil, nil
                end
                rejected, record.unverified = nil, nil
            elseif owner ~= peer.id and saved() and not record.waiting then
                -- A continuing player may have the only copy after handoff.
                pending, offered = true, {}
            end
            owner, epoch, heldExit = peer.id, round, nil
            if pickups then
                -- A delayed snapshot must not erase a concurrent local pickup.
                -- Retry the union until the host echoes every outstanding bit.
                local merged = (record.flags or 0) | (flags or 0) | (unconfirmed or 0)
                record.flags = merged ~= 0 and merged or nil
                pending = record.flags ~= flags
                unconfirmed = nil
            elseif flags then
                if not record.flags then log(prefix .. " received from host\n") end
                record.flags, record.pose, pending = flags, nil, nil
            elseif pose then
                if not record.flags and poseRank(pose) >= poseRank(record.pose) then
                    if saved() ~= value then log(prefix .. " received pose from host: " .. value .. "\n") end
                    record.pose, pending = pose, nil
                end
            elseif record.waiting and not pending then
                record.flags, record.pose = nil, nil
            end
            local here = seats[room.seat] and inChapter(seats[room.seat])
            if here or (unconfirmed and inChapter(peer)) then
                record.waiting = nil
                if unconfirmed and not record.flags then
                    -- A confirmed visit may already have a partial host snapshot.
                    -- Only an actual unlock can outrank it without a move revision.
                    if unconfirmed.drop == 4000 then
                        record.complete(unconfirmed.values[6])
                    elseif not record.pose or poseRank(unconfirmed) > poseRank(record.pose) then
                        record.depart(unconfirmed.values)
                    end
                end
                unconfirmed = nil
            end
            return true
        end
        if defer or room.seat ~= "host" or not active or not (flags or pose) or round ~= epoch
            or (not inChapter(peer) and participants[role] ~= peer.identity) then return false end
        if pickups then
            record.collect(flags)
            return true
        end
        if pose then
            if record.flags then return false end
            -- A retry may coalesce two departures during a disconnect.
            if poseRank(pose) > poseRank(record.pose) then
                record.pose, offered = pose, {}
                log(prefix .. " received pose from " .. role .. ": " .. value .. "\n")
            end
            return saved() == value
        end
        -- A correction must name the exact pose rejected by the guest's
        -- Blueprint. Repeated or delayed ordinary offers cannot undo it.
        if record.flags and record.flags ~= flags then
            if not record.unverified or prior ~= record.flags then return false end
        end
        if record.flags ~= flags then
            record.flags, record.pose, offered = flags, nil, {}
            record.unverified = puzzle.rule == "consoles"
            log(prefix .. " received from seat " .. role .. "\n")
        end
        return true
    end

    function record.update(room, seats, expected, now)
        if session ~= room then
            session, offered = room, {}
            if room.seat == "host" then
                epoch, active = math.max(epoch, 1), active or saved() ~= nil
                pending, record.waiting = nil, nil
            end
        end
        record.observe(room, seats, expected)
        if pickups and room.seat == "host" and unconfirmed and active then
            -- Promotion can precede the old host's first acknowledgement.
            record.collect(unconfirmed)
            unconfirmed = nil
        end
        if held then
            if seats.host and seats.host.identity == held.owner then
                record.receive(room, seats, "host", held.payload)
            end
            held = nil
        end
        if not room.connected then return end
        if room.seat ~= "host" then
            if pending and not heldExit and seats.host and owner == seats.host.id and now >= (offered.retry or 0) then
                offered.retry = now + 0.5
                local value = saved()
                if rejected then value = value .. "r" .. rejected end
                send(packet(1, value))
            end
            return
        end
        if not active and epoch == 1 then return end
        for index = 2, #roles do
            local member, last = seats[roles[index]], offered[index]
            if member then
                local present = inChapter(member)
                if not last or last.identity ~= member.identity or now >= last.retry or (present and not last.present) then
                    local sent = send(packet(index, saved() or "open"))
                    -- Refresh active visits in case a full event queue dropped a snapshot.
                    local delay = not sent and 0.25 or active and 5 or math.huge
                    offered[index] = {identity=member.identity, retry=now + delay, present=present}
                elseif not present then
                    last.present = false
                end
            else
                offered[index] = nil
            end
        end
    end

    return record
end

return function(room, previous, send, log, roles, bridge)
    local records = {}
    for key, puzzle in pairs(puzzles) do
        if room[puzzle.rule] then
            records[key] = previous and previous[key] or newRecord(key, puzzle, send, log, roles, bridge)
        end
    end
    return records
end
