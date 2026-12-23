local M = {}
local DEBUG = false
local HANDLING = '/Script/GCMC.ToolHandlingComponent'
local TARGET = '/Script/GCMC.PrecisionChiselComponent'
local USING = 4 -- EGCMCToolHandlingState::Using
local station, player, handler, stroke
local attached, dataTools, library, reason, left
local loggedLock, loggedBreak, loggedDrill, loggedChain, loggedMaterial, loggedBadOffset
local offsetsChecked, offsetsOk
local pressDiagDone
local pressArgs, pressArgN
local chiselOn, drillOn, chainOn, drillAttached

local function valid(o) return o and o:IsValid() end
local function id(o) return valid(o) and o:GetAddress() or nil end
local function dbg(msg)
    if DEBUG then print('[CounterTools] 精密小凿：' .. msg .. '\n') end
end

local function prepareInput()
    if reason then return end
    left = {KeyName=FName('LeftMouseButton')}
    reason = FName('CounterToolsPrecision')
end

local function prepare()
    if dataTools then return end
    -- Build 27375866：精密小凿预览和原生凿击共用的 FIntVector 与异步占用标记，只读。
    local fields = {CT_TargetX=0xd0, CT_TargetY=0xd4, CT_TargetZ=0xd8, CT_TargetBusy=0xdd}
    for name,offset in pairs(fields) do
        RegisterCustomProperty({Name=name, BelongsToClass=TARGET, OffsetInternal=offset,
            Type=name=='CT_TargetBusy' and PropertyTypes.ByteProperty or PropertyTypes.IntProperty})
    end
    dataTools = StaticFindObject('/Script/Voxel.Default__VoxelDataTools')
end

local function getLibrary()
    if library == nil then
        local ok, lib = pcall(StaticFindObject, '/Script/Voxel.Default__VoxelBlueprintLibrary')
        library = ok and valid(lib) and lib or false
    end
    return library or nil
end

-- 材质基础通道区分矿种；品质、异常、腐化等存在 UV 通道，不参与比较。
local function resolveMaterial(v)
    local ok, key = pcall(function()
        local lib = getLibrary()
        if not lib or not lib.GetColor then return nil end
        local c = lib:GetColor(v.Material)
        if not c then return nil end
        local r,g,b,a = c.R,c.G,c.B,c.A
        if type(r) ~= 'number' or type(g) ~= 'number' or type(b) ~= 'number' or type(a) ~= 'number' then return nil end
        return {r,g,b,a}
    end)
    return ok and key and key or false
end

local function sameMaterial(a,b)
    return a and b and a[1]==b[1] and a[2]==b[2] and a[3]==b[3] and a[4]==b[4]
end

-- 已排队的挥凿完成后会直接调用 ActualWork，不再检查 Pressing。
local function stopSwing(tool)
    local task = tool.AsyncTask_ToolTransform
    if valid(task) then
        task:Stop()
        tool.AsyncTask_ToolTransform = nil
    end
end

local function release(tag)
    local s = stroke
    if not s then return end
    stroke = nil
    dbg('已释放（' .. tostring(tag or '?') .. '）')
    if s.blocked and valid(handler) then handler:SetUseBlocked(reason,false) end
    if s.drill then return end
    local tool = valid(handler) and handler:GetHeldTool()
    if id(tool) == s.toolId then
        if valid(s.target) then s.target:SetComponentTickEnabled(true) end
        if not s.blocked then stopSwing(tool) end
    end
end

local function safeString(v)
    local ok, s = pcall(tostring, v)
    return ok and s or '?'
end

