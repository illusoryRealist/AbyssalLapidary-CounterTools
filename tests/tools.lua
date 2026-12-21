package.path='./Mods/CounterTools/Scripts/?.lua;'..package.path
local Tools=require('tools')
local function obj(t)
    t=t or {}
    function t:GetAddress() return tostring(self) end
    function t:IsValid() return not self.dead end
    return t
end
local ctx,station,api,inventory=obj(),obj(),obj(),obj()
local classes={}
local names={relic='Tool_Compass',corruption='Tool_CorruptionDetector',activation='Tool_ActivationDetector',light='Tool_MiniTorch'}
local items={}
for key,name in pairs(names) do
    local dir=key=='activation' and '/Game/AGCMC/OreAndGem/Workbench/Tool/ActivationDetector/' or '/Game/AGCMC/CharacterAndItem/ItemSystem/Items/Tool/'
    items[key]=obj({name=key})
    classes[dir..name..'.'..name]=items[key]
end
local subClass,toolClass=obj(),obj()
classes['/Game/AGCMC/CharacterAndItem/BP_CharacterSubsystem.BP_CharacterSubsystem_C']=subClass
classes['/Script/Engine.Default__SubsystemBlueprintLibrary']=api
classes['/Game/AGCMC/OreAndGem/Workbench/Tool/BP_Tool.BP_Tool_C']=toolClass
classes['/Script/Engine.Default__GameplayStatics']=api
function StaticFindObject(path) return assert(classes[path],path) end
local counts,actors,scans={},{},0
function api:GetGameInstanceSubsystem(context,cls)
    assert((context==ctx or context==station) and cls==subClass)
    return inventory
end
function inventory:GetNumOfItem(item,out)
    assert(item==items[item.name]);out.Num=counts[item.name] or 0
end
function api:GetAllActorsOfClass(context,cls,out)
    assert((context==ctx or context==station) and cls==toolClass)
    scans=scans+1
    for i,actor in ipairs(actors) do out[i]={get=function() return actor end} end
end
local function actor(key,options)
    local o=obj(options)
    o['Item Data']={Data_17_B034672D4F65A1A6CEF7DFB95097F2B0=items[key]}
    return o
end
local function check(name,test)
    counts,actors,scans={},{},0
    local ok,msg=pcall(test);print(ok and 'PASS' or 'FAIL',name,msg or '');assert(ok,msg)
end
check('all four inventory entries work without any scene enumeration',function()
    counts={relic=1,corruption=1,activation=2,light=1}
    local owned=Tools.owned(station,ctx)
    assert(owned.relic and owned.activation and owned.corruption and owned.light and scans==0)
end)
check('inventory, equipped and placed upgraded tools are merged in one pass',function()
    counts={activation=1}
    actors={actor('light',{Holding=true}),actor('relic',{UpgradeLevel=2}),actor('relic')}
    local owned=Tools.owned(station,ctx)
    assert(owned.light and owned.relic and owned.activation and not owned.corruption and scans==1)
end)
check('display previews, phantom and invalid tools do not unlock detectors',function()
    actors={actor('light',{IsPhantom=true}),actor('activation',{IsCameraState=true}),actor('relic',{dead=true}),actor('other')}
    local owned=Tools.owned(station,ctx)
    assert(not owned.light and not owned.activation and not owned.relic and not owned.corruption)
end)
check('switching save or returning the item uses the current list, not cached access',function()
    counts={corruption=1};assert(Tools.owned(station,ctx).corruption)
    counts={};actors={actor('corruption')};assert(Tools.owned(station,ctx).corruption)
    actors={};assert(not Tools.owned(station,ctx).corruption)
    inventory.dead=true;actors={actor('light')};assert(not Tools.owned(station,ctx).light)
    inventory.dead=false
end)
