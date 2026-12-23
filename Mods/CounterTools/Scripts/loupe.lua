local M = {frameBudget=0.003}
local SCAN_STEPS = 256
local loggedColor

local function valid(o) return o and o:IsValid() end

-- FVoxelIntBox 的 Max 不包含在盒内；四周各留一格，六邻接不会跨行。
local function gridFor(world, minerals)
    local bounds = world.CustomWorldBounds
    if not bounds then return end
    local a, b = bounds.Min, bounds.Max
    if not a or not b then return end
    local w, h, d = b.X-a.X, b.Y-a.Y, b.Z-a.Z
    if w <= 0 or h <= 0 or d <= 0 then return end
    local row, plane = w+2, (w+2)*(h+2)
    return {
        world=world, tools=StaticFindObject('/Script/Voxel.Default__VoxelDataTools'),
        minerals=minerals, voxelLib=StaticFindObject('/Script/Voxel.Default__VoxelBlueprintLibrary'),
        x=a.X-1, y=a.Y-1, z=a.Z-1, w=w, h=h, d=d, row=row, plane=plane,
        offsets={1,-1,row,-row,plane,-plane}, cells={}, materials={}, colors={},
    }
end

local function toIndex(v)
    if type(v) == 'number' then return v end
    if v == nil then return nil end
    if type(v) == 'table' or type(v) == 'userdata' then
        if v.get then
            local ok, inner = pcall(function() return v:get() end)
            if ok and inner ~= nil and inner ~= v then return toIndex(inner) end
        end
        if v.ToString then
            local ok, text = pcall(function() return v:ToString() end)
            if ok then return tonumber(text) end
        end
    end
    return tonumber(tostring(v))
end

local function packedColor(c)
    if not c then return nil end
    local r,g,b,a = c.R,c.G,c.B,c.A
    if type(r) ~= 'number' or type(g) ~= 'number' or type(b) ~= 'number' or type(a) ~= 'number' then return nil end
    local function channel(v)
        v = math.max(0,math.min(1,v))
        return math.floor(v*255+0.5)
    end
    return ((channel(r)*256+channel(g))*256+channel(b))*256+channel(a)
end

local function colorChannel(key,index)
    return (key >> (index*8)) & 255
end

local function closeChannel(a,b)
    if math.abs(a-b) <= 4 then return true end
    local x,y = a/255, b/255
    local function toSrgb(v)
        return v <= 0.0031308 and v*12.92 or 1.055*v^(1/2.4)-0.055
    end
    local function toLinear(v)
        return v <= 0.04045 and v/12.92 or ((v+0.055)/1.055)^2.4
    end
    return math.abs(toSrgb(x)-y) <= 0.02 or math.abs(toLinear(x)-y) <= 0.02
end

local function nearColor(a,b)
    for i=0,3 do
        if not closeChannel(colorChannel(a,i),colorChannel(b,i)) then return false end
    end
    return true
end

local function materialColor(lib,material)
    if not lib or not lib.GetColor or material == nil then return nil end
    local ok, c = pcall(function() return lib:GetColor(material) end)
    return ok and packedColor(c) or nil
end

local function asString(v)
    if type(v) == 'string' then return v end
    if v == nil then return nil end
    if type(v) == 'table' or type(v) == 'userdata' then
        local ok, text = pcall(function() return v:ToString() end)
        if ok and type(text) == 'string' then return text end
        if v.get then
            local okGet, inner = pcall(function() return v:get() end)
            if okGet and inner ~= nil and inner ~= v then return asString(inner) end
        end
    end
    return tostring(v)
end

local function expectedColor(g,expectedName)
    g.expectedColors = g.expectedColors or {}
    local cached = g.expectedColors[expectedName]
    if cached ~= nil then return cached or nil end
    local ok, key = pcall(function()
        local row = g.minerals:FindRow(expectedName)
        return row and packedColor(row.Color)
    end)
    if not ok then key = nil end
    g.expectedColors[expectedName] = key or false
    return key or nil
end

