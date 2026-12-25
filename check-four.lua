-- Ghostrunner Multiplayer
-- Reuse the existing Trial3 controller, actors and maps, with a 4-way transport.
local roles={"host","join","3","4"}
local clients={}
local function member(i)
    return {seat=roles[i],id=tostring(i),name="Runner"..i}
end
local function init(client,env,role,controller,gameplay,advanceTime)
    local id=tonumber(role)
    local l={generation=1,session={seat=roles[id],connected=true,mode="classic",level=5,share=true,consoles=true,pickups=true},seats={},members={}}
    client.link,client.sent,client.inbox,client.names=l,{}, {}, {}
    for i,r in ipairs(roles) do l.seats[r]=member(i) end
    client.scans, client.positions, client.velocities=0,0,0
    -- Build 9002517 has a dedicated expert class. Build 6504569 reuses the classic class.
    if id==1 or id==3 then
        local gameMode=gameplay:GetGameMode()
        local normal=gameMode:GetClass()
        local hard={IsValid=function() return true end}
        function hard:GetFName() return {ToString=function() return "BP_HardGameMode_C" end} end
        function gameMode:GetClass() return client.expert and hard or normal end
    end
    local pawn=controller.Pawn
    local position,velocity=pawn.K2_GetActorLocation,pawn.GetVelocity
    pawn.K2_GetActorLocation=function(...)
        client.positions=client.positions+1
        return position(...)
    end
    pawn.GetVelocity=function(...)
        client.velocities=client.velocities+1
        return velocity(...)
    end
    local find=env.FindAllOf
    env.FindAllOf=function(class)
        if class=="EnemyBaseCharacter" then client.scans=client.scans+1 end
        return find(class)
    end
    local dofile=env.dofile
    l.settings = {}
    client.poseUpdates = {}
    env.dofile=function(path)
        if path:match("mechanisms%.lua$") then
            local make=dofile(path)
            return function(...)
                local sync=make(...)
                local update=sync.update
                function sync.update(world,map,lib,now,dead,scope,...)
                    client.deviceScope=scope
                    return update(world,map,lib,now,dead,scope,...)
                end
                return sync
            end
        end
        if path:match("animation%.lua$") then
            return function(avatar)
                return function(pose)
                    if pose then client.poseUpdates[avatar] = (client.poseUpdates[avatar] or 0) + 1 end
                end
            end
        end
        if path:match("teammate_native%.lua$") then
            return function(folder,r)
                return {clear=function() client.names[r]=nil end,
                    update=function(a,w,pc,rig,bone,n) client.names[r]=n return true end}
            end
        end
        return dofile(path)
    end
    local tick
    env.EngineTickAvailable=true
    env.LoopInGameThreadAfterFrames=function(_,fn) assert(not tick) tick=fn end
    env.os.getenv=function() end
    env.RegisterKeyBind=function(k,fn) client.ping=fn end
    env.FName=function(n) return n end
    local original=env.io.open
    client.resumes={}
    env.io.open=function(path,mode)
        if path=="session/gameplay.log" then
            return {write=function(_,_,line)
                if line:find("Resume map=",1,true) then table.insert(client.resumes,line) end
            end,close=function() end}
        end
        return original(path,mode)
    end
    gameplay.IsGamePaused=function() return false end
    local designer="/Game/Levels/Tutorial/Sub_Levels/L_Tutorial_Designer"
    local stream
    function gameplay:GetStreamingLevel(_,package)
        if package==designer then return stream end
    end
    function client:enterTutorial()
        l.beforeLoad()
        l.generation=l.generation+1
        self:setPlaying(true)
        self:enter("/Game/Levels/Tutorial/L_Tutorial_Persistant","tutorial_BIS",false)
        local level=self.guards[1]:GetOuter()
        function level:GetFullName() return "Level "..designer..".L_Tutorial_Designer:PersistentLevel" end
        stream={LoadedLevel=level,IsValid=function() return true end}
        function stream:GetOuter() return pawn:GetWorld() end
    end
    controller.Pawn.CapsuleComponent={IsValid=function() return true end,GetScaledCapsuleHalfHeight=function() return 88 end}
    function l.command(msg)
        if msg=="matched" then return true end
        local payload,to=msg:match("^world|(T1 ([1-4]) .+)$")
        local target=assert(clients[tonumber(to)],msg)
        assert(target~=client)
        target.link.interaction(l.session.seat,payload)
        client.interactions=(client.interactions or 0)+1
        return true
    end
    function l.publish(data)
        local target=tonumber(data:sub(1,1))
        assert(target and target~=id and l.seats[roles[target]],data)
        if data:find(":Guard2",1,true) then client.forwarded=true end
        client.sent[target]=data:sub(2)
    end
    function l.receive() return table.remove(client.inbox,1) end
    l.driveFrame=true
    local run=assert(loadfile(scriptRoot.."main.lua","bt",env))("session",scriptRoot,string.rep(role,16),nil,l)
    assert(type(run)=="function" and not tick)
    tick=run
    function client:advance(dt) advanceTime(dt or 0.035) tick() end
