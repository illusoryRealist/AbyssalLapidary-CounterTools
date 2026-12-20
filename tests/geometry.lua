-- 从补丁根目录运行 lua tests/geometry.lua
package.path = './Mods/CounterTools/Scripts/?.lua;' .. package.path
local function vec(x,y,z) return {X=x,Y=y,Z=z} end
local function obj(t)
    t = t or {}
    function t:IsValid() return true end
    function t:GetAddress() return tostring(self) end
    return t
end
local function param(t) return {get=function() return t end} end
local function put(dst,v) dst.X,dst.Y,dst.Z = v.X,v.Y,v.Z end
local function near(a,b) return math.abs(a-b)<1e-6 end
local function huge(_,_,c,h) put(c,vec(0,0,0)); put(h,vec(2^42,2^42,2^42)) end
local api = obj({GetActorBounds=huge})
local uiMat, oreMat = obj(), obj()
function StaticFindObject(path)
    if path:find('Widget3DPassThrough') then return uiMat end
    if path:find('MI_Unlit') or path:find('M_SimpleUnlit') then return nil end
    return api
end
local function asset(path)
    if path:find('MI_Unlit') then return oreMat end
    return StaticFindObject(path)
end
function FText(s) return {ToString=function() return s end} end
function FName(s) return s end
local function widget()
    local w=obj({children={}})
    function w:GetParent() return self.parent end
    function w:SetContent(content) self.children={content};content.parent=self end
    function w:AddChildToVerticalBox(child)
        self.children[#self.children+1]=child
        return obj({SetHorizontalAlignment=function() end})
    end
    w.AddChildToHorizontalBox=w.AddChildToVerticalBox
    function w:SetText(value) self.text=value:ToString() end
    function w:SetVisibility(v) self.visibility=v end
    local function noop() end
    w.AddToViewport,w.SetFont,w.SetShadowColorAndOpacity,w.SetShadowOffset=noop,noop,noop,noop
    w.SetAnchorsInViewport,w.SetAlignmentInViewport,w.SetColorAndOpacity=noop,noop,noop
    return w
end
function api:Create()
    local w=widget(); w.Host=widget(); w.TextBlock=widget(); w.Host:SetContent(w.TextBlock)
    return w
end
local tops={}
function api:GetWidgetPositionOnScreenByWorldLocation(_,w,top)
    local line=w.Host.children[1].children[1]
    local label=line.text or ''
    for _,part in ipairs(line.children) do label=label..part.text end
    tops[label]=top
end
local function world(x)
    local w=obj({VoxelSize=1, CustomWorldBounds={Min=vec(-2,-2,-2), Max=vec(2,2,2)}, GetActorBounds=huge})
    function w:GetTransform() return self end
    function w:GetActorScale3D() return vec(1,1,1) end
    function w:LocalToGlobal(p) return vec(x-p.Y, 20+p.X, 30+p.Z) end
    function w:GlobalToLocalFloatBP(p) return vec(p.Y-20,x-p.X,p.Z-30) end
    function w:K2_GetComponentsByClass()
        return {param(obj({IsVisible=function() return true end, K2_LineTraceComponent=function() return false end}))}
    end
    function w:AddComponentByClass()
        local mesh=obj()
        function mesh:SetCollisionEnabled(v) assert(v==0) end
        function mesh:SetGenerateOverlapEvents() end
        function mesh:SetCastShadow() end
        function mesh:CreateMeshSection_LinearColor(_,pts,tri)
            assert(#pts>0 and #tri>0)
            for _,p in ipairs(pts) do assert(math.max(math.abs(p.X),math.abs(p.Y),math.abs(p.Z))<4,'mesh outside ore') end
        end
        function mesh:CreateDynamicMaterialInstance(_,mat)
            assert(mat==oreMat,'unexpected widget material')
            return obj({SetVectorParameterValue=function(_,k,v)
                assert(k=='BaseColorFactor' and v.G>0.35 and v.G<0.6 and v.R==0 and v.B==0)
                w.colored=true
            end})
        end
        return mesh
    end
    return w
end
function api:TransformLocation(w,p) return w:LocalToGlobal(p) end
function api:InverseTransformLocation(w,p) return w:GlobalToLocalFloatBP(p) end
function api:TransformDirection(_,v) return vec(-v.Y,v.X,v.Z) end
function api:InverseTransformDirection(_,v) return vec(v.Y,-v.X,v.Z) end
function api:SpawnObject() local w=widget();w.DetectedVoxels={1};return w end
function api:GetValue() error('Value must be UObject or nil: VoxelDataTools:GetValue:World') end
local queries=0
function api:GetVoxelsValueAndMaterial(out,w,positions)
    assert(w.VoxelSize==1 and #positions>0)
    queries=queries+1
    for _,p in ipairs(positions) do
        local d=math.max(math.abs(p.X),math.abs(p.Y),math.abs(p.Z))
        -- 范围之外的坐标会被原生函数跳过，不占返回数组的下标。
        if d<=2 then out[#out+1]=param({Position=p,Value=d-1.5}) end
    end
end
function api:GetVoxelsInRadius(_,_,_,_,_,radius,_,data) assert(radius==2 and data.DetectedVoxels) end
local samples=0
local minerals=obj()
function minerals:GetRowNames() return {'green'} end
function minerals:FindRow(key) return key=='green' and {Color={R=0,G=1,B=0,A=1}} end
function api:GetDominantVoxelColor(w,_,_,contact,_,index,color,weight)
    index.OutIndex=0
    local v=w:GlobalToLocalFloatBP(contact)
    assert(near(math.max(math.abs(v.X),math.abs(v.Y),math.abs(v.Z)),1.2),'not first solid voxel')
    samples=samples+1
    color.R,color.G,color.B=0,1,0
    weight.OutAccumulatedValue=1
end
function api:LinearColorToColorNameText(c,prefix)
    assert(prefix and c.R==0 and c.G==1 and c.B==0)
    return FText('绿色')
end
local surface,panel = require('surface'),require('panel')
local a,b = world(100),world(200)
local failed = 0
local function check(name,test)
    local ok,err=pcall(test)
    if not ok then failed=failed+1 end
    print(ok and 'PASS' or 'FAIL',name,err or '')
end
check('overhead tags use each rotated ore, not the world box',function()
    b.CustomWorldBounds={Min=vec(0,-2,-1),Max=vec(4,4,9)}
    panel.updateOreTags(obj(),obj(),{{key=1,world=a,relic=true,result='遗物:有'},{key=2,world=b,relic=false,result='遗物:无'}})
    local count=0
    for label,p in pairs(tops) do
        count=count+1
        if label:find('【有】') then assert(near(p.X,100) and near(p.Y,20) and near(p.Z,37),p.Z)
        else assert(near(p.X,199) and near(p.Y,22) and near(p.Z,42),p.Z) end
    end
    assert(count==2)
end)
check('cached widget does not displace an available unlit material',function()
    assert(surface.prepare(asset,obj()).material==oreMat,'selected UI texture')
end)
check('noncolliding ore, skipped outside values, first surface, attached mesh',function()
    local s=surface.prepare(asset,minerals)
    local row={ore=obj({CurrentVoxelWorld=a,AsGood=true}),worldId=a:GetAddress()}
    local done,painted
    for i=1,400 do done,painted=surface.step(s,row); if done then break end end
    assert(done and painted==samples and samples>0 and a.colored and queries>0,'missing colored surface')
    assert(row.colors and row.colors[1]=='绿色')
end)
assert(failed==0,failed..' geometry tests failed')
