-- One profile per Windows user, shared across launch tokens and package upgrades.
local defaults = {
    names=true, distance=true, icons=true, edge=true, radar=true, rally=true, outline=false, hideNear=false,
    coordinates=false, performance=true, network=true, hideFarNames=false, animation=2,
    chatKey="U", chatAlt="None", rallyKey="V", rallyAlt="None",
}
local options = {
    {"names","队友名字"}, {"distance","队友距离"}, {"icons","队友图标"},
    {"edge","屏幕边缘指引"}, {"radar","雷达队友"}, {"rally","会合点"},
    {"outline","队友穿墙轮廓 [F9]"}, {"hideNear","近距离隐藏队友模型"},
    {"coordinates","坐标"}, {"performance","帧率与性能"}, {"network","网络指标"},
    {"hideFarNames","远距离隐藏队友名字"},
    {"animation","动画流畅度 [F10]"},
}
local bindings = {
    {action="GRCChat", title="联机聊天", primary="chatKey", secondary="chatAlt"},
    {action="GRCRally", title="标记会合点", primary="rallyKey", secondary="rallyAlt"},
}

local function decode(key, value)
    if key == "animation" then
        if value == "1" or value == "2" or value == "3" then return tonumber(value) end
    elseif type(defaults[key]) == "string" then
        -- UE FKey names (including None for a deliberately cleared slot).
        if #value <= 64 and value:match("^[%w_]+$") then return value end
    elseif type(defaults[key]) == "boolean" then
        if value == "1" then return true end
        if value == "0" then return false end
    end
end

return function(directory)
    local path = directory .. "/preferences.ini"
    local values = {}
    for key, value in pairs(defaults) do values[key] = value end
    local input, problem, code = io.open(path, "r")
    if not input and code == 2 then input, problem, code = io.open(path..".bak", "r") end
    if input then
        for line in input:lines() do
            local key, value = line:match("^(%w+)=(.+)$")
            local parsed = decode(key, value)
            if parsed ~= nil then values[key] = parsed end
        end
        input:close()
    elseif code ~= 2 then
        print("[GhostrunnerCoop] Settings read: "..tostring(problem).."\n")
    end

    local function save(candidate)
        local tmp, backup = path..".tmp", path..".bak"
        local out, err = io.open(tmp, "w")
        if not out then return nil, err end
        for key in pairs(defaults) do
            local value = candidate[key]
            if type(value) == "boolean" then value = value and "1" or "0" end
            local ok, reason = out:write(key, "=", value, "\n")
            if not ok then out:close() return nil, reason end
        end
        local flushed, why = out:close()
        if not flushed then return nil, why end
        -- Windows rename cannot replace an existing file. Retain the last good copy.
        local previous = io.open(path, "r")
        if previous then
            previous:close()
            local removed, reason, errno = os.remove(backup)
            if not removed and errno ~= 2 then return nil, reason end
            local moved, moveError = os.rename(path, backup)
            if not moved then return nil, moveError end
        end
        local ok, reason = os.rename(tmp, path)
        if not ok and previous then
            local restored, restoreError = os.rename(backup, path)
            if not restored then return nil, restoreError end
        end
        return ok, reason
    end

    -- The native Apply button can commit several rows together. Publish the
    -- new snapshot to gameplay only after the complete file has been replaced.
    local function apply(candidate)
        for key in pairs(defaults) do
            local value = candidate[key]
            if type(value) == "boolean" then value = value and "1" or "0" end
            if decode(key, tostring(value)) ~= candidate[key] or candidate[key] == nil then
                return nil, "Invalid preference: "..key
            end
        end
        local ok, message = save(candidate)
        if not ok then return nil, message end
        for key in pairs(defaults) do values[key] = candidate[key] end
        return true
    end

    local function change(key, direction)
        local previous = values[key]
        if key == "animation" then
            values.animation = 1 + (previous - 1 + direction) % 3
        elseif type(previous) == "boolean" then
            values[key] = not previous
        else
            return nil, "Unknown preference"
        end
        local ok, message = save(values)
        if not ok then values[key] = previous end
        return ok, message
    end
    return values, change, {options=options, bindings=bindings, defaults=defaults, apply=apply}
end
