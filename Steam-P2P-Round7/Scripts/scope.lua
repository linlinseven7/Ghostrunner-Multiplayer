local prefix = "/GhostrunnerCoop/Scoped/"
local simultaneousMs = 200
-- Native Kill Run rows 2 and 4 load world packages 04 and 02, respectively.
local routeNumber = {1, 4, 3, 2, 5}
-- Sequence rows distinguish chapters that share a world and identify their tutorial/return segments.
local chapter = {
    tutorial = 1, tutorial_bis = 2, ["00_02_vr1"] = 2,
    ["01_01"] = 3, ["01_01_vr1"] = 3, ["01_01_vr2"] = 3, ["01_01_bis"] = 3,
    ["01_02"] = 4, ["01_03"] = 5, ["01_03_vr1"] = 5, ["01_03_bis"] = 5,
    ["01_04"] = 6, ["01_04_vr1"] = 6, ["01_04_vr2"] = 6,
    ["01_05"] = 7, ["01_05_boss"] = 8, ["02_01"] = 9,
    ["02_02"] = 10, ["02_02_vr1"] = 10, ["02_03"] = 11,
    ["02_03_boss"] = 12, ["02_03_vr1"] = 12, ["02_03_bis"] = 12,
    ["03_01"] = 13, ["03_02"] = 14, ["03_02_vr1"] = 14, ["03_02_vr2"] = 14,
    ["03_02_bis"] = 14, ["03_03"] = 15, ["03_04"] = 16, ["03_04_boss"] = 17, ["03_04_bis"] = 17,
}
local modeNames = {classic = "经典", expert = "专家", killrun = "跑杀", any = "任意"}

local function targetHint(mode, number)
    if number == 0 then
        if mode == "any" then return "请与队友选择相同模式和关卡" end
        return "请选择" .. modeNames[mode] .. "模式，与队友进入同一" .. (mode == "killrun" and "路线" or "关卡")
    end
    return string.format("请选择%s模式 · 第 %d %s", modeNames[mode], number, mode == "killrun" and "路线" or "关")
end

local function valid(object)
    return object and object.IsValid and object:IsValid()
end

local function token(value)
    return value and value:match("^[A-Za-z0-9_]+$") and #value <= 96
end

