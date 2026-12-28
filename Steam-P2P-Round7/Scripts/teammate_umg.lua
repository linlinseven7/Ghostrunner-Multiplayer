-- One screen-space HUD for the room. Peers submit projected coordinates only.
local folders = {host="join", join="host", ["3"]="3", ["4"]="4"}
local panel = {R=0.003, G=0.0097, B=0.0194, A=0.84}
local blue = {R=0.0284, G=0.2623, B=1, A=1}
local red = {R=1, G=0.0437, B=0.063, A=1}
local primary = {R=0.905, G=0.939, B=0.982, A=1}
local secondary = {R=0.292, G=0.386, B=0.521, A=1}
local white = {R=0.9, G=0.95, B=1, A=1}

-- Scale the entire card in its design coordinates, including its collision bounds.
local cardScale, cardRight = 0.65, 28
local cardWidth, cardHeight, cardGap = 324*cardScale, 58*cardScale, 8*cardScale

local function valid(obj)
    return obj and obj.IsValid and obj:IsValid()
end

local function clamp(x, lo, hi)
    return math.max(lo, math.min(hi, x))
end

-- Slide along the same edge, choosing the nearest free gap around existing labels.
local function separate(boxes, x, y, w, h, vertical, width, height, preferred)
    local slide
    local function free(cx, cy)
        for _, box in ipairs(boxes) do
            if math.abs(cx-box.x)*2 < w+box.w and math.abs(cy-box.y)*2 < h+box.h then return false end
        end
        return true
    end
    if not free(x,y) then
        local bestX, bestY, best = x, y, math.huge
        for _, box in ipairs(boxes) do
            for sign=-1,1,2 do
                local cx, cy = x, y
                if vertical then cy = box.y + sign*((h+box.h)/2+2)
                else cx = box.x + sign*((w+box.w)/2+2) end
                local inside = vertical and cy >= h/2 and cy <= height-h/2
                            or not vertical and cx >= w/2 and cx <= width-w/2
                local distance = math.abs(cx-x)+math.abs(cy-y)
                -- Keep the last side when the two gaps differ by less than half a badge.
                if preferred and sign ~= preferred then distance = distance + 12 end
                if inside and distance < best and free(cx,cy) then
                    bestX, bestY, best, slide = cx, cy, distance, sign
                end
            end
        end
        x, y = bestX, bestY
    end
    boxes[#boxes+1] = {x=x, y=y, w=w, h=h}
    return x, y, slide
end

local function build(pc, path, width, height, scale, importTexture)
    local library = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary")
    local widget = library:Create(pc:GetWorld(), StaticFindObject("/Script/Ghostrunner.InGameHUD"), pc)
    assert(valid(widget) and valid(widget.WidgetTree), "Teammate HUD unavailable")
    local tree = widget.WidgetTree
    local function make(kind)
        local class = StaticFindObject("/Script/UMG." .. kind)
        local obj = StaticConstructObject(class, tree, 0, 0, 0, nil, false, false, nil)
        assert(valid(obj), "Cannot create HUD " .. kind)
        return obj
    end

    local root, canvas = make("CanvasPanel"), make("CanvasPanel")
    tree.RootWidget = root
    local slot = root:AddChildToCanvas(canvas)
    -- Size in Slate units before rasterization so small Chinese glyphs stay sharp.
    slot:SetSize({X=width*scale,Y=height*scale})
    widget:SetVisibility(3) -- HitTestInvisible, including all children.
    widget:AddToViewport(1150)
    local view = {widget=widget, pc=pc, parts={}, width=width, height=height, scale=scale}

    local function part(key, kind)
        local entry = view.parts[key]
        if not entry then
            local item = make(kind)
            entry = {item=item, slot=canvas:AddChildToCanvas(item)}
            view.parts[key] = entry
        end
        if not entry.visible then entry.item:SetVisibility(3) end
        entry.used, entry.visible = true, true
        return entry
    end

    local function place(entry, x, y, w, h)
        x, y = math.floor(x*scale+0.5), math.floor(y*scale+0.5)
        if entry.x ~= x or entry.y ~= y then
            entry.slot:SetPosition({X=x,Y=y})
            entry.x, entry.y = x, y
        end
        if w ~= entry.w or h ~= entry.h then
            entry.slot:SetSize({X=w*scale,Y=h*scale})
            entry.w, entry.h = w, h
        end
    end

    local function makeCard(container, scale)
        local function child(kind, x, y, w, h)
            local item = make(kind)
            local slot = container:AddChildToCanvas(item)
            slot:SetPosition({X=x*scale,Y=y*scale})
            slot:SetSize({X=w*scale,Y=h*scale})
            return item, slot
        end
        -- Chinese fallback glyphs may exceed the nominal font width. Scale down
        -- only when a line would run under its tag or past the card edge.
        local function label(x, y, w, h, size)
            local box, slot = child("ScaleBox", x, y, w, h)
            box:SetStretch(2) -- ScaleToFit
            box:SetStretchDirection(1) -- DownOnly
            local text = make("TextBlock")
            text.Font.Size = math.floor(size*scale+0.5)
            local content = box:AddChild(text)
            content:SetHorizontalAlignment(1)
            content:SetVerticalAlignment(2)
            return text, slot
        end
        local fallback = child("Border", 0, 0, 324, 58)
        fallback:SetBrushColor(panel)
        local background = child("Image", 0, 0, 324, 58)
        local stripe = child("Border", 0, 0, 3, 58)
        local badge = child("Image", 15, 15, 28, 28)
        local left, lineWidth, gap = 48, 266, 6
        local minNameWidth = 144
        local name, nameSlot = label(left, 5, minNameWidth, 24, 12)
        local action, actionSlot = label(left, 5, lineWidth, 24, 11)
        local context = label(left, 29, 220, 24, 10)
        local tagBox = child("Border", 274, 31, 40, 19)
        local tag = label(277, 31, 34, 19, 10)
        tag:SetJustification(1)
        action:SetColorAndOpacity({SpecifiedColor=primary, ColorUseRule=0})
        context:SetColorAndOpacity({SpecifiedColor=secondary, ColorUseRule=0})
        local progress = child("Border", 3, 56, 321, 2)
        progress:SetRenderTransformPivot({X=0,Y=0.5})

        -- Plain status messages can use both lines, including menu and recovery hints.
        local hintBox = child("Border", 15, 3, 294, 52)
        hintBox:SetBrushColor({R=0,G=0,B=0,A=0})
        hintBox:SetPadding({Left=0,Top=0,Right=0,Bottom=0})
        hintBox:SetVerticalAlignment(2)
        local hint = make("TextBlock")
        hint.Font.Size = math.floor(11*scale+0.5)
        hint:SetAutoWrapText(true)
        hint:SetColorAndOpacity({SpecifiedColor=primary, ColorUseRule=0})
        hintBox:SetContent(hint)
        local details = {badge, name, action, context, tagBox, tag}
        local function load(item, file)
            local texture = importTexture(pc:GetWorld(), path .. file)
            if not valid(texture) then
                item:SetVisibility(1)
                return nil
            end
            item:SetBrushFromTexture(texture, false)
            item:SetVisibility(3)
            return file
        end
        local previousBackground, previousBadge
        local function bind(event, colors, describe)
            local warning = event.kind == "disconnect" or event.kind == "leave" or event.kind == "warning"
            local file = warning and "/Ui/notice-card-warn-a.png" or "/Ui/notice-card-a.png"
            if file ~= previousBackground then
                previousBackground = load(background, file)
                fallback:SetVisibility(previousBackground and 1 or 3)
            end
            local accent = warning and red or blue
            stripe:SetBrushColor(warning and red or colors[event.seat] or blue)
            progress:SetBrushColor(accent)
            for _, item in ipairs(details) do item:SetVisibility(event.seat and 3 or 1) end
            hintBox:SetVisibility(event.seat and 1 or 3)
            if not event.seat then
                hint:SetText(FText(event.name and event.name .. event.action or event.action))
                return previousBackground
            end
            local icon = warning and "teammate-status-dead.png" or "teammate-icon.png"
            file = "/Hud/" .. assert(folders[event.seat]) .. "/" .. icon
            if previousBadge ~= file then
                previousBadge = load(badge, file)
            end
            tagBox:SetBrushColor({R=accent.R,G=accent.G,B=accent.B,A=0.17})
            tag:SetColorAndOpacity({SpecifiedColor=accent, ColorUseRule=0})
            tag:SetText(FText(warning and "异常" or event.kind == "level" and "同关" or "房间"))
            name:SetColorAndOpacity({SpecifiedColor=assert(colors[event.seat]), ColorUseRule=0})
            name:SetText(FText(event.name))
            name:ForceLayoutPrepass()
            action:SetText(FText(event.action))
            action:ForceLayoutPrepass()
            local room = math.max(minNameWidth, lineWidth - gap - action:GetDesiredSize().X/scale)
            local width = name:GetDesiredSize().X/scale
            if width > room then
                local count = math.max(1, math.floor(utf8.len(event.name)*(room-16)/width))
                name:SetText(FText(event.name:sub(1,utf8.offset(event.name,count+1)-1) .. "…"))
                name:ForceLayoutPrepass()
                width = name:GetDesiredSize().X/scale
            end
            -- Slate may snap glyphs wider at viewport DPI than in the prepass.
            -- Leave a little slack and let the nickname's ScaleBox fit the final run.
            width = math.min(room, math.ceil(width) + gap)
            nameSlot:SetSize({X=width*scale, Y=24*scale})
            actionSlot:SetPosition({X=(left+width+gap)*scale, Y=5*scale})
            actionSlot:SetSize({X=(lineWidth-gap-width)*scale, Y=24*scale})
            local detail = event.context or (describe and describe(event))
            context:SetVisibility(detail and 3 or 1)
            if detail then context:SetText(FText(detail)) end
            return previousBackground and previousBadge
        end
        return {bind=bind, progress=progress}
    end

    function view.card(row, notice, colors, describe, remaining, animate)
        local entry = part("notice"..notice.slot, "CanvasPanel")
        place(entry, width-cardRight-cardWidth, row, cardWidth, cardHeight)
        if not entry.card then entry.card = makeCard(entry.item, scale*cardScale) end
        local card, event = entry.card, notice.event
        if card.notice ~= notice or card.name ~= event.name or (card.retryAt and os.clock() >= card.retryAt) then
            local loaded = card.bind(event, colors, describe)
            card.retryAt = not loaded and os.clock()+1 or nil
            card.notice, card.name = notice, event.name
        end
        local alpha, dx = 1, 0
        if animate and remaining > 4.78 then
            local t = (remaining-4.78)/0.22
            alpha, dx = 1-t^3, 18*t^3
        elseif animate and remaining < 0.22 then
            local t = remaining/0.22
            alpha, dx = t^3, 12*(1-t^3)
        end
        if alpha ~= card.alpha or dx ~= card.dx then
            entry.item:SetRenderOpacity(alpha)
            entry.item:SetRenderTranslation({X=dx*scale*cardScale,Y=0})
            card.alpha, card.dx = alpha, dx
        end
        card.progress:SetRenderScale({X=remaining/5,Y=1})
    end

    function view.outline(seat, shape, color, paint)
        local entry = part(seat.."outline", "Image")
        local size = shape.size*height
        -- Let finish() hide the old texture if this draw fails.
        entry.used = false
        paint(pc, entry, shape, color)
        place(entry, shape.x*width, shape.y*height, size, size)
        entry.used = true
    end

    function view.icon(seat, kind, x, y, size, angle)
        local key = seat .. kind
        local entry = view.parts[key]
        if entry and entry.nextTry and os.clock() < entry.nextTry then return end
        entry = part(key, "Image")
        if not entry.texture then
            local file = path .. "/Hud/" .. folders[seat] .. "/teammate-" .. kind .. ".png"
            local texture = importTexture(pc:GetWorld(), file)
            if not valid(texture) then
                entry.used, entry.nextTry = false, os.clock()+1
                return
            end
            entry.item:SetBrushFromTexture(texture, false)
            entry.texture, entry.nextTry = texture, nil
        end
        if angle and entry.angle ~= angle then
            entry.item:SetRenderTransformAngle(angle)
            entry.angle = angle
        end
        place(entry, x-size/2, y-size/2, size, size)
    end

    function view.label(key, value, color, strong)
        local entry = part(key, "Border")
        if not entry.text then
            local text = make("TextBlock")
            text.Font.Size = math.floor((strong and 11 or 10)*scale+0.5)
            text:SetColorAndOpacity({SpecifiedColor=color, ColorUseRule=0})
            entry.item:SetBrushColor(panel)
            entry.item:SetPadding({Left=6*scale,Right=6*scale,Top=2*scale,Bottom=2*scale})
            entry.item:SetContent(text)
            entry.text = text
        end
        if value ~= entry.value then
            entry.text:SetText(FText(value))
            entry.item:ForceLayoutPrepass()
            local size = entry.item:GetDesiredSize()
            entry.width, entry.height = math.ceil(size.X/scale), math.ceil(size.Y/scale)
            entry.value = value
        end
        return entry
    end
    function view.position(label, x, y)
        local w, h = label.width, label.height
        local left = clamp(x-w/2, 2, view.width-w-2)
        y = clamp(y, 2, view.height-h-2)
        place(label, left, y, w, h)
        return left, y
    end
    function view.finish()
        for _, entry in pairs(view.parts) do
            if not entry.used and entry.visible then
                entry.item:SetVisibility(1)
                entry.visible = false
            end
            entry.used = false
        end
    end
    return view
end

return function(path, colors, seats, options, describe, importTexture)
    options = options or {icons=true, distance=true}
    local frames, view, owner = {}, nil, nil
    local screenW, screenH, dpi, nextSize = nil, nil, nil, 0
    local notices, dirty = {}, false
    local lastError, retryAt, nextController = nil, 0, 0

    local outline, outlineFailures = nil, {}
    local function projectOutline(pc, rig, camera, width, height)
        if not outline then outline = dofile(path .. "/Scripts/teammate_outline.lua") end
        return outline.project(pc, rig, camera, width, height)
    end

    local function tryOutline(seat, fn, ...)
        local failure = outlineFailures[seat]
        if failure and os.clock() < failure.retryAt then return end
        local ok, result = pcall(fn, ...)
        if ok then return result end
        local reason = tostring(result)
        if not failure or failure.reason ~= reason then
            print("[GhostrunnerCoop] Teammate outline " .. seat .. ": " .. reason .. "\n")
        end
        outlineFailures[seat] = {reason=reason, retryAt=os.clock()+1}
    end

    local function removeView()
        if view and valid(view.widget) then view.widget:RemoveFromParent() end
        view = nil
    end

    local function clearLevel(seat)
        for i = #notices, 1, -1 do
            local event = notices[i].event
            if event.kind == "level" and (not seat or event.seat == seat) then
                table.remove(notices, i)
                dirty = true
            end
        end
    end

    local function clearRoom()
        notices, dirty = {}, true
    end

    local function clear()
        clearLevel()
        removeView()
        frames, owner, nextSize = {}, nil, 0
        outlineFailures = {}
        retryAt, nextController = 0, 0
        screenW, screenH, dpi = nil, nil, nil
        dirty = #notices > 0
    end

    local function measure(pc)
        local layout = StaticFindObject("/Script/UMG.Default__WidgetLayoutLibrary")
        if not valid(pc) or not valid(layout) then return end
        return layout:GetViewportSize(pc), layout:GetViewportScale(pc)
    end

    local function viewport(pc)
        local now = os.clock()
        if now >= nextSize or not owner then
            local ok, size, scale = pcall(measure, pc)
            if not ok then
                print("[GhostrunnerCoop] Viewport: " .. tostring(size) .. "\n")
            end
            if not ok or not size or size.X <= 0 or size.Y <= 0 or not scale or scale <= 0 then
                screenW, screenH, dpi = nil, nil, nil
                owner, nextSize = pc, now+0.25
                return
            end
            if screenW ~= size.X or screenH ~= size.Y or dpi ~= scale then dirty = true end
            screenW, screenH, dpi = size.X, size.Y, scale
            owner, nextSize = pc, now+0.25
        end
        return screenW, screenH, dpi
    end

    local function notice(text, details)
        local event = details or (type(text) == "table" and text) or {kind="message", action=text}
        assert(type(event.action) == "string" and event.action ~= "", "Missing HUD notice action")
        local now = os.clock()
        -- Only an actual roster confirmation can inherit a provisional card's timer.
        if event.seat and (event.kind == "join" or event.kind == "leave" or event.kind == "disconnect") then
            clearLevel(event.seat)
        end
        for i = #notices, 1, -1 do
            local active = notices[i]
            local prior = active.event
            if active.expires > now and prior.kind == event.kind then
                if prior.provisional then
                    notices[i] = {event=event, expires=active.expires, slot=active.slot}
                    dirty = true
                    return
                end
                if event.provisional then return end
                if event.seat and event.seat == prior.seat then
                    if event.kind ~= "level" and event.name == prior.name and event.identity == prior.identity then return end
                    table.remove(notices, i)
                    break
                end
            elseif event.seat and prior.seat == event.seat and prior.kind ~= "level" then
                break
            end
        end
        if #notices == 2 then table.remove(notices, 1) end
        local slot = notices[1] and 3-notices[1].slot or 1
        notices[#notices+1] = {event=event, expires=now+5, slot=slot}
        dirty = true
    end

    local function set(seat, frame)
        if frame then
            frame.expires = os.clock()+1
            local toast = frame.toast
            if type(toast) == "table" and not toast.queued then
                toast.seat = seat
                notice(toast)
                toast.queued = true
            elseif type(toast) == "string" and (not frames[seat] or frames[seat].toast ~= toast) then
                notice(toast)
            end
        else
            clearLevel(seat)
        end
        frames[seat] = frame
        dirty = true
    end

    local function draw(localSeat, now, animate)
        local width, height = view.width, view.height
        -- The native minimap scales with viewport height, including on ultrawide screens.
        local mapWidth, mapHeight = height * 0.24, height * 0.22
        local boxes = {{x=width-mapWidth/2, y=mapHeight/2, w=mapWidth, h=mapHeight}}
        for index, item in ipairs(notices) do
            local row = mapHeight + (index-1)*(cardHeight+cardGap)
            view.card(row, item, colors, describe, item.expires-now, animate)
            boxes[#boxes+1] = {
                x=width-cardRight-cardWidth/2, y=row+cardHeight/2, w=cardWidth, h=cardHeight,
            }
        end
        for _, seat in ipairs(seats) do
            local frame = frames[seat]
            if frame and frame.outline and options.outline then
                tryOutline(seat, view.outline, seat, frame.outline, colors[seat], outline.paint)
                -- A raised plate can become an edge arrow while the helmet is still visible.
                if frame.marker and frame.marker.kind == "arrow" then
                    local head, units = frame.outline.helmet, height/screenH
                    boxes[#boxes+1] = {x=(head.left+head.right)*units/2, y=(head.top+head.bottom)*units/2,
                        w=(head.right-head.left)*units, h=(head.bottom-head.top)*units}
                end
            end
            local marker = frame and frame.marker
            if marker and marker.kind ~= "arrow" and not marker.label then
                if options.icons then view.icon(seat,"icon",marker.x*width,marker.y*height,24) end
            elseif marker and marker.kind ~= "arrow" then
                local label = view.label(seat.."name",marker.label,colors[seat],true)
                local x, y = view.position(label,marker.x*width,marker.y*height-6)
                boxes[#boxes+1] = {x=x+label.width/2, y=y+label.height/2, w=label.width, h=label.height}
            elseif frame and frame.plateX then
                boxes[#boxes+1] = {x=frame.plateX*width, y=frame.plateY*height,
                    w=144/view.scale, h=48/view.scale}
            end
        end
        local function rally(seat, point)
            local label = view.label(seat.."ping", point.label, colors[seat])
            local x, y = clamp(point.x*width, label.width/2+2, width-label.width/2-2), point.y*height
            x, y = separate(boxes,x,y,math.max(36,label.width),64,true,width,height)
            view.icon(seat,"rally",x,y-15,34)
            view.position(label,x,y+4)
        end
        local function arrow(seat, marker)
            -- Intersect the direction with the local canvas, leaving two units around the 18-unit icon.
            local dx, dy = marker.dx, marker.dy
            local horizontal = math.abs(dx) / math.max(1, width/2-11)
            local vertical = math.abs(dy) / math.max(1, height/2-11)
            local distance = 1 / math.max(horizontal, vertical)
            local x, y = width/2 + dx*distance, height/2 + dy*distance
            local label = options.distance and view.label(seat.."distance",marker.distance,white) or {width=0,height=0}
            local halfW, halfH = label.width/2, label.height/2
            local offset = (options.icons and 38 or 14) + math.abs(dx)*halfW + math.abs(dy)*halfH
            -- Slide the whole group along its edge, including the inward-facing distance label.
            local left = math.min(-10, -dx*21-12, -dx*offset-halfW)
            local right = math.max(10, -dx*21+12, -dx*offset+halfW)
            local top = math.min(-10, -dy*21-12, -dy*offset-halfH)
            local bottom = math.max(10, -dy*21+12, -dy*offset+halfH)
            local slideVertical = horizontal >= vertical
            -- Fold the blocked part of the perimeter along the minimap's left and bottom edges.
            local mapX, mapY = width-mapWidth-right-3, mapHeight-top+3
            if x > mapX and y < mapY then
                local travel = (x-mapX) + (y-mapY)
                x, y = mapX + math.max(0,travel), mapY + math.min(0,travel)
                slideVertical = travel < 0
            end
            local cx, cy = (left+right)/2, (top+bottom)/2
            x, y, label.slide = separate(boxes,x+cx,y+cy,right-left+2,bottom-top+2,
                slideVertical,width,height,label.slide)
            x, y = x-cx, y-cy
            view.icon(seat,"radar",x,y,18,math.deg(math.atan(dy,dx))+90)
            if options.icons then view.icon(seat,"icon",x-dx*21,y-dy*21,24) end
            if options.distance then view.position(label, x-dx*offset, y-dy*offset-halfH) end
        end
        local own
        for _, seat in ipairs(seats) do
            local frame = frames[seat]
            local marker = frame and frame.marker
            if marker and marker.kind == "arrow" then arrow(seat,marker) end
            if frame and frame.ping then rally(seat, frame.ping) end
            if frame and frame.own then own = frame.own end
        end
        if own and localSeat then rally(localSeat, own) end
        view.finish()
    end

    local function refresh(link, now, motion)
        while notices[1] and now >= notices[1].expires do
            table.remove(notices, 1)
            dirty = true
        end
        for seat, frame in pairs(frames) do
            if now >= frame.expires then set(seat, nil) end
        end
        if #notices == 0 and not next(frames) then
            if dirty and view then view.finish() end
            if view and not link.session.seat then removeView() end
            dirty = false
            return
        end
        if #notices == 0 and not dirty and now < nextSize then return end
        local pc = valid(owner) and owner
        if not pc and now >= nextController then
            local world = link.world
            local gameplay = StaticFindObject("/Script/Engine.Default__GameplayStatics")
            if valid(gameplay) and valid(world) then
                local ok, candidate = pcall(gameplay.GetPlayerController, gameplay, world, 0)
                if ok then pc = candidate end
            end
            if not valid(pc) then pc = FindFirstOf("PlayerControllerOML") end
            nextController = now + 0.25
        end
        if not valid(pc) or not viewport(pc) then return end
        local ui = clamp(screenH/700, 0.9, 1.8)
        local width, height, scale = screenW/ui, screenH/ui, ui/dpi
        if view and (width ~= view.width or height ~= view.height or scale ~= view.scale
                or not valid(view.widget) or not view.widget:IsInViewport() or not valid(view.pc)
                or view.pc:GetAddress() ~= pc:GetAddress()) then removeView() end
        if not view then view = build(pc,path,width,height,scale,importTexture) end
        draw(link.session.seat, now, motion ~= false and not options.reducedMotion)
        dirty = false
    end

    local function update(link, motion)
        if link.loading then return end
        local now = os.clock()
        if now < retryAt then return end
        local ok, err = pcall(refresh, link, now, motion)
        if not ok then
            if lastError ~= tostring(err) then
                lastError = tostring(err)
                print("[GhostrunnerCoop] Teammate HUD: " .. lastError .. "\n")
            end
            removeView()
            dirty, retryAt, nextController = true, now+1, now+0.25
        end
    end
    return {
        set=set, viewport=viewport, notice=notice, update=update, clear=clear, clearRoom=clearRoom,
        outline=function(seat, ...) return tryOutline(seat, projectOutline, ...) end,
    }
end
