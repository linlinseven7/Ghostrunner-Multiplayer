-- Temporary on-screen diagnostics. One instance per loaded world, independent
-- of room membership. Use the actual engine callback, never the 60 Hz sync loop.
local function valid(o) return o and o:IsValid() end

local amber = {R=1.0, G=0.33, B=0.0, A=0.90}
local warning = {R=1.0, G=0.42, B=0.04, A=1}
local coolWhite = {R=0.86, G=0.91, B=0.96, A=0.94}
local brightWhite = {R=0.94, G=0.97, B=1.0, A=0.96}
local pillBg = {R=0.004, G=0.010, B=0.018, A=0.40}

local function create(world, pc, options)
    local library = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary")
    local widget = library:Create(world, StaticFindObject("/Script/Ghostrunner.InGameHUD"), pc)
    assert(valid(widget) and valid(widget.WidgetTree), "Diagnostics HUD unavailable")
    local tree = widget.WidgetTree
    local function make(kind)
        return StaticConstructObject(StaticFindObject("/Script/UMG." .. kind), tree, 0, 0, 0, nil, false, false, nil)
    end
    local root = make("CanvasPanel")
    tree.RootWidget = root
    local stack = make("VerticalBox")
    local stackSlot = root:AddChildToCanvas(stack)
    stackSlot:SetPosition({X=28, Y=20})
    stackSlot:SetAutoSize(true)

    local function pill(size, color, hidden)
        local row = make("HorizontalBox")
        local barBox = make("SizeBox")
        barBox:SetWidthOverride(2)
        local bar = make("Border")
        bar:SetBrushColor(amber)
        barBox:SetContent(bar)
        row:AddChildToHorizontalBox(barBox):SetVerticalAlignment(0)
        local bg = make("Border")
        bg:SetBrushColor(pillBg)
        bg:SetPadding({Left=10, Right=12, Top=4, Bottom=4})
        local item = make("TextBlock")
        item.Font.Size = size
        item:SetColorAndOpacity({SpecifiedColor=color, ColorUseRule=0})
        item:SetShadowColorAndOpacity({R=0, G=0, B=0, A=0.88})
        item:SetShadowOffset({X=1, Y=1})
        bg:SetContent(item)
        row:AddChildToHorizontalBox(bg)
        local slot = stack:AddChildToVerticalBox(row)
        slot:SetPadding({Left=0, Top=0, Right=0, Bottom=4})
        slot:SetHorizontalAlignment(1)
        row:SetVisibility(hidden and 1 or 3)
        return {row=row, bar=bar, text=item}
    end

    local position = options.coordinates and pill(13, brightWhite, false)
    local timing = options.performance and pill(11, coolWhite, false)
    local network = options.network and pill(11, coolWhite, true)
    widget:SetVisibility(3) -- HitTestInvisible, including all children.
    widget:AddToViewport(1100)
    return {widget=widget, owner=pc:GetAddress(), position=position, timing=timing, network=network}
end

