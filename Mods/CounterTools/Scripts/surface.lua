local M = {}
local function vec(x,y,z) return {X=x, Y=y, Z=z} end
local function add(a,b,t) return vec(a.X+t*b.X, a.Y+t*b.Y, a.Z+t*b.Z) end
local function dot(a,b) return a.X*b.X + a.Y*b.Y + a.Z*b.Z end
local function len(v) return math.sqrt(dot(v,v)) end
local function normalize(v)
    local l = len(v)
    if l < 1e-6 then return nil end
    return vec(v.X/l, v.Y/l, v.Z/l)
end
local function valid(o) return o and o:IsValid() end
local function copy(p) return vec(p.X,p.Y,p.Z) end
local function iround(x) return math.floor(x + 0.5) end
local axes = {vec(1,0,0), vec(0,1,0), vec(0,0,1)}
local identity = {Rotation={X=0,Y=0,Z=0,W=1}, Translation=vec(0,0,0), Scale3D=vec(1,1,1)}

local function required(path)
    local obj = StaticFindObject(path)
    assert(valid(obj), '没有找到 ' .. path)
    return obj
end

local MATERIALS = {
    {path = '/InterchangeAssets/gltf/MaterialInstances/MI_Unlit_Blend_DS.MI_Unlit_Blend_DS', param = 'BaseColorFactor'},
    {path = '/Engine/EngineDebugMaterials/M_SimpleUnlitTranslucent.M_SimpleUnlitTranslucent', param = 'Color'},
    {path = '/Engine/EngineMaterials/Widget3DPassThrough_Translucent.Widget3DPassThrough_Translucent', param = 'TintColorAndOpacity'},
    {path = '/Engine/BasicShapes/BasicShapeMaterial.BasicShapeMaterial', param = 'Color'},
}

local function resolveMaterial(asset)
    -- asset 对每个候选先查缓存，再尝试原生加载。
    for _, entry in ipairs(MATERIALS) do
        local ok, m = pcall(asset, entry.path)
        if ok and valid(m) then
            print('[CounterTools] 照色材质：' .. entry.path .. '\n')
            return m, entry.param
        end
    end
    error('无法加载照色材质')
end

local function ensureMaterial(api)
    if valid(api.material) then return api.material end
    if type(api.asset) == 'function' then
        local mat, colorParam = resolveMaterial(api.asset)
        api.material = mat
        api.colorParam = colorParam
    end
    assert(valid(api.material), '照色材质已失效')
    return api.material
end

function M.prepareDisplay(asset)
    local mat, colorParam = resolveMaterial(asset)
    return {
        asset = asset,
        material = mat,
        colorParam = colorParam,
        meshClass = required('/Script/ProceduralMeshComponent.ProceduralMeshComponent'),
        math = required('/Script/Engine.Default__KismetMathLibrary'),
    }
end

function M.prepare(asset, minerals)
    local api = M.prepareDisplay(asset)
    api.minerals = minerals
    api.colorNames = {}
    api.chunks = required('/Script/Voxel.VoxelProceduralMeshComponent')
    api.output = required('/Script/Voxel.WorkOutputData')
    api.game = required('/Script/Engine.Default__GameplayStatics')
    api.voxel = required('/Script/Voxel.Default__VoxelGCMC')
    api.dataTools = StaticFindObject('/Script/Voxel.Default__VoxelDataTools')
    api.color = required('/Script/GCMC.Default__GCMCFunctionLibrary')
    return api
end

local function detach(row)
    local mesh = row.mesh
    row.mesh, row.meshWorld = nil, nil
    if valid(mesh) then
        mesh:SetVisibility(false, false)
        mesh:K2_DestroyComponent(mesh:GetOwner())
    end
end

function M.remove(row)
    row.job, row.waiting, row.coat, row.colors = nil, nil, nil, nil
    detach(row)
end