local function materialName(g,index)
    if index == nil then return nil end
    if not g.rowNames then
        local ok, rows = pcall(function() return g.minerals:GetRowNames() end)
        if ok and rows ~= nil then g.rowNames = rows end
    end
    if not g.rowNames then return nil end
    g.namesByIndex = g.namesByIndex or {}
    local name = g.namesByIndex[index]
    if name == nil then
        -- 行名数组从 1 开始，索引从 0 开始。
        local ok, raw = pcall(function() return g.rowNames[index + 1] end)
        name = ok and asString(raw) or false
        g.namesByIndex[index] = name
    end
    return name or nil
end

-- 连续分组有时会包含外层包裹矿物的表面体素；必须以该体素的实际矿物材质为准。
local function cellMaterialMatches(g,k,expectedName)
    local name = g.materials[k]
    if name ~= nil then return name == expectedName end
    -- 索引不可用时，仍须有体素材质颜色才能核对。
    local actual = g.colors[k]
    if actual == nil then return false end
    local expected = expectedColor(g,expectedName)
    if expected == nil then return false end
    if not loggedColor then
        loggedColor = true
        print('[CounterTools] 放大镜：矿物索引不可用，改用颜色核对表面材质\n')
    end
    return nearColor(actual,expected)
end

local function index(g,p)
    return (p.Z-g.z)*g.plane + (p.Y-g.y)*g.row + (p.X-g.x)
end

local SOLID, AIR, VISITING, SEALED, OPEN, OUTSIDE = 1, 2, 3, 4, 5, 6

