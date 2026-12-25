-- The snapshot buffer deliberately holds missing players for up to two seconds.
-- Only a recently paired raw packet may authorize an action during that hold.
local function fresh(pose, now)
    return pose and pose.receivedAt and now >= pose.receivedAt and now - pose.receivedAt <= 0.25
end

local function valid(object)
    return object and object.IsValid and object:IsValid()
end

local function sameObject(a, b)
    return valid(a) and valid(b) and a:GetAddress() == b:GetAddress()
end

local function sameChapter(member, chapter)
    return member and chapter and chapter.number and chapter.number > 0
        and member.mode == chapter.mode and member.level == chapter.number
end

local function teleport(transport, frame, seat, selectedId)
    local room = transport.session
    if not room or not room.connected then return false, "请先连接房间" end
    if room.teleport ~= true then return false, "房主未开启队友传送" end
    if transport.loading or not frame or frame.room ~= room or frame.load ~= transport.generation
            or frame.round ~= room.killRound or frame.restarted or not frame.level then
        return false, "关卡正在切换，请稍后再试"
    end
    local member, self = transport.seats[seat], transport.seats[room.seat]
    if not member or not member.id or member.seat ~= seat or not self or self.id == member.id
            or (selectedId and selectedId ~= member.id) then
        return false, "队友已变更，请重新选择"
    end
    -- scope.match has checked the exact game mode, map, real/VR row and both
    -- visit acknowledgements. Recheck the live roster in case the panel was open.
    local pose = frame.targets[seat]
    local chapter = frame.chapter
    if not pose or not sameChapter(member, chapter) or not sameChapter(self, chapter) then
        return false, "请与队友进入同一模式、关卡和区域"
    end
    if pose.identity ~= (member.identity or member.id) then return false, "队友已变更，请重新选择" end
    local pawn, world, gameplay = frame.pawn, frame.world, frame.gameplay
    if not valid(gameplay) or not valid(world) or not valid(pawn) or not valid(frame.pc)
            or not sameObject(frame.pc.Pawn, pawn) or not sameObject(pawn:GetWorld(), world)
            or not sameObject(gameplay:GetPlayerController(world, 0), frame.pc) then
        return false, "当前角色已变更，请稍后再试"
    end
    if not chapter.killRun and (not valid(chapter.sequence)
            or chapter.sequence:GetCurrentLevel():ToString():lower() ~= chapter.row
            or not valid(chapter.instance) or chapter.instance:GetIsHardMode() ~= (chapter.mode == "expert")) then
        return false, "所在区域已变更，请稍后再试"
    end
    if not fresh(pose, gameplay:GetRealTimeSeconds(pawn)) then return false, "队友位置已过期，请稍后再试" end
    local movement, capsule = pawn.CharacterMovement, pawn.CapsuleComponent
    if frame.dead or pawn.bIsPlayerDead ~= false or pose.action == "death" then
        return false, "请等待双方复活"
    end
    if not valid(movement) or not valid(capsule) or not movement:IsMovingOnGround()
            or pawn.bIsSliding or pawn.bIsDashing or pawn.bIsDashingInAir or pawn.bOnWall or pawn.bIsClimbingWall
            or not pose.grounded or pose.dashing or (pose.action ~= "none" and pose.action ~= "crouch") then
        return false, "请等待双方在地面站稳"
    end

    -- The wire Z is normalized to a standing capsule. Query the local collision
    -- scene too: the remote platform may be absent or at a different height.
    local destination = {X=pose.x, Y=pose.y, Z=pose.z - 88 + capsule:GetScaledCapsuleHalfHeight()}
    local floor = {}
    movement:K2_FindFloor(destination, floor)
    if not floor.bWalkableFloor or not floor.FloorDist or math.abs(floor.FloorDist) > 12 then
        return false, "队友脚下没有安全落点"
    end
    if not pawn:K2_TeleportTo(destination, pawn:K2_GetActorRotation()) then
        return false, "落点被阻挡，请让队友移到空旷处"
    end
    movement:StopMovementImmediately()
    return true, "已传送到队友身边"
end

return function(transport, report)
    local function tryTeleport(frame, seat, selectedId)
        local ok, moved, message = pcall(teleport, transport, frame, seat, selectedId)
        if ok then return moved, message end
        report("[GhostrunnerCoop] Teleport: " .. tostring(moved) .. "\n")
        return false, "传送失败，请稍后再试"
    end

    return {teleport=tryTeleport}
end
