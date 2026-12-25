-- 线锯切面辅助：
-- 1. 底层 C++ (VoxelSeparationSawLibrary / SeparationSawWork) 在矿石局部坐标系下支持全部 9 个切割平面：
--    3 个直切面（X / Y / Z）+ 6 个 45° 斜面（X±Y / X±Z / Y±Z）。
-- 2. UE4SS 对蓝图 UFunction 的 RegisterHook 在原版函数执行后触发（PostHook）。
--    因此我们在每帧缓存翻转前的真实姿态 lastObserved，在 OnToolAdjust2_Event 后置钩子中基于翻转前状态
--    直接按顺序切换到下一个切割面（直切 1/3..3/3 -> 斜面 1/6..6/6），自动朝向镜头进刀，彻底消除死循环。
local M = {}

local HANDLING = '/Script/GCMC.ToolHandlingComponent'
local SAW_CLASS_PREFIX = '^BP_Tool_CopingSaw'
local SAW_ROTATE_HOOK = '/Game/AGCMC/OreAndGem/Workbench/Tool/Saw/BP_Tool_CopingSaw_Separation.BP_Tool_CopingSaw_Separation_C:OnToolAdjust1_Event'
local SAW_TURN_HOOK = '/Game/AGCMC/OreAndGem/Workbench/Tool/Saw/BP_Tool_CopingSaw_Separation.BP_Tool_CopingSaw_Separation_C:OnToolAdjust2_Event'

-- 固定顺序的全部 9 个合法切割平面（矿石局部坐标系下的规范法向量）
local PLANES = {
    { id = 1, kind = 'ortho', label = '直切 1/3', normal = { X = 1, Y = 0, Z = 0 } },
    { id = 2, kind = 'ortho', label = '直切 2/3', normal = { X = 0, Y = 1, Z = 0 } },
    { id = 3, kind = 'ortho', label = '直切 3/3', normal = { X = 0, Y = 0, Z = 1 } },
    { id = 4, kind = 'diag',  label = '斜面 1/6', normal = { X = 1, Y = 1, Z = 0 } },
    { id = 5, kind = 'diag',  label = '斜面 2/6', normal = { X = 1, Y = -1, Z = 0 } },
    { id = 6, kind = 'diag',  label = '斜面 3/6', normal = { X = 1, Y = 0, Z = 1 } },
    { id = 7, kind = 'diag',  label = '斜面 4/6', normal = { X = 1, Y = 0, Z = -1 } },
    { id = 8, kind = 'diag',  label = '斜面 5/6', normal = { X = 0, Y = 1, Z = 1 } },
    { id = 9, kind = 'diag',  label = '斜面 6/6', normal = { X = 0, Y = 1, Z = -1 } },
}

local AXIS_NAMES = { 'X', 'Y', 'Z' }

local station, player, handler
local hookAttached = false
local hookEnhanced = true
local lastObserved = nil
local lockedPlaneIdx = nil
local lockedPlaneK = nil
local uiDirty = false
local lastNotice = nil
local cachedMath, cachedGS
local cachedToolId, cachedToolIsSaw = nil, false
local nextObservePoll = 0
local logFn = function(msg) print('[CounterTools] ' .. tostring(msg) .. '\n') end

local function valid(o) return o and o:IsValid() end
local function addr(o) return valid(o) and o:GetAddress() or nil end

local function ivec(x, y, z)
    return { X = x, Y = y, Z = z }
end

local function axisVec(idx, sign)
    sign = (sign and sign < 0) and -1 or 1
    if idx == 1 then return ivec(sign, 0, 0) end
    if idx == 2 then return ivec(0, sign, 0) end
    return ivec(0, 0, sign)
end

local function axisComp(v, idx)
    if idx == 1 then return v.X end
    if idx == 2 then return v.Y end
    return v.Z
end

local function cross(a, b)
    return ivec(
        a.Y * b.Z - a.Z * b.Y,
        a.Z * b.X - a.X * b.Z,
        a.X * b.Y - a.Y * b.X
    )
end

local function dot(a, b)
    return a.X * b.X + a.Y * b.Y + a.Z * b.Z
end