-- 原版矿石控制器使用 CustomWorldBounds。整个 VoxelWorld 还包含覆盖全场景的组件。
function M.bounds(world)
    local box = world.CustomWorldBounds
    if box then
        local lo, hi = box.Min, box.Max
        if hi.X > lo.X and hi.Y > lo.Y and hi.Z > lo.Z then
            local lx, ly, lz = lo.X, lo.Y, lo.Z
            local p = world:LocalToGlobal({X=lx, Y=ly, Z=lz})
            local px, py, pz = p.X, p.Y, p.Z
            local cx, cy, cz = px, py, pz
            local hx, hy, hz = 0, 0, 0
            -- 三条棱分别变换，旋转时不能直接相减两对角点计算宽度。
            local qx = world:LocalToGlobal({X=hi.X, Y=ly, Z=lz})
            local ex, ey, ez = qx.X - px, qx.Y - py, qx.Z - pz
            cx, cy, cz = cx + ex * 0.5, cy + ey * 0.5, cz + ez * 0.5
            hx, hy, hz = hx + math.abs(ex) * 0.5, hy + math.abs(ey) * 0.5, hz + math.abs(ez) * 0.5

            local qy = world:LocalToGlobal({X=lx, Y=hi.Y, Z=lz})
            ex, ey, ez = qy.X - px, qy.Y - py, qy.Z - pz
            cx, cy, cz = cx + ex * 0.5, cy + ey * 0.5, cz + ez * 0.5
            hx, hy, hz = hx + math.abs(ex) * 0.5, hy + math.abs(ey) * 0.5, hz + math.abs(ez) * 0.5

            local qz = world:LocalToGlobal({X=lx, Y=ly, Z=hi.Z})
            ex, ey, ez = qz.X - px, qz.Y - py, qz.Z - pz
            cx, cy, cz = cx + ex * 0.5, cy + ey * 0.5, cz + ez * 0.5
            hx, hy, hz = hx + math.abs(ex) * 0.5, hy + math.abs(ey) * 0.5, hz + math.abs(ez) * 0.5

            return {X=cx, Y=cy, Z=cz}, {X=hx, Y=hy, Z=hz}
        end
    end
    local center, half = {}, {}
    world:GetActorBounds(true, center, half, false)
    if half.X and math.min(half.X,half.Y,half.Z) > 0 and math.max(half.X,half.Y,half.Z) < 2^42 then
        return center, half
    end
end

