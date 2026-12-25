local function peerKey(visit)
    return visit and (visit:match("^(.*)_%d+$") or visit)
end

return function()
    local scope, peer, lastSeen, seenVisit, notice
    local ping, lastPing, pingPeer
    local function clear()
        scope, peer, lastSeen, seenVisit, notice = nil, nil, nil, nil, nil
        ping, lastPing, pingPeer = nil, nil, nil
    end

    local function setPing(now, level, nextPing, visit)
        local sender = peerKey(visit)
        if level ~= scope or sender ~= peer or (sender == pingPeer and lastPing and nextPing.id <= lastPing) then return end
        ping, lastPing, pingPeer = {
            x = nextPing.x, y = nextPing.y, z = nextPing.z,
            untilAt = now + math.min(nextPing.remaining, 10),
        }, nextPing.id, sender
    end

    local function update(now, view)
        if view.scope and (now < (lastSeen or now) or scope ~= view.scope
            or view.otherScope and view.otherScope ~= view.scope) then
            clear()
        end
        if not view.ready then
            if view.scope and lastSeen and now - lastSeen > 4 then clear() end
            return {}
        end
        local sender = peerKey(view.peer)
        local joined = scope ~= view.scope or peer ~= sender or
            seenVisit and view.peer ~= seenVisit and now - lastSeen > 4
        if joined then
            -- The overlay passes toast.text through unchanged. Keep a stable event
            -- for the whole visit, even if Steam supplies the nickname later.
            notice = {untilAt = now + 5, text = {kind="level", name=view.nickname,
                action=view.resident and "已进入当前关卡" or "已与你会合"}}
        end
        scope, peer, lastSeen, seenVisit = view.scope, sender, now, view.peer
        if ping then
            local p = view.location
            if pingPeer ~= sender or now >= ping.untilAt or p and
                (ping.x - p.x)^2 + (ping.y - p.y)^2 + (ping.z - p.z)^2 <= 200^2 then ping = nil end
        end
        local mode
        if view.onscreen ~= nil then mode = view.onscreen and "name" or "edge" end
        local height = view.height and (view.height >= 3 and "up" or view.height <= -3 and "down")
        if notice and now >= notice.untilAt then notice = nil end
        if notice then notice.text.name = view.nickname end
        return {joined = not not joined, mode = mode, height = height, toast = notice, ping = ping}
    end
    return {update = update, setPing = setPing}
end