local function gcd(a, b)
    a, b = math.abs(a), math.abs(b)
    while b ~= 0 do a, b = b, a % b end
    return a
end

local function l1(v)
    return math.abs(v.X) + math.abs(v.Y) + math.abs(v.Z)
end

local function isUnitAxis(v)
    return type(v) == 'table'
        and type(v.X) == 'number' and type(v.Y) == 'number' and type(v.Z) == 'number'
        and l1(v) == 1
        and math.floor(v.X) == v.X and math.floor(v.Y) == v.Y and math.floor(v.Z) == v.Z
end

local function unitAxisIndex(v)
    if not isUnitAxis(v) then return nil, nil end
    if v.X ~= 0 then return 1, v.X > 0 and 1 or -1 end
    if v.Y ~= 0 then return 2, v.Y > 0 and 1 or -1 end
    return 3, v.Z > 0 and 1 or -1
end

local function canonicalNormal(v)
    local x, y, z = math.floor(v.X + 0.5), math.floor(v.Y + 0.5), math.floor(v.Z + 0.5)
    local g = gcd(gcd(x, y), z)
    if g == 0 then return nil end
    x, y, z = x // g, y // g, z // g
    if x < 0 or (x == 0 and y < 0) or (x == 0 and y == 0 and z < 0) then
        x, y, z = -x, -y, -z
    end
    return ivec(x, y, z)
end

local function sameVec(a, b)
    return a and b and a.X == b.X and a.Y == b.Y and a.Z == b.Z
end

-- 与引擎 C++ SawDirHelper (0x144c342c0) 完全一致的锯条方向公式
function M.bladeAxis(baseBlade, baseCut, step)
    if not isUnitAxis(baseBlade) or not isUnitAxis(baseCut) or dot(baseBlade, baseCut) ~= 0 then
        return nil
    end
    local negCut = ivec(-baseCut.X, -baseCut.Y, -baseCut.Z)
    local side = cross(negCut, baseBlade)
    local s = ((math.floor(tonumber(step) or 0) % 4) + 4) % 4
    if s == 0 then
        return ivec(baseBlade.X, baseBlade.Y, baseBlade.Z)
    elseif s == 1 then
        return ivec(baseBlade.X - side.X, baseBlade.Y - side.Y, baseBlade.Z - side.Z)
    elseif s == 2 then
        return ivec(-side.X, -side.Y, -side.Z)
    else
        return ivec(-(baseBlade.X + side.X), -(baseBlade.Y + side.Y), -(baseBlade.Z + side.Z))
    end
end

function M.planeIndex(baseBlade, baseCut, step)
    local blade = M.bladeAxis(baseBlade, baseCut, step)
    if not blade then return nil end
    local n = canonicalNormal(cross(blade, baseCut))
    if not n then return nil end
    for i, p in ipairs(PLANES) do
        if sameVec(n, p.normal) then return i end
    end
    return nil
end

function M.getPlanes()
    return PLANES
end

local function pickBaseBlade(cutAxisIdx, localRight, fallbackBlade)
    local bestIdx, bestScore, bestSign
    for i = 1, 3 do
        if i ~= cutAxisIdx then
            local comp = localRight and axisComp(localRight, i) or nil
            local score = comp and math.abs(comp) or 0
            if not bestIdx or score > bestScore + 1e-4 then
                bestIdx = i
                bestScore = score
                bestSign = (comp and comp < 0) and -1 or 1
            end
        end
    end
    if (not localRight or bestScore < 1e-3) and isUnitAxis(fallbackBlade) then
        local fbIdx, fbSign = unitAxisIndex(fallbackBlade)
        if fbIdx and fbIdx ~= cutAxisIdx then
            return axisVec(fbIdx, fbSign)
        end
    end
    return axisVec(bestIdx, bestSign)
end

local function pickAxisSign(axisIdx, localLook, fallbackCut)
    if localLook then
        local c = axisComp(localLook, axisIdx)
        if math.abs(c) > 0.05 then
            return c > 0 and 1 or -1
        end
    end
    local fbIdx, fbSign = unitAxisIndex(fallbackCut)
    if fbIdx == axisIdx and fbSign then return fbSign end
    if axisIdx == 3 then return -1 end
    return 1
