local Surface = require('surface')
local M = {}

local PATH_WINDOW   = '/Game/AGCMC/UIMisc/WBPs/WBP_GCMCWindow.WBP_GCMCWindow_C'
local PATH_BUTTON   = '/Game/AGCMC/UIMisc/WBPs/WBP_GCMCButton.WBP_GCMCButton_C'
local PATH_TOGGLE   = '/Game/AGCMC/UIMisc/WBPs/WBP_GCMCToggle.WBP_GCMCToggle_C'
local PATH_TEXT     = '/Game/AGCMC/UIMisc/TextStyles/WBP_GCMCText.WBP_GCMCText_C'
local PATH_STYLE_S  = '/Game/AGCMC/UIMisc/TextStyles/TS_Text_S.TS_Text_S'
local PATH_STYLE_SS = '/Game/AGCMC/UIMisc/TextStyles/TS_Text_SS.TS_Text_SS'

local BTN_CLICK_FN = '/Game/AGCMC/UIMisc/WBPs/WBP_GCMCButton.WBP_GCMCButton_C:BndEvt__WBP_Button_Button_K2Node_ComponentBoundEvent_0_OnButtonClickedEvent__DelegateSignature'
local TGL_CLICK_FN = '/Game/AGCMC/UIMisc/WBPs/WBP_GCMCToggle.WBP_GCMCToggle_C:BndEvt__WBP_GCMCToggle_Button_Hit_K2Node_ComponentBoundEvent_0_OnButtonClickedEvent__DelegateSignature'

local COL = {
    gold      = {R=0.96, G=0.81, B=0.42, A=1.0},
    relic     = {R=1.00, G=0.83, B=0.32, A=1.0},
    corrupt   = {R=0.98, G=0.40, B=0.35, A=1.0},
    active    = {R=0.36, G=0.92, B=0.75, A=1.0},
    activeLow = {R=0.62, G=0.74, B=0.80, A=1.0},
    parchment = {R=0.88, G=0.84, B=0.74, A=1.0},
    muted     = {R=0.58, G=0.55, B=0.50, A=1.0},
    status    = {R=0.95, G=0.88, B=0.70, A=1.0},
    ok        = {R=0.40, G=0.92, B=0.74, A=1.0},
}

local function toneColor(tone)
    if tone == 'warn' then return COL.corrupt end
    if tone == 'ok' then return COL.ok end
    if tone == 'muted' then return COL.muted end
    return COL.status
end

local VIS_VISIBLE    = 0
local VIS_COLLAPSED  = 1
local VIS_HIT_INVIS  = 3
local VIS_SELF_INVIS = 4
-- 悬浮矿石文字使用负 ZOrder：始终位于 3D 场景之上，同时低于游戏内全部 ZOrder>=0 的窗口（仓库/菜单/信息卡/图鉴等），能被正常遮挡
local ORE_TAG_ZORDER = -100

local logFn = function(msg) print('[CounterTools] ' .. tostring(msg) .. '\n') end
local btnCallbacks = {}
local tglCallbacks = {}
local hooksReady = false

local counterUI = nil
local workbenchUI = nil
local adornmentUI = nil
local toastUI = nil
local cardUI = nil
local oreTags = {}
local loggedTagDiag = false

local function valid(o) return o and o:IsValid() end
local function addr(o) return valid(o) and o:GetAddress() or nil end

local cachedKSL
-- 使用引擎原生 KismetSystemLibrary:LoadAsset_Blocking，绝不调用 UE4SS LoadAsset（UE 5.7 中会卡死主线程）
local function loadAsset(path)
    local a = StaticFindObject(path)
    if valid(a) then return a end
    if not valid(cachedKSL) then
        cachedKSL = StaticFindObject('/Script/Engine.Default__KismetSystemLibrary')
    end
    local ksl = cachedKSL
    if valid(ksl) and ksl.MakeSoftObjectPath and ksl.Conv_SoftObjPathToSoftObjRef and ksl.LoadAsset_Blocking then
        local ok, loaded = pcall(function()
            local sop = ksl:MakeSoftObjectPath(path)
            local ref = ksl:Conv_SoftObjPathToSoftObjRef(sop)
            return ksl:LoadAsset_Blocking(ref)
        end)
        if ok and valid(loaded) then return loaded end
    end
    return nil
end

local function requireAsset(path)
    local a = loadAsset(path)
    assert(valid(a), '无法加载 UI 资源 ' .. path)
    return a
end

local function spawnWidget(clsPath, outer)
    local gs = requireAsset('/Script/Engine.Default__GameplayStatics')
    local cls = requireAsset(clsPath)
    local obj = gs:SpawnObject(cls, outer)
    assert(valid(obj), '无法创建布局控件 ' .. clsPath)
    return obj
end

local function createUserWidget(ctx, player, path)
    local wbl = requireAsset('/Script/UMG.Default__WidgetBlueprintLibrary')
    local cls = requireAsset(path)
    local w = wbl:Create(ctx, cls, player)
    assert(valid(w), '无法创建界面控件 ' .. path)
    return w
end

local function setTextStyle(w, stylePath)
    local style = loadAsset(stylePath)
    if valid(style) then
        pcall(function()
            w.TextStyle = style
            w:Refresh()
        end)
    end
end

local function setTextColor(w, color)
    if not valid(w) or not color then return end
    local sc = {SpecifiedColor = color, ColorUseRule = 0}
    pcall(function()
        if valid(w.TextBlock) then
            w.TextBlock:SetColorAndOpacity(sc)
        end
    end)
end

local function setText(w, str, color)
    if not valid(w) then return end
    str = tostring(str or '')
    pcall(function()
        local b = w.TextBlock
        if valid(b) and b:GetText():ToString() ~= str then
            b:SetText(FText(str))
        end
    end)
    if color then setTextColor(w, color) end
end

local function makeText(ctx, player, str, stylePath, color)
    local w = createUserWidget(ctx, player, PATH_TEXT)
    w:SetVisibility(VIS_HIT_INVIS)
    if stylePath then setTextStyle(w, stylePath) end
    pcall(function()
        if valid(w.TextBlock) then w.TextBlock:SetAutoWrapText(false) end
    end)
    setText(w, str, color or COL.parchment)
    return w
end

local function addVChild(vbox, child, topPad, bottomPad)
    local slot = vbox:AddChildToVerticalBox(child)
    if valid(slot) and (topPad or bottomPad) then
        pcall(function()
            slot:SetPadding({Left=0, Top=topPad or 0, Right=0, Bottom=bottomPad or 0})
        end)
    end
    return slot
end

local function addHChild(hbox, child, leftPad, rightPad, vAlign)
    local slot = hbox:AddChildToHorizontalBox(child)
    if valid(slot) then
        if leftPad or rightPad then
            pcall(function()
                slot:SetPadding({Left=leftPad or 0, Top=0, Right=rightPad or 0, Bottom=0})
            end)
        end
        if vAlign then
            pcall(function() slot:SetVerticalAlignment(vAlign) end)
        end
    end
    return slot
end

local function setButtonLabel(btn, label)
    if not valid(btn) then return end
    label = tostring(label or '')
    -- UE 5.7 中 FText 为 16 字节，必须通过原生 UFunction 写入，禁止直接赋值 btn.Text
    pcall(function()
        btn.EnableIcon = false
        btn.EnableFrame = true
        if not valid(cachedKSL) then
            cachedKSL = StaticFindObject('/Script/Engine.Default__KismetSystemLibrary')
        end
        local ksl = cachedKSL
        if valid(ksl) and ksl.SetTextPropertyByName then
            ksl:SetTextPropertyByName(btn, FName('Text'), FText(label))
        end
        btn:Refresh()
    end)
    pcall(function()
        local t = btn.DisplayText or btn.WBP_GCMCText
        if valid(t) and valid(t.TextBlock) and t.TextBlock:GetText():ToString() ~= label then
            t.TextBlock:SetText(FText(label))
        end
    end)
end

local function fireButton(rec)
    if not rec or not rec.cb then return end
    local now = os.clock()
    if rec.lastFired and (now - rec.lastFired) < 0.18 then return end
    rec.lastFired = now
    local ok, err = pcall(rec.cb)
    if not ok then logFn('按钮回调异常：' .. tostring(err)) end
