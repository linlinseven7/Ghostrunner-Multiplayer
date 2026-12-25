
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

local names = {}
for index = 1, 256 do names[index] = "Enemy" .. index end
local f = fixture(names)
f:sample(0, "sectionA")
f.combat.connect(true, false)
local pose = f:packet("Enemy1")
assert(f:apply(0.01, pose) == 1)

-- Count full enemy table walks independently of UE stubs.
local originalNext = next
local calls = 0
next = function(...)
    calls = calls + 1
    return originalNext(...)
end
for index = 1, 20 do
    local now = 0.51 + index * 0.051
    f:sample(now, "sectionA")
    assert(f:apply(now, pose) == 0)
end
next = originalNext
print(("Idle replay iterator steps: %d across 20 combat updates and 256 enemies"):format(calls))

-- A new key arrives before its enemy streams in. A later scan still finds it.
local f2 = fixture({"EnemyA","EnemyLate"})
local late = table.remove(f2.enemies)
f2:sample(0, "sectionA")
f2.combat.connect(true, false)
local latePacket = f2:packet("EnemyLate")
assert(f2:apply(0.03, latePacket) == 0)
table.insert(f2.enemies, late)
f2:sample(0.6, "sectionA")
assert(f2:apply(0.6, latePacket) == 1)
assert(f2.calls[1] == "EnemyLate")
late.bIsAlive = true
f2:sample(0.66, "sectionA")
assert(f2:apply(0.66, nil) == 1, "Retained kill should be applied again after enemy revival")
print("Delayed appearance and retained replay after enemy revival passed.")