local function noteValue(v)
    local t = type(v)
    if t == 'table' then
        local parts = {}
        for k, x in pairs(v) do
            local xt = type(x)
            if xt ~= 'table' and xt ~= 'userdata' then parts[#parts+1] = safeString(k) .. '=' .. safeString(x) end
            if #parts >= 4 then break end
        end
        return 'table{' .. table.concat(parts, ',') .. '}'
    end
    if t == 'userdata' then
        local okName, name = pcall(function() return v:GetFullName() end)
        if okName and name then return 'object ' .. safeString(name) end
        local okKey, key = pcall(function() return v.KeyName end)
        if okKey and key ~= nil then return 'struct KeyName=' .. safeString(key) end
    end
    return t .. '=' .. safeString(v)
end

local function argReusable(v)
    local t = type(v)
    if t == 'number' or t == 'boolean' or t == 'string' or t == 'table' then return true end
    if t == 'userdata' then
        local ok, r = pcall(function() return v:IsValid() end)
        return ok and r ~= nil
    end
    return false
end

-- 原版 HandleUsePressed 需要调用参数；在真实按压时从 hook 原样捕获，恢复时复用。
local function capturePressArgs(...)
    local n = select('#', ...)
    if n == 0 then return end
    local vals, notes = {}, {}
    for i = 1, n do
        local raw = select(i, ...)
        local v = raw
        if type(raw) == 'userdata' or type(raw) == 'table' then
            local ok, g = pcall(function() return raw:get() end)
            if ok and g ~= nil then v = g end
        end
        vals[i] = v
        notes[i] = noteValue(v)
    end
    pressArgs, pressArgN = vals, n
    if DEBUG and not pressDiagDone then
        pressDiagDone = true
        dbg('按压参数 ' .. n .. ' 个（' .. table.concat(notes, ' | ') .. '）')
    end
end

local function checkTargetOffsets(target, world)
    if offsetsChecked then return offsetsOk end
    local busy = target.CT_TargetBusy
    local x, y, z = target.CT_TargetX, target.CT_TargetY, target.CT_TargetZ
    local ok = (busy == 0 or busy == 1) and type(x) == 'number' and type(y) == 'number' and type(z) == 'number'
    if ok then
        local bounds = world.CustomWorldBounds
        local lo, hi = bounds and bounds.Min, bounds and bounds.Max
        if lo and hi and type(lo.X) == 'number' and type(hi.X) == 'number' then
            local pad = 64
            ok = x >= lo.X - pad and x <= hi.X + pad
                and y >= lo.Y - pad and y <= hi.Y + pad
                and z >= lo.Z - pad and z <= hi.Z + pad
        else
            ok = math.abs(x) < 100000 and math.abs(y) < 100000 and math.abs(z) < 100000
        end
    end
    offsetsChecked, offsetsOk = true, ok
    if not ok and not loggedBadOffset then
        loggedBadOffset = true
        print('[CounterTools] 精密小凿：偏移校验异常，已退回原版瞄准\n')
    end
    return ok
end

local function begin(selfP, ...)
    if not stroke and valid(handler) and id(selfP:get())==id(handler) then capturePressArgs(...) end
    if not chiselOn or stroke or not valid(handler) or not valid(station) or id(selfP:get())~=id(handler) then return end
    if handler:GetState()~=USING then return end
    local tool = handler:GetHeldTool()
    if not valid(tool) or not tool:GetFullName():match('^BP_Tool_Chisel_Precision_C ') then return end
    local target = tool.PrecisionTarget
    if not valid(target) or not target:IsComponentTickEnabled() then return end
    prepare()
    if not target:HasPrecisionTarget() and target.CT_TargetBusy==0 then return end
    local ore = station.CurrentVoxelWorldCtl
    local world = valid(ore) and ore.CurrentVoxelWorld
    if not valid(world) or not world:IsCreated() then return end
    if not checkTargetOffsets(target, world) then return end
    local point = {X=target.CT_TargetX,Y=target.CT_TargetY,Z=target.CT_TargetZ}
    -- 只暂停重新瞄准，原版工具照常处理每一击的伤害、耗时和耐久。
    target:SetComponentTickEnabled(false)
    stroke = {toolId=id(tool),target=target,oreId=id(ore),world=world,point=point}
    if not loggedLock then
        loggedLock = true
        print('[CounterTools] 精密小凿：已锁定初始选区\n')
    end
end

local function lost(s)
    local ore = station.CurrentVoxelWorldCtl
    return id(ore)~=s.oreId or not valid(s.world) or id(ore.CurrentVoxelWorld)~=id(s.world) or not valid(s.target)
end

local function sample(s,p)
    if not s.world:IsCreated() then return end
    local out = {}
    dataTools:GetVoxelsValueAndMaterial(out,s.world,{p})
    if #out~=1 then return end
    local v = out[1]:get()
    if v.Position.X~=p.X or v.Position.Y~=p.Y or v.Position.Z~=p.Z then return end
    return v
end

-- 原版在准星短暂离开矿石时会自行 StopUseTool，此时左键仍按住但 Pressing 已为 false。
local function useAlive(tool)
    if valid(handler) then
        local ok, state = pcall(function() return handler:GetState() end)
        if ok and state ~= nil and state ~= USING then return false end
    end
    if valid(tool) then
        local ok, pressing = pcall(function() return tool.Pressing end)
        if ok and pressing == false then return false end
    end
    return true
end

local function active(s)
    if lost(s) then return 'stop' end
    local tool = valid(handler) and handler:GetHeldTool()
    if chainOn and s.material and not useAlive(tool) then return 'engine_stop' end
    local target,p = s.target,s.point
    if target.CT_TargetBusy~=0 then return end
    if not target:HasPrecisionTarget() or target.CT_TargetX~=p.X or target.CT_TargetY~=p.Y or target.CT_TargetZ~=p.Z then
        if chainOn and s.material then return 'pause' end
        return 'stop'
    end
    local v = sample(s,p)
    if not v then
        if chainOn and s.material then return 'pause' end
        return 'stop'
    end
    if v.Value > 0 then
        -- 同矿续凿：松开选区锁定让原版重新瞄准，下一选区确认同矿后再锁住。
        if chainOn and s.material then
            s.waiting = true
            target:SetComponentTickEnabled(true)
            if not loggedChain then
                loggedChain = true
                print('[CounterTools] 精密小凿：同矿续凿已启用，等待下一选区\n')
            end
            return
        end
        return 'break'
    end
    if chainOn and s.material == nil then
        s.material = resolveMaterial(v)
        if s.material == false and not loggedMaterial then
            loggedMaterial = true
            print('[CounterTools] 精密小凿：无法读取矿种材质，同矿续凿暂不可用\n')
        end
    end
end

local function waiting(s)
    if lost(s) then return 'stop' end
    if not chainOn then return 'stop' end
    local target = s.target
    if not useAlive(valid(handler) and handler:GetHeldTool()) then return 'engine_stop' end
    if target.CT_TargetBusy~=0 then return end
    if not target:HasPrecisionTarget() then return end
    local x,y,z = target.CT_TargetX,target.CT_TargetY,target.CT_TargetZ
    local old = s.point
    if x==old.X and y==old.Y and z==old.Z then return end
    local p = {X=x,Y=y,Z=z}
    local v = sample(s,p)
    if not v or v.Value > 0 then s.watchPoint = p; return 'pause' end
    local key = resolveMaterial(v)
    if not key then s.watchPoint = p; return 'pause' end
    if not sameMaterial(key,s.material) then s.watchPoint = p; return 'mismatch' end
    target:SetComponentTickEnabled(false)
    dbg('同矿继续（' .. tostring(x) .. ',' .. tostring(y) .. ',' .. tostring(z) .. '）')
    s.point, s.material, s.waiting = p, key, false
end

-- 停止后仍按住左键：保持原版阻塞与选区追踪，准星回到同种矿时自动恢复凿击。
local function paused(s)
    if lost(s) then return 'stop' end
    if not chainOn then return 'stop' end
    local target = s.target
    if target.CT_TargetBusy ~= 0 then return end
    if not target:HasPrecisionTarget() then return end
    local p = {X=target.CT_TargetX,Y=target.CT_TargetY,Z=target.CT_TargetZ}
    local w = s.watchPoint
    if w and w.X==p.X and w.Y==p.Y and w.Z==p.Z then return end
    s.watchPoint = p
    local v = sample(s,p)
    if not v or v.Value > 0 then return end
    local key = resolveMaterial(v)
    if not key or not sameMaterial(key,s.material) then return end
    return 'resume', p, key
end

-- 手钻继承凿子的 ChiselWork。第一击已交给原版异步处理后才松手，不取消该击或修改伤害。
local function afterDrillHit(_,context)
    if not drillOn or stroke or not valid(handler) or not valid(station) then return end
    local tool = context:get()
    if not valid(tool) or id(tool) ~= id(handler:GetHeldTool()) then return end
    if not tool:GetFullName():match('^BP_Tool_Chisel_HandDrill_C ') or handler:GetState() ~= USING then return end
    stroke = {toolId=id(tool),drill=true,blocked=true}
    handler:SetUseBlocked(reason,true)
    if not loggedDrill then
        loggedDrill = true
        print('[CounterTools] 手钻精密操作：已提交第一击，等待松开左键\n')
    end
end

function M.bind(bench, controller, enabled, drill, chain)
    chiselOn, drillOn, chainOn = enabled and true or false, drill and true or false, chain and true or false
    if not enabled and not drill then bench,controller = nil,nil end
    local same = id(bench)==id(station) and id(controller)==id(player) and valid(handler)
    if not same or (stroke and ((stroke.drill and not drill) or (not stroke.drill and not enabled))) then release('bind') end
    if not valid(bench) then station,player,handler = nil,nil,nil; return end
    prepareInput()
    if drill and not drillAttached then
        RegisterHook('/Script/Voxel.VoxelGCMC:ChiselWork', function() end, afterDrillHit)
        drillAttached = true
    end
    if same then return end
    station, player = bench, controller
    handler = bench:GetComponentByClass(StaticFindObject(HANDLING))
    if not attached then
        -- 工作台完成命中判断后才会进入 Using；只接收原版已接受的按压。
        RegisterHook(HANDLING..':HandleUsePressed', function() end, begin)
        RegisterHook(HANDLING..':HandleUseReleased', function(selfP)
            if not (stroke and id(selfP:get()) == id(handler)) then return end
            local held = valid(player) and player:IsInputKeyDown(left) and true or false
            dbg('收到松开事件（左键仍按住=' .. tostring(held) .. '）')
            if held and chiselOn and chainOn and not stroke.drill and stroke.material then
                -- 原版提前结束（例如准星短暂离开矿石）但左键未松：转入暂停，移回同种矿继续。
                if not stroke.paused then
                    stroke.blocked, stroke.paused, stroke.waiting, stroke.watchPoint = true, true, false, nil
                    if valid(handler) then pcall(function() handler:SetUseBlocked(reason,true) end) end
                    local tool = valid(handler) and handler:GetHeldTool()
                    if valid(tool) and stroke.toolId == id(tool) then
                        if valid(stroke.target) then stroke.target:SetComponentTickEnabled(true) end
                        stopSwing(tool)
                    end
                    dbg('原版提前停止，已暂停，移回同种矿继续')
                end
                return
            end
            release('native_release')
        end)
        attached = true
    end
end

local function tryResume(s, tool, p, key)
    local target = s.target
    target:SetComponentTickEnabled(false)
    s.point, s.material, s.watchPoint = p, key, nil
    s.waiting, s.paused, s.blocked = false, false, false
    if valid(handler) then handler:SetUseBlocked(reason,false) end
    local state = valid(handler) and handler:GetState() or nil
    local err
    if state ~= USING then
        local n = pressArgN or 0
        local reusable = pressArgs and n > 0
        if reusable then
            for i = 1, n do
                if not argReusable(pressArgs[i]) then reusable = false; break end
            end
        end
        local ok
        if reusable then
            ok, err = pcall(function() handler:HandleUsePressed(table.unpack(pressArgs, 1, n)) end)
        else
            ok, err = pcall(function() handler:HandleUsePressed() end)
        end
        if not ok then err = tostring(err) else err = nil end
        state = valid(handler) and handler:GetState() or nil
    end
    if state == USING then
        target:SetComponentTickEnabled(false)
        dbg('回到同种矿，继续凿击')
        return true
    end
    -- 恢复失败时保持阻塞，继续等待下一次选区变化或松开左键。
    s.blocked, s.paused = true, true
    if valid(handler) then pcall(function() handler:SetUseBlocked(reason,true) end) end
    if valid(target) then target:SetComponentTickEnabled(true) end
    dbg('同矿恢复失败，等待松开左键（' .. tostring(err or ('state=' .. tostring(state))) .. '）')
    return false
end

local function beat(s)
    if not DEBUG then return end
    local now = os.time()
    if s.beat == now then return end
    s.beat = now
    local tool = valid(handler) and handler:GetHeldTool()
    local state = valid(handler) and handler:GetState() or nil
    local okP, pressing = false, nil
    if valid(tool) then okP, pressing = pcall(function() return tool.Pressing end) end
    local t = s.target
    local has = valid(t) and t:HasPrecisionTarget() and true or false
    local x = valid(t) and t.CT_TargetX or nil
    local y = valid(t) and t.CT_TargetY or nil
    local z = valid(t) and t.CT_TargetZ or nil
    local tick = valid(t) and t:IsComponentTickEnabled() and true or false
    print('[CounterTools] 精密小凿：诊断 waiting=' .. tostring(s.waiting) .. ' paused=' .. tostring(s.paused)
        .. ' blocked=' .. tostring(s.blocked) .. ' state=' .. tostring(state)
        .. ' pressing=' .. tostring(pressing) .. ' pressingOk=' .. tostring(okP)
        .. ' has=' .. tostring(has) .. ' tick=' .. tostring(tick)
        .. ' target=' .. tostring(x) .. ',' .. tostring(y) .. ',' .. tostring(z) .. '\n')
end

function M.step()
    if not stroke then return end
    local tool = valid(handler) and handler:GetHeldTool()
    if not valid(player) or not valid(station) then release('station_lost'); return end
    if stroke.toolId~=id(tool) then release('tool_change'); return end
    if not player:IsInputKeyDown(left) then release('mouse_up'); return end
    if stroke.waiting or stroke.paused or stroke.blocked then beat(stroke) end
    if stroke.blocked then
        if stroke.paused then
            local action, p, key = paused(stroke)
            if action == 'stop' then
                stroke.paused = false
                dbg('暂停结束，等待松开左键')
            elseif action == 'resume' then
                tryResume(stroke, tool, p, key)
            end
        end
        return
    end
    local action
    if stroke.waiting then
        action = waiting(stroke)
    else
        action = active(stroke)
    end
    if action then
        -- SetUseBlocked 会走原版松键流程。只撤销自己的原因，保留菜单等其他锁。
        stroke.blocked = true
        handler:SetUseBlocked(reason,true)
        stopSwing(tool)
        if action == 'pause' or action == 'mismatch' or action == 'engine_stop' then
            stroke.paused, stroke.waiting = true, false
            if valid(stroke.target) and not stroke.target:IsComponentTickEnabled() then
                stroke.target:SetComponentTickEnabled(true)
            end
        end
        if action == 'break' and not loggedBreak then
            loggedBreak = true
            print('[CounterTools] 精密小凿：原选区已凿穿，等待松开左键\n')
        elseif action == 'mismatch' then
            dbg('下一选区矿种不同，已暂停，松开左键或移回同种矿继续')
        elseif action == 'pause' then
            dbg('下一选区无法确认，已暂停，移回同种矿继续')
        elseif action == 'engine_stop' then
            dbg('原版已停止挥凿，已暂停，移回同种矿继续')
        elseif action == 'stop' then
            dbg('条件变化，已停止，等待松开左键')
        end
    end
end

function M._resetOffsetCheckForTest()
    offsetsChecked, offsetsOk, loggedBadOffset = false, nil, nil
end

return M