end

local function makeButton(ctx, player, outer, label, width, height, onClick)
    local sb = spawnWidget('/Script/UMG.SizeBox', outer)
    pcall(function() sb:SetWidthOverride(width or 90) end)
    pcall(function() sb:SetHeightOverride(height or 30) end)
    pcall(function() sb:SetVisibility(VIS_SELF_INVIS) end)

    local btn = createUserWidget(ctx, player, PATH_BUTTON)
    pcall(function()
        btn.EnableIcon = false
        btn.EnableFrame = true
        btn.EnableSound = true
        btn.AutoHoverAnim = true
        local st = loadAsset(PATH_STYLE_SS) or loadAsset(PATH_STYLE_S)
        if valid(st) then
            btn.OverrideTextStyle = true
            btn.TextStyle = st
        end
    end)
    setButtonLabel(btn, label)
    pcall(function() btn:SetEnable(true) end)
    pcall(function() btn:SetIsEnabled(true) end)
    -- 禁用键盘焦点，防止点击按钮后按空格/回车误触发按钮
    pcall(function() btn.bIsFocusable = false end)
    pcall(function() if valid(btn.Button) then btn.Button.IsFocusable = false end end)
    pcall(function() sb:SetContent(btn) end)

    local a = addr(btn)
    if a and type(onClick) == 'function' then
        btnCallbacks[a] = {widget = btn, cb = onClick, pressed = false, lastFired = -1}
    end
    return sb, btn
end

local function makeToggle(ctx, player, label, initialOn, onChanged)
    local tgl = createUserWidget(ctx, player, PATH_TOGGLE)
    pcall(function() tgl:SetText(FText(label)) end)
    pcall(function() tgl:SetIsOn(initialOn and true or false, false, false) end)
    -- 禁用键盘焦点，防止点击开关后按空格/回车把开关静默翻回关闭
    pcall(function() tgl.bIsFocusable = false end)
    pcall(function() if valid(tgl.Button_Hit) then tgl.Button_Hit.IsFocusable = false end end)
    local rec = {widget = tgl, lastOn = initialOn and true or false, cb = onChanged}
    local a = addr(tgl)
    if a then tglCallbacks[a] = rec end
    return tgl, rec
end

-- 面板拖动与位置：两个面板各自保存归一化坐标，松手时才回调一次 onMove。
local DEFAULT_PANEL_X = 24
local DEFAULT_PANEL_Y = 140
local DRAG_HANDLE_LABEL = '≡'
local DRAG_HANDLE_WIDTH = 24
local LOUPE_LABEL = '放大镜'
local LOUPE_BUSY_LABEL = '取消鉴定'
local LOUPE_BUTTON_WIDTH = 80

local cachedLayoutLib

local function clamp01(v)
    if v < 0 then return 0 end
    if v > 1 then return 1 end
    return v
end

local function parsePosition(pos)
    if type(pos) ~= 'table' then return nil end
    local x, y = pos.x, pos.y
    if type(x) ~= 'number' or type(y) ~= 'number' or x ~= x or y ~= y then return nil end
    return {x = clamp01(x), y = clamp01(y)}
end

local function viewportInfo(ctx)
    if not valid(cachedLayoutLib) then
        cachedLayoutLib = StaticFindObject('/Script/UMG.Default__WidgetLayoutLibrary')
    end
    local ui = cachedLayoutLib
    if not valid(ui) or not ui.GetViewportScale or not ui.GetViewportSize then return end
    local scale = ui:GetViewportScale(ctx)
    local size = ui:GetViewportSize(ctx)
    if scale <= 0 or size.X <= 0 or size.Y <= 0 then return end
    return {ui=ui, width=size.X/scale, height=size.Y/scale}
end

local function panelSpace(ui)
    local vp = viewportInfo(ui.ctx)
    if not vp then return end
    local size = ui.win:GetDesiredSize()
    if size.X <= 0 or size.Y <= 0 then return end
    return {layout=vp.ui, maxX=math.max(0, vp.width-size.X), maxY=math.max(0, vp.height-size.Y)}
end

local function setPanelPosition(ui, x, y)
    if not valid(ui.win) then return end
    if ui.lastX == x and ui.lastY == y then return end
    ui.lastX, ui.lastY = x, y
    pcall(function() ui.win:SetPositionInViewport({X = x, Y = y}, false) end)
end

local function panelPositionFor(ui, space)
    local x, y = ui.defaultX or DEFAULT_PANEL_X, ui.defaultY or DEFAULT_PANEL_Y
    if ui.posNorm then
        x, y = ui.posNorm.x * space.maxX, ui.posNorm.y * space.maxY
    end
    x = math.max(0, math.min(space.maxX, x))
    y = math.max(0, math.min(space.maxY, y))
    return x, y
end

local function pollDragHandle(ui)
    if not ui or not ui.visible or not valid(ui.win) or not valid(ui.handleBtn) then return end
    local inner = ui.handleBtn.Button
    local pressed = valid(inner) and inner:IsPressed()
    local drag = ui.dragging
    if not pressed and not drag then return end
    if not pressed then ui.dragging = nil end
    local space = panelSpace(ui)
    if not space then return end
    -- 鼠标和面板都使用视口逻辑坐标，不再按 DPI 缩放位移。
    local mouse = space.layout:GetMousePositionOnViewport(ui.ctx)
    if not drag then
        ui.dragging = {x=ui.lastX, y=ui.lastY, mouseX=mouse.X, mouseY=mouse.Y}
        return
    end
    local x = math.max(0, math.min(space.maxX, drag.x + (mouse.X-drag.mouseX)))
    local y = math.max(0, math.min(space.maxY, drag.y + (mouse.Y-drag.mouseY)))
    setPanelPosition(ui, x, y)
    if pressed or (x == drag.x and y == drag.y) then return end
    ui.posNorm = {
        x = space.maxX > 0 and x/space.maxX or 0,
        y = space.maxY > 0 and y/space.maxY or 0,
    }
    if ui.handlers.onMove then ui.handlers.onMove(ui.posNorm) end
end

local function syncPanelPosition(ui, vm)
    if ui.dragging then return end
    ui.posNorm = parsePosition(vm.position) or ui.posNorm
    local space = panelSpace(ui)
    if not space then return end
    local x, y = panelPositionFor(ui, space)
    setPanelPosition(ui, x, y)
end

local function syncToolButtons(ui, vm)
    local detect = vm.canInspect ~= false
    local light = vm.canLight ~= false
    if ui.canInspect ~= detect then
        ui.canInspect = detect
        ui.btnInspect:SetIsEnabled(detect)
    end
    if ui.canLight ~= light then
        ui.canLight = light
        ui.btnLight:SetIsEnabled(light)
    end
end

local function syncLoupeButton(ui, vm)
    if not ui or not valid(ui.btnLoupe) then return end
    local busy = vm and vm.loupeBusy and true or false
    if ui.loupeBusy == busy then return end
    ui.loupeBusy = busy
    setButtonLabel(ui.btnLoupe, busy and LOUPE_BUSY_LABEL or LOUPE_LABEL)
    pcall(function() ui.btnLoupe:SetSelected(busy) end)
end

local nextInputPoll = 0
local shopUI, shopPosNorm
local function ensureHooks()
    if hooksReady then return end
    loadAsset(PATH_BUTTON)
    loadAsset(PATH_TOGGLE)
    local btnOk = pcall(function()
        if valid(StaticFindObject(BTN_CLICK_FN)) then
            RegisterHook(BTN_CLICK_FN, function(selfP)
                local w = selfP and selfP:get()
                local rec = btnCallbacks[addr(w)]
                if rec then fireButton(rec) end
            end)
        end
    end)
    local tglOk = pcall(function()
        if valid(StaticFindObject(TGL_CLICK_FN)) then
            RegisterHook(TGL_CLICK_FN, function(selfP)
                local w = selfP and selfP:get()
                local rec = tglCallbacks[addr(w)]
                if rec then nextInputPoll = 0 end
            end)
        end
    end)
    if btnOk or tglOk then
        hooksReady = true
        logFn('面板按钮与开关事件已挂接')
    end
end

