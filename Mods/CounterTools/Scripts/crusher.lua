-- 破碎机辅助：睡前自动启动破碎任务、彻底粉碎开关记忆、操作页配置持久化
local M = {}

local BED_SLEEP_FN   = '/Game/AGCMC/WorkPawns/Bed/BP_Bed.BP_Bed_C:OnSleepProceedingEvent'
local CRUSHER_RST_FN = '/Game/AGCMC/WorkPawns/OreCrusher/BP_OreCrusher.BP_OreCrusher_C:ResetCrusher'
local PULV_TOGGLE_FN = '/Game/AGCMC/WorkPawns/OreCrusher/WBP_OreCrusher.WBP_OreCrusher_C:BndEvt__WBP_OreCrusher_PulverizeToggle_1_K2Node_ComponentBoundEvent_6_OnToggled__DelegateSignature'

local autoSleep = false
local keepPulverize = false
local position = nil

local cachedCrusher = nil
local lastCrusherId = nil
local lastState = nil
local appliedForCrusherId = nil
local manualOffThisBatch = false
local applyingPulverize = false
local needReapply = false

local autoStartedWaiting = false
local autoStartedAt = 0
local nextStepCheck = 0

local hookedBed = false
local hookedReset = false
local hookedToggle = false
local nextHookTry = 0
local inDestroyWidgetId = nil
local inDestroySupported = nil

local logFn = function(msg) print('[CounterTools] ' .. tostring(msg) .. '\n') end

local function valid(o) return o and o:IsValid() end
local function addr(o) return valid(o) and o:GetAddress() or nil end

local function positionText(pos)
    if type(pos) ~= 'table' or type(pos.x) ~= 'number' or type(pos.y) ~= 'number' then return 'nil' end
    return ('{ x = %.8f, y = %.8f }'):format(pos.x, pos.y)
end

function M.setLogger(fn)
    if type(fn) == 'function' then logFn = fn end
end

function M.load(cfg)
    cfg = type(cfg) == 'table' and cfg or {}
    autoSleep = cfg.crusherAutoSleep == true
    keepPulverize = cfg.crusherKeepPulverize == true
    local p = cfg.crusherPosition
    if type(p) == 'table' and type(p.x) == 'number' and type(p.y) == 'number'
        and p.x == p.x and p.y == p.y then
        position = { x = p.x, y = p.y }
    else
        position = nil
    end
end

function M.settings()
    return ('crusherAutoSleep = %s, crusherKeepPulverize = %s, crusherPosition = %s'):format(
        tostring(autoSleep), tostring(keepPulverize), positionText(position))
end

function M.getAutoSleep() return autoSleep end
function M.setAutoSleep(on) autoSleep = on and true or false end

function M.getKeepPulverize() return keepPulverize end

function M.getPosition() return position end
function M.setPosition(pos)
    if type(pos) == 'table' and type(pos.x) == 'number' and type(pos.y) == 'number'
        and pos.x == pos.x and pos.y == pos.y then
        position = { x = pos.x, y = pos.y }
    end
end

local function crusherState(crusher)
    if not valid(crusher) then return nil end
    local ok, st = pcall(function() return tonumber(crusher.CrusherState) end)
    return ok and st or nil
end

local function hasPendingOres(crusher)
    if not valid(crusher) then return false, 0 end
    local ok, has, count = pcall(function()
        local list = crusher.PendingOres
        if list ~= nil then
            local n = 0
            for i = 1, #list do
                if valid(list[i]) then n = n + 1 end
            end
            return n > 0, n
        end
        local guids = crusher.PendingOreGUIDs
        if guids ~= nil and #guids > 0 then
            return true, #guids
        end
        local w = tonumber(crusher.CurrentWeightGrams)
        return (w ~= nil and w > 0), (w ~= nil and w > 0) and 1 or 0
    end)
    if ok then return has == true, count or 0 end
    return false, 0
end

local function canPulverize(crusher)
    if not valid(crusher) then return false end
    if crusherState(crusher) ~= 0 then return false end
    local ok, maxH = pcall(function() return crusher.MaxPulverizeHardness end)
    if ok and type(maxH) == 'number' and maxH <= 0 then return false end
    return true
end