-- 每个方向都从包围盒外向内投射，整块矿石只取最外表面第一个交点（非透视）。
local function plan(api, world)
    local parts = world:K2_GetComponentsByClass(api.chunks)
    local chunks = {}
    for i=1,#parts do
        -- 原生函数返回的数组元素是 RemoteUnrealParam，不能跨帧保存包装本身。
        local item = parts[i]
        local part = (item and item.get) and item:get() or item
        if valid(part) and part:IsVisible() then chunks[#chunks+1] = part end
    end
    assert(#chunks > 0, '没有可照射的体素表面')

    local center, half = M.bounds(world)
    assert(center and half, '矿石实际边界不可用')
    local transform = world:GetTransform()
    local scale = world:GetActorScale3D()
    local factor = math.abs(scale.X)
    assert(factor > 0 and center.X and half.X and math.min(half.X,half.Y,half.Z) > 0, '矿石尚未摆好')
    local size = world.VoxelSize
    assert(size > 0, '体素尺寸无效')

    local origin = copy(api.math:InverseTransformLocation(transform, center))
    local e, basis = {half.X, half.Y, half.Z}, {}
    for i=1,3 do basis[i] = copy(api.math:InverseTransformDirection(transform, axes[i])) end

    -- 小手电半径为 2 体素（直径 4 体素），按 2.4 体素间距采样即可无缝覆盖，显著减少无效射线。
    local rays = {}
    local function divisions(extent)
        local width = 2*extent/(size*factor)
        local count = math.max(1, math.min(13, math.ceil(width/2.4)))
        return count + (count+1)%2
    end
    for axis=1,3 do
        local a,b = axis%3+1, (axis+1)%3+1
        local nx,ny = divisions(e[a]),divisions(e[b])
        local dx,dy = 2*e[a]/nx/factor, 2*e[b]/ny/factor
        for sign=-1,1,2 do
            local out = add(vec(0,0,0),basis[axis],sign)
            for x=1,nx do for y=1,ny do
                local mid = add(add(origin,basis[a],(x-(nx+1)/2)*dx),basis[b],(y-(ny+1)/2)*dy)
                local dist = e[axis]/factor + 2*size
                rays[#rays+1] = {
                    start = add(mid, out, dist),
                    finish = add(mid, out, -dist),
                    out = out,
                    u = basis[a],
                    v = basis[b],
                    dx = dx,
                    dy = dy,
                }
            end end
        end
    end
    return {
        parts = chunks,
        rays = rays,
        index = 1,
        sections = {},
        size = size,
        hits = 0,
        painted = 0,
        tryCollision = true,
        collisionHits = 0,
        collisionDisagree = 0,
        colorCounts = {},
        offset = copy(api.math:InverseTransformLocation(transform, world:LocalToGlobal(vec(0,0,0)))),
        cells = {},
        grid = {},
        values = {},
        normals = {},
        nextCell = 1,
    }
end

local function hitCollision(job, from, to)
    local nearest, point, normal
    for _, part in ipairs(job.parts) do
        local pos, n = {}, {}
        if valid(part) and part:K2_LineTraceComponent(from, to, true, false, false, pos, n, {}, {}) then
            local delta = add(pos, from, -1)
            local d = dot(delta, delta)
            if not nearest or d < nearest then nearest, point, normal = d, pos, n end
        end
    end
    return point, normal
end

-- 每轴 20 位有符号偏移打包（覆盖 ±524287 体素），高 2 位留给棱方向，避免高频字符串分配。
local function gridKey(x,y,z)
    return ((x + 0x80000) << 40) | ((y + 0x80000) << 20) | (z + 0x80000)
end

local function key(p)
    return gridKey(p.X,p.Y,p.Z)
end

-- 同一颗矿石的一次照色共用密度值，射线、法线和曲面不会重复读取同一点。
local function readMissing(dt, world, positions, values)
    local missing = {}
    for _,p in ipairs(positions) do
        local id = key(p)
        if values[id] == nil then
            values[id] = 1 -- 原生接口跳过的越界坐标按空气处理
            missing[#missing+1] = p
        end
    end
    if #missing == 0 then return end
    local out = {}
    dt:GetVoxelsValueAndMaterial(out, world, missing)
    for i=1,#out do
        local item = out[i]
        local voxel = item.get and item:get() or item
        values[key(voxel.Position)] = voxel.Value
    end
end

local function firstSolid(dt, world, start, finish, values)
    local delta = add(finish, start, -1)
    local distance = len(delta)
    if distance < 0.5 then return end
    local stepSize = 1.0
    local steps = math.min(64, math.ceil(distance / stepSize))
    local batch, last = {}, nil
    for s=0,steps do
        local t = math.min(s * stepSize / distance, 1)
        local x = iround(start.X + delta.X * t)
        local y = iround(start.Y + delta.Y * t)
        local z = iround(start.Z + delta.Z * t)
        if not last or x ~= last.X or y ~= last.Y or z ~= last.Z then
            last = vec(x,y,z)
            batch[#batch+1] = last
        end
        if #batch == 24 or (s == steps and #batch > 0) then
            readMissing(dt, world, batch, values)
            for _,p in ipairs(batch) do
                local density = values[key(p)]
                if density and density <= 0 then return p end
            end
            batch = {}
        end
    end
end

local function hitVoxelSDF(api, world, transform, from, to, rayOutWorld, values)
    local dt = api.dataTools
    assert(valid(dt) and dt.GetVoxelsValueAndMaterial, '没有找到批量体素查询接口')
    local start = copy(world:GlobalToLocalFloatBP(from))
    local finish = copy(world:GlobalToLocalFloatBP(to))
    local p = firstSolid(dt, world, start, finish, values)
    if not p then return end

    -- 六个邻点一次取齐，世界边界外按空气处理。
    local neighbors = {}
    for _,axis in ipairs(axes) do
        neighbors[#neighbors+1] = add(p,axis,1)
        neighbors[#neighbors+1] = add(p,axis,-1)
    end
    readMissing(dt, world, neighbors, values)
    local function diff(i) return values[key(neighbors[i])] - values[key(neighbors[i+1])] end
    local n = normalize(vec(diff(1),diff(3),diff(5)))
    local normal = n and normalize(api.math:TransformDirection(transform,n)) or rayOutWorld
    return copy(world:LocalToGlobal(p)), normal
end

local function hit(api, world, transform, job, from, to, rayOutWorld)
    -- 优先直查体素密度（比复杂三角网格射线快 2 倍以上，且能提前填充缓存供构面复用）
    if valid(api.dataTools) and api.dataTools.GetVoxelsValueAndMaterial then
        return hitVoxelSDF(api, world, transform, from, to, rayOutWorld, job.values)
    end
    return hitCollision(job, from, to)
end

-- Tool_MiniTorch 的默认 Range 为 4，蓝图除以 2 后向入射方向移动 Radius + 1 个体素。
-- 使用独立 WorkOutputData，不调用矿石的 UpdateDetectedMinerals。
local function sample(api, world, data, point, out, size)
    local radius = 2
    local contact = add(point,out,0.2)
    local center = add(contact,out,-(radius+1)*size)
    api.voxel:GetVoxelsInRadius(world,{},{},world,center,radius,false,data,false,false,false)
    if #data.DetectedVoxels == 0 then return end
    local result = {}
    api.color:GetDominantVoxelColor(world,data.DetectedVoxels,api.minerals,contact,20.0,result,result,result)
    assert(result.OutAccumulatedValue ~= nil, '手电未返回取色强度')
    if result.OutAccumulatedValue > 0 then return result end
end

-- 手电 OutColor 已调整亮度。原版手电界面和图鉴都用矿物表原色命名。
local function codexName(api, index)
    api.rowNames = api.rowNames or api.minerals:GetRowNames()
    local key = api.rowNames[index+1] -- 手电编号从 0 开始，Lua 行名数组从 1 开始。
    local material = key and api.minerals:FindRow(key)
    if material then return api.color:LinearColorToColorNameText(material.Color,true):ToString() end
end

local function countColor(api, job, index)
    if index == nil then return end
    local name = api.colorNames[index]
    if name == nil then
        local ok, text = pcall(codexName,api,index)
        if not ok then print('[CounterTools] 图鉴色名读取失败：' .. tostring(text) .. '\n') end
        name = ok and text ~= '' and text or false
        api.colorNames[index] = name
    end
    if name then job.colorCounts[name] = (job.colorCounts[name] or 0)+1 end
end

-- 保留每个外表面采样点附近的薄层。相邻光斑重叠时，只认最近的那次读数。
local function recordSample(job, ray, p, n, color)
    local size = job.size
    local span = math.min(3.5, math.max(1.5, 1.15*math.max(ray.dx,ray.dy)/size))
    -- 首个实心点在表面内侧。用格子在法线上的半宽判断相交，不只看格心。
    local half = 0.5*(math.abs(n.X)+math.abs(n.Y)+math.abs(n.Z))
    local reach = (span+0.5)^2
    if color then job.painted = job.painted+1 end
    for x=math.ceil(p.X-span-1),math.floor(p.X+span) do
        local dx = x+0.5-p.X
        for y=math.ceil(p.Y-span-1),math.floor(p.Y+span) do
            local dy = y+0.5-p.Y
            local xy = dx*dx+dy*dy
            if xy <= reach then
                local facingXY = dx*n.X+dy*n.Y
                for z=math.ceil(p.Z-span-1),math.floor(p.Z+span) do
                    local dz = z+0.5-p.Z
                    local dist, facing = xy+dz*dz, facingXY+dz*n.Z
                    if dist <= reach and facing >= -1.25 and facing <= 1+half then
                        local id = gridKey(x,y,z)
                        local c = job.grid[id]
                        if not c then
                            c = {origin=vec(x,y,z)}
                            job.grid[id] = c
                            job.cells[#job.cells+1] = c
                        end
                        -- 薄边两侧可能命中同一体素，等距时选朝向该格的一面。
                        if not c.dist or dist < c.dist or (dist == c.dist and facing > c.facing) then
                            c.dist, c.facing, c.normal, c.color = dist, facing, n, color
                        end
                    end
                end
            end
        end
    end
end

local corners = {vec(0,0,0),vec(1,0,0),vec(0,1,0),vec(1,1,0),
                 vec(0,0,1),vec(1,0,1),vec(0,1,1),vec(1,1,1)}
local edges = {{1,2,1},{3,4,1},{5,6,1},{7,8,1},
               {1,3,2},{2,4,2},{5,7,2},{6,8,2},
               {1,5,3},{2,6,3},{3,7,3},{4,8,3}}
local function cross(a,b)
    return vec(a.Y*b.Z-a.Z*b.Y, a.Z*b.X-a.X*b.Z, a.X*b.Y-a.Y*b.X)
end

local function sectionFor(job, col)
    local function channel(c) return math.floor(math.min(1,math.max(0,c))*5+0.5) end
    local id = channel(col.R)*36+channel(col.G)*6+channel(col.B)
    local group = job.sections[id]
    if not group then
        group = {color={R=col.R,G=col.G,B=col.B,A=0.64},points={},triangles={},indices={}}
        job.sections[id] = group
    end
    return group
end

-- 对同一条体素棱只生成一个交点。沿实心到空气方向微抬，避免表面闪烁。
local function contour(job, cell, values)
    local ring, center, gradient = {}, vec(0,0,0), vec(0,0,0)
    for _,edge in ipairs(edges) do
        local i,j,axis = edge[1],edge[2],edge[3]
        local a,b = values[cell.ids[i]],values[cell.ids[j]]
        if (a <= 0) ~= (b <= 0) then
            local dir = axes[axis]
            local t = math.max(0.001, math.min(0.999, a/(a-b)))
            local point = add(add(cell.origin,corners[i],1),dir,t)
            ring[#ring+1] = {point=point,id=(cell.ids[i] << 2) | axis}
            center = add(center,point,1)
            gradient = add(gradient,dir,b-a)
        end
    end
    if #ring < 3 or dot(gradient,cell.normal) <= 0 then return end
    local n = normalize(gradient)
    if not n then return end
    local u = cross(n, math.abs(n.X)<0.8 and axes[1] or axes[2])
    local v = cross(n,u)
    local group = sectionFor(job,cell.color)
    for _,pt in ipairs(ring) do
        local d = add(pt.point,center,-1/#ring)
        pt.angle = math.atan(dot(d,v),dot(d,u))
        job.normals[pt.id] = add(job.normals[pt.id] or vec(0,0,0),n,1)
        local index = group.indices[pt.id]
        if not index then
            index = #group.points
            group.indices[pt.id] = index
            group.points[index+1] = add(job.offset,pt.point,job.size)
        end
        pt.index = index
    end
    table.sort(ring,function(a,b) return a.angle < b.angle end)
    local tris = group.triangles
    for i=2,#ring-1 do
        tris[#tris+1] = ring[1].index
        tris[#tris+1] = ring[i+1].index
        tris[#tris+1] = ring[i].index
    end
end

-- 只查询有色薄层的角点，每批最多 128 个新位置，分帧建面。
local function buildShell(api, world, job, deadline)
    job.grid = nil
    local values = job.values
    while job.nextCell <= #job.cells do
        local batch, pending, positions = {}, {}, {}
        repeat
            local c = job.cells[job.nextCell]
            job.cells[job.nextCell] = false
            job.nextCell = job.nextCell+1
            if c.color then
                batch[#batch+1] = c
                c.ids = {}
                for i,corner in ipairs(corners) do
                    local p = add(c.origin,corner,1)
                    local id = key(p)
                    c.ids[i] = id
                    if not values[id] and not pending[id] then
                        positions[#positions+1] = p
                        pending[id] = true
                    end
                end
            end
        until #positions > 240 or #batch >= 192 or job.nextCell > #job.cells
        if #positions > 0 then readMissing(api.dataTools,world,positions,values) end
        for _,c in ipairs(batch) do contour(job,c,values) end
        if os.clock() >= deadline then return false end
    end
    return true
end

local function render(api, world, row, job, hidden)
    assert(job.hits > 0, '未命中矿石外表面，请确认柜台矿石已完全加载')
    print(('[CounterTools] 表面命中 %d，着色 %d\n'):format(job.hits,job.painted))
    if job.painted == 0 then return 0 end
    if not next(job.sections) then return 0 end
    for _,g in pairs(job.sections) do
        for id,i in pairs(g.indices) do
            local normal = normalize(job.normals[id])
            if normal then g.points[i+1] = add(g.points[i+1],normal,0.06*job.size) end
        end
        g.indices = nil
    end
    local names, counts = {}, job.colorCounts
    for name in pairs(counts) do names[#names+1] = name end
    table.sort(names,function(a,b)
        if counts[a] == counts[b] then return a < b end
        return counts[a] > counts[b]
    end)
    row.colors = #names>0 and names or nil
    row.coat = {api=api, sections=job.sections, size=job.size, offset=job.offset}
    M.follow(row, valid(row.view) and row.view or world, hidden)
    return job.painted
end

-- 入库只留局部坐标、三角形和手电颜色，不持有柜台组件或整批顶点表。
function M.packCoat(row)
    local coat = row.coat
    if not coat then return end
    local o = coat.offset
    local parts = {string.pack('<dddd',coat.size,o.X,o.Y,o.Z)}
    for _,g in pairs(coat.sections) do
        local c,t = g.color,g.triangles
        parts[#parts+1] = string.pack('<ffffI4I4',c.R,c.G,c.B,c.A,#g.points,#t)
        for _,p in ipairs(g.points) do
            parts[#parts+1] = string.pack('<fff',p.X,p.Y,p.Z)
        end
        for i=1,#t,3 do
            parts[#parts+1] = string.pack('<I4I4I4',t[i],t[i+1],t[i+2])
        end
    end
    return table.concat(parts)
end

function M.unpackCoat(api, data)
    local size,x,y,z,pos = string.unpack('<dddd',data)
    local coat = {api=api, size=size, offset=vec(x,y,z), sections={}}
    while pos <= #data do
        local r,g,b,a,np,nt
        r,g,b,a,np,nt,pos = string.unpack('<ffffI4I4',data,pos)
        local points,triangles = {},{}
        for i=1,np do
            x,y,z,pos = string.unpack('<fff',data,pos)
            points[i] = vec(x,y,z)
        end
        for i=1,nt,3 do
            triangles[i],triangles[i+1],triangles[i+2],pos = string.unpack('<I4I4I4',data,pos)
        end
        coat.sections[#coat.sections+1] = {color={R=r,G=g,B=b,A=a},points=points,triangles=triangles}
    end
    return coat
end

-- 只压低无光照材质的高亮部分，三个通道同比缩放，原色和透明度不变。
local function displayTint(c)
    local peak = math.max(c.R,c.G,c.B)
    if peak <= 0.20 then return c end
    local extra = peak-0.20
    local scale = (0.20+0.30*extra/(0.30+extra))/peak
    return {R=c.R*scale, G=c.G*scale, B=c.B*scale, A=c.A}
end

-- 读数跟随矿石控制器，显示组件跟随当前体素世界。检视切换不重复取色。
function M.follow(row, world, hidden)
    if not row.coat or not valid(world) then return end
    local worldId = world:GetAddress()
    if row.meshWorld == worldId and valid(row.mesh) then
        local visible = not hidden
        if row.mesh:IsVisible() ~= visible then row.mesh:SetVisibility(visible,false) end
        return
    end
    detach(row)
    -- 隐藏时切换检视对象，只保留局部曲面，等显示时再挂到当前矿石。
    if hidden then return end
    local coat = row.coat
    local api = coat.api
    local material = ensureMaterial(api)
    local offset = copy(api.math:InverseTransformLocation(world:GetTransform(),world:LocalToGlobal(vec(0,0,0))))
    local scale = world.VoxelSize/coat.size
    local relative = {Rotation=identity.Rotation, Translation=add(offset,coat.offset,-scale), Scale3D=vec(scale,scale,scale)}
    local mesh = world:AddComponentByClass(api.meshClass,false,relative,false)
    assert(valid(mesh),'创建表面组件失败')
    row.mesh = mesh
    mesh:SetCollisionEnabled(0)
    mesh:SetGenerateOverlapEvents(false)
    mesh:SetCastShadow(false)
    local section = 0
    for _,g in pairs(coat.sections) do
        mesh:CreateMeshSection_LinearColor(section,g.points,g.triangles,{},{},{},{},{},{},{},false,false)
        local mat = mesh:CreateDynamicMaterialInstance(section,material,FName('None'))
        assert(valid(mat), '创建照色材质失败')
        mat:SetVectorParameterValue(FName(api.colorParam or 'BaseColorFactor'),displayTint(g.color))
        section = section+1
    end
    row.meshWorld = worldId
end

function M.step(api,row,hidden)
    if not valid(row.ore) or row.ore.InStorage or (not row.onWorkbench and not row.ore.AsGood) then return true end
    local world = row.ore.CurrentVoxelWorld
    if not valid(world) then return false end
    if world:GetAddress() ~= row.worldId then
        row.worldId, row.job = world:GetAddress(), nil
    end
    if not row.job then row.job = plan(api,world) end
    local job = row.job
    local transform = world:GetTransform()
    local size = job.size * math.abs(world:GetActorScale3D().X)
    if not valid(job.data) then
        job.data = api.game:SpawnObject(api.output,world)
    end
    local data = job.data
    assert(valid(data),'创建手电取样对象失败')
    local deadline = os.clock()+0.004
    for i=job.index,math.min(job.index+95,#job.rays) do
        local ray = job.rays[i]
        local from = copy(api.math:TransformLocation(transform,ray.start))
        local to = copy(api.math:TransformLocation(transform,ray.finish))
        local outWorld = normalize(copy(api.math:TransformDirection(transform,ray.out))) or ray.out
        local point, normal = hit(api,world,transform,job,from,to,outWorld)
        if point and normal then
            job.hits = job.hits+1
            local n = normalize(copy(api.math:InverseTransformDirection(transform,normal))) or ray.out
            local facing = dot(n,ray.out)
            if facing > 0 and facing >= math.max(math.abs(dot(n,ray.u)), math.abs(dot(n,ray.v))) then
                local color = sample(api,world,data,point,outWorld,size)
                if color then countColor(api,job,color.OutIndex) end
                recordSample(job,ray,copy(world:GlobalToLocalFloatBP(point)),n,color)
            end
        end
        job.index = i+1
        if os.clock() >= deadline then break end
    end
    if job.index > #job.rays then
        if os.clock() >= deadline then return false end
        if job.painted > 0 and not buildShell(api,world,job,deadline) then return false end
        local painted = render(api,world,row,job,hidden)
        row.job = nil
        return true, painted
    end
    return false
end

return M
