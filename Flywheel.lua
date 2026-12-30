--[[
    Xius Marks Bar - Flywheel.lua
    Mark wheels: double left-click (optional Shift/Alt/Ctrl) for target marks or world markers.
    Ping wheel: separate modified double left-click (default Shift) on a unit or the ground.
    Secure mark and ping wheels open in combat via restricted snippets where supported
    (and via keybind). TargetFrame OnDoubleClick is WrapScript'd only so UnitPopup stays clean.
]]

local addonName, ns = ...
local ADDON, XMB = addonName, ns

-- Private flywheel tables keep main-chunk locals well under the Lua 5.1 limit.
local FW = ns._FW or {}
ns._FW = FW
ns.Fn = ns.Fn or {}
ns.State = ns.State or {}
ns.UI = ns.UI or {}
ns.Data = ns.Data or {}
ns.Fn.Flywheel = FW

local C = {
    WHEEL = 164,
    HALF = 82,
    RADIUS = 62,
    INNER = 44,
    DOUBLE_WINDOW = 0.35,
    TARGET_DOUBLE_WINDOW = 0.35,
    SAME_CLICK = 0.08,
    MOVE_LIMIT = 56,
    SPOKE_SIZE = 24,
    SPOKE_HOVER = 30,
    CENTER_UNIT = 52,
    CENTER_WORLD = 40,
    MONITOR_INTERVAL = 0.05,
}
FW.C = C
ns.Data.Flywheel = C

local S = {
    plateUnits = setmetatable({}, { __mode = "k" }),
    nameplateTokens = {},
    targetFrameClickAt = 0,
    targetFrameClickUnit = nil,
    targetFramePulseAt = 0,
    targetFrameOpenAt = 0,
    targetFrameLeftWasDown = false,
    targetFrameGlobalMouse = false,
    targetFramePendingSettings = false,
    monitorElapsed = 0,
    hasPendingClick = false,
    lastClick = { time = 0, kind = nil, guid = nil, unit = nil, x = 0, y = 0 },
    pingClick = { time = 0, kind = nil, guid = nil, unit = nil, x = 0, y = 0 },
    pendingClick = { kind = nil, unit = nil, time = 0, x = 0, y = 0 },
    singleFocus = {},
    inUnitClickHook = false,
    inWorldClickHook = false,
    inFlywheelNote = false,
    nameplateWatchOn = nil,
    worldFrameWrapped = false,
    worldFrameClickToken = 0,
}
FW.S = S
ns.State.Flywheel = S
for n = 1, 40 do
    S.nameplateTokens[n] = "nameplate" .. n
end

local type = type
local pcall = pcall
local pairs = pairs
local tostring = tostring
local setmetatable = setmetatable
local rad = math.rad
local cos = math.cos
local sin = math.sin
local max = math.max
local min = math.min
local match = string.match
local CreateFrame = CreateFrame
local UIParent = UIParent
local GetTime = GetTime
local GetCursorPosition = GetCursorPosition
local UnitExists = UnitExists
local UnitGUID = UnitGUID
local SetPortraitTexture = SetPortraitTexture
local IsShiftKeyDown = IsShiftKeyDown
local IsAltKeyDown = IsAltKeyDown
local IsControlKeyDown = IsControlKeyDown
local IsMouselooking = IsMouselooking
local SpellIsTargeting = SpellIsTargeting
local IsMouseButtonDown = IsMouseButtonDown

local IsSecret = XMB.IsSecret
local IsFiniteNumber = XMB.IsFiniteNumber
local MARK_TEXTURES = XMB.MARK_TEXTURES
local MARK_NAMES = XMB.MARK_NAMES
local WORLD_ICON = XMB.WORLD_ICON
local WORLD_NAMES = XMB.WORLD_NAMES
local PING_TYPES = XMB.PING_TYPES

local watcher = CreateFrame("Frame")
local targetFrameMonitor = CreateFrame("Frame")
S.watcher = watcher
S.targetFrameMonitor = targetFrameMonitor
ns.UI.flywheelWatcher = watcher
ns.UI.targetFrameMonitor = targetFrameMonitor

function FW.CombatLocked()
    return XMB:CombatLocked()
end

function FW.SetFrameRef(frame, label, ref)
    if not frame or not label or not ref or FW.CombatLocked() then
        return
    end
    if type(_G.SecureHandlerSetFrameRef) == "function" then
        _G.SecureHandlerSetFrameRef(frame, label, ref)
    elseif frame.SetFrameRef then
        frame:SetFrameRef(label, ref)
    end
end

function FW.WrapScript(frame, script, header, preBody, postBody)
    if not frame or not script or not header or FW.CombatLocked() then
        return false
    end
    -- SecureHandlerWrapScript accepts OnClick, PreClick, PostClick, OnDoubleClick, OnEnter, OnLeave, OnShow, OnHide.
    if script == "OnMouseUp" or script == "OnMouseDown" then
        return false
    end
    if type(_G.SecureHandlerWrapScript) == "function" then
        return pcall(_G.SecureHandlerWrapScript, frame, script, header, preBody, postBody)
    elseif header.WrapScript then
        return pcall(header.WrapScript, header, frame, script, preBody, postBody)
    end
    return false
end

-- Resume wheel create/settings/unit attrs once combat lockdown ends.
function FW.QueueFlywheelResume()
    XMB:DeferCombat("xmb-flywheel-resume", function()
        XMB:EnsureFlywheel()
        if XMB.pendingMarkUnit or XMB.markUnit then
            XMB:UseMarkUnit(XMB.markUnit or "target")
        end
        if XMB.pendingFlywheelSettings then
            XMB:ApplyFlywheelSettings()
        end
        if XMB.ArmBarFlywheelOpener then
            XMB:ArmBarFlywheelOpener()
        end
        if XMB.UpdateTargetFrameMonitor then
            XMB:UpdateTargetFrameMonitor()
        end
    end)
end

function FW.Clock()
    if type(GetTime) ~= "function" then
        return 0
    end
    local ok, value = pcall(GetTime)
    if ok and IsFiniteNumber(value) then
        return value
    end
    return 0
end

-- GetMousePosition is 0..1. Anchor to UIParent (not WorldFrame) so UI scale matches
-- GetCursorPosition() / UIParent:GetEffectiveScale() out of combat.
local OPEN_UNIT_SNIPPET = [[
if down or self:GetAttribute("enabled") == 0 then
  return
end
local wheel = self:GetFrameRef("unitwheel")
local other = self:GetFrameRef("worldwheel")
local ping = self:GetFrameRef("pingwheel")
local block = self:GetFrameRef("block")
local wf = self:GetFrameRef("worldframe")
local ui = self:GetFrameRef("uiparent")
if not wheel then
  return
end
if other and other:IsShown() then
  other:Hide()
end
if ping and ping:IsShown() then
  ping:Hide()
end
if wheel:IsShown() then
  wheel:Hide()
  if block then
    block:Hide()
  end
  return
end
wheel:SetScale(1)
wheel:SetAlpha(1)
wheel:ClearAllPoints()
if wf and ui then
  local nx, ny = wf:GetMousePosition()
  if nx and ny then
    wheel:SetPoint("CENTER", ui, "BOTTOMLEFT", nx * ui:GetWidth(), ny * ui:GetHeight())
  else
    wheel:SetPoint("CENTER", "$cursor")
  end
else
  wheel:SetPoint("CENTER", "$cursor")
end
if block then
  block:Show()
end
wheel:Show()
]]

local OPEN_WORLD_SNIPPET = [[
if down or self:GetAttribute("enabled") == 0 then
  return
end
local wheel = self:GetFrameRef("worldwheel")
local other = self:GetFrameRef("unitwheel")
local ping = self:GetFrameRef("pingwheel")
local block = self:GetFrameRef("block")
local wf = self:GetFrameRef("worldframe")
local ui = self:GetFrameRef("uiparent")
if not wheel then
  return
end
if other and other:IsShown() then
  other:Hide()
end
if ping and ping:IsShown() then
  ping:Hide()
end
if wheel:IsShown() then
  wheel:Hide()
  if block then
    block:Hide()
  end
  return
end
wheel:SetScale(1)
wheel:SetAlpha(1)
wheel:ClearAllPoints()
if wf and ui then
  local nx, ny = wf:GetMousePosition()
  if nx and ny then
    wheel:SetPoint("CENTER", ui, "BOTTOMLEFT", nx * ui:GetWidth(), ny * ui:GetHeight())
  else
    wheel:SetPoint("CENTER", "$cursor")
  end
else
  wheel:SetPoint("CENTER", "$cursor")
end
if block then
  block:Show()
end
wheel:Show()
]]

local OPEN_PING_SNIPPET = [[
if down or self:GetAttribute("enabled") == 0 then
  return
end
local wheel = self:GetFrameRef("pingwheel")
local unit = self:GetFrameRef("unitwheel")
local world = self:GetFrameRef("worldwheel")
local block = self:GetFrameRef("block")
local wf = self:GetFrameRef("worldframe")
local ui = self:GetFrameRef("uiparent")
if not wheel then
  return
end
if unit and unit:IsShown() then
  unit:Hide()
end
if world and world:IsShown() then
  world:Hide()
end
if wheel:IsShown() then
  wheel:Hide()
  if block then
    block:Hide()
  end
  return
end
wheel:SetScale(1)
wheel:SetAlpha(1)
wheel:ClearAllPoints()
if wf and ui then
  local nx, ny = wf:GetMousePosition()
  if nx and ny then
    wheel:SetPoint("CENTER", ui, "BOTTOMLEFT", nx * ui:GetWidth(), ny * ui:GetHeight())
  else
    wheel:SetPoint("CENTER", "$cursor")
  end
else
  wheel:SetPoint("CENTER", "$cursor")
end
if block then
  block:Show()
end
wheel:Show()
]]

local CLOSE_ALL_SNIPPET = [[
local unit = self:GetFrameRef("unitwheel")
local world = self:GetFrameRef("worldwheel")
local ping = self:GetFrameRef("pingwheel")
local block = self:GetFrameRef("block")
if unit then
  unit:Hide()
end
if world then
  world:Hide()
end
if ping then
  ping:Hide()
end
if block then
  block:Hide()
end
]]

local SPOKE_CLOSE_SNIPPET = [[
if down then
  return
end
local parent = self:GetParent()
if parent then
  parent:Hide()
end
local unit = control:GetFrameRef("unitwheel")
local world = control:GetFrameRef("worldwheel")
local ping = control:GetFrameRef("pingwheel")
local block = control:GetFrameRef("block")
if unit and unit:IsShown() then
  unit:Hide()
end
if world and world:IsShown() then
  world:Hide()
end
if ping and ping:IsShown() then
  ping:Hide()
end
if block and block:IsShown() then
  block:Hide()
end
]]