end
local function test(makeClient)
    local function play(n, dropInbound, dt)
        for _=1,n do
            for _,c in pairs(clients) do c:advance(dt) end
            for i,c in pairs(clients) do
                for to,packet in pairs(c.sent) do
                    if to ~= dropInbound then
                        local inbox=clients[to].inbox
                        inbox[#inbox+1]=i..packet
                    end
                end
                c.sent={}
            end
        end
    end
    local function verify()
        for i,c in pairs(clients) do
            for j,v in pairs(clients) do
                if i~=j then assert(c.names[roles[j]]=="Runner"..j,i.." missing "..j) end
            end
        end
    end
    -- The host starts playing before Steam creates any peer connection.
    local function firstJoin(share, delay)
        local host=makeClient("1",400)
        clients={[1]=host}
        local room={seat="host",connected=false,mode="classic",level=0,share=share,code="GR-010203"}
        host.link.session,host.link.seats=room,{host=member(1)}
        host.link.hostKills=share and {} or nil
        host.link.location=function(mode,n) assert(mode=="classic" and n==2) end
        host:setPlaying(false)
        play(4)
        host:enterTutorial()
        play(24)
        for i=1,5 do
            host.guards[i].bIsAlive=false
            if i<5 then play(12) end
        end
        play(delay)
        assert(share or host.scans==0, "solo scan with sharing disabled")
        local guest=makeClient("2",800)
        clients[2]=guest
        guest:setPlaying(false)
        for i,c in ipairs(clients) do
            c.link.seats={host=member(1),join=member(2)}
            c.link.session={seat=roles[i],connected=true,mode="classic",level=2,share=share,code=room.code}
        end
        play(delay)
        guest:enterTutorial()
        play(60)
        verify()
        local count=0
        for i=1,5 do
            if not guest.guards[i].bIsAlive then count=count+1 end
        end
        assert(count==(share and 5 or 0), "tutorial_BIS late join received "..count.."/5, delay "..delay)
        assert(guest.guards[6].bIsAlive,"untouched guard replayed")
        guest.guards[6].bIsAlive=false
        play(20)
        assert(host.guards[6].bIsAlive==not share,"live kill after join")
    end
    firstJoin(true,30)
    firstJoin(true,0)
    firstJoin(false,30)
    print("PASS tutorial_BIS: host alone, 5/5 on delayed and immediate join, live kill and sharing off")
    clients={}
    for i=1,4 do clients[i]=makeClient(tostring(i),i*400) end
    clients[1].link.hostKills={}
    play(20)
    verify()
    for _,c in pairs(clients) do
        assert(c.interactions and c.interactions>=3,"interaction pairing")
        assert(c.scans==2, "duplicate actor search: "..c.scans)
        assert(c.positions>0 and c.positions<=20, "local position sampled "..c.positions)
        assert(c.velocities>0 and c.velocities<=20, "velocity sampled "..c.velocities)
    end
    -- Each viewer has a local cadence, independent of the 40 Hz packet stream.
    local function checkCadence(fps, jitter)
        play(6, nil, 1 / fps) -- let the session tick pick up a changed preference
        for _,c in pairs(clients) do c.poseUpdates = {} end
        for i=1,fps do
            play(1, nil, 1 / fps + (i % 2 == 0 and jitter or -jitter))
        end
        for _,c in pairs(clients) do
            local expected = math.min(fps, ({30,60,120})[c.link.settings.animation or 2])
            local peers = 0
            for _,updates in pairs(c.poseUpdates) do
                assert(math.abs(updates - expected) <= 1, fps.." fps: expected "..expected.." poses, got "..updates)
                peers = peers + 1
            end
            assert(peers == 3, "missed a teammate animation")
        end
    end
    for i=1,3 do clients[i].link.settings.animation = i end
    -- Frame jitter at the cap must not halve the animation rate.
    play(1, nil, 1 / 60 + 0.0001)
    checkCadence(60, 0.0002)
    checkCadence(60, 0.001)
    checkCadence(240, 0)
    clients[1].link.settings.animation = 3
    checkCadence(144, 0)
    checkCadence(45, 0)
    print("PASS local animation rates: three peers, low/medium/high, live changes, legacy default and slow frames")
    -- A 1.26 s one-way interruption used to invalidate both visits after 1 s.
    for _=1,36 do
        play(1,3)
        verify()
    end
    play(5)
    verify()
    clients[3].guards[2].bIsAlive=false
    play(10)
    for i,c in pairs(clients) do
        assert(not c.guards[2].bIsAlive)
        assert((c.forwarded or false)==(i==3),"unexpected kill source: "..i)
    end
    local restarting = clients[4]
    restarting.link.beforeLoad()
    restarting.link.generation = restarting.link.generation + 1
    restarting:enter(restarting.map, restarting.row, false)
    play(20)
    verify()
    assert(not restarting.guards[2].bIsAlive, "four-player pause restart missed Guard2")
    restarting.guards[3].bIsAlive = false
    play(10)
    for i,c in pairs(clients) do assert(not c.guards[3].bIsAlive, "new kill missing at "..i) end
    clients[2]=nil
    for _,c in pairs(clients) do c.link.seats.join=nil end
    play(15)
    verify()
    for _,c in pairs(clients) do assert(not c.names.join) c.link.seats.join=member(2) end
    clients[2]=makeClient("2",800)
    play(20)
    verify()
    -- A replacement seat joins the current campaign, including remote kills seen by the host.
    assert(not clients[2].guards[2].bIsAlive and not clients[2].guards[3].bIsAlive)
    clients[2].guards[4].bIsAlive=false
    play(10)
    for _,c in pairs(clients) do assert(not c.guards[4].bIsAlive) end
    clients[2]:enter("/Game/Levels/01_INDUSTRIAL/01_04/01_04_World","01_04",false)
    play(10)
    assert(not clients[4].names.join and clients[4].names.host and clients[4].names["3"])
    for _,c in pairs(clients) do
        c.link.loading=true
        c.link.beforeLoad()
        local count=c.positions
        c:advance()
        assert(count==c.positions,"sampled a player during a map change")
        c.link.loading=false
        c.link.generation=c.link.generation+1
        c:enter("/Game/Levels/01_INDUSTRIAL/01_03/01_03_world","01_03",false)
        c.link.afterLoad(false)
    end
    play(20)
    verify()
    for i,c in pairs(clients) do
        assert(#c.resumes==1 and c.resumes[1]:find("01_03_world generation=%d+ scopeReadyMs=%d+%.%d"))
        assert(not c.guards[4].bIsAlive, "lost shared history at "..i)
        assert(not c.guards[2].bIsAlive and not c.guards[3].bIsAlive, "lost seat history at "..i)
        if i==1 then c.link.hostKills={} end
        c.link.session.killRound=1
        c.link.beforeLoad()
        c.link.generation=c.link.generation+1
        c:enter(c.map,c.row,false)
    end
    play(20)
    verify()
    for i,c in pairs(clients) do
        assert(c.guards[2].bIsAlive and c.guards[3].bIsAlive and c.guards[4].bIsAlive, "post-menu replay at "..i)
    end
    -- Editing rules keeps each native channel, including its last sent sequence.
    for _,c in ipairs(clients) do
        local publish, last = c.link.publish, {}
        c.link.publish=function(data)
            local target, seq = data:match("^([1-4])[PX] (%d+)")
            seq = tonumber(seq)
            if seq > (last[target] or 0) then
                last[target] = seq
                publish(data)
            end
        end
        c.link.session.code="GR-100000"
    end
    play(90)
    for _,mode in ipairs({"expert","classic"}) do
        for _,c in ipairs(clients) do
            c.link.beforeLoad()
            c.link.generation=c.link.generation+1
            c:setPlaying(false)
            c.link.afterLoad(true)
        end
        play(4)
        for i,c in ipairs(clients) do
            c.link.session={seat=roles[i],connected=true,mode=mode,level=0,share=true,code=c.link.session.code}
            if i==1 then c.link.hostKills={} end
        end
        play(4)
        for _,c in ipairs(clients) do
            c.names={} -- Loading destroys the old world and its widgets.
            c.link.beforeLoad()
            c.link.generation=c.link.generation+1
            c:setPlaying(true)
            c:enter(c.map,c.row,mode=="expert")
            c.link.afterLoad(false)
        end
        play(20)
        verify()
        for i,c in ipairs(clients) do
            local class=mode=="expert" and (i==1 or i==3) and "bp_hardgamemode_c" or "bp_ghostrunnergamemode_c"
            assert(c.deviceScope=="/"..class.."_"..mode.."/"..c.row..c.map, "wrong device scope at "..i)
        end
    end
    print("PASS retained room: mixed builds, classic -> menu -> expert -> menu -> classic, 12 live routes")
    -- Steam elects the third player. Swap the two survivors into guest slots
    -- and check the same gameplay objects through an empty-room interval.
    local promoted=clients[3]
    local guest=clients[4]
    clients={[1]=promoted}
    promoted.link.seats={host=member(1)}
    promoted.link.session={seat="host",connected=false,mode="classic",level=0,share=true,consoles=true,pickups=true,code="GR-100000"}
    promoted.link.location=function() promoted.reported=true end
    promoted.inbox={}
    play(10)
    assert(promoted.reported and not next(promoted.names))
    clients[2]=guest
    for i,c in pairs(clients) do
        c.inbox={}
        c.link.seats={host=member(1),join=member(2)}
        c.link.session={seat=roles[i],connected=true,mode="classic",level=0,share=true,consoles=true,pickups=true,code="GR-100000"}
    end
    play(20)
    verify()
    promoted.guards[1].bIsAlive=false
    play(10)
    assert(not guest.guards[1].bIsAlive)
    print("PASS four clients: 12 routes, shared scan, no kill echoes, leave, seat replacement, split map, restart, role reassignment and rejoin")
    -- The lobby must resolve the other player's row even with no local pawn.
    guest:setPlaying(false)
    for _,c in pairs(clients) do
        c.link.seats.host.mode,c.link.seats.host.level="classic",3
        c.link.seats.join.mode,c.link.seats.join.level="menu",0
    end
    for _,row in ipairs({"01_01_vr1","01_01_vr2","01_01_bis","01_01"}) do
        promoted.link.beforeLoad()
        promoted.link.generation=promoted.link.generation+1
        promoted:enter("/Game/Maps/Test_"..row,row,false)
        play(8)
        for i,c in pairs(clients) do
            local expected
            if row~="01_01" then expected=row end
            assert(c.link.seats.host.segment==expected and not c.link.seats.host.segmentPending, "missing segment "..row.." at "..i)
        end
    end
    promoted:enter("/Game/Maps/Test_VR1","01_01_vr1",false)
    play(6)
    assert(guest.link.seats.host.segment=="01_01_vr1")
    play(70,2)
    assert(not guest.link.seats.host.segment and guest.link.seats.host.segmentPending)
    play(5)
    assert(guest.link.seats.host.segment=="01_01_vr1")
    -- A fresh info record can arrive before the first pose for the new map.
    guest.link.seats.host=member(1)
    guest.link.seats.host.mode,guest.link.seats.host.level="classic",3
    guest.inbox={}
    play(3,2)
    assert(guest.link.seats.host.segmentPending and not guest.link.seats.host.segment)
    play(3)
    assert(guest.link.seats.host.segment=="01_01_vr1" and not guest.link.seats.host.segmentPending)
    guest.link.seats.host.level=6
    play(4)
    assert(not guest.link.seats.host.segment and guest.link.seats.host.segmentPending)
    guest.link.seats.host.level=3
    guest.link.seats.host.mode="expert"
    play(4)
    assert(not guest.link.seats.host.segment)
    print("PASS VR roster: playing and menu, section changes, return, expiry, recovery and mismatch")
end
return init,test
