-- Ghostrunner Multiplayer
-- Run with scriptRoot pointing at the package Scripts/ directory, including the final slash.
local scripts = assert(scriptRoot)
local root = assert(scripts:match("^(.*)Scripts/$"))
local hud, ui = root .. "Hud/", root .. "Ui/"
local created, imports, texts, lookups = 0, 0, 0, 0
local widgets, changes = 0, 0
local mock = {}
local dpi = 1
function mock:GetViewportScale()
    if dpi == "error" then error("viewport not ready") end
    return dpi
end
local function object(kind)
    local item = {kind = kind, children = {}, Font = {}}
    if kind == "Image" then item.Brush = {ImageSize = {X = 32, Y = 32}} end
    return setmetatable(item, {__index = mock})
end
function mock:IsValid() return not self.invalid end
function mock:GetAddress() return 7 end
function mock:K2_AttachToComponent(_, bone) return bone == "Head" end
function mock:AddComponentByClass()
    created = created + 1
    self.component = object("WidgetComponent")
    return self.component
end
function mock:Create()
    widgets = widgets + 1
    local widget = object("InGameHUD")
    widget.WidgetTree = object("WidgetTree")
    return widget
end
function mock:ImportFileAsTexture2D(_, path)
    imports = imports + 1
    return object(path)
end
function mock:AddChild(child)
    table.insert(self.children, child)
    child.Slot = object("Slot")
    return child.Slot
end
mock.AddChildToCanvas = mock.AddChild
mock.AddChildToHorizontalBox = mock.AddChild
mock.AddChildToVerticalBox = mock.AddChild
for _, property in ipairs({
    "Visibility", "Alignment", "Anchors", "AutoSize", "Padding", "VerticalAlignment", "HorizontalAlignment",
    "WidthOverride", "HeightOverride", "Content", "ColorAndOpacity", "ShadowColorAndOpacity", "ShadowOffset",
    "CollisionEnabled", "WidgetSpace", "Widget", "BrushFromTexture", "BrushColor", "ActiveWidget", "DrawSize", "Pivot",
    "Position", "Size", "ZOrder", "RenderTransformAngle", "Clipping", "Justification", "RenderTransformPivot",
    "AutoWrapText", "RenderOpacity", "RenderTranslation", "RenderScale", "Stretch", "StretchDirection",
}) do
    mock["Set" .. property] = function(self, value)
        changes = changes + 1
        self[property] = value
    end
end
function mock:SetText(value)
    texts = texts + 1
    self.text = value
end
local env = setmetatable({
    StaticFindObject = function(path)
        lookups = lookups + 1
        return object(path:match("%.([^%.]+)$"))
    end,
    StaticConstructObject = function(class)
        widgets = widgets + 1
        return object(class.kind)
    end,
    FText = function(text) return text end,
    print = function(line) assert(not line:find("Native teammate widget:", 1, true), line) end,
}, {__index = _G})
local create = assert(loadfile(scripts .. "teammate_native.lua", "bt", env))()
local function nativeTexture(world, path)
    return mock:ImportFileAsTexture2D(world, path)
end
local function srgbByte(linear)
    local value = linear <= 0.0031308 and 12.92 * linear or 1.055 * linear ^ (1 / 2.4) - 0.055
    return math.floor(value * 255 + 0.5)
end
local function labelColor(label)
    local color = label.ColorAndOpacity.SpecifiedColor
    assert(color.A == 1)
    return string.format("#%02X%02X%02X", srgbByte(color.R), srgbByte(color.G), srgbByte(color.B))
end
local function plateParts(component)
    local canvas = component.Widget.WidgetTree.RootWidget
    assert(canvas.kind == "CanvasPanel" and canvas.Visibility == 3)
    local stack = canvas.children[1]
    assert(stack.kind == "VerticalBox" and stack.Slot.AutoSize)
    for _, point in ipairs({stack.Slot.Anchors.Minimum, stack.Slot.Anchors.Maximum, stack.Slot.Alignment}) do
        assert(point.X == 0.5 and point.Y == 0.5, "off-center nameplate")
    end
    local strip, pointer = stack.children[1], stack.children[2]
    assert(strip.kind == "Overlay" and strip.Slot.HorizontalAlignment == 2)
    assert(pointer.kind == "SizeBox" and pointer.WidthOverride == 10 and pointer.HeightOverride == 6)
    assert(pointer.Slot.HorizontalAlignment == 2 and pointer.Slot.Padding.Top == 2)
    local bg, line, row = table.unpack(strip.children)
    assert(bg.Slot.HorizontalAlignment == 0 and bg.Slot.VerticalAlignment == 0)
    assert(line.Slot.HorizontalAlignment == 0 and line.Slot.VerticalAlignment == 3 and line.HeightOverride == 2)
    assert(row.kind == "HorizontalBox" and row.Slot.HorizontalAlignment == 2 and row.Slot.VerticalAlignment == 2)
    local pad = row.Slot.Padding
    assert(pad.Left == 18 and pad.Top == 4 and pad.Right == 18 and pad.Bottom == 5)
    return row, bg, line.Content, pointer.Content
end

local function checkTint(block, r, g, b, a)
    local color = block.ColorAndOpacity.SpecifiedColor
    assert(block.ColorAndOpacity.ColorUseRule == 0)
    assert(color.R == r and color.G == g and color.B == b and color.A == a, "incorrect N1 linear tint")
end

