-- 从补丁根目录运行 lua tests/display.lua
package.path = './Mods/CounterTools/Scripts/?.lua;' .. package.path
local function vec(x,y,z) return {X=x,Y=y,Z=z} end
local function obj(t)
    t=t or {}
    function t:IsValid() return not self.destroyed end
    function t:GetAddress() return tostring(self) end
    return t
end
local function param(t) return {get=function() return t end} end
local function length(v) return math.sqrt(v.X^2+v.Y^2+v.Z^2) end
local function check(name,f)
    local ok,err=pcall(f)
    if not ok then failures=failures+1 end
    print(ok and 'PASS' or 'FAIL',name,err or '')
end
failures=0
local tags={}
local now, paintWrites, textWrites, posWrites, visibilityWrites, projections = 0,0,0,0,0,0
os.clock = function() return now end
local function textBlock(parent)
    local b=obj({text='', parent=parent})
    function b:SetText(t) self.text=t:ToString(); textWrites=textWrites+1 end
    function b:GetText() return FText(self.text) end
    function b:GetParent() return self.parent end
    function b:GetDesiredSize() return vec(utf8.len(self.text)*8,20) end
    function b:SetColorAndOpacity(sc) self.color=sc.SpecifiedColor; paintWrites=paintWrites+1 end
    function b:SetShadowColorAndOpacity(v) self.shadow=v end
    function b:SetShadowOffset(v) self.offset=v end
    function b:SetFont(v) self.font=v end
    function b:SetVisibility(v) self.vis=v end
    function b:SetAutoWrapText(v) self.wrap=v end
    return b
end
local function widget(kind)
    local w=obj({kind=kind,children={},width=kind:find('GCMCLine') and 500 or 0})
    function w:AddChildToVerticalBox(c)
        table.insert(self.children,c); c.parent=self
        return obj({SetHorizontalAlignment=function(_,n) assert(n==2) end, SetPadding=function() end})
    end
    function w:AddChildToHorizontalBox(c) return self:AddChildToVerticalBox(c) end
    function w:GetParent() return self.parent end
    function w:SetContent(c) self.children={c}; c.parent=self end
    function w:SetMaxDesiredWidth(n) self.max=n end
    function w:SetWidthOverride(n) self.max=n end
    function w:SetVisibility(v) self.vis=v; visibilityWrites=visibilityWrites+1 end
    function w:IsVisible() return self.vis~=1 end
    function w:SetAnchorsInViewport(v) assert(v.Minimum.X==0 and v.Maximum.Y==0) end
    function w:SetAlignmentInViewport(v) self.align=v end
    function w:GetDesiredSize()
        local x=self.width
        if self.TextBlock then x=96 end
        for _,c in ipairs(self.children) do x=math.max(x,c:GetDesiredSize().X) end
        return vec(math.min(x,self.max or 10000),60)
    end
    function w:SetPositionInViewport(p,dpi) self.pos=p; self.dpi=dpi; posWrites=posWrites+1 end
    function w:AddToViewport() table.insert(tags,self) end
    function w:RemoveFromParent() self.removed=true; self.vis=1 end
    function w:GetCachedGeometry() return self.geo end
    if kind:find('GCMCText') then
        w.Host=widget('SizeBox')
        w.TextBlock=textBlock(w.Host)
        w.Host:SetContent(w.TextBlock)
        w:SetContent(w.Host)
    end
    return w
end
local task=widget('Quest')
task.geo={x=0,y=30,w=320,h=390}
local api=obj()
function StaticFindObject(path)
    if path:find('/Script/UMG%.') and not path:find('Default__') then return obj({path=path}) end
    if path:find('/Game/') then return obj({path=path, FontInfo={Size=16}}) end
    return api
end
function FindFirstOf(c) if c=='WBP_QuestFocused_C' then return task end end
function FindAllOf(c) return {FindFirstOf(c)} end
function FText(s) return {ToString=function() return s end} end
function FName(s) return s end
function api:Create(ctx,cls) return widget(cls.path) end
function api:SpawnObject(cls)
    if cls.path=='/Script/UMG.TextBlock' then return textBlock() end
    if cls.path then return widget(cls.path) end
    return obj({DetectedVoxels={1}})
