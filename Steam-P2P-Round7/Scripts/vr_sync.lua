-- The regular T1 handshake scopes a request to one pair of visits and lives.
-- Only bootstrap the two repeatable VR boards. Subsequent presses still go
-- through the normal native events (and legacy peers still get input history).
return function(scripts, send, log)
    local boards = {}
    boards.classic_01_01_vr1 = dofile(scripts .. "vr_bricks.lua")
    boards.classic_01_03_vr1 = dofile(scripts .. "vr_panels.lua")

    return function(key, seat, count, since)
        local board = boards[key]
        if not board or count == 0 then return end
        local sync, follow, adopted = {}
        local finished, restoring
        local checkpoint, lastPose, resumed, panelProgress
        since = since or 0
        local function script(world)
            local level = world.PersistentLevel
            local sc = level and level:IsValid() and level.LevelScriptActor
            if sc and sc:IsValid() then return sc end
        end

        function sync.parse(data)
            if data == " vrget" then return {request=true} end
            if #data > 160 or not data:match("^ vr1 %d[%d ]*$") then return end
            local words = {}
            for word in data:sub(6):gmatch("%d+") do
                if #word > 9 then return end
                words[#words + 1] = tonumber(word)
            end
            if #words <= count + 1 then return end
            local age = table.remove(words, 1)
            local versions = {}
            for id = 1, count do
                versions[id] = table.remove(words, 1)
                if versions[id] > 999999 then return end
            end
            local plan = board.decode(words)
            if plan then return {plan=plan, age=age, versions=versions, values=words} end
        end

        function sync.accept(link, msg)
            if msg.request then
                link.vr.request = true
            elseif link.vr.retry and not link.vr.received then
                link.vr.received, link.vr.pending = true, msg
            end
        end

        local function snapshot(world, states, departing)
            -- A failed native write may have updated only some panels.
            if follow and follow.failed then return end
            -- The last valid panel transform can be newer than the button sample.
            if not (departing and board.partial) then
                for i = 1, count do if not states[i] or states[i].pressed then return end end
            end
            local sc = script(world)
            if not sc then return end
            local values = board.capture(sc, states)
            if values and board.decode(values) then return values end
        end

        local function age(game, world)
            return math.max(0, math.floor((game:GetTimeSeconds(world) - since) * 1000))
        end

        function sync.exchange(link, header, now, world, game, states, history)
            local x = link.vr
            if restoring then return true end
            if finished then x.pending = nil end
            if x.received and x.sent and not x.request then return false end
            x.since = x.since or now
            local legacy = not x.received and not x.sent and not x.request and now - x.since >= 1.5
            if legacy then return false end
            if not finished and not x.received and (not x.retry or now >= x.retry) then
                if send(header .. " vrget") then x.retry = now + 0.45 end
            end
            if x.request then
                local values = snapshot(world, states)
                if not values then return not x.sent end
                x.age = age(game, world)
                local body = {header, "vr1", x.age}
                for i = 1, count do body[#body + 1] = states[i].version end
                body[#body + 1] = table.concat(values, " ")
                if not send(table.concat(body, " ")) then return not x.sent end
                x.request, x.sent = nil, true
                -- A retried request can arrive after a subsequent native press.
                -- Only the first offer supersedes the old turn log.
                if not x.covered then
                    x.covered = true
                    link.cursor = #history + 1
                    for id = 1, count do link.sent[id] = states[id].version end
                end
            end
            return not x.sent
        end

        -- A single winner per bootstrap. Concurrent, incomparable turns use
        -- residence time then seat, with both high-water marks retained.
        local function preferred(msg, peer, states, localAge)
            local ahead, behind = false, false
            for i, version in ipairs(msg.versions) do
                if version < states[i].version then behind = true end
                if version > states[i].version then ahead = true end
            end
            if ahead ~= behind then return ahead end
            -- Equal turns can arrive from several peers. Prefer the longest
            -- resident, but never replay a second copy of the same motion.
            if not ahead and adopted and adopted.moving and msg.plan.moving then return false end
            local incumbent = not ahead and adopted
            local delta = msg.age - localAge - (incumbent and incumbent.lead or 0)
            if math.abs(delta) > 200 then return delta > 0 end
            return peer < (incumbent and incumbent.peer or seat)
        end

        local function merge(link, states, versions)
            for i, version in ipairs(versions) do
                states[i].version = math.max(states[i].version, version)
                link.last[i] = math.max(link.last[i] or 0, version)
            end
        end

        local solved = 0

        function sync.locked(id)
            return board.locked and board.locked(solved, id)
        end

        local function restorePanels(sc, values, progress)
            -- Re-read both sides on every retry: the player can turn or solve
            -- the other room while a native write is failing. A delayed epoch
            -- can also clear the record after the local Blueprint has solved.
            solved = board.completed(sc)
            local saved = board.savedMask(progress)
            if solved == saved then
                restoring = nil
                return
            end
            if not values or not board.remember(values, progress) then return true end
            if (saved & ~solved) == 0 then
                restoring = nil
                return
            end
            if board.decode(values).moving then return true end
            restoring = true
            solved = board.restore(sc, values, progress)
            restoring = nil
            log("[GhostrunnerCoop] Breathe panels restored from room mask=" .. solved .. "\n")
            return true
        end

        local function remember(values)
            if not values or restoring then return end
            if board.partial then
                lastPose = board.partial(values, lastPose ~= nil)
            elseif values[1] ~= 0 or values[2] ~= 0 or values[3] ~= 0 or lastPose then
                lastPose = values
            end
        end

        local function played(states)
            for i = 1, count do
                if states[i] and states[i].version > 0 then return true end
            end
            return false
        end

        function sync.depart(world, states)
            if not checkpoint or finished or restoring or (follow and follow.failed) then return end
            if world then
                local ok, values = pcall(snapshot, world, states, true)
                if ok then
                    -- The final descent tick can coincide with leaving VR1.
                    if values and board.finished and values[5] == 4000 and not checkpoint.waiting then
                        checkpoint.complete(values[6])
                        return
                    end
                    -- Save a final unlock before partial() filters out solved rooms.
                    if values and panelProgress then board.remember(values, panelProgress) end
                    remember(values)
                else
                    log("[GhostrunnerCoop] VR exit sample " .. key .. ": " .. tostring(values) .. "\n")
                end
            end
            -- A newer offer can land between the last update and pre-load.
            if resumed and checkpoint.pose and resumed ~= checkpoint.pose.wire and not played(states) then return end
            if lastPose then checkpoint.depart(lastPose) end
        end

        local function resumePose(links, world, game, sc, states, values, progress)
            local pose = checkpoint.pose
            if not pose or checkpoint.waiting or resumed == pose.wire then return end
            if not values or (board.finished and not sc.CanActivateTriggers and not follow) then return end
            -- Only a verified unlock supersedes a resident's own turns.
            -- Ordinary poses still yield to live play and the first exchange.
            if not pose.drop then
                if lastPose and not resumed then return end
                if not resumed and next(links) and age(game, world) < 1500 then return end
                if played(states) then return end
            end
            local target = pose.values
            if board.overlay then
                target = {table.unpack(target)}
                board.overlay(target, progress)
            end
            local plan = board.decode(target)
            local ahead = resumed and board.ahead(values, plan)
            resumed = pose.wire
            if ahead then return end
            if follow and follow.plan.unlocked and pose.drop then plan.unlocked = true end
            if board.partial and follow then sync.cancel(false) end
            follow = {plan=plan, start=game:GetTimeSeconds(world), sc=sc}
            sync.tick(world, game, states)
            if board.partial then remember(target) end
            local label = board.partial and "Breathe panels" or "Climb bridge"
            log("[GhostrunnerCoop] " .. label .. " resumed: " .. pose.wire .. "\n")
            return true
        end

        function sync.start(links, world, game, states, progress)
            if finished then return end
            if board.overlay and progress and progress.breathe1 then
                local sc = script(world)
                if not sc then return end
                checkpoint, panelProgress = progress.breathe, progress
                local values = snapshot(world, states)
                remember(values)
                if follow and follow.source then return end
                if not follow and restorePanels(sc, values, progress) then return end
                if checkpoint and solved ~= 24 and resumePose(links, world, game, sc, states, values, progress) then return end
            end
            if follow and not (board.finished and progress and progress.climb) then return end
            local climb = progress and progress.climb
            if climb and board.finished then
                local sc = script(world)
                if not sc then return end
                local values = snapshot(world, states)
                checkpoint = climb
                remember(values)
                if follow then
                    -- Only an inherited move can be superseded mid-flight.
                    if not follow.source then resumePose(links, world, game, sc, states, values) end
                    return
                end
                if values and not restoring and values[5] == 4000 then
                    if climb.waiting then climb.depart(values) else climb.complete(values[6]) end
                    finished = true
                    return
                end
                -- Death settles the blocks even if a barrier removal fails.
                -- Only a verified descent or a move ending at all three
                -- locks can repair the otherwise unreadable final position.
                local flags = climb.flags
                if not flags and climb.pose and not values and board.finished(sc) then
                    flags = board.decode(climb.pose.values).finalLocks
                end
                if flags and not climb.waiting then
                    if not restoring and climb.flags and (not sc.CanActivateTriggers or not values) and not board.finished(sc) then return end
                    restoring = true
                    if not board.restore(sc, flags) then return end
                    climb.complete(flags)
                    finished, restoring = true, nil
                    for _, state in pairs(states) do state.position, state.direction = nil, nil end
                    log("[GhostrunnerCoop] Climb bridge restored from room\n")
                    return
                end
                if resumePose(links, world, game, sc, states, values) then return end
            end
            for peer = 1, 4 do
                local link = links[peer]
                local x = link and link.vr
                local msg = x and x.sent and x.pending
                if msg then
                    -- A failed native write can leave a non-stop pose. Repair
                    -- that pose from a fresh complete offer, not from itself.
                    local current = not x.repair and snapshot(world, states)
                    if not current and not x.repair then return end
                    if not x.repair and not preferred(msg, peer, states, x.age) then
                        merge(link, states, msg.versions)
                        x.pending = nil
                    elseif x.repair or not board.decode(current).moving then
                        if board.overlay and progress and board.overlay(msg.values, progress) then
                            msg.plan = board.decode(msg.values)
                        end
                        local changed = x.repair or table.concat(current, " ") ~= table.concat(msg.values, " ")
                        -- Commit the accepted turn once even if its first native write needs a retry.
                        merge(link, states, msg.versions)
                        adopted = {lead=msg.age - x.age, peer=peer, moving=msg.plan.moving}
                        x.pending, x.repair = nil, nil
                        if changed then
                            resumed = nil
                            follow = {plan=msg.plan, start=game:GetTimeSeconds(world), sc=script(world), source=x}
                            sync.tick(world, game, states)
                            if board.partial then remember(msg.values) end
                        end
                        log(string.format("[GhostrunnerCoop] VRSync %s from=%d moving=%s changed=%s values=%s\n",
                            key, peer, tostring(msg.plan.moving), tostring(changed), table.concat(msg.values, ",")))
                        if follow then return end
                    end
                end
            end
        end

        function sync.cancel(settle)
            local active = follow
            follow = nil
            if active and active.sc:IsValid() then
                if settle then
                    local ok, err = pcall(board.apply, active.sc, active.plan, 10000)
                    if not ok then log("[GhostrunnerCoop] VR cancel: " .. tostring(err) .. "\n") end
                end
                board.cancel(active.sc, active.plan)
            end
        end

        function sync.retry()
            if not follow then return end
            local x = follow.source
            -- Panel targets are absolute even for live offers. Keep the full
            -- plan across link loss and quarantine partial writes until it succeeds.
            if not x or board.partial then
                follow.failed = true
                return
            end
            sync.cancel(false)
            adopted, x.received, x.pending, x.retry, x.repair = nil, nil, nil, nil, true
        end

        function sync.tick(world, game, states)
            if not follow then return end
            local sc = script(world)
            if not sc or not follow.sc:IsValid() or sc:GetAddress() ~= follow.sc:GetAddress() then
                sync.cancel()
                return
            end
            local plan = follow.plan
            local done = board.apply(sc, plan, math.max(0, game:GetTimeSeconds(world) - follow.start))
            follow.failed = nil
            if plan.id then
                -- Do not turn our own interpolation into a new pad input.
                for id = 1, count do
                    states[id].position, states[id].direction = nil, nil
                end
                if not done and plan.id > 0 then
                    local sign = plan.values[4] % 2 == 1 and 1 or -1
                    states[plan.id].direction = plan.id == 2 and -sign or sign
                end
            end
            if done then
                if plan.moving then log("[GhostrunnerCoop] VRSync " .. key .. " settled\n") end
                follow = nil
            end
        end

        function sync.busy()
            return follow ~= nil or restoring ~= nil
        end

        return sync
    end
end
