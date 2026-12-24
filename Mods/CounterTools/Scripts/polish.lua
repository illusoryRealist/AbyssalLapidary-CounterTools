local Surface = require('surface')
local M = {}

local TOOL_CLASS = '/Script/GCMC.ToolHandlingComponent'
local SCRUB_CLASS = '/Script/GCMC.SandpaperScrubComponent'
local SCRUB_FN = '/Script/GCMC.SandpaperScrubComponent:Scrub'
local CHUNK_CLASS = '/Script/Voxel.VoxelProceduralMeshComponent'
local MATH_PATH = '/Script/Engine.Default__KismetMathLibrary'

local DETAILS_PROP = 'Details_16_08FF735E42DE547762A391ADC75E158A'
local WHETSTONE_DURABILITY_PER_SEC = -0.4 -- 来自 BP_Tool_Whetstone 原版蓝图 ModifyDurability(DeltaSeconds * -0.4)
local BATCH = 24
local SCRUB_FRAME_BUDGET = 0.004
local SCAN_FRAME_BUDGET = 0.004
local INV_SQRT3 = 1.0 / math.sqrt(3.0)

local propsRegistered = false
local hasFaceIdxProp = false
local hookRegistered = false
local enabled = false
local verified = nil
local loggedFirstWork = false
local loggedOnce = {}
local reentering = false
local preState = nil
local cache = nil
local cachedChunkClass, cachedKmath = nil, nil
local logFn = function(msg) print('[CounterTools] ' .. tostring(msg) .. '\n') end

local function logOnce(tag, msg)
    if loggedOnce[tag] then return end
    loggedOnce[tag] = true
    logFn(msg)
end

local function dirKey(n)
    local qx = math.floor(n.X * 2 + 0.5)
    local qy = math.floor(n.Y * 2 + 0.5)
    local qz = math.floor(n.Z * 2 + 0.5)
    return ('%d:%d:%d'):format(qx, qy, qz)
end

local axes = {
    {X=1, Y=0, Z=0},
    {X=0, Y=1, Z=0},
    {X=0, Y=0, Z=1},
}

local function valid(o) return o and o:IsValid() end
local function vec(x, y, z) return {X=x, Y=y, Z=z} end
local function copy(p) return vec(p.X, p.Y, p.Z) end
local function add(a, b, t) return vec(a.X + t * b.X, a.Y + t * b.Y, a.Z + t * b.Z) end
local function sub(a, b) return vec(a.X - b.X, a.Y - b.Y, a.Z - b.Z) end
local function dot(a, b) return a.X * b.X + a.Y * b.Y + a.Z * b.Z end
local function len(v) return math.sqrt(dot(v, v)) end

local function normalize(v)
    local l = len(v)
    if l < 1e-8 then return vec(0, 0, 1) end
    return vec(v.X / l, v.Y / l, v.Z / l)
end

local function cross(a, b)
    return vec(
        a.Y * b.Z - a.Z * b.Y,
        a.Z * b.X - a.X * b.Z,
        a.X * b.Y - a.Y * b.X
    )
end

local function tangentFor(n)
    local ref = math.abs(n.Z) < 0.9 and vec(0, 0, 1) or vec(1, 0, 0)
    return normalize(cross(n, ref))
end

local function f64ToI64(x)
    return string.unpack('<i8', string.pack('<d', x))
end

local function i64ToF64(v)
    return string.unpack('<d', string.pack('<i8', v))
end

local function readVec64(obj, kx, ky, kz)
    return vec(i64ToF64(obj[kx]), i64ToF64(obj[ky]), i64ToF64(obj[kz]))
end

local function writeVec64(obj, kx, ky, kz, v)
    obj[kx] = f64ToI64(v.X)
    obj[ky] = f64ToI64(v.Y)
    obj[kz] = f64ToI64(v.Z)
end

local function isWhetstone(scrubComp)
    if not valid(scrubComp) then return false end
    local ok, owner = pcall(function() return scrubComp:GetOwner() end)
    if not ok or not valid(owner) then return false end
    local okName, fullName = pcall(function() return owner:GetFullName() end)
    if okName and type(fullName) == 'string' and fullName:find('BP_Tool_Whetstone', 1, true) then
        return true
    end
    local okCls, cls = pcall(function() return owner:GetClass() end)
    if okCls and valid(cls) then
        local okCName, cName = pcall(function() return cls:GetFullName() end)
        if okCName and type(cName) == 'string' and cName:find('BP_Tool_Whetstone', 1, true) then
            return true
        end
        local okFName, fName = pcall(function() return cls:GetFName():ToString() end)
        if okFName and type(fName) == 'string' and fName:find('BP_Tool_Whetstone', 1, true) then
            return true
        end
    end
    return false
end

