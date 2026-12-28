-- Ghostrunner Multiplayer
-- Exercise the same widget lifecycle on all seats, including a failed teardown during map travel.
local now, failCreate, failRemove, failRender = 0, false, false, false
local focus, diagnostics, overlay = nil, {}, nil
local function noop() end
local function foreground() return true end
local methods = {}
local builds, texts, layouts, imports = 0, 0, 0, 0
local object = {__index = function(_, method)
    return methods[method] or (method:match("^Set") and noop)
end}
local function widget(kind)
    return setmetatable({Font={},text="",kind=kind,children={}}, object)
end
local function countWidget(kind)
    builds = builds + 1
    return widget(kind)
end
function methods:GetAddress() return self end
function methods:RemoveChildAt(i)
    assert(i==0)
    assert(not failRender, "render failed")
    return table.remove(self.children,i+1)~=nil
end
function methods:IsValid() return not self.invalid end
function methods:Create()
    if failCreate then return nil end
    local item = widget()
    item.WidgetTree = widget()
    return item
end
local viewport, dpi = {X=1280,Y=720}, 0.666
function methods:GetViewportSize() return viewport end
function methods:GetViewportScale() return dpi end
local chatSlot
function methods:AddChild(item)
    self.children[#self.children+1]=item
    item.Slot=widget()
    return item.Slot
end
methods.AddChildToHorizontalBox = methods.AddChild
methods.AddChildToCanvas = methods.AddChild
function methods:SetAnchors(anchors) self.anchors=anchors chatSlot=self end
function methods:SetAlignment(value) self.alignment=value end
function methods:SetPosition(value) self.position=value layouts=layouts+1 end
function methods:SetSize(value) self.size=value layouts=layouts+1 end
function methods:SetPadding(value) self.padding=value end
function methods:SetWidthOverride(value) self.width=value end
function methods:SetHeightOverride(value) self.height=value end
function methods:SetContent(value) self.content=value end
function methods:SetAutoWrapText(value) self.wrap=value end
function methods:SetBrushFromTexture(value) self.image=value.asset end
function methods:SetColorAndOpacity(value) self.color=value.SpecifiedColor end
function methods:SetBrushColor(value) self.color=value end
function methods:SetRenderTranslation(value) self.offset=value end
function methods:SetRenderOpacity(value) self.opacity=value end
function methods:SetRenderScale(value) self.scale=value end
function methods:SetToolTip(value) self.tip=value end
function methods:ForceLayoutPrepass()
    local label = assert(self.content)
    local width = 0
    for _,code in utf8.codes(label.text) do
        width = width + label.Font.Size * (code<128 and 0.65 or 1.3)
    end
    self.desired = {X=width,Y=label.Font.Size+4}
end
function methods:GetDesiredSize() return assert(self.desired) end
local function checkLayout(passive)
    local slot=chatSlot
    for _,point in ipairs({slot.anchors.Minimum,slot.anchors.Maximum,slot.alignment}) do
        assert(point.X==0 and point.Y==1)
    end
    assert(slot.position.X==36 and slot.position.Y==-248)
    assert(slot.size.X==(passive and 480 or 548) and slot.size.Y==(passive and 114 or 326))
    return overlay.WidgetTree.RootWidget.children[1]
end
function methods:ClearChildren() assert(not failRender,"render failed") self.children={} end
function methods:AddToViewport() self.onScreen=true overlay=self end
function methods:IsInViewport() return self.onScreen end
function methods:RemoveFromParent()
    assert(not failRemove,"remove failed")
    self.onScreen=false
end
function methods:SetVisibility(v) self.visible=v end
function methods:SetKeyboardFocus() focus=self end
function methods:HasKeyboardFocus() return focus==self end
function methods:HasFocusedDescendants() return self.childFocused end
function methods:SetInputMode_UIOnlyEx(_, input)
    if not input.rejectFocus then focus=input end
end
function methods:SetInputMode_GameOnly() focus=nil end
function methods:SetText(value) self.text=value texts=texts+1 end
function methods:GetText() return {ToString=function()return self.text end} end
function methods:GetWorld() return self end
methods.ScrollToEnd = noop

local pc, panel = widget(), widget()
local room = {widget=panel,canvas=widget(),width=936,scale=1}
panel:AddToViewport()
pc.bShowMouseCursor = false
local env = setmetatable({
    os={clock=function() return now end}, StaticFindObject=function(path)return widget(path:match("%.(%w+)$")) end,
    StaticConstructObject=function(class)return countWidget(class.kind) end,
    FindFirstOf=function()return pc end, FText=function(text)return text end,
    print=function(err) diagnostics[#diagnostics+1]=err end,
}, {__index=_G})
local create = assert(loadfile(scriptRoot .. "chat.lua","bt",env))()
local function uiTexture(world, name)
    assert(world==pc and name:match("^chat%-[%w%-]+$"))
    imports = imports+1
    local image = widget()
    image.asset=name
    return image
end
local function roomInfo() return "GR-C11374", "2 / 4" end
local function shorten(text, limit)
    local cut = utf8.offset(text,limit+1)
    if cut and cut<=#text then return text:sub(1,cut-1) .. "…" end
    return text
end
local function release(chat,room)
    chat.update(room,true)
    chat.update(room,true)
end
local function levelTitle(m) return m.mode .. "/" .. m.level end
for _,seat in ipairs({"host","join"}) do
    local out = {}
    local link = {members={},imeBusy=noop,chatForeground=foreground,chatKeyDown=noop,session={connected=true}}
    function link.command(command)
        if link.failSend then return false end
        out[#out+1]=command
        return true
    end
    local function badge(_, role)
        assert(role=="host" or role=="join")
        return widget()
    end
    local chat = create(link,{host={},join={}},noop,shorten,levelTitle,badge,uiTexture,roomInfo)
    assert(not chat.open(pc,room))
    chat.event("info|self|76561198000000001|9002517|menu|0|自己",seat)
    local addr = "info|peer|76561198000000002|9002517|"
    chat.event(addr.."classic|6|队友|B",seat)
    assert(link.members.peer.seat~=seat and link.members.peer.name=="队友|B")
    chat.event(addr.."loading|0|B",seat)
    chat.event(addr.."classic|6|B",seat)
    assert(#chat.history==2 and chat.history[2].text:find("classic/6",1,true))
    chat.event(addr.."expert|6|B",seat)
    failCreate=true
    assert(chat.open(pc,room)==false and not link.chatOpen)
    chat.update(false,true)
    failCreate=false
    assert(chat.open(pc,room))
    checkLayout()
    local input=focus
    input.text=string.rep("a",81)
    chat.send()
    assert(link.chatOpen and #out==0, "ASCII must also honor the 80-character limit")
    input.text=string.rep("𠀀",61)
    chat.send()
    assert(link.chatOpen and #out==0, "enforce the independent UTF-8 byte limit")
    input.text="一行\n二行"
    chat.send()
    assert(link.chatOpen and #out==0)
    input.text="\255"
    chat.send()
    assert(link.chatOpen and #out==0)
    input.text=string.rep("中",81)
    chat.send()
    assert(link.chatOpen and #out==0)
    input.text=string.rep("中",80)
    link.failSend=true
    chat.send()
    assert(link.chatOpen and #out==0 and #input.text==240)
    link.failSend=false
    failRemove,failRender=true,true
    assert(chat.send())
    release(chat,true)
    assert(not link.chatOpen and focus==panel and panel.visible==4)
    assert(not overlay.onScreen or overlay.visible==1, "old chat layer visible")
    assert(#chat.history==4 and out[1]=="chat|"..input.text)
    chat.send()
    assert(#out==1 and not pc.bShowMouseCursor)
    failRemove,failRender=false,false
    for i=1,56 do chat.event("chat|"..i.."|你好",seat) end
    assert(#chat.history==50 and chat.history[1].text=="7|你好")
    assert(chat.open(pc))
    checkLayout()
    local draft = focus
    draft.text = "中文草稿"
    local before = builds
    chat.event("chat|收到",seat)
    chat.update(false,true)
    assert(focus==draft and draft.text=="中文草稿" and builds==before, "reuse the expired player row at the history limit")
    focus=nil
    now=now+0.3
    draft.childFocused=true
    chat.update(false,true)
    assert(not focus, "do not reset a focused inner editor")
    draft.childFocused=false
    now=now+0.3
    chat.update(false,true)
    assert(focus==draft and draft.text=="中文草稿", "restore focus without clearing the draft")
    now=now+0.05
    chat.update(false,true)
    local events = {}
    link.gameplayLog=function(line) events[#events+1]=line end
    link.imeBusy=function() return true end
    local function advance(seconds)
        for i=1,math.floor(seconds*20) do
            now=now+0.05
            chat.update(false,true)
        end
    end
    focus=nil
    draft.childFocused=true
    advance(2)
    assert(not focus and builds==before and #events==0, "leave active IME composition alone")
    draft.childFocused=false
    advance(0.3)
    assert(not focus, "wait for a temporary IME focus change")
    link.chatForeground=noop
    advance(2)
    assert(not focus and #events==0, "do not focus a background window")
    link.chatForeground=foreground
    advance(0.3)
    assert(not focus, "background time must not count towards the IME timeout")
    advance(0.8)
    assert(focus==draft and draft.text=="中文草稿" and builds==before, "IME busy blocked focus recovery")
    assert(#events==2 and events[2]:find("restored") and not table.concat(events):find(draft.text,1,true))
    focus=nil
    draft.rejectFocus=true
    advance(3)
    assert(focus and focus~=draft and focus.text=="中文草稿" and builds==before+1,
        "replace only an unresponsive text box, preserving the draft")
    draft=focus
    draft.text=draft.text.."a"
    chat.send()
    assert(#out==1 and link.chatOpen and draft.text=="中文草稿a", "do not send a candidate after recovery")
    link.imeBusy=noop
    advance(0.3)
    draft.text="中文草稿"
    advance(0.1)
    link.imeBusy=foreground
    advance(3)
    assert(focus==draft, "a long composition alone must not reset the editor")
    chat.send()
    draft.text="中文草稿ni"
    advance(2)
    assert(focus==draft and #out==1, "new input cancels recovery after a candidate Enter")
    link.chatKeyDown=foreground
    draft.text="中文草稿nihao" -- Last keystroke and Enter between two editor polls.
    chat.send()
    advance(2)
    assert(focus==draft, "wait for Enter release")
    link.chatKeyDown=noop
    advance(2)
    assert(focus and focus~=draft and focus.text=="中文草稿nihao" and #out==1,
        "recover a focused editor when the IME never completes Enter")
    draft=focus
    advance(3)
    assert(focus==draft and builds==before+2, "one replacement per failed commit")
    link.imeBusy=noop
    draft.text="中文草稿"
    advance(0.3)
    link.imeBusy=foreground
    now=now+0.3
    chat.update(false,true)
    -- The IME can consume Enter or Escape before the deferred game callback.
    link.imeBusy=noop
    link.chatKeyDown=foreground
    draft.text="中文草稿abc"
    now=now+0.01
    chat.send()
    now=now+0.6
    chat.update(false,true)
    chat.send()
    assert(link.chatOpen and draft.text=="中文草稿abc" and #out==1, "held candidate Enter must not send")
    link.chatKeyDown=noop
    chat.update(false,true)
    draft.text="中文草稿abc继续编辑"
    assert(link.chatOpen and focus==draft and #out==1, "candidate key leaked into chat")
    now=now+0.25
    chat.cancel()
    release(chat,false)
    assert(not link.chatOpen and not focus)
    before = builds
    assert(chat.open(pc) and focus==draft and focus.text=="" and builds==before)
    focus.text="还在选词"
    link.imeBusy=function() return true end
    chat.cancel()
    assert(link.chatOpen, "first escape is for the IME")
    now=now+0.3
    chat.cancel()
    release(chat,false)
    assert(not link.chatOpen and not focus and #out==1, "second Escape must exit a stuck editor")
    link.imeBusy=noop
    assert(chat.open(pc) and focus.text=="")
    link.loading=true
    chat.close()
    assert(not overlay.onScreen)
    link.loading=false
    assert(chat.open(pc) and focus~=draft)
    failRender=true
    chat.event("chat|new",seat)
    chat.update(false,true)
    assert(not link.chatOpen and not focus and chat.history[50].text=="new")
    failRender=false
    assert(chat.open(pc))
    failRemove=true
    chat.event("clear|peer")
    failRemove=false
    assert(not overlay.onScreen or overlay.visible==1, "chat visible after disconnect")
    assert(not link.members.peer and link.members.self and not link.chatOpen and #chat.history==0)
    chat.event("chat|stale",seat)
    assert(#chat.history==0 and not pc.bShowMouseCursor)
    chat.event(addr.."menu|0|B",seat)
    assert(chat.open(pc))
    focus.text="   "
    chat.send()
    release(chat,false)
    assert(#out==1 and not link.chatOpen)
    chat.event("clear|all")
    assert(not next(link.members) and #chat.history==0)
end
-- A text service can settle a frame later than key-up. The next physical
-- Enter must send the edited text even within the previous debounce interval.
local function checkCommit(event, keyDown)
    local out = {}
    local link = {members={},imeBusy=foreground,chatForeground=foreground,chatKeyDown=foreground,session={connected=true}}
    function link.command(message)
        out[#out+1]=message
        return true
    end
    local chat=create(link,{host={},join={}},noop,shorten,levelTitle,widget,uiTexture,roomInfo)
    chat.event("info|host|1|6504569|menu|0|我","host")
    chat.event("info|join|2|6504569|menu|0|队友","host")
    assert(chat.open(pc))
    focus.text="abc"
    -- A deferred callback can arrive either before or after key-up.
    link.chatKeyDown=keyDown
    chat.send()
    assert(#out==0 and link.chatOpen and focus.text=="abc")
    link.chatKeyDown=noop
    now=now+0.06
    chat.update(false,true)
    link.imeBusy=noop
    now=now+0.035
    chat.update(false,true)
    link.chatKeyDown=foreground
    focus.text="abc1"
    assert(chat.send() and #out==1 and out[1]=="chat|abc1","second Enter was swallowed")
    chat.event(event,"host")
    link.session.connected=false
    chat.update(false,true)
    assert(link.chatOpen and focus and not link.members.peer, "disconnect leaked a held key")
    link.chatKeyDown=noop
    release(chat,false)
    assert(not link.chatOpen and not focus)
end
for _,event in ipairs({"clear|peer","clear|all","clear|join"}) do
    checkCommit(event,foreground)
    checkCommit(event,noop)
end
local seats = {"host", "join", "3", "4"}
local colors = {host={},join={},["3"]={},["4"]={}}
for i, seat in ipairs(seats) do
    local out, icons = {}, {}
    local link = {members={},imeBusy=noop,chatForeground=foreground,chatKeyDown=noop,seats={},session={seat=seat,connected=true}}
    function link.command(message)
        out[#out+1] = message
        return true
    end
    local function badge(_, role)
        assert(colors[role])
        icons[role] = true
        return widget()
    end
    local chat = create(link,colors,noop,shorten,levelTitle,badge,uiTexture,roomInfo)
    local function info(j, location)
        chat.event("info|" .. seats[j] .. "|7656119800000000" .. j .. "|9002517|" .. location .. "|队员|" .. j,seat)
    end
    for j=4,1,-1 do info(j,"classic|6") end
    assert(#chat.history==6 and link.members.self==link.seats[seat])
    assert(link.members.peer==link.seats[i==1 and "join" or "host"])
    for j, role in ipairs(seats) do
        local member = link.seats[role]
        assert(member.seat==role and member.id=="7656119800000000"..j and member.name=="队员|"..j)
        info(j,"loading|0")
        info(j,"classic|6")
    end
    assert(#chat.history==6, "same chapter repeated after loading")
    for _, role in ipairs(seats) do
        chat.event("chat|"..role.."|3|中文|消息",seat)
        if role~=seat then
            local last = chat.history[#chat.history]
            assert(last.seat==role and last.name==link.seats[role].name and last.text=="3|中文|消息")
        end
    end
    assert(#chat.history==9 and chat.open(pc,room))
    focus.text = " 一起走|好 "
    assert(chat.send() and out[1]=="chat|一起走|好" and chat.history[10].seat==seat)
    release(chat,true)
    assert(chat.open(pc,room))
    for _, role in ipairs(seats) do assert(icons[role]) end
    local draft = focus
    draft.text = "输入中"
    local leaving = link.members.peer.seat
    chat.event("clear|"..leaving,seat)
    assert(link.chatOpen and focus==draft and focus.text=="输入中" and not link.seats[leaving])
    assert(link.members.peer and link.members.peer.seat~=leaving)
    chat.event("chat|"..leaving.."|延迟消息",seat)
    assert(#chat.history==11 and chat.history[11].text:find("离开",1,true))
    chat.event("info|"..leaving.."|76561198000000009|9002517|killrun|3|新队员",seat)
    assert(#chat.history==13 and chat.history[13].text:find("killrun/3",1,true))
    for _, role in ipairs(seats) do
        if role~=seat then chat.event("clear|"..role,seat) end
    end
    assert(not link.chatOpen and not link.members.peer and link.members.self and focus==panel)
    chat.event("clear|all",seat)
    assert(not next(link.members) and not next(link.seats) and #chat.history==0)
end
assert(#diagnostics>0)
print("Room chat PASS: all four seats, legacy roles, UTF-8, draft retention, focus, send retry, history and seat reuse")

-- Inspect real widget slots and rendered content, including the two independent clocks.
local function at(canvas, kind, x, y, w, h)
    for _,item in ipairs(canvas.children) do
        local pos, size = item.Slot.position, item.Slot.size
        if item.kind==kind and pos.X==x and pos.Y==y and size.X==w and size.Y==h then
            return item
        end
    end
    error("missing "..kind.." "..w.."x"..h.." at "..x..","..y)
end
local function white(item)
    local color=item.color
    assert(color.R==0.905 and color.G==0.939 and color.B==0.982 and color.A==1)
end
local function assertBadge(row, name, size)
    local icon=row.children[1]
    local inset=(22-size)/2
    assert(icon.kind=="SizeBox" and icon.width==size and icon.height==size)
    assert(icon.content.image==name)
    local padding=icon.Slot.padding
    assert(padding.Left==inset and padding.Top==inset and padding.Right+inset+size==30)
end
local function chatHud()
    local problems = #diagnostics
    local link = {members={},imeBusy=noop,chatForeground=foreground,chatKeyDown=noop,session={connected=true}}
    local code, count, sent = "GR-C11374", "2 / 4"
    local function roomState() return code, count end
    local function badge(world, seat)
        assert(world==pc and colors[seat])
        imports=imports+1
        local image=widget()
        image.asset=seat
        return image
    end
    function link.command(value) sent=value return true end
    local chat=create(link,colors,noop,shorten,levelTitle,badge,uiTexture,roomState)
    local function event(line) return chat.event(line,"host") end
    local function update(time, motion)
        now=time
        chat.update(false,motion)
        assert(#diagnostics==problems,diagnostics[#diagnostics])
    end
    now=100
    overlay=nil
    assert(not event("info|host|1|1|menu|0|自己"))
    local join=event("info|join|2|1|classic|4|Runner")
    assert(join.seat=="join" and join.name=="Runner" and join.kind=="join" and join.action=="已加入房间")
    assert(not event("info|join|2|1|classic|4|Runner"))
    event("info|3|3|1|menu|0|Ghost")
    local leave=event("clear|3")
    assert(leave.seat=="3" and leave.name=="Ghost" and leave.kind=="leave" and leave.action=="已离开房间")
    assert(not event("clear|3"))
    update(100,true)
    assert(not overlay and #chat.history==4,"system events must not create a passive layer")
    event("chat|join|你好")
    update(100,true)
    local canvas=checkLayout(true)
    local latest=at(canvas,"CanvasPanel",0,80,480,34)
    local width=latest.children[1].Slot.size.X
    assert(width<480 and at(latest,"Image",0,0,width,34).image=="chat-strip-a")
    assert(at(latest,"Border",0,0,2,34).color==colors.join)
    assert(at(latest,"Image",12,7,20,20).image=="join")
    local name, body=latest.children[4].content, latest.children[5].content
    assert(name.text=="Runner" and name.color==colors.join and body.text=="你好")
    white(body)
    assert(latest.opacity==0 and latest.offset.X==-12)
    local startLayouts=layouts
    update(100.1,true)
    assert(math.abs(latest.opacity-0.875)<0.00001 and math.abs(latest.offset.X+1.5)<0.00001)
    update(100.2,true)
    assert(latest.opacity==1 and latest.offset.X==0 and layouts==startLayouts)
    local startBuilds, startTexts, startImports=builds,texts,imports
    assert(not event("info|join|2|1|classic|5|Runner"))
    update(105.9,true)
    assert(latest.opacity<0.13 and latest.opacity>0.12 and body.text=="你好")
    assert(builds==startBuilds and texts==startTexts and imports==startImports and layouts==startLayouts)
    link.settings = {reducedMotion=true}
    update(105.905,true)
    assert(latest.opacity==1 and latest.offset.X==0)
    link.settings.reducedMotion=false
    update(105.91,false)
    assert(latest.opacity==1 and latest.offset.X==0)
    update(106,false)
    assert(not overlay.onScreen,"a level event must not prolong a player message")
    for i=1,4 do
        now=110+i
        event("chat|join|消息"..i)
        event("info|join|2|1|classic|"..(i+5).."|Runner")
        update(now,false)
    end
    canvas=checkLayout(true)
    assert(#canvas.children==3)
    for i=1,3 do
        local strip=at(canvas,"CanvasPanel",0,(i-1)*40,480,34)
        assert(strip.opacity==1 and strip.children[5].content.text=="消息"..(i+1))
    end
    update(118,false)
    assert(canvas.children[3].visible==1 and canvas.children[2].visible==3 and canvas.children[1].visible==3)
    update(119,false)
    assert(canvas.children[2].visible==1 and canvas.children[1].visible==3)
    update(120,false)
    assert(not overlay.onScreen)
    local long=string.rep("中",80)
    event("chat|join|"..long)
    update(120,false)
    latest=checkLayout(true).children[1]
    local clipped=latest.children[5].content.text
    assert(utf8.len(clipped)<80 and clipped:sub(-3)=="…" and latest.children[1].Slot.size.X<=480)
    assert(chat.history[#chat.history].text==long)
    update(126,true)
    assert(not overlay.onScreen)
    assert(chat.open(pc))
    canvas=checkLayout()
    local draft=focus
    assert(at(canvas,"Image",0,0,548,326).image=="chat-panel-a")
    assert(at(canvas,"Image",18,13,15,15).image=="chat-icon-msg")
    assert(at(canvas,"TextBlock",42,9,84,24).text=="房间聊天")
    local roomLabel=at(canvas,"TextBlock",128,11,160,24)
    local roomBadge=at(canvas,"Border",126,10,164,22)
    assert(roomLabel.text=="GR-C11374 · 2 / 4" and roomBadge.color.B==1)
    local scroll=at(canvas,"ScrollBox",16,46,516,214)
    local rows=scroll.children
    assert(#rows==#chat.history)
    assertBadge(rows[1],"chat-icon-join",13)
    assertBadge(rows[2],"chat-icon-level",13)
    assertBadge(rows[4],"chat-icon-leave",13)
    local system=rows[1].children[2]
    assert(system.Font.Size==12 and system.color.R==0.212 and system.color.G==0.305 and system.color.B==0.421)
    assertBadge(rows[#rows],"join",22)
    local player=rows[#rows].children
    assert(player[2].text=="Runner" and player[2].color==colors.join and player[4].text:find("·",1,true))
    assert(player[5].wrap and player[5].WrappingPolicy==1 and player[5].text==long)
    white(player[5])
    local bg=at(canvas,"Border",16,274,516,40).color
    assert(bg.R==0.0037 and bg.G==0.0075 and bg.B==0.016 and bg.A==0.88)
    assert(at(canvas,"Border",16,274,516,1).color.B==1)
    assert(at(canvas,"Border",16,274,3,40).color==colors.host)
    assert(at(canvas,"Image",29,284,20,20).image=="host")
    assert(at(canvas,"EditableTextBox",55,275,392,38)==draft)
    local counter=at(canvas,"TextBlock",450,284,70,24)
    assert(counter.text=="0 / 80")
    code,count=nil,nil
    draft.text="中A𠀀"
    link.imeBusy=foreground
    update(126.3,true)
    assert(counter.text=="3 / 80" and roomLabel.visible==1 and roomBadge.visible==1)
    assert(focus==draft and draft.text=="中A𠀀" and canvas.opacity==1 and canvas.offset.X==0)
    code,count="GR-123456","3 / 4"
    link.imeBusy=noop
    draft.text=string.rep("𠀀",61)
    update(126.6,true)
    assert(counter.text=="61 / 80" and counter.color.R==1 and roomLabel.text=="GR-123456 · 3 / 4")
    assert(roomLabel.visible==3 and roomBadge.visible==3 and not chat.send() and not sent)
    draft.text=string.rep("a",81)
    update(126.7,true)
    assert(counter.text=="81 / 80" and counter.color.R==1 and not chat.send() and not sent)
    draft.text=string.rep("a",80)
    update(126.8,true)
    assert(counter.text=="80 / 80" and counter.color.R==0.292)
    startBuilds,startTexts,startImports,startLayouts=builds,texts,imports,layouts
    for i=1,2400 do update(126.8+i/240,true) end
    assert(builds==startBuilds and texts==startTexts and imports==startImports and layouts==startLayouts)
    assert(chat.send() and sent=="chat|"..draft.text)
    release(chat,false)
    update(136.9,false)
    assert(checkLayout(true).children[1].children[3].image=="host")
    link.loading=true
    update(137,false)
    assert(not overlay.onScreen and not link.chatOpen)
    link.loading=false
    update(137.1,false)
    assert(not overlay.onScreen,"travel must retire old player previews")
    viewport, dpi={X=480,Y=540},1
    assert(chat.open(pc) and focus~=draft)
    canvas=checkLayout()
    assert(canvas.scale.X==canvas.scale.Y and canvas.scale.X*548<=480-72 and canvas.scale.Y*326<=540-248)
    link.generation=2
    update(137.2,false)
    assert(not link.chatOpen and not overlay.onScreen and not focus)
    local oldCount = #chat.history
    event("clear|peer")
    assert(not link.members.peer and #chat.history==math.min(50,oldCount+1))
    local last = chat.history[#chat.history]
    assert(last.kind=="leave" and last.text=="Runner 已离开房间")
    assert(not event("clear|join") and last == chat.history[#chat.history])
    event("info|join|10|1|menu|0|新人")
    assert(chat.history[#chat.history-1] == last)
    event("info|3|11|1|menu|0|三号")
    event("info|4|12|1|menu|0|四号")
    event("clear|peer")
    for i, name in ipairs({"新人", "三号", "四号"}) do
        local record = chat.history[#chat.history-3+i]
        assert(record.kind=="leave" and record.text==name.." 已离开房间")
    end
    local finalLeave = chat.history[#chat.history]
    event("clear|join")
    event("clear|3")
    event("clear|4")
    event("clear|peer")
    assert(chat.history[#chat.history]==finalLeave and not link.members.peer)
    update(138,true)
    assert(not overlay.onScreen)
    event("clear|all")
    assert(#chat.history==0 and not link.members.self)
    viewport, dpi={X=1280,Y=720},0.666
end
chatHud()
print("Chat HUD PASS: silent events, three timed strips, live room, UTF-8 counter, IME, reduced motion, resize, travel and 2400 idle frames")
