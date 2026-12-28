local token, folder, textureFolder = ...
textureFolder = textureFolder or folder
local poll, problem = package.loadlib(folder .. "SteamCheck.dll", "SteamCheckTick")
assert(poll, problem)
local seatOrder = {"host", "join", "3", "4"}
local state = {rooms={}, matches={}, index=1, filter="any", view="list", visible=false}
local authorityWait = {
    offline="Steam 已断线，正在等待重连",
    grace="正在确认房主，房间管理已暂停",
    rejoining="正在重新加入房间",
    uncertain="连接中断，正在确认房主",
}
local function waitingOwner() return authorityWait[state.authority] ~= nil end

local function openTransport(hud)
    local dll = folder .. "SteamCheck.dll"
    local offer = assert(package.loadlib(dll, "SteamOffer"))
    local take = assert(package.loadlib(dll, "SteamTake"))
    local name = [[\\.\pipe\GRC6-]] .. token
    local tx = assert(io.open(name .. "-tx", "r+b"))
    local rx = assert(io.open(name .. "-rx", "r+b"))
    assert(tx:setvbuf("no"))
    assert(rx:setvbuf("no"))

    local function publish(line)
        assert(#line <= 32768 and line:sub(-1) == "\n", "Invalid local Steam snapshot")
        assert(tx:write(line))
        return assert(offer(true), "Steam snapshot transfer failed")
    end

    local takeEvent = assert(package.loadlib(dll, "SteamRoomEvent"))
    local netStats = assert(package.loadlib(dll, "SteamNetStats"))
    local routes = assert(package.loadlib(dll, "SteamRoutes"))
    local function readLine(read)
        if not read(true) then return nil end
        local size = string.unpack("<I4", assert(rx:read(4)))
        assert(size > 0 and size <= 32768, "Invalid remote Steam snapshot size")
        local line = assert(rx:read(size))
        assert(#line == size and line:sub(-1) == "\n", "Incomplete Steam snapshot")
        return line
    end

    local function receive() return readLine(take) end
    local function readRecord(read)
        local line = readLine(read)
        if line then return line:sub(1,-2) end
    end

    local send = assert(package.loadlib(dll, "SteamCommand"))
    local changes = assert(package.loadlib(dll, "SteamChanges"))
    local clipCopy = assert(package.loadlib(dll, "SteamClipCopy"))
    local clipPaste = assert(package.loadlib(dll, "SteamClipPaste"))
    local function command(text)
        if #text > 1024 or text:find("[%z\r\n]") then return false end
        assert(tx:write(text, "\n"))
        return send(true) == true
    end
    local function copy(text)
        if not text or text == "" or #text > 256 or text:find("[%z\r\n]") then return false end
        assert(tx:write(text, "\n"))
        return clipCopy(true) == true
    end
    local function paste()
        if not clipPaste(true) then return "" end
        local size = string.unpack("<I4", assert(rx:read(4)))
        assert(size > 0 and size <= 1024, "Invalid clipboard size")
        return assert(rx:read(size))
    end
    local notice = hud.notice
    local link, lastSession
    local lastStats, lastStatsAt, livePings = nil, -1, {}
    local function readNetStats()
        local now = os.clock()
        if link.session ~= lastSession or now < lastStatsAt or now - lastStatsAt >= 0.45 then
            lastStats, lastStatsAt, lastSession, livePings = readLine(netStats), now, link.session, {}
            for s, p in (lastStats or ""):gmatch("([1-4]) (%-?%d+) %-?%d+ [01]\n") do
                local member = link.seats[seatOrder[tonumber(s)]]
                local n = tonumber(p)
                if member and n and n >= 0 then livePings[member.identity] = n end
            end
        end
        return lastStats
    end
    local function seatPing(seat)
        local member = link.seats[seat]
        if not link.session.connected or not member or seat == link.session.seat then return nil end
        readNetStats()
        return livePings[member.identity]
    end
    link = {driveFrame=true, publish=publish, receive=receive, changes=changes,
                  members={}, seats={}, roomEvent=function() return readRecord(takeEvent) end,
                  routes=function() return readRecord(routes) end,
                  networkStats=readNetStats, seatPing=seatPing,
                  imeBusy=assert(package.loadlib(dll, "SteamChatImeBusy")),
                  chatForeground=assert(package.loadlib(dll, "SteamChatForeground")),
                  chatKeyDown=assert(package.loadlib(dll, "SteamChatKeyDown")),
                  flush=assert(package.loadlib(dll, "SteamFlush")),
                  copy=copy, paste=paste, hud=hud, notice=notice, session={connected=false}, generation=0}
    -- Scope unlocks the starting level at first match. If Steam is down,
    -- publish that unlock once the same session has a confirmed owner again.
    function link.command(text)
        if text ~= "matched" then return command(text) end
        local room = link.session
        if not room.connected then return false end
        if not waitingOwner() and command(text) then
            room.retryMatch = nil
            return true
        end
        room.retryMatch = os.clock()+0.25
        return false
    end
    local memberRetry
    function link.member(mode, level)
        local update = "member|" .. mode .. "|" .. level
        if command(update) then memberRetry = nil
        else memberRetry = {message=update, session=link.session, at=os.clock()+0.5} end
    end
    local pending, retryAt, retryRoom
    function link.report(location)
        if link.session.seat ~= "host" or (not waitingOwner() and command(location)) then
            pending, retryRoom = nil, nil
            return
        end
        if not waitingOwner() and not link.session.connected and retryRoom ~= link.session then
            notice("房间状态更新失败，正在重试")
        end
        pending, retryAt, retryRoom = location, os.clock()+1, link.session
    end
    function link.retry()
        local room = link.session
        if room.retryMatch and not waitingOwner() and os.clock() >= room.retryMatch then
            link.command("matched")
        end
        if memberRetry and memberRetry.session ~= link.session then memberRetry = nil end
        if memberRetry and os.clock() >= memberRetry.at then
            if command(memberRetry.message) then memberRetry = nil
            else memberRetry.at = os.clock()+0.5 end
        end
        if not pending then return end
        if link.session ~= retryRoom then
            pending, retryRoom = nil, nil
        elseif not waitingOwner() and os.clock() >= retryAt then link.report(pending) end
    end
    function link.location(mode, level)
        link.report("map|" .. mode .. "|" .. level)
    end
    return link
end


local transport, chat, pauseMenu, diagnostics
local departingProgress
local chapterProgress = dofile(folder .. "Scripts/vr_progress.lua")
local bridge = dofile(folder .. "Scripts/vr_bricks.lua")
local settings, changeSetting, profile = dofile(folder.."Scripts/preferences.lua")(folder.."../..")
local form = {mode="classic", level=0, capacity=4, access="public", teleport=false}
local creationForm = form
-- Positions count across the two-column grid. Keep optional tags in wire order.
local roomRules = {
    {key="share",      label="共享击杀",     short="共享击杀", classic=1, expert=1, killrun=1},
    {key="late",       label="中途加入",     short="中途加入", classic=2, expert=2, killrun=2},
    {key="consoles",   label="控制台同步",   short="控制台",   classic=3, expert=3},
    {key="pickups",    label="虚拟捡球共享", short="虚拟捡球", classic=4},
    {key="collisions", label="虚拟碰撞同步", short="虚拟碰撞", classic=5,                      tag="collision"},
    {key="panels",     label="同步电路面板", short="电路面板", classic=6, expert=4, killrun=5, tag="panel"},
    {key="countdown",  label="同步触发倒计时", short="同步计时",                                killrun=3, tag="countdown"},
    {key="timeballs",  label="共享时间球",   short="时间球",                                    killrun=4, tag="timeball"},
}
for _, rule in ipairs(roomRules) do form[rule.key] = true end
local modes = {any="任意模式", classic="经典", expert="专家", killrun="跑杀"}
local access = {public="公开", friends="仅好友", private="私人"}
local nextMode = {any="classic", classic="expert", expert="killrun", killrun="any"}
local nextCreateMode = {classic="expert", expert="killrun", killrun="classic", any="classic"}
local nextAccess = {public="friends", friends="private", private="public"}
local chapters = {
    [1]="觉醒", [2]="真相一角", [3]="攀登", [4]="万「杰」不復，「克」不容缓",
    [5]="吸入", [6]="阿弥陀之路", [7]="助跑", [8]="守门人", [9]="达摩城",
    [10]="回声", [11]="绝对竞速", [12]="以己之形", [13]="禁区", [14]="地狱之治",
    [15]="毋信之物", [16]="顶峰", [17]="终极怪物",
}
local stages = {
    waiting_for_steam="正在连接 Steam", creating_lobby="正在创建房间", hosting="等待队友加入",
    recovering="正在恢复房间", verifying="正在验证连接",
    searching="正在搜索公开房间", select_room="选择房间后加入", no_rooms="暂无可加入的公开房间",
    search_failed="房间搜索失败，请刷新重试",
    fetching_invitation="正在读取 Steam 邀请", joining_lobby="正在加入房间", checking_members="正在核对房主身份",
    connecting="正在连接队友", checking_password="正在核对房间密码", testing="正在验证双向通信",
    playing="已连接", steam_login_timeout="Steam 登录超时", steam_request_timeout="Steam 请求超时",
    gameplay_setup_failed="玩法模块初始化失败", complete="本机搜索通过", own_room_not_returned="本机未搜到测试房间",
}
local management = {
    edited="房间设置已更新", queued="权限已更新，同步规则将在全员回主菜单后生效",
    kicked="已移出队友", stale_member="队友已变更，请重新选择", capacity="人数上限不能低于当前人数",
    not_menu="请等待全员回到主菜单后再修改模式或起始关卡", publish_failed="Steam 更新失败，请稍后重试",
    invalid="请检查房间设置", busy="房间正在更新，请稍后重试",
}
local reasons = {
    kicked="你已被房主移出房间",
    bad_password="密码错误，请重新选择房间并输入密码", password_required="请输入有效的房间密码",
    full="房间已满，请等待空位或选择其他房间",
    unavailable="房间已满或已关闭，请重新选择", stale="房间列表已变化，请重新选择",
    owner_changed="房主或房间设置已变化，请重新选择", code_missing="未找到该公开房间，请核对房间码",
    overlay_disabled="请在 Steam 中启用游戏内界面后再邀请", invitation_expired="邀请已失效，请房主重新邀请",
    peer_left="队友已离开房间", connection_ended="与队友的连接已断开", connection_timeout="队友连接超时",
    lobby_members_changed="房间成员已变化，请重新选择", lobby_create_failed="Steam 创建房间失败",
    recovery_timeout="Steam 未能及时确认房主，请刷新列表或重新建房", listen_failed="无法接收联机请求，请重新建房",
    connect_failed="连接房主失败", publish_failed="发布房间失败", room_closed="房主已关闭加入",
}
local function authorityMessage()
    if waitingOwner() then return authorityWait[state.authority] end
    if not state.authorityUntil then return end
    if state.authority == "migrated" then
        return state.seat == "host" and "房主已移交，你已接任房主" or "房主已移交，你现在是队员"
    end
    return "房间连接已恢复"
end
local panel, menu, entry, requestOpen
local pendingFollow
local inMenu, dirty, nextFind, offset = true, true, 0, 0
local needRead = false
local pageSize = 5
local nextRefresh = 0

local function roomInfo(record)
    -- Earlier logs end with the active flag (0/1) and use the session limit.
    local fields, limit = record:match("^(.*)|([2-4])$")
    local capacity = tonumber(limit) or state.capacity
    record = fields or record
    local code, name, count, title, mode, level, locked, ping, kind, tag, share, late, consoles, pickups, active = record:match(
        "^(GR%-%x%x%x%x%x%x)|([^|]+)|(%d+)|([^|]+)|(%a+)|(%d+)|([01])|(%-?%d+)|(%a+)|([%a|]*)([01])|([01])|([01])|([01])|([01])$")
    assert(code and modes[mode] and access[kind] and capacity and tonumber(count) <= capacity, "Invalid Steam lobby entry")
    local room = {code=code, name=name, count=tonumber(count), capacity=capacity, title=title, mode=mode, level=tonumber(level),
        locked=locked=="1", ping=tonumber(ping), access=kind, share=share=="1", late=late=="1",
        consoles=consoles=="1", pickups=pickups=="1", active=active=="1"}
    -- The current map can differ from the creation mode. Room tags survive travel.
    for _, rule in ipairs(roomRules) do
        if rule.tag then
            local prefix = rule.tag .. "|"
            room[rule.key] = tag:sub(1,#prefix) == prefix
            if room[rule.key] then tag = tag:sub(#prefix+1) end
        end
    end
    room.teleport = tag == "teleport|"
    assert(tag == "" or room.teleport, "Invalid Steam lobby rules")
    return room
end

local function filterRooms()
    local previous = state.matches[state.index]
    state.matches, state.index = {}, 1
    for _, room in ipairs(state.rooms) do
        if state.filter == "any" or room.mode == state.filter or room.mode == "any" then
            table.insert(state.matches, room)
            if previous and previous.id == room.id then state.index = #state.matches end
        end
    end
end

-- A room survives both map loads and reconnects. Keep only pickup bits here,
-- never a reference to an actor from the previous world.
local function resetPickups(room)
    if room.pickups then
        transport.pickupHistory = {}
        room.pickupHistory = transport.pickupHistory
    end
end

local function resetRoom()
    transport.hud.clearRoom()
    chat.event("clear|all")
    pendingFollow = nil
    state.preference, state.pending, state.previousPage = nil, nil, nil
    state.authority, state.authorityUntil, state.retained = nil, nil, nil
    form = creationForm
    state.current, state.seat, state.result = nil, nil, nil
    state.view, state.filter, state.query, state.challenge = "list", "any", nil, nil
    state.rooms, state.incoming, state.browse_status, state.copiedUntil = {}, nil, nil, nil
    filterRooms()
    transport.session = {connected=false}
    transport.hostKills = nil
    transport.pickupHistory, transport.partyRound, transport.progress = nil, nil, nil
end

local function peerName()
    return state.seat == "host" and "加入方" or "房主"
end

local function connectedToRoom()
    return state.status == "playing" and state.result == "CONNECTED"
end

local function verifying()
    return state.status == "verifying" or state.result == "RECOVERING"
        or (state.status == "playing" and not connectedToRoom())
end

local function consume(records)
    local notice, authorityChanged, event
    local function peerEvent(kind, action)
        local member = transport.members.peer
        -- Connection status may arrive before the per-seat roster.
        local summary = peerName() .. action
        event = {kind=kind, action=action, provisional=not member, summary=summary,
            seat=member and member.seat, identity=member and member.identity,
            name=member and member.name or peerName()}
        return summary
    end
    local recovering = waitingOwner()
    local function authority(value)
        if value == state.authority or (value == "restored" and not waitingOwner()) then return end
        state.authority, state.authorityUntil, authorityChanged = value, nil, true
        if value == "migrated" then
            transport.session.retryMatch, transport.session.heldReset = nil, nil
        end
        if waitingOwner() then
            if value ~= "uncertain" then recovering = true end
            if state.view == "edit" or state.view == "kick" or state.view == "routes" or state.view == "follow" then
                state.view, state.challenge, state.error, form = "room", nil, nil, creationForm
            end
        elseif recovering or value == "migrated" then
            state.authorityUntil = os.clock()+5
        end
    end
    for key, value in records:gmatch("([%w_]+)=([^\r\n]*)\r?\n") do
        if key == "capacity" then state.capacity = assert(tonumber(value))
        elseif key == "motion" then state.motion = value == "1"
        elseif key == "role" then
            state.role = value
            if value == "host" then state.view = "create" end
        elseif key == "search_scope" and value == "public" then state.query = nil
        elseif key == "browse_status" and state.current then
            state.browse_status = value
            if value == "search_failed" then
                state.rooms, state.incoming = {}, nil
                filterRooms()
                state.error = stages.search_failed
            end
        elseif key == "list_begin" then state.incoming = {}
        elseif key == "candidate" then
            local id, record = value:match("^(%d+)|(.+)$")
            local room = roomInfo(record)
            room.id = id -- Keep the Steam lobby ID as an exact decimal string.
            table.insert(state.incoming, room)
        elseif key == "list_end" then
            assert(#state.incoming == tonumber(value), "Incomplete Steam room list")
            state.rooms, state.incoming = state.incoming, nil
            if #state.rooms > 0 and state.error == reasons.code_missing then state.error = nil end
            filterRooms()
            nextRefresh = os.clock() + 7
        elseif key == "selection" then
            if value == "invited" then
                state.filter, state.query = "any", "邀请"
                if not state.visible then requestOpen = requestOpen or "invite" end
                if state.error ~= reasons.bad_password then state.error = nil end
            else state.error = reasons[value] or ("房间操作失败 · " .. value) end
            if value ~= "overlay_disabled" then state.view, state.challenge = "list", nil end
        elseif key == "pending" then
            state.pending = nil
            if value ~= "none" then state.pending = roomInfo(value) end
        elseif key == "management" then
            if value == "edited" or value == "queued" or value == "kicked" then
                if state.view == "edit" or state.view == "kick" then
                    state.view, state.challenge, state.error = "room", nil, nil
                    form = creationForm
                end
                notice = management[value]
            else
                state.error = management[value] or ("房间操作失败 · " .. value)
            end
        elseif key == "preference" then
            local mode, level = value:match("^(%a+)|(%d+)$")
            assert(modes[mode], "Invalid room preference")
            state.preference = {mode=mode, level=tonumber(level)}
        elseif key == "authority" and (authorityWait[value] or value == "restored" or value == "migrated") then
            authority(value)
        elseif key == "seat" then
            if state.seat and state.seat ~= value then
                -- The previous local seat can survive clear|peer until a new assignment.
                chat.event("clear|all")
                if state.view == "kick" or state.view == "edit" then
                    state.view, state.challenge, form = "room", nil, creationForm
                end
            end
            state.seat = value
        elseif key == "room" then
            local room = roomInfo(value)
            -- A roster or map update can arrive while typing a code or
            -- confirming a switch. Only entering a room changes the page.
            if not state.current or state.current.code ~= room.code then
                transport.hud.clearRoom()
                -- The room outlives the transition from hosting alone to connected.
                transport.hostKills = room.share and {} or nil
                transport.pickupHistory, transport.partyRound, transport.progress = room.pickups and {} or nil, nil, nil
                state.view, state.challenge, state.error = "room", nil, nil
                state.browse_status, state.query = nil, nil
            end
            state.current = room
        elseif key == "status" or key == "result" then
            local connected = connectedToRoom()
            if key == "result" and value == "DISCONNECTED" and state.result == "CONNECTED" then
                notice = state.status == "voluntary" and "你已退出房间" or peerEvent("leave", "已退出房间")
            end
            state[key] = value
            -- A route change needs both parts of a fresh confirmation, even across log reads.
            if value == "verifying" or value == "recovering" or value == "RECOVERING" then
                if state.result == "CONNECTED" then state.result = nil end
                if state.status == "playing" then state.status = "verifying" end
                if transport.session.connected then transport.session = {connected=false} end
            elseif not connected and connectedToRoom() then
                if state.authority == "uncertain" then authority("restored") end
                if not state.authorityUntil or state.seat == "host" then notice = peerEvent("join", "已加入房间") end
            end
            if key == "status" and (value == "creating_lobby" or value == "joining_lobby") then
                state.view, state.challenge, state.error = "busy", nil, nil
            end
        elseif key == "peer_disconnected" then
            state.retained = nil
            if not authorityChanged and not waitingOwner() then state.authority, state.authorityUntil = nil, nil end
            if state.result == "CONNECTED" then
                if value == "route_switch" then
                    notice = "正在切换线路，等待房主确认"
                elseif value ~= "kicked" then
                    notice = value == "peer_left" and peerEvent("leave", "已退出房间")
                        or peerEvent("disconnect", "连接中断，正在恢复")
                end
            end
            -- Older send failures could retain an unconfirmed local host.
            if value == "send_failed" and state.seat == "host" and not waitingOwner() then authority("uncertain") end
            local prior = transport.session
            if value == "peer_left" and prior.progress and prior.seat == "host" and not waitingOwner() then
                departingProgress = {}
                for _, record in pairs(prior.progress) do
                    departingProgress[record] = record.disconnect(transport.seats)
                end
            end
            -- The status log precedes clear|<seat> when the host loses its last peer.
            chat.event("clear|peer", state.seat)
            -- A reconnect may arrive in this same read, even with the same seat.
            transport.session = {connected=false}
            state.result, state.error = nil, nil
            state.status = "recovering"
        elseif key == "room_retained" and value == "1" then
            state.retained, state.status = true, "hosting"
            if state.result == "RECOVERING" then state.result = nil end
        elseif key == "session_ended" then
            if value == "kicked" then
                notice = reasons.kicked
                event = {kind="warning", action=notice}
            elseif value == "voluntary" then
                notice = "你已退出房间"
            elseif waitingOwner() then
                notice = reasons[value] or "房间连接已断开"
                event = {kind="warning", action=notice}
            elseif state.result == "CONNECTED" then
                notice = peerEvent("leave", "已退出房间")
            end
            recovering, authorityChanged = false, false
            resetRoom()
            state.error = nil
            if value ~= "voluntary" then state.error = reasons[value] or ("房间已断开 · " .. value) end
        elseif key == "probe_finished" then
            transport.session = {connected=false}
            state.view, state.finished = "busy", true
        end
    end
    chat.ownerPending = waitingOwner()
    -- A healthy link can outlive a brief Steam outage. Never grant a new seat during it.
    if waitingOwner() and transport.session.seat and transport.session.seat ~= state.seat then
        transport.session = {connected=false}
    end
    -- Recreate per-peer state on connection changes, keeping this room's campaign.
    local room, session = state.current, transport.session
    local connected = connectedToRoom()
    local rule = state.preference or room
    local sameRoom = room and session.code == room.code
    -- A successful pairing unlocks the starting level for the rest of the run.
    if sameRoom and session.level == 0 and rule.level == 0 then session.initialLevel = 0 end
    local newRound = sameRoom and (session.initialMode ~= rule.mode or session.initialLevel ~= rule.level
        or session.share ~= room.share or session.pickups ~= room.pickups or session.panels ~= room.panels
        or session.consoles ~= room.consoles or session.collisions ~= room.collisions
        or session.countdown ~= room.countdown or session.timeballs ~= room.timeballs)
    if sameRoom and not waitingOwner() then
        session.teleport = room.teleport
        if room.share then
            if newRound or not transport.hostKills then transport.hostKills = {} end
        else transport.hostKills = nil end
        if newRound then transport.pickupHistory = room.pickups and {} or nil end
    end
    if room and state.seat and not waitingOwner() and not state.finished and state.status ~= "recovering" and not verifying() and
        (session.seat ~= state.seat or session.connected ~= connected or not sameRoom or newRound) then
        transport.progress = chapterProgress(room, transport.progress, function(payload)
            return transport.command("world|" .. payload)
        end, transport.gameplayLog, seatOrder, bridge)
        transport.session = {connected=connected, seat=state.seat, mode=rule.mode, level=rule.level,
            initialMode=rule.mode, initialLevel=rule.level, teleport=room.teleport,
            share=room.share, consoles=room.consoles, pickups=room.pickups, collisions=room.collisions,
            panels=room.panels, countdown=room.countdown, timeballs=room.timeballs, code=room.code,
            pickupHistory=transport.pickupHistory, killRound=transport.partyRound, progress=transport.progress}
        if inMenu and not transport.loading then transport.member("menu",0) end
        if state.retained and not connected and inMenu and not transport.loading then
            if room.count == 1 and not recovering and state.authority ~= "migrated" then
                if transport.hostKills then transport.hostKills = {} end
                resetPickups(transport.session)
            end
            transport.report("menu")
        end
        state.retained = nil
    end
    -- Authority changes take precedence over transient connection updates in the same batch.
    local message = authorityChanged and authorityMessage()
    if message then
        transport.notice(message, waitingOwner() and {kind="warning", action=message} or nil)
    elseif notice and not waitingOwner() then
        if event and notice ~= event.summary and notice ~= event.action then event = nil end
        transport.notice(notice, event)
    end
    dirty = true
end

local function readChanges()
    local file = io.open(folder .. "result.log", "rb")
    if not file then return false end
    file:seek("set", offset)
    local records = file:read("*a"):match("^(.*\n)")
    file:close()
    if not records then return false end
    offset = offset + #records
    consume(records)
    return true
end

local function valid(obj) return obj and obj:IsValid() end
local function target(room)
    if room.level == 0 then return room.mode == "killrun" and "任意路线" or "任意关卡" end
    if room.mode ~= "killrun" and chapters[room.level] then return chapters[room.level] end
    return "第 " .. room.level .. (room.mode == "killrun" and " 路线" or " 关")
end
local function targetFull(room)
    if room.level == 0 then return room.mode == "killrun" and "任意路线" or "任意关卡" end
    if room.mode ~= "killrun" and chapters[room.level] then
        return chapters[room.level] .. "（第 " .. room.level .. " 关）"
    end
    return "第 " .. room.level .. (room.mode == "killrun" and " 路线" or " 关")
end
local function sizeOf(room) return room.count .. " / " .. room.capacity end
local function enabled(value) return value and "开启" or "关闭" end
local function stage()
    if waitingOwner() then return authorityWait[state.authority] end
    if state.status ~= "recovering" and verifying() then return stages.verifying end
    return stages[state.status] or ("请查看联机窗口 · " .. tostring(state.status))
end
local function roomReady() return not waitingOwner() and (state.status == "hosting" or connectedToRoom()) end
local function searchStatus() return state.current and state.browse_status or state.status end
local function browsing()
    local status = searchStatus()
    return (not state.current or roomReady()) and
        (status == "select_room" or status == "no_rooms" or status == "search_failed")
end
local function emptyMessage()
    local status = searchStatus()
    if status == "select_room" then return "该模式暂无房间" end
    if state.query and status == "no_rooms" then return "没有匹配的房间" end
    return stages[status] or stage()
end
local function trim(text) return text:match("^%s*(.-)%s*$") end
local function shorten(text, limit)
    local cut = utf8.offset(text, limit+1)
    if cut and cut <= #text then return text:sub(1,cut-1) .. "…" end
    return text
end
local function chooseQuick()
    local best, index
    for i, room in ipairs(state.matches) do
        if room.access == "public" and not room.locked and room.count < room.capacity and
            (not best or (room.ping >= 0 and (best.ping < 0 or room.ping < best.ping))) then
            best, index = room, i
        end
    end
    return best, index
end

-- Linear-space UE4 FLinearColor palette matching Ghostrunner's native Level/Mode Select FUI
local clear = {R=0,G=0,B=0,A=0}
local darkText = {R=0.005,G=0.007,B=0.010,A=1}
local white = {R=0.93,G=0.96,B=0.99,A=1}
local silver = {R=0.52,G=0.60,B=0.69,A=1}
local dim = {R=0.26,G=0.33,B=0.40,A=1}
local amber = {R=1.0,G=0.33,B=0.0,A=1}
local amberSoft = {R=0.82,G=0.42,B=0.04,A=1}
local green = {R=0.07,G=0.72,B=0.22,A=1}
local warning = {R=1.0,G=0.14,B=0.12,A=1}
local ruleLine = {R=1.0,G=1.0,B=1.0,A=0.76}
local subtleLine = {R=1.0,G=1.0,B=1.0,A=0.26}
local stripBg = {R=0.014,G=0.024,B=0.036,A=0.34}
local formStripBg = {R=0.010,G=0.018,B=0.028,A=0.50}
local stripFocus = {R=0.42,G=0.17,B=0.005,A=0.38}
local cellBg = {R=0.020,G=0.036,B=0.052,A=0.36}
local cellFilled = {R=0.42,G=0.18,B=0.006,A=0.32}
local tagBg = {R=0.005,G=0.010,B=0.016,A=0.52}
local tagDarkBg = {R=0.004,G=0.009,B=0.015,A=0.74}
local chipOnBg = {R=0.38,G=0.16,B=0.006,A=0.48}
local chipOffBg = {R=0.006,G=0.011,B=0.018,A=0.66}
local chipAccessBg = {R=0.020,G=0.045,B=0.070,A=0.64}
local chipOffDot = {R=0.32,G=0.40,B=0.48,A=0.55}
local chipOffLine = {R=1.0,G=1.0,B=1.0,A=0.20}
local chipOffText = {R=0.45,G=0.53,B=0.62,A=0.92}

local function roomFeatureList(r, modeOverride, includeAccess)
    local mode = modeOverride or r.mode
    if mode == "any" then mode = "classic" end
    local items, ordered = {}, {}
    if includeAccess then
        items[1] = {
            name = access[r.access] .. (r.locked and "·密码" or ""),
            on = true,
            kind = r.locked and "locked" or "access",
        }
    end
    for _, rule in ipairs(roomRules) do
        local idx = rule[mode]
        if idx then
            ordered[#ordered+1] = {idx=idx, name=rule.short or rule.label, on=r[rule.key] == true, key=rule.key}
        end
    end
    table.sort(ordered, function(a, b) return a.idx < b.idx end)
    for _, entry in ipairs(ordered) do items[#items+1] = entry end
    items[#items+1] = {name="队友传送", on=r.teleport == true, key="teleport"}
    return items
end

local seatColors = {
    host = {R=1,G=0.67244316,B=0.00303527,A=1},
    join = {R=1,G=0.19461783,B=0.01032982,A=1},
    ["3"] = {R=0.02842604,G=0.26225066,B=1,A=1},
    ["4"] = {R=1,G=0.04373503,B=0.06301002,A=1},
}

local function reportLobby(message)
    local report = transport and transport.gameplayLog or print
    report("[GRC Lobby] " .. message .. "\n")
end

local textureErrors = {}
local function loadTexture(world, relative)
    local importer = StaticFindObject("/Script/Engine.Default__KismetRenderingLibrary")
    if not valid(importer) then return nil, "texture importer unavailable" end
    local texture = importer:ImportFileAsTexture2D(world, textureFolder .. relative)
    if not valid(texture) then return nil, "no texture returned" end
    return texture
end

-- Keep the native path for Lua file I/O. Only Unreal receives the UTF-8 path.
local function importTexture(world, path)
    local relative = path:sub(#folder + 1)
    local ok, texture, reason = pcall(loadTexture, world, relative)
    if ok and texture then
        textureErrors[relative] = nil
        return texture
    end
    if not textureErrors[relative] then
        textureErrors[relative] = true
        reportLobby("Texture " .. relative .. ": " .. tostring(ok and reason or texture))
    end
    return nil
end

local function badgeTexture(world, seat)
    -- The two original HUD folders are keyed by viewer.
    local viewer = seat == "host" and "join" or seat == "join" and "host" or seat
    return importTexture(world, folder .. "Hud/" .. viewer .. "/teammate-icon.png")
end

local function uiTexture(world, name)
    return importTexture(world, folder .. "Ui/" .. name .. ".png")
end

local stageSizes = {
    list = {1220, 812},
    create = {1172, 712},
    edit = {1172, 712},
    settings = {888, 578},
    team = {608, 424},
    routes = {936, 626},
    kick = {704, 344},
    code = {704, 344},
    unlock = {704, 344},
    switch = {704, 344},
    follow = {704, 344},
    room = {936, 626},
    busy = {704, 210},
}

local function styleTransparentEdit(item, fontSize)
    item.WidgetStyle.Font.Size = fontSize
    pcall(function()
        for _, key in ipairs({"BackgroundImageNormal", "BackgroundImageHovered", "BackgroundImageFocused", "BackgroundImageReadOnly"}) do
            local brush = item.WidgetStyle[key]
            if brush then
                brush.DrawAs = 0
                brush.TintColor = {SpecifiedColor=clear, ColorUseRule=0}
            end
        end
        item.WidgetStyle.ForegroundColor = {SpecifiedColor=white, ColorUseRule=0}
        item.WidgetStyle.FocusedForegroundColor = {SpecifiedColor=white, ColorUseRule=0}
        item.WidgetStyle.ReadOnlyForegroundColor = {SpecifiedColor=silver, ColorUseRule=0}
    end)
end

-- Native route cards 2 and 4 are stored in reverse order in the Kill Run atlas.
local routeSprites = {0, 3, 2, 1, 4}
local function previewName(room)
    if not room then return end
    local level = room.level
    if room.mode == "killrun" and routeSprites[level] then
        return "LevelThumbnails_DLC02_" .. routeSprites[level] .. "_Sprite"
    end
    if (room.mode == "classic" or room.mode == "expert") and chapters[level] then
        local atlas = level <= 15 and "01" or "02"
        return "LevelThumbnails_" .. atlas .. "_" .. (level - 1) .. "_Sprite"
    end
end

local followKeys = {"ONE", "TWO", "THREE", "FOUR"}
local supportedBuilds = {["9002517"]="默认版", ["6504569"]="旧版"}
local function followable(member)
    return not waitingOwner() and transport.session.connected and transport.members.self ~= nil and member ~= nil
        and member.seat ~= state.seat and previewName(member) ~= nil and not member.segmentPending
        and not transport.members.self.segmentPending
end

local function sameLevel(member)
    local me = transport.members.self
    return me and member and previewName(member) and me.mode == member.mode
        and me.level == member.level and me.segment == member.segment
end

local function memberLocation(member, limit)
    if member.mode == "menu" then return "主菜单" end
    if member.mode == "loading" then return "加载中…" end
    if member.segmentPending or not previewName(member) then return "识别中…" end
    if member.segment then
        local vr = member.segment:match("_vr(%d)$")
        return modes[member.mode] .. target(member) .. (vr and "虚拟空间" .. vr or "返回段")
    end
    return modes[member.mode] .. " · " .. shorten(target(member), limit)
end

local function teamSize()
    local count = 0
    for _, seat in ipairs(seatOrder) do
        if seat == state.seat or transport.seats[seat] then count = count+1 end
    end
    return math.max(1,count) .. " / " .. state.current.capacity
end

-- Shrinking a room preserves existing seat numbers, including a filled last seat.
local function seatAvailable(index)
    local taken, vacant = 0, 0
    for i, role in ipairs(seatOrder) do
        if transport.seats[role] or role == state.seat then taken = taken+1
        elseif i <= index then vacant = vacant+1 end
    end
    return taken + vacant <= state.current.capacity
end

local function seatCount()
    local count = state.current.capacity
    for i=count+1,4 do
        if transport.seats[seatOrder[i]] then count = i end
    end
    return count
end

local routeKinds = {steam="Steam 自动", direct="Steam 直连", sdr="Steam 中继 (SDR)", unconfirmed="已禁用直连", via="队友转发"}
local routeStates = {ok="可用", testing="测试中", offline="无响应", busy="线路繁忙"}
local routePhases = {host=stages.playing, stable=stages.playing, checking=stages.verifying, recovering=stages.recovering, testing="正在测试线路"}
local function routeName(id)
    if id == "auto" then return "自动" end
    if id == "1" then return "Steam 至房主" end
    if id == "sdr" then return "强制 SDR 中继" end
    return "经 " .. id .. " 号队友"
end

local function parseRoutes(line)
    local snapshot = {rows={}}
    if not line then return snapshot end
    local preference, active, phase, rows = line:match("^([%a%d]+)|([0-4])|(%a+)|(.*)$")
    if not routePhases[phase] or (preference ~= "auto" and preference ~= "sdr" and not preference:match("^[1-4]$")) then return snapshot end
    snapshot.preference, snapshot.active, snapshot.phase = preference, tonumber(active), phase
    for data in rows:gmatch("[^;]+") do
        local id, kind, rtt, jitter, received, sent, status =
            data:match("^([1-4]),(%a+),(%-?%d+),(%-?%d+),(%d+),(%d+),(%a+)$")
        if routeKinds[kind] and routeStates[status] then
            rtt, jitter, received, sent = tonumber(rtt), tonumber(jitter), tonumber(received), tonumber(sent)
            if rtt >= -1 and jitter >= -1 and math.type(sent) == "integer" and received <= sent then
                snapshot.rows[tonumber(id)] = {kind=kind, rtt=rtt, jitter=jitter, received=received, sent=sent, status=status}
            end
        end
    end
    return snapshot
end

-- Only read the cached local snapshot while this page is visible.
local function refreshRoutes()
    if not panel or panel.page ~= "routes" or state.view ~= "routes" then return end
    local line = transport.routes()
    if panel.routes and panel.routeLine == line then return end
    panel.routes, panel.routeLine, dirty = parseRoutes(line), line, true
end

-- Use a private navigation owner. Selecting a lobby control must never change
-- the start menu's CurrButton or run a stock level-selection delegate.
local lobbyUI = {}

function lobbyUI.current(kind)
    local item = FindFirstOf(kind)
    if not valid(item) then return end
    if item:IsInViewport() then return item end
    for _, other in ipairs(FindAllOf(kind) or {}) do
        if other:IsInViewport() then return other end
    end
end

function lobbyUI.popupVisible()
    if not valid(entry.popup) or not entry.popup:IsInViewport() then
        entry.popup = lobbyUI.current("BP_PanelMessage_C")
    end
    return valid(entry.popup) and entry.popup:IsVisible()
end

-- Sample every frame. A refresh can fall into the short gap between
-- repeated presses, even when both adjacent frames see Escape held.
function lobbyUI.releaseReady(guard)
    if transport.chatKeyDown(true) then
        guard.released = nil
        return false
    end
    local now = os.clock()
    guard.released = guard.released or now
    return now - guard.released >= 0.10
end

-- Settings reactivates the main menu during its exit animation. Keep
-- Cancel with the lobby until its next refresh can take focus again.
function lobbyUI.holdMenu()
    if not inMenu or not entry or not valid(menu) or not menu:IsVisible()
        or menu.State ~= 0 or lobbyUI.popupVisible() then return end
    menu:RegisterEvents(false)
    entry.hidden = entry.hidden or {} -- closeLobby restores the menu even on failure
    lobbyUI.releaseReady(entry)
end

function lobbyUI.blocked()
    if not inMenu or not entry then return false end
    if not valid(entry.settings) or not entry.settings:IsInViewport() then
        entry.settings = lobbyUI.current("BP_PanelSettings_C")
    end
    -- Visibility includes the first and last frames on which the native
    -- window is painted, even when IsMessageVisible / ui.open is false.
    return lobbyUI.popupVisible()
        or (valid(entry.settings) and entry.settings:IsVisible())
        or not valid(menu) or not menu:GetIsEnabled()
end

function lobbyUI.style(button, sample)
    button.DefaultStyle = sample.DefaultStyle
    button.FocusedStyle = sample.FocusedStyle
    button.DefaultMouseOverStyle = sample.DefaultMouseOverStyle
    button.SndSelect = sample.SndSelect
    button:SetStyle(sample.DefaultStyle)
    button:SetClickMethod(sample.ClickMethod)
    button:SetPressMethod(sample.PressMethod)
    button:SetTouchMethod(sample.TouchMethod)
end

function lobbyUI.fades()
    if not state.motion then return end
    local settingsWindow = lobbyUI.current("BP_PanelSettings_C")
    local source = valid(settingsWindow) and settingsWindow.PanelSubGameplay
    if not valid(source) then source = inMenu and menu or pauseMenu end
    if valid(source) and source.bUseAnimation and valid(source.OnShowAnimPtr) and valid(source.OnHideAnimPtr) then
        return source.OnShowAnimPtr, source.OnHideAnimPtr
    end
end

function lobbyUI.show(view)
    view.shown = true
    local widget = view.widget
    widget:SetVisibility(4)
    if view.primary and view.primary:GetIsEnabled() then view.primary:Select(false) end
    if view.fadeIn then
        widget:SetRenderOpacity(0)
        widget:PlayAnimation(view.fadeIn, 0, 1, 0, 1, false)
    else
        widget:SetRenderOpacity(1)
    end
    if valid(view.autoFocus) then view.autoFocus:SetKeyboardFocus() end
end

function lobbyUI.discard()
    local old = lobbyUI.outgoing
    if old and valid(old.widget) then old.widget:RemoveFromParent() end
    lobbyUI.outgoing = nil
end

function lobbyUI.hide(view)
    lobbyUI.discard()
    if not view or not valid(view.widget) then return end
    local widget = view.widget
    -- Never flash a partially revealed (or queued) page back to full white.
    if not view.fadeOut or widget:GetRenderOpacity() <= 0.01 then
        widget:RemoveFromParent()
        return
    end
    widget:SetVisibility(3)
    if widget:IsAnimationPlaying(view.fadeIn) then
        view.leaving = view.fadeIn
        widget:ReverseAnimation(view.fadeIn)
    else
        view.leaving = view.fadeOut
        widget:PlayAnimation(view.fadeOut, 0, 1, 0, 1, false)
    end
    lobbyUI.outgoing = view
end

-- Only an actual mode change drives the stock selection animation.
function lobbyUI.highlightMode(action, selected)
    local card = action.card
    if state.motion then
        if selected then card:OnHover() else card:OnUnhover() end
    else
        -- The older UMG build has no SetAnimationCurrentTime.
        local anim = selected and card.OnHoverAnim or card.OnUnhoverAnim
        card:PlayAnimation(anim, anim:GetEndTime()-0.001, 1, 0, 1, false)
    end
end

local function createPanel(pc, page)
    local world = pc:GetWorld()
    local library = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary")
    local layout = StaticFindObject("/Script/UMG.Default__WidgetLayoutLibrary")
    local sample = inMenu and menu.BtnSettings or (pauseMenu and pauseMenu.BtnResume)
    local widget = library:Create(world, StaticFindObject("/Script/Ghostrunner.PanelNavigationBase"), pc)
    assert(valid(widget) and valid(widget.WidgetTree), "Lobby widget unavailable")
    local tree = widget.WidgetTree
    local function construct(kind)
        local class = StaticFindObject("/Script/UMG." .. kind)
        local obj = StaticConstructObject(class, tree, 0, 0, 0, nil, false, false, nil)
        assert(valid(obj), "Could not create " .. kind)
        return obj
    end

    local root = construct("CanvasPanel")
    tree.RootWidget = root
    root:SetVisibility(4)
    widget:SetVisibility(4)

    -- Minimal contrast veil so the 3D Jack scene shines directly through glass cards & strips
    local shade = construct("Border")
    shade:SetBrushColor({R=0.002,G=0.005,B=0.010,A=page == "team" and 0 or inMenu and 0.08 or 0.87})
    if page == "team" then shade:SetVisibility(3) end
    local cover = root:AddChildToCanvas(shade)
    cover:SetAnchors({Minimum={X=0,Y=0}, Maximum={X=1,Y=1}})
    cover:SetOffsets({Left=0,Top=0,Right=0,Bottom=0})

    local dims = stageSizes[page]
    local width, height = dims[1], dims[2]
    local size, dpi = layout:GetViewportSize(pc), layout:GetViewportScale(pc)
    local vw, vh = size.X / dpi, size.Y / dpi
    local scale = math.min(1, (vw - 72) / width, (vh - 108) / height)

    if page == "team" then scale = math.min(scale, (vw*0.46-20)/width) end
    local canvas = construct("CanvasPanel")
    local slot = root:AddChildToCanvas(canvas)
    local center = {X=0.5, Y=0.5}
    slot:SetAnchors({Minimum=center, Maximum=center})
    slot:SetAlignment(center)
    slot:SetPosition({X=page == "team" and vw*0.235 or 0, Y=page == "team" and -math.floor(vh*0.115) or -8})
    slot:SetSize({X=width, Y=height})
    canvas:SetRenderScale({X=scale, Y=scale})
    canvas:SetVisibility(4)

    -- Viewport Bottom-Right Independent Floating Hexagonal Pills (native to all Ghostrunner submenus)
    local corner = construct("CanvasPanel")
    local cornerSlot = root:AddChildToCanvas(corner)
    cornerSlot:SetAnchors({Minimum={X=1,Y=1}, Maximum={X=1,Y=1}})
    cornerSlot:SetAlignment({X=1,Y=1})
    cornerSlot:SetPosition({X=-48, Y=-32})
    cornerSlot:SetSize({X=286, Y=40})
    corner:SetRenderScale({X=scale, Y=scale})
    corner:SetVisibility(4)

    local view = {
        widget=widget, page=page, actions={}, fields={}, rows={}, updates={},
        native=valid(sample) and sample.DefaultStyle ~= nil, compound={},
        roomCode=state.current and state.current.code, waitingOwner=waitingOwner(),
        canvas=canvas, corner=corner, scale=scale, width=width, world=world,
    }

    local function addOn(parent, kind, x, y, w, h)
        local item = construct(kind)
        local child = parent:AddChildToCanvas(item)
        child:SetPosition({X=x, Y=y})
        child:SetSize({X=w, Y=h})
        return item
    end
    local function add(kind, x, y, w, h) return addOn(canvas, kind, x, y, w, h) end

    local function stripe(x, y, w, h, color, parent)
        local item = addOn(parent or canvas, "Border", x, y, w, h)
        item:SetBrushColor(color)
        item:SetVisibility(3)
        return item
    end

    local function pictureOn(parent, texName, x, y, w, h, fallbackColor)
        local tex = uiTexture(world, texName)
        if tex then
            -- The live UImage keeps the imported texture alive across UE garbage collection.
            local img = addOn(parent, "Image", x, y, w, h)
            img:SetBrushFromTexture(tex, false)
            img:SetVisibility(3)
            return img, true
        end
        local fb = addOn(parent, "Border", x, y, w, h)
        fb:SetBrushColor(fallbackColor or stripBg)
        fb:SetVisibility(3)
        return fb, false
    end
    local function picture(texName, x, y, w, h, fallbackColor)
        return pictureOn(canvas, texName, x, y, w, h, fallbackColor)
    end

    local function labelOn(parent, x, y, w, fontSize, color, text, justify, h)
        local item = addOn(parent, "TextBlock", x, y, w, h or math.ceil(fontSize * 1.95))
        item.Font.Size = fontSize
        item:SetColorAndOpacity({SpecifiedColor=color, ColorUseRule=0})
        item:SetClipping(h and 0 or 1)
        item:SetVisibility(3)
        if justify == true or justify == 1 then item:SetJustification(1)
        elseif justify == 2 then item:SetJustification(2) end
        if type(text) == "function" then
            table.insert(view.updates, function() item:SetText(FText(text())) end)
        elseif text then item:SetText(FText(text)) end
        return item
    end
    local function label(x, y, w, fontSize, color, text, justify, h)
        return labelOn(canvas, x, y, w, fontSize, color, text, justify, h)
    end

    local function hitButtonOn(parent, x, y, w, h, bgColor)
        if not view.native then
            local fallback = addOn(parent, "Button", x, y, w, h)
            fallback.IsFocusable = false
            fallback:SetBackgroundColor(bgColor or clear)
            return fallback
        end
        local item = StaticConstructObject(sample:GetClass(), tree, 0, 0, 0, nil, false, false, nil)
        lobbyUI.style(item, sample)
        local slot = parent:AddChildToCanvas(item)
        slot:SetPosition({X=x, Y=y})
        slot:SetSize({X=w, Y=h})
        item:Init(widget)
        if bgColor then
            -- Compound controls keep their own icons, values and row backgrounds.
            item:SetBackgroundColor(bgColor)
            view.compound[item:GetAddress()] = {button=item, color=bgColor}
        end
        return item
    end
    local function button(x, y, w, h, bgColor)
        return hitButtonOn(canvas, x, y, w, h, bgColor or clear)
    end

    local function command(parent, key, text, x, y, w, h, primary, available)
        local hit = hitButtonOn(parent, x, y, w, h)
        local title
        if view.native then
            title = construct("TextBlock")
            title.Font.Size = 12
            title:SetJustification(1)
            title:SetVisibility(3)
            hit:SetContent(title)
            title.Slot:SetHorizontalAlignment(2)
            title.Slot:SetVerticalAlignment(2)
            title.Slot:SetPadding({Left=0, Top=0, Right=0, Bottom=0})
            if type(text) == "function" then
                table.insert(view.updates, function() title:SetText(FText(text())) end)
            else
                title:SetText(FText(text))
            end
            if primary then view.primary = hit end
        else
            title = labelOn(parent, x+6, y+math.floor((h-24)/2), w-12, 12, white, text, 1)
        end
        local action = {button=hit, title=title}
        view.actions[key] = action
        if available then
            table.insert(view.updates, function() hit:SetIsEnabled(available()) end)
        end
        return action
    end

    local function omlAction(key, text, x, y, w, h, primary, available)
        local height = (key == "routes" or page == "team") and math.max(42, h) or h
        return command(canvas, key, text, x, y+(h-height)/2, w, height, primary, available)
    end

    local function cornerPill(key, text, x, w, primary, available)
        local height = page == "routes" and 42 or 36
        return command(corner, key, text, x, 20-height/2, w, height, primary, available)
    end

    local function edit(key, hintText, x, y, w, h, fontSize, hidden)
        local item = add("EditableTextBox", x, y, w, h)
        styleTransparentEdit(item, fontSize or 13)
        item:SetHintText(FText(hintText))
        if hidden then item:SetIsPassword(true) end
        view.fields[key] = item
        return item
    end

    local function setActionVisible(act, shown)
        if not act then return end
        act.button:SetVisibility(shown and 0 or 1)
        act.title:SetVisibility(shown and 3 or 1)
    end

    local function makeChipBar(maxCount, y, h, fontSize)
        local slots = {}
        local textY = y + math.floor((h - 20) / 2)
        local dotY = y + math.floor((h - 5) / 2)
        for i = 1, maxCount do
            slots[i] = {
                bg = stripe(0, y, 80, h, chipOffBg),
                line = stripe(0, y + h - 2, 80, 2, chipOffLine),
                dot = stripe(0, dotY, 5, 5, chipOffDot),
                txt = label(0, textY, 70, fontSize, chipOffText, "", 1),
            }
        end
        local function paint(items, xStart, xEnd, stretch)
            local n = items and #items or 0
            local gap = stretch and 6 or 5
            local curX = xStart
            local baseW, extra = 0, 0
            if n > 0 then
                if stretch then
                    local span = xEnd - xStart - (n - 1) * gap
                    baseW = math.floor(span / n)
                    extra = span - baseW * n
                else
                    local totalW = (n - 1) * gap
                    for _, it in ipairs(items) do totalW = totalW + (it.kind and 76 or 85) end
                    curX = xEnd - totalW
                end
            end
            for i = 1, maxCount do
                local s, it = slots[i], items and items[i]
                if not it then
                    s.bg:SetVisibility(1)
                    s.line:SetVisibility(1)
                    s.dot:SetVisibility(1)
                    s.txt:SetVisibility(1)
                    s.visible, s.name, s.on = false, nil, nil
                else
                    local w = stretch and (baseW + (i == n and extra or 0)) or (it.kind and 76 or 85)
                    local lineH = it.on and 2 or 1
                    s.bg.Slot:SetPosition({X=curX, Y=y})
                    s.bg.Slot:SetSize({X=w, Y=h})
                    s.bg:SetVisibility(3)
                    s.line.Slot:SetPosition({X=curX, Y=y + h - lineH})
                    s.line.Slot:SetSize({X=w, Y=lineH})
                    s.line:SetVisibility(3)
                    if it.kind then
                        local locked = it.kind == "locked"
                        s.dot:SetVisibility(1)
                        s.bg:SetBrushColor(locked and chipOnBg or chipAccessBg)
                        s.line:SetBrushColor(locked and amber or ruleLine)
                        s.txt.Slot:SetPosition({X=curX + 4, Y=textY})
                        s.txt.Slot:SetSize({X=w - 8, Y=20})
                        s.txt:SetColorAndOpacity({SpecifiedColor=locked and amber or white, ColorUseRule=0})
                    else
                        s.dot.Slot:SetPosition({X=curX + 8, Y=dotY})
                        s.dot:SetBrushColor(it.on and amber or chipOffDot)
                        s.dot:SetVisibility(3)
                        s.bg:SetBrushColor(it.on and chipOnBg or chipOffBg)
                        s.line:SetBrushColor(it.on and amber or chipOffLine)
                        s.txt.Slot:SetPosition({X=curX + 15, Y=textY})
                        s.txt.Slot:SetSize({X=w - 19, Y=20})
                        s.txt:SetColorAndOpacity({SpecifiedColor=it.on and white or chipOffText, ColorUseRule=0})
                    end
                    s.txt:SetText(FText(it.name))
                    s.txt:SetVisibility(3)
                    s.visible, s.name, s.on = true, it.name, it.on
                    curX = curX + w + gap
                end
            end
        end
        return slots, paint
    end

    if page == "list" then
        -- Top Frameless Breadcrumb Header
        label(0, 8, 130, 10, amber, "// MULTIPLAYER")
        label(126, 0, 260, 19, white, state.current and "浏览房间" or "联机大厅")
        if state.current then
            label(306, 8, 312, 11, amber, "当前房间  " .. state.current.code)
        end
        label(620, 8, 600, 11, silver, function()
            if state.role == "self" then return "网络通道 STEAM P2P    本机自检" end
            local curPage = math.floor((state.index - 1) / pageSize) + 1
            local maxPage = math.max(1, math.ceil(#state.matches / pageSize))
            return string.format("网络通道 STEAM P2P    %s %02d    页码 %d / %d",
                state.query or "公开房间", #state.matches, curPage, maxPage)
        end, 2)
        stripe(0, 40, width, 1, subtleLine)

        -- Left Column: Native Level-Select Chamfered Mode Filters
        label(0, 62, 200, 11, white, "模式筛选")
        label(210, 62, 80, 11, white, function() return string.format("%02d", #state.matches) end, 2)
        stripe(0, 88, 290, 1, ruleLine)

        local filterDefs = {
            {"filter_any", "any", "全部模式"},
            {"filter_classic", "classic", "经典模式"},
            {"filter_expert", "expert", "专家模式"},
            {"filter_killrun", "killrun", "跑杀模式"},
        }
        for idx, def in ipairs(filterDefs) do
            local fy = 102 + (idx - 1) * 76
            local action = omlAction(def[1], def[3], 0, fy, 290, 66, false)
            table.insert(view.updates, function()
                local on = state.filter == def[2]
                if action.selected == on then return end
                action.selected = on
                if view.native then
                    local style = on and sample.FocusedStyle or sample.DefaultStyle
                    -- Both Slate and ButtonOML can switch brushes on hover.
                    -- Modify only this button's copy of the menu style.
                    local hit = action.button
                    hit.DefaultStyle = style
                    hit.DefaultStyle.Hovered = hit.DefaultStyle.Normal
                    hit.DefaultStyle.Pressed = hit.DefaultStyle.Normal
                    hit.FocusedStyle = hit.DefaultStyle
                    hit.DefaultMouseOverStyle = hit.DefaultStyle
                    hit:SetStyle(hit.DefaultStyle)
                end
                action.title:SetColorAndOpacity({SpecifiedColor=on and darkText or white, ColorUseRule=0})
            end)
        end
        -- Hidden alias metadata for programmatic "filter" action compatibility
        view.hasCycleFilter = true

        -- Left Column Bottom: Room Commands
        stripe(0, 502, 290, 1, subtleLine)
        label(0, 516, 180, 11, white, "房间指令")
        label(200, 516, 90, 10, silver, "STEAM", 2)
        stripe(0, 542, 290, 1, {R=1,G=1,B=1,A=0.45})

        if state.current then
            omlAction("returnRoom", "返回当前房间 [Esc]", 0, 556, 290, 42, true)
        else
            omlAction("create", "创建房间", 0, 556, 290, 42, true, browsing)
        end
        omlAction("quick", "快速加入 [F8]", 0, 608, 290, 42, false, function() return browsing() and chooseQuick() ~= nil end)
        omlAction("code", "按房间码查找", 0, 660, 290, 42, false, browsing)
        omlAction("refresh", "刷新列表 [F7]", 0, 712, 290, 42, false, browsing)
        omlAction("settings", "联机设置", 0, 764, 290, 42, false)

        -- Native 3px Pure White Vertical Divider Rail
        stripe(320, 62, 3, 750, {R=1,G=1,B=1,A=0.18})
        stripe(320, 62, 3, 286, {R=1,G=1,B=1,A=0.96})

        -- Right Column Top: Level Preview Banner (329..1220 includes 24px outer-left telemetry squares)
        picture("preview-banner", 329, 62, 891, 234, {R=0.02,G=0.04,B=0.06,A=0.75})
        local frame = add("CanvasPanel", 354, 63, 865, 232)
        frame:SetClipping(1)
        frame:SetVisibility(1)
        local base = addOn(frame, "Border", 0, 0, 865, 232)
        base:SetBrushColor(darkText)
        local art = addOn(frame, "CanvasPanel", 0, 0, 865, 232)
        local image = addOn(art, "Image", 0, 116, 865, 232)
        image.Slot:SetAlignment({X=0, Y=0.5})
        local card = addOn(art, "Image", 432.5, 116, 172, 232)
        card.Slot:SetAlignment(center)
        local caption = addOn(frame, "Border", 0, 155, 865, 77)
        caption:SetBrushColor({R=0.001,G=0.004,B=0.007,A=0.68})
        view.preview = art
        local lastPreview
        table.insert(view.updates, function()
            local name = previewName(state.matches[state.index])
            if lastPreview == name then return end
            lastPreview, view.previewStart = name, nil
            frame:SetVisibility(1)
            if not name then return end
            local path = "/Game/Visual/Game_UI/MainMenu/LevelSelect/Thumbnails/" .. name .. "." .. name
            local sprite = StaticFindObject(path)
            if not valid(sprite) then
                local ok, asset = pcall(LoadAsset, path)
                if not ok or not valid(asset) then
                    print("[GRC Lobby] Preview unavailable: " .. name .. "\n")
                    return
                end
                sprite = asset
            end
            -- Show the full portrait route card over a dim crop of the same sprite.
            local size = sprite.BakedSourceDimension
            local portrait = size.Y > size.X
            image.Slot:SetSize({X=865, Y=865 * size.Y / size.X})
            image:SetBrushFromAtlasInterface(sprite, false)
            image:SetRenderOpacity(portrait and 0.18 or 1)
            if portrait then
                card.Slot:SetSize({X=232 * size.X / size.Y, Y=232})
                card:SetBrushFromAtlasInterface(sprite, false)
            end
            card:SetVisibility(portrait and 3 or 1)
            if state.motion and view.shown then view.previewStart = os.clock() end
            art:SetRenderOpacity(view.previewStart and 0 or 1)
            frame:SetVisibility(3)
        end)
        stripe(371, 78, 168, 26, tagDarkBg)
        stripe(371, 78, 2, 26, amber)
        view.pvCode = label(381, 82, 154, 10, amber, "STEAM // LOBBY")

        view.pvTags = {}
        local tagPositions = {{866, 98}, {972, 118}, {1098, 108}}
        for ti, tp in ipairs(tagPositions) do
            local bg = stripe(tp[1], 78, tp[2], 24, tagDarkBg)
            local bar = stripe(tp[1], 101, tp[2], 1, subtleLine)
            local lb = label(tp[1] + 4, 81, tp[2] - 8, 9, white, "", 1)
            view.pvTags[ti] = {bg=bg, bar=bar, label=lb}
        end

        view.pvTitle = label(373, 224, 520, 20, white, "")
        view.pvSub = label(373, 260, 600, 11, silver, "")
        view.pvStatus = label(996, 254, 206, 12, green, "", 2)

        -- Right Column Middle: Native Leaderboard-Style Frosted Room Strips
        local columns = {
            {369, 180, "公开房间列表"},
            {555, 156, "房主"},
            {717, 204, "当前关卡"},
            {927, 52,  "模式"},
            {985, 44,  "人数"},
            {1035, 80, "预计延迟"},
            {1121, 84, "状态"},
        }
        for j, col in ipairs(columns) do
            label(col[1], 314, col[2], 10, silver, col[3], j == 7 and 2 or nil)
        end
        stripe(353, 340, 867, 1, ruleLine)

        for i = 1, pageSize do
            local y = 350 + (i - 1) * 53
            local rowBtn = button(353, y, 752, 47, stripBg)
            local joinBtn = button(1105, y, 115, 47, stripBg)
            local bar = stripe(353, y, 3, 47, amber)
            local cells = {}
            for j, col in ipairs(columns) do
                cells[j] = label(col[1], y + 13, col[2], 12, j == 7 and amber or white, nil, j == 7 and 2 or nil)
            end
            view.rows[i] = {button=rowBtn, join=joinBtn, bar=bar, cells=cells}
        end
        view.empty = label(380, 462, 812, 14, silver, nil, 1)

        -- Right Column Bottom: Selected Room Details (Room Code + Lit/Dim Feature Chips) + Pagination
        view.detailHeader = label(353, 636, 360, 11, white, "选中房间详情")
        local function multiple() return #state.matches > pageSize end
        omlAction("backPage", "上一页 [F10]", 986, 627, 112, 32, false, multiple)
        omlAction("forwardPage", "下一页 [F9]", 1106, 627, 114, 32, false, multiple)
        stripe(353, 662, 867, 1, ruleLine)

        view.detailCodeBg = stripe(353, 674, 146, 40, formStripBg)
        view.detailCodeBar = stripe(353, 674, 2, 40, amber)
        view.detailCodeVal = label(357, 684, 138, 12, amber, "-", 1)
        view.detailEmptyBg = stripe(353, 674, 867, 40, formStripBg)
        view.detailEmptyLbl = label(353, 684, 867, 11, silver, "选中列表中的房间后，在此查看房间识别码与开启的同步功能", 1)
        view.detailChips, view.paintDetailChips = makeChipBar(7, 674, 40, 10)

        view.message = label(353, 728, 867, 11, silver, "")

        -- Viewport Bottom-Right Pills
        cornerPill("join", state.current and "切换房间" or "加入房间", 32, 136, true, function()
            local r = state.matches[state.index]
            return browsing() and r ~= nil and r.count < r.capacity
        end)
        cornerPill("home", state.current and "收起 [F6]" or "返回", 180, 104, false)

    elseif page == "create" or page == "edit" then
        local editing = page == "edit"
        -- Top Breadcrumb (Centered Create Room Stage 1172 x 672)
        label(0, 8, 136, 10, amber, editing and "// ROOM RULES" or "// CREATE LOBBY")
        label(132, 0, 260, 19, white, editing and "房间设置" or "创建房间")
        label(732, 8, 440, 11, silver, "连接协议 STEAM P2P", 2)
        stripe(0, 40, width, 1, subtleLine)

        local chooser = lobbyUI.current("PanelModeSelect")
        local hourglass = StaticFindObject("/Game/Visual/Game_UI/HUD/GR/Rifts/time_warp_icon.time_warp_icon")
        if not valid(hourglass) then
            hourglass = StaticFindObject("/Game/Visual/Game_UI/HUD/Rifts/time_warp_icon.time_warp_icon")
        end
        local cardSpecs = {
            {"classic", "BtnModeNormal", "经典模式", "原汁原味的Ghostrunner。虽然有些难度，但也还算适中。"},
            {"expert", "BtnModeHard", "专家模式", "开局即有升级，但敌人的数量与放置也会随难度上升。"},
            {"killrun", nil, "跑杀模式", "五条限时跑酷挑战路线，实时同屏比拼身法与最快冲线纪录。"},
        }
        for ci, spec in ipairs(cardSpecs) do
            local mode, field = spec[1], spec[2]
            local x, y = (ci-1)*400, 64
            local source = valid(chooser) and chooser[field or "BtnModeNormal"]
            local icon = field and valid(source) and source.ImgHeaderIcon.Brush.ResourceObject
            if not field then icon = hourglass end
            local key = "mode_"..mode
            -- Keep the stock hover animation and the compound focus tint off
            -- the hit target. The card behind it reflects form.mode alone.
            local hit = hitButtonOn(canvas, x, y, 372, 330)
            hit:SetBackgroundColor(clear)
            if valid(source) and valid(icon) then
                -- Construct a separate stock card, never reparent the game's selector.
                local card = library:Create(pc, source:GetClass(), pc)
                local slot = canvas:AddChildToCanvas(card)
                slot:SetPosition({X=x,Y=y})
                slot:SetSize({X=372,Y=330})
                card:SetVisibility(3)
                local action = {button=hit, title=card.TxtHeader, card=card}
                view.actions[key] = action
                table.insert(view.updates, function()
                    local selected = form.mode == mode
                    if action.selected == selected then return end
                    local first = action.selected == nil
                    action.selected = selected
                    if first then
                        -- Native Construct runs when the widget enters the viewport.
                        card.ImgHeaderIcon:SetBrushFromTexture(icon, false)
                        if field then
                            card.TxtHeader:SetText(source.TxtHeader:GetText())
                            card.TxtDescription:SetText(source.TxtDescription:GetText())
                        else
                            card.ImgHeaderIcon:SetRenderScale({X=0.6,Y=0.6})
                            card.TxtHeader:SetText(FText(spec[3]))
                            card.TxtDescription:SetText(FText(spec[4]))
                        end
                        if not selected then return end
                    end
                    lobbyUI.highlightMode(action, selected)
                end)
            else
                local bgOff = picture("card-"..mode, x, y, 372, 330, stripBg)
                local bgOn = picture("card-"..mode.."-active", x, y, 372, 330, stripFocus)
                local title = label(x+28, y+166, 316, 15, amber, spec[3], 1)
                local desc = label(x+34, y+204, 304, 11, silver, spec[4], 1, 76)
                desc:SetAutoWrapText(true)
                view.actions[key] = {button=hit, title=title}
                table.insert(view.updates, function()
                    local on = form.mode == mode
                    bgOff:SetVisibility(on and 1 or 3)
                    bgOn:SetVisibility(on and 3 or 1)
                    title:SetColorAndOpacity({SpecifiedColor=on and amber or amberSoft, ColorUseRule=0})
                    desc:SetColorAndOpacity({SpecifiedColor=on and white or silver, ColorUseRule=0})
                end)
            end
        end

        -- Lower Two-Column Parameter Grid
        local ly = 418
        -- Left Column: Room Identity
        label(0, ly, 240, 11, white, "房间标识")
        view.titleCount = label(388, ly, 180, 10, silver, "00 / 18 字", 2)
        stripe(0, ly + 26, 568, 1, ruleLine)

        -- Strip 1: Room Name (Focused Amber Strip + Transparent EditableTextBox)
        local r1y = ly + 36
        stripe(0, r1y, 568, 50, stripFocus)
        stripe(0, r1y, 3, 50, amber)
        label(18, r1y + 14, 104, 11, silver, "房间名称")
        local titleBox = edit("title", "请输入房间名，最多 18 个字", 132, r1y + 8, 420, 36, 13, false)

        if editing then titleBox:SetText(FText(state.current.title)) end
        -- Strip 2: Room Password
        local r2y = r1y + 56
        stripe(0, r2y, 568, 50, formStripBg)
        label(18, r2y + 14, 104, 11, silver, "房间密码")
        if editing and state.current.locked then
            local box = edit("password", "留空保留，输入新密码可替换", 132, r2y + 8, 300, 36, 12, true)
            local clearPassword = omlAction("clearPassword", "移除密码", 438, r2y+7, 118, 36, false)
            table.insert(view.updates,function()
                clearPassword.title:SetText(FText(form.clearPassword and "保留密码" or "移除密码"))
                box:SetIsEnabled(not form.clearPassword)
            end)
        else
            edit("password", "选填，留空即免密（最多 32 位）", 132, r2y + 8, 420, 36, 13, true)
        end

        -- Starting level and room capacity share the same controls.
        local r3y = r2y + 56
        local r4y = r3y + 56
        local function stepper(y, caption, left, right, color, value)
            stripe(0, y, 568, 50, formStripBg)
            label(18, y + 14, 196, 11, silver, caption)
            local function arrow(key, x, symbol)
                omlAction(key, symbol, x, y+4, 48, 42, false)
            end
            arrow(left, 222, "<")
            label(270, y + 14, 242, 12, color, value, 1)
            arrow(right, 512, ">")
        end
        local cyan = {R=0.09,G=0.73,B=1,A=1}
        stepper(r3y, "起始关卡", "lower", "higher", white, function() return target(form) end)
        stepper(r4y, "人数上限（含房主）", "prev", "next", cyan, function() return form.capacity .. " 人" end)
        table.insert(view.updates, function()
            local fixed = form.mode ~= "any"
            local lower, higher = view.actions.lower, view.actions.higher
            lower.button:SetIsEnabled(fixed)
            higher.button:SetIsEnabled(fixed)
            lower.title:SetRenderOpacity(fixed and 1 or 0.35)
            higher.title:SetRenderOpacity(fixed and 1 or 0.35)
            local len = utf8.len(trim(titleBox:GetText():ToString())) or 0
            view.titleCount:SetText(FText(string.format("%02d / 18 字", len)))
        end)

        -- Right Column: Sync & Permission Rules
        local rx = 604
        label(rx, ly, 220, 11, white, "同步与权限规则")
        label(rx + 230, ly, 338, 10, silver, editing and "全员回到主菜单后可更换模式" or "队友就绪后在主菜单选关", 2)
        stripe(rx, ly + 26, 568, 1, ruleLine)

        -- Row 1: Two symmetrical 280x50 cells (Teleport Permission Toggle + Access Scope Chips)
        stripe(rx, r1y, 280, 50, formStripBg)
        local tpHit = button(rx, r1y, 280, 50, clear)
        label(rx + 18, r1y + 14, 134, 11, silver, "允许队友传送")
        local tpStatus = label(rx + 154, r1y + 14, 80, 11, amber, "", 2)
        local tpOutline = stripe(rx + 246, r1y + 17, 16, 16, amber)
        stripe(rx + 248, r1y + 19, 12, 12, tagBg)
        local tpMark = stripe(rx + 251, r1y + 22, 6, 6, amber)
        view.actions.teleport = {button=tpHit, title=tpStatus}
        table.insert(view.updates, function()
            local on = form.teleport
            local color = on and amber or silver
            tpStatus:SetText(FText("已" .. enabled(on)))
            tpStatus:SetColorAndOpacity({SpecifiedColor=color, ColorUseRule=0})
            tpOutline:SetBrushColor(color)
            tpMark:SetVisibility(on and 3 or 1)
        end)

        local ax = rx + 288
        stripe(ax, r1y, 280, 50, formStripBg)
        label(ax + 16, r1y + 14, 76, 11, silver, "可见范围")
        local function accessChoice(value, caption, x, w)
            local bg = stripe(x, r1y + 11, w, 28, tagBg)
            local hit = button(x, r1y + 6, w, 38, clear)
            local title = label(x, r1y + 14, w, 10, silver, caption, 1)
            view.actions["access_" .. value] = {button=hit, title=title}
            table.insert(view.updates, function()
                local on = form.access == value
                bg:SetBrushColor(on and amber or tagBg)
                title:SetColorAndOpacity({SpecifiedColor=on and darkText or silver, ColorUseRule=0})
            end)
        end
        accessChoice("public", "公开", ax + 94, 54)
        accessChoice("friends", "仅好友", ax + 154, 62)
        accessChoice("private", "私人", ax + 222, 48)

        for _, rule in ipairs(roomRules) do
            local group = add("CanvasPanel", 0, 0, 280, 50)
            stripe(0, 0, 280, 50, formStripBg, group)
            local hit = hitButtonOn(group, 0, 0, 280, 50, clear)
            labelOn(group, 18, 14, 134, 11, silver, rule.label)
            local status = labelOn(group, 154, 14, 80, 11, amber, "", 2)
            local outline = stripe(246, 17, 16, 16, amber, group)
            stripe(248, 19, 12, 12, tagBg, group)
            local mark = stripe(251, 22, 6, 6, amber, group)
            view.actions[rule.key] = {button=hit, title=status, rule=true}
            table.insert(view.updates, function()
                local index = rule[form.mode]
                group:SetVisibility(index and 4 or 1)
                hit:SetIsEnabled(index ~= nil)
                if not index then return end
                group.Slot:SetPosition({X=rx + (index-1)%2 * 288, Y=r2y + (index-1)//2 * 56})
                local on = form[rule.key]
                local color = on and amber or silver
                status:SetText(FText("已" .. enabled(on)))
                status:SetColorAndOpacity({SpecifiedColor=color, ColorUseRule=0})
                outline:SetBrushColor(color)
                mark:SetVisibility(on and 3 or 1)
            end)
        end
        view.message = label(0, r4y + 64, width, 11, silver, "")

        cornerPill("publish", editing and "保存设置" or "确认创建", 32, 136, true, editing and roomReady or browsing)
        cornerPill("back", "返回", 180, 104, false)

    elseif page == "settings" then
        picture("settings-card", 0, 0, width, height, formStripBg)
        label(36, 22, 300, 19, white, "联机设置")
        label(438, 30, 414, 11, silver, "仅本机生效  /  自动保存", 2)
        view.message = label(438, 58, 414, 11, silver, "", 2)
        stripe(36, 82, width - 72, 1, subtleLine)
        local animationLabels = {"低","中","高"}
        for i, option in ipairs(profile.options) do
            local key = option[1]
            local x, y = 36 + ((i-1)//7)*418, 90 + ((i-1)%7)*68
            stripe(x, y, 398, 56, formStripBg)
            label(x+16, y+15, 200, 13, white, option[2])
            if type(settings[key]) == "boolean" then
                local row = {button=button(x,y,398,56),title=label(x+218,y+15,134,12,amber,"",2), setting=key}
                local outline = stripe(x+364, y+20, 16, 16, amber)
                stripe(x+366, y+22, 12, 12, tagBg)
                local mark = stripe(x+369, y+25, 6, 6, amber)
                view.actions["setting_"..key] = row
                table.insert(view.updates, function()
                    local on = settings[key]
                    local color = on and amber or silver
                    row.title:SetText(FText("已"..enabled(on)))
                    row.title:SetColorAndOpacity({SpecifiedColor=color,ColorUseRule=0})
                    outline:SetBrushColor(color)
                    mark:SetVisibility(on and 3 or 1)
                end)
            else
                for _, direction in ipairs({-1,1}) do
                    local less = direction == -1
                    local control = omlAction(key..(less and "_prev" or "_next"), less and "<" or ">",
                        x+(less and 210 or 340), y+9, 44, 38, false)
                    control.setting, control.direction = key, direction
                end
                label(x+254, y+15, 86, 13, amber, function()
                    return animationLabels[settings.animation]
                end, 1)
            end
        end
        cornerPill("back", "返回", 180, 104, false)

    elseif page == "routes" then
        view.seat = state.seat
        local host = view.seat == "host"
        local readyPhase = host and "host" or "stable"
        local function ready()
            local phase = view.routes.phase
            return connectedToRoom() and (phase == readyPhase or phase == "testing")
        end
        local function sample(i)
            local seat, row = seatOrder[i], view.routes.rows[i]
            if not row or seat == view.seat or not transport.seats[seat] then return nil end
            if seat == "host" and row.kind == "via" then return nil end
            if not host and seat ~= "host" and row.kind ~= "via" then return nil end
            return row
        end
        local function currentRoute()
            local snapshot = view.routes
            if not connectedToRoom() then return stage() end
            if not snapshot.phase then return "暂未收到线路数据" end
            if host or not ready() then return routePhases[snapshot.phase] end
            local row = sample(snapshot.active)
            if not row then return "等待线路确认" end
            if row.kind == "sdr" then return "当前线路    SDR 中继" end
            if snapshot.preference == "sdr" or row.kind == "unconfirmed" then return "当前线路    中继节点未确认" end
            return "当前线路    " .. routeName(tostring(snapshot.active))
        end
        picture("room-card", 0, 0, width, height, stripBg)
        label(72, 36, 290, 19, white, host and "队友线路" or "连接线路")
        label(72, 84, 292, 12, silver, function()
            if host then return "房主    " .. state.current.code end
            local preference = view.routes.preference
            return "本局偏好    " .. (preference and routeName(preference) or "—")
        end)
        label(368, 84, 336, 12, amber, currentRoute)
        omlAction("route_test", function()
            return view.routes.phase == "testing" and "正在测试…" or "测试线路 [F7]"
        end, 710, 50, 182, 46, true, function() return ready() and view.routes.phase ~= "testing" end)
        stripe(72, 126, 820, 1, ruleLine)
        label(88, 146, 188, 11, silver, host and "队友" or "连接方式")
        label(276, 146, 88, 11, silver, "往返延迟", 1)
        label(364, 146, 80, 11, silver, "波动", 1)
        label(454, 146, 136, 11, silver, "成功率", 1)
        label(600, 146, 112, 11, silver, "线路状态", 1)
        if host then label(728, 146, 152, 11, silver, "连接方式", 1) end
        local nextY = 178
        for i, seat in ipairs(seatOrder) do
            if seat ~= view.seat then
                local y = nextY
                nextY = y + 92
                local id = tostring(i)
                local function latency(metric)
                    local row = sample(i)
                    return row and row[metric] >= 0 and (row[metric] .. " ms") or "—"
                end
                local bg = stripe(72, y, 820, 82, formStripBg)
                stripe(72, y, 3, 82, seatColors[seat])
                local rowTitle = label(88, y+14, 182, 13, white, host and (id .. " 号队友") or routeName(id))
                label(88, y+46, 182, 11, silver, function()
                    local member, row = transport.seats[seat], sample(i)
                    if i == 1 then
                        if view.routes.preference == "sdr" and row and row.kind == "steam" then
                            return "已禁用直连"
                        end
                        return row and routeKinds[row.kind] or "房主"
                    end
                    return member and shorten(member.name, 10) or "空位"
                end)
                label(276, y+28, 88, 12, white, function() return latency("rtt") end, 1)
                label(364, y+28, 80, 12, white, function() return latency("jitter") end, 1)
                local success = label(454, y+16, 136, 11, white, "", 1)
                local track = stripe(454, y+52, 136, 6, subtleLine)
                local bar = stripe(454, y+52, 136, 6, green)
                local status = label(600, y+28, 112, 11, silver, "", 1)
                table.insert(view.updates, function()
                    local row = sample(i)
                    local active = row and not host and ready() and view.routes.active == i
                    local hasSamples = row ~= nil and row.sent > 0
                    local ratio = hasSamples and (row.received / row.sent) or nil
                    local text = ratio and string.format("%.0f%%  %d/%d", ratio*100, row.received, row.sent) or "—"
                    success:SetText(FText(text))
                    success.Slot:SetPosition({X=454, Y=hasSamples and (y+16) or (y+28)})
                    track:SetVisibility(hasSamples and 3 or 1)
                    bar:SetVisibility(ratio and ratio > 0 and 3 or 1)
                    if ratio and ratio > 0 then
                        bar.Slot:SetSize({X=136*ratio,Y=6})
                        bar:SetBrushColor(ratio == 1 and green or amber)
                    end
                    local occupied = transport.seats[seat] ~= nil
                    rowTitle:SetColorAndOpacity({SpecifiedColor=(not host or occupied) and white or silver, ColorUseRule=0})
                    local stateText = occupied and "未就绪" or "未连接"
                    if row and (row.status ~= "offline" or row.sent > 0) then
                        stateText = active and row.status == "ok" and "使用中" or routeStates[row.status]
                    end
                    bg:SetBrushColor(active and stripFocus or formStripBg)
                    status:SetText(FText(stateText))
                    status:SetColorAndOpacity({SpecifiedColor=active and amber or silver, ColorUseRule=0})
                end)
                if host then
                    label(728, y+28, 152, 11, white, function()
                        local row = sample(i)
                        return row and routeKinds[row.kind] or "—"
                    end, 1)
                else
                    omlAction("route_"..id, function()
                        if i == 1 and view.routes.preference == "sdr" then return "取消强制 [1]" end
                        return view.routes.preference == id and "已选为偏好" or ("选择 ["..id.."]")
                    end, 728, y+20, 152, 42, false, function()
                        local row = sample(i)
                        return ready() and row ~= nil and row.status == "ok" and view.routes.preference ~= id
                    end)
                end
            end
        end
        stripe(72, 468, 820, 1, subtleLine)
        label(72, 488, 820, 11, silver, "成功率为收到的回包数占发送数的比例。波动越小、成功率越高，线路越稳定。")
        if not host then
            label(72, 518, 400, 11, silver, "强制 SDR 会断开直连，仅走 Steam 官方中继节点防卡顿。")
            omlAction("route_sdr", function()
                return view.routes.preference == "sdr" and "已选强制 SDR" or "强制 SDR 中继 [F10]"
            end, 486, 530, 208, 44, false, function()
                local phase = view.routes.phase
                return view.routes.preference ~= "sdr" and (ready() or phase == "recovering" or phase == "checking")
            end)
            omlAction("route_auto", function()
                return view.routes.preference == "auto" and "已选自动" or "自动选择 [F8]"
            end, 710, 530, 182, 44, false, function()
                return view.routes.preference ~= "auto" and (view.routes.phase ~= nil or state.status == "recovering" or verifying())
            end)
        end
        view.message = label(72, 553, host and 820 or 400, 11, silver, "")
        cornerPill("back", "返回 [F9]", 160, 124, false)

    elseif page == "team" then
        view.seat = state.seat
        local host = view.seat == "host" and not view.waitingOwner
        picture("team-card", 0, 0, width, height, formStripBg)
        label(24, 18, 356, 15, white, function() return shorten(state.current.title, 16) end)
        label(384, 21, 200, 11, amber, function() return state.current.code.."   ·   "..teamSize() end, 2)
        stripe(24, 52, 560, 1, subtleLine)
        for i, seat in ipairs(seatOrder) do
            local y = 64 + (i-1)*60
            local color = seatColors[seat]
            local function member() return transport.seats[seat] end
            stripe(24, y, 560, 54, formStripBg)
            stripe(24, y, 3, 54, color)
            local badge = badgeTexture(world, seat)
            if valid(badge) then
                local icon = add("Image", 33, y+12, 30, 30)
                icon:SetBrushFromTexture(badge, false)
                icon:SetVisibility(3)
            else
                label(33, y+15, 30, 11, color, tostring(i), 1)
            end
            local nameLabel = label(70, y+15, 146, 12, color, "")
            local stateLabel = label(220, y+5, 172, 11, silver, "")
            local buildLabel = label(220, y+29, 84, 10, silver, "")
            local pingLabel = label(308, y+29, 76, 10, silver, "", 2)
            table.insert(view.updates, function()
                local m = member()
                local openSeat = seatAvailable(i)
                nameLabel:SetColorAndOpacity({SpecifiedColor=m and color or (openSeat and silver or dim), ColorUseRule=0})
                local empty = seat == state.seat and "正在验证…" or (openSeat and "等待加入" or "未开放")
                nameLabel:SetText(FText(m and shorten(m.name, m.name:find("[\128-\255]") and 8 or 12) or empty))
                if not m then
                    stateLabel:SetText(FText(""))
                    buildLabel:SetText(FText(""))
                    pingLabel:SetText(FText(""))
                    return
                end
                local ping = transport.seatPing(seat)
                stateLabel:SetText(FText(memberLocation(m, 7)))
                buildLabel:SetText(FText(supportedBuilds[m.build] or m.build))
                pingLabel:SetText(FText(ping and (ping .. " ms") or ""))
            end)
            if seat == state.seat then
                label(396, y+16, 178, 11, silver, host and "自己 · 房主" or "自己", 1)
            else
                local shortcut = Key[followKeys[i]] and (" ["..i.."]") or ""
                local move = omlAction("follow_"..seat, "", 396, y+9, 84, 36, false, function()
                    return followable(member()) and previewName(transport.members.self) ~= nil
                        and (not sameLevel(member()) or transport.session.teleport == true)
                end)
                local kickAct, hostTag
                if host then
                    kickAct = omlAction("kick_"..seat, "移出", 488, y+9, 84, 36, false, function()
                        return roomReady() and member() ~= nil
                    end)
                elseif seat == "host" and not view.waitingOwner then
                    hostTag = label(488, y+16, 84, 11, amber, "房主", 1)
                end
                table.insert(view.updates, function()
                    local m = member()
                    local occupied = m ~= nil
                    move.title:SetText(FText((sameLevel(m) and "传送" or "切关") .. shortcut))
                    setActionVisible(move, occupied)
                    setActionVisible(kickAct, occupied)
                    if hostTag then hostTag:SetVisibility(occupied and 3 or 1) end
                end)
            end
        end
        view.message = label(24, 312, 560, 10, silver, "")
        stripe(24, 344, 560, 1, subtleLine)
        if host then
            omlAction("settings", "联机设置", 24, 360, 178, 42, false)
            local travel = omlAction("teleport", "", 215, 360, 178, 42, false, roomReady)
            table.insert(view.updates, function()
                local allowed = state.current.teleport
                travel.title:SetText(FText("允许传送  " .. enabled(allowed)))
                travel.title:SetColorAndOpacity({SpecifiedColor=allowed and amber or silver, ColorUseRule=0})
            end)
            omlAction("leave", "退出房间", 406, 360, 178, 42, false)
        else
            omlAction("settings", "联机设置", 24, 360, 272, 42, false)
            omlAction("leave", "退出房间", 312, 360, 272, 42, false)
        end

    elseif page == "kick" then
        picture("modal-card", 0, 0, width, height, stripBg)
        label(66, 40, 568, 20, white, "移出队友")
        label(66, 76, 568, 11, silver, "房间成员管理  ·  " .. state.current.code)
        stripe(66, 112, 596, 1, ruleLine)
        stripe(66, 136, 596, 56, stripFocus)
        stripe(66, 136, 3, 56, amber)
        label(84, 151, 560, 14, amber, "确认将 "..shorten(state.challenge.name,18).." 移出房间？")
        label(66, 208, 568, 11, white, "对方会断开联机，之后可以手动重新加入。")
        view.message = label(66, 256, 568, 11, silver, "")
        cornerPill("confirm", "确认移出", 32, 136, true, roomReady)
        cornerPill("back", "取消", 180, 104, false)

    elseif page == "follow" then
        local member = state.challenge
        picture("modal-card", 0, 0, width, height, stripBg)
        label(66, 40, 568, 20, white, inMenu and "跟随队友进入关卡" or "切换到队友的关卡")
        label(66, 76, 568, 11, silver, shorten(member.name, 16) .. "  ·  " .. (supportedBuilds[member.build] or ("Build " .. member.build)))
        stripe(66, 112, 596, 1, ruleLine)
        label(66, 128, 590, 11, white, "目标关卡")
        stripe(66, 164, 596, 58, stripFocus)
        stripe(66, 164, 3, 58, amber)
        local destination = member.segment and memberLocation(member)
            or modes[member.mode] .. "  ·  " .. targetFull(member)
        label(84, 180, 560, 14, amber, destination)
        stripe(66, 246, 596, 40, formStripBg)
        view.message = label(80, 256, 568, 10, silver, "")
        cornerPill("confirm", inMenu and "确认跟随" or "确认切关 [Enter]", 32, 136, true)
        cornerPill("back", inMenu and "取消" or "取消 [Esc]", 180, 104, false)

    elseif page == "code" or page == "unlock" or page == "switch" then
        -- Centered Native Hexagon Terminal Card (704 x 344, left 24px is outer telemetry)
        local switching = page == "switch"
        local locked = page ~= "code" and state.challenge.locked
        local hasKeyIcon = page == "code" or not switching
        picture(hasKeyIcon and "code-card" or "modal-card", 0, 0, 704, 344, stripBg)
        local ox = 24
        local hx = hasKeyIcon and (ox + 132) or (ox + 42)
        if page ~= "code" then
            local room = state.challenge
            label(hx, 42, 500, 20, white, switching and "切换房间" or "输入房间密码")
            label(hx, 78, 500, 11, silver, shorten(room.title, 16) .. "  ·  房主 " .. shorten(room.name, 14))
            if not hasKeyIcon then stripe(ox + 42, 112, 596, 1, ruleLine) end
            label(ox + 42, 128, 300, 11, white, switching and ("离开 " .. state.current.code .. "，加入") or "加密房间验证")
            label(ox + 360, 128, 278, 11, amber, room.code, 2)

            stripe(ox + 42, 170, 596, 58, stripFocus)
            stripe(ox + 42, 170, 3, 58, amber)
            if locked then
                edit("password", "请输入房间密码（最多 32 位）", ox + 58, 182, 564, 38, 14, true)
            else
                label(ox + 58, 186, 564, 14, amber, modes[room.mode] .. "  ·  " .. targetFull(room))
            end
        else
            label(ox + 132, 42, 500, 20, white, "按房间码查找")
            label(ox + 132, 78, 510, 11, silver, "输入 GR- 开头的公开房间码，或点击右侧「粘贴」自动填入识别码")
            label(ox + 42, 128, 260, 11, white, "公开房间识别码")
            local codePreview = label(ox + 340, 128, 298, 11, amber, "GR - ------", 2)

            -- Prefix GR- box + 6 Segmented Character Cells + Paste Button
            stripe(ox + 42, 170, 76, 62, cellFilled)
            stripe(ox + 42, 230, 76, 2, amber)
            label(ox + 42, 184, 76, 17, amber, "GR-", 1)

            local cells = {}
            for ci = 1, 6 do
                local cx = ox + 128 + (ci - 1) * 66
                local bg = stripe(cx, 170, 56, 62, cellBg)
                local bar = stripe(cx, 230, 56, 2, ruleLine)
                local ch = label(cx, 181, 56, 20, white, "", 1)
                cells[ci] = {bg=bg, bar=bar, ch=ch}
            end

            -- Overlay transparent EditableTextBox across the 6 cells so typing & Ctrl+V work natively
            local codeBox = add("EditableTextBox", ox + 128, 170, 386, 62)
            styleTransparentEdit(codeBox, 16)
            pcall(function()
                codeBox.WidgetStyle.ForegroundColor = {SpecifiedColor=clear, ColorUseRule=0}
                codeBox.WidgetStyle.FocusedForegroundColor = {SpecifiedColor=clear, ColorUseRule=0}
            end)
            codeBox:SetHintText(FText(""))
            codeBox:SetRenderOpacity(0)
            view.fields.code = codeBox
            view.autoFocus = codeBox

            omlAction("pasteCode", "粘贴", ox+532, 180, 106, 42, false)

            view.syncCodeCells = function()
                local raw = trim(codeBox:GetText():ToString()):upper():gsub("^GR%-?", ""):gsub("[^%w]", "")
                local shown = raw:sub(1, 6)
                codePreview:SetText(FText("GR - " .. (shown ~= "" and shown or "------")))
                local activeIdx = math.min(6, #shown + 1)
                for ci = 1, 6 do
                    local c = shown:sub(ci, ci)
                    local cell = cells[ci]
                    cell.ch:SetText(FText(c))
                    local filled = c ~= ""
                    local isCursor = (#shown < 6 and ci == activeIdx) or (#shown >= 6 and ci == 6)
                    cell.bg:SetBrushColor(isCursor and stripFocus or (filled and cellFilled or cellBg))
                    cell.bar:SetBrushColor((filled or isCursor) and amber or ruleLine)
                end
            end
            table.insert(view.updates, view.syncCodeCells)
        end

        stripe(ox + 42, 250, 596, 40, stripBg)
        view.message = label(ox + 56, 260, 568, 10, silver, "")

        local title = switching and "确认切换" or locked and "确认加入" or "查找房间"
        cornerPill(page == "code" and "search" or "confirm", title, 32, 136, true, browsing)
        cornerPill("back", "返回", 180, 104, false)
        if locked then view.autoFocus = view.fields.password end

    elseif page == "room" then
        view.seat = state.seat
        local host = view.seat == "host" and not view.waitingOwner
        picture("room-card", 0, 0, width, height, stripBg)
        label(72, 30, 215, 10, amber, "// ACTIVE ROOM")
        label(72, 52, 530, 19, white, function() return state.current.title end)
        stripe(668, 26, 224, 56, tagBg)
        stripe(890, 26, 2, 56, amber)
        label(678, 30, 200, 10, silver, "当前房间号", 2)
        label(678, 49, 200, 16, amber, state.current.code, 2)

        omlAction("settings", "联机设置", 754, 90, 138, 34, false)
        omlAction("routes", "连接线路 [F9]", host and 458 or 606, 90, 138, 34, false,
            function() return state.seat ~= nil and not waitingOwner() end)
        if host then omlAction("edit", "房间设置", 606, 90, 138, 34, false, roomReady) end
        stripe(72, 132, 820, 1, ruleLine)
        label(72, 140, 235, 11, silver, function() return "房间成员    " .. teamSize() end)
        local followX = host and 702 or 782
        local pingX = followX - 92
        local buildX = pingX - 98
        local levelWidth = buildX - 338
        local pingLabels = {}
        label(328, 140, levelWidth, 11, silver, "当前关卡")
        label(buildX, 140, 88, 11, silver, "游戏版本", 1)
        label(pingX, 140, 76, 11, silver, "延迟", 1)
        view.seatCount = seatCount()
        local rowHeight = math.floor(172 / view.seatCount)
        for i = 1, view.seatCount do
            local seat = seatOrder[i]
            local top = 164 + (i-1)*rowHeight
            local y = top + math.floor((rowHeight - 43) / 2)
            local color = seatColors[seat]
            local function member()
                return transport.seats[seat]
            end
            stripe(72, top, 820, rowHeight - 4, formStripBg)
            stripe(72, top, 3, rowHeight - 4, color)
            local badge = badgeTexture(world, seat)
            if valid(badge) then
                local icon = add("Image", 77, y+3, 33, 33)
                icon:SetBrushFromTexture(badge, false)
                icon:SetVisibility(3)
            else
                label(77, y+9, 33, 11, color, tostring(i), true)
            end
            local role = seat == "host" and (view.waitingOwner and "待定" or "房主") or "队友"
            local roleLabel = label(114, y+9, 36, 11, color, role)
            local nameLabel = label(152, y+9, 166, 11, color, "")
            local levelLabel = label(328, y+9, levelWidth, 11, white, "")
            local buildLabel = label(buildX, y+9, 88, 11, silver, "", 1)
            pingLabels[seat] = label(pingX, y+9, 76, 11, silver, "", 1)
            local kickAct, followAct
            if seat == state.seat then
                label(782, y+9, 100, 11, silver, "自己", 1)
            else
                local title = Key[followKeys[i]] and ("跟随 [" .. i .. "]") or "跟随"
                if host then
                    kickAct = omlAction("kick_"..seat, "移出", 806, y+3, 76, 33, false, function()
                        return roomReady() and member() ~= nil
                    end)
                end
                followAct = omlAction("follow_" .. seat, title, followX, y+3, 95, 33, false, function()
                    return followable(member())
                end)
            end
            table.insert(view.updates, function()
                local m = member()
                local occupied = m ~= nil
                roleLabel:SetColorAndOpacity({SpecifiedColor=occupied and color or silver, ColorUseRule=0})
                if m then
                    nameLabel:SetColorAndOpacity({SpecifiedColor=color, ColorUseRule=0})
                    nameLabel:SetText(FText(shorten(m.name, m.name:find("[\128-\255]") and 9 or 15)))
                    levelLabel:SetColorAndOpacity({SpecifiedColor=white, ColorUseRule=0})
                    levelLabel:SetText(FText(memberLocation(m, host and 6 or 11)))
                    local me = transport.members.self
                    local build = supportedBuilds[m.build]
                    local mismatch = me and me.build ~= m.build
                    buildLabel:SetColorAndOpacity({SpecifiedColor=(mismatch or not build) and amber or silver, ColorUseRule=0})
                    buildLabel:SetText(FText(build and (build .. (mismatch and " · 不同" or "")) or m.build))
                else
                    local statusText
                    if seat == state.seat then
                        statusText = "正在验证…"
                    else
                        statusText = seatAvailable(i) and "等待加入" or "未开放"
                    end
                    nameLabel:SetColorAndOpacity({SpecifiedColor=statusText == "未开放" and dim or silver, ColorUseRule=0})
                    nameLabel:SetText(FText(statusText))
                    levelLabel:SetColorAndOpacity({SpecifiedColor=dim, ColorUseRule=0})
                    levelLabel:SetText(FText("—"))
                    buildLabel:SetColorAndOpacity({SpecifiedColor=dim, ColorUseRule=0})
                    buildLabel:SetText(FText("—"))
                end
                setActionVisible(followAct, occupied)
                setActionVisible(kickAct, occupied)
            end)
        end
        stripe(72, 342, 820, 34, formStripBg)
        label(88, 349, 130, 10, silver, "模式与关卡")
        label(180, 349, 696, 11, white, function() return modes[state.current.mode] .. "  ·  " .. targetFull(state.current) end, 2)

        stripe(72, 380, 820, 36, formStripBg)
        label(88, 388, 80, 10, silver, "房间规则")
        local ruleChips, paintRuleChips = makeChipBar(8, 385, 26, 10)
        view.ruleChips = ruleChips
        table.insert(view.updates, function()
            local r = state.current
            local mode = (state.preference or r).mode
            paintRuleChips(roomFeatureList(r, mode, true), 168, 882, false)
        end)

        stripe(72, 420, 820, 34, stripFocus)
        stripe(72, 420, 3, 34, amber)
        label(88, 427, 130, 10, silver, "连接状态")
        local connection = label(180, 427, 696, 11, amber, "", 2)
        -- The handshake RTT can belong to a different peer. Reuse the displayed live sample.
        function view.refreshLatency()
            view.latencyAt = os.clock()
            local peers, summary = 0, nil
            for seat, item in pairs(pingLabels) do
                local ping = transport.seatPing(seat)
                item:SetText(FText(ping and (ping .. " ms") or "—"))
                item:SetColorAndOpacity({SpecifiedColor=not ping and dim or (ping <= 60 and green or white), ColorUseRule=0})
                if seat ~= view.seat and transport.seats[seat] then
                    peers = peers + 1
                    if host or seat == "host" then summary = ping end
                end
            end
            if waitingOwner() or (host and peers ~= 1) then summary = nil end
            connection:SetText(FText(stage() .. (summary and ("  ·  " .. summary .. " ms") or "")))
        end
        table.insert(view.updates, view.refreshLatency)
        view.message = label(72, 462, 820, 10, silver, "")
        stripe(72, 493, 820, 1, subtleLine)
        local chatKey = settings.chatKey ~= "None" and settings.chatKey or settings.chatAlt
        local chatHint = chatKey ~= "None" and ("按 "..chatKey.." 和队友聊天") or "点击聊天按钮和队友聊天"
        local chatButton = chatKey ~= "None" and #chatKey <= 7 and ("聊天 ["..chatKey.."]") or "聊天"
        local chatFrom = label(72, 506, 165, 11, amber, "")
        local chatText = label(244, 506, 648, 11, white, "")
        table.insert(view.updates, function()
            local last = chat.history[#chat.history]
            chatFrom:SetColorAndOpacity({SpecifiedColor=last and seatColors[last.seat] or silver, ColorUseRule=0})
            chatFrom:SetText(FText(last and shorten(last.name, 10) or "房间聊天"))
            chatText:SetText(FText(last and shorten(last.text, 39) or
                (transport.members.peer and chatHint or "队友连接后可聊天")))
        end)
        omlAction("leave", "退出房间", 72, 548, 128, 40, false)
        if host then
            omlAction("invite", "Steam 邀请好友", 210, 548, 158, 40, false, function()
                return roomReady() and state.current.count < state.current.capacity
            end)
        end
        local browseX = host and 378 or 210
        omlAction("browse", "浏览房间 [F7]", browseX, 548, 536-browseX, 40, false, roomReady)
        omlAction("chat", chatButton, 546, 548, 138, 40, false, function()
            return transport.session.connected and transport.members.self ~= nil and transport.members.peer ~= nil
        end)
        local copyAct = omlAction("copyCode", "复制房间号", 694, 548, 178, 40, false)
        table.insert(view.updates, function()
            local copied = state.copiedUntil and os.clock() < state.copiedUntil
            copyAct.title:SetText(FText(copied and "已复制房间号" or "复制房间号"))
            copyAct.title:SetColorAndOpacity({SpecifiedColor=copied and amber or white, ColorUseRule=0})
        end)

        cornerPill("levels", "去选关", 32, 136, true, roomReady)
        cornerPill("home", "收起 [F6]", 180, 104, false)

    elseif page == "busy" then
        picture("busy-card", 0, 0, 704, 210, stripBg)
        label(66, 44, 568, 19, white, "多人联机")
        stripe(66, 86, 596, 1, subtleLine)
        label(66, 108, 568, 13, amber, stage)
        cornerPill("home", "返回", 180, 104, false)
    end

    view.fadeIn, view.fadeOut = lobbyUI.fades()
    widget:SetRenderOpacity(0)
    widget:SetVisibility(3)
    widget:AddToViewport(inMenu and 1100 or 1170)
    return view
end

local function hostLabel(cell, name)
    -- Use the actual font metrics, so short Latin names get the full column.
    local function fits(text)
        cell:SetText(FText(text))
        cell:ForceLayoutPrepass()
        return cell:GetDesiredSize().X <= 156
    end
    if fits(name) then return name end
    local low, high = 0, utf8.len(name)
    while low+1 < high do
        local mid = (low+high)//2
        if fits(shorten(name, mid)) then low = mid else high = mid end
    end
    return shorten(name, low)
end

local function drawRows()
    local first = state.index - (state.index-1)%pageSize
    for i, row in ipairs(panel.rows) do
        row.index = first+i-1
        local room = state.matches[row.index]
        local selected = state.index == row.index
        row.button:SetVisibility(room and 0 or 1)
        row.join:SetVisibility(room and 0 or 1)
        row.bar:SetVisibility(room and selected and 3 or 1)
        if room then
            local bg = selected and stripFocus or stripBg
            row.button:SetBackgroundColor(bg)
            row.join:SetBackgroundColor(bg)
            local full = room.count >= room.capacity
            row.join:SetIsEnabled(browsing() and not full)
            row.cells[1]:SetColorAndOpacity({SpecifiedColor=selected and amber or white, ColorUseRule=0})
            row.cells[4]:SetColorAndOpacity({SpecifiedColor=room.mode == "expert" and amber or white, ColorUseRule=0})
            row.cells[6]:SetColorAndOpacity({SpecifiedColor=(room.ping >= 0 and room.ping <= 45) and green or white, ColorUseRule=0})
            row.cells[7]:SetColorAndOpacity({SpecifiedColor=full and dim or (selected and amber or (room.locked and silver or white)), ColorUseRule=0})
            row.roomId = room.id
            local statusText = full and "已满" or (room.locked and "需密码" or (selected and "已选中" or "可加入"))
            local values = {
                shorten(room.title, 10),
                hostLabel(row.cells[2], room.name),
                target(room),
                modes[room.mode],
                sizeOf(room),
                room.ping >= 0 and (room.ping .. " ms") or "待测",
                statusText,
            }
            for j, cell in ipairs(row.cells) do cell:SetText(FText(values[j])) end
        end
        for _, cell in ipairs(row.cells) do cell:SetVisibility(room and 3 or 1) end
    end

    local selectedRoom = state.matches[state.index]
    panel.selectedRoomId = selectedRoom and selectedRoom.id
    local detailRoom = selectedRoom or state.current
    local detailMode = not selectedRoom and state.current and (state.preference or state.current).mode or nil
    if detailRoom then
        local effectiveMode = detailMode or detailRoom.mode
        if effectiveMode == "any" then effectiveMode = "classic" end
        local tagSpecs = {
            {modes[effectiveMode] .. "模式", white, ruleLine},
            {access[detailRoom.access] .. (detailRoom.locked and " · 需密码" or " · 免密"), detailRoom.locked and amber or white, detailRoom.locked and amber or subtleLine},
            {detailRoom.teleport and "允许传送" or "传送关闭", detailRoom.teleport and amber or silver, detailRoom.teleport and amber or subtleLine},
        }
        for ti, tv in ipairs(panel.pvTags) do
            local spec = tagSpecs[ti]
            tv.bg:SetVisibility(3)
            tv.bar:SetVisibility(3)
            tv.bar:SetBrushColor(spec[3])
            tv.label:SetVisibility(3)
            tv.label:SetText(FText(spec[1]))
            tv.label:SetColorAndOpacity({SpecifiedColor=spec[2], ColorUseRule=0})
        end
        panel.detailHeader:SetText(FText(selectedRoom and "选中房间详情" or "当前所在房间详情"))
        panel.detailEmptyBg:SetVisibility(1)
        panel.detailEmptyLbl:SetVisibility(1)
        panel.detailCodeBg:SetVisibility(3)
        panel.detailCodeBar:SetVisibility(3)
        panel.detailCodeVal:SetVisibility(3)
        panel.detailCodeVal:SetText(FText(detailRoom.code))
        panel.paintDetailChips(roomFeatureList(detailRoom, detailMode, false), 507, 1220, true)
    else
        for _, tv in ipairs(panel.pvTags) do
            tv.bg:SetVisibility(1)
            tv.bar:SetVisibility(1)
            tv.label:SetVisibility(1)
        end
        panel.detailHeader:SetText(FText("选中房间详情"))
        panel.detailCodeBg:SetVisibility(1)
        panel.detailCodeBar:SetVisibility(1)
        panel.detailCodeVal:SetVisibility(1)
        panel.paintDetailChips(nil, 507, 1220, true)
        panel.detailEmptyBg:SetVisibility(3)
        panel.detailEmptyLbl:SetVisibility(3)
    end

    if selectedRoom then
        local full = selectedRoom.count >= selectedRoom.capacity
        panel.pvCode:SetText(FText("ROOM // " .. selectedRoom.code))
        panel.pvTitle:SetText(FText(shorten(selectedRoom.title, 13)))
        panel.pvSub:SetText(FText("当前章节：" .. targetFull(selectedRoom) .. "  ·  房主 " .. shorten(selectedRoom.name, 20)))
        local pingStr = selectedRoom.ping >= 0 and (selectedRoom.ping .. " ms") or "待测"
        panel.pvStatus:SetText(FText(full and "房间已满" or (selectedRoom.locked and ("需密码 · " .. pingStr) or ("可加入 · " .. pingStr))))
        panel.pvStatus:SetColorAndOpacity({SpecifiedColor=full and warning or (selectedRoom.locked and amber or green), ColorUseRule=0})
    else
        panel.pvCode:SetText(FText("STEAM // LOBBY"))
        panel.pvTitle:SetText(FText(emptyMessage()))
        local detail = state.current and "你仍在 " .. state.current.code .. "，可随时返回当前房间"
            or "点击左侧「创建房间」发起合作，或等待公开房间上线"
        panel.pvSub:SetText(FText(state.query and "点击左侧「刷新列表」返回公开房间" or detail))
        panel.pvStatus:SetText(FText(""))
    end

    local empty = #state.matches == 0
    panel.empty:SetVisibility(empty and 3 or 1)
    if empty then panel.empty:SetText(FText(emptyMessage())) end
end

local function hint()
    if state.view ~= "settings" and waitingOwner() then
        if inMenu and state.view == "room" then return "确认期间可主动退出房间" end
        return authorityMessage()
    end
    if state.error then return state.error end
    if state.view == "room" and state.authorityUntil then return authorityMessage() end
    if state.view == "list" then
        local room = state.matches[state.index]
        if not browsing() then return stages[searchStatus()] or stage() end
        if state.current and not room then return "按 Esc 返回当前房间，或按 F7 刷新列表" end
        if not room then return state.query and "点击刷新列表返回公开房间" or "可以创建自己的房间，等待队友加入" end
        if room.count >= room.capacity then return room.code .. "    /    " .. room.title .. "    /    " .. reasons.full end
        if room.active then
            return "关卡进行中" .. (room.share and room.late and room.mode ~= "killrun" and "  ·  进入同一关卡后补齐本轮击杀" or "")
        end
        return state.current and "选择其他房间并确认切换后，才会离开当前房间" or ""
    elseif state.view == "settings" then return "F10 切换动画流畅度  /  聊天时 Enter 发送，Esc 取消"
    elseif state.view == "edit" then return "房间权限即时生效。若队友还在关卡中，同步规则将在全员返回主菜单后生效。"
    elseif state.view == "create" then
        if form.access ~= "public" then return "通过 Steam 邀请加入，队友需要先打开联机版游戏" end
        if form.share and form.late and form.mode ~= "killrun" then
            return "中途加入的队友进入同一关卡后，会自动补齐本轮击杀。"
        end
        return "可在主菜单选关或跟随队友。"
    elseif state.view == "follow" then
        if state.challenge.segment then
            return inMenu and "从队友所在分段的起点进入，需在本地解锁该关卡。"
                or "切关将结束本次挑战，从队友所在分段的起点进入，需在本地解锁该关卡。"
        end
        return inMenu and "从关卡起点进入，需在本地存档中解锁该关卡。" or "切关会结束本次挑战并从目标关卡起点开始，需在本地解锁。"
    elseif state.view == "switch" then return "确认后将退出当前房间。若加入失败，需重新加入原房间。"
    elseif state.view == "unlock" then return "房主  " .. shorten(state.challenge.name,20) .. "  ·  验证通过后直接建立 Steam P2P 连接"
    elseif state.view == "code" then return "仅好友与私人房间不公开检索，请直接通过 Steam 好友邀请加入"
    elseif state.view == "routes" then
        if state.status == "recovering" or verifying() then
            return state.seat ~= "host" and panel.routes.preference ~= "auto"
                and "等待房主确认连接，可切回自动选择" or "正在等待房主确认连接"
        end
        if not connectedToRoom() then return "队友连接后可测试线路" end
        if panel.routes.phase == "testing" then return "正在测量各条线路，请稍候" end
        return state.seat == "host" and "队友可在自己的线路页选择连接方式" or "线路偏好仅在本房间生效"
    elseif state.view == "room" then
        if state.status == "recovering" then return "正在等待 Steam 确认房主，可退出房间返回大厅" end
        if verifying() then return "正在验证连接，请等待房主确认" end
        if state.pending then return "已保存新规则，等待全员返回主菜单后生效" end
        if not inMenu then
            return transport.session.teleport and "同模式下可跨关、跨段切换，同段可传送至已站稳的队友身边"
                or "同模式下可跨关、跨段切换，房主尚未开启传送"
        end
        if state.copiedUntil and os.clock() < state.copiedUntil and state.current then
            return "已复制房间号 " .. state.current.code .. "，可直接粘贴发给队友"
        end
        if state.status == "playing" then
            local instruction = transport.session.hint or "请在游戏菜单选关，或跟随已进入关卡的队友"
            if state.current.share and state.current.late and state.current.active and state.current.mode ~= "killrun" then
                return instruction .. "。进入同一关卡后补齐本轮击杀"
            end
            return instruction
        end
        if state.status == "hosting" then
            if not state.current.late then return "进入关卡后停止接收新队员，请先等待队友加入" end
            if state.current.access ~= "public" then return "请通过 Steam 邀请队友，队友需要先打开联机版游戏" end
            return "将房间码发给队友，或通过 Steam 邀请好友"
        end
        return "请留在主菜单等待验证"
    end
    return ""
end

local function removePanel()
    if panel and valid(panel.widget) then panel.widget:RemoveFromParent() end
    panel = nil
end
local function menuSound(kind, automatic)
    if not entry or not valid(entry.soundManager) then return end
    -- A fast Steam reply may finish the same button press on the following frame.
    if automatic and entry.lastSound and os.clock() - entry.lastSound < 0.3 then return end
    local name = "SFX_menu_" .. kind .. "_Cue"
    local cue = StaticFindObject("/Game/Audio/FX/UI/MainMenu/" .. name .. "." .. name)
    if valid(cue) then
        entry.soundManager:PlayUISound(cue, kind ~= "click")
        entry.lastSound = os.clock()
    end
end

local function draw(fromInput)
    if not state.visible then return end
    local page = state.role == "self" and "busy" or state.view
    if not inMenu and page == "room" then page = "team" end
    local changed = panel and panel.page ~= page
    -- Keep the focused editor and its draft while the underlying room card changes.
    if transport.chatOpen and panel and page == "room" and panel.waitingOwner ~= waitingOwner() then
        panel.widget:SetVisibility(1)
        return
    end
    if not panel or changed or ((page == "room" or page == "team" or page == "routes") and panel.seat ~= state.seat)
        or ((page == "room" or page == "team") and panel.waitingOwner ~= waitingOwner())
        or (page == "room" and panel.seatCount ~= seatCount())
        or panel.roomCode ~= (state.current and state.current.code) then
        if changed then
            lobbyUI.hide(panel)
            panel = nil
        else
            removePanel()
        end
        local pc = (inMenu and menu or pauseMenu):GetOwningPlayer()
        if not valid(pc) then return end
        panel = createPanel(pc, page)
        if page == "routes" then refreshRoutes() end
    end
    if page == "list" then drawRows() end
    for _, update in ipairs(panel.updates) do update() end
    if panel.message then
        panel.message:SetColorAndOpacity({SpecifiedColor=state.error and warning or silver, ColorUseRule=0})
        panel.message:SetText(FText(hint()))
    end
    if not panel.shown and not lobbyUI.outgoing then lobbyUI.show(panel) end
    if changed and page ~= "busy" then
        menuSound(page == "list" and "leave" or "confirm", not fromInput)
    elseif fromInput then
        menuSound("click")
    end
    dirty = false
end

local function createEntry(row)
    local sample = menu.BtnSettings
    local sampleBox, sampleText = sample:GetParent(), sample:GetContent()
    -- Use this build's menu widgets without copying the Settings click delegate.
    local function make(original)
        local item = StaticConstructObject(original:GetClass(),menu.WidgetTree,0,0,0,nil,false,false,nil)
        assert(valid(item), "Could not create menu widget for " .. original:GetFullName())
        return item
    end
    local box = make(sampleBox)
    box:SetWidthOverride(sampleBox.WidthOverride)
    box:SetVisibility(sampleBox:GetVisibility())
    local button = make(sample)
    lobbyUI.style(button, sample)
    local label = make(sampleText)
    -- Keep Slate's Chinese fallback when the game switches language.
    label.Font.Size = sampleText.Font.Size
    label.Font.TypefaceFontName = sampleText.Font.TypefaceFontName
    label:SetText(FText("联机大厅"))
    label:SetColorAndOpacity(sampleText.ColorAndOpacity)
    label:SetJustification(sampleText.Justification)
    label:SetVisibility(sampleText:GetVisibility())
    button:SetContent(label)
    label.Slot:SetHorizontalAlignment(sampleText.Slot.HorizontalAlignment)
    label.Slot:SetVerticalAlignment(sampleText.Slot.VerticalAlignment)
    label.Slot:SetPadding(sampleText.Slot.Padding)
    box:SetContent(button)
    button.Slot:SetPadding(sample.Slot.Padding)
    button:Init(menu)
    return {box=box,button=button,row=row,soundManager=FindFirstOf("SoundManager")}
end

local function fitSubmenu(sub, scale, leftShift)
    if not valid(sub) then return end
    -- The native layout positions the left edge. Scale around that edge.
    local pivot = scale ~= 1 and sub.RenderTransformPivot.X * sub:GetDesiredSize().X or 0
    sub:SetRenderScale({X=scale,Y=1})
    sub:SetRenderTranslation({X=leftShift + (scale-1)*pivot,Y=0})
end

local function fitEntryRow()
    local row = entry.row
    local pc = menu:GetOwningPlayer()
    local layout = StaticFindObject("/Script/UMG.Default__WidgetLayoutLibrary")
    local dpi = layout:GetViewportScale(pc)
    local viewport = layout:GetViewportSize(pc)
    local desired = row:GetDesiredSize().X
    if viewport.X <= 0 or viewport.Y <= 0 or dpi <= 0 or desired <= 0 then return end
    local available, height = viewport.X / dpi, viewport.Y / dpi
    if entry.available == available and entry.height == height and entry.desired == desired then
        -- Wait until Slate has arranged the resized button before asking the
        -- newer blueprint to read its geometry. Normal opens do this natively.
        if entry.reposition then
            entry.reposition = nil
            if menu.VBoxButtonsGR:GetVisibility() == 0 then
                menu:RefreshSubMenuPosition(menu.BtnGhostrunner,menu.VBoxButtonsGR)
            elseif valid(menu.VBoxButtonsHEL) and menu.VBoxButtonsHEL:GetVisibility() == 0 then
                menu:RefreshSubMenuPosition(menu.BtnHEL,menu.VBoxButtonsHEL)
            end
        end
        return
    end
    entry.available, entry.height, entry.desired = available, height, desired
    -- Once the fill spacers shrink to zero, the excess width is entirely on the right.
    local scale = math.min(1, math.max(1,available-72) / desired)
    local offset = math.max(0,desired-available) * scale / 2
    row:SetRenderScale({X=scale,Y=1})
    row:SetRenderTranslation({X=-offset,Y=0})
    if valid(menu.VerBoxSubButtons) then
        -- Kill Run has a fixed, center-anchored four-button layout. Align the
        -- play column to the first button in the actual centered row.
        local sub = menu.VerBoxSubButtons
        local width = sub:GetDesiredSize().X
        local playWidth = menu.BtnPlay:GetParent():GetDesiredSize().X
        local originalLeft = sub.Slot:GetPosition().X - sub.Slot:GetAlignment().X * width
        local left = (playWidth - desired - width) * scale / 2
        fitSubmenu(sub,scale,left-originalLeft)
    elseif valid(menu.VBoxButtonsGR) then
        fitSubmenu(menu.VBoxButtonsGR,scale,0)
        fitSubmenu(menu.VBoxButtonsHEL,scale,0)
        entry.reposition = menu.State ~= 0
    end
end

local function firstMenuButton()
    if not valid(menu) then return end
    if valid(menu.BtnGhostrunner) then return menu.BtnGhostrunner end
    return menu.BtnPlay
end

local function syncEntry()
    local row = menu.HorBoxMainButtons
    if not valid(row) then return end
    local count = row:GetChildrenCount()
    if entry and valid(entry.box) and entry.count == count and row:GetChildIndex(entry.box) == count-2 then
        fitEntryRow()
        return
    end
    local right = row:GetChildAt(count-1)
    if not valid(right) or right:GetFName():ToString() ~= "BrdRight" then return end
    if not entry or not valid(entry.box) or not valid(entry.button) then entry = createEntry(row) end
    if row:GetChildIndex(entry.box) ~= count-2 then
        local size = {Value=right.Slot.Size.Value,SizeRule=right.Slot.Size.SizeRule}
        if row:HasChild(entry.box) then entry.box:RemoveFromParent() end
        local sampleSlot = menu.BtnSettings:GetParent().Slot
        local slot = row:AddChildToHorizontalBox(entry.box)
        slot:SetHorizontalAlignment(sampleSlot.HorizontalAlignment)
        slot:SetVerticalAlignment(sampleSlot.VerticalAlignment)
        slot:SetPadding(sampleSlot.Padding)
        right:RemoveFromParent()
        row:AddChildToHorizontalBox(right):SetSize(size)
    end
    local first = firstMenuButton()
    if valid(first) and valid(menu.BtnQuit) then
        entry.button:SetNavigationTargets(nil,first,nil,menu.BtnQuit)
        menu.BtnQuit:SetNavigationTarget(entry.button,1)
        first:SetNavigationTarget(entry.button,3)
    end
    entry.count = row:GetChildrenCount()
    menu.CanvasMainMenu:ForceLayoutPrepass()
    fitEntryRow()
end

local function closeLobby()
    lobbyUI.discard()
    lobbyUI.closing, lobbyUI.suspended = nil, nil
    requestOpen = false
    state.visible = false
    if chat then chat.close() end
    removePanel()
    state.previousPage, form = nil, creationForm
    if state.challenge or state.view == "create" or state.view == "edit" or state.view == "settings"
        or state.view == "code" or state.view == "routes" or (state.current and state.view == "list") then
        state.view, state.challenge, state.error = state.current and "room" or "list", nil, nil
    end
    if not entry or not entry.hidden then return end
    for _, item in ipairs(entry.hidden) do
        if valid(item.widget) then item.widget:SetVisibility(item.visibility) end
    end
    entry.hidden, entry.released = nil, nil
    if valid(menu) then
        menu:RegisterEvents(true)
        if inMenu and valid(entry.button) then
            local library = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary")
            -- The menu routes Enter to CurrButton. Slate focus on the lobby
            -- button would consume it even after the highlight has moved.
            library:SetInputMode_GameAndUIEx(menu:GetOwningPlayer(),nil,0,false)
            library:SetFocusToGameViewport()
            entry.button:Select(false)
        end
    end
end

-- Keep the menu unregistered until Slate has consumed the last Escape.
-- Subpage returns remain independent: two presses can still back out two levels.
function lobbyUI.leave(escape, after)
    if inMenu then
        lobbyUI.hide(panel)
        panel = nil
        if lobbyUI.outgoing or escape then
            lobbyUI.closing = {after=after, escape=escape}
            return
        end
    end
    local previous = state.view
    closeLobby()
    if after then after(previous) end
end

local function detachEntry()
    closeLobby()
    pauseMenu = nil
    if entry then
        local first = firstMenuButton()
        if valid(first) and valid(menu.BtnQuit) then
            menu.BtnQuit:SetNavigationTarget(first,1)
            first:SetNavigationTarget(menu.BtnQuit,3)
        end
        if valid(entry.box) then entry.box:RemoveFromParent() end
        if valid(entry.row) then
            entry.row:SetRenderScale({X=1,Y=1})
            entry.row:SetRenderTranslation({X=0,Y=0})
        end
        if valid(menu) then
            fitSubmenu(menu.VerBoxSubButtons,1,0)
            fitSubmenu(menu.VBoxButtonsGR,1,0)
            fitSubmenu(menu.VBoxButtonsHEL,1,0)
        end
    end
    entry, menu = nil, nil
end

local function submit(command)
    if not transport.command(command) then
        state.error = "操作未完成，请检查输入或等待 Steam 就绪"
        return false
    end
    if transport.changes(true) then needRead = not readChanges() end
    return true
end

local function searchRooms(query)
    if state.view == "room" and state.browse_status == "searching" then
        state.view = "list"
        return
    end
    if state.view ~= "list" or state.query ~= query then
        state.rooms, state.matches, state.index, state.filter = {}, {}, 1, "any"
    end
    state.view, state.query, state.error = "list", query, nil
    nextRefresh = os.clock() + 7
    if state.current then state.browse_status = "searching" end
    if not submit(query and ("find " .. query) or "refresh") and state.current then
        state.browse_status = "search_failed"
    end
end

local function openLobby()
    requestOpen = false
    state.visible = true
    if state.role ~= "self" and state.view == "list" and not state.query and browsing() then submit("refresh") end
    draw()
    if not panel then closeLobby() return end
    menuSound("confirm")
    entry.hidden = {}
    local function hide(widget)
        if not valid(widget) or not widget:IsVisible() then return end
        table.insert(entry.hidden,{widget=widget,visibility=widget:GetVisibility()})
        widget:SetVisibility(1)
    end
    menu:RegisterEvents(false)
    hide(menu.CanvasMainMenu)
    hide(FindFirstOf("BP_PanelLogo_C"))
    hide(FindFirstOf("BP_PanelPrompts_C"))
    local library = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary")
    library:SetInputMode_UIOnlyEx(menu:GetOwningPlayer(),panel.widget,0)
end

local function secretText(required)
    local text = panel.fields.password:GetText():ToString()
    if required and text == "" then state.error = "请输入房间密码"
    elseif text ~= trim(text) or text:find("%c") or utf8.len(text) > 32 then
        state.error = "密码最多 32 个字符，首尾不能有空格"
    else return text end
end
local function editRoom()
    local room = state.current
    if not room or not roomReady() or state.seat ~= "host" then return end
    local rules = state.pending or room
    local initial = state.preference or room
    form = {capacity=room.capacity, access=room.access, teleport=room.teleport,
        mode=initial.mode == "any" and "classic" or initial.mode, level=initial.level}
    for _, rule in ipairs(roomRules) do
        form[rule.key] = rules[rule.key] or not rule[form.mode]
    end
    state.view, state.error = "edit", nil
end

local function encodeRules(rules, allowTeleport, mode)
    local tags, flags = {}, {}
    for _, rule in ipairs(roomRules) do
        local on = rules[rule.key] and (not mode or rule[mode])
        if rule.tag then
            if on then table.insert(tags, rule.tag) end
        else
            table.insert(flags, on and "1" or "0")
        end
    end
    if allowTeleport then table.insert(tags, "teleport") end
    table.insert(tags, table.concat(flags, "|"))
    return table.concat(tags, "|")
end

local function toggleTeleport()
    local room = state.current
    if not room or state.seat ~= "host" or not roomReady() then return end
    -- The live map may differ from the starting level. Preserve queued rules verbatim.
    local start = state.preference or room
    local rules = encodeRules(state.pending or room, not room.teleport)
    submit(table.concat({"edit", room.capacity, start.mode, start.level, room.access, rules, room.title, "keep", ""}, "|"))
end

local function createRoom()
    local editing = state.view == "edit"
    if editing then
        if not state.current or state.seat ~= "host" or not roomReady() then return end
        if form.capacity < state.current.count then state.error = management.capacity return end
    end
    local title = trim(panel.fields.title:GetText():ToString())
    if title == "" or title:find("[|%c]") or utf8.len(title) > 18 then
        state.error = "房名需要 1 至 18 个字，不能包含竖线"
        return
    end
    local password = form.clearPassword and "" or secretText(false)
    if not password then return end
    local command = {editing and "edit" or "create",form.capacity,form.mode,form.level,form.access}
    table.insert(command, encodeRules(form, form.teleport, form.mode))
    table.insert(command,title)
    if editing then table.insert(command,form.clearPassword and "clear" or password ~= "" and "set" or "keep") end
    table.insert(command,password)
    if submit(table.concat(command,"|")) and not editing and panel and panel.fields.password then
        panel.fields.password:SetText(FText(""))
    end
end
local function joinRoom(room)
    local confirming = state.view == "unlock" or state.view == "switch"
    if confirming then
        local selected = state.matches[state.index]
        if not selected or selected.id ~= room.id or selected.code ~= room.code or selected.locked ~= room.locked
            or selected.name ~= room.name or selected.title ~= room.title or selected.mode ~= room.mode
            or selected.level ~= room.level or selected.capacity ~= room.capacity or selected.collisions ~= room.collisions
            or selected.access ~= room.access or selected.teleport ~= room.teleport or selected.late ~= room.late
            or selected.share ~= room.share or selected.pickups ~= room.pickups or selected.consoles ~= room.consoles
            or selected.panels ~= room.panels or selected.countdown ~= room.countdown or selected.timeballs ~= room.timeballs
            or (state.view == "switch") ~= (state.current ~= nil) then
            state.view, state.challenge, state.error = "list", nil, reasons.stale
            return
        end
        room = selected
    end
    if room.count >= room.capacity then
        state.view, state.challenge, state.error = "list", nil, reasons.full
        return
    end
    if not confirming and (state.current or room.locked) then
        state.view, state.challenge = state.current and "switch" or "unlock", room
        return
    end
    local command = (state.current and "switch " or "join ") .. room.id .. " " .. room.code
    if room.locked then
        local password = secretText(true)
        if not password then return end
        command = command .. "|" .. password
        panel.fields.password:SetText(FText(""))
    end
    submit(command)
end
local function searchCode()
    local code = trim(panel.fields.code:GetText():ToString()):upper():gsub("^GR%-", "")
    if not code:match("^%x%x%x%x%x%x$") then
        state.error = "请核对房间码，例如 GR-12AB34"
        return
    end
    searchRooms("GR-" .. code)
end
local campaignModes = {classic=0, expert=1}
local function followProblem(targetMember)
    local member = transport.seats[targetMember.seat]
    if not followable(member) or member.id ~= targetMember.id or member.identity ~= targetMember.identity
        or member.mode ~= targetMember.mode or member.level ~= targetMember.level
        or member.segment ~= targetMember.segment or member.build ~= targetMember.build then
        return "队友已离开或切换关卡，请返回房间重新选择"
    end
    local me = transport.members.self
    if not inMenu and not previewName(me) then return "正在识别当前关卡，请稍后再试" end
    if not inMenu and me.mode ~= member.mode then return "模式不同，请回到主菜单跟随队友" end
    if not supportedBuilds[member.build] or not supportedBuilds[me.build] then
        return "无法识别游戏 Build，请确认双方使用支持的游戏版本"
    end
    local session = transport.session
    if (session.mode ~= "any" and session.mode ~= member.mode)
        or (session.level ~= 0 and session.level ~= member.level) then
        return "队友的关卡与房间设置不符，请先进入房间指定的模式和关卡"
    end
end

local campaignRows = {"tutorial","tutorial_bis","01_01","01_02","01_03","01_04","01_05","01_05_boss",
    "02_01","02_02","02_03","02_03_boss","03_01","03_02","03_03","03_04","03_04_boss"}
local function checkedRow(member, game)
    local sequence, saves = FindFirstOf("LevelSequenceManager"), FindFirstOf("SaveGameManager")
    local save = valid(saves) and saves:GetSave()
    local mode = member.mode == "killrun" and 2 or campaignModes[member.mode]
    if not valid(game) or not valid(sequence) or not valid(save) or game:GetModeType() ~= mode or transport.loading then
        return nil, "当前无法切关，请稍后重试"
    end
    -- Use the original chapter for the selector and the exact sequence row for travel.
    local row = member.segment or (member.mode == "killrun" and string.format("KillRun_%02d",member.level)
        or campaignRows[member.level])
    local id = sequence:GetLevelId(row)
    if not id or id < 2 then return nil, "无法识别目标关卡，请返回队伍重新选择" end
    if not (save:HaveLevel(id,mode) or save:HavePartLevel(FName(row),mode)) then
        return nil, "本地存档尚未解锁目标关卡"
    end
    return row
end

local function switchInGame(member)
    local me = transport.members.self
    if not me or me.mode ~= member.mode or not previewName(me) or sameLevel(member) then
        state.error = "请先确认双方在相同模式的不同关卡"
        return
    end
    local game = FindFirstOf("GameManager")
    local row, problem = checkedRow(member, game)
    if not row or not valid(pauseMenu) then
        state.error = problem or "当前无法切关，请回到主菜单跟随队友"
        return
    end
    closeLobby()
    pauseMenu:Resume()
    game:TryLoadLevel(FName(row))
end

local function active(button)
    return valid(button) and button:IsVisible() and button:GetIsEnabled() and button:IsActive()
end

local function openLevels(follow)
    local group = menu.VBoxButtonsGR
    local legacy = not valid(group)
    if legacy then group = menu.VerBoxSubButtons end
    if not valid(group) or not group:IsVisible() then
        state.error = legacy and "先点击主菜单的「进行游戏」，再选择关卡" or "先点击主菜单的「幽灵行者」，再选择关卡"
        if not follow then
            closeLobby()
            transport.notice(state.error)
        end
        return
    end
    local mode = follow and follow.mode or state.current.mode
    local button = menu.BtnLevelSelect
    if mode == "killrun" then button = menu.BtnKillRun end
    if not active(button) then
        state.error = "当前存档尚未开放该入口，请在原游戏菜单中选关"
        return
    end
    local game = menu:GetOuter()
    if not valid(game) then
        state.error = "游戏模式尚未就绪，请稍后重试"
        return
    end
    local difficulty = campaignModes[mode]
    if difficulty then
        if mode == "expert" then
            local saves = FindFirstOf("SaveGameManager")
            if not valid(saves) or not valid(saves:GetOuter()) or saves:GetOuter():GetAddress() ~= game:GetAddress() then
                state.error = "存档尚未就绪，请稍后重试"
                return
            end
            if not saves:IsModeCompleted(campaignModes.classic) then
                state.error = "当前存档尚未解锁专家模式，请先通关主线"
                return
            end
        end
        -- The public build reads its mode directly. Kill Run opens PanelModeSelect first.
        if not legacy and game:GetModeType() ~= difficulty then game:SetModeType(difficulty, false) end
        if not legacy and game:GetModeType() ~= difficulty then
            state.error = "未能切换至" .. modes[mode] .. "模式，请在原游戏菜单中选关"
            return
        end
    end
    closeLobby()
    if mode == "killrun" then menu:KillRun() else menu:LevelSelect() end
    if legacy and difficulty then
        local chooser = FindFirstOf("PanelModeSelect")
        if not valid(chooser) or not chooser:IsVisible() or chooser:GetOuter():GetAddress() ~= game:GetAddress() then
            transport.notice("请在原游戏菜单中选择" .. modes[mode] .. "模式")
            return
        end
        local option = mode == "expert" and chooser.BtnModeHard or chooser.BtnModeNormal
        if not valid(option) or not option:GetIsEnabled() or not active(option.BtnMode) then
            transport.notice("当前存档尚未解锁目标模式")
            return
        end
        option.BtnMode:Select(false)
        if not valid(chooser.CurrButton) or chooser.CurrButton:GetAddress() ~= option.BtnMode:GetAddress() then
            transport.notice("请手动选择" .. modes[mode] .. "模式")
            return
        end
        chooser:Accept()
    end
    if follow then
        pendingFollow = {member=follow, session=transport.session, game=game, deadline=os.clock()+3}
    end
end

-- Let the game's own selector construct and gate each button from the local
-- save. Wait one layout pass after selection before checking the active row.
local function selectFollowLevel()
    local request = pendingFollow
    local member = request.member
    if transport.session ~= request.session or not valid(request.game) then return "房间已变更，请重新选择队友" end
    local problem = followProblem(member)
    if problem then return problem end
    if os.clock() > request.deadline then return "选关菜单尚未就绪，请手动选择关卡" end
    local race = member.mode == "killrun"
    local levels = FindFirstOf(race and "PanelKillRunLevelSelect" or "PanelLevelSelect")
    if not valid(levels) or not levels:IsVisible() or not levels:GetIsEnabled() then return end
    if levels:GetOuter():GetAddress() ~= request.game:GetAddress() then return end
    if request.game:GetModeType() ~= (race and 2 or campaignModes[member.mode]) then return end
    local list = levels.ScrlBoxLevelSelect
    if not valid(list) or list:GetChildrenCount() < member.level then return end
    local row = list:GetChildAt(member.level - 1)
    if not valid(row) then return end
    local button = race and row.BtnCurr or row.BtnLevel
    if race and not row.CanPlay then return "当前存档尚未解锁目标路线" end
    if not active(button) then return "当前存档尚未解锁目标关卡，请先在游戏中解锁" end
    if not request.button then
        button:Select(false)
        request.button = button:GetAddress()
        return
    end
    if button:GetAddress() ~= request.button or not valid(levels.CurrButton)
        or levels.CurrButton:GetAddress() ~= request.button then
        return "选中关卡已变化，请手动确认"
    end
    if race and (not levels.CanPlay or levels.CurrentLevel:ToString() ~= row.RawLevel:ToString()) then return end
    local image = race and row.ImgPreview or levels.ImgLvlPreview
    local sprite = valid(image) and image.Brush.ResourceObject
    if not valid(sprite) or sprite:GetFName():ToString() ~= previewName(member) then return end
    if member.segment then
        local destination, reason = checkedRow(member, request.game)
        if not destination then return reason end
        pendingFollow = nil
        request.game:TryLoadLevel(FName(destination))
        return
    end
    pendingFollow = nil
    levels:Accept()
end

local function advanceFollow()
    local ok, problem = pcall(selectFollowLevel)
    if ok and not problem then return end
    pendingFollow = nil
    if not ok then
        print("[GRC Lobby] Follow: " .. tostring(problem) .. "\n")
        problem = "选关菜单暂时不可用，请手动选择关卡"
    end
    state.error, dirty = problem, true
    transport.notice(problem)
end

local function actionForClick()
    for _, row in ipairs(panel.rows) do
        local room = state.matches[row.index]
        if room and room.id == row.roomId then
            if row.join:GetIsEnabled() and row.join:IsHovered() then
                state.index = row.index
                return "join"
            end
            if row.button:IsHovered() then return row.index end
        end
    end
    for key, action in pairs(panel.actions) do
        if action.button:GetIsEnabled() and action.button:IsHovered() then return key end
    end
end
local function openChat()
    if requestOpen == "settings" or lobbyUI.closing or lobbyUI.suspended or lobbyUI.outgoing or lobbyUI.blocked() then return end
    if not transport or transport.loading or transport.chatOpen or not transport.session.connected
        or transport.imeBusy(true) then return end
    local pc, roomPanel, nativePanel
    if inMenu then
        if not valid(menu) or not menu:IsInViewport() or not menu:IsVisible() then return end
        if state.visible then
            if state.view ~= "room" or not panel or panel.page ~= "room" or not valid(panel.widget) then return end
            roomPanel = panel
        elseif menu.State == 0 and valid(menu.CanvasMainMenu) and menu.CanvasMainMenu:IsVisible() then
            nativePanel = menu
        else
            return
        end
        pc = menu:GetOwningPlayer()
    else
        pc = FindFirstOf("PlayerControllerOML")
        if not valid(pc) then return end
        -- The summary stays in the viewport while hidden during normal play.
        local summary = FindFirstOf("PanelSummary")
        if valid(summary) and summary:IsInViewport() and summary:IsVisible() then
            nativePanel = summary
        else
            local gameplay = StaticFindObject("/Script/Engine.Default__GameplayStatics")
            if pc.bShowMouseCursor or not valid(gameplay) or gameplay:IsGamePaused(pc) then return end
        end
    end
    if nativePanel then
        if not nativePanel:GetIsEnabled() then return end
        local popup = FindFirstOf("BP_PanelMessage_C")
        if valid(popup) and popup:IsInViewport() and popup:IsVisible() and popup:IsMessageVisible() then return end
    end
    local opened = chat.open(pc, roomPanel, nativePanel)
    if roomPanel then
        if opened == false then
            state.error, dirty = "聊天框暂时无法打开，请重试", true
        elseif state.error then
            state.error, dirty = nil, true
        end
    elseif opened == false then
        transport.notice("聊天框暂时无法打开，请重试")
    end
end

-- UIOnly menus do not deliver every key to the PlayerController. Keep a
-- guarded menu callback for the selected keys, including legacy profiles.
local menuKeys = {}
local menuCodes = {SpaceBar="SPACE", ThumbMouseButton="XBUTTON_ONE", ThumbMouseButton2="XBUTTON_TWO",
    Delete="DEL", Insert="INS", Up="UP_ARROW", Down="DOWN_ARROW", Left="LEFT_ARROW", Right="RIGHT_ARROW",
    Semicolon="OEM_ONE", Slash="OEM_TWO", Tilde="OEM_THREE", LeftBracket="OEM_FOUR", Backslash="OEM_FIVE",
    RightBracket="OEM_SIX", Apostrophe="OEM_SEVEN", Comma="OEM_COMMA", Period="OEM_PERIOD",
    Hyphen="OEM_MINUS", Equals="OEM_PLUS"}
local function bindMenuChat(name)
    if name == "None" or menuKeys[name] then return end
    local code = menuCodes[name] or name:gsub("^NumPad", "Num"):gsub("(%l)(%u)", "%1_%2"):upper()
    local key = Key[code]
    if not key then return end
    menuKeys[name] = true
    RegisterKeyBind(key, function()
        if inMenu and transport and not transport.chatOpen and (settings.chatKey == name or settings.chatAlt == name) then
            ExecuteInGameThread(openChat)
        end
    end)
end
bindMenuChat(settings.chatKey)
bindMenuChat(settings.chatAlt)

local nativeSettings = dofile(folder.."Scripts/native_settings.lua")(valid, settings, profile, function(ok)
    bindMenuChat(settings.chatKey)
    bindMenuChat(settings.chatAlt)
    if not ok then
        transport.notice("设置保存失败，请检查本地文件权限")
    elseif diagnostics then
        diagnostics.clear()
    end
end, reportLobby)

local function pauseVisible()
    if not state.current or transport.loading or transport.chatOpen or not valid(transport.world) then return false end
    local gameplay = StaticFindObject("/Script/Engine.Default__GameplayStatics")
    if not valid(gameplay) or not gameplay:IsGamePaused(transport.world) then return false end
    if not valid(pauseMenu) or not pauseMenu:IsInViewport() then pauseMenu = FindFirstOf("PanelPauseMenu") end
    if not valid(pauseMenu) or not pauseMenu:IsInViewport() or not pauseMenu:IsVisible()
        or not pauseMenu:GetIsEnabled() or not valid(pauseMenu.BtnResume) or not pauseMenu.BtnResume:IsVisible() then return false end
    local popup = FindFirstOf("BP_PanelMessage_C")
    return not (valid(popup) and popup:IsInViewport() and popup:IsVisible() and popup:IsMessageVisible())
end

local function onAction(key)
    if transport and transport.chatOpen then
        if key == "escape" then chat.cancel() end
        return
    end
    if not inMenu and not pauseVisible() then closeLobby() return end
    local owner = inMenu and menu or pauseMenu
    if not panel or not valid(panel.widget) or not valid(owner) or not owner:IsVisible() then return end
    if not state.visible or lobbyUI.closing or lobbyUI.suspended or lobbyUI.blocked() then return end
    -- Allow another back step while fading, but never accept an invisible prompt.
    if not panel.shown and key ~= "escape" and key ~= "home" then return end
    local escape = key == "escape"
    local clicked = key == "click"
    if clicked then key = actionForClick() end
    if key == "confirm" and panel.fadeIn and panel.widget:IsAnimationPlaying(panel.fadeIn) then return end
    if (key == "routes" or state.view == "routes") and transport.imeBusy(true) then return end
    if key == "escape" then
        if not inMenu and state.view ~= "follow" then return end
        local subpage = state.view == "code" or state.view == "create" or state.challenge ~= nil
            or state.view == "settings" or state.view == "edit" or state.view == "routes"
        if state.current and state.view == "list" then key = "returnRoom"
        else key = subpage and "back" or "home" end
    end
    if key == "home" then
        menuSound("leave")
        lobbyUI.leave(escape)
        return
    end
    if state.view == "routes" then refreshRoutes() end
    if dirty then
        local previous = panel
        draw()
        if panel ~= previous then return end
    end
    if not key then return end
    local action = panel.actions[key]
    if action and not action.button:GetIsEnabled() and key ~= "join" then return end
    local feedback = clicked or (action and action.button:GetIsEnabled()) or
        (state.view == "list" and (key == "next" or key == "prev") and #state.matches > 1) or
        (type(key) == "number" and state.matches[key] ~= nil)
    if state.role == "self" then return
    elseif key == "settings" and action then
        if nativeSettings.available() then
            lobbyUI.leave(false, function(previous)
                if inMenu then state.view, requestOpen = previous, "settings" end
                nativeSettings.show(owner)
            end)
            return
        end
        state.previousPage, state.view, state.error = state.view, "settings", nil
    elseif key == "back" and state.view == "settings" then
        state.view, state.previousPage, state.error = state.previousPage or "list", nil, nil
    elseif key == "returnRoom" or (key == "back" and (state.view == "follow" or state.view == "edit"
        or state.view == "kick" or state.view == "routes")) then
        state.view, state.challenge, state.error, form = "room", nil, nil, creationForm
    elseif key == "back" then
        state.view, state.challenge, state.error = "list", nil, nil
    elseif state.view == "routes" then
        if not action then return end
        local choice = key:match("^route_(%w+)$")
        if not choice then return end
        state.error = nil
        if submit("route|" .. choice) then refreshRoutes()
        else state.error = "线路操作未完成，请稍后重新测试" end
    elseif state.view == "settings" then
        if not action or not action.setting then return end
        state.error = nil
        local saved, reason = changeSetting(action.setting, action.direction)
        if not saved then
            state.error = "设置保存失败，请检查本地文件权限"
            print("[GRC Lobby] Preferences: "..tostring(reason).."\n")
        elseif diagnostics then diagnostics.clear() end
    elseif state.view == "list" then
        state.error = nil
        local count, selected = #state.matches, state.matches[state.index]
        local directFilter = type(key) == "string" and key:match("^filter_(%a+)$")
        if type(key) == "number" and state.matches[key] then state.index = key
        elseif key == "create" and not state.current then
            form.teleport, state.view = false, key
        elseif key == "code" then state.view = key
        elseif directFilter and modes[directFilter] then
            state.filter = directFilter
            filterRooms()
        elseif key == "filter" then
            state.filter = nextMode[state.filter]
            filterRooms()
        elseif selected and (key == "next" or key == "prev") then
            state.index = (state.index - 1 + (key == "next" and 1 or -1)) % count + 1
        elseif selected and (key == "backPage" or key == "forwardPage") then
            local page = math.floor((state.index-1)/pageSize)
            state.index = ((page + (key == "forwardPage" and 1 or -1)) % math.ceil(count/pageSize)) * pageSize + 1
        elseif not browsing() then return
        elseif key == "refresh" then searchRooms()
        elseif key == "join" and selected then joinRoom(selected)
        elseif key == "quick" then
            local best, index = chooseQuick()
            if best then
                state.index = index
                joinRoom(best)
            end
        end
    elseif state.view == "create" or state.view == "edit" then
        state.error = nil
        local directMode = type(key) == "string" and key:match("^mode_(%a+)$")
        local directAccess = type(key) == "string" and key:match("^access_(%a+)$")
        if key == "teleport" or key == "clearPassword" then
            form[key] = not form[key]
        elseif key == "prev" or key == "next" then
            local step = key == "next" and 1 or -1
            form.capacity = 2 + (form.capacity - 2 + step) % 3
        elseif directMode and modes[directMode] then
            if form.mode ~= directMode then form.mode, form.level = directMode, 0 end
        elseif key == "mode" then form.mode, form.level = nextCreateMode[form.mode] or "classic", 0
        elseif (key == "lower" or key == "higher") and form.mode ~= "any" then
            form.level = (form.level + (key == "higher" and 1 or -1)) % (form.mode == "killrun" and 6 or 18)
        elseif directAccess and access[directAccess] then form.access = directAccess
        elseif key == "access" then form.access = nextAccess[form.access]
        elseif action and action.rule then
            form[key] = not form[key]
        elseif key == "publish" and (state.view == "edit" and roomReady() or browsing()) then createRoom() end
    elseif state.view == "room" then
        state.error = nil
        local follow = type(key) == "string" and key:match("^follow_(%w+)$")
        local kick = type(key) == "string" and key:match("^kick_(%w+)$")
        if key == "routes" and inMenu and action and state.seat then state.view = "routes"
        elseif key == "edit" and inMenu then editRoom()
        elseif key == "teleport" and not inMenu then toggleTeleport()
        elseif kick and state.seat == "host" and kick ~= state.seat and roomReady() then
            local member = transport.seats[kick]
            if member then state.view, state.challenge = "kick", member end
        elseif follow then
            local member = transport.seats[follow]
            if followable(member) then
                state.error = followProblem(member)
                if not state.error then
                    if not inMenu and sameLevel(member) then
                        local moved, message = transport.teleport(follow, member.id)
                        if moved then
                            closeLobby()
                            pauseMenu:Resume()
                            transport.notice(message)
                            return
                        end
                        state.error = message
                    else
                        -- The same member can move between segments during confirmation.
                        state.view, state.challenge = "follow", {}
                        for key, value in pairs(member) do state.challenge[key] = value end
                    end
                end
            end
        elseif (key == "browse" or key == "refresh") and roomReady() then searchRooms()
        elseif key == "leave" or (key == "invite" and action and state.seat == "host" and roomReady()) then
            state.copiedUntil = nil
            submit(key)
        elseif key == "copyCode" and state.current then
            if transport.copy and transport.copy(state.current.code) then
                state.copiedUntil = os.clock() + 2.5
            else
                state.error = "复制失败，请手动记录房间号 " .. state.current.code
            end
        elseif key == "chat" then openChat()
        elseif key == "levels" then openLevels() end
    elseif state.view == "kick" and key == "confirm" then
        local target = state.challenge
        local member = transport.seats[target.seat]
        if state.seat ~= "host" or target.seat == state.seat or not roomReady()
            or not member or member.id ~= target.id or member.identity ~= target.identity then
            state.error = management.stale_member
        else
            submit("kick|"..target.seat.."|"..target.id)
        end
    elseif state.view == "follow" and key == "confirm" then
        state.error = followProblem(state.challenge)
        if not state.error then
            if inMenu then openLevels(state.challenge) else switchInGame(state.challenge) end
        end
    elseif (state.view == "unlock" or state.view == "switch") and key == "confirm" and browsing() then
        state.error = nil
        joinRoom(state.challenge)
    elseif state.view == "code" then
        state.error = nil
        if key == "pasteCode" and panel.fields.code then
            local clip = transport.paste and transport.paste() or ""
            local upper = clip:upper()
            local parsed = upper:match("GR%-(%x%x%x%x%x%x)")
                or upper:match("GR(%x%x%x%x%x%x)")
                or upper:match("(%x%x%x%x%x%x)")
                or trim(upper):gsub("^GR%-?", ""):gsub("[^%x]", ""):sub(1, 6)
            if parsed and parsed ~= "" then
                panel.fields.code:SetText(FText(parsed))
                pcall(function() panel.fields.code:SetKeyboardFocus() end)
                if panel.syncCodeCells then panel.syncCodeCells() end
            else
                state.error = "剪贴板中未检测到有效的房间号"
            end
        elseif key == "search" and browsing() then
            searchCode()
        end
    end
    if not inMenu and not state.current then closeLobby() return end
    if state.visible and not lobbyUI.closing then draw(feedback) end
end

local function updateTitleCount()
    if panel and panel.titleCount and panel.fields.title then
        local len = utf8.len(trim(panel.fields.title:GetText():ToString())) or 0
        panel.titleCount:SetText(FText(string.format("%02d / 18 字", len)))
    end
end

local function refreshLobby()
    if not state.role or transport.loading then return end
    if state.authorityUntil and os.clock() >= state.authorityUntil then
        state.authorityUntil, dirty = nil, true
    end
    nativeSettings.update()
    if lobbyUI.closing or lobbyUI.suspended then return end
    if nativeSettings.open then
        if state.visible then closeLobby() end
        return
    end
    if state.visible and state.view == "routes" then refreshRoutes() end
    if not inMenu then
        if not pauseVisible() then
            if state.visible then closeLobby() end
            pauseMenu = nil
            return
        end
        if not state.visible then state.view, state.visible, dirty = "room", true, true end
        if not panel or not valid(panel.widget) or not panel.widget:IsInViewport() then panel = nil end
        if dirty or not panel then draw()
        elseif panel.page == "team" then
            for _, update in ipairs(panel.updates) do update() end
        end
        updateTitleCount()
        return
    end
    if pendingFollow then advanceFollow() end
    if not valid(menu) or not menu:IsInViewport() then
        if entry then detachEntry() end
        if os.clock() < nextFind then return end
        nextFind = os.clock()+0.75
        menu = FindFirstOf("BP_PanelStartMenu_C")
        if not valid(menu) or not menu:IsInViewport() then return end
    end
    if not menu:IsVisible() then return end
    if not state.visible then
        if transport.chatOpen or not menu.CanvasMainMenu:IsVisible() then return end
        if menu.State ~= 0 then
            if entry and valid(entry.row) then fitEntryRow() end
            return
        end
        syncEntry()
        if requestOpen and entry and not lobbyUI.blocked() then
            if requestOpen == "settings" then
                if not lobbyUI.releaseReady(entry) then return end
            elseif transport.chatKeyDown(true) then
                return
            end
            openLobby()
        end
        return
    end
    if state.view == "list" and state.role ~= "self" and state.query ~= "邀请" and
        browsing() and (state.current or state.query or #state.rooms > 0) and os.clock() >= nextRefresh then
        searchRooms(state.query)
    end
    if panel and (not valid(panel.widget) or not panel.widget:IsInViewport()) then panel = nil end
    if panel and state.view == "room" and transport.session.hint ~= panel.hint then
        panel.hint, dirty = transport.session.hint, true
    end
    if panel and state.copiedUntil and os.clock() >= state.copiedUntil then
        state.copiedUntil, dirty = nil, true
    end
    if panel and panel.syncCodeCells then panel.syncCodeCells() end
    updateTitleCount()
    if dirty or not panel then draw()
    elseif panel.page == "room" and transport.session.connected and os.clock() - panel.latencyAt >= 0.45 then
        panel.refreshLatency()
    end
end

local retryPanelAt = 0
local function updatePanel(fn, action)
    -- Back off automatic refreshes, but let a new click reopen the lobby immediately.
    if os.clock() < retryPanelAt and not requestOpen then return end
    local ok, err = pcall(fn, action)
    if ok then
        retryPanelAt = 0
        return
    end
    reportLobby("Panel " .. state.view .. ": " .. tostring(err))
    retryPanelAt = os.clock() + 1
    requestOpen = false
    local restored, reason = pcall(closeLobby)
    if not restored then reportLobby("Restore menu: " .. tostring(reason)) end
end
local function animatePanel()
    -- An original message can appear one frame after the menu received
    -- Cancel. Do not take focus, dismiss the dialog or lose the room draft.
    if inMenu and state.visible and not transport.chatOpen then
        if lobbyUI.blocked() then
            if not lobbyUI.suspended then
                lobbyUI.suspended = true
                lobbyUI.discard()
                if panel and valid(panel.widget) then panel.widget:SetVisibility(1) end
            end
            return
        elseif lobbyUI.suspended then
            lobbyUI.suspended = nil
            if panel and valid(panel.widget) then
                menu:RegisterEvents(false)
                lobbyUI.show(panel)
                dirty = true
            end
        end
    end
    local old = lobbyUI.outgoing
    if old then
        if valid(old.widget) and old.widget:IsAnimationPlaying(old.leaving) then return end
        lobbyUI.discard()
        if panel and valid(panel.widget) then lobbyUI.show(panel) end
    end
    local closing = lobbyUI.closing
    if closing then
        if closing.escape and not lobbyUI.releaseReady(closing) then return end
        -- The room may have ended during the fade. Capture the current
        -- destination only now, before closeLobby normalizes subpages.
        local previous = state.view
        closeLobby()
        if closing.after then closing.after(previous) end
        return
    end
    if not panel or not valid(panel.widget) or transport.chatOpen then return end
    if panel.native then
        local current = panel.widget.CurrButton
        local id = valid(current) and current:GetAddress()
        local active = panel.compound[id]
        if active ~= panel.highlight then
            local previous = panel.highlight
            if previous then previous.button:SetBackgroundColor(previous.color) end
            if active then active.button:SetBackgroundColor({R=1,G=1,B=1,A=0.22}) end
            panel.highlight = active
        end
    end
    if panel.previewStart then
        local t = math.min(1, (os.clock()-panel.previewStart)/0.12)
        panel.preview:SetRenderOpacity(t)
        if t >= 1 then panel.previewStart = nil end
    end
end

-- Defer rebuilding until Slate returns. Both F8 and a native click must
-- address the room that was displayed before a refresh could recycle its row.
function lobbyUI.dispatch(view, key, row)
    if not view then return end
    local index = row and row.index or state.index
    local roomId = row and row.roomId or view.selectedRoomId
    ExecuteInGameThread(function()
        if view ~= panel and key ~= "escape" then return end
        if row or key == "join" then
            local room = state.matches[index]
            if not room or room.id ~= roomId then return end
            if key == "join" then state.index = index end
        end
        updatePanel(onAction, key)
    end)
end

RegisterHook("/Script/Ghostrunner.ButtonOML:OnClick",function(context)
    if not transport or transport.chatOpen or lobbyUI.closing or lobbyUI.suspended then return end
    local id = context:get():GetAddress()
    if inMenu and entry and not state.visible and valid(entry.button) and id == entry.button:GetAddress() then
        requestOpen = requestOpen or "menu"
        return
    end
    local view = panel
    if not state.visible or not view or not view.native or not view.shown then return end
    for key, action in pairs(view.actions) do
        if action.button:GetAddress() == id and action.button:GetIsEnabled() and action.button:IsVisible() then
            lobbyUI.dispatch(view, key)
            return
        end
    end
    for _, row in ipairs(view.rows) do
        if row.join:GetAddress() == id and row.join:GetIsEnabled() then lobbyUI.dispatch(view, "join", row) return end
        if row.button:GetAddress() == id then lobbyUI.dispatch(view, row.index, row) return end
    end
end)

-- Use UE FKeys directly, including mouse buttons and alternate bindings.
local controller, inputKeys = nil, {}
local function pressed(name)
    if name == "None" then return false end
    local key = inputKeys[name]
    if not key then
        key = {KeyName=FName(name)}
        inputKeys[name] = key
    end
    return controller:WasInputKeyJustPressed(key)
end

local function shortcuts()
    if transport.loading or transport.chatOpen or nativeSettings.open or not transport.session.connected then return end
    if not valid(controller) then controller = FindFirstOf("PlayerControllerOML") end
    if not valid(controller) then return end
    if pressed(settings.chatKey) or pressed(settings.chatAlt) then
        openChat()
    elseif not inMenu and not state.visible and not controller.bShowMouseCursor
        and (pressed(settings.rallyKey) or pressed(settings.rallyAlt)) then
        transport.rally()
    end
end
RegisterKeyBind(Key.RETURN, function()
    if transport and transport.chatOpen then
        ExecuteInGameThread(function() if chat.send() then dirty = true end end)
    elseif state.visible and (state.view == "follow" or
        (inMenu and (state.view == "switch" or state.view == "unlock" or state.view == "kick"))) then
        local prompt = panel
        if prompt and prompt.shown then
            ExecuteInGameThread(function()
                if prompt == panel then updatePanel(onAction, "confirm") end
            end)
        end
    end
end)
local keys = {ESCAPE="escape", F6="home", F7="refresh", F8="join", F9="next", F10="prev", LEFT_MOUSE_BUTTON="click"}
local routeKeys = {F7="route_test", F8="route_auto", F9="back", F10="route_sdr"}
for i, seat in ipairs(seatOrder) do
    keys[followKeys[i]] = "follow_" .. seat
    routeKeys[followKeys[i]] = "route_" .. i
end
for code, action in pairs(keys) do
    if Key[code] then
        RegisterKeyBind(Key[code],function()
            -- A quick tap can start and end between two game ticks.
            if action == "escape" and requestOpen == "settings" and entry then
                entry.released = nil
            end
            if transport and transport.chatOpen then
                if action == "escape" then ExecuteInGameThread(chat.cancel) end
            elseif lobbyUI.closing then
                if action == "escape" then
                    lobbyUI.closing.escape, lobbyUI.closing.released = true, nil
                end
            elseif nativeSettings.open then
                if action == "click" or action == "next" or action == "prev" then
                    ExecuteInGameThread(function() nativeSettings.input(action) end)
                end
            elseif action == "click" and panel and panel.native then
                -- Native ButtonOML issues a single OnClick on release.
                return
            elseif action == "escape" and pendingFollow then
                pendingFollow = nil
            elseif inMenu and state.visible and state.view == "room" and code == "F9" then
                ExecuteInGameThread(function() updatePanel(onAction, "routes") end)
            elseif state.visible and state.view == "routes" and routeKeys[code] then
                ExecuteInGameThread(function() updatePanel(onAction, routeKeys[code]) end)
            elseif state.visible and state.view == "settings" and action == "next" then
                ExecuteInGameThread(function() updatePanel(onAction, "setting_outline") end)
            elseif state.visible and state.view == "settings" and action == "prev" then
                ExecuteInGameThread(function() updatePanel(onAction, "animation_next") end)
            elseif state.visible and action:sub(1,7) == "follow_" then
                if state.view == "room" then ExecuteInGameThread(function() updatePanel(onAction, action) end) end
            elseif state.visible and (inMenu or action == "click" or (state.view == "follow" and action == "escape")) then
                lobbyUI.dispatch(panel, action)
            end
        end)
    end
end

local frameDriven = EngineTickAvailable and type(LoopInGameThreadAfterFrames) == "function"
local newDiagnostics = dofile(folder .. "Scripts/diagnostics.lua")

if type(RegisterLoadMapPreHook) == "function" then
    RegisterLoadMapPreHook(function()
        inMenu, pendingFollow = false, nil
        controller = nil
        nativeSettings.reset()
        if diagnostics then
            diagnostics.clear()
            diagnostics = nil
        end
        if transport then
            transport.loading = true
            transport.hud.clear()
            transport.world = nil
            if transport.beforeLoad then transport.beforeLoad() end
            if transport.session.seat then transport.member("loading",0) end
            transport.report("away")
            -- The game thread may not tick again until the new map is loaded.
            if transport.session.connected then transport.flush(true) end
        end
        detachEntry()
    end)
end
if type(RegisterLoadMapPostHook) == "function" then
    RegisterLoadMapPostHook(function(_, worldParam)
        local world = worldParam and worldParam:get()
        inMenu = not valid(world) or world:GetFullName():find("/Game/Levels/MainMenu/",1,true) ~= nil
        menu, nextFind = nil, 0
        if transport and transport.afterLoad then transport.afterLoad(inMenu) end
        if not inMenu then diagnostics = newDiagnostics(world, frameDriven, settings) end
        if transport then
            transport.loading = false
            transport.world = world
            transport.generation = transport.generation+1
            if inMenu then
                if not waitingOwner() and transport.session.seat == "host" and not transport.session.connected
                    and state.current and state.current.count == 1 then
                    if transport.hostKills then transport.hostKills = {} end
                    resetPickups(transport.session)
                end
                if transport.session.seat then transport.member("menu",0) end
                transport.report("menu")
            end
        end
    end)
end
LoopInGameThreadWithDelay(160,function() updatePanel(refreshLobby) end)

-- The host is the only seat that sees the whole roster in one order. A load,
-- a missing seat or a player still in a level cannot end the shared campaign.
local function checkPartyMenu()
    local room = transport.session
    if not state.current then return end
    if room.progress and not transport.loading then
        for _, record in pairs(room.progress) do
            record.observe(room, transport.seats, state.current.count, waitingOwner())
        end
    end
    if waitingOwner() or room.seat ~= "host" or not room.connected or not (room.share or room.pickups) then return end
    local count, allMenu = 0, true
    for _, member in pairs(transport.seats) do
        if member.mode ~= "menu" and member.mode ~= "loading" then room.played = true end
        count = count + 1
        if member.mode ~= "menu" then allMenu = false end
    end
    if not allMenu or not room.played or not inMenu or transport.loading or not transport.seats.host
        or count ~= state.current.count or count < 2 then return end
    room.played = false
    if transport.hostKills then transport.hostKills = {} end
    resetPickups(room)
    room.killRound = (room.killRound or 0) + 1
    transport.partyRound = room.killRound
    room.pendingReset = {}
    for i = 2, #seatOrder do
        local member = transport.seats[seatOrder[i]]
        if member then room.pendingReset[i] = member.id end
    end
end

local function sendPartyReset(room)
    if room.retryReset and os.clock() < room.retryReset then return end
    for i, id in pairs(room.pendingReset) do
        local member = transport.seats[seatOrder[i]]
        if not member or member.id ~= id or transport.command("world|T1 "..i.." killreset "..room.killRound) then
            room.pendingReset[i] = nil
        end
    end
    if next(room.pendingReset) then room.retryReset = os.clock() + 0.25
    else room.pendingReset, room.retryReset = nil, nil end
end

local function applyPartyReset(room, round)
    if round <= (room.killRound or 0) then return end
    resetPickups(room)
    room.killRound, transport.partyRound = round, round
end

local function worldEvent(seat, payload)
    local room = transport.session
    local puzzle = payload:match("^T1 [1-4] (%w+) ")
    local record = room.progress and room.progress[puzzle]
    if record then
        local departed = departingProgress and departingProgress[record]
        record.receive(room, transport.seats, seat, payload, waitingOwner(), departed)
        return
    end
    local target, round = payload:match("^T1 ([234]) killreset ([1-9]%d*)$")
    if not target then return transport.interaction(seat, payload) end
    if seat ~= "host" or not room.connected or not (room.share or room.pickups)
        or seatOrder[tonumber(target)] ~= room.seat or #round > 9 then return end
    local n = tonumber(round)
    if not waitingOwner() then return applyPartyReset(room, n) end
    local owner = transport.seats.host
    local held = room.heldReset
    if owner and owner.identity and (not held or held.owner ~= owner.identity or n > held.round) then
        room.heldReset = {round=n, owner=owner.identity}
    end
end

local function startGame()
    if poll(true) then return end
    local scripts = folder .. "Scripts/"
    local function roomInfo()
        if state.current then return state.current.code, teamSize() end
    end
    local function context(event)
        local seat = event.seat
        local member = transport.seats[seat]
        if event.kind == "level" and member then
            local location = memberLocation(member, 12)
            local ping = transport.seatPing(seat)
            if ping then return location .. " · 延迟 " .. ping .. " ms" end
            return location
        end
        local number = seat == "host" and "1" or seat == "join" and "2" or seat
        local position = number and number .. " 号席位"
        if event.kind == "disconnect" then
            return position and position .. " · 正在尝试恢复连接" or "正在尝试恢复连接"
        end
        if state.current then
            return (position or state.current.code) .. " · 当前人数 " .. teamSize()
        end
        return position
    end
    local hud = dofile(scripts .. "teammate_umg.lua")(folder:sub(1,-2), seatColors, seatOrder, settings, context, importTexture)
    transport = openTransport(hud)
    transport.importTexture = importTexture
    transport.settings = settings
    local run = string.format("%08x%08x", math.random(0, 0xffffffff), math.random(0, 0xffffffff))
    chat = dofile(scripts .. "chat.lua")(transport, seatColors, styleTransparentEdit, shorten, target, badgeTexture, uiTexture, roomInfo)
    local gameplayTick = assert(loadfile(scripts .. "main.lua"))(folder:sub(1,-2), scripts, run, "e688bfe4b8bb", transport)
    local finished = false
    local function networkTick()
        local tickStart = diagnostics and os.clock()
        if not finished then finished = poll(true) == true end
        local changed = transport.changes(true) or needRead
        if changed then needRead = not readChanges() end
        if not needRead then
            while true do
                local line = transport.roomEvent()
                if not line then break end
                local seat, payload = line:match("^world|(%w+)|(.+)$")
                if seat then
                    worldEvent(seat, payload)
                else
                    local event = chat.event(line, state.seat)
                    if event and not waitingOwner() then hud.notice(event) end
                    if line:match("^info|") or line:match("^clear|") then
                        -- Resolve new members before this frame can expose a follow action.
                        transport.rosterChanged = true
                        checkPartyMenu()
                    end
                    dirty = true
                end
            end
            if changed then checkPartyMenu() end
            -- Process the full roster first. A replacement in seat 1 must
            -- never inherit an outstanding reset from the previous host.
            local room = transport.session
            if not waitingOwner() and room.heldReset then
                local held, owner = room.heldReset, transport.seats.host
                room.heldReset = nil
                if room.connected and owner and owner.identity == held.owner then
                    applyPartyReset(room, held.round)
                end
            end
            if not waitingOwner() and room.pendingReset then sendPartyReset(room) end
            if room.progress and state.current and not waitingOwner() and not transport.loading then
                local now = os.clock()
                for _, record in pairs(room.progress) do
                    record.update(room, transport.seats, state.current.count, now)
                end
            end
        end
        departingProgress = nil
        transport.retry()
        shortcuts()
        if gameplayTick then gameplayTick() end
        transport.rosterChanged = nil
        if transport.segmentsChanged then
            transport.segmentsChanged, dirty = nil, true
        end
        if not finished then transport.flush(true) end
        chat.update(state.visible or inMenu and not valid(menu), state.motion)
        hud.update(transport, state.motion)
        if nativeSettings.open then updatePanel(nativeSettings.update) end
        if requestOpen == "settings" and not nativeSettings.open then updatePanel(lobbyUI.holdMenu) end
        if panel and panel.syncCodeCells then updatePanel(panel.syncCodeCells) end
        if state.visible or lobbyUI.outgoing or lobbyUI.closing then updatePanel(animatePanel) end
        if tickStart and diagnostics then diagnostics.update(tickStart, transport) end
    end
    if frameDriven then LoopInGameThreadAfterFrames(1,networkTick)
    else LoopInGameThreadWithDelay(10,networkTick) end
end
ExecuteInGameThread(function()
    local ok, reason = pcall(startGame)
    if not ok then
        local log = assert(io.open(folder .. "result.log", "ab"))
        log:write("status=gameplay_setup_failed\nresult=FAIL\nprobe_finished=1\n")
        log:close()
        error(reason)
    end
end)
