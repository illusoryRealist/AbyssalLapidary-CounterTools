local Surface = require('surface')
local Loupe = require('loupe')
local Polish = require('polish')
local Precision = require('precision')
local Saw = require('saw')
local Panel = require('panel')
local Tools = require('tools')
local Shop = require('shop')
local Outfit = require('outfit')

local GROUPS = 'VoxelWorldCtlsArrays_5_F4450F434BEB65E40D1D679EDEBA44FA'
local ORES = 'VoxelWorldCtls_3_F4450F434BEB65E40D1D679EDEBA44FA'
local MERCHANT = 'IntEnt_2_50CE0CF044FE40080E9BF0A223CAB5F6'
local TABLE = '/Game/AGCMC/OreAndGem/DT_MineralMaterial.DT_MineralMaterial'

local session = nil
local showCounterTags = true
local showBenchTags = true
local autoInspectCounter, autoInspectBench = false, false
local benchSettingsOpen = false
local counterCoatVisible, benchCoatVisible = true, true
local precisionEnabled, precisionChainEnabled, drillEnabled = true, false, false
local counterPosition, benchPosition, shopPosition
local shopActive = false
local lastBenchCount, benchBusyUntil = nil, 0
local autoCounterWho, autoCounterKeys = nil, {}
local hydratedCounterWho = nil
local autoBenchKey = nil
local savedDetections, savedDetectionSeq = {}, 0
local MAX_SAVED_DETECTIONS = 2000
local refreshUI
local tempStatus, tempStatusUntil = nil, 0
local activeMode = nil
local activeStation = nil
local activePlayer = nil
local wantInspect = false
local wantToggleLight = false
local wantBenchInspect = false
local wantBenchLight = false
local wantSawAction = nil
local benchDetectStatus, benchDetectUntil = nil, 0
local benchLightStatus, benchLightUntil = nil, 0
local benchNextTags = nil
local outfitNames = {}
local outfitPageOpen, nextPresetRead = false, 0

