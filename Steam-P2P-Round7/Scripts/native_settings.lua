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

local function syncBindings(view, settings, applied)
    local flag = view.keyFlag
    applied = applied or flag.TmpState ~= view.savedFlag
    if not applied and view.keysDirty and flag.State == flag.TmpState then
        -- Native Undo restored the option. Discard the key previews too.
        loadBindings(view, settings)
        view.keysDirty = false
    end
    if not applied and view.panel:GetVisibility() ~= 0 then return false end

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
local function createPanel(window, profile, valid)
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

    local sample = window.BtnControls
    local original = sample:GetChildAt(0)
    local tabClass = sample:GetClass()
    local tab = StaticConstructObject(tabClass, window.WidgetTree, 0, 0, 0, nil, false, false, nil)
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
    local anchor, child = top:GetChildAt(4), tab
    if anchor:GetAddress() ~= sample:GetAddress() then
        -- The older tab bar uses fixed SizeBoxes. Fit five in the original span.
        local padding = anchor.Slot.Padding
        local width = (anchor.WidthOverride*4 - padding.Left - padding.Right)/5
        for i=1,4 do top:GetChildAt(i):SetWidthOverride(width) end
        child = make(window.WidgetTree, "SizeBox")
        child:SetWidthOverride(width)
        child:SetVisibility(4)
        child:SetContent(tab)
    end
    local tabSlot = top:AddChildToHorizontalBox(child)
    tabSlot:SetSize(anchor.Slot.Size)
    tabSlot:SetPadding(anchor.Slot.Padding)
    local align = right.Slot.HorizontalAlignment
    right:RemoveFromParent()
    top:AddChildToHorizontalBox(right):SetHorizontalAlignment(align)
    window.SubPanelsList[5] = {Button=tab, Panel=panel, Parent=window}
    local panels = {game, window.PanelSubVideo, window.PanelSubAudio, window.PanelSubControls, panel}
    return {window=window, panel=panel, tab=tab, rows=rows, panels=panels,
        bindings=bindings, keyFlag=keyFlag}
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

return function(valid, settings, profile, onSaved)
    local ui = {open=false}
    local view, window, popup
    local nextFind = 0
    local failedWindow

    local function blocked()
        return not window.CanvasGroups:IsVisible() or not window:GetIsEnabled()
            or window.PanelKeyBinding:GetVisibility() == 0
            -- IsMessageVisible lags one frame when the native save prompt opens.
            or (valid(popup) and popup:IsVisible())
    end

    -- Only NextTab/PrevTab update the native active index for an added tab.
    -- From Video/Audio, advance past Controls in the same game-thread tick.
    -- The native save prompt can defer that step, so suppress its content
    -- until the game accepts or discards the pending changes.
    local function updateTransition()
        if window:GetVisibility() ~= 0 then
            view.pending = false
            return
        end
        if not window.CanvasGroups:IsVisible() then return end
        if view.pending then
            if window.PanelSubControls:GetVisibility() == 0 then
                view.pending = false
                window:NextTab()
            elseif not (valid(popup) and popup:IsVisible()) then
                -- Cancelling the discard prompt keeps the original tab active.
                view.pending = false
            end
        end
        -- Native transitions animate the outer panel, including restoring its
        -- opacity after HideInstant. Only expose the selected content during
        -- this animation, leaving the tab bar and native fades untouched.
        for _, selected in ipairs(view.panels) do
            if selected:GetVisibility() == 0 then
                if view.current == selected then return end
                view.current = selected
                for _, page in ipairs(view.panels) do
                    page.WidgetTree.RootWidget:SetRenderOpacity(page == selected and 1 or 0)
                end
                return
            end
        end
    end

    local function selectTab()
        if view.panel:GetVisibility() == 0 or view.pending then return end
        if window.PanelSubControls:GetVisibility() == 0 then
            window:NextTab()
        elseif window.PanelSubGameplay:GetVisibility() == 0 then
            window:PrevTab()
        elseif window.PanelSubVideo:GetVisibility() == 0 or window.PanelSubAudio:GetVisibility() == 0 then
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

    local function attached()
        return view and valid(view.panel) and valid(view.window) and view.window:GetAddress() == window:GetAddress()
    end

    function ui.available()
        if not valid(window) or not window:IsInViewport() then window = current("BP_PanelSettings_C") end
        if not valid(window) or not valid(window.PanelSubGameplay) then return false end
        if valid(failedWindow) and failedWindow:GetAddress() == window:GetAddress() then return false end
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
        if not ui.open or not valid(window) or window:GetVisibility() ~= 0 or blocked() then return end
        if action == "click" then
            if view.tab:IsHovered() then selectTab() end
        elseif view.panel:GetVisibility() == 0 and (action == "next" or action == "prev") then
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
        if prompt == "Prompt_2" and view.panel:GetVisibility() == 0 and not blocked() then
            setValues(view, profile.defaults, false)
            updateBindingFlag(view, settings)
            window:OnOptionChange()
        end
    end)

    -- State is the live preview. The game copies it to TmpState only on Apply
    -- or confirmation, and restores State from TmpState on cancellation.
    local function sync()
        local changed, dirty = false, false
        for _, row in ipairs(view.rows) do
            local w = row.widget
            if row.values[w.TmpState+1] ~= settings[row.key] then changed = true end
            if w.State ~= w.TmpState then dirty = true end
        end
        if syncBindings(view, settings, changed) then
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
        local selected = view.panel:GetVisibility() == 0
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
            ui.open = false
            if os.clock() < nextFind then return end
            nextFind = os.clock()+1
            if not ui.available() then return end
        end
        -- Apply and a tab/Back action can both land between two UI ticks.
        if ui.open then
            updateTransition()
            sync()
        end
        -- The window is still rendered during the closing animation, but no longer accepts input.
        if window:GetVisibility() ~= 0 then
            ui.open = false
            return
        end
        if not ui.open then
            if not ui.available() then return end
            if not attached() then
                local ok, result = pcall(createPanel, window, profile, valid)
                if not ok then
                    failedWindow = window
                    print("[GRC Lobby] Native settings: "..tostring(result).."\n")
                    return
                end
                view = result
            end
            popup = current("BP_PanelMessage_C")
            setValues(view, settings, true)
            view.dirty, view.selected, view.current, ui.open = false, false, nil, true
            updateTransition()
        end
    end

    function ui.show(owner)
        owner:Settings()
        ui.update()
        if ui.open then
            selectTab()
            sync()
        end
    end

    function ui.reset()
        ui.open, window, popup, nextFind = false, nil, nil, 0
    end

    return ui
end