local UNIT_FRAME_OPEN_SNIPPET = [[
if button ~= "LeftButton" then
  return
end
local shift = IsShiftKeyDown()
local alt = IsAltKeyDown()
local ctrl = IsControlKeyDown()
local wf = control:GetFrameRef("worldframe")
local ui = control:GetFrameRef("uiparent")
local block = control:GetFrameRef("block")
local unitWheel = control:GetFrameRef("unitwheel")
local worldWheel = control:GetFrameRef("worldwheel")
local pingWheel = control:GetFrameRef("pingwheel")
local pmode = control:GetAttribute("pingModifier") or "SHIFT_DOUBLE"
local okPing = false
if control:GetAttribute("enabledPing") ~= 0 and pingWheel then
  if pmode == "SHIFT_DOUBLE" then
    okPing = shift and not alt and not ctrl
  elseif pmode == "ALT_DOUBLE" then
    okPing = alt and not shift and not ctrl
  elseif pmode == "CTRL_DOUBLE" then
    okPing = ctrl and not shift and not alt
  end
end
local wheel, other1, other2
if okPing then
  wheel, other1, other2 = pingWheel, unitWheel, worldWheel
else
  if control:GetAttribute("enabledUnit") == 0 or not unitWheel then
    return
  end
  local mode = control:GetAttribute("modifier") or "NONE"
  if mode == "SHIFT_DOUBLE" then
    if not (shift and not alt and not ctrl) then return end
  elseif mode == "ALT_DOUBLE" then
    if not (alt and not shift and not ctrl) then return end
  elseif mode == "CTRL_DOUBLE" then
    if not (ctrl and not shift and not alt) then return end
  elseif mode == "NONE" then
    if shift or alt or ctrl then return end
  else
    return
  end
  wheel, other1, other2 = unitWheel, worldWheel, pingWheel
end
if other1 and other1:IsShown() then
  other1:Hide()
end
if other2 and other2:IsShown() then
  other2:Hide()
end
wheel:SetScale(1)
wheel:SetAlpha(1)
wheel:ClearAllPoints()
if wf and ui then
  local nx, ny = wf:GetMousePosition()
  if nx and ny then
    wheel:SetPoint("CENTER", ui, "BOTTOMLEFT", nx * ui:GetWidth(), ny * ui:GetHeight())
  else
    wheel:SetPoint("CENTER", "$cursor")
  end
else
  wheel:SetPoint("CENTER", "$cursor")
end
if block then
  block:Show()
end
wheel:Show()
]]

local BAR_WORLD_OPEN_SNIPPET = [[
if button ~= "LeftButton" then
  return
end
if control:GetAttribute("enabledWorld") == 0 then
  return
end
local mode = control:GetAttribute("modifier") or "NONE"
local shift = IsShiftKeyDown()
local alt = IsAltKeyDown()
local ctrl = IsControlKeyDown()
if mode == "SHIFT_DOUBLE" then
  if not (shift and not alt and not ctrl) then return end
elseif mode == "ALT_DOUBLE" then
  if not (alt and not shift and not ctrl) then return end
elseif mode == "CTRL_DOUBLE" then
  if not (ctrl and not shift and not alt) then return end
elseif mode == "NONE" then
  if shift or alt or ctrl then return end
else
  return
end
local wheel = control:GetFrameRef("worldwheel")
local other = control:GetFrameRef("unitwheel")
local ping = control:GetFrameRef("pingwheel")
local block = control:GetFrameRef("block")
local wf = control:GetFrameRef("worldframe")
local ui = control:GetFrameRef("uiparent")
if not wheel then
  return
end
if other and other:IsShown() then
  other:Hide()
end
if ping and ping:IsShown() then
  ping:Hide()
end
wheel:SetScale(1)
wheel:SetAlpha(1)
wheel:ClearAllPoints()
if wf and ui then
  local nx, ny = wf:GetMousePosition()
  if nx and ny then
    wheel:SetPoint("CENTER", ui, "BOTTOMLEFT", nx * ui:GetWidth(), ny * ui:GetHeight())
  else
    wheel:SetPoint("CENTER", "$cursor")
  end
else
  wheel:SetPoint("CENTER", "$cursor")
end
if block then
  block:Show()
end
wheel:Show()
]]

-- OnDoubleClick is a supported WrapScript. The client already counted the double-click.
local WORLD_FRAME_DOUBLE_SNIPPET = [[
if button ~= "LeftButton" then
  return
end
local shift = IsShiftKeyDown()
local alt = IsAltKeyDown()
local ctrl = IsControlKeyDown()
local wf = control:GetFrameRef("worldframe")
local ui = control:GetFrameRef("uiparent")
if not (wf and ui) then
  return
end
local nx, ny = wf:GetMousePosition()
if not (nx and ny) then
  return
end
local px = nx * ui:GetWidth()
local py = ny * ui:GetHeight()
local unitWheel = control:GetFrameRef("unitwheel")
local worldWheel = control:GetFrameRef("worldwheel")
local pingWheel = control:GetFrameRef("pingwheel")
local block = control:GetFrameRef("block")
local pmode = control:GetAttribute("pingModifier") or "SHIFT_DOUBLE"
local okPing = false
if control:GetAttribute("enabledPing") ~= 0 and pingWheel then
  if pmode == "SHIFT_DOUBLE" then
    okPing = shift and not alt and not ctrl
  elseif pmode == "ALT_DOUBLE" then
    okPing = alt and not shift and not ctrl
  elseif pmode == "CTRL_DOUBLE" then
    okPing = ctrl and not shift and not alt
  end
end
local wheel, other1, other2
if okPing then
  wheel, other1, other2 = pingWheel, unitWheel, worldWheel
else
  local mode = control:GetAttribute("modifier") or "NONE"
  local okMod = false
  if mode == "SHIFT_DOUBLE" then
    okMod = shift and not alt and not ctrl
  elseif mode == "ALT_DOUBLE" then
    okMod = alt and not shift and not ctrl
  elseif mode == "CTRL_DOUBLE" then
    okMod = ctrl and not shift and not alt
  elseif mode == "NONE" then
    okMod = not shift and not alt and not ctrl
  end
  if not okMod then
    return
  end
  local hasMouseover = SecureCmdOptionParse("[@mouseover,exists] 1; 0") == "1"
  if hasMouseover and control:GetAttribute("enabledUnit") ~= 0 and unitWheel then
    wheel, other1, other2 = unitWheel, worldWheel, pingWheel
  elseif control:GetAttribute("enabledWorld") ~= 0 and worldWheel then
    wheel, other1, other2 = worldWheel, unitWheel, pingWheel
  else
    return
  end
end
if other1 and other1:IsShown() then
  other1:Hide()
end
if other2 and other2:IsShown() then
  other2:Hide()
end
wheel:SetScale(1)
wheel:SetAlpha(1)
wheel:ClearAllPoints()
wheel:SetPoint("CENTER", ui, "BOTTOMLEFT", px, py)
if block then
  block:Show()
end
wheel:Show()
]]

function FW.CursorRaw()
    if type(GetCursorPosition) ~= "function" then
        return 0, 0
    end
    local ok, x, y = pcall(GetCursorPosition)
    if not ok or not IsFiniteNumber(x) or not IsFiniteNumber(y) then
        return 0, 0
    end
    return x, y
end

-- Pixel under the cursor in UIParent space: GetCursorPosition() / UIParent:GetEffectiveScale().
-- Matches restricted nx * ui:GetWidth() / ny * ui:GetHeight() at any UI scale.
function FW.CursorPoint()
    local x, y = FW.CursorRaw()
    local scale = 1
    if UIParent and UIParent.GetEffectiveScale then
        local rawScale = UIParent:GetEffectiveScale()
        if IsFiniteNumber(rawScale) and rawScale > 0 then
            scale = rawScale
        end
    end
    x, y = x / scale, y / scale
    local sw, sh = 1024, 768
    if UIParent then
        local rawW = UIParent:GetWidth()
        local rawH = UIParent:GetHeight()
        if IsFiniteNumber(rawW) and rawW > 0 then
            sw = rawW
        end
        if IsFiniteNumber(rawH) and rawH > 0 then
            sh = rawH
        end
    end
    if not IsFiniteNumber(sw) or sw <= 0 then
        sw = 1024
    end
    if not IsFiniteNumber(sh) or sh <= 0 then
        sh = 768
    end
    x = max(C.HALF, min(sw - C.HALF, x))
    y = max(C.HALF, min(sh - C.HALF, y))
    return x, y
end

function FW.ShowTip(owner, title, line)
    if not XMB.db or not XMB.db.showTooltips or not GameTooltip or not title then
        return
    end
    local ok = pcall(GameTooltip.SetOwner, GameTooltip, owner, "ANCHOR_RIGHT")
    if not ok then
        return
    end
    GameTooltip:SetText(title, 0.95, 0.78, 0.28)
    if line then
        GameTooltip:AddLine(line, 0.9, 0.9, 0.9, true)
    end
    GameTooltip:Show()
end

function FW.HideTip()
    if GameTooltip then
        GameTooltip:Hide()
    end
end

function FW.PlaceSpoke(parent, btn, index, radius)
    local angle = rad(90 - (index - 1) * 45)
    local dist = radius or C.RADIUS
    btn:ClearAllPoints()
    btn:SetPoint("CENTER", parent, "CENTER", cos(angle) * dist, sin(angle) * dist)
end

function FW.PaintMark(icon, index)
    if not icon then
        return
    end
    local core = ns._CF
    if core and core.ApplyRaidIcon then
        core.ApplyRaidIcon(icon, index)
    else
        icon:SetTexture("Interface\\TargetingFrame\\UI-RaidTargetingIcons")
        local col = (index - 1) % 4
        local row = math.floor((index - 1) / 4)
        if icon.SetTexCoord then
            icon:SetTexCoord(col * 0.25, col * 0.25 + 0.25, row * 0.25, row * 0.25 + 0.25)
        end
    end
    icon:SetSize(C.SPOKE_SIZE, C.SPOKE_SIZE)
    icon:SetAlpha(1)
    icon:Show()
end

function FW.ArmMark(btn, kind, marker)
    -- World markers use secure /wm and /cwm macros (CheckAddSecureSlashCommand).
    -- Target marks use Blizzard's native SECURE_ACTIONS.raidtarget (type="raidtarget"),
    -- which executes SetRaidTarget directly inside untainted SecureTemplates.lua.
    -- useOnKeyDown=false so AnyDown+AnyUp only fires once on release.
    if not btn or FW.CombatLocked() then
        return
    end
    btn:RegisterForClicks("AnyDown", "AnyUp")
    btn:SetAttribute("useOnKeyDown", false)
    btn:SetAttribute("checkselfcast", false)
    btn:SetAttribute("checkfocuscast", false)
    if btn.SetMouseClickEnabled then
        btn:SetMouseClickEnabled(true)
    end
    btn:EnableMouse(true)
    if kind == "world" then
        local macro
        if marker and marker > 0 then
            -- /wm N (no [@cursor]) arms the green ground-target reticle for precise placement.
            -- Clear-all uses "all" (Forever ignores "0").
            macro = "/wm " .. marker
            btn.xmbWorldMarker = marker
        else
            macro = "/cwm all"
        end
        btn.xmbTargetMarker = nil
        btn:SetAttribute("type", "macro")
        btn:SetAttribute("type1", "macro")
        btn:SetAttribute("*type1", "macro")
        btn:SetAttribute("macrotext", macro)
        btn:SetAttribute("macrotext1", macro)
        btn:SetAttribute("*macrotext1", macro)
    else
        btn.xmbTargetMarker = true
        btn.xmbWorldMarker = nil
        btn:SetAttribute("unit", "target")
        btn:SetAttribute("type", "raidtarget")
        btn:SetAttribute("type1", "raidtarget")
        btn:SetAttribute("*type1", "raidtarget")
        btn:SetAttribute("macrotext", nil)
        btn:SetAttribute("macrotext1", nil)
        btn:SetAttribute("*macrotext1", nil)
        if marker and marker > 0 then
            btn:SetAttribute("marker", marker)
            btn:SetAttribute("marker1", marker)
            btn:SetAttribute("*marker1", marker)
            btn:SetAttribute("action", "toggle")
            btn:SetAttribute("action1", "toggle")
            btn:SetAttribute("*action1", "toggle")
        else
            btn:SetAttribute("marker", nil)
            btn:SetAttribute("marker1", nil)
            btn:SetAttribute("*marker1", nil)
            btn:SetAttribute("action", "clear")
            btn:SetAttribute("action1", "clear")
            btn:SetAttribute("*action1", "clear")
        end
    end
    -- Right click has no mark. It only closes the wheel.
    btn:SetAttribute("type2", "")
    btn:SetAttribute("*type2", "")
    btn:SetAttribute("action2", nil)
    btn:SetAttribute("*action2", nil)
    btn:SetAttribute("macrotext2", nil)
    btn:SetAttribute("*macrotext2", nil)
    btn.xmbWheelMark = true
    if XMB.BindSpokePostClick then
        XMB.BindSpokePostClick(btn)
    end
