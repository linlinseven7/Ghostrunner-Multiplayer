local blendTime = 0.12
local takeoffTime, landingTime = 0.25, 0.42

return function(tracks)
    local key, started, lastSwing, airSince, landSince, swingSince

    local function reset()
        key, started, lastSwing, airSince, landSince, swingSince = nil, nil, nil, nil, nil, nil
    end

    local function sample(pose, now)
        local action = pose.action
        local nextKey, progress
        if action == "death" then
            nextKey = "death"
            airSince, landSince, swingSince = nil, nil, nil
        elseif action == "climb" or action == "climb-low" then
            nextKey = "climb"
            airSince, landSince, swingSince = nil, nil, nil
        elseif action == "jump" then
            airSince, landSince, swingSince = airSince or now, nil, nil
            local age = now - airSince
            if age < takeoffTime then
                nextKey, progress = "jumpStart", age / takeoffTime
            else
                nextKey = "jumpAir"
                progress = ((age - takeoffTime) / tracks.jumpAir.duration) % 1
            end
        else
            if airSince and pose.grounded and action == "none" then landSince = now end
            airSince = nil
            if pose.grounded and action == "none" then
                if lastSwing and pose.swing > lastSwing then
                    swingSince, landSince = now, nil
                end
                if swingSince and now - swingSince < tracks.swing.duration then
                    nextKey, progress = "swing", (now - swingSince) / tracks.swing.duration
                elseif landSince and now - landSince < landingTime then
                    nextKey, progress = "jumpLand", (now - landSince) / landingTime
                elseif pose.speed < 90 then
                    nextKey = "guard"
                end
            else
                landSince, swingSince = nil, nil
            end
        end
        local changed = nextKey ~= key or (nextKey == "swing" and swingSince == now)
        if changed then key, started = nextKey, now end
        lastSwing = pose.swing
        local age = now - (started or now)
        local clip = key and tracks[key]
        if clip and not progress then
            progress = age / clip.duration
            if key == "guard" then progress = progress % 1 end
        end
        -- A running player keeps the network-driven gait below the torso.
        local upperOnly = (key == "swing" or key == "jumpLand") and pose.speed >= 90
        return key, clip, progress, age / (key == "jumpStart" and 0.07 or blendTime), changed, upperOnly
    end

    return {sample = sample, reset = reset}
end
