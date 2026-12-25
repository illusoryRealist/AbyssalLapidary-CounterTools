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
local facetUI = nil
local adornmentUI = nil
local crusherUI = nil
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
    end)
    -- WBP_GCMCButton 蓝图实际刷新方法为 Refresh_1，优先调用它同步内部 WBP_GCMCText_1
    local refreshed = pcall(function() btn:Refresh_1() end)
    if not refreshed then
        pcall(function() btn:Refresh() end)
    end
    -- 兜底直接同步文本块（实机子控件名为 WBP_GCMCText_1；逐字段独立 pcall 防止无效 UObject 短路）
    for _, field in ipairs({'WBP_GCMCText_1', 'DisplayText', 'WBP_GCMCText'}) do
        local ok, t = pcall(function() return btn[field] end)
        if ok and valid(t) then
            pcall(function()
                if valid(t.TextBlock) and t.TextBlock:GetText():ToString() ~= label then
                    t.TextBlock:SetText(FText(label))
                end
            end)
            break
        end
    end
end

local function fireButton(rec)
    if not rec or not rec.cb then return end
    local now = os.clock()
    if rec.lastFired and (now - rec.lastFired) < 0.18 then return end
    rec.lastFired = now
    local ok, err = pcall(rec.cb)
    if not ok then logFn('按钮回调异常：' .. tostring(err)) end
end

local function makeButton(ctx, player, outer, label, width, height, onClick, stylePath)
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
        local st = loadAsset(stylePath or PATH_STYLE_SS) or loadAsset(PATH_STYLE_S)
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

local function makeToggle(ctx, player, label, initialOn, onChanged, stylePath)
    local tgl = createUserWidget(ctx, player, PATH_TOGGLE)
    pcall(function() tgl:SetText(FText(label)) end)
    if stylePath then
        pcall(function()
            if valid(tgl.Text_Label) then setTextStyle(tgl.Text_Label, stylePath) end
        end)
    end
    pcall(function() tgl:SetIsOn(initialOn and true or false, false, false) end)
    -- 禁用键盘焦点，防止点击开关后按空格/回车把开关静默翻回关闭
    pcall(function() tgl.bIsFocusable = false end)
    pcall(function() if valid(tgl.Button_Hit) then tgl.Button_Hit.IsFocusable = false end end)
    local rec = {widget = tgl, lastOn = initialOn and true or false, cb = onChanged}
    local a = addr(tgl)
    if a then tglCallbacks[a] = rec end
    return tgl, rec
end

-- 面板拖动与位置：所有可拖动面板各自保存归一化坐标，松手时才回调一次 onMove。
local DEFAULT_PANEL_X = 24
local DEFAULT_PANEL_Y = 140
local DEFAULT_FACET_X = 24
local DEFAULT_FACET_Y = 260
local DRAG_HANDLE_LABEL = '拖'
local DRAG_HANDLE_WIDTH = 26
local COUNTER_STATUS_WIDTH = 440
local WORKBENCH_STATUS_WIDTH = 348
local SHOP_STATUS_WIDTH = 220
local LOUPE_LABEL = '放大镜'
local LOUPE_BUSY_LABEL = '取消鉴定'
local LOUPE_BUTTON_WIDTH = 80

local function makeDragHandle(ctx, player, outer, height)
    local box, btn = makeButton(ctx, player, outer, DRAG_HANDLE_LABEL, DRAG_HANDLE_WIDTH, height or 28, nil, PATH_STYLE_SS)
    pcall(function()
        btn.EnableSound = false
        btn.AutoHoverAnim = false
    end)
    return box, btn
end

local function makeWrappedStatus(ctx, player, outer, maxWidth, color)
    local box = spawnWidget('/Script/UMG.SizeBox', outer)
    pcall(function() box:SetMaxDesiredWidth(maxWidth) end)
    pcall(function() box:SetVisibility(VIS_COLLAPSED) end)
    local txt = makeText(ctx, player, '', PATH_STYLE_SS, color or COL.status)
    pcall(function() if valid(txt.TextBlock) then txt.TextBlock:SetAutoWrapText(true) end end)
    pcall(function() txt:SetVisibility(VIS_COLLAPSED) end)
    pcall(function() box:SetContent(txt) end)
    return box, txt
end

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
local anyBtnPressed = false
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

local function recVisible(rec)
    local p = rec.panel
    if not p then return true end
    if p.visible == false then return false end
    if rec.inSettings and not p.settingsOpen then return false end
    if rec.inSaw and not p.sawActive then return false end
    if rec.inFacet and not p.facetActive then return false end
    if rec.inFacetSaw and not p.facetSawActive then return false end
    if rec.inWeightReset and not p.customTarget then return false end
    if rec.inRows and p.enabled == false then return false end
    return true
end

function M.pollInputs(busy, allowHookThrottle)
    pollDragHandle(counterUI)
    pollDragHandle(workbenchUI)
    pollDragHandle(facetUI)
    pollDragHandle(shopUI)
    pollDragHandle(adornmentUI)
    pollDragHandle(crusherUI)
    -- 连续凿石期间降频轮询；事件钩子已挂接且无按压态时，主循环兜底轮询也降频至 ~12Hz（点击钩子与拖动仍每帧即时响应）。
    if busy then
        local now = os.clock()
        if now < nextInputPoll then return end
        nextInputPoll = now + 0.125
    elseif allowHookThrottle and hooksReady and not anyBtnPressed then
        local now = os.clock()
        if now < nextInputPoll then return end
        nextInputPoll = now + 0.08
    end
    local pressedNow = false
    for a, rec in pairs(btnCallbacks) do
        if recVisible(rec) then
            if valid(rec.widget) then
                local okP, isPressed = pcall(function()
                    local inner = rec.widget.Button
                    return valid(inner) and inner:IsPressed() or false
                end)
                if okP then
                    if isPressed then
                        rec.pressed = true
                        pressedNow = true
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
    anyBtnPressed = pressedNow
    for a, rec in pairs(tglCallbacks) do
        if recVisible(rec) then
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
        if rawequal(rec.panel, ui) or rawequal(rec.widget, ui.btnInspect) or rawequal(rec.widget, ui.btnLight)
            or rawequal(rec.widget, ui.btnLoupe) or rawequal(rec.widget, ui.btnSettings) then
            btnCallbacks[key] = nil
        end
    end
    for key, rec in pairs(tglCallbacks) do
        if rec == ui.tglPinRec or rec == ui.autoInspectRec
            or rec == ui.precisionRec or rec == ui.chainRec or rec == ui.drillRec then
            tglCallbacks[key] = nil
        end
    end
    if valid(ui.win) then
        pcall(function() ui.win:RemoveFromParent() end)
    end
end

-- 紧凑单行柜台工具栏（固定宽度，照色状态单按钮收口）
local function buildCounterUI(ctx, player, handlers, showTags, autoInspect)
    ensureHooks()
    destroyToolbar(counterUI)
    counterUI = nil

    local win, root = createToolbarShell(ctx, player, 8, 5, 8, 5, DEFAULT_PANEL_X, DEFAULT_PANEL_Y, 500, VIS_VISIBLE)

    local bar = spawnWidget('/Script/UMG.HorizontalBox', win)
    pcall(function() bar:SetVisibility(VIS_SELF_INVIS) end)
    local handleBox, handleBtn   = makeDragHandle(ctx, player, win, 30)
    local inspectBox, btnInspect = makeButton(ctx, player, win, '一键检测', 84, 30, function()
        local fn = counterUI and counterUI.handlers and counterUI.handlers.onInspect
        if fn then fn() end
    end)
    local lightBox, btnLight     = makeButton(ctx, player, win, '表面照色', 84, 30, function()
        local fn = counterUI and counterUI.handlers and counterUI.handlers.onToggleLight
        if fn then fn() end
    end)
    local loupeBox, btnLoupe     = makeButton(ctx, player, win, LOUPE_LABEL, LOUPE_BUTTON_WIDTH, 30, function()
        local fn = counterUI and counterUI.handlers and counterUI.handlers.onLoupe
        if fn then fn() end
    end)
    local tglAutoInspect, autoInspectRec = makeToggle(ctx, player, '自动检测', autoInspect, function(on)
        local fn = counterUI and counterUI.handlers and counterUI.handlers.onToggleAutoInspect
        if fn then fn(on) end
    end)
    local tglPin, tglPinRec      = makeToggle(ctx, player, '显示悬浮', showTags, function(on)
        local fn = counterUI and counterUI.handlers and counterUI.handlers.onTogglePin
        if fn then fn(on) end
    end)
    addHChild(bar, handleBox, 0, 6, 2)
    addHChild(bar, inspectBox, 0, 6, 2)
    addHChild(bar, lightBox, 0, 6, 2)
    addHChild(bar, loupeBox, 0, 8, 2)
    addHChild(bar, tglAutoInspect, 0, 6, 2)
    addHChild(bar, tglPin, 0, 0, 2)
    addVChild(root, bar, 0, 0)

    local statusBox, statusText = makeWrappedStatus(ctx, player, win, COUNTER_STATUS_WIDTH, COL.status)
    addVChild(root, statusBox, 4, 0)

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
        tglAutoInspect = tglAutoInspect,
        autoInspectRec = autoInspectRec,
        tglPin = tglPin,
        tglPinRec = tglPinRec,
        statusBox = statusBox,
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
    autoInspectRec.panel = counterUI
    tglPinRec.panel = counterUI
    return counterUI
