package.path='./Mods/CounterTools/Scripts/?.lua;'..package.path
local Loupe=require('loupe')
function FName(name) return {ToString=function() return name end} end
local function vec(x,y,z) return {X=x,Y=y,Z=z} end
local function key(p) return ('%d,%d,%d'):format(p.X,p.Y,p.Z) end
local function param(t) return {get=function() return t end} end
-- UE4SS 的结构体没有可选字段，访问不存在的字段会直接报错。
local function struct(name,t)
    return setmetatable(t,{__index=function(_,field)
        error(("[handle_unreal_property_value]: Was unable to retrieve property '%s' mapped to 'ScriptStruct /Script/%s'"):format(field:gsub('^%l',string.upper),name),2)
    end})
end
local n=0
local function obj(t)
    n=n+1
    t.addr=n
    function t:IsValid() return true end
    function t:GetAddress() return self.addr end
    return t
end
local function fixture(half)
    local world=obj({holes={},read={},batches=0})
    local data=obj({ContinuousMineralVoxelGroups={},TotalVoxelNum=(2*half+1)^3})
    local ore=obj({CurrentVoxelWorld=world,['Output Data']=data,marks={},known={},at={},now=0,times={}})
    ore.rowNames,ore.rowIndex,ore.groupName={},{},{}
    ore.colors={red={R=1,G=0,B=0,A=1},blue={R=0,G=0,B=1,A=1},green={R=0,G=1,B=0,A=1},
        stone={R=0.5,G=0.5,B=0.5,A=1},rock={R=0.3,G=0.3,B=0.3,A=1},anomaly={R=1,G=0,B=1,A=1}}
    local function rowColor(name) return ore.colors[name] or {R=0.6,G=0.4,B=0.2,A=1} end
    local function ensureRow(name)
        if not ore.rowIndex[name] then
            ore.rowNames[#ore.rowNames+1]=name
            ore.rowIndex[name]=#ore.rowNames
        end
    end
    local lens=obj({CurrentModeIndex=0,ShowingMonocle=false,CurrentPosition=vec(7,8,9),
        CurrentIdentification={MineralName={ToString=function() return 'old' end},MineralQuality=1,bAnomalyVariant=false}})
    ore.lens,ore.events=lens,0
    function lens:OnComplete_B2BD0E944782159759875B9CC8CEC324(...)
        assert(select('#',...)==0 and self.TraceVoxelWorldCtl==ore,'unexpected monocle target')
        local group=ore.at[key(self.CurrentPosition)]
        assert(ore.known[group.GroupId] and ore.events<#ore.marks,'unaccepted or repeated discovery')
        local info=group.MineralIdentificationInfo
        assert(self.CurrentIdentification.MineralName:ToString()==info.MineralName:ToString())
        assert(self.CurrentIdentification.MineralQuality==info.MineralQuality)
        assert(self.CurrentIdentification.bAnomalyVariant==info.bAnomalyVariant)
        ore.events=ore.events+1
        if ore.interrupt then error('event failed') end
    end
    local api=obj({})
    function api:GetTimeSeconds() return ore.now end
    function api:ScaleDurationBySpeedAttribute(ctx,duration,key,base)
        assert(ctx==lens and key:ToString()=='IdentifySpeed' and base==0.7,'wrong talent arguments')
        ore.times[#ore.times+1]=duration
        return duration*0.5
    end
    world.CustomWorldBounds=struct('Voxel.VoxelIntBox',{Min=vec(-half-2,-half-2,-half-2),Max=vec(half+3,half+3,half+3)})
    function world:IsCreated() return true end
    function api:GetBounds(w) assert(world==w);return {Min=w.CustomWorldBounds.Min} end
    function api:FindRow(name)
        if name=='missing' then return end
        return {GemRank=(name=='stone' or name=='Empty') and 0 or 1,Color=rowColor(name)}
    end
    function api:GetRowNames() return ore.rowNames end
    function api:GetSingleIndex(material)
        assert(type(material)=='table' and material.name,'wrong material struct')
        if ore.indexBroken then return nil end
        ensureRow(material.name)
        return ore.rowIndex[material.name]-1
    end
    function api:GetColor(material)
        assert(type(material)=='table' and material.name,'wrong material struct')
        return rowColor(material.name)
    end
    function api:GetVoxelsValueAndMaterial(out,w,ps)
        assert(w==world and #ps<=256,'wrong world or unbounded density batch')
        w.batches=w.batches+1
        for i=#ps,1,-1 do
            local p=ps[i]
            local k=key(p)
            assert(not w.read[k],'density queried twice for '..k)
            w.read[k]=true
            for axis,v in pairs(p) do
                local box=w.CustomWorldBounds
                assert(v>=box.Min[axis] and v<box.Max[axis],'outside native bounds: '..k)
            end
            local air=math.max(math.abs(p.X),math.abs(p.Y),math.abs(p.Z))>half or w.holes[k]
            if k~=w.missing then
                local material
                if not air then
                    local group=ore.at[k]
                    local name=(w.materials and w.materials[k]) or (group and ore.groupName[group]) or 'rock'
                    ensureRow(name)
                    material={name=name}
                end
                out[#out+1]=param({Position=p,Value=air and 1 or -1,Material=material})
            end
        end
    end
    function api:IsVoxelInIdentifiedContinuousMineralGroup(d,p)
        assert(d==data)
        return ore.known[assert(ore.at[key(p)]).GroupId] or false
    end
    function api:MarkContinuousMineralGroupIdentified(d,p,info)
        assert(d==data)
        local group=assert(ore.at[key(p)])
        assert(group.MineralIdentificationInfo==info,'expected native identification struct')
        assert(not ore.known[group.GroupId],'repeated identification')
        if ore.refuse then return false end
        ore.known[group.GroupId]=true
        ore.marks[#ore.marks+1]=key(p)
        return true
    end
    function ore:gem(name,...)
        local groups=data.ContinuousMineralVoxelGroups
        local group={GroupId=#groups,MineralIdentificationInfo={MineralName={ToString=function() return name end},MineralQuality=2,bAnomalyVariant=false},VoxelPositions={}}
        for i,p in ipairs({...}) do
            group.VoxelPositions[i]=struct('CoreUObject.IntVector',p)
            self.at[key(p)]=group
        end
        self.groupName[group]=name
        ensureRow(name)
        groups[#groups+1]=struct('Voxel.MineralContinuousVoxelGroup',group)
        return group.GroupId
    end
    function ore:hole(x,y,z) world.holes[key(vec(x,y,z))]=true end
    function StaticFindObject(path)
        if path=='/Script/Engine.Default__GameplayStatics' or path=='/Script/GCMC.Default__TalentTreeLibrary' then return api end
        if path=='/Script/Voxel.Default__VoxelGCMC' or path=='/Script/Voxel.Default__VoxelDataTools' or path=='/Script/Voxel.Default__VoxelBlueprintLibrary' then return api end
    end
    function ore:start() return Loupe.start(self,api,lens) end
    function ore:run()
        local job=self:start()
        for i=1,2000 do
            if Loupe.step(job) then return job,i end
            self.now=self.now+0.1
        end
        error('loupe did not terminate')
    end
    return ore,world,data
end
local function check(name,test)
    local ok,msg=pcall(test)
    print(ok and 'PASS' or 'FAIL',name,msg or '')
    assert(ok,msg)
end
check('cut ore uses its offset local bounds when the GetBounds result lacks Max',function()
    local o,w=fixture(6)
    w.CustomWorldBounds.Min=vec(1,-4,-3)
    w.CustomWorldBounds.Max=vec(7,4,5)
    o:gem('blue',vec(1,0,0))
    o:gem('blue',vec(4,0,0))
    o:gem('blue',vec(6,0,0))
    local job=o:run()
    assert(not job.skipped and job.identified==2 and o.events==2)
    assert(o.known[0] and not o.known[1] and o.known[2],'cut surface or buried twin misidentified')
end)
check('unavailable or empty local bounds skip the stone without sampling or discovery',function()
    for _,state in ipairs({'absent','empty','incomplete'}) do
        local o,w=fixture(3)
        o:gem('red',vec(3,0,0))
        if state=='absent' then w.CustomWorldBounds=nil
        elseif state=='empty' then w.CustomWorldBounds.Max.Z=w.CustomWorldBounds.Min.Z
        else w.CustomWorldBounds={Min=vec(-3,-3,-3)} end
        local job=o:run()
        assert(job.skipped and w.batches==0 and #o.times==0 and #o.marks==0 and o.events==0,state)
    end
end)
check('quality and IdentifySpeed determine game-time delay for each exposed group',function()
    for i,base in ipairs({0.4,0.4,0.4,0.6,1.1,1.5,2.5}) do
        local o,w,d=fixture(3)
        o:gem('red',vec(3,0,0))
        d.ContinuousMineralVoxelGroups[1].MineralIdentificationInfo.MineralQuality=i-1
        local job=o:start()
        assert(not Loupe.step(job) and not o.known[0],'skipped observation time')
        assert(#o.times==1 and o.times[1]==base,'wrong quality duration')
        local reads=w.batches
        o.now=base/2-0.01
        assert(not Loupe.step(job) and not o.known[0] and #o.times==1,'marked too early')
        o.now=base/2+0.01
        assert(Loupe.step(job) and o.known[0] and job.identified==1,'did not finish on game clock')
        assert(w.batches==reads,'rescanned while observing')
    end
end)
check('the next group is located during observation but still gets its own full delay',function()
    local o,w=fixture(9)
    o:gem('blue',vec(-9,0,0))
    local points={}
    for x=1,7 do for y=-5,5 do for z=-5,5 do points[#points+1]=vec(x,y,z) end end end
    table.insert(points,430,vec(9,0,0));table.insert(points,431,vec(8,0,0))
    o:gem('red',table.unpack(points))
    local job=o:start()
    assert(not Loupe.step(job))
    for i=1,12 do
        o.now=i*0.015
        assert(not Loupe.step(job) and #o.times==1 and o.events==0)
    end
    assert(w.read['9,0,0'],'next group was not prepared while observing')
    local reads=w.batches
    o.now=0.201
    assert(not Loupe.step(job) and o.known[0] and not o.known[1] and #o.times==2)
    assert(reads==w.batches,'prepared group was sampled again')
    o.now=0.399;assert(not Loupe.step(job) and not o.known[1])
    o.now=0.402;assert(Loupe.step(job) and o.known[1] and o.events==2)
end)
check('a long group with a single exposed tail starts without loading its whole interior',function()
    local o,w=fixture(9)
    local points={}
    for x=-4,8 do for y=-4,4 do for z=-4,4 do points[#points+1]=vec(x,y,z) end end end
    points[#points+1]=vec(9,0,0)
    o:gem('blue',table.unpack(points))
    local job=o:start()
    assert(not Loupe.step(job) and #o.times==1 and w.batches<12,'scanned full interior first')
    o.now=1;assert(Loupe.step(job) and o.marks[1]=='9,0,0')
end)
check('group changing or already identified while observing cannot trigger a second discovery',function()
    for _,change in ipairs({'cut','known','group','storage'}) do
        local o,w,d=fixture(3);o:gem('red',vec(3,0,0))
        local j=o:start();assert(not Loupe.step(j) and #o.times==1)
        if change=='cut' then d.TotalVoxelNum=d.TotalVoxelNum-1
        elseif change=='known' then o.known[0]=true
        elseif change=='storage' then o.InStorage=true
        else d.ContinuousMineralVoxelGroups[1].GroupId=2 end
        o.now=10
        assert(Loupe.step(j) and j.identified==0 and #o.marks==0,change)
    end
end)
check('a nonempty stone with no calculated groups is skipped rather than declared inspected',function()
    local o,w=fixture(3);local job=o:run()
    assert(job.skipped and #o.marks==0 and w.batches==0)
end)
check('one mark per exposed gem; hidden twin, empty material, known gem and covered color stay untouched',function()
    local o=fixture(6)
    o:gem('blue',vec(5,0,0),vec(6,0,0),vec(6,0,1))
    o:gem('blue',vec(-5,0,0))
    o:gem('Empty',vec(0,6,1))
    o:gem('red',vec(0,0,-6))
    o.known[o:gem('green',vec(0,-6,0))]=true
    local job=o:run()
    assert(job.identified==2 and table.concat(o.marks,';')=='6,0,0;0,0,-6')
    o.CurrentVoxelWorld.read={}
    assert(o:run().identified==0 and #o.marks==2,'second press repeated identification')
    assert(o.events==2 and #o.times==2,'original discovery event must run once per new gem')
end)
check('monocle target and identification restore after normal or interrupted original events',function()
    for _,interrupt in ipairs({false,true}) do
        local o,w,d=fixture(3);o:gem('anomaly',vec(3,0,0))
        d.ContinuousMineralVoxelGroups[1].MineralIdentificationInfo.bAnomalyVariant=true
        local old=obj({})
        o.lens.TraceVoxelWorldCtl=old
        o.interrupt=interrupt
        local ok,err=pcall(o.run,o)
        assert(ok~=interrupt and o.events==1,tostring(err))
        assert(o.lens.TraceVoxelWorldCtl==old and key(o.lens.CurrentPosition)=='7,8,9')
        local info=o.lens.CurrentIdentification
        assert(info.MineralName:ToString()=='old' and info.MineralQuality==1 and not info.bAnomalyVariant)
    end
end)
check('sealed cavities and diagonal-only air contacts do not expose a gem',function()
    local o=fixture(5)
    o:gem('blue',vec(0,0,0));o:hole(1,0,0);o:hole(2,0,0);o:hole(2,0,1)
    o:hole(3,1,1);o:hole(4,1,1);o:hole(5,1,1)
    o:gem('green',vec(-4,0,0));o:hole(-5,1,0)
    assert(o:run().identified==0 and #o.marks==0)
end)
check('an open recess with a single exposed voxel is detected even off the torch lattice',function()
    local o=fixture(9)
    o:gem('blue',vec(-3,-2,2));o:gem('red',vec(-2,-1,2))
    for x=-2,9 do o:hole(x,-2,2) end
    assert(o:run().identified==2 and #o.marks==2)
end)
check('a narrow slanted opening can expose a gem with all six axial views blocked',function()
    local o=fixture(9)
    o:gem('red',vec(0,0,0))
    for i=1,9 do o:hole(-i,0,i-1);o:hole(-i,0,i) end
    assert(o:run().identified==1 and o.events==1,'missed slanted sightline')
end)
check('an angled slit can reveal just the edge of a gem face',function()
    for _,sign in ipairs({-1,1}) do
        local o=fixture(8)
        o:gem('blue',vec(0,0,0))
        o:hole(1,0,0);o:hole(2,0,0)
        for x=2,8 do o:hole(x,sign,0) end
        -- y = 0.375 + 0.12 * distance crosses into the second row inside cell 2.
        local job=o:run()
        assert(job.identified==1 and o.events==1,'visible edge missed')
    end
end)
check('air around a bend does not reveal a gem behind the wall or start observing it',function()
    local o=fixture(9)
    for x=1,5 do o:hole(x,0,0) end
    for y=1,9 do o:hole(5,y,0) end
    o:gem('blue',vec(0,0,0))
    o:gem('blue',vec(5,-1,0))
    local job=o:run()
    assert(not o.known[0],'saw through the wall around the corner')
    assert(job.identified==1 and o.known[1] and #o.times==1 and o.events==1,'wrong target at the bend')
end)
check('a wide bent bore rules out the hidden face without rereading the same point for every ray',function()
    local o,w,d=fixture(21)
    for z=-3,3 do
        for x=1,15 do for y=-3,3 do o:hole(x,y,z) end end
        for y=1,21 do for x=9,15 do o:hole(x,y,z) end end
    end
    o:gem('red',vec(0,0,0))
    local group=d.ContinuousMineralVoxelGroups[1]
    local points,reads=group.VoxelPositions,0
    group.VoxelPositions=setmetatable({},{
        __len=function() return #points end,
        __index=function(_,i) reads=reads+1;return points[i] end,
    })
    local clock=os.clock
    os.clock=function() return 0 end
    local job,frames=o:run()
    os.clock=clock
    assert(not job.skipped and job.identified==0 and #o.times==0,'bore revealed hidden face')
    assert(frames<=16 and reads<=frames+1,('bore search: %d ticks, %d point reads'):format(frames,reads))
end)
check('an empty voxel left in stale group data cannot be marked',function()
    local o=fixture(4);o:gem('blue',vec(4,0,0));o:hole(4,0,0)
    assert(o:run().identified==0 and #o.marks==0)
end)
check('empty material and already identified minerals require no density queries',function()
    local o,w=fixture(5);o:gem('Empty',vec(0,5,0));o.known[o:gem('stone',vec(-5,0,0))]=true;o.known[o:gem('red',vec(0,0,5))]=true
    assert(o:run().identified==0 and w.batches==0)
end)
check('batch processing yields and aborts before marking if the stone changes',function()
    for _,reason in ipairs({'cut','world','recalc','storage','data','group'}) do
        local o,w,d=fixture(12)
        local points={}
        for i=-5,5 do for j=-5,5 do for k=-4,4 do points[#points+1]=vec(i,j,k) end end end
        o:gem('blue',table.unpack(points));o:gem('blue',vec(12,0,0))
        local job=o:start();assert(not Loupe.step(job) and #o.marks==0,'unbounded first tick')
        if reason=='cut' then d.TotalVoxelNum=d.TotalVoxelNum-1
        elseif reason=='world' then o.CurrentVoxelWorld=obj({})
        elseif reason=='recalc' then o.Calculating=true
        elseif reason=='storage' then o.InStorage=true
        elseif reason=='data' then o['Output Data']=obj({})
        else d.ContinuousMineralVoxelGroups[1].GroupId=99 end
        assert(Loupe.step(job) and job.skipped and #o.marks==0,reason)
    end
end)
check('large sealed air space stays internal across frames and later exposed groups still work',function()
    local o=fixture(9);o:gem('a',vec(7,0,0));o:gem('b',vec(-9,2,3))
    for i=-6,6 do for j=-6,6 do for k=-6,6 do o:hole(i,j,k) end end end
    local job,frames=o:run()
    assert(frames>1 and job.identified==1 and o.marks[1]=='-9,2,3')
end)
check('a missing density response does not create an opening',function()
    local o,w=fixture(5);o:gem('red',vec(4,0,0));w.missing='5,0,0'
    local ok=pcall(o.run,o)
    assert(not ok and #o.marks==0,'missing sample must not count as air')
end)
check('native refusal cannot be reported as an identification',function()
    local o=fixture(3);o:gem('red',vec(-3,0,0));o.refuse=true
    local ok=pcall(o.run,o)
    assert(not ok and #o.marks==0 and o.events==0 and not o.lens.TraceVoxelWorldCtl)
end)

check('missing counter data cannot count as an inspected ore',function()
    local o,w,d=fixture(3)
    d.TotalVoxelNum=0
    assert(o:run().skipped,'empty data reported as inspected')
end)
check('a wrapped inner group cannot be identified through another mineral on the surface',function()
    local o,w=fixture(4)
    o:gem('blue',vec(4,0,0))
    w.materials={[key(vec(4,0,0))]='red'}
    local job=o:run()
    assert(job.identified==0 and #o.marks==0 and o.events==0,'identified inner mineral through outer surface mineral')
end)
check('color check blocks wrapped mineral when the material index is unavailable',function()
    local o,w=fixture(4)
    o:gem('blue',vec(4,0,0))
    w.materials={[key(vec(4,0,0))]='red'}
    o.indexBroken=true
    local job=o:run()
    assert(job.identified==0 and #o.marks==0 and o.events==0,'color fallback identified inner mineral')
end)
check('color check keeps exposed gems identifiable when the material index is unavailable',function()
    local o,w=fixture(4)
    o:gem('blue',vec(4,0,0))
    o:gem('red',vec(-4,0,0))
    o.indexBroken=true
    local job=o:run()
    assert(job.identified==2 and #o.marks==2 and o.events==2,'color fallback blocked exposed gems')
end)

check('zero-result scans separate filtering, known groups, invalid density, cover and obstructed view',function()
    for _,reason in ipairs({'空坐标','空材质','已鉴定','坐标越界','非实心','无邻接空气','封闭空气','视线遮挡'}) do
        local o,w,d=fixture(7)
        o:gem(reason=='空材质' and 'Empty' or 'red',vec(0,0,0))
        if reason=='空坐标' then d.ContinuousMineralVoxelGroups[1].VoxelPositions={}
        elseif reason=='已鉴定' then o.known[0]=true
        elseif reason=='坐标越界' then d.ContinuousMineralVoxelGroups[1].VoxelPositions[1]=vec(20,0,0);o.at['20,0,0']=d.ContinuousMineralVoxelGroups[1]
        elseif reason=='非实心' then o:hole(0,0,0)
        elseif reason=='封闭空气' then o:hole(1,0,0)
        elseif reason=='视线遮挡' then
            for x=1,4 do o:hole(x,0,0) end
            for y=1,7 do o:hole(4,y,0) end
        end
        local job=o:run()
        assert(job.identified==0 and Loupe.outcome(job)==reason,reason)
    end
end)

check('zero-rank surface minerals use normal timers and never reveal covered twins or empty cells',function()
    local o,w,d=fixture(5)
    o:gem('stone',vec(5,0,0));o:gem('stone',vec(-5,0,0))
    o:gem('stone',vec(0,4,0));o:gem('Empty',vec(0,-5,0))
    o.known[o:gem('stone',vec(0,0,5))]=true
    local job=o:run()
    assert(job.identified==2 and o.events==2 and #o.times==2,'missed zero-rank groups')
    assert(o.known[0] and o.known[1] and not o.known[2] and not o.known[3])
end)
