-- Native minimap uses a 180-unit canvas. Stay inside the flat sides of the hex.
return function(path, importTexture)
    local folders = {host="join", join="host", ["3"]="3", ["4"]="4"}
    local markers, panel, worldId, nextFind = {}, nil, nil, 0
    local function valid(o) return o and o:IsValid() end

    local nextUpdate = 0
    local function clear(unloading)
        nextUpdate = 0
        if not unloading then
            for _, marker in pairs(markers) do
                if valid(marker.image) then marker.image:RemoveFromParent() end
            end
        end
        markers, panel, worldId, nextFind = {}, nil, nil, 0
    end

    local function create(world, seat, now)
        local tree = panel.WidgetTree
        local texture = importTexture(world, path .. "/Hud/" .. folders[seat] .. "/teammate-radar.png")
        if not valid(texture) then return {retryAt=now+1} end
        local image = StaticConstructObject(StaticFindObject("/Script/UMG.Image"), tree, 0, 0, 0, nil, false, false, nil)
        image:SetBrushFromTexture(texture, false)
        image:SetVisibility(3)
        local slot = tree.RootWidget:AddChildToCanvas(image)
        local center = {X=0.5, Y=0.5}
        slot:SetAnchors({Minimum=center, Maximum=center})
        slot:SetAlignment(center)
        slot:SetSize({X=16, Y=16})
        slot:SetZOrder(25)
        return {image=image, slot=slot}
    end

    local function update(world, pc, origin, poses, now)
        if worldId and (not world or worldId ~= world:GetAddress() or not valid(panel)) then clear() end
        if not world or now < nextUpdate then return end
        local interval = 1 / 30
        nextUpdate = math.max(nextUpdate, now - interval) + interval
        if nextUpdate <= now then nextUpdate = nextUpdate + interval end
        if not panel then
            if now < nextFind or not next(poses) then return end
            nextFind = now + 1
            for _, candidate in ipairs(FindAllOf("PanelMinimap") or {}) do
                if valid(candidate) and candidate:IsVisible() and valid(candidate.WidgetTree)
                        and valid(candidate.WidgetTree.RootWidget) then
                    panel, worldId = candidate, world:GetAddress()
                    break
                end
            end
            if not panel then return end
        end
        local yaw = pc:GetControlRotation().Yaw
        local c, s = math.cos(math.rad(yaw)), math.sin(math.rad(yaw))
        local range = 5000
        for seat in pairs(folders) do
            local pose, marker = poses[seat], markers[seat]
            local dx, dy
            if pose then dx, dy = pose.x-origin.X, pose.y-origin.Y end
            if pose and dx*dx + dy*dy <= range*range then
                if not marker or not valid(marker.image) or not valid(marker.slot) then
                    if marker and marker.retryAt and now < marker.retryAt then goto nextSeat end
                    marker = create(world, seat, now)
                    markers[seat] = marker
                    if marker.retryAt then goto nextSeat end
                end
                local scale = 68 / range
                marker.slot:SetPosition({X=(dy*c-dx*s)*scale, Y=-(dx*c+dy*s)*scale})
                marker.image:SetRenderTransformAngle(pose.yaw-yaw)
                if not marker.shown then marker.image:SetVisibility(3) end
                marker.shown = true
            elseif marker and marker.shown and valid(marker.image) then
                marker.image:SetVisibility(1)
                marker.shown = false
            end
            ::nextSeat::
        end
    end
    return {clear=clear, update=update}
end