function M.pollInputs(busy)
    pollDragHandle(counterUI)
    pollDragHandle(workbenchUI)
    pollDragHandle(shopUI)
    pollDragHandle(adornmentUI)
    -- 连续凿石期间只降频轮询兜底，点击事件和拖动仍每帧响应。
    if busy then
        local now = os.clock()
        if now < nextInputPoll then return end
        nextInputPoll = now + 0.125
    end
    for a, rec in pairs(btnCallbacks) do
        if not rec.panel or rec.panel.visible ~= false then
            if valid(rec.widget) then
                local okP, isPressed = pcall(function()
                    local inner = rec.widget.Button
                    return valid(inner) and inner:IsPressed() or false
                end)
                if okP then
                    if isPressed then
                        rec.pressed = true
                    elseif rec.pressed then
                        rec.pressed = false
                        fireButton(rec)
                    end
                end
            else
                btnCallbacks[a] = nil
            end
        end
    end
    for a, rec in pairs(tglCallbacks) do
        if not rec.panel or rec.panel.visible ~= false then
            if valid(rec.widget) then
                local okVal, cur = pcall(function() return rec.widget.IsOn and true or false end)
                if okVal and cur ~= rec.lastOn then
                    rec.lastOn = cur
                    if rec.cb then
                        local ok, err = pcall(rec.cb, cur)
                        if not ok then logFn('开关回调异常：' .. tostring(err)) end
                    end
                end
            else
                tglCallbacks[a] = nil
            end
        end
    end
end

M.syncToggles = M.pollInputs

local function createToolbarShell(ctx, player, padL, padT, padR, padB, posX, posY, zOrder, vis)
    local win = createUserWidget(ctx, player, PATH_WINDOW)
    pcall(function() win:SetWindowStyle(1) end)
    pcall(function() win.ShowRec = false end)
    pcall(function() win:RefreshWindowStyle() end)
    pcall(function() win.bIsFocusable = false end)
    pcall(function() win:SetVisibility(vis or VIS_VISIBLE) end)

    local root = spawnWidget('/Script/UMG.VerticalBox', win)
    pcall(function() root:SetVisibility(vis == VIS_HIT_INVIS and VIS_HIT_INVIS or VIS_SELF_INVIS) end)
    pcall(function()
        if valid(win.NamedSlot) then
            win.NamedSlot:SetContent(root)
        end
    end)
    pcall(function()
        if valid(win.Border) then
            win.Border:SetPadding({Left=padL or 8, Top=padT or 6, Right=padR or 8, Bottom=padB or 6})
        end
    end)

    win:AddToViewport(zOrder or 500)
    pcall(function() win:SetAnchorsInViewport({Minimum={X=0, Y=0}, Maximum={X=0, Y=0}}) end)
    pcall(function() win:SetAlignmentInViewport({X=0, Y=0}) end)
    if posX and posY then
        win:SetPositionInViewport({X=posX, Y=posY}, false)
    end
    return win, root
end

local function needsToolbar(ui, player)
    return not ui or not valid(ui.win) or ui.playerId ~= addr(player) or not ui.win:IsInViewport()
end

local function destroyToolbar(ui)
    if not ui then return end
    -- 读档后旧控件可能已失效，按注册时保存的引用清理，不再读取旧控件地址。
    for key, rec in pairs(btnCallbacks) do
        if rawequal(rec.widget, ui.btnInspect) or rawequal(rec.widget, ui.btnLight) or rawequal(rec.widget, ui.btnLoupe) then
            btnCallbacks[key] = nil
        end
    end
    for key, rec in pairs(tglCallbacks) do
        if rec == ui.tglPinRec or rec == ui.coatRec or rec == ui.precisionRec or rec == ui.chainRec or rec == ui.drillRec then
            tglCallbacks[key] = nil
        end
    end
    if valid(ui.win) then
        pcall(function() ui.win:RemoveFromParent() end)
    end
end

-- 紧凑单行柜台工具栏（不堆叠表格，避免界面过长）
local function buildCounterUI(ctx, player, handlers, showTags)
    ensureHooks()
    destroyToolbar(counterUI)
    counterUI = nil

    local win, root = createToolbarShell(ctx, player, 8, 5, 10, 5, DEFAULT_PANEL_X, DEFAULT_PANEL_Y, 500, VIS_VISIBLE)

    local bar = spawnWidget('/Script/UMG.HorizontalBox', win)
    pcall(function() bar:SetVisibility(VIS_SELF_INVIS) end)
    local handleBox, handleBtn   = makeButton(ctx, player, win, DRAG_HANDLE_LABEL, DRAG_HANDLE_WIDTH, 30, nil)
    local inspectBox, btnInspect = makeButton(ctx, player, win, '一键检测', 88, 30, handlers.onInspect)
    local lightBox, btnLight     = makeButton(ctx, player, win, '表面照色', 88, 30, handlers.onToggleLight)
    local loupeBox, btnLoupe     = makeButton(ctx, player, win, LOUPE_LABEL, LOUPE_BUTTON_WIDTH, 30, handlers.onLoupe)
    local tglPin, tglPinRec      = makeToggle(ctx, player, '显示悬浮', showTags, handlers.onTogglePin)
    local tglCoat, coatRec       = makeToggle(ctx, player, '显示照色', true, handlers.onToggleCoat)
    addHChild(bar, handleBox, 0, 6, 2)
    addHChild(bar, inspectBox, 0, 6, 2)
    addHChild(bar, lightBox, 0, 8, 2)
    addHChild(bar, loupeBox, 0, 8, 2)
    addHChild(bar, tglPin, 0, 0, 2)
    addHChild(bar, tglCoat, 8, 0, 2)
    addVChild(root, bar, 0, 0)

    local statusText = makeText(ctx, player, '', PATH_STYLE_SS, COL.status)
    pcall(function() statusText:SetVisibility(VIS_COLLAPSED) end)
    addVChild(root, statusText, 4, 0)

    counterUI = {
        win = win,
        root = root,
        ctx = ctx,
        player = player,
        handlers = handlers,
        playerId = addr(player),
        handleBtn = handleBtn,
        btnInspect = btnInspect,
        btnLight = btnLight,
        btnLoupe = btnLoupe,
        tglPin = tglPin,
        tglPinRec = tglPinRec,
        tglCoat = tglCoat,
        coatRec = coatRec,
        statusText = statusText,
        posNorm = nil,
        lastX = DEFAULT_PANEL_X,
        lastY = DEFAULT_PANEL_Y,
        dragging = nil,
        loupeBusy = false,
        visible = true,
    }
    for _, btn in ipairs({btnInspect, btnLight, btnLoupe}) do
        local rec = btnCallbacks[addr(btn)]
        if rec then rec.panel = counterUI end
    end
    tglPinRec.panel, coatRec.panel = counterUI, counterUI
    return counterUI
end

local function formatFlag(val)
    if val == true then return '有' end
    if val == false then return '无' end
    return '?'
end

function M.updateCounter(ctx, player, vm, handlers)
    local showTags = (vm.showTags ~= nil) and (vm.showTags and true or false) or (vm.pinInfo and true or false)
    if needsToolbar(counterUI, player) then
        buildCounterUI(ctx, player, handlers, showTags)
    end
    local ui = counterUI
    ui.ctx, ui.player, ui.handlers = ctx, player, handlers
    if not ui.visible then
        ui.visible = true
        pcall(function() ui.win:SetVisibility(VIS_VISIBLE) end)
    end
    syncPanelPosition(ui, vm)
    syncLoupeButton(ui, vm)
    syncToolButtons(ui, vm)

    local label = vm.lit and '关闭照色' or '表面照色'
    if vm.lightBusy then label = '取消照色' end
    if ui.lightLabel ~= label then
        setButtonLabel(ui.btnLight, label)
        ui.lightLabel = label
    end
    if ui.lit ~= vm.lit then
        ui.lit = vm.lit
        pcall(function() ui.btnLight:SetSelected(vm.lit) end)
        ui.tglCoat:SetVisibility(vm.lit and VIS_VISIBLE or VIS_COLLAPSED)
    end
    if vm.lit and ui.coatRec.lastOn ~= vm.coatOn then
        ui.coatRec.lastOn = vm.coatOn
        ui.tglCoat:SetIsOn(vm.coatOn, false, false)
    end

    if ui.tglPinRec and ui.tglPinRec.lastOn ~= showTags then
        ui.tglPinRec.lastOn = showTags
        pcall(function() ui.tglPin:SetIsOn(showTags, false, false) end)
    end

    local tone = vm.statusTone or 'status'
    if ui.status ~= vm.statusText or ui.statusTone ~= tone then
        ui.status, ui.statusTone = vm.statusText, tone
        if ui.status and ui.status ~= '' then
            setText(ui.statusText, ui.status, toneColor(tone))
            ui.statusText:SetVisibility(VIS_HIT_INVIS)
        else
            ui.statusText:SetVisibility(VIS_COLLAPSED)
        end
    end
