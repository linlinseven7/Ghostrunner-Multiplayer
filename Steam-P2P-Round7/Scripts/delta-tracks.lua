local scripts = ... or assert(os.getenv("GHOSTRUNNER_COOP_SCRIPTS"))
local tracks = dofile(scripts .. "quaternius-tracks.lua")
tracks.clips = {}
return tracks
