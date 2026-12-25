-- 工作台超重宝石切法虚影：
-- 1. 仅对「重量超标的可刻面宝石」启用（IsValidFacetTarget_MaterialType 且超出 MaxFacetVoxelNum）。
-- 2. 支持 1颗 / 2颗 / 3颗 模式：复用游戏原生 BP_FacetStone + SliceProceduralMeshGCMC + FindOptimalFitting 两阶段分帧求解。
-- 3. 支持按 ±5g 实时调整单颗目标克数上限（0ms 重算缩放、能力、估价与切法排名），以及「最大能力」「最大价值」瞬时切换。
-- 4. 切 2 颗 / 3 颗时同时显示多颗互不重叠的切法线框与半透明推荐分割面提示片，方便线锯对准下刀。
local Surface = require('surface')
local Saw = require('saw')

local M = {}

local PATH_FACET_STONE = '/Game/AGCMC/OreAndGem/FacetTable/BP_FacetStone.BP_FacetStone_C'
local PATH_PROC_MESH   = '/Script/ProceduralMeshComponent.ProceduralMeshComponent'
local PATH_REF_MAT     = '/Game/AGCMC/Misc/M_UnlitNoDepth_FacetReference.M_UnlitNoDepth_FacetReference'
local PATH_SCORE_CURVE = '/Game/AGCMC/OreAndGem/FacetTable/Curve_ScoreToSellPrice.Curve_ScoreToSellPrice'
local PATH_CFG_SUB     = '/Game/AGCMC/JustSubsystems/BP_ConfigSubsystem.BP_ConfigSubsystem_C'
local PATH_CHAR_SUB    = '/Game/AGCMC/CharacterAndItem/BP_CharacterSubsystem.BP_CharacterSubsystem_C'
local PATH_SLICE_LIB   = '/Script/GCMC.Default__GCMCSliceFunctionLibrary'
local PATH_VOXEL_LIB   = '/Script/Voxel.Default__VoxelGCMC'
local PATH_GS          = '/Script/Engine.Default__GameplayStatics'
local PATH_MATH        = '/Script/Engine.Default__KismetMathLibrary'
local PATH_KSL         = '/Script/Engine.Default__KismetSystemLibrary'
local PATH_SUB_LIB     = '/Script/Engine.Default__SubsystemBlueprintLibrary'

local WIRE_CFG = {
    worldEdgeWidth  = 0.085, -- 恒定世界线宽（原 0.25*displayScale -> 细 3~9 倍，清晰锐利）
    minLocalWidth   = 0.025,
    maxLocalWidth   = 0.16,
    sliceTubeRadius = 0.095, -- 线锯切中虚影时的 3D 红色截面轮廓细带半宽
    hitEps          = 0.05,  -- 穿透判定体素容差（避免刚好贴在推荐分割面时误报）
    grazingGap      = 0.50,  -- 距虚影不足 0.5 格体素提示擦边
    materials = {
        '/Game/AGCMC/Misc/M_UnlitNoDepth_FacetReference.M_UnlitNoDepth_FacetReference',
        '/Game/AGCMC/Misc/M_UnlitNoDepth.M_UnlitNoDepth',
        '/Game/AGCMC/Misc/M_UnlitNoDepth_NoduleDetect.M_UnlitNoDepth_NoduleDetect',
        '/Game/AGCMC/Misc/M_ColorWireframe.M_ColorWireframe',
    },
    fallbackColorParams     = { 'Color', 'BaseColor', 'EmissiveColor', 'TintColor', 'BaseColorFactor', 'LineColor' },
    fallbackIntensityParams = { 'EmissiveIntensity', 'Intensity', 'Brightness', 'Strength', 'Glow', 'EmissiveMultiplier', 'Power' },
    fallbackOpacityParams   = { 'Opacity', 'Alpha' },
    -- 全通道线性亮度严格 < 1.0，避免触发 UE5 Bloom 后期光晕发虚
    colorNormal  = { R = 0.14, G = 0.72, B = 0.82, A = 0.82 }, -- 安全：清冷锐利冰青
    colorGrazing = { R = 0.90, G = 0.68, B = 0.12, A = 0.92 }, -- 擦边：琥珀警示黄
    colorHit     = { R = 0.92, G = 0.16, B = 0.14, A = 0.96 }, -- 切到：锐利警示红
    colorSlice   = { R = 0.95, G = 0.14, B = 0.12, A = 0.85 }, -- 截面红环
}

local PLANE_MATERIALS = {
    { path = '/InterchangeAssets/gltf/MaterialInstances/MI_Unlit_Blend_DS.MI_Unlit_Blend_DS', param = 'BaseColorFactor' },
    { path = '/Engine/EngineDebugMaterials/M_SimpleUnlitTranslucent.M_SimpleUnlitTranslucent', param = 'Color' },
    { path = '/Engine/EngineMaterials/Widget3DPassThrough_Translucent.Widget3DPassThrough_Translucent', param = 'TintColorAndOpacity' },
    { path = '/Engine/BasicShapes/BasicShapeMaterial.BasicShapeMaterial', param = 'Color' },
}

local PLANE_COLORS = {
    { R = 0.16, G = 0.88, B = 0.96, A = 0.24 }, -- 第一刀：青色半透明分割面
    { R = 0.98, G = 0.72, B = 0.18, A = 0.24 }, -- 第二刀：琥珀色半透明分割面
}

local ITEM_DATAS_FIELD = 'ItemDatas_3_28F8F1D544E3D5116DBFFAA42FE6A953'
local ITEM_DATA_FIELD  = 'Data_17_B034672D4F65A1A6CEF7DFB95097F2B0'

local CAP_MARGIN        = 0.992 -- 略留 0.8% 余量，避免贴着虚影修切时因体素离散取整刚好卡上限
local WEIGHT_STEP       = 5.0
local MIN_TARGET_WEIGHT = 5.0
local MAX_MULTI_PLANS        = 15
local COARSE_FIT_BUDGET      = 0.50  -- 后台粗筛收敛上限（秒）：快切法 15~40ms 即结束，复杂块也能稳定收敛并写入引擎缓存
local FINE_FIT_BUDGET        = 1.8   -- 后台精算收敛上限（秒）：确保复杂多面切法完整收敛（确定最优解且 100% 写入引擎缓存）
local SYNC_CACHE_FETCH_BUDGET = 0.05 -- 后台完成后同步取回缓存姿态的保护上限（缓存命中 <0.05ms；极端超时回退也封顶 50ms）
local ASYNC_SINGLE_WORKERS   = 4     -- 单颗模式最多并发 4 个后台求解器（4 核并行）
local ASYNC_FIT_TIMEOUT      = 4.5   -- 单个后台拟合看门狗超时（秒）
local CACHE_HIT_BATCH_LIMIT  = 8     -- 单帧最多连续处理 8 次已缓存切法（每帧 <2ms，重算缓存秒出）
local MIN_STEP_GAP           = 0.016 -- 主线程重操作（切片/回退同步）后至少让出 1 帧渲染
local MAX_STEP_GAP           = 0.08
local MAX_SINGLE_COMPLIANT   = 18    -- 单颗合规线锯方案粗筛上限（9方向正/负侧 + 最多3个平行双刀中块）
local MAX_TWO_COMPLIANT      = 18    -- 2颗合规线锯方案粗筛上限（确保两块毛坯均 ≤ 上限）
local MAX_THREE_COMPLIANT    = 14    -- 3颗合规线锯方案粗筛上限（确保三块毛坯均 ≤ 上限）

local identity = {
    Rotation = { X = 0, Y = 0, Z = 0, W = 1 },
    Translation = { X = 0, Y = 0, Z = 0 },
    Scale3D = { X = 1, Y = 1, Z = 1 },
}

local logFn = function(msg) print('[CounterTools] ' .. tostring(msg) .. '\n') end
local assetLoader = nil

local cache = {
    subLib = nil, cfgCls = nil, cfgInst = nil,
    charCls = nil, charInst = nil,
    gs = nil, mathLib = nil, ksl = nil,
    sliceLib = nil, voxelLib = nil, procMeshCls = nil,
    refMat = nil, ghostMatInfo = nil, planeMat = nil, planeColorParam = nil, scoreCurve = nil,
}

local state = {
    oreKey = nil,
    ore = nil,
    world = nil,
    ctx = nil,
    stone = nil,
    stoneVoxels = nil,
    workStones = {},
    ghostMeshes = {},
    ghostMats = {},
    ghostGeo = {},
    sawGrid = nil,
    sawSliceMesh = nil,
    sawSliceMat = nil,
    sawFeedback = nil,
    sawFeedbackKey = nil,
    planeMesh = nil,
    planeRef = nil,
    eligible = false,
    currentWeight = 0,
    maxWeight = 0,
    currentVoxels = 0,
    netVoxels = 0,
    maxVoxels = 0,
    density = 1.0,
    splitCount = 1,      -- 1 / 2 / 3 颗
    targetWeight = nil,  -- nil 表示使用刻面台上限；数值表示玩家自定义单颗毛坯上限
    computedTargetCap = nil,
    sortMode = 'power',  -- 'power' = 最大能力, 'price' = 最大价值, 'weight' = 最大留存
    visible = false,
    stale = false,
    computedVoxels = nil,
    metrics = nil,
    rawSingle = nil,     -- 单颗/合规模式原始拟合列表（用于能力/价值/留存瞬时重排）
    rawMulti = nil,      -- 统一合规切块模式 { splitCount, planName, planes, pieceLists, pieceRawWeights }
    candidates = {},     -- 评估并排序后的当前方案列表
    index = 1,
    job = nil,           -- 分帧计算状态机
    banner = nil,
    bannerTone = 'status',
    bannerUntil = 0,
    position = nil,
}

local function valid(o) return o and o:IsValid() end
local function addr(o) return valid(o) and o:GetAddress() or nil end
local function clamp(x, lo, hi)
    if x < lo then return lo end
    if x > hi then return hi end
    return x
end

local function vec(x, y, z) return { X = x, Y = y, Z = z } end
local function vadd(a, b, s)
    s = s or 1
    return vec(a.X + b.X * s, a.Y + b.Y * s, a.Z + b.Z * s)
end
local function vdot(a, b) return a.X * b.X + a.Y * b.Y + a.Z * b.Z end
local function vcross(a, b)
    return vec(a.Y * b.Z - a.Z * b.Y, a.Z * b.X - a.X * b.Z, a.X * b.Y - a.Y * b.X)
end
local function vnorm(v)
    local l = math.sqrt(vdot(v, v))
    if l < 1e-6 then return vec(0, 0, 1) end
    return vec(v.X / l, v.Y / l, v.Z / l)
end
local function vneg(v) return vec(-v.X, -v.Y, -v.Z) end

-- 计算将单位向量 n 旋转至世界 +Z=(0,0,1) 的单位四元数（供 BP_FacetStone:SliceGemstone 按任意法向切片）
local function quatAlignToUp(n)
    n = vnorm(n)
    if n.Z > 0.999999 then
        return { X = 0, Y = 0, Z = 0, W = 1 }
    end
    if n.Z < -0.999999 then
        return { X = 1, Y = 0, Z = 0, W = 0 }
    end
    -- cross(n, (0,0,1)) = (n.Y, -n.X, 0), w = 1 + n.Z
    local qx, qy, qz, qw = n.Y, -n.X, 0, 1.0 + n.Z
    local inv = 1.0 / math.sqrt(qx * qx + qy * qy + qw * qw)
    return { X = qx * inv, Y = qy * inv, Z = qz, W = qw * inv }
end

-- 与 UE FQuat::RotateVector 一致：V + W*T + Cross(Q, T), T = 2*Cross(Q, V)
local function quatRotate(q, v)
    local qv = vec(q.X, q.Y, q.Z)
    local t = vcross(qv, v)
    t = vec(t.X * 2, t.Y * 2, t.Z * 2)
    local qt = vcross(qv, t)
    return vec(
        v.X + q.W * t.X + qt.X,
        v.Y + q.W * t.Y + qt.Y,
        v.Z + q.W * t.Z + qt.Z
    )
end

local function unwrap(v)
    if v == nil then return nil end
    local ok, get = pcall(function() return v.get end)
    if ok and type(get) == 'function' then return get(v) end
    return v
end

local function loadAsset(path)
    local obj = StaticFindObject(path)
    if valid(obj) then return obj end
    if type(assetLoader) == 'function' then
        local ok, loaded = pcall(assetLoader, path)
        if ok and valid(loaded) then return loaded end
    end
    if not valid(cache.ksl) then cache.ksl = StaticFindObject(PATH_KSL) end
    local ksl = cache.ksl
    if valid(ksl) and ksl.MakeSoftObjectPath and ksl.Conv_SoftObjPathToSoftObjRef and ksl.LoadAsset_Blocking then
        local ok, loaded = pcall(function()
            local sop = ksl:MakeSoftObjectPath(path)
            local ref = ksl:Conv_SoftObjPathToSoftObjRef(sop)
            return ksl:LoadAsset_Blocking(ref)
        end)
        if ok and valid(loaded) then return loaded end
    end
    return nil
end

local function getGS()
    if not valid(cache.gs) then cache.gs = StaticFindObject(PATH_GS) end
    return cache.gs
end

local function getMath()
    if not valid(cache.mathLib) then cache.mathLib = StaticFindObject(PATH_MATH) end
    return cache.mathLib
end

local function getKSL()
    if not valid(cache.ksl) then cache.ksl = StaticFindObject(PATH_KSL) end
    return cache.ksl
end

local function getSliceLib()
    if not valid(cache.sliceLib) then cache.sliceLib = StaticFindObject(PATH_SLICE_LIB) end
    return cache.sliceLib
end

local function getVoxelLib()
    if not valid(cache.voxelLib) then cache.voxelLib = StaticFindObject(PATH_VOXEL_LIB) end
    return cache.voxelLib
end

local function getProcMeshClass()
    if not valid(cache.procMeshCls) then cache.procMeshCls = StaticFindObject(PATH_PROC_MESH) end
    return cache.procMeshCls
end

local function getSubsystem(ctx, clsField, instField, clsPath, fallbackName)
    if valid(cache[instField]) then return cache[instField] end
    if valid(ctx) then
        local ok, sub = pcall(function()
            if not valid(cache.subLib) then cache.subLib = StaticFindObject(PATH_SUB_LIB) end
            if not valid(cache[clsField]) then cache[clsField] = loadAsset(clsPath) end
            if valid(cache.subLib) and valid(cache[clsField]) and cache.subLib.GetGameInstanceSubsystem then
                return cache.subLib:GetGameInstanceSubsystem(ctx, cache[clsField])
            end
        end)
        if ok and valid(sub) then
            cache[instField] = sub
            return sub
        end
    end
    if type(FindFirstOf) == 'function' then
        local ok, found = pcall(FindFirstOf, fallbackName)
        if ok and valid(found) then
            cache[instField] = found
            return found
        end
    end
    return nil
end

local function getConfig(ctx)
    return getSubsystem(ctx, 'cfgCls', 'cfgInst', PATH_CFG_SUB, 'BP_ConfigSubsystem_C')
end

local function getCharacter(ctx)
    return getSubsystem(ctx, 'charCls', 'charInst', PATH_CHAR_SUB, 'BP_CharacterSubsystem_C')
end

local function getRefMaterial()
    if not valid(cache.refMat) then
        cache.refMat = loadAsset(PATH_REF_MAT)
    end
    return valid(cache.refMat) and cache.refMat or nil
end

