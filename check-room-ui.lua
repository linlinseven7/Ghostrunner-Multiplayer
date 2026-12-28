-- Ghostrunner Multiplayer
-- Run the lobby script with an in-memory Steam log, UE widget stubs and
-- normal key callbacks. No game, pipe, Steam session or output files.
local now, records, offset = 0, "", 0
local events, commands, notices, badges = {}, {}, {}, {}
local keys, refresh, tick, link, clickEntry = {}
local hover, reply, focus, preLoad, postLoad
local function noop() end
local function text(value) return {ToString=function() return value end} end
local methods = {}
local meta = {__index=function(_, key)
    return methods[key] or (type(key)=="string" and key:match("^Set") and noop)
end}
local function widget(fields)
    fields = fields or {}
    fields.Font, fields.WidgetStyle = {}, {Font={}}
    return setmetatable(fields, meta)
end
local game, pc = widget({mode=0}), widget()
local summary, popup = widget({visibility=1}), widget({visibility=1})
local menu = widget({State=0,CanvasMainMenu=widget(),VBoxButtonsGR=widget(),BtnLevelSelect=widget(),BtnKillRun=widget()})
local pause = widget({visibility=1,BtnResume=widget()})
local save, levels = widget(), widget({ScrlBoxLevelSelect=widget()})
local accepted, locked, wrongPreview, hidden = {}, false, false, false
local routeSprites = {0,3,2,1,4}
function methods:IsValid() return true end
function methods:GetAddress() return self end
function methods:GetOuter() return game end
function methods:GetOwningPlayer() return pc end
function methods:GetWorld() return self end
function methods:WasInputKeyJustPressed(key) return self.pressed==key.KeyName:ToString() end
function methods:GetPlayerController(_, index) assert(index==0) return pc end
function methods:IsInViewport() return self.off ~= true end
function methods:RemoveFromParent() self.off=true end
function methods:IsVisible() return self.visibility ~= 1 end
function methods:GetVisibility() return self.visibility or 0 end
function methods:SetVisibility(value) self.visibility=value end
function methods:GetIsEnabled() return self.enabled ~= false end
function methods:SetIsEnabled(value) self.enabled=value end
function methods:IsActive() return self.active ~= false end
function methods:IsHovered() return self==hover end
function methods:Create() return widget({WidgetTree=widget()}) end
local viewport={X=800,Y=600}
function methods:GetViewportSize() return viewport end
function methods:SetRenderTranslation(value) self.translation=value end
function methods:SetPosition(value) self.position=value end
function methods:SetSize(value) self.size=value end
function methods:GetViewportScale() return viewport.dpi or 1 end
function methods:AddChildToCanvas(item)
    self.children=self.children or {}
    self.children[#self.children+1]=item
    item.parent=self
    item.Slot=widget()
    return item.Slot
end
function methods:ImportFileAsTexture2D(_, path)
    badges[path]=true
    return widget()
end
function methods:SetContent(item)
    self.content, item.parent = item, self
end
function methods:SetText(value)
    self.value=value
    if self.parent and self.parent.content==self then notices[#notices+1]=value end
end
function methods:ForceLayoutPrepass()
    local label=self.content or self
    self.desired={X=utf8.len(label.value)*label.Font.Size+(self.content and 12 or 0),Y=label.Font.Size+4}
end
function methods:GetDesiredSize() return assert(self.desired) end
function methods:GetText() return text(self.value or "") end
function methods:GetFName() return text(self.name) end
methods.AddToViewport, methods.Select, methods.ClearChildren, methods.ScrollToEnd = noop, noop, noop, noop
function methods:AddChild() return widget() end
function methods:RemoveChildAt(index) return index==0 end
methods.AddChildToHorizontalBox = methods.AddChild
function methods:RegisterEvents(enabled) self.events=enabled end
function methods:IsGamePaused() return game.paused end
function methods:IsMessageVisible() return self:IsVisible() end
function methods:SetKeyboardFocus() focus=self end
function methods:HasKeyboardFocus() return focus==self end
function methods:HasFocusedDescendants() return false end
function methods:SetInputMode_GameOnly() focus=nil end
function methods:SetInputMode_UIOnlyEx(_,input) focus=input end
-- A nil focus target keeps the previous Slate focus until the viewport takes it.
function methods:SetInputMode_GameAndUIEx(_,input) focus=input or focus end
function methods:SetFocusToGameViewport() focus=nil end
function save:IsModeCompleted(mode) return mode==0 and self.completed end
function game:SetModeType(mode, store) assert(not store) self.mode=mode end
function game:GetModeType() return self.mode end
function save:GetSave() return self end
function save:HaveLevel(id,mode) return not locked and mode==game.mode end
function save:HavePartLevel() return false end
function game:GetLevelId(row) assert(type(row)=="string") return self.rowId or 3 end
function game:TryLoadLevel(row) self.target=row:ToString() end
function menu:LevelSelect() self.visibility=1 end
function menu:KillRun() game.mode=2 self.visibility=1 end
function levels.ScrlBoxLevelSelect:GetChildrenCount() return game.mode==2 and 5 or 17 end
function levels.ScrlBoxLevelSelect:GetChildAt(index)
    local row = widget({CanPlay=not locked, RawLevel=text("killrun_"..index)})
    local button = widget({active=not locked, index=index})
    function button:Select()
        levels.CurrButton=self
        local name
        if game.mode==2 then name="DLC02_"..routeSprites[index+1]
        else name=(index<15 and "01_" or "02_")..index end
        local sprite=widget({name=wrongPreview and "other" or "LevelThumbnails_"..name.."_Sprite"})
        local image=widget({Brush={ResourceObject=sprite}})
        row.ImgPreview, levels.ImgLvlPreview = image, image
        levels.CurrentLevel, levels.CanPlay = row.RawLevel, row.CanPlay
    end
    row.BtnCurr, row.BtnLevel = button, button
    self[index]=self[index] or row
    return self[index]
end
function levels:Accept()
    assert(self.CurrButton:IsActive())
    accepted[#accepted+1] = game.mode.."/"..(self.CurrButton.index+1)
end

local savedPreferences = {}
local routes = {reads=0, packet=""}
local function file(path, mode)
    if path:find("preferences.ini",1,true) then
        if mode == "w" then
            savedPreferences[path] = ""
            return {write=function(_,...) savedPreferences[path]=savedPreferences[path]..table.concat({...}) return true end,
                close=function()return true end}
        end
        if not savedPreferences[path] then return nil,"missing",2 end
        return {lines=function()return savedPreferences[path]:gmatch("[^\n]+")end,close=noop}
    end
    if path:find("/Ui/",1,true) then return nil end
    local f = {setvbuf=function()return true end, close=noop}
    function f:seek(_, value) offset=value end
    function f:read(size)
        if path:sub(-3)=="-rx" then
            assert(#routes.packet>=size)
            local data=routes.packet:sub(1,size)
            routes.packet=routes.packet:sub(size+1)
            return data
        end
        local result=records:sub(offset+1)
        offset=#records
        return result
    end
    function f:write(value)
        assert(path:sub(-3)=="-tx",path)
        commands[#commands+1]=value
        return true
    end
    return f
end
local pendingFrame, failReset, loadFlushed = false, false, false
local function loadlib(_,name)
    if name=="SteamCheckTick" then
        return function() assert(not pendingFrame) end
    end
    if name=="SteamFlush" then
        return function()
            if link.loading and not pendingFrame then loadFlushed=true return end
            assert(pendingFrame)
            pendingFrame=false
        end
    end
    if name=="SteamChatImeBusy" then return function() return link.imeBlocked end end
    if name=="SteamChatKeyDown" then return function() return link.chatKeyHeld end end
    if name=="SteamChatForeground" then return function() return not link.background end end
    if name=="SteamChanges" then return function() return offset<#records end end
    if name=="SteamNetStats" then return function()
        if not routes.netStats then return false end
        assert(routes.packet=="")
        routes.packet=string.pack("<s4",routes.netStats)
        return true
    end end
    if name=="SteamRoutes" then return function()
        routes.reads=routes.reads+1
        assert(routes.packet=="")
        if not routes.line then return false end
        routes.packet=string.pack("<s4",routes.line.."\n")
        return true
    end end
    if name=="SteamCommand" then return function()
        if routes.rejectMatch and commands[#commands]=="matched" then return false end
        if failReset and commands[#commands]:match("^world|T1 3 killreset ") then return false end
        if routes.reject and commands[#commands]:match("^route|") then return false end
        if reply then records,reply=records..reply,nil end
        return true
    end end
    return noop
end
local env = setmetatable({
    os={clock=function() return now end,
        remove=function(path) savedPreferences[path]=nil return true end,
        rename=function(path,target) savedPreferences[target],savedPreferences[path]=assert(savedPreferences[path]),nil return true end},
    io={open=file}, package={loadlib=loadlib},
    Key=setmetatable({}, {__index=function(_,name)return name end}),
    EngineTickAvailable=true, FText=function(value)return value end, FName=text,
    StaticFindObject=function()return widget({BakedSourceDimension={X=718,Y=308}}) end,
    StaticConstructObject=function()return widget() end,
    FindFirstOf=function(kind)
        if kind=="PanelPauseMenu" then return pause end
        if kind=="GameManager" or kind=="LevelSequenceManager" then return game end
        if kind=="SaveGameManager" then return save end
        if kind=="PlayerControllerOML" then return pc end
        if kind=="PanelSummary" then return summary end
        if kind=="BP_PanelMessage_C" then return popup end
        if not hidden and (kind=="PanelLevelSelect" or kind=="PanelKillRunLevelSelect") then return levels end
    end,
    RegisterHook=function(_,fn)clickEntry=fn end,
    RegisterLoadMapPreHook=function(fn)preLoad=fn end,
    RegisterLoadMapPostHook=function(fn)postLoad=fn end,
    RegisterKeyBind=function(key,fn)keys[key]=fn end,
    LoopInGameThreadWithDelay=function(_,fn)refresh=fn end,
    LoopInGameThreadAfterFrames=function(_,fn)tick=fn end,
    ExecuteInGameThread=function(fn)fn() end,
    print=function(message)error(message,0) end,
}, {__index=_G})
function env.dofile(path)
    local file=assert(path:match("^test/Scripts/([%w_]+%.lua)$"))
    return assert(loadfile(scriptRoot..file,"t",env))()
end
function env.loadfile(path)
    assert(path=="test/Scripts/main.lua")
    return function(_,_,_,_,transport)
        link=transport
        link.gameplayLog=noop
        function link.roomEvent() return table.remove(events,1) end
        assert(link.driveFrame)
        return function() assert(not pendingFrame) pendingFrame=true end
    end
end
local textureRoot = "C:/测试 用户/联机/"
assert(loadfile(scriptRoot.."lobby.lua","t",env))("test","test/",textureRoot)

-- Inspect the active panel for hit testing without a production test interface.
local function upvalue(fn, key, replacement)
    for i=1,100 do
        local name, value=debug.getupvalue(fn,i)
        if name==key then
            if replacement then debug.setupvalue(fn,i,replacement) end
            return value
        end
    end
    error("missing upvalue "..key)
end
local update=upvalue(refresh,"refreshLobby")
do
    local fit=upvalue(upvalue(update,"syncEntry"),"fitEntryRow")
    local row=widget({desired={X=1050}})
    local sub=widget({desired={X=210},Slot=widget(),RenderTransformPivot={X=0.5}})
    sub.scale,sub.translation=1,{X=0}
    function sub.Slot:GetPosition() return {X=-210,Y=-185} end
    function sub.Slot:GetAlignment() return {X=1,Y=1} end
    function sub:SetRenderScale(value) self.scale=value.X end
    local menuData=widget({VerBoxSubButtons=sub,BtnPlay=widget()})
    function menuData.BtnPlay:GetParent() return widget({desired={X=210}}) end
    upvalue(fit,"menu",menuData)
    upvalue(fit,"entry",{row=row})
    local function check(width,dpi)
        viewport.X,viewport.dpi=width,dpi
        fit()
        local center=-210-105+sub.translation.X
        assert(math.abs(center+420*sub.scale)<0.001,"Play submenu missed its button")
    end
    check(1152,0.5994)
    check(640,0.667)
    check(2560,1.067)
    assert(sub.scale==1)
    -- The newer blueprint reads cached geometry, one layout after a resize.
    menuData.VerBoxSubButtons=nil
    menuData.BtnGhostrunner,menuData.VBoxButtonsGR,menuData.State=widget(),sub,1
    local calls=0
    function menuData:RefreshSubMenuPosition(button,column)
        assert(button==self.BtnGhostrunner and column==sub)
        calls=calls+1
    end
    viewport.X,viewport.dpi=800,1
    fit()
    assert(calls==0 and sub.scale<1)
    fit()
    fit()
    assert(calls==1 and math.abs(sub.translation.X+(1-sub.scale)*105)<0.001)
    viewport.X,viewport.dpi=800,nil
    print("Start menu PASS: Play column aligned, native reflow after resize")
end
local entry=widget()
upvalue(update,"menu",menu)
upvalue(update,"entry",{button=entry})
upvalue(update,"syncEntry",noop)
local state=upvalue(update,"state")
local function panel() return upvalue(update,"panel") end
local function releaseChatKey()
    link.chatKeyHeld=false
    tick()
    tick()
end
local function hasText(parent, value)
    for _,item in ipairs(parent.children) do
        if item.value==value then return true end
    end
    return false
end
local function labelSlot(value,x,y)
    for _,item in ipairs(panel().canvas.children) do
        local pos=item.Slot.position
        if item.value==value and item:IsVisible() and (not x or pos.X==x) and (not y or pos.Y==y) then
            return item.Slot
        end
    end
    error("missing visible label "..value)
end
local function checkRouteRow(title,value,ratio)
    local header=labelSlot("成功率")
    local top=labelSlot(title).position.Y-14
    local caption=labelSlot(value,header.position.X,top+(ratio and 16 or 28))
    assert(caption.size.X==header.size.X and top+82<468)
    if not ratio then return end
    for _,item in ipairs(panel().canvas.children) do
        local slot=item.Slot
        if item:IsVisible() and slot.position.X==caption.position.X and slot.position.Y==top+52
            and math.abs(slot.size.X/header.size.X-ratio)<0.001 then
            assert(caption.position.Y+caption.size.Y<slot.position.Y)
            return
        end
    end
    error("missing progress bar for "..title)
end
local function checkMemberRow(name,seat,version,ping)
    local y=labelSlot(name).position.Y
    local build=labelSlot(version,labelSlot("游戏版本").position.X,y)
    local latency=labelSlot(ping,labelSlot("延迟").position.X,y)
    local level=labelSlot("当前关卡")
    assert(level.position.X+level.size.X<build.position.X and build.position.X+build.size.X<latency.position.X)
    local follow=panel().actions["follow_"..seat]
    if follow then
        local button=follow.button.Slot
        assert(button.position.X-latency.position.X-latency.size.X>=12)
        assert(button.position.Y<=y and y+latency.size.Y<=button.position.Y+button.size.Y)
    end
end
local function open()
    menu.visibility=0
    clickEntry({get=function()return entry end})
    refresh()
    assert(state.visible and panel())
end
local function click(action)
    hover=assert(panel().actions[action],action).button
    keys.LEFT_MOUSE_BUTTON()
    hover=nil
end
-- Resolve the center of the scaled hit box. A hidden or overlapping action must not accept this click.
local function clickHit(name)
    local view=panel()
    local button=assert(view.actions[name]).button
    local pane=button.parent
    local slot=button.Slot
    local x,y=slot.position.X+slot.size.X/2,slot.position.Y+slot.size.Y/2
    local w,h=viewport.X/(viewport.dpi or 1),viewport.Y/(viewport.dpi or 1)
    local offset,size=pane.Slot.position,pane.Slot.size
    local cx=pane==view.corner and w-size.X/2 or w/2
    local cy=pane==view.corner and h-size.Y/2 or h/2
    local sx=cx+offset.X+(x-size.X/2)*view.scale
    local sy=cy+offset.Y+(y-size.Y/2)*view.scale
    assert(sx>0 and sx<w and sy>0 and sy<h and slot.size.Y*view.scale>=24)
    for _,action in pairs(view.actions) do
        local hit=action.button
        local p,s=hit.Slot.position,hit.Slot.size
        if hit.parent==pane and hit:IsVisible() and x>=p.X and x<p.X+s.X and y>=p.Y and y<p.Y+s.Y then
            assert(not hover and hit:GetIsEnabled())
            hover=hit
        end
    end
    assert(hover==button)
    keys.LEFT_MOUSE_BUTTON()
    hover=nil
end
local function feed(log, incoming)
    records=records..log
    events=incoming and {table.unpack(incoming)} or {}
    tick()
    refresh()
end
local function room(count,rules,limit)
    return "room=GR-100000|房主|"..count.."|合作|any|0|0|6|public|1|1|"..(rules or "1|1").."|0"..(limit and "|"..limit or "").."\n"
end
local function info(seat, id, location, build)
    return "info|"..seat.."|7656119800000000"..id.."|"..(build or "9002517").."|"..location.."|队友"..id
end
local function list(locked, count, limit)
    local flag=locked and "1" or "0"
    return "list_begin=1\ncandidate=109775241234567890|GR-ABCDEF|甲|"..count.."|新房|classic|4|"..flag
        .."|34|public|1|1|0|1|0"..(limit and "|"..limit or "").."\nlist_end=1\nbrowse_status=select_room\n"
end
-- The launcher uses a different UTF-8 path for UE's FString conversion.
do
    local original, create, report = methods.ImportFileAsTexture2D, methods.Create, link.gameplayLog
    local errors, imports = {}, {}
    local box = widget()
    upvalue(update,"entry").box = box
    link.gameplayLog = function(s) errors[#errors+1] = s end
    function methods:ImportFileAsTexture2D(_, path)
        imports[#imports+1] = path
        error("bad conversion",0)
    end
    feed("role=lobby\ncapacity=4\nmotion=0\nstatus=select_room\n"..list(false,1))
    local function back()
        keys.ESCAPE()
        for i=1,8 do now=now+0.16 tick() refresh() end
        assert(not state.visible and menu.CanvasMainMenu:IsVisible() and not box.off)
    end
    for i=1,2 do
        open()
        assert(panel().page=="list" and not box.off)
        assert(imports[i]==textureRoot.."Ui/preview-banner.png")
        back()
    end
    assert(#errors==1 and errors[1]:find("Ui/preview-banner.png: bad conversion",1,true))
    methods.ImportFileAsTexture2D = noop
    open()
    back()
    methods.ImportFileAsTexture2D = original
    methods.Create = noop
    clickEntry({get=function()return entry end})
    refresh()
    assert(not state.visible and not box.off and errors[#errors]:find("Lobby widget unavailable",1,true))
    methods.Create = create
    open()
    assert(badges[textureRoot.."Ui/preview-banner.png"])
    back()
    link.gameplayLog = report
    print("Lobby texture PASS: UTF-8, repeated conversion error, nil, persistent log and reopen")
end
local roster={info("host",1,"menu|0"), info("join",2,"classic|4"), info("3",3,"expert|17"), info("4",4,"killrun|2")}
feed("role=lobby\ncapacity=4\nmotion=0\nseat=host\n"..room(4).."status=playing\nresult=CONNECTED\n",roster)
open()
assert(panel().page=="room" and not panel().actions.invite.button:GetIsEnabled())
do
    assert(routes.reads==0)
    routes.line="auto|0|host|2,direct,23,2,10,10,ok;3,sdr,84,8,7,10,ok;4,steam,-1,-1,0,0,testing"
    click("routes")
    local view=panel()
    assert(view.page=="routes" and view.scale<1 and hasText(view.canvas,"队友线路"))
    assert(hasText(view.canvas,"Steam 直连") and hasText(view.canvas,"Steam 中继 (SDR)"))
    assert(hasText(view.canvas,"70%  7/10") and hasText(view.canvas,"测试中"))
    checkRouteRow("2 号队友","100%  10/10",1)
    checkRouteRow("3 号队友","70%  7/10",0.7)
    checkRouteRow("4 号队友","—")
    assert(not view.actions.route_auto and not view.actions.route_2)
    local count=#commands
    keys.F8()
    keys.TWO()
    assert(#commands==count)
    keys.F7()
    assert(commands[#commands]=="route|test")
    keys.ESCAPE()
    local reads=routes.reads
    refresh()
    assert(panel().page=="room" and routes.reads==reads and routes.packet=="")
end
do
    local original=viewport
    for _,size in ipairs({original,{X=1280,Y=720},{X=2560,Y=1152,dpi=16/15}}) do
        keys.F6()
        viewport=size
        now=now+1
        routes.netStats="2 96 0 0\n"
        feed(room(2,nil,2).."steam_rtt_ms=105\n",{"clear|3","clear|4",
            info("host",1,"menu|0","6504569"),info("join",2,"menu|0","6504569")})
        open()
        assert(panel().seatCount==2 and panel().scale*panel().width<size.X/(size.dpi or 1))
        checkMemberRow("队友1","host","旧版","—")
        checkMemberRow("队友2","join","旧版","96 ms")
        assert(hasText(panel().canvas,"已连接  ·  96 ms") and not hasText(panel().canvas,"已连接  ·  105 ms"))
        feed(room(2,nil,4))
        assert(panel().seatCount==4 and not panel().actions.follow_3.button:IsVisible())
        checkMemberRow("队友2","join","旧版","96 ms")
        assert(hasText(panel().canvas,"已连接  ·  96 ms"))
        routes.netStats="2 103 0 0\n"
        now=now+0.5
        refresh()
        checkMemberRow("队友2","join","旧版","103 ms")
        assert(hasText(panel().canvas,"已连接  ·  103 ms"))
        routes.netStats="2 103 0 0\n3 42 0 0\n4 1012 0 0\n"
        now=now+0.5
        feed(room(3,nil,3),{roster[3]})
        assert(panel().seatCount==3 and hasText(panel().canvas,"已连接"))
        checkMemberRow("队友3","3","默认版 · 不同","42 ms")
        now=now+0.5
        feed(room(4),roster)
        checkMemberRow("队友2","join","默认版","103 ms")
        checkMemberRow("队友4","4","默认版","1012 ms")
        feed("",{"clear|join",info("join",5,"classic|4")})
        checkMemberRow("队友5","join","默认版","—")
        routes.netStats=nil
        now=now+0.5
        refresh()
        checkMemberRow("队友4","4","默认版","—")
        feed("",{roster[2]})
        routes.line="auto|0|host|2,sdr,101,3,11,16,ok;3,sdr,43,4,7,10,ok;4,steam,12,1,1,4,ok"
        clickHit("routes")
        checkRouteRow("2 号队友","69%  11/16",11/16)
        checkRouteRow("3 号队友","70%  7/10",0.7)
        checkRouteRow("4 号队友","25%  1/4",0.25)
        keys.F9()
    end
    keys.F6()
    viewport=original
    feed("session_ended=voluntary\nstatus=select_room\n")
    feed("seat=host\n"..room(4).."status=playing\nresult=CONNECTED\n",roster)
    open()
end
print("Room layout PASS: 800x600, 1280x720, 2560x1152, 2/3/4 seats, builds, live RTT, caption and bar alignment")
for _,role in ipairs({"host","join","3","4"}) do assert(badges[textureRoot.."Hud/"..role.."/teammate-icon.png"]) end
local session=link.session
local progress=assert(link.hostKills)
local pickups=assert(session.pickupHistory)
pickups.classic_01_04_vr1=31
local pressed
function link.interaction(seat,payload) pressed=seat.."|"..payload end
feed("",{"world|join|T1 1 v2 v1 classic_01_04 1 1 1.1"})
assert(pressed=="join|T1 1 v2 v1 classic_01_04 1 1 1.1")
-- Only the host can end the round. A loading or unreported seat keeps it alive.
feed("",{info("join",2,"menu|0"),info("3",3,"menu|0"),info("4",4,"loading|0")})
assert(not session.killRound and link.hostKills==progress and session.pickupHistory==pickups)
feed("",{"clear|4"})
assert(not session.killRound and link.hostKills==progress and session.pickupHistory==pickups)
failReset=true
feed("",{info("4",4,"menu|0")})
assert(session.killRound==1 and link.hostKills~=progress and not next(link.hostKills))
assert(session.pickupHistory~=pickups and not next(session.pickupHistory))
failReset=false
now=now+1
tick()
assert(commands[#commands]=="world|T1 3 killreset 1")
local sent=#commands
feed("",{info("4",4,"menu|0"),"world|join|T1 1 killreset 2"})
assert(#commands==sent and session.killRound==1)
feed("",{info("join",2,"classic|4"),info("3",3,"expert|17")})
feed(room(3),{"clear|4"})
assert(link.session==session and panel().actions.invite.button:GetIsEnabled())
assert(link.command(string.rep("x",1024)) and not link.command(string.rep("x",1025)) and not link.command("bad\n"))
click("invite")
assert(commands[#commands]=="invite")
keys.F7()
assert(panel().page=="list" and commands[#commands]=="refresh" and not panel().actions.create)
feed("browse_status=searching\n"..list(false,2):gsub("|甲|","|RunnerAlpha|"))
assert(panel().rows[1].cells[2].value=="RunnerAlpha")
do
    -- A refresh can replace the displayed room before Slate's deferred click.
    local listView=panel()
    local room=state.matches[state.index]
    local original=room.id
    listView.native=true
    local originalQueue=env.ExecuteInGameThread
    for _,join in ipairs({keys.F8, function()
        clickEntry({get=function() return listView.actions.join.button end})
    end}) do
        local queued
        env.ExecuteInGameThread=function(fn) queued=fn end
        join()
        env.ExecuteInGameThread=originalQueue
        room.id=original.."-other"
        assert(queued)()
        room.id=original
        assert(state.view=="list" and commands[#commands]=="refresh")
    end
    listView.native=false
end
keys.F8()
assert(panel().page=="switch" and commands[#commands]=="refresh")
do
    local prompt=panel()
    prompt.shown=false
    keys.RETURN()
    assert(state.view=="switch" and commands[#commands]=="refresh")
    prompt.shown=true
    prompt.fadeIn=widget()
    prompt.widget.IsAnimationPlaying=function(_,anim) return anim==prompt.fadeIn end
    keys.RETURN()
    click("confirm")
    assert(state.view=="switch" and commands[#commands]=="refresh")
    prompt.fadeIn=nil
end
feed(room(4),{info("4",4,"killrun|2")})
assert(panel().page=="switch" and link.session==session)
keys.ESCAPE()
keys.ESCAPE()
assert(panel().page=="room" and commands[#commands]=="refresh")
click("browse")
feed("browse_status=search_failed\n")
assert(panel().actions.refresh.button:GetIsEnabled())
keys.F7()
feed("list_begin=0\nlist_end=0\nbrowse_status=no_rooms\n")
now=now+8
local before=#commands
refresh()
assert(#commands==before+1 and commands[#commands]=="refresh")
feed(list(false,2))
click("code")
panel().fields.code:SetText("abcdef")
feed(room(4))
assert(panel().fields.code.value=="abcdef")
click("search")
assert(commands[#commands]=="find GR-ABCDEF")
feed(list(true,2))
keys.F8()
assert(panel().page=="switch" and panel().fields.password)
click("confirm")
assert(state.error and commands[#commands]=="find GR-ABCDEF")
panel().fields.password:SetText("口令")
feed(list(true,2,2))
click("confirm")
assert(panel().page=="list" and state.error and commands[#commands]=="find GR-ABCDEF")
feed(list(false,1))
keys.F8()
feed(list(true,1))
click("confirm")
assert(panel().page=="list" and state.error and link.session==session)
local raceList=list(false,1):gsub("|classic|4|","|killrun|5|")
for _,tag in ipairs({"countdown","timeball"}) do
    feed(raceList)
    keys.F8()
    assert(panel().page=="switch")
    feed((raceList:gsub("|public|","|public|"..tag.."|")))
    local sentBefore=#commands
    keys.RETURN()
    assert(panel().page=="list" and state.error:find("列表已变化") and #commands==sentBefore)
end
keys.ESCAPE()
assert(panel().page=="room")

assert(panel().actions.follow_join.title.value=="跟随 [2]")
keys.TWO()
assert(panel().page=="follow" and panel().actions.confirm.title.value=="确认跟随")
keys.ESCAPE()
assert(panel().page=="room" and #accepted==0)
feed("",{info("join",2,"classic|4","6504569")})
keys.TWO()
assert(panel().page=="follow")
keys.ESCAPE()
feed("",{info("join",2,"classic|4","1234567")})
keys.TWO()
assert(panel().page=="room" and state.error:find("Build",1,true))
feed("",{info("join",2,"classic|4")})
session.level=5
keys.TWO()
assert(panel().page=="room" and state.error)
session.level=0
keys.TWO()
feed("",{info("join",5,"classic|4")})
keys.RETURN()
assert(state.error and #accepted==0)
keys.ESCAPE()
keys.THREE()
keys.RETURN()
assert(state.error:find("专家",1,true) and #accepted==0)
keys.ESCAPE()
save.completed=true
local function follow(key)
    keys[key]()
    assert(panel().page=="follow")
    keys.RETURN()
    assert(not state.visible)
    refresh()
    refresh()
end
feed("",{info("join",5,"classic|3")})
link.seats.join.segmentPending=true
feed(room(4))
assert(hasText(panel().canvas,"识别中…"))
keys.TWO()
assert(panel().page=="room" and not game.target and not accepted[1])
link.seats.join.segmentPending=nil
link.seats.join.segment="01_01_vr1"
feed(room(4))
assert(hasText(panel().canvas,"经典攀登虚拟空间1"))
keys.TWO()
assert(panel().page=="follow" and hasText(panel().canvas,"经典攀登虚拟空间1"))
link.seats.join.segment="01_01_vr2"
keys.RETURN()
assert(state.error and not game.target and not accepted[1])
keys.ESCAPE()
follow("TWO")
assert(game.target=="01_01_vr2" and not accepted[1])
game.target=nil
open()
feed("",{info("join",5,"classic|4")})
follow("TWO")
assert(accepted[1]=="0/4")
open()
follow("THREE")
assert(accepted[2]=="1/17")
open()
follow("FOUR")
assert(accepted[3]=="2/2")
open()
local function checkFollowNotice(expected)
    local before=#notices
    tick() -- The HUD paints the queued notice on the next game frame.
    assert(#accepted==3 and #notices==before+1 and notices[#notices]:find(expected,1,true))
end
locked=true
levels.ScrlBoxLevelSelect=widget({GetChildrenCount=levels.ScrlBoxLevelSelect.GetChildrenCount,
    GetChildAt=levels.ScrlBoxLevelSelect.GetChildAt})
follow("TWO")
checkFollowNotice("解锁")
locked=false
open()
wrongPreview=true
follow("FOUR")
now=now+4
refresh()
checkFollowNotice("就绪")
wrongPreview=false
open()
click("browse")
feed(list(true,2))
keys.F8()
panel().fields.password:SetText("密|码")
reply="session_ended=voluntary\nstatus=joining_lobby\n"
click("confirm")
assert(commands[#commands]=="switch 109775241234567890 GR-ABCDEF|密|码")
assert(panel().page=="busy" and link.session~=session and not next(link.seats) and not link.hostKills)
local taggedRoom=room(2,"0|1"):gsub("|public|","|public|collision|panel|")
feed("preference=expert|0\nseat=3\n"..taggedRoom.."status=playing\nresult=CONNECTED\n",{roster[1],info("3",3,"menu|0")})
assert(link.session.collisions and link.session.panels)
assert(link.session.countdown==false and link.session.timeballs==false)
local function assertChips(chips, expected)
    local actual = {}
    for _, c in ipairs(chips) do
        if c.visible then
            assert(c.txt:IsVisible() and c.bg:IsVisible() and c.txt.value == c.name)
            actual[#actual+1] = {c.name, c.on}
        else
            assert(not c.txt:IsVisible() and not c.bg:IsVisible())
        end
    end
    assert(#actual == #expected, "chip count mismatch: " .. #actual .. " vs " .. #expected)
    for i, exp in ipairs(expected) do
        assert(actual[i][1] == exp[1] and actual[i][2] == exp[2],
            "chip " .. i .. " mismatch: " .. tostring(actual[i][1]) .. "=" .. tostring(actual[i][2]))
    end
end
assertChips(panel().ruleChips, {
    {"公开", true}, {"共享击杀", true}, {"中途加入", true},
    {"控制台", false}, {"电路面板", true}, {"队友传送", false},
})
link.session.pickupHistory.classic_01_04_vr1=31
assert(panel().page=="room" and link.session.seat=="3" and link.members.self.seat=="3")
assert(link.session.mode=="expert" and link.session.level==0)
feed("",{"world|join|T1 3 killreset 5","world|host|T1 2 killreset 5"})
assert(not link.session.killRound and link.session.pickupHistory.classic_01_04_vr1==31)
feed("",{"world|host|T1 3 killreset 2","world|host|T1 3 killreset 1"})
assert(link.session.killRound==2 and not next(link.session.pickupHistory), "wrong host reset or stale event")
assert(not link.session.consoles and link.session.pickups)
assert(not panel().actions.follow_3 and not panel().actions.invite)
do
    local function enabled(action) return panel().actions[action].button:GetIsEnabled() end
    local function shown(text) return hasText(panel().canvas,text) end
    local samples="1,steam,42,6,9,10,ok;2,via,80,10,8,10,ok;4,via,-1,-1,0,0,busy"
    feed(taggedRoom:gsub("|2|合作","|4|合作"),{roster[2],roster[4]})
    routes.netStats="1 101 0 0\n"
    now=now+1
    refresh()
    checkMemberRow("队友1","host","默认版","101 ms")
    checkMemberRow("队友2","join","默认版","—")
    assert(hasText(panel().canvas,"已连接  ·  101 ms"))
    routes.netStats=nil
    routes.line="sdr|1|testing|1,sdr,101,3,11,16,ok"
    keys.F9()
    checkRouteRow("Steam 至房主","69%  11/16",11/16)
    checkRouteRow("经 2 号队友","—")
    checkRouteRow("经 4 号队友","—")
    routes.line="auto|1|stable|"..samples
    refresh()
    local view=panel()
    assert(view.page=="routes" and not view.actions.route_3)
    assert(shown("当前线路    Steam 至房主") and shown("本局偏好    自动") and shown("使用中"))
    assert(shown("42 ms") and shown("6 ms") and shown("90%  9/10") and shown("80%  8/10"))
    checkRouteRow("Steam 至房主","90%  9/10",0.9)
    checkRouteRow("经 2 号队友","80%  8/10",0.8)
    assert(shown("线路繁忙") and not shown("-1 ms") and not shown("0%  0/0"))
    local bar
    for _,item in ipairs(view.canvas.children) do
        local size=item.Slot.size
        if size.Y==6 and math.abs(size.X/136-0.9)<0.001 then bar=item end
    end
    assert(bar and bar:IsVisible())
    assert(enabled("route_1") and enabled("route_2") and not enabled("route_4") and not enabled("route_auto"))
    local count=#commands
    keys.THREE()
    keys.FOUR()
    assert(#commands==count)
    click("route_test")
    assert(commands[#commands]=="route|test")
    routes.line="auto|1|testing|1,sdr,-1,-1,0,10,testing;2,via,-1,-1,0,3,offline"
    refresh()
    assert(panel()==view and shown("0%  0/10") and not bar:IsVisible() and shown("无响应") and shown("未就绪"))
    assert(not enabled("route_test") and not enabled("route_1") and not enabled("route_2"))
    routes.line="auto|1|stable|1,sdr,52,4,9,9,ok;"
    refresh()
    assert(shown("本局偏好    自动") and shown("当前线路    SDR 中继") and enabled("route_1"))
    routes.line="auto|1|stable|1,unconfirmed,52,4,9,9,ok;"
    refresh()
    assert(shown("本局偏好    自动") and shown("已禁用直连") and shown("当前线路    中继节点未确认"))
    routes.line=nil
    refresh()
    assert(shown("暂未收到线路数据") and not enabled("route_1") and not enabled("route_2"))
    routes.line="auto|0|stable|1,via,43,5,8,10,ok;2,via,12,4,11,10,ok;4,via,-1,-1,0,0,offline"
    refresh()
    assert(not enabled("route_1") and not enabled("route_2") and not enabled("route_4") and not shown("12 ms"))
    routes.line="auto|1|stable|"..samples
    refresh()
    feed("",{"clear|join"})
    assert(not enabled("route_2") and not shown("80 ms"))
    feed("",{roster[2]})
    routes.reject=true
    click("route_2")
    assert(state.error and shown("本局偏好    自动") and shown("当前线路    Steam 至房主"))
    routes.reject=false
    keys.ONE()
    assert(not state.error and commands[#commands]=="route|1")
    routes.line="1|1|stable|"..samples
    refresh()
    assert(not enabled("route_1") and enabled("route_auto") and enabled("route_sdr"))
    assert(shown("强制 SDR 中继 [F10]"))
    local sdr,auto=view.actions.route_sdr.button.Slot,view.actions.route_auto.button.Slot
    assert(sdr.position.X+sdr.size.X <= auto.position.X)
    assert(view.message.Slot.position.X+view.message.Slot.size.X <= sdr.position.X)
    keys.F10()
    assert(commands[#commands]=="route|sdr")
    routes.line="sdr|1|stable|1,sdr,52,4,9,9,ok;"
    refresh()
    assert(shown("本局偏好    强制 SDR 中继") and shown("当前线路    SDR 中继") and shown("52 ms"))
    assert(not enabled("route_sdr") and enabled("route_auto") and shown("取消强制 [1]"))
    local selected=#commands
    keys.F10()
    assert(#commands==selected)
    routes.line="sdr|1|stable|"..samples
    refresh()
    assert(shown("已禁用直连") and shown("当前线路    中继节点未确认"))
    keys.F8()
    assert(commands[#commands]=="route|auto")
    routes.line="auto|1|stable|"..samples
    refresh()
    click("route_sdr")
    assert(commands[#commands]=="route|sdr")
    local notice, messages=link.notice, {}
    link.notice=function(message) messages[#messages+1]=message end
    reply="peer_disconnected=route_switch\nstatus=recovering\n"
    keys.TWO()
    assert(commands[#commands]=="route|2" and not link.session.connected and not shown("使用中"))
    assert(#messages==1 and messages[1]:find("切换线路"))
    routes.line="2|0|recovering|"
    feed("result=RECOVERING\n")
    assert(enabled("route_auto") and enabled("route_sdr") and not enabled("route_test") and not enabled("route_2"))
    keys.F8()
    assert(commands[#commands]=="route|auto")
    routes.line="auto|2|checking|"..samples
    feed("status=verifying\n",roster)
    assert(shown("正在验证连接") and not shown("使用中") and not link.session.connected and #messages==1)
    feed("status=playing\n")
    assert(not link.session.connected and #messages==1 and not shown("使用中"))
    routes.line="auto|2|stable|"..samples
    feed("result=CONNECTED\n")
    assert(link.session.connected and #messages==2 and shown("当前线路    经 2 号队友"))
    assert(shown("本局偏好    自动") and shown("使用中"))
    routes.line="auto|1|stable|1,direct,38,5,9,9,ok;4,via,48,3,9,9,ok"
    refresh()
    click("route_4")
    assert(commands[#commands]=="route|4")
    keys.F9()
    assert(panel().page=="room")
    -- A verifying-only transition must invalidate even an earlier CONNECTED.
    feed("status=verifying\n")
    assert(not link.session.connected and shown("正在验证连接") and not enabled("levels"))
    feed("status=playing\n")
    assert(not link.session.connected and #messages==2)
    feed("result=CONNECTED\n")
    assert(link.session.connected and #messages==3 and enabled("levels"))
    feed("result=RECOVERING\n")
    feed("result=CONNECTED\n")
    assert(not link.session.connected and not enabled("levels") and #messages==3)
    feed("status=playing\n")
    assert(link.session.connected and #messages==4)
    feed("peer_disconnected=peer_left\nstatus=recovering\nresult=RECOVERING\n")
    feed("seat=host\n"..taggedRoom:gsub("|2|合作","|1|合作").."room_retained=1\nstatus=hosting\n",
        {info("host",3,"menu|0")})
    assert(link.session.seat=="host" and not link.session.connected and enabled("invite"))
    assert(shown("等待队友加入") and not shown("正在验证连接"))
    link.notice=notice
end
click("leave")
for _,case in ipairs({{"",false,false},{"countdown|",true,false},{"timeball|",false,true},{"countdown|timeball|",true,true}}) do
    local tags,countdown,timeballs=table.unpack(case)
    local race=room(2,"0|0"):gsub("|any|0|","|killrun|5|"):gsub("|public|","|public|panel|"..tags)
    feed("session_ended=voluntary\npreference=killrun|5\nseat=join\n"..race.."status=playing\nresult=CONNECTED\n")
    assert(link.session.countdown==countdown and link.session.timeballs==timeballs and link.session.panels)
    local expectedChips = {
        {"公开", true}, {"共享击杀", true}, {"中途加入", true},
        {"同步计时", countdown}, {"时间球", timeballs},
        {"电路面板", true}, {"队友传送", false},
    }
    assertChips(panel().ruleChips, expectedChips)
    feed((race:gsub("|killrun|5|","|classic|4|")))
    assert(state.current.mode=="classic" and link.session.mode=="killrun")
    assertChips(panel().ruleChips, expectedChips)
    click("browse")
    feed("list_begin=0\nlist_end=0\nbrowse_status=no_rooms\n")
    assert(panel().detailHeader.value=="当前所在房间详情" and panel().detailCodeVal.value=="GR-100000")
    assertChips(panel().detailChips, {
        {"共享击杀", true}, {"中途加入", true},
        {"同步计时", countdown}, {"时间球", timeballs},
        {"电路面板", true}, {"队友传送", false},
    })
    keys.ESCAPE()
    assert(panel().page=="room")
end
feed("session_ended=voluntary\nstatus=select_room\n"..list(false,1))
assert(panel().actions.create and not panel().actions.returnRoom)
click("settings")
assert(link.settings.outline==false and hasText(panel().canvas,"队友穿墙轮廓 [F9]"))
assert(link.settings.animation==2 and hasText(panel().canvas,"动画流畅度 [F10]") and hasText(panel().canvas,"中"))
keys.F10()
assert(link.settings.animation==3 and hasText(panel().canvas,"高"))
keys.F10()
assert(link.settings.animation==1 and hasText(panel().canvas,"低"))
click("animation_prev")
assert(link.settings.animation==3 and hasText(panel().canvas,"高"))
click("animation_next")
assert(link.settings.animation==1 and hasText(panel().canvas,"低"))
keys.F9()
assert(link.settings.outline and panel().actions.setting_outline.title.value=="已开启")
click("setting_outline")
keys.ESCAPE()
assert(panel().page=="list" and link.settings.outline==false)
feed("list_begin=1\n"
    .."candidate=109775241234567891|GR-ABC001|乙|2|双人|classic|1|0|5|public|1|1|1|1|0|2\n"
    .."candidate=109775241234567890|GR-ABCDEF|甲|2|三人|classic|1|0|6|public|1|1|1|1|0|3\n"
    .."candidate=109775241234567892|GR-ABC002|丙|3|四人|classic|1|0|7|public|1|1|1|1|0|4\nlist_end=3\n")
local rows=panel().rows
assert(panel().detailHeader.value=="选中房间详情" and panel().detailCodeVal.value=="GR-ABCDEF")
assertChips(panel().detailChips, {
    {"共享击杀", true}, {"中途加入", true}, {"控制台", true},
    {"虚拟捡球", true}, {"虚拟碰撞", false}, {"电路面板", false}, {"队友传送", false},
})
assert(rows[1].cells[5].value=="2 / 2" and rows[1].cells[7].value=="已满" and not rows[1].join:GetIsEnabled())
assert(rows[2].cells[5].value=="2 / 3" and rows[2].join:GetIsEnabled())
assert(rows[3].cells[5].value=="3 / 4" and rows[3].join:GetIsEnabled())
keys.F10() -- List refresh kept the three-person room selected by lobby ID.
assert(state.index==1 and not panel().actions.join.button:GetIsEnabled() and link.settings.animation==1)
local beforeJoin=#commands
keys.F8()
assert(#commands==beforeJoin and state.error:find("已满"))
click("quick")
assert(commands[#commands]=="join 109775241234567890 GR-ABCDEF")
feed(list(false,1))
keys.F8()
assert(commands[#commands]=="join 109775241234567890 GR-ABCDEF")
click("create")
assert(panel().page=="create")
local function publish(console, pickup, limit, collision, panels)
    local actions=panel().actions
    assert(actions.panels.button:GetIsEnabled())
    assert(actions.panels.title.value==(panels==false and "已关闭" or "已开启"))
    assert(actions.collisions.button:GetIsEnabled())
    assert(actions.collisions.title.value==(collision and "已开启" or "已关闭"))
    assert(actions.consoles.title.value==(console=="1" and "已开启" or "已关闭"))
    assert(actions.pickups.title.value==(pickup=="1" and "已开启" or "已关闭"))
    panel().fields.title:SetText("联机测试")
    panel().fields.password:SetText("密|码")
    click("publish")
    local tag=(collision and "collision|" or "") .. (panels==false and "" or "panel|")
    assert(commands[#commands]=="create|"..limit.."|classic|0|public|"..tag.."1|1|"..console.."|"..pickup.."|联机测试|密|码")
    assert(panel().fields.password.value=="")
end
publish("1","1",4,true)
local function checkGrid(visible, unavailable)
    for i,key in ipairs(visible) do
        local hit=panel().actions[key].button
        local pos=hit.parent.Slot.position
        assert(hit.parent:IsVisible() and hit:GetIsEnabled(),key)
        assert(pos.X==604+288*((i-1)%2) and pos.Y==510+56*((i-1)//2),key)
    end
    local onAction=upvalue(keys.LEFT_MOUSE_BUTTON,"onAction")
    local form=upvalue(onAction,"form")
    for _,key in ipairs(unavailable) do
        local hit=panel().actions[key].button
        assert(not hit.parent:IsVisible() and not hit:GetIsEnabled(),key)
        local before=form[key]
        click(key)
        assert(form[key]==before,key)
        onAction(key)
        assert(form[key]==before,key)
    end
end
checkGrid({"share","late","consoles","pickups","collisions","panels"},{"countdown","timeballs"})
click("mode_expert")
checkGrid({"share","late","consoles","panels"},{"pickups","collisions","countdown","timeballs"})
click("publish")
assert(commands[#commands]=="create|4|expert|0|public|panel|1|1|1|0|联机测试|")
click("mode_killrun")
checkGrid({"share","late","countdown","timeballs","panels"},{"consoles","pickups","collisions"})
assert(hasText(panel().actions.countdown.button.parent,"同步触发倒计时"))
assert(hasText(panel().actions.timeballs.button.parent,"共享时间球"))
local function publishRace(tags)
    local actions=panel().actions
    assert(actions.countdown.title.value==(tags:find("countdown|",1,true) and "已开启" or "已关闭"))
    assert(actions.timeballs.title.value==(tags:find("timeball|",1,true) and "已开启" or "已关闭"))
    click("publish")
    assert(commands[#commands]=="create|4|killrun|5|public|"..tags.."1|1|0|0|联机测试|")
end
click("lower")
publishRace("panel|countdown|timeball|")
click("countdown")
publishRace("panel|timeball|")
click("timeballs")
publishRace("panel|")
click("countdown")
publishRace("panel|countdown|")
click("panels")
publishRace("countdown|")
click("mode_classic")
publish("1","1",4,true,false)
click("mode_killrun")
click("lower")
publishRace("countdown|")
click("panels")
click("mode_classic")
assert(panel().actions.collisions.title.value=="已开启")
click("collisions")
click("next")
click("consoles")
publish("0","1",2)
keys.F9()
click("pickups")
publish("0","0",3)
click("collisions")
publish("0","0",3,true)
click("panels")
publish("0","0",3,true,false)
click("collisions")
publish("0","0",3,false,false)
click("panels")
click("next")
click("consoles")
publish("1","0",4)
keys.F9()
click("prev")
publish("1","0",4)
click("higher")
keys.F10()
click("publish")
assert(commands[#commands]=="create|3|classic|1|public|panel|1|1|1|0|联机测试|")
click("share")
click("late")
click("collisions")
click("mode_expert")
assert(not panel().actions.collisions.button:GetIsEnabled() and not panel().actions.pickups.button:GetIsEnabled())
click("access_private")
click("publish")
assert(commands[#commands]=="create|3|expert|0|private|panel|0|0|1|0|联机测试|")
feed("status=creating_lobby\nseat=host\n"..room(1,"1|0",3).."status=hosting\n")
assert(panel().page=="room" and link.session.consoles and not link.session.pickups)
assert(not link.session.collisions and not link.session.panels)
assert(not panel().actions.consoles and not panel().actions.pickups and not panel().actions.panels)
assert(panel().actions.follow_3 and not panel().actions.follow_4)
feed(room(3,"1|0",3))
assert(not panel().actions.invite.button:GetIsEnabled())
progress=assert(link.hostKills)
feed(room(2,"1|0",3).."status=playing\nresult=CONNECTED\n", {roster[1],roster[2]})
assert(link.session.connected and link.session.consoles and not link.session.pickups)
assert(link.hostKills==progress,"first connection lost host progress")
assert(panel().actions.invite.button:GetIsEnabled())
print("Room capacity PASS: 2/3/4 create, arrows, F9/F10, mixed list, quick join, full, invite and refill")
-- Only the main menu exposes the full editor, including changes queued for players in a level.
do
    local activeRoom=room(2,"1|1",4):gsub("|any|0|","|classic|4|")
    feed("preference=classic|0\n"..activeRoom)
    local session=link.session
    assert(panel().page=="room" and panel().actions.edit and not panel().actions.teleport)
    click("edit")
    assert(panel().fields.title.value=="合作")
    click("teleport")
    click("access_private")
    click("share")
    panel().fields.title:SetText("队伍")
    panel().fields.password:SetText("密码")
    reply="management=publish_failed\n"
    click("publish")
    assert(commands[#commands]=="edit|4|classic|0|private|teleport|0|1|1|1|队伍|set|密码",commands[#commands])
    assert(panel().fields.password.value=="密码" and state.error)
    local live=activeRoom:gsub("|public|","|private|teleport|"):gsub("|4|0|6|","|4|1|6|")
    reply=live..live:gsub("room=","pending="):gsub("teleport|1|","teleport|0|").."management=queued\n"
    click("publish")
    assert(state.pending and not state.pending.share and link.session==session and session.teleport)
    click("edit")
    assert(panel().actions.share.title.value=="已关闭")
    click("clearPassword")
    click("publish")
    assert(commands[#commands]:match("|clear|$"))
    click("back")
    feed("pending=none\n"..room(2,"1|0",3))
end
-- Owner checks can arrive during an action and can end without a new seat.
do
    local notice, messages=link.notice, {}
    link.notice=function(message) messages[#messages+1]=message end
    local function blocked()
        assert(panel().page=="room" and not panel().actions.edit and not panel().actions.invite)
        assert(not panel().actions.kick_join and not hasText(panel().canvas,"房主"))
        assert(not panel().actions.browse.button:GetIsEnabled() and panel().actions.leave.button:GetIsEnabled())
        local before=#commands
        keys.F7()
        keys.F9()
        keys.RETURN()
        assert(panel().page=="room" and #commands==before)
    end
    local live=link.session
    click("edit")
    feed("authority=grace\nauthority=grace\n")
    blocked()
    assert(link.session==live and live.connected and #messages==1 and messages[1]:find("确认房主"))
    feed("authority=grace\nstatus=playing\nresult=CONNECTED\n")
    assert(#messages==1 and link.session==live)
    feed("authority=restored\nmanagement=edited\n")
    assert(#messages==2 and messages[2]:find("已恢复") and panel().actions.edit and link.session==live)
    feed("authority=restored\n")
    assert(#messages==2)
    click("kick_join")
    feed("authority=offline\npeer_disconnected=send_failed\nroom_retained=1\nstatus=hosting\n")
    blocked()
    assert(not state.challenge and not link.session.seat and #messages==3 and messages[3]:find("断线"))
    assert(hasText(panel().canvas,"房间成员    1 / 3") and hasText(panel().canvas,"等待加入"))
    feed("authority=rejoining\nseat=host\nstatus=hosting\n")
    blocked()
    assert(#messages==4 and messages[4]:find("重新加入"))
    feed("seat=join\nauthority=migrated\nstatus=playing\nresult=CONNECTED\n",{info("join",1,"menu|0")})
    assert(#messages==5 and messages[5]:find("移交") and messages[5]:find("队员"))
    assert(not link.seats.host and link.members.self==link.seats.join and not panel().actions.edit)
    feed("authority=grace\nseat=host\nstatus=hosting\n",{roster[1]})
    blocked()
    assert(not link.seats.join and link.session.seat~="host")
    feed("authority=migrated\nroom_retained=1\nstatus=hosting\n")
    assert(messages[#messages]:find("接任") and panel().actions.invite.button:GetIsEnabled())
    click("browse")
    feed(list(false,1).."authority=grace\n")
    local before=#commands
    keys.F7()
    keys.F8()
    assert(panel().page=="list" and not panel().actions.join.button:GetIsEnabled() and #commands==before)
    keys.ESCAPE()
    blocked()
    reply="session_ended=voluntary\nstatus=select_room\n"
    click("leave")
    assert(commands[#commands]=="leave" and not state.current and not state.authority)
    feed("seat=host\n"..room(2,"1|0",3).."status=playing\nresult=CONNECTED\n",{roster[1],roster[2]})
    assert(panel().actions.edit and panel().actions.invite.button:GetIsEnabled())
    feed("peer_disconnected=send_failed\nroom_retained=1\nauthority=restored\nstatus=hosting\n")
    assert(panel().actions.edit and panel().actions.invite.button:GetIsEnabled())
    assert(not messages[#messages]:find("Steam 已断线") and not messages[#messages]:find("已恢复"))
    feed("status=playing\nresult=CONNECTED\n",{roster[2]})
    -- A healthy connection keeps chat usable without a stale host prefix or a lost draft.
    local textMethod, rendered=methods.SetText
    function methods:SetText(value)
        textMethod(self,value)
        if type(value)=="string" and value:find("  ·  身份消息",1,true) then rendered=value end
    end
    click("chat")
    focus:SetText("身份消息")
    keys.RETURN()
    releaseChatKey()
    click("chat")
    assert(rendered:find("[房主]",1,true))
    local draft=focus
    draft:SetText("未发送")
    feed("authority=grace\n")
    tick()
    assert(link.chatOpen and focus==draft and draft.value=="未发送" and rendered:find("[队友]",1,true))
    feed("authority=restored\n")
    assert(rendered:find("[房主]",1,true) and link.chatOpen)
    keys.ESCAPE()
    releaseChatKey()
    methods.SetText,link.notice=textMethod,notice
end
print("Owner UI PASS: grace, offline, rejoin, notices, seat changes, stale management, browsing and leave")
-- Preferences must update existing callbacks and survive a fresh settings instance.
local preferences=env.dofile("test/Scripts/preferences.lua")
do
    local function checkDefaults(values)
        assert(values.names and values.distance and values.icons and values.edge and values.radar and values.rally)
        assert(values.performance and values.network and values.animation==2)
        assert(values.outline==false and values.hideNear==false and values.coordinates==false and values.hideFarNames==false)
        assert(values.chatKey=="U" and values.chatAlt=="None" and values.rallyKey=="V" and values.rallyAlt=="None")
    end
    local live, _, profile=preferences("native")
    checkDefaults(live)
    local draft={}
    for key in pairs(profile.defaults) do draft[key]=live[key] end
    draft.rallyKey, draft.rallyAlt, draft.chatAlt="MouseScrollUp", "Y", "MiddleMouseButton"
    draft.hideNear, draft.hideFarNames, draft.performance=true, true, false
    draft.names, draft.chatKey, draft.animation=false, "T", 3
    assert(profile.apply(draft))
    local loaded=preferences("native")
    for key,value in pairs(draft) do assert(live[key]==value and loaded[key]==value,key) end
    local before=savedPreferences["native/preferences.ini"]
    draft.hideNear, draft.names, draft.animation=false, true, 4
    assert(not profile.apply(draft))
    draft.animation=1
    local rename=env.os.rename
    env.os.rename=function(from,to)
        if from=="native/preferences.ini.tmp" then return nil,"disk unavailable" end
        return rename(from,to)
    end
    assert(not profile.apply(draft))
    env.os.rename=rename
    assert(live.hideNear and not live.names and live.animation==3 and savedPreferences["native/preferences.ini"]==before)
    assert(profile.apply(profile.defaults))
    checkDefaults(live)
    checkDefaults(preferences("native"))
end
do
    savedPreferences["legacy/preferences.ini"]="names=0\nvolume=40\nchatKey=T\n"
    local old,change=preferences("legacy")
    assert(old.hideNear==false and old.hideFarNames==false and old.performance and old.outline==false and old.animation==2)
    assert(change("outline"))
    local upgraded=preferences("legacy")
    assert(upgraded.hideNear==false and upgraded.outline and not upgraded.names and upgraded.chatKey=="T" and upgraded.animation==2)
    for _,value in ipairs({"0","4","1.5","high",""}) do
        savedPreferences["invalid/preferences.ini"]="animation="..value.."\n"
        local invalid=preferences("invalid")
        assert(invalid.animation==2 and invalid.volume==nil)
    end
end
click("settings")
local config = link.settings
assert(config.chatKey=="U" and not config.coordinates and config.performance)
assert(config.animation==1 and preferences("test/../..").animation==1)
for _,key in ipairs({"icons","distance","names","rally","edge","radar","network","coordinates","performance","hideNear","hideFarNames"}) do
    local before=config[key]
    click("setting_"..key)
    assert(config[key]~=before)
    click("setting_"..key)
end
local function bindChat(name)
    local candidate={}
    for key,value in pairs(config) do candidate[key]=value end
    candidate.chatKey=name
    local native=upvalue(update,"nativeSettings")
    local sync=upvalue(native.update,"sync")
    assert(upvalue(sync,"profile").apply(candidate))
end
local shortcuts=upvalue(tick,"shortcuts")
for _,letter in ipairs({"U","T"}) do
    keys[letter]=function()
        pc.pressed=letter
        shortcuts()
        pc.pressed=nil
    end
end
bindChat("T")
do
    local row=panel().actions.setting_outline
    local hit, message=row.button.Slot, panel().message.Slot
    local rally=panel().actions.setting_rally.button.Slot
    assert(rally.position.Y+rally.size.Y<=hit.position.Y and hit.position.Y+hit.size.Y<=panel().canvas.Slot.size.Y)
    assert(hit.position.X+hit.size.X<=message.position.X and message.position.X+message.size.X<=panel().width)
    local first=panel().actions.setting_hideNear.button.Slot
    assert(message.position.Y+message.size.Y<=first.position.Y)
    local far=panel().actions.setting_hideFarNames.button.Slot
    local prev,nextButton=panel().actions.animation_prev.button.Slot,panel().actions.animation_next.button.Slot
    assert(far.position.Y+far.size.Y<=prev.position.Y and prev.position.X+prev.size.X<=nextButton.position.X)
    assert(nextButton.position.X+nextButton.size.X<=panel().width and nextButton.position.Y+nextButton.size.Y<=panel().canvas.Slot.size.Y)
    local path="test/../../preferences.ini"
    local previous,rename,log=assert(savedPreferences[path]),env.os.rename,env.print
    env.os.rename=function(from,to)
        if from==path..".tmp" then return nil,"test rename failed" end
        return rename(from,to)
    end
    env.print=function(message) assert(message:find("test rename failed",1,true)) end
    assert(panel().message.value:find("F10"))
    keys.F10()
    assert(panel().message.value:find("设置保存失败") and hasText(panel().canvas,"低"))
    assert(config.animation==1 and savedPreferences[path]==previous)
    click("setting_outline")
    env.os.rename,env.print=rename,log
    assert(panel().message.value:find("设置保存失败") and row.title.value=="已关闭")
    assert(config.outline==false and savedPreferences[path]==previous)
    click("animation_prev")
    assert(not state.error and panel().message.value:find("F10"))
    assert(config.animation==3 and preferences("test/../..").animation==3)
    click("setting_outline")
    assert(not state.error and config.outline and row.title.value=="已开启")
end
local restored=preferences("test/../..")
assert(restored.outline==true)
assert(config.chatKey=="T" and restored.chatKey=="T")
click("back")
keys.U()
assert(not link.chatOpen)
keys.T()
assert(link.chatOpen)
keys.ESCAPE()
releaseChatKey()
click("settings")
bindChat("U")
click("back")
assert(config.chatKey=="U")
print("Preferences PASS: 12 switches, animation levels, legacy upgrade, save rollback, persisted key, old binding disabled")
-- Follow real key callbacks from room to native menu, then travel to a level.
pc.bShowMouseCursor=true
link.imeBlocked=true
keys.U()
assert(not link.chatOpen)
link.imeBlocked=false
keys.U()
assert(link.chatOpen and panel().widget.visibility==1)
local writing=focus
writing:SetText("拼音输入中")
focus=nil
link.background=true
now=now+0.25
tick()
keys.RETURN()
keys.ESCAPE()
keys.ESCAPE()
assert(not focus and link.chatOpen, "background keys must not send, dismiss or focus chat")
link.background=false
now=now+0.25
tick()
assert(focus==writing and writing.value=="拼音输入中", "restore room draft on return")
link.imeBlocked=true
focus=nil
for i=1,24 do
    now=now+0.05
    tick()
end
assert(link.chatOpen and focus==writing and writing.value=="拼音输入中", "U must recover while the IME stays busy")
keys.RETURN()
keys.ESCAPE()
assert(link.chatOpen and focus==writing)
link.imeBlocked=false
keys.ESCAPE()
releaseChatKey()
assert(not link.chatOpen and focus==panel().widget and panel().widget.visibility==4)
keys.F6()
viewport={X=1920,Y=1080}
open()
click("chat")
assert(link.chatOpen and panel().widget.visibility==3 and panel().canvas.translation.X==124)
keys.ESCAPE()
releaseChatKey()
assert(panel().canvas.translation.X==0)
keys.F6()
viewport={X=2320,Y=1080}
open()
keys.U()
assert(link.chatOpen and panel().widget.visibility==3 and panel().canvas.translation.X==0)
keys.ESCAPE()
releaseChatKey()
click("browse")
keys.U()
assert(not link.chatOpen)
keys.ESCAPE()
keys.F6()
assert(not state.visible)
assert(menu.events and not focus, "Returning from lobby must release keyboard focus to the native menu")
-- A native dialog can win the same frame as an outstanding lobby open,
-- or arrive one frame after it. Neither path may steal the modal's input.
popup.visibility=0
clickEntry({get=function()return entry end})
refresh()
assert(not state.visible and not panel() and menu.events)
popup.visibility=1
refresh()
assert(state.visible and panel().page=="room")
click("browse")
feed("browse_status=no_rooms\n")
click("code")
local draftBox=panel().fields.code
draftBox:SetText("F00BAA")
popup.visibility=0
tick()
assert(panel().widget.visibility==1)
keys.ESCAPE()
assert(panel().page=="code")
popup.visibility=1
tick()
assert(panel().widget.visibility==4 and focus==draftBox and draftBox.value=="F00BAA")
keys.ESCAPE()
keys.ESCAPE()
assert(panel().page=="room")
do
    local transitions=upvalue(upvalue(keys.LEFT_MOUSE_BUTTON,"onAction"),"lobbyUI")
    transitions.outgoing={widget=widget()}
    keys.U()
    assert(not link.chatOpen, "chat activated while returning to a hidden room")
    transitions.outgoing=nil
end
link.chatKeyHeld=true
keys.ESCAPE()
tick()
now=now+0.5
refresh()
tick()
assert(not menu.events and not panel())
link.chatKeyHeld=false
tick()
keys.ESCAPE()
tick()
assert(not menu.events)
now=now+0.15
tick()
assert(menu.events and not state.visible and not focus)
-- Settings can hand Cancel to the menu several frames before refresh.
upvalue(update,"requestOpen","settings")
popup.visibility=0
do
    local previous, query, filter = state.view, state.query, state.filter
    feed("selection=invited\n")
    assert(state.query=="邀请" and upvalue(update,"requestOpen")=="settings")
    clickEntry({get=function()return entry end})
    assert(upvalue(update,"requestOpen")=="settings")
    state.view, state.query, state.filter = previous, query, filter
end
assert(menu.events, "native dialog must keep input")
popup.visibility=1
tick()
assert(not menu.events and not state.visible, "Cancel leaked while returning from settings")
menu.events=true
tick()
assert(not menu.events, "native menu reacquired input before lobby refresh")
-- Gaps between fast key presses are shorter than the lobby refresh period.
link.chatKeyHeld=true
tick()
link.chatKeyHeld=false
tick()
now=now+0.04
refresh()
assert(not state.visible and not menu.events, "opened in the gap between two Esc presses")
link.chatKeyHeld=true
tick()
link.chatKeyHeld=false
tick()
now=now+0.08
refresh()
assert(not state.visible and not menu.events, "repeat Esc did not restart release guard")
-- A complete tap can also fall between ticks, including during a modal.
popup.visibility=0
keys.ESCAPE()
popup.visibility=1
now=now+0.04
refresh()
assert(not state.visible and not menu.events, "missed Escape during native modal")
now=now+0.08
keys.ESCAPE()
now=now+0.04
refresh()
assert(not state.visible and not menu.events, "missed Escape between ticks")
now=now+0.12
refresh()
assert(state.visible and panel().page=="room")
keys.F6()
assert(menu.events and not state.visible and not focus)
print("Lobby ESC PASS: deferred open, delayed modal, preserved draft, settings handoff, repeated back and release")

menu.CurrButton=entry
menu.State=1
keys.U()
assert(not link.chatOpen)
menu.State=0
popup.visibility=0
keys.U()
assert(not link.chatOpen)
popup.visibility=1
keys.U()
assert(link.chatOpen and not menu.events and menu.visibility==3)
local draft=focus
draft:SetText("主菜单消息")
keys.U()
clickEntry({get=function()return entry end})
refresh()
assert(not state.visible and focus==draft)
local beforeSend=#commands
link.chatKeyHeld=true
keys.RETURN()
tick()
keys.RETURN()
tick()
assert(link.chatOpen and not menu.events and #commands==beforeSend+1, "repeat Enter escaped or sent twice")
link.chatKeyHeld=false
tick()
assert(link.chatOpen and not menu.events, "release event escaped to the menu")
tick()
refresh()
assert(commands[#commands]=="chat|主菜单消息" and menu.events and menu.visibility==0 and focus==entry)
assert(not state.visible and not link.chatOpen and pc.bShowMouseCursor)
keys.U()
assert(link.chatOpen)
preLoad()
keys.U()
assert(link.loading and not link.chatOpen and loadFlushed)
postLoad(nil,{get=function()return widget({GetFullName=function()return "/Game/Levels/01_INDUSTRIAL/01_04" end})end})
game.paused=true
keys.U()
assert(not link.chatOpen)
pc.bShowMouseCursor=false
keys.U()
assert(not link.chatOpen)
game.paused=false
do
    local rallies=0
    function link.rally() rallies=rallies+1 end
    local function press(name)
        pc.pressed=name
        shortcuts()
        pc.pressed=nil
    end
    press("V")
    assert(rallies==1)
    config.rallyKey, config.rallyAlt, config.chatAlt="J","MiddleMouseButton","Y"
    press("V")
    assert(rallies==1)
    press("J")
    press("MiddleMouseButton")
    assert(rallies==3)
    press("Y")
    assert(link.chatOpen)
    press("J")
    assert(rallies==3)
    keys.ESCAPE()
    releaseChatKey()
    config.rallyKey, config.rallyAlt, config.chatAlt="V","None","None"
end
keys.U()
assert(link.chatOpen)
keys.ESCAPE()
releaseChatKey()
assert(not link.chatOpen and not pc.bShowMouseCursor and not focus)
game.paused,pc.bShowMouseCursor=true,true
summary.visibility=4
keys.U()
assert(link.chatOpen and not summary.events and summary.visibility==3)
focus:SetText("结算消息")
keys.RETURN()
releaseChatKey()
assert(not link.chatOpen and commands[#commands]=="chat|结算消息" and summary.visibility==4)
assert(game.paused and pc.bShowMouseCursor and summary.events)
keys.U()
summary.visibility=1
tick()
assert(not link.chatOpen and not summary:IsVisible())
summary.visibility=4
keys.U()
assert(link.chatOpen)
focus:SetText("断开前发送")
link.chatKeyHeld=true
keys.RETURN()
feed("",{"clear|join"})
assert(link.chatOpen and not summary.events, "disconnect restored the button while Enter was held")
releaseChatKey()
assert(not link.chatOpen and summary.events and summary.visibility==4)
keys.U()
assert(not link.chatOpen)
print("Chat keys PASS: room, menu, gameplay, summary, popup, pause, travel, disconnect and input restoration")
-- Keep actions bound to the same identity even when seats change during confirmation.
summary.visibility=1
game.paused,pause.visibility,game.mode=true,0,0
local activeRoom=room(2,"1|1",4):gsub("|any|0|","|classic|4|")
feed("preference=classic|4\n"..activeRoom,{info("host",1,"classic|4"),info("join",2,"classic|4")})
assert(panel().page=="team" and not panel().actions.follow_join.button:GetIsEnabled() and not panel().actions.routes)
assert(panel().actions.follow_join.button:IsVisible() and not panel().actions.follow_3.button:IsVisible())
assert(panel().actions.follow_join.title.value=="传送 [2]")
keys.TWO()
assert(panel().page=="team" and not game.target)
routes.netStats="2 90 0 0\n"
now=now+1
refresh()
assert(panel().page=="team" and hasText(panel().canvas,"经典 · 万「杰」不復，…"))
assert(hasText(panel().canvas,"90 ms") and hasText(panel().canvas,"默认版"))
keys.F9()
assert(panel().page=="team" and panel().actions.teleport)
click("settings")
assert(panel().actions.setting_outline.title.value=="已开启")
assert(config.animation==3 and hasText(panel().canvas,"高"))
keys.F10()
assert(config.animation==1 and preferences("test/../..").animation==1 and hasText(panel().canvas,"低"))
click("animation_next")
assert(config.animation==2 and preferences("test/../..").animation==2 and hasText(panel().canvas,"中"))
keys.F9()
assert(config.outline==false and preferences("test/../..").outline==false)
click("back")
assert(panel().page=="team")
keys.F10()
assert(config.animation==2 and panel().page=="team")
session=link.session
session.level=0
session.pickupHistory.progress=31
link.hostKills.progress=true
feed("preference=classic|0\n"..activeRoom:gsub("|public|1|1|","|public|1|0|"))
feed(activeRoom)
assert(link.session==session and session.pickupHistory.progress==31 and link.hostKills.progress)
do
    local original=viewport
    local teammate=info("join",2,"classic|3","6504569")
    feed("",{teammate,info("3",3,"loading|0"),info("4",4,"classic|99")})
    for _,size in ipairs({{X=800,Y=600},{X=2560,Y=1152,dpi=16/15}}) do
        game.paused=false
        refresh()
        viewport=size
        game.paused=true
        refresh()
        local actions=panel().actions
        assert(panel().page=="team" and not session.teleport)
        assert(actions.follow_join.title.value=="切关 [2]" and actions.follow_join.button:GetIsEnabled())
        assert(actions.follow_3.button:IsVisible() and not actions.follow_3.button:GetIsEnabled())
        assert(actions.follow_4.button:IsVisible() and not actions.follow_4.button:GetIsEnabled())
        keys.THREE()
        keys.FOUR()
        assert(panel().page=="team" and not state.challenge)
        clickHit("follow_join")
        assert(panel().page=="follow" and hasText(panel().canvas,"切换到队友的关卡"))
        assert(panel().actions.confirm.title.value=="确认切关 [Enter]" and panel().actions.back.title.value=="取消 [Esc]")
        clickHit("back")
        keys.TWO()
        assert(panel().page=="follow" and state.challenge.level==3)
        keys.ESCAPE()
        assert(panel().page=="team" and game.paused and not state.challenge and not game.target)
    end
    viewport=original
    feed("",{info("host",1,"loading|0")})
    assert(not panel().actions.follow_join.button:GetIsEnabled())
    feed("",{info("host",1,"classic|4"),info("join",2,"expert|3")})
    keys.TWO()
    assert(panel().page=="team" and state.error:find("模式不同") and not game.target)
    feed("",{teammate})
    keys.TWO()
    feed("",{"clear|join",teammate})
    keys.RETURN()
    assert(panel().page=="follow" and state.error:find("队友已离开") and not game.target)
    clickHit("back")
    keys.TWO()
    feed("",{info("join",2,"classic|5")})
    keys.RETURN()
    assert(state.error:find("切换关卡") and not game.target)
    keys.ESCAPE()
    keys.TWO()
    feed("authority=grace\n")
    keys.RETURN()
    assert(panel().page=="team" and not state.challenge and not game.target)
    feed("authority=restored\n")
    keys.TWO()
    game.paused=false
    keys.RETURN()
    assert(not state.visible and not game.target and not state.challenge)
    game.paused=true
    feed("",{"clear|3","clear|4",info("join",2,"classic|4")})
    assert(not panel().actions.follow_3.button:IsVisible() and not panel().actions.follow_4.button:IsVisible())
end
print("Team actions PASS: scaled clicks, 2/3/4, Esc, cancel, loading, unknown levels, mixed modes, stale seat and resume")
click("kick_join")
assert(panel().page=="kick" and state.challenge.id=="76561198000000002")
feed("",{info("join",3,"classic|4")})
local beforeKick=#commands
click("confirm")
assert(#commands==beforeKick and state.error:find("变更"))
click("back")
click("kick_join")
reply="management=kicked\n"
click("confirm")
assert(commands[#commands]=="kick|join|76561198000000003" and panel().page=="team")
assert(not panel().actions.edit and panel().actions.teleport.title.value=="允许传送  关闭")
reply="management=publish_failed\n"
click("teleport")
assert(commands[#commands]=="edit|4|classic|0|public|teleport|1|1|1|1|合作|keep|")
assert(state.error and not session.teleport and not panel().actions.follow_join.button:GetIsEnabled())
reply=activeRoom:gsub("|public|","|public|teleport|").."management=edited\n"
click("teleport")
assert(panel().page=="team" and not state.error and panel().actions.teleport.title.value=="允许传送  开启")
assert(link.session==session and session.teleport and panel().actions.follow_join.button:GetIsEnabled())
assert(session.pickupHistory.progress==31 and link.hostKills.progress)
-- A quick toggle keeps queued rules, the original start, the password and the live round.
local private=activeRoom:gsub("|public|","|private|"):gsub("|4|0|6|","|4|1|6|")
local queued=private:gsub("room=","pending="):gsub("|private|1|","|private|collision|panel|0|")
feed(private:gsub("|private|","|private|teleport|")..queued)
reply=private..queued.."management=queued\n"
click("teleport")
assert(commands[#commands]=="edit|4|classic|0|private|collision|panel|0|1|1|1|合作|keep|",commands[#commands])
assert(panel().page=="team" and not session.teleport and not panel().actions.follow_join.button:GetIsEnabled())
assert(link.session==session and session.pickupHistory.progress==31 and link.hostKills.progress)
reply=private:gsub("|private|","|private|teleport|")..queued.."management=queued\n"
click("teleport")
assert(commands[#commands]=="edit|4|classic|0|private|collision|panel|teleport|0|1|1|1|合作|keep|")
assert(session.teleport and state.pending and not state.pending.share)
function link.teleport(seat,id)
    assert(seat=="join" and id=="76561198000000003")
    return false,"落点被阻挡"
end
click("follow_join")
assert(state.error=="落点被阻挡")
function pause:Resume() game.paused=false end
function link.teleport(seat,id)
    assert(seat=="join" and id=="76561198000000003")
    return true,"已传送"
end
clickHit("follow_join")
assert(not game.paused and not game.target and not state.visible)
game.paused=true
feed("",{info("join",3,"classic|3")})
keys.TWO()
game.rowId=-1
keys.RETURN()
assert(game.paused and not game.target and state.error:find("无法识别目标关卡"))
game.rowId=nil
locked=true
keys.RETURN()
assert(game.paused and not game.target and state.error:find("解锁"))
locked=false
keys.RETURN()
assert(not game.paused and game.target=="01_01" and not state.visible)
game.paused,game.target=true,nil
feed("",{info("host",1,"classic|3"),info("join",3,"classic|3")})
link.seats.join.segment="01_01_vr1"
link.session.teleport=false
refresh()
assert(panel().actions.follow_join.title.value=="切关 [2]" and hasText(panel().canvas,"经典攀登虚拟空间1"))
keys.TWO()
locked=true
keys.RETURN()
assert(game.paused and not game.target and state.error:find("解锁"))
locked=false
keys.RETURN()
assert(game.target=="01_01_vr1" and not game.paused)
game.paused,game.target=true,nil
link.seats.host.segment="01_01_vr1"
refresh()
assert(panel().actions.follow_join.title.value=="传送 [2]" and not panel().actions.follow_join.button:GetIsEnabled())
link.seats.join.segment="01_01_vr2"
refresh()
keys.TWO()
feed("",{"clear|join"})
keys.RETURN()
assert(not game.target and state.error)
keys.ESCAPE()
print("PASS VR follow: menu and pause, stage change, same stage, permissions, locked chapter, departed seat")
game.paused,game.mode=true,2
local raceRoom=room(2,"0|0",4):gsub("|any|0|","|killrun|0|")
feed("preference=killrun|0\n"..raceRoom.."pending=none\nseat=join\n",{info("host",1,"killrun|2"),info("join",3,"killrun|4")})
assert(panel().page=="team" and not panel().actions.edit and not panel().actions.kick_host and not panel().actions.routes)
assert(not panel().actions.teleport)
routes.netStats="1 12 0 0\n"
now=now+1
refresh()
assert(panel().page=="team" and hasText(panel().canvas,"跑杀 · 第 2 路线"))
assert(hasText(panel().canvas,"12 ms") and hasText(panel().canvas,"默认版"))
keys.F9()
assert(panel().page=="team" and game.paused)
routes.netStats=nil
print("Routes PASS: room and pause, host and guest, live probes, unavailable seats, preferences, recovery and confirmation")
clickHit("follow_host")
clickHit("confirm")
assert(game.target=="KillRun_02" and not state.visible)
game.paused,game.mode=true,1
local expertRoom=room(2,"0|0",4):gsub("|any|0|","|expert|0|")
feed("preference=expert|0\n"..expertRoom,{info("host",1,"expert|17"),info("join",3,"expert|4")})
keys.ONE()
assert(panel().page=="follow" and state.challenge.level==17)
keys.RETURN()
assert(game.target=="03_04_boss" and not state.visible)
feed("session_ended=kicked\nstatus=select_room\n")
assert(not link.session.connected and not state.current)
print("Team PASS: same-round progress, kick, seat reuse, settings rollback, pending rules, permissions, teleport and native level rows")
-- In a level, Steam's room count can include a departed or unverified peer.
do
    game.paused,pause.visibility=true,0
    local function teamCount(n)
        assert(panel().page=="team" and hasText(panel().canvas,"GR-100000   ·   "..n.." / 4"),n)
    end
    feed("seat=host\n"..activeRoom.."status=playing\nresult=CONNECTED\n",roster)
    teamCount(4)
    local live=link.session
    feed("authority=offline\n")
    teamCount(4)
    assert(live==link.session and live.connected and not panel().actions.teleport)
    assert(not hasText(panel().canvas,"自己 · 房主") and not panel().actions.kick_join)
    local before=#commands
    link.location("classic",4)
    now=now+1.1
    tick()
    assert(#commands==before)
    feed("authority=restored\n")
    assert(commands[#commands]=="map|classic|4")
    assert(live==link.session and panel().message.value:find("已恢复") and panel().actions.teleport)
    feed("",{"clear|3","clear|4"})
    teamCount(2)
    feed("",{info("4",2,"loading|0")})
    teamCount(2)
    assert(not link.seats.join and link.members.peer==link.seats["4"])
    feed("",{"clear|4"})
    teamCount(1)
    feed("",{roster[2]})
    local pickups=link.session.pickupHistory
    pickups.progress=42
    link.hostKills.progress=true
    click("kick_join")
    feed("peer_disconnected=send_failed\n")
    feed("room_retained=1\nstatus=hosting\n")
    teamCount(1)
    assert(not panel().actions.teleport and not panel().actions.kick_join and not hasText(panel().canvas,"自己 · 房主"))
    assert(panel().actions.leave.button:GetIsEnabled() and not link.session.seat)
    feed("authority=offline\n",{"clear|all"})
    teamCount(1)
    assert(panel().message.value:find("断线"))
    feed("authority=rejoining\n")
    feed("seat=join\nstatus=verifying\n",{info("join",1,"classic|4"),info("host",2,"classic|4")})
    teamCount(2)
    assert(not hasText(panel().canvas,"房主") and not panel().actions.teleport)
    feed("status=playing\n")
    assert(not link.session.connected)
    feed("result=CONNECTED\n")
    assert(not link.session.connected and panel().message.value:find("重新加入"))
    feed("authority=migrated\n")
    assert(link.session.connected and link.session.seat=="join")
    assert(hasText(panel().canvas,"房主") and panel().message.value:find("移交"))
    assert(link.session.pickupHistory==pickups and pickups.progress==42 and link.hostKills.progress)
    feed("authority=grace\n",{"world|host|T1 2 killreset 8"})
    assert(link.session.pickupHistory==pickups and pickups.progress==42)
    feed("seat=host\n",{roster[1]})
    teamCount(1)
    assert(not panel().actions.teleport and not hasText(panel().canvas,"自己 · 房主"))
    feed("room_retained=1\nstatus=hosting\n")
    assert(not panel().actions.teleport)
    feed("authority=migrated\n")
    assert(hasText(panel().canvas,"自己 · 房主") and panel().actions.teleport.button:GetIsEnabled())
    assert(panel().message.value:find("接任"))
    now=now+6
    refresh()
    assert(not panel().message.value:find("接任"))
    feed("status=playing\nresult=CONNECTED\n",{roster[2]})
    feed("peer_disconnected=peer_left\nroom_retained=1\nstatus=hosting\n")
    teamCount(1)
    assert(panel().actions.teleport.button:GetIsEnabled() and hasText(panel().canvas,"自己 · 房主"))
    feed("session_ended=voluntary\nstatus=select_room\n")
end
print("Team roster PASS: distinct active members, self, legacy send failure, host handoff and campaign retention")
do
    feed("preference=classic|4\nseat=3\n"..room(2).."status=playing\nresult=CONNECTED\n",
        {info("host",1,"classic|4"),info("3",3,"classic|4")})
    local current=link.session
    current.pickupHistory.progress=31
    feed("authority=offline\n", {"world|host|T1 3 killreset 6","world|host|T1 3 killreset 5"})
    assert(current.pickupHistory.progress==31)
    feed("authority=rejoining\n")
    feed("authority=restored\n",{info("host",1,"menu|0")})
    assert(current==link.session and current.killRound==6 and not next(current.pickupHistory),"dropped deferred host reset")
    current.pickupHistory.progress=17
    feed("authority=grace\n",{"world|host|T1 3 killreset 7"})
    feed("authority=restored\n",{info("host",5,"menu|0")})
    assert(current.killRound==6 and current.pickupHistory.progress==17,"accepted reset from replaced owner")
    feed("authority=grace\n",{"world|host|T1 3 killreset 8"})
    feed("authority=restored\n")
    assert(current.killRound==8 and not next(current.pickupHistory))
    feed("authority=offline\n")
    routes.rejectMatch=true
    assert(not link.command("matched"))
    current.level=0
    local function sentMatches()
        local n=0
        for _,cmd in ipairs(commands) do if cmd=="matched" then n=n+1 end end
        return n
    end
    local attempts=sentMatches()
    now=now+1
    tick()
    assert(sentMatches()==attempts)
    feed("authority=restored\n")
    routes.rejectMatch=false
    now=now+1
    tick()
    assert(sentMatches()==attempts+2,"missing matched retry")
    feed("preference=classic|0\n")
    now=now+1
    tick()
    assert(current==link.session and current.level==0 and current.initialLevel==0 and sentMatches()==attempts+2)
    feed("authority=grace\n",{"world|host|T1 3 killreset 9"})
    routes.rejectMatch=true
    assert(not link.command("matched"))
    routes.rejectMatch=false
    attempts=sentMatches()
    feed("session_ended=voluntary\nstatus=select_room\n")
    now=now+1
    feed("preference=classic|4\nseat=3\n"..room(2).."status=playing\nresult=CONNECTED\n",
        {info("host",5,"classic|4"),info("3",3,"classic|4")})
    assert(link.session~=current and not link.session.killRound and sentMatches()==attempts)
    feed("session_ended=voluntary\nstatus=select_room\n")
end
print("Recovery PASS: delayed campaign reset, replaced owner, rejected match retry and new visit")
do
    local function climbRoom(count)
        return (room(count):gsub("|public|","|public|collision|"))
    end
    local function connect(role, members)
        feed("preference=classic|0\nseat="..role.."\n"..climbRoom(2).."status=playing\nresult=CONNECTED\n",members)
        return assert(link.session.progress.climb)
    end
    local leave="session_ended=voluntary\nstatus=select_room\n"
    local solver=info("join",2,"classic|3")
    local bridge=connect("host",{roster[1],solver})
    feed("",{"world|join|T1 1 climb 1 59"})
    assert(bridge.flags==59)
    feed("",{info("join",2,"menu|0"),info("join",2,"loading|0"),solver,"world|join|T1 1 climb 1 59"})
    assert(not bridge.flags,"missed all-away between two visits in one frame")
    feed("",{info("host",1,"classic|3")})
    feed("peer_disconnected=peer_left\n"..climbRoom(1).."room_retained=1\nstatus=hosting\n",
        {"world|join|T1 1 climb 2 59"})
    assert(link.session.progress.climb==bridge and bridge.flags==59,"lost last queued report on departure")
    assert(not bridge.receive(link.session,link.seats,"join","T1 1 climb 2 59"))
    feed(leave)
    bridge=connect("host",{roster[1],solver})
    feed("",{"world|join|T1 1 climb 1 59"})
    feed("authority=grace\n",{info("join",2,"menu|0"),info("join",2,"loading|0"),solver})
    assert(bridge.flags==59 and bridge.waiting,"old bridge usable before owner confirmation")
    feed("authority=restored\n")
    assert(not bridge.flags and commands[#commands]=="world|T1 2 climb 2 open","missed departure during host check")
    feed(leave)
    bridge=connect("join",{roster[1],solver})
    feed("",{"world|host|T1 2 climb 1 59"})
    feed("authority=grace\n",{info("join",2,"menu|0"),"world|host|T1 2 climb 2 open",solver})
    assert(bridge.waiting)
    feed("seat=host\nauthority=migrated\n",{"clear|all",info("host",2,"classic|3")})
    assert(link.session.progress.climb==bridge and not bridge.flags,"promoted a stale guest copy")
    feed(leave)
    bridge=connect("join",{roster[1],solver})
    assert(not bridge.flags)
    feed("",{"world|host|T1 2 climb 1 59"})
    feed("authority=grace\n",{"world|host|T1 2 climb 2 open"})
    assert(bridge.flags==59)
    feed("authority=restored\n")
    assert(not bridge.flags)
    feed("",{"world|host|T1 2 climb 2 59"})
    feed("authority=grace\n",{"world|host|T1 2 climb 3 open"})
    feed("authority=restored\n",{info("host",3,"classic|3"),"world|host|T1 2 climb 2 open"})
    assert(bridge.flags==59 and commands[#commands]=="world|T1 1 climb 2 59","lost sole copy on handoff")
    feed(leave)
    print("PASS Climb room: same-frame reentry, departure drain, deferred clear, owner migration")
end
do
    local leave="session_ended=voluntary\nstatus=select_room\n"
    local begin="preference=classic|0\nseat=host\n"
    local play="status=playing\nresult=CONNECTED\n"
    local host, solver = info("host",1,"classic|5"), info("join",2,"classic|5")
    feed(begin..room(2)..play,{host,solver})
    local progress=link.session.progress
    assert(not progress.climb and progress.breathe1 and progress.breathe2)
    feed("",{"world|join|T1 1 breathe1 1 21","world|join|T1 1 breathe2 1 468"})
    assert(progress.breathe1.flags==21 and progress.breathe2.flags==468)
    feed("",{info("join",2,"classic|3"),info("host",1,"loading|0"),host})
    assert(progress.breathe1.flags==21 and progress.breathe2.flags==468)
    feed("",{info("host",1,"menu|0"),solver,"world|join|T1 1 breathe1 1 21"})
    assert(not progress.breathe1.flags and not progress.breathe2.flags)
    feed("",{"world|join|T1 1 breathe2 2 468"})
    assert(progress.breathe2.flags==468 and not progress.breathe1.flags)
    feed(leave)
    feed(begin..room(2,"0|1")..play,{host,solver})
    assert(not link.session.progress.breathe1 and not link.session.progress.breathe2)
    feed(leave)
    feed(begin..room(2)..play,{host,solver})
    assert(not link.session.progress.breathe2.flags)
    feed(leave)
    print("PASS Breathe room: both groups, loading, same-frame reentry, disabled consoles, new room")
end
do
    local leave="session_ended=voluntary\nstatus=select_room\n"
    local begin="preference=classic|0\nseat=join\n"
    local play="status=playing\nresult=CONNECTED\n"
    local menu, here=info("join",2,"menu|0"), info("join",2,"classic|6")
    for _,first in ipairs({menu,here}) do
        feed(begin..room(2)..play,{roster[1],first})
        feed("",{here})
        local record=link.session.progress.road2
        record.collect(128) -- The initial host snapshot is still in flight.
        feed("",{menu,"world|host|T1 2 road2 2 open",info("join",2,"loading|0"),here})
        assert(not record.flags,"previous pickup returned after everyone left")
        feed("",{"world|host|T1 2 road2 2 1"})
        assert(record.flags==1 and not record.waiting,"first pickup of the new visit missing")
        feed(leave)
    end
    -- While authority is uncertain, only snapshots received after the last
    -- confirmed departure can apply to a new visit.
    for _,variant in ipairs({"heldOnly","local","next","stays"}) do
        local host=info("host",1,"classic|6")
        feed(begin..room(2)..play,{host,here})
        local record=link.session.progress.road2
        if variant=="local" then record.collect(2) end
        feed("authority=grace\n",{"world|host|T1 2 road2 1 128",variant=="stays" and host or roster[1],menu})
        for _=1,3 do feed("") end
        feed("",{info("join",2,"loading|0"),here})
        if variant=="next" then feed("",{"world|host|T1 2 road2 2 1"}) end
        feed("authority=restored\n")
        local expected=({next=1,stays=128})[variant]
        assert(record.flags==expected,"stale deferred pickup: "..variant)
        if not expected then
            feed("",{"world|host|T1 2 road2 2 open"})
            assert(not record.flags)
        end
        feed(leave)
    end
    feed(begin..room(2)..play,{info("host",1,"classic|6"),menu})
    feed("",{here})
    local road=link.session.progress.road2
    road.collect(128)
    feed("authority=grace\n",{info("join",2,"loading|0"),here})
    feed("seat=host\nauthority=migrated\n",{"clear|all",info("host",2,"classic|6"),info("join",3,"classic|6")})
    assert(link.session.progress.road2==road and road.flags==128 and not road.waiting,"handoff lost unconfirmed pickup")
    feed(leave)
    feed(begin..room(2,"1|0")..play,{roster[1],here})
    local progress=link.session.progress
    assert(not progress.road1 and not progress.road2 and not progress.reign1)
    feed(leave)
    print("PASS Pickup room: late first snapshot, same-frame reentry, handoff and disabled sharing")
end
for _,tags in ipairs({"timeball|countdown|","countdown|panel|","timeball|timeball|","unknown|"}) do
    local ok,reason=pcall(feed,(raceList:gsub("|public|","|public|"..tags)))
    assert(not ok and reason:find("Invalid Steam lobby rules",1,true),tags)
end
print("Room rules PASS: mode grids, hidden inputs, saved choices, countdown/timeballs, ordered tags, legacy rooms, temporary mode changes, stale selections")
print("Room UI PASS: browse, switch, password, stale room, follow, Build, local unlock, native modes, roster and leave")

-- Exercise the real settings widget builder on both native tab bar layouts.
local function checkNativeSettings(legacy)
    local clock, logs, restore, hovered, failBuild = 0, {}
    local m = {}
    local mt = {__index=function(obj, key) return m[key] or meta.__index(obj, key) end}
    local function node(fields)
        local w = widget(fields)
        w.children = {}
        return setmetatable(w, mt)
    end
    function m:IsValid() return not self.invalid end
    function m:IsVisible() return self.visibility~=1 and self.visibility~=2 end
    function m:SetStyle(style) self.WidgetStyle=style end
    function m:GetClass() return self end
    function m:GetParent() return self.parent end
    function m:GetChildAt(i) return self.children[i+1] end
    function m:GetChildrenCount() return #self.children end
    function m:GetChildIndex(child)
        for i,w in ipairs(self.children) do if w==child then return i-1 end end
        return -1
    end
    function m:IsA() return self.WidthOverride~=nil end
    function m:HasChild(w) return w.parent==self end
    function m:IsHovered() return self==hovered end
    function m:GetRenderOpacity() return self.opacity or 1 end
    function m:SetRenderOpacity(value) if not self.stuck then self.opacity=value end end
    function m:SetWidthOverride(value) self.WidthOverride=value end
    function m:SetState(value, _, commit)
        if failBuild then error("injected initialization failure") end
        self.State=value
        if commit then self.TmpState=value end
    end
    function m:SetStateAndPlaySound(value) self.State=value end
    function m:HideInstant() self.visibility,self.opacity=1,0 end
    function m:Key_GetDisplayName(key) return key.KeyName:ToString() end
    function m:Create()
        return node({WidgetTree=node(),BtnOption=node(),TxtTitle=node(),TxtOption=node(),
            TxtOptionOne=node(),TxtOptionTwo=node(),TxtPrime=node(),TxtAlt=node(),
            TextColorNone={},TextColorNormal={}})
    end
    function m:AddChild(child)
        self.children[#self.children+1]=child
        child.parent,child.Slot=self,node({Padding={Left=0,Right=0}})
        return child.Slot
    end
    function m:RemoveFromParent()
        if self.parent then
            table.remove(self.parent.children,self.parent:GetChildIndex(self)+1)
            self.parent=nil
        end
    end
    m.AddChildToCanvas,m.AddChildToHorizontalBox=m.AddChild,m.AddChild
    m.AddChildToVerticalBox,m.SetContent=m.AddChild,m.AddChild
    m.GetAnchors,m.GetOffsets,m.Init,m.UpdateOptions=noop,noop,noop,noop
    m.LoadBindings,m.AnyOptionChange,m.OnOptionChange=noop,noop,noop

    local bar,canvas,right,dialog=node(),node(),node(),node({visibility=1})
    local win=node({CanvasGroups=canvas,PanelKeyBinding=node({visibility=1}),WidgetTree=node(),
        PanelSubKeyBindings=node({KeySelectorList={},OptAttack=node()}),SubPanelsList={},RtxtNext=node()})
    bar:AddChild(node())
    for i,name in ipairs({"Gameplay","Video","Audio","Controls"}) do
        local page=node({WidgetTree=node({RootWidget=node()}),OptSubtitles=node(),OptLanguage=node()})
        canvas:AddChild(page)
        local btn=node()
        btn:AddChild(node())
        if legacy then
            local size=node({WidthOverride=100})
            size:AddChild(btn)
            bar:AddChild(size)
        else
            bar:AddChild(btn)
        end
        win["PanelSub"..name],win["Btn"..name]=page,btn
        win.SubPanelsList[i]={Panel=page,Button=btn,Parent=win}
    end
    bar:AddChild(right)
    right:AddChild(win.RtxtNext)
    win.ActiveStyle={Normal={ResourceObject=node()}}
    win.NormalStyle={Normal={ResourceObject=node()}}
    local function selectPage(index)
        win.ActiveIndex=index-1
        for i,entry in ipairs(win.SubPanelsList) do
            entry.Button:SetStyle(i==index and win.ActiveStyle or win.NormalStyle)
            entry.Panel.visibility=i==index and 0 or 1
            entry.Panel.opacity=i==index and 1 or 0
        end
    end
    function win:PrevTab() selectPage((self.ActiveIndex-1)%5+1) end
    function win:NextTab() selectPage((self.ActiveIndex+1)%5+1) end
    function win:Controls()
        if self.prompt then dialog.visibility=0 else selectPage(4) end
    end
    local sandbox=setmetatable({
        StaticConstructObject=function() return node() end, StaticFindObject=function() return node() end,
        FString=function(v) return v end, os={clock=function() return clock end},
        RegisterHook=function(_,fn) restore=fn end,
        FindFirstOf=function(kind) return kind=="BP_PanelSettings_C" and win or dialog end,
    },{__index=env})
    local live,_,profile=preferences("native-ui-"..tostring(legacy))
    local make=assert(loadfile(scriptRoot.."native_settings.lua","t",sandbox))()
    local ui=make(function(w) return w and w:IsValid() end,live,profile,function(ok) assert(ok) end,
        function(s) logs[#logs+1]=s end)
    local owner={Settings=function() win.visibility=0 selectPage(1) end}
    failBuild=true
    ui.show(owner)
    assert(not ui.open and #win.SubPanelsList==4 and #bar.children==6 and #canvas.children==4)
    if legacy then assert(bar:GetChildAt(1).WidthOverride==100,"failed build resized stock buttons") end
    failBuild=false
    clock=clock+1.1
    ui.update()
    assert(ui.open and #win.SubPanelsList==5 and win.ActiveIndex==4,"lobby retry stopped on the first tab")
    selectPage(1)
    ui.update()
    local tab=win.SubPanelsList[5].Button
    local function panel5() return win.SubPanelsList[5].Panel end
    local function root() return panel5().WidgetTree.RootWidget end
    root().visibility=4
    hovered=tab
    ui.input("click")
    assert(win.ActiveIndex==4 and root():GetRenderOpacity()==1)
    win.PanelSubGameplay.visibility=0
    ui.update()
    assert(root().opacity==1 and win.PanelSubGameplay.WidgetTree.RootWidget.opacity==0,"overlap hid selected tab")
    for _,mode in ipairs({3,4}) do
        panel5().visibility=mode
        root().opacity=0
        ui.update()
        assert(root().opacity==1 and root().visibility==4,"renderable fifth tab stayed transparent")
    end
    selectPage(5)
    panel5().opacity=0
    ui.update()
    assert(panel5().opacity==0,"native fade interrupted")
    clock=clock+0.15
    panel5().opacity=0.45
    ui.update()
    assert(panel5().opacity==0.45)
    clock=clock+0.8
    ui.update()
    assert(panel5().opacity==1,"stalled outer fade")
    ui.input("next")
    local chat=root():GetChildAt(#profile.options)
    chat.BindingPrimeKey={KeyName=text("T")}
    ui.update()
    local old=panel5()
    table.remove(root().children,1)
    clock=clock+1
    ui.update()
    assert(panel5()~=old and not old.parent and panel5().parent==canvas and root().opacity==1)
    assert(#win.SubPanelsList==5 and win.SubPanelsList[5].Button==tab and #bar.children==7 and #canvas.children==5)
    if legacy then assert(bar:GetChildAt(1).WidthOverride==80) end
    local rows=panel5().OptionList
    assert(rows[7].State==1 and rows[7].TmpState==0 and not live.outline and live.chatKey=="U")
    for _,w in ipairs(rows) do w.TmpState=w.State end
    ui.update()
    assert(live.outline and live.chatKey=="T","rebuild lost key or option changes")
    restore({get=function() return node({name="Prompt_2"}) end})
    assert(rows[7].State==0)
    for _,w in ipairs(rows) do w.State=w.TmpState end
    ui.update()
    assert(live.outline and root():GetChildAt(#profile.options).BindingPrimeKey.KeyName:ToString()=="T")
    selectPage(2)
    panel5().visibility=3
    ui.update()
    assert(win.PanelSubVideo.WidgetTree.RootWidget.opacity==1 and root().opacity==0)
    win.prompt=true
    ui.input("click")
    ui.update()
    assert(win.ActiveIndex==1 and dialog:IsVisible())
    dialog.visibility=1
    ui.update()
    assert(win.ActiveIndex==1)
    win.prompt=false
    ui.input("click")
    assert(win.ActiveIndex==4 and root().opacity==1)
    win:NextTab()
    ui.update()
    assert(win.ActiveIndex==0 and win.PanelSubGameplay.WidgetTree.RootWidget.opacity==1)
    win:PrevTab()
    ui.update()
    assert(root().opacity==1)
    local count=#logs
    for i=1,60 do
        root().opacity=0
        ui.update()
    end
    local messages=table.concat(logs)
    assert(#logs-count<=2 and messages:find("rebuild") and messages:find("opacity"))
    assert(messages:find("[NativeSettings] selected tab=5 source=style",1,true))
    local resource=win.ActiveStyle.Normal.ResourceObject
    win.ActiveStyle.Normal.ResourceObject=win.NormalStyle.Normal.ResourceObject
    selectPage(4)
    panel5().visibility=3
    ui.update()
    assert(root().opacity==0 and win.PanelSubControls.WidgetTree.RootWidget.opacity==1)
    win.ActiveStyle.Normal.ResourceObject=nil
    selectPage(5)
    panel5().visibility=4
    ui.update()
    assert(root().opacity==1)
    win.ActiveStyle.Normal.ResourceObject=resource

    -- A failed opacity setter must lead to a fresh panel. Defer rebuilding
    -- during key capture, then roll back a failed build and retry once.
    old=panel5()
    root().opacity,root().stuck=0,true
    clock=clock+1.1
    ui.update()
    clock=clock+0.8
    ui.update()
    assert(panel5()~=old and root().opacity==1)
    old=panel5()
    win.PanelKeyBinding.visibility=0
    old.WidgetTree.RootWidget=nil
    clock=clock+1.1
    ui.update()
    assert(panel5()==old)
    win.PanelKeyBinding.visibility=1
    failBuild=true
    ui.update()
    assert(panel5()==old and #canvas.children==5 and #bar.children==7)
    failBuild=false
    ui.update()
    assert(panel5()==old,"failed rebuild retried without backoff")
    selectPage(2)
    ui.update()
    assert(win.PanelSubVideo.WidgetTree.RootWidget.opacity==1,"rebuild backoff hid a stock tab")
    clock=clock+1.1
    ui.update()
    assert(panel5()~=old and win.SubPanelsList[5].Button==tab and not panel5():IsVisible())
    selectPage(5)
    ui.update()
    ui.input("prev")
    for _,w in ipairs(panel5().OptionList) do w.TmpState=w.State end
    root():GetChildAt(#profile.options).BindingPrimeKey={KeyName=text("Y")}
    panel5().WidgetTree.RootWidget=nil
    win.visibility=3
    ui.update()
    assert(not ui.open and live.animation==3 and live.chatKey=="Y","lost Apply during Back")
    ui.show(owner)
    assert(ui.open and win.ActiveIndex==4 and root().opacity==1 and #bar.children==7)
    assert(root():GetChildAt(#profile.options).BindingPrimeKey.KeyName:ToString()=="Y")

    local holder=bar:GetChildAt(5)
    tab:RemoveFromParent()
    tab.invalid=true
    clock=clock+1.1
    failBuild=true
    ui.update()
    failBuild=false
    clock=clock+1.1
    ui.update()
    local replacement=win.SubPanelsList[5].Button
    assert(replacement~=tab and replacement.WidgetStyle==win.ActiveStyle and #bar.children==7)
    if legacy then
        assert(bar:GetChildAt(5)==holder and holder:GetChildAt(0)==replacement and #holder.children==1)
        assert(bar:GetChildAt(1).WidthOverride==80,"lost button shrank stock tabs a second time")
    end

    local container=bar:GetChildAt(5)
    container:RemoveFromParent()
    clock=clock+1.1
    ui.update()
    assert(bar:GetChildAt(5)==container and #bar.children==7 and win.SubPanelsList[5].Button==replacement,
        "detached tab container was not restored")
    if legacy then assert(bar:GetChildAt(1).WidthOverride==80) end

    -- Closing while a lobby request is waiting must cancel the automatic jump.
    win.visibility=3
    ui.update()
    panel5().WidgetTree.RootWidget=nil
    failBuild=true
    ui.show(owner)
    assert(win.PanelSubGameplay.WidgetTree.RootWidget.opacity==1,"reopen hid Gameplay during failed rebuild")
    selectPage(2)
    clock=clock+0.4
    ui.update()
    assert(win.PanelSubVideo.WidgetTree.RootWidget.opacity==1,"reopen backoff hid Video")
    win.visibility=3
    ui.update()
    failBuild=false
    clock=clock+1.1
    owner:Settings()
    ui.update()
    assert(ui.open and win.ActiveIndex==0,"cancelled lobby request leaked into the next visit")

    win.visibility=1
    ui.update()
    ui.show({Settings=noop})
    owner:Settings()
    ui.update()
    assert(ui.open and win.ActiveIndex==4,"late window missed lobby selection")
    clock=clock+1.1
    old=panel5()
    for index=0,#profile.options+#profile.bindings-1 do
        root():GetChildAt(index).visibility=1
    end
    ui.update()
    assert(panel5()~=old and root():GetChildAt(0):IsVisible(),"empty list did not recover")
end
checkNativeSettings(false)
checkNativeSettings(true)
print("Native settings PASS: both tab bars, overlapping pages, fades, rebuild failures, retries, keys, apply/undo and navigation")
