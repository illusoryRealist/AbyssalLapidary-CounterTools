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
local tools,handlingClass,precisionClass,library=obj(),obj(),obj(),obj()
function library:GetColor(material)
    if type(material.color)~='table' then error('bad material') end
    return material.color
end
function StaticFindObject(path)
    if path=='/Script/Voxel.Default__VoxelDataTools' then return tools end
    if path=='/Script/Voxel.Default__VoxelBlueprintLibrary' then return library end
    if path=='/Script/GCMC.ToolHandlingComponent' then return handlingClass end
    if path=='/Script/GCMC.PrecisionChiselComponent' then return precisionClass end
    error('unexpected object '..path)
end
local function pkey(x,y,z) return ('%d,%d,%d'):format(x,y,z) end
local function input(handler,pressed)
    local h=assert(hooks['/Script/GCMC.ToolHandlingComponent:'..(pressed and 'HandleUsePressed' or 'HandleUseReleased')],'missing native input hook')
    local ref={get=function() return handler end}
    h.pre(ref)
    if not pressed then handler.state=3 end
    if h.post then h.post(ref) end
end
local function fixture(class,chain)
    Precision.bind(nil,nil,false)
    local player=obj({down=true})
    function player:IsInputKeyDown(key) assert(key.KeyName=='LeftMouseButton');return self.down end
    local world=obj({value=-1,reads=0,values={},colors={}})
    function world:IsCreated() return true end
    local ore=obj({CurrentVoxelWorld=world})
    local bench=obj({CurrentVoxelWorldCtl=ore})
    local target=obj({CT_TargetX=-3,CT_TargetY=4,CT_TargetZ=8,CT_TargetBusy=0,ticking=true,selected=true})
    function target:HasPrecisionTarget() return self.selected and self.CT_TargetBusy==0 end
    function target:IsComponentTickEnabled() return self.ticking end
    function target:SetComponentTickEnabled(on) self.ticking=on end
    function target:aim(x,y,z)
        if self.ticking then
            self.CT_TargetX=x
            if y then self.CT_TargetY=y;self.CT_TargetZ=z end
        end
    end
    local tool=obj({PrecisionTarget=target,class=class or 'BP_Tool_Chisel_Precision_C'})
    function tool:GetFullName() return self.class..' /Game/Test' end
    local handler=obj({state=4,tool=tool,blocked={},stops=0,presses=0})
    function handler:GetOwner() return bench end
    function handler:GetState() return self.state end
    function handler:GetHeldTool() return self.tool end
    function handler:SetUseBlocked(reason,on)
        assert(reason=='CounterToolsPrecision')
        self.blocked[reason]=on or nil
        if on then self.stops=self.stops+1;self.state=3 end
    end
    function handler:HandleUsePressed() self.presses=self.presses+1;self.state=4 end
    function bench:GetComponentByClass(cls) assert(cls==handlingClass);return handler end
    function tools:GetVoxelsValueAndMaterial(out,w,positions)
        assert(world==w and #positions==1 and target.CT_TargetBusy==0,'invalid or concurrent sample')
        local p=positions[1]
        assert(p.X==target.CT_TargetX and p.Y==target.CT_TargetY and p.Z==target.CT_TargetZ,'queried a different target')
        w.reads=w.reads+1
        if w.missing then return end
        local k=pkey(p.X,p.Y,p.Z)
        local value=w.values[k]
        if value==nil then value=w.value end
        local color=w.colors[k] or {R=0.1,G=0.2,B=0.3,A=0.4}
        if w.badColor then color='bad' elseif w.noColor then color=nil end
        out[1]={get=function() return {Position=p,Value=value,Material={color=color}} end}
    end
    Precision.bind(bench,player,true,false,chain)
    return handler,player,target,world,bench
end
local function check(name,f)
    local old=print
    print=function() end
    local ok,err=pcall(f)
    print=old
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

local function chainFixture()
    local h,p,target,w,bench=fixture(nil,true)
    input(h,true);Precision.step()
    w.values[pkey(-3,4,8)]=1
    Precision.step()
    assert(target.ticking and not h.blocked.CounterToolsPrecision and h.stops==0,'did not wait for next target')
    return h,p,target,w,bench
end
check('chain continues on the next region when it is the same ore',function()
    local h,p,target,w=fixture(nil,true)
    input(h,true);Precision.step()
    local swing=obj()
    function swing:Stop() self.stopped=true end
    h.tool.AsyncTask_ToolTransform=swing
    w.values[pkey(-3,4,8)]=1
    Precision.step()
    assert(h.stops==0 and not h.blocked.CounterToolsPrecision and h.state==4,'stopped in chain mode')
    assert(target.ticking and not swing.stopped,'froze retargeting or stopped the swing loop')
    local before=w.reads
    target:aim(-2,4,8)
    w.values[pkey(-2,4,8)]=-0.4
    Precision.step()
    assert(h.stops==0 and not target.ticking,'did not lock same-material next region')
    assert(target.CT_TargetX==-2 and w.reads==before+1)
    assert(not swing.stopped and h.tool.AsyncTask_ToolTransform==swing,'stopped original swing loop')
    w.values[pkey(-2,4,8)]=1
    Precision.step()
    assert(h.stops==0 and target.ticking,'did not wait again after next break')
end)
check('chain stops when the next region is a different ore',function()
    local h,p,target,w=chainFixture()
    local swing=obj()
    function swing:Stop() self.stopped=true end
    h.tool.AsyncTask_ToolTransform=swing
    target:aim(-2,4,8)
    w.values[pkey(-2,4,8)]=-0.5
    w.colors[pkey(-2,4,8)]={R=0.7,G=0.2,B=0.3,A=0.4}
    Precision.step()
    assert(h.stops==1 and h.blocked.CounterToolsPrecision and h.state==3,'did not stop on different ore')
    assert(swing.stopped and not h.tool.AsyncTask_ToolTransform,'different ore swing not cancelled')
    Precision.step();assert(h.stops==1,'repeated stop while blocked')
    p.down=false;Precision.step()
    assert(not h.blocked.CounterToolsPrecision and target.ticking)
end)
check('paused stop resumes chiseling when the next selection is the same ore',function()
    local h,p,target,w=chainFixture()
    local swing=obj()
    function swing:Stop() self.stopped=true end
    h.tool.AsyncTask_ToolTransform=swing
    target:aim(-2,4,8)
    w.values[pkey(-2,4,8)]=-0.5
    w.colors[pkey(-2,4,8)]={R=0.7,G=0.2,B=0.3,A=0.4}
    Precision.step()
    assert(h.stops==1 and h.blocked.CounterToolsPrecision and h.state==3 and swing.stopped,'did not pause on different ore')
    assert(target.ticking,'paused state stopped watching the target')
    Precision.step()
    assert(h.stops==1 and h.blocked.CounterToolsPrecision and h.presses==0,'repeated work at the paused cell')
    target:aim(-1,4,8);w.values[pkey(-1,4,8)]=1
    Precision.step()
    assert(h.stops==1 and h.blocked.CounterToolsPrecision and h.presses==0,'resumed from an empty cell')
    target:aim(0,4,8);w.values[pkey(0,4,8)]=-0.5
    Precision.step()
    assert(h.state==4 and not h.blocked.CounterToolsPrecision and h.presses==1,'did not resume on the same ore')
    assert(not target.ticking and target.CT_TargetX==0,'resumed cell was not locked')
    w.values[pkey(0,4,8)]=1
    Precision.step()
    assert(h.stops==1 and target.ticking and h.state==4,'resumed ore did not continue chaining')
end)
check('paused stop stays safe through a different ore, world change, disable or resume failure',function()
    for _,action in ipairs({'different','world','disable','fail'}) do
        local h,p,target,w,bench=chainFixture()
        target:aim(-2,4,8);w.values[pkey(-2,4,8)]=-0.5
        w.colors[pkey(-2,4,8)]={R=0.7,G=0.2,B=0.3,A=0.4}
        Precision.step()
        assert(h.stops==1 and h.blocked.CounterToolsPrecision and target.ticking,action)
        if action=='different' then
            target:aim(-1,4,8);w.values[pkey(-1,4,8)]=-0.5
            w.colors[pkey(-1,4,8)]={R=0.8,G=0.2,B=0.3,A=0.4}
        elseif action=='world' then
            bench.CurrentVoxelWorldCtl.CurrentVoxelWorld=obj()
        elseif action=='disable' then
            Precision.bind(bench,p,true,false,false)
        else
            function h:HandleUsePressed() error('use refused') end
            target:aim(0,4,8);w.values[pkey(0,4,8)]=-0.5
        end
        Precision.step()
        assert(h.stops==(action=='fail' and 2 or 1) and h.blocked.CounterToolsPrecision,action)
        assert(h.state==3 and (target.ticking or action=='world'),action)
        if action=='disable' then assert(h.presses==0,'resumed after chain was disabled') end
        p.down=false;Precision.step()
        assert(not h.blocked.CounterToolsPrecision and target.ticking,action)
    end
end)
check('chain waits through busy, missing and unchanged selections',function()
    local h,p,target,w=chainFixture()
    local reads=w.reads
    target.CT_TargetBusy=1;target:aim(-2,4,8)
    Precision.step();assert(h.stops==0 and w.reads==reads)
    target.CT_TargetBusy=0;target.selected=false
    Precision.step();assert(h.stops==0 and w.reads==reads)
    target.selected=true
    target.CT_TargetX,target.CT_TargetY,target.CT_TargetZ=-3,4,8
    Precision.step();assert(h.stops==0 and w.reads==reads and target.ticking)
    target:aim(-2,4,8)
    w.values[pkey(-2,4,8)]=-0.5
    Precision.step()
    assert(h.stops==0 and not target.ticking,'failed to continue after waiting states')
end)
check('chain stops when the next selection cannot be confirmed',function()
    for _,case in ipairs({'missing','air','bad','nil'}) do
        local h,p,target,w=chainFixture()
        target:aim(-2,4,8)
        if case=='missing' then w.missing=true
        elseif case=='air' then w.values[pkey(-2,4,8)]=1
        else
            w.values[pkey(-2,4,8)]=-0.5
            w.badColor=case=='bad'
            w.noColor=case=='nil'
        end
        Precision.step()
        assert(h.stops==1 and h.blocked.CounterToolsPrecision,case)
        p.down=false;Precision.step()
    end
end)
check('chain falls back to the original stop when the ore material is unreadable',function()
    for _,mode in ipairs({'badColor','noColor'}) do
        local h,p,target,w=fixture(nil,true)
        w[mode]=true
        input(h,true);Precision.step()
        w.value=1;Precision.step()
        assert(h.stops==1 and h.blocked.CounterToolsPrecision and not target.ticking,mode)
    end
end)
check('chain releases on mouse up or world change and stops when switched off while waiting',function()
    for _,action in ipairs({'up','world','disable'}) do
        local h,p,target,w,bench=chainFixture()
        local swing=obj()
        function swing:Stop() self.stopped=true end
        h.tool.AsyncTask_ToolTransform=swing
        if action=='up' then
            p.down=false;Precision.step()
            assert(swing.stopped and not h.blocked.CounterToolsPrecision and target.ticking and h.stops==0,'release')
        elseif action=='world' then
            bench.CurrentVoxelWorldCtl.CurrentVoxelWorld=obj()
            Precision.step()
            assert(h.stops==1 and h.blocked.CounterToolsPrecision and swing.stopped,'world change')
        else
            Precision.bind(bench,p,true,false,false)
            Precision.step()
            assert(h.stops==1 and h.blocked.CounterToolsPrecision and swing.stopped,'disable chain')
        end
        p.down=false;Precision.step()
    end
end)
check('chain has no effect while precision auto-stop is disabled',function()
    local h,p,target,w,bench=fixture()
    Precision.bind(bench,p,false,false,true)
    input(h,true)
    for _=1,5 do Precision.step() end
    assert(target.ticking and w.reads==0 and h.stops==0)
end)
check('original stop while held pauses and resumes on the same ore',function()
    local h,p,target,w,bench=fixture(nil,true)
    h.tool.Pressing=true
    input(h,true);Precision.step()
    w.values[pkey(-3,4,8)]=1
    Precision.step()
    assert(target.ticking and h.stops==0)
    h.tool.Pressing=false
    Precision.step()
    assert(h.stops==1 and h.blocked.CounterToolsPrecision and h.state==3 and target.ticking,'did not pause on original stop')
    target:aim(-2,4,8);w.values[pkey(-2,4,8)]=-0.5
    Precision.step()
    assert(h.state==4 and not h.blocked.CounterToolsPrecision and h.presses==1,'did not resume after original stop')
    assert(not target.ticking and target.CT_TargetX==-2)
end)
check('release event while the mouse is still held becomes a resumable pause',function()
    local h,p,target,w=chainFixture()
    input(h,false) -- p.down 仍为 true：原版提前松开但左键实际还按着
    assert(h.stops==1 and h.blocked.CounterToolsPrecision and h.state==3 and target.ticking,'did not pause')
    target:aim(-2,4,8);w.values[pkey(-2,4,8)]=-0.5
    Precision.step()
    assert(h.state==4 and not h.blocked.CounterToolsPrecision and h.presses==1,'did not resume while still held')
    assert(not target.ticking)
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
    Precision.bind(bench,p,false,true,true)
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
