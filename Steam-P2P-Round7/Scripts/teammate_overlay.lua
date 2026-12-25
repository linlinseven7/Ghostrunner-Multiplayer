local function valid(object)
    return object and object.IsValid and object:IsValid()
end

local function vector(rot)
    local pitch, yaw, roll = math.rad(rot.Pitch), math.rad(rot.Yaw), math.rad(rot.Roll)
    local cp, sp = math.cos(pitch), math.sin(pitch)
    local cy, sy = math.cos(yaw), math.sin(yaw)
    local cr, sr = math.cos(roll), math.sin(roll)
    return {cp * cy, cp * sy, sp},
        {sr * sp * cy - cr * sy, sr * sp * sy + cr * cy, -sr * cp},
        {-cr * sp * cy - sr * sy, -cr * sp * sy + sr * cy, cr * cp}
end

local function dot(v, x, y, z)
    return v[1] * x + v[2] * y + v[3] * z
end

return function(hud, remoteSeat, options)
    options = options or {edge=true, rally=true, distance=true, names=true, icons=true}
    local nextUpdate = -1
    local onEdge, enabled = false, false
    local edgeSide, compact = 1, false

    local function hide()
        if enabled then hud.set(remoteSeat, nil) end
        onEdge, enabled = false, false
    end

    local function clear()
        hide()
        edgeSide, nextUpdate, compact = 1, -1, false
    end

    local function update(pc, pose, location, now, describe, toast, ping, anchor, raise, ownPing, sessionFrame, deferOnscreen, rig)
        if now < nextUpdate then return onEdge end
        local interval = remoteSeat and onEdge and 1 / 40 or 1 / 60
        local phase = math.max(nextUpdate, now - interval)
        nextUpdate = phase + (math.floor((now - phase) / interval) + 1) * interval
        onEdge = false
        if not options.rally then ping, ownPing = nil, nil end
        local drawOutline = options.outline and remoteSeat and rig
        if not options.edge and not ping and not ownPing and not toast and raise and not drawOutline then return hide() end
        local view = sessionFrame and sessionFrame.camera
        if not hud then return end
        local width, height, dpi = hud.viewport(pc)
        if not width then return hide() end
        -- All lanes see the same local camera at this render time. Store only numbers.
        if not view or view.time ~= now then
            local camera = pc.PlayerCameraManager
            if not valid(camera) then return hide() end
            local eye = camera:GetCameraLocation()
            view = {time=now, x=eye.X, y=eye.Y, z=eye.Z}
            view.forward, view.right, view.up = vector(camera:GetCameraRotation())
            view.tangent = math.tan(math.rad(camera:GetFOVAngle()) / 2)
            if sessionFrame then sessionFrame.camera = view end
        end
        local forward, right, up, tangent = view.forward, view.right, view.up, view.tangent
        if tangent <= 0 then return hide() end
        local vertical = tangent * height / width
        local function project(x, y, z)
            -- The game widens the horizontal FOV on ultrawide displays.
            -- Use its actual pixel projection before deciding to hide a head plate.
            if pc.ProjectWorldLocationToScreen then
                local screen = {}
                if pc:ProjectWorldLocationToScreen({X=x, Y=y, Z=z}, screen, false) then
                    local sx, sy = screen.X / width, screen.Y / height
                    return sx, sy, true, sx*2-1, sy*2-1
                end
            end
            -- Behind the camera the engine returns no point. Keep a direction for the arrow.
            x, y, z = x - view.x, y - view.y, z - view.z
            local depth = dot(forward, x, y, z)
            local horizontal, altitude = dot(right, x, y, z), -dot(up, x, y, z)
            local denominator = math.max(math.abs(depth), 1)
            local dx, dy = horizontal / (denominator * tangent), altitude / (denominator * vertical)
            return 0.5 + dx / 2, 0.5 + dy / 2, depth > 1, dx, dy
        end

        local outline = drawOutline and hud.outline(remoteSeat, pc, rig, view, width, height)
        local function locate(x, y, z, offset)
            local sx, sy, front, dx, dy = project(x, y, z)
            local top = 0.075
            if front and offset then
                -- Match the screen-space widget pivot, including the game's DPI scaling.
                if outline then
                    -- Keep the 48-unit plate while it still fits above the helmet.
                    offset = math.max(offset, math.ceil((sy*height - outline.helmet.top)/dpi) + 24)
                    top = 24*dpi/height
                end
                if sy <= 1 then
                    local shift = offset * dpi / height
                    sy, dy = sy - shift, dy - 2 * shift
                end
            end
            local inFrame = front and sx >= 0.045 and sx <= 0.955 and sy >= top and sy <= 0.925
            if inFrame then return sx, sy, true, 0, 0, offset end
            if not front and math.abs(dx) < 0.16 then dx = 0.16 * edgeSide end
            if dx ~= 0 then edgeSide = dx > 0 and 1 or -1 end
            return sx, sy, false, dx, dy, offset
        end

        local crouched = pose.action == "crouch" or pose.action == "slide"
        local x, y, onscreen, ax, ay, plateRaise
        if anchor and raise then x, y, onscreen, ax, ay, plateRaise = locate(anchor.X, anchor.Y, anchor.Z, raise)
        elseif anchor then x, y, onscreen, ax, ay = locate(anchor.X, anchor.Y, anchor.Z + 25)
        else x, y, onscreen, ax, ay = locate(pose.x, pose.y, pose.z + (crouched and 42 or 100)) end
        local function point(value)
            if not value then return end
            local px, py, visible, dx, dy = locate(value.x, value.y, value.z)
            if not visible then
                -- Flags need clearance for the caption below them.
                local scale = math.max(math.abs(dx) / 0.88, math.abs(dy) / 0.78, 0.001)
                px, py = 0.5 + dx / (2 * scale), 0.5 + dy / (2 * scale)
            end
            return {x=px, y=py, label=value.label}
        end

        local function draw(nativeReady)
            local marker
            if (onscreen and not nativeReady and (options.names or options.distance or options.icons))
                or (not onscreen and options.edge) then
                local dx, dy, dz = pose.x - location.X, pose.y - location.Y, pose.z - location.Z
                local distance = math.sqrt(dx * dx + dy * dy + dz * dz)
                marker = describe(now, onscreen, distance, dz)
                if marker then
                    if onscreen then
                        marker.x, marker.y = x, y
                        -- Match the native plate while the world widget is loading.
                        if pose.action == "death" or options.hideFarNames == false or distance <= 3300 then
                            compact = false
                        elseif distance >= 3600 then
                            compact = true
                        end
                        if not options.names or compact then marker.label = options.distance and marker.distance or nil end
                    else
                        local angle = math.atan(ay * height, ax * width)
                        marker.dx, marker.dy = math.cos(angle), math.sin(angle)
                    end
                end
            end
            -- A native nameplate near the border can share an edge with another player's arrow.
            local nearEdge = onscreen and (math.min(x, 1-x)*width < 200*dpi or math.min(y, 1-y)*height < 160*dpi)
            if not outline and not marker and not nearEdge and not toast and not ping and not ownPing then return hide() end
            local mine = ping and ping.own
            hud.set(remoteSeat, {
                outline=outline, plateX=nearEdge and x, plateY=nearEdge and y,
                marker=marker, toast=toast, ping=not mine and point(ping) or nil,
                own=point(mine and ping or ownPing)
            })
            enabled = true
            onEdge = marker and marker.kind == "arrow" or false
            return onEdge
        end
        -- Commit an onscreen frame once, after we know whether the native plate loaded.
        if deferOnscreen and raise and onscreen then return false, draw, plateRaise end
        return draw(raise), nil, plateRaise
    end
    return {update = update, clear = clear, due = function(now) return now >= nextUpdate end}
end