end

function FW.MakeActionButton(parent, name)
    -- SecureHandlerBaseTemplate lets WrapScript PostClick hide the wheel in combat.
    local ok, btn = pcall(
        CreateFrame,
        "Button",
        name,
        parent,
        "SecureActionButtonTemplate,SecureHandlerBaseTemplate"
    )
    if ok and btn then
        return btn
    end
    return CreateFrame("Button", name, parent, "SecureActionButtonTemplate")
end

function FW.ResetWheelIcons()
    local uList = XMB.flywheelUnitButtons
    if uList then
        for i = 1, #uList do
            local icon = uList[i].icon
            if icon then
                icon:SetSize(C.SPOKE_SIZE, C.SPOKE_SIZE)
            end
        end
    end
    local wList = XMB.flywheelWorldButtons
    if wList then
        for i = 1, #wList do
            local icon = wList[i].icon
            if icon then
                icon:SetSize(C.SPOKE_SIZE, C.SPOKE_SIZE)
            end
        end
    end
    local pList = XMB.flywheelPingButtons
    if pList then
        for i = 1, #pList do
            local b = pList[i]
            if b.icon then
                b.icon:SetSize(b.pingIconBaseSize or C.SPOKE_SIZE, b.pingIconBaseSize or C.SPOKE_SIZE)
                b.icon:SetAlpha(0.92)
            end
            if b.pingRing and b.pingSpec and b.pingSpec.ring then
                local rc = b.pingSpec.ring
                b.pingRing:SetColorTexture(rc[1], rc[2], rc[3], 0.85)
            end
        end
    end
end

function FW.SyncNameplateWatch()
    local db = XMB.db
    local want = db and (db.flywheelUnits or db.flywheelWorld or db.flywheelPings) and true or false
    if want == S.nameplateWatchOn then
        return
    end
    S.nameplateWatchOn = want
    if want then
        pcall(watcher.RegisterEvent, watcher, "NAME_PLATE_UNIT_ADDED")
    else
        pcall(watcher.UnregisterEvent, watcher, "NAME_PLATE_UNIT_ADDED")
    end
end

function XMB:ApplyFlywheelSettings()
    local db = self.db
    if FW.CombatLocked() then
        self.pendingFlywheelSettings = true
        FW.QueueFlywheelResume()
        return
    end
    self.pendingFlywheelSettings = nil
    if self.UpdateTargetFrameMonitor then
        self:UpdateTargetFrameMonitor()
    end
    FW.SyncNameplateWatch()
    local unitsOn = (not db or db.flywheelUnits ~= false) and 1 or 0
    local worldOn = (not db or db.flywheelWorld ~= false) and 1 or 0
    local pingsOn = (not db or db.flywheelPings ~= false) and 1 or 0
    if self.flywheelToggle then
        self.flywheelToggle:SetAttribute("enabled", unitsOn)
    end
    if self.flywheelWorldToggle then
        self.flywheelWorldToggle:SetAttribute("enabled", worldOn)
    end
    if self.flywheelPingToggle then
        self.flywheelPingToggle:SetAttribute("enabled", pingsOn)
    end
    if self.flywheelHeader then
        self.flywheelHeader:SetAttribute("enabledUnit", unitsOn)
        self.flywheelHeader:SetAttribute("enabledWorld", worldOn)
        self.flywheelHeader:SetAttribute("enabledPing", pingsOn)
        self.flywheelHeader:SetAttribute("modifier", FW.NormalizedFlywheelModifier(db))
        self.flywheelHeader:SetAttribute("pingModifier", FW.NormalizedPingWheelModifier(db))
        self.flywheelHeader:SetAttribute("wfClick1", 0)
    end
    if unitsOn == 0 and self.unitFlywheel and self.unitFlywheel:IsShown() then
        self.unitFlywheel:Hide()
    end
    if worldOn == 0 and self.worldFlywheel and self.worldFlywheel:IsShown() then
        self.worldFlywheel:Hide()
    end
    if pingsOn == 0 and self.pingFlywheel and self.pingFlywheel:IsShown() then
        self.pingFlywheel:Hide()
    end
    if unitsOn == 0 and worldOn == 0 and pingsOn == 0 and self.flywheelBlocker and self.flywheelBlocker:IsShown() then
        self.flywheelBlocker:Hide()
    end
end

function XMB:FlywheelCombatNotice()
    -- Wheels open in combat through Blizzard's restricted SecureHandler snippets.
end

function FW.CallTruthy(func, ...)
    if type(func) ~= "function" then
        return false
    end
    local ok, value = pcall(func, ...)
    if not ok or IsSecret(value) then
        return false
    end
    return not not value
end

-- Unit tokens and UnitExists can be secret inside an instance. A secret token
-- still names a unit, so the wheel can open. Comparisons happen only on readable values.
function FW.UnitIsReal(unit)
    if not UnitExists then
        return false
    end
    if IsSecret(unit) then
        return true
    end
    if type(unit) ~= "string" or unit == "" then
        return false
    end
    local ok, value = pcall(UnitExists, unit)
    if not ok then
        return false
    end
    if IsSecret(value) then
        return true
    end
    return not not value
end

function FW.ReadableGUID(unit)
    if not UnitGUID or IsSecret(unit) or type(unit) ~= "string" then
        return nil
    end
    local ok, value = pcall(UnitGUID, unit)
    if not ok or IsSecret(value) or type(value) ~= "string" then
        return nil
    end
    return value
end

function FW.IsStableUnitToken(unit)
    if IsSecret(unit) or type(unit) ~= "string" or unit == "" then
        return false
    end
    if unit == "target" or unit == "focus" or unit == "player" or unit == "pet" then
        return true
    end
    if match(unit, "^party%d+$") or match(unit, "^raid%d+$") or match(unit, "^boss%d+$") or match(unit, "^arena%d+$") then
        return true
    end
    return false
end

function XMB:RefreshFlywheelPortrait(unit)
    local portrait = self.flywheelPortrait
    if not portrait then
        return
    end
    unit = unit or self.markUnit or "target"
    if IsSecret(unit) or type(unit) ~= "string" then
        unit = "target"
    end
    if FW.UnitIsReal(unit) and SetPortraitTexture then
        local ok, shown = pcall(SetPortraitTexture, portrait, unit)
        if IsSecret(shown) then
            shown = true
        end
        if ok and shown ~= false then
            portrait:Show()
            return
        end
    end
    portrait:SetTexture("Interface\\Icons\\INV_Misc_QuestionMark")
    portrait:Show()
end

function XMB:UseMarkUnit(unit)
    local resolved = "target"
    if FW.IsStableUnitToken(unit) and FW.UnitIsReal(unit) then
        resolved = unit
    elseif FW.UnitIsReal("target") then
        resolved = "target"
    end
    self.markUnit = resolved
    if FW.CombatLocked() then
        self.pendingMarkUnit = true
        FW.QueueFlywheelResume()
        return resolved
    end
    self.pendingMarkUnit = nil
    local list = self.flywheelUnitButtons
    if list then
        for i = 1, #list do
            local btn = list[i]
            if btn and btn.SetAttribute then
                btn:SetAttribute("unit", resolved)
            end
        end
    end
    return resolved
end

function FW.ReadableFrame(frame)
    if not frame or IsSecret(frame) then
        return false
    end
    if frame.IsForbidden then
        local ok, forbidden = pcall(frame.IsForbidden, frame)
        if not ok or IsSecret(forbidden) or forbidden then
            return false
        end
    end
    return true
end

function FW.GetMouseFocusFrames()
    if type(GetMouseFoci) == "function" then
        local ok, foci = pcall(GetMouseFoci)
        if ok and not IsSecret(foci) and type(foci) == "table" then
            return foci
        end
    elseif type(GetMouseFocus) == "function" then
        local ok, focus = pcall(GetMouseFocus)
        if ok and FW.ReadableFrame(focus) then
            S.singleFocus[1] = focus
            return S.singleFocus
        end
    end
    return nil
end

function FW.IsOverWheel()
    local foci = FW.GetMouseFocusFrames()
    if not foci then
        return false
    end
    local unitWheel = XMB.unitFlywheel or XMB.flywheel
    local worldWheel = XMB.worldFlywheel
    local pingWheel = XMB.pingFlywheel
    for i = 1, #foci do
        local frame = foci[i]
        local depth = 0
        while FW.ReadableFrame(frame) and depth < 12 do
            depth = depth + 1
            if frame == unitWheel or frame == worldWheel or frame == pingWheel then
                return true
            end
            if not frame.GetParent then
                break
            end
            local ok, parent = pcall(frame.GetParent, frame)
            if not ok then
                break
            end
            frame = parent
        end
    end
    return false
end

function FW.AnyFlywheelShown()
    local unitWheel = XMB.unitFlywheel or XMB.flywheel
    local worldWheel = XMB.worldFlywheel
    local pingWheel = XMB.pingFlywheel
    if unitWheel and unitWheel.IsShown and unitWheel:IsShown() then
        return true
    end
    if worldWheel and worldWheel.IsShown and worldWheel:IsShown() then
        return true
    end
    if pingWheel and pingWheel.IsShown and pingWheel:IsShown() then
        return true
    end
    return false
end

-- Open or close wheels directly from untrusted Lua ONLY outside combat lockdown.
-- Inside combat lockdown, restricted OnDoubleClick / PostClick / Blocker snippets handle it.
function FW.OpenOutOfCombat(kind)
    if FW.CombatLocked() then
        return false
    end
    local wheel = (kind == "world") and XMB.worldFlywheel or XMB.unitFlywheel
    local other = (kind == "world") and XMB.unitFlywheel or XMB.worldFlywheel
    local pingWheel = XMB.pingFlywheel
    local block = XMB.flywheelBlocker
    if not wheel then
        return false
    end
    if other and other:IsShown() then
        other:Hide()
    end
    if pingWheel and pingWheel:IsShown() then
        pingWheel:Hide()
    end
    local x, y = FW.CursorPoint()
    wheel:SetScale(1)
    wheel:SetAlpha(1)
    wheel:ClearAllPoints()
    wheel:SetPoint("CENTER", UIParent, "BOTTOMLEFT", x, y)
    if block then
        block:Show()
    end
    wheel:Show()
    return true
end

