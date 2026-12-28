-- Reproduce the two different event orders on the first expert 03_01 exit.
local hooks, lookups, ready = {}, 0, false
local function object(id)
    return {
        IsValid=function() return true end,
        GetAddress=function() return id end,
    }
end
function StaticFindObject()
    lookups = lookups + 1
    if ready then return object(1) end
end
function RegisterHook(path, callback)
    local event = path:match(":([^:]+)$")
    assert(not hooks[event], event)
    hooks[event] = callback
end

local world, level, pawn, door = object(1), object(2), object(3), object(4)
local package = "/Game/Levels/03_HIGHTECH/03_01/SUB/03_01_SUB1"
local name = "BP_Holo_Doors_01_2"
level.OwningWorld = world
function level:GetFullName() return "Level " .. package .. ".Map:PersistentLevel" end
function door:GetOuter() return level end
function door:GetFName() return {ToString=function() return name end} end
door.Box = object(5)
local inside, opens, fades, unlocks = false, 0, 0, 0
function door.Box:IsOverlappingActor(player)
    assert(player == pawn)
    return inside
end
local context = {get=function() return door end}
function door:Unlock()
    unlocks = unlocks + 1
    self["Door Locked"] = false
    hooks.Unlock(context)
end
door["Open Door"] = function(self)
    assert(not self["Door Locked"] and not self["Door Opened"] and inside)
    self["Door Opened"], opens = true, opens + 1
end
function door:Fade() fades = fades + 1 end
local function lock()
    door["Door Locked"], door["Door Opened"] = true, false
    hooks.Lock(context)
end

local room = {connected=true, share=true, code="A", killRound=1}
local frame = {now=0, address=1, pawn=pawn, level="A", chapter={mode="expert"}}
local scan = {scope="A", world=1, enemies={}}
local shared = {scan=scan}
local api = dofile(modulePath or "Steam-P2P-Round7/Scripts/combat_doors.lua")(shared, function() end)
local function tick(dt)
    frame.now = frame.now + (dt or 0.01)
    api.update(frame, room)
end

for i=1,30 do tick(1) end
assert(lookups == 1 and not next(hooks), "unbounded lookup in a map without doors")
frame.chapter.row = "01_01_bis"
api.clear()
for i=1,30 do tick(1) end
assert(not next(hooks) and lookups < 15)
ready = true
tick(5)
local total = lookups
assert(hooks.Unlock and hooks.Lock and hooks["Close Door"])
for i=1,10000 do tick() end
assert(lookups == total and opens == 0 and unlocks == 0)

frame.chapter.row = "03_01"
local enemy
for _, id in ipairs({"BP_EnemyMeleeFrogger_2", "BP_EnemyMeleeSword3_2", "BP_EnemyShooterUzi2",
                      "BP_EnemyShooterUzi_2", "BP_EnemyShooterWaves9_2"}) do
    enemy = object(id)
    enemy.bIsAlive = false
    enemy.GetOuter = door.GetOuter
    scan.enemies[package .. ":" .. id] = {actor=enemy}
end
enemy.bIsAlive = true
lock()
tick()
assert(door["Door Locked"] and unlocks == 0, "one enemy alive")
inside = true
door["Door Locked"] = false
hooks.Unlock(context)
tick()
assert(opens == 0, "native unlock while one expert enemy is alive")
inside = false
enemy.bIsAlive = false
frame.chapter.mode = "classic"
lock()
tick()
assert(unlocks == 0)
frame.chapter.mode = "expert"
scan.scope = "previous"
lock()
tick()
assert(unlocks == 0)
for i=1,8 do
    shared.scan = {scope="A", world=1, enemies={}}
    tick(0.56)
end
assert(unlocks == 0)
scan.scope = "A"
shared.scan = scan
tick(0.56)
assert(unlocks == 1 and opens == 0, "recover after an actor cache refresh")
inside = true
lock()
tick()
assert(unlocks == 2 and opens == 1 and fades == 1)
hooks["Close Door"](context)
lock()
tick()
assert(door["Door Locked"] and unlocks == 2, "reopening the exit behind the player")

-- Ordinary encounter exits may only open after the game itself unlocks them.
package, name = "/Game/Levels/03_HIGHTECH/03_01/SUB/03_01_SUB5", "BP_Holo_Doors_5"
room.killRound = 2
tick()
lock()
tick()
assert(door["Door Locked"])
frame.dead = true
door:Unlock()
tick()
assert(opens == 1)
frame.dead = false
tick()
hooks.Unlock(context)
tick()
assert(opens == 2 and fades == 2, "once on respawn")

for _, field in ipairs({"connected", "share"}) do
    lock()
    door:Unlock()
    room[field] = false
    tick()
    room[field] = true
    tick()
    assert(opens == 2, "stale event after " .. field)
end
name = "BP_Holo_Doors_8"
lock()
door:Unlock()
tick()
assert(opens == 2, "another door in the same sublevel")
name = "BP_Holo_Doors_5"
door:Unlock()
frame.chapter.killRun = true
tick()
frame.chapter.killRun = false
tick()
assert(opens == 2 and fades == 2, "kill run")
print("Combat doors: arrival, occupied exit, respawn, scope, disconnect and idle PASS")
