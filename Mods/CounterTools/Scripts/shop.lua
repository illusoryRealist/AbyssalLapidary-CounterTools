local M = {}
local DATA = 'Data_17_B034672D4F65A1A6CEF7DFB95097F2B0'
local NUM = 'Num_18_9A541F8F48D46343BB1898BF747E488D'
local MONEY = 'CurrencyType_23_92DC694D4BF0E277528954BA4CB421DA'
local AFTER = '/Game/AGCMC/WorkPawns/ReceptionTable/BP_ReceptionTable.BP_ReceptionTable_C:AfterPurchase'
local ROW_CLICK = '/Game/AGCMC/CharacterAndItem/Pages/WBP_CharacterPage_Inventory.WBP_CharacterPage_Inventory_C:ItemLine_ClickByGuid'
local alwaysMax = false
local shop, attached, pageHook, pageHookReady, save, lastError

local function valid(o) return o and o:IsValid() end
local function id(o) return valid(o) and o:GetAddress() or nil end
local function key(o) return o:GetFName():ToString() end

local ksl
local function nativeName(obj)
    local ok, native = pcall(function()
        if not valid(ksl) then
            local lib = StaticFindObject('/Script/Engine.Default__KismetSystemLibrary')
            if not lib or not lib:IsValid() then return nil end
            ksl = lib
        end
        local text = ksl:GetDisplayName(obj)
        return text and text:ToString() or nil
    end)
    if ok and type(native) == 'string' and native ~= '' and native ~= key(obj) then return native end
    return nil
end

local function itemName(s, item)
    local native = nativeName(item)
    if native then return native end
    local ok, text = pcall(function() return s.page.Text_ItemName:GetText():ToString() end)
    if ok and type(text) == 'string' and text ~= '' and text ~= key(item) then return text end
    return '该商品'
end

function M.load(cfg)
    alwaysMax = cfg.shopAlwaysMax == true
end

function M.settings()
    return ('shopAlwaysMax = %s'):format(tostring(alwaysMax))
end

local function balance(s, currency)
    local out = {}
    s.inventory:GetCurrencyAmount(currency, out)
    return assert(out.Value, '无法读取余额')
end

local function price(s)
    local out = {}
    s.desk:GetCurrentItemBuyUnitPrice(out)
    assert(out.UnitPrice and out.UnitPrice >= 0, '无法读取单价')
    return out.UnitPrice
end

local function afterPurchase(selfP, num)
    local s = shop
    if not s or id(selfP:get()) ~= id(s.desk) or s.page.WindowState ~= 2 then return end
    local item, n = s.desk.PurchasedMerchantItem, num:get()
    if not valid(item) or n <= 0 then return end
    s.receipt = {item=id(item), n=n}
end

local function current(s)
    local items = s.page['Item Array']
    if not items then return end
    local selected = s.page.ItemLineIndex_Selected
    if type(selected) ~= 'number' or selected < 0 or selected >= #items then return end
    local data = items[selected+1]
    local item = data and data[DATA]
    if not valid(item) then return end
    local money = data[MONEY]
    local okPrice, unit = pcall(price, s)
    local okMoney, moneyName = pcall(key, money)
    return {
        item=id(item),
        object=item,
        asset=key(item),
        stock=tonumber(data[NUM]) or 0,
        currency=money,
        money=id(money),
        moneyName=(valid(money) and okMoney) and moneyName or nil,
        name=itemName(s, item),
        unit=okPrice and unit or nil,
    }
end

-- 原版列表点击使用从 0 开始的源索引，而非排序后的显示行号。
local function selectRow(s, row)
    local items = s.page['Item Array']
    local index
    for i=1,#items do
        if id(items[i][DATA]) == row.item then index=i-1; break end
    end
    assert(index, '商品已下架')
    s.page:ItemLine_Click(index)
    local data = s.desk.CurrentItemData
    assert(id(data[DATA]) == row.item and data[NUM] == row.stock and id(data[MONEY]) == row.money, '商品或库存已变化')
    return price(s)