function FW.CloseAllOutOfCombat()
    if FW.CombatLocked() then
        return
    end
    if XMB.unitFlywheel and XMB.unitFlywheel:IsShown() then
        XMB.unitFlywheel:Hide()
    end
    if XMB.worldFlywheel and XMB.worldFlywheel:IsShown() then
        XMB.worldFlywheel:Hide()
    end
    if XMB.pingFlywheel and XMB.pingFlywheel:IsShown() then
        XMB.pingFlywheel:Hide()
    end
    if XMB.flywheelBlocker and XMB.flywheelBlocker:IsShown() then
        XMB.flywheelBlocker:Hide()
    end
end

function XMB:OpenPingFlywheel(kind, unit)
    local db = self.db
    if not db or db.flywheelPings == false or not self.pingFlywheel or FW.CombatLocked() then
        return
    end
    if FW.CallTruthy(IsMouselooking) or FW.CallTruthy(SpellIsTargeting) then
        return
    end
    if kind == "unit" and FW.UnitIsReal(unit) then
        if type(TargetUnit) == "function" and unit ~= "target" then
            pcall(TargetUnit, unit)
        end
        self.pingWheelUnit = unit
    else
        self.pingWheelUnit = nil
    end
    if self.unitFlywheel and self.unitFlywheel:IsShown() then
        self.unitFlywheel:Hide()
    end
    if self.worldFlywheel and self.worldFlywheel:IsShown() then
        self.worldFlywheel:Hide()
    end
    local wheel = self.pingFlywheel
    local block = self.flywheelBlocker
    local x, y = FW.CursorPoint()
    wheel:SetScale(1)
    wheel:SetAlpha(1)
    wheel:ClearAllPoints()
    wheel:SetPoint("CENTER", UIParent, "BOTTOMLEFT", x, y)
    if block then
        block:Show()
    end
    wheel:Show()
    self.flywheelOpenedAt = FW.Clock()
    if self.flywheelEsc and not FW.CombatLocked() then
        self.flywheelEsc:Show()
    end
end

function XMB:CloseFlywheel()
    if FW.CombatLocked() then
        return
    end
    FW.CloseAllOutOfCombat()
    if self.flywheelEsc and self.flywheelEsc.IsShown and self.flywheelEsc:IsShown() then
        self.flywheelEsc:Hide()
    end
end

function XMB:ForceCloseFlywheel()
    S.hasPendingClick = false
    S.lastClick.kind = nil
    S.pingClick.kind = nil
    S.pingClick.time = 0
    S.targetFrameClickAt = 0
    S.targetFramePulseAt = 0
    S.targetFrameLeftWasDown = false
    if FW.CombatLocked() then
        return
    end
    if self.flywheelEsc and self.flywheelEsc.IsShown and self.flywheelEsc:IsShown() then
        self.flywheelEsc:Hide()
    end
    FW.CloseAllOutOfCombat()
end

function FW.ShowRings(kind)
    -- Separate secure wheels are shown/hidden as whole frames; spokes stay pre-laid-out.
end

function XMB:OpenFlywheel(kind, unit)
    local db = self.db
    if not db or not self.flywheelHeader or FW.CombatLocked() then
        return
    end
    if kind == "world" then
        if not db.flywheelWorld then
            return
        end
    else
        kind = "unit"
        if not db.flywheelUnits then
            return
        end
        if unit and FW.UnitIsReal(unit) then
            self.markUnit = unit
        elseif FW.UnitIsReal("target") then
            self.markUnit = "target"
        end
        self:RefreshFlywheelPortrait(self.markUnit or "target")
    end
    if FW.OpenOutOfCombat(kind) then
        self.flywheelOpenedAt = FW.Clock()
        if self.flywheelEsc then
            self.flywheelEsc:Show()
        end
    end
end

function FW.RawEqual(a, b)
    return a == b
end

function FW.SafeSame(a, b)
    if IsSecret(a) or IsSecret(b) or a == nil or b == nil then
        return false
    end
    local ok, same = pcall(FW.RawEqual, a, b)
    if not ok or IsSecret(same) then
        return false
    end
    return same
end

function FW.MovedTooFar(x1, y1, x2, y2, limit)
    if not IsFiniteNumber(x1) or not IsFiniteNumber(y1) or not IsFiniteNumber(x2) or not IsFiniteNumber(y2) then
        return false
    end
    limit = limit or C.MOVE_LIMIT
    local dx = x1 - x2
    local dy = y1 - y2
    return (dx * dx + dy * dy) > (limit * limit)
end

function FW.HasUnit(value)
    if IsSecret(value) then
        return true
    end
    return type(value) == "string" and value ~= ""
end

function FW.ReadFrameUnitFields(frame)
    return frame.unit or frame.namePlateUnitToken or frame.displayedUnit
end

function FW.ReadUnitFrame(plate)
    return plate.UnitFrame
end

function FW.UnitFromFrame(frame)
    if not FW.ReadableFrame(frame) then
        return nil
    end
    local mapped = S.plateUnits[frame]
    if FW.HasUnit(mapped) then
        return mapped
    end
    local okU, unitField = pcall(FW.ReadFrameUnitFields, frame)
    if okU and FW.HasUnit(unitField) then
        return unitField
    end
    if not frame.GetAttribute then
        return nil
    end
    local okA, attr = pcall(frame.GetAttribute, frame, "unit")
    if okA and FW.HasUnit(attr) then
        return attr
    end
    return nil
end

function FW.CheckCursorOverFrame(frame, cx, cy, padX, padAbove, padBelow)
    if not frame:IsVisible() then
        return false
    end
    local left, bottom = frame:GetLeft(), frame:GetBottom()
    local width, height = frame:GetWidth(), frame:GetHeight()
    local scale = frame:GetEffectiveScale() or 1
    if not IsFiniteNumber(left) or not IsFiniteNumber(bottom)
        or not IsFiniteNumber(width) or not IsFiniteNumber(height)
        or not IsFiniteNumber(scale) or scale <= 0 then
        return false
    end
    local l = (left - padX) * scale
    local r = (left + width + padX) * scale
    local b = (bottom - padBelow) * scale
    local t = (bottom + height + padAbove) * scale
    return cx >= l and cx <= r and cy >= b and cy <= t
end

function FW.CursorOverFrame(frame, cx, cy, padX, padAbove, padBelow)
    if not FW.ReadableFrame(frame) or not frame.GetLeft or not frame.IsVisible then
        return false
    end
    local ok, inside = pcall(FW.CheckCursorOverFrame, frame, cx, cy, padX, padAbove, padBelow)
    return ok and not IsSecret(inside) and inside or false
end

function FW.PlateUnit(plate)
    if not FW.ReadableFrame(plate) then
        return nil
    end
    local unit = S.plateUnits[plate]
    if FW.UnitIsReal(unit) then
        return unit
    end
    local okP, token = pcall(FW.ReadFrameUnitFields, plate)
    if okP and FW.UnitIsReal(token) then
        return token
    end
    local okUF, uf = pcall(FW.ReadUnitFrame, plate)
    if okUF and FW.ReadableFrame(uf) then
        unit = S.plateUnits[uf]
        if FW.UnitIsReal(unit) then
            return unit
        end
        local okUFT, ufToken = pcall(FW.ReadFrameUnitFields, uf)
        if okUFT and FW.UnitIsReal(ufToken) then
            return ufToken
        end
    end
    if not C_NamePlate or not C_NamePlate.GetNamePlateForUnit then
        return nil
    end
    for n = 1, 40 do
        local candidate = S.nameplateTokens[n]
        if FW.UnitIsReal(candidate) then
            local ok, got = pcall(C_NamePlate.GetNamePlateForUnit, candidate)
            if ok and FW.ReadableFrame(got) and got == plate then
                S.plateUnits[plate] = candidate
                return candidate
            end
        end
    end
    return nil
end

function FW.UnitUnderCursor()
    if FW.UnitIsReal("mouseover") then
        return "mouseover"
    end
    local foci = FW.GetMouseFocusFrames()
    if foci then
        for i = 1, #foci do
            local frame = foci[i]
            local guard = 0
            while FW.ReadableFrame(frame) and guard < 12 do
                guard = guard + 1
                local unit = FW.UnitFromFrame(frame)
                if FW.UnitIsReal(unit) then
                    return unit
                end
                if not frame.GetParent then
                    break
                end
                local ok, parent = pcall(frame.GetParent, frame)
                if not ok then
                    break
                end
                frame = parent
            end
        end
    end
    if not C_NamePlate or not C_NamePlate.GetNamePlates then
        return nil
    end
    local ok, plates = pcall(C_NamePlate.GetNamePlates)
    if not ok or IsSecret(plates) or type(plates) ~= "table" then
        return nil
    end
    local cx, cy = FW.CursorRaw()
    for i = 1, #plates do
        local plate = plates[i]
        if FW.ReadableFrame(plate) then
            local okUF, visual = pcall(FW.ReadUnitFrame, plate)
            visual = (okUF and FW.ReadableFrame(visual)) and visual or plate
            if FW.CursorOverFrame(visual, cx, cy, 8, 6, 6) or (visual ~= plate and FW.CursorOverFrame(plate, cx, cy, 8, 6, 6)) then
                local unit = FW.PlateUnit(plate)
                if FW.UnitIsReal(unit) then
                    return unit
                end
            end
        end
    end
    return nil
end

function FW.FlushFlywheelClick()
    if not S.hasPendingClick then
        return
    end
    S.hasPendingClick = false
    if not XMB.db then
        return
    end
    if FW.IsOverWheel() then
        return
    end
    local db = XMB.db
    local kind, unit = S.pendingClick.kind, S.pendingClick.unit
    local clickTime = S.pendingClick.time
    local clickX, clickY = S.pendingClick.x, S.pendingClick.y

    if kind ~= "unit" or not FW.UnitIsReal(unit) then
        local ok, hovered = pcall(FW.UnitUnderCursor)
        if ok and FW.UnitIsReal(hovered) then
            kind = "unit"
            unit = hovered
        end
    end

    if FW.AnyFlywheelShown() then
        if (clickTime - (XMB.flywheelOpenedAt or 0)) > 0.05 then
            XMB:CloseFlywheel()
        end
    end

    if kind == "unit" then
        if not db.flywheelUnits or not FW.UnitIsReal(unit) then
            return
        end
    elseif kind == "world" then
        if not db.flywheelWorld then
            return
        end
    else
        return
    end

    -- Every mode (including Shift/Alt/Ctrl) requires a double left-click within DOUBLE_WINDOW.
    -- A single modified click must never open the wheel (preserves loot/stack-split/chat-link).
    local guid = kind == "unit" and FW.ReadableGUID(unit) or nil
    local previousKind = S.lastClick.kind
    local previousUnit = S.lastClick.unit
    local previousGuid = S.lastClick.guid
    local prevX, prevY = S.lastClick.x, S.lastClick.y
    local dt = clickTime - S.lastClick.time
    local close = previousKind
        and dt <= C.DOUBLE_WINDOW
        and dt > C.SAME_CLICK
        and not FW.MovedTooFar(clickX, clickY, prevX, prevY)

    S.lastClick.time = clickTime
    S.lastClick.kind = kind
    S.lastClick.guid = guid
    S.lastClick.unit = unit
    S.lastClick.x = clickX
    S.lastClick.y = clickY

    if not close then
        return
    end
    if kind == "world" and previousKind == "world" then
        S.lastClick.kind = nil
        XMB:OpenFlywheel("world")
        return
    end
    -- If click 1 was on a 3D unit and click 2 at the same spot (<24px) briefly missed mouseover,
    -- allow opening the unit wheel on the newly selected target.
    if previousKind == "unit" and kind == "world" then
        if db.flywheelUnits and not FW.MovedTooFar(clickX, clickY, prevX, prevY, 24) and FW.UnitIsReal("target") then
            S.lastClick.kind = nil
            XMB:OpenFlywheel("unit", "target")
        end
        return
    end
    if kind ~= "unit" or previousKind ~= "unit" then
        return
    end
    local markUnit = unit or previousUnit
    if not FW.UnitIsReal(markUnit) then
        return
    end
    if guid and previousGuid and not FW.SafeSame(guid, previousGuid) then
        return
    end
    S.lastClick.kind = nil
    XMB:OpenFlywheel("unit", markUnit)