end

local function formatFlag(val)
    if val == true then return '有' end
    if val == false then return '无' end
    return '?'
end

function M.updateCounter(ctx, player, vm, handlers)
    local showTags = (vm.showTags ~= nil) and (vm.showTags and true or false) or (vm.pinInfo and true or false)
    local autoInspect = vm.autoInspect and true or false
    if needsToolbar(counterUI, player) then
        buildCounterUI(ctx, player, handlers, showTags, autoInspect)
    end
    local ui = counterUI
    ui.ctx, ui.player, ui.handlers = ctx, player, handlers
    if not ui.visible then
        ui.visible = true
        ui.nextPosSync = 0
        pcall(function() ui.win:SetVisibility(VIS_VISIBLE) end)
    end
    syncPanelPosition(ui, vm)
    syncLoupeButton(ui, vm)
    syncToolButtons(ui, vm)

    local label, lightActive
    if vm.lightBusy then
        label, lightActive = '取消照色', true
    elseif vm.lit then
        if vm.coatOn ~= false then
            label, lightActive = '隐藏照色', true
        else
            label, lightActive = '显示照色', false
        end
    else
        label, lightActive = '表面照色', false
    end
    if ui.lightLabel ~= label then
        setButtonLabel(ui.btnLight, label)
        ui.lightLabel = label
    end
    if ui.lightActive ~= lightActive then
        ui.lightActive = lightActive
        pcall(function() ui.btnLight:SetSelected(lightActive) end)
    end

    if ui.autoInspectRec and vm.autoInspect ~= nil and ui.autoInspectRec.lastOn ~= autoInspect then
        ui.autoInspectRec.lastOn = autoInspect
        pcall(function() ui.tglAutoInspect:SetIsOn(autoInspect, false, false) end)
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
            ui.statusBox:SetVisibility(VIS_HIT_INVIS)
            ui.statusText:SetVisibility(VIS_HIT_INVIS)
        else
            ui.statusBox:SetVisibility(VIS_COLLAPSED)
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

