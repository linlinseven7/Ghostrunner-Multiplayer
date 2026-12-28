-- The launcher supplies the UTF-8 directory for Unreal's texture importer.
local textureFolder = "@TEXTURE_FOLDER@"
local token = "@PROBE_TOKEN@"
assert(#token == 32 and token:match("^[a-f0-9]+$"))
local folder = assert(os.getenv("LOCALAPPDATA")) .. "/GhostrunnerCoop/SteamProbe/" .. token .. "/"
assert(loadfile(folder .. "Scripts/lobby.lua"))(token, folder, textureFolder)
