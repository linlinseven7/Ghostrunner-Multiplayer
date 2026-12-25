return function(delaySeconds)
    local samples = {}
    local maxDelay = 0.140
    local generation = 0
    local delay, wanted, lastSample = delaySeconds, delaySeconds, nil
    local function bufferMs() return delay * 1000 end

    local function reset()
        samples = {}
        generation = generation + 1
        delay, wanted, lastSample = delaySeconds, delaySeconds, nil
    end

    local function push(pose, time)
        local last = samples[#samples]
        if last then
            if time < last.time then return end
            local previous = last.pose
            local dx, dy, dz = pose.x - previous.x, pose.y - previous.y, pose.z - previous.z
            if pose.map ~= previous.map or pose.attempt ~= previous.attempt
                or (previous.action == "death" and pose.action ~= "death")
                or time - last.time > 0.25 or dx * dx + dy * dy + dz * dz >= 800 * 800 then
                reset()
            elseif time == last.time then
                pose.generation = generation
                last.pose = pose
                return
            else
                -- A late arrival raises this peer's buffer. Recover gradually on a steady link.
                local gap = time - last.time
                wanted = math.max(delaySeconds, wanted - gap * 0.015)
                if gap > delaySeconds then wanted = math.max(wanted, math.min(maxDelay, gap + 0.012)) end
            end
        end
        pose.generation = generation
        samples[#samples + 1] = {pose = pose, time = time}
        if #samples > 16 then table.remove(samples, 1) end
    end

    local function sample(now)
        if #samples == 0 then return nil end
        -- Slew the playback clock so an increase never rewinds an already shown frame.
        local dt = lastSample and math.max(0, now - lastSample) or 0
        lastSample = now
        -- With less than one gameplay tick left, stretch the last known
        -- segment before it runs dry. Do not project through walls or deaths.
        local remaining = samples[#samples].time - (now - delay)
        if #samples > 1 and remaining < 0.015 then
            delay = math.min(maxDelay, delay + math.min(dt, 1/30) * 0.60)
        else
            delay = delay + math.max(-dt * 0.04, math.min(dt * 0.16, wanted - delay))
        end
        local playback = now - delay
        while #samples > 1 and samples[2].time <= playback do
            table.remove(samples, 1)
        end
        local first, second = samples[1], samples[2]
        local a = first.pose
        if not second or playback <= first.time then return a, false end
        local b = second.pose
        local fraction = (playback - first.time) / (second.time - first.time)
        local turn = (b.yaw - a.yaw + 180) % 360 - 180
        local function blend(from, to)
            return from and to and from + (to - from) * fraction or from or to
        end
        local aimYaw = a.aimYaw or b.aimYaw
        if a.aimYaw and b.aimYaw then
            local aimTurn = (b.aimYaw - a.aimYaw + 180) % 360 - 180
            aimYaw = (a.aimYaw + aimTurn * fraction + 180) % 360 - 180
        end
        return {
            x = a.x + (b.x - a.x) * fraction,
            y = a.y + (b.y - a.y) * fraction,
            z = a.z + (b.z - a.z) * fraction,
            yaw = (a.yaw + turn * fraction + 180) % 360 - 180,
            speed = a.speed + (b.speed - a.speed) * fraction,
            grounded = a.grounded,
            action = a.action,
            swing = a.swing,
            attempt = a.attempt,
            generation = a.generation,
            vx = blend(a.vx, b.vx),
            vy = blend(a.vy, b.vy),
            pitch = blend(a.pitch, b.pitch),
            aimYaw = aimYaw,
            dashing = a.dashing,
        }, true
    end

    return {push = push, sample = sample, reset = reset, bufferMs = bufferMs}
end
