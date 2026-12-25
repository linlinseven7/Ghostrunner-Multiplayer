local designer = "/Game/Levels/Tutorial/Sub_Levels/L_Tutorial_Designer"
local tutorial = "/Game/Levels/Tutorial/L_Tutorial_Persistant"
local breathe = "/Game/Levels/01_INDUSTRIAL/01_03/"
local road = "/Game/Levels/01_INDUSTRIAL/01_04/"
local runUp = "/Game/Levels/01_INDUSTRIAL/01_05/"
local dharmaCity = "/Game/Levels/02_CYBERCITY/02_01/"
local echoes = "/Game/Levels/02_CYBERCITY/02_02/"
local faster = "/Game/Levels/02_CYBERCITY/02_03/"
local forbiddenZone = "/Game/Levels/03_HIGHTECH/03_01/"
local reign = "/Game/Levels/03_HIGHTECH/03_02/"
local things = "/Game/Levels/03_HIGHTECH/03_03/"
local expert = "/bp_hardgamemode_c_expert/"
local routeEnemies = {
    ["/bp_ghostrunnergamemode_c_classic/tutorial" .. tutorial] = {
        designer .. ":BP_EnemyShooterPistol19_30",
    },
    ["/bp_ghostrunnergamemode_c_classic/02_01" .. dharmaCity .. "02_01_world"] = {
        dharmaCity .. "Sub/02_01_SUB1:BP_EnemyDrone8",
        dharmaCity .. "Sub/02_01_SUB3:BP_EnemyDrone10",
        dharmaCity .. "Sub/02_01_SUB3:BP_EnemyDrone11",
    },
    ["/bp_ghostrunnergamemode_c_classic/02_02" .. echoes .. "02_02_world"] = {
        echoes .. "SUB/02_02_SUB3:BP_EnemyDrone2",
        echoes .. "SUB/02_02_SUB3:BP_EnemyDrone_2",
        echoes .. "SUB/02_02_SUB6:BP_EnemyDrone7",
        echoes .. "SUB/02_02_SUB6:BP_EnemyDrone8",
        echoes .. "SUB/02_02_SUB6:BP_EnemyDrone9",
    },
    ["/bp_ghostrunnergamemode_c_classic/02_03" .. faster .. "02_03_World"] = {
        faster .. "SUB/02_03_SUB1:BP_EnemyDrone_2",
        faster .. "SUB/02_03_SUB1:BP_EnemyDrone2",
        faster .. "SUB/02_03_SUB1:BP_EnemyDrone3",
    },
    ["/bp_ghostrunnergamemode_c_classic/03_01" .. forbiddenZone .. "03_01_World"] = {
        forbiddenZone .. "SUB/03_01_SUB7:BP_EnemyDrone2",
        forbiddenZone .. "SUB/03_01_SUB7:BP_EnemyDrone_2",
    },
    ["/bp_ghostrunnergamemode_c_classic/03_03" .. things .. "03_03_World"] = {
        things .. "SUB/03_03_SUB2:BP_EnemyDrone7_2",
        things .. "SUB/03_03_SUB2:BP_EnemyDrone8",
    },
    [expert .. "tutorial" .. tutorial] = {
        designer .. ":BP_EnemyDrone_2",
    },
    [expert .. "tutorial_bis" .. tutorial] = {
        designer .. ":BP_EnemyDrone6_0",
        designer .. ":BP_EnemyDrone7_2",
    },
    [expert .. "01_03" .. breathe .. "01_03_world"] = {
        breathe .. "SUB/01_03_SUB6:BP_EnemyDrone3_2",
        breathe .. "SUB/01_03_SUB15:BP_EnemyDrone_2",
        breathe .. "SUB/01_03_SUB15:BP_EnemyDrone2",
    },
    [expert .. "01_04" .. road .. "01_04_World"] = {
        road .. "SUB/01_04_SUB4:BP_EnemyDrone2_1",
    },
    [expert .. "01_05" .. runUp .. "01_05_World"] = {
        runUp .. "SUB/01_05_SUB1:BP_EnemyDrone_2",
    },
    [expert .. "02_02" .. echoes .. "02_02_world"] = {
        echoes .. "SUB/02_02_SUB6:BP_EnemyDrone10",
        echoes .. "SUB/02_02_SUB6:BP_EnemyDrone11",
        echoes .. "SUB/02_02_SUB6:BP_EnemyDrone12",
    },
    [expert .. "02_03" .. faster .. "02_03_World"] = {
        faster .. "SUB/02_03_SUB1:BP_EnemyDrone5_4",
        faster .. "SUB/02_03_SUB1:BP_EnemyDrone6",
    },
    [expert .. "03_01" .. forbiddenZone .. "03_01_World"] = {
        forbiddenZone .. "SUB/03_01_SUB4:BP_EnemyDrone3_2",
    },
    [expert .. "03_02" .. reign .. "03_02_world"] = {
        reign .. "Sub/03_02_SUB6:BP_EnemyDrone2_5",
        reign .. "Sub/03_02_SUB6:BP_EnemyDrone3",
    },
    [expert .. "03_03" .. things .. "03_03_World"] = {
        things .. "SUB/03_03_SUB2:BP_EnemyDrone9",
        things .. "SUB/03_03_SUB2:BP_EnemyDrone12",
        things .. "SUB/03_03_SUB10:BP_EnemyDrone13_2",
    },
}
local blinkTutorial = "/Game/Levels/Cyberspace/Furrashu_Tutorial/furasshu_tutorial"
local campaignRoots = {
    ["01_INDUSTRIAL"] = true,
    ["02_CYBERCITY"] = true,
    ["03_HIGHTECH"] = true,
    HEL_DLC = true,
}
local campaignMaps = {
    [tutorial] = true,
    ["/Game/Levels/Industrial/L_Industrial_Persistant"] = true,
    ["/Game/Levels/Cyberspace/Nami_Tutorial"] = true,
    ["/Game/Levels/Test_Levels/Ld_test/01_04_Cyberspace"] = true,
    ["/Game/Levels/Test_Levels/Ld_test/Cyberspace_Bramki"] = true,
    ["/Game/Levels/Test_Levels/Ld_test/Mindhacking_Tutorial"] = true,
    ["/Game/Maps/Force_Push_Tutorial"] = true,
    ["/Game/Maps/damian_vr4"] = true,
    ["/Game/Maps/ragis_lvl_vr10_6"] = true,
    ["/Game/Maps/ragis_lvl_vr5"] = true,
    ["/Game/Maps/ragis_lvl_vr9_2J"] = true,
}
local wasLoaded = 0x00080000 -- RF_WasLoaded
local maxKills, maxKeyLength = 256, 120
-- Native LateRestartEnemy schedules protection again after 0.05 game seconds.
local beaconReplayDelay = 0.10

