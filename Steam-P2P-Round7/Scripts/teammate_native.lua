local function valid(object)
    return object and object.IsValid and object:IsValid()
end

local identity = {
    Translation = {X = 0, Y = 0, Z = 0},
    Rotation = {X = 0, Y = 0, Z = 0, W = 1},
    Scale3D = {X = 1, Y = 1, Z = 1},
}

local function tint(r, g, b, a)
    return {SpecifiedColor = {R = r, G = g, B = b, A = a}, ColorUseRule = 0}
end

local distanceColors = {
    host = tint(1, 0.784, 0.133, 1),
    join = tint(1, 0.366, 0.133, 1),
    ["3"] = tint(0.27, 0.539, 1, 1),
    ["4"] = tint(1, 0.235, 0.266, 1),
}
local nameWhite = tint(0.938, 0.973, 1, 1)
local nameSilver = tint(0.753, 0.807, 0.871, 0.75)
local separator = tint(1, 1, 1, 0.35)
local downRed = tint(1, 0.147, 0.178, 1)
local ink = {R = 0.004, G = 0.006, B = 0.01, A = 0.94}
local iconGap = {Left = 7, Top = 0, Right = 0, Bottom = 0}
local noGap = {Left = 0, Top = 0, Right = 0, Bottom = 0}

-- Only native classes and default objects are shared across the seats.
-- Widgets, textures and components belong to the current avatar.
local classes = {}
local function lookup(path)
    if not valid(classes[path]) then classes[path] = StaticFindObject(path) end
    return classes[path]
end