local function readPulverizeToggle(crusher)
    if not valid(crusher) then return nil, false end
    local ok, isOn, known = pcall(function()
        local w = crusher.WBP_OreCrusher
        if valid(w) and valid(w.PulverizeToggle_1) then
            return w.PulverizeToggle_1.IsOn == true, true
        end
        return nil, false
    end)
    if ok then return isOn, known end
    return nil, false
end

local function applyPulverize(crusher, force)
    if not keepPulverize or not canPulverize(crusher) then return false end
    if not force and manualOffThisBatch then return false end
    local isOn, known = readPulverizeToggle(crusher)
    if known and isOn then
        appliedForCrusherId = addr(crusher)
        return false
    end
    applyingPulverize = true
    local ok, err = pcall(function()
        crusher:SetBatchPulverizing(true, 0)
        if crusher.RefreshCrusherUI then crusher:RefreshCrusherUI() end
    end)
    applyingPulverize = false
    if not ok then
        logFn('彻底粉碎开关记忆应用失败：' .. tostring(err))
        return false
    end
    appliedForCrusherId = addr(crusher)
    return true
end

function M.setKeepPulverize(on)
    keepPulverize = on and true or false
    if keepPulverize then
        manualOffThisBatch = false
        appliedForCrusherId = nil
        if valid(cachedCrusher) and crusherState(cachedCrusher) == 0 then
            applyPulverize(cachedCrusher, true)
        end
    else
        manualOffThisBatch = false
        needReapply = false
    end
end

function M.isPageVisible(crusher)
    if not valid(crusher) then return false end
    local ok, vis = pcall(function()
        local w = crusher.WBP_OreCrusher
        if not valid(w) then return false end
        local wid = addr(w)
        if wid ~= inDestroyWidgetId then
            inDestroyWidgetId = wid
            inDestroySupported = nil
        end
        if inDestroySupported ~= false then
            local okD, raw = pcall(function() return w.InDestroy end)
            if okD and type(raw) == 'boolean' then
                inDestroySupported = true
                if raw then return false end
            else
                inDestroySupported = false
            end
        end
        if w.IsInViewport and not w:IsInViewport() then return false end
        return w:IsVisible() == true
    end)
    return ok and vis == true
end

function M.observe(crusher)
    if not valid(crusher) then return end
    local cid = addr(crusher)
    cachedCrusher = crusher
    if cid ~= lastCrusherId then
        lastCrusherId = cid
        lastState = nil
        appliedForCrusherId = nil
        manualOffThisBatch = false
    end
    local st = crusherState(crusher)
    if st ~= nil then
        if st ~= 0 then
            manualOffThisBatch = false
            appliedForCrusherId = nil
        elseif lastState ~= nil and lastState ~= 0 then
            manualOffThisBatch = false
            appliedForCrusherId = nil
        end
        lastState = st
    end
    if keepPulverize and st == 0 and not manualOffThisBatch then
        local isOn, known = readPulverizeToggle(crusher)
        if appliedForCrusherId ~= cid or (known and not isOn) then
            applyPulverize(crusher, false)
        end
    end
end

function M.onResetCrusher(crusher)
    if valid(crusher) then
        cachedCrusher = crusher
        lastCrusherId = addr(crusher)
    end
    manualOffThisBatch = false
    appliedForCrusherId = nil
    lastState = 0
    if keepPulverize then
        needReapply = true
        nextStepCheck = 0
    end
end

function M.onNativePulverizeToggled(isOn)
    if applyingPulverize then return end
    if isOn == false then
        if keepPulverize then manualOffThisBatch = true end
    elseif isOn == true then
        manualOffThisBatch = false
    end
end

