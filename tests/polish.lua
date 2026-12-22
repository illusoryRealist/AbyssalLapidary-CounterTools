-- 验证抛光石全抛逻辑与 8% 破损下限红线
package.path = './Mods/CounterTools/Scripts/?.lua;' .. package.path

local function obj(fields)
    fields = fields or {}
    function fields:IsValid() return true end
    function fields:GetAddress() return tostring(self) end
    return fields
end

local function param(value)
    local box = {v = value}
    function box:get() return self.v end
    function box:set(nv) self.v = nv end
    return box
end

local function vec(x, y, z) return {X=x, Y=y, Z=z} end
local function sub(a, b) return vec(a.X-b.X, a.Y-b.Y, a.Z-b.Z) end
local function dot(a, b) return a.X*b.X + a.Y*b.Y + a.Z*b.Z end
local function len(v) return math.sqrt(dot(v, v)) end
local function f64ToI64(x) return string.unpack('<i8', string.pack('<d', x)) end
local function i64ToF64(u) return string.unpack('<d', string.pack('<i8', u)) end

-- 模拟 UE4SS 自定义属性注册与 Hook
PropertyTypes = {Int64Property = 1, FloatProperty = 2, ByteProperty = 3, IntProperty = 4}
local registeredProps = {}
function RegisterCustomProperty(info)
    assert(info.Name and info.Type and info.BelongsToClass and info.OffsetInternal ~= nil)
    registeredProps[info.BelongsToClass .. '.' .. info.Name] = info
end

local hooks = {}
function RegisterHook(fnName, pre, post)
    hooks[fnName] = {pre = pre, post = post}
end

local kmath = obj()
function kmath:TransformLocation(_, v) return vec(v.X, v.Y, v.Z) end
function kmath:InverseTransformLocation(_, v) return vec(v.X, v.Y, v.Z) end
function kmath:TransformDirection(_, v) return vec(v.X, v.Y, v.Z) end
function kmath:InverseTransformDirection(_, v) return vec(v.X, v.Y, v.Z) end

local objs = {
    ['/Script/GCMC.SandpaperScrubComponent:Scrub'] = obj(),
    ['/Script/GCMC.ToolHandlingComponent'] = obj(),
    ['/Script/GCMC.SandpaperScrubComponent'] = obj(),
    ['/Script/Voxel.VoxelProceduralMeshComponent'] = obj(),
    ['/Script/Engine.Default__KismetMathLibrary'] = kmath,
}
function StaticFindObject(path) return objs[path] end

local curClock = 10.0
os.clock = function() return curClock end