local function makePlate(tree, iconSwitcher, room)
    local root = assert(room:match("^(.*)[/\\]Hud[/\\][^/\\]+$"), "Invalid teammate HUD directory " .. room)
    local ui = root .. "/Ui/nameplate-"
    local seat = room .. "/teammate-n1-"
    local plate = {pending = {}, switchers = {}}
    local function make(kind)
        local class = lookup("/Script/UMG." .. kind)
        assert(valid(class), "Missing teammate widget class " .. kind)
        local item = StaticConstructObject(class, tree, 0, 0, 0, nil, false, false, nil)
        assert(valid(item), "Could not create teammate " .. kind)
        return item
    end
    local function pair(switcher, alive, dead, stretch)
        local function add(filename)
            local image = make("Image")
            if stretch then
                -- Only the padded text row should determine the overlay's desired size.
                image.Brush.ImageSize.X, image.Brush.ImageSize.Y = 0, 0
            end
            assert(valid(switcher:AddChild(image)), "Could not attach teammate image " .. filename)
            plate.pending[#plate.pending + 1] = {image = image, filename = filename}
            return image
        end
        plate.switchers[#plate.switchers + 1] = {widget = switcher, alive = add(alive), dead = add(dead)}
        return switcher
    end

    local canvas = make("CanvasPanel")
    canvas:SetVisibility(3)
    local stack = make("VerticalBox")
    local slot = canvas:AddChildToCanvas(stack)
    local center = {X = 0.5, Y = 0.5}
    slot:SetAnchors({Minimum = center, Maximum = center})
    slot:SetAlignment(center)
    slot:SetAutoSize(true)

    local strip = make("Overlay")
    stack:AddChildToVerticalBox(strip):SetHorizontalAlignment(2)
    local function layer(child, horizontal, vertical)
        local overlaySlot = strip:AddChild(child)
        overlaySlot:SetHorizontalAlignment(horizontal)
        overlaySlot:SetVerticalAlignment(vertical)
        return overlaySlot
    end
    local bgSwitcher = pair(make("WidgetSwitcher"), ui .. "bg-n1.png", ui .. "bg-dead-n1.png", true)
    layer(bgSwitcher, 0, 0)
    local line = make("SizeBox")
    line:SetHeightOverride(2)
    line:SetContent(pair(make("WidgetSwitcher"), seat .. "line.png", ui .. "line-dead-n1.png", true))
    layer(line, 0, 3)

    local row = make("HorizontalBox")
    layer(row, 2, 2):SetPadding({Left = 18, Top = 4, Right = 18, Bottom = 5})
    plate.square = make("SizeBox")
    plate.square:SetContent(pair(iconSwitcher, seat .. "hex.png", seat .. "dead.png"))
    row:AddChildToHorizontalBox(plate.square):SetVerticalAlignment(2)
    local function label(size)
        local text = make("TextBlock")
        text.Font.Size = size
        text:SetShadowColorAndOpacity(ink)
        text:SetShadowOffset({X = 1, Y = 1})
        row:AddChildToHorizontalBox(text):SetVerticalAlignment(2)
        return text
    end
    plate.name = label(14)
    plate.sep = label(12)
    plate.sep:SetColorAndOpacity(separator)
    plate.sep:SetText(FText(" · "))
    plate.distance = label(12)

    local pointer = make("SizeBox")
    pointer:SetWidthOverride(10)
    pointer:SetHeightOverride(6)
    pointer:SetContent(pair(make("WidgetSwitcher"), seat .. "ptr.png", ui .. "ptr-dead-n1.png"))
    local pointerSlot = stack:AddChildToVerticalBox(pointer)
    pointerSlot:SetHorizontalAlignment(2)
    pointerSlot:SetPadding({Left = 0, Top = 2, Right = 0, Bottom = 0})
    tree.RootWidget = canvas
    return plate
end

local function updatePlate(current, nickname, distance, dz, options, dead, compact, color)
    local names = options.names and not compact
    if current.compact ~= compact then
        local size = compact and 18 or 20
        current.square:SetWidthOverride(size)
        current.square:SetHeightOverride(size)
        current.compact = compact
    end
    if current.names ~= names or current.showMeters ~= options.distance or current.icons ~= options.icons then
        current.name:SetVisibility(names and 3 or 1)
        current.sep:SetVisibility(names and options.distance and 3 or 1)
        current.distance:SetVisibility(options.distance and 3 or 1)
        current.square:SetVisibility(options.icons and 3 or 1)
        current.name.Slot:SetPadding(options.icons and iconGap or noGap)
        current.distance.Slot:SetPadding(options.icons and not names and iconGap or noGap)
        current.names, current.showMeters, current.icons = names, options.distance, options.icons
    end
    if current.dead ~= dead then
        for _, part in ipairs(current.switchers) do
            part.widget:SetActiveWidget(dead and part.dead or part.alive)
        end
        current.name:SetColorAndOpacity(dead and nameSilver or nameWhite)
        current.distance:SetColorAndOpacity(dead and downRed or color)
        current.dead = dead
    end
    if names and current.nickname ~= nickname then
        current.name:SetText(FText(nickname))
        current.nickname = nickname
    end
    if not options.distance then return end
    local meters = math.floor(distance / 100 + 0.5)
    local direction
    if not dead and dz then
        if dz >= 300 then direction = " ↑" elseif dz <= -300 then direction = " ↓" end
    end
    if current.meters ~= meters or current.direction ~= direction or current.distanceDead ~= dead then
        local text = dead and ("死亡 " .. meters .. "m") or (meters .. " m")
        if direction then text = text .. direction end
        current.distance:SetText(FText(text))
        current.meters, current.direction, current.distanceDead = meters, direction, dead
    end
end

-- Standalone overlays can still use the original factory without a lobby.
local function standaloneTexture(world, filename)
    local importer = lookup("/Script/Engine.Default__KismetRenderingLibrary")
    if valid(importer) then return importer:ImportFileAsTexture2D(world, filename) end
end

return function(room, seat, options, importTexture)
    importTexture = importTexture or standaloneTexture
    options = options or {icons=true, names=true, distance=true}
    local ownerAddress, badge, mode, lastError
    local color = distanceColors[seat]
    local iconFilename = room .. (color and "/teammate-n1-hex.png" or "/teammate-head-icon.png")
    local deadIconFilename = room .. "/teammate-head-icon-dead.png"
    local lastNickname, nameFilename, deadNameFilename

    local function show(visible)
        if badge and badge.visible ~= visible and valid(badge.component) and valid(badge.widget) then
            if visible and badge.prebuilt then badge.component:SetWidget(badge.widget) end
            badge.widget:SetVisibility(visible and 4 or 2)
            badge.component:SetVisibility(visible, false)
            badge.visible = visible
        end
    end

    local function prepare(actor, world, pc, rig, headBone, current)
        local widgets = lookup("/Script/UMG.Default__WidgetBlueprintLibrary")
        local widgetClass = lookup("/Script/Ghostrunner.InGameHUD")
        local imageClass = lookup("/Script/UMG.Image")
        local switcherClass = lookup("/Script/UMG.WidgetSwitcher")
        local componentClass = lookup("/Script/UMG.WidgetComponent")
        assert(valid(widgets) and valid(widgetClass) and valid(imageClass)
            and valid(switcherClass) and valid(componentClass),
            "Native teammate UI classes are unavailable")

        local widget = widgets:Create(world, widgetClass, pc)
        assert(valid(widget) and valid(widget.WidgetTree), "Could not create the native teammate widget")
        local tree = widget.WidgetTree
        local switcher = StaticConstructObject(switcherClass, tree, 0, 0, 0, nil, false, false, nil)
        assert(valid(switcher), "Could not create the native teammate image switcher")
        if color then
            current.plate = makePlate(tree, switcher, room)
        else
            tree.RootWidget = switcher
        end

        local component
        if actor.GetComponentByClass and not valid(lookup("/Script/Engine.Actor:AddComponentByClass")) then
            component = actor:GetComponentByClass(componentClass)
            current.prebuilt = true
        else
            component = actor:AddComponentByClass(componentClass, false, identity, false)
        end
        assert(valid(component), "Could not attach the native teammate widget")
        component:SetCollisionEnabled(0)
        component:SetVisibility(false, false)
        component:SetWidgetSpace(1)
        assert(component:K2_AttachToComponent(rig, headBone, 2, 2, 2, false),
            "Could not attach the teammate widget to the head bone")
        widget:SetVisibility(2)
        component:SetWidget(widget)
        current.component, current.widget, current.switcher = component, widget, switcher
        current.tree, current.imageClass, current.variants = tree, imageClass, {}
        current.visible = false
        current.filename, current.width, current.height, current.pivot = nil, nil, nil, nil
    end

    local function setTexture(image, world, filename)
        local texture = importTexture(world, filename)
        if not valid(texture) then return false end
        image:SetBrushFromTexture(texture, false)
        return true
    end

    local function load(actor, world, pc, rig, headBone, key, filename, now, canDefer)
        local ready = valid(badge.component) and valid(badge.widget) and valid(badge.switcher)
        if ready and badge.filename == filename then return true end
        local variant = ready and badge.variants[key]
        if not variant or variant.filename ~= filename then
            if badge.checked == filename and now < badge.nextCheck then return false end
            badge.checked, badge.nextCheck = filename, now + 0.5
            local file = io.open(filename, "rb")
            if not file then return false end
            file:close()

            if not ready then
                local started = canDefer and os.clock()
                prepare(actor, world, pc, rig, headBone, badge)
                -- A cold UMG build may already consume much of a 240 Hz frame.
                -- Use the existing overlay name until the next draw imports the icon.
                if started and os.clock() - started >= 0.002 then
                    badge.checked = nil
                    return false
                end
            end
            if color then
                -- Unfinished imports survive the retry delay. The widget tree owns both states.
                local pending = badge.plate.pending
                while #pending > 0 do
                    local part = pending[#pending]
                    if not setTexture(part.image, world, part.filename) then return false end
                    pending[#pending] = nil
                end
                badge.plate.pending = nil
            else
                if not variant then
                    local image = StaticConstructObject(badge.imageClass, badge.tree, 0, 0, 0, nil, false, false, nil)
                    assert(valid(image), "Could not create the native teammate image")
                    assert(valid(badge.switcher:AddChild(image)), "Could not add the native teammate image to the switcher")
                    variant = {image = image}
                    badge.variants[key] = variant
                end
                if not setTexture(variant.image, world, filename) then return false end
                variant.filename = filename
            end
            print("[GhostrunnerCoop] Native teammate screen widget loaded " .. filename .. "\n")
        end
        if not color then badge.switcher:SetActiveWidget(variant.image) end
        badge.checked = nil
        badge.filename = filename
        return true
    end

    local function update(actor, world, pc, rig, headBone, nickname, distance, now, dead, dz, drawOverlay)
        local actorAddress = valid(actor) and actor:GetAddress()
        if actorAddress ~= ownerAddress then
            show(false)
            ownerAddress, badge, mode = actorAddress, {}, nil
        end
        if not actorAddress or not valid(rig) or (not color and distance < 115) then
            show(false)
            mode = nil
            return
        end
        if badge.lastDraw and now < badge.lastDraw then
            badge.checked, badge.nextDpi = nil, nil
        end
        badge.lastDraw = now
        local key, filename, width, height
        if color then
            local hideFarNames = options.hideFarNames ~= false
            if dead or not hideFarNames or distance <= 3300 then
                mode = "name"
            elseif distance >= 3600 then
                mode = "compact"
            end
            key, filename, width, height = "plate", iconFilename, 480, 52
        elseif distance <= (mode == "name" and 1900 or 1700) then
            if nickname ~= lastNickname or not nameFilename then
                local hex = nickname:gsub(".", function(byte) return string.format("%02x", byte:byte()) end)
                local stem = room .. "/teammate-name-" .. hex
                lastNickname, nameFilename, deadNameFilename = nickname, stem .. ".png", stem .. "-dead.png"
            end
            key, filename = dead and "name-dead" or "name", dead and deadNameFilename or nameFilename
            height = math.max(30, math.min(40, math.floor(44 - distance / 55)))
            width, mode = height * 4, "name"
        else
            key, filename = dead and "icon-dead" or "icon", dead and deadIconFilename or iconFilename
            width, height, mode = 29, 29, "icon"
        end
        -- The head bone is inside the helmet, so leave more clearance near the camera.
        local raise = math.max(16, math.min(94, 15200 / math.max(1, distance) + 3))
        raise = math.floor(raise + 0.5)
        if color then
            -- Keep the extra 7 screen pixels exact at fractional viewport scales.
            if not badge.nextDpi or now >= badge.nextDpi then
                local layout = lookup("/Script/UMG.Default__WidgetLayoutLibrary")
                local dpi = layout:GetViewportScale(pc)
                assert(dpi and dpi > 0, "Invalid viewport scale for teammate nameplate")
                badge.dpi, badge.nextDpi = dpi, now + 0.25
            end
            raise = raise + 22 + 7 / badge.dpi
        end
        -- Only skip work after the overlay has accepted the edge arrow.
        if drawOverlay then
            local onEdge, plateRaise = drawOverlay(raise)
            if onEdge then
                show(false)
                return true
            end
            raise = plateRaise or raise
        end
        local compact = mode == "compact"
        if color and not (options.icons or options.distance or (options.names and not compact)) then
            show(false)
            return true
        end
        if badge.filename ~= filename then show(false) end
        if not load(actor, world, pc, rig, headBone, key, filename, now, color and drawOverlay) then return end
        if color then updatePlate(badge.plate, nickname, distance, dz, options, not not dead, compact, color) end
        local pivot = 0.5 + raise / height
        if badge.width ~= width or badge.height ~= height then
            badge.component:SetDrawSize({X = width, Y = height})
            badge.width, badge.height = width, height
        end
        if badge.pivot ~= pivot then
            badge.component:SetPivot({X = 0.5, Y = pivot})
            badge.pivot = pivot
        end
        show(true)
        return true
    end

    return {
        update = function(...)
            local ok, result = pcall(update, ...)
            if ok then return result end
            show(false)
            if lastError ~= tostring(result) then
                lastError = tostring(result)
                print("[GhostrunnerCoop] Native teammate widget: " .. lastError .. "\n")
            end
        end,
        clear = function() show(false); mode = nil end,
    }
end
