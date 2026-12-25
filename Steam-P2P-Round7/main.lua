-- Run.ps1 inserts only the 32-digit launch identifier for this check.
local token = "@PROBE_TOKEN@"
assert(#token == 32 and token:match("^[a-f0-9]+$"))
local folder = assert(os.getenv("LOCALAPPDATA")) .. "/GhostrunnerCoop/SteamProbe/" .. token .. "/"
assert(loadfile(folder .. "Scripts/lobby.lua"))(token, folder)