local function valid(object) return object and object:IsValid() end

local function levelPackage(level)
    return level:GetFullName():match("^Level (/[A-Za-z0-9_/]+)%.[A-Za-z0-9_]+:PersistentLevel$")
end

local function currentStreams(world)
    local streams = {}
    local worldAddress = world:GetAddress()
    for _, stream in ipairs(FindAllOf("LevelStreaming") or {}) do
        local outer = valid(stream) and stream:GetOuter()
        if valid(outer) and outer:GetAddress() == worldAddress then
            local level = stream.LoadedLevel
            if valid(level) then streams[level:GetAddress()] = stream end
        end
    end
    return streams
end

local function enemyActors(world, gameplay, expanded)
    if not expanded then return FindAllOf("BP_EnemyShooterPistol_C") or {} end
    local class = gameplay.GetAllActorsOfClass and StaticFindObject("/Script/Ghostrunner.EnemyBaseCharacter")
    if not valid(class) then return FindAllOf("EnemyBaseCharacter") or {} end

    -- UE4SS wraps each actor in the output array. Keep only the actors for later samples.
    local actors = {}
    gameplay:GetAllActorsOfClass(world, class, actors)
    for index, entry in ipairs(actors) do
        actors[index] = entry:get()
    end
    return actors
end

local function scan(world, map, gameplay, excluded, killRun, previousLevels)
    local enemies, levels, resolved = {}, {}, {}
    local streams
    local expandedMap = killRun or campaignMaps[map]
        or campaignRoots[map:match("^/Game/Levels/([^/]+)/")]
    local bossClass = expandedMap and StaticFindObject("/Script/Ghostrunner.BossBaseCharacter")
    local expanded = valid(bossClass)
    for _, enemy in ipairs(enemyActors(world, gameplay, expanded)) do
        if valid(enemy) and enemy:HasAnyFlags(wasLoaded) then
            local level = enemy:GetOuter()
            if valid(level) then
                local address = level:GetAddress()
                if levels[address] == nil then
                    local package = levelPackage(level)
                    local stream, current
                    if package == map then
                        current = world.PersistentLevel
                    elseif package then
                        -- Reuse only verified streams while they still contain the same level.
                        local previous = previousLevels[address]
                        if previous and previous.package == package then
                            stream = previous.stream
                            local outer = valid(stream) and stream:GetOuter()
                            if valid(outer) and outer:GetAddress() == world:GetAddress() then
                                current = stream.LoadedLevel
                            end
                        end
                        if not valid(current) or current:GetAddress() ~= address then
                            stream = gameplay:GetStreamingLevel(world, FName(package))
                            current = valid(stream) and stream.LoadedLevel
                        end
                        if not valid(current) or current:GetAddress() ~= address then
                            -- Streaming can expose a loaded level under a different lookup name.
                            streams = streams or currentStreams(world)
                            stream = streams[address]
                            current = stream and stream.LoadedLevel
                        end
                    end
                    levels[address] = valid(current) and current:GetAddress() == address
                        and {package = package, stream = stream} or false
                    if levels[address] and stream then resolved[address] = levels[address] end
                end
                local loaded = levels[address]
                if loaded then
                    local package = loaded.package
                    local name = enemy:GetFName():ToString()
                    local key = package .. ":" .. name
                    -- The tutorial has a scripted pistol enemy outside its regular encounters.
                    if #key <= maxKeyLength and name:match("^[A-Za-z0-9_]+$") and not excluded[key]
                        and (map ~= tutorial or (package == designer and name ~= "BP_EnemyShooterPistol_2"))
                        and (not expanded or not enemy:IsA(bossClass)) then
                        local existing = enemies[key]
                        if existing and existing.actor:GetAddress() ~= enemy:GetAddress() then
                            -- A shared kill must resolve to a single actor for this run.
                            enemies[key], excluded[key] = nil, true
                        else
                            enemies[key] = {actor = enemy, level = loaded}
                        end
                    end
                end
            end
        end
    end
    return enemies, resolved