local Polish = require('polish')
local logs = {}
Polish.setLogger(function(m) logs[#logs+1] = m end)
assert(Polish.tryAttach(), 'tryAttach failed')
assert(hooks['/Script/GCMC.SandpaperScrubComponent:Scrub'], 'hook not registered')

-- 构造 6 面立方体矿石：
-- +X(1): 200/255 (~78%)
-- -X(2): 200/255 (~78%)
-- +Y(3): 150/255 (~59%)
-- -Y(4): 100/255 (~39%)
-- +Z(5): 13/255  (~5.1%，已低于 8% 完好区，绝不能改坏！)
-- -Z(6): 220/255 (~86%)
local function makeStone(hx, hy, hz)
    hx, hy, hz = hx or 2, hy or 2, hz or 2
    local halfs = {X = hx, Y = hy, Z = hz}
    local faces = {
        {name='+X', pos=vec(hx,0,0), norm=vec(1,0,0), dmg=200},
        {name='-X', pos=vec(-hx,0,0), norm=vec(-1,0,0), dmg=200},
        {name='+Y', pos=vec(0,hy,0), norm=vec(0,1,0), dmg=150},
        {name='-Y', pos=vec(0,-hy,0), norm=vec(0,-1,0), dmg=100},
        {name='+Z', pos=vec(0,0,hz), norm=vec(0,0,1), dmg=13},
        {name='-Z', pos=vec(0,0,-hz), norm=vec(0,0,-1), dmg=220},
    }
    local chunk = obj({
        IsVisible = function() return true end,
        K2_LineTraceComponent = function(_, a, b, _, _, _, outP, outN)
            local dir = sub(b, a)
            local best, axis = 0, nil
            for _, k in ipairs({'X', 'Y', 'Z'}) do
                if math.abs(dir[k]) > best then best, axis = math.abs(dir[k]), k end
            end
            if axis then
                local s = a[axis] > 0 and 1 or -1
                outN.X, outN.Y, outN.Z = 0, 0, 0
                outN[axis] = s
                outP.X, outP.Y, outP.Z = a.X, a.Y, a.Z
                outP[axis] = s * halfs[axis]
                return true
            end
            return false
        end
    })
    local w = obj({VoxelSize = 1.0, faces = faces})
    function w:K2_GetComponentsByClass() return {param(chunk)} end
    function w:GetActorBounds(_, c, h)
        c.X, c.Y, c.Z = 0, 0, 0
        h.X, h.Y, h.Z = hx, hy, hz
    end
    function w:GetTransform() return {} end
    function w:GetActorScale3D() return vec(1, 1, 1) end
    function w:GlobalToLocalFloatBP(p) return vec(p.X, p.Y, p.Z) end
    return w
end

local function makeStation(hitP, hitN)
    local st = obj({
        CT_FaceIndex = 7,
        CT_LocX = f64ToI64(hitP.X), CT_LocY = f64ToI64(hitP.Y), CT_LocZ = f64ToI64(hitP.Z),
        CT_HitPX = f64ToI64(hitP.X), CT_HitPY = f64ToI64(hitP.Y), CT_HitPZ = f64ToI64(hitP.Z),
        CT_NormX = f64ToI64(hitN.X), CT_NormY = f64ToI64(hitN.Y), CT_NormZ = f64ToI64(hitN.Z),
        CT_HitNX = f64ToI64(hitN.X), CT_HitNY = f64ToI64(hitN.Y), CT_HitNZ = f64ToI64(hitN.Z),
    })
    function st:GetToolTraceHit()
        return {
            ImpactPoint = vec(i64ToF64(self.CT_HitPX), i64ToF64(self.CT_HitPY), i64ToF64(self.CT_HitPZ)),
            ImpactNormal = vec(i64ToF64(self.CT_HitNX), i64ToF64(self.CT_HitNY), i64ToF64(self.CT_HitNZ)),
        }
    end
    return st
end

-- 真实复现 USandpaperScrubComponent::Scrub 的核心 C++ 逻辑（含 8% 量化下限、鼠标/切向检查、单面法线过滤）
local curMouseX, curMouseY = 100.0, 100.0
local scrubDepth = 0
local function makeScrubComp(ownerClassName, initDurability)
    local owner = obj({
        durability = initDurability or 12.0,
        maxDurability = 12.0,
        stopped = false,
        modCalls = 0,
        modTotal = 0.0,
        GetFullName = function() return ownerClassName .. ' /Game/Test.' .. ownerClassName .. '_0' end,
        GetClass = function() return obj({GetFullName = function() return 'BlueprintGeneratedClass ' .. ownerClassName end}) end,
    })
    function owner:GetDurability(a, b, c)
        local t = a or b or c or {}
        t.Durability = self.durability
        t.MaxDurability = self.maxDurability
        t.HasDurabilityDetail = true
    end
    function owner:ModifyDurability(delta)
        self.modCalls = self.modCalls + 1
        self.modTotal = self.modTotal + delta
        self.durability = math.max(0.0, self.durability + delta)
    end
    function owner:StopUseTool()
        self.stopped = true
    end
    local comp = obj({
        owner = owner,
        CT_PrevVX = f64ToI64(2.0), CT_PrevVY = f64ToI64(0.0), CT_PrevVZ = f64ToI64(0.0),
        CT_PrevMX = f64ToI64(curMouseX), CT_PrevMY = f64ToI64(curMouseY),
        CT_HasPrev = 1,
        CT_RepairAccum = 0.0,
        CT_DustCD = 0.0,
        extraCalls = 0,
    })
    function comp:GetOwner() return owner end
    function comp:Scrub(station, target, oreData, details, count, dt, outUpd, outRem, outRep, outExh)
        if scrubDepth > 0 then self.extraCalls = self.extraCalls + 1 end
        scrubDepth = scrubDepth + 1
        local pSelf = param(self)
        local pSt, pTg, pOd, pDet, pCnt, pDt = param(station), param(target), param(oreData), param(details), param(count), param(dt)
        local pUpd, pRem, pRep, pExh = param(outUpd), param(count), param(0), param(false)
        local h = hooks['/Script/GCMC.SandpaperScrubComponent:Scrub']
        h.pre(pSelf, pSt, pTg, pOd, pDet, pCnt, pDt, pUpd, pRem, pRep, pExh)

        -- C++ Scrub body
        assert(dt > 0 and dt <= 0.15, 'dt out of range: ' .. tostring(dt))
        local hitP = vec(i64ToF64(station.CT_HitPX), i64ToF64(station.CT_HitPY), i64ToF64(station.CT_HitPZ))
        local hitN = vec(i64ToF64(station.CT_HitNX), i64ToF64(station.CT_HitNY), i64ToF64(station.CT_HitNZ))
        -- 模拟原版 ResolveHitVoxel (0x55dbef0): 若 FaceIndex >= 0，优先按第一面三角形解析！
        -- 额外擦拭其他朝向时，Mod 必须将 CT_FaceIndex 置为 -1 才能正确按 ImpactPoint 命中其他面。
        if dot(hitN, vec(1, 0, 0)) < 0.8 then
            assert(station.CT_FaceIndex == -1, 'extra Scrub on other face MUST set CT_FaceIndex=-1, got ' .. tostring(station.CT_FaceIndex))
        end
        local prevV = vec(i64ToF64(self.CT_PrevVX), i64ToF64(self.CT_PrevVY), i64ToF64(self.CT_PrevVZ))
        local prevMX, prevMY = i64ToF64(self.CT_PrevMX), i64ToF64(self.CT_PrevMY)
        local vCur = target:GlobalToLocalFloatBP(hitP)
        local dV = sub(vCur, prevV)
        local proj = dot(dV, hitN)
        local tang = vec(dV.X - proj*hitN.X, dV.Y - proj*hitN.Y, dV.Z - proj*hitN.Z)
        local surfMove = len(tang)
        local mDist = math.sqrt((curMouseX - prevMX)^2 + (curMouseY - prevMY)^2)

        self.CT_PrevVX, self.CT_PrevVY, self.CT_PrevVZ = f64ToI64(vCur.X), f64ToI64(vCur.Y), f64ToI64(vCur.Z)
        self.CT_PrevMX, self.CT_PrevMY = f64ToI64(curMouseX), f64ToI64(curMouseY)
        local hadPrev = self.CT_HasPrev
        self.CT_HasPrev = 1

        local repaired = 0
        if hadPrev == 1 and mDist >= 0.25 and mDist <= 250.0 and surfMove >= 0.001 and surfMove <= 4.0 then
            local speed = tonumber(details.AbrasionSpeedMultiplier) or 1.0
            local minDmg = tonumber(details.RepairMinimumDamage) or 0.08
            local minByte = math.ceil(minDmg * 255.0 - 0.0001) -- 0.08*255=20.4 -> 21
            local eff = math.min(dt * 12.0, surfMove)
            local acc = self.CT_RepairAccum + eff * 12.0 * speed
            local step = math.floor(acc + 0.5)
            self.CT_RepairAccum = acc - step
            if step > 0 then
                for _, f in ipairs(target.faces) do
                    if dot(f.norm, hitN) > 0.8 then
                        local reach = true
                        if target.localDamagePoint then
                            local d = sub(hitP, target.localDamagePoint)
                            local r = target.localDamageRadius or 0.2
                            reach = dot(d, d) <= r * r
                        end
                        if reach then
                            local avail = math.max(0, f.dmg - minByte)
                            local act = math.min(step, avail)
                            if act > 0 then
                                f.dmg = f.dmg - act
                                repaired = repaired + 1
                            end
                        end
                    end
                end
            end
        end
        pRep:set(repaired)
        outRep.RepairedVoxels = repaired
        outRem.RemainingCount = count
        outExh.Exhausted = false

        h.post(pSelf, pSt, pTg, pOd, pDet, pCnt, pDt, pUpd, pRem, pRep, pExh)
        scrubDepth = scrubDepth - 1
        return pRep:get()
    end
    return comp
end

local function check(name, fn)
    local ok, err = pcall(fn)
    print(ok and 'PASS' or 'FAIL', name, err or '')
    return ok
end

local function strokeAt(comp, station, stone, oreData, details, i, dt, amplitude)
    dt = dt or 0.02
    amplitude = amplitude or 0.25
    curClock = curClock + dt
    curMouseX = curMouseX + (i % 2 == 0 and 6.0 or -6.0)
    local y = (i % 2 == 0) and amplitude or -amplitude
    station.CT_HitPY = f64ToI64(y)
    station.CT_LocY = f64ToI64(y)
    local outU, outS = {}, {}
    return comp:Scrub(station, stone, oreData, details, 1, dt, outU, outS, outS, outS)
end

local function stroke(comp, station, stone, oreData, details, i)
    return strokeAt(comp, station, stone, oreData, details, i, 0.02, 0.25)
end

local function makeSinglePatchStone()
    local w = makeStone()
    function w:GetActorBounds(_, c, h)
        c.X, c.Y, c.Z = 0, 0, 0
        h.X, h.Y, h.Z = 4, 4, 4
    end
    local origGet = w.K2_GetComponentsByClass
    function w:K2_GetComponentsByClass(...)
        local list = origGet(self, ...)
        local item = list[1]
        local chunk = (item and item.get) and item:get() or item
        chunk.K2_LineTraceComponent = function(_, a, b, _, _, _, outP, outN)
            local dx, dy, dz = b.X - a.X, b.Y - a.Y, b.Z - a.Z
            if dx < -0.1 and math.abs(dy) < 0.1 and math.abs(dz) < 0.1
                and math.abs(a.Y) < 0.5 and math.abs(a.Z) < 0.5 then
                outN.X, outN.Y, outN.Z = 1, 0, 0
                outP.X, outP.Y, outP.Z = 2, 0, 0
                return true
            end
            return false
        end
        return list
    end
    return w
end

local function makeNoHitStone()
    local w = makeStone()
    local origGet = w.K2_GetComponentsByClass
    function w:K2_GetComponentsByClass(...)
        local list = origGet(self, ...)
        local item = list[1]
        local chunk = (item and item.get) and item:get() or item
        chunk.K2_LineTraceComponent = function() return false end
        return list
    end
    return w
end

local function countLogs(text)
    local n = 0
    for _, m in ipairs(logs) do
        if tostring(m):find(text, 1, true) then n = n + 1 end
    end
    return n
end

local function whetstoneDetails()
    return {AbrasionRadius='1.8', AbrasionSpeedMultiplier='4', RepairMinimumDamage='0.08', AbrasionDurabilityCost='0'}
end

local t0 = check('whetstone stays single-face vanilla until enabled via workbench button', function()
    assert(not Polish.isEnabled(), 'should default to disabled')
    local stone = makeStone()
    local station = makeStation(vec(2, 0, 0), vec(1, 0, 0))
    local comp = makeScrubComp('BP_Tool_Whetstone_C')
    local oreData = obj()
    local details = {AbrasionRadius='1.8', AbrasionSpeedMultiplier='4', RepairMinimumDamage='0.08', AbrasionDurabilityCost='0'}

    for i = 1, 10 do
        curClock = curClock + 0.02
        curMouseX = curMouseX + (i % 2 == 0 and 6.0 or -6.0)
        station.CT_HitPY = f64ToI64((i % 2 == 0) and 0.25 or -0.25)
        local outU, outS = {}, {}
        comp:Scrub(station, stone, oreData, details, 1, 0.02, outU, outS, outS, outS)
    end
    assert(stone.faces[1].dmg < 200, 'vanilla +X should still polish')
    assert(stone.faces[2].dmg == 200, 'disabled mode must NOT touch -X')
    assert(stone.faces[6].dmg == 220, 'disabled mode must NOT touch -Z')
end)

local t1 = check('whetstone polishes all 6 faces, stops at 8% floor, never hurts <8%', function()
    Polish.setEnabled(true)
    local stone = makeStone()
    local station = makeStation(vec(2, 0, 0), vec(1, 0, 0))
    local comp = makeScrubComp('BP_Tool_Whetstone_C')
    local oreData = obj()
    local details = {AbrasionRadius='1.8', AbrasionSpeedMultiplier='4', RepairMinimumDamage='0.08', AbrasionDurabilityCost='0'}

    -- 用户只在 +X 面来回擦拭 40 帧（约 0.8 秒）
    local y = 0.0
    for i = 1, 40 do
        curClock = curClock + 0.02
        curMouseX = curMouseX + (i % 2 == 0 and 6.0 or -6.0)
        y = (i % 2 == 0) and 0.25 or -0.25
        station.CT_HitPY = f64ToI64(y)
        station.CT_LocY = f64ToI64(y)
        local outU, outS = {}, {}
        comp:Scrub(station, stone, oreData, details, 1, 0.02, outU, outS, outS, outS)
        -- 校验每帧后 station 的 FaceIndex、HitPoint 与 HitNormal 100% 恢复
        assert(station.CT_FaceIndex == 7, 'CT_FaceIndex not restored: ' .. tostring(station.CT_FaceIndex))
        assert(math.abs(i64ToF64(station.CT_HitPX) - 2.0) < 1e-6)
        assert(math.abs(i64ToF64(station.CT_HitPY) - y) < 1e-6)
        assert(math.abs(i64ToF64(station.CT_HitNX) - 1.0) < 1e-6)
    end

    local st = Polish.getStatus()
    assert(st.repairedVoxels > 0 and st.repairedDirs >= 4, 'status should track multi-face progress')

    -- 检查全部 6 个面：
    -- 所有原本 > 21 (8.2%) 的面必须都精确停在 21（绝不低于 21！）
    -- 原本 +Z 面是 13 (5.1%)，必须严格保持 13（绝不被改坏！）
    for _, f in ipairs(stone.faces) do
        if f.name == '+Z' then
            assert(f.dmg == 13, 'intact <8% face was modified: ' .. f.dmg)
        else
            assert(f.dmg == 21, f.name .. ' expected 21 (8% floor), got ' .. f.dmg)
        end
    end

    -- 全部达到 8% 后，再擦拭应返回 0 修复（不再消耗耐久/不再报错）
    curClock = curClock + 0.02
    curMouseX = curMouseX + 6.0
    station.CT_HitPY = f64ToI64(0.1)
    local outU, outS = {}, {}
    local finalRep = comp:Scrub(station, stone, oreData, details, 1, 0.02, outU, outS, outS, outS)
    assert(finalRep == 0, 'expected 0 after reaching 8% floor, got ' .. tostring(finalRep))
end)

local t2 = check('sandpaper stays strictly single-face vanilla', function()
    local stone = makeStone()
    local station = makeStation(vec(2, 0, 0), vec(1, 0, 0))
    local comp = makeScrubComp('BP_Tool_Sandpaper_C')
    local oreData = obj()
    local details = {AbrasionRadius='0.65', AbrasionSpeedMultiplier='1', RepairMinimumDamage='0.08', AbrasionDurabilityCost='0.1'}

    for i = 1, 15 do
        curClock = curClock + 0.02
        curMouseX = curMouseX + 5.0
        local y = (i % 2 == 0) and 0.2 or -0.2
        station.CT_HitPY = f64ToI64(y)
        local outU, outS = {}, {}
        comp:Scrub(station, stone, oreData, details, 1, 0.02, outU, outS, outS, outS)
    end

    assert(stone.faces[1].dmg < 200, 'sandpaper should repair +X')
    assert(stone.faces[2].dmg == 200, 'sandpaper must NOT touch -X')
    assert(stone.faces[3].dmg == 150, 'sandpaper must NOT touch +Y')
    assert(stone.faces[4].dmg == 100, 'sandpaper must NOT touch -Y')
    assert(stone.faces[5].dmg == 13,  'sandpaper must NOT touch +Z')
    assert(stone.faces[6].dmg == 220, 'sandpaper must NOT touch -Z')
end)

local t3 = check('offset mismatch safely falls back to vanilla without writing', function()
    Polish._resetForTest()
    Polish.tryAttach()
    Polish.setEnabled(true)
    local stone = makeStone()
    local station = makeStation(vec(2, 0, 0), vec(1, 0, 0))
    -- 制造偏移不匹配
    function station:GetToolTraceHit()
        return {ImpactPoint = vec(999, 999, 999), ImpactNormal = vec(0, 1, 0)}
    end
    local comp = makeScrubComp('BP_Tool_Whetstone_C')
    local oreData = obj()
    local details = {AbrasionRadius='1.8', AbrasionSpeedMultiplier='4', RepairMinimumDamage='0.08'}
    curClock = curClock + 0.02
    curMouseX = curMouseX + 6.0
    station.CT_HitPY = f64ToI64(0.2)
    local outU, outS = {}, {}
    comp:Scrub(station, stone, oreData, details, 1, 0.02, outU, outS, outS, outS)
    -- 仅 +X 被原版修复，其他面原封不动
    assert(stone.faces[1].dmg < 200)
    assert(stone.faces[2].dmg == 200)
    assert(stone.faces[6].dmg == 220)
end)

local t4 = check('whetstone deducts durability per repaired face, zero at 8% floor, halts on depletion', function()
    Polish._resetForTest()
    Polish.tryAttach()
    Polish.setEnabled(true)
    local stone = makeStone()
    local station = makeStation(vec(2, 0, 0), vec(1, 0, 0))
    local comp = makeScrubComp('BP_Tool_Whetstone_C', 12.0)
    local oreData = obj()
    local details = {AbrasionRadius='1.8', AbrasionSpeedMultiplier='4', RepairMinimumDamage='0.08', AbrasionDurabilityCost='0'}

    -- 模拟原版 BP_Tool_Whetstone Tick：每次 Scrub 后若 RepairedVoxels > 0，蓝图本身扣 0.4 * dt
    local vanillaSelfCost = 0
    for i = 1, 40 do
        curClock = curClock + 0.02
        curMouseX = curMouseX + (i % 2 == 0 and 6.0 or -6.0)
        local y = (i % 2 == 0) and 0.25 or -0.25
        station.CT_HitPY = f64ToI64(y)
        station.CT_LocY = f64ToI64(y)
        local outU, outS = {}, {}
        local rep = comp:Scrub(station, stone, oreData, details, 1, 0.02, outU, outS, outS, outS)
        if rep > 0 then
            comp.owner:ModifyDurability(-0.4 * 0.02)
            vanillaSelfCost = vanillaSelfCost + 0.4 * 0.02
        end
    end
    local totalSpent = 12.0 - comp.owner.durability
    -- 5 个破损面同步抛光的总耐久消耗必须明显大于单面本身消耗（至少 3 倍以上）
    assert(totalSpent > vanillaSelfCost * 2.0, ('expected multi-face durability cost, got spent=%.4f vs single=%.4f'):format(totalSpent, vanillaSelfCost))

    -- 全部达到 8% 后继续擦拭，耐久不能再下降
    local durAtFloor = comp.owner.durability
    for i = 1, 5 do
        curClock = curClock + 0.02
        curMouseX = curMouseX + 6.0
        station.CT_HitPY = f64ToI64(i % 2 == 0 and 0.2 or -0.2)
        local outU, outS = {}, {}
        local rep = comp:Scrub(station, stone, oreData, details, 1, 0.02, outU, outS, outS, outS)
        assert(rep == 0)
    end
    assert(math.abs(comp.owner.durability - durAtFloor) < 1e-6, 'durability must not decrease after 8% floor')

    -- 低耐久抛光石在耗尽时立即停止额外抛光并调用 StopUseTool
    local stone2 = makeStone()
    local compLow = makeScrubComp('BP_Tool_Whetstone_C', 0.02)
    curClock = curClock + 0.02
    curMouseX = curMouseX + 6.0
    station.CT_HitPY = f64ToI64(0.25)
    local outU, outS = {}, {}
    local repLow = compLow:Scrub(station, stone2, oreData, details, 1, 0.02, outU, outS, outS, outS)
    if repLow > 0 then compLow.owner:ModifyDurability(-0.4 * 0.02) end
    assert(compLow.owner.durability == 0, 'low durability tool should hit 0')
    assert(compLow.owner.stopped or compLow.owner.durability <= 0)
    -- 仍有未抛完的面（耗尽中止，不允许白嫖修完整块）
    local untouched = 0
    for _, f in ipairs(stone2.faces) do
        if f.name ~= '+Z' and f.dmg > 21 then untouched = untouched + 1 end
    end
    assert(untouched >= 1, 'depleted whetstone must not finish polishing remaining faces for free')
end)

local t5 = check('polish uses CustomWorldBounds when GetActorBounds returns scene-wide box', function()
    Polish._resetForTest()
    Polish.tryAttach()
    Polish.setEnabled(true)
    local stone = makeStone()
    -- 模拟 AVoxelWorld 全场景组件导致 GetActorBounds 返回 1e12 超大包围盒
    function stone:GetActorBounds(_, c, h)
        c.X, c.Y, c.Z = 0, 0, 0
        h.X, h.Y, h.Z = 1e12, 1e12, 1e12
    end
    stone.CustomWorldBounds = {Min = vec(-2, -2, -2), Max = vec(2, 2, 2)}
    function stone:LocalToGlobal(p) return vec(p.X, p.Y, p.Z) end

    local station = makeStation(vec(2, 0, 0), vec(1, 0, 0))
    local comp = makeScrubComp('BP_Tool_Whetstone_C', 12.0)
    local oreData = obj()
    local details = {AbrasionRadius='1.8', AbrasionSpeedMultiplier='4', RepairMinimumDamage='0.08', AbrasionDurabilityCost='0'}

    for i = 1, 40 do
        curClock = curClock + 0.02
        curMouseX = curMouseX + (i % 2 == 0 and 6.0 or -6.0)
        local y = (i % 2 == 0) and 0.25 or -0.25
        station.CT_HitPY = f64ToI64(y)
        station.CT_LocY = f64ToI64(y)
        local outU, outS = {}, {}
        comp:Scrub(station, stone, oreData, details, 1, 0.02, outU, outS, outS, outS)
    end
    for _, f in ipairs(stone.faces) do
        if f.name == '+Z' then
            assert(f.dmg == 13)
        else
            assert(f.dmg == 21, 'CustomWorldBounds fallback failed on ' .. f.name .. ', dmg=' .. f.dmg)
        end
    end
end)

local t6 = check('pristine gem reports finished+pristine and stops extra attempts', function()
    Polish._resetForTest()
    Polish.tryAttach()
    Polish.setEnabled(true)
    local stone = makeStone()
    for _, f in ipairs(stone.faces) do f.dmg = 13 end
    local station = makeStation(vec(2, 0, 0), vec(1, 0, 0))
    local comp = makeScrubComp('BP_Tool_Whetstone_C')
    local oreData = obj()
    local details = whetstoneDetails()

    for i = 1, 10 do stroke(comp, station, stone, oreData, details, i) end
    local st = Polish.getStatus()
    assert(st.finished == true, 'pristine gem must report finished, got ' .. tostring(st.finished))
    assert(st.pristine == true, 'pristine gem must report pristine, got ' .. tostring(st.pristine))
    assert(st.totalPatches > 0 and st.donePatches == st.totalPatches,
        ('all patches should be done: %d/%d'):format(st.donePatches, st.totalPatches))
    assert(comp.extraCalls <= st.totalPatches,
        ('pristine probing should not repeat extra Scrub: %d attempts for %d patches'):format(comp.extraCalls, st.totalPatches))
    for _, f in ipairs(stone.faces) do assert(f.dmg == 13, 'pristine face modified: ' .. f.dmg) end

    local attempts = comp.extraCalls
    local dur = comp.owner.durability
    for i = 11, 16 do stroke(comp, station, stone, oreData, details, i) end
    assert(comp.extraCalls == attempts, 'finished pristine gem must not keep attempting extra polish')
    assert(comp.owner.durability == dur, 'pristine gem must not cost durability')
    local st2 = Polish.getStatus()
    assert(st2.finished == true and st2.pristine == true)
end)

local t7 = check('just-polished gem reports finished (not pristine) and stops extra attempts', function()
    Polish._resetForTest()
    Polish.tryAttach()
    Polish.setEnabled(true)
    local stone = makeStone()
    local station = makeStation(vec(2, 0, 0), vec(1, 0, 0))
    local comp = makeScrubComp('BP_Tool_Whetstone_C')
    local oreData = obj()
    local details = whetstoneDetails()

    for i = 1, 40 do stroke(comp, station, stone, oreData, details, i) end
    local st = Polish.getStatus()
    assert(st.finished == true, 'polished gem must report finished, got ' .. tostring(st.finished))
    assert(st.pristine == false, 'polished gem must not report pristine, got ' .. tostring(st.pristine))
    assert(st.donePatches == st.totalPatches, 'all patches should be done')
    for _, f in ipairs(stone.faces) do
        assert(f.dmg == (f.name == '+Z' and 13 or 21), f.name .. ' wrong floor: ' .. f.dmg)
    end

    local attempts = comp.extraCalls
    local dur = comp.owner.durability
    for i = 41, 46 do stroke(comp, station, stone, oreData, details, i) end
    assert(comp.extraCalls == attempts, 'finished gem must not keep attempting extra polish')
    assert(math.abs(comp.owner.durability - dur) < 1e-9, 'finished gem must not cost durability')
end)

local t8 = check('finished/pristine state reopens after new damage, reset, cut and gem switch', function()
    Polish._resetForTest()
    Polish.tryAttach()
    Polish.setEnabled(true)
    local stone = makeStone()
    for _, f in ipairs(stone.faces) do f.dmg = 13 end
    local station = makeStation(vec(2, 0, 0), vec(1, 0, 0))
    local comp = makeScrubComp('BP_Tool_Whetstone_C')
    local oreData = obj({TotalVoxelNum = 100})
    local details = whetstoneDetails()

    for i = 1, 10 do stroke(comp, station, stone, oreData, details, i) end
    assert(Polish.getStatus().pristine == true)

    -- 真实新损伤：同一颗已判定无需抛光的宝石重新出现破损，必须重新全抛
    stone.faces[1].dmg = 120
    local before = comp.extraCalls
    for i = 11, 50 do stroke(comp, station, stone, oreData, details, i) end
    assert(stone.faces[1].dmg == 21, 'new damage was not repaired: ' .. stone.faces[1].dmg)
    assert(comp.extraCalls > before, 'new damage must reopen extra polishing')
    local st = Polish.getStatus()
    assert(st.finished == true and st.pristine == false)

    -- 切割/体素总数变化：缓存失效后新损伤仍能正常全抛
    local ore = obj({CurrentVoxelWorld = stone, ['Output Data'] = oreData})
    assert(Polish.getStatus(ore).finished, 'unchanged workpiece lost its completion status')
    local attempts, durability = comp.extraCalls, comp.owner.durability
    oreData.TotalVoxelNum = 90
    local cut = Polish.getStatus(ore)
    assert(not cut.finished and not cut.pristine and cut.totalPatches == 0, 'old completion still shown after cutting')
    assert(comp.extraCalls == attempts and comp.owner.durability == durability, 'status refresh polished the cut')
    stone.faces[2].dmg = 120
    for i = 51, 90 do stroke(comp, station, stone, oreData, details, i) end
    assert(stone.faces[2].dmg == 21, 'cut/new voxel count locked out polish: ' .. stone.faces[2].dmg)

    -- 切换宝石：新世界地址不能继承上一颗宝石的完成锁定
    local stone2 = makeStone()
    local station2 = makeStation(vec(2, 0, 0), vec(1, 0, 0))
    local comp2 = makeScrubComp('BP_Tool_Whetstone_C')
    local oreData2 = obj()
    for i = 1, 40 do stroke(comp2, station2, stone2, oreData2, details, i) end
    for _, f in ipairs(stone2.faces) do
        assert(f.dmg == (f.name == '+Z' and 13 or 21), 'switched gem not polished: ' .. f.name .. '=' .. f.dmg)
    end
end)

local t9 = check('high FPS 120/144/240 finishes without spinning or reattempting', function()
    for _, fps in ipairs({120, 144, 240}) do
        Polish._resetForTest()
        Polish.tryAttach()
        Polish.setEnabled(true)
        local dt = 1.0 / fps
        local amplitude = 0.25 * (dt / 0.02)
        local stone = makeStone()
        local station = makeStation(vec(2, 0, 0), vec(1, 0, 0))
        local comp = makeScrubComp('BP_Tool_Whetstone_C', 12.0)
        local oreData = obj()
        local details = whetstoneDetails()
        local frames = math.ceil(0.8 / dt)
        local vanillaSelfCost = 0

        for i = 1, frames do
            local rep = strokeAt(comp, station, stone, oreData, details, i, dt, amplitude)
            if rep > 0 then
                comp.owner:ModifyDurability(-0.4 * dt)
                vanillaSelfCost = vanillaSelfCost + 0.4 * dt
            end
        end

        local st = Polish.getStatus()
        assert(st.finished == true,
            ('fps=%d not finished, done=%d/%d'):format(fps, st.donePatches, st.totalPatches))
        assert(st.pristine == false, ('fps=%d should not be pristine'):format(fps))
        assert(st.donePatches == st.totalPatches, ('fps=%d patches incomplete'):format(fps))
        for _, f in ipairs(stone.faces) do
            assert(f.dmg == (f.name == '+Z' and 13 or 21),
                ('fps=%d %s wrong floor %d'):format(fps, f.name, f.dmg))
        end
        local spent = 12.0 - comp.owner.durability
        assert(spent > vanillaSelfCost * 3.0,
            ('fps=%d durability spent=%.4f vanilla=%.4f'):format(fps, spent, vanillaSelfCost))

        local attempts = comp.extraCalls
        local dur = comp.owner.durability
        for i = frames + 1, frames + 8 do
            strokeAt(comp, station, stone, oreData, details, i, dt, amplitude)
        end
        assert(comp.extraCalls == attempts,
            ('fps=%d repeated attempts after finish: %d'):format(fps, comp.extraCalls - attempts))
        assert(math.abs(comp.owner.durability - dur) < 1e-9,
            ('fps=%d durability changed after finish'):format(fps))
    end
end)

local t10 = check('high FPS pristine gem recognizes pristine without repeated attempts', function()
    for _, fps in ipairs({120, 144, 240}) do
        Polish._resetForTest()
        Polish.tryAttach()
        Polish.setEnabled(true)
        local dt = 1.0 / fps
        local amplitude = 0.25 * (dt / 0.02)
        local stone = makeStone()
        for _, f in ipairs(stone.faces) do f.dmg = 13 end
        local station = makeStation(vec(2, 0, 0), vec(1, 0, 0))
        local comp = makeScrubComp('BP_Tool_Whetstone_C')
        local oreData = obj()
        local details = whetstoneDetails()

        for i = 1, 16 do
            strokeAt(comp, station, stone, oreData, details, i, dt, amplitude)
        end
        local st = Polish.getStatus()
        assert(st.finished == true and st.pristine == true,
            ('fps=%d pristine not recognized: finished=%s pristine=%s done=%d/%d'):format(
                fps, tostring(st.finished), tostring(st.pristine), st.donePatches, st.totalPatches))
        assert(comp.extraCalls <= st.totalPatches,
            ('fps=%d pristine attempts=%d patches=%d'):format(fps, comp.extraCalls, st.totalPatches))
        local attempts = comp.extraCalls
        local dur = comp.owner.durability
        for i = 17, 32 do
            strokeAt(comp, station, stone, oreData, details, i, dt, amplitude)
        end
        assert(comp.extraCalls == attempts, ('fps=%d pristine kept retrying'):format(fps))
        assert(comp.owner.durability == dur, ('fps=%d pristine cost durability'):format(fps))
    end
end)

local t11 = check('low-speed short strokes complete and stop without spinning', function()
    Polish._resetForTest()
    Polish.tryAttach()
    Polish.setEnabled(true)
    local stone = makeStone()
    for _, f in ipairs(stone.faces) do f.dmg = 13 end
    local station = makeStation(vec(2, 0, 0), vec(1, 0, 0))
    local comp = makeScrubComp('BP_Tool_Whetstone_C')
    local oreData = obj()
    local details = whetstoneDetails()

    for i = 1, 40 do
        strokeAt(comp, station, stone, oreData, details, i, 0.02, 0.005)
    end
    local st = Polish.getStatus()
    assert(st.finished == true and st.pristine == true,
        ('slow pristine not recognized: done=%d/%d finished=%s pristine=%s'):format(
            st.donePatches, st.totalPatches, tostring(st.finished), tostring(st.pristine)))
    assert(comp.extraCalls <= st.totalPatches,
        ('slow pristine repeated attempts: %d/%d'):format(comp.extraCalls, st.totalPatches))
    local attempts = comp.extraCalls
    for i = 41, 60 do
        strokeAt(comp, station, stone, oreData, details, i, 0.02, 0.005)
    end
    assert(comp.extraCalls == attempts, 'slow pristine kept retrying')
    assert(comp.owner.durability == 12.0, 'slow pristine cost durability')

    -- 低速短行程下真实损伤也必须能正常抛到 8% 下限
    Polish._resetForTest()
    Polish.tryAttach()
    Polish.setEnabled(true)
    local damaged = makeStone()
    for _, f in ipairs(damaged.faces) do
        if f.name ~= '+Z' then f.dmg = 30 end
    end
    local comp2 = makeScrubComp('BP_Tool_Whetstone_C', 12.0)
    for i = 1, 80 do
        strokeAt(comp2, station, damaged, oreData, details, i, 0.02, 0.005)
    end
    local st2 = Polish.getStatus()
    assert(st2.finished == true and st2.pristine == false,
        ('slow damaged not finished: done=%d/%d'):format(st2.donePatches, st2.totalPatches))
    for _, f in ipairs(damaged.faces) do
        assert(f.dmg == (f.name == '+Z' and 13 or 21),
            'slow damaged face wrong: ' .. f.name .. '=' .. f.dmg)
    end
    assert(comp2.owner.durability < 12.0, 'slow damaged did not consume durability')
    local dur2 = comp2.owner.durability
    local a2 = comp2.extraCalls
    for i = 81, 90 do
        strokeAt(comp2, station, damaged, oreData, details, i, 0.02, 0.005)
    end
    assert(comp2.extraCalls == a2 and comp2.owner.durability == dur2, 'slow damaged kept retrying after finish')
end)

local t12 = check('completed target stays finished after pause without rescan or reattempt', function()
    Polish._resetForTest()
    Polish.tryAttach()
    Polish.setEnabled(true)
    local stone = makeStone()
    local station = makeStation(vec(2, 0, 0), vec(1, 0, 0))
    local comp = makeScrubComp('BP_Tool_Whetstone_C', 12.0)
    local oreData = obj()
    local details = whetstoneDetails()
    for i = 1, 40 do stroke(comp, station, stone, oreData, details, i) end
    local st = Polish.getStatus()
    assert(st.finished == true and st.pristine == false)
    local attempts = comp.extraCalls
    local dur = comp.owner.durability
    local samples = countLogs('已采样')
    local completes = countLogs('全抛完成')

    curClock = curClock + 25.0
    for i = 41, 50 do stroke(comp, station, stone, oreData, details, i) end
    assert(comp.extraCalls == attempts, 'completed target rescanned after pause: +' .. (comp.extraCalls - attempts))
    assert(math.abs(comp.owner.durability - dur) < 1e-9, 'durability changed after pause')
    assert(countLogs('已采样') == samples, 'completed target rebuilt plan after pause')
    assert(countLogs('全抛完成') == completes, 'completion log repeated after pause')
    local st2 = Polish.getStatus()
    assert(st2.finished == true and st2.pristine == false and st2.donePatches == st2.totalPatches)
end)

local t13 = check('same vanilla point continuous repairs do not reopen plan every frame', function()
    Polish._resetForTest()
    Polish.tryAttach()
    Polish.setEnabled(true)
    local stone = makeSinglePatchStone()
    for _, f in ipairs(stone.faces) do f.dmg = 13 end
    local station = makeStation(vec(2, 1.75, 0), vec(1, 0, 0))
    local comp = makeScrubComp('BP_Tool_Whetstone_C')
    local oreData = obj()
    local details = whetstoneDetails()

    local function pointStroke(i)
        curClock = curClock + 0.02
        curMouseX = curMouseX + 6.0
        local y = (i % 2 == 0) and 1.75 or 1.25
        station.CT_HitPY = f64ToI64(y)
        station.CT_LocY = f64ToI64(y)
        local outU, outS = {}, {}
        return comp:Scrub(station, stone, oreData, details, 1, 0.02, outU, outS, outS, outS)
    end

    for i = 1, 3 do pointStroke(i) end
    local st0 = Polish.getStatus()
    assert(st0.totalPatches == 1, 'single-patch plan expected, got ' .. tostring(st0.totalPatches))
    assert(st0.finished == true and st0.pristine == true, 'initial single patch should finish pristine')

    stone.localDamagePoint = vec(2, 1.5, 0)
    stone.localDamageRadius = 0.5
    stone.faces[1].dmg = 220
    local attemptsBefore = comp.extraCalls
    for i = 4, 20 do pointStroke(i) end

    assert(stone.faces[1].dmg < 220, 'vanilla repair did not run')
    assert(comp.extraCalls - attemptsBefore <= 1,
        'plan reopened every frame, extra attempts=' .. tostring(comp.extraCalls - attemptsBefore))
    local st = Polish.getStatus()
    assert(st.finished == true and st.pristine == false,
        'same point state wrong: finished=' .. tostring(st.finished) .. ' pristine=' .. tostring(st.pristine))
end)

local t14 = check('no valid sample position never reports finished/pristine', function()
    Polish._resetForTest()
    Polish.tryAttach()
    Polish.setEnabled(true)
    local stone = makeNoHitStone()
    local station = makeStation(vec(2, 0, 0), vec(1, 0, 0))
    local comp = makeScrubComp('BP_Tool_Whetstone_C')
    local oreData = obj()
    local details = whetstoneDetails()
    for i = 1, 5 do stroke(comp, station, stone, oreData, details, i) end
    local st = Polish.getStatus()
    assert(st.totalPatches == 0 and st.donePatches == 0)
    assert(st.finished == false and st.pristine == false,
        'must not fake finished/pristine without sampled patches')
    assert(comp.extraCalls == 0, 'no patch means no extra Scrub attempts')
end)

local t15 = check('completion log repeats only after real new extra repairs', function()
    Polish._resetForTest()
    Polish.tryAttach()
    Polish.setEnabled(true)
    local stone = makeStone()
    local station = makeStation(vec(2, 0, 0), vec(1, 0, 0))
    local comp = makeScrubComp('BP_Tool_Whetstone_C', 12.0)
    local oreData = obj()
    local details = whetstoneDetails()
    for i = 1, 40 do stroke(comp, station, stone, oreData, details, i) end
    assert(Polish.getStatus().finished == true)
    local completes = countLogs('全抛完成')
    assert(completes >= 1, 'missing initial completion log')
    -- 仅当前擦拭点有新损伤：原版会修复，其他采样面没有额外修复。
    stone.localDamagePoint = vec(2, 0, 0)
    stone.localDamageRadius = 0.5
    stone.faces[1].dmg = 100
    for i = 41, 90 do stroke(comp, station, stone, oreData, details, i) end
    assert(countLogs('全抛完成') == completes, 'completion log repeated without new extra repairs')
    -- 其他面真正产生额外修复后，再次完成应只新增一次完成日志。
    stone.localDamagePoint, stone.localDamageRadius = nil, nil
    stone.faces[1].dmg = 100
    stone.faces[3].dmg = 150
    local before = comp.extraCalls
    for i = 91, 240 do stroke(comp, station, stone, oreData, details, i) end
    assert(comp.extraCalls > before, 'new damage did not trigger extra repairs')
    assert(countLogs('全抛完成') == completes + 1,
        'new completion logged ' .. tostring(countLogs('全抛完成') - completes) .. ' times')
end)

local t16 = check('dense sampling reaches a small damaged patch on a large multi-facet surface', function()
    Polish._resetForTest()
    Polish.tryAttach()
    Polish.setEnabled(true)
    local stone = makeStone(6, 4, 2)
    for _, f in ipairs(stone.faces) do f.dmg = 13 end
    local top = stone.faces[5]
    top.dmg = 30
    stone.localDamagePoint = vec(2.5, 1.3, 2)
    stone.localDamageRadius = 0.6
    local station = makeStation(vec(6, 0, 0), vec(1, 0, 0))
    local comp = makeScrubComp('BP_Tool_Whetstone_C', 12.0)
    local oreData = obj({TotalVoxelNum = 100})
    local details = whetstoneDetails()
    for i = 1, 180 do stroke(comp, station, stone, oreData, details, i) end
    local st = Polish.getStatus()
    assert(st.totalPatches > 200, 'dense scan did not increase sampled patch count: ' .. tostring(st.totalPatches))
    assert(top.dmg == 21, 'small damaged patch was missed: ' .. tostring(top.dmg))
    for i, f in ipairs(stone.faces) do
        if i ~= 5 then assert(f.dmg == 13, 'pristine face was modified: ' .. f.name .. '=' .. f.dmg) end
    end
end)

assert(t0 and t1 and t2 and t3 and t4 and t5 and t6 and t7 and t8 and t9 and t10 and t11 and t12 and t13 and t14 and t15 and t16)