end

function FW.SafeFlushFlywheelClick()
    pcall(FW.FlushFlywheelClick)
end

function FW.KeyIsDown(fn)
    if type(fn) ~= "function" then
        return false
    end
    local ok, down = pcall(fn)
    if not ok or IsSecret(down) then
        return false
    end
    return down and true or false
end

-- Normalize legacy single-click modifier values to the double-click equivalents.
function FW.NormalizedFlywheelModifier(db)
    local mode = db and db.flywheelModifier or "NONE"
    if mode == "SHIFT" then
        return "SHIFT_DOUBLE"
    end
    if mode == "ALT" then
        return "ALT_DOUBLE"
    end
    if mode == "CTRL" then
        return "CTRL_DOUBLE"
    end
    if mode == "SHIFT_DOUBLE" or mode == "ALT_DOUBLE" or mode == "CTRL_DOUBLE" or mode == "NONE" then
        return mode
    end
    return "NONE"
end

function FW.NormalizedPingWheelModifier(db)
    local mode = db and db.pingWheelModifier or "SHIFT_DOUBLE"
    if mode == "SHIFT" then
        return "SHIFT_DOUBLE"
    end
    if mode == "ALT" then
        return "ALT_DOUBLE"
    end
    if mode == "CTRL" then
        return "CTRL_DOUBLE"
    end
    if mode == "SHIFT_DOUBLE" or mode == "ALT_DOUBLE" or mode == "CTRL_DOUBLE" then
        return mode
    end
    return "SHIFT_DOUBLE"
end

-- Mark wheels: every mode opens on double left-click. Modifier modes need that key on both clicks.
function FW.FlywheelModifierMatches(db)
    local mode = FW.NormalizedFlywheelModifier(db)
    local shift = FW.KeyIsDown(IsShiftKeyDown)
    local alt = FW.KeyIsDown(IsAltKeyDown)
    local ctrl = FW.KeyIsDown(IsControlKeyDown)
    if mode == "SHIFT_DOUBLE" then
        return shift and not alt and not ctrl
    end
    if mode == "ALT_DOUBLE" then
        return alt and not shift and not ctrl
    end
    if mode == "CTRL_DOUBLE" then
        return ctrl and not shift and not alt
    end
    return not shift and not alt and not ctrl
end

-- Ping wheel: double left-click with exactly one configured modifier held on both clicks.
function FW.PingWheelModifierMatches(db)
    local mode = FW.NormalizedPingWheelModifier(db)
    local shift = FW.KeyIsDown(IsShiftKeyDown)
    local alt = FW.KeyIsDown(IsAltKeyDown)
    local ctrl = FW.KeyIsDown(IsControlKeyDown)
    if mode == "SHIFT_DOUBLE" then
        return shift and not alt and not ctrl
    end
    if mode == "ALT_DOUBLE" then
        return alt and not shift and not ctrl
    end
    if mode == "CTRL_DOUBLE" then
        return ctrl and not shift and not alt
    end
    return false
end

function XMB:NotePingWheelClick(kind, unit)
    local db = self.db
    if not db or db.flywheelPings == false or FW.CombatLocked() then
        return false
    end
    if not FW.PingWheelModifierMatches(db) then
        return false
    end
    if FW.CallTruthy(IsMouselooking) or FW.CallTruthy(SpellIsTargeting) then
        return false
    end
    if FW.IsOverWheel() then
        return false
    end
    if kind == "unit" and not FW.UnitIsReal(unit) then
        kind = "world"
        unit = nil
    end
    local now = FW.Clock()
    local x, y = FW.CursorRaw()
    local dt = now - (S.pingClick.time or 0)
    if dt < C.SAME_CLICK and S.pingClick.kind == kind then
        if kind == "unit" and FW.UnitIsReal(unit) then
            S.pingClick.unit = unit
            S.pingClick.guid = FW.ReadableGUID(unit)
        end
        return true
    end
    local guid = (kind == "unit" and FW.ReadableGUID(unit)) or nil
    local prevKind = S.pingClick.kind
    local prevUnit = S.pingClick.unit
    local prevGuid = S.pingClick.guid
    local prevX, prevY = S.pingClick.x, S.pingClick.y
    local close = prevKind
        and dt <= C.DOUBLE_WINDOW
        and dt > C.SAME_CLICK
        and not FW.MovedTooFar(x, y, prevX, prevY)

    S.pingClick.time = now
    S.pingClick.kind = kind
    S.pingClick.unit = unit
    S.pingClick.guid = guid
    S.pingClick.x = x
    S.pingClick.y = y
    -- Do not count this click toward the mark-wheel double-click window.
    S.lastClick.kind = nil
    S.hasPendingClick = false

    if not close then
        return true
    end
    S.pingClick.kind = nil
    S.pingClick.time = 0
    if prevKind == "unit" and kind == "world" then
        if not FW.MovedTooFar(x, y, prevX, prevY, 24) and FW.UnitIsReal("target") then
            self:OpenPingFlywheel("unit", "target")
        else
            self:OpenPingFlywheel("world")
        end
    elseif kind == "unit" and prevKind == "unit" then
        if guid and prevGuid and not FW.SafeSame(guid, prevGuid) then
            return true
        end
        self:OpenPingFlywheel("unit", unit or prevUnit)
    else
        self:OpenPingFlywheel("world")
    end
    return true
end

function XMB:NoteFlywheelClick(kind, unit)
    if S.inFlywheelNote then
        return
    end
    local db = self.db
    if not db then
        return
    end
    -- Ping wheel wins on its double-click modifier so it stays separate from mark double-clicks.
    if self:NotePingWheelClick(kind, unit) then
        return
    end
    if not db.flywheelUnits and not db.flywheelWorld then
        return
    end
    if not FW.FlywheelModifierMatches(db) then
        return
    end
    if FW.CallTruthy(IsMouselooking) or FW.CallTruthy(SpellIsTargeting) then
        return
    end
    if FW.IsOverWheel() then
        return
    end
    if kind == "unit" and not FW.UnitIsReal(unit) then
        kind = "world"
        unit = nil
    end
    local now = FW.Clock()
    local x, y = FW.CursorRaw()
    if S.hasPendingClick and (now - S.pendingClick.time) < C.SAME_CLICK then
        if kind == "unit" and FW.UnitIsReal(unit) then
            S.pendingClick.kind = "unit"
            S.pendingClick.unit = unit
        end
        return
    end
    S.inFlywheelNote = true
    S.pendingClick.kind = kind
    S.pendingClick.unit = unit
    S.pendingClick.time = now
    S.pendingClick.x = x
    S.pendingClick.y = y
    S.hasPendingClick = true
    if C_Timer and C_Timer.After and type(FW.SafeFlushFlywheelClick) == "function" then
        C_Timer.After(0, FW.SafeFlushFlywheelClick)
    elseif type(FW.SafeFlushFlywheelClick) == "function" then
        FW.SafeFlushFlywheelClick()
    end
    S.inFlywheelNote = false
end

function FW.CanOpenTargetFrameWheel(unit)
    local db = XMB.db
    if not db or not db.flywheelUnits then
        return false
    end
    if not FW.FlywheelModifierMatches(db) then
        return false
    end
    if FW.CallTruthy(IsMouselooking) or FW.CallTruthy(SpellIsTargeting) then
        return false
    end
    unit = unit or "target"
    if not FW.UnitIsReal(unit) then
        return false
    end
    return true
end

function FW.OpenTargetFrameWheel(unit)
    unit = unit or "target"
    if not FW.CanOpenTargetFrameWheel(unit) then
        return
    end
    local now = FW.Clock()
    if (now - S.targetFrameOpenAt) < 0.2 then
        return
    end
    S.targetFrameOpenAt = now
    S.targetFrameClickAt = 0
    S.targetFrameClickUnit = nil
    S.targetFramePulseAt = 0
    -- OpenFlywheel centers on GetCursorPosition() / UIParent scale and clamps to screen.
    XMB:OpenFlywheel("unit", unit)
end

local function CheckStaticFrameHit(rootFrame, container, portrait)
    if not FW.ReadableFrame(rootFrame) then
        return false
    end
    if rootFrame.IsShown then
        local okShown, shown = pcall(rootFrame.IsShown, rootFrame)
        if not okShown or IsSecret(shown) or not shown then
            return false
        end
    end
    if rootFrame.IsMouseOver then
        local ok, over = pcall(rootFrame.IsMouseOver, rootFrame)
        if ok and not IsSecret(over) and over == true then
            return true
        end
    end
    if FW.ReadableFrame(container) and container.IsMouseOver then
        local ok, over = pcall(container.IsMouseOver, container)
        if ok and not IsSecret(over) and over == true then
            return true
        end
    end
    local foci = FW.GetMouseFocusFrames()
    if not foci then
        return false
    end
    for i = 1, #foci do
        local frame = foci[i]
        local depth = 0
        while FW.ReadableFrame(frame) and depth < 16 do
            depth = depth + 1
            if frame == rootFrame or (container and frame == container) or (portrait and frame == portrait) then
                return true
            end
            if not frame.GetParent then
                break
            end
            local ok, parent = pcall(frame.GetParent, frame)
            if not ok then
                break
            end
            frame = parent
        end
    end
    return false
end

-- Returns "target" when cursor is over TargetFrame, "player" when over PlayerFrame, or nil.
-- Skips frames already wrapped with restricted OnDoubleClick so GLOBAL_MOUSE_DOWN never double-fires.
function FW.StaticUnitFrameUnderCursor(skipWrapped)
    local tf = _G.TargetFrame
    if tf and (not skipWrapped or not tf.xmbFlywheelWrapped) and CheckStaticFrameHit(tf, tf.TargetFrameContainer, _G.TargetFramePortrait) then
        return "target"
    end
    local pf = _G.PlayerFrame
    if pf and (not skipWrapped or not pf.xmbFlywheelWrapped) and CheckStaticFrameHit(pf, pf.PlayerFrameContainer, _G.PlayerPortrait or _G.PlayerFramePortrait) then
        return "player"
    end
    return nil
end

function FW.IsUnderTargetFrame(frame)
    local tf = _G.TargetFrame
    local pf = _G.PlayerFrame
    if not FW.ReadableFrame(frame) then
        return false
    end
    local depth = 0
    while FW.ReadableFrame(frame) and depth < 16 do
        depth = depth + 1
        if (tf and frame == tf) or (pf and frame == pf) then
            return true
        end
        if not frame.GetParent then
            break
        end
        local ok, parent = pcall(frame.GetParent, frame)
        if not ok then
            break
        end
        frame = parent
    end
    return false
end