end

local function findStepForNormal(baseBlade, baseCut, targetNormal)
    for step = 0, 3 do
        local blade = M.bladeAxis(baseBlade, baseCut, step)
        if blade then
            local n = canonicalNormal(cross(blade, baseCut))
            if sameVec(n, targetNormal) then return step end
        end
    end
    return nil
end

-- 为指定切割平面编号 (1..9) 求解最顺着相机视角的 (BaseBlade, BaseCut, Step)
function M.poseForPlane(planeIdx, localLook, localRight, curBlade, curCut, forceCut)
    local plane = PLANES[planeIdx]
    if not plane then return nil end
    local target = plane.normal

    local cutVec
    if forceCut and isUnitAxis(forceCut) and dot(forceCut, target) == 0 then
        cutVec = ivec(forceCut.X, forceCut.Y, forceCut.Z)
    else
        local bestAxis, bestAbs
        for i = 1, 3 do
            if axisComp(target, i) == 0 then
                local score = localLook and math.abs(axisComp(localLook, i)) or 0
                if not bestAxis or score > bestAbs + 1e-4 then
                    bestAxis = i
                    bestAbs = score
                end
            end
        end
        if not bestAxis then return nil end
        local sign = pickAxisSign(bestAxis, localLook, curCut)
        cutVec = axisVec(bestAxis, sign)
    end

    local cutIdx = unitAxisIndex(cutVec)
    local baseBlade = pickBaseBlade(cutIdx, localRight, curBlade)
    local step = findStepForNormal(baseBlade, cutVec, target)
    if step == nil then return nil end
    return baseBlade, cutVec, step
end

-- 进刀翻面：保持当前切割平面不变，将进刀方向反转为 -BaseCut
function M.flipCutPose(curBlade, curCut, curStep, localRight)
    local idx = M.planeIndex(curBlade, curCut, curStep)
    if not idx or not isUnitAxis(curCut) then return nil end
    local flippedCut = ivec(-curCut.X, -curCut.Y, -curCut.Z)
    return M.poseForPlane(idx, nil, localRight, curBlade, curCut, flippedCut)
end

local function readIntVector(obj, field)
    if not valid(obj) then return nil end
    local ok, v = pcall(function()
        local s = obj[field]
        if not s then return nil end
        local x, y, z = tonumber(s.X), tonumber(s.Y), tonumber(s.Z)
        if not x or not y or not z then return nil end
        return ivec(math.floor(x + 0.5), math.floor(y + 0.5), math.floor(z + 0.5))
    end)
    return ok and v or nil
end

local function writeIntVector(obj, field, v)
    if not valid(obj) or not v then return false end
    local ok = pcall(function()
        obj[field] = { X = v.X, Y = v.Y, Z = v.Z }
    end)
    local check = readIntVector(obj, field)
    if ok and sameVec(check, v) then return true end
    local ok2 = pcall(function()
        local s = obj[field]
        if s then
            s.X = v.X
            s.Y = v.Y
            s.Z = v.Z
        end
    end)
    local check2 = readIntVector(obj, field)
    return ok2 and sameVec(check2, v)
end

local function getMath()
    if not valid(cachedMath) then
        cachedMath = StaticFindObject('/Script/Engine.Default__KismetMathLibrary')
    end
    return cachedMath
end

local function getGS()
    if not valid(cachedGS) then
        cachedGS = StaticFindObject('/Script/Engine.Default__GameplayStatics')
    end
    return cachedGS
end

local function normalize3(v)
    if not v then return nil end
    local l = math.sqrt(v.X * v.X + v.Y * v.Y + v.Z * v.Z)
    if l < 1e-6 then return nil end
    return { X = v.X / l, Y = v.Y / l, Z = v.Z / l }
end

