-- Both custom actions use EBindingType::None. Keep each slot's FKey and
-- its native label in sync without reloading the game's Controls bindings.
local function displayKey(widget, slot, key)
    local value = {KeyName=FName(key)}
    widget["Binding"..slot.."Key"] = value
    local label = widget["Txt"..slot]
    local library = StaticFindObject("/Script/Engine.Default__KismetInputLibrary")
    label:SetText(library:Key_GetDisplayName(value))
    local color = key == "None" and widget.TextColorNone or widget.TextColorNormal
    label:SetColorAndOpacity({SpecifiedColor={R=color.R,G=color.G,B=color.B,A=color.A},ColorUseRule=0})
end

local function loadBindings(view, values)
    for _, row in ipairs(view.bindings) do
        local spec = row.spec
        for _, slot in ipairs({"Prime", "Alt"}) do
            local key = values[slot == "Prime" and spec.primary or spec.secondary]
            row[slot] = key
            row.widget[slot.."Action"] = {ActionName=FName(spec.action), Key={KeyName=FName(key)}}
            displayKey(row.widget, slot, key)
        end
    end
end

local function clearDuplicate(rows, edited, key)
    if key == "None" then return end
    -- Base actions use the stock conflict dialog. It cannot distinguish
    -- the two runtime rows sharing EBindingType::None.
    for _, row in ipairs(rows) do
        if row ~= edited then
            for _, slot in ipairs({"Prime", "Alt"}) do
                if row[slot] == key then
                    displayKey(row.widget, slot, "None")
                    row[slot] = "None"
                end
            end
        end
    end
end

local function updateBindingFlag(view, settings)
    local dirty = false
    for _, row in ipairs(view.bindings) do
        if row.Prime ~= settings[row.spec.primary] or row.Alt ~= settings[row.spec.secondary] then
            dirty = true
        end
    end
    view.keysDirty = dirty
    local saved = view.savedFlag
    view.keyFlag:SetState(dirty and 1 - saved or saved, false, false)
    view.panel:AnyOptionChange()
end

local function syncBindings(view, settings, applied, selected)
    local flag = view.keyFlag
    applied = applied or flag.TmpState ~= view.savedFlag
    if not applied and view.keysDirty and flag.State == flag.TmpState then
        -- Native Undo restored the option. Discard the key previews too.
        loadBindings(view, settings)
        view.keysDirty = false
    end
    if not applied and not selected then return false end

    -- Apply and a final edit can arrive in one tick. Read all four live
    -- keys before committing, even if another option enabled Apply.
    local capturing = view.window.PanelKeyBinding:GetVisibility() == 0
    local refresh = view.capturing and not capturing
    view.capturing = capturing
    local edited = false
    for _, row in ipairs(view.bindings) do
        for _, slot in ipairs({"Prime", "Alt"}) do
            local key = row.widget["Binding"..slot.."Key"].KeyName:ToString()
            if key ~= row[slot] then
                edited = true
                clearDuplicate(view.bindings, row, key)
                row[slot] = key
            end
            -- Escape can restore a cached label from before a reset.
            if refresh then displayKey(row.widget, slot, key) end
        end
    end
    if applied then
        view.savedFlag, view.keysDirty = flag.TmpState, false
    elseif edited then
        updateBindingFlag(view, settings)
    end
    return applied
end