local function inspectMaterialParams(mat)
    local vecNames, scalarInfo = {}, {}
    if not valid(mat) then return vecNames, scalarInfo end
    local function readParamName(entry)
        if entry == nil then return nil end
        local ok, n = pcall(function()
            local info = entry.ParameterInfo
            local raw = (info ~= nil) and info.Name or entry.Name
            if raw == nil then return nil end
            if type(raw) == 'string' then return raw end
            if raw.ToString then return raw:ToString() end
            return tostring(raw)
        end)
        if ok and type(n) == 'string' and n ~= '' and n ~= 'None' then return n end
        return nil
    end
    pcall(function()
        local arr = mat.VectorParameterValues
        if arr then
            for i = 1, #arr do
                local n = readParamName(unwrap(arr[i]))
                if n then vecNames[#vecNames + 1] = n end
            end
        end
    end)
    pcall(function()
        local arr = mat.ScalarParameterValues
        if arr then
            for i = 1, #arr do
                local e = unwrap(arr[i])
                local n = readParamName(e)
                if n then
                    local val = nil
                    pcall(function() val = tonumber(e.ParameterValue) end)
                    scalarInfo[#scalarInfo + 1] = { name = n, value = val }
                end
            end
        end
    end)
    return vecNames, scalarInfo
end

-- 探测可调色的 NoDepth 线框材质参数，避免原版高 HDR Emissive 产生 Bloom 泛光发虚
local function getGhostMaterialInfo()
    local cached = cache.ghostMatInfo
    if cached and valid(cached.mat) then return cached end
    local fallbackMat, fallbackPath = nil, nil
    for _, path in ipairs(WIRE_CFG.materials) do
        local m = loadAsset(path)
        if valid(m) then
            if not fallbackMat then fallbackMat, fallbackPath = m, path end
            local vNames, sList = inspectMaterialParams(m)
            local colorParam = nil
            for i = 1, #vNames do
                local lo = vNames[i]:lower()
                if lo:find('color', 1, true) or lo:find('tint', 1, true) or lo:find('emiss', 1, true) then
                    colorParam = vNames[i]
                    break
                end
            end
            if not colorParam and #vNames > 0 then colorParam = vNames[1] end

            local intensityParams, opacityParams = {}, {}
            for i = 1, #sList do
                local lo = sList[i].name:lower()
                local v = sList[i].value
                if lo:find('opac', 1, true) or lo:find('alpha', 1, true) then
                    opacityParams[#opacityParams + 1] = sList[i].name
                elseif lo:find('emiss', 1, true) or lo:find('intens', 1, true) or lo:find('bright', 1, true)
                    or lo:find('glow', 1, true) or lo:find('strength', 1, true) or lo:find('mult', 1, true)
                    or lo:find('power', 1, true) then
                    if v == nil or v > 0.25 then
                        intensityParams[#intensityParams + 1] = sList[i].name
                    end
                end
            end
            if colorParam or #intensityParams > 0 or #opacityParams > 0 then
                cache.ghostMatInfo = {
                    mat = m,
                    path = path,
                    colorParam = colorParam,
                    intensityParams = intensityParams,
                    opacityParams = opacityParams,
                    discovered = true,
                }
                logFn(('虚影去泛光材质已加载：%s（颜色=%s，亮度=%s，透明=%s）'):format(
                    path:match('[^/]+$') or path,
                    tostring(colorParam or '默认'),
                    #intensityParams > 0 and table.concat(intensityParams, ',') or '无',
                    #opacityParams > 0 and table.concat(opacityParams, ',') or '无'))
                return cache.ghostMatInfo
            end
        end
    end
    if valid(fallbackMat) then
        cache.ghostMatInfo = {
            mat = fallbackMat,
            path = fallbackPath,
            colorParam = nil,
            intensityParams = {},
            opacityParams = {},
            discovered = false,
        }
        return cache.ghostMatInfo
    end
    return nil
end

local function tintGhostDmi(dmi, info, color)
    if not valid(dmi) or not color then return end
    pcall(function()
        if dmi.SetVectorParameterValue then
            if info and info.colorParam then
                dmi:SetVectorParameterValue(FName(info.colorParam), color)
            else
                for _, pname in ipairs(WIRE_CFG.fallbackColorParams) do
                    dmi:SetVectorParameterValue(FName(pname), color)
                end
            end
        end
        if dmi.SetScalarParameterValue then
            if info and info.discovered then
                for _, pname in ipairs(info.intensityParams) do
                    dmi:SetScalarParameterValue(FName(pname), 0.85)
                end
                for _, pname in ipairs(info.opacityParams) do
                    dmi:SetScalarParameterValue(FName(pname), color.A or 0.85)
                end
            else
                for _, pname in ipairs(WIRE_CFG.fallbackIntensityParams) do
                    dmi:SetScalarParameterValue(FName(pname), 0.85)
                end
                for _, pname in ipairs(WIRE_CFG.fallbackOpacityParams) do
                    dmi:SetScalarParameterValue(FName(pname), color.A or 0.85)
                end
            end
        end
    end)
end

local function applyGhostMaterial(gm, idx, color)
    if not valid(gm) then return nil end
    local info = getGhostMaterialInfo()
    local baseMat = (info and valid(info.mat)) and info.mat or getRefMaterial()
    if not valid(baseMat) then return nil end
    local dmi = state.ghostMats[idx]
    if not valid(dmi) and gm.CreateDynamicMaterialInstance then
        local okD, created = pcall(function()
            return gm:CreateDynamicMaterialInstance(0, baseMat, FName('None'))
        end)
        if okD and valid(created) then
            dmi = created
            state.ghostMats[idx] = dmi
        end
    end
    if valid(dmi) then
        tintGhostDmi(dmi, info, color or WIRE_CFG.colorNormal)
        return dmi
    end
    if gm.SetMaterial then
        pcall(function() gm:SetMaterial(0, baseMat) end)
    end
    return nil
end

local function getPlaneMaterial()
    if valid(cache.planeMat) then return cache.planeMat, cache.planeColorParam end
    for _, entry in ipairs(PLANE_MATERIALS) do
        local m = loadAsset(entry.path)
        if valid(m) then
            cache.planeMat = m
            cache.planeColorParam = entry.param
            return m, entry.param
        end
    end
    return nil, nil
end

local function getScoreMultiplier()
    if not valid(cache.scoreCurve) then
        cache.scoreCurve = loadAsset(PATH_SCORE_CURVE)
    end
    if valid(cache.scoreCurve) and cache.scoreCurve.GetFloatValue then
        local ok, v = pcall(function() return tonumber(cache.scoreCurve:GetFloatValue(100.0)) end)
        if ok and v and v > 0 then return v end
    end
    return 1.0
end

local function setBanner(text, seconds, tone)
    state.banner = text
    state.bannerTone = tone or 'status'
    state.bannerUntil = seconds and (os.clock() + seconds) or 0
end

local function destroyComp(c)
    if valid(c) then
        pcall(function() c:SetVisibility(false, true) end)
        pcall(function() c:K2_DestroyComponent(c:GetOwner()) end)
    end
end

local function destroyGhostVisuals()
    for i = 1, #state.ghostMeshes do
        destroyComp(state.ghostMeshes[i])
        state.ghostMeshes[i] = nil
    end
    state.ghostMats = {}
    state.ghostGeo = {}
    destroyComp(state.sawSliceMesh)
    state.sawSliceMesh = nil
    state.sawSliceMat = nil
    state.sawFeedback = nil
    state.sawFeedbackKey = nil
    destroyComp(state.planeMesh)
    state.planeMesh = nil
    state.planeRef = nil
end

local function destroyWorkStones()
    local list = state.workStones
    state.workStones = {}
    if type(list) ~= 'table' then return end
    for i = 1, #list do
        local ws = list[i]
        if valid(ws) then
            pcall(function() ws:K2_DestroyActor() end)
        end
    end
end

local function destroyStone()
    destroyGhostVisuals()
    destroyWorkStones()
    local s = state.stone
    state.stone = nil
    state.stoneVoxels = nil
    if valid(s) then
        pcall(function()
            if valid(s.ProcMesh_FacetReference) then
                s.ProcMesh_FacetReference:SetVisibility(false, true)
            end
        end)
        pcall(function() s:K2_DestroyActor() end)
    end
end

function M.setLogger(fn)
    if type(fn) == 'function' then logFn = fn end
end

function M.setAssetLoader(fn)
    assetLoader = type(fn) == 'function' and fn or nil
end

local function parsePos(pos)
    if type(pos) ~= 'table' then return nil end
    local x, y = pos.x, pos.y
    if type(x) ~= 'number' or type(y) ~= 'number' or x ~= x or y ~= y then return nil end
    return { x = clamp(x, 0, 1), y = clamp(y, 0, 1) }
end

function M.setPosition(pos)
    state.position = parsePos(pos)
end

function M.getPosition()
    return state.position
end

function M.load(cfg)
    if type(cfg) ~= 'table' then return end
    state.position = parsePos(cfg.facetPosition)
end

function M.settings()
    if not state.position then return 'facetPosition = nil' end
    return ('facetPosition = { x = %.8f, y = %.8f }'):format(state.position.x, state.position.y)
end

function M.clear(keepBanner)
    state.job = nil
    state.rawSingle = nil
    state.rawMulti = nil
    state.metrics = nil
    state.candidates = {}
    state.index = 1
    state.visible = false
    state.stale = false
    state.computedVoxels = nil
    state.computedTargetCap = nil
    state.targetWeight = nil
    state.oreKey = nil
    state.ore = nil
    state.world = nil
    state.sawGrid = nil
    state.eligible = false
    if not keepBanner then
        state.banner = nil
        state.bannerUntil = 0
    end
    destroyStone()
end

local function readVoxelCounts(ore)
    local total, net = 0, 0
    local okData, data = pcall(function() return ore['Output Data'] end)
    if okData and valid(data) then
        total = tonumber(data.TotalVoxelNum) or 0
    end
    if total <= 0 and ore.GetWholeVoxelNum then
        local out = {}
        local okW = pcall(function() ore:GetWholeVoxelNum(out) end)
        if okW then total = tonumber(out.WholeSum) or tonumber(out.Value) or 0 end
    end
    if ore.GetNetWeight then
        local out = {}
        local okN = pcall(function() ore:GetNetWeight(out) end)
        if okN then net = tonumber(out.Value) or 0 end
    end
    if net <= 0 then net = total end
    if total <= 0 then total = net end
    return total, net
end

-- 判断当前工作台矿石是否属于「重量超标的可刻面宝石」
function M.inspectEligibility(ore, ctx)
    if not valid(ore) or ore.InStorage or not valid(ore.CurrentVoxelWorld) then
        return false, nil
    end
    local okMat, isGemMat = pcall(function()
        return ore.IsValidFacetTarget_MaterialType and ore:IsValidFacetTarget_MaterialType() == true
    end)
    if not okMat or not isGemMat then
        return false, nil
    end
    local cfg = getConfig(ctx or ore)
    local maxVoxels = valid(cfg) and tonumber(cfg.MaxFacetVoxelNum) or 0
    local density = valid(cfg) and tonumber(cfg.DefaultVoxelDensity) or 1.0
    if density <= 0 then density = 1.0 end
    local totalVoxels, netVoxels = readVoxelCounts(ore)
    local okBig, tooBigFlag = pcall(function() return ore.FacetTarget_NotValidBecauseTooBig == true end)
    local tooBig = (okBig and tooBigFlag == true)
        or (maxVoxels > 0 and totalVoxels > 0 and totalVoxels > maxVoxels)
    local info = {
        tooBig = tooBig,
        totalVoxels = totalVoxels,
        netVoxels = netVoxels,
        maxVoxels = maxVoxels,
        density = density,
        currentWeight = totalVoxels * density,
        maxWeight = maxVoxels * density,
    }
    return tooBig, info
end

local function methodDisplayName(data)
    if not valid(data) then return '未知切法' end
    local function clean(s)
        if type(s) ~= 'string' then return nil end
        s = s:match('^%s*(.-)%s*$')
        return (s ~= '') and s or nil
    end
    local ok1, s1 = pcall(function()
        local n = data.Name
        if type(n) == 'string' then return n end
        if n and n.ToString then return n:ToString() end
    end)
    if ok1 and clean(s1) then return clean(s1) end

    local ok2, s2 = pcall(function()
        if not data.GetNameText then return nil end
        local out = {}
        local ret = data:GetNameText(out)
        local t = (out and out.Name) or ret
        if type(t) == 'string' then return t end
        if t and t.ToString then return t:ToString() end
    end)
    if ok2 and clean(s2) then return clean(s2) end

    local ok3, s3 = pcall(function()
        if data.GetFName then
            local fn = data:GetFName()
            if fn and fn.ToString then return fn:ToString() end
        end
    end)
    if ok3 and clean(s3) then return clean(s3) end
    return '未知切法'
end

local function asString(v)
    v = unwrap(v)
    if v == nil then return nil end
    if type(v) == 'string' then return v end
    if type(v) == 'number' or type(v) == 'boolean' then return tostring(v) end
    local ok, s = pcall(function()
        if v.ToString then return v:ToString() end
        return tostring(v)
    end)
    return ok and s or nil
end

local function mapFindString(tmap, targetKey)
    if tmap == nil then return nil end
    local result = nil
    pcall(function()
        if type(tmap) == 'table' then
            local direct = tmap[targetKey]
            if direct ~= nil then
                result = asString(direct)
                return
            end
            for k, v in pairs(tmap) do
                if asString(k) == targetKey then
                    result = asString(v)
                    return
                end
            end
        end
        -- UE4SS 中 TMap<FString, FString>:Find('str') 会返回 nil，优先走 ForEach（与 polish.lua 一致）
        if tmap.ForEach then
            tmap:ForEach(function(k, v)
                if result == nil and asString(k) == targetKey then
                    result = asString(v)
                end
            end)
            if result ~= nil then return end
        end
        if tmap.Find then
            local found = tmap:Find(targetKey)
            if found ~= nil then
                result = asString(found)
            end
        end
    end)
    return result
end

local function methodAddendFactor(data)
    if not valid(data) then return 0 end
    local ok, val = pcall(function()
        local raw = mapFindString(data.DefaultDetails, 'SellPriceAddendFactor')
        if not raw then return 0 end
        return tonumber(raw) or 0
    end)
    return (ok and type(val) == 'number') and val or 0
end

local function collectUnlockedMethods(ctx)
    local charSub = getCharacter(ctx)
    if not valid(charSub) then return {}, '未找到角色子系统' end
    local list, seen = {}, {}
    local ok, err = pcall(function()
        local items = charSub.Items
        if not items or not items.Find then return end
        local entry = items:Find(9)
        if not entry then return end
        local bucket = unwrap(entry)
        local arr = bucket and bucket[ITEM_DATAS_FIELD]
        if not arr then return end
        for i = 1, #arr do
            local item = unwrap(arr[i])
            local data = item and unwrap(item[ITEM_DATA_FIELD])
            if valid(data) then
                local da = addr(data)
                if da and not seen[da] then
                    seen[da] = true
                    local mesh = data.FacetReferenceMesh
                    if valid(mesh) then
                        list[#list + 1] = {
                            data = data,
                            mesh = mesh,
                            name = methodDisplayName(data),
                            addend = methodAddendFactor(data),
                            obsoleteRatio = tonumber(data.Obsolete_VolumeRatioInBound) or 0.5,
                            angleTol = tonumber(data.AngleTolerance) or 5.0,
                            distTol = tonumber(data.DistanceTolerance) or 0.5,
                        }
                    end
                end
            end
        end
    end)
    if not ok then return {}, tostring(err) end
    return list, nil
end

-- 粗筛探针选用体积填充率最高（紧凑）且高加成的切法，快速衡量各合规毛坯的刻面留存潜力
local function pickProbeMethod(methods)
    local best, bestScore = methods[1], -1
    for i = 1, #methods do
        local m = methods[i]
        local score = (m.obsoleteRatio or 0.5) * (1.0 + (m.addend or 0) * 0.25)
        if score > bestScore + 1e-6 then
            best, bestScore = m, score
        end
    end
    return best
end

local function mapFindNumber(tmap, key)
    if not tmap then return nil end
    local val = nil
    pcall(function()
        if type(tmap) == 'table' then
            local direct = tmap[key]
            if direct ~= nil then
                val = tonumber(unwrap(direct))
                if val ~= nil then return end
            end
        end
        if tmap.Find then
            local found = tmap:Find(key)
            if found ~= nil then
                val = tonumber(unwrap(found))
                if val ~= nil then return end
            end
        end
        if tmap.ForEach then
            tmap:ForEach(function(k, v)
                if val == nil and tonumber(unwrap(k)) == key then
                    val = tonumber(unwrap(v))
                end
            end)
        end
    end)
    return val
end

local function mapFindEntry(tmap, key)
    if not tmap then return nil end
    local foundVal = nil
    pcall(function()
        if type(tmap) == 'table' and tmap[key] ~= nil then
            foundVal = unwrap(tmap[key])
            return
        end
        if tmap.Find then
            local f = tmap:Find(key)
            if f ~= nil then
                foundVal = unwrap(f)
                return
            end
        end
        if tmap.ForEach then
            tmap:ForEach(function(k, v)
                if foundVal == nil and tonumber(unwrap(k)) == key then
                    foundVal = unwrap(v)
                end
            end)
        end
    end)
    return foundVal
end

-- 手工按 OutputData.Map_IndexToQualityVoxelNumDistribution 计算品质加权倍率，
-- 避免 UE4SS 直接将 Blueprint TMap<uint8,double> 传给 C++ TMap<uint8,float> 时静默失败退回 1.0。
local function computeQualityWeightedMultiplier(outputData, mineralIdx, factorMap)
    if not valid(outputData) or not factorMap then return nil end
    local dist = mapFindEntry(outputData.Map_IndexToQualityVoxelNumDistribution, mineralIdx)
    if not dist then return nil end
    local qMap = nil
    pcall(function() qMap = dist.QualityToVoxelNum end)
    if not qMap then return nil end
    local sumWeight, sumVal = 0, 0
    local function visit(k, v)
        local qKey = tonumber(unwrap(k))
        local cnt = tonumber(unwrap(v)) or 0
        if qKey ~= nil and cnt > 0 then
            local mult = mapFindNumber(factorMap, qKey)
            if mult and mult > 0 then
                sumWeight = sumWeight + cnt
                sumVal = sumVal + cnt * mult
            end
        end
    end
    pcall(function()
        if type(qMap) == 'table' and not qMap.ForEach then
            for k, v in pairs(qMap) do visit(k, v) end
        elseif qMap.ForEach then
            qMap:ForEach(visit)
        end
    end)
    if sumWeight > 0 then return sumVal / sumWeight end
    return nil
end

local function readSellAttrMultiplier(ctx)
    local charSub = getCharacter(ctx)
    if not valid(charSub) or not charSub.GetCurrentAttributeValue then return 1.0 end
    local mult = 1.0
    for _, attrName in ipairs({ 'OverallSell', 'FacetedGemSell' }) do
        local ok, v = pcall(function()
            return tonumber(charSub:GetCurrentAttributeValue(FName(attrName)))
        end)
        if ok and v and v > 0 then
            mult = mult * v
        end
    end
    return mult
end

-- 与原版 BP_FacetingTable:GetVoxelWorldGemSellPriceAndPower / GetGemSellPriceAndPower / GetFinalPrice 逐项对齐
local function buildStoneMetrics(ore, ctx, totalVoxels, netVoxels, maxVoxels, density)
    local cfg = getConfig(ctx or ore)
    local outputData = nil
    pcall(function() outputData = ore['Output Data'] end)

    local mineralIdx, mineralPrice, mineralName = 0, 1.0, nil
    pcall(function()
        local nameOut, idxOut, matOut = {}, {}, {}
        if ore.GetMajorMineral then
            ore:GetMajorMineral(nameOut, idxOut, matOut)
            mineralIdx = tonumber(idxOut.MineralIndex) or tonumber(idxOut.Value) or 0
            local rawName = nameOut.MineralName or nameOut.Value
            if rawName ~= nil then mineralName = asString(rawName) end
            local mat = matOut.MineralMaterial or matOut
            if mat and mat.Price then
                mineralPrice = tonumber(mat.Price) or 1.0
            end
        end
    end)
    if mineralIdx == 0 and valid(outputData) and outputData.Index_MaxVoxelNum then
        mineralIdx = tonumber(outputData.Index_MaxVoxelNum) or 0
    end

    -- 原版 BP_FacetingTable:GetVoxelWorldGemSellPriceAndPower 使用 Map_IndexToVoxelNum[MineralIndex] / WholeVoxelNum
    local majorVoxels = nil
    if valid(outputData) and outputData.Map_IndexToVoxelNum then
        majorVoxels = mapFindNumber(outputData.Map_IndexToVoxelNum, mineralIdx)
    end
    local purity = 1.0
    if totalVoxels > 0 then
        if majorVoxels and majorVoxels > 0 then
            purity = clamp(majorVoxels / totalVoxels, 0, 1)
        else
            purity = clamp(netVoxels / totalVoxels, 0, 1)
        end
    end
    local purityExp = valid(cfg) and tonumber(cfg.GemValuePurityExponent) or 1.0
    local purityFactor = purity ^ purityExp

    local damagedRatio = 0
    if valid(outputData) and outputData.Map_IndexToVoxelDamagedRatio then
        damagedRatio = mapFindNumber(outputData.Map_IndexToVoxelDamagedRatio, mineralIdx) or 0
    end
    local damageExp = valid(cfg) and tonumber(cfg.GemValueDamageExponent) or 1.0
    local damagedFactor = math.max(0, 1.0 - damagedRatio) ^ damageExp

    local anomalyRatio = nil
    if totalVoxels > 0 and valid(outputData) and outputData.Map_IndexToAnomalyVariantVoxelNum then
        local anomNum = mapFindNumber(outputData.Map_IndexToAnomalyVariantVoxelNum, mineralIdx)
        if anomNum ~= nil then
            anomalyRatio = clamp(anomNum / totalVoxels, 0, 1)
        end
    end
    if anomalyRatio == nil then
        anomalyRatio = 0
        pcall(function()
            if ore.GetMajorAnomalyVariantRatio then
                anomalyRatio = tonumber(ore:GetMajorAnomalyVariantRatio()) or 0
            end
        end)
    end
    local anomalyAddend = valid(cfg) and tonumber(cfg.GemValueAnomalyVariantAddendFactor) or 0
    local anomalyFactor = 1.0 + anomalyRatio * anomalyAddend

    local qualityPowerFactor, qualityTradeFactor = 1.0, 1.0
    local voxelLib = getVoxelLib()
    local qPowNative, qTrdNative = nil, nil
    if valid(voxelLib) and voxelLib.GetMineralQualityValueWeightedMultiplierForIndex and valid(outputData) and valid(cfg) then
        local okQP, qp = pcall(function()
            return tonumber(voxelLib:GetMineralQualityValueWeightedMultiplierForIndex(mineralIdx, outputData, cfg.MineralQualityFactor_GemPower))
        end)
        if okQP and qp and qp > 0 then qPowNative = qp end
        local okQT, qt = pcall(function()
            return tonumber(voxelLib:GetMineralQualityValueWeightedMultiplierForIndex(mineralIdx, outputData, cfg.MineralQualityFactor_Trade))
        end)
        if okQT and qt and qt > 0 then qTrdNative = qt end
    end
    local qPowManual = valid(cfg) and computeQualityWeightedMultiplier(outputData, mineralIdx, cfg.MineralQualityFactor_GemPower) or nil
    local qTrdManual = valid(cfg) and computeQualityWeightedMultiplier(outputData, mineralIdx, cfg.MineralQualityFactor_Trade) or nil
    if qPowManual and qPowManual > 0 and (not qPowNative or math.abs(qPowNative - 1.0) < 1e-4) then
        qualityPowerFactor = qPowManual
    elseif qPowNative then
        qualityPowerFactor = qPowNative
    end
    if qTrdManual and qTrdManual > 0 and (not qTrdNative or math.abs(qTrdNative - 1.0) < 1e-4) then
        qualityTradeFactor = qTrdManual
    elseif qTrdNative then
        qualityTradeFactor = qTrdNative
    end

    local powerGlobal = valid(cfg) and tonumber(cfg.GemPowerGlobalFactor) or 1.0
    local valueFactor = valid(cfg) and tonumber(cfg.GemValueFactor) or 1.0
    local valueGrowth = valid(cfg) and tonumber(cfg.GemValueGrowthFactor) or 1.0
    local scoreMult = getScoreMultiplier()
    local sellAttrMult = readSellAttrMultiplier(ctx or ore)

    local powerBaseNoPurity = damagedFactor * qualityPowerFactor * powerGlobal * anomalyFactor
    local priceBaseNoPurity = mineralPrice * valueFactor * damagedFactor * qualityTradeFactor * anomalyFactor * scoreMult * sellAttrMult

    logFn(('刻面系数对齐：idx=%d · 纯度=%.3f^%.2f · 损=%.3f · 异变=%.3f · 品质(能=%.3f 价=%.3f) · 全局=%.3f · 售卖=%.2f'):format(
        mineralIdx, purity, purityExp, damagedRatio, anomalyRatio,
        qualityPowerFactor, qualityTradeFactor, powerGlobal, sellAttrMult))

    return {
        mineralIdx = mineralIdx,
        mineralName = mineralName,
        totalVoxels = totalVoxels,
        netVoxels = netVoxels,
        maxVoxels = maxVoxels,
        density = density,
        purity = purity,
        purityExp = purityExp,
        powerBaseNoPurity = powerBaseNoPurity,
        priceBaseNoPurity = priceBaseNoPurity,
        powerConst = purityFactor * powerBaseNoPurity,
        priceConst = purityFactor * priceBaseNoPurity,
        valueGrowth = valueGrowth,
    }
end

local function effectiveCapVoxels(metrics, targetWeight)
    local maxVoxels = metrics.maxVoxels or 0
    local density = (metrics.density and metrics.density > 0) and metrics.density or 1.0
    local hardCap = (maxVoxels > 0) and (maxVoxels * CAP_MARGIN) or 0
    if targetWeight and targetWeight > 0 then
        local customCap = targetWeight / density
        if hardCap > 0 then
            return math.min(hardCap, customCap)
        end
        return customCap
    end
    return hardCap
end

-- 评估拟合结果：合规线锯切出的 ≤ 上限毛坯不做虚假缩放，直接按单块独立净重与纯度对齐刻面台公式
function M.evaluateRawFit(metrics, rawFit, targetWeight)
    if not metrics or not rawFit or not rawFit.rawScale or rawFit.rawScale <= 0 then return nil end
    local rawFitNet = rawFit.rawFitNet or 0
    local rawFitTotal = rawFit.rawFitTotal or rawFitNet
    if rawFitNet <= 0 or rawFitTotal <= 0 then return nil end

    local density = (metrics.density and metrics.density > 0) and metrics.density or 1.0
    local volScale = 1.0
    local linearScale = 1.0
    local capped = false
    if not rawFit.compliant then
        local capVoxels = effectiveCapVoxels(metrics, targetWeight)
        local capCheck = math.max(rawFitNet, rawFitTotal)
        if capVoxels > 0 and capCheck > capVoxels then
            volScale = capVoxels / capCheck
            linearScale = volScale ^ (1.0 / 3.0)
            capped = true
        end
    end

    local displayScale = rawFit.rawScale * linearScale
    local estWeight = (rawFitNet * volScale) * density
    local methodMult = 1.0 + (rawFit.addend or 0)
    local powerConst = metrics.powerConst or 1.0
    local priceConst = metrics.priceConst or 1.0
    if rawFit.piecePurity ~= nil and metrics.powerBaseNoPurity and metrics.priceBaseNoPurity then
        local pf = clamp(rawFit.piecePurity, 0, 1) ^ (metrics.purityExp or 1.0)
        powerConst = pf * metrics.powerBaseNoPurity
        priceConst = pf * metrics.priceBaseNoPurity
    end
    local power = estWeight * powerConst * methodMult
    local price = (estWeight ^ (metrics.valueGrowth or 1.0)) * priceConst * methodMult

    return {
        name = rawFit.name,
        mesh = rawFit.mesh,
        angleTol = rawFit.angleTol,
        distTol = rawFit.distTol,
        addend = rawFit.addend,
        loc = rawFit.loc,
        rot = rawFit.rot,
        isRotator = rawFit.isRotator,
        rawScale = rawFit.rawScale,
        displayScale = displayScale,
        linearScale = linearScale,
        rawRatio = rawFit.rawRatio,
        pieceRawWeight = rawFit.pieceRawWeight,
        piecePurity = rawFit.piecePurity,
        compliant = rawFit.compliant == true,
        estWeight = estWeight,
        capped = capped,
        power = power,
        price = price,
    }
end

-- 与原版 BP_FacetingTable:GetEstimateWeight 对齐：非水密网格退回 FinalReferenceBoundVolume 估算
local function computeRawVoxels(metrics, method, refVol, srcVol, boundVol, volValid)
    local totalVoxels = metrics.totalVoxels or 0
    local netVoxels = metrics.netVoxels or totalVoxels
    if volValid ~= false and srcVol and srcVol > 1e-6 and refVol and refVol > 0 then
        local rawRatio = clamp(refVol / srcVol, 0, 1)
        if rawRatio <= 0 then return nil end
        return totalVoxels * rawRatio, netVoxels * rawRatio, rawRatio
    elseif boundVol and boundVol > 0 then
        local ratioInBound = (method.obsoleteRatio and method.obsoleteRatio > 0) and method.obsoleteRatio or 0.5
        local estVoxels = boundVol * ratioInBound
        if estVoxels <= 0 then return nil end
        local rawFitTotal = (totalVoxels > 0) and math.min(estVoxels, totalVoxels) or estVoxels
        local rawFitNet = (netVoxels > 0 and totalVoxels > 0) and (rawFitTotal * (netVoxels / totalVoxels)) or rawFitTotal
        local rawRatio = (totalVoxels > 0) and clamp(rawFitTotal / totalVoxels, 0, 1) or 1.0
        return rawFitTotal, rawFitNet, rawRatio
    end
    return nil
end

function M.evaluateFit(metrics, method, fitScale, refVol, srcVol, boundVol, volValid, targetWeight)
    if not metrics or not method or not fitScale or fitScale <= 0 then return nil end
    local rawFitTotal, rawFitNet, rawRatio = computeRawVoxels(metrics, method, refVol, srcVol, boundVol, volValid)
    if not rawFitTotal then return nil end
    return M.evaluateRawFit(metrics, {
        name = method.name,
        mesh = method.mesh,
        angleTol = method.angleTol,
        distTol = method.distTol,
        addend = method.addend,
        rawScale = fitScale,
        rawFitTotal = rawFitTotal,
        rawFitNet = rawFitNet,
        rawRatio = rawRatio,
    }, targetWeight)
end

local function sortByMode(list, mode)
    table.sort(list, function(a, b)
        if mode == 'price' then
            if math.abs(a.price - b.price) > 1e-6 then return a.price > b.price end
            if math.abs(a.power - b.power) > 1e-6 then return a.power > b.power end
        elseif mode == 'weight' then
            if math.abs(a.estWeight - b.estWeight) > 1e-6 then return a.estWeight > b.estWeight end
            if math.abs(a.power - b.power) > 1e-6 then return a.power > b.power end
            if math.abs(a.price - b.price) > 1e-6 then return a.price > b.price end
        else
            if math.abs(a.power - b.power) > 1e-6 then return a.power > b.power end
            if math.abs(a.price - b.price) > 1e-6 then return a.price > b.price end
        end
        return (a.name or a.sortKey or '') < (b.name or b.sortKey or '')
    end)
end

local function extractFitTransform(fit)
    local mathLib = getMath()
    local loc, rot
    if valid(mathLib) and mathLib.BreakTransform and fit.OptimalTransform then
        local outLoc, outRot, outScale = {}, {}, {}
        local ok = pcall(function()
            mathLib:BreakTransform(fit.OptimalTransform, outLoc, outRot, outScale)
        end)
        if ok and outLoc.X ~= nil and outRot.Pitch ~= nil then
            loc = vec(tonumber(outLoc.X) or 0, tonumber(outLoc.Y) or 0, tonumber(outLoc.Z) or 0)
            rot = { Pitch = tonumber(outRot.Pitch) or 0, Yaw = tonumber(outRot.Yaw) or 0, Roll = tonumber(outRot.Roll) or 0 }
            return loc, rot, true
        end
    end
    local tf = fit.OptimalTransform
    if tf and tf.Translation then
        loc = vec(tonumber(tf.Translation.X) or 0, tonumber(tf.Translation.Y) or 0, tonumber(tf.Translation.Z) or 0)
        local r = tf.Rotation or { X = 0, Y = 0, Z = 0, W = 1 }
        rot = { X = tonumber(r.X) or 0, Y = tonumber(r.Y) or 0, Z = tonumber(r.Z) or 0, W = tonumber(r.W) or 1 }
        return loc, rot, false
    end
    return vec(0, 0, 0), { Pitch = 0, Yaw = 0, Roll = 0 }, true
end

local function silenceStone(stone)
    if not valid(stone) then return end
    pcall(function() stone:SetActorHiddenInGame(true) end)
    pcall(function() stone:SetActorEnableCollision(false) end)
    pcall(function() stone:SetActorTickEnabled(false) end)
    pcall(function()
        if valid(stone.ProceduralMesh) then
            stone.ProceduralMesh:SetVisibility(false, false)
            stone.ProceduralMesh:SetCollisionEnabled(0)
        end
    end)
    pcall(function()
        if valid(stone.SM_Reference) then
            stone.SM_Reference:SetVisibility(false, false)
            stone.SM_Reference:SetCollisionEnabled(0)
        end
    end)
    pcall(function()
        if valid(stone.ProcMesh_FacetReference) then
            stone.ProcMesh_FacetReference:SetVisibility(false, true)
            stone.ProcMesh_FacetReference:SetCollisionEnabled(0)
        end
    end)
end

-- 创建完全隐藏、无 Tick、无碰撞的原点离线求解器（绝不挂到矿石上，避免 Z-fighting 闪烁）
local function spawnDetachedStone(ctx)
    local gs = getGS()
    local cls = loadAsset(PATH_FACET_STONE)
    if not valid(gs) or not valid(cls) then
        return nil, '无法加载 BP_FacetStone'
    end
    local noOwner = type(CreateInvalidObject) == 'function' and CreateInvalidObject() or nil
    local okSpawn, stone = pcall(function()
        local actor = gs:BeginDeferredActorSpawnFromClass(ctx, cls, identity, 1, noOwner, 1)
        if not valid(actor) then return nil end
        return gs:FinishSpawningActor(actor, identity, 1)
    end)
    if not okSpawn or not valid(stone) then
        return nil, '创建切法求解器失败'
    end
    silenceStone(stone)
    return stone, nil
end

-- 统一以 CurrentVoxelWorld 自身局部坐标系生成网格，彻底避免 BP_VoxelWorldCtl:CalibrateByWorldBound
-- 每次切割后移动 CurrentVoxelWorld 居中导致的虚影漂移错位。
local function hostTransform(ore, world)
    if valid(world) and world.GetTransform then
        local ok, tf = pcall(function() return world:GetTransform() end)
        if ok and tf then return tf end
    end
    if valid(ore) and ore.GetTransform then
        local ok, tf = pcall(function() return ore:GetTransform() end)
        if ok and tf then return tf end
    end
    return identity
end

local function convertStoneFromOre(stone, ore, world)
    local refTf = hostTransform(ore, world)
    local okConv, converted = pcall(function()
        return stone:ConvertFromVoxelWorld(world, refTf, false, false)
    end)
    silenceStone(stone)
    if not okConv or not converted then return false, '无法从当前体素生成切法网格' end
    local okSec, sections = pcall(function()
        local pm = stone.GetProceduralMeshComponent and stone:GetProceduralMeshComponent() or stone.ProceduralMesh
        return valid(pm) and tonumber(pm:GetNumSections()) or 0
    end)
    if not okSec or (sections or 0) <= 0 then return false, '当前宝石体素网格为空' end
    return true, nil
end

local function spawnHelperStone(ctx, ore, world)
    destroyStone()
    local stone, err = spawnDetachedStone(ctx)
    if not valid(stone) then return nil, err end
    local ok, cErr = convertStoneFromOre(stone, ore, world)
    if not ok then
        pcall(function() stone:K2_DestroyActor() end)
        return nil, cErr
    end
    state.stone = stone
    return stone, nil
end

-- 读取矿石在 CurrentVoxelWorld 本地坐标系下的包围盒 (center, extent)
local function readLocalBounds(stone, ore, world)
    local ksl = getKSL()
    if valid(ksl) and ksl.GetComponentBounds and valid(stone) and valid(stone.ProceduralMesh) then
        local outO, outE, outR = {}, {}, {}
        local ok = pcall(function()
            ksl:GetComponentBounds(stone.ProceduralMesh, outO, outE, outR)
        end)
        if ok and outE.X and outE.Y and outE.Z then
            local ex, ey, ez = tonumber(outE.X) or 0, tonumber(outE.Y) or 0, tonumber(outE.Z) or 0
            if ex > 0.1 and ey > 0.1 and ez > 0.1 then
                return vec(tonumber(outO.X) or 0, tonumber(outO.Y) or 0, tonumber(outO.Z) or 0), vec(ex, ey, ez)
            end
        end
    end
    local mathLib = getMath()
    local centerW, halfW = Surface.bounds(world)
    local refTf = hostTransform(ore, world)
    if centerW and halfW and valid(mathLib) and mathLib.InverseTransformLocation then
        local ok, cLocal = pcall(function()
            return mathLib:InverseTransformLocation(refTf, centerW)
        end)
        if ok and cLocal and cLocal.X then
            return vec(tonumber(cLocal.X) or 0, tonumber(cLocal.Y) or 0, tonumber(cLocal.Z) or 0),
                vec(tonumber(halfW.X) or 10, tonumber(halfW.Y) or 10, tonumber(halfW.Z) or 10)
        end
    end
    return vec(0, 0, 0), vec(10, 10, 10)
end

-- 读取 CurrentVoxelWorld 在自身局部坐标系下的精确体素网格（原点 + 单体素步距基底），
-- 与引擎 UpdateGrid / ResolveSeparationSawPlaneEntry 使用的 LocalToGlobal(0/1) 及 v·n = k + 0.5 完全一致。
local function readSawBasis(ore, world, meshExtent)
    local mathLib = getMath()
    local refTf = hostTransform(ore, world)
    local worldTf = nil
    pcall(function() worldTf = valid(world) and world.GetTransform and world:GetTransform() or nil end)

    local function toVec(v)
        if not v or v.X == nil then return nil end
        return vec(tonumber(v.X) or 0, tonumber(v.Y) or 0, tonumber(v.Z) or 0)
    end

    local function mapAxis(v)
        if valid(mathLib) and mathLib.TransformDirection and mathLib.InverseTransformDirection and refTf and worldTf then
            local ok, mapped = pcall(function()
                local wDir = mathLib:TransformDirection(worldTf, v)
                return mathLib:InverseTransformDirection(refTf, wDir)
            end)
            if ok and mapped and mapped.X then
                return vnorm(vec(tonumber(mapped.X) or 0, tonumber(mapped.Y) or 0, tonumber(mapped.Z) or 0))
            end
        end
        return vnorm(v)
    end

    local origin = nil
    local stepX, stepY, stepZ = nil, nil, nil
    if valid(world) and world.LocalToGlobal and valid(mathLib) and mathLib.InverseTransformLocation and refTf then
        pcall(function()
            local p0 = toVec(mathLib:InverseTransformLocation(refTf, world:LocalToGlobal(vec(0, 0, 0))))
            local px = toVec(mathLib:InverseTransformLocation(refTf, world:LocalToGlobal(vec(1, 0, 0))))
            local py = toVec(mathLib:InverseTransformLocation(refTf, world:LocalToGlobal(vec(0, 1, 0))))
            local pz = toVec(mathLib:InverseTransformLocation(refTf, world:LocalToGlobal(vec(0, 0, 1))))
            if p0 and px and py and pz then
                local sx = vadd(px, p0, -1)
                local sy = vadd(py, p0, -1)
                local sz = vadd(pz, p0, -1)
                if vdot(sx, sx) > 1e-8 and vdot(sy, sy) > 1e-8 and vdot(sz, sz) > 1e-8 then
                    origin, stepX, stepY, stepZ = p0, sx, sy, sz
                end
            end
        end)
    end

    local uX, uY, uZ
    if stepX and stepY and stepZ then
        uX = vnorm(stepX)
        uY = vnorm(vadd(vnorm(stepY), uX, -vdot(vnorm(stepY), uX)))
        uZ = vnorm(vcross(uX, uY))
        if vdot(uZ, stepZ) < 0 then uZ = vneg(uZ) end
    else
        uX = mapAxis(vec(1, 0, 0))
        uY = mapAxis(vec(0, 1, 0))
        uZ = mapAxis(vec(0, 0, 1))
        uY = vnorm(vadd(uY, uX, -vdot(uY, uX)))
        uZ = vnorm(vcross(uX, uY))
        local vs = nil
        pcall(function() vs = tonumber(world.VoxelSize) end)
        if vs and vs > 1e-4 then
            origin = vec(0, 0, 0)
            stepX = vec(uX.X * vs, uX.Y * vs, uX.Z * vs)
            stepY = vec(uY.X * vs, uY.Y * vs, uY.Z * vs)
            stepZ = vec(uZ.X * vs, uZ.Y * vs, uZ.Z * vs)
        end
    end

    local function meshProj(u)
        return math.max(0.5,
            math.abs(u.X) * (meshExtent.X or 10)
            + math.abs(u.Y) * (meshExtent.Y or 10)
            + math.abs(u.Z) * (meshExtent.Z or 10))
    end
    local eX, eY, eZ = meshProj(uX), meshProj(uY), meshProj(uZ)

    pcall(function()
        local box = world.CustomWorldBounds
        if not box or not world.LocalToGlobal or not valid(mathLib) or not mathLib.InverseTransformLocation or not refTf then
            return
        end
        local lo, hi = box.Min, box.Max
        if not (hi.X > lo.X and hi.Y > lo.Y and hi.Z > lo.Z) then return end
        local p0 = mathLib:InverseTransformLocation(refTf, world:LocalToGlobal(vec(lo.X, lo.Y, lo.Z)))
        local px = mathLib:InverseTransformLocation(refTf, world:LocalToGlobal(vec(hi.X, lo.Y, lo.Z)))
        local py = mathLib:InverseTransformLocation(refTf, world:LocalToGlobal(vec(lo.X, hi.Y, lo.Z)))
        local pz = mathLib:InverseTransformLocation(refTf, world:LocalToGlobal(vec(lo.X, lo.Y, hi.Z)))
        local function halfDist(a, b)
            local dx, dy, dz = (b.X - a.X), (b.Y - a.Y), (b.Z - a.Z)
            return math.sqrt(dx * dx + dy * dy + dz * dz) * 0.5
        end
        local wx, wy, wz = halfDist(p0, px), halfDist(p0, py), halfDist(p0, pz)
        if wx > 0.5 then eX = math.min(eX, wx) end
        if wy > 0.5 then eY = math.min(eY, wy) end
        if wz > 0.5 then eZ = math.min(eZ, wz) end
    end)

    local grid = (origin and stepX and stepY and stepZ) and {
        origin = origin,
        stepX = stepX,
        stepY = stepY,
        stepZ = stepZ,
        invLen2X = 1.0 / vdot(stepX, stepX),
        invLen2Y = 1.0 / vdot(stepY, stepY),
        invLen2Z = 1.0 / vdot(stepZ, stepZ),
    } or nil

    return {
        { id = 1, u = uX, e = eX, v = vec(1, 0, 0), tag = 'X' },
        { id = 2, u = uY, e = eY, v = vec(0, 1, 0), tag = 'Y' },
        { id = 3, u = uZ, e = eZ, v = vec(0, 0, 1), tag = 'Z' },
        grid = grid,
    }
end

local function lookupSawPlane(voxelNormal)
    local x = math.floor((voxelNormal.X or 0) + 0.5)
    local y = math.floor((voxelNormal.Y or 0) + 0.5)
    local z = math.floor((voxelNormal.Z or 0) + 0.5)
    if x < 0 or (x == 0 and y < 0) or (x == 0 and y == 0 and z < 0) then
        x, y, z = -x, -y, -z
    end
    local planes = Saw.getPlanes and Saw.getPlanes() or {}
    for i = 1, #planes do
        local p = planes[i]
        if p.normal.X == x and p.normal.Y == y and p.normal.Z == z then
            return p.id, p.label, vec(x, y, z)
        end
    end
    return nil, '?', vec(x, y, z)
end

-- 将候选切面位置与法向严格量化到游戏线锯合法切面 v·n = k + 0.5（k ∈ Z）
local function snapPlaneToVoxelGrid(grid, targetPos, center, fallbackNormal, voxelNormal)
    local pid, plabel, canonN = lookupSawPlane(voxelNormal)
    local n2 = canonN.X * canonN.X + canonN.Y * canonN.Y + canonN.Z * canonN.Z
    if not grid or n2 < 1 then
        return targetPos, vnorm(fallbackNormal), nil, pid, plabel, canonN
    end
    local function localToVoxel(p)
        local d = vadd(p, grid.origin, -1)
        return vec(
            vdot(d, grid.stepX) * grid.invLen2X,
            vdot(d, grid.stepY) * grid.invLen2Y,
            vdot(d, grid.stepZ) * grid.invLen2Z
        )
    end
    local function voxelToLocal(v)
        return vec(
            grid.origin.X + v.X * grid.stepX.X + v.Y * grid.stepY.X + v.Z * grid.stepZ.X,
            grid.origin.Y + v.X * grid.stepX.Y + v.Y * grid.stepY.Y + v.Z * grid.stepZ.Y,
            grid.origin.Z + v.X * grid.stepX.Z + v.Y * grid.stepY.Z + v.Z * grid.stepZ.Z
        )
    end
    -- 反变法向量（支持任意非均匀缩放）：N_local = nx*(eX/|eX|^2) + ny*(eY/|eY|^2) + nz*(eZ/|eZ|^2)
    local nLocal = vnorm(vec(
        canonN.X * grid.stepX.X * grid.invLen2X + canonN.Y * grid.stepY.X * grid.invLen2Y + canonN.Z * grid.stepZ.X * grid.invLen2Z,
        canonN.X * grid.stepX.Y * grid.invLen2X + canonN.Y * grid.stepY.Y * grid.invLen2Y + canonN.Z * grid.stepZ.Y * grid.invLen2Z,
        canonN.X * grid.stepX.Z * grid.invLen2X + canonN.Y * grid.stepY.Z * grid.invLen2Y + canonN.Z * grid.stepZ.Z * grid.invLen2Z
    ))
    -- 保持法向与期望侧向一致，避免切片半空间翻转（不改变平面方程本身）
    if vdot(nLocal, fallbackNormal) < 0 then
        nLocal = vneg(nLocal)
    end
    local vTarget = localToVoxel(targetPos)
    local vCenter = localToVoxel(center)
    local dRaw = vTarget.X * canonN.X + vTarget.Y * canonN.Y + vTarget.Z * canonN.Z
    local k = math.floor(dRaw)
    local planeD = k + 0.5
    local dCenter = vCenter.X * canonN.X + vCenter.Y * canonN.Y + vCenter.Z * canonN.Z
    local shift = (planeD - dCenter) / n2
    local vPlane = vec(
        vCenter.X + canonN.X * shift,
        vCenter.Y + canonN.Y * shift,
        vCenter.Z + canonN.Z * shift
    )
    return voxelToLocal(vPlane), nLocal, k, pid, plabel, canonN
end

-- 计算给定切面在本地包围盒上的显示矩形（用于半透明分割面参考片）
local function makeVisualPlane(pos, normal, uAxis, vAxis, center, extent, uClampMin, uClampMax, colorIdx, sawPlaneId, sawLabel, voxelK, voxelNormal)
    local n = vnorm(normal)
    local u = vnorm(uAxis)
    local v = vnorm(vAxis)
    local pad = 1.12
    local halfU = (math.abs(u.X) * extent.X + math.abs(u.Y) * extent.Y + math.abs(u.Z) * extent.Z) * pad
    local halfV = (math.abs(v.X) * extent.X + math.abs(v.Y) * extent.Y + math.abs(v.Z) * extent.Z) * pad
    local du = vdot(vadd(center, pos, -1), u)
    local dv = vdot(vadd(center, pos, -1), v)
    local uMin = uClampMin ~= nil and uClampMin or (du - halfU)
    local uMax = uClampMax ~= nil and uClampMax or (du + halfU)
    local vMin = dv - halfV
    local vMax = dv + halfV
    return {
        pos = pos,
        normal = n,
        uAxis = u,
        vAxis = v,
        uMin = uMin,
        uMax = uMax,
        vMin = vMin,
        vMax = vMax,
        color = PLANE_COLORS[colorIdx or 1] or PLANE_COLORS[1],
        sawPlaneId = sawPlaneId,
        sawLabel = sawLabel,
        voxelK = voxelK,
        voxelNormal = voxelNormal,
    }
end

-- 按线锯体素网格的 9 个合法切割方向及离散切面 v·n = k + 0.5 生成 2 颗或 3 颗候选分割方案
function M.buildSplitPlans(center, extent, splitCount, sawBasis)
    local axes = {}
    local grid = (type(sawBasis) == 'table') and sawBasis.grid or nil
    if type(sawBasis) == 'table' and #sawBasis == 3 then
        for i = 1, 3 do
            axes[i] = {
                id = sawBasis[i].id or i,
                u = vnorm(sawBasis[i].u),
                e = math.max(0.5, sawBasis[i].e or 10),
                v = sawBasis[i].v or (i == 1 and vec(1, 0, 0) or (i == 2 and vec(0, 1, 0) or vec(0, 0, 1))),
                tag = sawBasis[i].tag or tostring(i),
            }
        end
    else
        axes = {
            { id = 1, u = vec(1, 0, 0), e = math.max(0.5, extent.X or 10), v = vec(1, 0, 0), tag = 'X' },
            { id = 2, u = vec(0, 1, 0), e = math.max(0.5, extent.Y or 10), v = vec(0, 1, 0), tag = 'Y' },
            { id = 3, u = vec(0, 0, 1), e = math.max(0.5, extent.Z or 10), v = vec(0, 0, 1), tag = 'Z' },
        }
    end
    table.sort(axes, function(a, b) return a.e > b.e end)
    local a1, a2, a3 = axes[1], axes[2], axes[3]
    local plans = {}
    local seen = {}

    if splitCount == 2 then
        local function addTwoCut(name, pos, normal, uAxis, vAxis, voxelNormal)
            local sPos, sNorm, vk, pid, plabel, canonN = snapPlaneToVoxelGrid(grid, pos, center, normal, voxelNormal)
            local key = pid and vk and (tostring(pid) .. ':' .. tostring(vk)) or nil
            if key and seen[key] then return end
            if key then seen[key] = true end
            plans[#plans + 1] = {
                name = name,
                planes = { makeVisualPlane(sPos, sNorm, uAxis, vAxis, center, extent, nil, nil, 1, pid, plabel, vk, canonN) },
                pieces = {
                    { { pos = sPos, normal = sNorm } },
                    { { pos = sPos, normal = vneg(sNorm) } },
                },
            }
        end
        addTwoCut('主轴对分', center, a1.u, a2.u, a3.u, a1.v)
        addTwoCut('主轴偏分左', vadd(center, a1.u, -0.20 * a1.e), a1.u, a2.u, a3.u, a1.v)
        addTwoCut('主轴偏分右', vadd(center, a1.u,  0.20 * a1.e), a1.u, a2.u, a3.u, a1.v)
        addTwoCut('主轴大偏左', vadd(center, a1.u, -0.34 * a1.e), a1.u, a2.u, a3.u, a1.v)
        addTwoCut('主轴大偏右', vadd(center, a1.u,  0.34 * a1.e), a1.u, a2.u, a3.u, a1.v)
        addTwoCut('次轴对分', center, a2.u, a1.u, a3.u, a2.v)
        if a2.e >= 0.55 * a1.e then
            addTwoCut('次轴偏分左', vadd(center, a2.u, -0.22 * a2.e), a2.u, a1.u, a3.u, a2.v)
            addTwoCut('次轴偏分右', vadd(center, a2.u,  0.22 * a2.e), a2.u, a1.u, a3.u, a2.v)
        end
        local d1 = vnorm(vadd(a1.u, a2.u, 1))
        local d2 = vnorm(vadd(a1.u, a2.u, -1))
        addTwoCut('斜切对分A', center, d1, d2, a3.u, vadd(a1.v, a2.v, 1))
        addTwoCut('斜切对分B', center, d2, d1, a3.u, vadd(a1.v, a2.v, -1))
        if a3.e >= 0.45 * a1.e then
            addTwoCut('厚轴对分', center, a3.u, a1.u, a2.u, a3.v)
        end
        return plans
    end

    if splitCount == 3 then
        -- 方案 1：沿主轴平行两刀（严格量化到游戏切面，确保两刀不重合）
        local function addParallel3(name, ax, uVis, vVis)
            local p1Raw = vadd(center, ax.u, -0.30 * ax.e)
            local p2Raw = vadd(center, ax.u,  0.30 * ax.e)
            local p1, n1, vk1, pid1, plabel1, cn1 = snapPlaneToVoxelGrid(grid, p1Raw, center, ax.u, ax.v)
            local p2, n2, vk2, pid2, plabel2, cn2 = snapPlaneToVoxelGrid(grid, p2Raw, center, ax.u, ax.v)
            if vk1 ~= nil and vk2 ~= nil and vk1 == vk2 then return end
            if vdot(vadd(p2, p1, -1), n1) < 0 then
                p1, p2 = p2, p1
                vk1, vk2 = vk2, vk1
            end
            local key = pid1 and vk1 and vk2 and ('P:' .. pid1 .. ':' .. vk1 .. ':' .. vk2) or nil
            if key and seen[key] then return end
            if key then seen[key] = true end
            plans[#plans + 1] = {
                name = name,
                planes = {
                    makeVisualPlane(p1, n1, uVis, vVis, center, extent, nil, nil, 1, pid1, plabel1, vk1, cn1),
                    makeVisualPlane(p2, n2, uVis, vVis, center, extent, nil, nil, 2, pid2, plabel2, vk2, cn2),
                },
                pieces = {
                    { { pos = p1, normal = vneg(n1) } },
                    { { pos = p1, normal = n1 }, { pos = p2, normal = vneg(n2) } },
                    { { pos = p2, normal = n2 } },
                },
            }
        end
        addParallel3('平行三切', a1, a2.u, a3.u)
        if a2.e >= 0.55 * a1.e then
            addParallel3('横向三切', a2, a1.u, a3.u)
        end

        -- 方案 2：T 型两刀（刀1/刀2 均严格落在线锯游戏切面上，刀2 参考片精准截断于刀1）
        local function addTCut(name, primaryAx, secondaryAx, thirdAx, frac, splitSide)
            local p1Raw = vadd(center, primaryAx.u, frac * primaryAx.e)
            local p1, n1, vk1, pid1, plabel1, cn1 = snapPlaneToVoxelGrid(grid, p1Raw, center, primaryAx.u, primaryAx.v)
            local p2Base, n2, vk2, pid2, plabel2, cn2 = snapPlaneToVoxelGrid(grid, center, center, secondaryAx.u, secondaryAx.v)
            local p2 = vadd(p1, n2, vdot(vadd(p2Base, p1, -1), n2))
            local nSplit = splitSide > 0 and n1 or vneg(n1)
            local nSolo = vneg(nSplit)
            local padSpan = primaryAx.e * 1.12
            local dc1 = vdot(vadd(center, p1, -1), n1)
            local uMin2, uMax2
            if splitSide > 0 then
                uMin2, uMax2 = 0, math.max(0.5, dc1 + padSpan)
            else
                uMin2, uMax2 = math.min(-0.5, dc1 - padSpan), 0
            end
            local key = pid1 and pid2 and vk1 and vk2 and ('T:' .. pid1 .. ':' .. vk1 .. ':' .. pid2 .. ':' .. vk2 .. ':' .. splitSide) or nil
            if key and seen[key] then return end
            if key then seen[key] = true end
            plans[#plans + 1] = {
                name = name,
                planes = {
                    makeVisualPlane(p1, n1, n2, thirdAx.u, center, extent, nil, nil, 1, pid1, plabel1, vk1, cn1),
                    makeVisualPlane(p2, n2, n1, thirdAx.u, center, extent, uMin2, uMax2, 2, pid2, plabel2, vk2, cn2),
                },
                pieces = {
                    { { pos = p1, normal = nSolo } },
                    { { pos = p1, normal = nSplit }, { pos = p2, normal = n2 } },
                    { { pos = p1, normal = nSplit }, { pos = p2, normal = vneg(n2) } },
                },
            }
        end
        addTCut('T型三切A', a1, a2, a3, -0.25,  1)
        addTCut('T型三切B', a1, a2, a3,  0.25, -1)
        if a2.e >= 0.65 * a1.e then
            addTCut('T型三切C', a2, a1, a3, 0.0,  1)
            addTCut('T型三切D', a2, a1, a3, 0.0, -1)
        end
        return plans
    end

    return plans
end

local function makePlaneAtK(grid, center, extent, planeId, k, uAxis, vAxis, colorIdx, uClampMin, uClampMax)
    local planes = Saw.getPlanes and Saw.getPlanes() or {}
    local pDef = planes[planeId]
    if not pDef or not grid then return nil end
    local cn = vec(pDef.normal.X, pDef.normal.Y, pDef.normal.Z)
    local n2 = cn.X * cn.X + cn.Y * cn.Y + cn.Z * cn.Z
    if n2 < 1 then return nil end
    local function toVoxel(p)
        local d = vadd(p, grid.origin, -1)
        return vec(
            vdot(d, grid.stepX) * grid.invLen2X,
            vdot(d, grid.stepY) * grid.invLen2Y,
            vdot(d, grid.stepZ) * grid.invLen2Z
        )
    end
    local function toLocal(v)
        return vec(
            grid.origin.X + v.X * grid.stepX.X + v.Y * grid.stepY.X + v.Z * grid.stepZ.X,
            grid.origin.Y + v.X * grid.stepX.Y + v.Y * grid.stepY.Y + v.Z * grid.stepZ.Y,
            grid.origin.Z + v.X * grid.stepX.Z + v.Y * grid.stepY.Z + v.Z * grid.stepZ.Z
        )
    end
    -- nLocal 严格指向 canonN 增加方向（正半空间 v·canonN > k + 0.5）
    local nLocal = vnorm(vec(
        cn.X * grid.stepX.X * grid.invLen2X + cn.Y * grid.stepY.X * grid.invLen2Y + cn.Z * grid.stepZ.X * grid.invLen2Z,
        cn.X * grid.stepX.Y * grid.invLen2X + cn.Y * grid.stepY.Y * grid.invLen2Y + cn.Z * grid.stepZ.Y * grid.invLen2Z,
        cn.X * grid.stepX.Z * grid.invLen2X + cn.Y * grid.stepY.Z * grid.invLen2Y + cn.Z * grid.stepZ.Z * grid.invLen2Z
    ))
    local vCenter = toVoxel(center)
    local planeD = k + 0.5
    local dCenter = vCenter.X * cn.X + vCenter.Y * cn.Y + vCenter.Z * cn.Z
    local shift = (planeD - dCenter) / n2
    local vPlane = vec(vCenter.X + cn.X * shift, vCenter.Y + cn.Y * shift, vCenter.Z + cn.Z * shift)
    local pos = toLocal(vPlane)
    local u = uAxis
    local v = vAxis
    if not u or not v then
        local ref = (math.abs(nLocal.Z) < 0.9) and vec(0, 0, 1) or vec(1, 0, 0)
        u = vnorm(vcross(ref, nLocal))
        v = vnorm(vcross(nLocal, u))
    end
    return pos, nLocal, makeVisualPlane(pos, nLocal, u, v, center, extent, uClampMin, uClampMax, colorIdx, planeId, pDef.label, k, cn)
end

-- 从 ore['Output Data'] 读取全部实心体素精确整数坐标与主宝石标记（零射线、零体素采样开销）
-- 注意 UE4SS USTRUCT 规则：访问不存在的字段会直接抛错，必须严格使用真实字段名：
-- 1. Index_ToVoxelPositions: TMap<int32, FIntVectorArrayWrapper { IntVectorArray: TArray<FIntVector> }>
-- 2. ContinuousMineralVoxelGroups: TArray<FMineralContinuousVoxelGroup { GroupId, MineralIdentificationInfo, VoxelPositions }>
local function collectOreVoxels(ore, majorIdx, majorName)
    if not valid(ore) then return nil, 'ore_invalid' end
    local outputData = nil
    pcall(function() outputData = ore['Output Data'] end)
    if not valid(outputData) then return nil, 'no_output_data' end

    local xs, ys, zs, majs = {}, {}, {}, {}
    local count, majorCount = 0, 0
    local err1, err2 = nil, nil

    local function pushArray(arr, isMajor)
        if not arr then return end
        local n = #arr
        if n <= 0 then return end
        local first = arr[1]
        local okGet, getFn = pcall(function() return first.get end)
        local needUnwrap = okGet and type(getFn) == 'function'
        local majFlag = isMajor and 1 or 0
        for i = 1, n do
            local p = needUnwrap and arr[i]:get() or arr[i]
            if p ~= nil then
                local x = p.X
                local y = p.Y
                local z = p.Z
                if x and y and z then
                    count = count + 1
                    xs[count] = math.floor(x + 0.5)
                    ys[count] = math.floor(y + 0.5)
                    zs[count] = math.floor(z + 0.5)
                    majs[count] = majFlag
                end
            end
        end
        if isMajor then majorCount = majorCount + n end
    end

    local ok1, e1 = pcall(function()
        local map = outputData.Index_ToVoxelPositions
        if not map then return end
        local function visit(k, v)
            local mIdx = tonumber(unwrap(k))
            local entry = unwrap(v)
            if not entry then return end
            local arr = nil
            local okA, a = pcall(function() return entry.IntVectorArray end)
            if okA and a ~= nil then
                arr = a
            else
                local okB, b = pcall(function() return entry.VoxelPositions end)
                if okB and b ~= nil then
                    arr = b
                elseif type(entry) == 'table' then
                    arr = entry
                end
            end
            if arr then
                pushArray(arr, mIdx == majorIdx)
            end
        end
        if type(map) == 'table' and not map.ForEach then
            for k, v in pairs(map) do visit(k, v) end
        elseif map.ForEach then
            map:ForEach(visit)
        end
    end)
    if not ok1 then err1 = tostring(e1) end

    if count == 0 then
        local ok2, e2 = pcall(function()
            local groups = outputData.ContinuousMineralVoxelGroups
            if not groups then return end
            local gn = #groups
            for i = 1, gn do
                local g = unwrap(groups[i])
                if g then
                    local okP, pts = pcall(function() return g.VoxelPositions end)
                    if okP and pts then
                        local isMajor = true
                        if majorName and majorName ~= '' then
                            local okN, gName = pcall(function()
                                local info = g.MineralIdentificationInfo
                                return info and asString(info.MineralName) or nil
                            end)
                            if okN and gName and gName ~= '' then
                                isMajor = (gName == majorName)
                            end
                        end
                        pushArray(pts, isMajor)
                    end
                end
            end
        end)
        if not ok2 then err2 = tostring(e2) end
    end

    if count == 0 then
        return nil, ('empty(map=%s, grp=%s)'):format(tostring(err1 or '0'), tostring(err2 or '0'))
    end
    if majorCount == 0 then
        for i = 1, count do majs[i] = 1 end
        majorCount = count
    end
    return { x = xs, y = ys, z = zs, major = majs, count = count, majorCount = majorCount }, nil
end

-- 按游戏线锯 9 个合法切割面（v·n = k + 0.5）与真实体素分布，精确生成所有保留块毛坯均 ≤ pieceCapVoxels 的合规方案
function M.buildCompliantSplitPlans(voxels, center, extent, splitCount, sawBasis, pieceCapVoxels, density, netScale)
    if not voxels or (voxels.count or 0) <= 0 or not pieceCapVoxels or pieceCapVoxels <= 0 then
        return nil, 'no_voxels'
    end
    local grid = (type(sawBasis) == 'table') and sawBasis.grid or nil
    if not grid then return nil, 'no_grid' end
    local sawPlanes = Saw.getPlanes and Saw.getPlanes() or {}
    if #sawPlanes < 9 then return nil, 'no_saw_planes' end
    density = (density and density > 0) and density or 1.0
    netScale = (netScale and netScale > 0) and netScale or 1.0

    local totalN = voxels.count
    local totalM = voxels.majorCount or totalN
    if splitCount == 2 and totalN > 2 * pieceCapVoxels then
        return nil, 'over_2cap'
    end
    if splitCount == 3 and totalN > 3 * pieceCapVoxels then
        return nil, 'over_3cap'
    end

    local xs, ys, zs, majs = voxels.x, voxels.y, voxels.z, voxels.major
    local function makeStat(tot, maj)
        local effNet = math.min(tot, maj * netScale)
        return {
            total = tot,
            major = maj,
            net = effNet,
            purity = (tot > 0) and clamp(maj / tot, 0, 1) or 1.0,
            rawWeight = tot * density,
            compliant = true,
        }
    end

    -- 为指定合法线锯方向 pid 构建精确 1D 层直方图与前缀和（v·n <= k 为负侧，v·n > k 为正侧）
    local histCache = {}
    local function getHist(pid)
        if histCache[pid] then return histCache[pid] end
        local n = sawPlanes[pid].normal
        local nx, ny, nz = n.X, n.Y, n.Z
        local totByK, majByK = {}, {}
        local kMin, kMax = math.huge, -math.huge
        for i = 1, totalN do
            local k = xs[i] * nx + ys[i] * ny + zs[i] * nz
            if k < kMin then kMin = k end
            if k > kMax then kMax = k end
            totByK[k] = (totByK[k] or 0) + 1
            if majs[i] == 1 then majByK[k] = (majByK[k] or 0) + 1 end
        end
        local prefTot, prefMaj = {}, {}
        local runT, runM = 0, 0
        for k = kMin, kMax do
            runT = runT + (totByK[k] or 0)
            runM = runM + (majByK[k] or 0)
            prefTot[k] = runT
            prefMaj[k] = runM
        end
        local h = { kMin = kMin, kMax = kMax, prefTot = prefTot, prefMaj = prefMaj }
        histCache[pid] = h
        return h
    end

    local plans, seen = {}, {}
    local minPieceVoxels = math.max(10, pieceCapVoxels * 0.25)

    if splitCount == 1 then
        -- 方案 A：1 刀合法线锯切面（9 方向 × 正/负两侧），找出恰好满足保留毛坯 ≤ pieceCapVoxels 的最大保留层
        for pid = 1, 9 do
            local h = getHist(pid)
            local lbl = sawPlanes[pid].label
            -- 留负侧（v·n <= k）：取满足 prefTot[k] <= cap 的最大 k
            local kNeg = nil
            for k = h.kMin, h.kMax - 1 do
                if h.prefTot[k] <= pieceCapVoxels then
                    kNeg = k
                else
                    break
                end
            end
            if kNeg and h.prefTot[kNeg] >= minPieceVoxels then
                local tot, maj = h.prefTot[kNeg], h.prefMaj[kNeg]
                local key = ('1N:%d:%d'):format(pid, kNeg)
                if not seen[key] then
                    seen[key] = true
                    local pos, nLocal, visPl = makePlaneAtK(grid, center, extent, pid, kNeg, nil, nil, 1)
                    if pos then
                        plans[#plans + 1] = {
                            name = lbl .. '切边',
                            planes = { visPl },
                            pieces = { { { pos = pos, normal = vneg(nLocal) } } },
                            pieceStats = { makeStat(tot, maj) },
                            priority = maj,
                        }
                    end
                end
            end
            -- 留正侧（v·n > k）：取满足 totalN - prefTot[k] <= cap 的最小 k
            local kPos = nil
            for k = h.kMin, h.kMax - 1 do
                if (totalN - h.prefTot[k]) <= pieceCapVoxels then
                    kPos = k
                    break
                end
            end
            if kPos and (totalN - h.prefTot[kPos]) >= minPieceVoxels then
                local tot, maj = totalN - h.prefTot[kPos], totalM - h.prefMaj[kPos]
                local key = ('1P:%d:%d'):format(pid, kPos)
                if not seen[key] then
                    seen[key] = true
                    local pos, nLocal, visPl = makePlaneAtK(grid, center, extent, pid, kPos, nil, nil, 1)
                    if pos then
                        plans[#plans + 1] = {
                            name = lbl .. '切边',
                            planes = { visPl },
                            pieces = { { { pos = pos, normal = nLocal } } },
                            pieceStats = { makeStat(tot, maj) },
                            priority = maj,
                        }
                    end
                end
            end
        end

        -- 方案 B：原石较长/超大时，沿 3 个直切主轴用平行两刀切掉两头废料，留中间 ≤ cap 的最饱满单块
        if totalN > pieceCapVoxels * 1.35 then
            for pid = 1, 3 do
                local h = getHist(pid)
                local bestK1, bestK2, bestTot, bestMaj = nil, nil, 0, -1
                local k2 = h.kMin
                for k1 = h.kMin, h.kMax - 2 do
                    local leftT = h.prefTot[k1]
                    if leftT >= totalN * 0.08 then
                        if k2 <= k1 then k2 = k1 + 1 end
                        while k2 < h.kMax - 1 and (h.prefTot[k2 + 1] - leftT) <= pieceCapVoxels do
                            k2 = k2 + 1
                        end
                        local midT = h.prefTot[k2] - leftT
                        local rightT = totalN - h.prefTot[k2]
                        if midT <= pieceCapVoxels and midT >= minPieceVoxels and rightT >= totalN * 0.08 then
                            local midM = h.prefMaj[k2] - h.prefMaj[k1]
                            if midM > bestMaj or (midM == bestMaj and midT > bestTot) then
                                bestK1, bestK2, bestTot, bestMaj = k1, k2, midT, midM
                            end
                        end
                    end
                end
                if bestK1 and bestK2 then
                    local key = ('1M:%d:%d:%d'):format(pid, bestK1, bestK2)
                    if not seen[key] then
                        seen[key] = true
                        local p1, n1, vp1 = makePlaneAtK(grid, center, extent, pid, bestK1, nil, nil, 1)
                        local p2, n2, vp2 = makePlaneAtK(grid, center, extent, pid, bestK2, nil, nil, 2)
                        if p1 and p2 then
                            plans[#plans + 1] = {
                                name = sawPlanes[pid].label .. '双切留中',
                                planes = { vp1, vp2 },
                                pieces = { { { pos = p1, normal = n1 }, { pos = p2, normal = vneg(n2) } } },
                                pieceStats = { makeStat(bestTot, bestMaj) },
                                priority = bestMaj + 1,
                            }
                        end
                    end
                end
            end
        end

        table.sort(plans, function(a, b) return (a.priority or 0) > (b.priority or 0) end)
        if #plans > MAX_SINGLE_COMPLIANT then
            for i = #plans, MAX_SINGLE_COMPLIANT + 1, -1 do plans[i] = nil end
        end
        return plans, (#plans > 0 and nil or 'no_compliant_1')
    end

    if splitCount == 2 then
        for pid = 1, 9 do
            local h = getHist(pid)
            local validKs = {}
            for k = h.kMin, h.kMax - 1 do
                local tNeg = h.prefTot[k]
                local tPos = totalN - tNeg
                if tNeg <= pieceCapVoxels and tPos <= pieceCapVoxels and tNeg >= minPieceVoxels and tPos >= minPieceVoxels then
                    validKs[#validKs + 1] = k
                end
            end
            if #validKs > 0 then
                -- 取左偏上限、居中、右偏上限最多 3 个代表合规层，兼顾「两大块均衡」与「一大一小保主块」
                local picks = { validKs[1], validKs[math.floor((#validKs + 1) / 2)], validKs[#validKs] }
                for _, k in ipairs(picks) do
                    local key = ('2:%d:%d'):format(pid, k)
                    if not seen[key] then
                        seen[key] = true
                        local tNeg, mNeg = h.prefTot[k], h.prefMaj[k]
                        local tPos, mPos = totalN - tNeg, totalM - mNeg
                        local pos, nLocal, visPl = makePlaneAtK(grid, center, extent, pid, k, nil, nil, 1)
                        if pos then
                            plans[#plans + 1] = {
                                name = sawPlanes[pid].label .. '二分',
                                planes = { visPl },
                                pieces = {
                                    { { pos = pos, normal = nLocal } },
                                    { { pos = pos, normal = vneg(nLocal) } },
                                },
                                pieceStats = { makeStat(tPos, mPos), makeStat(tNeg, mNeg) },
                                priority = math.min(tPos, tNeg) + (pid <= 3 and 50 or 0),
                            }
                        end
                    end
                end
            end
        end
        table.sort(plans, function(a, b) return (a.priority or 0) > (b.priority or 0) end)
        if #plans > MAX_TWO_COMPLIANT then
            for i = #plans, MAX_TWO_COMPLIANT + 1, -1 do plans[i] = nil end
        end
        return plans, (#plans > 0 and nil or 'no_compliant_2')
    end

    if splitCount == 3 then
        -- 1. 平行两刀（沿 3 个直切主轴，保证左/中/右三块全都 ≤ pieceCapVoxels）
        for pid = 1, 3 do
            local h = getHist(pid)
            local candK1s = {}
            for k1 = h.kMin, h.kMax - 2 do
                local t1 = h.prefTot[k1]
                local rem = totalN - t1
                if t1 >= minPieceVoxels and t1 <= pieceCapVoxels and rem <= 2 * pieceCapVoxels and rem >= 2 * minPieceVoxels then
                    candK1s[#candK1s + 1] = k1
                end
            end
            if #candK1s > 0 then
                local picks1 = { candK1s[math.floor((#candK1s + 1) / 2)], candK1s[#candK1s] }
                for _, k1 in ipairs(picks1) do
                    local t1, m1 = h.prefTot[k1], h.prefMaj[k1]
                    local bestK2, bestBal = nil, -1
                    for k2 = k1 + 1, h.kMax - 1 do
                        local t2 = h.prefTot[k2] - t1
                        local t3 = totalN - h.prefTot[k2]
                        if t2 >= minPieceVoxels and t2 <= pieceCapVoxels and t3 >= minPieceVoxels and t3 <= pieceCapVoxels then
                            local bal = math.min(t1, t2, t3)
                            if bal > bestBal then bestK2, bestBal = k2, bal end
                        end
                    end
                    if bestK2 then
                        local key = ('3P:%d:%d:%d'):format(pid, k1, bestK2)
                        if not seen[key] then
                            seen[key] = true
                            local t2, m2 = h.prefTot[bestK2] - t1, h.prefMaj[bestK2] - m1
                            local t3, m3 = totalN - h.prefTot[bestK2], totalM - h.prefMaj[bestK2]
                            local p1, n1, vp1 = makePlaneAtK(grid, center, extent, pid, k1, nil, nil, 1)
                            local p2, n2, vp2 = makePlaneAtK(grid, center, extent, pid, bestK2, nil, nil, 2)
                            if p1 and p2 then
                                plans[#plans + 1] = {
                                    name = sawPlanes[pid].label .. '平行三切',
                                    planes = { vp1, vp2 },
                                    pieces = {
                                        { { pos = p1, normal = vneg(n1) } },
                                        { { pos = p1, normal = n1 }, { pos = p2, normal = vneg(n2) } },
                                        { { pos = p2, normal = n2 } },
                                    },
                                    pieceStats = { makeStat(t1, m1), makeStat(t2, m2), makeStat(t3, m3) },
                                    priority = bestBal + 40,
                                }
                            end
                        end
                    end
                end
            end
        end

        -- 2. T 型两刀（刀1 切出单块 ≤ cap，刀2 在另一半里沿垂直轴切成两块均 ≤ cap）
        local axisPairs = { { 1, 2, 3 }, { 2, 1, 3 }, { 1, 3, 2 } }
        for _, pair in ipairs(axisPairs) do
            local p1Id, p2Id, p3Id = pair[1], pair[2], pair[3]
            local h1 = getHist(p1Id)
            local n1v = sawPlanes[p1Id].normal
            local n2v = sawPlanes[p2Id].normal
            for _, splitSide in ipairs({ 1, -1 }) do
                local bestK1 = nil
                local bestDiff = math.huge
                local targetSolo = math.min(pieceCapVoxels * 0.92, totalN / 3.0)
                for k1 = h1.kMin, h1.kMax - 1 do
                    local soloT = (splitSide > 0) and h1.prefTot[k1] or (totalN - h1.prefTot[k1])
                    local remT = totalN - soloT
                    if soloT >= minPieceVoxels and soloT <= pieceCapVoxels and remT <= 2 * pieceCapVoxels and remT >= 2 * minPieceVoxels then
                        local diff = math.abs(soloT - targetSolo)
                        if diff < bestDiff then bestDiff, bestK1 = diff, k1 end
                    end
                end
                if bestK1 then
                    -- 对另一半里的真实体素沿 p2Id 建直方图求合规 k2
                    local subTot, subMaj = {}, {}
                    local skMin, skMax = math.huge, -math.huge
                    local remTotal, remMajor = 0, 0
                    for i = 1, totalN do
                        local d1 = xs[i] * n1v.X + ys[i] * n1v.Y + zs[i] * n1v.Z
                        local inSplit = (splitSide > 0) and (d1 > bestK1) or (d1 <= bestK1)
                        if inSplit then
                            local d2 = xs[i] * n2v.X + ys[i] * n2v.Y + zs[i] * n2v.Z
                            if d2 < skMin then skMin = d2 end
                            if d2 > skMax then skMax = d2 end
                            subTot[d2] = (subTot[d2] or 0) + 1
                            remTotal = remTotal + 1
                            if majs[i] == 1 then
                                subMaj[d2] = (subMaj[d2] or 0) + 1
                                remMajor = remMajor + 1
                            end
                        end
                    end
                    local runT, runM = 0, 0
                    local bestK2, bestBal = nil, -1
                    local bestT2Neg, bestM2Neg = 0, 0
                    for k2 = skMin, skMax - 1 do
                        runT = runT + (subTot[k2] or 0)
                        runM = runM + (subMaj[k2] or 0)
                        local t2Pos = remTotal - runT
                        if runT >= minPieceVoxels and runT <= pieceCapVoxels and t2Pos >= minPieceVoxels and t2Pos <= pieceCapVoxels then
                            local bal = math.min(runT, t2Pos)
                            if bal > bestBal then
                                bestBal, bestK2, bestT2Neg, bestM2Neg = bal, k2, runT, runM
                            end
                        end
                    end
                    if bestK2 then
                        local key = ('3T:%d:%d:%d:%d:%d'):format(p1Id, bestK1, p2Id, bestK2, splitSide)
                        if not seen[key] then
                            seen[key] = true
                            local soloT = (splitSide > 0) and h1.prefTot[bestK1] or (totalN - h1.prefTot[bestK1])
                            local soloM = (splitSide > 0) and h1.prefMaj[bestK1] or (totalM - h1.prefMaj[bestK1])
                            local t2Pos, m2Pos = remTotal - bestT2Neg, remMajor - bestM2Neg
                            local u3 = sawBasis[p3Id] and sawBasis[p3Id].u or vec(0, 0, 1)
                            local e1 = sawBasis[p1Id] and sawBasis[p1Id].e or 10
                            local p1, n1, vp1 = makePlaneAtK(grid, center, extent, p1Id, bestK1, nil, nil, 1)
                            local p2Base, n2 = makePlaneAtK(grid, center, extent, p2Id, bestK2, nil, nil, 2)
                            if p1 and p2Base then
                                local p2 = vadd(p1, n2, vdot(vadd(p2Base, p1, -1), n2))
                                local nSplit = (splitSide > 0) and n1 or vneg(n1)
                                local nSolo = vneg(nSplit)
                                local dc1 = vdot(vadd(center, p1, -1), n1)
                                local padSpan = e1 * 1.12
                                local uMin2, uMax2
                                if splitSide > 0 then
                                    uMin2, uMax2 = 0, math.max(0.5, dc1 + padSpan)
                                else
                                    uMin2, uMax2 = math.min(-0.5, dc1 - padSpan), 0
                                end
                                local vp2 = makeVisualPlane(p2, n2, n1, u3, center, extent, uMin2, uMax2, 2, p2Id, sawPlanes[p2Id].label, bestK2, n2v)
                                plans[#plans + 1] = {
                                    name = 'T型三切',
                                    planes = { vp1, vp2 },
                                    pieces = {
                                        { { pos = p1, normal = nSolo } },
                                        { { pos = p1, normal = nSplit }, { pos = p2, normal = n2 } },
                                        { { pos = p1, normal = nSplit }, { pos = p2, normal = vneg(n2) } },
                                    },
                                    pieceStats = { makeStat(soloT, soloM), makeStat(t2Pos, m2Pos), makeStat(bestT2Neg, bestM2Neg) },
                                    priority = math.min(soloT, bestBal),
                                }
                            end
                        end
                    end
                end
            end
        end

        table.sort(plans, function(a, b) return (a.priority or 0) > (b.priority or 0) end)
        if #plans > MAX_THREE_COMPLIANT then
            for i = #plans, MAX_THREE_COMPLIANT + 1, -1 do plans[i] = nil end
        end
        return plans, (#plans > 0 and nil or 'no_compliant_3')
    end

    return nil, 'bad_split_count'
end

-- 将 workStone 复位为完整原石网格并按 pieceCuts 依次执行封口切片：
-- 统一走原生 C++ ConvertFromVoxelWorld（严禁通过 GetSectionFromProceduralMesh + CreateMeshSection_LinearColor
-- 在 Lua 侧回写大数组：UE4SS 的 Lua::for_each_in_table 非 RAII，一旦 push_arrayproperty 抛错会永久泄漏
-- m_for_each_in_table_depth，导致下次调用读栈偏移 -2 并在 luaH_next 读取 0x0b 崩溃）。
-- 切片通过旋转 workStone 对齐世界 +Z 后调用 SliceGemstone(worldPos)，彻底绕开 UE4SS Out ObjectProperty 限制。
local function prepareSlicedPiece(workStone, ore, world, pieceCuts)
    pcall(function() workStone:K2_SetActorTransform(identity, false, {}, false) end)
    local okConv, convErr = convertStoneFromOre(workStone, ore, world)
    if not okConv then return false, 'convert:' .. tostring(convErr) end

    local useBpSlice = (workStone.SliceGemstone ~= nil)
    local sliceLib = getSliceLib()
    local capMat = nil
    if not useBpSlice then
        if not valid(sliceLib) or not sliceLib.SliceProceduralMeshGCMC then
            return false, 'no_slice_api'
        end
        capMat = getRefMaterial()
        if not valid(capMat) and type(CreateInvalidObject) == 'function' then
            capMat = CreateInvalidObject()
        end
    end

    for i = 1, #pieceCuts do
        local cut = pieceCuts[i]
        if useBpSlice then
            local q = quatAlignToUp(cut.normal)
            local rotTf = { Rotation = q, Translation = vec(0, 0, 0), Scale3D = vec(1, 1, 1) }
            local okTf, tfErr = pcall(function()
                workStone:K2_SetActorTransform(rotTf, false, {}, false)
            end)
            if not okTf then
                pcall(function() workStone:K2_SetActorTransform(identity, false, {}, false) end)
                return false, 'setTf:' .. tostring(tfErr)
            end
            local worldPos = quatRotate(q, cut.pos)
            local okSlice, sErr = pcall(function()
                workStone:SliceGemstone(worldPos)
            end)
            if not okSlice then
                pcall(function() workStone:K2_SetActorTransform(identity, false, {}, false) end)
                return false, 'sliceGem:' .. tostring(sErr)
            end
        else
            local outOther = {}
            local okSlice, sErr = pcall(function()
                sliceLib:SliceProceduralMeshGCMC(
                    workStone.ProceduralMesh, cut.pos, cut.normal, false, outOther, 2, capMat
                )
            end)
            if not okSlice then return false, 'sliceLib:' .. tostring(sErr) end
        end
    end

    pcall(function() workStone:K2_SetActorTransform(identity, false, {}, false) end)
    silenceStone(workStone)
    local okSec, secs = pcall(function()
        local pm = workStone.GetProceduralMeshComponent and workStone:GetProceduralMeshComponent() or workStone.ProceduralMesh
        return valid(pm) and tonumber(pm:GetNumSections()) or 0
    end)
    if not okSec or (secs or 0) <= 0 then
        return false, 'empty_sections:' .. tostring(secs)
    end
    return true, nil
end

-- 在 CurrentVoxelWorld（优先，保证切割居中时 0 位移）或 ore（测试兜底）上创建单个无碰撞线框组件
local function visualHost(ore, world)
    if valid(world) and world.AddComponentByClass then return world end
    if valid(ore) and ore.AddComponentByClass then return ore end
    return nil
end

local function spawnOreProcMesh(ore, world)
    local host = visualHost(ore, world)
    local procCls = getProcMeshClass()
    if not valid(host) or not valid(procCls) then return nil end
    local ok, mesh = pcall(function()
        return host:AddComponentByClass(procCls, false, identity, false)
    end)
    if not ok or not valid(mesh) then return nil end
    pcall(function() mesh:SetCollisionEnabled(0) end)
    pcall(function() mesh:SetGenerateOverlapEvents(false) end)
    pcall(function() mesh:SetCastShadow(false) end)
    return mesh
end

local function ensureGhostMeshCount(ore, world, count)
    while #state.ghostMeshes > count do
        local idx = #state.ghostMeshes
        destroyComp(state.ghostMeshes[idx])
        state.ghostMeshes[idx] = nil
        state.ghostMats[idx] = nil
        state.ghostGeo[idx] = nil
    end
    for i = 1, count do
        if not valid(state.ghostMeshes[i]) then
            local m = spawnOreProcMesh(ore, world)
            if not valid(m) then return false end
            state.ghostMeshes[i] = m
            state.ghostMats[i] = nil
        end
    end
    return true
end

local function localToVoxel(grid, p)
    local d = vadd(p, grid.origin, -1)
    return vec(
        vdot(d, grid.stepX) * grid.invLen2X,
        vdot(d, grid.stepY) * grid.invLen2Y,
        vdot(d, grid.stepZ) * grid.invLen2Z
    )
end

local function normalVoxelToLocal(grid, n)
    if not grid then return vnorm(n) end
    return vnorm(vec(
        n.X * grid.stepX.X * grid.invLen2X + n.Y * grid.stepY.X * grid.invLen2Y + n.Z * grid.stepZ.X * grid.invLen2Z,
        n.X * grid.stepX.Y * grid.invLen2X + n.Y * grid.stepY.Y * grid.invLen2Y + n.Z * grid.stepZ.Y * grid.invLen2Z,
        n.X * grid.stepX.Z * grid.invLen2X + n.Y * grid.stepY.Z * grid.invLen2Y + n.Z * grid.stepZ.Z * grid.invLen2Z
    ))
end

local function ensureSawGrid(ore, world, stone)
    if state.sawGrid then return state.sawGrid end
    if not valid(ore) or not valid(world) then return nil end
    local _, extent = readLocalBounds(stone, ore, world)
    local basis = readSawBasis(ore, world, extent)
    state.sawGrid = basis and basis.grid or nil
    return state.sawGrid
end

local function transformPointByPiece(pt, piece, tf, mathLib)
    if valid(mathLib) and mathLib.TransformLocation and tf then
        local ok, res = pcall(function() return mathLib:TransformLocation(tf, pt) end)
        if ok and res and res.X ~= nil then
            return vec(tonumber(res.X) or 0, tonumber(res.Y) or 0, tonumber(res.Z) or 0)
        end
    end
    local s = piece.displayScale or 1.0
    local p = vec(pt.X * s, pt.Y * s, pt.Z * s)
    local rot = piece.rot
    if rot then
        if not piece.isRotator and rot.W ~= nil then
            p = quatRotate(rot, p)
        elseif piece.isRotator then
            local pitch = math.rad(tonumber(rot.Pitch) or 0)
            local yaw   = math.rad(tonumber(rot.Yaw) or 0)
            local roll  = math.rad(tonumber(rot.Roll) or 0)
            if math.abs(pitch) > 1e-6 or math.abs(yaw) > 1e-6 or math.abs(roll) > 1e-6 then
                -- 与 UE FRotator::RotateVector 一致：先 Roll(X)，再 Pitch(Y)，再 Yaw(Z)
                local sr, cr = math.sin(roll), math.cos(roll)
                local sp, cp = math.sin(pitch), math.cos(pitch)
                local sy, cy = math.sin(yaw), math.cos(yaw)
                local y1 = p.Y * cr - p.Z * sr
                local z1 = p.Y * sr + p.Z * cr
                local x2 = p.X * cp - z1 * sp
                local z2 = p.X * sp + z1 * cp
                local x3 = x2 * cy - y1 * sy
                local y3 = x2 * sy + y1 * cy
                p = vec(x3, y3, z2)
            end
        end
    end
    return vadd(piece.loc or vec(0, 0, 0), p, 1)
end

local function extractPieceGeo(outEdges, piece, tf, mathLib, sawGrid)
    if not outEdges then return nil end
    local localEdges, voxelVerts, seen = {}, {}, {}
    local function readV(v)
        v = unwrap(v)
        if not v or v.X == nil then return nil end
        local x, y, z = tonumber(v.X), tonumber(v.Y), tonumber(v.Z)
        if not x or not y or not z or x ~= x or y ~= y or z ~= z then return nil end
        return vec(x, y, z)
    end
    local function addVert(lp)
        local key = ('%d,%d,%d'):format(math.floor(lp.X * 100 + 0.5), math.floor(lp.Y * 100 + 0.5), math.floor(lp.Z * 100 + 0.5))
        if not seen[key] then
            seen[key] = true
            voxelVerts[#voxelVerts + 1] = sawGrid and localToVoxel(sawGrid, lp) or lp
        end
    end
    pcall(function()
        local n = #outEdges
        for i = 1, n do
            local e = unwrap(outEdges[i])
            if e then
                local sp = readV(e.StartPoint)
                local ep = readV(e.EndPoint)
                if sp and ep then
                    local la = transformPointByPiece(sp, piece, tf, mathLib)
                    local lb = transformPointByPiece(ep, piece, tf, mathLib)
                    localEdges[#localEdges + 1] = { a = la, b = lb }
                    addVert(la)
                    addVert(lb)
                end
            end
        end
    end)
    if #localEdges == 0 or #voxelVerts == 0 then return nil end
    return { localEdges = localEdges, voxelVerts = voxelVerts }
end

local function sortCoplanarLoop(pts, nLocal)
    if #pts < 3 then return pts end
    local cx, cy, cz = 0, 0, 0
    for i = 1, #pts do
        cx, cy, cz = cx + pts[i].X, cy + pts[i].Y, cz + pts[i].Z
    end
    local inv = 1.0 / #pts
    local center = vec(cx * inv, cy * inv, cz * inv)
    local ref = (math.abs(nLocal.Z) < 0.9) and vec(0, 0, 1) or vec(1, 0, 0)
    local u = vnorm(vcross(ref, nLocal))
    local v = vnorm(vcross(nLocal, u))
    local tagged = {}
    for i = 1, #pts do
        local d = vadd(pts[i], center, -1)
        tagged[i] = { pt = pts[i], ang = math.atan(vdot(d, v), vdot(d, u)) }
    end
    table.sort(tagged, function(a, b) return a.ang < b.ang end)
    local out = {}
    for i = 1, #tagged do out[i] = tagged[i].pt end
    return out
end

-- 精确判定线锯当前切割平面 v·n = snapK + 0.5 是否切到宝石虚影，并求取被切中宝石的 3D 截面交线环
function M.evaluateSawCut(ghostGeos, sawGrid, sawState)
    if type(ghostGeos) ~= 'table' or #ghostGeos == 0 then return nil end
    if type(sawState) ~= 'table' or not sawState.active or not sawState.hasSnap or sawState.tracing == false then
        return nil
    end
    local n = sawState.snapNormal
    local snapK = sawState.snapK
    if not n or snapK == nil then return nil end
    local nLen = math.sqrt(n.X * n.X + n.Y * n.Y + n.Z * n.Z)
    if nLen < 1e-6 then return nil end

    local planeD = snapK + 0.5
    local eps = WIRE_CFG.hitEps * nLen
    local nLocal = normalVoxelToLocal(sawGrid, n)
    local pieceStates, hitPieces, loops = {}, {}, {}
    local overall = 'safe'
    local maxDepth = 0
    local minGap = math.huge
    local anyChecked = false

    for i = 1, #ghostGeos do
        local geo = ghostGeos[i]
        if geo and geo.voxelVerts and #geo.voxelVerts > 0 then
            anyChecked = true
            local minD, maxD = math.huge, -math.huge
            for j = 1, #geo.voxelVerts do
                local vv = geo.voxelVerts[j]
                local d = vv.X * n.X + vv.Y * n.Y + vv.Z * n.Z
                if d < minD then minD = d end
                if d > maxD then maxD = d end
            end
            if planeD > minD + eps and planeD < maxD - eps then
                pieceStates[i] = 'hit'
                overall = 'hit'
                hitPieces[#hitPieces + 1] = i
                local depth = math.min(planeD - minD, maxD - planeD) / nLen
                if depth > maxDepth then maxDepth = depth end
                minGap = 0
                -- 沿切面与每条逻辑棱边求精确交点，按极角排序得到闭合截面多边形环
                local pts, seenPt = {}, {}
                local function pushPt(p)
                    local key = ('%d,%d,%d'):format(math.floor(p.X * 50 + 0.5), math.floor(p.Y * 50 + 0.5), math.floor(p.Z * 50 + 0.5))
                    if not seenPt[key] then
                        seenPt[key] = true
                        pts[#pts + 1] = p
                    end
                end
                local edges = geo.localEdges or {}
                for eIdx = 1, #edges do
                    local e = edges[eIdx]
                    local va = sawGrid and localToVoxel(sawGrid, e.a) or e.a
                    local vb = sawGrid and localToVoxel(sawGrid, e.b) or e.b
                    local da = (va.X * n.X + va.Y * n.Y + va.Z * n.Z) - planeD
                    local db = (vb.X * n.X + vb.Y * n.Y + vb.Z * n.Z) - planeD
                    if math.abs(da) <= 1e-4 then
                        pushPt(e.a)
                    elseif math.abs(db) <= 1e-4 then
                        pushPt(e.b)
                    elseif (da < 0 and db > 0) or (da > 0 and db < 0) then
                        local t = da / (da - db)
                        pushPt(vec(
                            e.a.X + (e.b.X - e.a.X) * t,
                            e.a.Y + (e.b.Y - e.a.Y) * t,
                            e.a.Z + (e.b.Z - e.a.Z) * t
                        ))
                    end
                end
                if #pts >= 3 then
                    loops[#loops + 1] = sortCoplanarLoop(pts, nLocal)
                end
            else
                local gap
                if planeD <= minD + eps then
                    gap = math.max(0, (minD - planeD) / nLen)
                else
                    gap = math.max(0, (planeD - maxD) / nLen)
                end
                if gap < minGap then minGap = gap end
                if gap < WIRE_CFG.grazingGap then
                    pieceStates[i] = 'grazing'
                    if overall == 'safe' then overall = 'grazing' end
                else
                    pieceStates[i] = 'safe'
                end
            end
        end
    end
    if not anyChecked then return nil end
    if minGap == math.huge then minGap = 0 end
    return {
        overall = overall,
        pieceStates = pieceStates,
        hitPieces = hitPieces,
        maxDepth = maxDepth,
        minGap = minGap,
        loops = loops,
        planeNormalLocal = nLocal,
    }
end

local function renderSawSliceLoops(ore, world, loops, nLocal)
    if not state.visible or not loops or #loops == 0 or (not valid(ore) and not valid(world)) then
        if valid(state.sawSliceMesh) then
            pcall(function() state.sawSliceMesh:SetVisibility(false, true) end)
        end
        return
    end
    local pm = state.sawSliceMesh
    if not valid(pm) then
        pm = spawnOreProcMesh(ore, world)
        if not valid(pm) then return end
        state.sawSliceMesh = pm
        state.sawSliceMat = nil
    end

    local verts, tris = {}, {}
    local r = WIRE_CFG.sliceTubeRadius
    local upBase = nLocal and vnorm(nLocal) or vec(0, 0, 1)

    local function addRibbon(p1, p2, offset)
        local base = #verts
        verts[base + 1] = vadd(p1, offset, -r)
        verts[base + 2] = vadd(p1, offset,  r)
        verts[base + 3] = vadd(p2, offset,  r)
        verts[base + 4] = vadd(p2, offset, -r)
        -- 双面三角形，从任意角度看都锐利清晰
        local t = #tris
        tris[t + 1], tris[t + 2], tris[t + 3] = base, base + 1, base + 2
        tris[t + 4], tris[t + 5], tris[t + 6] = base, base + 2, base + 3
        tris[t + 7], tris[t + 8], tris[t + 9] = base, base + 2, base + 1
        tris[t + 10], tris[t + 11], tris[t + 12] = base, base + 3, base + 2
    end

    for li = 1, #loops do
        local loop = loops[li]
        local nPts = #loop
        for i = 1, nPts do
            local p1 = loop[i]
            local p2 = loop[(i % nPts) + 1]
            local seg = vadd(p2, p1, -1)
            if vdot(seg, seg) > 1e-6 then
                local dir = vnorm(seg)
                local side = vnorm(vcross(dir, upBase))
                addRibbon(p1, p2, side)
                addRibbon(p1, p2, upBase)
            end
        end
    end

    if #verts == 0 then
        pcall(function() pm:SetVisibility(false, true) end)
        return
    end

    local ok = pcall(function()
        pm:CreateMeshSection_LinearColor(0, verts, tris, {}, {}, {}, {}, {}, {}, {}, false, false)
        if not valid(state.sawSliceMat) and pm.CreateDynamicMaterialInstance then
            local info = getGhostMaterialInfo()
            if info and info.discovered and valid(info.mat) then
                local dmi = pm:CreateDynamicMaterialInstance(0, info.mat, FName('None'))
                if valid(dmi) then
                    tintGhostDmi(dmi, info, WIRE_CFG.colorSlice)
                    state.sawSliceMat = dmi
                end
            else
                local pMat, pParam = getPlaneMaterial()
                if valid(pMat) then
                    local dmi = pm:CreateDynamicMaterialInstance(0, pMat, FName('None'))
                    if valid(dmi) and dmi.SetVectorParameterValue then
                        dmi:SetVectorParameterValue(FName(pParam or 'BaseColorFactor'), WIRE_CFG.colorSlice)
                        state.sawSliceMat = dmi
                    end
                end
            end
        end
        pm:SetCollisionEnabled(0)
        pm:SetVisibility(true, true)
    end)
    if not ok then
        pcall(function() pm:SetVisibility(false, true) end)
    end
end

local function applyGhostColors(pieceStates)
    for i = 1, #state.ghostMeshes do
        local gm = state.ghostMeshes[i]
        if valid(gm) then
            local st = pieceStates and pieceStates[i] or 'safe'
            local col = (st == 'hit') and WIRE_CFG.colorHit
                or (st == 'grazing') and WIRE_CFG.colorGrazing
                or WIRE_CFG.colorNormal
            applyGhostMaterial(gm, i, col)
        end
    end
end

local function sawFeedbackSig(fb)
    if not fb then return 'none' end
    local hits = (fb.hitPieces and #fb.hitPieces > 0) and table.concat(fb.hitPieces, ',') or ''
    return ('%s|%s|%.1f|%.1f'):format(fb.overall or '', hits, fb.maxDepth or 0, fb.minGap or 0)
end

function M.isVisible()
    return state.visible == true and #state.candidates > 0 and valid(state.stone)
end

function M.updateSawFeedback(sawState)
    local active = state.visible == true and #state.ghostMeshes > 0 and valid(state.ore)
    local hasPlane = active and type(sawState) == 'table' and sawState.active == true
        and sawState.hasSnap == true and sawState.tracing ~= false
        and sawState.snapNormal ~= nil and sawState.snapK ~= nil
    local key
    if hasPlane then
        local n = sawState.snapNormal
        key = ('1|%d|%d,%d,%d|%d'):format(state.index, n.X, n.Y, n.Z, sawState.snapK)
    else
        key = '0|' .. tostring(state.visible) .. '|' .. tostring(state.index)
    end
    if state.sawFeedbackKey == key then return false end
    state.sawFeedbackKey = key

    local prevSig = sawFeedbackSig(state.sawFeedback)
    if not hasPlane then
        state.sawFeedback = nil
        if active then
            applyGhostColors(nil)
        end
        renderSawSliceLoops(state.ore, state.world, nil, nil)
        return prevSig ~= 'none'
    end

    local fb = M.evaluateSawCut(state.ghostGeo, state.sawGrid, sawState)
    state.sawFeedback = fb
    applyGhostColors(fb and fb.pieceStates or nil)
    renderSawSliceLoops(state.ore, state.world, fb and fb.loops or nil, fb and fb.planeNormalLocal or nil)
    return sawFeedbackSig(fb) ~= prevSig
end

local function renderSplitPlanes(ore, world, planes)
    if not planes or #planes == 0 then
        destroyComp(state.planeMesh)
        state.planeMesh = nil
        state.planeRef = nil
        return true
    end
    if valid(state.planeMesh) and state.planeRef == planes then
        pcall(function() state.planeMesh:SetVisibility(state.visible, true) end)
        return true
    end
    destroyComp(state.planeMesh)
    state.planeMesh = nil
    state.planeRef = nil
    local mat, colorParam = getPlaneMaterial()
    if not valid(mat) then return false end
    local pm = spawnOreProcMesh(ore, world)
    if not valid(pm) then return false end
    local ok, err = pcall(function()
        for idx = 1, #planes do
            local pl = planes[idx]
            local p0 = vadd(vadd(pl.pos, pl.uAxis, pl.uMin), pl.vAxis, pl.vMin)
            local p1 = vadd(vadd(pl.pos, pl.uAxis, pl.uMax), pl.vAxis, pl.vMin)
            local p2 = vadd(vadd(pl.pos, pl.uAxis, pl.uMax), pl.vAxis, pl.vMax)
            local p3 = vadd(vadd(pl.pos, pl.uAxis, pl.uMin), pl.vAxis, pl.vMax)
            local tris = { 0, 1, 2, 0, 2, 3, 0, 2, 1, 0, 3, 2 }
            pm:CreateMeshSection_LinearColor(idx - 1, { p0, p1, p2, p3 }, tris, {}, {}, {}, {}, {}, {}, {}, false, false)
            local dmi = pm:CreateDynamicMaterialInstance(idx - 1, mat, FName('None'))
            if valid(dmi) and dmi.SetVectorParameterValue then
                dmi:SetVectorParameterValue(FName(colorParam or 'BaseColorFactor'), pl.color)
            end
        end
        pm:SetCollisionEnabled(0)
        pm:SetVisibility(state.visible, true)
    end)
    if not ok then
        logFn('渲染分割面参考片失败：' .. tostring(err))
        destroyComp(pm)
        return false
    end
    state.planeMesh = pm
    state.planeRef = planes
    return true
end

local function applyCandidate(plan)
    local stone = state.stone
    local ore = state.ore
    if not valid(stone) or not valid(ore) or not plan then return false end
    local sliceLib = getSliceLib()
    local mathLib = getMath()
    local smRef = stone.SM_Reference
    if not valid(sliceLib) or not valid(smRef) then return false end

    local pieces = plan.pieces or { plan }
    if not ensureGhostMeshCount(ore, state.world, #pieces) then return false end
    local sawGrid = ensureSawGrid(ore, state.world, stone)
    state.ghostGeo = {}
    state.sawFeedback = nil
    state.sawFeedbackKey = nil

    local ok, err = pcall(function()
        for i = 1, #pieces do
            local piece = pieces[i]
            local gm = state.ghostMeshes[i]
            assert(valid(piece.mesh) and valid(gm), '切法网格无效')
            local s = piece.displayScale or 1.0
            -- 按 displayScale 归一化线宽并量化到 0.005，使任意大小宝石始终保持恒定纤细线条且命中引擎线框缓存
            local rawW = WIRE_CFG.worldEdgeWidth / math.max(0.2, s)
            local edgeWidth = math.floor(clamp(rawW, WIRE_CFG.minLocalWidth, WIRE_CFG.maxLocalWidth) * 200 + 0.5) / 200
            smRef:SetStaticMesh(piece.mesh)
            local outFaces, outEdges = {}, {}
            sliceLib:GenerateLogicalWireframeInProceduralMesh(
                smRef, gm, outFaces, outEdges,
                piece.angleTol or 5.0, piece.distTol or 0.5, edgeWidth, false
            )
            applyGhostMaterial(gm, i, WIRE_CFG.colorNormal)
            gm:SetCollisionEnabled(0)
            local tf
            if piece.isRotator and valid(mathLib) and mathLib.MakeTransform then
                tf = mathLib:MakeTransform(piece.loc, piece.rot, vec(s, s, s))
            else
                tf = { Translation = piece.loc, Rotation = piece.rot, Scale3D = vec(s, s, s) }
            end
            gm:K2_SetRelativeTransform(tf, false, {}, false)
            gm:SetVisibility(state.visible, true)
            state.ghostGeo[i] = extractPieceGeo(outEdges, piece, tf, mathLib, sawGrid)
        end
    end)
    if not ok then
        logFn('应用切法虚影失败：' .. tostring(err))
        return false
    end
    renderSawSliceLoops(ore, state.world, nil, nil)
    renderSplitPlanes(ore, state.world, plan.planes)
    return true
end

local function setGhostVisible(vis)
    state.visible = vis and true or false
    state.sawFeedbackKey = nil
    if not state.visible then
        state.sawFeedback = nil
    end
    for i = 1, #state.ghostMeshes do
        if valid(state.ghostMeshes[i]) then
            pcall(function() state.ghostMeshes[i]:SetVisibility(state.visible, true) end)
        end
    end
    if valid(state.sawSliceMesh) and not state.visible then
        pcall(function() state.sawSliceMesh:SetVisibility(false, true) end)
    end
    if valid(state.planeMesh) then
        pcall(function() state.planeMesh:SetVisibility(state.visible, true) end)
    end
end

-- 按当前 targetWeight 与 sortMode 瞬时重算并重排所有候选方案（0ms，不重新调用 FindOptimalFitting）
local function rebuildCandidates(resetIndex)
    if not state.metrics then return false end
    local results = {}
    if state.rawMulti then
        local rm = state.rawMulti
        local k = rm.splitCount
        local evalLists = {}
        local topLimit = (k == 1) and #rm.pieceLists[1] or ((k == 2) and 6 or 4)
        for p = 1, k do
            local list = {}
            for i = 1, #rm.pieceLists[p] do
                local ev = M.evaluateRawFit(state.metrics, rm.pieceLists[p][i], state.targetWeight)
                if ev then list[#list + 1] = ev end
            end
            if #list == 0 then
                state.candidates = {}
                return false
            end
            sortByMode(list, state.sortMode)
            if #list > topLimit then
                for j = #list, topLimit + 1, -1 do list[j] = nil end
            end
            evalLists[p] = list
        end

        if k == 1 then
            for i = 1, #evalLists[1] do
                local a = evalLists[1][i]
                a.splitCount = 1
                a.planName = rm.planName
                a.planes = rm.planes
                a.maxPieceWeight = a.estWeight
                a.pieces = nil
                results[#results + 1] = a
            end
        elseif k == 2 then
            for i = 1, #evalLists[1] do
                local a = evalLists[1][i]
                for j = 1, #evalLists[2] do
                    local b = evalLists[2][j]
                    results[#results + 1] = {
                        splitCount = 2,
                        planName = rm.planName,
                        planes = rm.planes,
                        pieces = { a, b },
                        power = a.power + b.power,
                        price = a.price + b.price,
                        estWeight = a.estWeight + b.estWeight,
                        maxPieceWeight = math.max(a.estWeight, b.estWeight),
                        capped = a.capped or b.capped,
                        compliant = rm.compliant == true,
                        sortKey = a.name .. '+' .. b.name,
                    }
                end
            end
        else
            for i = 1, #evalLists[1] do
                local a = evalLists[1][i]
                for j = 1, #evalLists[2] do
                    local b = evalLists[2][j]
                    for m = 1, #evalLists[3] do
                        local c = evalLists[3][m]
                        results[#results + 1] = {
                            splitCount = 3,
                            planName = rm.planName,
                            planes = rm.planes,
                            pieces = { a, b, c },
                            power = a.power + b.power + c.power,
                            price = a.price + b.price + c.price,
                            estWeight = a.estWeight + b.estWeight + c.estWeight,
                            maxPieceWeight = math.max(a.estWeight, b.estWeight, c.estWeight),
                            capped = a.capped or b.capped or c.capped,
                            compliant = rm.compliant == true,
                            sortKey = a.name .. '+' .. b.name .. '+' .. c.name,
                        }
                    end
                end
            end
        end
        if k > 1 then
            sortByMode(results, state.sortMode)
            if #results > MAX_MULTI_PLANS then
                for j = #results, MAX_MULTI_PLANS + 1, -1 do results[j] = nil end
            end
        end
    elseif state.rawSingle then
        for i = 1, #state.rawSingle do
            local ev = M.evaluateRawFit(state.metrics, state.rawSingle[i], state.targetWeight)
            if ev then
                ev.splitCount = 1
                ev.maxPieceWeight = ev.estWeight
                results[#results + 1] = ev
            end
        end
        sortByMode(results, state.sortMode)
    else
        return false
    end

    state.candidates = results
    if #results == 0 then return false end
    if resetIndex or state.index < 1 or state.index > #results then
        state.index = 1
    end
    if valid(state.stone) then
        applyCandidate(results[state.index])
    end
    return true
end

local function buildRawFit(stone, method, fit, metrics, srcVolOverride, volValidOverride, okFit, needTransform, pieceStat)
    local fitScale = (okFit and fit) and (tonumber(fit.OptimalScale) or 0) or 0
    local refVol = tonumber(stone.FinalReferenceMeshVolume) or 0
    -- 合规单块（已按游戏合法线锯切面切至 ≤ 上限）直接使用该块自身的 SourceMarchingCubeMeshVolume 与净体素数，
    -- 与原版 BP_FacetingTable:GetEstimateWeight 逐字一致。
    local srcVol
    local volValid
    local effMetrics = metrics
    if pieceStat and pieceStat.compliant then
        srcVol = tonumber(stone.SourceMarchingCubeMeshVolume) or 0
        volValid = (stone.bMeshVolumeValid ~= false)
        effMetrics = {
            totalVoxels = pieceStat.total,
            netVoxels = pieceStat.net or pieceStat.major or pieceStat.total,
        }
    else
        srcVol = srcVolOverride or (tonumber(stone.SourceMarchingCubeMeshVolume) or 0)
        volValid = (volValidOverride ~= nil) and volValidOverride or (stone.bMeshVolumeValid ~= false)
    end
    local boundVol = tonumber(stone.FinalReferenceBoundVolume) or 0
    local diag = ('okFit=%s · scale=%.3f · volValid=%s · srcVol=%.2f · refVol=%.2f · boundVol=%.2f'):format(
        tostring(okFit), fitScale, tostring(volValid), srcVol, refVol, boundVol)
    if not okFit then return nil, diag end
    if needTransform then
        if not fit or fitScale <= 0 then return nil, diag end
    else
        if fitScale <= 0 and boundVol <= 1e-6 and refVol <= 1e-6 then return nil, diag end
    end
    local rawFitTotal, rawFitNet, rawRatio = computeRawVoxels(effMetrics, method, refVol, srcVol, boundVol, volValid)
    if not rawFitTotal then return nil, diag end
    local loc, rot, isRot
    if needTransform and fit then
        loc, rot, isRot = extractFitTransform(fit)
    else
        loc, rot, isRot = vec(0, 0, 0), { Pitch = 0, Yaw = 0, Roll = 0 }, true
    end
    return {
        name = method.name,
        mesh = method.mesh,
        angleTol = method.angleTol,
        distTol = method.distTol,
        addend = method.addend,
        loc = loc,
        rot = rot,
        isRotator = isRot,
        rawScale = (fitScale > 0) and fitScale or 1.0,
        rawFitTotal = rawFitTotal,
        rawFitNet = rawFitNet,
        rawRatio = rawRatio,
        compliant = pieceStat and pieceStat.compliant == true or false,
        pieceRawWeight = pieceStat and pieceStat.rawWeight or nil,
        piecePurity = pieceStat and pieceStat.purity or nil,
    }, diag
end

local function fitMethodOnStone(stone, method, metrics, srcVolOverride, volValidOverride, budget, needTransform, pieceStat)
    local execBudget = budget or FINE_FIT_BUDGET
    local okFit, fit = pcall(function()
        return stone:FindOptimalFitting(method.mesh, false, execBudget, false)
    end)
    return buildRawFit(stone, method, fit, metrics, srcVolOverride, volValidOverride, okFit, needTransform ~= false, pieceStat)
end

-- 后台异步拟合完成后取回结果：
-- - 粗筛/探针阶段（needTransform=false）：直接读取引擎异步回调写回的体积属性，零额外调用；
-- - 精算/单颗阶段（needTransform=true）：再调一次同步 FindOptimalFitting 命中引擎 C++ 缓存（<0.05ms）取回姿态。
local function collectCompletedAsyncFit(stone, pending, metrics, job)
    local bv = tonumber(stone.FinalReferenceBoundVolume) or 0
    if bv <= 1e-6 then
        local refVol = tonumber(stone.FinalReferenceMeshVolume) or 0
        if refVol <= 1e-6 then
            return nil, 'async_empty'
        end
    end
    if not pending.needTransform then
        return buildRawFit(stone, pending.method, nil, metrics, pending.srcVolOverride, pending.volValidOverride, true, false, pending.pieceStat)
    end
    -- 同步取回仅用于命中引擎 C++ 缓存（缓存键不含 MaxExecutionTime），用 0.05s 保护上限防止极端回退卡帧
    local tFetch = os.clock()
    local raw, diag = fitMethodOnStone(stone, pending.method, metrics, pending.srcVolOverride, pending.volValidOverride, SYNC_CACHE_FETCH_BUDGET, true, pending.pieceStat)
    if job and (os.clock() - tFetch) > 0.02 then
        job.cacheMisses = (job.cacheMisses or 0) + 1
    end
    return raw, diag
end

-- 派发原生后台线程池拟合（bAsync=true, bEnableDebug=false）：
-- 通过哨兵值 FinalReferenceBoundVolume = -1.0 区分「后台进行中」与「立即命中缓存/同步环境」。
local function dispatchFit(stone, method, metrics, srcVolOverride, volValidOverride, budget, needTransform, now, job, pieceStat)
    local execBudget = budget or FINE_FIT_BUDGET
    local wantTf = (needTransform ~= false)
    local sentinelOk = pcall(function() stone.FinalReferenceBoundVolume = -1.0 end)
    local bvPre = sentinelOk and tonumber(stone.FinalReferenceBoundVolume) or nil
    if bvPre ~= nil and bvPre < -0.5 then
        local okAsync, ret = pcall(function()
            return stone:FindOptimalFitting(method.mesh, true, execBudget, false)
        end)
        if not okAsync then
            return 'done', nil, 'async_err:' .. tostring(ret), false
        end
        local retScale = ret and (tonumber(ret.OptimalScale) or 0) or 0
        if retScale > 0 then
            -- 同步模拟环境或直接返回有效姿态：零额外调用直接取用
            if job then job.nSyncDirect = (job.nSyncDirect or 0) + 1 end
            local raw, diag = buildRawFit(stone, method, ret, metrics, srcVolOverride, volValidOverride, true, wantTf, pieceStat)
            return 'done', raw, diag, false
        end
        local bvAfter = tonumber(stone.FinalReferenceBoundVolume)
        local pending = {
            method = method,
            budget = execBudget,
            needTransform = wantTf,
            srcVolOverride = srcVolOverride,
            volValidOverride = volValidOverride,
            pieceStat = pieceStat,
            startedAt = now,
            timeoutAt = now + math.max(ASYNC_FIT_TIMEOUT, execBudget * 3),
        }
        if bvAfter ~= nil and bvAfter >= 0 then
            -- 引擎内置拟合缓存直接命中或立即失败：当帧完成
            if job then job.nCacheHit = (job.nCacheHit or 0) + 1 end
            local raw, diag = collectCompletedAsyncFit(stone, pending, metrics, job)
            return 'done', raw, diag, true
        end
        if job then job.nAsync = (job.nAsync or 0) + 1 end
        return 'pending', pending, nil, false
    end
    if job then job.nSyncFallback = (job.nSyncFallback or 0) + 1 end
    local raw, diag = fitMethodOnStone(stone, method, metrics, srcVolOverride, volValidOverride, execBudget, wantTf, pieceStat)
    return 'done', raw, diag, false
end

local function pollPendingFit(stone, pending, metrics, now, job)
    if not valid(stone) then return true, nil, 'worker_invalid' end
    local bv = tonumber(stone.FinalReferenceBoundVolume)
    if bv ~= nil and bv >= 0 then
        local raw, diag = collectCompletedAsyncFit(stone, pending, metrics, job)
        return true, raw, diag
    end
    if now >= (pending.timeoutAt or 0) then
        if job then job.nTimeout = (job.nTimeout or 0) + 1 end
        return true, nil, 'async_timeout'
    end
    return false, nil, nil
end

local function spawnAsyncWorker(ctx, ore, world, convertNow)
    local ws, err = spawnDetachedStone(ctx)
    if not valid(ws) then return nil, err end
    if convertNow then
        local okConv, cErr = convertStoneFromOre(ws, ore, world)
        if not okConv then
            pcall(function() ws:K2_DestroyActor() end)
            return nil, cErr
        end
    end
    state.workStones[#state.workStones + 1] = ws
    return ws, nil
end

function M.start(ore, ctx)
    if not valid(ore) or ore.Calculating then
        setBanner('矿石正在重算，请稍候再点', 2.5, 'status')
        return false
    end
    local okElig, info = M.inspectEligibility(ore, ctx)
    if not okElig or not info then
        setBanner('当前宝石未超重或不可刻面', 3.0, 'muted')
        return false
    end
    local methods, mErr = collectUnlockedMethods(ctx or ore)
    if #methods == 0 then
        setBanner(mErr and ('切法读取失败：' .. mErr) or '尚未解锁任何刻面切法', 4.0, 'warn')
        return false
    end
    local oreKey = addr(ore)
    local reuseStone = valid(state.stone)
        and state.oreKey == oreKey
        and state.stoneVoxels == info.totalVoxels
        and not state.stale
    local stone, sErr
    if reuseStone then
        destroyGhostVisuals()
        destroyWorkStones()
        stone = state.stone
    else
        stone, sErr = spawnHelperStone(ctx or ore, ore, ore.CurrentVoxelWorld)
        if not valid(stone) then
            setBanner(sErr or '切法虚影初始化失败', 4.0, 'warn')
            return false
        end
        state.stoneVoxels = info.totalVoxels
    end

    local metrics = buildStoneMetrics(ore, ctx or ore, info.totalVoxels, info.netVoxels, info.maxVoxels, info.density)
    state.oreKey = oreKey
    state.ore = ore
    state.world = ore.CurrentVoxelWorld
    state.ctx = ctx or ore
    state.eligible = true
    state.currentWeight = info.currentWeight
    state.maxWeight = info.maxWeight
    state.currentVoxels = info.totalVoxels
    state.netVoxels = info.netVoxels
    state.maxVoxels = info.maxVoxels
    state.density = info.density
    state.metrics = metrics
    state.rawSingle = nil
    state.rawMulti = nil
    state.candidates = {}
    state.index = 1
    state.visible = false
    state.stale = false
    state.computedVoxels = info.totalVoxels
    local pieceCapVoxels = effectiveCapVoxels(metrics, state.targetWeight)
    state.computedTargetCap = pieceCapVoxels

    local center, extent = readLocalBounds(stone, ore, ore.CurrentVoxelWorld)
    local sawBasis = readSawBasis(ore, ore.CurrentVoxelWorld, extent)
    state.sawGrid = sawBasis and sawBasis.grid or nil

    -- 优先从 OutputData 读取精确体素坐标，按游戏线锯 9 个合法切割面精准生成「每块毛坯均 ≤ 上限」的合规方案
    local voxels, voxErr = collectOreVoxels(ore, metrics.mineralIdx, metrics.mineralName)
    local plans, planErr = nil, nil
    local compliantMode = false
    if voxels then
        local netScale = (voxels.majorCount > 0 and info.netVoxels > 0) and (info.netVoxels / voxels.majorCount) or 1.0
        plans, planErr = M.buildCompliantSplitPlans(voxels, center, extent, state.splitCount, sawBasis, pieceCapVoxels, info.density, netScale)
        if planErr == 'over_2cap' then
            local cap2 = pieceCapVoxels * 2 * info.density
            setBanner(('原石 %.0fg 超出2颗总上限（%.0fg），请切3颗或先切1颗'):format(info.currentWeight, cap2), 4.5, 'warn')
            return false
        elseif planErr == 'over_3cap' then
            local cap3 = pieceCapVoxels * 3 * info.density
            setBanner(('原石 %.0fg 超出3颗总上限（%.0fg），请先切去外边再算'):format(info.currentWeight, cap3), 4.5, 'warn')
            return false
        elseif plans and #plans > 0 then
            compliantMode = true
            logFn(('%d颗合规线锯方案就绪：%d 组（单块毛坯上限 ≤ %.1fg，精确体素 %d，全量 %d 种切法）'):format(
                state.splitCount, #plans, pieceCapVoxels * info.density, voxels.count, #methods))
        else
            logFn(('合规线锯方案未生成（%s，体素=%d，单块上限=%.0f），已回退基础模式'):format(
                tostring(planErr), voxels.count, pieceCapVoxels))
        end
    else
        logFn('精确体素读取为空（' .. tostring(voxErr) .. '），已回退基础模式')
    end

    -- 无体素列表时的兼容降级：1颗走原全石拟合，2/3颗走包围盒合法面（均全量跑齐全部已解锁切法）
    if not compliantMode and state.splitCount == 1 then
        local startRot = nil
        pcall(function()
            local tf = hostTransform(ore, ore.CurrentVoxelWorld)
            local r = tf and tf.Rotation
            if r and r.X ~= nil then
                startRot = { X = tonumber(r.X) or 0, Y = tonumber(r.Y) or 0, Z = tonumber(r.Z) or 0, W = tonumber(r.W) or 1 }
            end
        end)
        state.job = {
            kind = 'single',
            methods = methods,
            nextIdx = 1,
            doneCount = 0,
            total = #methods,
            metrics = metrics,
            results = {},
            workers = { { stone = stone, pending = nil } },
            maxWorkers = math.min(ASYNC_SINGLE_WORKERS, #methods),
            sawAsync = false,
            startRot = startRot,
            startedAt = os.clock(),
            nextWorkAt = 0,
        }
        setBanner(('切法虚影计算中 0/%d...'):format(#methods), nil, 'status')
        return true
    end

    if not compliantMode then
        plans = M.buildSplitPlans(center, extent, state.splitCount, sawBasis)
    end
    if not plans or #plans == 0 then
        setBanner(('当前原石无法生成 %d 颗合法切割方案'):format(state.splitCount), 4.0, 'warn')
        return false
    end

    local workStone, wErr = spawnAsyncWorker(ctx or ore, ore, ore.CurrentVoxelWorld, false)
    if not valid(workStone) then
        destroyStone()
        setBanner(wErr or '创建切法求解器失败', 4.0, 'warn')
        return false
    end
    local probe = pickProbeMethod(methods)
    -- 彻底取消 MULTI_FINE_LIMIT 截断：全量拟合玩家已解锁的全部切法，保证与刻面台推荐切法一致
    local fineMethods = methods
    local coarseQueue = {}
    for pi = 1, #plans do
        for ci = 1, #plans[pi].pieces do
            coarseQueue[#coarseQueue + 1] = { planIdx = pi, pieceIdx = ci }
        end
    end
    -- 合规方案每块直接用自身 SourceMarchingCubeMeshVolume 与精确体素净重，无需整石 probe 阶段
    local initStage = compliantMode and 'coarse' or 'probe'
    local coarseMaxWorkers = compliantMode and math.min(ASYNC_SINGLE_WORKERS, math.max(2, state.splitCount)) or state.splitCount
    state.job = {
        kind = 'multi',
        stage = initStage,
        compliant = compliantMode,
        splitCount = state.splitCount,
        methods = fineMethods,
        probe = probe,
        probePending = nil,
        metrics = metrics,
        plans = plans,
        coarseQueue = coarseQueue,
        coarseNext = 1,
        coarseDone = 0,
        coarseTotal = #coarseQueue,
        planScores = {},
        bestPlan = nil,
        workers = { { stone = workStone, task = nil, prepared = false, pending = nil, finePiece = nil } },
        maxWorkers = coarseMaxWorkers,
        sawAsync = false,
        finePieces = nil,
        fineTotal = #fineMethods * state.splitCount,
        fineDone = 0,
        pieceLists = {},
        srcVolFull = nil,
        volValidFull = nil,
        startedAt = os.clock(),
        nextWorkAt = 0,
    }
    if initStage == 'coarse' then
        setBanner(('%d颗合规切面粗筛 0/%d...'):format(state.splitCount, #coarseQueue), nil, 'status')
    else
        setBanner(('%d颗粗筛准备中...'):format(state.splitCount), nil, 'status')
    end
    return true
end

function M.isBusy()
    return state.job ~= nil
end

local function formatAddendTag(addend)
    if not addend or math.abs(addend) < 1e-4 then return '' end
    local pct = math.floor(addend * 100 + (addend >= 0 and 0.5 or -0.5))
    if pct == 0 then return '' end
    return (pct > 0) and ('(+%d%%)'):format(pct) or ('(%d%%)'):format(pct)
end

local function finishSingleJob(job)
    destroyWorkStones()
    local results = job.results
    local diag = job.sampleDiag or 'none'
    state.job = nil
    if #results == 0 then
        logFn('切法虚影未找到可用内切方案（' .. diag .. '）')
        destroyStone()
        setBanner('未找到可用内切方案', 4.0, 'warn')
        return true
    end
    state.rawSingle = results
    state.rawMulti = nil
    state.visible = true
    state.stale = false
    rebuildCandidates(true)
    local top = state.candidates[1]
    if top then
        local elapsed = math.max(0, os.clock() - (job.startedAt or os.clock()))
        local cacheTag = ((job.nCacheHit or 0) > 0) and ('，缓存 %d/%d'):format(job.nCacheHit, #state.candidates) or ''
        local missTag = (job.cacheMisses and job.cacheMisses > 0) and ('，未命中缓存 ' .. tostring(job.cacheMisses)) or ''
        logFn(('切法虚影计算完成（%d 种，%.1fs%s%s）：首选 %s%s · 能力 %.1f · 估价 %d · 成石 %.1fg%s'):format(
            #state.candidates, elapsed, cacheTag, missTag,
            top.name, formatAddendTag(top.addend), top.power, math.floor(top.price + 0.5), top.estWeight,
            top.capped and '（已缩至目标内）' or ''))
    end
    setBanner(nil, 0, 'status')
    return true
end

local function recordCoarseScore(job, planIdx, raw, diag)
    if not job.sampleDiag then job.sampleDiag = diag end
    local scoreRec = job.planScores[planIdx]
    if not scoreRec then
        scoreRec = { plan = job.plans[planIdx], score = 0, validPieces = 0 }
        job.planScores[planIdx] = scoreRec
    end
    if raw then
        local ev = M.evaluateRawFit(job.metrics, raw, state.targetWeight)
        if ev then
            scoreRec.validPieces = scoreRec.validPieces + 1
            local pieceScore = ev.power
            if state.sortMode == 'price' then
                pieceScore = ev.price
            elseif state.sortMode == 'weight' then
                pieceScore = ev.estWeight
            end
            scoreRec.score = scoreRec.score + pieceScore
        end
    end
    job.coarseDone = job.coarseDone + 1
end

local function finishCoarseStage(job)
    local bestRec = nil
    for i = 1, #job.planScores do
        local rec = job.planScores[i]
        if rec and rec.validPieces == job.splitCount then
            if not bestRec or rec.score > bestRec.score then
                bestRec = rec
            end
        end
    end
    if not bestRec then
        local diag = job.sampleDiag or job.sliceErr or 'none'
        state.job = nil
        destroyStone()
        logFn(('%d颗切法粗筛未找到可行分割（%s）'):format(job.splitCount, diag))
        setBanner(('当前原石难以分成 %d 颗可用宝石'):format(job.splitCount), 4.0, 'warn')
        return true
    end

    job.bestPlan = bestRec.plan
    job.stage = 'fine'
    job.fineDone = 0
    job.finePieces = {}
    job.maxWorkers = (job.splitCount == 1) and math.min(ASYNC_SINGLE_WORKERS, #job.methods) or job.splitCount
    for p = 1, job.splitCount do
        job.pieceLists[p] = {}
        job.finePieces[p] = { nextMethod = 1, doneCount = 0, assigned = false }
    end
    for i = 1, #job.workers do
        local w = job.workers[i]
        w.task = nil
        w.prepared = false
        w.pending = nil
        w.finePiece = nil
    end
    setBanner(('%d颗全量精算 0/%d...'):format(job.splitCount, job.fineTotal), nil, 'status')
    return false
end

local function finishMultiJob(job)
    destroyWorkStones()
    state.job = nil
    state.rawSingle = nil
    state.rawMulti = {
        splitCount = job.splitCount,
        compliant = job.compliant == true,
        planName = job.bestPlan.name,
        planes = job.bestPlan.planes,
        pieceLists = job.pieceLists,
    }
    state.visible = true
    state.stale = false
    if not rebuildCandidates(true) then
        destroyStone()
        setBanner(('未找到 %d 颗可用组合方案'):format(job.splitCount), 4.0, 'warn')
        return true
    end
    local top = state.candidates[1]
    if top then
        local elapsed = math.max(0, os.clock() - (job.startedAt or os.clock()))
        local missTag = (job.cacheMisses and job.cacheMisses > 0) and ('，未命中缓存 ' .. tostring(job.cacheMisses)) or ''
        if job.splitCount == 1 then
            local rawTag = top.pieceRawWeight and ('毛坯 %.1fg→'):format(top.pieceRawWeight) or ''
            logFn(('1颗合规切法完成（%s，全量 %d 种，%.1fs%s）：首选 %s%s · %s成石 %.1fg · 能力 %.1f · 估价 %d'):format(
                job.bestPlan.name, #state.candidates, elapsed, missTag,
                top.name, formatAddendTag(top.addend), rawTag, top.estWeight, top.power, math.floor(top.price + 0.5)))
        else
            local names = {}
            for i = 1, #top.pieces do
                local p = top.pieces[i]
                local rawTag = p.pieceRawWeight and ('坯%.0f→'):format(p.pieceRawWeight) or ''
                names[#names + 1] = ('%s%s(%s%.1fg)'):format(p.name, formatAddendTag(p.addend), rawTag, p.estWeight)
            end
            logFn(('%d颗切法计算完成（%s，%d 组合，%.1fs%s）：合计能力 %.1f · 估价 %d · %s'):format(
                job.splitCount, job.bestPlan.name, #state.candidates, elapsed, missTag, top.power,
                math.floor(top.price + 0.5), table.concat(names, ' + ')))
        end
    end
    setBanner(nil, 0, 'status')
    return true
end

local function stepSingleJob(job, now)
    local didHeavy = false

    -- 1. 轮询全部后台进行中的工作器（仅读 1 个浮点，零阻塞）
    for i = 1, #job.workers do
        local w = job.workers[i]
        if w.pending then
            local finished, raw, diag = pollPendingFit(w.stone, w.pending, job.metrics, now, job)
            if finished then
                if not job.sampleDiag then job.sampleDiag = diag end
                if raw then job.results[#job.results + 1] = raw end
                job.doneCount = job.doneCount + 1
                w.pending = nil
            end
        end
    end

    if job.doneCount >= job.total then
        return finishSingleJob(job), false
    end

    -- 2. 每帧最多派发 1 次新后台拟合（但已命中引擎缓存的微秒级任务单帧可批处理最多 8 个）
    if job.nextIdx <= job.total and (not job.nextWorkAt or now >= job.nextWorkAt) then
        local idleWorker = nil
        for i = 1, #job.workers do
            local w = job.workers[i]
            if not w.pending and valid(w.stone) then
                idleWorker = w
                break
            end
        end

        if idleWorker then
            local cacheHitsThisTick = 0
            while job.nextIdx <= job.total do
                local method = job.methods[job.nextIdx]
                job.nextIdx = job.nextIdx + 1
                if method and valid(method.mesh) then
                    local status, payload, diag, isCacheHit = dispatchFit(
                        idleWorker.stone, method, job.metrics, nil, nil, FINE_FIT_BUDGET, true, now, job
                    )
                    if status == 'pending' then
                        idleWorker.pending = payload
                        job.sawAsync = true
                        break
                    else
                        if not job.sampleDiag then job.sampleDiag = diag end
                        if payload then job.results[#job.results + 1] = payload end
                        job.doneCount = job.doneCount + 1
                        if isCacheHit then
                            cacheHitsThisTick = cacheHitsThisTick + 1
                            if cacheHitsThisTick >= CACHE_HIT_BATCH_LIMIT or (os.clock() - now) > 0.003 then
                                break
                            end
                        else
                            didHeavy = true
                            break
                        end
                    end
                else
                    job.doneCount = job.doneCount + 1
                end
            end
        elseif job.sawAsync and #job.workers < job.maxWorkers then
            local canSpawn = true
            if job.startRot and valid(state.ore) then
                pcall(function()
                    local tf = state.ore:GetTransform()
                    local r = tf and tf.Rotation
                    if r and r.X ~= nil then
                        local sr = job.startRot
                        if math.abs((tonumber(r.X) or 0) - sr.X) > 1e-3
                            or math.abs((tonumber(r.Y) or 0) - sr.Y) > 1e-3
                            or math.abs((tonumber(r.Z) or 0) - sr.Z) > 1e-3
                            or math.abs((tonumber(r.W) or 1) - sr.W) > 1e-3 then
                            canSpawn = false
                        end
                    end
                end)
            end
            if canSpawn then
                local ws = spawnAsyncWorker(state.ctx or state.ore, state.ore, state.world, true)
                if valid(ws) then
                    job.workers[#job.workers + 1] = { stone = ws, pending = nil }
                    didHeavy = true
                else
                    job.maxWorkers = #job.workers
                end
            else
                job.maxWorkers = #job.workers
            end
        end
    end

    if job.doneCount >= job.total then
        return finishSingleJob(job), didHeavy
    end

    setBanner(('切法虚影计算中 %d/%d...'):format(job.doneCount, job.total), nil, 'status')
    return false, didHeavy
end

local function stepMultiJob(job, now)
    local ore, world = state.ore, state.world
    if #job.workers == 0 or not valid(job.workers[1].stone) then
        M.clear()
        return true, false
    end

    if job.stage == 'probe' then
        local finished = false
        if job.probePending then
            local okDone = pollPendingFit(state.stone, job.probePending, job.metrics, now)
            if okDone then
                job.probePending = nil
                finished = true
            end
        elseif not job.nextWorkAt or now >= job.nextWorkAt then
            local status, payload = dispatchFit(
                state.stone, job.probe, job.metrics, nil, nil, COARSE_FIT_BUDGET, false, now
            )
            if status == 'pending' then
                job.probePending = payload
                job.sawAsync = true
            else
                finished = true
            end
        end
        if not finished then return false, false end

        local sv = tonumber(state.stone.SourceMarchingCubeMeshVolume) or 0
        local vv = state.stone.bMeshVolumeValid ~= false
        if vv and sv > 1e-6 then
            job.srcVolFull = sv
            job.volValidFull = true
        else
            job.srcVolFull = 0
            job.volValidFull = false
        end
        job.stage = 'coarse'
        setBanner(('%d颗粗筛 0/%d...'):format(job.splitCount, job.coarseTotal), nil, 'status')
        return false, false
    end

    if job.stage == 'coarse' then
        local didHeavy = false
        -- 1. 轮询全部后台粗筛工作器（粗筛不需姿态，后台完成直接读体积，零额外调用）
        for i = 1, #job.workers do
            local w = job.workers[i]
            if w.pending then
                local finished, raw, diag = pollPendingFit(w.stone, w.pending, job.metrics, now)
                if finished then
                    recordCoarseScore(job, w.task.planIdx, raw, diag)
                    w.pending = nil
                    w.task = nil
                    w.prepared = false
                end
            end
        end

        if job.coarseDone >= job.coarseTotal then
            return finishCoarseStage(job), false
        end

        -- 2. 每帧最多执行 1 次主线程操作（优先派发已切好的块，其次切新块，再次按需扩容并行工作器）
        if not job.nextWorkAt or now >= job.nextWorkAt then
            local readyWorker = nil
            local idleWorker = nil
            for i = 1, #job.workers do
                local w = job.workers[i]
                if valid(w.stone) and not w.pending then
                    if w.prepared and w.task and not readyWorker then
                        readyWorker = w
                    elseif not w.task and not idleWorker then
                        idleWorker = w
                    end
                end
            end

            if readyWorker then
                local t = readyWorker.task
                local plan = job.plans[t.planIdx]
                local pStat = plan and plan.pieceStats and plan.pieceStats[t.pieceIdx] or nil
                local status, payload, diag = dispatchFit(
                    readyWorker.stone, job.probe, job.metrics, job.srcVolFull, job.volValidFull,
                    COARSE_FIT_BUDGET, false, now, job, pStat
                )
                if status == 'pending' then
                    readyWorker.pending = payload
                    job.sawAsync = true
                else
                    recordCoarseScore(job, t.planIdx, payload, diag)
                    readyWorker.task = nil
                    readyWorker.prepared = false
                    didHeavy = true
                end
            elseif (idleWorker or (job.sawAsync and #job.workers < job.maxWorkers)) and job.coarseNext <= #job.coarseQueue then
                if not idleWorker then
                    local ws = spawnAsyncWorker(state.ctx or ore, ore, world, false)
                    if valid(ws) then
                        idleWorker = { stone = ws, task = nil, prepared = false, pending = nil, finePiece = nil }
                        job.workers[#job.workers + 1] = idleWorker
                    else
                        job.maxWorkers = #job.workers
                    end
                end
                if idleWorker then
                    local t = job.coarseQueue[job.coarseNext]
                    job.coarseNext = job.coarseNext + 1
                    local plan = job.plans[t.planIdx]
                    local okPiece, pErr = prepareSlicedPiece(idleWorker.stone, ore, world, plan.pieces[t.pieceIdx])
                    didHeavy = true
                    if okPiece then
                        idleWorker.task = t
                        idleWorker.prepared = true
                    else
                        if not job.sliceErr then job.sliceErr = pErr end
                        job.coarseDone = job.coarseDone + 1
                    end
                end
            end
        end

        if job.coarseDone >= job.coarseTotal then
            return finishCoarseStage(job), didHeavy
        end

        setBanner(('%d颗粗筛 %d/%d...'):format(job.splitCount, job.coarseDone, job.coarseTotal), nil, 'status')
        return false, didHeavy
    end

    -- stage == 'fine'：每块切 1 次后驻留各自工作器，异步模式下 2/3 块并行在后台跑完全部优选切法
    local didHeavy = false
    for i = 1, #job.workers do
        local w = job.workers[i]
        if w.pending then
            local finished, raw, diag = pollPendingFit(w.stone, w.pending, job.metrics, now, job)
            if finished then
                if not job.sampleDiag then job.sampleDiag = diag end
                if raw then
                    local bucket = job.pieceLists[w.finePiece]
                    bucket[#bucket + 1] = raw
                end
                local fp = job.finePieces[w.finePiece]
                fp.doneCount = fp.doneCount + 1
                job.fineDone = job.fineDone + 1
                w.pending = nil
                if fp.doneCount >= #job.methods then
                    w.finePiece = nil
                    w.prepared = false
                end
            end
        end
    end

    if job.fineDone >= job.fineTotal then
        return finishMultiJob(job), false
    end

    if not job.nextWorkAt or now >= job.nextWorkAt then
        -- 优先：为已有已切好切块且空闲的工作器派发下一种切法
        local dispatched = false
        for i = 1, #job.workers do
            local w = job.workers[i]
            if valid(w.stone) and not w.pending and w.prepared and w.finePiece then
                local fp = job.finePieces[w.finePiece]
                local pStat = job.bestPlan.pieceStats and job.bestPlan.pieceStats[w.finePiece] or nil
                local cacheHitsThisTick = 0
                while fp.nextMethod <= #job.methods do
                    local method = job.methods[fp.nextMethod]
                    fp.nextMethod = fp.nextMethod + 1
                    if method and valid(method.mesh) then
                        local status, payload, diag, isCacheHit = dispatchFit(
                            w.stone, method, job.metrics, job.srcVolFull, job.volValidFull,
                            FINE_FIT_BUDGET, true, now, job, pStat
                        )
                        dispatched = true
                        if status == 'pending' then
                            w.pending = payload
                            job.sawAsync = true
                            break
                        else
                            if not job.sampleDiag then job.sampleDiag = diag end
                            if payload then
                                local bucket = job.pieceLists[w.finePiece]
                                bucket[#bucket + 1] = payload
                            end
                            fp.doneCount = fp.doneCount + 1
                            job.fineDone = job.fineDone + 1
                            if fp.doneCount >= #job.methods then
                                w.finePiece = nil
                                w.prepared = false
                                break
                            end
                            if isCacheHit then
                                cacheHitsThisTick = cacheHitsThisTick + 1
                                if cacheHitsThisTick >= CACHE_HIT_BATCH_LIMIT or (os.clock() - now) > 0.003 then
                                    break
                                end
                            else
                                didHeavy = true
                                break
                            end
                        end
                    else
                        fp.doneCount = fp.doneCount + 1
                        job.fineDone = job.fineDone + 1
                        if fp.doneCount >= #job.methods then
                            w.finePiece = nil
                            w.prepared = false
                            break
                        end
                    end
                end
                if dispatched then break end
            end
        end

        -- 其次：为尚未分配的切块（或单颗模式下并行共享切块1的额外工作器）切出网格
        if not dispatched then
            local nextPiece = nil
            for p = 1, job.splitCount do
                if not job.finePieces[p].assigned then
                    nextPiece = p
                    break
                end
            end
            -- 单颗合规模式：允许多个工作器各自切出切块 1 后并行消费全部 53 种切法
            if not nextPiece and job.splitCount == 1 and job.finePieces[1].nextMethod <= #job.methods then
                nextPiece = 1
            end
            if nextPiece then
                local idleWorker = nil
                for i = 1, #job.workers do
                    local w = job.workers[i]
                    if valid(w.stone) and not w.pending and not w.finePiece then
                        idleWorker = w
                        break
                    end
                end
                if not idleWorker and job.sawAsync and #job.workers < job.maxWorkers then
                    local ws = spawnAsyncWorker(state.ctx or ore, ore, world, false)
                    if valid(ws) then
                        idleWorker = { stone = ws, task = nil, prepared = false, pending = nil, finePiece = nil }
                        job.workers[#job.workers + 1] = idleWorker
                    else
                        job.maxWorkers = #job.workers
                    end
                end
                if idleWorker then
                    local okPiece, pErr = prepareSlicedPiece(idleWorker.stone, ore, world, job.bestPlan.pieces[nextPiece])
                    didHeavy = true
                    if not okPiece then
                        state.job = nil
                        destroyStone()
                        logFn(('第 %d 块切片准备失败：%s'):format(nextPiece, tostring(pErr)))
                        setBanner(('第 %d 块切片准备失败'):format(nextPiece), 4.0, 'warn')
                        return true, didHeavy
                    end
                    job.finePieces[nextPiece].assigned = true
                    idleWorker.finePiece = nextPiece
                    idleWorker.prepared = true
                end
            end
        end
    end

    if job.fineDone >= job.fineTotal then
        return finishMultiJob(job), didHeavy
    end

    setBanner(('%d颗全量精算 %d/%d...'):format(job.splitCount, job.fineDone, job.fineTotal), nil, 'status')
    return false, didHeavy
end

function M.step()
    local job = state.job
    if not job then return false end
    if not valid(state.ore) or not valid(state.stone) or state.ore.InStorage then
        M.clear()
        return true
    end
    if state.ore.Calculating then return false end

    local now = os.clock()
    local t0 = now
    local done, didHeavy
    if job.kind == 'multi' then
        done, didHeavy = stepMultiJob(job, now)
    else
        done, didHeavy = stepSingleJob(job, now)
    end

    -- 仅对主线程重操作（切片/回退同步）做短让步；后台轮询每帧零延迟执行
    if not done and state.job and didHeavy then
        local elapsed = math.max(0, os.clock() - t0)
        if elapsed > 0.003 then
            state.job.nextWorkAt = os.clock() + clamp(elapsed * 1.2, MIN_STEP_GAP, MAX_STEP_GAP)
        end
    end
    return done
end

function M.observe(ore, ctx)
    local key = (valid(ore) and not ore.InStorage and valid(ore.CurrentVoxelWorld)) and addr(ore) or nil
    if not key then
        if state.oreKey or state.eligible or state.stone or state.job then
            M.clear()
        end
        return false
    end
    if state.oreKey and state.oreKey ~= key then
        M.clear()
    end
    if ore.Calculating then
        return state.eligible
    end

    local okElig, info = M.inspectEligibility(ore, ctx)
    state.ore = ore
    state.world = ore.CurrentVoxelWorld
    state.ctx = ctx or ore

    if not okElig then
        local hadActive = state.oreKey == key and (#state.candidates > 0 or state.job ~= nil)
        if hadActive and info and info.maxWeight and info.maxWeight > 0 then
            M.clear(true)
            setBanner(('宝石重量已达标（%.1f/%.1fg），可前往刻面台'):format(info.currentWeight, info.maxWeight), 5.0, 'ok')
            logFn(state.banner)
            return true
        end
        if state.eligible or state.stone or state.job then
            M.clear(state.banner ~= nil)
        end
        return false
    end

    state.eligible = true
    state.oreKey = key
    state.currentWeight = info.currentWeight
    state.maxWeight = info.maxWeight
    state.currentVoxels = info.totalVoxels
    state.netVoxels = info.netVoxels
    state.maxVoxels = info.maxVoxels
    state.density = info.density
    if state.targetWeight and state.maxWeight > 0 and state.targetWeight >= state.maxWeight - 0.01 then
        state.targetWeight = nil
    end

    if #state.candidates > 0 and state.computedVoxels and info.totalVoxels ~= state.computedVoxels then
        state.stale = true
    end
    return true
end

local function adjustTargetWeight(delta)
    if state.maxWeight <= 0 or state.job then return false end
    local maxW = state.maxWeight
    local cur = state.targetWeight
    if delta < 0 then
        local base = cur
        if not base then
            -- 首次点 -5g 时若当前方案成石比刻面台上限小得多，直接从当前成石往下扣 5g，避免空点多次无反应
            local cand = state.candidates[state.index]
            local displayMax = cand and cand.maxPieceWeight or maxW
            if displayMax > MIN_TARGET_WEIGHT and displayMax < maxW - WEIGHT_STEP then
                base = displayMax
            else
                base = maxW
            end
        end
        local snapped = math.floor((base - 0.01) / WEIGHT_STEP) * WEIGHT_STEP
        if cur and snapped >= cur - 0.01 then
            snapped = cur - WEIGHT_STEP
        end
        state.targetWeight = clamp(snapped, MIN_TARGET_WEIGHT, maxW)
    elseif delta > 0 then
        if not cur then return false end
        local nextW = math.floor((cur + WEIGHT_STEP) / WEIGHT_STEP + 0.5) * WEIGHT_STEP
        if nextW >= maxW - 0.01 then
            state.targetWeight = nil
        else
            state.targetWeight = clamp(nextW, MIN_TARGET_WEIGHT, maxW)
        end
    else
        if not cur then return false end
        state.targetWeight = nil
    end
    if #state.candidates > 0 then
        if state.rawMulti and state.rawMulti.compliant then
            local newCap = state.metrics and effectiveCapVoxels(state.metrics, state.targetWeight) or nil
            local cutChanged = state.computedVoxels and state.currentVoxels ~= state.computedVoxels
            if not cutChanged and newCap and state.computedTargetCap and math.abs(newCap - state.computedTargetCap) < 1e-3 then
                state.stale = false
                setBanner(nil, 0, 'status')
            else
                state.stale = true
                local capW = state.targetWeight or state.maxWeight
                setBanner(('毛坯上限已改为 %.0fg · 点「应用重算」更新切割面'):format(capW), 3.0, 'status')
            end
        else
            rebuildCandidates(true)
        end
    end
    return true
end

function M.action(cmd, ore, ctx)
    if cmd == 'toggle' then
        if state.job then
            state.job = nil
            destroyStone()
            setBanner('已取消切法虚影计算', 2.0, 'status')
            return true
        end
        if #state.candidates > 0 and valid(state.stone) and state.oreKey == addr(ore) then
            setGhostVisible(not state.visible)
            return true
        end
        return M.start(ore, ctx)
    elseif cmd == 'recalc' then
        if state.job then return false end
        return M.start(ore, ctx)
    elseif cmd == 'cycleSplit' then
        local wasActive = (#state.candidates > 0 and valid(state.stone)) or (state.job ~= nil)
        state.splitCount = (state.splitCount % 3) + 1
        if state.job then
            state.job = nil
            destroyStone()
        end
        if wasActive and valid(ore) then
            return M.start(ore, ctx)
        end
        return true
    elseif cmd == 'weightDown' then
        return adjustTargetWeight(-WEIGHT_STEP)
    elseif cmd == 'weightUp' then
        return adjustTargetWeight(WEIGHT_STEP)
    elseif cmd == 'weightReset' then
        return adjustTargetWeight(0)
    elseif cmd == 'toggleSort' then
        if state.sortMode == 'power' then
            state.sortMode = 'price'
        elseif state.sortMode == 'price' then
            state.sortMode = 'weight'
        else
            state.sortMode = 'power'
        end
        if #state.candidates > 0 then
            rebuildCandidates(true)
        end
        return true
    elseif cmd == 'prev' or cmd == 'next' then
        local n = #state.candidates
        if n <= 1 or state.job then return false end
        if cmd == 'prev' then
            state.index = (state.index - 2) % n + 1
        else
            state.index = (state.index % n) + 1
        end
        if not state.visible then state.visible = true end
        applyCandidate(state.candidates[state.index])
        return true
    end
    return false
end

function M.getBanner(now)
    now = now or os.clock()
    if state.banner and (state.bannerUntil == 0 or state.bannerUntil > now) then
        return state.banner, state.bannerTone
    end
    return nil, nil
end

function M.getSawPlanes()
    if not state.eligible or #state.candidates == 0 or not valid(state.stone) then return nil end
    local cand = state.candidates[state.index]
    if not cand or not cand.planes or #cand.planes == 0 then return nil end
    local out = {}
    for i = 1, #cand.planes do
        local pl = cand.planes[i]
        if pl.sawPlaneId then
            out[#out + 1] = {
                id = pl.sawPlaneId,
                label = pl.sawLabel or ('切面' .. tostring(pl.sawPlaneId)),
                voxelK = pl.voxelK,
                voxelNormal = pl.voxelNormal,
            }
        end
    end
    return #out > 0 and out or nil
end

local PIECE_BADGES = { '①', '②', '③' }

function M.getViewModel()
    if not state.eligible then
        return { eligible = false }
    end
    local busy = state.job ~= nil
    local count = #state.candidates
    local hasResult = count > 0 and valid(state.stone)
    local cand = hasResult and state.candidates[state.index] or nil

    local toggleLabel = '切法虚影'
    if busy then
        toggleLabel = '取消计算'
    elseif hasResult then
        toggleLabel = state.visible and '隐藏虚影' or '显示虚影'
    end

    local sortLabel = (state.sortMode == 'price') and '最大价值'
        or (state.sortMode == 'weight') and '最大留存'
        or '最大能力'
    local splitLabel = ('%d颗'):format(state.splitCount)
    local customTarget = state.targetWeight ~= nil
    local weightLabel
    if customTarget then
        weightLabel = (state.splitCount > 1 and '单坯≤%.0fg' or '毛坯≤%.0fg'):format(state.targetWeight)
    else
        weightLabel = ('上限%.0fg'):format(state.maxWeight)
    end
    local canWeightDown = (not busy) and state.maxWeight > MIN_TARGET_WEIGHT
        and ((state.targetWeight == nil) or (state.targetWeight > MIN_TARGET_WEIGHT + 0.01))
    local canWeightUp = (not busy) and customTarget

    local headerWeight = ('%.1f/%.0fg'):format(state.currentWeight, state.maxWeight)
    local infoText, metricText, detailText, pieceLines = '', nil, nil, nil
    local cutChanged = state.computedVoxels and state.currentVoxels ~= state.computedVoxels
    local targetDirty = state.stale and not cutChanged
    local recalcLabel = targetDirty and '应用重算' or '重算'
    if busy then
        local j = state.job
        local prefix = (j.splitCount and j.splitCount > 1) and (('%d颗'):format(j.splitCount)) or ''
        if j.kind == 'multi' then
            if j.stage == 'coarse' then
                infoText = ('%s筛选切面 %d/%d...'):format(prefix, j.coarseDone, j.coarseTotal)
            elseif j.stage == 'fine' then
                infoText = ('%s匹配切法 %d/%d...'):format(prefix, j.fineDone or 0, j.fineTotal or 0)
            else
                infoText = ('%s准备切法中...'):format(prefix)
            end
        else
            infoText = ('匹配切法 %d/%d...'):format(j.doneCount or 0, j.total or 0)
        end
    elseif cand then
        local utilPct = (state.currentWeight > 0) and math.min(100, (cand.estWeight / state.currentWeight) * 100) or 0
        local staleTag = ''
        if state.stale then
            staleTag = cutChanged and ' · 已切可重算' or ' · 上限已改可重算'
        end
        local cutNote = ''
        if cand.planes and #cand.planes == 1 and cand.planes[1].sawLabel then
            cutNote = ' · 线锯:' .. cand.planes[1].sawLabel
        elseif cand.planes and #cand.planes >= 2 and cand.planes[1].sawLabel and cand.planes[2].sawLabel then
            if cand.planes[1].sawLabel == cand.planes[2].sawLabel then
                cutNote = (' · 线锯:%s(双切)'):format(cand.planes[1].sawLabel)
            else
                cutNote = (' · 刀1:%s 刀2:%s'):format(cand.planes[1].sawLabel, cand.planes[2].sawLabel)
            end
        end
        if (cand.splitCount or 1) > 1 and cand.pieces then
            infoText = ('%d颗 #%d/%d %s%s'):format(
                cand.splitCount, state.index, count, cand.planName or '多颗', cutNote)
            metricText = ('总能力 %.1f | 总估价 %d | 合重 %.1fg (%.0f%%)%s'):format(
                cand.power, math.floor(cand.price + 0.5), cand.estWeight, utilPct, staleTag)
            pieceLines = {}
            for i = 1, #cand.pieces do
                local p = cand.pieces[i]
                local badge = PIECE_BADGES[i] or ('#' .. i)
                local capTag = p.capped and '[缩]' or ''
                local rawTag = p.pieceRawWeight and ('坯%.0fg→成'):format(p.pieceRawWeight) or ''
                pieceLines[i] = ('%s %s%s · %s%.1fg%s · 能%.1f · 价%d'):format(
                    badge, p.name, formatAddendTag(p.addend), rawTag, p.estWeight, capTag, p.power, math.floor(p.price + 0.5))
            end
            detailText = table.concat(pieceLines, '\n')
        else
            local capTag = cand.capped and (customTarget and ' [按目标缩]' or ' [缩至上限]') or ''
            local rawTag = cand.pieceRawWeight and ('毛坯%.0fg→成'):format(cand.pieceRawWeight) or ''
            infoText = ('#%d/%d %s%s · %s%.1fg (%.0f%%)%s%s'):format(
                state.index, count, cand.name, formatAddendTag(cand.addend), rawTag, cand.estWeight, utilPct, capTag, cutNote)
            metricText = ('能力 %.1f | 估价 %d%s'):format(
                cand.power, math.floor(cand.price + 0.5), staleTag)
        end
    else
        infoText = ('已选 %s · 点击「切法虚影」计算合规切割方案'):format(splitLabel)
    end

    local bannerText, bannerTone = M.getBanner()
    if busy then
        -- 计算进度已由 infoText 展示，避免在窗内重复显示同一条进度文案
        bannerText, bannerTone = nil, nil
    end

    return {
        eligible = true,
        position = state.position,
        headerWeight = headerWeight,
        busy = busy,
        hasResult = hasResult,
        visible = state.visible,
        stale = state.stale,
        splitCount = state.splitCount,
        splitLabel = splitLabel,
        targetWeight = state.targetWeight,
        customTarget = customTarget,
        weightLabel = weightLabel,
        canWeightDown = canWeightDown,
        canWeightUp = canWeightUp,
        sortMode = state.sortMode,
        sortLabel = sortLabel,
        toggleLabel = toggleLabel,
        recalcLabel = recalcLabel,
        canCycle = hasResult and count > 1 and not busy,
        canRecalc = hasResult and not busy,
        infoText = infoText,
        metricText = metricText,
        detailText = detailText,
        pieceLines = pieceLines,
        splitPlanes = M.getSawPlanes(),
        sawCut = state.sawFeedback,
        bannerText = bannerText,
        bannerTone = bannerTone,
        rank = state.index,
        total = count,
        candidate = cand,
        currentWeight = state.currentWeight,
        maxWeight = state.maxWeight,
    }
end

function M._resetForTest()
    M.clear()
    state.splitCount = 1
    state.sortMode = 'power'
    state.position = nil
    for k in pairs(cache) do cache[k] = nil end
    assetLoader = nil
end

return M
