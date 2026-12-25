
local createCombat = assert(loadfile(modulePath))()
local campaignMap = "/Game/Levels/01_INDUSTRIAL/01_01/01_01_World"
local killRunMap = "/Game/Levels/KILLRUN/KILLRUN_01/Killrun_01_World"
local bossClass = {IsValid = function() return true end}
local beaconClass = {IsValid = function() return true end}
local searched
function FindAllOf(class)
    if class == "EnemyBaseCharacter" then return searched end
    return {}
end
function StaticFindObject(path)
    if path == "/Script/Ghostrunner.BossBaseCharacter" then return bossClass end
    if path == "/Script/Ghostrunner.EnemyShieldBeaconCharacter" then return beaconClass end
end

local function fixture(names, map)
    local f = {map = map or campaignMap, now = 0, calls = {}, enemies = {}, combat = createCombat()}
    local level = {
        IsValid = function() return true end,
        GetAddress = function() return 2 end,
        GetFullName = function() return "Level " .. f.map .. "." .. f.map:match("[^/]+$") .. ":PersistentLevel" end,
    }
    f.world = {GetAddress = function() return 1 end, PersistentLevel = level}
    f.gameplay = {GetTimeSeconds = function() return f.now end}
    for i, name in ipairs(names) do
        f.enemies[i] = {
            name = name,
            bIsAlive = true,
            IsValid = function() return true end,
            GetAddress = function() return i + 2 end,
            HasAnyFlags = function(_, flag) return flag == 0x00080000 end,
            GetOuter = function() return level end,
            GetFName = function() return {ToString = function() return name end} end,
            IsA = function(_, class) return class == beaconClass and name == "EnemyBeacon" end,
            KillEnemy = function(self, deathType, instigator)
                assert(deathType == 0 and instigator == nil, "native death parameters changed")
                f.calls[#f.calls + 1] = self.name
                if f.blockFirst and not f.blocked then f.blocked = self.name end
                if f.blocked ~= self.name then self.bIsAlive = false end
            end,
        }
    end
    function f:sample(now, scope, killRun, restarted, dead)
        self.now, searched = now, self.enemies
        return self.combat.sample(self.world, self.map, now, dead == true, self.gameplay, scope, killRun == true, restarted)
    end
    function f:apply(now, pose, dead, killRun)
        self.now = now
        local before = #self.calls
        self.combat.apply(pose, dead == true, killRun == true)
        return #self.calls - before
    end
    function f:packet(...)
        local names = {...}
        for i, name in ipairs(names) do names[i] = self.map .. ":" .. name end
        return {kills = table.concat(names, ",")}
    end
    return f
end

local tests = {
    {"cap and drain retained packet", function()
        local f = fixture({"EnemyA","EnemyB","EnemyC","EnemyD"})
        f:sample(0, "sectionA")
        f.combat.connect(true, false)
        local pose = f:packet("EnemyA", "EnemyB", "EnemyC", "EnemyD")
        local now = 0
        local first = f:apply(now, pose)
        assert(first == 1, "initial native call count: expected 1, got " .. first)
        for i = 2, 4 do
            now = now + 0.051
            f:sample(now, "sectionA")
            assert(f:apply(now, i % 2 == 0 and pose or nil) == 1, "replay did not drain retained packet")
        end
        assert(f:apply(0.31, pose) == 0, "replayed an already dead target")
        assert(#f.calls == 4, "four kills should be performed by four updates")
    end},
    {"blocked target does not starve others", function()
        local f = fixture({"EnemyA","EnemyB","EnemyC","EnemyD"})
        f:sample(0, "sectionA")
        f.combat.connect(true, false)
        f.blockFirst = true
        local pose = f:packet("EnemyA", "EnemyB", "EnemyC", "EnemyD")
        for i = 1, 4 do
            assert(f:apply(i * 0.051, pose) == 1, "blocked target exceeded per-update native call cap")
        end
        local distinct = {}
        for _, name in ipairs(f.calls) do distinct[name] = true end
        for _, enemy in ipairs(f.enemies) do
            assert(distinct[enemy.name], "blocked first target starved " .. enemy.name)
        end
        local blocked = f.blocked
        f.blockFirst, f.blocked = false, nil
        assert(f:apply(0.3, nil) == 1 and f.calls[#f.calls] == blocked, "blocked target was not retried")
    end},
    {"beacon delay and regular targets", function()
        local f = fixture({"EnemyBeacon","EnemyA"})
        f:sample(0, "sectionA")
        f.combat.connect(true, false)
        local pose = f:packet("EnemyBeacon", "EnemyA")
        assert(f:apply(0, pose) == 1 and f.calls[1] == "EnemyA", "ready ordinary target was blocked by beacon")
        assert(f:apply(0.05, pose) == 0, "beacon replayed before respawn protection delay")
        assert(f:apply(0.16, nil) == 1 and f.calls[2] == "EnemyBeacon", "beacon was not replayed after its delay")
    end},
    {"normal scope history populated and isolated", function()
        local f = fixture({"EnemyA","EnemyB","EnemyC"})
        f:sample(0, "sectionA")
        f.combat.connect(true, false)
        assert(f:apply(0.02, f:packet("EnemyA", "EnemyB")) == 1)
        f:sample(0.08, "sectionB")
        f.combat.connect(true, false)
        assert(f:apply(0.1, nil) == 0, "old queued kill leaked into new section")
        assert(f:apply(0.11, f:packet("EnemyC")) == 1 and f.calls[#f.calls] == "EnemyC", "new section's enemy did not replay")
        f:sample(0.21, "sectionA")
        f.combat.connect(true, true)
        assert(f.combat.outgoing(0.21) == f:packet("EnemyA", "EnemyB").kills, "history was lost when returning to original section")
        assert(f:apply(0.22, nil) == 1, "old section's retained kill did not resume")
    end},
    {"killrun attempt reset", function()
        local f = fixture({"EnemyA","EnemyB"}, killRunMap)
        f:sample(0, "route1", true)
        f.combat.connect(true, false)
        assert(f:apply(0, f:packet("EnemyA", "EnemyB"), false, true) == 1)
        for _, enemy in ipairs(f.enemies) do enemy.bIsAlive = true end
        local _, _, revived = f:sample(0.055, "route1", true)
        assert(revived, "quick restart failed to detect a revived killed actor")
        assert(f:apply(0.11, nil, false, true) == 0, "old queued kill leaked into restarted attempt")
    end},
    {"replay waits for player respawn", function()
        local f = fixture({"EnemyA","EnemyB"})
        f:sample(0, "sectionA")
        f.combat.connect(true, false)
        local pose = f:packet("EnemyA", "EnemyB")
        assert(f:apply(0, pose, true) == 0, "remote enemies were processed during local death")
        f:sample(0.051,"sectionA", false, false, true)
        f:sample(0.102,"sectionA")
        assert(f:apply(0.102, nil) == 1)
        assert(f:apply(0.152, nil) == 1)
    end},
}
local failed = 0
for _, test in ipairs(tests) do
    local ok, err = pcall(test[2])
    if ok then
        print("PASS " .. test[1])
    else
        print("FAIL " .. test[1] .. ": " .. tostring(err))
        failed = failed + 1
    end
end
print(("%d/%d passed"):format(#tests - failed, #tests))
return failed