local function readCameraAxes(bench, controller, ore)
    local kml = getMath()
    if not valid(kml) then return nil, nil end
    local world = valid(ore) and ore.CurrentVoxelWorld or nil
    if not valid(world) or not world.GetTransform then return nil, nil end

    local camRot, camLoc
    pcall(function()
        local cm = valid(controller) and controller.PlayerCameraManager or nil
        if not valid(cm) then
            local gs = getGS()
            if valid(gs) and gs.GetPlayerCameraManager and valid(bench) then
                cm = gs:GetPlayerCameraManager(bench, 0)
            end
        end
        if valid(cm) then
            if cm.GetCameraRotation then camRot = cm:GetCameraRotation() end
            if cm.GetCameraLocation then camLoc = cm:GetCameraLocation() end
        end
        if not camRot and valid(controller) and controller.GetControlRotation then
            camRot = controller:GetControlRotation()
        end
    end)
    if not camRot then return nil, nil end

    local ok, localLook, localRight = pcall(function()
        local tf = world:GetTransform()
        local fwd = kml:GetForwardVector(camRot)
        local right = kml:GetRightVector(camRot)
        local lookWorld = fwd
        if camLoc and world.K2_GetActorLocation then
            local oreLoc = world:K2_GetActorLocation()
            if oreLoc and oreLoc.X and camLoc.X then
                local dir = normalize3({
                    X = oreLoc.X - camLoc.X,
                    Y = oreLoc.Y - camLoc.Y,
                    Z = oreLoc.Z - camLoc.Z,
                })
                if dir then lookWorld = dir end
            end
        end
        local ll = normalize3(kml:InverseTransformDirection(tf, lookWorld))
        local lr = normalize3(kml:InverseTransformDirection(tf, right))
        return ll, lr
    end)
    if not ok then return nil, nil end
    return localLook, localRight
end

local function isSawTool(tool)
    if not valid(tool) then return false end
    local ok, matched = pcall(function()
        local name = tool:GetFullName()
        if type(name) ~= 'string' or not name:match(SAW_CLASS_PREFIX) then return false end
        return tool.SawDirectionStep ~= nil
    end)
    return ok and matched == true
end

local function isSawLocked(saw)
    if not valid(saw) then return true end
    local ok, locked = pcall(function()
        return saw.bTransformLocked == true or saw.bSawing == true
    end)
    return (not ok) or locked == true
end

local function currentOre()
    if not valid(station) then return nil end
    local ok, ore = pcall(function() return station.CurrentVoxelWorldCtl end)
    if ok and valid(ore) and not ore.InStorage then return ore end
    return nil
end

local function readSawState(saw)
    if not valid(saw) then return nil, nil, 0 end
    local bb = readIntVector(saw, 'StableSawBaseBlade')
    local bc = readIntVector(saw, 'StableSawBaseCut')
    local okS, step = pcall(function() return tonumber(saw.SawDirectionStep) or 0 end)
    step = okS and (((math.floor(step) % 4) + 4) % 4) or 0
    return bb, bc, step
end

local function recordObserved(saw, bb, bc, step)
    if not valid(saw) or not isUnitAxis(bb) or not isUnitAxis(bc) or dot(bb, bc) ~= 0 then
        return
    end
    lastObserved = {
        id = addr(saw),
        blade = ivec(bb.X, bb.Y, bb.Z),
        cut = ivec(bc.X, bc.Y, bc.Z),
        step = ((math.floor(tonumber(step) or 0) % 4) + 4) % 4,
    }
end

