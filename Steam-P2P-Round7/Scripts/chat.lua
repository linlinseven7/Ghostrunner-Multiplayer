-- The Lua and Steam threads exchange discrete room events separately from pose snapshots.
return function(link, colors, styleEdit, shorten, levelTitle, badgeTexture, uiTexture, roomInfo)
    local history, strips, untilAt = {}, {}, 0
    local chat = {history=history}
    local system = {name="系统",seat="system"}
    local lastError, pending, legacy, view, editor, motion
    local seats = {"host", "join", "3", "4"}
    local prefixes = {host="[房主] ", join="[队友] ", ["3"]="[队友 3] ", ["4"]="[队友 4] "}
    link.seats = link.seats or {}
    local white = {R=0.905,G=0.939,B=0.982,A=1}
    local slate = {R=0.292,G=0.386,B=0.521,A=1}
    local muted = {R=0.212,G=0.305,B=0.421,A=1}
    local blue = {R=0.0284,G=0.2623,B=1,A=1}
    local warning = {R=1,G=0.0437,B=0.063,A=1}
    local inputBg = {R=0.0037,G=0.0075,B=0.016,A=0.88}
    local roomBg = {R=blue.R,G=blue.G,B=blue.B,A=0.22}
    local function valid(obj) return obj and obj:IsValid() end

    local function append(member, message, kind)
        local item = {name=member.name, seat=member.seat, text=message, kind=kind}
        if #history == 50 then table.remove(history, 1) end
        history[#history+1] = item
        pending = true
        if member == system then return end
        -- Keep an independent lifetime per player message, even across bursts of system events.
        item.sentAt = os.clock()
        untilAt = item.sentAt + 6
        if #strips == 3 then table.remove(strips, 1) end
        strips[#strips+1] = item
    end

    local function setImage(item, name)
        local asset = view.textures[name]
        if asset ~= false and not valid(asset) then
            local load = colors[name] and badgeTexture or uiTexture
            asset = load(view.pc:GetWorld(), name)
            view.textures[name] = asset or false
        end
        if asset then item:SetBrushFromTexture(asset, false) end
        item:SetVisibility(asset and 3 or 1)
        return asset
    end

    local function place(parent, item, x, y, w, h)
        local slot = parent:AddChildToCanvas(item)
        slot:SetPosition({X=x,Y=y})
        slot:SetSize({X=w,Y=h})
        return item
    end

    local function tint(item, color)
        item:SetColorAndOpacity({SpecifiedColor=color,ColorUseRule=0})
    end

    local function textBlock(size)
        local text = view.make("TextBlock")
        text.Font.Size = size
        text:SetVisibility(3)
        return text
    end

    local function animate(row, elapsed, remaining)
        local opacity = 1
        if motion then
            if remaining and remaining < 0.2 then
                opacity = (remaining / 0.2)^3
            elseif elapsed < 0.2 then
                opacity = 1 - (1 - elapsed / 0.2)^3
            end
        end
        if row.opacity ~= opacity then
            row.canvas:SetRenderTranslation({X=-12*(1-opacity),Y=0})
            row.canvas:SetRenderOpacity(opacity)
            row.opacity = opacity
        end
    end

    local function makeStrip(y)
        local row = place(view.canvas, view.make("CanvasPanel"), 0,y,480,34)
        local background = place(row, view.make("Image"), 0,0,480,34)
        if not setImage(background, "chat-strip-a") then
            background = place(row, view.make("Border"), 0,0,480,34)
            background:SetBrushColor(inputBg)
        end
        local bar = place(row, view.make("Border"), 0,0,2,34)
        local icon = place(row, view.make("Image"), 12,7,20,20)
        local function label()
            local box = place(row, view.make("SizeBox"), 40,6,426,22)
            local text = textBlock(13)
            box:SetContent(text)
            return {box=box, text=text}
        end
        local name, body = label(), label()
        tint(body.text, white)
        return {canvas=row, background=background, bar=bar, icon=icon, name=name, body=body}
    end

    -- Measure actual Slate glyphs once when a message changes. A long single-line
    -- preview ends at a UTF-8 boundary; its full text stays in the scroll history.
    local function fit(label, value, limit)
        local function measure(text)
            label.text:SetText(FText(text))
            label.box:ForceLayoutPrepass()
            return math.ceil(label.box:GetDesiredSize().X)
        end
        local width = measure(value)
        if width <= limit then return width end
        local low, high = 0, utf8.len(value) - 1
        while low < high do
            local mid = (low + high + 1) // 2
            if measure(shorten(value, mid)) <= limit then
                low = mid
            else
                high = mid - 1
            end
        end
        return measure(shorten(value, low))
    end

    local function bindStrip(row, item)
        local color = colors[item.seat]
        row.bar:SetBrushColor(color)
        setImage(row.icon, item.seat)
        tint(row.name.text, color)
        local nameWidth = fit(row.name, item.name, 176)
        local left = 40 + nameWidth + 8
        local bodyWidth = fit(row.body, item.text, 480-left-14)
        row.name.box.Slot:SetSize({X=nameWidth,Y=22})
        row.body.box.Slot:SetPosition({X=left,Y=6})
        row.body.box.Slot:SetSize({X=bodyWidth,Y=22})
        row.background.Slot:SetSize({X=left+bodyWidth+14,Y=34})
        row.item = item
    end

    local function renderStrips(now)
        while strips[1] and now >= strips[1].sentAt + 6 do table.remove(strips, 1) end
        for i=1,math.max(#strips, #view.rows) do
            local item = strips[#strips-i+1]
            local row = view.rows[i]
            if item then
                if not row then
                    row = makeStrip((3-i)*40)
                    view.rows[i] = row
                end
                if row.item ~= item then
                    bindStrip(row, item)
                    row.canvas:SetVisibility(3)
                end
                animate(row, now-item.sentAt, item.sentAt+6-now)
            elseif row.item then
                row.item = nil
                row.canvas:SetVisibility(1)
            end
        end
    end

    local function makeHistoryRow(isSystem)
        local panel, square, icon = view.make("HorizontalBox"), view.make("SizeBox"), view.make("Image")
        local size = isSystem and 13 or 22
        local inset = (22-size)/2
        square:SetWidthOverride(size)
        square:SetHeightOverride(size)
        square:SetContent(icon)
        local slot = panel:AddChildToHorizontalBox(square)
        slot:SetVerticalAlignment(1)
        slot:SetPadding({Left=inset,Top=inset,Right=inset+8,Bottom=inset})
        panel:SetVisibility(4)
        local row = {panel=panel, icon=icon, isSystem=isSystem}
        if not isSystem then
            row.name = textBlock(13)
            row.name:SetVisibility(0)
            panel:AddChildToHorizontalBox(row.name):SetVerticalAlignment(1)
            -- Keep the full Steam identity accessible when the inline nickname is abbreviated.
            local tooltip = view.make("Border")
            tooltip:SetBrushColor(inputBg)
            tooltip:SetPadding({Left=8,Top=4,Right=8,Bottom=4})
            row.description = textBlock(12)
            row.description.WrapTextAt = 440
            tint(row.description, white)
            tooltip:SetContent(row.description)
            row.name:SetToolTip(tooltip)
            row.host = textBlock(11)
            row.host:SetText(FText(" 房主"))
            tint(row.host, colors.host)
            panel:AddChildToHorizontalBox(row.host):SetVerticalAlignment(1)
            local dot = textBlock(13)
            dot:SetText(FText("  ·  "))
            tint(dot, muted)
            panel:AddChildToHorizontalBox(dot):SetVerticalAlignment(1)
        end
        row.body = textBlock(isSystem and 12 or 13)
        row.body.WrappingPolicy = 1
        row.body:SetAutoWrapText(true)
        tint(row.body, isSystem and muted or white)
        panel:AddChildToHorizontalBox(row.body):SetSize({SizeRule=1,Value=1})
        return row
    end

    local function identity(row)
        local item = row.item
        local role = item.seat
        if role == "host" and chat.ownerPending then role = "join" end
        row.host:SetVisibility(role == "host" and 3 or 1)
        row.description:SetText(FText(prefixes[role] .. item.name .. "  ·  " .. item.text))
    end

    local function updateRoom()
        local code, count = roomInfo()
        local available = code ~= nil
        if view.roomVisible ~= available then
            view.roomBadge:SetVisibility(available and 3 or 1)
            view.roomLabel:SetVisibility(available and 3 or 1)
            view.roomVisible = available
        end
        if available and (view.code ~= code or view.count ~= count) then
            view.roomLabel:SetText(FText(code .. " · " .. count))
            view.code, view.count = code, count
        end
        local seat = link.members.self.seat
        if view.own ~= seat then
            view.ownBar:SetBrushColor(colors[seat])
            setImage(view.ownIcon, seat)
            view.own = seat
        end
        view.nextRoomCheck = os.clock() + 0.25
    end

    local function render()
        pending = false
        updateRoom()
        local rows, scroll = view.rows, view.scroll
        local recycled
        while rows[1] and rows[1].item ~= history[1] do
            assert(scroll:RemoveChildAt(0), "Chat row unavailable")
            recycled = table.remove(rows, 1)
        end
        if view.ownerPending ~= chat.ownerPending then
            for _, row in ipairs(rows) do
                if row.item.seat == "host" then identity(row) end
            end
            view.ownerPending = chat.ownerPending
        end
        for i=#rows+1,#history do
            local item = history[i]
            local isSystem = item.seat == "system"
            local row
            if recycled and recycled.isSystem == isSystem then
                row, recycled = recycled, nil
            else
                row = makeHistoryRow(isSystem)
            end
            row.item = item
            if isSystem then
                setImage(row.icon, "chat-icon-" .. item.kind)
            else
                setImage(row.icon, item.seat)
                row.name:SetText(FText(shorten(item.name, 14)))
                tint(row.name, colors[item.seat])
                identity(row)
            end
            row.body:SetText(FText(item.text))
            scroll:AddChild(row.panel):SetPadding({Left=0,Top=2,Right=8,Bottom=3})
            rows[i] = row
        end
        scroll:ScrollToEnd()
        -- Slate measures wrapped text on the next layout pass.
        view.scrollAfterLayout = 2
    end

    local function discardEditor()
        local old = editor
        editor = nil
        if old and valid(old.widget) then old.widget:RemoveFromParent() end
    end

    local function feedback(problem)
        if view.problem == problem then return end
        view.problem = problem
        view.shortcuts:SetVisibility(problem and 1 or 3)
        view.error:SetVisibility(problem and 3 or 1)
        if problem then view.error:SetText(FText(problem)) end
    end

    local function updateCounter(draft)
        if view.draft == draft then return end
        view.confirmAt = nil
        view.draft = draft
        feedback(nil)
        local length = utf8.len(draft)
        local invalid = not length or length > 80 or #draft > 240
        if length ~= view.length or invalid ~= view.invalid then
            tint(view.counter, invalid and warning or slate)
            view.counter:SetText(FText(length and (length .. " / 80") or "编码错误"))
            view.length, view.invalid = length, invalid
        end
    end

    local function addInput()
        local input = place(view.canvas, view.make("EditableTextBox"), 55,275,392,38)
        styleEdit(input,14)
        input:SetHintText(FText("输入消息…"))
        input.ClearKeyboardFocusOnCommit = false
        input.RevertTextOnEscape = false
        return input
    end

    local function buildPanel()
        local canvas = view.canvas
        local function add(kind,x,y,w,h)
            return place(canvas, view.make(kind), x,y,w,h)
        end
        local function bar(x,y,w,h,color)
            local item = add("Border",x,y,w,h)
            item:SetBrushColor(color)
            item:SetVisibility(3)
            return item
        end
        local function label(x,y,w,size,color,value)
            local item = place(canvas, textBlock(size), x,y,w,24)
            tint(item, color)
            if value then item:SetText(FText(value)) end
            return item
        end
        local function image(x,y,w,h,name)
            local item = add("Image",x,y,w,h)
            if name then setImage(item, name) end
            return item
        end

        if not setImage(add("Image",0,0,548,326), "chat-panel-a") then
            bar(0,0,548,326,inputBg)
        end
        image(18,13,15,15,"chat-icon-msg")
        label(42,9,84,14,white,"房间聊天")
        view.roomBadge = bar(126,10,164,22,roomBg)
        view.roomLabel = label(128,11,160,12,white)
        view.roomLabel:SetJustification(1)
        view.shortcuts = label(296,12,236,11,slate,"滚轮 历史   Enter 发送   Esc 关闭")
        view.shortcuts:SetJustification(2)
        view.error = label(296,12,236,11,warning)
        view.error:SetJustification(2)
        view.error:SetVisibility(1)
        view.scroll = add("ScrollBox",16,46,516,214)
        bar(16,274,516,40,inputBg)
        bar(16,274,516,1,blue)
        bar(16,313,516,1,blue)
        bar(531,275,1,38,blue)
        view.ownBar = bar(16,274,3,40,colors[link.members.self.seat])
        view.ownIcon = image(29,284,20,20)
        view.input = addInput()
        view.counter = label(450,284,70,12,slate)
        view.counter:SetJustification(2)
    end

    local function build(pc, room, editing, library, width, height, left, scale)
        local widget = library:Create(pc:GetWorld(), StaticFindObject("/Script/Ghostrunner.InGameHUD"), pc)
        assert(valid(widget) and valid(widget.WidgetTree), "Chat widget unavailable")
        local tree = widget.WidgetTree
        local function make(kind)
            local class = StaticFindObject("/Script/UMG." .. kind)
            local obj = StaticConstructObject(class, tree, 0, 0, 0, nil, false, false, nil)
            assert(valid(obj), "Chat widget unavailable: " .. kind)
            return obj
        end
        local root, canvas = make("CanvasPanel"), make("CanvasPanel")
        tree.RootWidget = root
        local slot = root:AddChildToCanvas(canvas)
        local anchor = {X=0,Y=1}
        slot:SetAnchors({Minimum=anchor, Maximum=anchor})
        slot:SetAlignment(anchor)
        slot:SetPosition({X=left,Y=-248})
        slot:SetSize({X=width,Y=height})
        canvas:SetRenderTransformPivot(anchor)
        canvas:SetRenderScale({X=scale,Y=scale})
        widget:SetVisibility(editing and 4 or 3)
        root:SetVisibility(4)
        canvas:SetVisibility(4)
        view = {pc=pc, widget=widget, canvas=canvas, make=make, library=library, textures={},
                rows={}, room=room, cursor=pc.bShowMouseCursor, scale=scale, generation=link.generation}
        if editing then buildPanel() end
        widget:AddToViewport(1200)
    end

    local function create(pc, room, editing, nativePanel)
        local library = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary")
        local layout = StaticFindObject("/Script/UMG.Default__WidgetLayoutLibrary")
        local screen, dpi = layout:GetViewportSize(pc), layout:GetViewportScale(pc)
        local viewportWidth = screen.X / dpi
        local width, left = editing and 548 or 480, 36
        local height = editing and 326 or 114
        local scale = math.min(1, (viewportWidth - 2*left)/width, (screen.Y/dpi - 264)/height)
        assert(scale > 0, "Invalid chat viewport")
        if editing and editor then
            if editor.generation == link.generation and editor.scale == scale and
                valid(editor.pc) and editor.pc:GetAddress() == pc:GetAddress() and
                valid(editor.widget) and editor.widget:IsInViewport() and valid(editor.input) then
                view, editor = editor, nil
                view.room, view.cursor = room, pc.bShowMouseCursor
                view.input:SetText(FText(""))
                view.widget:SetVisibility(4)
            else
                discardEditor()
            end
        end
        if not view or not editing then
            build(pc, room, editing, library, width, height, left, scale)
        end
        if editing then
            feedback(nil)
            updateCounter("")
            render()
            view.openedAt = os.clock()
            animate(view, 0)
            if nativePanel then
                view.visibility = nativePanel:GetVisibility()
                view.nativePanel = nativePanel
                nativePanel:RegisterEvents(false)
                nativePanel:SetVisibility(3)
            elseif room then
                -- Keep chat at its gameplay anchor. Hide the card only if both cannot fit.
                local margin = (viewportWidth - room.width*room.scale) / 2
                local shift = math.max(0, left + width*scale + 32 - margin)
                if margin - shift >= left then
                    room.canvas:SetRenderTranslation({X=shift,Y=0})
                    room.widget:SetVisibility(3)
                else
                    room.widget:SetVisibility(1)
                end
            end
            view.composingAt, view.cancelAt, view.confirmAt = nil, nil, nil
            view.imeKey, view.committed, view.closing = nil, nil, nil
            view.lostFocusAt, view.focusAttempts = nil, 0
            view.nextCheck, view.nextFocus = os.clock()+0.04, os.clock()+0.08
            pc.bShowMouseCursor = true
            library:SetInputMode_UIOnlyEx(pc, view.input, 0)
        end
    end

    local function report(err)
        if lastError ~= tostring(err) then
            lastError = tostring(err)
            print("[GRC Chat] " .. lastError .. "\n")
        end
    end

    local function activePanel(panel)
        return valid(panel) and panel:IsInViewport() and panel:IsVisible()
    end

    local function restoreInput(old)
        if not valid(old.pc) then return end
        local panel = old.nativePanel
        if panel and (link.loading or not activePanel(panel)) then return end
        old.pc.bShowMouseCursor = old.cursor
        if panel then
            panel:SetVisibility(old.visibility)
            panel:RegisterEvents(true)
            local button = panel.CurrButton
            old.library:SetInputMode_GameAndUIEx(old.pc, valid(button) and button or nil, 0, false)
        elseif old.room and valid(old.room.widget) and old.room.widget:IsInViewport() then
            old.library:SetInputMode_UIOnlyEx(old.pc, old.room.widget, 0)
        else
            old.library:SetInputMode_GameOnly(old.pc)
        end
    end

    function chat.close(discard)
        local old, editing = view, link.chatOpen
        link.chatOpen, view = false, nil
        if link.loading then strips, untilAt = {}, 0 end
        if editor and (discard or link.loading or not link.session.connected) then
            local ok, err = pcall(discardEditor)
            if not ok then report(err) end
        end
        if not old then return end
        if editing then
            if old.room and valid(old.room.widget) then
                local ok, err = pcall(function()
                    old.room.widget:SetVisibility(4)
                    if valid(old.room.canvas) then old.room.canvas:SetRenderTranslation({X=0,Y=0}) end
                end)
                if not ok then report(err) end
            end
            local ok, err = pcall(restoreInput, old)
            if not ok then report(err) end
        end
        if not valid(old.widget) then return end
        if editing and not discard and not link.loading and link.session.connected and link.members.peer then
            -- Release Slate focus first. Keep a collapsed editor only in this world.
            local ok, err = pcall(function() old.widget:SetVisibility(1) end)
            if ok then
                old.nativePanel, old.room = nil, nil
                editor = old
                return
            end
            report(err)
        end
        local ok, err = pcall(function() old.widget:RemoveFromParent() end)
        if not ok then
            report(err)
            local hidden, problem = pcall(function() old.widget:SetVisibility(1) end)
            if not hidden then report(problem) end
        end
    end

    function chat.open(pc, room, nativePanel)
        if link.chatOpen or not link.session.connected or not link.members.peer or not link.members.self or
            link.loading or not valid(pc) then return end
        chat.close()
        link.chatOpen = true
        local ok, err = pcall(create, pc, room, true, nativePanel)
        if not ok then
            chat.close(true)
            report(err)
            return false
        end
        return true
    end

    local function hasFocus()
        return view.input:HasKeyboardFocus() or view.input:HasFocusedDescendants()
    end

    local function logFocus(message)
        if link.gameplayLog then link.gameplayLog("[GRC Chat] " .. message .. "\n") end
    end

    local function replaceInput(reason)
        local input = addInput()
        input:SetText(FText(view.draft))
        view.input:RemoveFromParent()
        view.input, view.confirmAt = input, nil
        logFocus("editor replaced: " .. reason)
    end

    local function recoverFocus(now, busy)
        if hasFocus() then
            if view.focusAttempts > 0 then logFocus("focus restored") end
            view.lostFocusAt, view.focusAttempts = nil, 0
            -- A broken text service can leave the caret visible. Only retry a
            -- failed Enter when the IME stays busy and the draft never changes.
            if view.confirmAt and not view.imeKey and now - view.confirmAt >= 1 then
                replaceInput("IME commit stalled")
                view.library:SetInputMode_UIOnlyEx(view.pc, view.input, 0)
            end
            return
        end
        -- Give a candidate window time to return focus. A stale TSF composition
        -- must not prevent Slate from accepting text indefinitely.
        view.lostFocusAt = view.lostFocusAt or now
        if now < view.nextFocus or (busy and now - view.lostFocusAt < 0.75) then return end
        if view.focusAttempts == 0 then
            logFocus(busy and "focus lost, IME busy" or "focus lost")
        elseif view.focusAttempts == 3 then
            -- Replace only the unresponsive editor once per continuous loss.
            replaceInput("focus unavailable")
        end
        view.focusAttempts = view.focusAttempts + 1
        view.nextFocus = now + (view.focusAttempts > 3 and 1 or 0.25)
        view.library:SetInputMode_UIOnlyEx(view.pc, view.input, 0)
    end

    local function checkEditor()
        if view.imeKey and not link.chatKeyDown(true) then view.imeKey = nil end
        local now = os.clock()
        if now < view.nextCheck then return end
        view.nextCheck = now + 0.03
        if now >= view.nextRoomCheck then updateRoom() end
        updateCounter(view.input:GetText():ToString())
        if not link.chatForeground(true) then
            view.lostFocusAt, view.focusAttempts, view.confirmAt = nil, 0, nil
            return
        end
        local busy = link.imeBusy(true)
        if busy then
            if not view.committed then view.composingAt = now end
            if view.confirmAt and view.imeKey then view.confirmAt = now end
        else
            view.committed, view.cancelAt, view.confirmAt = nil, nil, nil
        end
        recoverFocus(now, busy)
    end

    local function candidateKey(now)
        -- Slate can finish composition before a deferred key callback runs.
        if link.imeBusy(true) or (view.composingAt and now - view.composingAt < 0.075) then
            -- TSF may still report this composition after key-up, even if
            -- the key was already released when the callback arrived.
            view.committed, view.composingAt = true, nil
            view.imeKey = link.chatKeyDown(true)
            return true
        end
    end

    function chat.cancel()
        if not link.chatOpen or view.closing or view.imeKey or not link.chatForeground(true) then return end
        view.confirmAt = nil
        local now = os.clock()
        if candidateKey(now) then
            -- Leave the first Escape to the IME. A second deliberate press
            -- releases the editor even if the input service stays busy.
            if not view.cancelAt or now - view.cancelAt > 1.5 then
                view.cancelAt = now
                return
            end
            if now - view.cancelAt < 0.12 then return end
            view.closing = {discard=true}
            return
        end
        view.closing = {}
    end

    function chat.send()
        if not link.chatOpen or view.closing or view.imeKey or not valid(view.input)
            or not link.chatForeground(true) then return end
        local now = os.clock()
        if candidateKey(now) then
            if hasFocus() then
                -- The last character may have arrived between editor polls.
                updateCounter(view.input:GetText():ToString())
                view.confirmAt = now
            end
            return
        end
        if not hasFocus() then return end
        local draft = view.input:GetText():ToString()
        updateCounter(draft)
        local message = draft:match("^%s*(.-)%s*$")
        if message == "" then view.closing = {} return end
        local problem
        local length = utf8.len(message)
        if not length then
            problem = "文字编码无效"
        elseif length > 80 or #message > 240 then
            problem = "最多 80 字，限 240 字节"
        elseif message:find("%c") then
            problem = "请使用单行文字"
        elseif not link.session.connected or not link.members.peer or not link.members.self then
            problem = "队友已断开"
        elseif not link.command("chat|" .. message) then
            problem = "发送失败，请稍后重试"
        end
        if problem then
            feedback(problem)
            return
        end
        view.closing = {}
        append(link.members.self, message)
        return true
    end

    local function closeOnDisconnect()
        -- Clear the roster immediately, but never hand a held Enter back to the menu.
        if link.chatOpen and not link.loading and (view.closing or link.chatKeyDown(true)) then
            view.closing = {discard=true}
        else
            chat.close(true)
        end
    end

    local function updateView(roomVisible)
        if link.chatOpen then
            if link.loading or view.generation ~= link.generation or not valid(view.widget) or not view.widget:IsInViewport()
                or (view.nativePanel and not activePanel(view.nativePanel))
                or (view.room and (not roomVisible or not valid(view.room.widget) or not view.room.widget:IsInViewport())) then
                chat.close(true)
            elseif not valid(view.input) or not valid(view.pc) then
                chat.close(true)
            elseif view.closing then
                -- Keep UI-only input until Slate has also processed key-up.
                if link.chatKeyDown(true) then
                    view.closing.released = false
                elseif view.closing.released then
                    chat.close(view.closing.discard)
                else
                    view.closing.released = true
                end
            elseif not link.session.connected then
                closeOnDisconnect()
            else
                animate(view, os.clock()-view.openedAt)
                if pending or view.ownerPending ~= chat.ownerPending then
                    render()
                elseif view.scrollAfterLayout then
                    view.scrollAfterLayout = view.scrollAfterLayout - 1
                    if view.scrollAfterLayout == 0 then
                        view.scroll:ScrollToEnd()
                        view.scrollAfterLayout = nil
                    end
                end
                checkEditor()
            end
            return
        end
        local now = os.clock()
        if link.loading or not link.session.connected or now >= untilAt then
            strips, untilAt = {}, 0
            if view or link.loading then chat.close() end
            return
        end
        if roomVisible then
            if view then chat.close() end
            return
        end
        if view and (not valid(view.widget) or not view.widget:IsInViewport() or
            not valid(view.pc) or view.generation ~= link.generation) then
            chat.close()
        end
        if not view then
            local pc = FindFirstOf("PlayerControllerOML")
            if not valid(pc) then return end
            create(pc, nil, false)
        end
        renderStrips(now)
    end

    function chat.update(roomVisible, enableMotion)
        motion = enableMotion and not (link.settings and link.settings.reducedMotion)
        if not view and untilAt == 0 and not (editor and link.loading) then return end
        local ok, err = pcall(updateView, roomVisible)
        if not ok then
            -- A menu may have been destroyed during travel. Keep polling Steam and keep the history.
            strips, untilAt = {}, 0
            chat.close(true)
            report(err)
        end
    end

    -- Keep the two-member view stable for gameplay callers. Each seat owns its
    -- own chapter notification state, including while another player loads.
    local function syncMembers(seat)
        local members = link.members
        members.self, members.peer = link.seats[seat], nil
        for _, role in ipairs(seats) do
            if role ~= seat and link.seats[role] then
                members.peer = link.seats[role]
                break
            end
        end
    end

    function chat.event(line, seat)
        local members = link.members
        if line == "clear|all" or line == "clear|peer" then
            closeOnDisconnect()
            if line == "clear|peer" and seat == "host" then
                -- The host keeps the room after the last confirmed peer leaves.
                -- Several seats can go offline before this tick reads their individual clears.
                for _, role in ipairs(seats) do
                    local member = link.seats[role]
                    if member and role ~= seat then
                        append(system, member.name .. " 已离开房间", "leave")
                    end
                end
            else
                for i=#history,1,-1 do history[i] = nil end
            end
            strips, untilAt, members.peer, pending = {}, 0, nil, false
            if line == "clear|all" then members.self, legacy = nil, nil end
            for role, member in pairs(link.seats) do
                if member ~= members.self then link.seats[role] = nil end
            end
            return
        end
        if line:sub(1,6) == "clear|" then
            local role = line:sub(7)
            local previous = link.seats[role]
            if not previous then return end
            link.seats[role] = nil
            syncMembers(seat)
            if not members.self or not members.peer then closeOnDisconnect() end
            if role ~= seat then
                append(system, previous.name .. " 已离开房间", "leave")
                return {seat=role,name=previous.name,identity=previous.identity,kind="leave",action="已离开房间"}
            end
            return
        end
        if line:sub(1,5) == "chat|" then
            if legacy then
                if members.peer then append(members.peer, line:sub(6)) end
            else
                local role, message = line:match("^chat|(%w+)|(.+)$")
                local member = link.seats[role]
                if member and role ~= seat then append(member, message) end
            end
            return
        end
        local role, id, build, mode, level, name = line:match("^info|(%w+)|(%d+)|(%d+)|(%a+)|(%d+)|(.+)$")
        legacy = role == "self" or role == "peer"
        if role == "self" then role = seat
        elseif role == "peer" then role = seat == "host" and "join" or "host" end
        assert(prefixes[role] and name and utf8.len(name), "Invalid Steam member")
        -- A fresh seat can arrive before the previous seat's clear event.
        for other, occupant in pairs(link.seats) do
            if other ~= role and occupant.id == id then
                if other == seat then return end
                link.seats[other] = nil
            end
        end
        local member = {id=id, build=build, mode=mode, level=tonumber(level), name=name, seat=role}
        local previous = link.seats[role]
        member.identity = previous and previous.id == id and previous.identity or {}
        link.seats[role] = member
        syncMembers(seat)
        if role == seat then return end
        local notice
        if not previous or previous.id ~= id then
            append(system, name .. " 已加入房间", "join")
            notice = {seat=role,name=member.name,identity=member.identity,kind="join",action="已加入房间"}
        elseif mode ~= "menu" then
            member.lastLevel = previous.lastLevel
        end
        if member.level > 0 and member.lastLevel ~= mode .. level then
            member.lastLevel = mode .. level
            append(system, name .. " 已进入" .. levelTitle(member), "level")
        end
        return notice
    end
    return chat
end