-- Ghostrunner keeps the tab buttons and their navigation panels in SubPanelsList.
-- Use the base settings panel so native Restore/Apply only visit our rows.
local function createPanel(view, profile, valid)
    local window = view.window
    local game = window.PanelSubGameplay
    local right = window.RtxtNext:GetParent()
    local top = right:GetParent()
    local pc = window:GetOwningPlayer()
    local library = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary")
    local panelClass = StaticFindObject("/Script/Ghostrunner.PanelSettingsSubBase")
    local function make(tree, name)
        local class = StaticFindObject("/Script/UMG."..name)
        return StaticConstructObject(class, tree, 0, 0, 0, nil, false, false, nil)
    end
    -- The game's menu font loses Chinese glyphs in English and can keep
    -- blank runs after changing back. Keep the style and use Slate's fallback.
    local fallback = StaticFindObject("/Engine/EngineFonts/Roboto.Roboto")
    local function useChineseFont(text)
        if not valid(fallback) then return end
        local font = text.Font
        font.FontObject = fallback
        text:SetFont(font)
    end
    local panel = library:Create(pc, panelClass, pc)
    view.panel = panel
    local box = make(panel.WidgetTree, "VerticalBox")
    panel.WidgetTree.RootWidget = box
    -- Borrow the native fades only. A gameplay panel also resets its hidden
    -- language selector, even after its original children have been removed.
    panel.OnShowAnim, panel.OnHideAnim = game.OnShowAnim, game.OnHideAnim
    panel.OnShowAnimPtr, panel.OnHideAnimPtr = game.OnShowAnimPtr, game.OnHideAnimPtr
    panel.bUseAnimation = game.bUseAnimation
    panel.bCanRegisterEvents = game.bCanRegisterEvents
    local slot = game:GetParent():AddChildToCanvas(panel)
    panel:HideInstant()
    slot:SetAnchors(game.Slot:GetAnchors())
    slot:SetOffsets(game.Slot:GetOffsets())

    local rows, buttons, options = {}, {}, {}
    for index, spec in ipairs(profile.options) do
        local key, title = spec[1], spec[2]
        local iterator = key == "animation"
        local sample = iterator and game.OptLanguage or game.OptSubtitles
        local values = iterator and {1,2,3} or {false,true}
        local widget = library:Create(pc, sample:GetClass(), pc)
        widget.Title = FText(title)
        if not iterator then
            widget.bReverseOrder = sample.bReverseOrder
            -- OptionOne is the right (enabled) segment.
            widget.OptionOne, widget.OptionTwo = FText("开启"), FText("关闭")
        end
        box:AddChildToVerticalBox(widget)
        useChineseFont(widget.TxtTitle)
        widget:SetPadding(sample.Padding)
        widget.BtnOption:Init(panel)
        if iterator then
            useChineseFont(widget.TxtOption)
            widget.bCanLoop = false
            widget:UpdateOptions({FText("低"), FText("中"), FText("高")}, 0, true, true)
        else
            useChineseFont(widget.TxtOptionOne)
            useChineseFont(widget.TxtOptionTwo)
        end
        rows[index] = {widget=widget, key=key, values=values}
        buttons[index], options[index] = widget.BtnOption, widget
    end
    local bindings = {}
    local selectorClass = window.PanelSubKeyBindings.OptAttack:GetClass()
    for _, spec in ipairs(profile.bindings) do
        local widget = library:Create(pc, selectorClass, pc)
        widget.Title, widget.BindingName = FText(spec.title), FString(spec.action)
        widget.bIsAction = true
        box:AddChildToVerticalBox(widget)
        useChineseFont(widget.TxtTitle)
        widget:SetPadding(game.OptSubtitles.Padding)
        widget.BtnOption:Init(panel)
        buttons[#buttons+1] = widget.BtnOption
        bindings[#bindings+1] = {spec=spec, widget=widget}
    end
    -- LoadBindings supplies each selector's native key localization data.
    -- Register only for initialization, keeping the stock Controls list intact.
    local controls = window.PanelSubKeyBindings
    local stock = {}
    for i=1,#controls.KeySelectorList do stock[i] = controls.KeySelectorList[i] end
    local ok, reason = pcall(function()
        for _, row in ipairs(bindings) do
            controls.KeySelectorList[#controls.KeySelectorList+1] = row.widget
        end
        controls:LoadBindings()
    end)
    controls.KeySelectorList = stock
    if not ok then error(reason) end
    -- Use one native option to carry Apply/Undo for both selectors. The
    -- newer build skips collapsed options, so collapse the parent instead.
    local flags = make(panel.WidgetTree, "VerticalBox")
    flags:SetVisibility(1)
    box:AddChildToVerticalBox(flags)
    local keyFlag = library:Create(pc, game.OptSubtitles:GetClass(), pc)
    flags:AddChildToVerticalBox(keyFlag)
    options[#options+1] = keyFlag
    panel.BtnList, panel.OptionList = buttons, options
    for i, button in ipairs(buttons) do
        button:SetNavigationTargets(buttons[i-1], nil, buttons[i+1], nil)
    end

    view.root, view.rows, view.bindings, view.keyFlag = box, rows, bindings, keyFlag
    view.panels = {game, window.PanelSubVideo, window.PanelSubAudio, window.PanelSubControls, panel}
    -- The button and its older SizeBox can become detached independently.
    -- Reuse both when possible so a repair never consumes a second slot.
    local sample, tab = window.BtnControls, view.tab
    if not valid(tab) then
        local original = sample:GetChildAt(0)
        local tabClass = sample:GetClass()
        tab = StaticConstructObject(tabClass, window.WidgetTree, 0, 0, 0, nil, false, false, nil)
        local label = make(window.WidgetTree, "TextBlock")
        tab:SetStyle(window.NormalStyle or sample.WidgetStyle)
        label:SetFont(original.Font)
        useChineseFont(label)
        label:SetColorAndOpacity(original.ColorAndOpacity)
        label:SetText(FText("联机"))
        label:SetVisibility(3)
        tab:SetContent(label)
        label.Slot:SetHorizontalAlignment(original.Slot.HorizontalAlignment)
        label.Slot:SetVerticalAlignment(original.Slot.VerticalAlignment)
        label.Slot:SetPadding(original.Slot.Padding)
    end
    local anchor, child = top:GetChildAt(4), tab
    if anchor:GetAddress() ~= sample:GetAddress() then
        child = view.tabBox
        if not valid(child) then
            if not child then
                local padding = anchor.Slot.Padding
                view.tabWidth = (anchor.WidthOverride*4 - padding.Left - padding.Right)/5
            end
            child = make(window.WidgetTree, "SizeBox")
            child:SetWidthOverride(view.tabWidth or anchor.WidthOverride)
            child:SetVisibility(4)
        end
        if not child:HasChild(tab) then child:SetContent(tab) end
    end
    view.tab, view.tabBox = tab, child
    if top:HasChild(child) then return end
    local tabSlot = top:AddChildToHorizontalBox(child)
    tabSlot:SetSize(anchor.Slot.Size)
    tabSlot:SetPadding(anchor.Slot.Padding)
    local align = right.Slot.HorizontalAlignment
    right:RemoveFromParent()
    top:AddChildToHorizontalBox(right):SetHorizontalAlignment(align)
end

local function setValues(view, values, committed)
    loadBindings(view, values)
    if committed then
        view.savedFlag, view.keysDirty = 0, false
        view.keyFlag:SetState(0, true, true)
    end
    for _, row in ipairs(view.rows) do
        for index, value in ipairs(row.values) do
            if value == values[row.key] then
                row.widget:SetState(index-1, true, committed)
                break
            end
        end
    end
end

return function(valid, settings, profile, onSaved, report)
    local ui = {open=false}
    local view, window, popup, openOnFifth
    local nextFind = 0
    local retryAt, nextLog = 0, {}
    report = report or print

    local function diagnostic(event, detail)
        local now = os.clock()
        if now < (nextLog[event] or 0) then return end
        nextLog[event] = now + 2
        report("[NativeSettings] "..event.." "..detail)
    end

    local function same(a, b)
        return valid(a) and valid(b) and a:GetAddress() == b:GetAddress()
    end

    local function attached()
        return view and same(view.window, window)
    end

    local function controlProblem()
        if not valid(view.keyFlag) then return "key-flag" end
        for _, row in ipairs(view.rows) do
            if not valid(row.widget) then return "option" end
        end
        for _, row in ipairs(view.bindings) do
            if not valid(row.widget) then return "binding" end
        end
    end

    local function panelProblem()
        if not valid(view.panel) then return "panel" end
        local tree = view.panel.WidgetTree
        if not valid(tree) or not same(tree.RootWidget, view.root) then return "root" end
        if not same(view.panel:GetParent(), window.PanelSubGameplay:GetParent()) then return "canvas" end
        if view.root:GetChildrenCount() ~= #view.rows+#view.bindings+1 then
            return "rows"
        end
        if not valid(view.tab) or not valid(view.tab:GetParent()) or not valid(view.tabBox)
            or not same(view.tabBox:GetParent(), window.RtxtNext:GetParent():GetParent()) then
            return "tab"
        end
        local list = window.SubPanelsList
        if #list < 5 or not same(list[5].Panel, view.panel) or not same(list[5].Button, view.tab) then
            return "registration"
        end
        return controlProblem()
    end

    -- A repair can coincide with native Apply/Undo. Preserve both state
    -- columns and the last observed preview if a widget is already gone.
    local function restorePreview(new)
        for i, row in ipairs(view.rows) do
            local target = new.rows[i].widget
            if valid(row.widget) then
                target:SetState(row.widget.TmpState, true, true)
                target:SetState(row.widget.State, true, false)
            elseif row.preview ~= nil then
                target:SetState(row.preview, true, false)
            end
        end
        for i, row in ipairs(view.bindings) do
            local target = new.bindings[i]
            for _, slot in ipairs({"Prime", "Alt"}) do
                target[slot] = row[slot]
                local key = valid(row.widget) and row.widget["Binding"..slot.."Key"].KeyName:ToString() or row[slot]
                displayKey(target.widget, slot, key)
            end
        end
        if valid(view.keyFlag) then
            new.savedFlag, new.keysDirty = view.savedFlag, view.keysDirty
            new.keyFlag:SetState(view.keyFlag.TmpState, true, true)
            new.keyFlag:SetState(view.keyFlag.State, true, false)
        else
            updateBindingFlag(new, settings)
        end
        new.pending = view.pending
        if view.current == 5 then
            if not same(view.tab, new.tab) then new.tab:SetStyle(window.ActiveStyle) end
            new.panel:SetVisibility(0)
            new.panel:SetRenderOpacity(1)
            new.root:SetRenderOpacity(1)
            new.current = 5
        end
    end

    local function install(reason)
        if os.clock() < retryAt then return false end
        local previous = attached() and view
        local new = {window=window, tab=previous and previous.tab, tabBox=previous and previous.tabBox}
        local ok, err = pcall(function()
            createPanel(new, profile, valid)
            setValues(new, settings, true)
            if previous and ui.open then restorePreview(new) end
            window.SubPanelsList[5] = {Button=new.tab, Panel=new.panel, Parent=window}
        end)
        if not ok then
            if valid(new.panel) then new.panel:RemoveFromParent() end
            if valid(new.tabBox) and not same(new.tabBox, previous and previous.tabBox) then
                new.tabBox:RemoveFromParent()
            elseif valid(new.tab) and not same(new.tab, previous and previous.tab) then
                new.tab:RemoveFromParent()
            end
            retryAt = os.clock()+1
            diagnostic("build-failed", reason.." "..tostring(err))
            return false
        end
        -- Only resize the stock buttons after the fifth entry is installed.
        -- Failed construction can then be retried at the original width.
        if new.tabWidth then
            local bar = new.tabBox:GetParent()
            for i=1,4 do bar:GetChildAt(i):SetWidthOverride(new.tabWidth) end
        end
        if previous and valid(previous.panel) then previous.panel:RemoveFromParent() end
        view = new
        retryAt = previous and os.clock()+1 or 0
        diagnostic(previous and "rebuild" or "create", reason.." rows="..#view.rows.." keys="..#view.bindings)
        return true
    end

    local function blocked()
        return not window.CanvasGroups:IsVisible() or not window:GetIsEnabled()
            or window.PanelKeyBinding:GetVisibility() == 0
            -- IsMessageVisible lags one frame when the native save prompt opens.
            or (valid(popup) and popup:IsVisible())
    end

    local function brush(style)
        local normal = style and style.Normal
        return normal and normal.ResourceObject
    end

    local function activePage()
        -- The game switches the Normal brush when it selects a tab. The
        -- panel being hidden can still be visible on the very same frame.
        local active, normal = brush(window.ActiveStyle), brush(window.NormalStyle)
        if valid(active) and valid(normal) and not same(active, normal) then
            if valid(view.tab) and same(active, brush(view.tab.WidgetStyle)) then return 5, "style" end
            local list = window.SubPanelsList
            for i=1,math.min(4, #list) do
                local button = list[i].Button
                if valid(button) and same(active, brush(button.WidgetStyle)) then return i, "style" end
            end
        end
        -- Some styles have no distinct resources. Prefer an interactive
        -- page over a non-interactive outgoing fade in that case.
        local visible, fading
        for index, page in ipairs(view.panels) do
            local mode = valid(page) and page:GetVisibility()
            if mode == 0 then visible = index
            elseif mode == 3 or mode == 4 then fading = index end
        end
        return visible or fading, "visibility"
    end

    local function checkOpacity()
        local panel, root = view.panel, view.root
        local opacity = panel:GetRenderOpacity()
        if not root:IsVisible() or root:GetRenderOpacity() < 0.999 then
            diagnostic("root-opacity", "tab=5 root="..root:GetRenderOpacity().." panel="..opacity)
            if not root:IsVisible() then root:SetVisibility(4) end
            root:SetRenderOpacity(1)
        end
        if panel:IsVisible() and opacity >= 0.999 and root:IsVisible() and root:GetRenderOpacity() >= 0.999 then
            view.lastOpacity = nil
            return
        end
        -- Native fades own the outer widget. Restart the grace period on
        -- every frame of progress, including a slow first frame.
        if opacity ~= view.lastOpacity then
            view.lastOpacity, view.stalledAt = opacity, os.clock()+0.35
        elseif os.clock() >= view.stalledAt then
            diagnostic("panel-opacity", "tab=5 visibility="..panel:GetVisibility().." opacity="..opacity)
            if not panel:IsVisible() then panel:SetVisibility(0) end
            panel:SetRenderOpacity(1)
            if not panel:IsVisible() or panel:GetRenderOpacity() < 0.999
                or not root:IsVisible() or root:GetRenderOpacity() < 0.999 then
                install("stuck-opacity")
            end
        end
    end

    -- Only NextTab/PrevTab update the native active index for an added tab.
    -- From Video/Audio, advance past Controls unless a save prompt intervenes.
    local function updateTransition()
        if not window.CanvasGroups:IsVisible() then return end
        local active, source = activePage()
        if view.pending then
            if active == 4 then
                view.pending = false
                window:NextTab()
                active, source = activePage()
            elseif not (valid(popup) and popup:IsVisible()) then
                -- Cancelling the discard prompt keeps the original tab active.
                view.pending = false
            end
        end
        if not active then return end
        if active ~= view.current then
            view.current, view.lastOpacity = active, nil
            for index, page in ipairs(view.panels) do
                page.WidgetTree.RootWidget:SetRenderOpacity(index == active and 1 or 0)
            end
            if active == 5 then
                diagnostic("selected", "tab=5 source="..source.." visibility="..view.panel:GetVisibility()
                    .." opacity="..view.panel:GetRenderOpacity().." root="..view.root:GetRenderOpacity())
            end
        end
        if active == 5 and not blocked() then
            -- Both sections have a permanent first row, even while their
            -- controls are disabled. A collapsed list still has all children.
            if not view.rows[1].widget:IsVisible() and not view.bindings[1].widget:IsVisible() then
                install("hidden-rows")
            else
                checkOpacity()
            end
        end
    end

    local function selectTab()
        local active = activePage()
        if active == 5 or view.pending then return end
        diagnostic("request", "from="..tostring(active))
        if active == 4 then
            window:NextTab()
        elseif active == 1 then
            window:PrevTab()
        elseif active == 2 or active == 3 then
            view.pending = true
            window:Controls()
        end
        updateTransition()
    end

    -- When changing maps the previous world's widgets can outlive its viewport.
    local function current(kind)
        local first = FindFirstOf(kind)
        if not valid(first) then return end
        if first:IsInViewport() then return first end
        for _, other in ipairs(FindAllOf(kind) or {}) do
            if other:IsInViewport() then return other end
        end
    end

    function ui.available()
        if not valid(window) or not window:IsInViewport() then window = current("BP_PanelSettings_C") end
        if not valid(window) or not valid(window.PanelSubGameplay) then return false end
        if attached() then return true end
        if #window.SubPanelsList ~= 4 or not valid(window.BtnControls) or not valid(window.RtxtNext) then return false end
        local right = window.RtxtNext:GetParent()
        local bar = valid(right) and right:GetParent()
        if not valid(bar) or bar:GetChildIndex(right) ~= 5 then return false end
        local anchor = bar:GetChildAt(4)
        return valid(anchor) and (anchor:GetAddress() == window.BtnControls:GetAddress()
            or (anchor:IsA(StaticFindObject("/Script/UMG.SizeBox")) and anchor:HasChild(window.BtnControls)))
    end

    function ui.input(action)
        if not ui.open or not valid(window) or window:GetVisibility() ~= 0 or blocked() or panelProblem() then return end
        if action == "click" then
            if view.tab:IsHovered() then selectTab() end
        elseif activePage() == 5 and (action == "next" or action == "prev") then
            local key = action == "next" and "outline" or "animation"
            for _, row in ipairs(view.rows) do
                if row.key == key then
                    row.widget:SetStateAndPlaySound((row.widget.State+1) % #row.values)
                    break
                end
            end
        end
    end

    RegisterHook("/Script/Ghostrunner.PanelPromptsButton:OnClick", function(context)
        if not ui.open or not valid(window) or window:GetVisibility() ~= 0 then return end
        local prompt = context:get():GetFName():ToString()
        if prompt == "Prompt_2" and not blocked() and not panelProblem() and activePage() == 5 then
            setValues(view, profile.defaults, false)
            updateBindingFlag(view, settings)
            window:OnOptionChange()
        end
    end)

    -- State is the live preview. The game copies it to TmpState only on Apply
    -- or confirmation, and restores State from TmpState on cancellation.
    local function sync(selected)
        local changed, dirty = false, false
        for _, row in ipairs(view.rows) do
            local w = row.widget
            if row.values[w.TmpState+1] ~= settings[row.key] then changed = true end
            row.preview = w.State
            if row.preview ~= w.TmpState then dirty = true end
        end
        if syncBindings(view, settings, changed, selected) then
            local candidate = {}
            for _, row in ipairs(view.rows) do candidate[row.key] = row.values[row.widget.TmpState+1] end
            for _, row in ipairs(view.bindings) do
                candidate[row.spec.primary], candidate[row.spec.secondary] = row.Prime, row.Alt
            end
            local ok, reason = profile.apply(candidate)
            if not ok then
                setValues(view, settings, true)
                dirty = false
                print("[GRC Lobby] Preferences: "..tostring(reason).."\n")
            end
            onSaved(ok)
        end
        dirty = dirty or view.keysDirty
        if selected and not valid(view.panel.CurrOption) then
            view.rows[1].widget.BtnOption:Select(false)
        end
        local entered = selected and not view.selected
        if entered or (dirty ~= view.dirty and window:GetVisibility() == 0) then
            window:OnOptionChange()
        end
        view.dirty, view.selected = dirty, selected
    end

    function ui.update()
        if not valid(window) or not window:IsInViewport() then
            if window then openOnFifth = false end
            ui.open = false
            if os.clock() < nextFind then return end
            nextFind = os.clock()+1
            if not ui.available() then return end
        end
        -- Apply and a tab/Back action can both land between two UI ticks.
        -- Closing windows may still be painted but no longer accept input.
        if window:GetVisibility() ~= 0 then
            -- Back can already have detached the root while the native
            -- option controls still hold the values just committed by Apply.
            if ui.open and attached() and not controlProblem() then sync(false) end
            ui.open, openOnFifth, retryAt = false, false, 0
            return
        end
        if not ui.open and not ui.available() then return end
        local hasView = attached()
        local reason
        if hasView then reason = panelProblem() else reason = "open" end
        if reason then
            if hasView then
                -- A reopened window may still have transparent stock pages.
                -- Release the selected page even while a repair is backing off.
                view.current = activePage() or view.current
                if view.current and view.current ~= 5 then
                    local page = view.panels[view.current]
                    local tree = valid(page) and page.WidgetTree
                    if valid(tree) and valid(tree.RootWidget) then tree.RootWidget:SetRenderOpacity(1) end
                end
                if ui.open and blocked() then return end
            end
            if not install(reason) then return end
        elseif not ui.open then
            setValues(view, settings, true)
        end
        if not ui.open then
            popup = current("BP_PanelMessage_C")
            view.dirty, view.selected, view.current, view.pending = false, false, nil, false
            ui.open = true
        end
        updateTransition()
        if openOnFifth and view.current and not blocked() then
            selectTab()
            openOnFifth = view.current ~= 5 and not view.pending and not blocked()
        end
        sync(view.current == 5)
    end

    function ui.show(owner)
        owner:Settings()
        openOnFifth = true
        -- Some openings become visible on the next UI tick. A hidden window
        -- here is still opening, not a Back action that cancels the request.
        if not valid(window) or window:GetVisibility() == 0 then ui.update() end
    end

    function ui.reset()
        ui.open, openOnFifth, window, popup, nextFind, retryAt = false, false, nil, nil, 0, 0
    end

    return ui
end
