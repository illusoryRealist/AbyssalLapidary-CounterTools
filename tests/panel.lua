-- 从补丁根目录运行 lua tests/panel.lua：拖动、位置归一化、放大镜按钮与独立面板回归
package.path = './Mods/CounterTools/Scripts/?.lua;' .. package.path

local function vec(x, y, z) return {X = x, Y = y, Z = z} end
local function obj(t)
    t = t or {}
    function t:IsValid() return not self.destroyed end
    function t:GetAddress() return tostring(self) end
    return t
end

function FText(s) return {ToString = function() return tostring(s) end} end
function FName(s) return s end

local now = 0
os.clock = function() return now end

-- 视口用像素尺寸与 DPI 缩放共同表示，与实机 UMG 逻辑坐标一致。
local viewLogical = {W = 1000, H = 600}
local viewScale = 1.5
local mouseLogical = {X = 0, Y = 0}
local panelW, panelH = 420, 40
local posWrites = 0

local hooks = {}
local createdButtons, createdToggles, createdTexts, viewportWidgets = {}, {}, {}, {}

local layout = obj()
function layout:GetViewportScale() return viewScale end
function layout:GetViewportSize() return vec(viewLogical.W * viewScale, viewLogical.H * viewScale) end
function layout:GetMousePositionOnViewport() return vec(mouseLogical.X,mouseLogical.Y) end

local wbl = obj()
local gs = obj()
local ksl = obj()
function ksl:MakeSoftObjectPath(p) return {AssetPath = p} end
function ksl:Conv_SoftObjPathToSoftObjRef(sop) return sop end
function ksl:LoadAsset_Blocking(ref) return obj({_path = ref.AssetPath, FontInfo = {Size = 16}}) end
function ksl:SetTextPropertyByName(target, prop, value)
    assert(prop == 'Text')
    target._safeText = value
end

local classCache = {}
local function classAsset(path)
    if not classCache[path] then
        classCache[path] = obj({_path = path, FontInfo = {Size = 16}})
    end
    return classCache[path]
end

function StaticFindObject(path)
    if path == '/Script/UMG.Default__WidgetLayoutLibrary' then return layout end
    if path == '/Script/UMG.Default__WidgetBlueprintLibrary' then return wbl end
    if path == '/Script/Engine.Default__GameplayStatics' then return gs end
    if path == '/Script/Engine.Default__KismetSystemLibrary' then return ksl end
    return classAsset(path)
end
function RegisterHook(name, fn) hooks[name] = fn end