-- 只读取候选宝石附近及空气连通路径上的小块，按实际回传坐标缓存密度。
local function cell(g,k)
    local known = g.cells[k]
    if known then return known end
    local x, y, z = k%g.row, (k%g.plane)//g.row, k//g.plane
    if x<1 or x>g.w or y<1 or y>g.h or z<1 or z>g.d then return OUTSIDE end
    local x0,y0,z0 = x-(x-1)%4, y-(y-1)%4, z-(z-1)%4
    local points, out = {}, {}
    for iz=z0,math.min(g.d,z0+3) do
        for iy=y0,math.min(g.h,y0+3) do
            for ix=x0,math.min(g.w,x0+3) do
                points[#points+1] = {X=g.x+ix,Y=g.y+iy,Z=g.z+iz}
            end
        end
    end
    g.tools:GetVoxelsValueAndMaterial(out, g.world, points)
    assert(#out == #points, '放大镜：矿石密度读数不完整')
    -- 函数出参里的元素要解包；分组和坐标是属性数组，下标直接返回结构体。
    for i=1,#out do
        local v = out[i]:get()
        local k2 = index(g,v.Position)
        if v.Value <= 0 then
            g.cells[k2] = SOLID
            if g.minerals then
                local idx
                if g.voxelLib and g.voxelLib.GetSingleIndex and v.Material ~= nil then
                    local ok, value = pcall(function() return g.voxelLib:GetSingleIndex(v.Material) end)
                    if ok then idx = toIndex(value) end
                end
                local name = materialName(g,idx)
                if name then
                    g.materials[k2] = name
                else
                    g.colors[k2] = materialColor(g.voxelLib,v.Material)
                end
            end
        else
            g.cells[k2] = AIR
        end
    end
    return assert(g.cells[k], '放大镜：坐标读数缺失')
end

-- 空气必须与矿石外部相通。按面相邻，不穿过只在棱角接触的密封石壁。
local function walkAir(g)
    local walk = g.walk
    local stack = walk.stack
    local top = stack[#stack]
    local result = SEALED
    for _,offset in ipairs(g.offsets) do
        local k = top+offset
        local v = cell(g,k)
        if v == OUTSIDE or v == OPEN then
            result = OPEN
            break
        elseif v == AIR then
            g.cells[k] = VISITING
            stack[#stack+1] = k
            walk.seen[#walk.seen+1] = k
            return
        end
    end
    stack[#stack] = nil
    if result == OPEN or #stack == 0 then
        for _,k in ipairs(walk.seen) do g.cells[k] = result end
        g.walk = nil
    end
end

-- 视线方向用 X/Y、Y/Z、Z/X 三个比值表示，三者相乘为 1。
-- 排除仅擦过棱角的零宽方向，避免同一乘积换序计算时被当成一条缝。
local function hasWidth(al,bl,cl,ah,bh,ch)
    return al*bl*cl < 1-1e-10 and ah*bh*ch > 1+1e-10
end

-- 若先穿过 X 面，方向必须同时满足 X/Y > x/y、Z/X < z/x。
local function crossFirst(x,y,z,al,bl,cl,ah,bh,ch)
    al, ch = math.max(al,x/y), math.min(ch,z/x)
    if al < ah and cl < ch and hasWidth(al,bl,cl,ah,bh,ch) then return al,ch end
end

-- 岩石投影覆盖的比值区间为 [(x-1)/y, x/(y-1)]。只留下投影两侧的方向。
local function excludeShadow(stack,cone,i,x,y)
    local lo,hi = math.max(0,x-1)/y, y>1 and x/(y-1) or math.huge
    if cone[i] < lo then
        local left = {table.unpack(cone)}
        left[i+3], cone[i] = lo, lo
        stack[#stack+1] = left
    end
    if cone[i+3] > hi then
        local right = {table.unpack(cone)}
        right[i], cone[i+3] = hi, hi
        stack[#stack+1] = right
    end
end

-- 每次沿一条可行的直线走到第一处遮挡，一次排除被这格岩石挡住的所有视线。
local function trace(g,k,cone)
    local al,bl,cl,ah,bh,ch,dx,dy,dz = table.unpack(cone)
    if not hasWidth(al,bl,cl,ah,bh,ch) then return end
    local x,y,z = 1,cone[10],cone[11]
    while true do
        local lo,hi = crossFirst(x,y,z,al,bl,cl,ah,bh,ch)
        if lo then
            al,ch = lo,hi
            x,k = x+1,k+dx
        else
            lo,hi = crossFirst(y,z,x,bl,cl,al,bh,ch,ah)
            if lo then
                bl,ah = lo,hi
                y,k = y+1,k+dy
            else
                z,k = z+1,k+dz
            end
        end
        local v = cell(g,k)
        if v == OUTSIDE then return true end
        if v == SOLID or v == SEALED then
            excludeShadow(g.sight,cone,1,x,y)
            excludeShadow(g.sight,cone,2,y,z)
            excludeShadow(g.sight,cone,3,z,x)
            return
        end
    end
end

-- 先查面中心；中心被遮挡时，再从面内四角寻找有宽度的直线视野。
local function addOrigin(g,face,y,z)
    local offsets,inf = g.offsets,math.huge
    local u,v = offsets[(face+1)%6+1],offsets[(face+3)%6+1]
    for i=-1,1,2 do for j=-1,1,2 do
        g.sight[#g.sight+1] = {0,0,0,inf,inf,inf,offsets[face],i*u,j*v,0.5-i*y,0.5-j*z}
    end end
end

local function lineOfSight(g,n,face)
    if not g.sight then
        g.sight,g.edges = {},false
        addOrigin(g,face,0,0)
    end
    for i=1,5 do
        if trace(g,n,table.remove(g.sight)) then g.sight = nil; return true end
        if #g.sight == 0 then
            if g.edges then g.sight = nil; return false end
            g.edges = true
            for y=-1,1,2 do for z=-1,1,2 do addOrigin(g,face,y*0.375,z*0.375) end end
        end
        if os.clock() >= g.deadline then return end
    end
end

local function exposed(g,k,expectedName)
    if cell(g,k) ~= SOLID then return false end
    g.solid = true
    if not cellMaterialMatches(g,k,expectedName) then return false end
    g.matched = true
    for face=g.face or 1,6 do
        local n = k+g.offsets[face]
        local v = cell(g,n)
        if v == OUTSIDE then g.face = nil; return true end
        if v == OPEN then
            g.open = true
            local visible = lineOfSight(g,n,face)
            if visible == nil then g.face = face; return nil end
            if visible then g.face = nil; return true end
        elseif v == AIR then
            g.air = true
            g.face = face
            g.cells[n] = VISITING
            g.walk = {stack={n},seen={n}}
            return nil
        end
    end
    g.face = nil
    return false
end

function M.manualContact(world,point)
    local g = gridFor(world)
    if not g then return '边界未就绪' end
    local k = index(g,point)
    if cell(g,k) ~= SOLID then return '非实心' end
    for _,offset in ipairs(g.offsets) do
        if cell(g,k+offset) ~= SOLID then return '邻接空气' end
    end
    return '六面均实心'
end

function M.start(ore,minerals,lens)
    local job = {ore=ore, minerals=minerals, lens=lens, identified=0, group=1, cursor=1}
    local world, data = ore.CurrentVoxelWorld, ore['Output Data']
    if ore.Calculating or not valid(world) or not valid(data) or not world:IsCreated() then
        job.skipped = true
        return job
    end
    job.worldId, job.dataId = world:GetAddress(), data:GetAddress()
    job.total = data.TotalVoxelNum
    job.voxel = StaticFindObject('/Script/Voxel.Default__VoxelGCMC')
    job.groups = #data.ContinuousMineralVoxelGroups
    if job.groups == 0 then job.skipped = true end
    job.game = StaticFindObject('/Script/Engine.Default__GameplayStatics')
    return job
end

-- BP_Monocle.StartObserve 按 MineralQuality 选择基础时长，再应用鉴定速度。
local duration = {[0]=0.4, 0.4, 0.4, 0.6, 1.1, 1.5, 2.5}
local function observe(job,info,target)
    local base = assert(duration[info.MineralQuality], '放大镜：未知矿物品质')
    local talent = StaticFindObject('/Script/GCMC.Default__TalentTreeLibrary')
    local seconds = talent:ScaleDurationBySpeedAttribute(job.lens, base, FName('IdentifySpeed'), 0.7)
    target.finish = job.game:GetTimeSeconds(job.lens)+seconds
    job.observing = target
end

local function isMineral(job,group)
    local name = group.MineralIdentificationInfo.MineralName:ToString()
    -- 原版镜片也能鉴定 GemRank 为 0 的露头；Empty 是矿物表的空材质。
    if name == 'Empty' or name == 'None' then return false end
    assert(job.minerals:FindRow(name), '放大镜：未找到矿物表行')
    return true
end

-- 只在提交的这一刻借用镜片。结构体是原位引用，保存字段值才能还原手动目标。
local function identify(job,data,p,info)
    local lens = job.lens
    local oldOre = lens.TraceVoxelWorldCtl
    local pos, current = lens.CurrentPosition, lens.CurrentIdentification
    local oldPos = {X=pos.X, Y=pos.Y, Z=pos.Z}
    local oldInfo = {
        MineralName=FName(current.MineralName:ToString()),
        MineralQuality=current.MineralQuality,
        bAnomalyVariant=current.bAnomalyVariant,
    }
    local ok, err = pcall(function()
        assert(lens.OnComplete_B2BD0E944782159759875B9CC8CEC324, '放大镜：找不到原版鉴定事件')
        lens.TraceVoxelWorldCtl = job.ore
        lens.CurrentPosition = p
        lens.CurrentIdentification = info
        -- 完成事件在标记失败时仍会触发图鉴和异常。先让原版接受这一组；事件内的同组标记不会重复写入。
        assert(job.voxel:MarkContinuousMineralGroupIdentified(data,p,info), '放大镜：原版未接受此处的鉴定')
        lens:OnComplete_B2BD0E944782159759875B9CC8CEC324()
    end)
    lens.TraceVoxelWorldCtl = valid(oldOre) and oldOre or nil
    lens.CurrentPosition = oldPos
    lens.CurrentIdentification = oldInfo
    if not ok then error(err,0) end
    job.identified = job.identified+1
end

-- 跨帧只存分组、下标和格子编号。开始观察和提交时均从当前矿石重新取结构体。
local function resolveTarget(job,data,groups,target)
    local group = groups[target.group]
    local points = group.VoxelPositions
    if group.GroupId ~= target.id or target.slot > #points then job.skipped = true; return end
    local p = points[target.slot]
    if index(job.grid,p) ~= target.cell then job.skipped = true; return end
    if not job.voxel:IsVoxelInIdentifiedContinuousMineralGroup(data,p) then
        return p,group.MineralIdentificationInfo
    end
end

local function inspectGroup(job,data,group,points,count,deadline)
    local p
    if job.groupId == nil then
        if count == 0 then return true end
        job.hasPoints = true
        if not isMineral(job,group) then return true end
        job.hasMineral = true
        p = points[1]
        if job.voxel:IsVoxelInIdentifiedContinuousMineralGroup(data,p) then return true end
        job.groupId = group.GroupId
    end
    if not job.grid then
        job.grid = gridFor(job.ore.CurrentVoxelWorld, job.minerals)
        if not job.grid then job.skipped = true; return false end
    end
    local g = job.grid
    local slot = job.cursor
    -- 大分组先看首尾，再顺序查中间，便于连续复用附近的密度读数。
    if count > SCAN_STEPS and slot > 1 then
        slot = slot == 2 and count or slot-1
    end
    if not g.candidate then
        p = p or points[slot]
        local x,y,z = p.X-g.x,p.Y-g.y,p.Z-g.z
        if x<1 or x>g.w or y<1 or y>g.h or z<1 or z>g.d then
            job.cursor = job.cursor+1
            return job.cursor > count
        end
        g.inBounds = true
        g.candidate = z*g.plane+y*g.row+x
    end
    g.deadline = deadline
    local expectedName = group.MineralIdentificationInfo.MineralName:ToString()
    local hit = exposed(g,g.candidate,expectedName)
    if hit == nil then return false end
    local k = g.candidate
    g.candidate = nil
    if hit then
        g.visible = true
        job.ready = {group=job.group,id=job.groupId,slot=slot,cell=k}
        return true
    end
    job.cursor = job.cursor+1
    return job.cursor > count
end

local function scan(job,data,groups,deadline)
    local group, points, count
    for _=1,SCAN_STEPS do
        if not group then
            group = groups[job.group]
            if job.groupId ~= nil and group.GroupId ~= job.groupId then job.skipped = true; return end
            points = group.VoxelPositions
            count = #points
        end
        if job.grid and job.grid.walk then
            walkAir(job.grid)
        elseif inspectGroup(job,data,group,points,count,deadline) then
            job.group, job.cursor, job.groupId = job.group+1, 1, nil
            group = nil
        end
        if job.skipped or job.ready or job.group > job.groups or os.clock() >= deadline then return end
    end
end

-- 第二个返回值表示本矿已找完，只剩计时，柜台可用空闲时间预找下一块。
function M.step(job,deadline,preview)
    local ore = job.ore
    if job.skipped or not valid(ore) or ore.InStorage or ore.Calculating then
        job.skipped = true
        return true
    end
    local world, data = ore.CurrentVoxelWorld, ore['Output Data']
    if not valid(world) or world:GetAddress() ~= job.worldId or not world:IsCreated()
        or not valid(data) or data:GetAddress() ~= job.dataId or data.TotalVoxelNum ~= job.total then
        job.skipped = true
        return true
    end
    local active = job.observing
    local waiting = active and job.game:GetTimeSeconds(job.lens) < active.finish
    if (waiting or preview) and job.ready then return false end
    if waiting and job.group > job.groups then return false,true end
    local groups = data.ContinuousMineralVoxelGroups
    if #groups ~= job.groups then job.skipped = true; return true end
    if active and not waiting then
        local p,info = resolveTarget(job,data,groups,active)
        if job.skipped then return true end
        job.observing = nil
        if p then identify(job,data,p,info) end
    end
    if not job.ready and job.group <= job.groups then
        scan(job,data,groups,deadline or os.clock()+M.frameBudget)
        if job.skipped then return true end
    end
    -- 可以预找一个露头，但上一颗结束后才能开始下一颗的原版计时。
    if job.ready and not preview and not job.observing then
        local target = job.ready
        job.ready = nil
        local p,info = resolveTarget(job,data,groups,target)
        if job.skipped then return true end
        if p then observe(job,info,target) end
    end
    if job.ready or job.group <= job.groups then return false end
    if job.observing then return false,true end
    return true
end

-- 每块只记走到的最远阶段，不输出内部矿物、位置或数量。
function M.outcome(job)
    if job.failed then return '出错' end
    if job.groups == 0 then return '无分组' end
    if job.skipped then return '跳过' end
    if job.identified > 0 then return '成功' end
    if not job.hasPoints then return '空坐标' end
    if not job.hasMineral then return '空材质' end
    local g = job.grid
    if not g then return '已鉴定' end
    if not g.inBounds then return '坐标越界' end
    if not g.solid then return '非实心' end
    if not g.matched then return '表层覆盖' end
    if g.visible then return '提交前已鉴定' end
    if g.open then return '视线遮挡' end
    if g.air then return '封闭空气' end
    return '无邻接空气'
end

return M