end
function api:GetViewportScale() return 1.5 end
function api:GetViewportSize() return vec(1920,1080) end
function api:GetLocalSize(g) return vec(g.w,g.h) end
function api:LocalToViewport(_,g,v,px,pos)
    pos.X,pos.Y=g.x+v.X,g.y+v.Y
    px.X,px.Y=pos.X*1.5,pos.Y*1.5
end
function api:ProjectWorldLocationToWidgetPosition(_,p,s) projections=projections+1; s.X,s.Y=p.X,275; return true end
function api:GetWidgetPositionOnScreenByWorldLocation(_,w,p)
    w:SetPositionInViewport(vec(p.X,275),false)
end
function api:TransformLocation(w,v) return vec(w.x+v.X,v.Y,v.Z) end
function api:InverseTransformLocation(w,v) return vec(v.X-w.x,v.Y,v.Z) end
function api:TransformDirection(_,v) return v end
api.InverseTransformDirection=api.TransformDirection
local radius=5.65
local function world(x)
    local w=obj({VoxelSize=1,x=x,CustomWorldBounds={Min=vec(-6,-6,-6),Max=vec(6,6,6)}})
    function w:GetActorScale3D() return vec(1,1,1) end
    function w:GetTransform() return self end
    function w:LocalToGlobal(v) return api:TransformLocation(self,v) end
    function w:GlobalToLocalFloatBP(v) return api:InverseTransformLocation(self,v) end
    function w:K2_GetComponentsByClass() return {param(obj({IsVisible=function() return true end,K2_LineTraceComponent=function() return false end}))} end
    function w:AddComponentByClass()
        local mesh=obj({points={},triangles={}})
        function mesh:SetCollisionEnabled(v) assert(v==0) end
        function mesh:SetCastShadow() end
        function mesh:SetGenerateOverlapEvents() end
        function mesh:SetVisibility(v) self.visible=v end
        function mesh:GetOwner() return w end
        function mesh:K2_DestroyComponent() self.destroyed=true end
        function mesh:CreateMeshSection_LinearColor(_,pts,tri)
            local start=#self.points
            for _,p in ipairs(pts) do table.insert(self.points,p) end
            for _,i in ipairs(tri) do assert(i>=0 and i<#pts); table.insert(self.triangles,start+i+1) end
        end
        function mesh:CreateDynamicMaterialInstance()
            return obj({SetVectorParameterValue=function(_,_,c) mesh.tint=c end})
        end
        w.mesh=mesh
        return mesh
    end
    return w
end
local queries, samples, unique = 0,0,{}
function api:GetVoxelsValueAndMaterial(out,w,positions)
    queries=queries+1
    for _,p in ipairs(positions) do
        unique[p.X..':'..p.Y..':'..p.Z]=true
        samples=samples+1
    end
    for i=#positions,1,-1 do
        local p=positions[i]
        if math.max(math.abs(p.X),math.abs(p.Y),math.abs(p.Z))<=6 then
            out[#out+1]=param({Position=p,Value=math.max(-1,math.min(1,length(p)-radius))})
        end
    end
end
local contacts={}
function api:GetVoxelsInRadius(_,_,_,_,_,r) assert(r==2) end
function api:GetDominantVoxelColor(w,_,_,p,_,_,c,weight)
    contacts[#contacts+1]=w:GlobalToLocalFloatBP(p)
    c.OutIndex,c.R,c.G,c.B=0,0.15,0.5,0.3
    weight.OutAccumulatedValue=1
end
function api:LinearColorToColorNameText(c,prefix)
    assert(prefix and c.R==0.15 and c.G==0.5 and c.B==0.3)
    return FText('青绿色')
end
local surface,panel=require('surface'),require('panel')
local ctx,player=obj(),obj()
local a=world(230)
local r={key=1,world=a,ore=obj({CurrentVoxelWorld=a,AsGood=true}),worldId=a:GetAddress(),result='遗物:有  腐化:无  活化:100.0%',relic=true,corruption=false,activation='100.0%',activationRatio=1}
local function getLines(w)
    local lines,parts={},{}
    local root=w.Host.children[1]
    if root.text then return {root.text},{{root}} end
    for i,row in ipairs(root.children) do
        local group=row.text and {row} or row.children
        local text=''
        for _,b in ipairs(group) do text=text..b.text end
        lines[i],parts[i]=text,group
    end
    return lines,parts
end
local function draw() panel.updateOreTags(ctx,player,{r}) end
check('three separate lines',function()
    panel.updateOreTags(ctx,player,{r})
    local lines=getLines(tags[1])
    assert(table.concat(lines,'\n')=='遗物:【有】\n腐化:无\n活化:100.0%')
end)
check('avoid visible quest and follow ore in DPI-aware coordinates',function()
    panel.updateOreTags(ctx,player,{r})
    local w=tags[1]
    local function left() return w.pos.X-w.align.X*96 end
    local bottom=w.pos.Y+(1-w.align.Y)*60
    assert(left()>=320 or bottom<=30 or bottom-60>=420,'tag behind quest')
    assert(w.dpi==false,'DPI converted twice')
    a.x=670
    panel.updateOreTags(ctx,player,{r})
    assert(math.abs(left()+48-670)<4,'did not follow ore')
    a.x=230;task.vis=1
    panel.updateOreTags(ctx,player,{r})
    assert(math.abs(left()+48-230)<4,'hidden task still displaces tag')
end)
check('card keeps its 180-unit width',function()
    local box=widget('details');box.width=180
    assert(panel.updateCardReadout(ctx,player,box,r))
    assert(box:GetDesiredSize().X==180,'width='..box:GetDesiredSize().X)
end)
local function white(c) return c and c.R==1 and c.G==1 and c.B==1 and c.A==1 end
local function rgb(c) return ('%.3f %.3f %.3f'):format(c.R,c.G,c.B) end
check('stationary projection skips redundant viewport writes',function()
    draw()
    local pos,vis=posWrites,visibilityWrites
    for i=1,40 do now=now+0.025; draw() end
    print('idle: position writes',posWrites-pos,'visibility writes',visibilityWrites-vis)
    assert(posWrites==pos and visibilityWrites==vis,'unchanged position rewritten')
end)
check('gold, rust and prismatic light travel independently without rewriting text',function()
    r.corruption=true; draw()
    local lines,parts=getLines(tags[#tags])
    assert(lines[1]=='遗物:【有】' and lines[2]=='腐化:【有】' and lines[3]=='活化:100.0%','colors not split by row')
    local before,added,old=textWrites,#tags,paintWrites
    local colors,split,hues={{},{},{}},{},{}
    local history={{},{},{}}
    for i=1,160 do
        now=now+0.025; draw()
        for j,row in ipairs(parts) do
            local c=row[1].color
            assert(row[1].shadow.A>0 and row[1].font.Size==16)
            if j==1 then assert(c.R>c.G and c.G>c.B and c.G>0.15 and c.B<0.24,'gold hue') end
            if j==2 then assert(c.R>c.G*2 and c.G>c.B and c.G<0.28,'rust hue') end
            if j==3 then hues[c.R>c.G and c.R>c.B and 'R' or (c.G>c.B and 'G' or 'B')]=true end
            local frame=math.floor(now*20)
            history[j][frame]=rgb(c)
            if history[j][frame-11] then
                assert(history[j][frame-4]==rgb(row[2].color) and history[j][frame-11]==rgb(row[#row].color),'wrong travel direction')
            end
            colors[j][rgb(c)]=true
            if rgb(c)~=rgb(row[#row].color) then split[j]=true end
        end
    end
    for j,c in ipairs(colors) do
        local n=0; for _ in pairs(c) do n=n+1 end
        assert(n>=12 and split[j],'no traveling color on line '..j)
    end
    assert(hues.R and hues.G and hues.B and textWrites==before and #tags==added)
    assert(paintWrites-old<=81*9,'too many color updates')
end)
check('zero, negative and unknown results stay white; no hidden animation',function()
    r.relic=false; r.corruption=false; r.activation='0.0%'; r.activationRatio=0; draw()
    for _,value in ipairs({'0.0%','无','?'}) do
        r.activation=value; draw()
        local lines,parts=getLines(tags[#tags])
        assert(lines[1]=='遗物:无' and lines[2]=='腐化:无' and lines[3]=='活化:'..value)
        for _,row in ipairs(parts) do for _,block in ipairs(row) do assert(white(block.color)) end end
        local old=paintWrites
        now=now+0.2; draw(); assert(old==paintWrites)
    end
    r.relic=true; draw()
    panel.hideOreTags()
    local old=paintWrites
    now=now+0.5; panel.animateOreTags(now); assert(old==paintWrites,'hidden tag animated')
    draw();assert(tags[#tags].vis==3 and paintWrites>old)
    panel.clearOreTags()
    old=paintWrites;now=now+0.3;panel.animateOreTags(now);assert(paintWrites==old)
end)
local minerals=obj()
function minerals:GetRowNames() return {'sample'} end
function minerals:FindRow(key) return key=='sample' and {Color={R=0.15,G=0.5,B=0.3,A=1}} end
local light=surface.prepare(StaticFindObject,minerals)
check('colored shell follows a round ore, no detached tiles',function()
    local done,painted
    for i=1,600 do done,painted=surface.step(light,r); if done then break end end
    assert(done and painted>0 and #contacts>0 and r.mesh)
    local pts,tri=r.mesh.points,r.mesh.triangles
    local delta=0
    for _,p in ipairs(pts) do delta=math.max(delta,math.abs(length(p)-radius)) end
    assert(delta<0.22,('max surface drift %.3f voxels'):format(delta))
    local edges,open={},0
    local function id(p) return ('%.4f:%.4f:%.4f'):format(p.X+1e-8,p.Y+1e-8,p.Z+1e-8) end
    for i=1,#tri,3 do
        for j=0,2 do
            local p,q=id(pts[tri[i+j]]),id(pts[tri[i+(j+1)%3]])
            local edge=p<q and p..'/'..q or q..'/'..p
            edges[edge]=(edges[edge] or 0)+1
        end
    end
    for _,n in pairs(edges) do if n==1 then open=open+1 end end
    assert(#tri>0 and open==0,'unconnected edges: '..open)
    print(('surface: %d triangles, %.3f max drift, %d open edges'):format(#tri/3,delta,open))
end)
check('one density read per coordinate for a single scan',function()
    local distinct=0;for _ in pairs(unique) do distinct=distinct+1 end
    print('density: calls',queries,'coordinates',samples,'distinct',distinct,'light samples',#contacts)
    assert(samples==distinct,'duplicate density queries')
end)
check('unlit hemisphere stays clear',function()
    local b=world(210)
    local row={ore=obj({CurrentVoxelWorld=b,AsGood=true}),worldId=b:GetAddress()}
    function api:GetDominantVoxelColor(w,_,_,p,_,_,c,weight)
        c.OutIndex,c.R,c.G,c.B=0,0.15,0.5,0.3
        weight.OutAccumulatedValue=w:GlobalToLocalFloatBP(p).X>=2 and 1 or 0
    end
    for i=1,600 do if surface.step(light,row) then break end end
    assert(row.mesh and #row.mesh.points>0)
    for _,p in ipairs(row.mesh.points) do assert(p.X>=0,'paint reached the dark side') end
end)
check('purchased shell restores in a new world with no flashlight or density calls',function()
    local old,reads,lights=r.mesh,queries,#contacts
    local saved=surface.packCoat(r)
    assert(type(saved)=='string' and #saved>0)
    surface.remove(r)
    assert(old.destroyed and not r.mesh and not r.coat)
    local target=world(890)
    local placed={coat=surface.unpackCoat(light,saved)}
    surface.follow(placed,target)
    local new=placed.mesh
    assert(new and new~=old and #old.points==#new.points and #old.triangles==#new.triangles)
    for i,p in ipairs(old.points) do
        local q=new.points[i]
        assert(math.abs(p.X-q.X)+math.abs(p.Y-q.Y)+math.abs(p.Z-q.Z)<0.00001)
    end
    for i,n in ipairs(old.triangles) do assert(n==new.triangles[i]) end
    assert(queries==reads and #contacts==lights)
    print('stored shell bytes',#saved)
end)
check('separate color sections keep their own indices, size and local offset',function()
    local points={vec(-1,2,-3),vec(3,-1,0),vec(1,2,3)}
    local shell={size=2,offset=vec(-6,4,0),sections={
        [0]={color={R=1,G=0,B=0,A=0.64},points=points,triangles={0,1,2}},
        [35]={color={R=0,G=1,B=0,A=0.64},points=points,triangles={2,1,0}},
    }}
    local restored=surface.unpackCoat(light,surface.packCoat({coat=shell}))
    assert(restored.size==2 and restored.offset.X==-6 and restored.offset.Y==4)
    assert(#restored.sections==2)
    for _,g in ipairs(restored.sections) do
        assert(g.triangles[1]==2*g.color.G and g.triangles[3]==2*g.color.R)
        assert(math.abs(g.color.A-0.64)<0.00001 and g.points[1].Z==-3)
    end
end)
local function scanPalette(palette)
    local w=world(420)
    local row={key=42,ore=obj({CurrentVoxelWorld=w,AsGood=true}),worldId=w:GetAddress()}
    local calls,lookups,reads=0,0,0
    local keys,indices,rows={},{},{}
    for _,p in ipairs(palette) do
        if not indices[p] then
            local key='row_'..(#palette-#keys)
            indices[p]=#keys
            keys[#keys+1]=key
            if not p.missing then rows[key]={Color={R=p[1],G=p[2],B=p[3],A=1}} end
        end
    end
    local minerals=obj()
    function minerals:GetRowNames() return keys end
    function minerals:FindRow(key) reads=reads+1;return rows[key] end
    local batch=surface.prepare(StaticFindObject,minerals)
    function api:LinearColorToColorNameText(c,prefix)
        assert(prefix==true,'missing bUseBrightnessPrefix')
        lookups=lookups+1
        for _,p in ipairs(palette) do
            if p[1]==c.R and p[2]==c.G and p[3]==c.B and p[4]~=0 then return FText(p[5] or '') end
        end
        error('color did not come from a valid reading')
    end
    function api:GetDominantVoxelColor(_,_,tableAsset,_,_,index,c,weight)
        assert(tableAsset==minerals)
        local p=palette[calls%#palette+1];calls=calls+1
        if not p.noIndex then index.OutIndex=indices[p] end
        local tint=p.torch or p
        c.R,c.G,c.B=tint[1],tint[2],tint[3]
        weight.OutAccumulatedValue=p[4] or 1
    end
    for i=1,600 do if surface.step(batch,row) then break end end
    assert(not row.job and calls==54,'unexpected number of flashlight readings: '..calls)
    return row,lookups,reads
end
check('index zero uses the dark codex color, not the brightened flashlight RGB',function()
    local dark={0.0625,0,0,1,'深红色',torch={0.25,0,0}}
    local red={0.25,0,0,1,'红色',torch={0.5,0,0}}
    local row,n,reads=scanPalette({dark,dark,red})
    assert(row.colors and table.concat(row.colors,'、')=='深红色、红色','used torch tint instead of table color')
    assert(n==2 and reads==2,'expected one table read per hit index')
    local restored=surface.unpackCoat(light,surface.packCoat(row))
    local peaks={}
    for _,g in ipairs(restored.sections) do peaks[g.color.R]=true end
    assert(peaks[0.25] and peaks[0.5],'codex brightness replaced flashlight tints')
end)
check('missing index or row keeps the colored shell without guessing a name',function()
    local row,n,reads=scanPalette({{0,1,0,1,'绿色',missing=true},{0,0,1,1,'蓝色',noIndex=true}})
    assert(row.mesh and not row.colors and n==0 and reads==1,'missing entry produced a guessed label')
end)
check('same codex label merges across different samples before sorting by frequency',function()
    local red,scarlet,blue,yellow,dark={1,0,0,1,'红色'},{0.82,0.003,0.001,1,'红色'},{0,0,1,1,'蓝色'},{1,1,0,1,'黄色'},{0,0,0,0}
    local row,n=scanPalette({blue,red,scarlet,blue,red,yellow,dark,blue,scarlet,dark})
    assert(n==4,'expected one name lookup per valid mineral index, got '..n)
    assert(row.colors and table.concat(row.colors,'、')=='红色、蓝色、黄色','wrong color frequencies')
    surface.remove(row);assert(not row.colors and not row.coat)
end)
check('black is a valid color, but zero intensity never makes a label or a mesh',function()
    local blank,n=scanPalette({{0,0,0,0}})
    assert(not blank.colors and not blank.mesh and n==0)
    local black=scanPalette({{0,0,0,1,'黑色'}})
    assert(black.mesh and black.colors and table.concat(black.colors)=='黑色','valid black was dropped')
end)
check('verbatim codex prefixes stay distinct even in one mesh color group, with stable ties',function()
    local palette={{0.42,0.046,0.007,1,'深橙红色'},{0.48,0.082,0.012,1,'橙红色'},{0.81,0.47,1,1,'浅蓝紫色'}}
    local names=scanPalette(palette).colors
    assert(names and #names==#palette,'distinct codex labels collapsed')
    local all=table.concat(names,'、')
    for _,p in ipairs(palette) do assert(all:find(p[5],1,true)) end
    assert(all==table.concat(scanPalette(palette).colors,'、'),'unstable ties')
end)
check('empty codex response never falls back to invented names',function()
    local row=scanPalette({{1,0,0,1,''}})
    assert(row.mesh and not row.colors)
end)
check('bright and HDR tints roll off without changing hue, raw colors or saved surfaces',function()
    for _,pk in ipairs({0.16,1,7}) do
        local row=scanPalette({{pk,pk/2,pk/4,1,'橙色'}})
        local c=row.mesh.tint
        if pk==0.16 then assert(c.R==pk) else assert(c.R>0.35 and c.R<0.6,'bright surface: '..c.R) end
        assert(c.R==2*c.G and c.R==4*c.B and c.A==0.64)
        local saved=surface.unpackCoat(light,surface.packCoat(row))
        assert(math.abs(saved.sections[1].color.R-pk)<1e-6,'changed raw sample')
        local target={coat=saved};surface.follow(target,world(500))
        assert(math.abs(target.mesh.tint.R-c.R)<1e-6,'restored surface has different brightness')
    end
end)
check('no flashlight weight or missing codex text cannot leak a label from another ore',function()
    local row,n=scanPalette({{1,0,0,1,''},{0,1,0,0,'绿色'},{0.1735,0,1,1,'蓝紫色'}})
    assert(row.mesh and n==2 and #row.colors==1 and row.colors[1]=='蓝紫色')
    local names=row.colors
    panel.updateOreTags(ctx,player,{row})
    local label=tags[#tags];local lines=getLines(label)
    assert(#lines==1 and lines[1]=='照色:蓝紫色')
    local blank=scanPalette({{0,0,1,1,''}})
    panel.updateOreTags(ctx,player,{blank})
    assert(label.removed and not blank.colors and row.colors==names)
end)
check('floating color list stays short, details keep all names and width without idle rewrites',function()
    local names={'红色','蓝色','黄色','紫色','灰色','绿色','青色','白色'}
    local box=widget('details');box.width=180
    r.colors=names;draw()
    local w=tags[#tags];local lines=getLines(w)
    assert(#lines==4 and lines[4]=='照色:红色、蓝色…','missing short color list')
    assert(panel.updateCardReadout(ctx,player,box,r,names))
    local rows=box.children[1].children[1].children
    assert(rows[4].TextBlock.text=='照色：'..table.concat(names,'、'))
    assert(box:GetDesiredSize().X==180 and rows[4].TextBlock.wrap,'color card expanded or clipped')
    local writes=textWrites
    for i=1,10 do draw();panel.updateCardReadout(ctx,player,box,r,names) end
    assert(textWrites==writes and tags[#tags]==w)
    r.colors=nil;draw();assert(#getLines(w)==3)
end)
assert(failures==0,failures..' display failures')
