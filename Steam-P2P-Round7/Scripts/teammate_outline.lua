-- Draw only the poseable mesh supplied by the matching peer. The game's custom
-- depth pass is shared with unrelated level actors, so it cannot isolate our team.
local system = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
local rendering = StaticFindObject("/Script/Engine.Default__KismetRenderingLibrary")
local mathLibrary = StaticFindObject("/Script/Engine.Default__KismetMathLibrary")
assert(mathLibrary and mathLibrary:IsValid(), "KismetMathLibrary unavailable")
assert(system and system:IsValid(), "KismetSystemLibrary unavailable")
assert(rendering and rendering:IsValid(), "KismetRenderingLibrary unavailable")
local resolution = 256
local bones = {
    -- socket, parent, radius in cm, optional helmet center in Head space
    {"Pelvis",      nil, 14},
    {"spine_01",      1, 12},
    {"spine_02",      2, 15},
    {"spine_03",      3, 18},
    {"neck_01",       4, 10},
    -- NoHood's helmet extends 21.65 cm along local -Y from the Head pivot.
    -- Fit the jaw, visor and rear shell separately so they turn with the head.
    {"Head",          5, 12.3, {X=-4.5, Y=0,     Z=0}},
    {"Head",          6, 11.5, {X=-6,   Y=-11,   Z=0}},
    {"Head",          7, 12.2, {X=2.5,  Y=-10.8, Z=0}},
}
for _, side in ipairs({"_l", "_r"}) do
    local base = #bones
    bones[base+1] = {"upperarm"..side,  4,     10}
    bones[base+2] = {"lowerarm"..side,  base+1, 6}
    bones[base+3] = {"hand"..side,      base+2, 5}
    bones[base+4] = {"middle_02"..side, base+3, 5}
    bones[base+5] = {"thigh"..side,     1,     10}
    bones[base+6] = {"calf"..side,      base+5, 7}
    bones[base+7] = {"foot"..side,      base+6, 7}
    bones[base+8] = {"ball"..side,      base+7, 7}
end
for _, bone in ipairs(bones) do bone[1] = FName(bone[1]) end

local function socket(rig, index)
    local pos = rig:GetSocketLocation(bones[index][1])
    return {X=pos.X, Y=pos.Y, Z=pos.Z}
end

local function dot(axis, x, y, z)
    return axis[1]*x + axis[2]*y + axis[3]*z
end

local function project(pc, rig, view, width, height)
    local hip = socket(rig, 1)
    local center = {}
    if not pc:ProjectWorldLocationToScreen(hip, center, false) then return end
    local right = view.right
    local offset = {X=hip.X + right[1]*100, Y=hip.Y + right[2]*100, Z=hip.Z + right[3]*100}
    local edge = {}
    if not pc:ProjectWorldLocationToScreen(offset, edge, false) then return end
    -- Derive pixels/cm from the live projection, including ultrawide FOV changes.
    local scale = (edge.X-center.X)/100
    local reach = 130*scale
    if scale <= 0 or center.X < -reach or center.X > width+reach
            or center.Y < -reach or center.Y > height+reach then return end

    local eye, ignored = {X=view.x,Y=view.y,Z=view.z}, {pc.Pawn}
    local function blocked(pos)
        return system:LineTraceSingle(pc, eye, pos, 0, false, ignored, 0, {}, true, {}, {}, 0)
    end
    local chest = socket(rig, 4)
    if not blocked(chest) and not blocked(hip) then return end

    -- Use the measured focal length to project the remaining joints in Lua.
    local focal = scale*dot(view.forward, hip.X-view.x, hip.Y-view.y, hip.Z-view.z)
    local points = {}
    local head = rig:GetSocketTransform(bones[6][1], 0) -- world space
    local helmet = {left=math.huge, top=math.huge, right=-math.huge, bottom=-math.huge}
    local samples = {[1]=hip, [4]=chest}
    local minX, maxX, minY, maxY = center.X, center.X, center.Y, center.Y
    for i, bone in ipairs(bones) do
        local pos = samples[i]
        if bone[4] then
            pos = mathLibrary:TransformLocation(head, bone[4])
        elseif not pos then
            pos = socket(rig, i)
        end
        local x, y, z = pos.X-view.x, pos.Y-view.y, pos.Z-view.z
        local depth = dot(view.forward, x, y, z)
        if depth <= 10 then return end
        local pixels = focal/depth
        local dx, dy = dot(right, x, y, z), dot(view.up, x, y, z)
        local rx, ry = bone[3]*pixels, bone[3]*pixels
        if bone[4] then
            -- Tangents to a sphere spread farther apart near the screen edges.
            -- Fit the horizontal and vertical bounds without inflating both axes.
            local span = depth*depth - bone[3]*bone[3]
            if span <= 0 then return end
            pixels = focal*depth/span
            rx = focal*bone[3]*math.sqrt(span + dx*dx)/span
            ry = focal*bone[3]*math.sqrt(span + dy*dy)/span
        end
        local point = {X=width/2 + pixels*dx, Y=height/2 - pixels*dy, rx=rx, ry=ry}
        minX, maxX = math.min(minX, point.X-rx), math.max(maxX, point.X+rx)
        minY, maxY = math.min(minY, point.Y-ry), math.max(maxY, point.Y+ry)
        if bone[4] then
            helmet.left, helmet.right = math.min(helmet.left, point.X-rx), math.max(helmet.right, point.X+rx)
            helmet.top, helmet.bottom = math.min(helmet.top, point.Y-ry), math.max(helmet.bottom, point.Y+ry)
        end
        points[i] = point
    end
    if maxX < 0 or minX > width or maxY < 0 or minY > height then return end
    local stroke = math.max(1.4, height/480)
    local size = math.max(maxX-minX, maxY-minY) + 4*stroke
    local x, y = (minX+maxX-size)/2, (minY+maxY-size)/2
    local ratio = resolution/size
    for _, point in ipairs(points) do
        point.X, point.Y = (point.X-x)*ratio, (point.Y-y)*ratio
        point.rx, point.ry = point.rx*ratio, point.ry*ratio
    end
    helmet.left, helmet.right = helmet.left-stroke, helmet.right+stroke
    helmet.top, helmet.bottom = helmet.top-stroke, helmet.bottom+stroke
    return {points=points, stroke=stroke*ratio, x=x/width, y=y/height, size=size/height, helmet=helmet}