end

local function purchase(s, row)
    assert(selectRow(s, row) == row.unit, '单价已变化')
    assert(not valid(s.page.WBP_NumControl), '原版数量框尚未关闭')
    local before = balance(s, row.currency)
    assert(before >= row.unit * row.n, '余额不足')
    s.receipt = nil
    -- 仅剩一件时 TryPurchase 会直接结算；多件时第一次只打开数量框。
    s.desk:TryPurchase()
    if row.stock > 1 then
        local control = s.page.WBP_NumControl
        assert(valid(control) and not s.receipt, '未打开数量框')
        local slider = control.Slider_210
        slider:SetValue(row.n)
        s.page:UpdateNumControl()
        assert(math.floor(slider:GetValue() + 0.5) == row.n and id(s.desk.CurrentItemData[DATA]) == row.item, '数量或商品已变化')
        s.desk:TryPurchase()
    end
    assert(s.receipt and s.receipt.item == row.item and s.receipt.n == row.n, '未收到购买回执')
    assert(balance(s, row.currency) == before - row.unit * row.n, '实际扣款与预览不符')
end

local function view(desk, player, who)
    if not valid(desk) or not valid(player) or player.InPauseMenu or not player.ViewingCharacterWindow or not valid(who) then return end
    local name = key(who)
    if name ~= 'ItemMerchant_Tea' and name ~= 'ItemMerchant_HardwareStore' then return end
    local win = desk['WBP Character Window']
    if not valid(win) or not win:IsInViewport() or id(player.WBP_CharacterWindow) ~= id(win) then return end
    local page = win.Page_Inventory
    if valid(page) and page.WindowState == 2 and page['Override Item Array'] and not page.InventoryPreviewClosed then
        return page, name..':'
    end
end

local function selectedItemId(s)
    local items = s.page and s.page['Item Array']
    local selected = s.page and s.page.ItemLineIndex_Selected
    if not items or type(selected) ~= 'number' or selected < 0 or selected >= #items then return nil end
    local data = items[selected+1]
    return data and id(data[DATA]) or nil
end

local function restoreSelection(s, itemId)
    if not itemId then return end
    local items = s.page and s.page['Item Array']
    if not items then return end
    for i=1,#items do
        local data = items[i]
        if data and id(data[DATA]) == itemId then
            pcall(function() s.page:ItemLine_Click(i-1) end)
            return
        end
    end
end

local function setMessage(s, msg, tone)
    s.message = msg
    s.messageTone = msg and (tone or 'status') or nil
end