-- Rising-edge LeftButton press over TargetFrame or PlayerFrame. Always needs a double left-click
-- within TARGET_DOUBLE_WINDOW (and the configured modifier, if any). A single Shift+click is ignored
-- so Blizzard Shift-click actions stay intact. RightButton is never observed here (UnitPopup safe).
function FW.NoteTargetFrameLeftClick(unit)
    if not unit or not FW.CanOpenTargetFrameWheel(unit) then
        S.targetFrameClickAt = 0
        S.targetFrameClickUnit = nil
        return
    end
    local now = FW.Clock()
    if (now - S.targetFramePulseAt) < C.SAME_CLICK then
        return
    end
    S.targetFramePulseAt = now
    local dt = now - S.targetFrameClickAt
    if S.targetFrameClickAt > 0 and S.targetFrameClickUnit == unit and dt <= C.TARGET_DOUBLE_WINDOW and dt > C.SAME_CLICK then
        FW.OpenTargetFrameWheel(unit)
        return
    end
    S.targetFrameClickAt = now
    S.targetFrameClickUnit = unit
end

function FW.OnTargetFrameLeftEdge()
    if FW.CombatLocked() then
        S.targetFrameClickAt = 0
        S.targetFrameClickUnit = nil
        return
    end
    local unit = FW.StaticUnitFrameUnderCursor(true)
    if unit then
        -- Ping wheel requires a modified double left-click; mark wheel uses its own trigger.
        if XMB.NotePingWheelClick and XMB:NotePingWheelClick("unit", unit) then
            S.targetFrameClickAt = 0
            S.targetFrameClickUnit = nil
            return
        end
        FW.NoteTargetFrameLeftClick(unit)
    else
        S.targetFrameClickAt = 0
        S.targetFrameClickUnit = nil
    end
end

function FW.OnTargetFrameMonitorUpdate(_, elapsed)
    if IsSecret(elapsed) or type(elapsed) ~= "number" then
        return
    end
    -- Throttle: sub-frame precision is not needed for rising-edge click detect.
    S.monitorElapsed = (S.monitorElapsed or 0) + elapsed
    if S.monitorElapsed < C.MONITOR_INTERVAL then
        return
    end
    S.monitorElapsed = 0
    local db = XMB.db
    if not db or not db.flywheelUnits then
        S.targetFrameLeftWasDown = false
        return
    end
    local down = false
    if type(IsMouseButtonDown) == "function" then
        local ok, value = pcall(IsMouseButtonDown, "LeftButton")
        down = ok and not IsSecret(value) and value and true or false
    end
    if down and not S.targetFrameLeftWasDown then
        FW.OnTargetFrameLeftEdge()
    end
    S.targetFrameLeftWasDown = down
end

function FW.StopTargetFrameOnUpdate()
    targetFrameMonitor:SetScript("OnUpdate", nil)
    S.targetFrameLeftWasDown = false
    S.monitorElapsed = 0
end

function FW.StartTargetFrameOnUpdateFallback()
    -- Idle: no OnUpdate. Prefer GLOBAL_MOUSE_DOWN; OnUpdate only if that event is missing.
    if targetFrameMonitor:GetScript("OnUpdate") then
        return
    end
    S.monitorElapsed = 0
    targetFrameMonitor:SetScript("OnUpdate", FW.OnTargetFrameMonitorUpdate)
end

function FW.SetTargetFrameGlobalMouse(enabled)
    if enabled then
        if not S.targetFrameGlobalMouse then
            local ok = pcall(watcher.RegisterEvent, watcher, "GLOBAL_MOUSE_DOWN")
            S.targetFrameGlobalMouse = ok and true or false
        end
        if S.targetFrameGlobalMouse then
            FW.StopTargetFrameOnUpdate()
        else
            FW.StartTargetFrameOnUpdateFallback()
        end
    else
        if S.targetFrameGlobalMouse then
            pcall(watcher.UnregisterEvent, watcher, "GLOBAL_MOUSE_DOWN")
            S.targetFrameGlobalMouse = false
        end
        FW.StopTargetFrameOnUpdate()
    end
end

function XMB:UpdateTargetFrameMonitor()
    if FW.CombatLocked() then
        S.targetFramePendingSettings = true
        FW.StopTargetFrameOnUpdate()
        if FW.QueueFlywheelResume then
            FW.QueueFlywheelResume()
        end
        return
    end
    S.targetFramePendingSettings = nil
    local db = self.db
    local want = db and (db.flywheelUnits or db.flywheelPings) and true or false
    FW.SetTargetFrameGlobalMouse(want)
    if not want then
        S.targetFrameClickAt = 0
        S.targetFramePulseAt = 0
    end
end

-- Map nameplate tokens for world-cursor unit detection. Never HookScript plates.
function FW.HookNameplate(unit)
    if unit == nil or IsSecret(unit) or type(unit) ~= "string" then
        return
    end
    local plate
    if C_NamePlate and C_NamePlate.GetNamePlateForUnit then
        local ok, got = pcall(C_NamePlate.GetNamePlateForUnit, unit)
        if ok then
            plate = got
        end
    end
    if not FW.ReadableFrame(plate) then
        return
    end
    S.plateUnits[plate] = unit
    local okUF, uf = pcall(FW.ReadUnitFrame, plate)
    if okUF and FW.ReadableFrame(uf) then
        S.plateUnits[uf] = unit
    end
end

function FW.HookExistingPlates()
    for n = 1, 40 do
        local token = S.nameplateTokens[n]
        if FW.UnitIsReal(token) then
            FW.HookNameplate(token)
        end
    end
end

function FW.HookStaticUnitFrames()
    -- No HookScript on Blizzard unit frames. TargetFrame uses global mouse only.
    XMB:UpdateTargetFrameMonitor()
end