local function applyPose(saw, ore, baseBlade, baseCut, step, source)
    if not valid(saw) or isSawLocked(saw) then return false end
    if not isUnitAxis(baseBlade) or not isUnitAxis(baseCut) or dot(baseBlade, baseCut) ~= 0 then
        return false
    end
    step = ((math.floor(tonumber(step) or 0) % 4) + 4) % 4
    local okB = writeIntVector(saw, 'StableSawBaseBlade', baseBlade)
    local okC = writeIntVector(saw, 'StableSawBaseCut', baseCut)
    if not okB or not okC then
        logFn(('线锯切面写入失败(%s): bladeOk=%s cutOk=%s'):format(tostring(source or '?'), tostring(okB), tostring(okC)))
        return false
    end
    local resolvedBlade = M.bladeAxis(baseBlade, baseCut, step)
    if resolvedBlade then
        writeIntVector(saw, 'SnapBladeAxis', resolvedBlade)
    end
    writeIntVector(saw, 'SnapCutAxis', baseCut)
    pcall(function()
        saw.SawDirectionStep = step
        saw.bHasSnapCandidate = false
        local world = valid(ore) and ore.CurrentVoxelWorld or nil
        if valid(world) then
            saw.LastSurfacePoseWorld = world
        end
    end)
    recordObserved(saw, baseBlade, baseCut, step)
    local idx = M.planeIndex(baseBlade, baseCut, step)
    local label = idx and PLANES[idx].label or '?'
    local cutIdx, cutSign = unitAxisIndex(baseCut)
    local axisTag = cutIdx and ((cutSign < 0 and '-' or '+') .. AXIS_NAMES[cutIdx]) or '?'
    if source ~= '锁定维持' then
        lastNotice = ('线锯：%s（进刀 %s）'):format(label, axisTag)
        uiDirty = true
        logFn(('线锯切面(%s)：%s · 进刀 %s · %d°'):format(tostring(source or '?'), label, axisTag, step * 45))
    end
    return true
end

local function onRotateAfter(selfP)
    local saw = selfP and selfP.get and selfP:get() or nil
    if not valid(saw) or not isSawTool(saw) or isSawLocked(saw) then return end
    lockedPlaneIdx, lockedPlaneK = nil, nil
    local bb, bc, step = readSawState(saw)
    recordObserved(saw, bb, bc, step)
    uiDirty = true
end

