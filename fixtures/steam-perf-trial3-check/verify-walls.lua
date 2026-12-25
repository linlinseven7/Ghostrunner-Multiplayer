local create = dofile(modulePath)
local report = print
local function valid(self) return not self.invalid end
local function noop() end
local function object(fields)
    fields.IsValid = valid
    return fields
end
local function wrapper(id, fields)
    fields.GetAddress = function() return id end
    return object(fields)
end
local f
local function camera(id)
    return wrapper(id, {GetCameraLocation = function()
        f.cameraReads = f.cameraReads + 1
        return f.eye
    end})
end
local function actor(id)
    return wrapper(id, {AddComponentByClass = function()
        f.created = f.created + 1
        f.component = object({
            SetCollisionEnabled = noop, SetWidgetSpace = function(_, space) assert(space == 1); f.screen = true end, SetWidget = noop,
            K2_AttachToComponent = function(_, rig, bone) return rig == f.rig and bone == f.bone end,
            SetVisibility = function(self, value) self.visible = value end,
            SetDrawSize = function(self, v) self.size = v end,
            SetPivot = function(self, v) self.pivot = v end,
        })
        return f.component
    end})
end
function StaticFindObject(path)
    return object({
        Create = function() return object({WidgetTree = object({}), SetVisibility = noop}) end,
        ImportFileAsTexture2D = function(_, _, name) return object({name = name}) end,
        LineTraceSingle = function(_, level, eye, anchor, channel, complex, ignored, debug, _, ignoreSelf)
            assert(level == f.world and eye == f.eye and anchor == f.anchor, 'stale view')
            assert(ignored[1] == f.pawn and ignored[2] == f.actor and #ignored == 2, 'ignore list changed')
            assert(channel == 0 and not complex and debug == 0 and ignoreSelf, 'trace options changed')
            f.traces = f.traces + 1
            if f.throw then error('injected trace error') end
            return f.blocked
        end,
    })
end
function StaticConstructObject()
    return object({
        AddChild = function(_, child) return child end,
        SetBrushFromTexture = function(self, texture) self.name = texture.name end,
        SetActiveWidget = function(_, image) f.texture = image.name end,
    })
end
io.open = function()
    if not f.missing then return {close = noop} end
end
os.clock = function()
    f.clockReads = f.clockReads + 1
    return f.traces
end
function print(line)
    if line:find('Native teammate widget:', 1, true) then
        assert(f.throw and line:find('injected trace error', 1, true), line)
    end
end
local function profile(key, started)
    assert(key == 'trace' and started == f.traces - 1, 'misplaced profile callback')
    f.profiles = f.profiles + 1
end
local function refreshWrappers()
    f.world, f.pawn, f.rig = wrapper(1, {}), wrapper(2, {}), wrapper(3, {})
    f.pc = wrapper(4, {PlayerCameraManager = camera(5)})
    f.actor = actor(6)
end
local function reset(diagnostics)
    f = {bone = 'Head', nickname = 'AA', distance = 400, blocked = false,
        traces = 0, cameraReads = 0, clockReads = 0, profiles = 0, created = 0}
    refreshWrappers()
    if diagnostics then f.ui = create('room', profile) else f.ui = create('room') end
end
local function draw(t)
    f.eye, f.anchor = {X = t}, {X = t + 1}
    f.ui.update(f.actor, f.world, f.pc, f.rig, f.bone, f.nickname, f.distance, t, f.dead)
end
for _, fps in ipairs({30, 60, 144, 240}) do
    reset(false)
    for i = 0, fps * 10 - 1 do
        refreshWrappers()
        f.blocked = i % 3 > 0
        draw(12 + i / fps)
        assert(f.component.visible and f.screen and f.texture == 'room/teammate-name-4141.png')
    end
    assert(f.created == 1 and f.traces==0 and f.cameraReads==0)
    report(fps, 'fps for 10s: name visible, zero camera or wall queries, one widget')
end
local t = 25
local function step(visible, texture)
    t = t + 0.02
    draw(t)
    assert(f.component.visible == visible and f.traces == 0)
    if texture then assert(f.texture == 'room/teammate-' .. texture .. '.png', f.texture) end
end
local old = f.component
f.actor = actor(16)
f.blocked = true
step(true,'name-4141')
assert(not old.visible and f.created==2)
f.ui.clear()
assert(not f.component.visible)
step(true,'name-4141')
local rig = f.rig
f.rig=nil
step(false)
f.rig=rig
f.distance=100
step(false)
f.distance=400
step(true,'name-4141')
local size,pivot=f.component.size,f.component.pivot
f.distance=800
step(true,'name-4141')
assert(size ~= f.component.size and pivot ~= f.component.pivot)
f.dead = true
step(true,'name-4141-dead')
f.distance=1850
step(true,'name-4141-dead')
f.distance=1901
step(true,'head-icon-dead')
f.distance=1750
f.dead=false
step(true,'head-icon')
f.distance=1690
step(true,'name-4141')
f.nickname,f.missing='BB',true
step(false)
f.missing=false
t=0
step(true,'name-4242')
f.ui.clear()
assert(not f.component.visible and f.traces == 0)
if not baseline then
    reset(false)
    draw(10)
    local previous = f.component
    f.actor.invalid, previous.invalid = true, true
    refreshWrappers()
    -- A replacement actor can reuse the address before the 0.5 s texture retry expires.
    draw(10.05)
    assert(f.created == 2 and f.component ~= previous and f.component.visible,
        'an invalid component must be rebuilt immediately when the actor address is reused')
    assert(f.texture == 'room/teammate-name-4141.png' and f.traces == 0)
end
report('Nameplate visibility, death, distance, texture loading, level change and disconnect PASSED')