local function log(msg) print('[CounterTools] ' .. tostring(msg) .. '\n') end
local function valid(o) return o and o:IsValid() end
local function id(o) return valid(o) and o:GetAddress() or nil end
local function guarded(fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok then log(err) end
end

local cachedGS, cachedKSL
local function getGS()
    if not valid(cachedGS) then cachedGS = StaticFindObject('/Script/Engine.Default__GameplayStatics') end
    return cachedGS
end

-- 使用引擎原生 LoadAsset_Blocking 加载资源，绝不调用 UE4SS LoadAsset（UE 5.7 中会导致游戏卡死）
local function asset(path)
    local a = StaticFindObject(path)
    if valid(a) then return a end
    if not valid(cachedKSL) then cachedKSL = StaticFindObject('/Script/Engine.Default__KismetSystemLibrary') end
    local ksl = cachedKSL
    if valid(ksl) and ksl.MakeSoftObjectPath and ksl.Conv_SoftObjPathToSoftObjRef and ksl.LoadAsset_Blocking then
        local ok, loaded = pcall(function()
            local sop = ksl:MakeSoftObjectPath(path)
            local ref = ksl:Conv_SoftObjPathToSoftObjRef(sop)
            return ksl:LoadAsset_Blocking(ref)
        end)
        if ok and valid(loaded) then return loaded end
    end
    assert(valid(a), '无法加载 ' .. path)
    return a
end

-- 持久化读取/保存设置（柜台与工作台悬浮文字显隐独立保存）
local function settingsPath()
    if type(debug) ~= 'table' or type(debug.getinfo) ~= 'function' then return nil end
    local src = debug.getinfo(1, 'S').source
    if type(src) ~= 'string' or src:sub(1, 1) ~= '@' then return nil end
    local dir = src:sub(2):match('^(.*)[/\\][^/\\]+$')
    if not dir then return nil end
    return dir .. '/settings.lua'
end

local function detectionsPath()
    local p = settingsPath()
    if not p then return nil end
    return (p:gsub('settings%.lua$', 'detections.dat'))
end

local function oreGuid(ore)
    if not valid(ore) then return nil end
    local ok, key = pcall(function()
        local g = ore.Guid
        if not g then return nil end
        local a, b, c, d = g.A, g.B, g.C, g.D
        if type(a) ~= 'number' or type(b) ~= 'number' or type(c) ~= 'number' or type(d) ~= 'number' then
            return nil
        end
        if a == 0 and b == 0 and c == 0 and d == 0 then return nil end
        return ('%08X%08X%08X%08X'):format(a & 0xFFFFFFFF, b & 0xFFFFFFFF, c & 0xFFFFFFFF, d & 0xFFFFFFFF)
    end)
    return ok and key or nil
end

local function quoteStr(s)
    return "'" .. tostring(s):gsub('\\', '\\\\'):gsub("'", "\\'"):gsub('\n', '\\n'):gsub('\r', '\\r') .. "'"
end

local function serializeVal(v)
    local tv = type(v)
    if tv == 'boolean' then return v and 'true' or 'false' end
    if tv == 'number' then
        if v ~= v or v == math.huge or v == -math.huge then return 'nil' end
        return tostring(v)
    end
    if tv == 'string' then return quoteStr(v) end
    return 'nil'
end

local function loadDetections()
    savedDetections, savedDetectionSeq = {}, 0
    pcall(function()
        local p = detectionsPath()
        if not p or type(loadfile) ~= 'function' then return end
        local chunk = loadfile(p)
        if not chunk then return end
        local data = chunk()
        if type(data) ~= 'table' then return end
        local maxSeq = 0
        for guid, entry in pairs(data) do
            if type(guid) == 'string' and #guid == 32 and type(entry) == 'table' and type(entry.result) == 'string' then
                local seq = type(entry.seq) == 'number' and entry.seq or 0
                if seq > maxSeq then maxSeq = seq end
                savedDetections[guid] = entry
            end
        end
        savedDetectionSeq = maxSeq
    end)
end

local function saveDetections()
    local ok, err = pcall(function()
        local p = detectionsPath()
        if not p or type(io) ~= 'table' or type(io.open) ~= 'function' then return end
        local list = {}
        for guid, entry in pairs(savedDetections) do
            list[#list + 1] = {guid = guid, seq = type(entry.seq) == 'number' and entry.seq or 0, entry = entry}
        end
        if #list > MAX_SAVED_DETECTIONS then
            table.sort(list, function(a, b) return a.seq > b.seq end)
            for i = MAX_SAVED_DETECTIONS + 1, #list do
                savedDetections[list[i].guid] = nil
                list[i] = nil
            end
        end
        local lines = {'return {'}
        for _, item in ipairs(list) do
            local e = item.entry
            local fields = {
                'result=' .. quoteStr(e.result),
                'seq=' .. tostring(item.seq),
            }
            if e.relic ~= nil then fields[#fields + 1] = 'relic=' .. serializeVal(e.relic) end
            if e.corruption ~= nil then fields[#fields + 1] = 'corruption=' .. serializeVal(e.corruption) end
            if e.activation ~= nil then fields[#fields + 1] = 'activation=' .. serializeVal(e.activation) end
            if type(e.activationRatio) == 'number' then
                fields[#fields + 1] = 'activationRatio=' .. ('%.6f'):format(e.activationRatio)
            end
            if type(e.detectCount) == 'number' then
                fields[#fields + 1] = 'detectCount=' .. tostring(e.detectCount)
            end
            if e.stale == true then fields[#fields + 1] = 'stale=true' end
            if type(e.colors) == 'table' and #e.colors > 0 then
                local cs = {}
                for i = 1, #e.colors do cs[i] = quoteStr(e.colors[i]) end
                fields[#fields + 1] = 'colors={' .. table.concat(cs, ',') .. '}'
            end
            lines[#lines + 1] = ('[%s]={%s},'):format(quoteStr(item.guid), table.concat(fields, ','))
        end
        lines[#lines + 1] = '}\n'
        local f = assert(io.open(p, 'w'))
        f:write(table.concat(lines, '\n'))
        f:close()
    end)
    if not ok then log('原石检测记录保存失败：' .. tostring(err)) end
end

local function applySavedDetection(r, entry)
    if not r or not entry then return end
    r.result = entry.result
    r.relic = entry.relic
    r.corruption = entry.corruption
    r.activation = entry.activation
    r.activationRatio = entry.activationRatio
    r.detectCount = entry.detectCount
    r.stale = entry.stale == true
    if not r.colors and type(entry.colors) == 'table' and #entry.colors > 0 then
        local copy = {}
        for i = 1, #entry.colors do copy[i] = entry.colors[i] end
        r.colors = copy
    end
end

local function sameDetectionEntry(a, b)
    if not a or not b then return false end
    if a.result ~= b.result or a.relic ~= b.relic or a.corruption ~= b.corruption
        or a.activation ~= b.activation or a.activationRatio ~= b.activationRatio
        or a.detectCount ~= b.detectCount or (a.stale == true) ~= (b.stale == true) then
        return false
    end
    local ca, cb = a.colors, b.colors
    local na, nb = type(ca) == 'table' and #ca or 0, type(cb) == 'table' and #cb or 0
    if na ~= nb then return false end
    for i = 1, na do
        if ca[i] ~= cb[i] then return false end
    end
    return true
end

local function recordDetection(ore, r, deferSave)
    if not r or not r.result then return false end
    local guid = oreGuid(ore)
    if not guid then return false end
    local colorsCopy
    if type(r.colors) == 'table' and #r.colors > 0 then
        colorsCopy = {}
        for i = 1, #r.colors do colorsCopy[i] = r.colors[i] end
    end
    local entry = {
        result = r.result,
        relic = r.relic,
        corruption = r.corruption,
        activation = r.activation,
        activationRatio = r.activationRatio,
        detectCount = r.detectCount,
        stale = r.stale == true,
        colors = colorsCopy,
    }
    if sameDetectionEntry(savedDetections[guid], entry) then return false end
    savedDetectionSeq = savedDetectionSeq + 1
    entry.seq = savedDetectionSeq
    savedDetections[guid] = entry
    if not deferSave then saveDetections() end
    return true
end

local function loadSettings()
    pcall(function()
        local p = settingsPath()
        if not p or type(loadfile) ~= 'function' then return end
        local chunk = loadfile(p)
        if not chunk then return end
        local cfg = chunk()
        if type(cfg) == 'table' then
            Shop.load(cfg)
            Outfit.load(cfg)
            local legacy = cfg.showTags
            if legacy == nil then legacy = cfg.pinInfo end
            if cfg.showCounterTags ~= nil then
                showCounterTags = cfg.showCounterTags and true or false
            elseif legacy ~= nil then
                showCounterTags = legacy and true or false
            end
            if cfg.showBenchTags ~= nil then
                showBenchTags = cfg.showBenchTags and true or false
            elseif legacy ~= nil then
                showBenchTags = legacy and true or false
            end
            if cfg.counterCoatVisible ~= nil then counterCoatVisible = cfg.counterCoatVisible end
            if cfg.benchCoatVisible ~= nil then benchCoatVisible = cfg.benchCoatVisible end
            autoInspectCounter = cfg.autoInspectCounter == true
            autoInspectBench = cfg.autoInspectBench == true
            benchSettingsOpen = cfg.benchSettingsOpen == true
            drillEnabled = cfg.drillEnabled == true
            precisionChainEnabled = cfg.precisionChainEnabled == true
            if cfg.precisionEnabled ~= nil then precisionEnabled = cfg.precisionEnabled end
            counterPosition, benchPosition, shopPosition = cfg.counterPosition, cfg.benchPosition, cfg.shopPosition
        end
    end)
end

local function positionText(pos)
    if not pos then return 'nil' end
    return ('{ x = %.8f, y = %.8f }'):format(pos.x, pos.y)
end

local function saveSettings()
    local ok, err = pcall(function()
        local p = settingsPath()
        if not p or type(io) ~= 'table' or type(io.open) ~= 'function' then return end
        local text = ('return { showCounterTags = %s, showBenchTags = %s, autoInspectCounter = %s, autoInspectBench = %s, benchSettingsOpen = %s, counterCoatVisible = %s, benchCoatVisible = %s, polishEnabled = %s, precisionEnabled = %s, precisionChainEnabled = %s, drillEnabled = %s, counterPosition = %s, benchPosition = %s, shopPosition = %s, %s, %s }\n'):format(
            tostring(showCounterTags), tostring(showBenchTags), tostring(autoInspectCounter), tostring(autoInspectBench),
            tostring(benchSettingsOpen), tostring(counterCoatVisible), tostring(benchCoatVisible),
            tostring(Polish.isEnabled()), tostring(precisionEnabled), tostring(precisionChainEnabled), tostring(drillEnabled), positionText(counterPosition), positionText(benchPosition), positionText(shopPosition), Shop.settings(), Outfit.settings())
        local f = assert(io.open(p, 'w'))
        f:write(text)
        f:close()
    end)
    if not ok then log('工具栏设置保存失败：' .. tostring(err)) end
end

local function merchant(desk)
    return desk.CurrentGuest[MERCHANT]
end

-- 上柜使用商人队列的第 0 组。UE4SS 的 TArray 下标从 1 开始。
local function readCounter(desk, who)
    local found = desk.VoxelWorldCtlsArrayss:Find(who)
    if not found then return {}, {} end
    local groups = found:get()[GROUPS]
    local list, slots = {}, {}
    if not groups or #groups == 0 then return list, slots end
    local ores = groups[1][ORES]
    -- 柜台检视也会把这块在售矿石标为工作台目标。
    local inspected = id(desk.InspectedOre)
    for i = 1, #ores do
        local o = ores[i]
        if valid(o) and o.AsGood and not o.InStorage and valid(o.CurrentVoxelWorld)
            and (not o.AsWorkbenchTarget or id(o) == inspected) then
            list[id(o)] = o
            slots[id(o)] = i
        end
    end
    return list, slots
end

-- 仅判断柜台当前是否有在售矿石，不分配临时表。
local function hasCounterOres(desk)
    if session and session.desk == desk and next(session.rows) then return true end
    local ok, found = pcall(function()
        if not desk.CurrentGuest or not desk.VoxelWorldCtlsArrayss then return false end
        local who = merchant(desk)
        if not valid(who) then return false end
        local entry = desk.VoxelWorldCtlsArrayss:Find(who)
        if not entry then return false end
        local groups = entry:get()[GROUPS]
        if not groups or #groups == 0 then return false end
        local ores = groups[1][ORES]
        if not ores then return false end
        local inspected = id(desk.InspectedOre)
        for i = 1, #ores do
            local o = ores[i]
            if valid(o) and o.AsGood and not o.InStorage and valid(o.CurrentVoxelWorld)
                and (not o.AsWorkbenchTarget or id(o) == inspected) then
                return true
            end
        end
        return false
    end)
    return ok and found == true
end

local function getPlayer(ctx)
    local gs = getGS()
    if not valid(gs) or not valid(ctx) then return nil end
    local ok, p = pcall(function() return gs:GetPlayerController(ctx, 0) end)
    if ok and valid(p) then return p end
    return nil
end

local cachedPC, nextPcFind = nil, 0
local function getCurrentPlayer(now)
    now = now or os.clock()
    if not valid(cachedPC) and now >= nextPcFind then
        cachedPC = FindFirstOf('BP_GCMCPlayerController_C')
        if not valid(cachedPC) then nextPcFind = now + 1.0 end
    end
    return valid(cachedPC) and cachedPC or nil
end

local lastPawnId, lastPawnKind = nil, nil
local function classifyPawn(pawn)
    if not valid(pawn) then return nil end
    local pid = id(pawn)
    if pid == lastPawnId then return lastPawnKind end
    local kind = 'other'
    local ok, name = pcall(function()
        if pawn.GetClass then
            local cls = pawn:GetClass()
            if valid(cls) and cls.GetFullName then return cls:GetFullName() end
        end
        if pawn.GetFullName then return pawn:GetFullName() end
    end)
    if ok and type(name) == 'string' then
        if name:find('BP_Workbench', 1, true) then kind = 'workbench'
        elseif name:find('BP_ReceptionTable', 1, true) then kind = 'counter'
        elseif name:find('BP_FacetingTable', 1, true) then kind = 'facet'
        elseif name:find('BP_OreStorage', 1, true) then kind = 'storage'
        end
    end
    lastPawnId, lastPawnKind = pid, kind
    return kind
end

local function pawnMatches(pawn, keyword)
    local kind = classifyPawn(pawn)
    if not kind then return false end
    if keyword == 'BP_Workbench' then return kind == 'workbench' end
    if keyword == 'BP_ReceptionTable' then return kind == 'counter' end
    if keyword == 'BP_FacetingTable' then return kind == 'facet' end
    if keyword == 'BP_OreStorage' then return kind == 'storage' end
    return false
end

local function isControlled(actor)
    if not valid(actor) then return false end
    local ok, res = pcall(function() return actor:IsPlayerControlled() end)
    return ok and res == true
end

local desk, wb
local nextDeskFind, nextWbFind = 0, 0
local function detectStation()
    local now = os.clock()
    if not valid(desk) and now >= nextDeskFind then
        desk = FindFirstOf('BP_ReceptionTable_C')
        if not valid(desk) then nextDeskFind = now + 1.0 end
    end
    if not valid(wb) and now >= nextWbFind then
        wb = FindFirstOf('BP_Workbench_C')
        if not valid(wb) then nextWbFind = now + 1.0 end
    end
    local ctx = valid(desk) and desk or (valid(wb) and wb or nil)
    if not ctx then return nil, nil, nil end

    local player = getPlayer(ctx)
    if not valid(player) then return nil, nil, nil end

    local gs = getGS()
    local pawn = nil
    pcall(function()
        if player.K2_GetPawn then pawn = player:K2_GetPawn() end
    end)
    if not valid(pawn) and valid(gs) then
        pcall(function() pawn = gs:GetPlayerPawn(ctx, 0) end)
    end

    if valid(pawn) then
        local pid = id(pawn)
        if valid(wb) and pid == id(wb) then return 'workbench', wb, player, pawn end
        if valid(desk) and pid == id(desk) then return 'counter', desk, player, pawn end
        if pawnMatches(pawn, 'BP_Workbench') then
            return 'workbench', valid(wb) and wb or pawn, player, pawn
        end
        if pawnMatches(pawn, 'BP_ReceptionTable') then
            return 'counter', valid(desk) and desk or pawn, player, pawn
        end
    end

    if isControlled(desk) then return 'counter', desk, player, pawn end
    if isControlled(wb) then return 'workbench', wb, player, pawn end
    return nil, nil, player, pawn
end

local function setBanner(s, text, seconds, channel)
    log(text)
    local untilT = seconds and (os.clock() + seconds) or nil
    if s then
        if channel == 'light' then
            s.lightStatus = text
            s.lightUntil = untilT
        else
            s.detectStatus = text
            s.detectUntil = untilT
        end
    else
        tempStatus = text
        tempStatusUntil = untilT or (os.clock() + 3)
    end
end

local function voxelCount(ore)
    local data = ore['Output Data']
    if valid(data) and not ore.Calculating then
        local n = data.TotalVoxelNum
        if n and n > 0 then return n end
    end
end

local function refreshStale(r)
    if not r or not r.detectCount then return false end
    local ore = r.ore
    if valid(ore) and not ore.Calculating then
        local count = voxelCount(ore)
        if count and count ~= r.detectCount then r.stale = true end
    end
    return r.stale == true
end

local benchRow, displayApi, benchJob, benchLightApi, lastBenchOre
local function cancelBenchJob()
    if not benchJob then return end
    local old = benchJob
    benchJob = nil
    guarded(Surface.remove, old)
end

local function leaveBench()
    cancelBenchJob()
    if not benchRow then return end
    local old = benchRow
    benchRow = nil
    Surface.remove(old)
end

local function setBenchBanner(text, seconds, channel)
    log(text)
    local untilT = seconds and (os.clock() + seconds) or nil
    if channel == 'light' then
        benchLightStatus = text
        benchLightUntil = untilT
    else
        benchDetectStatus = text
        benchDetectUntil = untilT
    end
end

local function showBenchCoat(record, ore, world)
    if not record or not record.surface or not valid(world) then
        if benchRow then
            local old = benchRow
            benchRow = nil
            Surface.remove(old)
        end
        return
    end
    -- 游戏重算矿石期间总量可能暂不可用。确实切掉体素后，旧外壳不再贴合。
    local count = voxelCount(ore)
    if record.count and count and record.count ~= count then
        record.surface, record.colors = nil, nil
        if benchRow then
            local old = benchRow
            benchRow = nil
            Surface.remove(old)
        end
        return
    end
    if benchRow and benchRow.record ~= record then
        local old = benchRow
        benchRow = nil
        Surface.remove(old)
    end
    if not benchRow then benchRow = {record=record} end
    if not benchCoatVisible then
        if benchRow.coat then Surface.remove(benchRow) end
        return false
    end
    if not benchRow.coat then
        if not displayApi or not valid(displayApi.material) then displayApi = Surface.prepareDisplay(asset) end
        benchRow.coat = Surface.unpackCoat(displayApi,record.surface)
    end
    Surface.follow(benchRow,world)
    return true
end

local purchases = {}
local cachedCard, nextSearch, selected = nil, 0, nil
local deskHasCardProp = false
local nextPrune = 0

local function ownedRecord(ore)
    if not valid(ore) then return end
    local k = id(ore)
    local r = purchases[k]
    if r and valid(r.ore) and r.name == ore:GetFullName() then return r end
    local guid = oreGuid(ore)
    local entry = guid and savedDetections[guid]
    if entry then
        local record = {key = k, ore = ore, name = ore:GetFullName()}
        applySavedDetection(record, entry)
        purchases[k] = record
        return record
    end
end

local function ensureOwnedRecord(ore)
    if not valid(ore) then return end
    local existing = ownedRecord(ore)
    if existing then return existing end
    local k = id(ore)
    local record = {key = k, ore = ore, name = ore:GetFullName()}
    purchases[k] = record
    return record
end

local function prunePurchases(now)
    if now < nextPrune or not next(purchases) then return end
    nextPrune = now + 10
    for k,r in pairs(purchases) do
        if not valid(r.ore) or r.ore:GetFullName() ~= r.name then purchases[k] = nil end
    end
end

local function retire(r)
    local o = r.ore
    if valid(o) and (o.InStorage or not o.AsGood) and (r.result or r.coat) then
        local record = {key=r.key, ore=o, name=o:GetFullName(), result=r.result, relic=r.relic, corruption=r.corruption,
            activation=r.activation, activationRatio=r.activationRatio, count=r.count, colors=r.colors,
            detectCount=r.detectCount, stale=r.stale}
        purchases[r.key] = record
        if r.coat then guarded(function() record.surface = Surface.packCoat(r) end) end
        nextSearch = 0
    end
    Surface.remove(r)
end

local function isOpenCard(card)
    return valid(card) and not card.InDestroy and card:IsVisible() and valid(card['Voxel World Ctl'])
end

local function currentCard()
    -- 仓库覆在工作台上时，两张卡片可能同时存在。
    local storage = valid(wb) and wb.OreStorage
    if not valid(storage) and valid(desk) then storage = desk.BP_OreStorage end
    local stored = valid(storage) and storage['WBP Storage Click Ore']
    if isOpenCard(stored) then return stored end
    local card
    if activeMode == 'counter' then
        card = activeStation.WBP_InfoClickOre
        if valid(card) then deskHasCardProp = true end
    end
    if activeMode == 'workbench' then card = activeStation['WBP Info Click Ore'] end
    if isOpenCard(card) then return card end
    if isOpenCard(cachedCard) then return cachedCard end
    -- 工作台的信息卡由 WBP Info Click Ore 与 OreStorage 显式持有；柜台一旦观测到原生 WBP_InfoClickOre 属性同样跳过全量扫描
    if activeMode == 'workbench' then return end
    if activeMode == 'counter' and deskHasCardProp then return end
    if valid(card) or valid(stored) then return end
    if valid(storage) and not activeMode then return end
    if os.clock() >= nextSearch then
        nextSearch = os.clock() + 10.0
        for _,candidate in ipairs(FindAllOf('WBP_InfoClickOre_C') or {}) do
            if isOpenCard(candidate) then return candidate end
        end
    end
end

local function isStorageGem(ore)
    if not valid(ore) then return false end
    local okFacet, canFacet = pcall(function()
        if ore.IsValidFacetTarget then return ore:IsValidFacetTarget() == true end
        return ore.FacetTarget_Valid == true
    end)
    if okFacet and canFacet then return true end
    local okPure, isPureGem = pcall(function()
        if ore.IsValidFacetTarget_MaterialType and ore.GetPurity then
            if ore:IsValidFacetTarget_MaterialType() == true then
                local purity = tonumber(ore:GetPurity())
                return purity ~= nil and purity >= 0.9
            end
        end
        return false
    end)
    return okPure and isPureGem == true
end

local function cardRow(card)
    if not card then return end
    local ore = card['Voxel World Ctl']
    if not valid(ore) then return end
    if ore.InStorage then
        if isStorageGem(ore) then return nil end
        return ownedRecord(ore)
    end
    local current = session and session.rows[id(ore)]
    if current then return current end
    if activeMode == 'workbench' and id(activeStation.CurrentVoxelWorldCtl) == id(ore) then
        return ownedRecord(ore)
    end
end

local function updateCard()
    if not valid(activePlayer) or not ((session and (session.scanned or session.lit)) or next(purchases) or next(savedDetections)) then
        if selected then Panel.clearCardReadout(); selected = nil end
        return
    end
    local card = currentCard()
    cachedCard = card
    local r = cardRow(card)
    if r then refreshStale(r) end
    local colors = r and valid(r.ore) and not r.ore.InStorage and r.colors or nil
    local box = r and (r.result or colors) and card.VerticalBox_Details
    if not valid(box) then
        if selected then Panel.clearCardReadout(); selected = nil end
        return
    end
    Panel.updateCardReadout(card, activePlayer, box, r, colors)
    if selected ~= r then
        selected = r
        local label = r.result or ('照色：' .. table.concat(colors,'、'))
        log((r.slot and ('信息卡 #%02d'):format(r.slot) or '已购矿石信息卡') .. ' · ' .. label)
    end
end

local function clear()
    local s = session
    session = nil
    if not s then return end
    for _, r in pairs(s.rows) do guarded(function() retire(r) end) end
    Panel.clearOreTags()
end

-- 只关联已经在柜台名单里的检视对象，不能按悬停的信息卡猜测对象。
local function inspectionWorld(desk, rows)
    local inspected = desk.InspectedOre
    local row = rows[id(inspected)]
    if not row then return end
    local world = row.ore.CurrentVoxelWorld
    if desk.GetToolTargetOreWorld and desk.GetToolTargetOre and id(desk:GetToolTargetOre()) == row.key then
        local view = desk:GetToolTargetOreWorld()
        if valid(view) and view.LocalToGlobal then world = view end
    end
    return row, world
end

local function sync()
    local s = session
    if not s then return end
    local desk = s.desk
    if not valid(desk) or not desk.GuestOnTable or desk.ShowingOres or desk.InShowingGuest or id(merchant(desk)) ~= s.who then
        clear()
        return
    end
    local current = readCounter(desk, merchant(desk))
    local inspecting, view = inspectionWorld(desk,s.rows)
    if inspecting ~= s.inspecting then
        s.inspecting = inspecting
        if inspecting then
            log(('检视 #%02d · %s'):format(inspecting.slot,
                id(view) == inspecting.worldId and '原矿石' or '检视对象'))
        end
    end
    if inspecting and valid(inspecting.ore) and inspecting.ore.AsGood and not inspecting.ore.InStorage then
        current[inspecting.key] = inspecting.ore
    end
    for k, r in pairs(s.rows) do
        local o = current[k]
        if not o then
            if r.waiting and s.light then s.total = s.total - 1 end
            s.rows[k], s.nextTags = nil, nil
            retire(r)
        else
            local world = o.CurrentVoxelWorld
            if id(world) ~= r.worldId then
                r.worldId, r.job = id(world), nil
                log(('矿石 #%02d · 显示世界切换'):format(r.slot))
            end
            r.view = r == inspecting and view or nil
            if r.coat then guarded(Surface.follow,r,r.view or world,s.hidden) end
        end
    end
    if not next(s.rows) then clear() end
end

local function counter()
    sync()
    if not valid(desk) then desk = FindFirstOf('BP_ReceptionTable_C') end
    if not valid(desk) or not desk.GuestOnTable or desk.ShowingOres or desk.InShowingGuest then
        setBanner(session, '请等商人摆好矿石再操作', 3)
        return nil
    end
    local who = merchant(desk)
    if not valid(who) then return nil end
    local current, slots = readCounter(desk, who)
    if not next(current) then
        setBanner(session, '没有找到柜台在售矿石', 3)
        return nil
    end
    if not session then
        session = {desk = desk, who = id(who), rows = {}, lit = false, scanned = false}
    end
    for k, ore in pairs(current) do
        if not session.rows[k] then
            local row = {key = k, ore = ore, slot = slots[k], worldId = id(ore.CurrentVoxelWorld)}
            local guid = oreGuid(ore)
            local entry = guid and savedDetections[guid]
            if entry then
                applySavedDetection(row, entry)
                session.scanned = true
            end
            session.rows[k] = row
        end
    end
    return session
end

local tools, nextTools, lastToolError, lastTools = {}, 0, nil, nil
local sceneTools, nextSceneTools = nil, 0
local function refreshTools(force)
    local now = os.clock()
    nextTools = now + 2.0
    local fullScan = force or not sceneTools or now >= nextSceneTools
    local ok, owned, scene = pcall(Tools.owned, activeStation, activePlayer, fullScan and nil or sceneTools)
    if ok then
        tools, lastToolError = owned or {}, nil
        if fullScan then
            sceneTools = scene or {}
            nextSceneTools = now + 15.0
        end
        local available = (tools.relic and '遗物 ' or '') .. (tools.corruption and '腐化 ' or '')
            .. (tools.activation and '活化 ' or '') .. (tools.light and '手电' or '')
        if available ~= lastTools then
            log('已识别检测工具：' .. (available ~= '' and available or '无'))
            lastTools = available
        end
    else
        tools, lastTools = {}, nil
        sceneTools, nextSceneTools = nil, 0
        if owned ~= lastToolError then log('读取已购工具失败：' .. tostring(owned)) end
        lastToolError = owned
    end
end

local function canInspect()
    return (tools.relic or tools.corruption or tools.activation) and true or false
end

local function toolHint(canLight)
    if lastToolError then return '检测工具读取失败，详见日志' end
    local missing = {}
    if not canInspect() then missing[#missing+1] = '未拥有检测工具' end
    if not canLight then missing[#missing+1] = '未拥有手电' end
    if #missing > 0 then return table.concat(missing, ' · ') end
end

local function scanOre(o, r, minerals, detector)
    -- nil 表示没有该工具；已购买却没读到结果时才显示问号。
    local parts = {}
    local function read(label, fn)
        local ok, value, extra = pcall(fn)
        if not ok or value == nil then
            log(ok and '未获得探测读数' or value)
            value, extra = '?', nil
        end
        local text = value == true and '有' or (value == false and '无' or value)
        parts[#parts+1] = label .. ':' .. text
        return value, extra
    end
    r.relic, r.corruption, r.activation, r.activationRatio = nil, nil, nil, nil
    if tools.relic then
        r.relic = read('遗物', function()
            local out = {}
            o:HaveRelicActorContained(out)
            return out.Have
        end)
    end
    if tools.corruption then
        r.corruption = read('腐化', function()
            local out = {}
            o:IsHavingCorruption(out)
            return out.HaveCorruption
        end)
    end
    if tools.activation then
        r.activation, r.activationRatio = read('活化', function()
            local counts = {}
            local data = o['Output Data']
            if not valid(data) or not valid(detector) then return end
            local ratio = detector:CalculateActivationRatio(data, minerals, counts, counts)
            if counts.EligibleCount == 0 then return '无', 0 end
            if counts.EligibleCount and counts.ActivatedCount then
                ratio = counts.ActivatedCount / counts.EligibleCount
            end
            if ratio then return ('%.1f%%'):format(100 * ratio), ratio end
        end)
    end
    r.result = table.concat(parts,'  ')
    r.detectCount = voxelCount(o)
    r.stale = false
    return r.result
end

local function inspect()
    local s = counter()
    if not s then return end
    refreshTools(true)
    if not canInspect() then
        setBanner(s, '未拥有检测工具', 3, 'detect')
        return
    end
    local minerals = tools.activation and asset(TABLE)
    local detector = tools.activation and StaticFindObject('/Script/GCMC.Default__ActivationDetectorComponent')
    local count, relicHits, corruptHits, activeHits, errHits = 0, 0, 0, 0, 0
    local savedAny = false
    for _, r in pairs(s.rows) do
        scanOre(r.ore, r, minerals, detector)
        if recordDetection(r.ore, r, true) then savedAny = true end
        count = count + 1
        if tools.relic then
            if r.relic == true then relicHits = relicHits + 1
            elseif r.relic == '?' then errHits = errHits + 1 end
        end
        if tools.corruption then
            if r.corruption == true then corruptHits = corruptHits + 1
            elseif r.corruption == '?' then errHits = errHits + 1 end
        end
        if tools.activation then
            if r.activation == '?' then errHits = errHits + 1
            elseif r.activationRatio and r.activationRatio > 0 then activeHits = activeHits + 1 end
        end
    end
    if savedAny then saveDetections() end
    s.scanned, s.nextTags = true, nil
    nextSearch = 0
    local hits = {}
    if tools.relic and relicHits > 0 then hits[#hits + 1] = ('遗物 %d'):format(relicHits) end
    if tools.corruption and corruptHits > 0 then hits[#hits + 1] = ('腐化 %d'):format(corruptHits) end
    if tools.activation and activeHits > 0 then hits[#hits + 1] = ('活化 %d'):format(activeHits) end
    if errHits > 0 then hits[#hits + 1] = ('异常 %d'):format(errHits) end
    local summary = #hits > 0 and table.concat(hits, ' · ') or '均无异常'
    setBanner(s, ('已检 %d 块：%s'):format(count, summary), 4, 'detect')
    guarded(updateCard)
end

local function workbenchOre()
    if activeMode ~= 'workbench' or not valid(activeStation) then return nil, nil end
    local ore = activeStation.CurrentVoxelWorldCtl
    if not valid(ore) or ore.InStorage or not valid(ore.CurrentVoxelWorld) then return nil, nil end
    return ore, ore.CurrentVoxelWorld
end

local wantLoupe, loupe

local function loupeMessage(text)
    if activeMode == 'workbench' then
        setBenchBanner(text, 5, 'detect')
    else
        setBanner(session, text, 5, 'detect')
    end
end

local function loupeBlocked(lens, player)
    if not valid(lens) then return '放大镜尚未就绪' end
    if lens.ShowingMonocle then return '请先收起手动放大镜' end
    if lens.CurrentModeIndex ~= 0 then return '请将放大镜切回鉴定模式' end
    if not valid(player) then return '玩家状态尚未就绪' end
    if player.InPauseMenu then return '请关闭暂停菜单后再鉴定' end
    if player.ViewingCharacterWindow then return '请关闭角色窗口后再鉴定' end
    if player:IsViewingCodex() then return '请关闭图鉴后再鉴定' end
end

local manualHook
local function compareManual(selfP)
    if activeMode ~= 'counter' or not session then return end
    local lens = selfP:get()
    if not valid(lens) or not lens.ShowingMonocle then return end
    local ore = lens.TraceVoxelWorldCtl
    local row = session.rows[id(ore)]
    local last = row and row.lastCheck
    if not last or last.identified > 0 or ore.InStorage or ore.Calculating then return end
    local world,data = ore.CurrentVoxelWorld,ore['Output Data']
    if id(world) ~= last.world or id(data) ~= last.data or data.TotalVoxelNum ~= last.total
        or #data.ContinuousMineralVoxelGroups ~= last.groups then
        log(('手动鉴定对照 #%02d：矿石数据已变化'):format(row.slot))
        return
    end
    local info = lens.CurrentIdentification
    local material = asset(TABLE):FindRow(info.MineralName:ToString())
    local contact = Loupe.manualContact(world,lens.CurrentPosition)
    log(('手动鉴定对照 #%02d：上次新鉴定 %d 颗 · %s · GemRank=%s · %s'):format(
        row.slot,last.identified,last.sampled and '已查表面' or '未进入表面检查',
        tostring(material and material.GemRank),contact))
end

local function attachManualHook()
    RegisterHook('/Game/AGCMC/CharacterAndItem/Goggle/BP_Monocle.BP_Monocle_C:OnComplete_B2BD0E944782159759875B9CC8CEC324',
        function(selfP) guarded(compareManual,selfP) end)
    manualHook = true
end

local function toggleLoupe(mode)
    local current, station, player = detectStation()
    if activeMode ~= mode or current ~= mode or id(station) ~= id(activeStation) then return end
    if loupe then
        local found = loupe.identified
        loupe = nil
        loupeMessage(('已取消，已鉴定 %d 颗'):format(found))
        return
    end
    local rows = {}
    if mode == 'counter' then
        local s = counter()
        if not s then return end
        for _,r in pairs(s.rows) do rows[#rows+1] = r end
        table.sort(rows, function(a,b) return a.slot < b.slot end)
    else
        local ore = workbenchOre()
        if not ore then loupeMessage('工作台未放置矿石'); return end
        rows[1] = {ore=ore,key=id(ore)}
    end
    local lens = FindFirstOf('BP_Monocle_C')
    local blocked = loupeBlocked(lens,player)
    if blocked then loupeMessage(blocked); return end
    local minerals = asset(TABLE)
    if mode == 'counter' and not manualHook then guarded(attachManualHook) end
    local jobs = {}
    for i,r in ipairs(rows) do
        local ok, job = pcall(Loupe.start, r.ore, minerals, lens)
        if not ok then log(job); job = {failed=true,identified=0} end
        job.key = r.key
        jobs[i] = job
    end
    loupe = {mode=mode, station=id(station), lens=lens, counter=session, jobs=jobs, stages={},
        total=#jobs, index=1, identified=0, failed=0, skipped=0}
end

local function loupeProgress()
    return ('放大镜 %d/%d 块 · 已鉴定 %d 颗'):format(loupe.index, loupe.total, loupe.identified)
end

local function advanceLoupe()
    local run = loupe
    local mode, station, player = detectStation()
    if mode ~= run.mode or id(station) ~= run.station then loupe = nil; return end
    local blocked = loupeBlocked(run.lens,player)
    if blocked then
        loupe = nil
        loupeMessage(('自动鉴定已停止，已鉴定 %d 颗'):format(run.identified))
        guarded(refreshUI)
        return
    end
    local current
    if mode == 'counter' then
        local who = merchant(station)
        if not session or session ~= run.counter or not station.GuestOnTable or station.ShowingOres
            or station.InShowingGuest or id(who) ~= session.who then
            loupe = nil
            guarded(refreshUI)
            return
        end
        current = readCounter(station,who)
    elseif id(workbenchOre()) ~= run.jobs[run.index].key then
        run.jobs[run.index].skipped = true
    end
    -- 整批共用一次搜索预算，只有队首能计时和提交鉴定。
    local deadline = os.clock()+Loupe.frameBudget
    for i=run.index,run.total do
        local job = run.jobs[i]
        if current and not current[job.key] then job.skipped = true end
        if not job.done and not job.failed and not job.skipped then
            local before = job.identified
            local ok, done, idle = pcall(Loupe.step,job,deadline,i ~= run.index)
            run.identified = run.identified + job.identified - before
            if not ok then log(done); job.failed = true
            elseif done then job.done = true
            elseif not idle then return end
        end
        if i == run.index and (job.done or job.failed or job.skipped) then
            if job.failed then run.failed = run.failed+1
            elseif job.skipped then run.skipped = run.skipped+1 end
            if current then
                local stage = Loupe.outcome(job)
                run.stages[stage] = (run.stages[stage] or 0)+1
            end
            local row = current and session.rows[job.key]
            if row then
                row.lastCheck = job.done and not job.skipped and {
                    world=job.worldId, data=job.dataId, total=job.total, groups=job.groups,
                    identified=job.identified, sampled=job.grid~=nil,
                } or nil
            end
            run.jobs[i] = nil
            run.index = i+1
        end
        if os.clock() >= deadline then break end
    end
    if run.index <= run.total then return end
    loupe = nil
    local text = ('放大镜：新鉴定 %d 颗'):format(run.identified)
    if mode == 'counter' then
        session.loupeChecks = (session.loupeChecks or 0)+1
        if run.identified == 0 or run.skipped > 0 or run.failed > 0 then
            local parts = {}
            for stage,count in pairs(run.stages) do parts[#parts+1] = stage..'='..count end
            table.sort(parts)
            log(('放大镜阶段（按块）第 %d 次：%s'):format(session.loupeChecks,table.concat(parts,' · ')))
        end
        local checked = run.total-run.skipped-run.failed
        local result = ('新鉴定 %d 颗'):format(run.identified)
        if run.identified == 0 and checked == run.total and checked > 0 then
            result = '未发现待鉴定露头'
        end
        text = ('放大镜第 %d 次：已查 %d 块，%s'):format(session.loupeChecks,checked,result)
    end
    if run.skipped > 0 then text = text .. (' · 跳过 %d 块'):format(run.skipped) end
    if run.failed > 0 then text = text .. (' · %d 块出错，详见 UE4SS.log'):format(run.failed) end
    loupeMessage(text)
    guarded(refreshUI)
end

local function inspectWorkbench()
    local ore = workbenchOre()
    if not ore then
        setBenchBanner('工作台未放置矿石', 3, 'detect')
        return
    end
    refreshTools(true)
    if not canInspect() then
        setBenchBanner('未拥有检测工具', 3, 'detect')
        return
    end
    local minerals = tools.activation and asset(TABLE)
    local detector = tools.activation and StaticFindObject('/Script/GCMC.Default__ActivationDetectorComponent')
    local record = ensureOwnedRecord(ore)
    local res = scanOre(ore, record, minerals, detector)
    recordDetection(ore, record, false)
    benchNextTags = nil
    nextSearch = 0
    setBenchBanner('检测：' .. res, 8, 'detect')
    guarded(updateCard)
end

local function toggleBenchLight()
    if benchJob then
        cancelBenchJob()
        setBenchBanner('已取消工作台照色', 2, 'light')
        return
    end
    local ore, world = workbenchOre()
    if not ore then
        setBenchBanner('工作台未放置矿石', 3, 'light')
        return
    end
    local record = ensureOwnedRecord(ore)
    if record.surface then
        benchCoatVisible = not benchCoatVisible
        saveSettings()
        showBenchCoat(record, ore, world)
        setBenchBanner(benchCoatVisible and '表面照色已显示' or '表面照色已隐藏', 2, 'light')
        return
    end
    refreshTools(true)
    if not tools.light then
        setBenchBanner('未拥有手电', 3, 'light')
        return
    end
    if not benchCoatVisible then
        benchCoatVisible = true
        saveSettings()
    end
    if not benchLightApi or not valid(benchLightApi.material) then
        local ok, api = pcall(function() return Surface.prepare(asset, asset(TABLE)) end)
        if not ok then
            log(api)
            setBenchBanner('手电初始化失败，详见 UE4SS.log', 5, 'light')
            return
        end
        benchLightApi = api
    end
    benchJob = {
        key = id(ore),
        ore = ore,
        worldId = id(world),
        onWorkbench = true,
        record = record,
    }
    setBenchBanner('工作台照色中...', nil, 'light')
end

local function advanceBench()
    if not benchJob then return end
    local ore, world = workbenchOre()
    if not ore or id(ore) ~= benchJob.key then
        cancelBenchJob()
        benchLightStatus = nil
        if refreshUI then guarded(refreshUI) end
        return
    end
    local ok, finished, painted = pcall(Surface.step, benchLightApi, benchJob, not benchCoatVisible)
    if ok and not finished then return end
    local job = benchJob
    benchJob = nil
    if not ok then
        log(finished)
        guarded(Surface.remove, job)
        setBenchBanner('照色出错，详见 UE4SS.log', 4, 'light')
    elseif painted and painted > 0 and job.coat then
        local record = job.record
        guarded(function() record.surface = Surface.packCoat(job) end)
        record.colors = job.colors
        record.count = voxelCount(ore)
        if benchRow then
            local old = benchRow
            benchRow = nil
            Surface.remove(old)
        end
        benchRow = {
            record = record,
            coat = job.coat,
            mesh = job.mesh,
            meshWorld = job.meshWorld,
        }
        job.mesh, job.coat = nil, nil
        benchNextTags = nil
        nextSearch = 0
        guarded(updateCard)
        local colorNote = record.colors and ('：' .. table.concat(record.colors, '、')) or ''
        setBenchBanner('照色完成' .. colorNote, 5, 'light')
    else
        guarded(Surface.remove, job)
        setBenchBanner('照色完成：表面无读数', 4, 'light')
    end
    if refreshUI then guarded(refreshUI) end
end

local function toggleLight()
    if session and session.lit then
        if session.light then
            session.lit = false
            session.light, session.nextTags = nil, nil
            for _, r in pairs(session.rows) do guarded(Surface.remove,r) end
            if not session.scanned then
                Panel.clearOreTags()
            end
            guarded(updateCard)
            setBanner(session, '已取消表面照色', 2, 'light')
            return
        end
        counterCoatVisible = session.hidden and true or false
        session.hidden = not counterCoatVisible
        saveSettings()
        sync()
        setBanner(session, counterCoatVisible and '表面照色已显示' or '表面照色已隐藏', 2, 'light')
        return
    end
    refreshTools(true)
    if not tools.light then
        if session then setBanner(session, '未拥有手电', 3, 'light') end
        return
    end
    local s = counter()
    if not s then return end
    local ok, light = pcall(function() return Surface.prepare(asset, asset(TABLE)) end)
    if not ok then
        log(light)
        setBanner(s, '手电初始化失败，详见 UE4SS.log', 5, 'light')
        return
    end
    if not counterCoatVisible then
        counterCoatVisible = true
        saveSettings()
    end
    s.light, s.lit, s.hidden = light, true, false
    s.total, s.done, s.colored, s.failed = 0, 0, 0, 0
    for _, r in pairs(s.rows) do r.waiting = true; s.total = s.total + 1 end
    setBanner(s, ('表面照色 %d/%d'):format(0, s.total), nil, 'light')
end

local function advance()
    local s = session
    if not s or not s.lit or not s.light then return end
    for _, r in pairs(s.rows) do
        if r.waiting then
            local ok, finished, painted = pcall(Surface.step, s.light, r, s.hidden)
            if ok and not finished then return end
            r.waiting = nil
            s.done = s.done + 1
            if not ok then
                log(finished)
                s.failed = s.failed + 1
                Surface.remove(r)
            elseif painted and painted > 0 then
                r.count = voxelCount(r.ore)
                s.colored = s.colored + 1
                if r.colors then
                    s.nextTags = nil
                    nextSearch = 0
                    guarded(updateCard)
                end
            end
            s.lightStatus = ('表面照色 %d/%d'):format(s.done, s.total)
            s.lightUntil = nil
            if refreshUI then guarded(refreshUI) end
            return
        end
    end
    s.light = nil
    if s.colored == 0 then s.lit = false end
    local msg = ('照色完成：%d 有色 · %d 无读数 · %d 出错'):format(s.colored, s.done - s.colored - s.failed, s.failed)
    setBanner(s, msg, 4, 'light')
    if refreshUI then guarded(refreshUI) end
end

local benchTagRow, benchTagRows = {}, {}
local function updateFloatingTags()
    local now = os.clock()
    if not valid(activeStation) or not valid(activePlayer) then
        Panel.hideOreTags()
        if session then session.nextTags = nil end
        benchNextTags = nil
        return
    end
    if activeMode == 'workbench' then
        if not showBenchTags then
            Panel.hideOreTags()
            benchNextTags = nil
            return
        end
        if benchNextTags and now < benchNextTags then
            if next(benchTagRows) and now >= benchBusyUntil then Panel.animateOreTags(now) end
            return
        end
        benchNextTags = now + 0.15
        local ore, world = workbenchOre()
        local record = ore and ownedRecord(ore)
        if not record or not (record.result or record.colors) then
            if next(benchTagRows) then
                for k in pairs(benchTagRows) do benchTagRows[k] = nil end
            end
            Panel.hideOreTags()
            return
        end
        -- 凿石重算矿石体素期间暂停边界投影，避免与体素重建争抢主线程
        if ore.Calculating then return end
        for k in pairs(benchTagRows) do benchTagRows[k] = nil end
        benchTagRow.key = record.key
        benchTagRow.world = world
        benchTagRow.ore = ore
        benchTagRow.result = record.result
        benchTagRow.relic = record.relic
        benchTagRow.corruption = record.corruption
        benchTagRow.activation = record.activation
        benchTagRow.activationRatio = record.activationRatio
        benchTagRow.colors = record.colors
        benchTagRow.stale = refreshStale(record)
        benchTagRows[record.key] = benchTagRow
        Panel.updateOreTags(activeStation, activePlayer, benchTagRows)
        return
    end
    local s = session
    if activeMode ~= 'counter' or not showCounterTags or not s or not (s.scanned or s.lit) then
        Panel.hideOreTags()
        if s then s.nextTags = nil end
        return
    end
    -- 检视时镜头也在移动；放回动画结束后再降低定位频率。流光与定位分开更新。
    if valid(activeStation.InspectedOre) then s.followUntil = now + 0.55 end
    if s.nextTags and now < s.nextTags and now >= (s.followUntil or 0) then
        Panel.animateOreTags(now)
        return
    end
    s.nextTags = now + 0.12
    for _, row in pairs(s.rows) do refreshStale(row) end
    Panel.updateOreTags(activeStation, activePlayer, s.rows)
end

local function onToggleCounterTags(isOn)
    showCounterTags = isOn and true or false
    saveSettings()
    if session then session.nextTags = nil end
    log('柜台悬浮显示：' .. (showCounterTags and '开启' or '关闭'))
    if activeMode == 'counter' and not showCounterTags then
        Panel.hideOreTags()
    end
    if refreshUI then guarded(refreshUI) end
    guarded(updateFloatingTags)
end

local function onToggleBenchTags(isOn)
    showBenchTags = isOn and true or false
    saveSettings()
    benchNextTags = nil
    log('工作台悬浮显示：' .. (showBenchTags and '开启' or '关闭'))
    if activeMode == 'workbench' and not showBenchTags then
        Panel.hideOreTags()
    end
    if refreshUI then guarded(refreshUI) end
    guarded(updateFloatingTags)
end

local function buildCounterViewModel()
    local now = os.clock()
    local parts = {}
    if session and session.detectStatus and (not session.detectUntil or session.detectUntil > now) then
        parts[#parts + 1] = session.detectStatus
    end
    if session and session.lightStatus and (not session.lightUntil or session.lightUntil > now) then
        parts[#parts + 1] = session.lightStatus
    end
    local statusStr = #parts > 0 and table.concat(parts, '  |  ') or nil
    local statusTone = statusStr and 'status' or nil
    if not statusStr and tempStatus and tempStatusUntil > now then
        statusStr, statusTone = tempStatus, 'status'
    end
    if not statusStr then
        statusStr = toolHint(tools.light or (session and session.lit) or false)
        statusTone = 'muted'
    end
    return {
        position = counterPosition,
        canInspect = canInspect(),
        canLight = tools.light or (session and session.lit) or false,
        loupeBusy = loupe ~= nil,
        lit = session and session.lit or false,
        coatOn = session and not session.hidden or false,
        lightBusy = session and session.lit and session.light ~= nil or false,
        lightDone = session and session.done or 0,
        lightTotal = session and session.total or 0,
        autoInspect = autoInspectCounter,
        showTags = showCounterTags,
        pinInfo = showCounterTags,
        statusText = loupe and loupeProgress() or statusStr,
        statusTone = loupe and 'status' or statusTone,
    }
end

-- 按钮回调只置位，统一在 GameEngine::Tick 中执行，避免在 Slate 蓝图事件栈内触发重操作
local counterHandlers = {
    onMove = function(pos) counterPosition = pos; saveSettings() end,
    onLoupe = function() wantLoupe = 'counter' end,
    onInspect = function() wantInspect = true end,
    onToggleLight = function() wantToggleLight = true end,
    onToggleAutoInspect = function(isOn)
        autoInspectCounter = isOn and true or false
        saveSettings()
        if autoInspectCounter then
            autoCounterWho, autoCounterKeys = nil, {}
        end
        log('柜台自动检测：' .. (autoInspectCounter and '开启' or '关闭'))
        if refreshUI then guarded(refreshUI) end
    end,
    onTogglePin = onToggleCounterTags,
}

local function buildWorkbenchViewModel(ore, coatOn)
    local now = os.clock()
    local parts = {}
    if benchDetectStatus and (not benchDetectUntil or benchDetectUntil > now) then
        parts[#parts + 1] = benchDetectStatus
    end
    if benchLightStatus and (not benchLightUntil or benchLightUntil > now) then
        parts[#parts + 1] = benchLightStatus
    end
    local polishEnabled = Polish.isEnabled()
    local polishDesc, polishWarn = nil, false
    if polishEnabled and Polish.getStatus then
        local st = Polish.getStatus(ore)
        if st.verified == false then
            polishDesc = '偏移校验失败（已退回原版）'
            polishWarn = true
        elseif st.finished then
            polishDesc = st.pristine and '无需抛光' or ('全抛完成（%d 个区域）'):format(st.totalPatches)
        elseif st.repairedVoxels > 0 then
            polishDesc = ('全抛生效：补修 %d 体素 · %d 朝向（%d/%d）'):format(
                st.repairedVoxels, st.repairedDirs, st.donePatches, st.totalPatches)
        end
    end
    local canLight = tools.light or benchJob ~= nil or coatOn ~= nil
    local statusText, statusTone
    if loupe then
        statusText, statusTone = loupeProgress(), 'status'
    elseif #parts > 0 then
        statusText, statusTone = table.concat(parts, '  |  '), 'status'
    else
        local hint = toolHint(canLight)
        if hint then
            statusText, statusTone = hint, 'muted'
        elseif polishDesc then
            statusText = polishDesc
            statusTone = polishWarn and 'warn' or 'ok'
        end
    end
    return {
        position = benchPosition,
        canInspect = canInspect(),
        canLight = canLight,
        loupeBusy = loupe ~= nil,
        polishEnabled = polishEnabled,
        precisionEnabled = precisionEnabled,
        precisionChainEnabled = precisionChainEnabled,
        drillEnabled = drillEnabled,
        polishDesc = polishDesc,
        polishWarn = polishWarn,
        coatOn = coatOn,
        lightBusy = benchJob ~= nil,
        saw = Saw.getState(),
        autoInspect = autoInspectBench,
        settingsOpen = benchSettingsOpen,
        showTags = showBenchTags,
        pinInfo = showBenchTags,
        statusText = statusText,
        statusTone = statusTone,
    }
end

local function bindTools()
    local bench = activeMode == 'workbench'
    guarded(Precision.bind, activeStation, activePlayer, bench and precisionEnabled, bench and drillEnabled, bench and precisionChainEnabled)
    guarded(Saw.bind, bench and activeStation or nil, bench and activePlayer or nil)
end

local workbenchHandlers = {
    onMove = function(pos) benchPosition = pos; saveSettings() end,
    onLoupe = function() wantLoupe = 'workbench' end,
    onInspect = function() wantBenchInspect = true end,
    onToggleLight = function() wantBenchLight = true end,
    onToggleAutoInspect = function(isOn)
        autoInspectBench = isOn and true or false
        saveSettings()
        if autoInspectBench then autoBenchKey = nil end
        log('工作台自动检测：' .. (autoInspectBench and '开启' or '关闭'))
        if refreshUI then guarded(refreshUI) end
    end,
    onTogglePin = onToggleBenchTags,
    onToggleSettings = function(open)
        benchSettingsOpen = open and true or false
        saveSettings()
    end,
    onTogglePrecision = function(isOn)
        precisionEnabled = isOn and true or false
        saveSettings()
        bindTools()
    end,
    onTogglePrecisionChain = function(isOn)
        precisionChainEnabled = isOn and true or false
        saveSettings()
        bindTools()
    end,
    onToggleDrill = function(isOn)
        drillEnabled = isOn and true or false
        saveSettings()
        bindTools()
    end,
    onSawAction = function(cmd)
        wantSawAction = cmd
    end,
}
local shopHandlers = {
    onMove = function(pos) shopPosition = pos; saveSettings() end,
}
local outfitHandlers = {
    onCycle = function(key)
        local names = outfitNames or {}
        if #names == 0 then
            nextPresetRead = 0
        else
            local cur = Outfit.getAssignment(key)
            local idx = 0
            if type(cur) == 'string' then
                for i, n in ipairs(names) do
                    if n == cur then idx = i; break end
                end
            end
            local nextIdx = idx + 1
            if nextIdx > #names then nextIdx = 0 end
            Outfit.setAssignment(key, nextIdx == 0 and nil or names[nextIdx])
            saveSettings()
        end
        guarded(refreshUI)
    end,
    onClear = function()
        Outfit.clearAssignments()
        saveSettings()
        guarded(refreshUI)
    end,
    onToggleEnabled = function(isOn)
        Outfit.setEnabled(isOn)
        saveSettings()
        guarded(refreshUI)
    end,
    onTogglePrompt = function(isOn)
        Outfit.setPrompt(isOn)
        saveSettings()
        guarded(refreshUI)
    end,
    onMove = function(pos)
        Outfit.setPosition(pos)
        saveSettings()
    end,
}

refreshUI = function()
    local mode, station, player, detectedPawn = detectStation()
    local changed = mode ~= activeMode or id(player) ~= id(activePlayer) or id(station) ~= id(activeStation)
    activeStation, activePlayer = station, player

    local nowOutfit = os.clock()
    local outfitPlayer = valid(player) and player or getCurrentPlayer(nowOutfit)
    if valid(outfitPlayer) then
        guarded(function()
            if not Outfit.getEnabled() then
                Outfit.observe(nil, outfitPlayer)
                return
            end
            local pawn = (valid(player) and id(outfitPlayer) == id(player)) and detectedPawn or nil
            if not valid(pawn) then
                pcall(function()
                    if outfitPlayer.K2_GetPawn then pawn = outfitPlayer:K2_GetPawn() end
                end)
            end
            local facet = (mode == nil) and pawnMatches(pawn, 'BP_FacetingTable') or false
            local oreStorage = (mode == nil) and pawnMatches(pawn, 'BP_OreStorage') or false
            local sell = false
            if oreStorage then
                local okSt, st = pcall(function() return tonumber(pawn.StorageState) end)
                if okSt then sell = (st == 1 or st == 2) end
            end
            if not sell and mode == nil and not facet and not oreStorage and Outfit.getAssignment('sell') then
                sell = Outfit.isAuctionReady(nowOutfit, outfitPlayer)
            end
            local buy = mode == 'counter' and valid(station) and station.GuestOnTable
                and (station.ShowingOres or (not station.InShowingGuest and hasCounterOres(station)))
            local toolOutfit, toolId
            if mode == 'workbench' then toolOutfit, toolId = Outfit.heldToolOutfit(station) end
            Outfit.observe({
                workbench = mode == 'workbench',
                workbenchPickup = toolOutfit == 'workbench' and toolId or nil,
                consumables = toolOutfit == 'consumables' and toolId,
                facet = facet,
                sell = sell,
                buy = buy and true or false,
            }, outfitPlayer)
        end)
        local page = Outfit.getAdornmentPage(outfitPlayer)
        if valid(page) then
            if not outfitPageOpen then
                outfitPageOpen = true
                nextPresetRead = 0
            end
            if nowOutfit >= nextPresetRead then
                outfitNames = Outfit.readPresets(page)
                nextPresetRead = nowOutfit + 0.6
            end
            Panel.updateAdornmentOutfit(outfitPlayer, outfitPlayer, {
                functions = Outfit.getFunctions(),
                names = outfitNames,
                assignments = Outfit.copyAssignments(),
                enabled = Outfit.getEnabled(),
                prompt = Outfit.getPrompt(),
                position = Outfit.getPosition(),
            }, outfitHandlers)
        else
            outfitPageOpen = false
            outfitNames = {}
            nextPresetRead = 0
            Panel.updateAdornmentOutfit(outfitPlayer, outfitPlayer, nil)
        end
    else
        outfitPageOpen = false
        nextPresetRead = 0
        Panel.hideAdornmentOutfit()
    end
    if changed then
        guarded(Precision.bind, station, player, mode=='workbench' and precisionEnabled, mode=='workbench' and drillEnabled, mode=='workbench' and precisionChainEnabled)
        guarded(Saw.bind, mode=='workbench' and station or nil, mode=='workbench' and player or nil)
    end
    if mode and (changed or (os.clock() >= nextTools and (mode ~= 'workbench' or os.clock() >= benchBusyUntil))) then
        refreshTools(changed)
    end
    if mode ~= activeMode then
        loupe = nil
        activeMode = mode
        if mode ~= 'counter' then
            Shop.update(nil)
            Panel.updateShop(nil)
            Panel.hideCounter()
            shopActive = false
        end
        if mode ~= 'workbench' then
            Panel.hideWorkbench()
            leaveBench()
            Polish.resetCache()
            lastBenchOre, benchDetectStatus, benchLightStatus, benchNextTags = nil, nil, nil, nil
            autoBenchKey = nil
            wantSawAction = nil
        end
        if mode ~= 'counter' and mode ~= 'workbench' then
            Panel.hideOreTags()
        else
            Panel.hideOreTags()
            if session then session.nextTags = nil end
            benchNextTags = nil
        end
        cachedCard, nextSearch = nil, 0
    end
    if mode == 'counter' and valid(station) and valid(player) then
        local who = station.GuestOnTable and player.ViewingCharacterWindow and merchant(station) or nil
        local shop = Shop.update(station,player,who,saveSettings)
        if shop then shop.position = shopPosition end
        Panel.updateShop(station,player,shop,Shop.action,shopHandlers)
        if shop then
            if not shopActive then
                shopActive = true
                Panel.hideCounter()
                Panel.hideOreTags()
                if selected then Panel.clearCardReadout(); selected = nil end
                if loupe then loupe = nil end
            end
            return
        end
        shopActive = false
        local curMerchant = station.GuestOnTable and merchant(station) or nil
        local curWho = id(curMerchant)
        if curWho ~= autoCounterWho then
            autoCounterWho, autoCounterKeys = curWho, {}
        end
        if curWho ~= hydratedCounterWho then
            hydratedCounterWho = nil
        end
        if not session and curWho and not station.ShowingOres and not station.InShowingGuest
            and hydratedCounterWho ~= curWho and next(savedDetections) and hasCounterOres(station) then
            hydratedCounterWho = curWho
            local current, slots = readCounter(station, curMerchant)
            local anySaved = false
            for _, ore in pairs(current) do
                local guid = oreGuid(ore)
                if guid and savedDetections[guid] then anySaved = true; break end
            end
            if anySaved then
                session = {desk = station, who = curWho, rows = {}, lit = false, scanned = true}
                for k, ore in pairs(current) do
                    local row = {key = k, ore = ore, slot = slots[k], worldId = id(ore.CurrentVoxelWorld)}
                    local guid = oreGuid(ore)
                    local entry = guid and savedDetections[guid]
                    if entry then applySavedDetection(row, entry) end
                    session.rows[k] = row
                end
            end
        end
        if autoInspectCounter and curWho and not station.ShowingOres and not station.InShowingGuest
            and canInspect() and not wantInspect then
            local okScan, needAuto = pcall(function()
                local entry = station.VoxelWorldCtlsArrayss and station.VoxelWorldCtlsArrayss:Find(curMerchant)
                if not entry then return false end
                local groups = entry:get()[GROUPS]
                if not groups or #groups == 0 then return false end
                local ores = groups[1][ORES]
                if not ores then return false end
                local inspected = id(station.InspectedOre)
                local foundNew = false
                for i = 1, #ores do
                    local o = ores[i]
                    if valid(o) and o.AsGood and not o.InStorage and valid(o.CurrentVoxelWorld)
                        and (not o.AsWorkbenchTarget or id(o) == inspected) then
                        local k = id(o)
                        if not autoCounterKeys[k] and not (session and session.rows[k] and session.rows[k].result) then
                            foundNew = true
                            break
                        end
                    end
                end
                if foundNew then
                    for i = 1, #ores do
                        local o = ores[i]
                        if valid(o) and o.AsGood and not o.InStorage and valid(o.CurrentVoxelWorld)
                            and (not o.AsWorkbenchTarget or id(o) == inspected) then
                            autoCounterKeys[id(o)] = true
                        end
                    end
                end
                return foundNew
            end)
            if okScan and needAuto then wantInspect = true end
        end
        Panel.updateCounter(station, player, buildCounterViewModel(), counterHandlers)
    elseif mode == 'workbench' and valid(station) and valid(player) then
        -- 打开仓库查看另一块矿石时，工作台的实际加工对象不变。
        local ore = station.CurrentVoxelWorldCtl
        local oreKey = valid(ore) and not ore.InStorage and id(ore) or nil
        if oreKey ~= lastBenchOre then
            lastBenchOre, lastBenchCount, benchBusyUntil = oreKey, nil, 0
            Polish.resetCache()
            benchDetectStatus, benchLightStatus, benchNextTags = nil, nil, nil
            autoBenchKey = nil
        end
        if oreKey then
            local count = voxelCount(ore)
            if ore.Calculating or (count and lastBenchCount and count ~= lastBenchCount) then
                benchBusyUntil = os.clock()+0.32
            end
            lastBenchCount = count or lastBenchCount
        end
        local record = oreKey and ownedRecord(ore)
        if autoInspectBench and oreKey and valid(ore.CurrentVoxelWorld) and not ore.Calculating
            and canInspect() and not wantBenchInspect and autoBenchKey ~= oreKey then
            autoBenchKey = oreKey
            if not (record and record.result) then
                wantBenchInspect = true
            end
        end
        local coatOn = nil
        local okCoat, coatRes = pcall(showBenchCoat, record, ore, record and ore.CurrentVoxelWorld)
        if okCoat then
            coatOn = coatRes
        else
            log('工作台照色跟随异常：' .. tostring(coatRes))
        end
        Panel.updateWorkbench(station, player, buildWorkbenchViewModel(ore, coatOn), workbenchHandlers)
    end
end

loadSettings()
loadDetections()
Polish.setEnabled(true)
Polish.setLogger(log)
Saw.setLogger(log)
Panel.setLogger(log)
Outfit.setNotifier(function(player, text)
    return Panel.showToast(player, player, text)
end)

local nextSync, nextPolish, polishDone = 0, 0, false
local function tick()
    local now = os.clock()
    guarded(Panel.tickToast, now)
    if activeMode or outfitPageOpen then guarded(Panel.pollInputs, activeMode == 'workbench' and now < benchBusyUntil, true) end
    if activeMode == 'workbench' then
        local okSaw, sawUpdated, sawMsg = pcall(Saw.step)
        if not okSaw then
            log('线锯切面辅助异常：' .. tostring(sawUpdated))
        elseif sawUpdated then
            if sawMsg then setBenchBanner(sawMsg, 2.5, 'detect') end
            guarded(refreshUI)
        end
    end
    if activeMode == 'workbench' and (precisionEnabled or drillEnabled) then
        local ok, err = pcall(Precision.step)
        if not ok then
            guarded(Precision.bind, nil,nil,false)
            log(err)
            setBenchBanner('工具自动停止已暂停，请重新开关',5,'detect')
        end
    end
    if not polishDone and now >= nextPolish then
        nextPolish = now + 0.5
        local ok, attached = pcall(Polish.tryAttach)
        if not ok then
            log(attached)
        elseif attached then
            polishDone = true
        end
    end
    if wantInspect then
        wantInspect = false
        guarded(inspect)
        guarded(refreshUI)
    end
    if wantToggleLight then
        wantToggleLight = false
        guarded(toggleLight)
        guarded(refreshUI)
    end
    if wantBenchInspect then
        wantBenchInspect = false
        guarded(inspectWorkbench)
        guarded(refreshUI)
    end
    if wantBenchLight then
        wantBenchLight = false
        guarded(toggleBenchLight)
        guarded(refreshUI)
    end
    if wantSawAction then
        local cmd = wantSawAction
        wantSawAction = nil
        guarded(Saw.action, cmd)
        guarded(refreshUI)
    end
    if wantLoupe then
        local mode = wantLoupe
        wantLoupe = nil
        local ok, err = pcall(toggleLoupe, mode)
        if not ok then log(err); loupeMessage('放大镜初始化失败，详见 UE4SS.log') end
        guarded(refreshUI)
    end
    if now >= nextSync then
        nextSync = now + 0.15
        if session then
            local ok, err = pcall(sync)
            if not ok then log(err); guarded(clear) end
        end
        guarded(prunePurchases,now)
        guarded(refreshUI)
        if not shopActive then guarded(updateCard) end
    end
    if (activeMode == 'counter' and showCounterTags and session and (session.scanned or session.lit) and not shopActive)
        or (activeMode == 'workbench' and showBenchTags) then
        guarded(updateFloatingTags)
    end
    if session and session.light then guarded(advance) end
    if benchJob then guarded(advanceBench) end
    if loupe and not shopActive then
        local ok, err = pcall(advanceLoupe)
        if not ok then
            loupe = nil
            log(err)
            loupeMessage('鉴定已中止，详见 UE4SS.log')
        end
    end
end

if type(LoopInGameThreadWithDelay) == 'function' then
    LoopInGameThreadWithDelay(16, tick)
else
    local queued = false
    LoopAsync(16, function()
        if queued then return false end
        queued = true
        ExecuteInGameThread(function()
            tick()
            queued = false
        end)
        return false
    end)
end

log('已加载：紧凑工具栏 + 矿石上方悬浮信息 + 抛光石全抛开关 + 饰品套装自动切换')
