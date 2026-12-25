-- Ghostrunner Multiplayer
-- Exercise the same frame and reliable-event interface as the Steam seat lanes.
local newRace = dofile(scriptRoot .. "killrun.lua")
local route = "/Game/Levels/KILLRUN/KILLRUN_03/KILLRUN_03_WORLD"
local function object(fields)
    fields = fields or {}
    function fields:IsValid() return true end
    function fields:GetAddress() return self end
    return fields
end

local classes = {BP_KillrunTimer=object(), BP_ExtraTimePickUp=object()}
function StaticFindObject(path)
    return assert(classes[path:match("/([%w_]+)%.")])
end

local function client(seat, countdown, timeballs)
    local f = {world=object(), map=route, level=route:lower(), now=0, peers={}, visit={},
        pawn=object({CapsuleComponent=object()}), chapter={killRun=true, number=3, active=false}}
    local room = {mode="killrun", connected=true, countdown=countdown, timeballs=timeballs}
    local c = {frame=f, room=room, sent={}, starts=0, bonus=0, balls={}, seat=seat, scans=0}
    local gate = object()
    function gate:GetActorEnableCollision() return not f.chapter.active end
    local function placed(class)
        local ob = object()
        function ob:HasAnyFlags(mask) return mask == 0x80000 end
        function ob:GetClass() return classes[class] end
        return ob
    end
    local timer = placed("BP_KillrunTimer")
    timer["Start Trigger"] = gate
    timer["BndEvt__Start Trigger_K2Node_ComponentBoundEvent_0_ActorBeginOverlapSignature__DelegateSignature"] =
        function(self, trigger, pawn)
            assert(self == timer and trigger == gate and pawn == f.pawn and gate:GetActorEnableCollision())
            c.starts, f.chapter.active = c.starts+1, true
        end
    f.chapter.gameMode = {GetIsActive=function() return f.chapter.active end}
    for i=1,65 do
        local ball = placed("BP_ExtraTimePickUp")
        ball.Box = object({GetCollisionEnabled=function() return 1 end})
        ball.bHidden = false
        function ball:GetFName() return {ToString=function() return "BP_ExtraTimePickUp" .. i .. "_3" end} end
        function ball:GetOuter() return {GetFullName=function()
            return "Level /Game/Levels/KILLRUN/KILLRUN_03/KILLRUN_03_SUB2.TEST:PersistentLevel"
        end} end
        function ball:GetActorEnableCollision() return not self.bHidden end
        function ball:BndEvt__Box_K2Node_ComponentBoundEvent_0_ComponentBeginOverlapSignature__DelegateSignature(box,pawn,capsule)
            assert(box == self.Box and pawn == f.pawn and capsule == f.pawn.CapsuleComponent)
            assert(f.chapter.active and not self.bHidden, "duplicate or premature award")
            c.bonus, self.bHidden = c.bonus+1, true
        end
        c.balls[i] = ball
    end
    f.gameplay = {}
    function f.gameplay:GetAllActorsOfClass(world, class, list)
        assert(world == f.world)
        c.scans = c.scans+1
        if class == classes.BP_KillrunTimer then list[1] = {get=function() return timer end}
        else
            assert(timeballs and class == classes.BP_ExtraTimePickUp)
            for i=1,c.loaded or #c.balls do
                local actor = c.balls[seat % 2 == 0 and 66-i or i]
                list[i] = {get=function() return actor end}
            end
        end
    end
    c.sync = newRace(function(data)
        assert(#data <= 900)
        if c.fail then return false end
        c.sent[tonumber(data:sub(4,4))] = data
        return true
    end,"player" .. seat)
    function c:tick(dt)
        f.now = f.now + (dt or 0.06)
        self.sync.update(f,room)
        f.restarted = nil
    end
    function c:accept(peer,msg)
        return self.sync.receive(peer,msg,seat,room)
    end
    function c:restart()
        f.chapter.active, f.restarted = false,true
        for _, ball in ipairs(self.balls) do ball.bHidden = false end
        self:tick()
    end
    return c
end

local function pair(a,b)
    local fa,fb = a.frame,b.frame
    fa.visit[b.seat],fa.peers[b.seat] = "v"..a.seat,"v"..b.seat
    fb.visit[a.seat],fb.peers[a.seat] = "v"..b.seat,"v"..a.seat
end
local function deliver(a,b)
    assert(b:accept(a.seat,assert(a.sent[b.seat])))
    b:tick()
end

for _, start in ipairs({true,false}) do
    for _, balls in ipairs({true,false}) do
        local a,b = client(1,start,balls),client(2,start,balls)
        pair(a,b)
        a.frame.chapter.active = true
        a.balls[1].bHidden, a.balls[65].bHidden = true,true
        a:tick()
        if not start and not balls then
            assert(not next(a.sent) and a.scans == 0)
        else
            b.balls[1].bHidden = true
            deliver(a,b)
            assert(b.frame.chapter.active == start and b.starts == (start and 1 or 0))
            assert(b.bonus == (start and balls and 1 or 0))
            b.frame.chapter.active = true
            b:tick()
            deliver(a,b)
            deliver(b,a)
            assert(b.bonus == (balls and 1 or 0) and a.bonus == 0)
        end
    end
end

local a,b,c,d = client(1,true,true),client(2,true,true),client(3,true,true),client(4,true,true)
a.frame.chapter.active = true
for _,ball in ipairs(a.balls) do ball.bHidden=true end
a:tick()
pair(a,b)
pair(a,c)
pair(a,d)
a.fail=true
a:tick()
assert(not next(a.sent))
a.fail=false
a:tick(0.11)
c.loaded = 4
for _,peer in ipairs({b,c,d}) do deliver(a,peer) end
assert(c.bonus == 4 and d.bonus == 65 and b.bonus == 65)
c.loaded = 65
c:tick(0.6)
a:tick(1.1)
deliver(a,c)
assert(c.bonus==65 and c.starts==1 and a.scans==1)
local good = a.sent[2]
for _,bad in ipairs({"invalid",good:gsub("T1 2","T1 3"),good.." ? ",string.rep("x",901)}) do
    assert(not b:accept(1,bad))
end
b:restart()
b.frame.visit[1]="retry"
deliver(a,b)
assert(not b.frame.chapter.active and b.bonus==65)
a.frame.peers[2]="retry"
a:tick()
deliver(a,b)
assert(not b.frame.chapter.active)
a:restart()
a.frame.chapter.active=true
a.balls[1].bHidden=true
a:tick()
deliver(a,b)
assert(b.starts==2 and b.bonus==66)
b.sync.leave(1)
assert(b:accept(1,"T1 2 race v1 retry 3 replacement_1 1 2.2_3"))
b:tick()
assert(b.bonus==67)

local independent=client(2,false,true)
pair(a,independent)
assert(independent:accept(1,"T1 2 race v1 v2 3 attempt1 1 2.1_3"))
independent:tick()
independent.frame.peers[1]="v1_retry"
assert(independent:accept(1,"T1 2 race v1_retry v2 3 attempt2 0"))
independent:tick()
assert(independent:accept(1,"T1 2 race v1_retry v2 3 attempt2 1 2.2_3"))
independent:tick()
independent.frame.chapter.active=true
independent:tick()
assert(independent.bonus==1 and independent.balls[2].bHidden and not independent.balls[1].bHidden)

-- An active packet can be sent before the receiver publishes its very first pose response.
for _, idle in ipairs({true,false}) do
    local first,second=client(1,true,true),client(2,true,true)
    pair(first,second)
    if idle then second:tick() deliver(second,first) end
    first.frame.chapter.active=true
    first:tick()
    deliver(first,second)
    first.frame.visit[2],second.frame.peers[1]="v1_retry","v1_retry"
    first:restart()
    second:tick()
    deliver(second,first)
    assert(not first.frame.chapter.active and first.starts==0)
end
local check=client(3,true,true)
pair(a,check)
for _,message in ipairs({"v1 v3 5","other v3 3","v1 other 3"}) do
    assert(check:accept(1,"T1 3 race "..message.." x 1 2.1_3"))
    check:tick()
end
assert(check.starts==0 and check.bonus==0)
check.room.mode="expert"
assert(not check:accept(1,"T1 3 race v1 v3 3 x 1 2.1_3"))
print("Kill Run PASS: both switches, four seats, 65 balls, duplicates, late join, streaming, retries, changed seats, scope")