local function viewModel(s)
    local vm = {screen='main', alwaysMax=alwaysMax}
    if s.paying then
        vm.paying = true
        vm.statusText = ('正在购买 %d/%d...'):format(s.paying.done, #s.paying.rows)
        vm.statusTone = 'status'
    elseif type(s.message) == 'string' and s.message ~= '' then
        vm.statusText = s.message
        vm.statusTone = s.messageTone or 'status'
    end
    return vm
end

local function buy(s, cur)
    if not cur or not cur.item or cur.stock <= 0 then
        setMessage(s, '请先在左侧选择在售商品', 'warn')
        return false
    end
    if cur.unit == nil then
        setMessage(s, '无法读取当前商品单价', 'warn')
        return false
    end
    if not valid(cur.currency) then
        setMessage(s, '无法读取当前商品币种', 'warn')
        return false
    end
    local row = {
        item=cur.item, stock=cur.stock, n=cur.stock,
        currency=cur.currency, money=cur.money, moneyName=cur.moneyName, asset=cur.asset,
        unit=cur.unit, name=cur.name,
    }
    s.receipt = nil
    local ok, err = pcall(purchase, s, row)
    if ok then
        local okBal, after = pcall(balance, s, row.currency)
        local cost = row.unit * row.n
        local tail = ('%d → 余额 %s'):format(cost, okBal and tostring(after) or '?')
        setMessage(s, ('已购买 %s ×%d · %s'):format(row.name, row.n, tail), 'ok')
        print(('[CounterTools] 商人购买：%s ×%d · %s\n'):format(row.name, row.n, tail))
        lastError = nil
        return true
    else
        local text = tostring(err)
        if text ~= lastError then
            print('[CounterTools] 商人购买失败：' .. text .. '\n')
            lastError = text
        end
        local reason = (text:match('[^:]+$') or text):gsub('^%s+', '')
        setMessage(s, '购买失败：' .. reason, 'warn')
        return false
    end
end

local function planRow(s, item, currency, n, stock)
    local okPrice, unit = pcall(price, s)
    local okMoney, moneyName = pcall(key, currency)
    return {
        item=id(item),
        stock=stock,
        n=n,
        currency=currency,
        money=id(currency),
        moneyName=(valid(currency) and okMoney) and moneyName or nil,
        asset=key(item),
        unit=okPrice and unit or nil,
        name=itemName(s, item),
    }
end

local function buildPlan(s)
    local items = s.page['Item Array']
    if not items then
        print('[CounterTools] 商人批量购买：没有可购买的商品（未读取到商品列表）\n')
        return {}
    end
    local original = selectedItemId(s)
    -- 原版点击会重建 Item Array，先把列表字段读成 Lua 值，避免引用旧数组元素。
    local entries = {}
    for i=1,#items do
        local data = items[i]
        local item = data and data[DATA]
        if valid(item) then
            entries[#entries+1] = {
                index=i-1, item=item,
                stock=tonumber(data[NUM]) or 0,
                currency=data[MONEY],
            }
        end
    end
    local rows, stocked, selectFail, priceFail = {}, 0, 0, 0
    local firstError
    for _, e in ipairs(entries) do
        if e.stock > 0 then
            stocked = stocked + 1
            local ok, err = pcall(function() s.page:ItemLine_Click(e.index) end)
            if ok then
                local row = planRow(s, e.item, e.currency, e.stock, e.stock)
                if row.unit ~= nil and valid(row.currency) then
                    rows[#rows+1] = row
                else
                    priceFail = priceFail + 1
                    firstError = firstError or ('缺少单价或币种：'..key(e.item))
                end
            else
                selectFail = selectFail + 1
                firstError = firstError or tostring(err)
            end
        end
    end
    restoreSelection(s, original)
    if #rows == 0 then
        print(('[CounterTools] 商人批量购买：没有可购买的商品（列表 %d 项，有库存 %d 项，选择失败 %d 项，价格失败 %d 项%s）\n'):format(
            #entries, stocked, selectFail, priceFail, firstError and ('，'..firstError) or ''))
    end
    return rows
end

local function totalsFor(s, rows)
    local order, by = {}, {}
    for _, row in ipairs(rows) do
        local moneyId = id(row.currency)
        if moneyId then
            local e = by[moneyId]
            if not e then
                e = {currency=row.currency, name=nativeName(row.currency) or '', cost=0}
                by[moneyId] = e
                order[#order+1] = e
            end
            e.cost = e.cost + row.unit * row.n
        end
    end
    if #order == 0 then return {enough=false, text='无有效币种', unreadable=true} end
    local enough, unreadable, parts = true, false, {}
    for _, e in ipairs(order) do
        local ok, bal = pcall(balance, s, e.currency)
        if not ok or type(bal) ~= 'number' then
            unreadable, enough = true, false
        elseif bal < e.cost then
            enough = false
        end
        parts[#parts+1] = e.name ~= '' and ('%d %s'):format(e.cost, e.name) or tostring(e.cost)
    end
    return {enough=enough, text='需要 '..table.concat(parts, '；'), unreadable=unreadable}
end

local function confirmViewModel(s)
    local p = s.confirmPlan
    if not p then s.screen = 'main'; return end
    local text = p.totals.text
    if not p.totals.enough then
        if p.totals.unreadable then
            text = text == '无有效币种' and text or (text .. '（无法读取余额）')
        else
            text = text .. '（余额不足）'
        end
    end
    return {
        screen='confirm',
        confirmText=text,
        confirmCanPay=p.totals.enough and true or false,
    }
end

local function startConfirm(s)
    local rows = buildPlan(s)
    if #rows == 0 then
        setMessage(s, '当前没有可购买的商品', 'warn')
        return
    end
    s.confirmPlan = {rows=rows, totals=totalsFor(s, rows)}
    s.screen = 'confirm'
    setMessage(s, nil)
end

local function addSpent(job, row)
    local moneyId = id(row.currency)
    if not moneyId then return end
    local e = job.byMoney[moneyId]
    if not e then
        e = {currency=row.currency, moneyName=row.moneyName or '?', cost=0}
        job.byMoney[moneyId] = e
        job.order[#job.order+1] = e
    end
    e.cost = e.cost + row.unit * row.n
end

local function spentText(s, job)
    local parts = {}
    for _, e in ipairs(job.order) do
        local ok, bal = pcall(balance, s, e.currency)
        parts[#parts+1] = ('%s %d → 余额 %s'):format(e.moneyName, e.cost, ok and tostring(bal) or '?')
    end
    return table.concat(parts, '；')
end

local function startPaying(s)
    local plan = s.confirmPlan
    s.confirmPlan = nil
    setMessage(s, nil)
    if not plan or #plan.rows == 0 then
        s.screen = 'main'
        return
    end
    s.paying = {
        rows=plan.rows, next=1, done=0, byMoney={}, order={},
        restore=selectedItemId(s),
    }
    s.screen = 'main'
end

local function stepPaying(s)
    local job = s.paying
    local row = job.rows[job.next]
    if not row then
        s.paying = nil
        restoreSelection(s, job.restore)
        return true
    end
    s.receipt = nil
    local ok, err = pcall(purchase, s, row)
    if ok then
        addSpent(job, row)
        job.next = job.next + 1
        job.done = job.done + 1
        if job.next > #job.rows then
            s.paying = nil
            restoreSelection(s, job.restore)
            local tail = spentText(s, job)
            setMessage(s, ('已购买 %d 种商品 · %s'):format(job.done, tail), 'ok')
            print(('[CounterTools] 商人批量购买：%d 种 · %s\n'):format(job.done, tail))
            lastError = nil
            return true
        end
        return false
    end
    s.paying = nil
    restoreSelection(s, job.restore)
    local text = tostring(err)
    if text ~= lastError then
        print(('[CounterTools] 商人批量购买失败（已完成 %d 种）：%s\n'):format(job.done, text))
        lastError = text
    end
    local reason = (text:match('[^:]+$') or text):gsub('^%s+', '')
    setMessage(s, job.done > 0 and ('已购买 %d 种，随后失败：%s'):format(job.done, reason) or ('购买失败：' .. reason), 'warn')
    return true
end

local function handleAction(s, cur, action)
    if s.screen == 'confirm' then
        if action == 'confirmCancel' then
            s.confirmPlan = nil
            s.screen = 'main'
            setMessage(s, nil)
        elseif action == 'confirmPay' then
            local plan = s.confirmPlan
            if not plan then
                s.screen = 'main'
            elseif not plan.totals.enough then
                setMessage(s, plan.totals.unreadable and '无法读取余额，无法确认购买' or '余额不足，无法确认购买', 'warn')
            else
                startPaying(s)
            end
        end
        return
    end
    if action == 'alwaysMaxOn' then
        alwaysMax = true
        setMessage(s, nil)
        save()
    elseif action == 'alwaysMaxOff' then
        alwaysMax = false
        setMessage(s, nil)
        save()
    elseif action == 'buyAll' then
        startConfirm(s)
    end
end

local function update(desk, player, who, saveSettings)
    local page, prefix = view(desk, player, who)
    if shop and (not page or id(shop.page) ~= id(page) or shop.prefix ~= prefix or id(shop.desk) ~= id(desk)) then
        shop = nil
    end
    if not page then return end
    if not shop then
        local lib = StaticFindObject('/Script/Engine.Default__SubsystemBlueprintLibrary')
        local cls = StaticFindObject('/Game/AGCMC/CharacterAndItem/BP_CharacterSubsystem.BP_CharacterSubsystem_C')
        local inventory = lib:GetGameInstanceSubsystem(player, cls)
        if not valid(inventory) then return end
        save = saveSettings
        if not attached then
            RegisterHook(AFTER, function(...)
                local ok, err = pcall(afterPurchase, ...)
                if not ok then print('[CounterTools] 购买回执：' .. tostring(err) .. '\n') end
            end)
            attached = true
        end
        if not pageHook then
            local ok, err = pcall(RegisterHook, ROW_CLICK, function(selfP)
                if shop and id(selfP:get()) == id(shop.page) then shop.userClick = true end
            end)
            if ok then
                pageHook, pageHookReady = true, true
            else
                pageHook = false
                print('[CounterTools] 商人购买：商品行点击挂钩失败，最大数量改回按选中变化触发（' .. tostring(err) .. '）\n')
            end
        end
        shop = {desk=desk, page=page, prefix=prefix, inventory=inventory, screen='main'}
    end
    local s = shop
    local action = s.action
    s.action = nil
    if valid(page.WBP_NumControl) then
        return {hidden=true}
    end
    if s.paying then
        local finished = stepPaying(s)
        if not finished then return viewModel(s) end
    end
    local clicked = s.userClick
    s.userClick = false
    local cur = current(s)
    local keyId = cur and cur.item or nil
    local changed = s.initialized and s.currentKey ~= keyId
    if s.currentKey ~= keyId or clicked then
        if s.currentKey ~= keyId then setMessage(s, nil) end
        s.currentKey = keyId
    end
    s.draft = (cur and cur.stock and cur.stock > 0) and cur.stock or nil
    local bought = false
    -- 玩家点行才触发；原版购买后刷新列表自动换选（且会内部调用 ItemLine_Click）不算。
    local trigger = clicked or (changed and not pageHookReady)
    if trigger and s.initialized and alwaysMax and s.screen == 'main' and not s.paying then
        if cur and cur.stock and cur.stock > 0 then
            bought = buy(s, cur)
        end
    end
    s.initialized = true
    if bought then
        local fresh = current(s)
        s.currentKey = fresh and fresh.item or nil
    end
    if action then handleAction(s, cur, action) end
    if s.screen == 'main' and not s.paying and (bought or action) then
        local fresh = current(s)
        if fresh then
            cur = fresh
            s.draft = (cur.stock and cur.stock > 0) and cur.stock or nil
        end
    end
    if s.paying then return viewModel(s) end
    if s.screen == 'confirm' then
        local vm = confirmViewModel(s)
        if vm then return vm end
    end
    return viewModel(s)
end

function M.update(...)
    local ok, vm = pcall(update, ...)
    if ok then lastError = nil; return vm end
    local err = tostring(vm)
    if shop then
        shop.paying = nil
        if err ~= lastError then
            print('[CounterTools] 商人购买失败：' .. err .. '\n')
            lastError = err
        end
        local reason = (err:match('[^:]+$') or err):gsub('^%s+', '')
        setMessage(shop, '操作失败：' .. reason, 'warn')
        local ok2, vm2 = pcall(update, ...)
        if ok2 then return vm2 end
    else
        if err ~= lastError then
            print('[CounterTools] 商人购买失败：' .. err .. '\n')
            lastError = err
        end
    end
end

function M.action(action)
    if shop and type(action) == 'string' and not shop.paying and not shop.action then
        shop.action = action
    end
end

return M