end

-- Two opaque writes to the same RGBA target. Overlapping limbs share one
-- contour and the second pass replaces the interior alpha with a light tint.
local function layer(canvas, points, margin, color)
    local triangles = {}
    local function triangle(a, b, c)
        triangles[#triangles+1] = {
            V0_Pos=a, V1_Pos=b, V2_Pos=c,
            V0_Color=color, V1_Color=color, V2_Color=color,
        }
    end
    for i, point in ipairs(points) do
        local sides = bones[i][4] and 20 or 12
        canvas:K2_DrawPolygon(nil, {X=point.X,Y=point.Y}, {X=point.rx+margin,Y=point.ry+margin}, sides, color)
        local parent = points[bones[i][2]]
        if parent then
            local dx, dy = point.X-parent.X, point.Y-parent.Y
            local length = math.sqrt(dx*dx + dy*dy)
            if length > 0.01 then
                local nx, ny = -dy/length, dx/length
                local r = math.min(parent.rx, parent.ry) + margin
                local radius = math.min(point.rx, point.ry) + margin
                local a = {X=parent.X+nx*r,Y=parent.Y+ny*r}
                local b = {X=parent.X-nx*r,Y=parent.Y-ny*r}
                local c = {X=point.X+nx*radius,Y=point.Y+ny*radius}
                local d = {X=point.X-nx*radius,Y=point.Y-ny*radius}
                triangle(a,b,c)
                triangle(b,c,d)
            end
        end
    end
    canvas:K2_DrawTriangle(nil, triangles)
end

-- Moving the UMG image costs less than repainting the same animated pose.
local function samePose(previous, current)
    if previous == current then return true end
    if not previous or math.abs(previous.stroke-current.stroke) > 0.4 then return false end
    for i, point in ipairs(current.points) do
        local other = previous.points[i]
        if math.abs(point.X-other.X) > 0.5 or math.abs(point.Y-other.Y) > 0.5
                or math.abs(point.rx-other.rx) > 0.5 or math.abs(point.ry-other.ry) > 0.5 then return false end
    end
    return true
end

local transparent = {R=0,G=0,B=0,A=0}
local function paint(pc, entry, shape, color)
    if not entry.texture or not entry.texture:IsValid() then
        local rt = rendering:CreateRenderTarget2D(pc, resolution, resolution, 2, transparent, false)
        assert(rt and rt:IsValid(), "Cannot create teammate outline texture")
        entry.item:SetBrushResourceObject(rt)
        entry.slot:SetZOrder(-1)
        entry.texture = rt
    elseif samePose(entry.shape, shape) then
        return
    end
    entry.shape = nil
    rendering:ClearRenderTarget2D(pc, entry.texture, transparent)
    local draw, context = {}, {}
    rendering:BeginDrawCanvasToRenderTarget(pc, entry.texture, draw, {}, context)
    local ok, err = pcall(function()
        layer(draw.Canvas, shape.points, shape.stroke, color)
        layer(draw.Canvas, shape.points, 0, {R=color.R,G=color.G,B=color.B,A=0.18})
    end)
    rendering:EndDrawCanvasToRenderTarget(pc, context)
    if not ok then error(err) end
    entry.shape = shape
end

return {project=project, paint=paint}