end

return function(profile, shared)
    local enemies, observed, excluded = {}, {}, {}
    local streamsByLevel = {}
    local history = {}
    local journal, hostKills
    local localKills, remoteKills, outgoingKills = {}, {}, {}
    local killedActors = {}
    local pendingBeacons = {}
    local activeWorld, activeMap, activeScope, nextScan, lastRemote, replayAfter
    local sampledWorld, sampledGameplay, beaconClass
    local sharing = false
    local replayNeeded = false
    local attempt, wasDead = 0, false
    local pages, firstPageAt = {}, nil

    local function buildWire()
        local keys = {}
        local source = activeScope and outgoingKills or localKills
        for key in pairs(source) do
            if not excluded[key] then keys[#keys + 1] = key end
        end
        table.sort(keys)
        pages, firstPageAt = {}, nil
        for index = 1, #keys, maxKills do
            pages[#pages + 1] = table.concat(keys, ",", index, math.min(index + maxKills - 1, #keys))
        end
    end

    local function connect(connected, sendHistory)
        sharing, outgoingKills, lastRemote = connected, {}, nil
        local saved = history[activeScope]
        if connected and sendHistory then
            for key in pairs(remoteKills) do outgoingKills[key] = true end
            for key in pairs(localKills) do outgoingKills[key] = true end
        elseif connected and saved then
            -- A simultaneous reload can interrupt the last outgoing page.
            -- Include the host snapshot even if both peers paired in the same frame.
            for key in pairs(saved.sharedKills) do outgoingKills[key] = true end
        end
        buildWire()
    end

    local function outgoing(now)
        if #pages <= 1 then return pages[1] or "-" end
        firstPageAt = firstPageAt or now
        return pages[math.floor(math.max(0, now - firstPageAt) / 0.25) % #pages + 1]
    end

    local function stillMatches(enemy, loaded, key)
        local level = enemy:GetOuter()
        local current = loaded.stream and (valid(loaded.stream) and loaded.stream.LoadedLevel)
        if not loaded.stream then current = sampledWorld.PersistentLevel end
        return valid(current) and valid(level) and current:GetAddress() == level:GetAddress()
            and levelPackage(level) == loaded.package and loaded.package .. ":" .. enemy:GetFName():ToString() == key
    end

    local function sample(world, map, now, dead, gameplay, scopeKey, killRun, restarted, reset)
        local worldAddress = map and world:GetAddress()
        if activeWorld ~= worldAddress or activeMap ~= map or activeScope ~= scopeKey or restarted then
            activeWorld, activeMap, activeScope, nextScan, lastRemote = worldAddress, map, scopeKey, nil, nil
            enemies, observed, excluded = {}, {}, {}
            -- Each player needs these enemies for traversal. Ignore early packets before sublevels load.
            local localOnly = routeEnemies[scopeKey]
            if localOnly then
                for _, key in ipairs(localOnly) do excluded[key] = true end
            end
            streamsByLevel = {}
            killedActors = {}
            -- A world reload replaces actor references, not the room's kill history.
            local currentJournal = shared and shared.hostKills
            -- A solo host can return to the menu without a peer reset packet.
            if reset or currentJournal ~= journal then
                history, journal = {}, currentJournal
            end
            hostKills = nil
            if scopeKey and map ~= blinkTutorial and not killRun then
                if journal then
                    journal[scopeKey] = journal[scopeKey] or {}
                    hostKills = journal[scopeKey]
                end
                if not history[scopeKey] then
                    local entry = {localKills = {}, remoteKills = {}, sharedKills = {}}
                    history[scopeKey] = entry
                    -- Seed this new lane once. Existing peers send their own live kills.
                    if hostKills then
                        for key in pairs(hostKills) do
                            entry.remoteKills[key], entry.sharedKills[key] = true, true
                        end
                    end
                end
            end
            local saved = map ~= blinkTutorial and history[scopeKey]
            localKills, remoteKills = saved and saved.localKills or {}, saved and saved.remoteKills or {}
            outgoingKills, sharing = {}, false
            pages, firstPageAt = {}, nil
            pendingBeacons, beaconClass = {}, nil
            replayAfter, replayNeeded = nil, false
            attempt, wasDead = attempt + 1, false
        end
        sampledWorld, sampledGameplay = world, gameplay
        -- This lesson resets unless Blink kills the required enemies together.
        if not activeWorld or map == blinkTutorial then return attempt, "-" end
        local respawn = wasDead and not dead
        if respawn then observed, nextScan = {}, nil end
        local alreadyDead = dead and wasDead
        wasDead = dead
        if alreadyDead then return attempt, pages[1] or "-" end

        if shared and (not shared.remote or shared.world ~= worldAddress or shared.scope ~= scopeKey
            or (restarted and shared.restartAt ~= now)) then
            shared.world, shared.scope, shared.remote = worldAddress, scopeKey, {}
            shared.restartAt = restarted and now or nil
            shared.scan = nil
        end
        local changed = false
        if not nextScan or now >= nextScan then
            nextScan = now + 0.5
            local started = profile and os.clock()
            -- A late join adopts the current scan deadline. A respawn needs fresh actors.
            local cached = shared and shared.scan
            if cached and cached.world == worldAddress and cached.scope == scopeKey
                and now >= cached.time and now < cached.time + 0.5 and (not respawn or cached.time == now) then
                nextScan = cached.time + 0.5
                enemies, streamsByLevel = cached.enemies, cached.levels
                for key in pairs(cached.excluded) do excluded[key] = true end
            else
                enemies, streamsByLevel = scan(world, map, gameplay, excluded, killRun, streamsByLevel)
                if shared then
                    shared.scan = {time=now, world=worldAddress, scope=scopeKey, enemies=enemies,
                        levels=streamsByLevel, excluded=excluded}
                end
                if profile then profile("scan", os.clock() - started) end
            end
            for key in pairs(observed) do
                if not enemies[key] then observed[key] = nil end
            end
            for key in pairs(pendingBeacons) do
                if not enemies[key] then pendingBeacons[key] = nil end
            end
            for key in pairs(excluded) do
                if hostKills then hostKills[key] = nil end
                if localKills[key] or remoteKills[key] then
                    localKills[key], remoteKills[key], outgoingKills[key] = nil, nil, nil
                    if history[activeScope] then history[activeScope].sharedKills[key] = nil end
                    changed = true
                end
            end
        end

        replayNeeded = false
        for key, entry in pairs(enemies) do
            local enemy = entry.actor
            if valid(enemy) then
                local alive = enemy.bIsAlive
                local address = enemy:GetAddress()
                -- Quick restart can revive placed enemies before the timer or death counter changes.
                if killRun and alive and killedActors[key] == address and stillMatches(enemy, entry.level, key) then
                    sample(world, map, now, dead, gameplay, scopeKey, killRun, true)
                    return attempt, "-", true
                end
                if shared and alive then shared.remote[key] = nil end
                if alive and (localKills[key] or remoteKills[key]) then
                    replayNeeded = true
                elseif pendingBeacons[key] then
                    pendingBeacons[key] = nil
                end
                -- An instance replacement must not look like a death.
                if alive == false and observed[key] == address and
                    not localKills[key] and not remoteKills[key]
                    and stillMatches(enemy, entry.level, key) then
                    if hostKills then hostKills[key] = true end
                    -- The sender already publishes to every matched seat. Never
                    -- turn a replay on another lane into a new local kill.
                    if shared and shared.remote[key] == address then
                        remoteKills[key] = true
                    else
                        localKills[key] = true
                        if sharing then
                            outgoingKills[key] = true
                            if history[activeScope] then history[activeScope].sharedKills[key] = true end
                        end
                        changed = true
                    end
                    if killRun then killedActors[key] = address end
                end
                observed[key] = alive and address or nil
            elseif pendingBeacons[key] then
                pendingBeacons[key] = nil
            end
        end
        if changed then buildWire() end
        return attempt, pages[1] or "-"
    end

    local function apply(pose, dead, killRun)
        if not activeWorld or activeMap == blinkTutorial then return end
        if pose and pose.kills ~= lastRemote then
            lastRemote = pose.kills
            if lastRemote ~= "-" then
                for key in lastRemote:gmatch("[^,]+") do
                    if not excluded[key] and not remoteKills[key] then
                        remoteKills[key] = true
                        if enemies[key] then replayNeeded = true end
                    end
                end
            end
        end
        if dead then
            pendingBeacons = {}
            return
        end

        if not replayNeeded then return end

        -- Replay one native kill per combat update. Resume after the last attempt
        -- so a target that cannot be killed yet does not hold up the others.
        local key = replayAfter and enemies[replayAfter] and next(enemies, replayAfter) or next(enemies)
        local first = key
        local gameTime
        while key do
            local entry = enemies[key]
            local enemy = entry.actor
            if (localKills[key] or remoteKills[key]) and valid(enemy) and enemy.bIsAlive
                and stillMatches(enemy, entry.level, key) then
                if beaconClass == nil then
                    beaconClass = StaticFindObject("/Script/Ghostrunner.EnemyShieldBeaconCharacter") or false
                end
                if valid(beaconClass) and enemy:IsA(beaconClass) then
                    gameTime = gameTime or sampledGameplay:GetTimeSeconds(sampledWorld)
                    local address = enemy:GetAddress()
                    local pending = pendingBeacons[key]
                    if not pending or pending.address ~= address or gameTime < pending.since then
                        pending = {address = address, since = gameTime}
                        pendingBeacons[key] = pending
                    end
                    if gameTime - pending.since < beaconReplayDelay then goto nextEnemy end
                end
                -- PlayerSword is the normal death type. The attacker is optional.
                replayAfter, pendingBeacons[key] = key, nil
                enemy:KillEnemy(0, nil)
                if not enemy.bIsAlive then
                    if shared then shared.remote[key] = enemy:GetAddress() end
                    if hostKills then hostKills[key] = true end
                    if killRun then killedActors[key] = enemy:GetAddress() end
                    print("[GhostrunnerCoop] Shared enemy kill " .. key .. "\n")
                end
                return
            end
            pendingBeacons[key] = nil
            ::nextEnemy::
            key = next(enemies, key) or next(enemies)
            if key == first then break end
        end
        -- Only a delayed beacon can still need work after a full pass.
        replayNeeded = next(pendingBeacons) ~= nil
    end

    -- The first connection can land between two solo samples. Close that gap
    -- before releasing the old lane's observed actors. Travel clears sampledWorld.
    local function finishWaiting()
        if hostKills and valid(sampledWorld) then
            local now = sampledGameplay:GetRealTimeSeconds(sampledWorld)
            sample(sampledWorld, activeMap, now, wasDead, sampledGameplay, activeScope, false)
        end
    end

    return {sample = sample, apply = apply, connect = connect, outgoing = outgoing, finishWaiting = finishWaiting}
end