local function checkImage(switcher, path)
    assert(switcher.kind == "WidgetSwitcher" and #switcher.children == 2)
    local image = switcher.ActiveWidget
    assert(image.BrushFromTexture.kind == path and not image.ColorAndOpacity, path)
end

for _, seat in ipairs({
    {"host", "join", 1, 0.784, 0.133}, {"join", "host", 1, 0.366, 0.133},
    {"3", "3", 0.27, 0.539, 1}, {"4", "4", 1, 0.235, 0.266},
}) do
    local folder = hud .. seat[2]
    local options = {icons = true, names = true, distance = true}
    local badge = create(folder, seat[1], options, nativeTexture)
    local actor, world, pc, rig = object("Actor"), object("World"), object("Controller"), object("Mesh")
    local frame, name = 0, "队友 Zéro"
    local function draw(cm, dead, dz)
        frame = frame + 1
        assert(badge.update(actor, world, pc, rig, "Head", name, cm, frame / 240, dead, dz))
    end
    local function idle(cm, dead, dz)
        local builds, objects, loads, writes, setters = created, widgets, imports, texts, changes
        for _ = 1, 2400 do draw(cm, dead, dz) end
        assert(created == builds and widgets == objects and imports == loads, "idle N1 build or texture churn")
        assert(texts == writes and changes == setters, "idle N1 text or property churn")
    end
    local before, loads, writes = created, imports, texts
    draw(400)
    assert(created == before + 1 and imports == loads + 8 and texts == writes + 3)
    local component = actor.component
    assert(component.Visibility and component.WidgetSpace == 1 and component.Pivot.X == 0.5)
    assert(component.DrawSize.X == 480 and component.DrawSize.Y == 52)
    assert(math.abs((component.Pivot.Y - 0.5) * 52 - 70) < 0.01, "N1 height at 4 m")
    local row, bg, line, pointer = plateParts(component)
    local square, player, sep, meters = table.unpack(row.children)
    local icon = square.Content
    local function checkStyle(dead)
        checkImage(bg, ui .. (dead and "nameplate-bg-dead-n1.png" or "nameplate-bg-n1.png"))
        checkImage(line, dead and ui .. "nameplate-line-dead-n1.png" or folder .. "/teammate-n1-line.png")
        checkImage(pointer, dead and ui .. "nameplate-ptr-dead-n1.png" or folder .. "/teammate-n1-ptr.png")
        checkImage(icon, folder .. (dead and "/teammate-n1-dead.png" or "/teammate-n1-hex.png"))
        local imageSize = bg.ActiveWidget.Brush.ImageSize
        assert(imageSize.X == 0 and imageSize.Y == 0, "background overrides N1 content size")
        if dead then
            checkTint(player, 0.753, 0.807, 0.871, 0.75)
            checkTint(meters, 1, 0.147, 0.178, 1)
        else
            checkTint(player, 0.938, 0.973, 1, 1)
            checkTint(meters, seat[3], seat[4], seat[5], 1)
        end
    end
    checkStyle(false)
    assert(square.WidthOverride == 20 and square.HeightOverride == 20 and square.Visibility == 3)
    assert(player.Font.Size == 14 and player.Slot.Padding.Left == 7 and player.text == name and player.Visibility == 3)
    assert(sep.Font.Size == 12 and sep.text == " · " and sep.Visibility == 3)
    assert(meters.Font.Size == 12 and meters.text == "4 m" and meters.Visibility == 3)
    checkTint(sep, 1, 1, 1, 0.35)
    for _, block in ipairs({player, sep, meters}) do
        local shadow = block.ShadowColorAndOpacity
        assert(block.ShadowOffset.X == 1 and block.ShadowOffset.Y == 1)
        assert(shadow.R == 0.004 and shadow.G == 0.006 and shadow.B == 0.01 and shadow.A == 0.94)
    end
    idle(400)
    name = "新昵称"
    draw(449)
    assert(player.text == name and texts == writes + 4)
    draw(450, true)
    assert(meters.text == "死亡 5m" and player.text == name)
    checkStyle(true)
    draw(1900)
    assert(player.Visibility == 3 and meters.text == "19 m")
    checkStyle(false)
    draw(1901, true)
    assert(player.Visibility == 3 and player.text == name and meters.text == "死亡 19m")
    checkStyle(true)
    assert((component.Pivot.Y - 0.5) * 52 > square.HeightOverride / 2)
    draw(2200, false, 300)
    assert(player.Visibility == 3 and meters.text == "22 m ↑" and component.Visibility)
    draw(2200, false, -300)
    assert(meters.text == "22 m ↓")
    draw(2200, false, -299)
    assert(meters.text == "22 m")
    draw(1701)
    assert(player.Visibility == 3 and meters.text == "17 m")
    draw(1700, false, 299)
    assert(player.Visibility == 3 and meters.text == "17 m" and imports == loads + 8)
    draw(0)
    assert(player.Visibility == 3 and meters.text == "0 m")
    draw(114)
    assert(component.Visibility and meters.text == "1 m")
    draw(3599)
    assert(player.Visibility == 3 and sep.Visibility == 3)
    local boundaryWrites = texts
    draw(3600)
    assert(player.Visibility == 1 and sep.Visibility == 1 and meters.text == "36 m")
    assert(square.WidthOverride == 18 and square.HeightOverride == 18 and meters.Slot.Padding.Left == 7)
    assert(texts == boundaryWrites, "compact transition rewrote unchanged distance")
    draw(3301)
    assert(player.Visibility == 1 and sep.Visibility == 1)
    draw(3300)
    assert(player.Visibility == 3 and sep.Visibility == 3 and square.WidthOverride == 20)
    draw(10000)
    assert(player.Visibility == 1 and meters.text == "100 m")
    name = "远处的队友"
    draw(100000, false, 300)
    assert(player.Visibility == 1 and player.text ~= name and meters.text == "1000 m ↑")
    idle(100000, false, 300)
    draw(100000, true, 300)
    assert(player.Visibility == 3 and sep.Visibility == 3 and player.text == name and meters.text == "死亡 1000m")
    assert(square.WidthOverride == 20 and square.HeightOverride == 20)
    checkStyle(true)
    idle(100000, true, -300)
    draw(100000)
    checkStyle(false)
    assert(player.Visibility == 1 and sep.Visibility == 1 and meters.text == "1000 m")
    assert(imports == loads + 8 and created == before + 1, "N1 variants rebuilt at range")

    name = "协作测试队员"
    draw(31000, true)
    assert(player.text == name and player.Visibility == 3 and meters.text == "死亡 310m")
    draw(31000)
    local farPivot = component.Pivot.Y
    assert(player.Visibility == 1 and meters.text == "310 m")
    options.hideFarNames = false
    draw(31000)
    assert(player.Visibility == 3 and sep.Visibility == 3 and player.text == name)
    assert(component.Pivot.Y == farPivot and component.DrawSize.Y == 52)
    idle(31000)
    options.names = false
    draw(31000)
    assert(player.Visibility == 1 and sep.Visibility == 1 and meters.Visibility == 3)
    options.names = true
    options.icons, options.distance = false, false
    draw(31000)
    assert(component.Visibility and player.Visibility == 3 and sep.Visibility == 1)
    options.hideFarNames = true
    draw(3400)
    assert(component.Visibility and player.Visibility == 3, "stale compact mode after toggling far names")
    draw(3600)
    assert(not component.Visibility, "compact name-only setting left a floating pointer")
    draw(3300)
    assert(component.Visibility and square.Visibility == 1 and player.Visibility == 3 and player.Slot.Padding.Left == 0)
    assert(meters.Visibility == 1 and sep.Visibility == 1)
    options.names = false
    draw(1500, true)
    assert(not component.Visibility, "all-disabled N1 still visible")
    options.distance = true
    draw(1500, true)
    assert(component.Visibility and player.Visibility == 1 and sep.Visibility == 1 and square.Visibility == 1)
    assert(meters.Visibility == 3 and meters.text == "死亡 15m" and meters.Slot.Padding.Left == 0)
    options.icons, options.distance = true, false
    draw(1500)
    assert(square.Visibility == 3 and meters.Visibility == 1 and sep.Visibility == 1 and player.Visibility == 1)
    options.names, options.distance = true, true
    draw(1500)
    assert(meters.text == "15 m" and player.Visibility == 3 and sep.Visibility == 3 and player.Slot.Padding.Left == 7)
    assert(not badge.update(actor, world, pc, nil, "Head", name, 100000, frame / 240, false))
    assert(not component.Visibility)
    assert(badge.update(actor, world, pc, rig, "Head", name, 100000, frame / 240, false, 0,
        function(raise) return raise == 45 end))
    assert(not component.Visibility, "native label duplicated the edge arrow")
    assert(badge.update(actor, world, pc, rig, "Head", name, 400, frame / 240, false, 0,
        function() return false, 85 end))
    assert(math.abs((component.Pivot.Y - 0.5) * 52 - 85) < 0.01, "ignored helmet clearance")
    draw(1901)
    assert(component.Visibility and player.Visibility == 3 and player.text == name)
    badge.clear()
    assert(not component.Visibility)
    component.invalid = true
    draw(100000)
    assert(created == before + 2 and actor.component.Visibility and imports == loads + 16)
    local rebuilt = plateParts(actor.component)
    assert(rebuilt.children[2].Visibility == 1 and rebuilt.children[4].text == "1000 m")
    draw(3300)
    local replacement = rebuilt.children[2]
    assert(replacement.Visibility == 3 and replacement.text == name, "missing text after widget replacement")
    for _, scale in ipairs({0.5994, 1.066667, 1.5, 2, 1}) do
        dpi = scale
        frame = frame + 61
        draw(400)
        local lift = (actor.component.Pivot.Y - 0.5) * 52
        assert(math.abs((lift - 63) * dpi - 7) < 0.01, "N1 pixel offset after resize")
    end
end
-- A failed preload must not reveal a half-built plate or reimport completed parts.
do
    local original = mock.ImportFileAsTexture2D
    local broken = ui .. "nameplate-bg-dead-n1.png"
    local seen, failure = {}, nil
    function mock:ImportFileAsTexture2D(world, path)
        if path == broken and not failure then
            failure = true
            return nil
        end
        assert(not seen[path], "duplicate N1 texture import " .. path)
        seen[path] = true
        return original(self, world, path)
    end
    local badge = create(hud .. "4", "4", nil, nativeTexture)
    local actor, world, pc, rig = object("Actor"), object("World"), object("Controller"), object("Mesh")
    local function draw(now)
        return badge.update(actor, world, pc, rig, "Head", "队友", 1500, now, true, 300)
    end
    local builds, loads = created, imports
    assert(not draw(0) and failure and not actor.component.Visibility)
    assert(imports > loads and imports < loads + 8)
    assert(not draw(0.49) and not actor.component.Visibility, "N1 ignored texture retry delay")
    assert(draw(0.50) and actor.component.Visibility and created == builds + 1 and imports == loads + 8)
    local _, bg = plateParts(actor.component)
    checkImage(bg, broken)
    mock.ImportFileAsTexture2D = original
end
print("N1 PASS: 4 seats, 2400 idle frames each near/far/down, 36/33 m hysteresis, settings, head pivot and texture retry")

local state = dofile(scripts .. "teammate_hud_state.lua")()
local view = {ready = true, scope = "level", peer = "peer_1", nickname = "加入方", resident = true}
local first = state.update(0, view)
assert(first.joined and first.toast.text.name == "加入方" and first.toast.text.action == "已进入当前关卡")
view.nickname = "Steam 真名"
local second = state.update(1, view)
assert(not second.joined and second.toast.text == first.toast.text and second.toast.text.name == "Steam 真名")
assert(not state.update(5, view).toast, "metadata refresh restarted the toast")
view.onscreen, view.distance = true, 1000
assert(state.update(6, view).mode == "name")
view.onscreen = false
assert(state.update(6.01, view).mode == "edge")
view.onscreen = true
assert(state.update(6.02, view).mode == "name")

-- Keep UMG's frame clock separate from the native widget build timer.
local camera, pc = object("Camera"), object("Controller")
pc.PlayerCameraManager = camera
local fov, cameraReads = 90, 0
function camera:GetCameraLocation()
    cameraReads = cameraReads + 1
    return {X=0, Y=0, Z=68}
end
function camera:GetCameraRotation() return {Pitch=0, Yaw=0, Roll=0} end
function camera:GetFOVAngle() return fov end
local viewport, hudNow = {X=2560,Y=1152}, 0
dpi = 1.25
local sizeReads, hudImports, soundLookups = 0, 0, 0
local canvas, active, failed, warning
function mock:GetWorld() return self end
function mock:GetViewportSize()
    sizeReads = sizeReads + 1
    return viewport
end
function mock:AddToViewport()
    assert(not active and self.Visibility == 3, "duplicate or interactive HUD")
    active, canvas = self, self.WidgetTree.RootWidget.children[1]
end
function mock:IsInViewport() return self == active end
function mock:RemoveFromParent()
    assert(self == active)
    active, canvas = nil, nil
end
function mock:ForceLayoutPrepass()
    local label, p = self.Content or self, self.Padding or {Left=0,Right=0,Top=0,Bottom=0}
    local width = 0
    for _, code in utf8.codes(label.text) do
        width = width + label.Font.Size * (code < 128 and 1 or 4/3)
    end
    self.desired = {X=width+p.Left+p.Right, Y=label.Font.Size+p.Top+p.Bottom}
end
function mock:GetDesiredSize() return assert(self.desired) end
local importer = object("Importer")
function importer:ImportFileAsTexture2D(_, path)
    hudImports = hudImports + 1
    if path:find("teammate-radar.png", 1, true) then
        if failed == "exception" then error("import failed") end
        if failed == "missing" then return nil end
    end
    return object(path)
end
local function hudTexture(world, path)
    local ok, texture = pcall(importer.ImportFileAsTexture2D, importer, world, path)
    if not ok or not texture then
        warning = path
        return nil
    end
    return texture
end
local hudEnv = setmetatable({
    os = {clock=function() return hudNow end},
    io = {open=function(path) error("unexpected HUD file: " .. path) end},
    FindFirstOf = function(kind)
        if kind == "SoundManager" then soundLookups = soundLookups + 1; return nil end
        if kind == "PlayerControllerOML" then return pc end
    end,
    StaticFindObject = function(path)
        if path == "/Script/Engine.Default__KismetRenderingLibrary" then return importer end
        return object(path:match("%.([^%.]+)$"))
    end,
    StaticConstructObject = function(class)
        if failed == "build" then error("HUD build failed") end
        local item = object(class.kind)
        if class.kind == "TextBlock" then
            function item:SetText(value) self.text, self.writes = value, (self.writes or 0)+1 end
        elseif class.kind == "Border" then
            function item:SetVisibility(value)
                if value == 1 then self.hides = (self.hides or 0)+1 end
                self.Visibility = value
            end
        end
        return item
    end,
    print = function(line)
        assert(line:find("viewport not ready",1,true) or line:find("HUD build failed",1,true), line)
        warning = line
    end,
}, {__index=env})
local colors = {
    host={R=1,G=0.67244316,B=0.00303527,A=1}, join={R=1,G=0.19461783,B=0.01032982,A=1},
    ["3"]={R=0.02842604,G=0.26225066,B=1,A=1}, ["4"]={R=1,G=0.04373503,B=0.06301002,A=1},
}
local seats = {"host","join","3","4"}
local newHud = assert(loadfile(scripts .. "teammate_umg.lua", "bt", hudEnv))()
local overlayFactory = assert(loadfile(scripts .. "teammate_overlay.lua", "bt", hudEnv))()
local screen = newHud("test", colors, seats, nil, nil, hudTexture)
local link = {session={seat="host"}}
local allNames = {names=true, icons=true, distance=true, edge=true, rally=true, hideFarNames=false}
local overlay = overlayFactory(screen, "4", allNames)
do
    local options = {names=true, distance=true, icons=true, hideFarNames=true}
    local label
    local fallback = overlayFactory({viewport=screen.viewport, set=function(_, data) label = data.marker.label end}, "4", options)
    local function sample(t, x, dead)
        fallback.update(pc, {x=x, y=0, z=0, action=dead and "death"}, {X=0,Y=0,Z=0}, t,
            function() return {kind="name", label="RunnerAlpha", distance="310 m"} end)
        return label
    end
    assert(sample(1, 31000) == "310 m" and sample(2, 3500) == "310 m" and sample(3, 3300) == "RunnerAlpha")
    assert(sample(4, 31000, true) == "RunnerAlpha")
    options.hideFarNames = false
    assert(sample(5, 31000) == "RunnerAlpha")
end
local function noticeCard(index)
    local ordered = {}
    for _, item in ipairs(canvas.children) do
        if item.Visibility == 3 and item.kind == "CanvasPanel" then
            ordered[#ordered+1] = item
        end
    end
    table.sort(ordered, function(a,b) return a.Slot.Position.Y < b.Slot.Position.Y end)
    return ordered[index]
end
local function visible(value, parent)
    if not canvas then return end
    for _, item in ipairs((parent or canvas).children) do
        if item.Visibility ~= 1 then
            if item.kind == "CanvasPanel" or item.kind == "ScaleBox" then
                local match = visible(value, item)
                if match then return match end
            elseif (item.Content and item.Content.text == value) or item.text == value
                    or (item.BrushFromTexture and item.BrushFromTexture.kind == value) then
                return item
            end
        end
    end
end
local function icon(folder, kind)
    return visible("test/Hud/" .. folder .. "/teammate-" .. kind .. ".png")
end
local function describe(_, onscreen)
    return {kind = onscreen and "name" or "arrow", label = onscreen and "队友" or nil, distance = "1 m"}
end
local function project(now, x, y, z, raise, ping, own)
    hudNow = now
    local edge = overlay.update(pc, {x=x, y=y, z=z}, {X=0, Y=0, Z=0}, now,
        describe, nil, ping, {X=x, Y=y, Z=z+78}, raise, own)
    screen.update(link)
    if edge and active then assert(visible("1 m") and not visible("队友"), "bad edge label") end
    return edge
end

-- Convert actual child slots back to pixels. Inspecting the outer canvas alone
-- misses the offset when only that canvas uses the viewport's Slate scale.
local function near(value, expected)
    assert(math.abs(value-expected) <= dpi*0.51, ("expected %.2f px, got %.2f px"):format(expected, value))
end
local function checkIcon(item, x, y, size)
    local slot = assert(item, "missing HUD icon").Slot
    near((slot.Position.X+slot.Size.X/2)*dpi, x)
    near((slot.Position.Y+slot.Size.Y/2)*dpi, y)
    near(slot.Size.X*dpi, size)
    near(slot.Size.Y*dpi, size)
    for _, axis in ipairs({"X","Y"}) do
        assert(slot.Position[axis] >= 0 and (slot.Position[axis]+slot.Size[axis])*dpi <= viewport[axis],
            "clipped HUD icon on " .. axis)
    end
end
local function uiScale()
    return math.max(0.9, math.min(viewport.Y/700, 1.8))
end
local function checkEdge(dx, dy)
    local ui = uiScale()
    local w, h = viewport.X, viewport.Y
    local x, y = w/2+dx*(w/2-11*ui), h/2+dy*(h/2-11*ui)
    checkIcon(icon("4","radar"), x, y, 18*ui)
    checkIcon(icon("4","icon"), x-dx*21*ui, y-dy*21*ui, 24*ui)
    local label = assert(visible("1 m")).Slot
    near((label.Position.X+label.Size.X*(1+dx)/2)*dpi, x-dx*38*ui)
    near((label.Position.Y+label.Size.Y*(1+dy)/2)*dpi, y-dy*38*ui)
end
assert(project(1, 100, 0, -83, 104), "missing nearby arrow below the screen")
checkEdge(0, 1)
assert(project(1.001, 100, 0, -83, 104), "lost arrow between updates")
assert(project(1.02, 10000, -9200, -10, 0), "missing left edge arrow")
checkEdge(-1, 0)
assert(not overlay.due(1.04), "remote edge was not throttled to 40 Hz")
assert(not project(1.05, 10000, 0, 0, 26) and not visible("队友"), "duplicate onscreen name")
assert(not visible("1 m") and not icon("4","radar") and not icon("4","icon"), "stale edge marker")
assert(not project(1.08, 10000, 0, -35, nil), "unexpected edge")
local fallback = assert(visible("队友"), "missing fallback name")
assert(labelColor(fallback.Content) == "#FF3B47")
near((fallback.Slot.Position.X+fallback.Slot.Size.X/2)*dpi, viewport.X/2)
near(fallback.Slot.Position.Y*dpi, viewport.Y/2-6*viewport.Y/700)

local function checkLayout()
    local w, h = viewport.X, viewport.Y
    local ui = uiScale()
    near(canvas.Slot.Size.X*dpi, w)
    near(canvas.Slot.Size.Y*dpi, h)
    checkEdge(1, 0)
    checkIcon(icon("4","rally"), w/2, h/2-15*ui, 34*ui)
    checkIcon(icon("join","rally"), w/4, h/2-15*ui, 34*ui)
    local ping = assert(visible("队友的会合点"))
    assert(labelColor(ping.Content) == "#FF3B47" and visible("自己的会合点"))
    near((ping.Slot.Position.X+ping.Slot.Size.X/2)*dpi, w/2)
    near(ping.Slot.Position.Y*dpi, h/2+4*ui)
    local toast = assert(noticeCard(1))
    near((toast.Slot.Position.X+toast.Slot.Size.X)*dpi, w-28*ui)
    near(toast.Slot.Position.Y*dpi, 0.22*h)
    local cardUi = ui*0.65
    near(toast.Slot.Size.X*dpi, 324*cardUi)
    near(toast.Slot.Size.Y*dpi, 58*cardUi)
    near(visible("已加入房间").Content.Font.Size*dpi, 11*cardUi)
    assert(soundLookups == 0 and not visible("队友"))
end
screen.notice("已加入房间")
local function refreshMarkers(now)
    assert(project(now, 10000, 9200, -10, 0, {x=1000,y=0,z=68,label="队友的会合点"},
        {x=1000,y=-500,z=68,label="自己的会合点"}))
end
refreshMarkers(1.12)
checkLayout()
for _, size in ipairs({
    {1600,900,1.5}, {1600,900,1}, {3200,1440,2}, {1024,576,0.75},
    {1280,1024,1}, {2560,1152,1.066667}, {3440,1440,1.333333}, {3840,2160,2},
}) do
    local previous = active
    viewport, dpi, hudNow = {X=size[1],Y=size[2]}, size[3], hudNow+0.3
    screen.update(link)
    assert(not previous:IsInViewport(), "old viewport survived resize")
    checkLayout()
    refreshMarkers(hudNow)
end
overlay.clear()
screen.update(link)
assert(not icon("4","radar") and not icon("4","rally") and not icon("join","rally") and visible("已加入房间"))
assert(not visible("队友的会合点") and not visible("自己的会合点") and not visible("1 m"))
hudNow = 6.13
screen.update(link)
assert(not visible("已加入房间"), "notice did not expire")
assert(project(6.2, 100, 0, 73, 0), "missing top arrow")
checkEdge(0, -1)

-- Ultrawide horizontal FOV is wider than the camera's nominal angle.
viewport, dpi, fov = {X=1920,Y=864}, 1, 85
function pc:ProjectWorldLocationToScreen(point, pixel, relative)
    assert(relative == false)
    if point.X < 0 then return false end
    assert(point.X == 500 and point.Z == 0)
    pixel.X, pixel.Y = 960+point.Y*724.125/432, 432
    return true
end
assert(not project(7, 500, 432, -78, 0, {x=500,y=432,z=0,label="会合点"}), "visible teammate became an arrow")
checkIcon(icon("4","rally"), 1684.125, 432-15*864/700, 34*864/700)
assert(not icon("4","radar"))
assert(project(7.05, 500, 864, -78, 0), "missed real offscreen target")
checkEdge(1, 0)
assert(project(7.1, -500, -432, -10, 0) and icon("4","radar"), "lost rear arrow when projection failed")
checkEdge(-1, 0)
pc.ProjectWorldLocationToScreen, fov = nil, 90
assert(project(7.15, 500, 700, -410, 0), "missing diagonal arrow")
local bottom = viewport.Y-11*uiScale()
checkIcon(icon("4","radar"), viewport.X/2+(bottom-viewport.Y/2)*700/400, bottom, 18*uiScale())
local distance, avatar = visible("1 m").Slot, icon("4","icon").Slot
assert(distance.Position.X+distance.Size.X < avatar.Position.X or
    distance.Position.Y+distance.Size.Y < avatar.Position.Y, "distance overlaps the diagonal marker")
assert(math.abs(icon("4","radar").RenderTransformAngle-90-math.deg(math.atan(400,700))) < 0.001)
local function distanceY(now, dy)
    assert(project(now, 500, 1000, -10-1000*dy/math.sqrt(1-dy*dy), 0))
    return visible("1 m").Slot.Position.Y
end
local before = distanceY(7.20, 0.299)
assert(math.abs(distanceY(7.25, 0.301)-before) < 5, "distance jumped at a diagonal")
assert(project(7.30, 500, 1000, 370, 0, {x=500,y=1000,z=448,label="会合点"}))
for _, kind in ipairs({"radar", "icon", "rally"}) do
    local slot = icon("4", kind).Slot
    assert(slot.Position.Y*dpi > viewport.Y*0.21, "upper-right marker covered the minimap: " .. kind)
end
-- A nameplate of a later seat must reserve space before earlier edge arrows are placed.
viewport, dpi = {X=1280,Y=960}, 0.888667
hudNow = 8
local neighbor = overlayFactory(screen,"join")
local function showNeighbor(now, height)
    hudNow = now
    assert(neighbor.update(pc, {x=500,y=1000,z=0}, {X=0,Y=0,Z=0}, now, describe,
        nil, nil, {X=500,Y=1000,Z=height or 68}, 0))
end
showNeighbor(8)
assert(not project(8, 500, 425, -10, 0))
local slot = assert(visible("1 m")).Slot
assert(slot.Position.Y*dpi >= 480+24*dpi or (slot.Position.Y+slot.Size.Y)*dpi <= 480-24*dpi,
    "distance covered a neighboring head plate")
local function neighborY(now, height)
    showNeighbor(now, height)
    screen.update(link)
    return icon("host","radar").Slot.Position.Y
end
local above = neighborY(8.04, 68.1)
assert(math.abs(neighborY(8.08, 67.9)-above) < 5, "arrow oscillated around a nameplate")
overlay.clear()
showNeighbor(8.12)
screen.update(link)
checkIcon(icon("host","radar"), 1280-11*uiScale(), 480, 18*uiScale())
-- A long fallback name can reach the edge even when its center is further in.
viewport, dpi = {X=1920,Y=1080}, 1
showNeighbor(8.45)
local longName = "超长昵称的队友测试赛博空间"
screen.set("4", {marker={kind="name",x=1719/1920,y=0.5,label=longName}})
screen.update(link)
local nameBox, distanceBox = visible(longName).Slot, visible("1 m").Slot
assert(distanceBox.Position.Y >= nameBox.Position.Y+nameBox.Size.Y or
    distanceBox.Position.Y+distanceBox.Size.Y <= nameBox.Position.Y, "arrow covered a long fallback name")
neighbor.clear()

-- Crossing the upper-right diagonal should follow the outline of the minimap.
viewport, dpi = {X=2560,Y=1152}, 1.066667
assert(project(8.8, 500, 1000, 432.01, 0))
local first = icon("4","radar").Slot.Position
assert(project(8.85, 500, 1000, 432.21, 0))
local second = icon("4","radar").Slot.Position
assert(math.abs(first.X-second.X)+math.abs(first.Y-second.Y) < 5, "arrow jumped across minimap")

for i, badScale in ipairs({"error", 0, false}) do
    dpi, warning = badScale or nil, nil
    assert(not project(10+i, 10000, -9200, 0, 26) and not icon("4","radar"), "invalid viewport scale")
    if badScale == "error" then assert(warning:find("viewport not ready",1,true)) end
    dpi = 1.5
    assert(project(10.55+i, 10000, -9200, 0, 26) and icon("4","radar"), "viewport scale did not recover")
end

-- UMG builds and texture imports can fail independently. Neither should be
-- cached permanently, retried every frame or leave an empty image visible.
for i, failure in ipairs({"build", "missing", "exception"}) do
    overlay.clear()
    screen.clear()
    local now = 14+2*i
    failed, warning = failure, nil
    assert(project(now, 10000, 9200, 0, 26) and warning and not icon("4","radar"))
    if failure == "build" then assert(not active)
    else assert(icon("4","icon"), "lost healthy icon during radar failure") end
    local attempts = hudImports
    failed = nil
    assert(project(now+0.5, 10000, 9200, 0, 26) and hudImports == attempts and not icon("4","radar"))
    if canvas then
        for _, item in ipairs(canvas.children) do
            assert(item.kind ~= "Image" or item.BrushFromTexture or item.Visibility == 1, "empty image visible")
        end
    end
    assert(project(now+1.01, 10000, 9200, 0, 26) and icon("4","radar"), "failed HUD retry: " .. failure)
end
hudNow = hudNow + 1.01
screen.update(link)
assert(not icon("4","radar") and not visible("1 m"), "stale frame")
screen.clear()
assert(not active)
function mock:GetPlayerController() error("controller not ready") end
link.world = object("World")
screen.notice("重试连接")
screen.update(link)
assert(visible("重试连接"), "room notice lost during controller fallback")
screen.clear()
link.world, mock.GetPlayerController = nil, nil
print("Round 7 UMG PASS: projected edges, ultrawide, DPI, resize, notices, pings, expiry and retry")

-- A missing card or badge must leave the text readable and the same widget alive.
do
    local started, attempts = hudNow, 0
    local function unavailable(world, path)
        attempts = attempts + 1
        if hudNow >= started+1 then return hudTexture(world, path) end
    end
    local cards = newHud("test", colors, seats, nil, nil, unavailable)
    cards.notice({kind="join",seat="join",name="Runner",action="已加入房间"})
    cards.update(link, false)
    local card = assert(noticeCard(1))
    assert(visible("Runner") and visible("已加入房间") and attempts == 2)
    for _, item in ipairs(card.children) do
        if item.kind == "Image" then assert(item.Visibility == 1, "empty notice image") end
    end
    hudNow = started+0.5
    cards.update(link, false)
    assert(attempts == 2 and noticeCard(1) == card)
    hudNow = started+1.01
    cards.update(link, false)
    assert(attempts == 4 and noticeCard(1) == card and icon("host", "icon"))
    assert(visible("test/Ui/notice-card-a.png") and visible("Runner"))
    cards.clear()
end

-- An unavailable seat cannot prevent the next minimap marker from updating.
do
    local panel = object("PanelMinimap")
    panel.WidgetTree = object("WidgetTree")
    panel.WidgetTree.RootWidget = object("CanvasPanel")
    function panel:IsVisible() return true end
    local minimap = setmetatable({FindAllOf=function() return {panel} end}, {__index=hudEnv})
    local attempts = 0
    local function radarTexture(world, path)
        if path:find("Hud/3/", 1, true) then
            attempts = attempts+1
            if attempts == 1 then return nil end
        end
        return hudTexture(world, path)
    end
    local radar = assert(loadfile(scripts.."radar.lua", "bt", minimap))()("test", radarTexture)
    local controller = object("PlayerController")
    function controller:GetControlRotation() return {Yaw=0} end
    local markers = panel.WidgetTree.RootWidget.children
    local poses = {["3"]={x=0,y=0,yaw=90}, ["4"]={x=10,y=20,yaw=75}}
    local function update(now) radar.update(pc,controller,{X=0,Y=0},poses,now) end
    update(0)
    assert(#markers == 1 and attempts == 1 and markers[1].RenderTransformAngle == 75)
    poses["4"].yaw = 80
    update(0.5)
    assert(#markers == 1 and attempts == 1 and markers[1].RenderTransformAngle == 80)
    update(1.01)
    assert(#markers == 2 and attempts == 2 and markers[2].RenderTransformAngle == 90)
    radar.clear(true)
end

do
    local options = {}
    local cards = newHud("test", colors, seats, options, nil, hudTexture)
    local started = hudNow
    cards.notice("加入方已加入房间", {kind="join", provisional=true, name="加入方", action="已加入房间"})
    cards.notice({kind="join",seat="join",name="Runner",action="已加入房间",context="2 号席位 · 当前人数 3 / 4"})
    cards.update(link)
    local firstCard = noticeCard(1)
    assert(firstCard and not noticeCard(2) and firstCard.RenderOpacity < 0.001)
    near(firstCard.RenderTranslation.X*dpi,18*0.65*uiScale())
    assert(visible("test/Ui/notice-card-a.png") and icon("host","icon") and visible("房间"))
    assert(labelColor(visible("Runner")) == "#FF7A1A" and visible("已加入房间"))
    assert(visible("2 号席位 · 当前人数 3 / 4"))
    local bar
    for _, item in ipairs(firstCard.children) do
        if item.RenderTransformPivot then bar = item end
    end
    assert(bar.RenderTransformPivot.X == 0 and bar.RenderTransformPivot.Y == 0.5)
    local initialImports = hudImports
    hudNow = started+0.11
    cards.update(link)
    assert(math.abs(firstCard.RenderOpacity-0.875)<0.001)
    hudNow = started+0.5
    local level = {kind="level",name="Ghost",action="已进入当前关卡",context="经典 · 攀登 · 延迟 24 ms"}
    cards.set("3", {toast=level})
    cards.update(link, false)
    local secondCard = noticeCard(2)
    assert(secondCard.RenderOpacity == 1 and secondCard.RenderTranslation.X == 0)
    near((secondCard.Slot.Position.Y-firstCard.Slot.Position.Y)*dpi,66*0.65*uiScale())
    assert(visible("同关") and visible("Ghost") and icon("3","icon") and visible(level.context))
    assert(hudImports == initialImports+2 and math.abs(bar.RenderScale.X-0.9)<0.001)
    level.name = "新名字"
    options.reducedMotion = true
    cards.set("3", {toast=level})
    cards.update(link)
    assert(visible(level.name) and not visible("Ghost") and not noticeCard(3))
    assert(secondCard.RenderOpacity == 1 and hudImports == initialImports+2)
    hudNow = started+1
    cards.notice({kind="disconnect",seat="4",name="RunnerAlpha",action="连接中断，正在恢复",context="4 号席位 · 正在尝试恢复连接"})
    cards.update(link)
    assert(not visible("Runner") and visible("异常") and visible(level.name) and not noticeCard(3))
    assert(icon("4","status-dead") and visible("test/Ui/notice-card-warn-a.png"))
    local name = assert(visible("RunnerAlpha"))
    assert(labelColor(name) == "#FF3B47" and name.Font.Size == math.floor(12*0.65*uiScale()/dpi+0.5))
    initialImports = hudImports
    local writes = name.writes
    for i=1,600 do
        hudNow = started+1+i/240
        cards.update(link)
    end
    assert(hudImports == initialImports and name.writes == writes)
    options.reducedMotion = false
    hudNow = started+5.89
    cards.update(link)
    assert(not noticeCard(2) and not visible(level.name))
    assert(math.abs(noticeCard(1).RenderOpacity-0.125)<0.001)
    hudNow = started+6
    cards.update(link)
    assert(not noticeCard(1))
    -- A later occupant of the same seat has a fresh lifetime, even with the same nickname.
    local arrival = {kind="join",seat="3",name="A",action="已加入房间",identity={}}
    cards.notice(arrival)
    cards.update(link)
    hudNow = hudNow + 4.9
    cards.notice({kind="join",seat="3",name="B",action="已加入房间",identity={}})
    hudNow = hudNow + 0.2
    cards.update(link)
    assert(visible("B") and not visible("A") and not noticeCard(2))
    cards.set("3", {toast={kind="level",name="B",action="已进入当前关卡"}})
    cards.update(link)
    assert(visible("同关"))
    cards.set("3", nil)
    cards.update(link)
    assert(not visible("同关") and visible("房间"))
    cards.set("3", {toast={kind="level",name="B",action="已进入当前关卡"}})
    cards.update(link)
    cards.clear()
    cards.update(link)
    assert(not visible("同关") and visible("房间"))
    cards.clearRoom()
    cards.update(link)
    assert(not noticeCard(1))
    cards.clear()
    print("HUD A PASS: two cards, colors, dedup, 5s, progress, motion and reduced motion")
end

do
    local originalViewport, originalDpi = viewport, dpi
    local cards = newHud("test", colors, seats, nil, nil, hudTexture)
    local action, detail = "连接中断，正在恢复", "1 号席位 · 正在尝试恢复连接"
    for _, size in ipairs({{1024,576,0.75}, {1920,1080,1}, {3440,1440,1.333333}, {3840,2160,2}}) do
        viewport, dpi, hudNow = {X=size[1],Y=size[2]}, size[3], hudNow+0.3
        for _, nickname in ipairs({"RunnerAlpha", "协作测试队员", "八个汉字完整显示"}) do
            cards.notice({kind="disconnect",seat="host",name=nickname,action=action,context=detail})
            cards.update(link, false)
            local card = assert(noticeCard(1))
            local name = assert(visible(nickname), "truncated nickname: "..nickname)
            local slots = {}
            for _, child in ipairs(card.children) do
                if child.kind == "ScaleBox" then
                    assert(child.Stretch == 2 and child.StretchDirection == 1)
                    slots[child.children[1].text] = child.Slot
                end
            end
            local title, context, tag = slots[action], slots[detail], slots["异常"]
            near(card.Slot.Size.X*dpi, 324*0.65*uiScale())
            near(card.Slot.Size.Y*dpi, 58*0.65*uiScale())
            local nameSlot = assert(slots[nickname], "nickname needs DPI-aware ScaleBox")
            assert(nameSlot.Size.X+0.01 >= name:GetDesiredSize().X)
            assert(nameSlot.Position.X+nameSlot.Size.X < title.Position.X)
            assert(title.Size.X > 0 and title.Position.X+title.Size.X < card.Slot.Size.X)
            assert(title.Position.Y+title.Size.Y <= context.Position.Y)
            assert(context.Position.X+context.Size.X < tag.Position.X and tag.Position.X+tag.Size.X < card.Slot.Size.X)
            assert(tag.Position.Y >= context.Position.Y and tag.Position.Y+tag.Size.Y < card.Slot.Size.Y)
        end
    end
    cards.clearRoom()
    cards.clear()
    viewport, dpi = originalViewport, originalDpi
    print("Recovery notice PASS: full English and Chinese names, 65% bounds and separate rows at four viewport scales")
end

-- A native badge may be hidden or deferred. The outline must remain independent.
do
    local options = {outline=false, edge=false}
    local draws, ends, queries, targets = 0, 0, 0, 0
    local blocked, fail, image = false, false, nil
    local mesh = object("PeerRig")
    local e = setmetatable({FName=function(value) return value end}, {__index=hudEnv})
    function e.dofile(path)
        assert(path=="test/Scripts/teammate_outline.lua")
        return assert(loadfile(scripts.."teammate_outline.lua","bt",e))()
    end
    function e.print(line)
        assert(line:find("Teammate outline",1,true),line)
        warning = line
    end
    local side, headZ, depth, focal = 0, 144, 500, 500
    function mesh:GetSocketLocation(bone)
        return {X=depth,Y=side,Z=bone=="Head" and headZ or 80}
    end
    local tilted, diagonal = false, false
    function mesh:GetSocketTransform(bone, space)
        assert(bone=="Head" and space==0)
        return {Translation=self:GetSocketLocation(bone), tilted=tilted}
    end
    function mock:TransformLocation(transform, offset)
        local p=transform.Translation
        if transform.tilted then
            return {X=p.X+offset.Z, Y=p.Y-offset.Y, Z=p.Z-offset.X}
        end
        if diagonal then
            local forward = offset.X / math.sqrt(2)
            return {X=p.X+forward, Y=p.Y-forward, Z=p.Z-offset.Y}
        end
        return {X=p.X+offset.Z, Y=p.Y+offset.X, Z=p.Z-offset.Y}
    end
    function pc:ProjectWorldLocationToScreen(pos,out)
        out.X = viewport.X/2 + pos.Y*focal/pos.X
        out.Y = viewport.Y/2 + (68-pos.Z)*focal/pos.X
        return pos.X>0
    end
    function mock:LineTraceSingle(controller,eye,pos)
        assert(controller==pc and eye.Z==68 and pos.X==depth)
        queries=queries+1
        return blocked
    end
    function importer:CreateRenderTarget2D()
        targets=targets+1
        return object("Target")
    end
    function mock:SetBrushResourceObject(rt) assert(rt.kind=="Target") image=self end
    function mock:SetZOrder(z) assert(z<0) end
    function importer:ClearRenderTarget2D() end
    function importer:BeginDrawCanvasToRenderTarget(_,_,draw)
        draws=draws+1
        draw.Canvas=self
    end
    function importer:K2_DrawPolygon(_,_,_,_,color)
        assert(color.R==colors["4"].R and color.G==colors["4"].G)
        if fail then error("draw failed") end
    end
    function importer:K2_DrawTriangle(_,faces) assert(#faces>0) end
    function importer:EndDrawCanvasToRenderTarget() ends=ends+1 end
    local testHud = assert(loadfile(scripts.."teammate_umg.lua","bt",e))()("test",colors,seats,options,nil,hudTexture)
    local peer = overlayFactory(testHud, "4", options)
    local edge,plateRaise
    local function sample(rig)
        hudNow=hudNow+0.04
        local finish
        edge,finish,plateRaise=peer.update(pc,{x=depth,y=side,z=68},{X=0,Y=0,Z=68},hudNow,
            describe,nil,nil,mesh:GetSocketLocation("Head"),30,nil,nil,true,rig)
        if finish then finish(true) end
        testHud.update(link)
        return image and image.Visibility==3
    end
    assert(not sample(mesh) and queries==0)
    options.outline=true
    function e.StaticFindObject(path)
        if not path:find("KismetSystemLibrary",1,true) then return hudEnv.StaticFindObject(path) end
    end
    assert(not sample(mesh) and warning:find("KismetSystemLibrary unavailable",1,true))
    e.StaticFindObject=nil
    hudNow=hudNow+1
    assert(not sample(mesh) and queries>0 and targets==0)
    blocked,fail=true,true
    assert(not sample(mesh) and warning:find("draw failed",1,true) and ends==1)
    fail=false
    assert(not sample(mesh) and draws==1)
    hudNow=hudNow+1
    assert(sample(mesh) and ends==2 and draws==2 and targets==1)
    assert(sample(mesh) and draws==2, "repainted identical pose")
    assert((plateRaise-24)*dpi >= 21.65, "nameplate overlaps helmet")

    -- Project the actual crown and visor in a side view, one pixel per cm.
    local view={x=0,y=0,z=68,forward={1,0,0},right={0,1,0},up={0,0,1}}
    local function checkHelmet()
        local shape=assert(testHud.outline("4",pc,mesh,view,viewport.X,viewport.Y))
        local scale=shape.size*viewport.Y/256
        local function covered(x,y)
            local pos=mock:TransformLocation(mesh:GetSocketTransform("Head",0),{X=x,Y=y,Z=0})
            local screen={}
            pc:ProjectWorldLocationToScreen(pos,screen)
            local u=(screen.X-shape.x*viewport.X)/scale
            local v=(screen.Y-shape.y*viewport.Y)/scale
            assert(u>0 and u<256 and v>0 and v<256, "helmet clipped by outline texture")
            for _,point in ipairs(shape.points) do
                if ((point.X-u)/point.rx)^2+((point.Y-v)/point.ry)^2 <= 1 then return true end
            end
        end
        assert(covered(4.31,-21.65) and covered(-16,-10) and covered(-14.64,6.4), "helmet outside outline")
    end
    checkHelmet()
    tilted=true
    checkHelmet()
    assert(sample(mesh) and draws==3, "head tilt did not refresh outline")
    tilted=false
    -- At 4 m near the right edge the visor projects wider than at screen center.
    diagonal=true
    side, headZ, depth, focal = 259.06, 76, 304.78, 960
    checkHelmet()
    diagonal=false
    side, headZ, depth, focal = viewport.X*0.48, 144, 500, 500
    assert(sample(mesh) and plateRaise and (plateRaise-24)*dpi >= 21.65, "lost clearance with arrows disabled")
    side, headZ = 0, 68-viewport.Y/2-3
    assert(sample(mesh) and plateRaise and (plateRaise-24)*dpi >= 21.65, "lost clearance with only the crown visible")
    options.edge=true
    headZ=68+viewport.Y/2-140
    assert(sample(mesh) and not edge and plateRaise, "edge arrow replaced a fully visible raised plate")
    options.distance=true
    headZ=68+viewport.Y/2-65
    assert(sample(mesh) and edge, "lost arrow above viewport")
    local distance=assert(visible("1 m")).Slot
    assert(distance.Position.X+distance.Size.X < (viewport.X/2-18)/dpi or
        distance.Position.X > (viewport.X/2+18)/dpi, "distance box covers helmet")
    options.edge,options.distance=false,false
    headZ=144
    local broken = object("BrokenRig")
    function broken:GetSocketLocation() error("missing bone") end
    testHud.outline("3",pc,broken)
    assert(warning:find("missing bone",1,true) and sample(mesh), "one bad rig hid another player")
    side=30
    function image.Slot:SetPosition() error("placement failed") end
    assert(not sample(mesh) and warning:find("placement failed",1,true), "old position still visible")
    image.Slot.SetPosition=nil
    hudNow=hudNow+1
    assert(sample(mesh))
    assert(not sample(nil), "missing or dead teammate left an outline")
    assert(sample(mesh))
    blocked=false
    assert(not sample(mesh) and plateRaise==30, "nameplate offset persisted after cover")
    options.outline=false
    local before=queries
    assert(not sample(mesh) and queries==before)
    testHud.clear()
    assert(not active)
    pc.ProjectWorldLocationToScreen=nil
    print("Teammate outline PASS: local opt-in, cover, helmet tilt, nameplate clearance, cache, retry and cleanup")
end

-- Exercise the native-to-overlay handoff in main.lua, including cold and missing icons.
screen = newHud("test", colors, seats, nil, nil, hudTexture)
local remote, other = overlayFactory(screen, "3"), overlayFactory(screen, "4")
local badge = create(hud .. "3", "3", nil, nativeTexture)
local actor, world, rig = object("Actor"), object("World"), object("Mesh")
local location, nickname = {X=0, Y=0, Z=0}, "队友"
local projected, clock = 0, 0
env.os = {clock=function() clock = clock + 0.003; return clock end}
env.io = {open=function(path, mode)
    assert((path:sub(1, #hud) == hud or path:sub(1, #ui) == ui) and mode == "rb", path)
    return io.open(path, mode)
end}
local function drawRemote(now, y, dead, headZ, depth)
    hudNow = now
    if not remote.due(now) then return screen.update(link) end
    depth = depth or 10000
    local pose, anchor = {x=depth, y=y, z=0, action=dead and "death"}, {X=depth, Y=y, Z=headZ or 78}
    local frame = {}
    local finishOverlay
    local function drawOverlay(raise)
        local edge
        edge, finishOverlay = remote.update(pc, pose, location, now, describe, nil, nil, anchor, raise, nil, frame, true)
        return edge
    end
    projected = projected + 1
    local ready = badge.update(actor, world, pc, rig, "Head", nickname, math.sqrt(depth * depth + y * y), now, dead, 0, drawOverlay)
    if finishOverlay then finishOverlay(ready) elseif not ready then drawOverlay() end
    if now == 0 then
        other.update(pc, pose, location, now, describe, nil, nil, anchor, 26, nil, frame)
    end
    screen.update(link)
end
viewport, dpi = {X=1920,Y=1080}, 1
local components, loads, sizes, cameras, textures = created, imports, sizeReads, cameraReads, hudImports
for i = 0, 479 do
    drawRemote(i / 240, 15000, i > 200)
    if i == 0 then
        local a, b = icon("3","radar").Slot, icon("4","radar").Slot
        assert(math.abs(a.Position.Y-b.Position.Y) >= a.Size.Y, "edge arrows overlapped")
    end
end
assert(projected >= 79 and projected <= 82, "multiplayer edge refresh drift")
assert(sizeReads - sizes == 8 and cameraReads - cameras == projected, "shared viewport or camera read twice")
assert(hudImports - textures == 4 and icon("3","radar") and not icon("4","radar"), "stale or reloaded arrow")
assert(components == created and loads == imports, "offscreen native widget work")
local classes = lookups
drawRemote(2.1, 0, true)
assert(created == components + 1 and imports == loads and not actor.component.Visibility)
assert(visible("队友") and not icon("3","radar"), "lost same-frame cold fallback label")
drawRemote(2.13, 0, true)
assert(not visible("队友") and actor.component.Visibility and imports == loads + 8)
local nativeRow = plateParts(actor.component)
checkImage(nativeRow.children[1].Content, hud .. "3/teammate-n1-dead.png")
assert(nativeRow.children[2].text == nickname and nativeRow.children[4].text == "死亡 100m")
assert(lookups == classes, "repeated class lookup after changing seats")
local writes = texts
nickname = "新队友"
drawRemote(2.16, 15000, false)
assert(not actor.component.Visibility and texts == writes and imports == loads + 8 and icon("3","radar"))
drawRemote(2.2, 0, false)
assert(actor.component.Visibility and nativeRow.children[2].Visibility == 1 and not icon("3","radar"))
checkImage(nativeRow.children[1].Content, hud .. "3/teammate-n1-hex.png")
drawRemote(2.23, 0, false, 78, 3300)
assert(nativeRow.children[2].Visibility == 3 and nativeRow.children[2].text == nickname)
assert(imports == loads + 8 and created == components + 1)
remote.clear()
assert(remote.due(0), "world clock rewind blocked the new map")

local savedOpen, attempts = env.io.open, 0
env.io.open = function(path, mode)
    if path:sub(1, #hud) == hud then attempts = attempts + 1; return end
    return savedOpen(path, mode)
end
badge, remote = create(hud .. "3", "3", allNames, nativeTexture), overlayFactory(screen, "3", allNames)
screen.clear()
for i = 0, 119 do
    drawRemote(3 + i / 60, 0, false)
    assert(visible("队友"), "lost name while native icon was missing")
end
local label = visible("队友")
assert(attempts == 4 and label.Content.writes == 1 and not label.hides, "missing icon retry or label churn")
-- Near the bottom edge, use the native pivot for the fallback too.
drawRemote(5.05, 0, false, -4800)
assert(visible("队友") == label and not label.hides, "fallback changed an onscreen name to an arrow")
env.io.open = savedOpen
drawRemote(5.65, 0, false, -4800)
assert(visible("队友") == label and not label.hides, "dropped name during icon recovery")
drawRemote(5.70, 0, false, -4800)
assert(not visible("队友") and label.hides == 1 and actor.component.Visibility, "failed native handoff after icon recovery")
remote.clear()
print("Round 7 teammate HUD PASS: seat colors, all ranges, screen edges, death, caching, reconnect and late nickname")

-- A poseable mesh keeps local rotations when its parent moves. Use additive
-- test rotations here to exercise the hierarchy and the native arm override.
local jointNames, parents, localPose, rotations = {"root"}, {}, {}, 0
for _, pair in ipairs(dofile(scripts .. "quaternius-tracks.lua").bones) do
    jointNames[#jointNames + 1], parents[pair[1]] = pair[1], pair[2]
end
local function rotation(p, y, r) return {Pitch=p, Yaw=y, Roll=r} end
local function combine(a, b)
    return rotation(a.Pitch+b.Pitch, a.Yaw+b.Yaw, a.Roll+b.Roll)
end
local function opposite(r) return rotation(-r.Pitch, -r.Yaw, -r.Roll) end
local function component(name)
    if not name then return rotation(0, 0, 0) end
    return combine(localPose[name] or rotation(0, 0, 0), component(parents[name]))
end
local function noop() end
local mesh, reads = object("Mesh"), 0
mesh.SetSkeletalMesh, mesh.SetRelativeScale3D, mesh.SetComponentTickEnabled = noop, noop, noop
mesh.K2_SetRelativeLocation = noop
function mesh:GetNumBones() return #jointNames end
function mesh:GetBoneName(i)
    return {ToString=function() return jointNames[i+1] end}
end
function mesh:GetBoneLocationByName(bone)
    if bone:ToString() == "head" then reads = reads + 1 end
    return {X=component(bone:ToString()).Yaw, Y=0, Z=0}
end
function mesh:GetBoneRotationByName(bone) return component(bone:ToString()) end
function mesh:SetBoneRotationByName(bone, value)
    local name = bone:ToString()
    localPose[name] = combine(value, opposite(component(parents[name])))
    rotations = rotations + 1
end
local mathLibrary = {}
function mathLibrary:ComposeRotators(a, b) return combine(a, b) end
function mathLibrary:RLerp(a, b, weight, shortest)
    assert(shortest, "shoulder must interpolate along the short arc")
    self.lastWeight = weight
    return rotation(a.Pitch + (b.Pitch - a.Pitch) * weight,
        a.Yaw + (b.Yaw - a.Yaw) * weight, a.Roll + (b.Roll - a.Roll) * weight)
end
function mathLibrary:NegateRotator(r) return opposite(r) end
function mathLibrary:GetForwardVector() return {X=1, Y=0, Z=0} end
function mathLibrary:GetRightVector() return {X=0, Y=1, Z=0} end
function mathLibrary:GetUpVector() return {X=0, Y=0, Z=1} end
local animationEnv = setmetatable({StaticFindObject=function() return mathLibrary end, print=noop}, {__index=_G})
local setup = assert(loadfile(scripts .. "animation.lua", "bt", animationEnv))(scripts)
local avatar = {AddComponentByClass=function() return mesh end, FinishAddComponent=noop}
local body = {GetFullName=function() return "test body" end}
local override, usingSelectedSlash
local animate, head = setup(avatar, object("Source"), body, function()
    return {ready=function() return true end, alignArm=noop, reset=noop, apply=function(_, _, _, _, _, selected)
        usingSelectedSlash = selected
        if override then localPose.hand_r = rotation(0, 150, 0) end
    end}
end)
local pose = {action="none", grounded=true, speed=600, swing=0, generation=1, aimYaw=0, yaw=0}
animate(pose, 0)
assert(not head(), "head exposed before the rig was prepared")
for i = 1, 10 do animate(pose, i / 40) end
local wrist, left, headX = localPose.hand_r.Yaw, component("hand_l").Yaw, head().X
assert(head().X == headX and reads == 1, "read the same head bone twice")
rotations, override, pose.aimYaw = 0, true, 20
animate(pose, 11 / 40)
assert(rotations < #jointNames - 1 and component("hand_l").Yaw ~= left, "unchanged child did not follow its parent")
assert(head().X ~= headX and reads == 2, "stale head after aim change")
override = false
animate(pose, 12 / 40)
assert(math.abs(localPose.hand_r.Yaw - wrist) < 0.001, "cached over a native sword pose")
print("Round 7 teammate animation PASS: local bone updates, native sword overrides and head caching")

-- Coming back from a wall run at the 10 Hz off-screen rate must write the
-- final standing pose even with no change in aim or swing count.
pose.speed, pose.aimYaw = 0, 0
for i=1,14 do animate(pose, 1 + i / 10) end
local standingWrist = localPose.hand_r.Yaw
pose.action, pose.grounded = "wall-left", false
override = true
for i=1,4 do animate(pose, 2.4 + i / 10) end
pose.action, pose.grounded, override = "none", true, false
for i=1,14 do animate(pose, 2.8 + i / 10) end
assert(math.abs(localPose.hand_r.Yaw - standingWrist) < 0.001, "stuck in wall-to-idle transition")

-- If a long pause separates the end of the body blend (100 ms) from
-- hand recovery (140 ms), the next tick must still finish the hand.
pose.action, pose.grounded = "wall-left", false
animate(pose, 4.3)
animate(pose, 4.5)
pose.action, pose.grounded = "none", true
animate(pose, 4.6)
animate(pose, 4.701)
local priorWrites = rotations
animate(pose, 5.555)
assert(rotations > priorWrites, "first tick after a gap skipped final grip")
local finalWrites = rotations
animate(pose, 5.655)
assert(rotations == finalWrites, "static pose lost its fast path")

do
    local tracks = assert(loadfile(scripts .. "delta-tracks.lua"))(scripts)
    local sample = assert(loadfile(scripts .. "delta-locomotion.lua"))(scripts)(tracks).sample
    local rider = {action="grapple", speed=850, grounded=false, pitch=-14}
    local low = sample(rider, 0)
    rider.pitch = 65
    local high = sample(rider, 0.2)
    assert(low.weight == 0 and high.weight == 1 and low.clip ~= high.secondary)
    for _, action in ipairs({"zipline", "grind", "wall-left", "wall-right"}) do
        rider.action = action
        local start = sample(rider, 1)
        local later = sample(rider, 1.08)
        assert(start.key == action and later.progress > start.progress, action)
        assert(#start.clip.frames[1] == #tracks.bones * 3 + 1)
        assert(table.concat(start.clip.frames[1], ",") == table.concat(start.clip.frames[#start.clip.frames], ","), action)
        rider.action = "none"
        assert(sample(rider, 1.13).key == "jump-air", action)
        sample(nil)
    end
    for _, side in ipairs({"left", "right"}) do
        rider.action, rider.grounded = "wall-" .. side, false
        sample(rider, 2)
        rider.action = "wall-jump-" .. side
        local kick = sample(rider, 2.1)
        assert(kick.key == rider.action and kick.progress == 0)
        assert(math.abs(sample(rider, 2.27).progress - 0.5) < 0.001)
        rider.action = "jump"
        assert(sample(rider, 2.45).key == "jump-air")
        rider.action, rider.grounded, rider.speed = "none", true, 0
        assert(sample(rider, 2.6).key == "jump-land")
        assert(sample(rider, 3).key == "stand-idle")
        sample(nil)
    end
    rider.action, rider.grounded = "zipline", false
    sample(rider, 4)
    rider.action = "death"
    assert(sample(rider, 4.02).key == "death")
    sample(nil)
    rider.action = "jump"
    assert(sample(rider, 4.07).key == "jump-start")
    pose.action, pose.grounded, pose.pitch = "grapple", false, 25.5
    animate(pose, 5.7)
    mathLibrary.lastWeight = nil
    animate(pose, 5.9)
    assert(mathLibrary.lastWeight == 0.5, "middle grapple elevation lost short-arc blending")
    pose.action, pose.grounded, pose.pitch = "none", true, 0
    animate(pose, 6.0)
    animate(pose, 6.6)
    assert(math.abs(localPose.hand_r.Yaw - standingWrist) < 0.001, "grapple recovery lost sword grip")
    pose.action, pose.grounded, pose.swing = "jump", false, 1
    animate(pose, 7)
    animate(pose, 7.225)
    assert(usingSelectedSlash, "aerial slash must own the sword arm")
    local midCut = localPose.upperarm_l.Pitch
    pose.action = "zipline"
    animate(pose, 7.25)
    assert(math.abs(localPose.upperarm_l.Pitch - midCut) < 0.001, "ride snapped out of an aerial slash")
    pose.swing = 2
    animate(pose, 7.45)
    pose.action = "jump"
    animate(pose, 7.65)
    assert(not usingSelectedSlash, "leaving a ride interrupted the active native swing")
end

-- A valid unit quaternion can still be the reference hand. Simulate late
-- animation evaluation and check the pose actually applied after a respawn.
do
    local names = setmetatable({}, {__index=function(_, name) return name end})
    local chain = {upperarm_r="clavicle_r", lowerarm_r="upperarm_r", hand_r="lowerarm_r", Weapon_r="hand_r"}
    for _, finger in ipairs({"index", "middle", "pinky", "ring", "thumb"}) do
        local parent = "hand_r"
        for i=1,3 do
            local name = finger .. "_0" .. i .. "_r"
            chain[name], parent = parent, name
        end
    end
    local target, drawn = {}, {}
    function target:GetParentBone(key) return {ToString=function() return chain[key] end} end
    function target:GetBoneTransformByName() return {} end
    function target:SetBoneTransformByName(key, t) drawn[key] = t end
    local mathLib = {ComposeTransforms=function(_, t) return t end}
    local sampler = setmetatable({SequenceLength=1}, {__index=function() return noop end})
    function sampler:IsValid() return true end
    function sampler:K2_AttachToComponent() return true end
    local attempt, plays, bad = 0, 0, true
    function sampler:PlayAnimation() plays = plays + 1 end
    function sampler:GetSocketTransform(key)
        if key == "upperarm_r" then attempt = attempt + 1 end
        local z, w, x = 0.6, -0.8, 11
        if bad then z, w = 0, 0
        elseif attempt <= 4 and key == "ring_02_r" then z, w = 0, 1
        elseif attempt == 5 and key == "Weapon_r" then x = 20 end
        return {Rotation={X=0,Y=0,Z=z,W=w}, Translation={X=x,Y=0,Z=0}}
    end
    local swordEnv = setmetatable({print=noop, StaticFindObject=function() return sampler end,
        FName=function(name) return name end}, {__index=_G})
    local makeSword = assert(loadfile(scripts .. "native-sword.lua", "bt", swordEnv))()
    local function spawn() return makeSword({}, target, names, mathLib, sampler) end
    local broken = spawn()
    local ok, err = pcall(function()
        for t=1,30 do broken.ready(t) end
    end)
    assert(not ok and tostring(err):find("Invalid sword track"), "invalid sample did not stop")
    attempt, plays, bad = 0, 0, false
    local sword = spawn()
    for t=1,7 do
        assert(not sword.ready(t) and not sword.ready(t))
    end
    assert(attempt == 5 and plays == 2, "did not retry stale fingers and mount on separate ticks")
    for t=8,180 do sword.ready(t) end
    assert(sword.ready(181))
    local count = attempt
    for _, instance in ipairs({sword, spawn()}) do
        drawn = {}
        assert(instance.ready(182))
        instance.apply(0, 183, false, "none", true, true)
        assert(drawn.ring_02_r.Rotation.W == -0.8 and drawn.Weapon_r.Translation.X == 11)
    end
    assert(count == attempt, "resampled a valid cached grip")
end
print("Teammate grip PASS: late fingers and mount, bounded failure, respawn cache and idle recovery")