local function networkText(snapshot)
    local rows, degraded = {}, false
    for seat, ping, loss, estimated in (snapshot or ""):gmatch("([1-4]) (%-?%d+) (%-?%d+) ([01])\n") do
        local name = seat == "1" and "房主" or seat .. " 号位"
        local p, l = tonumber(ping), tonumber(loss)
        local delay = p >= 0 and p .. " ms" or "--"
        local rate = "--"
        if l >= 0 then
            rate = (estimated == "1" and "约 " or "") .. string.format("%.2f%%", l / 100)
        end
        if p >= 110 or l >= 200 then degraded = true end
        rows[#rows+1] = name .. "  ·  延迟 " .. delay .. "  ·  丢包 " .. rate
    end
    return table.concat(rows, "\n"), degraded
end

return function(world, frameDriven, options)
    options = options or {coordinates=true, performance=true, network=true}
    local view, gameplay, lastFrame, since
    local frames, cost, peak, peaks = 0, 0, 0, {}
    local nextDraw = 0
    local initial = frameDriven and "正在采样…" or "当前无法采集引擎帧率"
    local timing = initial

    local function clear()
        if view and valid(view.widget) then
            local ok, err = pcall(function() view.widget:RemoveFromParent() end)
            if not ok then print("[GhostrunnerCoop] Diagnostics cleanup: " .. tostring(err) .. "\n") end
        end
        timing = initial
        view, lastFrame, since = nil, nil, nil
        frames, cost, peak, peaks = 0, 0, 0, {}
    end

    local function draw(now, transport)
        if not valid(gameplay) then gameplay = StaticFindObject("/Script/Engine.Default__GameplayStatics") end
        local pc = valid(world) and gameplay:GetPlayerController(world, 0)
        local pawn = valid(pc) and pc.Pawn
        if not valid(pawn) or pawn:GetClass():GetFName():ToString() ~= "BP_PlayerCharacter_C" then
            if view then clear() end
            return
        end
        if view and (view.owner ~= pc:GetAddress() or not valid(view.widget) or not view.widget:IsInViewport()) then
            clear()
        end
        if not view then view = create(world, pc, options) end
        if view.position then
            local v = pawn:K2_GetActorLocation()
            local xyz = string.format("X  %.2f    Y  %.2f    Z  %.2f  m", v.X/100, v.Y/100, v.Z/100)
            if view.xyz ~= xyz then
                view.position.text:SetText(FText(xyz))
                view.xyz = xyz
            end
        end
        if view.timing and view.stats ~= timing then
            view.timing.text:SetText(FText(timing))
            view.stats = timing
        end
        if not view.network then return end
        local session = transport and transport.session
        if not session or not session.connected then
            if view.networkValue then
                view.network.text:SetText(FText(""))
                view.network.row:SetVisibility(1)
            end
            view.networkValue, view.networkWarn, view.nextNetwork, view.session = nil, nil, nil, nil
        elseif not view.nextNetwork or now >= view.nextNetwork or view.session ~= session then
            view.session, view.nextNetwork = session, now + 0.5
            local text, degraded = networkText(transport.networkStats())
            if view.networkValue ~= text then
                view.network.text:SetText(FText(text))
                view.network.row:SetVisibility(text ~= "" and 3 or 1)
                view.networkValue = text
            end
            if view.networkWarn ~= degraded then
                view.network.text:SetColorAndOpacity({SpecifiedColor=degraded and warning or coolWhite, ColorUseRule=0})
                view.networkWarn = degraded
            end
        end
    end

    local function sample(now)
        if not lastFrame then
            since, lastFrame = now, now
            return
        end
        frames = frames + 1
        peak = math.max(peak, now - lastFrame)
        lastFrame = now
        cost = cost + (os.clock() - now)
        local elapsed = now - since
        if elapsed < 0.5 then return end
        -- Keep half-second peaks long enough to catch a hitch in a screenshot.
        peaks[#peaks+1] = {time=now, peak=peak}
        while now - peaks[1].time >= 5 do table.remove(peaks, 1) end
        local worst = 0
        for _, batch in ipairs(peaks) do worst = math.max(worst, batch.peak) end
        timing = string.format("%.0f FPS  ·  %.2f ms/帧  ·  5 秒峰值 %.1f ms  ·  联机同步 %.2f ms",
            frames / elapsed, elapsed * 1000 / frames, worst * 1000, cost * 1000 / frames)
        since, frames, peak, cost = now, 0, 0, 0
    end

    local function update(now, transport)
        if not options.coordinates and not options.performance and
            not (options.network and transport and transport.session.connected) then
            if view then clear() end
            return
        end
        if view and options.performance and frameDriven then sample(now) end
        if now < nextDraw then return end
        nextDraw = now + 0.1
        local ok, err = pcall(draw, now, transport)
        if not ok then
            print("[GhostrunnerCoop] Diagnostics HUD: " .. tostring(err) .. "\n")
            nextDraw = now + 5
        end
    end

    return {update=update, clear=clear}
end