local lastAnimFrame = nil
local function buildLines(tag, r)
    local lines = spawnWidget('/Script/UMG.VerticalBox',tag.host)
    tag.runs, tag.frame = {}, nil
    lastAnimFrame = nil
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
    if lastAnimFrame == frame then return end
    local anyAnimated = false
    for _,tag in pairs(oreTags) do
        if tag.visible and #tag.runs>0 and tag.frame~=frame and valid(tag.widget) then
            anyAnimated = true
            tag.frame = frame
            for _,run in ipairs(tag.runs) do
                if valid(run.block) then
                    run.block:SetColorAndOpacity(run.colors[(frame-run.delay)%#run.colors+1])
                end
            end
        end
    end
    if anyAnimated or next(oreTags) == nil then
        lastAnimFrame = frame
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
    lastAnimFrame = nil
    for _, tag in pairs(oreTags) do
        if tag.visible and valid(tag.widget) then
            tag.visible = false
            pcall(function() tag.widget:SetVisibility(VIS_COLLAPSED) end)
        end
    end
end

function M.clearOreTags()
    lastAnimFrame = nil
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
-- bUseUObjectArrayCache=false 时每次 FindAllOf 都会全量遍历 GUObjectArray：
-- 1. 4 个类分帧错峰扫描（单次调用最多扫描 1 个类），绝不在同一帧触发 4 次全量遍历；
-- 2. 每个可见任务栏的屏幕矩形缓存 0.35s，避免每帧重复 LocalToViewport（仍每帧检查 IsVisible 保证即时避让）。
local TASK_CLASSES = {'WBP_QuestFocused_C','WBP_QuestContainer_C','WBP_QuestDetail_C','WBP_OreMerchantIndentificationList_C'}
local taskWidgetsByClass, taskNextScanByClass, taskScannedByClass = {}, {}, {}
local taskRectCache = {}
local cachedSlateLib, cachedGcmcLib
local function taskRects(ctx)
    local rects = {}
    if not valid(cachedSlateLib) then
        cachedSlateLib = StaticFindObject('/Script/UMG.Default__SlateBlueprintLibrary')
    end
    local slate = cachedSlateLib
    if not valid(slate) or not slate.LocalToViewport then return rects end
    local now = os.clock()
    local scannedOne = false
    for i, name in ipairs(TASK_CLASSES) do
        local list = taskWidgetsByClass[i]
        local needScan = not taskScannedByClass[i]
        if not needScan and now >= (taskNextScanByClass[i] or 0) then
            if not list or #list == 0 then
                needScan = true
            else
                for _, w in ipairs(list) do
                    if not valid(w) then needScan = true; break end
                end
            end
        end
        if needScan and not scannedOne then
            scannedOne = true
            taskScannedByClass[i] = true
            taskNextScanByClass[i] = now + 30
            list = {}
            for _, w in ipairs(FindAllOf(name) or {}) do
                if valid(w) then list[#list + 1] = w end
            end
            taskWidgetsByClass[i] = list
        end
        if list then
            for _, w in ipairs(list) do
                if valid(w) and w:IsVisible() then
                    local wa = addr(w)
                    local entry = wa and taskRectCache[wa] or nil
                    if not entry or now >= entry.untilT then
                        local geo = w:GetCachedGeometry()
                        local size = slate:GetLocalSize(geo)
                        local a, b = {}, {}
                        slate:LocalToViewport(ctx, geo, {X=0,Y=0}, {}, a)
                        slate:LocalToViewport(ctx, geo, {X=size.X,Y=size.Y}, {}, b)
                        local rect = (a.X and b.X and b.X > a.X and b.Y > a.Y)
                            and {left=a.X, top=a.Y, right=b.X, bottom=b.Y} or false
                        entry = {rect = rect, untilT = now + 0.35}
                        if wa then taskRectCache[wa] = entry end
                    end
                    if entry.rect then rects[#rects + 1] = entry.rect end
                end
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
                    lastAnimFrame = nil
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

-- 紧凑工作台工具栏：常驻 1 行高频操作 + [设置] 折叠低频开关 + 空闲静音状态行
local function setWorkbenchSettingsOpen(ui, open)
    if not ui then return end
    ui.settingsOpen = open and true or false
    ui.nextPosSync = 0
    pcall(function() ui.settingsBar:SetVisibility(ui.settingsOpen and VIS_SELF_INVIS or VIS_COLLAPSED) end)
    pcall(function() ui.btnSettings:SetSelected(ui.settingsOpen) end)
end

local function buildWorkbenchUI(ctx, player, vm, handlers)
    ensureHooks()
    destroyToolbar(workbenchUI)
    workbenchUI = nil

    local win, root = createToolbarShell(ctx, player, 8, 5, 8, 5, DEFAULT_PANEL_X, DEFAULT_PANEL_Y, 500, VIS_VISIBLE)

    local showTags = (vm.showTags ~= nil) and (vm.showTags and true or false) or (vm.pinInfo and true or false)
    local autoInspect = vm.autoInspect and true or false
    local actionBar = spawnWidget('/Script/UMG.HorizontalBox', win)
    pcall(function() actionBar:SetVisibility(VIS_SELF_INVIS) end)
    local handleBox, handleBtn     = makeDragHandle(ctx, player, win, 30)
    local inspectBox, btnInspect   = makeButton(ctx, player, win, '一键检测', 80, 30, function()
        local fn = workbenchUI and workbenchUI.handlers and workbenchUI.handlers.onInspect
        if fn then fn() end
    end)
    local lightBox, btnLight       = makeButton(ctx, player, win, '表面照色', 84, 30, function()
        local fn = workbenchUI and workbenchUI.handlers and workbenchUI.handlers.onToggleLight
        if fn then fn() end
    end)
    local loupeBox, btnLoupe       = makeButton(ctx, player, win, LOUPE_LABEL, LOUPE_BUTTON_WIDTH, 30, function()
        local fn = workbenchUI and workbenchUI.handlers and workbenchUI.handlers.onLoupe
        if fn then fn() end
    end)
    local settingsBox, btnSettings = makeButton(ctx, player, win, '设置', 56, 30, function()
        if workbenchUI then
            local nextOpen = not workbenchUI.settingsOpen
            setWorkbenchSettingsOpen(workbenchUI, nextOpen)
            local fn = workbenchUI.handlers and workbenchUI.handlers.onToggleSettings
            if fn then fn(nextOpen) end
        end
    end)
    addHChild(actionBar, handleBox, 0, 4, 2)
    addHChild(actionBar, inspectBox, 0, 4, 2)
    addHChild(actionBar, lightBox, 0, 6, 2)
    addHChild(actionBar, loupeBox, 0, 6, 2)
    addHChild(actionBar, settingsBox, 0, 0, 2)
    addVChild(root, actionBar, 0, 0)

    local toolRow = spawnWidget('/Script/UMG.HorizontalBox', win)
    pcall(function() toolRow:SetVisibility(VIS_SELF_INVIS) end)
    local tglPrecision, precisionRec = makeToggle(ctx, player, '小凿自动停', vm.precisionEnabled, function(on)
        local fn = workbenchUI and workbenchUI.handlers and workbenchUI.handlers.onTogglePrecision
        if fn then fn(on) end
    end, PATH_STYLE_SS)
    local tglChain, chainRec = makeToggle(ctx, player, '同矿续', vm.precisionChainEnabled, function(on)
        local fn = workbenchUI and workbenchUI.handlers and workbenchUI.handlers.onTogglePrecisionChain
        if fn then fn(on) end
    end, PATH_STYLE_SS)
    local tglDrill, drillRec = makeToggle(ctx, player, '手钻单发', vm.drillEnabled, function(on)
        local fn = workbenchUI and workbenchUI.handlers and workbenchUI.handlers.onToggleDrill
        if fn then fn(on) end
    end, PATH_STYLE_SS)
    addHChild(toolRow, tglPrecision, 0, 6, 2)
    addHChild(toolRow, tglChain, 0, 6, 2)
    addHChild(toolRow, tglDrill, 0, 0, 2)
    addVChild(root, toolRow, 3, 0)

    local initOpen = vm.settingsOpen == true
    local settingsBar = spawnWidget('/Script/UMG.HorizontalBox', win)
    pcall(function() settingsBar:SetVisibility(initOpen and VIS_SELF_INVIS or VIS_COLLAPSED) end)
    pcall(function() btnSettings:SetSelected(initOpen) end)
    local tglAutoInspect, autoInspectRec = makeToggle(ctx, player, '自动检测', autoInspect, function(on)
        local fn = workbenchUI and workbenchUI.handlers and workbenchUI.handlers.onToggleAutoInspect
        if fn then fn(on) end
    end, PATH_STYLE_SS)
    local tglPin, tglPinRec = makeToggle(ctx, player, '显示悬浮', showTags, function(on)
        local fn = workbenchUI and workbenchUI.handlers and workbenchUI.handlers.onTogglePin
        if fn then fn(on) end
    end, PATH_STYLE_SS)
    addHChild(settingsBar, tglAutoInspect, 0, 8, 2)
    addHChild(settingsBar, tglPin, 0, 0, 2)
    addVChild(root, settingsBar, 3, 0)

    local initSaw = type(vm.saw) == 'table' and vm.saw.active == true
    local sawBar = spawnWidget('/Script/UMG.HorizontalBox', win)
    pcall(function() sawBar:SetVisibility(initSaw and VIS_SELF_INVIS or VIS_COLLAPSED) end)
    local function fireSaw(cmd)
        local fn = workbenchUI and workbenchUI.handlers and workbenchUI.handlers.onSawAction
        if fn then fn(cmd) end
    end
    local sawPlaneBox, btnSawPlane = makeButton(ctx, player, win, '待贴合', 112, 26, function() fireSaw('toggleKind') end, PATH_STYLE_SS)
    local sawNextBox, btnSawNext = makeButton(ctx, player, win, '下一切面', 80, 26, function() fireSaw('nextPlane') end, PATH_STYLE_SS)
    local sawFlipBox, btnSawFlip = makeButton(ctx, player, win, '换侧进刀', 80, 26, function() fireSaw('flipCut') end, PATH_STYLE_SS)
    addHChild(sawBar, sawPlaneBox, 0, 6, 2)
    addHChild(sawBar, sawNextBox, 0, 6, 2)
    addHChild(sawBar, sawFlipBox, 0, 0, 2)
    addVChild(root, sawBar, 3, 0)

    local statusBox, statusText = makeWrappedStatus(ctx, player, win, WORKBENCH_STATUS_WIDTH, COL.status)
    addVChild(root, statusBox, 2, 0)

    local sawButtons = {btnSawPlane, btnSawNext, btnSawFlip}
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
        btnSettings = btnSettings,
        settingsBar = settingsBar,
        settingsOpen = initOpen,
        sawBar = sawBar,
        sawActive = initSaw,
        btnSawPlane = btnSawPlane,
        sawButtons = sawButtons,
        sawLabel = nil,
        sawDiag = nil,
        sawLocked = nil,
        tglPrecision = tglPrecision,
        precisionRec = precisionRec,
        tglChain = tglChain,
        chainRec = chainRec,
        tglDrill = tglDrill,
        drillRec = drillRec,
        tglAutoInspect = tglAutoInspect,
        autoInspectRec = autoInspectRec,
        tglPin = tglPin,
        tglPinRec = tglPinRec,
        statusBox = statusBox,
        statusText = statusText,
        posNorm = nil,
        lastX = DEFAULT_PANEL_X,
        lastY = DEFAULT_PANEL_Y,
        dragging = nil,
        loupeBusy = false,
        visible = true,
    }
    for _, btn in ipairs({btnInspect, btnLight, btnLoupe, btnSettings}) do
        local rec = btnCallbacks[addr(btn)]
        if rec then rec.panel = workbenchUI end
    end
    for _, btn in ipairs(sawButtons) do
        local rec = btnCallbacks[addr(btn)]
        if rec then rec.panel, rec.inSaw = workbenchUI, true end
    end
    for _, rec in ipairs({precisionRec, chainRec, drillRec}) do
        rec.panel = workbenchUI
    end
    for _, rec in ipairs({autoInspectRec, tglPinRec}) do
        rec.panel, rec.inSettings = workbenchUI, true
    end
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
        ui.nextPosSync = 0
        pcall(function() ui.win:SetVisibility(VIS_VISIBLE) end)
    end
    syncPanelPosition(ui, vm)
    syncLoupeButton(ui, vm)
    syncToolButtons(ui, vm)

    local hasCoat = vm.coatOn ~= nil
    local label, lightActive
    if vm.lightBusy then
        label, lightActive = '取消照色', true
    elseif hasCoat then
        if vm.coatOn then
            label, lightActive = '隐藏照色', true
        else
            label, lightActive = '显示照色', false
        end
    else
        label, lightActive = '表面照色', false
    end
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

    if vm.autoInspect ~= nil then
        local autoOn = vm.autoInspect and true or false
        if ui.autoInspectRec.lastOn ~= autoOn then
            ui.autoInspectRec.lastOn = autoOn
            pcall(function() ui.tglAutoInspect:SetIsOn(autoOn, false, false) end)
        end
    end
    if vm.precisionEnabled ~= nil then
        local precOn = vm.precisionEnabled and true or false
        if ui.precisionRec.lastOn ~= precOn then
            ui.precisionRec.lastOn = precOn
            pcall(function() ui.tglPrecision:SetIsOn(precOn, false, false) end)
        end
    end
    if vm.precisionChainEnabled ~= nil then
        local chainOn = vm.precisionChainEnabled and true or false
        if ui.chainRec.lastOn ~= chainOn then
            ui.chainRec.lastOn = chainOn
            pcall(function() ui.tglChain:SetIsOn(chainOn, false, false) end)
        end
    end
    if vm.settingsOpen ~= nil then
        local wantOpen = vm.settingsOpen and true or false
        if ui.settingsOpen ~= wantOpen then
            setWorkbenchSettingsOpen(ui, wantOpen)
        end
    end
    if vm.drillEnabled ~= nil then
        local drillOn = vm.drillEnabled and true or false
        if ui.drillRec.lastOn ~= drillOn then
            ui.drillRec.lastOn = drillOn
            pcall(function() ui.tglDrill:SetIsOn(drillOn, false, false) end)
        end
    end
    local saw = type(vm.saw) == 'table' and vm.saw.active == true and vm.saw or nil
    local sawOn = saw ~= nil
    if ui.sawActive ~= sawOn then
        ui.sawActive = sawOn
        ui.nextPosSync = 0
        pcall(function() ui.sawBar:SetVisibility(sawOn and VIS_SELF_INVIS or VIS_COLLAPSED) end)
    end
    if sawOn then
        local sawLabel
        if saw.kind == 'ortho' then
            sawLabel = (saw.label or '直切') .. '·换斜'
        elseif saw.kind == 'diag' then
            sawLabel = (saw.label or '斜面') .. '·换直'
        else
            sawLabel = saw.label or '待贴合'
        end
        if ui.sawLabel ~= sawLabel then
            ui.sawLabel = sawLabel
            setButtonLabel(ui.btnSawPlane, sawLabel)
        end
        local isDiag = saw.kind == 'diag'
        if ui.sawDiag ~= isDiag then
            ui.sawDiag = isDiag
            pcall(function() ui.btnSawPlane:SetSelected(isDiag) end)
        end
        local locked = saw.locked == true
        if ui.sawLocked ~= locked then
            ui.sawLocked = locked
            for _, btn in ipairs(ui.sawButtons) do
                pcall(function() btn:SetIsEnabled(not locked) end)
            end
        end
    end
    -- 空闲时收起状态行；仅在有进度、提示、抛光告警或结果时显示。
    local displayText, tone = vm.statusText, vm.statusTone
    if displayText == nil and vm.polishWarn and vm.polishDesc then
        displayText, tone = vm.polishDesc, 'warn'
    end
    tone = tone or 'status'
    if ui.status ~= displayText or ui.statusTone ~= tone then
        ui.status, ui.statusTone = displayText, tone
        if ui.status and ui.status ~= '' then
            setText(ui.statusText, ui.status, toneColor(tone))
            ui.statusBox:SetVisibility(VIS_HIT_INVIS)
            ui.statusText:SetVisibility(VIS_HIT_INVIS)
        else
            ui.statusBox:SetVisibility(VIS_COLLAPSED)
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

function M.updateCardReadout(ctx, player, box, r, colors, merchant)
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
        local tSource = makeText(ctx, player, '', PATH_STYLE_SS, COL.gold)
        local tRel = makeText(ctx, player, '', PATH_STYLE_SS, COL.muted)
        local tCor = makeText(ctx, player, '', PATH_STYLE_SS, COL.muted)
        local tAct = makeText(ctx, player, '', PATH_STYLE_SS, COL.muted)
        local tColor = makeText(ctx, player, '', PATH_STYLE_SS, COL.parchment)
        local tStale = makeText(ctx, player, '切割前读数，可重新检测', PATH_STYLE_SS, COL.muted)
        for _, tw in ipairs({tSource, tRel, tCor, tAct, tColor, tStale}) do
            pcall(function() if valid(tw.TextBlock) then tw.TextBlock:SetAutoWrapText(true) end end)
        end
        addVChild(lines, tRel, 4, 2)
        addVChild(lines, tCor, 0, 2)
        addVChild(lines, tAct, 0, 2)
        addVChild(lines, tColor, 0, 2)
        addVChild(lines, tStale, 0, 2)
        addVChild(lines, tSource, 2, 2)

        assert(valid(box:AddChildToVerticalBox(root)), '无法添加矿石读数行')
        cardUI = {boxAddr = boxAddr, root = root, source = tSource, relic = tRel, corrupt = tCor, active = tAct, color = tColor, stale = tStale}
    end

    local sourceName = (type(merchant) == 'string' and merchant ~= '') and merchant or nil
    local stale = r.stale and true or false
    if cardUI.key == r.key and cardUI.result == r.result and cardUI.colors == colors
        and cardUI.staleFlag == stale and cardUI.merchant == sourceName then return true end
    cardUI.key, cardUI.result, cardUI.colors, cardUI.staleFlag, cardUI.merchant = r.key, r.result, colors, stale, sourceName
    cardUI.source:SetVisibility(sourceName and VIS_HIT_INVIS or VIS_COLLAPSED)
    if sourceName then setText(cardUI.source, '来源：' .. sourceName, COL.gold) end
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

local function shopButton(ui,ctx,player,win,parent,label,width,cmd,height,stylePath,padR)
    local outer,btn=makeButton(ctx,player,win,label,width,height or 30,function()
        local fn=ui.action
        if fn then fn(cmd) end
    end,stylePath)
    ui.buttons[#ui.buttons+1]=addr(btn)
    addHChild(parent,outer,0,padR ~= nil and padR or 5,2)
    return btn
end

local function shopHandle(ui,ctx,player,win,bar)
    local outer,handleBtn=makeDragHandle(ctx,player,win,30)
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
    ui.btnBuyAll=shopButton(ui,ctx,player,win,bar,'购买全部',80,'buyAll')
    local statusBox,statusText=makeWrappedStatus(ctx,player,win,SHOP_STATUS_WIDTH,COL.status)
    ui.statusBox,ui.statusText=statusBox,statusText
    addVChild(root,statusBox,3,0)
end

local function centerShopConfirm(ui)
    if not ui or not valid(ui.win) then return end
    local vp = viewportInfo(ui.ctx)
    local cx = vp and (vp.width * 0.5) or 640
    local cy = vp and (vp.height * 0.5) or 360
    pcall(function() ui.win:SetAlignmentInViewport({X=0.5, Y=0.5}) end)
    setPanelPosition(ui, cx, cy)
end

local function buildShopConfirm(ui,ctx,player,win,root,vm)
    ui.confirmText=makeText(ctx,player,vm.confirmText or '',PATH_STYLE_S,COL.parchment)
    local txtSlot = addVChild(root,ui.confirmText,4,14)
    pcall(function() if valid(txtSlot) then txtSlot:SetHorizontalAlignment(2) end end)
    local act=spawnWidget('/Script/UMG.HorizontalBox',win)
    act:SetVisibility(VIS_SELF_INVIS)
    local actSlot = addVChild(root,act,2,0)
    pcall(function() if valid(actSlot) then actSlot:SetHorizontalAlignment(2) end end)
    ui.cancel=shopButton(ui,ctx,player,win,act,'取消',92,'confirmCancel',36,PATH_STYLE_S,14)
    ui.confirmBtn=shopButton(ui,ctx,player,win,act,'确定',92,'confirmPay',36,PATH_STYLE_S,0)
    centerShopConfirm(ui)
end

local function createShopUI(ctx,player,vm,kind)
    ensureHooks()
    local isConfirm = kind == 'confirm'
    local padH, padV = isConfirm and 22 or 8, isConfirm and 16 or 5
    local win,root=createToolbarShell(ctx,player,padH,padV,padH,padV,DEFAULT_PANEL_X,DEFAULT_PANEL_Y,600,VIS_VISIBLE)
    local ui={win=win,root=root,ctx=ctx,player=player,playerId=addr(player),buttons={},
        posNorm=parsePosition(vm.position) or shopPosNorm,lastX=DEFAULT_PANEL_X,lastY=DEFAULT_PANEL_Y,
        dragging=nil,visible=true,action=nil,handlers={},kind=kind}
    ui.handlers.onMove=function(pos)
        local p=parsePosition(pos)
        if p then shopPosNorm=p end
        if ui.onMove then ui.onMove(pos) end
    end
    if isConfirm then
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
    local paying=vm.paying==true
    if ui.paying~=paying then
        ui.paying=paying
        if valid(ui.btnBuyAll) then pcall(function() ui.btnBuyAll:SetIsEnabled(not paying) end) end
        if valid(ui.tglAlways) then pcall(function() ui.tglAlways:SetIsEnabled(not paying) end) end
    end
    local txt=type(vm.statusText)=='string' and vm.statusText or ''
    local tone=vm.statusTone or 'status'
    if ui.status~=txt or ui.statusTone~=tone then
        ui.status,ui.statusTone=txt,tone
        if txt~='' then
            setText(ui.statusText,txt,toneColor(tone))
            ui.statusBox:SetVisibility(VIS_HIT_INVIS)
            ui.statusText:SetVisibility(VIS_HIT_INVIS)
        else
            ui.statusBox:SetVisibility(VIS_COLLAPSED)
            ui.statusText:SetVisibility(VIS_COLLAPSED)
        end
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
    if kind=='confirm' then
        centerShopConfirm(ui)
        updateShopConfirm(ui,vm)
    elseif kind=='main' then
        syncPanelPosition(ui,vm)
        updateShopMain(ui,vm)
    end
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

local ADORNMENT_SHORT_LABELS = {
    workbench = '凿石：',
    consumables = '消耗：',
    facet = '刻面：',
    sell = '售卖：',
    buy = '购买：',
}

local function adornmentLabel(f)
    return ADORNMENT_SHORT_LABELS[f.key] or ((f.label or f.key) .. '：')
end

local function resetAdornmentClearConfirm(ui)
    if not ui then return end
    if ui.clearConfirmUntil and ui.clearConfirmUntil > 0 then
        ui.clearConfirmUntil = 0
        if valid(ui.btnClear) then
            setButtonLabel(ui.btnClear, '清空')
            pcall(function() ui.btnClear:SetSelected(false) end)
        end
    end
end

local function buildAdornmentUI(ctx, player, vm, handlers)
    ensureHooks()
    closeAdornment()
    local baseY = DEFAULT_PANEL_Y + 40
    local win, root = createToolbarShell(ctx, player, 8, 6, 8, 6, DEFAULT_PANEL_X, baseY, 650, VIS_VISIBLE)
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
        enabled = vm.enabled ~= false,
        hasAssignments = false,
        clearConfirmUntil = 0,
        visible = true,
    }

    local header = spawnWidget('/Script/UMG.HorizontalBox', win)
    pcall(function() header:SetVisibility(VIS_SELF_INVIS) end)
    local handleBox, handleBtn = makeDragHandle(ctx, player, win, 26)
    ui.handleBtn = handleBtn
    addHChild(header, handleBox, 0, 4, 2)
    addHChild(header, makeText(ctx, player, '饰品自动切换', PATH_STYLE_S, COL.gold), 0, 0, 2)
    addVChild(root, header, 0, 4)

    local controls = spawnWidget('/Script/UMG.HorizontalBox', win)
    pcall(function() controls:SetVisibility(VIS_SELF_INVIS) end)
    local tglEnabled, enabledRec = makeToggle(ctx, player, '自动切换', vm.enabled ~= false, function(on)
        resetAdornmentClearConfirm(ui)
        local fn = ui.handlers and ui.handlers.onToggleEnabled
        if fn then fn(on) end
    end)
    local tglPrompt, promptRec = makeToggle(ctx, player, '提示', vm.prompt ~= false, function(on)
        local fn = ui.handlers and ui.handlers.onTogglePrompt
        if fn then fn(on) end
    end)
    local clearBox, btnClear = makeButton(ctx, player, win, '清空', 72, 26, function()
        if not ui.hasAssignments then return end
        local now = os.clock()
        if not ui.clearConfirmUntil or now >= ui.clearConfirmUntil then
            ui.clearConfirmUntil = now + 3.0
            setButtonLabel(ui.btnClear, '确认清空?')
            pcall(function() ui.btnClear:SetSelected(true) end)
            return
        end
        resetAdornmentClearConfirm(ui)
        local fn = ui.handlers and ui.handlers.onClear
        if fn then fn() end
    end)
    trackAdornmentButton(ui, btnClear)
    local clearRec = btnCallbacks[addr(btnClear)]
    if clearRec then clearRec.panel = ui end
    enabledRec.panel, promptRec.panel = ui, ui
    ui.tglEnabled, ui.tglEnabledRec = tglEnabled, enabledRec
    ui.tglPrompt, ui.tglPromptRec = tglPrompt, promptRec
    ui.btnClear = btnClear
    addHChild(controls, tglEnabled, 0, 6, 2)
    addHChild(controls, tglPrompt, 0, 6, 2)
    addHChild(controls, clearBox, 0, 0, 2)
    addVChild(root, controls, 0, 4)

    local rowsBox = spawnWidget('/Script/UMG.VerticalBox', win)
    pcall(function() rowsBox:SetVisibility(ui.enabled and VIS_SELF_INVIS or VIS_COLLAPSED) end)
    ui.rowsBox = rowsBox
    local initAssigns = vm.assignments or {}
    for _, f in ipairs(vm.functions or {}) do
        local row = spawnWidget('/Script/UMG.HorizontalBox', win)
        pcall(function() row:SetVisibility(VIS_SELF_INVIS) end)
        local lblBox = spawnWidget('/Script/UMG.SizeBox', win)
        pcall(function() lblBox:SetWidthOverride(46) end)
        pcall(function() lblBox:SetVisibility(VIS_SELF_INVIS) end)
        pcall(function() lblBox:SetContent(makeText(ctx, player, adornmentLabel(f), PATH_STYLE_SS, COL.parchment)) end)
        addHChild(row, lblBox, 0, 4, 2)
        local initName = initAssigns[f.key]
        local hasVal = type(initName) == 'string' and initName ~= ''
        local initLabel = hasVal and initName or '未设置'
        local outer, btn = makeButton(ctx, player, win, initLabel, 112, 26, function()
            resetAdornmentClearConfirm(ui)
            local fn = ui.handlers and ui.handlers.onCycle
            if fn then fn(f.key) end
        end)
        trackAdornmentButton(ui, btn)
        addHChild(row, outer, 0, 4, 2)
        pcall(function() btn:SetSelected(hasVal) end)
        local rec = btnCallbacks[addr(btn)]
        if rec then rec.panel, rec.inRows = ui, true end
        addVChild(rowsBox, row, 0, 2)
        ui.rows[f.key] = { btn = btn, lastLabel = initLabel, lastSelected = hasVal }
    end
    addVChild(root, rowsBox, 0, 0)

    ui.info = makeText(ctx, player, '暂无可用方案，请先新建并保存饰品方案', PATH_STYLE_SS, COL.corrupt)
    pcall(function() ui.info:SetVisibility(VIS_COLLAPSED) end)
    addVChild(root, ui.info, 2, 0)
    return ui
end

local function updateAdornmentUI(ui, vm)
    local names = vm.names or {}
    local assigns = vm.assignments or {}
    local wantEnabled = vm.enabled ~= false
    if ui.enabled ~= wantEnabled then
        ui.enabled = wantEnabled
        pcall(function() ui.rowsBox:SetVisibility(wantEnabled and VIS_SELF_INVIS or VIS_COLLAPSED) end)
    end
    if ui.tglEnabledRec and ui.tglEnabledRec.lastOn ~= wantEnabled then
        ui.tglEnabledRec.lastOn = wantEnabled
        pcall(function() ui.tglEnabled:SetIsOn(wantEnabled, false, false) end)
    end
    local wantPrompt = vm.prompt ~= false
    if ui.tglPromptRec and ui.tglPromptRec.lastOn ~= wantPrompt then
        ui.tglPromptRec.lastOn = wantPrompt
        pcall(function() ui.tglPrompt:SetIsOn(wantPrompt, false, false) end)
    end
    local hasAny = false
    for _, f in ipairs(vm.functions or {}) do
        local r = ui.rows[f.key]
        local name = assigns[f.key]
        local hasVal = type(name) == 'string' and name ~= ''
        if hasVal then hasAny = true end
        if r and valid(r.btn) then
            local label = hasVal and name or '未设置'
            if r.lastLabel ~= label then
                r.lastLabel = label
                setButtonLabel(r.btn, label)
            end
            if r.lastSelected ~= hasVal then
                r.lastSelected = hasVal
                pcall(function() r.btn:SetSelected(hasVal) end)
            end
        end
    end
    ui.hasAssignments = hasAny
    if ui.clearEnabled ~= hasAny then
        ui.clearEnabled = hasAny
        pcall(function() ui.btnClear:SetIsEnabled(hasAny) end)
    end
    if ui.clearConfirmUntil and ui.clearConfirmUntil > 0
        and (not hasAny or not wantEnabled or os.clock() >= ui.clearConfirmUntil) then
        resetAdornmentClearConfirm(ui)
    end
    if ui.info then
        local showEmpty = wantEnabled and #names == 0
        if ui.showEmptyInfo ~= showEmpty then
            ui.showEmptyInfo = showEmpty
            pcall(function() ui.info:SetVisibility(showEmpty and VIS_HIT_INVIS or VIS_COLLAPSED) end)
        end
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

local function closeCrusher()
    if not crusherUI then return end
    for k, rec in pairs(tglCallbacks) do
        if rec == crusherUI.tglAutoSleepRec or rec == crusherUI.tglKeepPulvRec then
            tglCallbacks[k] = nil
        end
    end
    if valid(crusherUI.win) then
        pcall(function() crusherUI.win:RemoveFromParent() end)
    end
    crusherUI = nil
end

local function buildCrusherUI(ctx, player, vm, handlers)
    ensureHooks()
    closeCrusher()
    local win, root = createToolbarShell(ctx, player, 8, 6, 8, 6, DEFAULT_PANEL_X, DEFAULT_PANEL_Y, 550, VIS_VISIBLE)
    local ui = {
        win = win,
        root = root,
        ctx = ctx,
        player = player,
        handlers = handlers or {},
        playerId = addr(player),
        posNorm = parsePosition(vm.position),
        defaultX = DEFAULT_PANEL_X,
        defaultY = DEFAULT_PANEL_Y,
        lastX = DEFAULT_PANEL_X,
        lastY = DEFAULT_PANEL_Y,
        dragging = nil,
        visible = true,
    }

    local header = spawnWidget('/Script/UMG.HorizontalBox', win)
    pcall(function() header:SetVisibility(VIS_SELF_INVIS) end)
    local handleBox, handleBtn = makeDragHandle(ctx, player, win, 26)
    ui.handleBtn = handleBtn
    addHChild(header, handleBox, 0, 4, 2)
    addHChild(header, makeText(ctx, player, '破碎机辅助', PATH_STYLE_S, COL.gold), 0, 0, 2)
    addVChild(root, header, 0, 4)

    local row = spawnWidget('/Script/UMG.HorizontalBox', win)
    pcall(function() row:SetVisibility(VIS_SELF_INVIS) end)
    local autoSleepOn = vm.autoSleep == true
    local keepPulvOn = vm.keepPulverize == true
    local tglAutoSleep, autoSleepRec = makeToggle(ctx, player, '睡前自动启动', autoSleepOn, function(on)
        local fn = ui.handlers and ui.handlers.onToggleAutoSleep
        if fn then fn(on) end
    end, PATH_STYLE_SS)
    local tglKeepPulv, keepPulvRec = makeToggle(ctx, player, '彻底粉碎记忆', keepPulvOn, function(on)
        local fn = ui.handlers and ui.handlers.onToggleKeepPulverize
        if fn then fn(on) end
    end, PATH_STYLE_SS)
    autoSleepRec.panel = ui
    keepPulvRec.panel = ui
    ui.tglAutoSleep, ui.tglAutoSleepRec = tglAutoSleep, autoSleepRec
    ui.tglKeepPulv, ui.tglKeepPulvRec = tglKeepPulv, keepPulvRec
    addHChild(row, tglAutoSleep, 0, 8, 2)
    addHChild(row, tglKeepPulv, 0, 0, 2)
    addVChild(root, row, 0, 0)
    return ui
end

function M.updateCrusher(ctx, player, vm, handlers)
    if not vm or vm.hidden or not valid(player) then closeCrusher(); return end
    if needsToolbar(crusherUI, player) then
        closeCrusher()
        crusherUI = buildCrusherUI(ctx or player, player, vm, handlers)
    end
    local ui = crusherUI
    ui.ctx = ctx or player
    ui.player = player
    if handlers then ui.handlers = handlers end
    local wantAuto = vm.autoSleep == true
    if ui.tglAutoSleepRec and ui.tglAutoSleepRec.lastOn ~= wantAuto then
        ui.tglAutoSleepRec.lastOn = wantAuto
        pcall(function() ui.tglAutoSleep:SetIsOn(wantAuto, false, false) end)
    end
    local wantPulv = vm.keepPulverize == true
    if ui.tglKeepPulvRec and ui.tglKeepPulvRec.lastOn ~= wantPulv then
        ui.tglKeepPulvRec.lastOn = wantPulv
        pcall(function() ui.tglKeepPulv:SetIsOn(wantPulv, false, false) end)
    end
    syncPanelPosition(ui, vm)
end

function M.hideCrusher()
    closeCrusher()
end

function M.hasCrusher()
    return crusherUI ~= nil and valid(crusherUI.win)
end

-- 独立可拖动「预切宝石」悬浮窗：仅工作台超重宝石可见，独立记忆窗口位置并逐行展示每颗宝石能力与估价
local function closeFacet()
    if not facetUI then return end
    for key, rec in pairs(btnCallbacks) do
        if rawequal(rec.panel, facetUI) then
            btnCallbacks[key] = nil
        end
    end
    if valid(facetUI.win) then
        pcall(function() facetUI.win:RemoveFromParent() end)
    end
    facetUI = nil
end

local FACET_PANEL_WIDTH = 368

local function buildFacetUI(ctx, player, vm, handlers)
    ensureHooks()
    closeFacet()
    local win, outerRoot = createToolbarShell(ctx, player, 8, 6, 8, 6, DEFAULT_FACET_X, DEFAULT_FACET_Y, 505, VIS_VISIBLE)
    -- 固定内容宽度，防止切法名称或进度文字长短变化把窗口来回撑大缩小
    local frameBox = spawnWidget('/Script/UMG.SizeBox', win)
    pcall(function() frameBox:SetWidthOverride(FACET_PANEL_WIDTH) end)
    pcall(function() frameBox:SetMaxDesiredWidth(FACET_PANEL_WIDTH) end)
    pcall(function() frameBox:SetVisibility(VIS_SELF_INVIS) end)
    local root = spawnWidget('/Script/UMG.VerticalBox', win)
    pcall(function() root:SetVisibility(VIS_SELF_INVIS) end)
    pcall(function() frameBox:SetContent(root) end)
    addVChild(outerRoot, frameBox, 0, 0)

    local ui = {
        win = win,
        root = root,
        frameBox = frameBox,
        ctx = ctx,
        player = player,
        handlers = handlers or {},
        playerId = addr(player),
        posNorm = parsePosition(vm.position),
        defaultX = DEFAULT_FACET_X,
        defaultY = DEFAULT_FACET_Y,
        lastX = DEFAULT_FACET_X,
        lastY = DEFAULT_FACET_Y,
        dragging = nil,
        customTarget = false,
        facetSawActive = false,
        visible = true,
    }
    local function fireFacet(cmd)
        local fn = ui.handlers and ui.handlers.onAction
        if fn then fn(cmd) end
    end
    local function fireFacetSaw(cmd)
        local fn = ui.handlers and ui.handlers.onSawAction
        if fn then fn(cmd) end
    end
    local function makeWrappedText(str, stylePath, color)
        local w = makeText(ctx, player, str, stylePath, color)
        pcall(function() if valid(w.TextBlock) then w.TextBlock:SetAutoWrapText(true) end end)
        return w
    end

    local header = spawnWidget('/Script/UMG.HorizontalBox', win)
    pcall(function() header:SetVisibility(VIS_SELF_INVIS) end)
    local handleBox, handleBtn = makeDragHandle(ctx, player, win, 26)
    ui.handleBtn = handleBtn
    local headerWeightText = makeText(ctx, player, vm.headerWeight or '', PATH_STYLE_SS, COL.parchment)
    addHChild(header, handleBox, 0, 6, 2)
    addHChild(header, makeText(ctx, player, '预切宝石', PATH_STYLE_S, COL.gold), 0, 10, 2)
    addHChild(header, headerWeightText, 0, 0, 2)
    addVChild(root, header, 0, 4)

    local bar = spawnWidget('/Script/UMG.HorizontalBox', win)
    pcall(function() bar:SetVisibility(VIS_SELF_INVIS) end)
    -- 按「执行(虚影/重算) · 策略(颗数/排序) · 翻页(‹/›)」三组拉开视觉间距，降低 6 按钮扫读负担
    local fToggleBox, btnToggle = makeButton(ctx, player, win, '切法虚影', 76, 26, function() fireFacet('toggle') end, PATH_STYLE_SS)
    local fRecalcBox, btnRecalc = makeButton(ctx, player, win, '重算', 62, 26, function() fireFacet('recalc') end, PATH_STYLE_SS)
    local fSplitBox, btnSplit   = makeButton(ctx, player, win, '切1颗', 52, 26, function() fireFacet('cycleSplit') end, PATH_STYLE_SS)
    local fSortBox, btnSort     = makeButton(ctx, player, win, '最大能力', 74, 26, function() fireFacet('toggleSort') end, PATH_STYLE_SS)
    local fPrevBox, btnPrev     = makeButton(ctx, player, win, '‹', 26, 26, function() fireFacet('prev') end, PATH_STYLE_SS)
    local fNextBox, btnNext     = makeButton(ctx, player, win, '›', 26, 26, function() fireFacet('next') end, PATH_STYLE_SS)
    addHChild(bar, fToggleBox, 0, 3, 2)
    addHChild(bar, fRecalcBox, 0, 8, 2)
    addHChild(bar, fSplitBox, 0, 3, 2)
    addHChild(bar, fSortBox, 0, 8, 2)
    addHChild(bar, fPrevBox, 0, 3, 2)
    addHChild(bar, fNextBox, 0, 0, 2)
    addVChild(root, bar, 0, 0)

    local weightBar = spawnWidget('/Script/UMG.HorizontalBox', win)
    pcall(function() weightBar:SetVisibility(VIS_SELF_INVIS) end)
    local fWDownBox, btnWDown   = makeButton(ctx, player, win, '-5g', 46, 24, function() fireFacet('weightDown') end, PATH_STYLE_SS)
    local weightText            = makeText(ctx, player, vm.weightLabel or '上限', PATH_STYLE_SS, COL.parchment)
    local fWUpBox, btnWUp       = makeButton(ctx, player, win, '+5g', 46, 24, function() fireFacet('weightUp') end, PATH_STYLE_SS)
    local fWResetBox, btnWReset = makeButton(ctx, player, win, '恢复上限', 72, 24, function() fireFacet('weightReset') end, PATH_STYLE_SS)
    pcall(function() fWResetBox:SetVisibility(VIS_COLLAPSED) end)
    addHChild(weightBar, fWDownBox, 0, 6, 2)
    addHChild(weightBar, weightText, 0, 6, 2)
    addHChild(weightBar, fWUpBox, 0, 8, 2)
    addHChild(weightBar, fWResetBox, 0, 0, 2)
    addVChild(root, weightBar, 3, 0)

    local infoText = makeWrappedText('', PATH_STYLE_SS, COL.gold)
    addVChild(root, infoText, 4, 0)

    local metricText = makeWrappedText('', PATH_STYLE_SS, COL.activeLow)
    pcall(function() metricText:SetVisibility(VIS_COLLAPSED) end)
    addVChild(root, metricText, 2, 0)

    local pieceTexts = {}
    for i = 1, 3 do
        local pt = makeWrappedText('', PATH_STYLE_SS, COL.parchment)
        pcall(function() pt:SetVisibility(VIS_COLLAPSED) end)
        addVChild(root, pt, 1, 0)
        pieceTexts[i] = pt
    end

    local sawAlignRow = spawnWidget('/Script/UMG.HorizontalBox', win)
    pcall(function() sawAlignRow:SetVisibility(VIS_COLLAPSED) end)
    local align1Box, btnAlign1 = makeButton(ctx, player, win, '对准分割', 112, 24, function() fireFacetSaw('alignSplit1') end, PATH_STYLE_SS)
    local align2Box, btnAlign2 = makeButton(ctx, player, win, '对准刀2', 112, 24, function() fireFacetSaw('alignSplit2') end, PATH_STYLE_SS)
    pcall(function() align2Box:SetVisibility(VIS_COLLAPSED) end)
    addHChild(sawAlignRow, align1Box, 0, 6, 2)
    addHChild(sawAlignRow, align2Box, 0, 0, 2)
    addVChild(root, sawAlignRow, 4, 0)

    local sawHintText = makeWrappedText('', PATH_STYLE_SS, COL.ok)
    pcall(function() sawHintText:SetVisibility(VIS_COLLAPSED) end)
    addVChild(root, sawHintText, 2, 0)

    local bannerText = makeWrappedText('', PATH_STYLE_SS, COL.status)
    pcall(function() bannerText:SetVisibility(VIS_COLLAPSED) end)
    addVChild(root, bannerText, 2, 0)

    ui.btnToggle, ui.btnRecalc, ui.btnSplit = btnToggle, btnRecalc, btnSplit
    ui.btnSort, ui.btnPrev, ui.btnNext = btnSort, btnPrev, btnNext
    ui.btnWDown, ui.weightText, ui.btnWUp = btnWDown, weightText, btnWUp
    ui.fWResetBox, ui.btnWReset = fWResetBox, btnWReset
    ui.headerWeightText = headerWeightText
    ui.infoText, ui.metricText = infoText, metricText
    ui.pieceTexts, ui.lastPieces = pieceTexts, { '', '', '' }
    ui.sawAlignRow, ui.align1Box, ui.align2Box = sawAlignRow, align1Box, align2Box
    ui.btnAlign1, ui.btnAlign2 = btnAlign1, btnAlign2
    ui.sawHintText, ui.bannerText = sawHintText, bannerText

    for _, btn in ipairs({ btnToggle, btnRecalc, btnSplit, btnSort, btnPrev, btnNext, btnWDown, btnWUp }) do
        local rec = btnCallbacks[addr(btn)]
        if rec then rec.panel = ui end
    end
    local resetRec = btnCallbacks[addr(btnWReset)]
    if resetRec then resetRec.panel, resetRec.inWeightReset = ui, true end
    for _, btn in ipairs({ btnAlign1, btnAlign2 }) do
        local rec = btnCallbacks[addr(btn)]
        if rec then rec.panel, rec.inFacetSaw = ui, true end
    end
    return ui
end

function M.updateFacet(ctx, player, vm, handlers)
    if not vm or vm.eligible ~= true or not valid(player) then
        closeFacet()
        return
    end
    if needsToolbar(facetUI, player) then
        facetUI = buildFacetUI(ctx or player, player, vm, handlers)
    end
    local ui = facetUI
    ui.ctx = ctx or player
    ui.player = player
    if handlers then ui.handlers = handlers end
    if not ui.visible then
        ui.visible = true
        pcall(function() ui.win:SetVisibility(VIS_VISIBLE) end)
    end
    syncPanelPosition(ui, vm)

    local tLabel = vm.toggleLabel or '切法虚影'
    if ui.toggleLabel ~= tLabel then
        ui.toggleLabel = tLabel
        setButtonLabel(ui.btnToggle, tLabel)
    end
    local tSel = (vm.busy == true) or (vm.hasResult == true and vm.visible == true)
    if ui.toggleSel ~= tSel then
        ui.toggleSel = tSel
        pcall(function() ui.btnToggle:SetSelected(tSel) end)
    end
    local sLabel = vm.sortLabel or '最大能力'
    if ui.sortLabel ~= sLabel then
        ui.sortLabel = sLabel
        setButtonLabel(ui.btnSort, sLabel)
    end
    local spLabel = '切' .. (vm.splitLabel or '1颗')
    if ui.splitLabel ~= spLabel then
        ui.splitLabel = spLabel
        setButtonLabel(ui.btnSplit, spLabel)
    end
    local customTarget = vm.customTarget == true
    local wLabel = vm.weightLabel or '上限'
    if ui.weightLabel ~= wLabel or ui.customTarget ~= customTarget then
        ui.weightLabel = wLabel
        setText(ui.weightText, wLabel, customTarget and COL.gold or COL.parchment)
    end
    if ui.customTarget ~= customTarget then
        ui.customTarget = customTarget
        pcall(function() ui.fWResetBox:SetVisibility(customTarget and VIS_SELF_INVIS or VIS_COLLAPSED) end)
    end
    local canWReset = customTarget and not vm.busy
    if ui.canWReset ~= canWReset then
        ui.canWReset = canWReset
        pcall(function() ui.btnWReset:SetIsEnabled(canWReset) end)
    end
    local canWDown = vm.canWeightDown == true
    if ui.canWDown ~= canWDown then
        ui.canWDown = canWDown
        pcall(function() ui.btnWDown:SetIsEnabled(canWDown) end)
    end
    local canWUp = vm.canWeightUp == true
    if ui.canWUp ~= canWUp then
        ui.canWUp = canWUp
        pcall(function() ui.btnWUp:SetIsEnabled(canWUp) end)
    end
    local canRecalc = vm.canRecalc == true
    if ui.canRecalc ~= canRecalc then
        ui.canRecalc = canRecalc
        pcall(function() ui.btnRecalc:SetIsEnabled(canRecalc) end)
    end
    local rLabel = vm.recalcLabel or '重算'
    if ui.recalcLabel ~= rLabel then
        ui.recalcLabel = rLabel
        setButtonLabel(ui.btnRecalc, rLabel)
    end
    local stale = vm.stale == true and canRecalc
    if ui.stale ~= stale then
        ui.stale = stale
        pcall(function() ui.btnRecalc:SetSelected(stale) end)
    end
    local canCycle = vm.canCycle == true
    if ui.canCycle ~= canCycle then
        ui.canCycle = canCycle
        pcall(function() ui.btnPrev:SetIsEnabled(canCycle) end)
        pcall(function() ui.btnNext:SetIsEnabled(canCycle) end)
    end
    local hw = vm.headerWeight or ''
    if ui.headerWeight ~= hw then
        ui.headerWeight = hw
        setText(ui.headerWeightText, hw, COL.parchment)
    end
    local info = vm.infoText or ''
    if ui.info ~= info or ui.infoStale ~= (vm.stale == true) then
        ui.info, ui.infoStale = info, (vm.stale == true)
        setText(ui.infoText, info, vm.stale and COL.status or COL.gold)
    end
    local metric = vm.metricText or ''
    if ui.metric ~= metric then
        ui.metric = metric
        if metric ~= '' then
            setText(ui.metricText, metric, COL.activeLow)
            ui.metricText:SetVisibility(VIS_HIT_INVIS)
        else
            ui.metricText:SetVisibility(VIS_COLLAPSED)
        end
    end
    local lines = type(vm.pieceLines) == 'table' and vm.pieceLines or nil
    for i = 1, 3 do
        local txt = (lines and lines[i]) or ''
        if ui.lastPieces[i] ~= txt then
            ui.lastPieces[i] = txt
            local w = ui.pieceTexts[i]
            if txt ~= '' then
                setText(w, txt, COL.parchment)
                w:SetVisibility(VIS_HIT_INVIS)
            else
                w:SetVisibility(VIS_COLLAPSED)
            end
        end
    end

    -- 持线锯且存在分割方案时，直接在预切窗底部提供一键对准与锁定指引
    local saw = type(vm.saw) == 'table' and vm.saw.active == true and vm.saw or nil
    local sp = type(vm.splitPlanes) == 'table' and vm.splitPlanes or (saw and type(saw.splitPlanes) == 'table' and saw.splitPlanes or nil)
    local spCount = (saw and sp) and #sp or 0
    local showSawAlign = spCount >= 1
    if ui.facetSawActive ~= showSawAlign then
        ui.facetSawActive = showSawAlign
        pcall(function() ui.sawAlignRow:SetVisibility(showSawAlign and VIS_SELF_INVIS or VIS_COLLAPSED) end)
    end
    local sawHint = ''
    local sawHintColor = COL.ok
    local lockedPlane = nil
    if showSawAlign then
        local sawLocked = saw.locked == true
        if ui.facetSawLocked ~= sawLocked then
            ui.facetSawLocked = sawLocked
            pcall(function() ui.btnAlign1:SetIsEnabled(not sawLocked) end)
            pcall(function() ui.btnAlign2:SetIsEnabled(not sawLocked) end)
        end
        if ui.facetSawCount ~= spCount then
            ui.facetSawCount = spCount
            pcall(function() ui.align2Box:SetVisibility(spCount >= 2 and VIS_SELF_INVIS or VIS_COLLAPSED) end)
        end
        local function matchesLocked(pl)
            if not pl or saw.lockedPlaneIndex ~= pl.id then return false end
            if saw.lockedPlaneK ~= nil and pl.voxelK ~= nil then
                return saw.lockedPlaneK == pl.voxelK
            end
            return true
        end
        local sel1 = matchesLocked(sp[1])
        local sel2 = spCount >= 2 and matchesLocked(sp[2])
        local a1Label
        if spCount >= 2 then
            a1Label = sel1 and '已锁刀1·解锁' or '对准刀1'
        else
            a1Label = sel1 and '已锁·点解锁' or '对准分割'
        end
        if ui.align1Label ~= a1Label then
            ui.align1Label = a1Label
            setButtonLabel(ui.btnAlign1, a1Label)
        end
        if ui.align1Sel ~= sel1 then
            ui.align1Sel = sel1
            pcall(function() ui.btnAlign1:SetSelected(sel1) end)
        end
        if spCount >= 2 then
            local a2Label = sel2 and '已锁刀2·解锁' or '对准刀2'
            if ui.align2Label ~= a2Label then
                ui.align2Label = a2Label
                setButtonLabel(ui.btnAlign2, a2Label)
            end
            if ui.align2Sel ~= sel2 then
                ui.align2Sel = sel2
                pcall(function() ui.btnAlign2:SetSelected(sel2) end)
            end
        end
        if sel1 then
            lockedPlane = sp[1]
            lockedPlane._colorTag = (spCount >= 2) and '(青面)' or ''
        elseif sel2 then
            lockedPlane = sp[2]
            lockedPlane._colorTag = '(黄面)'
        end
    end

    local sawCut = (saw and vm.visible == true and type(vm.sawCut) == 'table') and vm.sawCut or nil
    if sawCut and sawCut.overall == 'hit' then
        local hitTag = '虚影'
        if (vm.splitCount or 1) > 1 and type(sawCut.hitPieces) == 'table' and #sawCut.hitPieces > 0 then
            local badges = { '①', '②', '③' }
            local parts = {}
            for i = 1, #sawCut.hitPieces do
                local idx = sawCut.hitPieces[i]
                parts[#parts + 1] = badges[idx] or ('#' .. tostring(idx))
            end
            hitTag = table.concat(parts, '')
        end
        local warnMsg = ('[危险] 会切到%s（切入 %.1f 格）'):format(hitTag, sawCut.maxDepth or 0)
        if lockedPlane and type(saw.snapDeltaK) == 'number' and saw.snapDeltaK ~= 0 then
            sawHint = ('%s · 距建议面 %d 格'):format(warnMsg, math.abs(saw.snapDeltaK))
        else
            sawHint = warnMsg
        end
        sawHintColor = COL.corrupt
    elseif lockedPlane then
        local lbl = (lockedPlane.label or '分割面') .. (lockedPlane._colorTag or '')
        if saw.snapDeltaK == 0 then
            if sawCut then
                sawHint = ('[安全] 已对准 %s · 距虚影 %.1f 格'):format(lbl, sawCut.minGap or 0)
            else
                sawHint = ('已精确对准 %s 切割面 · 可直接下锯（再点解锁）'):format(lbl)
            end
            sawHintColor = COL.ok
        elseif type(saw.snapDeltaK) == 'number' then
            local gapTag = sawCut and (sawCut.overall == 'grazing' and (' · 贴边 %.1f 格'):format(sawCut.minGap or 0)
                or (' · 安全 %.1f 格'):format(sawCut.minGap or 0)) or '（移至半透明面）'
            sawHint = ('已锁 %s · 距建议面 %d 格%s'):format(lbl, math.abs(saw.snapDeltaK), gapTag)
            sawHintColor = COL.gold
        else
            sawHint = ('已锁定 %s · 瞄准半透明切割面下刀（再点解锁）'):format(lbl)
            sawHintColor = COL.ok
        end
    elseif sawCut then
        if sawCut.overall == 'grazing' then
            sawHint = ('[贴边] 紧贴虚影边缘（距 %.1f 格）'):format(sawCut.minGap or 0)
            sawHintColor = COL.gold
        else
            sawHint = ('[安全] 线锯安全 · 距虚影 %.1f 格'):format(sawCut.minGap or 0)
            sawHintColor = COL.ok
        end
    end
    if ui.sawHint ~= sawHint or ui.sawHintColor ~= sawHintColor then
        ui.sawHint, ui.sawHintColor = sawHint, sawHintColor
        if sawHint ~= '' then
            setText(ui.sawHintText, sawHint, sawHintColor)
            ui.sawHintText:SetVisibility(VIS_HIT_INVIS)
        else
            ui.sawHintText:SetVisibility(VIS_COLLAPSED)
        end
    end
    local bTxt = type(vm.bannerText) == 'string' and vm.bannerText or ''
    local bTone = vm.bannerTone or 'status'
    if ui.banner ~= bTxt or ui.bannerTone ~= bTone then
        ui.banner, ui.bannerTone = bTxt, bTone
        if bTxt ~= '' then
            setText(ui.bannerText, bTxt, toneColor(bTone))
            ui.bannerText:SetVisibility(VIS_HIT_INVIS)
        else
            ui.bannerText:SetVisibility(VIS_COLLAPSED)
        end
    end
end

function M.hideFacet()
    closeFacet()
end

function M.hasFacet()
    return facetUI ~= nil and valid(facetUI.win)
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
    closeFacet()
    closeAdornment()
    closeCrusher()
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
    closeFacet()
    closeAdornment()
    closeCrusher()
    closeToast()
    shopPosNorm=nil
    btnCallbacks = {}
    tglCallbacks = {}
    hooksReady = false
    counterUI = nil
    workbenchUI = nil
    cardUI = nil
    oreTags = {}
    lastAnimFrame = nil
    anyBtnPressed = false
    nextInputPoll = 0
    taskWidgetsByClass = {}
    taskNextScanByClass = {}
    taskScannedByClass = {}
    taskRectCache = {}
    cachedSlateLib = nil
    cachedLayoutLib = nil
    cachedGcmcLib = nil
    cachedKSL = nil
    loggedTagDiag = false
end

return M
