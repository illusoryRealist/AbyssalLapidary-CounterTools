local M = {}
local CHARACTER = '/Game/AGCMC/CharacterAndItem/BP_CharacterSubsystem.BP_CharacterSubsystem_C'
local TOOL = '/Game/AGCMC/OreAndGem/Workbench/Tool/BP_Tool.BP_Tool_C'
local DATA = 'Data_17_B034672D4F65A1A6CEF7DFB95097F2B0'
local ITEMS = {
    relic = '/Game/AGCMC/CharacterAndItem/ItemSystem/Items/Tool/Tool_Compass.Tool_Compass',
    corruption = '/Game/AGCMC/CharacterAndItem/ItemSystem/Items/Tool/Tool_CorruptionDetector.Tool_CorruptionDetector',
    activation = '/Game/AGCMC/OreAndGem/Workbench/Tool/ActivationDetector/Tool_ActivationDetector.Tool_ActivationDetector',
    light = '/Game/AGCMC/CharacterAndItem/ItemSystem/Items/Tool/Tool_MiniTorch.Tool_MiniTorch',
}

local assets = {}
local function valid(o) return o and o:IsValid() end
local function asset(path)
    if not valid(assets[path]) then assets[path] = StaticFindObject(path) end
    return assets[path]
end

function M.owned(station,player,sceneCache)
    local owned, missing = {}, {}
    local ctx = valid(player) and player or station
    local cls = asset(CHARACTER)
    if not valid(ctx) or not valid(cls) then return owned, nil end
    local lib = asset('/Script/Engine.Default__SubsystemBlueprintLibrary')
    local inventory = lib:GetGameInstanceSubsystem(ctx,cls)
    if not valid(inventory) then return owned, nil end
    for key,path in pairs(ITEMS) do
        local item = asset(path)
        if valid(item) then
            local out = {}
            inventory:GetNumOfItem(item,out)
            if out.Num and out.Num > 0 then
                owned[key] = true
            else
                missing[item:GetAddress()] = key
            end
        end
    end
    -- 工具取出后从库存移到场景。手持也算，预览模型和摆放虚影不算。
    if not next(missing) then return owned, {} end
    if type(sceneCache) == 'table' then
        for _, key in pairs(missing) do
            if sceneCache[key] then owned[key] = true end
        end
        return owned, sceneCache
    end
    local sceneFound = {}
    local toolClass = asset(TOOL)
    if not valid(toolClass) then return owned, sceneFound end
    local actors = {}
    asset('/Script/Engine.Default__GameplayStatics'):GetAllActorsOfClass(ctx,toolClass,actors)
    for i=1,#actors do
        local tool = actors[i]:get()
        if valid(tool) and not tool.IsCameraState and not tool.IsPhantom then
            local item = tool['Item Data'][DATA]
            local key = valid(item) and missing[item:GetAddress()]
            if key then
                owned[key] = true
                sceneFound[key] = true
            end
        end
    end
    return owned, sceneFound
end

return M