function M.onSleepProceeding()
    if not autoSleep then return false end
    local c = valid(cachedCrusher) and cachedCrusher or nil
    if not c and type(FindFirstOf) == 'function' then
        local okF, found = pcall(FindFirstOf, 'BP_OreCrusher_C')
        if okF and valid(found) then
            c = found
            cachedCrusher = found
            lastCrusherId = addr(found)
        end
    end
    if not valid(c) then return false end
    if crusherState(c) ~= 0 then return false end
    local hasOres, count = hasPendingOres(c)
    if not hasOres then return false end

    local pulvApplied = false
    if keepPulverize and not manualOffThisBatch and canPulverize(c) then
        applyPulverize(c, true)
        pulvApplied = true
    end
    local okStart, err = pcall(function()
        local fn = c['On_Click开始粉碎_Event']
        assert(fn ~= nil, '未找到 On_Click开始粉碎_Event')
        fn(c)
    end)
    if not okStart then
        logFn('睡前自动启动破碎机失败：' .. tostring(err))
        return false
    end
    manualOffThisBatch = false
    appliedForCrusherId = nil
    lastState = crusherState(c) or 1
    autoStartedWaiting = true
    autoStartedAt = os.clock()
    nextStepCheck = 0
    logFn(('睡前自动启动破碎机：已启动（%d 块矿石%s）'):format(count, pulvApplied and ' · 彻底粉碎' or ''))
    return true
end

function M.tryAttach(now)
    if hookedBed and hookedReset and hookedToggle then return true end
    now = now or os.clock()
    if now < nextHookTry then return false end
    nextHookTry = now + 1.0
    if type(StaticFindObject) ~= 'function' or type(RegisterHook) ~= 'function' then return false end

    if not hookedBed and valid(StaticFindObject(BED_SLEEP_FN)) then
        local ok = pcall(RegisterHook, BED_SLEEP_FN, function()
            pcall(M.onSleepProceeding)
        end)
        if ok then
            hookedBed = true
            logFn('破碎机睡前自动启动钩子已挂接')
        end
    end
    if not hookedReset and valid(StaticFindObject(CRUSHER_RST_FN)) then
        local ok = pcall(RegisterHook, CRUSHER_RST_FN, function(selfP)
            local c = selfP and selfP:get()
            pcall(M.onResetCrusher, c)
        end)
        if ok then
            hookedReset = true
            logFn('破碎机重置钩子已挂接')
        end
    end
    if not hookedToggle and valid(StaticFindObject(PULV_TOGGLE_FN)) then
        local ok = pcall(RegisterHook, PULV_TOGGLE_FN, function(_, isOnP)
            local isOn = nil
            pcall(function() isOn = isOnP and isOnP:get() end)
            pcall(M.onNativePulverizeToggled, isOn)
        end)
        if ok then
            hookedToggle = true
        end
    end
    return hookedBed and hookedReset and hookedToggle
end

function M.isBusy()
    return needReapply or autoStartedWaiting
end

function M.step(now)
    if not needReapply and not autoStartedWaiting then return end
    now = now or os.clock()
    if needReapply then
        needReapply = false
        if keepPulverize and valid(cachedCrusher) and crusherState(cachedCrusher) == 0 then
            applyPulverize(cachedCrusher, true)
        end
    end
    if autoStartedWaiting and now >= nextStepCheck then
        nextStepCheck = now + 0.25
        if not valid(cachedCrusher) or (now - autoStartedAt) > 20.0 then
            autoStartedWaiting = false
            return
        end
        local st = crusherState(cachedCrusher)
        if st ~= 1 then
            autoStartedWaiting = false
            return
        end
        local hasOres = hasPendingOres(cachedCrusher)
        if not hasOres then
            pcall(function()
                if cachedCrusher.UpdateProcessingState then
                    cachedCrusher:UpdateProcessingState()
                end
            end)
            if crusherState(cachedCrusher) ~= 1 then
                autoStartedWaiting = false
                logFn('睡前自动启动破碎机：次日结算已完成')
            end
        end
    end
end

function M.getViewModel()
    return {
        autoSleep = autoSleep,
        keepPulverize = keepPulverize,
        position = position,
    }
end

function M._resetForTest()
    autoSleep = false
    keepPulverize = false
    position = nil
    cachedCrusher = nil
    lastCrusherId = nil
    lastState = nil
    appliedForCrusherId = nil
    manualOffThisBatch = false
    applyingPulverize = false
    needReapply = false
    autoStartedWaiting = false
    autoStartedAt = 0
    nextStepCheck = 0
    hookedBed = false
    hookedReset = false
    hookedToggle = false
    nextHookTry = 0
    inDestroyWidgetId = nil
    inDestroySupported = nil
end

return M
