-- 从包含 Mods 的目录运行：验证紧凑工具栏、矿石上方悬浮标签、常显开关、原生安全材质加载与工作台抛光开关
package.path = './Mods/CounterTools/Scripts/?.lua;' .. package.path

local function obj(fields)
    fields = fields or {}
    function fields:IsValid() return true end
    function fields:GetAddress() return tostring(self) end
    return fields
end
local function param(value)
    return setmetatable({get=function() return value end}, {__index=function() return {} end})
end
local function vec(x,y,z) return {X=x,Y=y,Z=z} end
local function set(dst,src) for k,v in pairs(src) do dst[k]=v end end

function FText(t) return {ToString=function() return tostring(t) end} end
function FName(s) return s=='None' and FText(s) or s end

-- 回归防护：绝不允许调用 UE4SS LoadAsset（UE 5.7 会导致主线程卡死）
function LoadAsset() error('FORBIDDEN: UE4SS LoadAsset freezes UE 5.7 GameThread!') end

local function collectTexts(node, out)
    out = out or {}
    if not node then return out end
    if node._vis == 1 then return out end
    if node._kind == 'Text' and node.Host._content~=node.TextBlock then
        local root=node.Host._content
        for _,line in ipairs(root._children) do
            local text=''
            for _,b in ipairs(line.text and {line} or line._children) do text=text..b.text end
            out[#out+1]={text=text}
        end
        return out
    end
    if node.TextBlock and node.TextBlock.text and node.TextBlock.text ~= '' then
        out[#out+1] = {text = node.TextBlock.text, color = node.TextBlock.color}
    end
    if node._content then collectTexts(node._content, out) end
    if node.NamedSlot and node.NamedSlot._content then collectTexts(node.NamedSlot._content, out) end
    if node._children then
        for _, c in ipairs(node._children) do collectTexts(c, out) end
    end
    return out
end

local function hasText(node, pattern)
    for _, item in ipairs(collectTexts(node)) do
        if item.text:find(pattern) then return true, item end
    end
    return false
end

local hooks = {}
function RegisterHook(name, pre, post) hooks[name] = {pre=pre, post=post} end
function RegisterKeyBind() error('RegisterKeyBind should NOT be called (button-only UI)') end

local BTN_CLICK = '/Game/AGCMC/UIMisc/WBPs/WBP_GCMCButton.WBP_GCMCButton_C:BndEvt__WBP_Button_Button_K2Node_ComponentBoundEvent_0_OnButtonClickedEvent__DelegateSignature'
local TGL_CLICK = '/Game/AGCMC/UIMisc/WBPs/WBP_GCMCToggle.WBP_GCMCToggle_C:BndEvt__WBP_GCMCToggle_Button_Hit_K2Node_ComponentBoundEvent_0_OnButtonClickedEvent__DelegateSignature'

local viewportWidgets = {}
local createdButtons = {}
local createdToggles = {}

local function makeBaseWidget(kind)
    local w = obj({_kind = kind, _vis = 0, _children = {}})
    function w:SetVisibility(v) self._vis = v end
    function w:SetRenderOpacity(v) self._opacity = v end
    function w:RemoveFromParent()
        self._removed = true
        if self._parent and self._parent._children then
            for i, c in ipairs(self._parent._children) do
                if c == self then table.remove(self._parent._children, i); break end
            end
        end
        self._parent = nil
        for i, v in ipairs(viewportWidgets) do
            if v == self then table.remove(viewportWidgets, i); break end
        end
    end
    function w:GetParent() return self._parent end
    function w:SetContent(c) self._content = c; if c then c._parent = self end; return obj() end
    function w:AddChildToVerticalBox(c)
        self._children[#self._children+1] = c; c._parent = self
        return obj({SetPadding=function() end, SetHorizontalAlignment=function() end})
    end
    function w:AddChildToHorizontalBox(c)
        self._children[#self._children+1] = c; c._parent = self
        return obj({SetPadding=function() end, SetVerticalAlignment=function() end})
    end
    function w:SetMaxDesiredWidth(v) self._maxW = v end
    function w:SetMinDesiredWidth(v) self._minW = v end
    function w:SetWidthOverride(v) self._w = v end
    function w:SetHeightOverride(v) self._h = v end
    function w:SetSize(v) self._sz = v end
    return w
end

local function makeTextBlock()
    local block = obj({text='', color=nil})
    function block:SetText(t) self.text = t:ToString() end
    function block:GetText() return FText(self.text) end
    function block:SetColorAndOpacity(sc) self.color = sc.SpecifiedColor end
    function block:SetAutoWrapText() end
    function block:SetJustification(j) self.just = j end
    function block:GetParent() return self._parent end
    function block:SetFont(f) self.font=f end
    function block:SetShadowColorAndOpacity(v) self.shadow=v end
    function block:SetShadowOffset(v) self.offset=v end
    function block:SetVisibility(v) self._vis=v end
    return block
end
local function makeTextWidget()
    local block=makeTextBlock()
    local w = makeBaseWidget('Text')
    w.Host=makeBaseWidget('SizeBox');w.Host:SetContent(block)
    w.TextBlock = block
    function w:Refresh() end
    function w:AddToViewport(z) self._z = z; viewportWidgets[#viewportWidgets+1] = self end
    function w:SetAnchorsInViewport() end
    function w:SetAlignmentInViewport(a) self._align = a end
    function w:SetPositionInViewport(p, dpi) self._pos = p; self._dpi = dpi end
    return w
end

local function makeWindowWidget()
    local w = makeBaseWidget('Window')
    w.NamedSlot = makeBaseWidget('NamedSlot')
    w.Border = obj({SetPadding=function() end})
    function w:SetWindowStyle(s) self._style = s end
    function w:RefreshWindowStyle() end
    function w:IsInViewport() return self._z ~= nil and not self._removed end
    function w:AddToViewport(z) self._z = z; self._removed = false; viewportWidgets[#viewportWidgets+1] = self end
    function w:SetAnchorsInViewport() end
    function w:SetAlignmentInViewport(a) self._align = a end
    function w:SetPositionInViewport(p, dpi) self._pos = p; self._dpi = dpi end
    return w
end

local function makeButtonWidget()
    local w = makeBaseWidget('Button')
    w.DisplayText = makeTextWidget()
    w.Button = obj({_pressed = false, IsPressed = function(self) return self._pressed end})
    w._safeText = nil
    function w:Refresh()
        if self._safeText then self.DisplayText.TextBlock:SetText(self._safeText) end
    end
    function w:SetSelected(v) self._selected = v end
    function w:SetHighlighted(v) self._highlighted = v end
    function w:SetEnable(v) self._enabled = v end
    function w:SetIsEnabled(v) self._isEnabled = v end
    function w:click()
        local h = hooks[BTN_CLICK]
        assert(h and h.pre, 'Button click PreCallback hook not registered')
        h.pre(param(self))
        if h.post then h.post(param(self)) end
    end
    setmetatable(w, {
        __newindex = function(self, k, v)
            assert(k ~= 'Text', 'FORBIDDEN: direct FTextProperty write btn.Text overflows UE 5.7 FText!')
            rawset(self, k, v)
        end
    })
    createdButtons[#createdButtons+1] = w
    return w
end

local function makeToggleWidget()
    local w = makeBaseWidget('Toggle')
    w.IsOn = false
    w.Button_Hit = obj({IsFocusable = true})
    w.Text_Label = makeTextWidget()
    function w:SetText(t) self._label = t:ToString(); self.Text_Label.TextBlock:SetText(t) end
    function w:SetIsOn(v) self.IsOn = v and true or false end
    function w:click()
        self.IsOn = not self.IsOn
        local h = hooks[TGL_CLICK]
        if h and h.pre then h.pre(param(self)) end
        if h and h.post then h.post(param(self)) end
    end
    createdToggles[#createdToggles+1] = w
    return w
end

local function findButton(label,bar)
    for _, b in ipairs(createdButtons) do
        if b.DisplayText.TextBlock.text:find(label, 1, true) then
            if not bar then return b end
            local p=b:GetParent()
            while p do
                if p==bar.NamedSlot._content then return b end
                p=p:GetParent()
            end
        end
    end
end

local function findToggle(label,bar)
    for _, t in ipairs(createdToggles) do
        if (t._label or ''):find(label, 1, true) then
            if not bar then return t end
            local p=t:GetParent()
            while p do
                if p==bar.NamedSlot._content then return t end
                p=p:GetParent()
            end
        end
    end
end

local function findVisibleOreTags()
    local out = {}
    for _, w in ipairs(viewportWidgets) do
        if w._kind == 'Text' and w._z and w._z < 0 and w._vis ~= 1 then
            out[#out+1] = w
        end
    end
    return out
end

-- 矿石与柜台模拟（不同世界 X 坐标以便验证 3D->2D 投影定位到各自矿石上方）
local function part(depth)
    return obj({IsVisible=function() return true end,
        K2_LineTraceComponent=function(_,a,b,_,_,_,p,n)
            set(n,vec(0,0,0))
            for _,k in ipairs({'X','Y','Z'}) do
                if a[k]~=b[k] then n[k]=a[k]>b[k] and 1 or -1 end
                p[k]=(a[k]+b[k])*0.5+n[k]*depth
            end
            return true
        end})
end

local function ore(relic, worldX, disableCollision)
    local w=obj({VoxelSize=1, _wx=worldX or 0, _noCol=disableCollision})
    function w:K2_GetComponentsByClass()
        if self._noCol then
            return {param(obj({IsVisible=function() return true end, K2_LineTraceComponent=function() return false end}))}
        end
        return {param(part(0.1)),param(part(0.5))}
    end
    function w:GetActorBounds(_,c,h) set(c,vec(0,0,0)); set(h,vec(0.5,0.5,0.5)) end
    function w:GetTransform() return {} end
    function w:GetActorScale3D() return vec(1,1,1) end
    function w:GlobalToLocalFloatBP(p) return vec(p.X, p.Y, p.Z) end
    function w:LocalToGlobal(p) return vec(p.X, p.Y, p.Z) end
    function w:AddComponentByClass()
        local mesh=obj()
        function mesh:SetCollisionEnabled(v) assert(v==0) end
        function mesh:SetGenerateOverlapEvents(v) assert(not v) end
        function mesh:SetCastShadow(v) assert(not v) end
        function mesh:CreateMeshSection_LinearColor(_,points,triangles)
            -- 单个实心体素的 6 个棱交点与 8 个外表面三角形。
            assert(#points==6 and #triangles==24, ('mesh %d/%d'):format(#points,#triangles))
            for _,p in ipairs(points) do assert(math.abs(math.sqrt(p.X^2+p.Y^2+p.Z^2)-0.56)<1e-5) end
        end
        function mesh:CreateDynamicMaterialInstance()
            return obj({SetVectorParameterValue=function(_,_,c)
                assert(c.R>0.35 and c.R<0.6 and c.B==0 and (c.G==0 or c.G==c.R) and math.abs(c.A-0.64)<1e-6,'incorrect display brightness')
                mesh.painted=true;mesh.tint=c.G/c.R
            end})
        end
        function mesh:GetOwner() return w end
        function mesh:SetVisibility(b) self.hidden=not b end
        function mesh:IsVisible() return not self.hidden and not self.destroyed end
        function mesh:K2_DestroyComponent() self.destroyed=true end
        w.mesh=mesh
        return mesh
    end
    local o=obj({CurrentVoxelWorld=w,AsGood=true,['Output Data']=obj(),calls=0})
    function o:GetFullName() return 'BP_VoxelWorldCtl_C '..tostring(self) end
    function o:HaveRelicActorContained(out) out.Have=relic; self.calls=self.calls+1 end
    function o:IsHavingCorruption(out) out.HaveCorruption=not relic end
    return o
end

-- 矿石 a 用原版碰撞命中，矿石 b 模拟柜台无碰撞（走 SDF 步进兜底！）
local a,b,stored,later=ore(true, 100, false),ore(false, 200, true),ore(true, 300, false),ore(false, 400, false)
stored.InStorage=true
local function group(...) return {VoxelWorldCtls_3_F4450F434BEB65E40D1D679EDEBA44FA={...}} end
local guest=obj({GetFName=function() return {ToString=function() return 'OreMerchant' end} end})

local currentPawn = obj({GetClass=function() return obj({GetFullName=function() return 'BP_PlayerCharacter_C' end}) end})
local desk = obj({
    GuestOnTable=true,
    CurrentGuest={IntEnt_2_50CE0CF044FE40080E9BF0A223CAB5F6=guest},
    VoxelWorldCtlsArrayss={Find=function(_,who)
        assert(who==guest)
        return param({VoxelWorldCtlsArrays_5_F4450F434BEB65E40D1D679EDEBA44FA={group(a,b,stored),group(later)}})
    end},
    GetClass=function() return obj({GetFullName=function() return 'BlueprintGeneratedClass BP_ReceptionTable_C' end}) end,
    IsPlayerControlled=function(self) return currentPawn == self end,
})
local workbench = obj({
    GetClass=function() return obj({GetFullName=function() return 'BlueprintGeneratedClass BP_Workbench_C' end}) end,
    IsPlayerControlled=function(self) return currentPawn == self end,
})

local mockHandling=obj({state=3})
function mockHandling:GetState() return self.state end
function mockHandling:GetHeldTool() return self.tool end
function mockHandling:HandleUsePressed() self.presses=(self.presses or 0)+1;self.state=4 end
function workbench:GetComponentByClass(cls)
    assert(cls._path=='/Script/GCMC.ToolHandlingComponent')
    return mockHandling
end
local box = makeBaseWidget('VerticalBox_Details')
local card = obj({['Voxel World Ctl']=a, VerticalBox_Details=box, IsVisible=function() return true end})

local player = obj({K2_GetPawn=function() return currentPawn end})
function player:ProjectWorldLocationToScreen(worldLoc, outScreen, bRel)
    assert(bRel == true, 'must project viewport-relative for DPI-safe positioning')
    outScreen.X = 500 + worldLoc.X
    outScreen.Y = 300 - worldLoc.Z
    return true
end

local samples = 0
local nativeLoadedPaths = {}
local api = obj()
function api:GetPlayerController() return player end
function api:GetPlayerPawn() return currentPawn end
function api:Create(_, cls)
    if cls._path:find('WBP_GCMCWindow', 1, true) then return makeWindowWidget() end
    if cls._path:find('WBP_GCMCButton', 1, true) then return makeButtonWidget() end
    if cls._path:find('WBP_GCMCToggle', 1, true) then return makeToggleWidget() end
    if cls._path:find('WBP_GCMCText', 1, true) then return makeTextWidget() end
    if cls._path:find('WBP_GCMCLine', 1, true) then return makeBaseWidget('Line') end
    return makeBaseWidget('UserWidget')
end
function api:SpawnObject(cls)
    if cls._path=='/Script/UMG.TextBlock' then return makeTextBlock() end
    if cls._path and cls._path:find('WorkOutputData', 1, true) then
        return obj({DetectedVoxels={1}})
    end
    return makeBaseWidget(cls._path or 'UMG')
end
function api:CalculateActivationRatio(_,_,e,c) e.EligibleCount=4; e.ActivatedCount=1; return 0.25 end
function api:GetVoxelsInRadius(_,_,_,_,_,radius,_,data) assert(radius==2 and data~=a['Output Data'] and data~=b['Output Data']) end
local minerals=obj()
function minerals:GetRowNames() return {'row_B','row_A'} end
function minerals:FindRow(key)
    assert(key=='row_B' or key=='row_A')
    return {GemRank=1,Color={R=1,G=key=='row_A' and 1 or 0,B=0,A=1}}
end
function api:GetDominantVoxelColor(w,_,tableAsset,p,_,index,color,weight)
    assert(tableAsset==minerals)
    local id=w._wx==200 and 1 or 0
    set(index,{OutIndex=id,R=1,G=id,B=0}); color.OutAccumulatedValue=1; samples=samples+1
end
function api:LinearColorToColorNameText(c,prefix)
    assert(c.R==1 and c.B==0 and prefix==true,'expected raw codex color and brightness prefix')
    return FText(c.G==1 and '黄色' or '红色')
end
function api:GetActorBounds(actor, origin, extent)
    set(origin, vec(0,0,0))
    set(extent, vec(0.5,0.5,0.5))
end
function api:GetVoxelsValueAndMaterial(out,w,positions)
    for i,p in ipairs(positions) do
        local d=math.max(math.abs(p.X),math.abs(p.Y),math.abs(p.Z))-0.5
        out[i]=param({Position=p,Value=d,Material=d<=0 and {name='row_B'} or nil})
    end
end
function api:GetSingleIndex(material)
    assert(type(material)=='table' and material.name)
    if material.name=='row_B' then return 0 end
    if material.name=='row_A' then return 1 end
    error('unknown mineral material: '..tostring(material.name))
end
local gcmcPositioned = 0
function api:GetWidgetPositionOnScreenByWorldLocation(ctx, widget, worldLoc)
    gcmcPositioned = gcmcPositioned + 1
    widget._pos = {X = 500 + worldLoc.X, Y = 300 - worldLoc.Z}
    widget._gcmcPos = true
end
function api:SetTextPropertyByName(targetObj, propName, ftextVal)
    assert(propName == 'Text')
    targetObj._safeText = ftextVal
end
function api:MakeSoftObjectPath(p) return {AssetPath = p} end
function api:Conv_SoftObjPathToSoftObjRef(sop) return sop end
function api:LoadAsset_Blocking(ref)
    nativeLoadedPaths[ref.AssetPath] = true
    return obj({_path = ref.AssetPath})
end
function api:TransformLocation(_,v) return v end
api.InverseTransformLocation=api.TransformLocation
api.TransformDirection=api.TransformLocation
api.InverseTransformDirection=api.TransformLocation

local classCache = {}
function StaticFindObject(path)
    if path=='/Game/AGCMC/OreAndGem/DT_MineralMaterial.DT_MineralMaterial' then return minerals end
    -- 模拟照色材质尚未在内存中，验证原生 LoadAsset_Blocking 加载路径（而非 UE4SS LoadAsset）
    if path:find('MI_Unlit_Blend_DS', 1, true) or path:find('M_SimpleUnlitTranslucent', 1, true)
    or path:find('BasicShapeMaterial', 1, true) or path:find('Widget3DPassThrough_Translucent', 1, true) then
        return nil
    end
    if path == '/Script/Engine.Default__GameplayStatics'
    or path == '/Script/Engine.Default__SubsystemBlueprintLibrary'
    or path == '/Script/Engine.Default__KismetSystemLibrary'
    or path == '/Script/UMG.Default__WidgetBlueprintLibrary'
    or path == '/Script/Engine.Default__KismetMathLibrary'
    or path == '/Script/Voxel.Default__VoxelGCMC'
    or path == '/Script/Voxel.Default__VoxelBlueprintLibrary'
    or path == '/Script/Voxel.Default__VoxelDataTools'
    or path == '/Script/GCMC.Default__GCMCFunctionLibrary'
    or path == '/Script/GCMC.Default__TalentTreeLibrary'
    or path == '/Script/GCMC.Default__ActivationDetectorComponent' then
        return api
    end
    if not classCache[path] then
        classCache[path] = obj({_path = path, FontInfo={Size=16}})
    end
    return classCache[path]
end
local lens=obj({CurrentModeIndex=0,ShowingMonocle=false,CurrentPosition=vec(0,0,0),
    CurrentIdentification={MineralName=FName('None'),MineralQuality=0,bAnomalyVariant=false}})
function lens:OnComplete_B2BD0E944782159759875B9CC8CEC324()
    local o=self.TraceVoxelWorldCtl
    assert(o['Output Data'].marked and not o.discovered,'unexpected discovery')
    assert(self.CurrentIdentification.MineralName:ToString()=='row_B')
    o.discovered=true
end
function player:IsViewingCodex() return self.codex end
function api:GetTimeSeconds() return os.clock() end
function api:ScaleDurationBySpeedAttribute(scope,base,attr,speed)
    assert(scope==lens and base==0.4 and attr=='IdentifySpeed' and speed==0.7)
    return base
end
local lookups=0
function FindFirstOf(s)
    lookups=lookups+1
    if s=='BP_Monocle_C' then return lens end
    if s=='BP_ReceptionTable_C' then return desk end
    if s=='BP_Workbench_C' then return workbench end
end
function FindAllOf(s) assert(s=='WBP_InfoClickOre_C'); return {card} end

local ticks = {}
local interval
function LoopInGameThreadWithDelay(ms, f) interval=ms; ticks[#ticks+1] = f; return #ticks end
function LoopAsync() error('LoopAsync should NOT be used') end
function ExecuteInGameThread() error('ExecuteInGameThread should NOT be used') end

local t = 0
os.clock = function() return t end
local function refresh() t = t + 0.3; for _, f in ipairs(ticks) do f() end end

local cfg
loadfile = function(path)
    assert(path:match('/settings%.lua$'))
    if cfg then return assert(load(cfg,'settings','t',{})) end
end
io.open = function(path,mode)
    assert(mode=='w' and path:match('/settings%.lua$'))
    return {write=function(_,text) cfg=text end,close=function() end}
end
local owned={relic=true,corruption=true,activation=true,light=true}
local function own(tools) owned=tools end
local toolLookups=0
local toolNames={Tool_Compass='relic',Tool_CorruptionDetector='corruption',Tool_ActivationDetector='activation',Tool_MiniTorch='light'}
function api:GetGameInstanceSubsystem(ctx,cls)
    assert(ctx==player and cls._path:find('BP_CharacterSubsystem_C',1,true))
    toolLookups=toolLookups+1
    return self
end
function api:GetNumOfItem(item,out)
    local key=assert(toolNames[item._path:match('%.([^%.]+)$')])
    out.Num=owned[key] and 1 or 0
end
function api:GetAllActorsOfClass(ctx,cls,out)
    assert(ctx==player and cls._path:find('BP_Tool_C',1,true) and #out==0)
end
local Polish = require('polish')
require('main')

local function check(name, f)
    local ok, msg = pcall(f)
    print(ok and 'PASS' or 'FAIL', name, msg or '')
    return ok
end

local tSeated = check('compact toolbar auto-shows only when seated at Counter or Workbench', function()
    refresh()
    assert(#viewportWidgets == 0, 'panels should stay hidden while walking')

    currentPawn = desk
    refresh()
    assert(#viewportWidgets == 1 and viewportWidgets[1]._vis == 0, 'counter bar not visible')
    assert(findButton('一键检测') and findButton('表面照色') and findToggle('显示悬浮'))
    assert(findButton('一键检测').Button.IsFocusable == false, 'button must disable keyboard focus')
    assert(findToggle('显示悬浮').Button_Hit.IsFocusable == false, 'toggle must disable keyboard focus')

    currentPawn = obj({GetClass=function() return obj({GetFullName=function() return 'BP_PlayerCharacter_C' end}) end})
    refresh()
    assert(viewportWidgets[1]._vis == 1, 'counter bar should hide on stand up')

    currentPawn = workbench
    refresh()
    assert(#viewportWidgets == 2 and viewportWidgets[2]._vis == 0, 'workbench bar not visible')
    assert(not findToggle('抛光石全抛'), 'polish toggle should be removed')
    assert(Polish.isEnabled(), 'polish should be enabled by default')

    currentPawn = desk
    refresh()
    assert(viewportWidgets[1]._vis == 0 and viewportWidgets[2]._vis == 1)
end)

local tFloating = check('floating overhead ore tags, instant show/hide toggle, no table bloat in toolbar', function()
    local btnInspect = findButton('一键检测')
    local tglPin = findToggle('显示悬浮')
    local counterBar = viewportWidgets[1]

    -- 摆货中拒绝扫描
    desk.ShowingOres = true
    btnInspect:click(); refresh()
    assert(a.calls == 0)

    -- 点击一键检测：默认开启显示悬浮，生成 2 个悬浮在各自矿石上方的文字标签，按钮栏本身保持紧凑
    desk.ShowingOres = false
    t = t + 0.5
    btnInspect.Button._pressed = true; refresh()
    btnInspect.Button._pressed = false; refresh()
    assert(a.calls == 1 and b.calls == 1 and stored.calls == 0 and later.calls == 0)
    assert(not hasText(counterBar, '25.0%%'), 'toolbar must stay compact without ore table inside')

    local tags = findVisibleOreTags()
    assert(#tags == 2, 'expected 2 floating ore tags, got ' .. #tags)
    assert(tags[1]._kind == 'Text', 'floating ore info must be plain Text, not Window/badge')
    assert(tags[1]._z == -100, 'floating ore text must use negative ZOrder so game windows occlude it, got ' .. tostring(tags[1]._z))
    assert(tags[1]._vis == 3 and tags[1]._gcmcPos == true, 'floating text must be HitTestInvisible & positioned by GCMC C++')
    assert(hasText(tags[1], '遗物:') and hasText(tags[1], '活化:25.0%%'))
    assert(not hasText(tags[1], '●'), 'must not contain badge dots')
    -- 信息卡必须拆分为窄行，绝不拉宽卡片
    assert(hasText(box, '遗物：【有】') and hasText(box, '腐化：无') and hasText(box, '活化：25.0%%'), 'info card missing 3-row readout')

    -- 关闭柜台显示悬浮开关：无需等待 8 秒，悬浮文字立刻全部隐藏（信息卡依然正常保留），且不影响工作台设置
    assert(tglPin.IsOn)
    tglPin:click(); refresh()
    assert(#findVisibleOreTags() == 0, 'turning counter showTags OFF must hide floating tags immediately')
    assert(hasText(box, '遗物：【有】'), 'info card should remain visible when floating tags are hidden')
    local savedOff = cfg and loadfile('memory/settings.lua')()
    assert(savedOff and savedOff.showCounterTags == false and savedOff.showBenchTags == true, 'counter toggle must not change workbench setting')

    -- 切到工作台确认工作台显示悬浮开关仍保持开启
    currentPawn = workbench; refresh()
    local benchPin = findToggle('显示悬浮', viewportWidgets[2])
    assert(benchPin and benchPin.IsOn == true, 'workbench show-tags toggle should remain ON when counter is OFF')
    currentPawn = desk; refresh()

    -- 重新开启柜台显示悬浮开关：悬浮标签立刻恢复，100 秒后依然常驻显示
    tglPin:click(); refresh()
    t = t + 100; refresh()
    local savedOn = cfg and loadfile('memory/settings.lua')()
    assert(savedOn and savedOn.showCounterTags == true and savedOn.showBenchTags == true)
    assert(#findVisibleOreTags() == 2, 'floating tags must stay visible indefinitely while enabled')

    -- 起身走动：悬浮标签同步隐藏；坐回柜台自动恢复
    currentPawn = obj({GetClass=function() return obj({GetFullName=function() return 'BP_PlayerCharacter_C' end}) end})
    refresh()
    assert(#findVisibleOreTags() == 0, 'floating tags must hide when standing up')
    currentPawn = desk
    refresh()
    assert(#findVisibleOreTags() == 2, 'floating tags must restore when sitting back down')
end)

local tLight = check('native LoadAsset_Blocking flashlight coloring, purchase cleans tag+mesh, departure cleans all', function()
    local btnLight = findButton('表面照色')
    t = t + 0.5
    btnLight:click(); refresh()
    assert(nativeLoadedPaths['/InterchangeAssets/gltf/MaterialInstances/MI_Unlit_Blend_DS.MI_Unlit_Blend_DS'], 'must load material via native LoadAsset_Blocking')
    for i = 1, 6 do refresh() end
    local wa, wb = a.CurrentVoxelWorld, b.CurrentVoxelWorld
    assert(samples == 12 and wa.mesh.painted and wb.mesh.painted, 'no surface colors')
    assert(btnLight.DisplayText.TextBlock.text == '隐藏照色')

    local view=ore(true, 690, false).CurrentVoxelWorld
    function view:GetActorBounds(_,c,h) set(c,vec(690,0,0)); set(h,vec(0.5,0.5,0.5)) end
    local otherMesh=wb.mesh
    desk.InspectedOre, a.CurrentVoxelWorld = a, view
    refresh()
    local follows=false
    for _,tag in ipairs(findVisibleOreTags()) do
        if hasText(tag,'遗物:【有】') then follows = tag._pos.X==1190 end
    end
    assert(follows and #findVisibleOreTags()==2,'inspection lost original ore tag')
    assert(view.mesh and view.mesh.painted and wa.mesh.destroyed,'no color on inspection world')
    assert(samples==12 and wb.mesh==otherMesh,'inspection rescanned or changed another ore')
    desk.InspectedOre, a.CurrentVoxelWorld = nil, wa
    refresh()
    assert(wa.mesh.painted and not wa.mesh.destroyed and view.mesh.destroyed, 'return lost light')
    assert(a.calls==1 and b.calls==1 and samples==12)

    -- 原矿石保留柜台对象，检视工具单独给出可见对象。
    function desk:GetToolTargetOre() return self.InspectedOre end
    function desk:GetToolTargetOreWorld() return self.view end
    desk.InspectedOre,desk.view = a,view
    refresh()
    assert(view.mesh and not view.mesh.destroyed, 'inspection target is uncolored')
    for _,tag in ipairs(findVisibleOreTags()) do
        if hasText(tag,'遗物:【有】') then assert(tag._pos.X==1190,'tag left on desk') end
    end
    assert(wb.mesh==otherMesh and samples==12)
    local find=desk.VoxelWorldCtlsArrayss.Find
    desk.VoxelWorldCtlsArrayss.Find=function()
        return param({VoxelWorldCtlsArrays_5_F4450F434BEB65E40D1D679EDEBA44FA={group(b,stored),group(later)}})
    end
    refresh()
    assert(#findVisibleOreTags()==2 and not view.mesh.destroyed,'inspection removed from sale list')
    desk.VoxelWorldCtlsArrayss.Find=find
    desk.InspectedOre,desk.view = nil,nil
    refresh()
    assert(not wa.mesh.destroyed and view.mesh.destroyed)

    -- 购买矿石 a：只清理矿石 a 的照色网格和悬浮标签，矿石 b 保留
    desk.InspectedOre=a
    a.AsGood = false; refresh()
    desk.InspectedOre=nil
    assert(wa.mesh.destroyed and not wb.mesh.destroyed)
    assert(#findVisibleOreTags() == 1, 'bought ore floating tag should be removed')

    -- 再次点击按钮隐藏已有照色，颜色保留可恢复
    t = t + 0.5
    btnLight:click(); refresh()
    assert(not wb.mesh.destroyed and not wb.mesh:IsVisible())
    assert(btnLight.DisplayText.TextBlock.text == '显示照色')
    btnLight:click(); refresh()
    assert(wb.mesh:IsVisible() and btnLight.DisplayText.TextBlock.text == '隐藏照色')
    btnLight:click(); refresh()
    assert(not wb.mesh:IsVisible())

    -- 商人离开：清理全部悬浮标签和信息卡
    desk.GuestOnTable = false; refresh()
    assert(#findVisibleOreTags() == 0 and not hasText(box, '遗物'))
end)

-- 柜台检视复用工作台目标标记，移动的仍是原矿石。
local benchOre = ore(false, 350, false)
benchOre.AsWorkbenchTarget = true
function desk.VoxelWorldCtlsArrayss:Find(who)
    assert(who == guest)
    return param({VoxelWorldCtlsArrays_5_F4450F434BEB65E40D1D679EDEBA44FA={group(a,b,stored,benchOre),group(later)}})
end
function desk:GetToolTargetOreWorld()
    return self.InspectedOre and self.InspectedOre.CurrentVoxelWorld
end
local wa = a.CurrentVoxelWorld
function api:TransformLocation(t,p) return vec(p.X+(t.x or 0),p.Y,p.Z) end
function api:InverseTransformLocation(t,p) return vec(p.X-(t.x or 0),p.Y,p.Z) end
function wa:GetTransform() return {x=self._wx} end
function wa:GlobalToLocalFloatBP(p) return api:InverseTransformLocation(self:GetTransform(),p) end
function wa:LocalToGlobal(p) return api:TransformLocation(self:GetTransform(),p) end
function wa:GetActorBounds(_,c,h) set(c,vec(self._wx,0,0)); set(h,vec(0.5,0.5,0.5)) end
local function setInspect(on)
    desk.InspectedOre = on and a or nil
    a.AsWorkbenchTarget = on
    wa._wx = on and 690 or 100
    refresh()
end
local function startBatch()
    desk.GuestOnTable = false
    setInspect(false)
    desk.GuestOnTable, a.AsGood = true, true
    setInspect(true)
end
local function tagX()
    for _,tag in ipairs(findVisibleOreTags()) do
        if hasText(tag,'遗物:【有】') then return tag._pos.X end
    end
end

local tInspectFirst = check('start detection during counter inspection, exclude unrelated workbench target', function()
    startBatch()
    local ca,cb = a.calls,b.calls
    findButton('一键检测'):click(); refresh()
    assert(a.calls==ca+1 and b.calls==cb+1, 'inspected ore missing from initial scan')
    assert(benchOre.calls==0 and stored.calls==0 and later.calls==0)
    assert(#findVisibleOreTags()==2 and tagX()==1190)
    setInspect(false)
    assert(tagX()==600 and a.calls==ca+1, 'lost detection on return')
end)

local tLightFirst = check('start light during counter inspection and keep the same mesh on return', function()
    startBatch()
    local before = samples
    findButton('表面照色'):click()
    for i=1,7 do refresh() end
    local mesh = wa.mesh
    assert(mesh and mesh.painted and not mesh.destroyed, 'inspected ore missing from initial light scan')
    assert(samples==before+12 and not benchOre.CurrentVoxelWorld.mesh and not stored.CurrentVoxelWorld.mesh and not later.CurrentVoxelWorld.mesh)
    setInspect(false)
    findButton('一键检测'):click(); refresh()
    setInspect(true)
    assert(tagX()==1190 and wa.mesh==mesh and not mesh.destroyed, 'inspection cleared the original ore')
    setInspect(false)
    assert(tagX()==600 and wa.mesh==mesh and not mesh.destroyed and samples==before+12)
    setInspect(true)
    a.AsGood=false; refresh()
    assert(mesh.destroyed and not b.CurrentVoxelWorld.mesh.destroyed and #findVisibleOreTags()==1)
end)

local tPerf = check('stationary counter workload and immediate animated inspection',function()
    startBatch();setInspect(false)
    local last=a.calls
    findButton('一键检测'):click()
    local function step()
        t=t+interval/1000;for _,tick in ipairs(ticks) do tick() end
    end
    step();assert(a.calls==last+1,'button action missed next tick')
    for i=1,math.floor(1/interval*1000) do step() end
    local before,look=gcmcPositioned,lookups
    for i=1,math.floor(2/interval*1000) do step() end
    print('idle 2s: projections',gcmcPositioned-before,'station searches',lookups-look,'timer ms',interval)
    assert(gcmcPositioned-before<=42 and lookups-look<=2 and interval<=16,'idle workload or input delay')
    a.AsWorkbenchTarget=true;desk.InspectedOre=a
    for i=1,5 do wa._wx=100+i*50;step();assert(tagX()==500+wa._wx,'tag lagged behind inspection') end
    desk.InspectedOre=nil;a.AsWorkbenchTarget=false
    for i=1,5 do wa._wx=350-i*50;step();assert(tagX()==500+wa._wx,'tag lagged during return') end
    local old=samples
    findButton('表面照色'):click();step(); assert(samples>old)
    t=t+0.25;findButton('照色'):click();old=samples;step()
    assert(samples==old and findButton('表面照色'),'cancel did not stop pending light in same tick')
end)
assert(tSeated and tFloating and tLight and tInspectFirst and tLightFirst and tPerf)

local function counterToggle() return findToggle('显示照色',viewportWidgets[1]) end
local function hasTag(text)
    for _,tag in ipairs(findVisibleOreTags()) do if hasText(tag,text) then return true end end
end
local tNames=check('light alone labels each ore, detector and color lines can be added and removed independently',function()
    startBatch();setInspect(false)
    local ca,cb,lights=a.calls,b.calls,samples
    findButton('表面照色'):click();for i=1,5 do refresh() end
    assert(hasTag('照色:红色') and hasTag('照色:黄色') and #findVisibleOreTags()==2,'missing light-only tags')
    assert(hasText(box,'照色：红色') and not hasText(box,'遗物') and not hasTag('活化:'),'unexpected light-only card')
    card['Voxel World Ctl']=b;refresh()
    assert(hasText(box,'照色：黄色') and not hasText(box,'红色'))
    assert(a.calls==ca and b.calls==cb and samples==lights+12)
    findButton('一键检测'):click();refresh()
    assert(hasTag('活化:25.0%%') and hasTag('照色:黄色') and hasText(box,'腐化：【有】') and hasText(box,'照色：黄色'))
    findButton('隐藏照色'):click();refresh()
    assert(not wa.mesh:IsVisible() and not b.CurrentVoxelWorld.mesh:IsVisible(),'hiding left color mesh visible')
    assert(hasTag('遗物:') and hasTag('照色:黄色') and hasText(box,'活化') and hasText(box,'照色：黄色'),'hiding dropped retained readout')
    assert(findButton('显示照色') and samples==lights+12)
    findButton('显示照色'):click();refresh()
    assert(wa.mesh:IsVisible() and b.CurrentVoxelWorld.mesh:IsVisible(),'showing did not restore cached meshes')
    assert(findButton('隐藏照色') and samples==lights+12)
end)
card['Voxel World Ctl']=a
local tHide=check('counter visibility survives inspection, world changes and leaving the seat without resampling',function()
    startBatch();setInspect(false)
    findButton('表面照色'):click();for i=1,5 do refresh() end
    local ma,mb,n=wa.mesh,b.CurrentVoxelWorld.mesh,samples
    assert(findButton('隐藏照色'),'missing hide control after coloring')
    findButton('隐藏照色'):click();refresh()
    assert(not ma:IsVisible() and not mb:IsVisible(),'hide left color mesh visible')
    assert(findButton('显示照色'),'button did not switch to show')
    setInspect(true);refresh()
    assert(not wa.mesh or not wa.mesh:IsVisible(),'hidden inspection attached a visible layer')
    assert(hasTag('照色:红色') and hasText(box,'照色：红色') and findToggle('显示悬浮').IsOn,
        'hiding dropped retained readout')
    currentPawn=obj();refresh();currentPawn=desk;refresh()
    assert(not ma:IsVisible() and not mb:IsVisible(),'leaving made hidden mesh visible')
    assert(findButton('显示照色'),'hidden preference lost after leaving')
    findButton('显示照色'):click();refresh()
    assert(wa.mesh and wa.mesh:IsVisible() and mb:IsVisible(),'show did not restore meshes')
    local ma2=wa.mesh
    findButton('隐藏照色'):click();refresh()
    local view=ore(false,880,false).CurrentVoxelWorld
    a.CurrentVoxelWorld=view;refresh();refresh()
    assert(not ma2:IsVisible() and not view.mesh,'world switch attached mesh while hidden')
    findButton('显示照色'):click();refresh()
    assert(view.mesh and view.mesh:IsVisible() and mb:IsVisible(),'show did not attach new world')
    a.CurrentVoxelWorld=wa;setInspect(false)
    assert(wa.mesh and wa.mesh:IsVisible() and view.mesh.destroyed and samples==n,
        'returning resampled or left old mesh')
    findButton('隐藏照色'):click();refresh()
    assert(#findVisibleOreTags()>0 and hasText(box,'照色'),'hiding removed retained readout')
    desk.GuestOnTable=false;refresh()
end)
a.CurrentVoxelWorld=wa
local tBusy=check('cancelling a counter light batch stops pending coloring and keeps detection',function()
    startBatch();setInspect(false)
    findButton('一键检测'):click();refresh()
    local n=samples
    findButton('表面照色'):click();refresh()
    assert(findButton('取消照色') and samples==n+6,'missing progress cancel control')
    findButton('取消照色'):click();refresh()
    assert(samples==n+6 and (not wa.mesh or wa.mesh.destroyed) and (not b.CurrentVoxelWorld.mesh or b.CurrentVoxelWorld.mesh.destroyed),'cancel finished pending light')
    assert(findButton('表面照色') and hasTag('遗物:'),'cancel removed detection or left busy label')
end)

-- 两块同尺寸矿石依次买入，第二笔交易和商人离开在同一轮更新内完成。
startBatch(); setInspect(false)
a['Output Data'].TotalVoxelNum=12
b['Output Data'].TotalVoxelNum=12
findButton('一键检测'):click(); refresh()
findButton('表面照色'):click()
for i=1,7 do refresh() end
local ca,cb,lights=a.calls,b.calls,samples
local wa0,wb0=a.CurrentVoxelWorld,b.CurrentVoxelWorld
local function deposit(o)
    o.AsGood,o.InStorage,o.AsWorkbenchTarget=false,true,false
    o.CurrentVoxelWorld=nil
end
deposit(a); refresh()
assert(wa0.mesh.destroyed and not wb0.mesh.destroyed and #findVisibleOreTags()==1)
deposit(b); desk.GuestOnTable=false; refresh()
assert(wb0.mesh.destroyed and #findVisibleOreTags()==0)
local walking=obj()
currentPawn=walking
local function pause() for i=1,3 do refresh() end end
local function noRescan()
    assert(a.calls==ca and b.calls==cb and stored.calls==0 and lights==samples,'unexpected detector or flashlight call')
end
local tStorage=check('stored cards remember both purchases and clear unscanned selections',function()
    card['Voxel World Ctl']=a; pause()
    assert(hasText(box,'遗物：【有】') and hasText(box,'腐化：无') and hasText(box,'活化：25.0%%'),'missing stored A readout')
    card['Voxel World Ctl']=b; pause()
    assert(not hasText(box,'照色'),'warehouse should only show detector readings')
    assert(not hasText(box,'遗物：【有】') and hasText(box,'腐化：【有】'),'mixed up two purchases')
    card['Voxel World Ctl']=stored; pause()
    assert(not hasText(box,'遗物') and not hasText(box,'活化'),'stale result on unscanned ore')
    assert(wa0.mesh.destroyed and wb0.mesh.destroyed and #findVisibleOreTags()==0)
    noRescan()
end)
local function take(o,x)
    currentPawn=workbench
    o.CurrentVoxelWorld=ore(false,x,false).CurrentVoxelWorld
    o.AsGood,o.InStorage,o.AsWorkbenchTarget=false,false,true
    workbench.CurrentVoxelWorldCtl=o
    workbench['WBP Info Click Ore']=card
    card['Voxel World Ctl']=o
    refresh()
    return o.CurrentVoxelWorld
end
local tIdle=check('closed storage does not repeatedly search all widgets',function()
    local find,searches=FindAllOf,0
    function FindAllOf() searches=searches+1; return {} end
    card.InDestroy=true
    workbench.OreStorage=obj()
    for i=1,125 do t=t+0.016; ticks[1]() end
    card.InDestroy=false; FindAllOf=find
    assert(searches==0,'idle card searches: '..searches)
end)
local tTaken=check('workbench restores only the selected ore without detection or lighting',function()
    local w1=take(a,680)
    assert(hasText(box,'遗物：【有】') and hasText(box,'活化：25.0%%'),'missing bench readout')
    assert(w1.mesh and w1.mesh.painted and w1.mesh.tint==0,'missing stored A shell')
    local m=w1.mesh
    pause(); assert(w1.mesh==m and not m.destroyed,'rebuilt static bench mesh')
    local inventoryBox=makeBaseWidget('VerticalBox_Details')
    local inventory=obj({['Voxel World Ctl']=b,VerticalBox_Details=inventoryBox,IsVisible=function() return true end})
    workbench.OreStorage=obj({['WBP Storage Click Ore']=inventory}); pause()
    assert(hasText(inventoryBox,'腐化：【有】') and not hasText(inventoryBox,'遗物：【有】'),'inventory covered by old bench card')
    inventory.InDestroy=true; pause()
    assert(not hasText(inventoryBox,'腐化') and hasText(box,'遗物：【有】'),'closing storage did not restore bench card')
    card['Voxel World Ctl']=b; pause()
    assert(hasText(box,'腐化：【有】') and w1.mesh==m and not m.destroyed,'looking at B changed bench target A')
    deposit(a); workbench.CurrentVoxelWorldCtl=nil; pause()
    assert(m.destroyed,'mesh remained in storage')
    local w2=take(b,680)
    assert(w2.mesh and w2.mesh.tint==1 and not w2.mesh.destroyed,'wrong shell on B')
    local light=assert(findButton('隐藏照色',viewportWidgets[2]))
    light:click();refresh(); assert(w2.mesh.destroyed and Polish.isEnabled())
    local show=assert(findButton('显示照色',viewportWidgets[2]))
    show:click();refresh(); assert(w2.mesh and not w2.mesh.destroyed and w2.mesh.tint==1 and w2.mesh:IsVisible())
    deposit(b); local w3=take(a,720)
    assert(w2.mesh.destroyed and w3.mesh and w3.mesh.tint==0,'second withdrawal lost A')
    currentPawn=walking; refresh(); assert(w3.mesh.destroyed,'mesh left attached while away')
    assert(#findVisibleOreTags()==0,'tags must hide when standing up')
    currentPawn=workbench; refresh(); assert(not w3.mesh.destroyed)
    assert(#findVisibleOreTags()==1,'workbench should display floating tag for current ore when pinned')
    noRescan()
end)
local tCut=check('cutting the stone retires only its old shell and keeps historical readings',function()
    local w=take(a,750)
    assert(w.mesh and not w.mesh.destroyed)
    a.Calculating=true; a['Output Data'].TotalVoxelNum=1; refresh()
    a.Calculating=false; a['Output Data'].TotalVoxelNum=12; refresh()
    assert(not w.mesh.destroyed,'temporary recalculation discarded the shell')
    a['Output Data'].TotalVoxelNum=9; refresh()
    assert(w.mesh.destroyed and hasText(box,'遗物：【有】'),'shape changed but shell still attached, or lost readout')
    assert(not hasText(box,'照色'),'cutting left stale colors')
    deposit(a); w=take(a,750); assert(not w.mesh and findButton('表面照色',viewportWidgets[2]))
    deposit(a); w=take(stored,750); pause()
    assert(not w.mesh and not hasText(box,'遗物'),'unscanned stone inherited results')
    deposit(stored); w=take(b,750); assert(w.mesh and w.mesh.tint==1,'A interfered with B')
    noRescan()
end)
local tReused=check('destroyed mine cannot transfer history to an unrelated actor at the same address',function()
    local other=ore(false,350,false)
    function other:GetAddress() return b:GetAddress() end
    function b:IsValid() return false end
    local w=take(other,680);pause()
    assert(not hasText(box,'遗物') and not w.mesh,'reused address inherited bought ore')
end)
local tSeparate=check('detection, completed lighting and hidden lighting stay independent',function()
    local function single(tool,hide)
        local o=ore(true,350,false)
        o['Output Data'].TotalVoxelNum=12
        function desk.VoxelWorldCtlsArrayss:Find()
            return param({VoxelWorldCtlsArrays_5_F4450F434BEB65E40D1D679EDEBA44FA={group(o)}})
        end
        desk.GuestOnTable,currentPawn=true,desk
        desk.InspectedOre=nil; card['Voxel World Ctl']=o
        refresh();findButton(tool):click()
        pause()
        if hide then
            local hb=assert(findButton('隐藏照色'),'missing hide control after coloring')
            hb:click();refresh()
        end
        local calls,readings=o.calls,samples
        deposit(o);desk.GuestOnTable=false;refresh()
        local w=take(o,680);pause()
        assert(calls==o.calls and readings==samples,'auto-scanned an owned ore')
        return hasText(box,'遗物：【有】'),w.mesh
    end
    local read,mesh=single('一键检测')
    assert(read and not mesh,'detection alone must not add a light layer')
    read,mesh=single('表面照色')
    assert(not read and mesh and mesh.painted,'light-only record was lost or invented detector data')
    read,mesh=single('表面照色',true)
    assert(not read and mesh and mesh.painted,'hidden light did not persist cached colors')
end)
local tFlag=check('storage takes precedence over an old merchandise flag',function()
    local o=ore(true,350,false)
    function desk.VoxelWorldCtlsArrayss:Find()
        return param({VoxelWorldCtlsArrays_5_F4450F434BEB65E40D1D679EDEBA44FA={group(o)}})
    end
    desk.GuestOnTable,currentPawn=true,desk
    card['Voxel World Ctl']=o; refresh(); findButton('一键检测'):click();refresh()
    findButton('表面照色'):click();pause()
    local n=samples
    o.InStorage=true; o.CurrentVoxelWorld=nil; desk.GuestOnTable=false
    workbench.OreStorage['WBP Storage Click Ore']=card
    currentPawn=walking; pause()
    assert(hasText(box,'遗物：【有】'),'InStorage with AsGood lost readout')
    workbench.OreStorage['WBP Storage Click Ore']=nil
    currentPawn=workbench; workbench.CurrentVoxelWorldCtl=o
    o.AsWorkbenchTarget=true; o.InStorage=false; o.CurrentVoxelWorld=ore(false,820,false).CurrentVoxelWorld
    pause()
    assert(hasText(box,'遗物：【有】') and o.CurrentVoxelWorld.mesh and n==samples,'owned target was filtered as merchandise')
end)
local tHiddenBuy=check('hidden light-only purchase remembers the name and mesh at the bench, not in storage',function()
    local o=ore(false,200,false)
    o['Output Data'].TotalVoxelNum=12
    function desk.VoxelWorldCtlsArrayss:Find()
        return param({VoxelWorldCtlsArrays_5_F4450F434BEB65E40D1D679EDEBA44FA={group(o)}})
    end
    desk.GuestOnTable,currentPawn=true,desk
    card['Voxel World Ctl']=o;refresh()
    local pin=findToggle('显示悬浮');pin:click();refresh()
    findButton('表面照色'):click();pause()
    local old,n=o.CurrentVoxelWorld.mesh,samples
    assert(#findVisibleOreTags()==0 and hasText(box,'照色：黄色') and not hasText(box,'遗物'))
    pin:click();refresh();assert(hasTag('照色:黄色'))
    findButton('隐藏照色'):click();refresh();assert(not old:IsVisible())
    workbench.OreStorage['WBP Storage Click Ore']=card
    deposit(o);desk.GuestOnTable=false;currentPawn=walking;pause()
    assert(old.destroyed and not hasText(box,'照色') and not hasText(box,'遗物'))
    workbench.OreStorage['WBP Storage Click Ore']=nil
    local w=take(o,650);pause()
    assert(w.mesh:IsVisible() and w.mesh.tint==1 and hasText(box,'照色：黄色') and not hasText(box,'遗物'))
    findButton('隐藏照色',viewportWidgets[2]):click();pause()
    assert((not w.mesh or not w.mesh:IsVisible()) and hasText(box,'照色：黄色'))
    findButton('显示照色',viewportWidgets[2]):click();pause()
    assert(w.mesh:IsVisible() and o.calls==0 and samples==n)
    o['Output Data'].TotalVoxelNum=6;refresh();assert(not hasText(box,'照色') and (not w.mesh or w.mesh.destroyed))
end)
local tToggle=check('workbench settings row stays inert while collapsed and opens on demand',function()
    local panel=require('panel')
    panel.destroyAll()
    local oldButtons,oldToggles,oldViews=createdButtons,createdToggles,viewportWidgets
    createdButtons,createdToggles,viewportWidgets={},{},{}
    local opened,last,autoCalls=0,nil,0
    local vm={polishEnabled=true,coatOn=true,lightBusy=false,showTags=true,autoInspect=false,settingsOpen=false,statusText=nil}
    local h={onToggleSettings=function(open) opened=opened+1;last=open end,
        onToggleAutoInspect=function() autoCalls=autoCalls+1 end}
    panel.updateWorkbench(workbench,player,vm,h)
    local win=viewportWidgets[1]
    local auto=assert(findToggle('自动检测',win))
    local settingsRow=auto:GetParent()
    assert(settingsRow._vis==1,'settings row should start collapsed')
    auto.IsOn=true;panel.pollInputs()
    assert(autoCalls==0,'collapsed settings fired a toggle')
    auto.IsOn=false;panel.pollInputs()
    findButton('设置',win):click()
    assert(opened==1 and last==true and settingsRow._vis==4,'settings row did not open')
    auto.IsOn=true;panel.pollInputs()
    assert(autoCalls==1,'opened settings toggle did not fire')
    t=t+1
    findButton('设置',win):click()
    assert(opened==2 and last==false and settingsRow._vis==1,'settings row did not close')
    panel.destroyAll()
    createdButtons,createdToggles,viewportWidgets=oldButtons,oldToggles,oldViews
end)
local tBenchTools=check('workbench panel supports independent detection, surface coloring, hide/show and re-light after cut',function()
    local panel=require('panel')
    panel.destroyAll()
    createdButtons,createdToggles,viewportWidgets={},{},{}
    currentPawn=workbench
    local o=ore(true,400,true,0)
    o.AsGood=false
    o.InStorage=false
    o['Output Data'].TotalVoxelNum=10
    workbench.CurrentVoxelWorldCtl=o
    workbench['WBP Info Click Ore']=card
    card['Voxel World Ctl']=o
    refresh()
    local btnInspect=findButton('一键检测')
    local btnLight=findButton('表面照色')
    assert(btnInspect and btnLight,'workbench toolbar missing detect/light buttons')

    -- 工作台一键检测（同时显示信息卡和矿石上方悬浮文字）
    btnInspect:click(); pause()
    assert(hasText(box,'遗物：【有】') and hasText(box,'腐化：无') and hasText(box,'活化：25.0%%'),'workbench detect failed')
    assert(#findVisibleOreTags()==1,'workbench floating tag missing after inspect')

    -- 工作台显示悬浮开关即时显隐，且与柜台独立不共享
    findButton('设置',viewportWidgets[1]):click()
    local tglTags=findToggle('显示悬浮',viewportWidgets[1])
    assert(tglTags and tglTags.IsOn,'workbench show-tags toggle missing')
    tglTags:click(); pause(); assert(#findVisibleOreTags()==0,'workbench show-tags OFF must hide immediately')
    local savedBenchOff = cfg and loadfile('memory/settings.lua')()
    assert(savedBenchOff and savedBenchOff.showBenchTags == false and savedBenchOff.showCounterTags == true, 'workbench toggle must not alter counter setting')
    tglTags:click(); pause(); assert(#findVisibleOreTags()==1,'workbench show-tags ON must restore immediately')

    -- 工作台表面照色
    btnLight:click()
    for _=1,60 do t=t+0.02; ticks[1]() end
    pause()
    assert(o.CurrentVoxelWorld.mesh and o.CurrentVoxelWorld.mesh:IsVisible(),'workbench ore not lit')
    assert(hasText(box,'照色：红色') and hasText(box,'遗物：【有】'),'workbench color readout missing')

    -- 工作台照色按钮隐藏/显示缓存外壳
    local hide=assert(findButton('隐藏照色',viewportWidgets[1]),'workbench hide-coat button missing')
    hide:click(); pause(); assert(not o.CurrentVoxelWorld.mesh or not o.CurrentVoxelWorld.mesh:IsVisible())
    assert(findButton('显示照色',viewportWidgets[1]) and hasText(box,'照色：红色'))
    findButton('显示照色',viewportWidgets[1]):click(); pause()
    assert(o.CurrentVoxelWorld.mesh and o.CurrentVoxelWorld.mesh:IsVisible())

    -- 切割改变体素数后旧照色自动清除，可重新照色
    o['Output Data'].TotalVoxelNum=7
    refresh()
    assert((not o.CurrentVoxelWorld.mesh or o.CurrentVoxelWorld.mesh.destroyed) and not hasText(box,'照色'),'cut did not clear old coat')
    assert(hasText(box,'遗物：【有】'),'detection readout must survive cut')

    -- 重新照色并隐藏
    findButton('表面照色',viewportWidgets[1]):click()
    for _=1,60 do t=t+0.02; ticks[1]() end
    pause()
    assert(o.CurrentVoxelWorld.mesh and o.CurrentVoxelWorld.mesh:IsVisible(),'re-light after cut failed')
    findButton('隐藏照色',viewportWidgets[1]):click(); pause()
    assert(not o.CurrentVoxelWorld.mesh or not o.CurrentVoxelWorld.mesh:IsVisible(),'hide light on bench failed')
    assert(hasText(box,'照色') and hasText(box,'遗物：【有】'),'hide dropped retained readout')
    findButton('显示照色',viewportWidgets[1]):click(); pause()
    assert(o.CurrentVoxelWorld.mesh and o.CurrentVoxelWorld.mesh:IsVisible(),'show cached bench coat failed')
    -- 模拟工作台连续凿石 10 秒（信息卡关闭、矿石不断重算并减少体素）：必须保持 0 次 FindAllOf 全量扫描，避免卡顿
    workbench['WBP Info Click Ore']=nil
    local origFindAll, findAllCalls = FindAllOf, 0
    FindAllOf = function(cls) findAllCalls = findAllCalls + 1; return origFindAll(cls) end
    for step = 1, 100 do
        o.Calculating = (step % 5 == 0)
        if step % 5 == 1 then o['Output Data'].TotalVoxelNum = math.max(1, 7 - math.floor(step / 5)) end
        t = t + 0.1
        ticks[1]()
    end
    o.Calculating = false
    FindAllOf = origFindAll
    assert(findAllCalls == 0, 'workbench chiseling triggered full FindAllOf scan: ' .. findAllCalls)
    workbench.CurrentVoxelWorldCtl=nil
end)
local tPreference=check('bench visibility survives withdrawal, a cut, re-light and a cleared shell',function()
    local first,second=ore(false,440,false),ore(false,200,false)
    for _,o in ipairs({first,second}) do
        o['Output Data'].TotalVoxelNum=12
        take(o,200); findButton('表面照色',viewportWidgets[1]):click(); pause()
        assert(o.CurrentVoxelWorld.mesh:IsVisible())
        assert(findButton('隐藏照色',viewportWidgets[1]))
        if o==first then deposit(o) end
    end
    findButton('隐藏照色',viewportWidgets[1]):click(); pause()
    assert(loadfile('memory/settings.lua')().benchCoatVisible==false)
    local old=samples
    deposit(second); workbench.CurrentVoxelWorldCtl=nil; refresh()
    local w=take(first,480); pause()
    assert(not w.mesh,'hidden shell appeared after withdrawal')
    assert(samples==old and hasText(box,'照色：黄色'),'hidden shell lost its name or was sampled again')
    findButton('显示照色',viewportWidgets[1]):click(); pause()
    assert(w.mesh and w.mesh:IsVisible() and samples==old,'show did not restore cached shell')
    findButton('隐藏照色',viewportWidgets[1]):click(); pause()
    first['Output Data'].TotalVoxelNum=8; refresh()
    assert(not hasText(box,'照色'),'cut did not clear cached colors')
    findButton('表面照色',viewportWidgets[1]):click()
    for _=1,60 do t=t+0.02; ticks[1]() end
    pause()
    assert(w.mesh and w.mesh:IsVisible() and hasText(box,'照色：红色'),'re-light did not paint and show after cut')
    assert(loadfile('memory/settings.lua')().benchCoatVisible==true,'re-light did not restore visibility preference')
    deposit(first); w=take(second,500); pause()
    assert(w.mesh and w.mesh:IsVisible() and hasText(box,'照色：黄色'),'switching shells lost visibility')
end)
local tSettings=check('independent panel positions and false preferences round-trip together',function()
    local panel=require('panel')
    local counterView,benchView,onCounter,onBench
    local updateC,updateB=panel.updateCounter,panel.updateWorkbench
    function panel.updateCounter(ctx,p,vm,h) counterView,onCounter=vm,h;updateC(ctx,p,vm,h) end
    function panel.updateWorkbench(ctx,p,vm,h) benchView,onBench=vm,h;updateB(ctx,p,vm,h) end
    currentPawn=desk; refresh(); onCounter.onMove({x=0,y=0.75}); onCounter.onToggleAutoInspect(true)
    currentPawn=workbench; refresh(); onBench.onMove({x=0.625,y=1})
    onBench.onTogglePin(false); onBench.onToggleAutoInspect(true); onBench.onToggleSettings(true)
    local o=ore(false,200,false); o['Output Data'].TotalVoxelNum=12
    local w=take(o,200); onBench.onToggleLight(); pause()
    assert(w.mesh and w.mesh:IsVisible())
    onBench.onToggleLight(); pause()
    local saved=loadfile('memory/settings.lua')()
    assert(saved.showCounterTags and saved.showBenchTags==false and saved.benchCoatVisible==false,('saved flags wrong: cout=%s bench=%s coat=%s'):format(tostring(saved.showCounterTags),tostring(saved.showBenchTags),tostring(saved.benchCoatVisible)))
    assert(saved.autoInspectCounter==true and saved.autoInspectBench==true and saved.benchSettingsOpen==true)
    assert(saved.counterPosition.x==0 and saved.benchPosition.y==1)
    panel.destroyAll(); ticks={}; createdButtons,createdToggles,viewportWidgets={},{},{}
    package.loaded.main=nil; require('main')
    currentPawn=desk; refresh()
    assert(counterView.position.x==0 and counterView.position.y==0.75 and counterView.showTags and counterView.autoInspect)
    currentPawn=workbench; refresh()
    assert(benchView.position.x==0.625 and benchView.position.y==1 and not benchView.showTags)
    assert(benchView.autoInspect and benchView.settingsOpen,'bench preference flags not restored')
    local o2=ore(false,240,false); o2['Output Data'].TotalVoxelNum=12
    local w2=take(o2,200); onBench.onToggleLight()
    for _=1,60 do t=t+0.02; ticks[1]() end
    pause()
    assert(w2.mesh and w2.mesh:IsVisible(),'starting light after reload stayed hidden')
    saved=loadfile('memory/settings.lua')()
    assert(saved.benchCoatVisible and not saved.showBenchTags and saved.counterPosition.y==0.75 and saved.benchPosition.x==0.625)
    onCounter.onToggleAutoInspect(false)
    onBench.onToggleAutoInspect(false)
    onBench.onToggleSettings(false)
    panel.updateCounter,panel.updateWorkbench=updateC,updateB
end)
assert(tPreference and tSettings)

local function gemstone(large)
    local o=ore(true,440,false)
    local d,w=o['Output Data'],o.CurrentVoxelWorld
    local points={}
    if large then
        for x=-4,4 do for y=-4,4 do for z=-4,4 do points[#points+1]=vec(x,y,z) end end end
        points[#points+1]=vec(5,0,0)
        w.large=true
    end
    points[#points+1]=vec(large and 6 or 0,0,0)
    local r=large and 8 or 2
    w.CustomWorldBounds={Min=vec(-r,-r,-r),Max=vec(r+1,r+1,r+1)}
    function w:IsCreated() return true end
    d.TotalVoxelNum=large and 2197 or 1
    local info={MineralName=FText('row_B'),MineralQuality=2,bAnomalyVariant=false}
    d.ContinuousMineralVoxelGroups={{GroupId=0,VoxelPositions=points,MineralIdentificationInfo=info}}
    return o
end
function api:GetBounds(w)
    return {Min=w.CustomWorldBounds.Min}
end
local baseVoxels=api.GetVoxelsValueAndMaterial
function api:GetVoxelsValueAndMaterial(out,w,positions)
    w.reads=(w.reads or 0)+1
    if not w.large then return baseVoxels(self,out,w,positions) end
    for i,p in ipairs(positions) do
        local v=math.max(math.abs(p.X),math.abs(p.Y),math.abs(p.Z))-6
        out[i]=param({Position=p,Value=v,Material=v<=0 and {name='row_B'} or nil})
    end
end
function api:IsVoxelInIdentifiedContinuousMineralGroup(d,p) return d.marked==true end
function api:MarkContinuousMineralGroupIdentified(d,p,info)
    assert(not d.marked and info==d.ContinuousMineralVoxelGroups[1].MineralIdentificationInfo)
    d.marked=true
    return true
end
local function marked(o) return o['Output Data'].marked end
local function offer(...)
    local group1=group(...)
    function desk.VoxelWorldCtlsArrayss:Find()
        return param({VoxelWorldCtlsArrays_5_F4450F434BEB65E40D1D679EDEBA44FA={group1,group(later)}})
    end
    currentPawn,desk.GuestOnTable=desk,true
    refresh()
end
local function newPanels()
    require('panel').destroyAll()
    createdButtons,createdToggles,viewportWidgets={},{},{}
end
local tLoupe=check('counter loupe includes inspected stock only and never calls the torch or detectors',function()
    newPanels()
    local first,second,stock,bench=gemstone(),gemstone(),gemstone(),gemstone()
    later=gemstone();stock.InStorage=true;bench.AsWorkbenchTarget=true
    desk.InspectedOre=first;first.AsWorkbenchTarget=true
    local before=samples
    offer(first,second,stock,bench)
    findButton('放大镜'):click()
    assert(not marked(first) and not marked(second),'loupe ran inside button hook')
    refresh()
    assert(not marked(first) and not marked(second),'observation was instantaneous')
    refresh();refresh()
    assert(marked(first) and first.discovered and not marked(second),'observations must be sequential')
    pause()
    assert(marked(first) and marked(second) and second.discovered,'displayed ore missed')
    assert(not marked(stock) and not marked(bench) and not marked(later),'scanned a non-sale ore')
    assert(samples==before and first.calls+second.calls==0)
    desk.InspectedOre=nil;desk.GuestOnTable=false;refresh()
end)
local tLoupeBatch=check('eight displayed ores finish even when the bounds function returns no Max',function()
    newPanels()
    local batch={}
    for i=1,8 do batch[i]=gemstone() end
    offer(table.unpack(batch))
    findButton('放大镜'):click()
    for i=1,8 do
        pause()
        assert(marked(batch[i]) and batch[i].discovered,'missing discovery at slot '..i)
    end
    assert(findButton('放大镜') and not marked(later))
    desk.GuestOnTable=false;refresh()
end)
local tBoundsRetry=check('one unready ore is skipped and a retry discovers only that ore',function()
    newPanels()
    local first,pending,last=gemstone(),gemstone(),gemstone()
    local w=pending.CurrentVoxelWorld
    local bounds=w.CustomWorldBounds
    w.CustomWorldBounds=nil
    offer(first,pending,last)
    findButton('放大镜'):click()
    pause();pause();refresh()
    assert(first.discovered and last.discovered and not marked(pending) and not pending.discovered)
    w.CustomWorldBounds=bounds
    findButton('放大镜'):click()
    pause();pause()
    assert(marked(pending) and pending.discovered and findButton('放大镜'))
    desk.GuestOnTable=false;refresh()
end)
local tLoupeStop=check('cancel, purchase, stock replacement and leaving the counter stop pending writes',function()
    for _,action in ipairs({'cancel','buy','replace','leave','merchant'}) do
        local o=gemstone(true)
        offer(o);findButton('放大镜'):click();refresh()
        local stop=findButton('取消鉴定')
        assert(stop and not marked(o),'expected pending batch')
        if action=='cancel' then stop:click()
        elseif action=='buy' then deposit(o)
        elseif action=='replace' then offer(gemstone())
        elseif action=='leave' then currentPawn=walking
        else desk.GuestOnTable=false end
        for i=1,7 do refresh() end
        assert(not marked(o) and not marked(later),action..' left pending mark')
        desk.GuestOnTable=false;currentPawn=desk;refresh()
        assert(findButton('放大镜'))
    end
end)
local tObserveStop=check('manual lens, menus, cancel or buying during observation cannot finish the pending gem',function()
    for _,action in ipairs({'manual','mode','pause','codex','character','buy','cancel'}) do
        local o=gemstone()
        offer(o);findButton('放大镜'):click();refresh()
        local stop=findButton('取消鉴定')
        assert(stop and not marked(o),'expected a timed observation')
        if action=='manual' then lens.ShowingMonocle=true
        elseif action=='mode' then lens.CurrentModeIndex=1
        elseif action=='pause' then player.InPauseMenu=true
        elseif action=='codex' then player.codex=true
        elseif action=='character' then player.ViewingCharacterWindow=true
        elseif action=='buy' then deposit(o)
        else stop:click() end
        pause()
        lens.ShowingMonocle,lens.CurrentModeIndex=false,0
        player.InPauseMenu,player.codex,player.ViewingCharacterWindow=false,false,false
        pause()
        assert(not marked(o) and not o.discovered and findButton('放大镜'),action..' failed to stop observation')
        desk.GuestOnTable=false;refresh()
    end
end)
local tBenchLoupe=check('bench loupe inspects the workpiece only and stops on replacement or cutting',function()
    newPanels()
    local selected,other=gemstone(),gemstone()
    currentPawn=workbench;workbench.CurrentVoxelWorldCtl=selected
    selected.AsGood=false;card['Voxel World Ctl']=other
    workbench['WBP Info Click Ore']=card;refresh()
    local btn=findButton('放大镜',viewportWidgets[1]);btn:click();pause()
    assert(marked(selected) and selected.discovered and not marked(other) and not other.discovered,'storage selection overrode the workpiece')
    for _,action in ipairs({'swap','cut','recalc','leave'}) do
        local o=gemstone(true)
        o.AsGood=false;currentPawn=workbench;workbench.CurrentVoxelWorldCtl=o;refresh()
        btn:click();refresh();assert(findButton('取消鉴定'))
        if action=='swap' then workbench.CurrentVoxelWorldCtl=other
        elseif action=='cut' then o['Output Data'].TotalVoxelNum=1800
        elseif action=='recalc' then o.Calculating=true
        else currentPawn=walking end
        for i=1,7 do refresh() end
        assert(not marked(o) and not marked(other),action..' did not cancel bench loupe')
    end
end)
local function frame()
    t=t+1/32
    for _,tick in ipairs(ticks) do tick() end
end
local tFast=check('eight large stones incur only one initial tick plus eight full serial timers',function()
    newPanels()
    local batch={}
    for i=1,8 do batch[i]=gemstone(true) end
    offer(table.unpack(batch));findButton('放大镜'):click()
    -- 每颗需要 0.4 秒，32 Hz 下不能早于第 13 次更新完成。
    local early,late=false,false
    for tick=1,105 do
        frame()
        for i,o in ipairs(batch) do
            if o.discovered and tick<1+13*i then early=true end
            if not o.discovered and tick>=1+13*i then late=true end
        end
    end
    local done=findButton('放大镜')
    desk.GuestOnTable=false;refresh()
    assert(not early,'observations overlapped')
    assert(not late and done,'extra scan ticks between stones')
end)
local tKnown=check('a repeat press skips all eight known stones within one tick',function()
    newPanels()
    local batch={}
    for i=1,8 do batch[i]=gemstone();batch[i]['Output Data'].marked=true end
    offer(table.unpack(batch));findButton('放大镜'):click();frame()
    local done=findButton('放大镜')
    desk.GuestOnTable=false;refresh()
    for _,o in ipairs(batch) do assert(not o.discovered and not o.CurrentVoxelWorld.reads) end
    assert(done,'one tick per known stone')
end)
assert(check('counter gives distinct visible feedback on every zero-result scan',function()
    newPanels()
    local batch={}
    for i=1,8 do batch[i]=gemstone();batch[i]['Output Data'].marked=true end
    offer(table.unpack(batch))
    for i=1,6 do
        findButton('放大镜'):click();refresh()
        assert(hasText(viewportWidgets[1],('放大镜第 %d 次：已查 8 块，未发现待鉴定露头'):format(i)),'missing feedback on scan '..i)
    end
    desk.GuestOnTable=false;refresh()
    for _,o in ipairs(batch) do assert(not o.discovered and not o.CurrentVoxelWorld.reads) end
end))
assert(check('manual monocle compares a missed surface hit only on the same scanned counter ore',function()
    newPanels()
    local o=gemstone();offer(o)
    o['Output Data'].marked=true
    findButton('放大镜'):click();refresh()
    local hook=assert(hooks['/Game/AGCMC/CharacterAndItem/Goggle/BP_Monocle.BP_Monocle_C:OnComplete_B2BD0E944782159759875B9CC8CEC324'],'no manual comparison')
    local output,old={},print
    print=function(s) output[#output+1]=s end
    lens.TraceVoxelWorldCtl=o
    local info=lens.CurrentIdentification
    lens.CurrentIdentification=o['Output Data'].ContinuousMineralVoxelGroups[1].MineralIdentificationInfo
    hook.pre(param(lens))
    lens.ShowingMonocle=true;hook.pre(param(lens))
    lens.TraceVoxelWorldCtl=gemstone();hook.pre(param(lens))
    lens.TraceVoxelWorldCtl=nil;lens.CurrentIdentification=info;lens.ShowingMonocle=false;print=old
    assert(#output==1 and output[1]:find('手动鉴定对照') and not o.discovered,'not restricted to manual hits on scanned stock')
    desk.GuestOnTable=false;refresh()
end))
assert(check('zero scan reports one aggregate breakdown without a manual event',function()
    newPanels()
    local a,b=gemstone(),gemstone()
    a['Output Data'].marked=true
    b['Output Data'].ContinuousMineralVoxelGroups[1].VoxelPositions={}
    offer(a,b)
    local output,old={},print
    print=function(s) if s:find('放大镜阶段') then output[#output+1]=s else old(s) end end
    findButton('放大镜'):click();refresh();refresh()
    print=old
    desk.GuestOnTable=false;refresh()
    assert(#output==1 and output[1]:find('已鉴定=1') and output[1]:find('空坐标=1'),'missing stage breakdown')
end))
assert(check('eight exposed rank-zero ores are inspected and a repeat scan has no new discoveries',function()
    newPanels()
    local batch={}
    for i=1,8 do batch[i]=gemstone() end
    local old=minerals.FindRow
    function minerals:FindRow(key)
        local row=old(self,key);row.GemRank=0;return row
    end
    offer(table.unpack(batch));findButton('放大镜'):click()
    for i=1,20 do refresh() end
    local count=0
    for _,o in ipairs(batch) do if o.discovered and marked(o) then count=count+1 end end
    findButton('放大镜'):click();refresh()
    minerals.FindRow=old
    local done=hasText(viewportWidgets[1],'未发现待鉴定露头')
    desk.GuestOnTable=false;refresh()
    assert(count==8 and done,'rank-zero discoveries: '..count)
end))
local tHints=check('disabled tool buttons explain why and detection lists owned channels',function()
    newPanels();own({})
    local o=gemstone();o.CurrentVoxelWorld.CustomWorldBounds.Max=vec(2,2,2)
    offer(o);t=t+2;refresh()
    local win=viewportWidgets[1]
    assert(hasText(win,'未拥有检测工具') and hasText(win,'未拥有手电'),'missing disabled tool hint')
    t=t+2;own({relic=true});refresh()
    assert(not hasText(win,'未拥有检测工具') and hasText(win,'未拥有手电'),'hint did not follow purchase')
    findButton('一键检测',win):click();refresh()
    assert(hasText(win,'已检 1 块：遗物 1'),'missing detector channel summary')
    local realGet=api.GetNumOfItem
    function api:GetNumOfItem() error('mock inventory read failure',0) end
    local cap,oldPrint={},print
    print=function(m) cap[#cap+1]=m end
    t=t+4;refresh()
    print=oldPrint
    api.GetNumOfItem=realGet
    local logged=false
    for _,m in ipairs(cap) do if tostring(m):find('读取已购工具失败',1,true) then logged=true end end
    assert(logged and hasText(win,'检测工具读取失败，详见日志'),'missing read failure hint')
    desk.GuestOnTable=false;currentPawn=walking;refresh();newPanels();own({})
    local w=gemstone();w.AsGood=false;workbench.CurrentVoxelWorldCtl=w
    workbench['WBP Info Click Ore']=card;card['Voxel World Ctl']=w
    currentPawn=workbench;refresh()
    local bw=viewportWidgets[1]
    assert(hasText(bw,'未拥有检测工具') and hasText(bw,'未拥有手电'),'workbench tool hint missing')
    own({relic=true,corruption=true,activation=true,light=true});t=t+2;refresh()
    assert(not hasText(bw,'未拥有检测工具') and not hasText(bw,'未拥有手电'),'workbench hints did not clear')
    currentPawn=walking;workbench.CurrentVoxelWorldCtl=nil;refresh()
end)
local tStale=check('cutting marks historical detection as before-cut and re-detection clears it',function()
    newPanels();own({relic=true,corruption=true,activation=true,light=true})
    local o=gemstone();o.AsGood=false;o['Output Data'].TotalVoxelNum=20
    workbench.CurrentVoxelWorldCtl=o;workbench['WBP Info Click Ore']=card;card['Voxel World Ctl']=o
    currentPawn=workbench;refresh()
    local win=viewportWidgets[1]
    local tags=findToggle('显示悬浮',win);local changedTags,openedSettings=false,false
    if tags and not tags.IsOn then
        findButton('设置',win):click();refresh();openedSettings=true
        tags:click();refresh();changedTags=true
        assert(tags.IsOn,'workbench show-tags toggle did not turn on')
    end
    findButton('一键检测',win):click();pause()
    assert(hasText(box,'遗物：【有】') and not hasText(box,'切割前读数'),'initial detection readout wrong')
    local shown=false
    for _,tag in ipairs(findVisibleOreTags()) do if hasText(tag,'遗物:【有】') then shown=true end end
    assert(shown,'missing workbench floating detection tag')
    o['Output Data'].TotalVoxelNum=19;refresh();pause()
    assert(hasText(box,'遗物：【有】') and hasText(box,'切割前读数，可重新检测'),'missing stale card note')
    local staleTag=false
    for _,tag in ipairs(findVisibleOreTags()) do if hasText(tag,'切割前读数') then staleTag=true end end
    assert(staleTag,'missing stale floating note')
    findButton('一键检测',win):click();pause()
    assert(not hasText(box,'切割前读数') and not hasTag('切割前读数'),'re-detection did not clear stale mark')
    if changedTags then findToggle('显示悬浮',viewportWidgets[1]):click();refresh() end
    if openedSettings then findButton('设置',win):click();refresh() end
    currentPawn=walking;workbench.CurrentVoxelWorldCtl=nil;desk.GuestOnTable=false;refresh()
end)
local tBlocked=check('loupe names the exact open window that blocks automatic identification',function()
    newPanels();own({relic=true,corruption=true,activation=true,light=true})
    local o=gemstone();offer(o)
    local output,old={},print
    print=function(s) output[#output+1]=s end
    for _,case in ipairs({{'InPauseMenu','请关闭暂停菜单后再鉴定'},{'ViewingCharacterWindow','请关闭角色窗口后再鉴定'},{'codex','请关闭图鉴后再鉴定'}}) do
        player[case[1]]=true
        findButton('放大镜'):click();refresh()
        player[case[1]]=false
        assert(output[#output] and output[#output]:find(case[2],1,true),'missing specific block message: '..case[2])
    end
    print=old;desk.GuestOnTable=false;refresh()
end)
local tDiag=check('successful scans and manual checks after them do not spam diagnostics',function()
    newPanels();own({relic=true,corruption=true,activation=true,light=true})
    local o=gemstone();offer(o)
    local output,old={},print
    print=function(s) if s:find('手动鉴定对照',1,true) or s:find('放大镜阶段',1,true) then output[#output+1]=s else old(s) end end
    findButton('放大镜'):click()
    for i=1,8 do refresh() end
    local hook=assert(hooks['/Game/AGCMC/CharacterAndItem/Goggle/BP_Monocle.BP_Monocle_C:OnComplete_B2BD0E944782159759875B9CC8CEC324'])
    lens.TraceVoxelWorldCtl=o;lens.ShowingMonocle=true;hook.pre(param(lens));lens.ShowingMonocle=false
    print=old;desk.GuestOnTable=false;refresh()
    assert(o.discovered and #output==0,'unexpected diagnostic output after successful scan')
end)
assert(check('workbench shares one status line between hints and messages',function()
    newPanels();own({})
    local o=gemstone();o.AsGood=false
    workbench.CurrentVoxelWorldCtl=o;workbench['WBP Info Click Ore']=card;card['Voxel World Ctl']=o
    currentPawn=workbench;refresh()
    local win=viewportWidgets[1]
    assert(not findToggle('抛光石全抛',win),'polish toggle should be removed')
    assert(hasText(win,'未拥有检测工具') and hasText(win,'未拥有手电'),'hint was obscured by status line')
    own({relic=true,corruption=true,activation=true,light=true});t=t+2;refresh()
    assert(not hasText(win,'未拥有检测工具') and not hasText(win,'未拥有手电'),'hint did not clear')
    assert(not hasText(win,'全抛'),'idle status should stay hidden')
    findButton('一键检测',win):click();pause()
    assert(hasText(win,'检测：'),'detect message missing')
    t=t+9;refresh()
    assert(not hasText(win,'检测：'),'detect message did not expire')
    currentPawn=walking;workbench.CurrentVoxelWorldCtl=nil;desk.GuestOnTable=false;refresh()
end))
local tPreview=check('buying or cancelling a prepared stone cannot trigger a later discovery',function()
    for _,action in ipairs({'buy','cancel'}) do
        newPanels()
        local a,b,c=gemstone(),gemstone(true),gemstone()
        offer(a,b,c);findButton('放大镜'):click()
        for i=1,8 do frame() end
        local prepared=b.CurrentVoxelWorld.reads
        assert(not marked(a) and not marked(b) and not c.CurrentVoxelWorld.reads)
        if action=='buy' then deposit(b) else findButton('取消鉴定'):click() end
        for i=1,40 do frame() end
        desk.GuestOnTable=false;refresh()
        assert(prepared and not marked(b) and not b.discovered,'pending work was not prepared or discarded')
        if action=='buy' then assert(a.discovered and c.discovered)
        else assert(not marked(a) and not marked(c)) end
    end
end)
local tNear=check('an early exposure in a large group does not scan the opposite half',function()
    local o=gemstone(true)
    local points=o['Output Data'].ContinuousMineralVoxelGroups[1].VoxelPositions
    table.insert(points,42,table.remove(points))
    local loupe=require('loupe')
    local job=loupe.start(o,minerals,lens)
    assert(not loupe.step(job) and job.observing)
    assert(o.CurrentVoxelWorld.reads<=24,'too many density reads: '..o.CurrentVoxelWorld.reads)
end)
local tReload=check('workbench refresh after loading replaces dead controls and targets the new ore',function()
    newPanels()
    local before,after=gemstone(),gemstone()
    before.AsGood,after.AsGood=false,false
    currentPawn=workbench;workbench.CurrentVoxelWorldCtl=before;refresh()
    local old=viewportWidgets[1]
    assert(findButton('放大镜',old))
    old:RemoveFromParent()
    function old:IsValid() return false end
    for _,list in ipairs({createdButtons,createdToggles}) do
        for _,w in ipairs(list) do function w:IsValid() return false end end
    end
    currentPawn=walking;refresh()
    currentPawn=workbench;workbench.CurrentVoxelWorldCtl=after;refresh()
    local win=viewportWidgets[1]
    assert(win and win~=old and win:IsInViewport(),'workbench missing after load')
    findButton('放大镜',win):click();pause()
    assert(marked(after) and after.discovered and not marked(before),'wrong workpiece after load')
end)
local tDrill=check('continuous drilling bounds input polling and avoids recreating detail rows',function()
    newPanels()
    currentPawn=desk;refresh()
    local o=ore(true,400,false)
    o.AsGood=false;o['Output Data'].TotalVoxelNum=3000
    currentPawn=workbench;workbench.CurrentVoxelWorldCtl=o
    workbench['WBP Info Click Ore']=card;card['Voxel World Ctl']=o
    refresh();findButton('一键检测',viewportWidgets[2]):click();pause()
    assert(hasText(box,'遗物：【有】'))
    local pressed,created,create=0,0,api.Create
    function api:Create(...) created=created+1;return create(self,...) end
    for _,b in ipairs(createdButtons) do
        local f=b.Button.IsPressed
        function b.Button:IsPressed() pressed=pressed+1;return f(self) end
    end
    local inventoryBefore=toolLookups
    for i=1,600 do
        t=t+1/60
        o.Calculating=i%10~=0
        if i%4==1 then
            o['Output Data'].TotalVoxelNum=o['Output Data'].TotalVoxelNum-1
            for _,v in ipairs(box._children) do v._parent=nil end
            box._children={}
        end
        ticks[1]()
    end
    api.Create=create
    local during=toolLookups-inventoryBefore
    o.Calculating=false;pause()
    print('drill',pressed,created,during)
    assert(during<=1 and toolLookups>inventoryBefore+during,'inventory polling not deferred and resumed')
    assert(hasText(box,'遗物：【有】'),'detail readout never recovered')
    assert(pressed<1200 and created<=4,('button checks %d; new widgets %d'):format(pressed,created))
end)
local tPersistent=check('all toolbar preferences survive a restart without starting a task',function()
    local function restart()
        newPanels();ticks={};Polish.setEnabled(false)
        package.loaded.main=nil;require('main')
    end
    newPanels()
    local o=ore(true,250,false)
    offer(o)
    findButton('表面照色',viewportWidgets[1]):click();pause()
    findButton('隐藏照色',viewportWidgets[1]):click();refresh()
    currentPawn=workbench;workbench.CurrentVoxelWorldCtl=nil;refresh()
    assert(Polish.isEnabled() and not findToggle('抛光石全抛'),'polish should always be on without a toggle')
    local precision=findToggle('小凿自动停')
    local chain=findToggle('同矿续');assert(chain and not chain.IsOn,'same-ore chain should default off')
    local drill=findToggle('手钻单发');assert(drill and not drill.IsOn,'single drill should default off')
    chain:click();refresh()
    drill:click();refresh()
    assert(precision and precision.IsOn,'precision should initially be on')
    precision:click();refresh()
    local saved=loadfile('memory/settings.lua')()
    assert(saved.precisionEnabled==false and saved.precisionChainEnabled==true and saved.counterCoatVisible==false and saved.polishEnabled==true,'missing precision, chain, counter coat or polish preference')
    assert(saved.benchCoatVisible and not saved.showBenchTags and saved.showCounterTags)
    local before=samples
    restart();local nextOre=ore(false,360,false);offer(nextOre)
    assert(samples==before and not nextOre.CurrentVoxelWorld.mesh and nextOre.calls==0)
    findButton('表面照色',viewportWidgets[1]):click();pause()
    assert(nextOre.CurrentVoxelWorld.mesh and nextOre.CurrentVoxelWorld.mesh:IsVisible(),'starting coloring stayed hidden after restart')
    assert(findButton('隐藏照色',viewportWidgets[1]))
    currentPawn=workbench;refresh()
    assert(Polish.isEnabled() and not findToggle('抛光石全抛'),'polish should always be on after restart')
    drill=findToggle('手钻单发');assert(drill.IsOn,'single drill did not restore')
    drill:click();refresh()
    chain=findToggle('同矿续');assert(chain.IsOn,'same-ore chain did not restore')
    chain:click();refresh()
    precision=findToggle('小凿自动停');assert(not precision.IsOn,'disabled precision was lost')
    precision:click();refresh()
    restart();refresh()
    assert(not findToggle('手钻单发').IsOn,'single drill did not stay off')
    assert(not findToggle('同矿续').IsOn,'disabled same-ore chain was lost')
    assert(findToggle('小凿自动停').IsOn,'enabled precision was lost')
    assert(Polish.isEnabled() and not findToggle('抛光石全抛'),'polish should always be on after restart')
    assert(loadfile('memory/settings.lua')().counterCoatVisible==true)
end)
local tAccess=check('each detector runs only when owned; reports only that channel even after purchase',function()
    newPanels();currentPawn=walking;desk.GuestOnTable=false;refresh()
    local o=ore(true,250,false);local calls={relic=0,corruption=0,activation=0}
    function o:HaveRelicActorContained(out) calls.relic=calls.relic+1;out.Have=false end
    function o:IsHavingCorruption(out) calls.corruption=calls.corruption+1;out.HaveCorruption=true end
    local ratio=api.CalculateActivationRatio
    function api:CalculateActivationRatio(...) calls.activation=calls.activation+1;return ratio(self,...) end
    card['Voxel World Ctl']=o;desk.WBP_InfoClickOre=card
    own({relic=true});offer(o)
    local win=viewportWidgets[1]
    local inspect=findButton('一键检测',win)
    assert(inspect._isEnabled and not findButton('表面照色',win)._isEnabled)
    inspect:click();refresh()
    assert(calls.relic==1 and calls.corruption==0 and calls.activation==0,'unowned detector ran')
    assert(hasText(box,'遗物：无') and not hasText(box,'腐化') and not hasText(box,'活化'))
    assert(hasTag('遗物:无') and not hasTag('腐化') and not hasTag('活化'))
    own({corruption=true});inspect:click();refresh()
    assert(calls.relic==1 and calls.corruption==1 and calls.activation==0)
    assert(hasTag('腐化:【有】') and not hasTag('遗物') and not hasText(box,'活化'))
    own({activation=true});inspect:click();refresh()
    assert(calls.relic==1 and calls.corruption==1 and calls.activation==1)
    assert(hasText(box,'活化：25.0%%') and not hasTag('腐化') and not hasText(box,'遗物'))
    workbench.OreStorage['WBP Storage Click Ore']=card
    deposit(o);desk.GuestOnTable=false;currentPawn=walking;refresh()
    assert(hasText(box,'活化：25.0%%') and not hasText(box,'遗物') and not hasText(box,'腐化'))
    workbench.OreStorage['WBP Storage Click Ore']=nil;api.CalculateActivationRatio=ratio
end)
local tNoTools=check('no tools blocks counter and workbench scans and torch but not the loupe',function()
    for _,mode in ipairs({'counter','workbench'}) do
        currentPawn=walking;desk.GuestOnTable=false;refresh();newPanels()
        own({})
        local o=gemstone();local before=samples
        o.CurrentVoxelWorld.CustomWorldBounds.Max=vec(2,2,2) -- 单体素手电样本以原点为中心
        card['Voxel World Ctl']=o
        if mode=='counter' then offer(o) else
            o.AsGood=false;currentPawn=workbench;workbench.CurrentVoxelWorldCtl=o;refresh()
        end
        local win=viewportWidgets[1]
        local inspect,light,loupe=findButton('一键检测',win),findButton('表面照色',win),findButton('放大镜',win)
        assert(not inspect._isEnabled and not light._isEnabled and loupe._isEnabled,'unowned buttons not disabled')
        inspect:click();light:click();pause()
        assert(o.calls==0 and samples==before and not o.CurrentVoxelWorld.mesh,'ran a locked tool')
        loupe:click();pause();assert(o.discovered,'loupe incorrectly locked')
        own({light=true});t=t+2;refresh()
        assert(light._isEnabled and not inspect._isEnabled,'torch purchase not detected')
        light:click();pause();assert(samples>before and o.calls==0,'independent flashlight failed')
        own({relic=true});t=t+2;refresh()
        assert(inspect._isEnabled);inspect:click();refresh()
        assert(o.calls==1 and hasText(box,'遗物：【有】') and not hasText(box,'活化') and not hasText(box,'腐化'))
    end
end)
local tPrecision=check('workbench tick releases a precision stop on toggle off, mouse up or station change',function()
    newPanels();currentPawn=walking;desk.GuestOnTable=false;refresh()
    local h=mockHandling
    local o=gemstone();local w=o.CurrentVoxelWorld
    o.AsGood=false;workbench.CurrentVoxelWorldCtl=o
    currentPawn=workbench;refresh()
    local sw=findToggle('小凿自动停');assert(sw and sw.IsOn)
    local target=obj({CT_TargetX=0,CT_TargetY=0,CT_TargetZ=0,CT_TargetBusy=0,ticking=true})
    function target:HasPrecisionTarget() return true end
    function target:IsComponentTickEnabled() return self.ticking end
    function target:SetComponentTickEnabled(on) self.ticking=on end
    function w:IsCreated() return true end
    PropertyTypes={IntProperty='int',ByteProperty='byte'}
    function RegisterCustomProperty() end
    h.tool=obj({PrecisionTarget=target,GetFullName=function() return 'BP_Tool_Chisel_Precision_C /Game/Test' end})
    function h:SetUseBlocked(reason,on) assert(reason=='CounterToolsPrecision');self.stop=on;if on then self.state=3 end end
    function player:IsInputKeyDown(key) assert(key.KeyName=='LeftMouseButton');return self.down end
    local get=api.GetVoxelsValueAndMaterial
    function api:GetVoxelsValueAndMaterial(out,world,ps)
        assert(world==w and #ps==1);out[1]=param({Position=ps[1],Value=1})
    end
    local function use(pressed)
        local hook=assert(hooks['/Script/GCMC.ToolHandlingComponent:'..(pressed and 'HandleUsePressed' or 'HandleUseReleased')])
        hook.pre(param(h))
        if hook.post then hook.post(param(h)) end
    end
    for _,action in ipairs({'release','disable','leave'}) do
        player.down=true;h.state=4;use(true);frame();frame()
        assert(h.stop and not target.ticking,'did not stop the tool')
        if action=='release' then player.down=false;use(false);frame()
        elseif action=='disable' then sw:click();frame()
        else currentPawn=walking;refresh() end
        assert(not h.stop and target.ticking,action..' left a locked tool')
        if action=='disable' then sw:click();refresh() end
    end
    api.GetVoxelsValueAndMaterial=get
end)
assert(check('workbench chain toggle continues same ore and stops on a different ore',function()
    newPanels();currentPawn=walking;desk.GuestOnTable=false;refresh()
    local h=mockHandling
    local o=gemstone();local w=o.CurrentVoxelWorld
    o.AsGood=false;workbench.CurrentVoxelWorldCtl=o
    currentPawn=workbench;refresh()
    local chain=findToggle('同矿续');assert(chain and not chain.IsOn)
    chain:click();refresh()
    local target=obj({CT_TargetX=0,CT_TargetY=0,CT_TargetZ=0,CT_TargetBusy=0,ticking=true})
    function target:HasPrecisionTarget() return true end
    function target:IsComponentTickEnabled() return self.ticking end
    function target:SetComponentTickEnabled(on) self.ticking=on end
    function w:IsCreated() return true end
    PropertyTypes={IntProperty='int',ByteProperty='byte'}
    function RegisterCustomProperty() end
    h.tool=obj({PrecisionTarget=target,GetFullName=function() return 'BP_Tool_Chisel_Precision_C /Game/Test' end})
    function h:SetUseBlocked(reason,on) assert(reason=='CounterToolsPrecision');self.stop=on;if on then self.state=3 end end
    function player:IsInputKeyDown(key) assert(key.KeyName=='LeftMouseButton');return self.down end
    local values={['0,0,0']=-1}
    local colors={['0,0,0']={R=0.1,G=0.2,B=0.3,A=0.4},['2,0,0']={R=0.9,G=0.2,B=0.3,A=0.4}}
    local oldGet,oldColor=api.GetVoxelsValueAndMaterial,api.GetColor
    function api:GetVoxelsValueAndMaterial(out,world,ps)
        assert(world==w and #ps==1);local p=ps[1]
        local k=('%d,%d,%d'):format(p.X,p.Y,p.Z)
        out[1]=param({Position=p,Value=values[k] or -0.5,Material={color=colors[k] or colors['0,0,0']}})
    end
    function api:GetColor(material) return material.color end
    local function use(pressed)
        local hook=assert(hooks['/Script/GCMC.ToolHandlingComponent:'..(pressed and 'HandleUsePressed' or 'HandleUseReleased')])
        hook.pre(param(h));if hook.post then hook.post(param(h)) end
    end
    player.down=true;h.state=4;h.stop=false;use(true)
    frame();assert(not h.stop and not target.ticking,'did not lock initial region')
    values['0,0,0']=1;frame()
    assert(not h.stop and target.ticking,'chain stopped or failed to re-aim at break')
    target.CT_TargetX=1;values['1,0,0']=-0.5;frame()
    assert(not h.stop and not target.ticking and target.CT_TargetX==1,'same ore did not continue')
    values['1,0,0']=1;frame()
    assert(not h.stop and target.ticking,'second break did not wait for next region')
    target.CT_TargetX=2;values['2,0,0']=-0.5;frame()
    assert(h.stop and h.state==3,'different ore did not stop')
    target.CT_TargetX=3;values['3,0,0']=-0.5;frame()
    assert(not h.stop and h.state==4 and not target.ticking and target.CT_TargetX==3,'same ore did not resume while held')
    values['3,0,0']=1;frame()
    assert(not h.stop and target.ticking,'resumed ore did not continue chaining')
    player.down=false;use(false);frame()
    assert(not h.stop and target.ticking,'resumed ore did not clear on release')
    api.GetVoxelsValueAndMaterial,api.GetColor=oldGet,oldColor
    chain:click();refresh()
end))
assert(check('workbench drill alone rearms on quick release and permits continuous use after toggle off',function()
    newPanels();currentPawn=workbench;refresh()
    local h=mockHandling
    local drill=findToggle('手钻单发')
    local chisel=findToggle('小凿自动停')
    assert(chisel.IsOn and not drill.IsOn)
    chisel:click();refresh();drill:click();refresh()
    h.tool=obj({GetFullName=function() return 'BP_Tool_Chisel_HandDrill_C /Game/Test' end})
    local hit=assert(hooks['/Script/Voxel.VoxelGCMC:ChiselWork'])
    local press=hooks['/Script/GCMC.ToolHandlingComponent:HandleUsePressed']
    local release=hooks['/Script/GCMC.ToolHandlingComponent:HandleUseReleased']
    for i=1,2 do
        player.down=true;h.state=4;press.post(param(h))
        assert(not h.stop);hit.post(param(api),param(h.tool));assert(h.stop and h.state==3)
        player.down=false;release.pre(param(h));assert(not h.stop)
    end
    drill:click();refresh();h.state=4;player.down=true
    hit.post(param(api),param(h.tool));assert(not h.stop and h.state==4)
    player.down=false;h.state=3;currentPawn=walking;refresh()
end))
assert(check('tea merchant toolbar replaces ore controls and persists shop state through main settings',function()
    newPanels()
    local panel=require('panel')
    local realShop=panel.updateShop
    local shopVM,shopMove
    function panel.updateShop(ctx,p,vm,a,h)
        shopVM=vm
        shopMove=type(h)=='table' and h.onMove or h
        return realShop(ctx,p,vm,a,h)
    end
    local original=guest.GetFName
    function guest:GetFName() return {ToString=function() return 'ItemMerchant_Tea' end} end
    local page=obj({WindowState=2,['Override Item Array']=true,['Item Array']={}})
    local win=obj({Page_Inventory=page,IsInViewport=function() return true end})
    desk['WBP Character Window']=win
    player.ViewingCharacterWindow,player.WBP_CharacterWindow=true,win
    offer()
    assert(findButton('购买全部') and not findButton('上次购买') and not findButton('一键检测'))
    assert(shopMove,'merchant panel did not receive its position handler')
    shopMove({x=0.25,y=0.5});refresh()
    local saved=loadfile('memory/settings.lua')()
    assert(type(saved.shopAlwaysMax)=='boolean' and saved.shopLast==nil and saved.shopRecords==nil and saved.shopSchemes==nil and saved.drillEnabled~=nil and saved.shopMode==nil)
    assert(saved.shopPosition.x==0.25 and saved.shopPosition.y==0.5 and shopVM.position.x==0.25 and shopVM.position.y==0.5)
    page.WindowState=9;refresh()
    assert(findButton('一键检测') and not viewportWidgets[1]._removed)
    guest.GetFName=original
    panel.updateShop=realShop
    desk['WBP Character Window']=nil
    player.ViewingCharacterWindow,player.WBP_CharacterWindow=false,nil;currentPawn=walking;refresh()
end))
assert(check('merchant panel hides counter tags and card readout, then restores them when closed',function()
    newPanels();own({relic=true})
    local g1,g2=gemstone(),gemstone()
    local previousCard=card['Voxel World Ctl']
    card['Voxel World Ctl']=g1;desk.WBP_InfoClickOre=card
    offer(g1,g2)
    findButton('一键检测',viewportWidgets[1]):click();refresh()
    assert(#findVisibleOreTags()==2 and hasText(box,'遗物'),'counter overlays missing before merchant opened')
    local original=guest.GetFName
    function guest:GetFName() return {ToString=function() return 'ItemMerchant_Tea' end} end
    local page=obj({WindowState=2,['Override Item Array']=true,['Item Array']={}})
    local win=obj({Page_Inventory=page,IsInViewport=function() return true end})
    desk['WBP Character Window']=win
    player.ViewingCharacterWindow,player.WBP_CharacterWindow=true,win
    refresh()
    assert(findButton('购买全部'),'merchant panel missing')
    assert(#findVisibleOreTags()==0,'ore tags stayed visible behind merchant panel')
    assert(not hasText(box,'遗物'),'card readout stayed visible behind merchant panel')
    page.WindowState=9;refresh()
    assert(findButton('一键检测') and #findVisibleOreTags()==2 and hasText(box,'遗物'),'counter overlays did not restore')
    guest.GetFName=original
    card['Voxel World Ctl']=previousCard
    desk['WBP Character Window']=nil
    player.ViewingCharacterWindow,player.WBP_CharacterWindow=false,nil
    currentPawn=walking;desk.GuestOnTable=false;refresh()
    own({relic=true,corruption=true,activation=true,light=true})
end))
local tSaw=check('workbench saw row tracks held saw, runs actions and disables when locked',function()
    newPanels()
    local o=ore(true,420,false)
    o.AsGood=false
    workbench.CurrentVoxelWorldCtl=o;workbench['WBP Info Click Ore']=card;card['Voxel World Ctl']=o
    local tool=obj({StableSawBaseBlade=vec(1,0,0),StableSawBaseCut=vec(0,1,0),SawDirectionStep=2,
        bTransformLocked=false,bSawing=false})
    function tool:GetFullName() return 'BP_Tool_CopingSaw_Separation_C /Game/Test' end
    local oldTool=mockHandling.tool
    mockHandling.tool=tool
    currentPawn=workbench;refresh()
    local win=viewportWidgets[1]
    assert(findButton('直切 1/3',win),'saw plane label missing on workbench')
    assert(findButton('下一切面',win) and findButton('换侧进刀',win),'saw actions missing on workbench')
    t=t+1
    findButton('下一切面',win):click();pause()
    assert(findButton('直切 2/3',win),'nextPlane did not update plane label')
    assert(hasText(win,'线锯：直切 2/3'),'saw notice banner missing')
    t=t+1
    findButton('直切 2/3',win):click();pause()
    assert(findButton('斜面 1/6',win),'toggleKind did not jump to diagonal plane')
    local cut=vec(tool.StableSawBaseCut.X,tool.StableSawBaseCut.Y,tool.StableSawBaseCut.Z)
    t=t+1
    findButton('换侧进刀',win):click();pause()
    local after=tool.StableSawBaseCut
    assert(after.X==-cut.X and after.Y==-cut.Y and after.Z==-cut.Z,'flipCut did not invert base cut')
    assert(findButton('斜面 1/6',win),'flipCut changed plane')
    tool.bTransformLocked=true;t=t+1;refresh()
    for _,label in ipairs({'斜面 1/6','下一切面','换侧进刀'}) do
        assert(findButton(label,win)._isEnabled==false,'locked saw control stayed enabled: '..label)
    end
    tool.bTransformLocked=false;mockHandling.tool=oldTool
    currentPawn=walking;workbench.CurrentVoxelWorldCtl=nil;workbench['WBP Info Click Ore']=nil;refresh()
end)
assert(tAccess and tNoTools and tPrecision)
assert(tDrill and tPersistent and tSaw)
assert(tReload and tFast and tKnown and tPreview and tNear)
assert(tLoupe and tLoupeBatch and tBoundsRetry and tLoupeStop and tObserveStop and tBenchLoupe)
assert(tStorage and tIdle and tTaken and tCut and tReused and tSeparate and tFlag and tToggle and tBenchTools)
assert(tNames and tHide and tBusy and tHiddenBuy)
assert(tHints and tStale and tBlocked and tDiag)