function XMB:CreateFlywheel()
    if self.flywheelHeader then
        return
    end

    local headerTpl = "SecureHandlerBaseTemplate"
    local okHeader, header = pcall(CreateFrame, "Frame", "XiusMB_FlywheelHeader", UIParent, headerTpl)
    if not okHeader or not header then
        header = CreateFrame("Frame", "XiusMB_FlywheelHeader", UIParent, "SecureHandlerStateTemplate")
    end
    header:Hide()
    self.flywheelHeader = header
    ns.UI.flywheelHeader = header

    local function MakeWheel(name)
        local wheel = CreateFrame("Frame", name, UIParent, "SecureHandlerStateTemplate")
        wheel:SetSize(C.WHEEL, C.WHEEL)
        wheel:SetScale(1)
        wheel:SetFrameStrata("FULLSCREEN_DIALOG")
        wheel:SetFrameLevel(80)
        wheel:EnableMouse(true)
        if wheel.SetToplevel then
            wheel:SetToplevel(true)
        end
        if wheel.SetPropagateMouseClicks then
            pcall(wheel.SetPropagateMouseClicks, wheel, false)
        end
        wheel:SetClampedToScreen(true)
        wheel:Hide()
        return wheel
    end

    local unitWheel = MakeWheel("XiusMB_UnitFlywheel")
    local worldWheel = MakeWheel("XiusMB_WorldFlywheel")
    local pingWheel = MakeWheel("XiusMB_PingFlywheel")
    self.unitFlywheel = unitWheel
    self.worldFlywheel = worldWheel
    self.pingFlywheel = pingWheel
    self.flywheel = unitWheel
    ns.UI.flywheel = unitWheel
    ns.UI.unitFlywheel = unitWheel
    ns.UI.worldFlywheel = worldWheel
    ns.UI.pingFlywheel = pingWheel

    local block = CreateFrame("Button", "XiusMB_FlywheelBlocker", UIParent, "SecureHandlerClickTemplate")
    block:SetAllPoints(UIParent)
    block:SetFrameStrata("FULLSCREEN_DIALOG")
    block:SetFrameLevel(40)
    block:RegisterForClicks("LeftButtonDown", "RightButtonDown")
    block:EnableMouse(true)
    FW.SetFrameRef(block, "unitwheel", unitWheel)
    FW.SetFrameRef(block, "worldwheel", worldWheel)
    FW.SetFrameRef(block, "pingwheel", pingWheel)
    FW.SetFrameRef(block, "block", block)
    block:SetAttribute("_onclick", CLOSE_ALL_SNIPPET)
    block:Hide()
    self.flywheelBlocker = block

    FW.SetFrameRef(header, "unitwheel", unitWheel)
    FW.SetFrameRef(header, "worldwheel", worldWheel)
    FW.SetFrameRef(header, "pingwheel", pingWheel)
    FW.SetFrameRef(header, "block", block)
    FW.SetFrameRef(header, "uiparent", UIParent)
    if WorldFrame then
        FW.SetFrameRef(header, "worldframe", WorldFrame)
    end
    header:SetAttribute("enabledUnit", 1)
    header:SetAttribute("enabledWorld", 1)
    header:SetAttribute("enabledPing", 1)
    header:SetAttribute("modifier", FW.NormalizedFlywheelModifier(self.db))
    header:SetAttribute("pingModifier", FW.NormalizedPingWheelModifier(self.db))
    header:SetAttribute("wfClick1", 0)

    local function MakeCloseSurface(wheel)
        local closeSurface = CreateFrame("Button", wheel:GetName() .. "Close", wheel, "SecureHandlerClickTemplate")
        closeSurface:SetAllPoints(wheel)
        closeSurface:SetFrameLevel(wheel:GetFrameLevel() + 1)
        closeSurface:RegisterForClicks("RightButtonUp")
        FW.SetFrameRef(closeSurface, "unitwheel", unitWheel)
        FW.SetFrameRef(closeSurface, "worldwheel", worldWheel)
        FW.SetFrameRef(closeSurface, "pingwheel", pingWheel)
        FW.SetFrameRef(closeSurface, "block", block)
        closeSurface:SetAttribute("_onclick", CLOSE_ALL_SNIPPET)
        return closeSurface
    end
    MakeCloseSurface(unitWheel)
    MakeCloseSurface(worldWheel)
    MakeCloseSurface(pingWheel)

    local escFrame = CreateFrame("Frame", "XiusMB_FlywheelEsc", UIParent)
    escFrame:Hide()
    if type(UISpecialFrames) == "table" then
        local found = false
        for i = 1, #UISpecialFrames do
            if UISpecialFrames[i] == "XiusMB_FlywheelEsc" then
                found = true
                break
            end
        end
        if not found then
            UISpecialFrames[#UISpecialFrames + 1] = "XiusMB_FlywheelEsc"
        end
    end
    escFrame:SetScript("OnHide", function()
        if not FW.CombatLocked() then
            FW.CloseAllOutOfCombat()
        end
    end)
    self.flywheelEsc = escFrame

    local function SpokeEnter(self)
        if self.icon then
            local sz = self.pingIconHoverSize or C.SPOKE_HOVER
            self.icon:SetSize(sz, sz)
            self.icon:SetAlpha(1)
        end
        if self.pingRing and self.pingSpec and self.pingSpec.ring then
            local rc = self.pingSpec.ring
            self.pingRing:SetColorTexture(rc[1], rc[2], rc[3], 1.0)
        end
        FW.ShowTip(self, self.tipTitle, self.tipLine)
    end
    local function SpokeLeave(self)
        if self.icon then
            local sz = self.pingIconBaseSize or C.SPOKE_SIZE
            self.icon:SetSize(sz, sz)
            if self.isPingVisual then
                self.icon:SetAlpha(0.92)
            end
        end
        if self.pingRing and self.pingSpec and self.pingSpec.ring then
            local rc = self.pingSpec.ring
            self.pingRing:SetColorTexture(rc[1], rc[2], rc[3], 0.85)
        end
        FW.HideTip()
    end
    local function CenterEnter(self)
        FW.ShowTip(self, self.tipTitle, self.tipLine)
    end

    local function ArmSpokeClose(btn)
        if not btn.xmbCloseWrapped then
            local ok = FW.WrapScript(btn, "PostClick", header, SPOKE_CLOSE_SNIPPET)
            if ok then
                btn.xmbCloseWrapped = true
            end
        end
    end

    local function AddSpokeIcon(btn, texture, isWorld)
        btn:SetSize(C.SPOKE_SIZE, C.SPOKE_SIZE)
        local icon = btn:CreateTexture(nil, "ARTWORK")
        icon:SetPoint("CENTER")
        icon:SetSize(C.SPOKE_SIZE, C.SPOKE_SIZE)
        icon:SetTexture(texture)
        btn.icon = icon
        if isWorld then
            local flare = btn:CreateTexture(nil, "OVERLAY")
            flare:SetTexture("Interface\\RaidFrame\\Raid-WorldPing")
            flare:SetSize(12, 12)
            flare:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", 0, 0)
        end
        btn:SetScript("OnEnter", SpokeEnter)
        btn:SetScript("OnLeave", SpokeLeave)
    end

    self.flywheelUnitButtons = {}
    self.flywheelWorldButtons = {}

    local function AddMark(parentList, wheel, other, name, kind, marker, texture, title, line)
        local btn = FW.MakeActionButton(wheel, name)
        btn:SetFrameLevel((wheel:GetFrameLevel() or 0) + 20)
        FW.ArmMark(btn, kind, marker)
        ArmSpokeClose(btn)
        btn.tipTitle = title
        btn.tipLine = line
        if marker == 0 then
            local csz = kind == "world" and C.CENTER_WORLD or C.CENTER_UNIT
            btn:SetSize(csz, csz)
            btn:SetPoint("CENTER", wheel, "CENTER", 0, 0)
            btn:SetScript("OnEnter", CenterEnter)
            btn:SetScript("OnLeave", FW.HideTip)
        else
            btn.xmbSpoke = marker
            AddSpokeIcon(btn, texture, kind == "world")
            FW.PaintMark(btn.icon, kind == "world" and WORLD_ICON[marker] or marker)
            FW.PlaceSpoke(wheel, btn, marker, C.RADIUS)
        end
        parentList[#parentList + 1] = btn
        return btn
    end

    local unitCenter = AddMark(
        self.flywheelUnitButtons, unitWheel, worldWheel, "XiusMB_FW_UClear", "unit", 0, nil,
        "Clear target mark", "Click to remove the mark. Right-click to close."
    )
    local portrait = unitCenter:CreateTexture(nil, "ARTWORK")
    portrait:SetPoint("CENTER")
    portrait:SetSize(48, 48)
    if unitCenter.CreateMaskTexture and portrait.AddMaskTexture then
        local okMask, mask = pcall(unitCenter.CreateMaskTexture, unitCenter)
        if okMask and mask and mask.SetTexture then
            mask:SetAllPoints(portrait)
            mask:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
            pcall(portrait.AddMaskTexture, portrait, mask)
        end
    end
    portrait:Hide()
    self.flywheelPortrait = portrait

    for i = 1, 8 do
        AddMark(
            self.flywheelUnitButtons, unitWheel, worldWheel, "XiusMB_FW_U" .. i, "unit", i, MARK_TEXTURES[i],
            MARK_NAMES[i], "Left-click to mark. Right-click to close."
        )
    end

    local worldCenter = AddMark(
        self.flywheelWorldButtons, worldWheel, unitWheel, "XiusMB_FW_WClear", "world", 0, nil,
        "Clear world marks", "Click to clear all ground markers. Right-click to close."
    )
    local worldIcon = worldCenter:CreateTexture(nil, "ARTWORK")
    worldIcon:SetPoint("CENTER")
    worldIcon:SetSize(32, 32)
    worldIcon:SetTexture("Interface\\Buttons\\UI-GroupLoot-Pass-Up")

    for i = 1, 8 do
        AddMark(
            self.flywheelWorldButtons, worldWheel, unitWheel, "XiusMB_FW_W" .. i, "world", i, MARK_TEXTURES[WORLD_ICON[i]],
            WORLD_NAMES[i], "Left-click shows the ground-target reticle; left-click the world to place. Right-click to close."
        )
    end

    -- Ping wheel spokes: left-click place mode, right-click ping current target (same as bar).
    self.flywheelPingButtons = {}
    local core = ns._CF
    local placer = core and core.EnsurePingPlacer and core.EnsurePingPlacer() or nil
    local pingCount = (PING_TYPES and #PING_TYPES) or 0
    for i = 1, pingCount do
        local spec = PING_TYPES[i]
        local btn = FW.MakeActionButton(pingWheel, "XiusMB_FW_P" .. i)
        btn:SetFrameLevel((pingWheel:GetFrameLevel() or 0) + 20)
        btn:SetSize(C.SPOKE_SIZE + 4, C.SPOKE_SIZE + 4)
        if core and core.ApplyPingButtonVisual then
            core.ApplyPingButtonVisual(btn, spec, C.SPOKE_SIZE + 4)
        else
            local label = btn:CreateFontString(nil, "OVERLAY", "GameFontNormal")
            label:SetPoint("CENTER", 1, 0)
            label:SetText(spec.label or "?")
            label:SetTextColor(spec.r or 1, spec.g or 1, spec.b or 1, 1)
            btn.label = label
        end
        btn.tipTitle = spec.name
        btn.tipLine = spec.tip
        btn:SetScript("OnEnter", SpokeEnter)
        btn:SetScript("OnLeave", SpokeLeave)
        local angle = rad(90 - (i - 1) * (360 / pingCount))
        btn:ClearAllPoints()
        btn:SetPoint("CENTER", pingWheel, "CENTER", cos(angle) * C.RADIUS, sin(angle) * C.RADIUS)
        if placer and core and core.ArmPingSelector then
            core.ArmPingSelector(btn, spec, placer, nil)
        end
        ArmSpokeClose(btn)
        self.flywheelPingButtons[#self.flywheelPingButtons + 1] = btn
    end

    local function SetupToggleButton(btnName, snippet, enabled)
        local toggle = CreateFrame("Button", btnName, UIParent, "SecureHandlerClickTemplate")
        toggle:SetSize(1, 1)
        toggle:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 0, 0)
        toggle:SetAlpha(0)
        toggle:EnableMouse(false)
        toggle:RegisterForClicks("AnyDown", "AnyUp")
        toggle:SetAttribute("enabled", enabled and 1 or 0)
        FW.SetFrameRef(toggle, "unitwheel", unitWheel)
        FW.SetFrameRef(toggle, "worldwheel", worldWheel)
        FW.SetFrameRef(toggle, "pingwheel", pingWheel)
        FW.SetFrameRef(toggle, "block", block)
        FW.SetFrameRef(toggle, "uiparent", UIParent)
        if WorldFrame then
            FW.SetFrameRef(toggle, "worldframe", WorldFrame)
        end
        toggle:SetAttribute("_onclick", snippet)
        toggle:Show()
        return toggle
    end

    local db = self.db
    self.flywheelToggle = SetupToggleButton(
        "XiusMB_FlywheelToggle",
        OPEN_UNIT_SNIPPET,
        not db or db.flywheelUnits ~= false
    )
    self.flywheelWorldToggle = SetupToggleButton(
        "XiusMB_FlywheelWorldToggle",
        OPEN_WORLD_SNIPPET,
        not db or db.flywheelWorld ~= false
    )
    self.flywheelPingToggle = SetupToggleButton(
        "XiusMB_FlywheelPingToggle",
        OPEN_PING_SNIPPET,
        not db or db.flywheelPings ~= false
    )

    local function OnWheelShow()
        XMB.flywheelOpenedAt = FW.Clock()
        pcall(watcher.RegisterEvent, watcher, "GLOBAL_MOUSE_UP")
        if not FW.CombatLocked() and escFrame then
            escFrame:Show()
        end
    end
    local function OnWheelHide()
        if not FW.AnyFlywheelShown() then
            pcall(watcher.UnregisterEvent, watcher, "GLOBAL_MOUSE_UP")
            FW.HideTip()
            FW.ResetWheelIcons()
            if escFrame and escFrame:IsShown() then
                escFrame:Hide()
            end
            if not FW.CombatLocked() and block:IsShown() then
                -- Blocker is secure; only hide it out of combat from untrusted code.
                block:Hide()
            end
        end
    end
    unitWheel:SetScript("OnShow", function()
        OnWheelShow()
        XMB:RefreshFlywheelPortrait()
    end)
    unitWheel:SetScript("OnHide", OnWheelHide)
    worldWheel:SetScript("OnShow", OnWheelShow)
    worldWheel:SetScript("OnHide", OnWheelHide)
    pingWheel:SetScript("OnShow", OnWheelShow)
    pingWheel:SetScript("OnHide", OnWheelHide)

    FW.ArmUnitFrameOpeners()
    FW.ArmWorldFrameOpener()
    if self.ArmBarFlywheelOpener then
        self:ArmBarFlywheelOpener()
    end
end

function FW.ArmUnitFrameOpeners()
    if S.unitFrameOpenersArmed then
        return
    end
    if FW.CombatLocked() then
        XMB:DeferCombat("xmb-arm-unit-openers", FW.ArmUnitFrameOpeners)
        return
    end
    local header = XMB.flywheelHeader
    if not header then
        return
    end
    -- OnDoubleClick only: never wrap OnClick/OnMouseUp so TargetFrame UnitPopup stays clean.
    local function WrapFrame(frame)
        if not frame or frame.xmbFlywheelWrapped then
            return
        end
        local ok = FW.WrapScript(frame, "OnDoubleClick", header, UNIT_FRAME_OPEN_SNIPPET)
        if ok then
            frame.xmbFlywheelWrapped = true
        end
    end
    WrapFrame(_G.TargetFrame)
    WrapFrame(_G.PlayerFrame)
    S.unitFrameOpenersArmed = true
end

function XMB:ArmBarFlywheelOpener()
    local host = self.host
    local header = self.flywheelHeader
    if not host or not header or host.xmbBarFlywheelWrapped then
        return
    end
    if FW.CombatLocked() then
        XMB:DeferCombat("xmb-arm-bar-opener", function()
            XMB:ArmBarFlywheelOpener()
        end)
        return
    end
    local ok = FW.WrapScript(host, "OnDoubleClick", header, BAR_WORLD_OPEN_SNIPPET)
    if ok then
        host.xmbBarFlywheelWrapped = true
    end
end

function FW.WorldFrameHasDoubleClick()
    if not WorldFrame or type(WorldFrame.HasScript) ~= "function" then
        return false
    end
    local ok, has = pcall(WorldFrame.HasScript, WorldFrame, "OnDoubleClick")
    return ok and has and true or false
end

function FW.ArmWorldFrameOpener()
    if S.worldFrameOpenerArmed then
        return
    end
    if FW.CombatLocked() then
        XMB:DeferCombat("xmb-arm-world-opener", FW.ArmWorldFrameOpener)
        return
    end
    local header = XMB.flywheelHeader
    if not header or not WorldFrame then
        return
    end
    -- WorldFrame is not a secure Button. Wrap OnDoubleClick only when this client actually has that script.
    -- OnMouseUp / OnMouseDown are rejected by SecureHandlerWrapScript and must never be passed.
    local wrapped = false
    if FW.WorldFrameHasDoubleClick() then
        local ok = FW.WrapScript(WorldFrame, "OnDoubleClick", header, WORLD_FRAME_DOUBLE_SNIPPET)
        wrapped = ok and true or false
    end
    S.worldFrameWrapped = wrapped
    S.worldFrameOpenerArmed = true
end

-- Out of combat only. Two modifier-matching LeftButton releases within 0.35s open the wheel.
-- In combat this returns immediately; the restricted OnDoubleClick wrap, the bar OnDoubleClick wrap,
-- and the XiusMB_FlywheelWorldToggle keybind button open the protected wheel instead.
function FW.NoteWorldShiftDouble()
    if FW.CombatLocked() then
        return
    end
    local db = XMB.db
    if not db then
        S.worldShiftAt = 0
        return
    end
    -- Modified double-click ping wheel (separate from mark double-click).
    if db.flywheelPings ~= false then
        if FW.UnitIsReal("mouseover") then
            if XMB:NotePingWheelClick("unit", "mouseover") then
                S.worldShiftAt = 0
                return
            end
        elseif XMB:NotePingWheelClick("world") then
            S.worldShiftAt = 0
            return
        end
    end
    if not db.flywheelUnits and not db.flywheelWorld then
        S.worldShiftAt = 0
        return
    end
    if not FW.FlywheelModifierMatches(db) then
        S.worldShiftAt = 0
        return
    end
    if FW.CallTruthy(IsMouselooking) or FW.CallTruthy(SpellIsTargeting) or FW.IsOverWheel() then
        return
    end
    local now = FW.Clock()
    local x, y = FW.CursorRaw()
    local dt = now - (S.worldShiftAt or 0)
    local dx = x - (S.worldShiftX or 0)
    local dy = y - (S.worldShiftY or 0)
    local moved = (dx * dx + dy * dy) > (C.MOVE_LIMIT * C.MOVE_LIMIT)
    if (S.worldShiftAt or 0) > 0 and dt <= C.DOUBLE_WINDOW and dt > C.SAME_CLICK and not moved then
        S.worldShiftAt = 0
        if db.flywheelUnits and FW.UnitIsReal("mouseover") then
            XMB:OpenFlywheel("unit", "mouseover")
        elseif db.flywheelWorld then
            XMB:OpenFlywheel("world")
        end
        return
    end
    S.worldShiftAt = now
    S.worldShiftX = x
    S.worldShiftY = y
end

-- Do not hooksecurefunc SecureActionButton_OnClick — that taints the secure
-- click path. In combat SPOKE_CLOSE_SNIPPET hides the wheel on PostClick.
function FW.CloseWheelAfterMark()
    if not FW.CombatLocked() then
        FW.CloseAllOutOfCombat()
    end
end

function FW.BindSpokePostClick(btn)
    if not btn or btn.xmbPostClickBound then
        return
    end
    btn.xmbPostClickBound = true
    btn:HookScript("PostClick", function(self, button, down)
        if down then
            return
        end
        if self.xmbWorldMarker and button == "LeftButton" and XMB.NotifyWorldMarkerRequirement then
            XMB:NotifyWorldMarkerRequirement()
        elseif self.xmbTargetMarker and button == "LeftButton" and XMB.NotifyTargetMarkerRequirement then
            XMB:NotifyTargetMarkerRequirement(XMB.markUnit or "target")
        end
        if not self.xmbWheelMark then
            return
        end
        if self.icon then
            self.icon:SetSize(C.SPOKE_SIZE, C.SPOKE_SIZE)
        end
        if not FW.CombatLocked() then
            if C_Timer and C_Timer.After then
                C_Timer.After(0, FW.CloseWheelAfterMark)
            else
                FW.CloseWheelAfterMark()
            end
        end
    end)
end

XMB.BindSpokePostClick = FW.BindSpokePostClick

function FW.HandleUnitButtonClick(frame)
    -- TargetFrame is owned by the global mouse monitor so UnitPopup stays untainted.
    if FW.IsUnderTargetFrame(frame) then
        return
    end
    local unit = FW.UnitFromFrame(frame)
    if FW.UnitIsReal(unit) then
        XMB:NoteFlywheelClick("unit", unit)
    end
end

function FW.OnUnitButtonClick(self, button)
    if S.inUnitClickHook or button ~= "LeftButton" then
        return
    end
    S.inUnitClickHook = true
    pcall(FW.HandleUnitButtonClick, self)
    S.inUnitClickHook = false
end

-- Guard hooksecurefunc: Forever/Retail may rename or omit these; never pass a nil hook.
-- Do not HookScript TargetFrame — that taints UnitPopup / combat clicks.
-- No TooltipDataProcessor / SetHyperlink paths in this addon.
if type(hooksecurefunc) == "function" and type(FW.OnUnitButtonClick) == "function" then
    if type(SecureUnitButton_OnClick) == "function" then
        pcall(hooksecurefunc, _G, "SecureUnitButton_OnClick", FW.OnUnitButtonClick)
    end
    if type(SecureUnitButtonMixin) == "table" and type(SecureUnitButtonMixin.OnClick) == "function" then
        pcall(hooksecurefunc, SecureUnitButtonMixin, "OnClick", FW.OnUnitButtonClick)
    end
end

-- CompactUnitFrame_SetUnit HookScript path removed: it tainted party/raid clicks.
-- SecureUnitButton_OnClick / SecureUnitButtonMixin hooks above cover unit clicks.

function FW.HandleWorldLeftClick()
    local db = XMB.db
    if db and not db.flywheelUnits and not db.flywheelWorld and db.flywheelPings == false then
        return
    end
    if FW.UnitIsReal("mouseover") then
        XMB:NoteFlywheelClick("unit", "mouseover")
    else
        XMB:NoteFlywheelClick("world")
    end
end

if WorldFrame and WorldFrame.HookScript then
    local function OnWorldClick(_, button)
        if S.inWorldClickHook then
            return
        end
        S.inWorldClickHook = true
        if button == "RightButton" then
            if not FW.CombatLocked() and FW.AnyFlywheelShown() and not FW.IsOverWheel() then
                XMB:CloseFlywheel()
            end
            S.inWorldClickHook = false
            return
        end
        if button == "LeftButton" and not S.worldFrameWrapped and not FW.CombatLocked() then
            pcall(FW.NoteWorldShiftDouble)
        end
        S.inWorldClickHook = false
    end
    local hooked = pcall(WorldFrame.HookScript, WorldFrame, "OnMouseUp", OnWorldClick)
    if not hooked then
        pcall(WorldFrame.HookScript, WorldFrame, "OnMouseDown", OnWorldClick)
    end
end

function FW.CreateFlywheelCall()
    XMB:CreateFlywheel()
end

function XMB:EnsureFlywheel()
    if self.flywheelHeader then
        self.flywheelFailed = nil
        return
    end
    if FW.CombatLocked() then
        self.pendingFlywheel = true
        FW.QueueFlywheelResume()
        return
    end
    self.pendingFlywheel = nil
    self.flywheelFailed = nil
    local created, err = pcall(FW.CreateFlywheelCall)
    if not created or not self.flywheelHeader then
        self.flywheelFailed = true
        self:Print("Could not create the mark wheel. " .. tostring(err or "incomplete wheel"))
    else
        self.flywheelFailed = nil
    end
end

function FW.OnCombatEnter()
    -- Keep open wheels usable in combat. Only clear insecure click bookkeeping.
    S.hasPendingClick = false
    S.lastClick.kind = nil
    S.pingClick.kind = nil
    S.pingClick.time = 0
    S.targetFrameClickAt = 0
    S.targetFramePulseAt = 0
    S.targetFrameLeftWasDown = false
    if XMB.flywheelEsc and XMB.flywheelEsc:IsShown() then
        XMB.flywheelEsc:Hide()
    end
    FW.StopTargetFrameOnUpdate()
    XMB.markUnit = "target"
    FW.QueueFlywheelResume()
end

watcher:RegisterEvent("ADDON_LOADED")
watcher:RegisterEvent("PLAYER_ENTERING_WORLD")
watcher:RegisterEvent("PLAYER_LEAVING_WORLD")
if _G.XiusCore and _G.XiusCore.RegisterCallback then
    _G.XiusCore:RegisterCallback("XIUS_COMBAT_ENTER", FW, FW.OnCombatEnter)
else
    watcher:RegisterEvent("PLAYER_REGEN_DISABLED")
end
watcher:RegisterEvent("PLAYER_TARGET_CHANGED")
pcall(watcher.RegisterEvent, watcher, "NAME_PLATE_UNIT_ADDED")
-- GLOBAL_MOUSE_DOWN is armed by UpdateTargetFrameMonitor when the unit wheel is enabled.
-- Out-of-combat wheel resume uses XMB:DeferCombat (shared regen listener, armed only while queued).

watcher:SetScript("OnEvent", function(_, event, arg1)
    if event == "ADDON_LOADED" then
        if arg1 ~= ADDON then
            return
        end
        watcher:UnregisterEvent("ADDON_LOADED")
        XMB:EnsureFlywheel()
        FW.HookStaticUnitFrames()
        FW.SyncNameplateWatch()
    elseif event == "NAME_PLATE_UNIT_ADDED" then
        FW.HookNameplate(arg1)
    elseif event == "PLAYER_ENTERING_WORLD" then
        FW.HookStaticUnitFrames()
        FW.SyncNameplateWatch()
        if S.nameplateWatchOn then
            FW.HookExistingPlates()
        end
    elseif event == "PLAYER_LEAVING_WORLD" then
        S.hasPendingClick = false
        S.lastClick.kind = nil
        S.pingClick.kind = nil
        S.pingClick.time = 0
        S.targetFrameClickAt = 0
        S.targetFramePulseAt = 0
        FW.SetTargetFrameGlobalMouse(false)
        XMB:CloseFlywheel()
    elseif event == "PLAYER_TARGET_CHANGED" then
        if not FW.UnitIsReal("target") then
            if S.lastClick.kind == "unit" then
                S.lastClick.kind = nil
            end
            S.targetFrameClickAt = 0
            S.targetFramePulseAt = 0
        end
        if XMB.unitFlywheel and XMB.unitFlywheel:IsShown() then
            XMB:RefreshFlywheelPortrait()
        end
    elseif event == "GLOBAL_MOUSE_DOWN" then
        -- LeftButton only. RightButton is ignored so TargetFrame UnitPopup stays native.
        if arg1 ~= "LeftButton" then
            return
        end
        local db = XMB.db
        if not db or (not db.flywheelUnits and db.flywheelPings == false) then
            return
        end
        FW.OnTargetFrameLeftEdge()
    elseif event == "GLOBAL_MOUSE_UP" then
        if FW.CombatLocked() or not FW.AnyFlywheelShown() then
            return
        end
        if arg1 ~= "LeftButton" and arg1 ~= "RightButton" then
            return
        end
        if (FW.Clock() - (XMB.flywheelOpenedAt or 0)) > 0.22 and not FW.IsOverWheel() then
            XMB:CloseFlywheel()
        end
    elseif event == "PLAYER_REGEN_DISABLED" then
        FW.OnCombatEnter()
    end
end)
