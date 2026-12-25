-- Ghostrunner Multiplayer
-- Adapt the Trial3 mock to the Steam entry point and the two one-way mailboxes.
function startClient(client, env, role, controller, gameplay, advanceTime)
    local guest = role:match("peer$") ~= nil
    local token = string.rep(guest and "b" or "a", 16)
    local name = guest and "e58aa0e585a5e696b9" or "e688bfe4b8bb"
    local previousGetenv = env.os.getenv
    env.os.getenv = function(key)
        if key == "GHOSTRUNNER_COOP_TRIAL" then return previousGetenv(key) end
    end
    local log = "session/gameplay.log"
    local open = env.io.open
    env.io.open = function(path, mode)
        assert(path ~= "session/local.txt" and path ~= "session/remote.txt", "Legacy file IPC: " .. path)
        if path ~= log then return open(path, mode) end
        assert(mode == "ab")
        local handle = open(path, mode)
        function handle:write(...)
            client.log = client.log .. table.concat({...})
            return self
        end
        return handle
    end
    client.log = ""
    local tick
    env.EngineTickAvailable = role:match("^wire_") ~= nil or role:match("^lobby_") ~= nil
    env.LoopInGameThreadAfterFrames = function(frames, fn)
        assert(env.EngineTickAvailable and frames == 1 and not tick)
        tick = fn
    end
    env.LoopInGameThreadWithDelay = function(delay, fn)
        assert(not env.EngineTickAvailable and delay == 8 and not tick)
        tick = fn
    end
    env.RegisterKeyBind = function(key, fn)
        assert(key == env.Key.V)
        client.ping = fn
    end
    gameplay.IsGamePaused = function() return false end
    client.player = controller.Pawn
    client.player.CapsuleComponent = {
        IsValid = function() return true end,
        GetScaledCapsuleHalfHeight = function() return 88 end,
    }
    local inbound, outbound
    local seq = 0
    local transport = {}
    if role:match("^lobby_") then
        client.notices, client.scans, client.published = {}, 0, 0
        local find, loadModule = env.FindAllOf, env.dofile
        env.FindAllOf = function(class)
            if class == "EnemyBaseCharacter" then client.scans = client.scans + 1 end
            return find(class)
        end
        env.dofile = function(path)
            if path:match("teammate_native%.lua$") then
                return function(directory)
                    return {
                        update = function() client.badge = directory end,
                        clear = function() client.badge = nil end,
                    }
                end
            end
            return loadModule(path)
        end
        env.FName = function(name) return name end
        function gameplay:GetStreamingLevel(_, package)
            return client.streams and client.streams[package]
        end
        local gameMode = gameplay:GetGameMode()
        local normalClass = gameMode:GetClass()
        local function modeClass(name)
            local class = {IsValid = function() return true end}
            function class:GetFName() return {ToString = function() return name end} end
            return class
        end
        local raceClass = modeClass("BP_KillRunGameMode_C")
        local hardClass = modeClass("BP_HardGameMode_C")
        function gameMode:GetClass()
            if client.race then return raceClass end
            return client.expert and hardClass or normalClass
        end
        function gameMode:GetIsActive() return true end
        -- PostLoadMap advances even when the allocator reuses the same World address.
        transport.generation = 0
        local enter = client.enter
        function client:load(package, row, expert)
            transport.generation = transport.generation + 1
            self:setPlaying(true)
            enter(self, package, row, expert)
        end
        function client:menu()
            transport.generation = transport.generation + 1
            self:setPlaying(false)
        end
        client.locations = {}
        function transport.command(text)
            assert(text == "matched" and client.room.connected and not client.room.matched)
            client.room.matched = true
            return true
        end
        function transport.location(mode, number)
            table.insert(client.locations, mode .. "/" .. number)
        end
        function transport.notice(text) table.insert(client.notices, text) end
        function client:changeRoom(seat, mode, level, share)
            inbound, outbound = nil, nil
            self.room = {connected = seat ~= nil, seat = seat, mode = mode, level = level, share = share}
            transport.session = self.room
            if seat then name = seat == "join" and "e58aa0e585a5e696b9" or "e688bfe4b8bb" end
        end
        client:changeRoom()
    end
    function transport.publish(line)
        if transport.session then
            assert(transport.session.connected, "published while disconnected")
            client.published = client.published + 1
        end
        local kind, id = line:match("^([PX]) (%d+)")
        assert(kind and tonumber(id) == seq + 1 and #line <= 32768 and line:match("^[^\r\n]+\n$"), line)
        if kind == "P" then
            assert(line:find("/GhostrunnerCoop/Scoped/" .. token .. "_", 1, true), line)
            assert(line:match(" " .. name .. " %S+\n$"), line)
        end
        outbound = line
        seq = seq + 1
        return true
    end
    function transport.receive()
        local line = inbound
        inbound = nil
        return line
    end
    assert(loadfile(scriptRoot .. "main.lua", "t", env))("session", scriptRoot, token, name, transport)
    assert(tick and client.ping and client.log:match("gameplay ready"), client.log)
    function client:advance(remotePacket, dt)
        inbound = remotePacket
        advanceTime(dt or 0.06)
        tick()
        return outbound
    end
end