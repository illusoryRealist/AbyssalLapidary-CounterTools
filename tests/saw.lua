-- 从补丁根目录运行：线锯 9 面顺切、姿态换算、钩子与工具栏接入回归
package.path = './Mods/CounterTools/Scripts/?.lua;' .. package.path
local Saw = require('saw')

local function ivec(x, y, z) return {X = x, Y = y, Z = z} end
local function obj(t)
    t = t or {}
    function t:IsValid() return not self.destroyed end
    function t:GetAddress() return tostring(self) end
    return t
end
local function dot(a, b) return a.X * b.X + a.Y * b.Y + a.Z * b.Z end
local function same(a, b) return a and b and a.X == b.X and a.Y == b.Y and a.Z == b.Z end

local ROTATE_HOOK = '/Game/AGCMC/OreAndGem/Workbench/Tool/Saw/BP_Tool_CopingSaw_Separation.BP_Tool_CopingSaw_Separation_C:OnToolAdjust1_Event'
local TURN_HOOK = '/Game/AGCMC/OreAndGem/Workbench/Tool/Saw/BP_Tool_CopingSaw_Separation.BP_Tool_CopingSaw_Separation_C:OnToolAdjust2_Event'

local hooks = {}
local registered = 0
function RegisterHook(path, fn)
    hooks[path] = fn
    registered = registered + 1
end

local handlingClass = obj()
local kml = obj()
function kml:GetForwardVector() return ivec(1, 0, 0) end
function kml:GetRightVector() return ivec(0, 1, 0) end
function kml:InverseTransformDirection(_, v) return v end
local gs = obj()
function StaticFindObject(path)
    if path == '/Script/GCMC.ToolHandlingComponent' then return handlingClass end
    if path == '/Script/Engine.Default__KismetMathLibrary' then return kml end
    if path == '/Script/Engine.Default__GameplayStatics' then return gs end
    return nil
end

local logs = {}
local function makeTool(opts)
    opts = opts or {}
    local pose = opts.pose or {blade = ivec(1, 0, 0), cut = ivec(0, 1, 0), step = 2}
    local t = obj({
        StableSawBaseBlade = pose.blade and ivec(pose.blade.X, pose.blade.Y, pose.blade.Z) or nil,
        StableSawBaseCut = pose.cut and ivec(pose.cut.X, pose.cut.Y, pose.cut.Z) or nil,
        bTransformLocked = false,
        bSawing = false,
    })
    if not opts.omitStep then t.SawDirectionStep = pose.step end
    local className = opts.className or 'BP_Tool_CopingSaw_Separation_C'
    function t:GetFullName() return className .. ' /Game/Test' end
    return t
end