local function makeBaseWidget(kind)
    local w = obj({_kind = kind, _vis = 0, _children = {}, _w = nil, _h = nil})
    function w:SetVisibility(v) self._vis = v end
    function w:RemoveFromParent()
        self._removed = true
        for i, item in ipairs(viewportWidgets) do
            if item == self then table.remove(viewportWidgets, i); break end
        end
    end
    function w:GetParent() return self._parent end
    function w:SetContent(c)
        self._content = c
        if type(c) == 'table' then c._parent = self end
        return obj()
    end
    function w:AddChildToVerticalBox(c)
        self._children[#self._children + 1] = c
        c._parent = self
        return obj({SetPadding = function() end, SetHorizontalAlignment = function() end})
    end
    function w:AddChildToHorizontalBox(c)
        self._children[#self._children + 1] = c
        c._parent = self
        return obj({SetPadding = function() end, SetVerticalAlignment = function() end})
    end
    function w:SetWidthOverride(v) self._w = v end
    function w:SetHeightOverride(v) self._h = v end
    function w:SetMaxDesiredWidth(v) self._maxW = v end
    function w:SetAnchorsInViewport(v) self._anchors = v end
    function w:SetAlignmentInViewport(v) self._align = v end
    function w:SetPositionInViewport(p, dpi)
        self._pos = p
        self._dpi = dpi
        if self._kind == 'Window' then posWrites = posWrites + 1 end
    end
    function w:AddToViewport(z)
        self._z, self._removed = z, false
        viewportWidgets[#viewportWidgets + 1] = self
    end
    function w:IsInViewport() return self._z ~= nil and not self._removed end
    function w:GetDesiredSize()
        if self._kind == 'Window' then return vec(panelW, panelH) end
        return vec(self._w or (self.TextBlock and 96 or 100), self._h or 30)
    end
    function w:SetRenderOpacity(v) self._opacity = v end
    function w:Refresh() end
    return w
end

local function makeTextBlock()
    local b = obj({text = '', _vis = 0})
    function b:SetText(t) self.text = t:ToString() end
    function b:GetText() return FText(self.text) end
    function b:SetColorAndOpacity(sc) self.color = sc.SpecifiedColor end
    function b:SetAutoWrapText(v) self.wrap = v end
    function b:GetParent() return self._parent end
    function b:SetVisibility(v) self._vis = v end
    function b:SetFont(f) self.font = f end
    function b:SetShadowColorAndOpacity(v) self.shadow = v end
    function b:SetShadowOffset(v) self.offset = v end
    return b
end

local function makeTextWidget()
    local w = makeBaseWidget('Text')
    local block = makeTextBlock()
    w.Host = makeBaseWidget('SizeBox')
    w.Host:SetContent(block)
    block._parent = w.Host
    w.TextBlock = block
    createdTexts[#createdTexts + 1] = w
    return w
end

local function makeWindowWidget()
    local w = makeBaseWidget('Window')
    w.NamedSlot = makeBaseWidget('NamedSlot')
    w.NamedSlot._parent = w
    w.Border = obj({SetPadding = function() end})
    function w:SetWindowStyle(v) self._style = v end
    function w:RefreshWindowStyle() end
    return w
end

local function makeButtonWidget()
    local w = makeBaseWidget('Button')
    local txt = makeTextWidget()
    w.DisplayText = txt
    w.WBP_GCMCText = txt
    w.Button = obj({_pressed = false, IsPressed = function(self) return self._pressed end})
    function w:SetSelected(v) self._selected = v end
    function w:SetEnable(v) self._enabled = v end
    function w:SetIsEnabled(v) self._isEnabled = v end
    createdButtons[#createdButtons + 1] = w
    return w
end

local function makeToggleWidget()
    local w = makeBaseWidget('Toggle')
    w.IsOn = false
    w.Button_Hit = obj({IsFocusable = true})
    function w:SetText(t) self._label = t:ToString() end
    function w:SetIsOn(v) self.IsOn = v and true or false end
    createdToggles[#createdToggles + 1] = w
    return w
end

function wbl:Create(_, cls, _player)
    if cls._path:find('WBP_GCMCWindow', 1, true) then return makeWindowWidget() end
    if cls._path:find('WBP_GCMCButton', 1, true) then return makeButtonWidget() end
    if cls._path:find('WBP_GCMCToggle', 1, true) then return makeToggleWidget() end
    if cls._path:find('WBP_GCMCText', 1, true) then return makeTextWidget() end
    return makeBaseWidget('UserWidget')
end

function gs:SpawnObject(cls, _outer)
    if cls._path == '/Script/UMG.TextBlock' then return makeTextBlock() end
    return makeBaseWidget(cls._path or 'UMG')
end

local panel = require('panel')

local function ownerWindow(widget)
    local p = widget
    while p do
        if p._kind == 'Window' then return p end
        p = p._parent
    end
end

local function findButton(label, win)
    for _, b in ipairs(createdButtons) do
        if b.DisplayText.TextBlock.text == label and (not win or ownerWindow(b) == win) then
            return b
        end
    end
end

local function findToggle(label, win)
    for _, t in ipairs(createdToggles) do
        if (t._label or '') == label and (not win or ownerWindow(t) == win) then
            return t
        end
    end
end

local function findText(text, win)
    for _, t in ipairs(createdTexts) do
        if t.TextBlock.text == text and (not win or ownerWindow(t) == win) then
            return t
        end
    end
end

local function click(btn)
    now = now + 1
    btn.Button._pressed = true
    panel.pollInputs()
    btn.Button._pressed = false
    panel.pollInputs()
end

local function press(btn)
    btn.Button._pressed = true
    panel.pollInputs()
end

local function release(btn)
    btn.Button._pressed = false
    panel.pollInputs()
end

local function resetAll()
    panel._resetForTest()
    createdButtons, createdToggles, createdTexts, viewportWidgets = {}, {}, {}, {}
    hooks = {}
    posWrites = 0
    viewLogical = {W = 1000, H = 600}
    viewScale = 1.5
    mouseLogical = {X = 0, Y = 0}
    panelW, panelH = 420, 40
end

local function makeHandlers()
    local h = {calls = {inspect = 0, light = 0, pin = 0, coat = 0, loupe = 0, chain = 0, autoInspect = 0, settings = 0, saw = 0, move = 0}, moves = {}}
    h.onInspect = function() h.calls.inspect = h.calls.inspect + 1 end
    h.onToggleLight = function() h.calls.light = h.calls.light + 1 end
    h.onTogglePin = function() h.calls.pin = h.calls.pin + 1 end
    h.onToggleAutoInspect = function() h.calls.autoInspect = h.calls.autoInspect + 1 end
    h.onToggleSettings = function() h.calls.settings = h.calls.settings + 1 end
    h.onLoupe = function() h.calls.loupe = h.calls.loupe + 1 end
    h.onTogglePrecisionChain = function() h.calls.chain = h.calls.chain + 1 end
    h.onSawAction = function(cmd) h.calls.saw = h.calls.saw + 1; h.calls.sawCmd = cmd end
    h.onMove = function(pos)
        h.calls.move = h.calls.move + 1
        h.moves[#h.moves + 1] = pos
    end
    return h
end

local function counterVM(over)
    local vm = {lit = false, coatOn = true, lightBusy = false, showTags = true, pinInfo = true,
        statusText = nil, position = nil, loupeBusy = false, autoInspect = false}
    for k, v in pairs(over or {}) do vm[k] = v end
    return vm
end

local function workbenchVM(over)
    local vm = {polishEnabled = false, polishDesc = nil, polishWarn = false, coatOn = true, lightBusy = false,
        showTags = true, pinInfo = true, statusText = nil, position = nil, loupeBusy = false,
        precisionEnabled = false, precisionChainEnabled = false, drillEnabled = false,
        autoInspect = false, settingsOpen = false}
    for k, v in pairs(over or {}) do vm[k] = v end
    return vm
end

local function near(a, b) return math.abs(a - b) < 1e-6 end
local function inBounds(win, maxX, maxY)
    assert(win._pos, 'panel has no viewport position')
    assert(win._pos.X >= 0 and win._pos.Y >= 0, ('negative position %.2f,%.2f'):format(win._pos.X, win._pos.Y))
    assert(win._pos.X <= maxX + 1e-6 and win._pos.Y <= maxY + 1e-6,
        ('outside movable space %.2f,%.2f > %.2f,%.2f'):format(win._pos.X, win._pos.Y, maxX, maxY))
end

local failures = 0
local function check(name, f)
    local ok, err = pcall(f)
    if not ok then failures = failures + 1 end
    print(ok and 'PASS' or 'FAIL', name, err or '')
end

check('both toolbars keep existing controls, add handle/loupe and start below time bar', function()
    resetAll()
    local h = makeHandlers()
    local ctx, player = obj(), obj()
    panel.updateCounter(ctx, player, counterVM(), h)
    local counterWin = viewportWidgets[1]
    assert(counterWin and counterWin._pos.X == 24 and counterWin._pos.Y == 140, 'counter default is not shifted down')
    assert(counterWin._pos.Y > 88, 'old toolbar height still overlaps time bar')
    local handle = findButton('≡', counterWin)
    assert(handle and handle._vis ~= 1, 'counter drag handle missing or hidden')
    assert(findButton('放大镜', counterWin), 'counter loupe button missing')
    assert(findButton('一键检测', counterWin) and findButton('表面照色', counterWin), 'counter tool buttons lost')
    assert(findToggle('显示悬浮', counterWin) and findToggle('自动检测', counterWin), 'counter toggles lost')
    assert(not findToggle('显示照色', counterWin), 'removed counter color toggle still present')

    local h2 = makeHandlers()
    panel.updateWorkbench(ctx, player, workbenchVM(), h2)
    local benchWin = viewportWidgets[2]
    assert(benchWin and benchWin._pos.X == 24 and benchWin._pos.Y == 140, 'workbench default is not shifted down')
    assert(findButton('≡', benchWin) and findButton('放大镜', benchWin), 'workbench handle/loupe missing')
    assert(findButton('一键检测', benchWin) and findButton('隐藏照色', benchWin) and findButton('设置', benchWin), 'workbench tool buttons lost')
    assert(findToggle('显示悬浮', benchWin) and findToggle('自动检测', benchWin) and not findToggle('抛光石全抛', benchWin) and not findToggle('显示照色', benchWin), 'workbench toggles lost or obsolete toggle present')
    assert(counterWin ~= benchWin and findButton('≡', counterWin) ~= findButton('≡', benchWin), 'panels share widgets')
end)

check('drag handle moves continuously outside handle and saves once on release', function()
    resetAll()
    local h = makeHandlers()
    local ctx, player = obj(), obj()
    panel.updateCounter(ctx, player, counterVM(), h)
    local win = viewportWidgets[1]
    local handle = findButton('≡', win)
    local maxX, maxY = viewLogical.W - panelW, viewLogical.H - panelH -- 580, 560

    mouseLogical = {X = 30, Y = 150}
    press(handle)
    assert(h.calls.move == 0 and win._pos.X == 24 and win._pos.Y == 140, 'press moved or saved too early')

    mouseLogical = {X = 130, Y = 250}
    panel.pollInputs()
    assert(near(win._pos.X, 124) and near(win._pos.Y, 240), 'drag did not follow first move')
    assert(h.calls.move == 0, 'saved during drag')

    -- 指针已离开手柄（手柄约在 24..48，140..170），仍应继续拖动。
    mouseLogical = {X = 300, Y = 320}
    panel.pollInputs()
    assert(near(win._pos.X, 294) and near(win._pos.Y, 310), 'drag stopped after leaving handle')

    mouseLogical = {X = 900, Y = 900}
    panel.pollInputs()
    assert(near(win._pos.X, maxX) and near(win._pos.Y, maxY), 'drag was not clamped to screen')
    inBounds(win, maxX, maxY)

    release(handle)
    assert(h.calls.move == 1, 'release did not save exactly once')
    local saved = h.moves[1]
    assert(saved.x == 1 and saved.y == 1 and saved.X == nil and saved.Y == nil, 'onMove must use lowercase x/y')
    panel.pollInputs()
    mouseLogical = {X = 200, Y = 200}
    panel.pollInputs()
    assert(h.calls.move == 1 and near(win._pos.X, maxX) and near(win._pos.Y, maxY), 'released drag stayed stuck')

    -- 从当前右下角回拖到中间，检查非边界归一化值。
    mouseLogical = {X = 600, Y = 570}
    press(handle)
    mouseLogical = {X = 500, Y = 500}
    panel.pollInputs()
    assert(near(win._pos.X, 480) and near(win._pos.Y, 490), 'second drag did not track')
    release(handle)
    assert(h.calls.move == 2, 'second release did not save once')
    local p = h.moves[2]
    assert(near(p.x, 480 / maxX) and near(p.y, 490 / maxY), 'normalized position mismatch')
    assert(h.calls.inspect == 0 and h.calls.light == 0 and h.calls.loupe == 0, 'drag handle triggered other buttons')
end)

check('loupe button toggles label with loupeBusy and keeps other actions working', function()
    resetAll()
    local ctx, player = obj(), obj()
    local h = makeHandlers()
    panel.updateCounter(ctx, player, counterVM(), h)
    local win = viewportWidgets[1]
    local inspect, light, loupe = findButton('一键检测', win), findButton('表面照色', win), findButton('放大镜', win)
    assert(inspect and light and loupe, 'missing counter buttons')

    click(inspect)
    click(light)
    click(loupe)
    assert(h.calls.inspect == 1 and h.calls.light == 1 and h.calls.loupe == 1, 'counter button callbacks broken')

    panel.updateCounter(ctx, player, counterVM({loupeBusy = true, statusText = '鉴定中 1/2'}), h)
    assert(findButton('取消鉴定', win) and not findButton('放大镜', win), 'busy loupe label missing')
    assert(loupe._selected == true, 'busy loupe not marked active')
    local st = findText('鉴定中 1/2', win)
    assert(st and st._vis ~= 1, 'statusText lost during loupe')

    panel.updateCounter(ctx, player, counterVM({loupeBusy = false}), h)
    assert(findButton('放大镜', win) and not findButton('取消鉴定', win), 'idle loupe label missing')
    assert(loupe._selected == false)

    -- 工作台放大镜独立：工作台忙碌时不应改柜台按钮标题。
    local h2 = makeHandlers()
    panel.updateWorkbench(ctx, player, workbenchVM(), h2)
    local benchWin = viewportWidgets[2]
    local benchLoupe = findButton('放大镜', benchWin)
    assert(benchLoupe, 'workbench loupe missing')
    click(benchLoupe)
    assert(h2.calls.loupe == 1 and h.calls.loupe == 1, 'workbench loupe callback wrong')
    panel.updateWorkbench(ctx, player, workbenchVM({loupeBusy = true}), h2)
    assert(findButton('取消鉴定', benchWin), 'workbench busy label missing')
    assert(findButton('放大镜', win), 'counter loupe label changed with workbench')
end)

check('counter and workbench positions are independent and round-trip through vm.position', function()
    resetAll()
    local ctx, player = obj(), obj()
    local hc, hb = makeHandlers(), makeHandlers()
    panel.updateCounter(ctx, player, counterVM({position = {x = 0.5, y = 0.25}}), hc)
    panel.updateWorkbench(ctx, player, workbenchVM({position = {x = 1, y = 1}}), hb)
    local cw, bw = viewportWidgets[1], viewportWidgets[2]
    local maxX, maxY = viewLogical.W - panelW, viewLogical.H - panelH -- 580, 560
    assert(near(cw._pos.X, 290) and near(cw._pos.Y, 140), 'counter vm.position ignored')
    assert(near(bw._pos.X, maxX) and near(bw._pos.Y, maxY), 'workbench vm.position ignored')

    local ch, bh = findButton('≡', cw), findButton('≡', bw)
    mouseLogical = {X = 300, Y = 150}
    press(ch)
    mouseLogical = {X = 350, Y = 180}
    panel.pollInputs()
    assert(near(cw._pos.X, 340) and near(cw._pos.Y, 170), 'counter drag failed')
    release(ch)
    assert(hc.calls.move == 1 and hb.calls.move == 0, 'drag leaked between panels')
    assert(near(bw._pos.X, maxX) and near(bw._pos.Y, maxY), 'workbench moved with counter')

    local saved = hc.moves[1]
    panel.updateCounter(ctx, player, counterVM({position = saved}), hc)
    panel.updateWorkbench(ctx, player, workbenchVM({position = {x = 0, y = 0}}), hb)
    assert(near(cw._pos.X, 340) and near(cw._pos.Y, 170), 'round-trip changed counter position')
    assert(near(bw._pos.X, 0) and near(bw._pos.Y, 0), 'workbench position not independent')

    mouseLogical = {X = 100, Y = 100}
    press(bh)
    mouseLogical = {X = 160, Y = 140}
    panel.pollInputs()
    assert(near(bw._pos.X, 60) and near(bw._pos.Y, 40), 'workbench drag failed')
    release(bh)
    assert(hb.calls.move == 1 and hc.calls.move == 1, 'workbench release saved wrong')
    assert(near(cw._pos.X, 340) and near(cw._pos.Y, 170), 'counter moved with workbench')
end)

check('resolution and DPI changes keep panel inside movable space', function()
    resetAll()
    local ctx, player = obj(), obj()
    local h = makeHandlers()
    local vm = counterVM({position = {x = 0.8, y = 0.9}})
    panel.updateCounter(ctx, player, vm, h)
    local win = viewportWidgets[1]
    assert(near(win._pos.X, 0.8 * 580) and near(win._pos.Y, 0.9 * 560), 'initial normalized position wrong')

    viewLogical = {W = 800, H = 500}
    viewScale = 2.0
    panel.updateCounter(ctx, player, vm, h)
    assert(near(win._pos.X, 0.8 * (800 - panelW)) and near(win._pos.Y, 0.9 * (500 - panelH)),
        'position did not scale after resolution/DPI change')
    inBounds(win, 800 - panelW, 500 - panelH)

    viewLogical = {W = 1000, H = 600}
    viewScale = 3.0
    panel.updateCounter(ctx, player, vm, h)
    assert(near(win._pos.X, 0.8 * 580) and near(win._pos.Y, 0.9 * 560), 'DPI-only change broke position')
    inBounds(win, 580, 560)

    viewLogical = {W = 300, H = 30}
    viewScale = 1.0
    panel.updateCounter(ctx, player, vm, h)
    assert(win._pos.X == 0 and win._pos.Y == 0, 'viewport smaller than panel not clamped to origin')

    for _, sample in ipairs({
        {1200, 700, 1.0}, {1600, 900, 1.25}, {1920, 1080, 1.5}, {2560, 1440, 2.0}, {1024, 768, 1.75},
    }) do
        viewLogical, viewScale = {W = sample[1], H = sample[2]}, sample[3]
        vm.position = {x = 0.65, y = 0.8}
        panel.updateCounter(ctx, player, vm, h)
        inBounds(win, math.max(0, sample[1] - panelW), math.max(0, sample[2] - panelH))
    end

    -- DPI 缩放后的鼠标位移应按逻辑坐标换算，而不是按桌面像素放大。
    viewLogical = {W = 1000, H = 600}
    viewScale = 2.0
    vm.position = {x = 0.8, y = 0.9}
    panel.updateCounter(ctx, player, vm, h)
    local handle = findButton('≡', win)
    local startX, startY = win._pos.X, win._pos.Y
    mouseLogical = {X = 500, Y = 520}
    press(handle)
    mouseLogical = {X = 400, Y = 470}
    panel.pollInputs()
    assert(near(win._pos.X, startX - 100) and near(win._pos.Y, startY - 50), 'DPI-scaled mouse delta wrong')
    release(handle)
    local saved = h.moves[#h.moves]
    assert(saved and saved.x >= 0 and saved.x <= 1 and saved.y >= 0 and saved.y <= 1, 'saved position out of range')
end)

check('incoming position ignored while dragging and hiding resets stuck state', function()
    resetAll()
    local ctx, player = obj(), obj()
    local h = makeHandlers()
    local vm = counterVM()
    panel.updateCounter(ctx, player, vm, h)
    local win = viewportWidgets[1]
    local handle = findButton('≡', win)

    mouseLogical = {X = 30, Y = 150}
    press(handle)
    mouseLogical = {X = 80, Y = 210}
    panel.pollInputs()
    assert(near(win._pos.X, 74) and near(win._pos.Y, 200), 'drag start wrong')
    vm.position = {x = 0.9, y = 0.9}
    panel.updateCounter(ctx, player, vm, h)
    assert(near(win._pos.X, 74) and near(win._pos.Y, 200), 'incoming vm.position snapped mid-drag')
    release(handle)
    assert(h.calls.move == 1, 'drag release after incoming position did not save once')
    assert(near(h.moves[1].x, 74 / 580) and near(h.moves[1].y, 200 / 560), 'saved midpoint normalized wrong')

    local saved = h.moves[1]
    vm.position = saved
    panel.updateCounter(ctx, player, vm, h)
    mouseLogical = {X = 100, Y = 220}
    press(handle)
    mouseLogical = {X = 150, Y = 260}
    panel.pollInputs()
    panel.hideCounter()
    release(handle)
    panel.pollInputs()
    assert(h.calls.move == 1, 'hide saved or left drag stuck')
    panel.updateCounter(ctx, player, vm, h)
    assert(near(win._pos.X, 74) and near(win._pos.Y, 200), 'hidden drag changed saved position')

    mouseLogical = {X = 100, Y = 220}
    press(handle)
    mouseLogical = {X = 130, Y = 240}
    panel.pollInputs()
    assert(near(win._pos.X, 104) and near(win._pos.Y, 220), 'drag did not recover after hide')
    release(handle)
    assert(h.calls.move == 2, 'recovered drag did not save once')

    panel.destroyAll()
    panel.updateCounter(ctx, player, counterVM(), h)
    local freshWin = viewportWidgets[#viewportWidgets]
    assert(freshWin._pos.X == 24 and freshWin._pos.Y == 140, 'rebuilt panel lost default position')
end)

check('idle updates do not rewrite panel position', function()
    resetAll()
    local ctx, player = obj(), obj()
    local h = makeHandlers()
    local vm = counterVM({position = {x = 0.5, y = 0.5}})
    panel.updateCounter(ctx, player, vm, h)
    local win = viewportWidgets[1]
    local before = posWrites
    for _ = 1, 20 do
        now = now + 0.15
        panel.updateCounter(ctx, player, vm, h)
        panel.pollInputs()
    end
    assert(posWrites == before, ('idle position writes: %d'):format(posWrites - before))
    assert(near(win._pos.X, 290) and near(win._pos.Y, 280))
end)

check('a click without dragging and a hidden toolbar never save positions', function()
    resetAll()
    local h=makeHandlers()
    panel.updateCounter(obj(),obj(),counterVM(),h)
    local handle=findButton('≡',viewportWidgets[1])
    press(handle); release(handle)
    assert(h.calls.move==0,'a tap wrote settings')
    panel.hideCounter()
    press(handle); mouseLogical={X=500,Y=400}; release(handle)
    assert(h.calls.move==0,'hidden handle wrote settings')
end)

local function reloadToolbar(update, vm)
    resetAll()
    local ctx,player,h = obj(),obj(),makeHandlers()
    update(ctx,player,vm,h)
    for i=1,3 do
        local old=viewportWidgets[1]
        old:RemoveFromParent()
        old.destroyed=true
        for _,list in ipairs({createdButtons,createdToggles}) do
            for _,w in ipairs(list) do
                if ownerWindow(w)==old then w.destroyed=true end
            end
        end
        panel.pollInputs()
        ctx,player=obj(),obj()
        update(ctx,player,vm,h)
        local win=viewportWidgets[1]
        assert(win and win~=old and win:IsInViewport() and win._vis==0,'no replacement window')
        assert(near(win._pos.X,580*vm.position.x) and near(win._pos.Y,560*vm.position.y),'lost saved location')
        assert(findToggle('显示悬浮',win).IsOn==vm.showTags)
        assert(findButton('显示照色',win),'coat button state did not restore')
        assert(not findToggle('抛光石全抛',win),'polish toggle should be removed')
        update(ctx,player,vm,h)
        assert(#viewportWidgets==1 and viewportWidgets[1]==win,'duplicate window')
        click(findButton('放大镜',win))
        assert(h.calls.loupe==i and h.calls.move==0,'wrong button or drag callback after load')
    end
end

check('workbench rebuilds after a load destroys its window and toggle objects',function()
    reloadToolbar(panel.updateWorkbench,workbenchVM({position={x=0.25,y=0.75},polishEnabled=true,coatOn=false}))
end)
check('counter rebuilds after a load destroys its window and toggle objects',function()
    reloadToolbar(panel.updateCounter,counterVM({position={x=0.75,y=0.25},lit=true,coatOn=false}))
end)
check('a removed but still valid toolbar is replaced without retaining old callbacks',function()
    for _,make in ipairs({{panel.updateCounter,counterVM},{panel.updateWorkbench,workbenchVM}}) do
        resetAll()
        local update,vm=make[1],make[2]()
        local ctx,player,h=obj(),obj(),makeHandlers()
        update(ctx,player,vm,h)
        local old=viewportWidgets[1]
        local stale,staleToggle=findButton('一键检测',old),findToggle('显示悬浮',old)
        old:RemoveFromParent()
        assert(old:IsValid() and not old:IsInViewport())
        update(ctx,player,vm,h)
        local win=viewportWidgets[1]
        assert(win and win:IsInViewport(),'detached window never returned')
        staleToggle.IsOn=false
        click(stale)
        assert(h.calls.inspect==0 and h.calls.pin==0,'old callback survived')
        click(findButton('一键检测',win))
        local openSettings=findButton('设置',win)
        if openSettings then click(openSettings) end
        findToggle('显示悬浮',win).IsOn=false
        panel.pollInputs()
        assert(h.calls.inspect==1 and h.calls.pin==1,'replacement handlers failed')
    end
end)
check('reused button addresses do not suppress a new toolbar label',function()
    resetAll()
    local create=wbl.Create
    local index=0
    function wbl:Create(ctx,cls,player)
        local w=create(self,ctx,cls,player)
        if w._kind=='Button' then
            index=index+1
            local address=index
            function w:GetAddress() return address end
        end
        return w
    end
    local h=makeHandlers()
    panel.updateCounter(obj(),obj(),counterVM(),h)
    local old=viewportWidgets[1]
    old:RemoveFromParent()
    old.destroyed=true
    for _,btn in ipairs(createdButtons) do btn.destroyed=true end
    index=0
    panel.updateCounter(obj(),obj(),counterVM(),h)
    wbl.Create=create
    local win=viewportWidgets[1]
    assert(findButton('一键检测',win) and findButton('≡',win) and findButton('放大镜',win),'stale label cache')
end)

check('precision is a separate workbench toggle and stays wired after a load',function()
    resetAll()
    local h,player,ctx=makeHandlers(),obj(),obj()
    local calls,enabled=0,nil
    h.onTogglePrecision=function(on) calls=calls+1;enabled=on end
    local vm=workbenchVM({precisionEnabled=true})
    panel.updateCounter(ctx,player,counterVM(),h)
    assert(not findToggle('小凿自动停',viewportWidgets[1]))
    panel.updateWorkbench(ctx,player,vm,h)
    local old=viewportWidgets[2]
    local sw=findToggle('小凿自动停',old)
    assert(sw and sw.IsOn and not findToggle('抛光石全抛',old),'missing precision toggle or polish toggle still present')
    sw.IsOn=false;panel.pollInputs();vm.precisionEnabled=false
    assert(calls==1 and enabled==false and h.calls.move==0)
    old:RemoveFromParent();old.destroyed=true;sw.destroyed=true
    panel.updateWorkbench(ctx,player,vm,h)
    local fresh=findToggle('小凿自动停',viewportWidgets[2]);assert(fresh and not fresh.IsOn)
    fresh.IsOn=true;panel.pollInputs();assert(calls==2 and enabled)
end)
check('same-ore chain is a separate workbench toggle and stays wired after reload',function()
    resetAll()
    local h,player,ctx=makeHandlers(),obj(),obj()
    local calls,enabled=0,nil
    h.onTogglePrecisionChain=function(on) calls=calls+1;enabled=on end
    local vm=workbenchVM({precisionChainEnabled=true})
    panel.updateCounter(ctx,player,counterVM(),h)
    assert(not findToggle('同矿续',viewportWidgets[1]))
    panel.updateWorkbench(ctx,player,vm,h)
    local old=viewportWidgets[2]
    local sw=findToggle('同矿续',old)
    assert(sw and sw.IsOn,'missing same-ore chain toggle')
    sw.IsOn=false;panel.pollInputs();vm.precisionChainEnabled=false
    assert(calls==1 and enabled==false,'chain toggle handler not wired')
    old:RemoveFromParent();old.destroyed=true;sw.destroyed=true
    panel.updateWorkbench(ctx,player,vm,h)
    local fresh=findToggle('同矿续',viewportWidgets[2]);assert(fresh and not fresh.IsOn)
    fresh.IsOn=true;panel.pollInputs();assert(calls==2 and enabled)
end)
check('single drill stays independent on the workbench after reload',function()
    resetAll()
    local h,player,ctx=makeHandlers(),obj(),obj()
    local calls=0
    h.onToggleDrill=function(on) calls=calls+1 end
    local vm=workbenchVM({precisionEnabled=false,drillEnabled=true})
    panel.updateCounter(ctx,player,counterVM(),h)
    assert(not findToggle('手钻单发',viewportWidgets[1]))
    panel.updateWorkbench(ctx,player,vm,h)
    local old=viewportWidgets[2]
    local sw=findToggle('手钻单发',old);assert(sw and sw.IsOn,'missing drill toggle')
    sw.IsOn=false;panel.pollInputs();vm.drillEnabled=false
    old:RemoveFromParent();old.destroyed=true;sw.destroyed=true
    panel.updateWorkbench(ctx,player,vm,h)
    local fresh=findToggle('手钻单发',viewportWidgets[2]);assert(fresh and not fresh.IsOn)
    fresh.IsOn=true;panel.pollInputs();assert(calls==2)
end)
check('light progress buttons show cancel while sampling on both stations', function()
    resetAll()
    local ctx, player = obj(), obj()
    local h = makeHandlers()
    panel.updateCounter(ctx, player, counterVM({lit = true, lightBusy = true, lightDone = 1, lightTotal = 2}), h)
    local win = viewportWidgets[1]
    local cancelCounter=findButton('取消照色', win)
    assert(cancelCounter, 'counter busy light label missing')
    assert(not findButton('表面照色', win), 'counter showed start label while busy')
    panel.updateWorkbench(ctx, player, workbenchVM({lightBusy = true, lightDone = 0, lightTotal = 2}), h)
    local benchWin = viewportWidgets[2]
    assert(findButton('取消照色', benchWin), 'workbench busy light label missing')
    panel.updateCounter(ctx, player, counterVM({lit = true, lightBusy = false, coatOn = true}), h)
    panel.updateWorkbench(ctx, player, workbenchVM({lightBusy = false, coatOn = true}), h)
    assert(findButton('隐藏照色', win) and findButton('隐藏照色', benchWin), 'idle coat labels did not restore')
    click(cancelCounter)
    assert(h.calls.light == 1, 'cancel label did not trigger light action')
end)
check('workbench uses compact action, tool and collapsible settings rows', function()
    resetAll()
    local ctx, player = obj(), obj()
    local h = makeHandlers()
    panel.updateCounter(ctx, player, counterVM(), h)
    local vm = workbenchVM({polishDesc = '全抛完成（6 个区域）', polishWarn = false, precisionEnabled = true})
    vm.coatOn = nil
    panel.updateWorkbench(ctx, player, vm, h)
    local win = viewportWidgets[2]
    local root = win.NamedSlot._content
    local actionRow, toolsRow, settingsRow = root._children[1], root._children[2], root._children[3]
    local sawRow = root._children[4]
    assert(#actionRow._children == 5, 'first workbench row should have handle, three actions and settings')
    assert(#toolsRow._children == 3, 'second workbench row should have three tool toggles')
    assert(#settingsRow._children == 2, 'settings row should have auto-inspect and show-tags toggles')
    assert(settingsRow._vis == 1, 'settings row should start collapsed')
    assert(sawRow and #sawRow._children == 3 and sawRow._vis == 1, 'saw row should start collapsed with three buttons')
    assert(findToggle('显示悬浮', win):GetParent() == settingsRow, 'tag toggle moved to wrong row')
    assert(findToggle('自动检测', win):GetParent() == settingsRow, 'auto-inspect toggle moved to wrong row')
    for _, label in ipairs({'小凿自动停', '同矿续', '手钻单发'}) do
        assert(findToggle(label, win):GetParent() == toolsRow, label .. ' moved to wrong row')
    end
    assert(not findToggle('抛光石全抛', win) and not findToggle('显示照色', win), 'obsolete toggle still present')
    for _, label in ipairs({'≡', '一键检测', '表面照色', '放大镜', '设置'}) do
        local b = findButton(label, win)
        assert(b and b:GetParent():GetParent() == actionRow, label .. ' moved to wrong row')
    end
    assert(not findText('全抛完成（6 个区域）', win), 'idle polish description should stay hidden')
    click(findButton('设置', win))
    assert(settingsRow._vis == 4 and h.calls.settings == 1 and findButton('设置', win)._selected, 'settings button did not open')
    click(findButton('设置', win))
    assert(settingsRow._vis == 1 and h.calls.settings == 2, 'settings button did not close')
    panel.updateWorkbench(ctx, player, workbenchVM({polishWarn = true,
        polishDesc = '偏移校验失败（已退回原版）'}), h)
    assert(findText('偏移校验失败（已退回原版）', win), 'warning description missing')
    panel.updateWorkbench(ctx, player, workbenchVM({polishWarn = true, polishDesc = '偏移校验失败（已退回原版）',
        statusText = '检测：遗物:有', statusTone = 'status'}), h)
    local statusText = assert(findText('检测：遗物:有', win))
    assert(statusText._vis == 3, 'transient status line did not show')
    panel.updateWorkbench(ctx, player, workbenchVM({polishWarn = false, polishDesc = '全抛完成（6 个区域）'}), h)
    assert(statusText._vis == 1, 'status line did not hide when idle')
end)
check('auto-inspect and settings toggles are wired on both toolbars',function()
    resetAll()
    local ctx,player=obj(),obj()
    local h=makeHandlers()
    local autoCalls,autoOn=0,nil
    h.onToggleAutoInspect=function(on) autoCalls=autoCalls+1;autoOn=on end
    panel.updateCounter(ctx,player,counterVM({autoInspect=true}),h)
    local win=viewportWidgets[1]
    local toggle=assert(findToggle('自动检测',win))
    assert(toggle.IsOn==true,'counter auto-inspect toggle did not reflect vm')
    toggle.IsOn=false;panel.pollInputs()
    assert(autoCalls==1 and autoOn==false,'counter auto-inspect callback missing')
    panel.updateWorkbench(ctx,player,workbenchVM({settingsOpen=true,autoInspect=true}),h)
    local benchWin=viewportWidgets[2]
    local benchToggle=assert(findToggle('自动检测',benchWin))
    assert(benchToggle.IsOn==true,'workbench auto-inspect toggle did not reflect vm')
    benchToggle.IsOn=false;panel.pollInputs()
    assert(autoCalls==2 and autoOn==false,'workbench auto-inspect callback missing')
end)

check('workbench saw row appears with a held saw and routes all three actions', function()
    resetAll()
    local ctx, player = obj(), obj()
    local h = makeHandlers()
    panel.updateWorkbench(ctx, player, workbenchVM(), h)
    local win = viewportWidgets[1]
    local sawBar = win.NamedSlot._content._children[4]
    assert(sawBar._vis == 1, 'saw row should start collapsed without a saw')
    local planeBtn = assert(findButton('待贴合', win), 'pending saw label missing')
    local nextBtn = assert(findButton('下一切面', win), 'next plane button missing')
    local flipBtn = assert(findButton('换侧进刀', win), 'flip cut button missing')
    assert(planeBtn:GetParent():GetParent() == sawBar and nextBtn:GetParent():GetParent() == sawBar
        and flipBtn:GetParent():GetParent() == sawBar, 'saw buttons moved to wrong row')
    local function pressClick(btn)
        now = now + 1
        press(btn); panel.pollInputs()
        release(btn); panel.pollInputs()
    end
    pressClick(nextBtn)
    assert(h.calls.saw == 0, 'hidden saw row fired action')
    panel.updateWorkbench(ctx, player, workbenchVM({saw = {active = true, label = '待贴合', kind = nil, locked = false, axisTag = '+X', step = 0}}), h)
    assert(sawBar._vis == 4, 'saw row did not show for active saw')
    assert(planeBtn._isEnabled ~= false, 'unlocked saw buttons disabled')
    pressClick(planeBtn); pressClick(nextBtn); pressClick(flipBtn)
    assert(h.calls.saw == 3 and h.calls.sawCmd == 'flipCut', 'saw action routing wrong')
    panel.updateWorkbench(ctx, player, workbenchVM({saw = {active = true, label = '斜面 1/6', kind = 'diag', locked = false, axisTag = '+Y', step = 2}}), h)
    local diagBtn = assert(findButton('斜面 1/6', win), 'saw label did not update')
    assert(diagBtn._selected == true, 'diagonal plane not selected')
    panel.updateWorkbench(ctx, player, workbenchVM({saw = {active = true, label = '斜面 1/6', kind = 'diag', locked = true, axisTag = '+Y', step = 2}}), h)
    for _, b in ipairs({diagBtn, nextBtn, flipBtn}) do
        assert(b._isEnabled == false, 'locked saw button should be disabled')
    end
    panel.updateWorkbench(ctx, player, workbenchVM(), h)
    assert(sawBar._vis == 1, 'saw row did not collapse after unequip')
end)

local function shopVM(over)
    local vm={screen='main',alwaysMax=false}
    for k,v in pairs(over or {}) do vm[k]=v end
    return vm
end
check('merchant main view shows only controls with no text and clears stale callbacks',function()
    resetAll()
    local ctx,player,cmd=obj(),obj(),nil
    local function action(a) cmd=a end
    panel.updateShop(ctx,player,shopVM(),action)
    local win=assert(viewportWidgets[1])
    assert(#createdTexts==2,'main view should only contain handle and buy-all button labels')
    assert(not findText('当前：茶 · 单价 7 · 库存 5 · 小计 35 · 余额 100',win))
    assert(not findButton('−',win) and not findButton('+',win) and not findButton('买满',win) and not findButton('购买',win),
        'old quantity and single-buy controls are still present')
    assert(not findButton('上次购买',win),'last-purchase button is still present')
    local all=assert(findButton('购买全部',win))
    cmd=nil;click(all);assert(cmd=='buyAll','buy-all sent '..tostring(cmd))
    local toggle=assert(findToggle('最大数量',win))
    assert(not toggle.IsOn)
    cmd=nil;toggle.IsOn=true;panel.pollInputs();assert(cmd=='alwaysMaxOn','max toggle did not send alwaysMaxOn')
    panel.updateShop(ctx,player,shopVM({alwaysMax=true}),action)
    assert(findToggle('最大数量',win).IsOn,'max toggle did not reflect vm state')
    panel.updateShop(ctx,player,shopVM({message='已购买 茶 ×5 · 35 → 余额 65'}),action)
    assert(#createdTexts==2 and not findText('已购买 茶 ×5 · 35 → 余额 65',win),'purchase message should not render on main panel')
    local oldButton=assert(findButton('购买全部',win))
    local oldToggle=findToggle('最大数量',win)
    cmd=nil
    panel.updateShop(ctx,player,{hidden=true},action)
    click(oldButton)
    assert(cmd==nil,'hidden panel retained a stale button callback')
    oldToggle.IsOn=false;panel.pollInputs()
    assert(cmd==nil,'hidden panel retained a stale toggle callback')
end)
check('merchant confirm popup shows only total cost and cancel/confirm buttons; paying hides panel',function()
    resetAll()
    local ctx,player,cmd=obj(),obj(),nil
    local function action(a) cmd=a end
    local confirm={screen='confirm',confirmText='需要 35',confirmCanPay=true}
    panel.updateShop(ctx,player,confirm,action)
    local win=assert(viewportWidgets[1])
    assert(findText('需要 35',win))
    assert(#createdTexts==3,'confirm popup should only contain cost text and two button labels')
    assert(not findButton('≡',win),'confirm popup should not show a drag handle')
    assert(not findButton('购买全部',win) and not findButton('上次购买',win) and not findButton('确认购买',win))
    local cancel=assert(findButton('取消',win));local ok=assert(findButton('确定',win))
    assert(ok._isEnabled)
    cmd=nil;click(cancel);assert(cmd=='confirmCancel')
    cmd=nil;click(ok);assert(cmd=='confirmPay')
    panel.updateShop(ctx,player,{screen='confirm',confirmText='需要 35',confirmCanPay=false},action)
    local newWin=assert(viewportWidgets[1])
    assert(newWin==win and findButton('确定',win)._isEnabled==false)
    assert(#createdTexts==3 and not findText('余额不足，无法确认购买',win))
    panel.updateShop(ctx,player,{hidden=true},action)
    assert(#viewportWidgets==0,'hidden view did not close the shop popup')
end)
check('merchant panel drags, remembers position and applies saved coordinates',function()
    resetAll()
    local ctx,player,moved=obj(),obj(),nil
    local function action() end
    panel.updateShop(ctx,player,shopVM(),action,function(pos) moved=pos end)
    local win=assert(viewportWidgets[1])
    local all=assert(findButton('购买全部',win))
    assert(all._parent._w==80,'buy-all button width too tight')
    assert(findToggle('最大数量',win))
    local handle=assert(findButton('≡',win))
    local maxX,maxY=viewLogical.W-panelW,viewLogical.H-panelH
    mouseLogical={X=30,Y=150};press(handle)
    mouseLogical={X=130,Y=250};panel.pollInputs()
    assert(near(win._pos.X,124) and near(win._pos.Y,240),'merchant panel did not drag')
    release(handle)
    assert(moved and near(moved.x,124/maxX) and near(moved.y,240/maxY),'merchant drag did not save normalized position')
    panel.updateShop(ctx,player,shopVM({position={x=1,y=1}}),action)
    assert(near(win._pos.X,maxX) and near(win._pos.Y,maxY),'saved position was not applied or clamped')
end)

local function outfitVM(over)
    local vm={functions={
        {key='workbench',label='凿石套装'},{key='consumables',label='消耗品套装'},
        {key='facet',label='刻面套装'},{key='sell',label='售卖套装'},{key='buy',label='购买套装'}},
        names={'方案一','方案二'},assignments={workbench='方案二'},enabled=true,prompt=true}
    for k,v in pairs(over or {}) do vm[k]=v end
    return vm
end

check('adornment outfit panel cycles presets inline, clears, toggles switches and cleans up', function()
    resetAll()
    local ctx,player,events=obj(),obj(),{}
    local handlers={
        onCycle=function(k) events[#events+1]={'cycle',k} end,
        onClear=function() events[#events+1]={'clear'} end,
        onToggleEnabled=function(on) events[#events+1]={'enabled',on} end,
        onTogglePrompt=function(on) events[#events+1]={'prompt',on} end,
        onMove=function(pos) events[#events+1]={'move',pos} end,
    }
    panel.updateAdornmentOutfit(ctx,player,outfitVM(),handlers)
    local win=assert(viewportWidgets[1])
    assert(findButton('清空',win) and findToggle('自动切换',win) and findToggle('提示',win))
    assert(not findButton('保存',win),'obsolete save button still present')
    assert(findText('饰品自动切换',win) and findText('凿石：',win) and findText('消耗：',win)
        and findText('刻面：',win) and findText('售卖：',win) and findText('购买：',win))
    local workButton=assert(findButton('方案二',win),'assigned preset label missing')
    local rowButtons={}
    for _,b in ipairs(createdButtons) do
        local label=b.DisplayText.TextBlock.text
        if ownerWindow(b)==win and label~='≡' and label~='清空' then rowButtons[#rowButtons+1]=b end
    end
    assert(#rowButtons==5,'expected five preset buttons')
    local info=assert(findText('暂无可用方案，请先新建并保存饰品方案',win))
    assert(info._vis==1,'empty preset hint should be hidden when names exist')
    click(workButton)
    assert(#events==1 and events[1][1]=='cycle' and events[1][2]=='workbench','preset button did not cycle workbench')
    events={};click(findButton('清空',win))
    assert(#events==1 and events[1][1]=='clear','clear callback missing')
    local enabledToggle=assert(findToggle('自动切换',win))
    events={};enabledToggle.IsOn=false;panel.pollInputs()
    assert(#events==1 and events[1][1]=='enabled' and events[1][2]==false,'enabled toggle callback missing')
    local promptToggle=assert(findToggle('提示',win))
    events={};promptToggle.IsOn=false;panel.pollInputs()
    assert(#events==1 and events[1][1]=='prompt' and events[1][2]==false,'prompt toggle callback missing')
    panel.updateAdornmentOutfit(ctx,player,outfitVM({names={},assignments={},enabled=false,prompt=false}),handlers)
    assert(viewportWidgets[1]==win,'panel was rebuilt on refresh')
    assert(findToggle('自动切换',win).IsOn==false and findToggle('提示',win).IsOn==false)
    assert(info._vis==1,'empty preset hint should hide while auto switch is off')
    local disabledButton=assert(findButton('未设置',win))
    events={};click(disabledButton)
    assert(#events==0,'disabled preset rows still fired callbacks')
    panel.updateAdornmentOutfit(ctx,player,outfitVM({names={},assignments={},enabled=true,prompt=true}),handlers)
    assert(findToggle('自动切换',win).IsOn and findToggle('提示',win).IsOn)
    assert(info._vis==3,'empty preset hint missing while auto switch is on')
    events={};click(findButton('未设置',win))
    assert(#events==1 and events[1][1]=='cycle','enabled preset row did not fire')
    local oldButton=assert(findButton('清空',win))
    local oldToggle=findToggle('自动切换',win)
    panel.updateAdornmentOutfit(ctx,player,nil)
    assert(#viewportWidgets==0,'hidden adornment panel stayed in viewport')
    events={}
    click(oldButton)
    oldToggle.IsOn=false;panel.pollInputs()
    assert(#events==0,'hidden adornment panel retained callbacks')
end)

check('adornment outfit panel drags and persists normalized position',function()
    resetAll()
    local ctx,player,moved=obj(),obj(),nil
    local handlers={onMove=function(pos) moved=pos end}
    panel.updateAdornmentOutfit(ctx,player,outfitVM(),handlers)
    local win=assert(viewportWidgets[1])
    local handle=assert(findButton('≡',win))
    local maxX,maxY=viewLogical.W-panelW,viewLogical.H-panelH
    mouseLogical={X=30,Y=190};press(handle)
    mouseLogical={X=130,Y=290};panel.pollInputs()
    assert(near(win._pos.X,124) and near(win._pos.Y,280),('adornment panel did not drag: %s,%s'):format(tostring(win._pos.X),tostring(win._pos.Y)))
    release(handle)
    assert(moved and near(moved.x,124/maxX) and near(moved.y,280/maxY),'adornment drag did not save position')
    panel.updateAdornmentOutfit(ctx,player,outfitVM({position={x=1,y=1}}),handlers)
    assert(near(win._pos.X,maxX) and near(win._pos.Y,maxY),'adornment saved position was not applied')
end)

check('outfit toast uses small neutral text and closes after 1.5 seconds',function()
    resetAll()
    local ctx,player=obj(),obj()
    assert(panel.showToast(ctx,player,'已切换：日常'))
    local win=assert(viewportWidgets[1])
    local text=assert(findText('已切换：日常',win))
    assert(text.TextStyle._path:find('TS_Text_SS',1,true),'toast text is not small')
    assert(text.TextBlock.color.B > 0.7,'toast text is not neutral')
    assert(near(win._pos.X,viewLogical.W/2) and near(win._align.X,0.5),'toast is not centered')
    panel.tickToast(now+1.49)
    assert(#viewportWidgets==1,'toast disappeared before 1.5 seconds')
    panel.tickToast(now+1.5)
    assert(#viewportWidgets==0,'toast stayed after 1.5 seconds')
end)

assert(failures == 0, failures .. ' panel failures')