local function decode(value)
    if value:sub(1, #prefix) ~= prefix then return end
    local visit, peer, age, level = value:sub(#prefix + 1):match(
        "^([A-Za-z0-9_]+)/([A-Za-z0-9_]+)/progress/(%d+)(/[A-Za-z0-9_/]+)$")
    if token(visit) and token(peer) and #age <= 9 and (age == "0" or age:match("^[1-9]%d*$")) then
        return visit, peer, tonumber(age), level
    end
end

-- Only local sequence rows may become load targets. A BIS row after a VR
-- section returns to the same world as the chapter entrance, at a different step.
local segmented, segmentRows, returnRows = {}, {}, {}
for row, number in pairs(chapter) do
    if row:match("_vr%d$") or row:match("^%d%d_%d%d_bis$") then
        segmented[number], segmentRows[row] = true, row
    end
    local entry = row:match("^(%d%d_%d%d)_bis$")
    if entry then
        -- The boss and the previous chapter can share a world, e.g. 02_03.
        if chapter[entry] ~= number then entry = entry .. "_boss" end
        if chapter[entry] == number then returnRows[entry], returnRows[row] = row, entry end
    end
end

local function classicSegment(number, row, packet)
    if not segmented[number] then return end
    if packet then
        local wire = packet:match("^P %d+ (%S+) ")
        if not wire then return nil, true end
        local _, _, _, level = decode(wire)
        row = level and level:match("^/[%w_]+_classic/([%w_]+)/")
    end
    -- Missing or mismatched data cannot confirm that we're at the chapter entrance.
    if chapter[row] ~= number then return nil, true end
    return segmentRows[row]
end

local function newScope(runID, session, transport)
    local gameMode
    local mode, instance, sequence, worldAddress, nextSearch
    local level, visit, enteredAt, alternateLevel
    local candidate, ageMs
    local wasDead, timerActive, deathsCount
    local generation = 0
    local previousMode, previousNumber, previousLoad
    local campaign, lastPairedRound, killRound
    local startNumber = session and session.level
    if session then session.hint = targetHint(session.mode, startNumber) end

    local function accepts(actualMode, number, frame)
        if session.level == 0 then startNumber = 0 end
        local allowed = (session.mode == "any" or session.mode == actualMode)
            and (startNumber == 0 or startNumber == number)
        if not transport.loading and (previousMode ~= actualMode or previousNumber ~= number) then
            previousMode, previousNumber = actualMode, number
            if frame and frame.reported then return allowed end
            if frame then frame.reported = true end
            if transport.member then transport.member(actualMode, number) end
            if session.seat == "host" and transport.location then
                transport.location(actualMode, number)
            end
            if not allowed and transport.notice then
                local prefix = session.connected and "关卡不匹配，" or "关卡不匹配，已暂停加入。"
                transport.notice(prefix .. session.hint)
            end
        end
        return allowed
    end

    -- Visits follow world loads. The shared kill journal spans visits and
    -- chapters until the host confirms everyone has returned to the menu.
    local function renew(restarted)
        generation = generation + 1
        local round = campaign and "_r" .. campaign.id or ""
        visit = runID .. round .. "_" .. generation .. (restarted and "_retry" or "")
        candidate, ageMs = nil, nil
    end

    local function update(world, map, gameplay, now, dead, frame)
        if session then
            if transport.loading then return end
            -- Each map load closes the lobby, even if the next segment shares the chapter or world address.
            if previousLoad ~= transport.generation then
                previousLoad = transport.generation
                previousMode, previousNumber, worldAddress = nil, nil, nil
            end
        end
        local address = map and (frame and frame.address or world:GetAddress())
        local newWorld = worldAddress ~= address
        if newWorld then
            gameMode = nil
            mode, instance, worldAddress, nextSearch = nil, nil, address, nil
        end
        if not address then previousMode, previousNumber = nil, nil end
        local current, active, killRun, actualMode, number, row, deviceScope
        local sampled = frame and frame.chapter
        if sampled then
            current, active, killRun = sampled.current, sampled.active, sampled.killRun
            actualMode, number, row = sampled.mode, sampled.number, sampled.row
            gameMode, instance, sequence, mode = sampled.gameMode, sampled.instance, sampled.sequence, sampled.class
            nextSearch = sampled.nextSearch
        elseif address then
            if not mode or not valid(gameMode) then
                mode = nil
                gameMode = gameplay:GetGameMode(world)
                local class = valid(gameMode) and gameMode:GetClass()
                local name = valid(class) and class:GetFName():ToString()
                if token(name) then mode = name:lower() end
            end
            killRun = mode == "bp_killrungamemode_c"
            if killRun then
                local routeMap = map:lower()
                local route = routeMap:match("^/game/levels/killrun/killrun_(0[1-5])/killrun_%1_world$")
                if route then
                    current = "/" .. mode .. "/route_" .. route .. routeMap
                    active = gameMode:GetIsActive()
                    actualMode, number = "killrun", routeNumber[tonumber(route)]
                end
            elseif mode then
                if not valid(instance) then
                    instance = gameplay:GetGameInstance(world)
                    -- This manager belongs to the game instance and usually survives
                    -- map travel. Validate its owner before reusing it in a new world.
                    local owner = valid(sequence) and sequence:GetOuter()
                    if not valid(instance) or not valid(owner) or owner:GetAddress() ~= instance:GetAddress() then
                        sequence = nil
                    end
                end
                if valid(instance) and not valid(sequence) and (not nextSearch or now >= nextSearch) then
                    nextSearch = now + 0.25
                    for _, manager in ipairs(FindAllOf("LevelSequenceManager") or {}) do
                        local outer = valid(manager) and manager:GetOuter()
                        if valid(outer) and outer:GetAddress() == instance:GetAddress() then
                            sequence, nextSearch = manager, nil
                            break
                        end
                    end
                end
                row = valid(sequence) and sequence:GetCurrentLevel():ToString()
                row = token(row) and row:lower()
                if valid(instance) and row and row ~= "none" and row ~= "mainmenu" then
                    local hardMode = instance:GetIsHardMode()
                    if type(hardMode) == "boolean" then
                        local difficulty = hardMode and "expert" or "classic"
                        current = "/" .. mode .. "_" .. difficulty .. "/" .. row .. map
                        -- Build 6504569 uses the normal class in expert levels. Keep that
                        -- local device layout but share the expert visit and kill history.
                        if hardMode and mode == "bp_ghostrunnergamemode_c" then
                            deviceScope = current
                            current = "/bp_hardgamemode_c_expert/" .. row .. map
                        end
                        if chapter[row] then actualMode, number = difficulty, chapter[row]
                        else actualMode, number = "any", 0 end
                    end
                end
            end
            if frame then
                frame.chapter = {current=current, deviceScope=deviceScope or current, active=active,
                    killRun=killRun, mode=actualMode, number=number,
                    row=row, gameMode=gameMode, instance=instance, sequence=sequence, class=mode, nextSearch=nextSearch}
            end
        end
        if session and current and not accepts(actualMode, number, frame) then current = nil end
        local deaths = killRun and current and gameMode.DeathsCount
        local restarted = not newWorld and current and level == current and killRun and
            ((not dead and (wasDead or (deathsCount and deaths and deaths ~= deathsCount)))
                or (timerActive == true and active == false))
        local reset = session and session.connected and current and not killRun and killRound ~= session.killRound
        if newWorld or level ~= current or restarted or reset then
            if session and session.connected and current then
                if killRun then
                    campaign = nil
                else
                    if not campaign or reset then
                        killRound = session.killRound
                        campaign = {id = tostring(generation + 1), blocked = reset and lastPairedRound or nil}
                    end
                    restarted = newWorld or reset
                end
            end
            level, enteredAt = current, now
            alternateLevel = nil
            if current and session and actualMode == "classic" and returnRows[row] then
                alternateLevel = "/" .. mode .. "_classic/" .. returnRows[row] .. map
            end
            renew(killRun and restarted)
        end
        if newWorld or not dead then deathsCount = deaths end
        wasDead, timerActive = dead, active
        return level, killRun, restarted, reset
    end

    local function match(pose, now)
        local peer, acknowledged, otherAge, otherLevel
        if pose and level then peer, acknowledged, otherAge, otherLevel = decode(pose.map) end
        -- Share avatars in the same physical world, keeping each native row
        -- on the wire for follow actions and isolating kills and mechanisms.
        local acrossReturn = otherLevel and otherLevel == alternateLevel and session.connected
        if acrossReturn then otherLevel = level end
        if not otherLevel or otherLevel ~= level then
            candidate, ageMs = nil, nil
            return "0", nil, nil, otherLevel
        end
        if candidate ~= peer then
            -- Freeze the residence time on first contact so both peers use the same two values.
            candidate = peer
            ageMs = math.max(1, math.min(999999999, math.floor((now - enteredAt) * 1000)))
        end
        local target, blocked = acknowledged:match("^(.*)_b(%d+)$")
        if (target or acknowledged) ~= visit or otherAge == 0 then
            return peer, nil, nil, otherLevel
        end
        local reply, combatPeer = peer, peer
        if campaign then
            local round = peer:match("_r(%d+)_%d+$")
            if not round then return peer, nil, nil, otherLevel end
            -- After a party reset, reject the previous peer until it also resets.
            -- An in-flight reply cannot pin us to a teammate who already retried.
            reply = peer .. "_b" .. (campaign.blocked or "0")
            if not blocked then return reply, nil, nil, otherLevel end
            if campaign.blocked == round or blocked == campaign.id then
                combatPeer = nil
            elseif not acrossReturn then
                lastPairedRound = round
            end
        end
        if acrossReturn then combatPeer = nil end
        if session and startNumber ~= 0 then
            transport.command("matched")
            startNumber, session.level = 0, 0
            session.hint = targetHint(session.mode, startNumber)
        end
        local retry = visit:match("_retry$") or peer:match("_retry$")
        return reply, peer, not retry and ageMs - otherAge > simultaneousMs, otherLevel, combatPeer
    end

    local function encode(peer)
        if not level then return end
        return prefix .. visit .. "/" .. peer .. "/progress/" .. (ageMs or 0) .. level
    end

    return {update = update, match = match, encode = encode, renew = renew, visit = function() return visit end}
end

return newScope, classicSegment