local function fixture(opts)
    opts = opts or {}
    Saw._resetForTest()
    hooks = {}
    registered = 0
    logs = {}
    Saw.setLogger(function(msg) logs[#logs + 1] = msg end)
    Saw.setTurnEnhanced(true)
    local world = obj()
    function world:GetTransform() return {} end
    function world:K2_GetActorLocation() return ivec(0, 0, 0) end
    local ore = obj({CurrentVoxelWorld = world, InStorage = opts.inStorage == true})
    local bench = obj({CurrentVoxelWorldCtl = ore})
    local cm = obj()
    function cm:GetCameraRotation() return {Pitch = 0, Yaw = 0, Roll = 0} end
    function cm:GetCameraLocation() return ivec(-10, 0, 0) end
    local controller = obj({PlayerCameraManager = cm})
    local tool = opts.tool or makeTool(opts)
    local handler = obj({tool = tool})
    function handler:GetHeldTool() return self.tool end
    function bench:GetComponentByClass(cls) assert(cls == handlingClass); return handler end
    Saw.bind(bench, controller)
    return {bench = bench, ore = ore, world = world, tool = tool, handler = handler, controller = controller}
end

local function poseFor(idx)
    return Saw.poseForPlane(idx, ivec(1, 0, 0), ivec(0, 1, 0), ivec(1, 0, 0), ivec(0, 0, 1))
end

local function setPlane(f, idx)
    local bb, bc, step = poseFor(idx)
    assert(bb and bc, 'no pose for plane ' .. idx)
    f.tool.StableSawBaseBlade = ivec(bb.X, bb.Y, bb.Z)
    f.tool.StableSawBaseCut = ivec(bc.X, bc.Y, bc.Z)
    f.tool.SawDirectionStep = step
    return bb, bc, step
end

local function check(name, f)
    local ok, err = pcall(f)
    print(ok and 'PASS' or 'FAIL', name, err or '')
end

check('nine planes and native blade formula stay aligned', function()
    local planes = Saw.getPlanes()
    assert(#planes == 9, 'expected 9 planes')
    local ortho, diag, labels = 0, 0, {}
    for i, p in ipairs(planes) do
        assert(p.id == i and p.normal and p.label and not labels[p.label], 'invalid plane entry ' .. i)
        labels[p.label] = true
        if p.kind == 'ortho' then ortho = ortho + 1 else assert(p.kind == 'diag'); diag = diag + 1 end
        local n = p.normal
        assert(math.abs(n.X) + math.abs(n.Y) + math.abs(n.Z) == 1 or math.abs(n.X) + math.abs(n.Y) + math.abs(n.Z) == 2,
            'unnormalized plane normal')
    end
    assert(ortho == 3 and diag == 6, 'plane layout mismatch')
    local blade, cut = ivec(1, 0, 0), ivec(0, 0, 1)
    local expected = {ivec(1, 0, 0), ivec(1, 1, 0), ivec(0, 1, 0), ivec(-1, 1, 0), ivec(1, 0, 0)}
    for step = 0, 4 do
        assert(same(Saw.bladeAxis(blade, cut, step), expected[step + 1]), 'blade formula mismatch at step ' .. step)
    end
    assert(same(Saw.bladeAxis(blade, cut, -1), expected[4]), 'negative step should wrap')
    assert(Saw.bladeAxis(ivec(0, 0, 1), ivec(0, 0, 1), 0) == nil, 'parallel blade/cut accepted')
    assert(Saw.bladeAxis(ivec(2, 0, 0), cut, 0) == nil, 'non-unit blade accepted')
    assert(Saw.planeIndex(blade, cut, 0) == 2 and Saw.planeIndex(blade, cut, 1) == 5
        and Saw.planeIndex(blade, cut, 2) == 1 and Saw.planeIndex(blade, cut, 3) == 4, 'plane index mapping wrong')
    local seen = {}
    local axes = {ivec(1, 0, 0), ivec(-1, 0, 0), ivec(0, 1, 0), ivec(0, -1, 0), ivec(0, 0, 1), ivec(0, 0, -1)}
    for _, c in ipairs(axes) do
        for _, b in ipairs(axes) do
            if dot(b, c) == 0 then
                for step = 0, 3 do
                    local idx = Saw.planeIndex(b, c, step)
                    assert(idx and idx >= 1 and idx <= 9, 'missing plane for axis pair')
                    seen[idx] = true
                end
            end
        end
    end
    for i = 1, 9 do assert(seen[i], 'plane unreachable: ' .. i) end
end)

check('pose solver targets each plane from any view direction and respects forced cuts', function()
    local looks = {nil, ivec(1, 0, 0), ivec(0, 1, 0), ivec(0, 0, 1)}
    local rights = {nil, ivec(1, 0, 0), ivec(0, 1, 0), ivec(0, 0, 1)}
    for idx = 1, 9 do
        for _, look in ipairs(looks) do
            for _, right in ipairs(rights) do
                local bb, bc, step = Saw.poseForPlane(idx, look, right, ivec(1, 0, 0), ivec(0, 0, 1))
                assert(bb and bc and step, ('no pose for plane %d'):format(idx))
                assert(dot(bb, bc) == 0, 'pose axes not perpendicular')
                assert(Saw.planeIndex(bb, bc, step) == idx, ('plane %d pose resolves elsewhere'):format(idx))
            end
        end
    end
    local bb, bc, step = Saw.poseForPlane(4, ivec(1, 0, 0), ivec(0, 1, 0), ivec(1, 0, 0), ivec(0, 0, 1), ivec(0, 0, 1))
    assert(bb and same(bc, ivec(0, 0, 1)) and Saw.planeIndex(bb, bc, step) == 4, 'valid forced cut was not honored')
    local b2, c2, s2 = Saw.poseForPlane(1, ivec(1, 0, 0), ivec(0, 1, 0), ivec(1, 0, 0), ivec(0, 0, 1), ivec(1, 0, 0))
    assert(b2 and Saw.planeIndex(b2, c2, s2) == 1, 'invalid forced cut should fall back to a valid cut axis')
    local p1b, p1c, p1s = poseFor(5)
    local fb, fc, fs = Saw.flipCutPose(p1b, p1c, p1s, ivec(0, 1, 0))
    assert(fb and same(fc, ivec(-p1c.X, -p1c.Y, -p1c.Z)), 'flipCutPose did not reverse cut direction')
    assert(Saw.planeIndex(fb, fc, fs) == 5, 'flipCutPose changed cutting plane')
end)

check('actions cycle all nine planes, toggle straight/diagonal and flip cut side', function()
    local f = fixture()
    setPlane(f, 1)
    local st = Saw.getState()
    assert(st and st.active and st.planeIndex == 1 and st.kind == 'ortho' and st.label == '直切 1/3'
        and st.locked == false and st.angle == st.step * 45, 'initial state wrong')
    assert(Saw.step() == false, 'idle step should not report updates')
    local expected = {2, 3, 4, 5, 6, 7, 8, 9, 1}
    for _, idx in ipairs(expected) do
        assert(Saw.action('nextPlane') == true, 'nextPlane failed at ' .. idx)
        local updated, msg = Saw.step()
        assert(updated and type(msg) == 'string' and msg:find('线锯：', 1, true), 'action did not emit notice')
        local s = Saw.getState()
        assert(s.planeIndex == idx and s.axisTag, ('expected plane %d, got %s'):format(idx, tostring(s.planeIndex)))
    end
    setPlane(f, 1)
    assert(Saw.action('prevPlane') == true and Saw.getState().planeIndex == 9, 'prevPlane should wrap to plane 9')
    setPlane(f, 9)
    assert(Saw.action('toggleKind') == true and Saw.getState().planeIndex == 1
        and Saw.getState().kind == 'ortho', 'toggleKind should jump to straight plane')
    assert(Saw.action('toggleKind') == true and Saw.getState().planeIndex == 4
        and Saw.getState().kind == 'diag', 'toggleKind should jump to diagonal plane')
    setPlane(f, 6)
    local cutBefore = ivec(f.tool.StableSawBaseCut.X, f.tool.StableSawBaseCut.Y, f.tool.StableSawBaseCut.Z)
    assert(Saw.action('flipCut') == true, 'flipCut failed')
    local cutAfter = f.tool.StableSawBaseCut
    assert(same(cutAfter, ivec(-cutBefore.X, -cutBefore.Y, -cutBefore.Z)) and Saw.getState().planeIndex == 6,
        'flipCut did not invert cut while keeping plane')
    assert(Saw.action('bogus') == false, 'unknown action should be rejected')
    assert(Saw.step() == true and Saw.step() == false, 'notices should clear after one step')
end)

check('locked saw and non-saw tools are left untouched', function()
    local f = fixture()
    setPlane(f, 1)
    local bladeBefore = ivec(f.tool.StableSawBaseBlade.X, f.tool.StableSawBaseBlade.Y, f.tool.StableSawBaseBlade.Z)
    f.tool.bTransformLocked = true
    local st = Saw.getState()
    assert(st.locked == true and st.planeIndex == 1, 'locked state not reported')
    assert(Saw.action('nextPlane') == false and Saw.action('flipCut') == false, 'locked saw was modified')
    assert(Saw.step() == false, 'locked saw should not emit updates')
    f.tool.bTransformLocked = false
    f.tool.bSawing = true
    assert(Saw.getState().locked == true and Saw.action('toggleKind') == false, 'sawing saw was modified')
    f.tool.bSawing = false
    assert(same(f.tool.StableSawBaseBlade, bladeBefore), 'locked saw blade changed')
    local f2 = fixture({className = 'BP_Tool_Chisel_C'})
    assert(Saw.heldSaw() == nil and Saw.getState() == nil and Saw.step() == false and Saw.action('nextPlane') == false,
        'foreign tool treated as saw')
    local f3 = fixture({omitStep = true})
    assert(Saw.heldSaw() == nil and Saw.getState() == nil, 'saw without SawDirectionStep treated as saw')
end)

check('blueprint hooks synchronize pose and advance one plane per turn', function()
    local f = fixture()
    setPlane(f, 1)
    local st = Saw.getState()
    assert(st.planeIndex == 1 and registered == 2, 'hooks were not registered once each')
    assert(type(hooks[ROTATE_HOOK]) == 'function' and type(hooks[TURN_HOOK]) == 'function', 'hook path mismatch')
    local ref = {get = function() return f.tool end}
    hooks[ROTATE_HOOK](ref)
    local updated, msg = Saw.step()
    assert(updated and msg == nil, 'rotation hook should only refresh state')
    hooks[TURN_HOOK](ref)
    updated, msg = Saw.step()
    assert(updated and type(msg) == 'string' and msg:find('直切 2/3', 1, true), 'turn hook did not advance plane')
    assert(Saw.getState().planeIndex == 2, 'plane not advanced after turn hook')
    setPlane(f, 9)
    hooks[ROTATE_HOOK](ref)
    hooks[TURN_HOOK](ref)
    assert(Saw.getState().planeIndex == 1, 'turn hook should wrap from plane 9 to plane 1')
    Saw.step()
    Saw.setTurnEnhanced(false)
    setPlane(f, 1)
    hooks[ROTATE_HOOK](ref)
    hooks[TURN_HOOK](ref)
    assert(Saw.getState().planeIndex == 1, 'turn hook should respect disabled enhancement')
    Saw.setTurnEnhanced(true)
end)

check('hooks ignore locked or foreign tools and actions log through the configured logger', function()
    local f = fixture()
    setPlane(f, 1)
    local st = Saw.getState()
    assert(st.planeIndex == 1 and #logs >= 1, 'mount log missing')
    local ref = {get = function() return f.tool end}
    f.tool.bTransformLocked = true
    hooks[ROTATE_HOOK](ref)
    hooks[TURN_HOOK](ref)
    assert(Saw.step() == false and Saw.getState().planeIndex == 1, 'locked saw handled by hooks')
    f.tool.bTransformLocked = false
    local original = f.tool.GetFullName
    function f.tool:GetFullName() return 'BP_Tool_Chisel_C /Game/Test' end
    hooks[ROTATE_HOOK](ref)
    hooks[TURN_HOOK](ref)
    assert(Saw.step() == false, 'foreign tool handled by hooks')
    f.tool.GetFullName = original
    logs = {}
    assert(Saw.action('nextPlane') == true, 'action failed after restoring saw')
    local updated, msg = Saw.step()
    assert(updated and msg and msg:find('直切 2/3', 1, true), 'step notice missing')
    local joined = table.concat(logs, '\n')
    assert(joined:find('线锯切面(nextPlane)', 1, true) and joined:find('直切 2/3', 1, true), 'action log missing')
end)

check('unfitted saw reports pending plane and storage ore still accepts actions', function()
    local f = fixture({inStorage = true})
    f.tool.StableSawBaseBlade = ivec(1, 0, 0)
    f.tool.StableSawBaseCut = ivec(1, 0, 0)
    f.tool.SawDirectionStep = 0
    local st = Saw.getState()
    assert(st and st.active and st.planeIndex == nil and st.label == '待贴合' and st.kind == nil
        and st.axisTag == '+X', 'pending state wrong')
    assert(Saw.action('nextPlane') == true, 'nextPlane should snap pending pose to diagonal')
    assert(Saw.getState().planeIndex == 4, 'pending nextPlane should land on plane 4')
    Saw.step()
    f.tool.StableSawBaseBlade = ivec(1, 0, 0)
    f.tool.StableSawBaseCut = ivec(1, 0, 0)
    assert(Saw.action('flipCut') == true and Saw.getState().planeIndex == 1, 'pending flipCut should land on plane 1')
end)

check('state follows held tool changes and bind(nil) clears everything', function()
    local f = fixture()
    setPlane(f, 1)
    assert(Saw.getState() and Saw.getState().planeIndex == 1, 'initial state missing')
    f.handler.tool = nil
    assert(Saw.getState() == nil and Saw.step() == false and Saw.action('nextPlane') == false, 'unequipped saw still active')
    f.handler.tool = makeTool({className = 'BP_Tool_Chisel_C'})
    assert(Saw.getState() == nil and Saw.step() == false, 'chisel treated as saw')
    f.handler.tool = makeTool()
    assert(Saw.getState() and Saw.getState().active, 'saw not detected after swap')
    Saw.bind(nil, nil)
    assert(Saw.getState() == nil and Saw.step() == false, 'bind(nil) did not clear station')
end)
