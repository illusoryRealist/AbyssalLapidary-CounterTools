package.path='./Mods/CounterTools/Scripts/?.lua;'..package.path
local Precision=require('precision')
local function obj(t)
    t=t or {}
    function t:IsValid() return not self.destroyed end
    function t:GetAddress() return tostring(self) end
    return t
end
function FName(s) return s end
local props,hooks={},{}
PropertyTypes={IntProperty='int',ByteProperty='byte'}
function RegisterCustomProperty(p)
    assert(p.BelongsToClass=='/Script/GCMC.PrecisionChiselComponent' and not props[p.Name])
    props[p.Name]=p.OffsetInternal
end
function RegisterHook(path,pre,post) hooks[path]={pre=pre,post=post} end
local tools,handlingClass,precisionClass=obj(),obj(),obj()
function StaticFindObject(path)
    if path=='/Script/Voxel.Default__VoxelDataTools' then return tools end
    if path=='/Script/GCMC.ToolHandlingComponent' then return handlingClass end
    if path=='/Script/GCMC.PrecisionChiselComponent' then return precisionClass end
    error('unexpected object '..path)
end
local function input(handler,pressed)
    local h=assert(hooks['/Script/GCMC.ToolHandlingComponent:'..(pressed and 'HandleUsePressed' or 'HandleUseReleased')],'missing native input hook')
    local ref={get=function() return handler end}
    h.pre(ref)
    if not pressed then handler.state=3 end
    if h.post then h.post(ref) end