local function onTurnAfter(selfP)
    if not hookEnhanced then return end
    local saw = selfP and selfP.get and selfP:get() or nil
    if not valid(saw) or not isSawTool(saw) or isSawLocked(saw) then return end
    lockedPlaneIdx, lockedPlaneK = nil, nil
    local sawId = addr(saw)
    local bb, bc, step
    if lastObserved and lastObserved.id == sawId then
        bb, bc, step = lastObserved.blade, lastObserved.cut, lastObserved.step
    else
        bb, bc, step = readSawState(saw)
    end
    local curIdx = M.planeIndex(bb, bc, step)
    local nextIdx = curIdx and ((curIdx % #PLANES) + 1) or 4
    local ore = currentOre()
    local localLook, localRight = readCameraAxes(station, player, ore)
    local nb, nc, ns = M.poseForPlane(nextIdx, localLook, localRight, bb, bc)
    if nb and nc then
        applyPose(saw, ore, nb, nc, ns, '键盘顺切')
    end
end

local function ensureHooks()
    if hookAttached or type(RegisterHook) ~= 'function' then return end
    local ok1 = pcall(RegisterHook, SAW_ROTATE_HOOK, onRotateAfter)
    local ok2, err2 = pcall(RegisterHook, SAW_TURN_HOOK, onTurnAfter)
    if ok2 then
        hookAttached = true
        logFn('线锯 9 面顺切已挂载（旋转同步=' .. tostring(ok1) .. '）')
    else
        logFn('线锯 9 面顺切挂载失败：' .. tostring(err2))
    end
end

function M.setLogger(fn)
    if type(fn) == 'function' then logFn = fn end
end

function M.setTurnEnhanced(on)
    hookEnhanced = on ~= false
end

function M.bind(bench, controller)
    if not valid(bench) then
        station, player, handler = nil, nil, nil
        lastObserved, lockedPlaneIdx, lockedPlaneK, uiDirty, lastNotice = nil, nil, nil, false, nil
        cachedToolId, cachedToolIsSaw, nextObservePoll = nil, false, 0
        return
    end
    if addr(bench) == addr(station) and addr(controller) == addr(player) and valid(handler) then
        return
    end
    station, player = bench, controller
    cachedToolId, cachedToolIsSaw, nextObservePoll = nil, false, 0
    local ok, h = pcall(function()
        local cls = StaticFindObject(HANDLING)
        return valid(cls) and bench:GetComponentByClass(cls) or nil
    end)
    handler = ok and valid(h) and h or nil
end

function M.heldSaw()
    if not valid(handler) then
        cachedToolId, cachedToolIsSaw = nil, false
        return nil
    end
    local ok, tool = pcall(function() return handler:GetHeldTool() end)
    if not ok or not valid(tool) then
        cachedToolId, cachedToolIsSaw = nil, false
        return nil
    end
    local tid = addr(tool)
    if tid ~= cachedToolId then
        cachedToolId = tid
        cachedToolIsSaw = isSawTool(tool)
        nextObservePoll = 0
    end
    if not cachedToolIsSaw then return nil end
    ensureHooks()
    return tool
end

-- 每帧检查键位更新通知与对准锁定；常规姿态缓存以 20Hz 同步，锁定对准时实时纠偏防止鼠标移回矿石时被游戏覆写。
function M.step()
    local saw = M.heldSaw()
    if valid(saw) then
        local lockedNow = isSawLocked(saw)
        if lockedNow then
            -- 已经锁定进刀/正在锯切，无需再覆盖切面
        elseif lockedPlaneIdx and PLANES[lockedPlaneIdx] then
            local bb, bc, step = readSawState(saw)
            local curIdx = M.planeIndex(bb, bc, step)
            if curIdx ~= lockedPlaneIdx then
                local ore = currentOre()
                local targetNormal = PLANES[lockedPlaneIdx].normal
                local forceCut = (isUnitAxis(bc) and dot(bc, targetNormal) == 0) and bc or nil
                local localLook, localRight = readCameraAxes(station, player, ore)
                local nb, nc, ns = M.poseForPlane(lockedPlaneIdx, localLook, localRight, bb, bc, forceCut)
                if nb and nc then
                    applyPose(saw, ore, nb, nc, ns, '锁定维持')
                end
            else
                recordObserved(saw, bb, bc, step)
            end
        else
            local now = os.clock()
            if not lastObserved or lastObserved.id ~= cachedToolId or now >= nextObservePoll then
                nextObservePoll = now + 0.05
                local bb, bc, step = readSawState(saw)
                recordObserved(saw, bb, bc, step)
            end
        end
    else
        lastObserved = nil
        lockedPlaneIdx, lockedPlaneK = nil, nil
    end
    if uiDirty then
        uiDirty = false
        local msg = lastNotice
        lastNotice = nil
        return true, msg
    end
    return false, nil
end

function M.getState()
    local saw = M.heldSaw()
    if not valid(saw) then return nil end
    local bb, bc, step = readSawState(saw)
    recordObserved(saw, bb, bc, step)
    local idx = M.planeIndex(bb, bc, step)
    local plane = idx and PLANES[idx] or nil
    local cutIdx, cutSign = unitAxisIndex(bc)
    local axisTag = cutIdx and ((cutSign < 0 and '-' or '+') .. AXIS_NAMES[cutIdx]) or '?'
    local snapDeltaK = nil
    local tracing = nil
    local hasSnap = false
    local snapPos = nil
    local snapNormal = nil
    local snapK = nil
    pcall(function()
        local t = saw.bTracingVoxelWorld
        if type(t) == 'boolean' then tracing = t end
    end)
    pcall(function() hasSnap = saw.bHasSnapCandidate == true end)
    if tracing == nil then tracing = hasSnap end
    if hasSnap then
        snapPos = readIntVector(saw, 'SnapVoxelPosition')
        local sBlade = readIntVector(saw, 'SnapBladeAxis')
        local sCut = readIntVector(saw, 'SnapCutAxis')
        if sBlade and sCut then
            snapNormal = canonicalNormal(cross(sBlade, sCut))
        end
        if not snapNormal and plane then
            snapNormal = ivec(plane.normal.X, plane.normal.Y, plane.normal.Z)
        end
        if snapPos and snapNormal then
            snapK = snapPos.X * snapNormal.X + snapPos.Y * snapNormal.Y + snapPos.Z * snapNormal.Z
        end
    end
    if lockedPlaneIdx and lockedPlaneK ~= nil and PLANES[lockedPlaneIdx] and hasSnap and snapPos then
        local n = PLANES[lockedPlaneIdx].normal
        local curK = snapPos.X * n.X + snapPos.Y * n.Y + snapPos.Z * n.Z
        snapDeltaK = curK - lockedPlaneK
    end
    return {
        active = true,
        locked = isSawLocked(saw),
        planeIndex = idx,
        lockedPlaneIndex = lockedPlaneIdx,
        lockedPlaneK = lockedPlaneK,
        snapDeltaK = snapDeltaK,
        tracing = tracing,
        hasSnap = hasSnap,
        snapPos = snapPos,
        snapNormal = snapNormal,
        snapK = snapK,
        kind = plane and plane.kind or nil,
        label = plane and plane.label or '待贴合',
        axisTag = axisTag,
        step = step,
        angle = step * 45,
    }
end

function M.alignPlane(planeIdx, targetK)
    local saw = M.heldSaw()
    if not valid(saw) or isSawLocked(saw) then return false end
    local idx = tonumber(planeIdx)
    if not idx or not PLANES[idx] then return false end
    local kVal = tonumber(targetK)
    if lockedPlaneIdx == idx and (kVal == nil or lockedPlaneK == kVal) then
        lockedPlaneIdx, lockedPlaneK = nil, nil
        lastNotice = '线锯：已取消切面锁定'
        uiDirty = true
        return true
    end
    local ore = currentOre()
    local localLook, localRight = readCameraAxes(station, player, ore)
    local bb, bc = readSawState(saw)
    local nb, nc, ns = M.poseForPlane(idx, localLook, localRight, bb, bc)
    if not (nb and nc) then return false end
    local ok = applyPose(saw, ore, nb, nc, ns, '对准分割')
    if ok then
        lockedPlaneIdx = idx
        lockedPlaneK = kVal
        lastNotice = ('线锯已锁定：%s · 移至侧面下刀（再点解锁）'):format(PLANES[idx].label)
        uiDirty = true
    end
    return ok
end

function M.clearAlignLock()
    if lockedPlaneIdx then
        lockedPlaneIdx, lockedPlaneK = nil, nil
        uiDirty = true
    end
end

function M.action(cmd)
    local saw = M.heldSaw()
    if not valid(saw) or isSawLocked(saw) then return false end
    local ore = currentOre()
    local localLook, localRight = readCameraAxes(station, player, ore)
    local bb, bc, step = readSawState(saw)
    local curIdx = M.planeIndex(bb, bc, step)

    if cmd == 'nextPlane' or cmd == 'prevPlane' then
        lockedPlaneIdx, lockedPlaneK = nil, nil
        local targetIdx
        if curIdx then
            targetIdx = ((curIdx - 1 + (cmd == 'nextPlane' and 1 or -1)) % #PLANES) + 1
        else
            targetIdx = cmd == 'nextPlane' and 4 or 1
        end
        local nb, nc, ns = M.poseForPlane(targetIdx, localLook, localRight, bb, bc)
        return nb ~= nil and applyPose(saw, ore, nb, nc, ns, cmd) or false
    elseif cmd == 'toggleKind' then
        lockedPlaneIdx, lockedPlaneK = nil, nil
        -- 一键在直切区 (1) 和 45° 斜面区 (4) 间直跳
        local targetIdx = (curIdx and curIdx >= 4) and 1 or 4
        local nb, nc, ns = M.poseForPlane(targetIdx, localLook, localRight, bb, bc)
        return nb ~= nil and applyPose(saw, ore, nb, nc, ns, cmd) or false
    elseif cmd == 'flipCut' then
        if not curIdx then
            local nb, nc, ns = M.poseForPlane(1, localLook, localRight, bb, bc)
            return nb ~= nil and applyPose(saw, ore, nb, nc, ns, cmd) or false
        end
        local nb, nc, ns = M.flipCutPose(bb, bc, step, localRight)
        return nb ~= nil and applyPose(saw, ore, nb, nc, ns, cmd) or false
    end
    return false
end

function M._resetForTest()
    station, player, handler = nil, nil, nil
    hookAttached = false
    hookEnhanced = true
    lastObserved = nil
    lockedPlaneIdx = nil
    lockedPlaneK = nil
    uiDirty = false
    lastNotice = nil
    cachedMath, cachedGS = nil, nil
    cachedToolId, cachedToolIsSaw, nextObservePoll = nil, false, 0
end

return M
