local M = {}
local HANDLING = '/Script/GCMC.ToolHandlingComponent'
local TARGET = '/Script/GCMC.PrecisionChiselComponent'
local USING = 4 -- EGCMCToolHandlingState::Using
local station, player, handler, stroke
local attached, dataTools, reason, left
local loggedLock, loggedBreak

local function valid(o) return o and o:IsValid() end
local function id(o) return valid(o) and o:GetAddress() or nil end

local function prepare()
    if reason then return end
    -- Build 27375866：精密小凿预览和原生凿击共用的 FIntVector 与异步占用标记，只读。
    local fields = {CT_TargetX=0xd0, CT_TargetY=0xd4, CT_TargetZ=0xd8, CT_TargetBusy=0xdd}
    for name,offset in pairs(fields) do
        RegisterCustomProperty({Name=name, BelongsToClass=TARGET, OffsetInternal=offset,
            Type=name=='CT_TargetBusy' and PropertyTypes.ByteProperty or PropertyTypes.IntProperty})
    end
    dataTools = StaticFindObject('/Script/Voxel.Default__VoxelDataTools')
    left = {KeyName=FName('LeftMouseButton')}
    reason = FName('CounterToolsPrecision')
end

-- 已排队的挥凿完成后会直接调用 ActualWork，不再检查 Pressing。
local function stopSwing(tool)
    local task = tool.AsyncTask_ToolTransform
    if valid(task) then
        task:Stop()
        tool.AsyncTask_ToolTransform = nil
    end
end

local function release()
    local s = stroke
    if not s then return end
    stroke = nil
    if s.blocked and valid(handler) then handler:SetUseBlocked(reason,false) end
    local tool = valid(handler) and handler:GetHeldTool()
    if id(tool) == s.toolId then
        if valid(s.target) then s.target:SetComponentTickEnabled(true) end
        if not s.blocked then stopSwing(tool) end
    end
end

local function begin(selfP)
    if stroke or not valid(handler) or not valid(station) or id(selfP:get())~=id(handler) then return end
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
    local point = {X=target.CT_TargetX,Y=target.CT_TargetY,Z=target.CT_TargetZ}
    -- 只暂停重新瞄准，原版工具照常处理每一击的伤害、耗时和耐久。
    target:SetComponentTickEnabled(false)
    stroke = {toolId=id(tool),target=target,oreId=id(ore),world=world,point=point}
    if not loggedLock then
        loggedLock = true
        print('[CounterTools] 精密小凿：已锁定初始选区\n')
    end
end

local function shouldStop(s)
    local ore = station.CurrentVoxelWorldCtl
    if id(ore)~=s.oreId or not valid(s.world) or id(ore.CurrentVoxelWorld)~=id(s.world) or not valid(s.target) then return true end
    local target,p = s.target,s.point
    if target.CT_TargetBusy~=0 then return false end
    if not target:HasPrecisionTarget() or target.CT_TargetX~=p.X or target.CT_TargetY~=p.Y or target.CT_TargetZ~=p.Z then return true end
    if not s.world:IsCreated() then return true end
    local out = {}
    dataTools:GetVoxelsValueAndMaterial(out,s.world,{p})
    if #out~=1 then return true end
    local v = out[1]:get()
    if v.Position.X~=p.X or v.Position.Y~=p.Y or v.Position.Z~=p.Z then return true end
    if v.Value > 0 then return true, true end
end

function M.bind(bench, controller, enabled)
    if not enabled then bench,controller = nil,nil end
    if id(bench)==id(station) and id(controller)==id(player) and valid(handler) then return end
    release()
    station, player, handler = bench, controller, nil
    if not valid(bench) then return end
    handler = bench:GetComponentByClass(StaticFindObject(HANDLING))
    if not attached then
        -- 工作台完成命中判断后才会进入 Using；只接收原版已接受的按压。
        RegisterHook(HANDLING..':HandleUsePressed', function() end, begin)
        RegisterHook(HANDLING..':HandleUseReleased', function(selfP)
            if stroke and id(selfP:get()) == id(handler) then release() end
        end)
        attached = true
    end
end

function M.step()
    if not stroke then return end
    local tool = valid(handler) and handler:GetHeldTool()
    if not valid(player) or not valid(station) or stroke.toolId~=id(tool) or not player:IsInputKeyDown(left) then
        release()
        return
    end
    if stroke.blocked then return end
    local stop, destroyed = shouldStop(stroke)
    if stop then
        -- SetUseBlocked 会走原版松键流程。只撤销自己的原因，保留菜单等其他锁。
        stroke.blocked = true
        handler:SetUseBlocked(reason,true)
        stopSwing(tool)
        if destroyed and not loggedBreak then
            loggedBreak = true
            print('[CounterTools] 精密小凿：原选区已凿穿，等待松开左键\n')
        end
    end
end

return M