end

function M.hideCounter()
    if counterUI and valid(counterUI.win) and counterUI.visible then
        counterUI.dragging = nil
        counterUI.visible = false
        pcall(function() counterUI.win:SetVisibility(VIS_COLLAPSED) end)
    end
end

-- 所有矿石共用三条色带。按线性颜色插值，移动高光时只换颜色，不重排文字。
local function ribbon(stops)
    local colors = {}
    for i,a in ipairs(stops) do
        local b = stops[i % #stops + 1]
        for j=0,9 do
            local t = j/10
            t = t*t*(3-2*t)
            colors[#colors+1] = {ColorUseRule=0, SpecifiedColor={
                R=a[1]+(b[1]-a[1])*t, G=a[2]+(b[2]-a[2])*t, B=a[3]+(b[3]-a[3])*t, A=1}}
        end
    end
    return colors
end

local gold = ribbon({{0.52,0.25,0.034},{0.64,0.34,0.052},{1,0.70,0.21},
                     {0.72,0.39,0.065},{0.54,0.27,0.035},{0.49,0.23,0.029}})
local rust = ribbon({{0.57,0.074,0.032},{0.52,0.056,0.025},{0.58,0.076,0.034},
                     {0.77,0.12,0.049},{1,0.24,0.114},{0.76,0.107,0.039},{0.60,0.077,0.031}})
local prism = ribbon({{0.10,0.96,0.73},{0.11,0.76,1},{0.32,0.46,1},{0.70,0.36,1},
                      {1,0.29,0.65},{1,0.48,0.21},{0.96,0.86,0.20},{0.38,1,0.40}})
local white = {ColorUseRule=0, SpecifiedColor={R=1,G=1,B=1,A=1}}
local shadow = {R=0.009,G=0.006,B=0.004,A=0.94}

