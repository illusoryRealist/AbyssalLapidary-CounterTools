-- 从补丁根目录运行 lua tests/outfit.lua：饰品套装配置、预设枚举/穿戴、场景触发与提示
package.path = './Mods/CounterTools/Scripts/?.lua;' .. package.path
local Outfit = require('outfit')

function FText(s) return { ToString = function() return tostring(s) end } end

local function obj(t)
    t = t or {}
    function t:IsValid() return not self.destroyed end
    function t:GetAddress() return tostring(self) end
    return t
end

local function textWidget(s)
    return obj({ GetText = function() return { ToString = function() return s end } end })
end

local function makeEntries(rows)
    return obj({
        GetChildrenCount = function() return #rows end,
        GetChildAt = function(_, i) return rows[i + 1] end,
    })
end

local function makeRow(name, worn)
    local r = obj({ PresetName = textWidget(name) })
    function r:WearPreset() worn[#worn + 1] = name end
    return r
end

local function makePage(names, worn)
    local rows = {}
    for i, n in ipairs(names) do rows[i] = makeRow(n, worn) end
    local entries = makeEntries(rows)
    local panel = obj({ Entries = entries })
    return obj({ PresetPanel = panel }), rows
end

local function makePlayer(page, opts)
    opts = opts or {}
    local win = obj({ CharacterWindowField = opts.field or 2, Page_Adornment = opts.page or page })
    win.WidgetSwitcher = obj({
        GetActiveWidgetIndex = function()
            if opts.switcherError then error('no switcher') end
            return opts.index or 2
        end,
    })
    function win:IsInViewport() return opts.inViewport ~= false end
    local p = obj({
        ViewingCharacterWindow = opts.viewing ~= false,
        InPauseMenu = opts.paused == true,
        WBP_CharacterWindow = opts.window or win,
    })
    return p, win
end

local function has(text, part) return type(text) == 'string' and text:find(part, 1, true) ~= nil end

local failures = 0
local function check(name, f)
    local ok, err = pcall(f)
    if not ok then failures = failures + 1 end
    print(ok and 'PASS' or 'FAIL', name, err or '')
end

local logs = {}
Outfit.setLogger(function(msg) logs[#logs + 1] = msg end)

check('settings round-trip five functions, auto switch, prompt toggle and position', function()
    Outfit.load({})
    assert(Outfit.getEnabled() == true, 'auto switch should default on')
    assert(Outfit.getPrompt() == true, 'prompt should default on')
    assert(#Outfit.getFunctions() == 5 and Outfit.getFunctions()[2].key == 'consumables', 'consumables outfit missing')
    for _, f in ipairs(Outfit.getFunctions()) do assert(Outfit.getAssignment(f.key) == nil) end
    assert(Outfit.getPosition() == nil)
    Outfit.setAssignments({ workbench = "凿石'一", consumables = '消耗品 3', facet = '刻面 2', sell = '售卖\\A', buy = '' })
    Outfit.setEnabled(false)
    Outfit.setPrompt(false)
    Outfit.setPosition({ x = 0.25, y = 0.75 })
    local text = Outfit.settings()
    local chunk, err = load('return {' .. text .. '}', 'test-settings', 't', {})
    assert(chunk, err)
    local cfg = chunk()
    assert(cfg.outfitEnabled == false and cfg.outfitPrompt == false)
    assert(cfg.outfitWorkbench == "凿石'一" and cfg.outfitConsumables == '消耗品 3')
    assert(cfg.outfitFacet == '刻面 2' and cfg.outfitSell == '售卖\\A')
    assert(cfg.outfitBuy == nil)
    assert(cfg.outfitPosition.x == 0.25 and cfg.outfitPosition.y == 0.75)
    Outfit.load(cfg)
    assert(Outfit.getEnabled() == false)
    assert(Outfit.getAssignment('workbench') == "凿石'一")
    assert(Outfit.getAssignment('consumables') == '消耗品 3')
    assert(Outfit.getAssignment('facet') == '刻面 2')
    assert(Outfit.getAssignment('sell') == '售卖\\A')
    assert(Outfit.getAssignment('buy') == nil)
    assert(Outfit.getPrompt() == false)
    assert(Outfit.getPosition().x == 0.25 and Outfit.getPosition().y == 0.75)
    Outfit.setAssignment('buy', '购买方案')
    assert(Outfit.getAssignment('buy') == '购买方案')
    Outfit.setAssignment('buy', '')
    assert(Outfit.getAssignment('buy') == nil)
    Outfit.clearAssignments()
    assert(Outfit.getAssignment('workbench') == nil)
    Outfit.setEnabled(true)
    Outfit.setPrompt(true)
end)

check('reads preset names from adornment page rows and caches rows', function()
    local worn = {}
    local page, rows = makePage({ '方案一', '方案二', '方案一', '' }, worn)
    local names = Outfit.readPresets(page)
    assert(#names == 2 and names[1] == '方案一' and names[2] == '方案二')
    assert(Outfit.getPresetNames()[2] == '方案二')
    local again = Outfit.readPresets(page)
    assert(#again == 2)
    assert(Outfit.readPresets(nil)[1] == nil)
end)

check('applies preset via row WearPreset and reports missing preset', function()
    local worn = {}
    local page = makePage({ '方案一', '方案二' }, worn)
    Outfit.readPresets(page)
    local ok = Outfit.apply('方案二', nil)
    assert(ok and #worn == 1 and worn[1] == '方案二')
    local bad, err = Outfit.apply('不存在', nil)
    assert(not bad and has(err, '未找到'))
    local empty, err2 = Outfit.apply(nil, nil)
    assert(not empty and has(err2, '未配置'))
    local broken = obj({ PresetName = textWidget('坏方案') })
    function broken:WearPreset() error('native failed') end
    local p2 = obj({ PresetPanel = obj({ Entries = makeEntries({ broken }) }) })
    Outfit.readPresets(p2)
    local ok3, err3 = Outfit.apply('坏方案', nil)
    assert(not ok3 and has(err3, '穿戴方案失败'))
end)

check('apply refreshes rows from player page when cache is stale', function()
    local worn = {}
    local page = makePage({ '新方案' }, worn)
    Outfit._resetForTest()
    local player = makePlayer(page)
    local ok = Outfit.apply('新方案', player)
    assert(ok and #worn == 1 and worn[1] == '新方案')
end)

check('detects adornment page only when visible on field 2', function()
    local page = obj({ PresetPanel = obj({ Entries = makeEntries({}) }) })
    local player = makePlayer(page)
    assert(Outfit.getAdornmentPage(player) == page)
    local p2 = makePlayer(page, { field = 1 })
    assert(Outfit.getAdornmentPage(p2) == nil)
    local p3 = makePlayer(page, { index = 1 })
    assert(Outfit.getAdornmentPage(p3) == nil)
    local p4 = makePlayer(page, { viewing = false })
    assert(Outfit.getAdornmentPage(p4) == nil)
    local p5 = makePlayer(page, { paused = true })
    assert(Outfit.getAdornmentPage(p5) == nil)
    local p6 = makePlayer(page, { inViewport = false })
    assert(Outfit.getAdornmentPage(p6) == nil)
    local p7 = makePlayer(page, { switcherError = true })
    assert(Outfit.getAdornmentPage(p7) == page, 'switcher failure should fall back to field check')
    assert(Outfit.getAdornmentPage(nil) == nil)
end)

check('a failed toast logs the error without calling the native notification', function()
    logs = {}
    Outfit.load({ outfitWorkbench = '凿石方案' })
    local worn = {}
    local page = makePage({ '凿石方案' }, worn)
    local pc = makePlayer(page)
    local nativeCalls = 0
    pc.AddInform = function() nativeCalls = nativeCalls + 1 end
    Outfit.setNotifier(function() return false end)
    Outfit.observe({ workbench = true }, pc)
    assert(#worn == 1 and nativeCalls == 0)
    assert(has(logs[#logs], '切换提示显示失败'))
    Outfit.setNotifier(nil)
end)

check('observe switches once per context, respects prompt toggle and resets on exit', function()
    logs = {}
    Outfit._resetForTest()
    Outfit.load({ outfitPrompt = true })
    local worn = {}
    local page = makePage({ '凿石方案', '刻面方案', '售卖方案', '购买方案', '未配置方案' }, worn)
    Outfit.readPresets(page)
    Outfit.setAssignments({ workbench = '凿石方案', facet = '刻面方案', sell = '售卖方案', buy = '购买方案' })
    local sent = {}
    local pc = obj()
    Outfit.setNotifier(function(_, text) sent[#sent + 1] = text end)
    Outfit.observe({ workbench = true }, pc)
    assert(#worn == 1 and worn[1] == '凿石方案')
    assert(#sent == 1 and sent[1] == '已切换：凿石方案')
    Outfit.observe({ workbench = true }, pc)
    assert(#worn == 1 and #sent == 1, 'repeated context must not switch again')
    Outfit.observe({ workbench = false }, pc)
    Outfit.observe({ workbench = true }, pc)
    assert(#worn == 2 and #sent == 2, 'leaving and re-entering should trigger again')

    Outfit.setPrompt(false)
    Outfit.observe({ facet = true }, pc)
    assert(#worn == 3 and worn[3] == '刻面方案')
    assert(#sent == 2, 'prompt toggle off must suppress notification')
    Outfit.observe({ facet = false }, pc)
    Outfit.observe({ facet = true }, pc)
    assert(#worn == 4 and #sent == 2)

    Outfit.setPrompt(true)
    Outfit.observe({ sell = true, buy = true }, pc)
    assert(#worn == 6, 'sell and buy should switch independently')
    Outfit.observe({ sell = true, buy = true }, pc)
    assert(#worn == 6)
    Outfit.observe({ sell = false, buy = false }, pc)
    Outfit.observe({ sell = true }, pc)
    assert(#worn == 7 and worn[7] == '售卖方案')

    local failed = nil
    Outfit.setNotifier(function(_, t) failed = t end)
    local pc2 = obj()
    Outfit.setAssignment('buy', '已删除方案')
    Outfit.observe({ buy = false }, pc2)
    Outfit.observe({ buy = true }, pc2)
    assert(has(failed, '购买套装切换失败') and has(failed, '未找到'))
    Outfit.observe({ buy = false }, pc2)
    Outfit.setAssignment('buy', nil)
    local before = #worn
    Outfit.observe({ buy = true }, pc2)
    assert(#worn == before, 'unassigned function must not apply a preset')
end)

check('a preset that leaves the same jewelry in the same slots is silent', function()
    logs = {}
    Outfit.load({ outfitWorkbench = '凿石方案' })
    local worn, sent = {}, {}
    local page, rows = makePage({ '凿石方案' }, worn)
    local necklace, ring = obj(), obj()
    local function guid(id) return { A = id, B = 2, C = 3, D = 4 } end
    local items = { [necklace] = guid(10), [ring] = guid(20) }
    local subsystem = obj({ JewelrySlotAndJewelrys = {} })
    function subsystem.JewelrySlotAndJewelrys:ForEach(fn)
        for slot, id in pairs(items) do
            fn({ get = function() return slot end }, { get = function()
                return { GUID_44_CF0465C64EEA089B43C7A499DA43F817 = id }
            end })
        end
    end
    FindFirstOf = function(cls)
        if cls == 'BP_CharacterSubsystem_C' then return subsystem end
    end
    local pc = makePlayer(page)
    local apply = rows[1].WearPreset
    rows[1].WearPreset = function(self)
        apply(self)
        items = { [ring] = guid(20), [necklace] = guid(10) }
    end
    Outfit.setNotifier(function(_, text) sent[#sent + 1] = text end)
    Outfit.observe({ workbench = true }, pc)
    assert(#sent == 0 and #logs == 0, 'the same items should not produce a success toast or log')
    Outfit.observe({}, pc)
    items[ring] = nil
    Outfit.observe({ workbench = true }, pc)
    assert(#sent == 1 and sent[1] == '已切换：凿石方案' and #logs == 1)
    Outfit.observe({}, pc)
    items[necklace], items[ring] = items[ring], items[necklace]
    Outfit.observe({ workbench = true }, pc)
    assert(#sent == 2 and #logs == 2, 'the same items in different slots should count as changed')
    Outfit.setNotifier(nil)
    FindFirstOf = nil
end)

check('auction readiness requires visible backdoor panel and active auction event', function()
    local goOut = obj({})
    function goOut:IsInViewport() return self.visible ~= false end
    goOut.visible = true
    local auction = obj({})
    FindFirstOf = function(cls)
        if cls == 'WBP_GoOut_C' then return goOut end
        if cls == 'BP_EventActor_AuctionDay_C' then return auction end
    end
    Outfit._resetForTest()
    assert(Outfit.isAuctionReady(10))
    goOut.visible = false
    assert(not Outfit.isAuctionReady(11))
    goOut.visible = true
    assert(Outfit.isAuctionReady(12))
    auction = nil
    Outfit._resetForTest()
    assert(not Outfit.isAuctionReady(20))
    auction = obj({})
    assert(Outfit.isAuctionReady(21))
    goOut = nil
    Outfit._resetForTest()
    assert(not Outfit.isAuctionReady(30))
end)

check('auto switch toggle suppresses switching and resets active contexts', function()
    logs = {}
    Outfit.load({ outfitWorkbench = '凿石方案', outfitEnabled = false })
    local worn = {}
    local page = makePage({ '凿石方案' }, worn)
    Outfit.readPresets(page)
    local pc = makePlayer(page)
    Outfit.observe({ workbench = true }, pc)
    assert(#worn == 0, 'disabled auto switch still applied preset')
    Outfit.setEnabled(true)
    Outfit.observe({ workbench = true }, pc)
    assert(#worn == 1 and worn[1] == '凿石方案')
    Outfit.observe({}, pc)
    Outfit.setEnabled(false)
    Outfit.setEnabled(true)
    Outfit.observe({ workbench = true }, pc)
    assert(#worn == 2, 're-enabling auto switch did not reset active context')
    Outfit.setNotifier(nil)
end)

check('workbench tool pickup and consumables tools trigger separate outfit switches', function()
    logs = {}
    Outfit.load({ outfitWorkbench = '凿石方案', outfitConsumables = '消耗品方案' })
    local worn = {}
    local page = makePage({ '凿石方案', '消耗品方案' }, worn)
    Outfit.readPresets(page)
    local pc = makePlayer(page)
    Outfit.setNotifier(function() end)
    Outfit.observe({ workbench = true, workbenchPickup = 'toolA' }, pc)
    assert(#worn == 1 and worn[1] == '凿石方案')
    Outfit.observe({ workbench = true, workbenchPickup = 'toolA' }, pc)
    assert(#worn == 1, 'same held workbench tool switched repeatedly')
    Outfit.observe({ workbench = true, workbenchPickup = 'toolB' }, pc)
    assert(#worn == 2 and worn[2] == '凿石方案', 'picking up another workbench tool did not switch')
    Outfit.observe({ workbench = true, consumables = 'sprayer' }, pc)
    assert(#worn == 3 and worn[3] == '消耗品方案', 'consumables tool did not switch outfit')
    Outfit.observe({ workbench = true, consumables = 'sprayer' }, pc)
    assert(#worn == 3, 'same consumables tool switched repeatedly')
    Outfit.observe({ workbench = true, consumables = 'injector' }, pc)
    assert(#worn == 4 and worn[4] == '消耗品方案', 'different consumables tool did not switch')
    Outfit.observe({}, pc)
    Outfit.setNotifier(nil)
end)

check('held tool detection maps chisels and consumables and ignores other tools', function()
    local toolName, toolAddr = nil, 1
    local tool = obj({})
    function tool:IsValid() return true end
    function tool:GetFullName() return toolName .. ' /Game/Path.Tool' end
    function tool:GetAddress() return toolAddr end
    local handling = obj({})
    function handling:GetHeldTool() return toolName and tool or nil end
    local station = obj({})
    function station:GetComponentByClass() return handling end
    StaticFindObject = function(path)
        if path == '/Script/GCMC.ToolHandlingComponent' then return obj({}) end
        return nil
    end
    toolName = 'BP_Tool_Chisel_Precision_C'
    local outfit, id = Outfit.heldToolOutfit(station)
    assert(outfit == 'workbench' and id == toolAddr, 'precision chisel should map to workbench outfit')
    toolName = 'BP_Tool_Sprayer_C'
    outfit, id = Outfit.heldToolOutfit(station)
    assert(outfit == 'consumables' and id == toolAddr, 'sprayer should map to consumables outfit')
    toolName = 'BP_Tool_Unknown_C'
    assert(Outfit.heldToolOutfit(station) == nil, 'unknown tool should not map')
    toolName = nil
    assert(Outfit.heldToolOutfit(station) == nil, 'empty hand should not map')
    assert(Outfit.heldToolOutfit(nil) == nil, 'missing station should not map')
    StaticFindObject = nil
end)

assert(failures == 0, failures .. ' outfit failures')
