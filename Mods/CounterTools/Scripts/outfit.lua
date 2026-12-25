-- 饰品穿戴方案自动切换：配置持久化、饰品页方案枚举与穿戴、工具与场景触发
local M = {}

local FUNCTIONS = {
    { key = 'workbench',   label = '凿石套装', field = 'outfitWorkbench' },
    { key = 'consumables', label = '消耗品套装', field = 'outfitConsumables' },
    { key = 'facet',       label = '刻面套装', field = 'outfitFacet' },
    { key = 'sell',        label = '售卖套装', field = 'outfitSell' },
    { key = 'buy',         label = '购买套装', field = 'outfitBuy' },
}

local assignment = {}
local enabled = true
local promptEnabled = true
local position = nil
local active = {}
local presetNames = {}
local presetRows = {}
local notifier = nil
local logFn = function(msg) print('[CounterTools] ' .. tostring(msg) .. '\n') end

local function valid(o) return o and o:IsValid() end

local function quoted(s)
    if type(s) ~= 'string' or s == '' then return 'nil' end
    return "'" .. s:gsub('\\', '\\\\'):gsub("'", "\\'"):gsub('\n', '\\n'):gsub('\r', '\\r') .. "'"
end

local function positionText(pos)
    if type(pos) ~= 'table' or type(pos.x) ~= 'number' or type(pos.y) ~= 'number' then return 'nil' end
    return ('{ x = %.8f, y = %.8f }'):format(pos.x, pos.y)
end

local function validKey(key)
    for _, f in ipairs(FUNCTIONS) do
        if f.key == key then return true end
    end
    return false
end

function M.load(cfg)
    cfg = type(cfg) == 'table' and cfg or {}
    enabled = cfg.outfitEnabled ~= false
    promptEnabled = cfg.outfitPrompt ~= false
    active = {}
    for _, f in ipairs(FUNCTIONS) do
        local v = cfg[f.field]
        assignment[f.key] = (type(v) == 'string' and v ~= '') and v or nil
    end
    local p = cfg.outfitPosition
    if type(p) == 'table' and type(p.x) == 'number' and type(p.y) == 'number'
        and p.x == p.x and p.y == p.y then
        position = { x = p.x, y = p.y }
    else
        position = nil
    end
    presetNames, presetRows = {}, {}
end