end
local function fixture(class)
    Precision.bind(nil,nil,false)
    local player=obj({down=true})
    function player:IsInputKeyDown(key) assert(key.KeyName=='LeftMouseButton');return self.down end
    local world=obj({value=-1,reads=0})
    function world:IsCreated() return true end
    local ore=obj({CurrentVoxelWorld=world})
    local bench=obj({CurrentVoxelWorldCtl=ore})
    local target=obj({CT_TargetX=-3,CT_TargetY=4,CT_TargetZ=8,CT_TargetBusy=0,ticking=true,selected=true})
    function target:HasPrecisionTarget() return self.selected and self.CT_TargetBusy==0 end
    function target:IsComponentTickEnabled() return self.ticking end
    function target:SetComponentTickEnabled(on) self.ticking=on end
    function target:aim(x) if self.ticking then self.CT_TargetX=x end end
    local tool=obj({PrecisionTarget=target,class=class or 'BP_Tool_Chisel_Precision_C'})
    function tool:GetFullName() return self.class..' /Game/Test' end
    local handler=obj({state=4,tool=tool,blocked={},stops=0})
    function handler:GetOwner() return bench end
    function handler:GetState() return self.state end
    function handler:GetHeldTool() return self.tool end
    function handler:SetUseBlocked(reason,on)
        assert(reason=='CounterToolsPrecision')
        self.blocked[reason]=on or nil
        if on then self.stops=self.stops+1;self.state=3 end
    end
    function bench:GetComponentByClass(cls) assert(cls==handlingClass);return handler end
    function tools:GetVoxelsValueAndMaterial(out,w,positions)
        assert(world==w and #positions==1 and target.CT_TargetBusy==0,'invalid or concurrent sample')
        local p=positions[1]
        assert(p.X==-3 and p.Y==4 and p.Z==8,'queried a different target')
        w.reads=w.reads+1
        if not w.missing then out[1]={get=function() return {Position=p,Value=w.value} end} end
    end
    Precision.bind(bench,player,true)
    return handler,player,target,world,bench
end
local function check(name,f)
    local ok,err=pcall(f)
    print(ok and 'PASS' or 'FAIL',name,err or '')
    assert(ok,err)
end
check('a held click stays on its original cell through repeated hits and stops at the first break',function()
    local h,p,target,w=fixture()
    input(h,true)
    assert(not target.ticking and h.stops==0,'selection was not frozen on press')
    Precision.step()
    assert(props.CT_TargetX==0xd0 and props.CT_TargetY==0xd4 and props.CT_TargetZ==0xd8 and props.CT_TargetBusy==0xdd)
    for _,value in ipairs({-0.8,-0.2,0,0.2}) do
        target.CT_TargetBusy=1;target:aim(12)
        Precision.step();assert(h.state==4 and target.CT_TargetX==-3)
        w.value=value;target.CT_TargetBusy=0;Precision.step()
        if value<=0 then assert(h.stops==0,'stopped at damage rather than destruction') end
    end
    assert(h.state==3 and h.blocked.CounterToolsPrecision and h.stops==1)
    local n=w.reads
    for _=1,30 do Precision.step() end
    assert(h.stops==1 and n==w.reads,'repeated work while locked')
    h.blocked.Menu=true;p.down=false;input(h,false)
    assert(target.ticking and not h.blocked.CounterToolsPrecision and h.blocked.Menu)
    target:aim(12);assert(target.CT_TargetX==12,'did not allow a new selection')
end)
check('release before a break restores aiming and does not stop the next click',function()
    local h,p,target,w=fixture()
    input(h,true);Precision.step();p.down=false;h.state=3;Precision.step()
    assert(target.ticking and h.stops==0)
    h.state=4;p.down=true;input(h,true);Precision.step();w.value=1;Precision.step()
    assert(h.stops==1)
end)
check('an already queued swing cannot land on a newly selected cell after release',function()
    for _,broken in ipairs({true,false}) do
        local h,p,target,w=fixture()
        input(h,true)
        local swing=obj()
        function swing:Stop() self.stopped=true end
        h.tool.AsyncTask_ToolTransform=swing
        if broken then w.value=1;Precision.step();assert(h.stops==1) end
        p.down=false;input(h,false);target:aim(12)
        assert(swing.stopped and not h.tool.AsyncTask_ToolTransform,'queued strike still live after release')
        assert(target.CT_TargetX==12 and not h.blocked.CounterToolsPrecision)
    end
end)
check('ordinary chisels, drills and unrelated tools never lock or query density',function()
    for _,class in ipairs({'BP_Tool_Chisel_C','BP_Tool_Chisel_HandDrill_C','BP_Tool_Chisel_PointedChisel_S_C','BP_Tool_Whetstone_C'}) do
        local h,p,target,w=fixture(class)
        input(h,true)
        function h:GetState() error('idle polling during non-precision work') end
        for i=1,20 do Precision.step() end
        assert(target.ticking and h.stops==0 and w.reads==0,class)
    end
end)
check('switching off or leaving releases only the precision lock',function()
    for _,action in ipairs({'disable','leave','switch'}) do
        local h,p,target,w,bench=fixture();input(h,true);Precision.step();w.value=1;Precision.step()
        assert(h.blocked.CounterToolsPrecision)
        if action=='disable' then Precision.bind(bench,p,false)
        elseif action=='leave' then Precision.bind(nil,nil,false)
        else h.tool=obj();Precision.step() end
        assert(not h.blocked.CounterToolsPrecision and h.stops==1,action)
    end
end)
check('a changed workpiece, lost selection or incomplete density sample cannot continue onto another cell',function()
    for _,action in ipairs({'world','ore','missing','lost','moved'}) do
        local h,p,target,w,bench=fixture();input(h,true);Precision.step()
        if action=='world' then bench.CurrentVoxelWorldCtl.CurrentVoxelWorld=obj()
        elseif action=='ore' then bench.CurrentVoxelWorldCtl=obj({CurrentVoxelWorld=w})
        elseif action=='lost' then target.selected=false
        elseif action=='moved' then target.CT_TargetX=20
        else w.missing=true end
        Precision.step();assert(h.stops==1 and h.blocked.CounterToolsPrecision,action)
        p.down=false;Precision.step()
    end
end)
check('holding without using, no target and disabled mode leave normal selection untouched',function()
    local h,p,target,w,bench=fixture()
    h.state=3;input(h,true);Precision.step();assert(target.ticking and w.reads==0)
    target.selected=false;h.state=4;input(h,true);Precision.step();assert(target.ticking and w.reads==0)
    Precision.bind(bench,p,false);target.selected=true;input(h,true);Precision.step()
    assert(target.ticking and w.reads==0 and h.stops==0)
end)

local function drillHit(tool)
    local hook=assert(hooks['/Script/Voxel.VoxelGCMC:ChiselWork'],'missing drill hook')
    local ref={get=function() return tool end}
    hook.pre(nil,ref)
    tool.hits=(tool.hits or 0)+1
    hook.post(nil,ref)
end
check('single drill stops after one native hit even when held and rearms on release',function()
    local h,p,target,w,bench=fixture('BP_Tool_Chisel_HandDrill_C')
    Precision.bind(bench,p,false,true)
    h.blocked.Menu=true
    for i=1,2 do
        p.down=true;h.state=4;input(h,true)
        assert(h.stops==i-1,'stopped before the actual hit')
        for j=1,40 do
            if h.state==4 then drillHit(h.tool) end
            Precision.step()
        end
        assert(h.tool.hits==i and h.stops==i and h.blocked.CounterToolsPrecision,'held drill repeated')
        p.down=false;input(h,false)
        assert(not h.blocked.CounterToolsPrecision and h.blocked.Menu)
    end
    assert(target.ticking and w.reads==0)
end)
check('single drill releases on lost mouse event, disable, tool change or leaving',function()
    for _,action in ipairs({'up','disable','switch','leave'}) do
        local h,p,target,w,bench=fixture('BP_Tool_Chisel_HandDrill_C')
        Precision.bind(bench,p,true,true);input(h,true);drillHit(h.tool)
        assert(h.blocked.CounterToolsPrecision)
        if action=='up' then p.down=false;Precision.step()
        elseif action=='switch' then h.tool=obj();Precision.step()
        elseif action=='disable' then Precision.bind(bench,p,true,false)
        else Precision.bind(nil,nil,false,false) end
        assert(not h.blocked.CounterToolsPrecision,action)
    end
end)
check('drill toggle ignores other tools, another actor, idle work and disabled drilling',function()
    local h,p,target,w,bench=fixture('BP_Tool_Chisel_HandDrill_C')
    Precision.bind(bench,p,true,true)
    drillHit(obj());h.state=3;drillHit(h.tool);h.state=4
    h.tool.class='BP_Tool_Chisel_C';drillHit(h.tool)
    h.tool.class='BP_Tool_Chisel_HandDrill_C';Precision.bind(bench,p,true,false)
    input(h,true);drillHit(h.tool);drillHit(h.tool)
    assert(h.stops==0 and w.reads==0)
end)
