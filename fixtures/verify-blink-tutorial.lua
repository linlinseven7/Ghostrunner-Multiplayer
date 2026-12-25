-- Ghostrunner Multiplayer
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

local blink = "/Game/Levels/Cyberspace/Furrashu_Tutorial/furasshu_tutorial"
local other = "/Game/Levels/Cyberspace/Nami_Tutorial"
local targets = {"EnemyA", "EnemyB", "EnemyC"}
local f = fixture(targets, blink)
local function out()
    return f.combat.outgoing(f.now)
end

local attempt, kills = f:sample(0, "blink-classic")
assert(attempt == 1 and kills == "-" and out() == "-")
f.combat.connect(true, true)
assert(f:apply(0.01, f:packet("EnemyA", "EnemyB")) == 0, "old peer replay killed a teaching target")
assert(f.enemies[1].bIsAlive and f.enemies[2].bIsAlive and f.enemies[3].bIsAlive)
f.enemies[1].bIsAlive, f.enemies[2].bIsAlive = false, false
f:sample(0.06, "blink-classic")
assert(out() == "-", "partial tutorial kills were published")
f:sample(0.12, "blink-classic", false, false, true)
f.enemies[1].bIsAlive, f.enemies[2].bIsAlive = true, true
f:sample(0.18, "blink-classic")
assert(f:apply(0.18, nil) == 0 and out() == "-", "old deaths replayed after checkpoint reset")
f.combat.connect(false)
f.combat.connect(true, true)
assert(f:apply(0.22, f:packet("EnemyA", "EnemyB")) == 0 and out() == "-", "reconnecting restored tutorial kills")

f.map = campaignMap
assert(f:sample(0.27, "section") == 2)
f.combat.connect(true, false)
assert(f:apply(0.28, f:packet("EnemyB")) == 1, "campaign replay did not resume")
f.enemies[2].bIsAlive = true

f.map = blink
assert(f:sample(0.33, "blink-expert") == 3)
f.combat.connect(true, true)
assert(f:apply(0.34, f:packet("EnemyB")) == 0 and out() == "-", "expert tutorial was not excluded")
assert(f.enemies[2].bIsAlive)

f.map = campaignMap
assert(f:sample(0.39, "section") == 4)
f.combat.connect(true, true)
assert(out() == f:packet("EnemyB").kills and f:apply(0.40, nil) == 1, "campaign history failed after tutorial")
f.enemies[2].bIsAlive = true

f.map = other
assert(f:sample(0.45, "other-cybervoid") == 5)
f.combat.connect(true, false)
assert(f:apply(0.46, f:packet("EnemyB")) == 1, "neighboring tutorial was also excluded")
print("PASS Blink classic/expert exclusion, partial local kills, old peer replay, checkpoint restart, reconnect, and campaign/neighboring map replay")
return 0