local function buildLines(tag, r)
    local lines = spawnWidget('/Script/UMG.VerticalBox',tag.host)
    tag.runs, tag.frame = {}, nil
    local function line(first,rest,value,colors)
        local font = requireAsset(colors and PATH_STYLE_S or PATH_STYLE_SS).FontInfo
        local function block(text,delay)
            local b = spawnWidget('/Script/UMG.TextBlock',lines)
            b:SetFont(font)
            b:SetText(FText(text))
            b:SetShadowColorAndOpacity(shadow)
            b:SetShadowOffset({X=1,Y=1})
            if colors then
                tag.runs[#tag.runs+1] = {block=b, colors=colors, delay=delay}
            else
                b:SetColorAndOpacity(white)
            end
            return b
        end
        local row
        if colors then
            row = spawnWidget('/Script/UMG.HorizontalBox',lines)
            row:AddChildToHorizontalBox(block(first,0))
            row:AddChildToHorizontalBox(block(rest,4))
            row:AddChildToHorizontalBox(block(value,11))
        else
            row = block(first..rest..value)
        end
        lines:AddChildToVerticalBox(row):SetHorizontalAlignment(2)
    end
    if r.stale then line('切割前读数','','') end
    if r.result then
        if r.relic ~= nil then line('遗','物:',r.relic==true and '【有】' or formatFlag(r.relic),r.relic==true and gold) end
        if r.corruption ~= nil then line('腐','化:',r.corruption==true and '【有】' or formatFlag(r.corruption),r.corruption==true and rust) end
        if r.activation then line('活','化:',r.activation,r.activationRatio and r.activationRatio>0 and prism) end
    end
    if r.colors then
        local n = #r.colors
        local text = table.concat(r.colors,'、',1,math.min(n,2))
        line('照','色:',text .. (n>2 and '…' or ''))
    end
    tag.host:SetContent(lines)
    tag.colors,tag.result = r.colors,r.result
    tag.relic,tag.corruption,tag.activation,tag.ratio = r.relic,r.corruption,r.activation,r.activationRatio
    tag.stale = r.stale and true or false
end

function M.animateOreTags(now)
    local frame = math.floor(now*20)
    for _,tag in pairs(oreTags) do
        if tag.visible and #tag.runs>0 and tag.frame~=frame and valid(tag.widget) then
            tag.frame = frame
            for _,run in ipairs(tag.runs) do
                if valid(run.block) then
                    run.block:SetColorAndOpacity(run.colors[(frame-run.delay)%#run.colors+1])
                end
            end
        end
    end
end

local function destroyTag(key)
    local tag = oreTags[key]
    oreTags[key] = nil
    if tag and valid(tag.widget) then
        pcall(function() tag.widget:RemoveFromParent() end)
    end
end

local function ensureOreTag(r, ctx, player, playerId)
    local tag = oreTags[r.key]
    if not tag or not valid(tag.widget) or tag.playerId ~= playerId then
        destroyTag(r.key)
        -- 复用原版文字的透明 SizeBox，每块矿石只向视口添加一个控件。
        local w = createUserWidget(ctx, player, PATH_TEXT)
        tag = {widget=w, host=w.TextBlock:GetParent(), playerId=playerId, visible=true}
        buildLines(tag,r)
        w:SetVisibility(VIS_HIT_INVIS)
        w:AddToViewport(ORE_TAG_ZORDER)
        w:SetAnchorsInViewport({Minimum={X=0,Y=0}, Maximum={X=0,Y=0}})
        w:SetAlignmentInViewport({X=0.5,Y=1})
        oreTags[r.key] = tag
    elseif tag.colors~=r.colors or tag.result~=r.result or tag.relic~=r.relic or tag.corruption~=r.corruption
        or tag.activation~=r.activation or tag.ratio~=r.activationRatio or tag.stale~=(r.stale and true or false) then
        buildLines(tag,r)
    end
    return tag
end

function M.hideOreTags()
    for _, tag in pairs(oreTags) do
        if tag.visible and valid(tag.widget) then
            tag.visible = false
            pcall(function() tag.widget:SetVisibility(VIS_COLLAPSED) end)
        end
    end
end

function M.clearOreTags()
    for k in pairs(oreTags) do
        destroyTag(k)
    end
end

local function readOreTopWorld(world)
    local center, half = Surface.bounds(world)
    if not center then
        local okL, loc = pcall(function() return world:K2_GetActorLocation() end)
        if okL and loc and loc.X then
            return {X = loc.X, Y = loc.Y, Z = loc.Z + 12.0}
        end
        return nil
    end
    return {X = center.X, Y = center.Y, Z = center.Z + math.max(half.Z or 6, 4) + 3.0}
end

-- 任务栏和标签都在 UMG 的逻辑坐标系中定位，避免重复应用 DPI 缩放。
-- bUseUObjectArrayCache=false 时每次 FindAllOf 都会全量遍历 GUObjectArray，必须长周期缓存，禁止每秒扫描！
local taskWidgets, nextTaskSearch, taskScanned = {}, 0, false
local cachedSlateLib, cachedGcmcLib
local function taskRects(ctx)
    local rects = {}
    if not valid(cachedSlateLib) then
        cachedSlateLib = StaticFindObject('/Script/UMG.Default__SlateBlueprintLibrary')
    end
    local slate = cachedSlateLib
    if not valid(slate) or not slate.LocalToViewport then return rects end
    local now = os.clock()
    local needScan = not taskScanned
    if not needScan and now >= nextTaskSearch then
        if #taskWidgets == 0 then
            needScan = true
        else
            for _,w in ipairs(taskWidgets) do
                if not valid(w) then needScan = true; break end
            end
        end
    end
    if needScan then
        taskScanned = true
        nextTaskSearch = now + 20
        taskWidgets = {}
        for _,name in ipairs({'WBP_QuestFocused_C','WBP_QuestContainer_C','WBP_QuestDetail_C','WBP_OreMerchantIndentificationList_C'}) do
            for _,w in ipairs(FindAllOf(name) or {}) do
                if valid(w) then
                    taskWidgets[#taskWidgets+1] = w
                end
            end
        end
    end
    for _,w in ipairs(taskWidgets) do
        if valid(w) and w:IsVisible() then
            local geo = w:GetCachedGeometry()
            local size = slate:GetLocalSize(geo)
            local a,b = {},{}
            slate:LocalToViewport(ctx,geo,{X=0,Y=0},{},a)
            slate:LocalToViewport(ctx,geo,{X=size.X,Y=size.Y},{},b)
            if a.X and b.X and b.X > a.X and b.Y > a.Y then
                rects[#rects+1] = {left=a.X, top=a.Y, right=b.X, bottom=b.Y}
            end
        end
    end
    return rects
end

local function tagLayout(ctx)
    local layout = viewportInfo(ctx)
    if not layout or not layout.ui.ProjectWorldLocationToWidgetPosition then return end
    layout.avoid = taskRects(ctx)
    return layout
end

local function positionTagOnScreen(ctx, player, tag, topWorld, layout)
    local widget = tag.widget
    if layout then
        local screen = {}
        if not layout.ui:ProjectWorldLocationToWidgetPosition(player, topWorld, screen, true) then return false, 'UMG' end
        local size = widget:GetDesiredSize()
        local half, h = math.max(48, size.X*0.5), math.max(60, size.Y)
        local x = math.max(half+5, math.min(layout.width-half-5, screen.X))
        local y = math.max(h+5, math.min(layout.height-5, screen.Y-6))
        for _,r in ipairs(layout.avoid) do
            if x+half > r.left-5 and x-half < r.right+5 and y > r.top-5 and y-h < r.bottom+5 then
                local side = r.right+half+6
                if r.left > layout.width/2 then side = r.left-half-6 end
                if r.bottom+h+6 <= layout.height and math.abs(side-x) > r.bottom+h+6-y then
                    y = r.bottom+h+6
                elseif side+half <= layout.width and side >= half then
                    x = side
                else
                    y = math.max(h+5, r.top-6)
                end
            end
        end
        if not tag.x or math.abs(tag.x-x)>=0.25 or math.abs(tag.y-y)>=0.25 then
            widget:SetPositionInViewport({X=x,Y=y}, false)
            tag.x,tag.y = x,y
        end
        return true, 'UMG'
    end
    if not valid(cachedGcmcLib) then
        cachedGcmcLib = StaticFindObject('/Script/GCMC.Default__GCMCFunctionLibrary')
    end
    local gcmc = cachedGcmcLib
    if valid(gcmc) and gcmc.GetWidgetPositionOnScreenByWorldLocation then
        local avoid = type(CreateInvalidObject) == 'function' and CreateInvalidObject() or nil
        pcall(function() widget:SetVisibility(VIS_HIT_INVIS) end)
        gcmc:GetWidgetPositionOnScreenByWorldLocation(ctx,widget,topWorld,
            {X=0,Y=0,Z=0},{X=96,Y=60},{X=0,Y=-6},true,5.0,avoid,0.0,false)
        -- 原生 C++ 每次调用都会把 Alignment 重置为 {0, 0}，离屏时也会设 Collapsed
        pcall(function() widget:SetAlignmentInViewport({X=0.5,Y=1}) end)
        local okVis, vis = pcall(function() return widget:IsVisible() end)
        if okVis and vis == false then return false, 'GCMC' end
        return true, 'GCMC'
    end
    return false, 'none'
end

function M.updateOreTags(ctx, player, rows)
    local playerId = addr(player)
    if not playerId or not rows or not next(rows) then
        M.hideOreTags()
        return
    end
    local now = os.clock()
    local alive, layout = {}, tagLayout(ctx)
    for _,r in pairs(rows) do
        local world = (r.result or r.colors) and (r.world or (valid(r.view) and r.view) or (valid(r.ore) and r.ore.CurrentVoxelWorld))
        if r.key and valid(world) then
            local topWorld = readOreTopWorld(world)
            if topWorld then
                local tag = ensureOreTag(r,ctx,player,playerId)
                alive[r.key] = true
                local okPos, method = positionTagOnScreen(ctx, player, tag, topWorld, layout)
                if not loggedTagDiag then
                    loggedTagDiag = true
                    logFn(('悬浮文字定位(%s, ok=%s): (%.1f, %.1f, %.1f)'):format(
                        method, tostring(okPos), topWorld.X, topWorld.Y, topWorld.Z))
                end
                if okPos ~= tag.visible then
                    tag.visible,tag.frame = okPos,nil
                    tag.widget:SetVisibility(okPos and VIS_HIT_INVIS or VIS_COLLAPSED)
                end
            end
        end
    end
    for k in pairs(oreTags) do
        if not alive[k] then destroyTag(k) end
    end
    M.animateOreTags(now)
end

-- 紧凑工作台工具栏（检测 + 表面照色 + 显示悬浮 + 显示照色 + 抛光石全抛）
local function buildWorkbenchUI(ctx, player, vm, handlers)
    ensureHooks()
    destroyToolbar(workbenchUI)
    workbenchUI = nil

    -- 两行紧凑布局：操作按钮与显示悬浮在首行；工具开关与显示照色在次行；说明共用状态行。
    local win, root = createToolbarShell(ctx, player, 8, 4, 8, 4, DEFAULT_PANEL_X, DEFAULT_PANEL_Y, 500, VIS_VISIBLE)

    local showTags = (vm.showTags ~= nil) and (vm.showTags and true or false) or (vm.pinInfo and true or false)
    local actionBar = spawnWidget('/Script/UMG.HorizontalBox', win)
    pcall(function() actionBar:SetVisibility(VIS_SELF_INVIS) end)
    local handleBox, handleBtn   = makeButton(ctx, player, win, DRAG_HANDLE_LABEL, DRAG_HANDLE_WIDTH, 30, nil)
    local inspectBox, btnInspect = makeButton(ctx, player, win, '一键检测', 80, 30, handlers.onInspect)
    local lightBox, btnLight     = makeButton(ctx, player, win, '表面照色', 84, 30, handlers.onToggleLight)
    local loupeBox, btnLoupe     = makeButton(ctx, player, win, LOUPE_LABEL, LOUPE_BUTTON_WIDTH, 30, handlers.onLoupe)
    local tglPin, tglPinRec      = makeToggle(ctx, player, '显示悬浮', showTags, handlers.onTogglePin)
    addHChild(actionBar, handleBox, 0, 4, 2)
    addHChild(actionBar, inspectBox, 0, 4, 2)
    addHChild(actionBar, lightBox, 0, 6, 2)
    addHChild(actionBar, loupeBox, 0, 6, 2)
    addHChild(actionBar, tglPin, 0, 0, 2)
    addVChild(root, actionBar, 0, 2)

    local polishBar = spawnWidget('/Script/UMG.HorizontalBox', win)
    pcall(function() polishBar:SetVisibility(VIS_SELF_INVIS) end)
    local tglDrill, drillRec = makeToggle(ctx, player, '手钻精密操作', vm.drillEnabled, handlers.onToggleDrill)
    local tglPrecision, precisionRec = makeToggle(ctx, player, '精密小凿自动停止', vm.precisionEnabled, handlers.onTogglePrecision)
    local tglChain, chainRec = makeToggle(ctx, player, '同矿续凿', vm.precisionChainEnabled, handlers.onTogglePrecisionChain)
    local tglCoat, coatRec = makeToggle(ctx, player, '显示照色', true, handlers.onToggleCoat)
    pcall(function() tglCoat:SetVisibility(VIS_COLLAPSED) end)
    addHChild(polishBar, tglPrecision, 0, 6, 2)
    addHChild(polishBar, tglChain, 0, 6, 2)
    addHChild(polishBar, tglDrill, 0, 6, 2)
    addHChild(polishBar, tglCoat, 0, 0, 2)
    addVChild(root, polishBar, 0, 0)

    local statusText = makeText(ctx, player, '', PATH_STYLE_SS, COL.status)
    pcall(function() statusText:SetVisibility(VIS_COLLAPSED) end)
    addVChild(root, statusText, 2, 0)

    workbenchUI = {
        win = win,
        root = root,
        ctx = ctx,
        player = player,
        handlers = handlers,
        playerId = addr(player),
        handleBtn = handleBtn,
        btnInspect = btnInspect,
        btnLight = btnLight,
        btnLoupe = btnLoupe,
        tglPin = tglPin,
        tglPinRec = tglPinRec,
        tglChain = tglChain,
        chainRec = chainRec,
        tglCoat = tglCoat,
        coatRec = coatRec,
        tglPrecision = tglPrecision,
        precisionRec = precisionRec,
        tglDrill = tglDrill,
        drillRec = drillRec,
        statusText = statusText,
        posNorm = nil,
        lastX = DEFAULT_PANEL_X,
        lastY = DEFAULT_PANEL_Y,
        dragging = nil,
        loupeBusy = false,
        visible = true,
    }
    for _, btn in ipairs({btnInspect, btnLight, btnLoupe}) do
        local rec = btnCallbacks[addr(btn)]
        if rec then rec.panel = workbenchUI end
    end
    tglPinRec.panel, chainRec.panel, coatRec.panel, precisionRec.panel, drillRec.panel =
        workbenchUI, workbenchUI, workbenchUI, workbenchUI, workbenchUI
    return workbenchUI
end

function M.updateWorkbench(ctx, player, vmOrPolish, handlersOrOnPolish, legacyCoatOn, legacyOnToggleCoat)
    local vm, handlers
    if type(vmOrPolish) == 'table' then
        vm, handlers = vmOrPolish, handlersOrOnPolish or {}
    else
        vm = {
            polishEnabled = vmOrPolish and true or false,
            coatOn = legacyCoatOn,
            lightBusy = false,
            pinInfo = false,
            statusText = nil,
        }
        handlers = {
            onTogglePolish = handlersOrOnPolish,
            onToggleCoat = legacyOnToggleCoat,
        }
    end
    if needsToolbar(workbenchUI, player) then
        buildWorkbenchUI(ctx, player, vm, handlers)
    end
    local ui = workbenchUI
    ui.ctx, ui.player, ui.handlers = ctx, player, handlers
    if not ui.visible then
        ui.visible = true
        pcall(function() ui.win:SetVisibility(VIS_VISIBLE) end)
    end
    syncPanelPosition(ui, vm)
    syncLoupeButton(ui, vm)
    syncToolButtons(ui, vm)

    local hasCoat = vm.coatOn ~= nil
    local lightActive = vm.lightBusy or hasCoat
    local label = vm.lightBusy and '取消照色' or (hasCoat and '关闭照色' or '表面照色')
    if ui.lightLabel ~= label then
        setButtonLabel(ui.btnLight, label)
        ui.lightLabel = label
    end
    if ui.lightActive ~= lightActive then
        ui.lightActive = lightActive
        pcall(function() ui.btnLight:SetSelected(lightActive) end)
    end

    local showTags = (vm.showTags ~= nil) and (vm.showTags and true or false) or (vm.pinInfo ~= nil and (vm.pinInfo and true or false) or nil)
    if ui.tglPinRec and showTags ~= nil and ui.tglPinRec.lastOn ~= showTags then
        ui.tglPinRec.lastOn = showTags
        pcall(function() ui.tglPin:SetIsOn(showTags, false, false) end)
    end

    if ui.hasCoat ~= hasCoat then
        ui.hasCoat = hasCoat
        ui.tglCoat:SetVisibility(hasCoat and VIS_VISIBLE or VIS_COLLAPSED)
    end
    if hasCoat and ui.coatRec.lastOn ~= vm.coatOn then
        ui.coatRec.lastOn = vm.coatOn
        ui.tglCoat:SetIsOn(vm.coatOn, false, false)
    end

    if vm.drillEnabled ~= nil and ui.drillRec.lastOn ~= vm.drillEnabled then
        ui.drillRec.lastOn = vm.drillEnabled
        ui.tglDrill:SetIsOn(vm.drillEnabled, false, false)
    end
    if vm.precisionEnabled ~= nil and ui.precisionRec.lastOn ~= vm.precisionEnabled then
        ui.precisionRec.lastOn = vm.precisionEnabled
        ui.tglPrecision:SetIsOn(vm.precisionEnabled, false, false)
    end
    if vm.precisionChainEnabled ~= nil and ui.chainRec.lastOn ~= vm.precisionChainEnabled then
        ui.chainRec.lastOn = vm.precisionChainEnabled
        ui.tglChain:SetIsOn(vm.precisionChainEnabled, false, false)
    end
    local on = vm.polishEnabled and true or false
    -- 说明与临时消息共用一行，避免额外长文字把工作台面板撑宽。
    local displayText, tone = vm.statusText, vm.statusTone
    if displayText == nil and vm.polishEnabled ~= nil then
        displayText = on and (vm.polishDesc or '全抛已开（8%下限 · 按面扣耐久）') or '原版单面'
        tone = on and (vm.polishWarn and 'warn' or 'ok') or 'muted'
    end
    tone = tone or 'status'
    if ui.status ~= displayText or ui.statusTone ~= tone then
        ui.status, ui.statusTone = displayText, tone
        if ui.status and ui.status ~= '' then
            setText(ui.statusText, ui.status, toneColor(tone))
            ui.statusText:SetVisibility(VIS_HIT_INVIS)
        else
            ui.statusText:SetVisibility(VIS_COLLAPSED)
        end
    end
end

function M.hideWorkbench()
    if workbenchUI and valid(workbenchUI.win) and workbenchUI.visible then
        workbenchUI.dragging = nil
        workbenchUI.visible = false
        pcall(function() workbenchUI.win:SetVisibility(VIS_COLLAPSED) end)
    end
end

-- 单块矿石详情使用独立限宽容器，不参与原版卡片的横向扩张。
function M.clearCardReadout()
    if cardUI and valid(cardUI.root) then
        pcall(function() cardUI.root:RemoveFromParent() end)
    end
    cardUI = nil
end

function M.updateCardReadout(ctx, player, box, r, colors)
    if not valid(box) or not r then
        M.clearCardReadout()
        return false
    end
    local boxAddr = addr(box)
    local root = cardUI and cardUI.root
    local parent = valid(root) and root:GetParent() or nil
    if valid(root) and not valid(parent) and cardUI.boxAddr == boxAddr then
        -- 原版重排详情时会移除附加行。复用同一张卡的文字，避免每次凿击都重建控件。
        assert(valid(box:AddChildToVerticalBox(root)), '无法恢复矿石读数行')
    elseif not valid(root) or addr(parent) ~= boxAddr then
        M.clearCardReadout()
        local root = spawnWidget('/Script/UMG.SizeBox', box)
        root:SetVisibility(VIS_HIT_INVIS)
        root:SetMaxDesiredWidth(144)
        local lines = spawnWidget('/Script/UMG.VerticalBox', root)
        root:SetContent(lines)
        local tRel = makeText(ctx, player, '', PATH_STYLE_SS, COL.muted)
        local tCor = makeText(ctx, player, '', PATH_STYLE_SS, COL.muted)
        local tAct = makeText(ctx, player, '', PATH_STYLE_SS, COL.muted)
        local tColor = makeText(ctx, player, '', PATH_STYLE_SS, COL.parchment)
        local tStale = makeText(ctx, player, '切割前读数，可重新检测', PATH_STYLE_SS, COL.muted)
        for _, tw in ipairs({tRel, tCor, tAct, tColor, tStale}) do
            pcall(function() if valid(tw.TextBlock) then tw.TextBlock:SetAutoWrapText(true) end end)
        end
        addVChild(lines, tRel, 4, 2)
        addVChild(lines, tCor, 0, 2)
        addVChild(lines, tAct, 0, 2)
        addVChild(lines, tColor, 0, 2)
        addVChild(lines, tStale, 0, 2)

        assert(valid(box:AddChildToVerticalBox(root)), '无法添加矿石读数行')
        cardUI = {boxAddr = boxAddr, root = root, relic = tRel, corrupt = tCor, active = tAct, color = tColor, stale = tStale}
    end

    local stale = r.stale and true or false
    if cardUI.key == r.key and cardUI.result == r.result and cardUI.colors == colors and cardUI.staleFlag == stale then return true end
    cardUI.key, cardUI.result, cardUI.colors, cardUI.staleFlag = r.key, r.result, colors, stale
    cardUI.stale:SetVisibility(stale and VIS_HIT_INVIS or VIS_COLLAPSED)
    cardUI.color:SetVisibility(colors and VIS_HIT_INVIS or VIS_COLLAPSED)
    if colors then setText(cardUI.color, '照色：' .. table.concat(colors,'、'), COL.parchment) end
    cardUI.relic:SetVisibility(r.result and r.relic ~= nil and VIS_HIT_INVIS or VIS_COLLAPSED)
    cardUI.corrupt:SetVisibility(r.result and r.corruption ~= nil and VIS_HIT_INVIS or VIS_COLLAPSED)
    cardUI.active:SetVisibility(r.result and r.activation and VIS_HIT_INVIS or VIS_COLLAPSED)
    if not r.result then return true end
    local relCol = r.relic == true and COL.relic or COL.muted
    local corCol = r.corruption == true and COL.corrupt or COL.muted
    local actCol = (r.activationRatio and r.activationRatio > 0) and COL.active or COL.muted
    setText(cardUI.relic,   '遗物：' .. (r.relic == true and '【有】' or formatFlag(r.relic)), relCol)
    setText(cardUI.corrupt, '腐化：' .. (r.corruption == true and '【有】' or formatFlag(r.corruption)), corCol)
    setText(cardUI.active,  '活化：' .. (r.activation or '?'), actCol)
    return true
end

function M.setLogger(fn)
    if type(fn) == 'function' then logFn = fn end
end

local function closeShop()
    if not shopUI then return end
    for _,k in ipairs(shopUI.buttons) do btnCallbacks[k]=nil end
    if shopUI.tglAlwaysRec then
        for k,rec in pairs(tglCallbacks) do
            if rec==shopUI.tglAlwaysRec then tglCallbacks[k]=nil end
        end
    end
    if valid(shopUI.win) then shopUI.win:RemoveFromParent() end
    shopUI=nil
end

local function shopButton(ui,ctx,player,win,parent,label,width,cmd)
    local outer,btn=makeButton(ctx,player,win,label,width,30,function()
        local fn=ui.action
        if fn then fn(cmd) end
    end)
    ui.buttons[#ui.buttons+1]=addr(btn)
    addHChild(parent,outer,0,5,2)
    return btn
end

local function shopHandle(ui,ctx,player,win,bar)
    local outer,handleBtn=makeButton(ctx,player,win,DRAG_HANDLE_LABEL,DRAG_HANDLE_WIDTH,30,nil)
    ui.handleBtn=handleBtn
    addHChild(bar,outer,0,4,2)
end

local function buildShopMain(ui,ctx,player,win,root,vm)
    local bar=spawnWidget('/Script/UMG.HorizontalBox',win)
    bar:SetVisibility(VIS_SELF_INVIS)
    addVChild(root,bar,0,0)
    shopHandle(ui,ctx,player,win,bar)
    local tgl,rec=makeToggle(ctx,player,'最大数量',vm.alwaysMax,function(on)
        local fn=ui.action
        if fn then fn(on and 'alwaysMaxOn' or 'alwaysMaxOff') end
    end)
    ui.tglAlways,ui.tglAlwaysRec=tgl,rec
    addHChild(bar,tgl,0,8,2)
    shopButton(ui,ctx,player,win,bar,'购买全部',80,'buyAll')
end

local function buildShopConfirm(ui,ctx,player,win,root,vm)
    ui.confirmText=makeText(ctx,player,vm.confirmText or '',PATH_STYLE_SS,COL.parchment)
    addVChild(root,ui.confirmText,4,4)
    local act=spawnWidget('/Script/UMG.HorizontalBox',win)
    act:SetVisibility(VIS_SELF_INVIS)
    addVChild(root,act,2,0)
    ui.cancel=shopButton(ui,ctx,player,win,act,'取消',64,'confirmCancel')
    ui.confirmBtn=shopButton(ui,ctx,player,win,act,'确定',64,'confirmPay')
end

local function createShopUI(ctx,player,vm,kind)
    ensureHooks()
    local win,root=createToolbarShell(ctx,player,8,5,8,5,DEFAULT_PANEL_X,DEFAULT_PANEL_Y,600,VIS_VISIBLE)
    local ui={win=win,root=root,ctx=ctx,player=player,playerId=addr(player),buttons={},
        posNorm=parsePosition(vm.position) or shopPosNorm,lastX=DEFAULT_PANEL_X,lastY=DEFAULT_PANEL_Y,
        dragging=nil,visible=true,action=nil,handlers={},kind=kind}
    ui.handlers.onMove=function(pos)
        local p=parsePosition(pos)
        if p then shopPosNorm=p end
        if ui.onMove then ui.onMove(pos) end
    end
    if kind=='confirm' then
        buildShopConfirm(ui,ctx,player,win,root,vm)
    else
        buildShopMain(ui,ctx,player,win,root,vm)
    end
    return ui
end

local function updateShopMain(ui,vm)
    local want=vm.alwaysMax and true or false
    if ui.tglAlwaysRec and ui.tglAlwaysRec.lastOn~=want then
        ui.tglAlwaysRec.lastOn=want
        pcall(function() ui.tglAlways:SetIsOn(want,false,false) end)
    end
end

local function updateShopConfirm(ui,vm)
    local txt = vm.confirmText or ''
    if ui.lastConfirmText ~= txt then
        ui.lastConfirmText = txt
        setText(ui.confirmText,txt)
    end
    local canPay = vm.confirmCanPay and true or false
    if ui.lastConfirmCanPay ~= canPay then
        ui.lastConfirmCanPay = canPay
        pcall(function() ui.confirmBtn:SetIsEnabled(canPay) end)
    end
end

function M.updateShop(ctx,player,vm,action,handlersOrOnMove)
    if not vm or vm.hidden then closeShop(); return end
    local handlers
    if type(handlersOrOnMove)=='function' then handlers={onMove=handlersOrOnMove}
    elseif type(handlersOrOnMove)=='table' then handlers=handlersOrOnMove
    else handlers={} end
    local kind=vm.screen or 'main'
    if needsToolbar(shopUI,player) or shopUI.kind~=kind then
        closeShop()
        shopUI=createShopUI(ctx,player,vm,kind)
    end
    local ui=shopUI
    ui.ctx,ui.player,ui.action,ui.onMove = ctx,player,action,handlers.onMove
    syncPanelPosition(ui,vm)
    if kind=='confirm' then updateShopConfirm(ui,vm)
    elseif kind=='main' then updateShopMain(ui,vm) end
end

local function closeToast()
    if not toastUI then return end
    if valid(toastUI.win) then
        pcall(function() toastUI.win:RemoveFromParent() end)
    end
    toastUI = nil
end

local function closeAdornment()
    if not adornmentUI then return end
    for k in pairs(adornmentUI.buttons) do btnCallbacks[k] = nil end
    for k, rec in pairs(tglCallbacks) do
        if rec == adornmentUI.tglEnabledRec or rec == adornmentUI.tglPromptRec then tglCallbacks[k] = nil end
    end
    if valid(adornmentUI.win) then
        pcall(function() adornmentUI.win:RemoveFromParent() end)
    end
    adornmentUI = nil
end

local function trackAdornmentButton(ui, btn)
    local a = addr(btn)
    if a then ui.buttons[a] = true end
end

local function adornmentButton(ui, ctx, player, win, parent, label, width, height, onClick)
    local outer, btn = makeButton(ctx, player, win, label, width, height, function()
        local fn = ui.handlers and ui.handlers[onClick.field]
        if fn then fn(onClick.key) end
    end)
    trackAdornmentButton(ui, btn)
    addHChild(parent, outer, 0, 4, 2)
    return btn
end

local function buildAdornmentUI(ctx, player, vm, handlers)
    ensureHooks()
    closeAdornment()
    local baseY = DEFAULT_PANEL_Y + 40
    local win, root = createToolbarShell(ctx, player, 8, 6, 8, 8, DEFAULT_PANEL_X, baseY, 650, VIS_VISIBLE)
    local ui = {
        win = win,
        root = root,
        ctx = ctx,
        player = player,
        handlers = handlers or {},
        playerId = addr(player),
        buttons = {},
        rows = {},
        posNorm = parsePosition(vm.position),
        defaultX = DEFAULT_PANEL_X,
        defaultY = baseY,
        lastX = DEFAULT_PANEL_X,
        lastY = baseY,
        dragging = nil,
        visible = true,
    }

    local header = spawnWidget('/Script/UMG.HorizontalBox', win)
    pcall(function() header:SetVisibility(VIS_SELF_INVIS) end)
    local handleBox, handleBtn = makeButton(ctx, player, win, DRAG_HANDLE_LABEL, DRAG_HANDLE_WIDTH, 30, nil)
    ui.handleBtn = handleBtn
    addHChild(header, handleBox, 0, 4, 2)
    addHChild(header, makeText(ctx, player, '饰品套装自动切换', PATH_STYLE_S, COL.gold), 0, 0, 2)
    addVChild(root, header, 0, 4)

    local tglEnabled, enabledRec = makeToggle(ctx, player, '自动切换', vm.enabled ~= false, function(on)
        local fn = ui.handlers and ui.handlers.onToggleEnabled
        if fn then fn(on) end
    end)
    ui.tglEnabled, ui.tglEnabledRec = tglEnabled, enabledRec
    addVChild(root, tglEnabled, 2, 2)

    for _, f in ipairs(vm.functions or {}) do
        local row = spawnWidget('/Script/UMG.HorizontalBox', win)
        pcall(function() row:SetVisibility(VIS_SELF_INVIS) end)
        addHChild(row, makeText(ctx, player, (f.label or f.key) .. '：', PATH_STYLE_SS, COL.parchment), 0, 2, 2)
        local value = makeText(ctx, player, '', PATH_STYLE_SS, COL.gold)
        addHChild(row, value, 0, 4, 2)
        adornmentButton(ui, ctx, player, win, row, '选择', 54, 26, { field = 'onCycle', key = f.key })
        addVChild(root, row, 0, 2)
        ui.rows[f.key] = { value = value }
    end

    local actions = spawnWidget('/Script/UMG.HorizontalBox', win)
    pcall(function() actions:SetVisibility(VIS_SELF_INVIS) end)
    local saveBox, btnSave = makeButton(ctx, player, win, '保存', 64, 28, function()
        local fn = ui.handlers and ui.handlers.onSave
        if fn then fn() end
    end)
    local clearBox, btnClear = makeButton(ctx, player, win, '清空', 64, 28, function()
        local fn = ui.handlers and ui.handlers.onClear
        if fn then fn() end
    end)
    trackAdornmentButton(ui, btnSave)
    trackAdornmentButton(ui, btnClear)
    addHChild(actions, saveBox, 0, 6, 2)
    addHChild(actions, clearBox, 0, 0, 2)
    addVChild(root, actions, 2, 2)

    local tglPrompt, promptRec = makeToggle(ctx, player, '切换提示', vm.prompt ~= false, function(on)
        local fn = ui.handlers and ui.handlers.onTogglePrompt
        if fn then fn(on) end
    end)
    ui.tglPrompt, ui.tglPromptRec = tglPrompt, promptRec
    addVChild(root, tglPrompt, 2, 2)

    ui.info = makeText(ctx, player, '', PATH_STYLE_SS, COL.muted)
    addVChild(root, ui.info, 2, 0)
    ui.status = makeText(ctx, player, '', PATH_STYLE_SS, COL.status)
    addVChild(root, ui.status, 2, 0)
    return ui
end

local function updateAdornmentUI(ui, vm)
    local names = vm.names or {}
    local assigns = vm.assignments or {}
    for _, f in ipairs(vm.functions or {}) do
        local r = ui.rows[f.key]
        if r then
            local name = assigns[f.key]
            local label = (type(name) == 'string' and name ~= '') and name or '未设置'
            local col = (type(name) == 'string' and name ~= '') and COL.gold or COL.muted
            if r.lastLabel ~= label or r.lastColor ~= col then
                r.lastLabel, r.lastColor = label, col
                setText(r.value, label, col)
            end
        end
    end
    if ui.info then
        local infoText = #names > 0 and ('可用方案：%d 个（点击「选择」切换）'):format(#names)
            or '暂无可用方案，请先新建并保存饰品方案'
        local infoCol = #names > 0 and COL.muted or COL.corrupt
        if ui.lastInfoText ~= infoText or ui.lastInfoCol ~= infoCol then
            ui.lastInfoText, ui.lastInfoCol = infoText, infoCol
            setText(ui.info, infoText, infoCol)
        end
    end
    if ui.status then
        local stText = vm.status or ''
        local stCol = vm.statusTone == 'ok' and COL.ok or COL.status
        if ui.lastStatusText ~= stText or ui.lastStatusCol ~= stCol then
            ui.lastStatusText, ui.lastStatusCol = stText, stCol
            setText(ui.status, stText, stCol)
        end
    end
    local wantEnabled = vm.enabled ~= false
    if ui.tglEnabledRec and ui.tglEnabledRec.lastOn ~= wantEnabled then
        ui.tglEnabledRec.lastOn = wantEnabled
        pcall(function() ui.tglEnabled:SetIsOn(wantEnabled, false, false) end)
    end
    local want = vm.prompt ~= false
    if ui.tglPromptRec and ui.tglPromptRec.lastOn ~= want then
        ui.tglPromptRec.lastOn = want
        pcall(function() ui.tglPrompt:SetIsOn(want, false, false) end)
    end
end

function M.updateAdornmentOutfit(ctx, player, vm, handlers)
    if not vm or vm.hidden or not valid(player) then closeAdornment(); return end
    if needsToolbar(adornmentUI, player) then
        closeAdornment()
        adornmentUI = buildAdornmentUI(ctx or player, player, vm, handlers)
    end
    local ui = adornmentUI
    ui.ctx = ctx or player
    ui.player = player
    if handlers then ui.handlers = handlers end
    updateAdornmentUI(ui, vm)
    syncPanelPosition(ui, vm)
end

function M.hideAdornmentOutfit()
    closeAdornment()
end

function M.hasAdornmentOutfit()
    return adornmentUI ~= nil and valid(adornmentUI.win)
end

function M.showToast(ctx, player, text, seconds)
    if not valid(ctx) or not valid(player) then return false end
    closeToast()
    local ok, err = pcall(function()
        local win, root = createToolbarShell(ctx, player, 8, 3, 8, 3, nil, nil, 900, VIS_HIT_INVIS)
        addVChild(root, makeText(ctx, player, tostring(text or ''), PATH_STYLE_SS, COL.parchment), 0, 0)
        local vp = viewportInfo(ctx)
        local x = vp and (vp.width * 0.5) or 640
        pcall(function()
            win:SetAnchorsInViewport({Minimum={X=0, Y=0}, Maximum={X=0, Y=0}})
            win:SetAlignmentInViewport({X=0.5, Y=0})
            win:SetPositionInViewport({X=x, Y=56}, false)
        end)
        toastUI = {win = win, untilT = os.clock() + (tonumber(seconds) or 1.5)}
    end)
    if not ok then
        logFn('切换提示显示失败：' .. tostring(err))
        closeToast()
        return false
    end
    return true
end

function M.tickToast(now)
    if toastUI and (not valid(toastUI.win) or (now or os.clock()) >= toastUI.untilT) then
        closeToast()
    end
end

function M.destroyAll()
    closeShop()
    closeAdornment()
    closeToast()
    shopPosNorm=nil
    destroyToolbar(counterUI)
    destroyToolbar(workbenchUI)
    counterUI, workbenchUI = nil, nil
    M.clearOreTags()
    M.clearCardReadout()
end

function M._resetForTest()
    closeShop()
    closeAdornment()
    closeToast()
    shopPosNorm=nil
    btnCallbacks = {}
    tglCallbacks = {}
    hooksReady = false
    counterUI = nil
    workbenchUI = nil
    cardUI = nil
    oreTags = {}
    taskWidgets = {}
    nextTaskSearch = 0
    taskScanned = false
    cachedSlateLib = nil
    cachedLayoutLib = nil
    cachedGcmcLib = nil
    cachedKSL = nil
    loggedTagDiag = false
end

return M