local function registerProps()
    if propsRegistered then return true end
    if type(RegisterCustomProperty) ~= 'function' or not PropertyTypes then
        logOnce('noRCP', '抛光石全抛：缺少 RegisterCustomProperty 或 PropertyTypes，无法启用')
        return false
    end
    local toolCls = StaticFindObject(TOOL_CLASS)
    local scrubCls = StaticFindObject(SCRUB_CLASS)
    if not valid(toolCls) or not valid(scrubCls) then
        logOnce('noCls', '抛光石全抛：未找到 ToolHandlingComponent/SandpaperScrubComponent 类')
        return false
    end

    local i64 = PropertyTypes.Int64Property
    local i32 = PropertyTypes.IntProperty
    local f32 = PropertyTypes.FloatProperty
    local u8 = PropertyTypes.ByteProperty
    if not i64 or not f32 or not u8 then
        logOnce('noTypes', '抛光石全抛：缺少自定义属性类型定义')
        return false
    end

    -- UToolHandlingComponent::ToolTraceHit (FHitResult @ +0x318)
    -- FaceIndex (+0x00 -> 0x318), Location (+0x10 -> 0x328), ImpactPoint (+0x28 -> 0x340),
    -- Normal (+0x40 -> 0x358), ImpactNormal (+0x58 -> 0x370)
    local defs = {
        {Name='CT_LocX',  Type=i64, BelongsToClass=TOOL_CLASS, OffsetInternal=0x328},
        {Name='CT_LocY',  Type=i64, BelongsToClass=TOOL_CLASS, OffsetInternal=0x330},
        {Name='CT_LocZ',  Type=i64, BelongsToClass=TOOL_CLASS, OffsetInternal=0x338},
        {Name='CT_HitPX', Type=i64, BelongsToClass=TOOL_CLASS, OffsetInternal=0x340},
        {Name='CT_HitPY', Type=i64, BelongsToClass=TOOL_CLASS, OffsetInternal=0x348},
        {Name='CT_HitPZ', Type=i64, BelongsToClass=TOOL_CLASS, OffsetInternal=0x350},
        {Name='CT_NormX', Type=i64, BelongsToClass=TOOL_CLASS, OffsetInternal=0x358},
        {Name='CT_NormY', Type=i64, BelongsToClass=TOOL_CLASS, OffsetInternal=0x360},
        {Name='CT_NormZ', Type=i64, BelongsToClass=TOOL_CLASS, OffsetInternal=0x368},
        {Name='CT_HitNX', Type=i64, BelongsToClass=TOOL_CLASS, OffsetInternal=0x370},
        {Name='CT_HitNY', Type=i64, BelongsToClass=TOOL_CLASS, OffsetInternal=0x378},
        {Name='CT_HitNZ', Type=i64, BelongsToClass=TOOL_CLASS, OffsetInternal=0x380},

        -- USandpaperScrubComponent stroke state
        {Name='CT_PrevVX',      Type=i64, BelongsToClass=SCRUB_CLASS, OffsetInternal=0xc8},
        {Name='CT_PrevVY',      Type=i64, BelongsToClass=SCRUB_CLASS, OffsetInternal=0xd0},
        {Name='CT_PrevVZ',      Type=i64, BelongsToClass=SCRUB_CLASS, OffsetInternal=0xd8},
        {Name='CT_PrevMX',      Type=i64, BelongsToClass=SCRUB_CLASS, OffsetInternal=0xe0},
        {Name='CT_PrevMY',      Type=i64, BelongsToClass=SCRUB_CLASS, OffsetInternal=0xe8},
        {Name='CT_HasPrev',     Type=u8,  BelongsToClass=SCRUB_CLASS, OffsetInternal=0xf0},
        {Name='CT_RepairAccum', Type=f32, BelongsToClass=SCRUB_CLASS, OffsetInternal=0xf4},
        {Name='CT_DustCD',      Type=f32, BelongsToClass=SCRUB_CLASS, OffsetInternal=0x100},
    }
    if i32 then
        defs[#defs + 1] = {Name='CT_FaceIndex', Type=i32, BelongsToClass=TOOL_CLASS, OffsetInternal=0x318}
        hasFaceIdxProp = true
    else
        hasFaceIdxProp = false
    end
    for _, d in ipairs(defs) do
        RegisterCustomProperty(d)
    end
    propsRegistered = true
    return true
end

-- 首次触发时用官方 GetToolTraceHit 核对偏移，避免版本不一致造成越界写入。
local function verifyOffsets(station)
    if verified ~= nil then return verified end
    local ok, hit = pcall(function() return station:GetToolTraceHit() end)
    if not ok or not hit or not hit.ImpactPoint or not hit.ImpactNormal then
        verified = false
        logFn('抛光石全抛：无法通过 GetToolTraceHit 校验偏移，已退回原版抛光')
        return false
    end
    local okRead, p, n = pcall(function()
        return readVec64(station, 'CT_HitPX', 'CT_HitPY', 'CT_HitPZ'),
               readVec64(station, 'CT_HitNX', 'CT_HitNY', 'CT_HitNZ')
    end)
    if not okRead then
        verified = false
        logFn('抛光石全抛：读取自定义属性失败，已退回原版抛光')
        return false
    end
    local dp = len(sub(p, hit.ImpactPoint))
    local dn = len(sub(n, hit.ImpactNormal))
    if dp < 1e-3 and dn < 1e-3 then
        verified = true
        logFn('抛光石全抛：偏移校验通过，已启用原版规则全面抛光')
        return true
    end
    verified = false
    logFn(('抛光石全抛：偏移校验不匹配 (dp=%.4f dn=%.4f)，已退回原版抛光'):format(dp, dn))
    return false
end

local function asString(v)
    if type(v) == 'string' then return v end
    if v == nil then return nil end
    if type(v) == 'userdata' or type(v) == 'table' then
        if v.get then
            local ok, inner = pcall(function() return v:get() end)
            if ok and inner ~= nil then v = inner end
        end
        if type(v) == 'string' then return v end
        if v.ToString then
            local ok, s = pcall(function() return v:ToString() end)
            if ok then return s end
        end
    end
    return tostring(v)
end

local function readAbrasionRadius(details)
    local radius = 1.8
    if not details then return radius end
    pcall(function()
        if type(details) == 'table' then
            local direct = tonumber(details.AbrasionRadius)
            if direct then
                radius = direct
                return
            end
            for k, v in pairs(details) do
                if asString(k) == 'AbrasionRadius' then
                    local num = tonumber(asString(v))
                    if num then radius = num; return end
                end
            end
        elseif details.ForEach then
            details:ForEach(function(k, v)
                if asString(k) == 'AbrasionRadius' then
                    local num = tonumber(asString(v))
                    if num then radius = num end
                end
            end)
        end
    end)
    return math.max(0.1, math.min(5.0, radius))
end

local function resolveDetails(scrubComp, detailsP)
    local details = detailsP and detailsP:get()
    if details ~= nil and (type(details) ~= 'table' or next(details) ~= nil) then
        return details
    end
    local ok, fallback = pcall(function()
        local owner = scrubComp:GetOwner()
        local itemData = valid(owner) and owner['Item Data']
        return itemData and itemData[DETAILS_PROP]
    end)
    if ok and fallback ~= nil then return fallback end
    return details
end

local function traceNearest(chunks, from, to)
    local nearest, point, normal
    for _, part in ipairs(chunks) do
        local pos, n = {}, {}
        if valid(part) and part:K2_LineTraceComponent(from, to, true, false, false, pos, n, {}, {}) then
            local d = dot(sub(pos, from), sub(pos, from))
            if not nearest or d < nearest then
                nearest, point, normal = d, pos, n
            end
        end
    end
    return point, normal
end

local function getChunkClass()
    if not valid(cachedChunkClass) then cachedChunkClass = StaticFindObject(CHUNK_CLASS) end
    return cachedChunkClass
end

local function getKmath()
    if not valid(cachedKmath) then cachedKmath = StaticFindObject(MATH_PATH) end
    return cachedKmath
end

local function cellKey(gx, gy, gz)
    return ((gx + 0x80000) << 40) | ((gy + 0x80000) << 20) | (gz + 0x80000)
end

local function tryAddHit(plan, world, kmath, transform, from, to)
    local point, normal = traceNearest(plan.chunks, from, to)
    if not point or not normal then return end
    local wPos = copy(point)
    local wNorm = normalize(copy(normal))
    local center = plan.scanCenter
    local invCell = plan.invCell
    local gx = math.floor((wPos.X - center.X) * invCell)
    local gy = math.floor((wPos.Y - center.Y) * invCell)
    local gz = math.floor((wPos.Z - center.Z) * invCell)
    local grid = plan.grid
    local dedupDistSq = plan.dedupDistSq
    local planeTol = plan.planeTol
    for ox = -1, 1 do
        for oy = -1, 1 do
            for oz = -1, 1 do
                local bucket = grid[cellKey(gx + ox, gy + oy, gz + oz)]
                if bucket then
                    for _, existing in ipairs(bucket) do
                        local d = sub(wPos, existing.initWorldPos)
                        if dot(d, d) < dedupDistSq
                            and dot(wNorm, existing.initWorldNorm) > 0.95
                            and math.abs(dot(d, existing.initWorldNorm)) < planeTol then
                            return
                        end
                    end
                end
            end
        end
    end
    local lPos = copy(kmath:InverseTransformLocation(transform, wPos))
    local lNorm = normalize(copy(kmath:InverseTransformDirection(transform, wNorm)))
    local vPos = copy(world:GlobalToLocalFloatBP(wPos))
    local patch = {
        initWorldPos = wPos,
        initWorldNorm = wNorm,
        localPos = lPos,
        localNormal = lNorm,
        dirBucket = dirKey(lNorm),
        voxelPos = vPos,
        tangent = tangentFor(lNorm),
        dt = 0,
        move = 0,
        accum = 0,
        done = false,
    }
    plan.patches[#plan.patches + 1] = patch
    local gk = cellKey(gx, gy, gz)
    local bucket = grid[gk]
    if not bucket then
        bucket = {}
        grid[gk] = bucket
    end
    bucket[#bucket + 1] = patch
end

local function stepScan(plan, world, kmath, deadline)
    if plan.scanDone then return true end
    local rays = plan.rays
    local totalRays = rays and #rays or 0
    if not rays or plan.scanIdx > totalRays then
        plan.scanDone = true
        return true
    end
    local transform = world:GetTransform()
    local done = 0
    while plan.scanIdx <= totalRays do
        local r = rays[plan.scanIdx]
        plan.scanIdx = plan.scanIdx + 1
        tryAddHit(plan, world, kmath, transform, r[1], r[2])
        done = done + 1
        if done >= 24 and os.clock() >= deadline then
            return false
        end
    end
    plan.scanDone = true
    plan.rays = nil
    plan.grid = nil
    plan.chunks = nil
    if #plan.patches == 0 then
        local h = plan.scanHalf
        logOnce('emptyPlan', ('抛光石全抛：未命中任何可抛光表面（chunks=%d, half=%.2f/%.2f/%.2f）'):format(plan.chunkCount or 0, h.X, h.Y, h.Z))
    else
        logFn(('抛光石全抛：已采样 %d 个表面区域（真实半径 %.2f 体素 / %.2f cm，间距 %.2f cm）'):format(#plan.patches, plan.rVoxel, plan.rWorld, plan.spacing))
    end
    return true
end

local function buildPlan(world, owner, details, oreData)
    local chunkClass = getChunkClass()
    local kmath = getKmath()
    if not valid(chunkClass) or not valid(kmath) then return nil end

    local parts = world:K2_GetComponentsByClass(chunkClass)
    local chunks = {}
    for i = 1, #parts do
        local item = parts[i]
        local part = (item and item.get) and item:get() or item
        if valid(part) and part:IsVisible() then
            chunks[#chunks + 1] = part
        end
    end
    if #chunks == 0 then return nil end

    -- 优先使用矿石真实 CustomWorldBounds（避开 AVoxelWorld 全场景组件导致的超大包围盒）
    local center, half = Surface.bounds(world)
    if not center or not half then return nil end
    local minHalf = math.min(half.X, half.Y, half.Z)
    if minHalf <= 0 then return nil end

    local scale = world:GetActorScale3D()
    local minScale = math.min(math.abs(scale.X), math.abs(scale.Y), math.abs(scale.Z))
    local voxelSize = world.VoxelSize
    if minScale <= 0 or not voxelSize or voxelSize <= 0 then return nil end

    -- 与 C++ USandpaperScrubComponent::Scrub 一致，乘以工具 ActorScale3D（抛光石默认 0.75）
    local minOwnerScale = 1.0
    if valid(owner) and owner.GetActorScale3D then
        local okS, oscl = pcall(function() return owner:GetActorScale3D() end)
        if okS and oscl and oscl.X then
            local ms = math.min(math.abs(oscl.X), math.abs(oscl.Y), math.abs(oscl.Z))
            if ms > 0.01 then minOwnerScale = ms end
        end
    end

    local voxelWorldSize = math.max(0.01, minScale * voxelSize)
    local abrasionRadius = readAbrasionRadius(details)
    local rVoxel = math.max(0.5, math.min(16.0, (abrasionRadius * minOwnerScale) / voxelWorldSize))
    local rWorld = rVoxel * voxelWorldSize

    local e = {half.X, half.Y, half.Z}
    -- 面数多的宝石单个切面很小，且原版抛光按法线筛选只修同一朝向的体素；
    -- 采样必须细到接近单个体素，否则未被射线命中的小切面会漏抛。
    local spacing = math.max(voxelWorldSize * 0.9, rWorld * 0.35)
    local dedup = math.max(0.01, math.min(voxelWorldSize * 0.45, rWorld * 0.25))

    -- 直接在世界坐标系生成 AABB 采样射线，省去数千次 kmath:TransformLocation 反射调用，并支持按帧预算分片执行。
    local rays = {}
    -- 1. 六个正交方向网格采样
    for axis = 1, 3 do
        local a, b = axis % 3 + 1, (axis + 1) % 3 + 1
        local nx = math.max(3, math.min(24, math.ceil(2 * e[a] / spacing)))
        local ny = math.max(3, math.min(24, math.ceil(2 * e[b] / spacing)))
        local wDx = 2 * e[a] / nx
        local wDy = 2 * e[b] / ny
        local wDist = e[axis] + 2 * voxelWorldSize
        local axA, axB, axN = axes[a], axes[b], axes[axis]

        for sign = -1, 1, 2 do
            local sDist = sign * wDist
            for ix = 1, nx do
                local ox = (ix - (nx + 1) * 0.5) * wDx
                local baseX = center.X + axA.X * ox
                local baseY = center.Y + axA.Y * ox
                local baseZ = center.Z + axA.Z * ox
                for iy = 1, ny do
                    local oy = (iy - (ny + 1) * 0.5) * wDy
                    local mx = baseX + axB.X * oy
                    local my = baseY + axB.Y * oy
                    local mz = baseZ + axB.Z * oy
                    local dx, dy, dz = axN.X * sDist, axN.Y * sDist, axN.Z * sDist
                    rays[#rays + 1] = {
                        {X = mx + dx, Y = my + dy, Z = mz + dz},
                        {X = mx - dx, Y = my - dy, Z = mz - dz},
                    }
                end
            end
        end
    end

    -- 2. 八个斜角对角方向补采，专门覆盖宝石冠部/亭部 45 度斜面
    local diagDist = (len(half) + 2 * voxelWorldSize) * INV_SQRT3
    for sx = -1, 1, 2 do
        for sy = -1, 1, 2 do
            for sz = -1, 1, 2 do
                local dx, dy, dz = sx * diagDist, sy * diagDist, sz * diagDist
                rays[#rays + 1] = {
                    {X = center.X + dx, Y = center.Y + dy, Z = center.Z + dz},
                    {X = center.X - dx, Y = center.Y - dy, Z = center.Z - dz},
                }
            end
        end
    end

    local fullBrushVoxels = math.max(4, math.floor(math.pi * rVoxel * rVoxel * 0.75))
    local voxelNum = valid(oreData) and oreData.TotalVoxelNum or nil
    local plan = {
        worldAddr = world:GetAddress(),
        voxelNum = voxelNum,
        rVoxel = rVoxel,
        rWorld = rWorld,
        spacing = spacing,
        fullBrushVoxels = fullBrushVoxels,
        patches = {},
        chunks = chunks,
        chunkCount = #chunks,
        rays = rays,
        scanIdx = 1,
        scanDone = false,
        scanCenter = copy(center),
        scanHalf = copy(half),
        dedupDistSq = dedup * dedup,
        invCell = 1.0 / dedup,
        planeTol = voxelWorldSize * 0.7,
        grid = {},
        cursor = 1,
        repairedVoxels = 0,
        repairedDirs = {},
        repairedDirCount = 0,
        doneCount = 0,
        hadRepair = false,
        reopenActive = false,
        cycleStartRepaired = 0,
        blockedPoint = nil,
        blockedNorm = nil,
        nextLogTime = 0,
        allDoneLogged = false,
    }
    stepScan(plan, world, kmath, os.clock() + SCAN_FRAME_BUDGET)
    if plan.scanDone and #plan.patches == 0 then
        return nil
    end
    return plan
end

local function sameSurface(world, oreData)
    return valid(world) and valid(oreData)
        and cache.worldAddr == world:GetAddress() and cache.voxelNum == oreData.TotalVoxelNum
end

local function getPlan(world, owner, details, oreData)
    if cache and sameSurface(world, oreData) then return cache end
    cache = buildPlan(world, owner, details, oreData)
    return cache
end

local function onPreScrub(selfP, stationP, targetP, oreDataP, detailsP, countP, dtP)
    if reentering or not enabled then return end
    preState = nil
    local scrubComp = selfP and selfP:get()
    if not isWhetstone(scrubComp) then return end
    if not registerProps() then return end

    local station = stationP and stationP:get()
    local target = targetP and targetP:get()
    if not valid(station) or not valid(target) then
        logOnce('badArgs', '抛光石全抛：PreHook 收到的 station 或 target 无效')
        return
    end
    if not verifyOffsets(station) then return end

    local ok, state = pcall(function()
        return {
            scrubAddr = scrubComp:GetAddress(),
            hasPrev = scrubComp.CT_HasPrev,
            prevV = readVec64(scrubComp, 'CT_PrevVX', 'CT_PrevVY', 'CT_PrevVZ'),
            prevM = {X = i64ToF64(scrubComp.CT_PrevMX), Y = i64ToF64(scrubComp.CT_PrevMY)},
        }
    end)
    if ok then
        preState = state
    else
        logOnce('preRead', '抛光石全抛：读取擦拭前置状态失败：' .. tostring(state))
    end
end

local function readDurability(owner)
    if not valid(owner) or not owner.GetDurability then return nil, false end
    local out = {}
    local ok = pcall(function() owner:GetDurability(out, out, out) end)
    if ok and out.HasDurabilityDetail and type(out.Durability) == 'number' then
        return out.Durability, true
    end
    return nil, false
end

local function onPostScrub(selfP, stationP, targetP, oreDataP, detailsP, countP, dtP, updDetailsP, remCountP, repairedP, exhaustedP)
    if reentering or not enabled then return end
    local pre = preState
    preState = nil
    if not pre then return end

    local scrubComp = selfP and selfP:get()
    if not valid(scrubComp) or scrubComp:GetAddress() ~= pre.scrubAddr then return end

    local station = stationP and stationP:get()
    local target = targetP and targetP:get()
    local oreData = oreDataP and oreDataP:get()
    if not valid(station) or not valid(target) or not valid(oreData) then return end

    local dt = dtP and dtP:get() or 0
    local count = countP and countP:get() or 0
    if dt <= 0 or dt > 0.15 or count <= 0 then return end

    -- 读取本次原版 Scrub 结束后的状态，判断是否是一次有效擦拭动作
    local curHasPrev = scrubComp.CT_HasPrev
    if pre.hasPrev == 0 or curHasPrev == 0 then return end

    local curV = readVec64(scrubComp, 'CT_PrevVX', 'CT_PrevVY', 'CT_PrevVZ')
    local curMX = i64ToF64(scrubComp.CT_PrevMX)
    local curMY = i64ToF64(scrubComp.CT_PrevMY)
    local curAccum = scrubComp.CT_RepairAccum
    local curDustCD = scrubComp.CT_DustCD

    local dmx = curMX - pre.prevM.X
    local dmy = curMY - pre.prevM.Y
    local mouseDist = math.sqrt(dmx * dmx + dmy * dmy)
    local vDelta = sub(curV, pre.prevV)
    local vDist = len(vDelta)

    local origRepaired = repairedP and repairedP:get() or 0
    if origRepaired <= 0 and (mouseDist < 0.25 or mouseDist > 250.0 or vDist < 0.001 or vDist > 4.0) then
        return
    end
    local strokeMove = math.max(0.01, math.min(3.5, vDist > 0.001 and vDist or (dt * 12.0)))

    local owner = nil
    pcall(function() owner = scrubComp:GetOwner() end)
    local startDur, hasDur = readDurability(owner)
    if hasDur and startDur <= 0 then
        logOnce('zeroDur', '抛光石全抛：当前抛光石耐久已耗尽，停止额外抛光')
        return
    end

    local details = resolveDetails(scrubComp, detailsP)
    if details == nil then
        logOnce('noDetails', '抛光石全抛：无法读取工具 Details 参数')
        return
    end
    local kmath = getKmath()
    if not valid(kmath) then return end

    local plan = getPlan(target, owner, details, oreData)
    if not plan then return end
    if not plan.scanDone then
        stepScan(plan, target, kmath, os.clock() + SCAN_FRAME_BUDGET)
        if plan.scanDone and #plan.patches == 0 then
            cache = nil
            return
        end
    end
    if #plan.patches == 0 then return end
    if origRepaired > 0 then plan.hadRepair = true end

    -- 保存原版 HitResult（含 FaceIndex），确保结束后 100% 恢复
    local savedFaceIdx = hasFaceIdxProp and station.CT_FaceIndex or nil
    local savedLoc = readVec64(station, 'CT_LocX', 'CT_LocY', 'CT_LocZ')
    local savedHitP = readVec64(station, 'CT_HitPX', 'CT_HitPY', 'CT_HitPZ')
    local savedNorm = readVec64(station, 'CT_NormX', 'CT_NormY', 'CT_NormZ')
    local savedHitN = readVec64(station, 'CT_HitNX', 'CT_HitNY', 'CT_HitNZ')

    local total = #plan.patches
    local fullBrush = plan.fullBrushVoxels or 7
    local sameFaceDist = math.max(0.6, (plan.rWorld or 1.35) * 0.6)
    local executed = 0

    -- 仅为尚未到达 8% 下限的区域累计本次真实擦拭的 dt 与行程，跳过已抛完区域加速全覆盖
    local activeTotal = 0
    for _, patch in ipairs(plan.patches) do
        if not patch.done then
            patch.dt = math.min(0.14, patch.dt + dt)
            patch.move = math.min(3.5, patch.move + strokeMove)
            activeTotal = activeTotal + 1
        end
    end
    if activeTotal == 0 then
        if not plan.scanDone then return end
        if origRepaired <= 0 then
            -- 原版当前无修复：同一目标已完成，解除上次同点保护，后续新损伤可重新开启
            plan.blockedPoint = nil
            plan.blockedNorm = nil
            plan.reopenActive = false
            return
        end
        -- 若手下这一面仍有真实修复（说明矿石出现新损伤但体素总数未变），重置完成标记以继续全抛；
        -- 若同一原版点重开后仍无任何额外修复，则记录该点，避免每帧重开计划空转
        local sameBlocked = plan.blockedPoint and plan.blockedNorm
            and len(sub(savedHitP, plan.blockedPoint)) < sameFaceDist
            and dot(savedHitN, plan.blockedNorm) > 0.85
        if sameBlocked then return end
        local cycleRepaired = plan.repairedVoxels - (plan.cycleStartRepaired or 0)
        local hasBlocked = plan.blockedPoint ~= nil
        if plan.reopenActive and not hasBlocked and cycleRepaired <= 0 then
            plan.blockedPoint = copy(savedHitP)
            plan.blockedNorm = copy(savedHitN)
            return
        end
        plan.blockedPoint = nil
        plan.blockedNorm = nil
        plan.reopenActive = true
        plan.cycleStartRepaired = plan.repairedVoxels
        for _, patch in ipairs(plan.patches) do
            patch.done = false
            patch.dt = dt
            patch.move = strokeMove
        end
        plan.doneCount = 0
        plan.hadRepair = true
        activeTotal = #plan.patches
    end

    local extraRepaired = 0
    local extraActiveDt = 0
    local transform = target:GetTransform()
    local scrubDeadline = os.clock() + SCRUB_FRAME_BUDGET

    reentering = true
    local okRun, errRun = pcall(function()
        for _ = 1, total do
            if executed >= BATCH then break end
            if executed >= 1 and os.clock() >= scrubDeadline then break end
            if hasDur then
                local projectedDt = (origRepaired > 0) and (dt + extraActiveDt) or math.max(dt, extraActiveDt)
                if startDur + WHETSTONE_DURABILITY_PER_SEC * projectedDt <= 0 then
                    break
                end
            end

            local idx = plan.cursor
            plan.cursor = (idx % total) + 1
            local patch = plan.patches[idx]

            if not patch.done and patch.dt >= 0.015 and patch.move >= 0.04 then
                local wPos = copy(kmath:TransformLocation(transform, patch.localPos))
                local wNorm = normalize(copy(kmath:TransformDirection(transform, patch.localNormal)))
                local pMove = math.max(0.01, math.min(3.5, patch.move))
                local pDt = math.max(0.001, math.min(0.14, patch.dt))

                -- 本帧原版已在同一位置产生修复时跳过，避免同帧重复加成；
                -- 原版零修复时仍让该区域单独走一次原版 Scrub，避免误把刷头边缘尚未到下限的体素判成已完成
                local distCur = len(sub(wPos, savedHitP))
                local sameFace = distCur < sameFaceDist and dot(wNorm, savedHitN) > 0.85
                if sameFace and origRepaired > 0 then
                    patch.dt = 0
                    patch.move = 0
                else
                    executed = executed + 1
                    -- 关键：将 FaceIndex 置为 -1，使原版 ResolveHitVoxel (0x55dbef0) 跳过第一面三角形，改用本次 ImpactPoint 解析！
                    if hasFaceIdxProp then station.CT_FaceIndex = -1 end
                    writeVec64(station, 'CT_LocX', 'CT_LocY', 'CT_LocZ', wPos)
                    writeVec64(station, 'CT_HitPX', 'CT_HitPY', 'CT_HitPZ', wPos)
                    writeVec64(station, 'CT_NormX', 'CT_NormY', 'CT_NormZ', wNorm)
                    writeVec64(station, 'CT_HitNX', 'CT_HitNY', 'CT_HitNZ', wNorm)

                    -- 构造与当前帧鼠标一致的合法切向行程，完全走原版 C++ 逻辑与 8% 下限
                    local prevVoxel = add(patch.voxelPos, patch.tangent, pMove)
                    writeVec64(scrubComp, 'CT_PrevVX', 'CT_PrevVY', 'CT_PrevVZ', prevVoxel)
                    scrubComp.CT_PrevMX = f64ToI64(curMX - 10.0)
                    scrubComp.CT_PrevMY = f64ToI64(curMY)
                    scrubComp.CT_HasPrev = 1
                    scrubComp.CT_RepairAccum = patch.accum
                    scrubComp.CT_DustCD = 1.0

                    local outUpd, outS = {}, {}
                    scrubComp:Scrub(station, target, oreData, details, count, pDt, outUpd, outS, outS, outS)

                    patch.accum = scrubComp.CT_RepairAccum
                    patch.dt = 0
                    patch.move = 0

                    local rep = outS.RepairedVoxels or outUpd.RepairedVoxels or 0
                    if rep > 0 then
                        plan.hadRepair = true
                        extraRepaired = extraRepaired + rep
                        plan.repairedVoxels = plan.repairedVoxels + rep
                        if patch.dirBucket and not plan.repairedDirs[patch.dirBucket] then
                            plan.repairedDirs[patch.dirBucket] = true
                            plan.repairedDirCount = plan.repairedDirCount + 1
                        end
                        -- 按实际修复体素数相对单刷满面积的比例折算耗时，避免重叠边角重复扣耐久
                        local weight = math.min(1.0, rep / fullBrush)
                        extraActiveDt = extraActiveDt + pDt * weight
                    else
                        -- 已累计足够 dt/行程，C++ 计算出的 step >= 1（0.04*12*4≈1.92），零修复即可确认已达 8% 下限
                        patch.done = true
                        plan.doneCount = plan.doneCount + 1
                    end
                end
            end
        end
    end)

    -- 无论是否异常，始终 100% 恢复原版状态
    pcall(function()
        if hasFaceIdxProp and savedFaceIdx ~= nil then station.CT_FaceIndex = savedFaceIdx end
        writeVec64(station, 'CT_LocX', 'CT_LocY', 'CT_LocZ', savedLoc)
        writeVec64(station, 'CT_HitPX', 'CT_HitPY', 'CT_HitPZ', savedHitP)
        writeVec64(station, 'CT_NormX', 'CT_NormY', 'CT_NormZ', savedNorm)
        writeVec64(station, 'CT_HitNX', 'CT_HitNY', 'CT_HitNZ', savedHitN)

        writeVec64(scrubComp, 'CT_PrevVX', 'CT_PrevVY', 'CT_PrevVZ', curV)
        scrubComp.CT_PrevMX = f64ToI64(curMX)
        scrubComp.CT_PrevMY = f64ToI64(curMY)
        scrubComp.CT_HasPrev = curHasPrev
        scrubComp.CT_RepairAccum = curAccum
        scrubComp.CT_DustCD = curDustCD
    end)
    reentering = false

    if not okRun then
        logFn('抛光石全抛异常：' .. tostring(errRun))
        return
    end

    -- 按实际产生修复的额外表面耗时，复用原版 BP_Tool_Whetstone:ModifyDurability(DeltaSeconds * -0.4) 扣除耐久；
    -- 若 origRepaired == 0，由于下方回报了 repairedP > 0，原版自身会扣 1 份 dt，此处减去 dt 避免重复扣费。
    if extraActiveDt > 0 and valid(owner) and owner.ModifyDurability then
        local chargeDt = (origRepaired > 0) and extraActiveDt or math.max(0, extraActiveDt - dt)
        if chargeDt > 0 then
            local okDur, errDur = pcall(function()
                owner:ModifyDurability(WHETSTONE_DURABILITY_PER_SEC * chargeDt)
            end)
            if not okDur then
                logFn('抛光石耐久扣除异常：' .. tostring(errDur))
            else
                local remDur, stillHasDur = readDurability(owner)
                if stillHasDur and remDur <= 0 then
                    if exhaustedP and exhaustedP.set then
                        pcall(function() exhaustedP:set(true) end)
                    end
                    pcall(function()
                        if owner.StopUseTool then owner:StopUseTool() end
                    end)
                end
            end
        end
    end

    local now = os.clock()
    if extraRepaired > 0 then
        plan.allDoneLogged = false
        if not loggedFirstWork then
            loggedFirstWork = true
            plan.nextLogTime = now + 2.0
            logFn(('抛光石全抛生效：本次额外修复 %d 体素（覆盖 %d 朝向，已遵守 8%% 下限并按面扣耐久）'):format(extraRepaired, plan.repairedDirCount))
        elseif now >= plan.nextLogTime then
            plan.nextLogTime = now + 2.0
            logFn(('抛光石全抛进度：累计补修 %d 体素 · %d 朝向 · 已达下限 %d/%d 区域'):format(
                plan.repairedVoxels, plan.repairedDirCount, plan.doneCount, total))
        end
    elseif plan.scanDone and plan.doneCount >= total and not plan.allDoneLogged and plan.repairedVoxels > 0 then
        plan.allDoneLogged = true
        logFn(('抛光石全抛完成：累计补修 %d 体素 · %d 朝向 · 全部 %d 区域均达 8%% 下限'):format(
            plan.repairedVoxels, plan.repairedDirCount, total))
    end

    -- 若当前手下这一面已到 8%，但其他面仍在修复，回报修复体素数以维持原版反馈与耐久扣减；全部到 8% 后自然归零。
    if origRepaired == 0 and extraRepaired > 0 and repairedP and repairedP.set then
        repairedP:set(math.min(extraRepaired, 12))
    end
end

local function safePre(...)
    local ok, err = pcall(onPreScrub, ...)
    if not ok then
        preState = nil
        logFn('抛光石 PreHook 异常：' .. tostring(err))
    end
end

local function safePost(...)
    local ok, err = pcall(onPostScrub, ...)
    if not ok then
        reentering = false
        preState = nil
        logFn('抛光石 PostHook 异常：' .. tostring(err))
    end
end

function M.setLogger(fn)
    if type(fn) == 'function' then logFn = fn end
end

function M.setEnabled(v)
    enabled = v and true or false
    if not enabled then
        preState = nil
        cache = nil
        loggedFirstWork = false
    end
end

function M.isEnabled()
    return enabled
end

function M.getStatus(ore)
    -- 切割可能保留同一个控制器；等体素重算结束，再撤下旧表面的进度。
    if cache and valid(ore) and not ore.Calculating and not sameSurface(ore.CurrentVoxelWorld, ore['Output Data']) then
        M.resetCache()
    end
    local total = cache and #cache.patches or 0
    local finished = cache ~= nil and cache.scanDone == true and total > 0 and cache.doneCount >= total
    local pristine = finished and not cache.hadRepair
    return {
        enabled = enabled,
        verified = verified,
        totalPatches = total,
        donePatches = cache and cache.doneCount or 0,
        repairedVoxels = cache and cache.repairedVoxels or 0,
        repairedDirs = cache and cache.repairedDirCount or 0,
        finished = finished,
        pristine = pristine,
    }
end

function M.tryAttach()
    if hookRegistered then return true end
    local fn = StaticFindObject(SCRUB_FN)
    if not valid(fn) then return false end
    local propsOk = registerProps()
    local ok, err = pcall(function()
        RegisterHook(SCRUB_FN, safePre, safePost)
    end)
    if ok then
        hookRegistered = true
        logFn(('抛光石全抛已挂接（严格复用原版 Scrub 与 8%% 破损下限，属性=%s，FaceIndex=%s）'):format(
            tostring(propsOk), tostring(hasFaceIdxProp)))
        return true
    end
    logFn('抛光石全抛挂接失败：' .. tostring(err))
    return false
end

function M.resetCache()
    cache = nil
    loggedFirstWork = false
end

function M._resetForTest()
    propsRegistered = false
    hasFaceIdxProp = false
    hookRegistered = false
    enabled = false
    verified = nil
    loggedFirstWork = false
    loggedOnce = {}
    reentering = false
    preState = nil
    cache = nil
    cachedChunkClass, cachedKmath = nil, nil
end

return M