function M.settings()
    local parts = { 'outfitEnabled = ' .. tostring(enabled), 'outfitPrompt = ' .. tostring(promptEnabled) }
    for _, f in ipairs(FUNCTIONS) do
        parts[#parts + 1] = f.field .. ' = ' .. quoted(assignment[f.key])
    end
    parts[#parts + 1] = 'outfitPosition = ' .. positionText(position)
    return table.concat(parts, ', ')
end

function M.getFunctions()
    return FUNCTIONS
end

function M.getEnabled() return enabled end
function M.setEnabled(on)
    enabled = on and true or false
    if not enabled then M.resetActive() end
end

function M.getPrompt() return promptEnabled end
function M.setPrompt(on) promptEnabled = on and true or false end

function M.getAssignment(key)
    if not validKey(key) then return nil end
    return assignment[key]
end

function M.setAssignment(key, name)
    if not validKey(key) then return end
    assignment[key] = (type(name) == 'string' and name ~= '') and name or nil
end

function M.copyAssignments()
    local copy = {}
    for _, f in ipairs(FUNCTIONS) do copy[f.key] = assignment[f.key] end
    return copy
end

function M.setAssignments(t)
    t = type(t) == 'table' and t or {}
    for _, f in ipairs(FUNCTIONS) do
        local v = t[f.key]
        assignment[f.key] = (type(v) == 'string' and v ~= '') and v or nil
    end
end

function M.clearAssignments()
    for _, f in ipairs(FUNCTIONS) do assignment[f.key] = nil end
end

function M.getPosition() return position end

function M.setPosition(pos)
    if type(pos) == 'table' and type(pos.x) == 'number' and type(pos.y) == 'number'
        and pos.x == pos.x and pos.y == pos.y then
        position = { x = pos.x, y = pos.y }
    end
end

function M.resetActive()
    active = {}
end

function M.setLogger(fn)
    if type(fn) == 'function' then logFn = fn end
end

local function widgetText(w)
    if not valid(w) then return nil end
    local ok, s = pcall(function()
        if w.GetText then
            local t = w:GetText()
            if t and t.ToString then return t:ToString() end
        end
        if valid(w.TextBlock) and w.TextBlock.GetText then
            return w.TextBlock:GetText():ToString()
        end
    end)
    if ok and type(s) == 'string' then return s end
    return nil
end

local function presetRowName(row)
    if not valid(row) then return nil end
    local ok, name = pcall(function()
        local n = widgetText(row.PresetName)
        if type(n) == 'string' and n ~= '' then return n end
        if row.PresetName and row.PresetName.ToString then
            return row.PresetName:ToString()
        end
    end)
    if ok and type(name) == 'string' and name ~= '' then return name end
    return nil
end

local function collectPresetRows(container, depth, rows, names)
    if depth > 4 or not valid(container) then return end
    local okCount, count = pcall(function() return container:GetChildrenCount() end)
    count = okCount and tonumber(count) or 0
    if count <= 0 then return end
    for i = 0, count - 1 do
        local okChild, child = pcall(function() return container:GetChildAt(i) end)
        if okChild and valid(child) then
            local name = presetRowName(child)
            if name then
                if not rows[name] then
                    rows[name] = child
                    names[#names + 1] = name
                end
            else
                collectPresetRows(child, depth + 1, rows, names)
            end
        end
    end
end

function M.readPresets(page)
    local names, rows = {}, {}
    if valid(page) then
        local okPanel, panel = pcall(function() return page.PresetPanel end)
        if okPanel and valid(panel) then
            local containers = {}
            for _, field in ipairs({ 'Entries', 'Scroller', 'PresetRoot', 'ScrollArea' }) do
                local okC, c = pcall(function() return panel[field] end)
                if okC and valid(c) then containers[#containers + 1] = c end
            end
            for _, container in ipairs(containers) do
                collectPresetRows(container, 0, rows, names)
                if #names > 0 then break end
            end
        end
    end
    presetNames, presetRows = names, rows
    return names
end

function M.getPresetNames()
    return presetNames
end

local function windowPage(player)
    local ok, page = pcall(function()
        if valid(player) then
            local win = player.WBP_CharacterWindow
            if not valid(win) then win = player.LastCharacterWindow end
            if valid(win) then
                local p = win.Page_Adornment
                if valid(p) then return p end
            end
        end
        local okF, found = pcall(FindFirstOf, 'WBP_CharacterPage_Adornment_C')
        if okF and valid(found) then return found end
        return nil
    end)
    return ok and page or nil
end

local PATH_ADORNMENT = '/Game/AGCMC/CharacterAndItem/Pages/WBP_CharacterPage_Adornment.WBP_CharacterPage_Adornment_C'

-- 原版按需创建饰品页；自动换装只需构建页面并登记饰品槽，不必把窗口加到视口。
local function createAdornmentPage(player)
    local ok, page = pcall(function()
        local library = StaticFindObject('/Script/UMG.Default__WidgetBlueprintLibrary')
        if not valid(library) then return nil end
        local class = StaticFindObject(PATH_ADORNMENT)
        if not valid(class) then
            local ksl = StaticFindObject('/Script/Engine.Default__KismetSystemLibrary')
            if not valid(ksl) then return nil end
            local path = ksl:MakeSoftObjectPath(PATH_ADORNMENT)
            class = ksl:LoadAsset_Blocking(ksl:Conv_SoftObjPathToSoftObjRef(path))
        end
        if not valid(class) then return nil end
        local widget = library:Create(player, class, player)
        if not valid(widget) then return nil end
        widget:InitializeAdornment()
        return widget
    end)
    return ok and page or nil
end

function M.cachePage(player)
    local page = windowPage(player)
    if not valid(page) then return presetNames end
    return M.readPresets(page)
end

function M.getAdornmentPage(player)
    if not valid(player) then return nil end
    local ok, page = pcall(function()
        if player.InPauseMenu == true then return nil end
        if not player.ViewingCharacterWindow then return nil end
        local win = player.WBP_CharacterWindow
        if not valid(win) then return nil end
        if tonumber(win.CharacterWindowField) ~= 2 then return nil end
        local okSw, sw = pcall(function() return win.WidgetSwitcher end)
        if okSw and valid(sw) then
            local okIdx, idx = pcall(function() return sw:GetActiveWidgetIndex() end)
            if okIdx and tonumber(idx) ~= nil and tonumber(idx) ~= 2 then return nil end
        end
        local okVp, inVp = pcall(function() return win:IsInViewport() end)
        if okVp and inVp == false then return nil end
        local p = win.Page_Adornment
        return valid(p) and p or nil
    end)
    return ok and page or nil
end

-- 角色窗口处于「售卖」(9) 或「交付委托」(13，含物流窗口与柜台委托交付) 状态
function M.isSellWindow(player)
    if not valid(player) then return false end
    local ok, isSell = pcall(function()
        if player.InPauseMenu == true then return false end
        if not player.ViewingCharacterWindow then return false end
        local win = player.WBP_CharacterWindow
        if not valid(win) then return false end
        local okVp, inVp = pcall(function() return win:IsInViewport() end)
        if okVp and inVp == false then return false end
        local st = tonumber(win.WindowState)
        return st == 9 or st == 13
    end)
    return ok and isSell == true
end

local function unwrap(v)
    if v == nil then return nil end
    local ok, get = pcall(function() return v.get end)
    if ok and type(get) == 'function' then return get(v) end
    return v
end

local subLibCache, subClsCache, subInstanceCache
local toolHandlingClsCache, handlingStationId, handlingCompCache
local heldToolAddrCache, heldToolOutfitCache

local function characterSubsystem(player)
    if valid(player) then
        local ok, sub = pcall(function()
            if not valid(subLibCache) then
                subLibCache = StaticFindObject('/Script/Engine.Default__SubsystemBlueprintLibrary')
            end
            if not valid(subClsCache) then
                subClsCache = StaticFindObject('/Game/AGCMC/CharacterAndItem/BP_CharacterSubsystem.BP_CharacterSubsystem_C')
            end
            if valid(subLibCache) and valid(subClsCache) and subLibCache.GetGameInstanceSubsystem then
                return subLibCache:GetGameInstanceSubsystem(player, subClsCache)
            end
        end)
        if ok and valid(sub) then return sub end
    end
    if not valid(subInstanceCache) then
        local ok, found = pcall(FindFirstOf, 'BP_CharacterSubsystem_C')
        subInstanceCache = (ok and valid(found)) and found or nil
    end
    return valid(subInstanceCache) and subInstanceCache or nil
end

local function wornItems(player)
    local ok, items = pcall(function()
        local subsystem = characterSubsystem(player)
        if not valid(subsystem) then return nil end
        local slots = {}
        subsystem.JewelrySlotAndJewelrys:ForEach(function(key, value)
            local slot, item = unwrap(key), unwrap(value)
            local guid = unwrap(item.GUID_44_CF0465C64EEA089B43C7A499DA43F817)
            local a, b, c, d = tonumber(guid.A), tonumber(guid.B), tonumber(guid.C), tonumber(guid.D)
            assert(a and b and c and d and valid(slot))
            if a ~= 0 or b ~= 0 or c ~= 0 or d ~= 0 then
                slots[slot:GetAddress()] = ('%d:%d:%d:%d'):format(a, b, c, d)
            end
        end)
        return slots
    end)
    return ok and items or nil
end

local function sameItems(a, b)
    if not a or not b then return false end
    for slot, guid in pairs(a) do if b[slot] ~= guid then return false end end
    for slot in pairs(b) do if not a[slot] then return false end end
    return true
end

local restorePanel, restoreAt = nil, 0

function M.apply(name, player)
    if type(name) ~= 'string' or name == '' then return false, '未配置套装方案' end
    local row = presetRows[name]
    local page = valid(player) and (windowPage(player) or createAdornmentPage(player)) or nil
    local panel = nil
    if valid(page) then
        pcall(function() panel = page.PresetPanel end)
    end
    if valid(panel) and panel.PageSelected then
        local pageOpen = valid(M.getAdornmentPage(player))
        pcall(function() panel:PageSelected(true) end)
        if not pageOpen then
            restorePanel, restoreAt = panel, os.clock() + 0.4
        end
    end
    if valid(page) then
        M.readPresets(page)
        row = presetRows[name] or row
    end
    if not valid(row) then
        return false, '未找到饰品方案「' .. name .. '」'
    end
    local before = wornItems(player)
    local ok, err = pcall(function() row:WearPreset() end)
    if not ok then return false, '穿戴方案失败：' .. tostring(err) end
    return true, nil, not (before and sameItems(before, wornItems(player)))
end

function M.setNotifier(fn)
    notifier = type(fn) == 'function' and fn or nil
end

local function showNotice(player, text)
    if not notifier then return end
    local ok, res = pcall(notifier, player, text)
    if not ok or res == false then logFn('切换提示显示失败') end
end

local function visibleWidget(w)
    if not valid(w) then return false end
    local ok, res = pcall(function()
        if w.IsInViewport then return w:IsInViewport() end
        if w.IsVisible then return w:IsVisible() end
        return true
    end)
    if ok and res == false then return false end
    return true
end

local function findGoOut()
    local ok, one = pcall(FindFirstOf, 'WBP_GoOut_C')
    if ok and valid(one) then return one end
    return nil
end

local GO_OUT_CONSTRUCT = '/Game/AGCMC/THESHOP/MiscInteractives/Misc/BackDoor/WBP_GoOut.WBP_GoOut_C:Construct'
local GO_OUT_INIT = '/Game/AGCMC/THESHOP/MiscInteractives/Misc/BackDoor/WBP_GoOut.WBP_GoOut_C:Init'

local nextGoOutFind, nextAuctionFind = 0, 0
local goOutCache, auctionCache
local goOutHooked, goOutHookChecked = false, false

local function ensureGoOutHook()
    if goOutHookChecked then return goOutHooked end
    goOutHookChecked = true
    if type(RegisterHook) ~= 'function' or type(StaticFindObject) ~= 'function' then return false end
    local function capture(selfP)
        local w = selfP and selfP.get and selfP:get() or nil
        if valid(w) then goOutCache = w end
    end
    for _, path in ipairs({ GO_OUT_CONSTRUCT, GO_OUT_INIT }) do
        local fn = StaticFindObject(path)
        if valid(fn) then
            local ok = pcall(RegisterHook, path, capture)
            if ok then goOutHooked = true end
        end
    end
    return goOutHooked
end

-- 后门交互界面已打开（WBP_GoOut）且拍卖会事件正在进行（BP_EventActor_AuctionDay 存在）
-- 优先通过 WBP_GoOut:Construct/Init 钩子零扫描捕获，避免 bUseUObjectArrayCache=false 时周期性全表扫描 GUObjectArray。
function M.isAuctionReady(now, player)
    now = tonumber(now) or os.clock()
    ensureGoOutHook()
    if not valid(goOutCache) then
        if goOutHooked then return false end
        -- 未挂载钩子且已知玩家未显示鼠标指针（自由走动无交互界面）时跳过全表扫描
        if valid(player) then
            local okCur, cur = pcall(function() return player.bShowMouseCursor end)
            if okCur and cur == false then return false end
        end
        if now >= nextGoOutFind then
            nextGoOutFind = now + 1.5
            goOutCache = findGoOut()
        end
    end
    if not valid(goOutCache) then return false end
    if not visibleWidget(goOutCache) then
        goOutCache = nil
        return false
    end
    if not valid(auctionCache) and now >= nextAuctionFind then
        nextAuctionFind = now + 0.5
        local ok, o = pcall(FindFirstOf, 'BP_EventActor_AuctionDay_C')
        auctionCache = (ok and valid(o)) and o or nil
    end
    return valid(goOutCache) and valid(auctionCache)
end

local TOOL_OUTFITS = {
    BP_Tool_Chisel_PointedChisel_C = 'workbench',
    BP_Tool_Chisel_PointedChisel_S_C = 'workbench',
    BP_Tool_Chisel_CurvedChisel_C = 'workbench',
    BP_Tool_Chisel_CurvedChisel_S_C = 'workbench',
    BP_Tool_Chisel_Shovel_C = 'workbench',
    BP_Tool_Chisel_Hammer_C = 'workbench',
    BP_Tool_Chisel_Precision_C = 'workbench',
    BP_Tool_Chisel_HandDrill_C = 'workbench',
    BP_Tool_RepairGreaseInjector_C = 'consumables',
    BP_Tool_Sprayer_C = 'consumables',
    BP_Tool_CorruptionInjector_C = 'consumables',
    BP_Tool_CopingSaw_C = 'consumables',
    BP_Tool_CopingSaw_Separation_C = 'consumables',
    BP_Tool_Blowtorch_C = 'consumables',
}

function M.heldToolOutfit(station)
    if not valid(station) then return nil end
    local ok, key, toolId = pcall(function()
        local sid = station:GetAddress()
        local handling = (handlingStationId == sid and valid(handlingCompCache)) and handlingCompCache or nil
        if not handling then
            if not valid(toolHandlingClsCache) then
                toolHandlingClsCache = StaticFindObject('/Script/GCMC.ToolHandlingComponent')
            end
            if not valid(toolHandlingClsCache) then return nil end
            handling = station:GetComponentByClass(toolHandlingClsCache)
            if not valid(handling) then return nil end
            handlingStationId, handlingCompCache = sid, handling
        end
        local tool = handling:GetHeldTool()
        if not valid(tool) then
            heldToolAddrCache, heldToolOutfitCache = nil, nil
            return nil
        end
        local tid = tool:GetAddress()
        if tid == heldToolAddrCache then
            if heldToolOutfitCache then return heldToolOutfitCache, tid end
            return nil
        end
        local outfit = TOOL_OUTFITS[tool:GetFullName():match('^([^%s]+) ')]
        heldToolAddrCache, heldToolOutfitCache = tid, outfit or false
        if outfit then return outfit, tid end
    end)
    if ok then return key, toolId end
    return nil
end

local function applyFunction(f, player)
    local name = assignment[f.key]
    if not name then return end
    local ok, err, changed = M.apply(name, player)
    if not ok then
        logFn(f.label .. '自动切换失败：' .. tostring(err))
        if promptEnabled then showNotice(player, f.label .. '切换失败：' .. tostring(err)) end
    elseif changed then
        logFn('已自动切换' .. f.label .. '：' .. name)
        if promptEnabled then showNotice(player, '已切换：' .. name) end
    end
end

local FACET_FUNC = FUNCTIONS[3]
local FACET_BEGIN_SESSION = '/Script/GCMC.FacetFlowComponent:BeginSession'
local FACET_PREPARE_MOTION = '/Script/GCMC.FacetCutTimingLibrary:PrepareAdaptiveFacetMotion'
local facetHooked = false
local facetHookPlayer = nil

-- 刻面台点击「开始切割」时，蓝图在同一帧内同步调用 InitFacetFlow(BeginSession) 与 SetFacetState(ReadyToMoveGem)
-- 并立即读取 FacetPerfectExpansion / 速度等角色属性计算第 1 刀区间。
-- 仅靠 16ms 轮询 pawn.State 会晚一帧导致第 1 刀吃不到刻面套装；
-- 挂接 C++ Native 前置钩子可在 BeginSession / PrepareAdaptiveFacetMotion 执行前同步换装。
function M.ensureFacetHook(player)
    if valid(player) then facetHookPlayer = player end
    if facetHooked then return true end
    if type(RegisterHook) ~= 'function' or type(StaticFindObject) ~= 'function' then return false end
    local function preFacetStart()
        if not enabled or active.facet then return end
        if not assignment.facet or not valid(facetHookPlayer) then return end
        active.facet = true
        applyFunction(FACET_FUNC, facetHookPlayer)
    end
    local hooked = false
    for _, path in ipairs({ FACET_BEGIN_SESSION, FACET_PREPARE_MOTION }) do
        local fn = StaticFindObject(path)
        if valid(fn) then
            local ok = pcall(RegisterHook, path, preFacetStart)
            if ok then hooked = true end
        end
    end
    if hooked then facetHooked = true end
    return facetHooked
end

-- 工具以实例地址触发，其他场景以布尔值触发；信号消失后允许再次切换。
function M.observe(signals, player)
    signals = type(signals) == 'table' and signals or {}
    if restorePanel and os.clock() >= restoreAt then
        local panel = restorePanel
        restorePanel, restoreAt = nil, 0
        if valid(panel) then pcall(function() panel:PageSelected(false) end) end
    end
    if not enabled then return end
    local pickup = signals.workbenchPickup
    local pickedUp = pickup and pickup ~= active.workbenchPickup
    active.workbenchPickup = pickup
    for _, f in ipairs(FUNCTIONS) do
        local on = signals[f.key] or false
        local trigger = on and on ~= active[f.key]
        active[f.key] = on
        if f.key == 'workbench' then
            trigger = pickedUp or (trigger and not signals.consumables)
        end
        if trigger then
            applyFunction(f, player)
        end
    end
end

function M._resetForTest()
    presetNames, presetRows = {}, {}
    restorePanel, restoreAt = nil, 0
    nextGoOutFind, nextAuctionFind = 0, 0
    goOutCache, auctionCache = nil, nil
    goOutHooked, goOutHookChecked = false, false
    facetHooked, facetHookPlayer = false, nil
    subLibCache, subClsCache, subInstanceCache = nil, nil, nil
    toolHandlingClsCache, handlingStationId, handlingCompCache = nil, nil, nil
    heldToolAddrCache, heldToolOutfitCache = nil, nil
    active = {}
end

return M
