local createCombat = assert(loadfile(modulePath))()
local map = "/Game/Levels/01_INDUSTRIAL/01_01/01_01_World"
local sub = "/Game/Levels/01_INDUSTRIAL/01_01/01_01_Combat"
local function object(address)
    return {IsValid = function(self) return not self.invalid end,
        GetAddress = function(self) return self.address end, address = address}
end
local function level(address, package)
    local result = object(address)
    function result:GetFullName() return "Level " .. package .. "." .. package:match("[^/]+$") .. ":PersistentLevel" end
    return result
end
local function enemy(address, outer, name)
    local result = object(address)
    result.bIsAlive, result.kills = true, 0
    function result:HasAnyFlags(flags) return flags == 0x00080000 end
    function result:GetOuter() return outer end
    function result:GetFName() return {ToString = function() return name end} end
    function result:IsA() return false end
    function result:KillEnemy()
        assert(self.bIsAlive)
        self.bIsAlive, self.kills = false, self.kills + 1
    end
    return result
end

local world = object(1)
world.PersistentLevel = level(2, map)
local function stream(address, loaded, outer)
    local result = object(address)
    result.LoadedLevel = loaded
    result.outer = outer or world
    function result:GetOuter() return self.outer end
    return result
end

local oldLevel = level(3, sub)
local oldStream = stream(4, oldLevel)
local oldEnemy = enemy(5, oldLevel, "Enemy")
local actors, streams = {oldEnemy}, {oldStream}
local namedSearches, streamSearches, enemySearches = 0, 0, 0
local gameplay = {GetStreamingLevel = function()
    namedSearches = namedSearches + 1
end}
local bossClass = object(10)
function StaticFindObject(class)
    if class == "/Script/Ghostrunner.BossBaseCharacter" then return bossClass end
end
function FName(name) return name end
function FindAllOf(class)
    if class == "EnemyBaseCharacter" then
        enemySearches = enemySearches + 1
        return actors
    elseif class == "LevelStreaming" then
        streamSearches = streamSearches + 1
        return streams
    end
end

local combat = createCombat()
local function sample(now, scope)
    return combat.sample(world, map, now, false, gameplay, scope or "section", false)
end
sample(0)
assert(namedSearches == 1 and streamSearches == 1, "the first alias must resolve through the slow path")
sample(0.52)
sample(1.04)
assert(namedSearches == 1 and streamSearches == 1 and enemySearches == 3,
    "unchanged aliases must reuse the verified stream without slowing actor discovery")

-- Keep the unloaded actor visible to FindAllOf, as can happen before collection.
oldStream.LoadedLevel = nil
local replacementLevel = level(6, sub)
local replacementStream = stream(7, replacementLevel)
local replacementEnemy = enemy(8, replacementLevel, "Enemy")
streams = {oldStream, replacementStream}
actors = {oldEnemy, replacementEnemy}
sample(1.56)
assert(namedSearches == 3 and streamSearches == 2 and enemySearches == 4,
    "late actors must trigger fresh discovery, with one global fallback per scan")
combat.connect(true, false)
combat.apply({kills = sub .. ":Enemy"}, false)
assert(oldEnemy.bIsAlive and replacementEnemy.kills == 1,
    "an unloaded actor cannot block or receive the replacement's replay")

-- A new scope clears the lookup cache even if the same world and stream stay active.
actors, streams = {replacementEnemy}, {replacementStream}
sample(2.08, "anotherSection")
assert(namedSearches == 4 and streamSearches == 3, "scope change must drop the stream cache")

-- A valid object that now belongs to another world cannot prove membership.
replacementStream.outer = object(9)
replacementEnemy.bIsAlive = true
sample(2.60, "anotherSection")
assert(namedSearches == 5 and streamSearches == 4, "a stream in another world must invalidate the cache")
combat.connect(true, false)
combat.apply({kills = sub .. ":Enemy"}, false)
assert(replacementEnemy.kills == 1, "a foreign-world stream must not be replayed")
print("Streaming alias cache, unchanged enemy discovery, late replacement replay and scope invalidation passed.")
