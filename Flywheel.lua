--[[
    Xius Marks Bar - Flywheel.lua
    Double-click a unit for a radial target-mark wheel.
    Double-click the ground for a radial world-marker wheel.
    Key bindings open the same wheels during combat.
    TargetFrame uses global mouse monitoring only — never HookScript on TargetFrame
    (HookScript taints the Forever/Retail UnitPopup right-click menu).
]]

local addonName, ns = ...
local ADDON, XMB = addonName, ns

if XMB.disabled then
    return
end

-- Private flywheel tables keep main-chunk locals well under the Lua 5.1 limit.
local FW = ns._FW or {}
ns._FW = FW
ns.Fn = ns.Fn or {}
ns.State = ns.State or {}
ns.UI = ns.UI or {}
ns.Data = ns.Data or {}
ns.Fn.Flywheel = FW

local C = {
    WHEEL = 168,
    HALF = 84,
    RADIUS = 58,
    DOUBLE_WINDOW = 0.32,
    TARGET_DOUBLE_WINDOW = 0.35,
    SAME_CLICK = 0.08,
    MOVE_LIMIT = 56,
    SPOKE_SIZE = 36,
    SPOKE_HOVER = 44,
    MONITOR_INTERVAL = 0.05,
}
FW.C = C
ns.Data.Flywheel = C

local S = {
    plateUnits = setmetatable({}, { __mode = "k" }),
    nameplateTokens = {},
    targetFrameClickAt = 0,
    targetFramePulseAt = 0,
    targetFrameOpenAt = 0,
    targetFrameLeftWasDown = false,
    targetFrameGlobalMouse = false,
    targetFramePendingSettings = false,
    monitorElapsed = 0,
    hasPendingClick = false,
    lastClick = { time = 0, kind = nil, guid = nil, unit = nil, x = 0, y = 0 },
    pendingClick = { kind = nil, unit = nil, time = 0, x = 0, y = 0 },
    singleFocus = {},
    inUnitClickHook = false,
    inWorldClickHook = false,
    inFlywheelNote = false,
    nameplateWatchOn = nil,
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

local watcher = CreateFrame("Frame")
local targetFrameMonitor = CreateFrame("Frame")
S.watcher = watcher
S.targetFrameMonitor = targetFrameMonitor
ns.UI.flywheelWatcher = watcher
ns.UI.targetFrameMonitor = targetFrameMonitor

function FW.CombatLocked()
    return XMB:CombatLocked()
end

-- Resume wheel create/settings/unit attrs via XiusCore CombatGate after combat.
function FW.QueueFlywheelResume()
    XMB:DeferCombat("xmb-flywheel-resume", function()
        XMB:EnsureFlywheel()
        if XMB.pendingMarkUnit or XMB.markUnit then
            XMB:UseMarkUnit(XMB.markUnit or "target")
        end
        if XMB.pendingFlywheelSettings then
            XMB:ApplyFlywheelSettings()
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

local UNIT_TOGGLE_SNIPPET = [[
if self:GetAttribute("enabled") == 0 then
  return
end
local wheel = self:GetFrameRef("wheel")
local block = self:GetFrameRef("block")
local units = self:GetFrameRef("units")
local worlds = self:GetFrameRef("worlds")
if not wheel or not units or not worlds then
  return
end
if wheel:IsShown() and wheel:GetAttribute("mode") == "unit" then
  wheel:Hide()
  if block then
    block:Hide()
  end
  return
end
if not UnitExists("target") then
  return
end
wheel:SetAttribute("mode", "unit")
worlds:Hide()
units:Show()
for i = 0, 8 do
  local unitBtn = self:GetFrameRef("u" .. i)
  local worldBtn = self:GetFrameRef("w" .. i)
  if unitBtn then
    unitBtn:SetAttribute("unit", "target")
    unitBtn:SetAttribute("unit1", "target")
    unitBtn:SetAttribute("*unit1", "target")
    unitBtn:Show()
  end
  if worldBtn then
    worldBtn:Hide()
  end
end
wheel:ClearAllPoints()
wheel:SetPoint("CENTER", "$cursor", "BOTTOMLEFT", 0, 0)
if block then
  block:Show()
end
wheel:Show()
]]

local WORLD_TOGGLE_SNIPPET = [[
if self:GetAttribute("enabled") == 0 then
  return
end
local wheel = self:GetFrameRef("wheel")
local block = self:GetFrameRef("block")
local units = self:GetFrameRef("units")
local worlds = self:GetFrameRef("worlds")
if not wheel or not units or not worlds then
  return
end
if wheel:IsShown() and wheel:GetAttribute("mode") == "world" then
  wheel:Hide()
  if block then
    block:Hide()
  end
  return
end
wheel:SetAttribute("mode", "world")
units:Hide()
worlds:Show()
for i = 0, 8 do
  local unitBtn = self:GetFrameRef("u" .. i)
  local worldBtn = self:GetFrameRef("w" .. i)
  if unitBtn then
    unitBtn:Hide()
  end
  if worldBtn then
    worldBtn:Show()
  end
end
wheel:ClearAllPoints()
wheel:SetPoint("CENTER", "$cursor", "BOTTOMLEFT", 0, 0)
if block then
  block:Show()
end
wheel:Show()
]]

local COMBAT_SNIPPET = [[
if newstate == "combat" then
  self:Hide()
  local block = self:GetFrameRef("block")
  if block then
    block:Hide()
  end
end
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

function FW.PlaceSpoke(parent, btn, index)
    local angle = rad(90 - (index - 1) * 45)
    btn:SetPoint("CENTER", parent, "CENTER", cos(angle) * C.RADIUS, sin(angle) * C.RADIUS)
end

function FW.ArmMark(btn, kind, marker)
    -- Identical secure click to the marks bar. Nothing wraps this OnClick.
    -- A wrapped click runs tainted on this client, and SetRaidTarget then does nothing.
    btn:RegisterForClicks("AnyUp", "AnyDown")
    btn:SetAttribute("useOnKeyDown", false)
    btn:SetAttribute("checkselfcast", false)
    btn:SetAttribute("checkfocuscast", false)
    if btn.SetMouseClickEnabled then
        btn:SetMouseClickEnabled(true)
    end
    btn:EnableMouse(true)
    local actionType = kind == "world" and "worldmarker" or "raidtarget"
    btn:SetAttribute("type", actionType)
    btn:SetAttribute("type1", actionType)
    btn:SetAttribute("*type1", actionType)
    -- Right click has no mark. It only closes the wheel.
    btn:SetAttribute("type2", "macro")
    btn:SetAttribute("*type2", "macro")
    btn:SetAttribute("macrotext2", "")
    btn:SetAttribute("*macrotext2", "")
    if kind == "unit" then
        btn:SetAttribute("unit", "target")
        btn:SetAttribute("unit1", "target")
        btn:SetAttribute("*unit1", "target")
    end
    local action
    if kind == "world" then
        action = (marker and marker ~= 0) and "toggle" or "clear"
        if marker and marker > 0 then
            btn.xmbWorldMarker = marker
        end
    elseif marker and marker ~= 0 then
        action = "toggle"
    else
        action = "clear"
    end
    if marker and marker ~= 0 then
        btn:SetAttribute("marker", marker)
        btn:SetAttribute("marker1", marker)
        btn:SetAttribute("*marker1", marker)
    elseif kind == "unit" then
        btn:SetAttribute("marker", 0)
        btn:SetAttribute("marker1", 0)
        btn:SetAttribute("*marker1", 0)
    end
    btn:SetAttribute("action", action)
    btn:SetAttribute("action1", action)
    btn:SetAttribute("*action1", action)
    btn.xmbWheelMark = true
    if XMB.BindSpokePostClick then
        XMB.BindSpokePostClick(btn)
    end
end

function FW.MakeActionButton(parent, name)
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
end

function FW.SyncNameplateWatch()
    local db = XMB.db
    local want = db and (db.flywheelUnits or db.flywheelWorld) and true or false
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
    local wheel = self.flywheel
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
    if self.flywheelToggle then
        self.flywheelToggle:SetAttribute("enabled", (db and db.flywheelUnits) and 1 or 0)
    end
    if self.flywheelWorldToggle then
        self.flywheelWorldToggle:SetAttribute("enabled", (db and db.flywheelWorld) and 1 or 0)
    end
    if not wheel or not wheel:IsShown() then
        return
    end
    local mode = wheel:GetAttribute("mode")
    local allowed = true
    if mode == "world" then
        allowed = db and db.flywheelWorld
    else
        allowed = db and db.flywheelUnits
    end
    if not allowed then
        wheel:Hide()
        if self.flywheelBlocker then
            self.flywheelBlocker:Hide()
        end
    end
end

function XMB:FlywheelCombatNotice()
    if self.flywheelCombatTold then
        return
    end
    self.flywheelCombatTold = true
    self:Print("The mark wheel can't open from a click during combat. Use the bar, or bind the wheels under Key Bindings.")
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
    -- mouseover and nameplate tokens disappear once the cursor moves onto an icon.
    -- Stable unit tokens (focus, party1, raid1, etc.) can be marked directly outside combat.
    local resolved = "target"
    if not FW.CombatLocked() and FW.IsStableUnitToken(unit) and FW.UnitIsReal(unit) then
        resolved = unit
    end
    self.markUnit = resolved
    local buttons = self.flywheelUnitButtons
    if not buttons then
        return resolved
    end
    if FW.CombatLocked() then
        self.pendingMarkUnit = true
        FW.QueueFlywheelResume()
        return resolved
    end
    self.pendingMarkUnit = nil
    for i = 1, #buttons do
        local btn = buttons[i]
        if btn:GetAttribute("unit") ~= resolved then
            btn:SetAttribute("unit", resolved)
            btn:SetAttribute("unit1", resolved)
            btn:SetAttribute("*unit1", resolved)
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
    local wheel = XMB.flywheel
    if not wheel or not wheel:IsShown() then
        return false
    end
    local foci = FW.GetMouseFocusFrames()
    if foci then
        for i = 1, #foci do
            local frame = foci[i]
            local depth = 0
            while FW.ReadableFrame(frame) and depth < 12 do
                depth = depth + 1
                if frame == wheel then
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
    end
    return false
end

function XMB:CloseFlywheel()
    if FW.CombatLocked() then
        return
    end
    if self.flywheel and self.flywheel:IsShown() then
        self.flywheel:Hide()
    end
    if self.flywheelBlocker and self.flywheelBlocker:IsShown() then
        self.flywheelBlocker:Hide()
    end
    if self.flywheelEsc and self.flywheelEsc:IsShown() then
        self.flywheelEsc:Hide()
    end
end

-- Hide the wheel when combat starts. Secure state driver also hides it; this clears
-- overlays immediately. Never touches TargetFrame attributes or anchors.
function XMB:ForceCloseFlywheel()
    S.hasPendingClick = false
    S.lastClick.kind = nil
    S.targetFrameClickAt = 0
    S.targetFramePulseAt = 0
    S.targetFrameLeftWasDown = false
    if self.flywheelEsc and self.flywheelEsc.IsShown and self.flywheelEsc:IsShown() then
        self.flywheelEsc:Hide()
    end
    -- Never Hide() secure frames from insecure combat code; state driver owns that.
    if FW.CombatLocked() then
        return
    end
    local wheel = self.flywheel
    if wheel and wheel:IsShown() then
        wheel:Hide()
    end
    local block = self.flywheelBlocker
    if block and block:IsShown() then
        block:Hide()
    end
end

-- Never call EnableMouse(false) on hidden buttons so the secure combat toggle can show them.
function FW.ShowWheelList(list, shown)
    if not list then
        return
    end
    for i = 1, #list do
        local btn = list[i]
        if shown then
            btn:Show()
        else
            btn:Hide()
        end
    end
end

function XMB:OpenFlywheel(kind, unit)
    local db = self.db
    local wheel = self.flywheel
    if not db or not wheel then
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
    end
    if FW.CombatLocked() then
        self:FlywheelCombatNotice()
        return
    end
    if kind == "unit" then
        local resolved = self:UseMarkUnit(unit)
        if not FW.UnitIsReal(resolved) then
            self:Print("Select a unit, then open the mark wheel.")
            return
        end
        self:RefreshFlywheelPortrait(resolved)
    elseif self.flywheelPortrait then
        self.flywheelPortrait:Hide()
    end

    local block = self.flywheelBlocker
    if wheel:IsShown() and wheel:GetAttribute("mode") == kind then
        wheel:Hide()
        if block then
            block:Hide()
        end
        return
    end

    local pointOk, x, y = pcall(FW.CursorPoint)
    if not pointOk or not IsFiniteNumber(x) or not IsFiniteNumber(y) then
        x = (UIParent:GetWidth() or 1024) * 0.5
        y = (UIParent:GetHeight() or 768) * 0.5
    end
    -- Out of combat, show the wheel directly. Key bindings use the secure toggle buttons.
    wheel:SetAttribute("mode", kind)
    wheel:ClearAllPoints()
    wheel:SetPoint("CENTER", UIParent, "BOTTOMLEFT", x, y)

    if kind == "world" then
        FW.ShowWheelList(self.flywheelUnitButtons, false)
        if self.flywheelUnits then
            self.flywheelUnits:Hide()
        end
        if self.flywheelWorlds then
            self.flywheelWorlds:Show()
        end
        FW.ShowWheelList(self.flywheelWorldButtons, true)
    else
        FW.ShowWheelList(self.flywheelWorldButtons, false)
        if self.flywheelWorlds then
            self.flywheelWorlds:Hide()
        end
        if self.flywheelUnits then
            self.flywheelUnits:Show()
        end
        FW.ShowWheelList(self.flywheelUnitButtons, true)
    end
    if block then
        block:Show()
    end
    wheel:Show()
    self.flywheelOpenedAt = FW.Clock()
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
            if ok and not IsSecret(got) and got == plate then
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
    if not XMB.db or FW.CombatLocked() then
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

    if XMB.flywheel and XMB.flywheel:IsShown() then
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

-- NONE is a plain double-click. SHIFT, ALT, and CTRL require that key alone.
function FW.FlywheelModifierMatches(db)
    local mode = db and db.flywheelModifier or "NONE"
    local shift = FW.KeyIsDown(IsShiftKeyDown)
    local alt = FW.KeyIsDown(IsAltKeyDown)
    local ctrl = FW.KeyIsDown(IsControlKeyDown)
    if mode == "SHIFT" then
        return shift and not alt and not ctrl
    end
    if mode == "ALT" then
        return alt and not shift and not ctrl
    end
    if mode == "CTRL" then
        return ctrl and not shift and not alt
    end
    return not shift and not alt and not ctrl
end

function XMB:NoteFlywheelClick(kind, unit)
    if S.inFlywheelNote then
        return
    end
    local db = self.db
    if not db or FW.CombatLocked() then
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

function FW.CanOpenTargetFrameWheel()
    if FW.CombatLocked() then
        return false
    end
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
    -- TargetFrame / portrait double-click always marks the current target.
    if not FW.UnitIsReal("target") then
        return false
    end
    return true
end

function FW.OpenTargetFrameWheel()
    if not FW.CanOpenTargetFrameWheel() then
        return
    end
    local now = FW.Clock()
    if (now - S.targetFrameOpenAt) < 0.2 then
        return
    end
    S.targetFrameOpenAt = now
    S.targetFrameClickAt = 0
    S.targetFramePulseAt = 0
    -- OpenFlywheel centers on GetCursorPosition() / UIParent scale and clamps to screen.
    XMB:OpenFlywheel("unit", "target")
end

-- True when the cursor is over TargetFrame / its container / portrait region.
-- Never reads or writes TargetFrame scripts — only IsMouseOver / GetMouseFoci.
function FW.CursorOverTargetFrame()
    local tf = _G.TargetFrame
    if not FW.ReadableFrame(tf) then
        return false
    end
    if tf.IsShown then
        local okShown, shown = pcall(tf.IsShown, tf)
        if not okShown or IsSecret(shown) or not shown then
            return false
        end
    end
    if tf.IsMouseOver then
        local ok, over = pcall(tf.IsMouseOver, tf)
        if ok and not IsSecret(over) and over == true then
            return true
        end
    end
    local container = tf.TargetFrameContainer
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
            if frame == tf or frame == container or frame == _G.TargetFramePortrait then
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

function FW.IsUnderTargetFrame(frame)
    local tf = _G.TargetFrame
    if not FW.ReadableFrame(tf) or not FW.ReadableFrame(frame) then
        return false
    end
    local depth = 0
    while FW.ReadableFrame(frame) and depth < 16 do
        depth = depth + 1
        if frame == tf then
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

-- Rising-edge LeftButton press over TargetFrame within 0.35s opens the wheel.
-- RightButton is never observed here, so UnitPopup stays untainted.
function FW.NoteTargetFrameLeftClick()
    if FW.CombatLocked() then
        S.targetFrameClickAt = 0
        S.targetFramePulseAt = 0
        return
    end
    if not FW.CanOpenTargetFrameWheel() then
        S.targetFrameClickAt = 0
        return
    end
    if not FW.CursorOverTargetFrame() then
        S.targetFrameClickAt = 0
        return
    end
    local now = FW.Clock()
    if (now - S.targetFramePulseAt) < C.SAME_CLICK then
        return
    end
    S.targetFramePulseAt = now
    local dt = now - S.targetFrameClickAt
    if S.targetFrameClickAt > 0 and dt <= C.TARGET_DOUBLE_WINDOW and dt > C.SAME_CLICK then
        FW.OpenTargetFrameWheel()
        return
    end
    S.targetFrameClickAt = now
end

function FW.OnTargetFrameLeftEdge()
    if FW.CombatLocked() then
        S.targetFrameClickAt = 0
        S.targetFramePulseAt = 0
        return
    end
    if FW.CursorOverTargetFrame() then
        FW.NoteTargetFrameLeftClick()
    else
        S.targetFrameClickAt = 0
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
    if FW.CombatLocked() then
        S.targetFrameLeftWasDown = false
        return
    end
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
    local want = db and db.flywheelUnits and true or false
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
    elseif GetNamePlateForUnit then
        local ok, got = pcall(GetNamePlateForUnit, unit)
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
    if self.flywheel then
        return
    end

    local wheel = CreateFrame("Frame", "XiusMB_Flywheel", UIParent, "SecureHandlerStateTemplate")
    wheel:SetSize(C.WHEEL, C.WHEEL)
    wheel:SetFrameStrata("TOOLTIP")
    wheel:SetFrameLevel(50)
    wheel:EnableMouse(true)
    if wheel.SetToplevel then
        wheel:SetToplevel(true)
    end
    if wheel.SetPropagateMouseClicks then
        pcall(wheel.SetPropagateMouseClicks, wheel, false)
    end
    wheel:SetClampedToScreen(true)
    wheel:Hide()
    self.flywheel = wheel
    ns.UI.flywheel = wheel

    local block = CreateFrame("Button", "XiusMB_FlywheelBlocker", UIParent, "SecureHandlerClickTemplate")
    block:SetAllPoints(UIParent)
    block:SetFrameStrata("FULLSCREEN_DIALOG")
    block:SetFrameLevel(10)
    block:RegisterForClicks("AnyUp")
    block:EnableMouse(true)
    block:SetFrameRef("wheel", wheel)
    block:SetAttribute("_onclick", [[
local wheel = self:GetFrameRef("wheel")
if wheel then
  wheel:Hide()
end
self:Hide()
]])
    block:Hide()
    self.flywheelBlocker = block

    -- Secure right-click surface on the wheel background so right-click closes even during combat.
    local closeSurface = CreateFrame("Button", "XiusMB_FlywheelClose", wheel, "SecureHandlerClickTemplate")
    closeSurface:SetAllPoints(wheel)
    closeSurface:SetFrameLevel(wheel:GetFrameLevel() + 1)
    closeSurface:RegisterForClicks("RightButtonUp")
    closeSurface:SetFrameRef("wheel", wheel)
    closeSurface:SetFrameRef("block", block)
    closeSurface:SetAttribute("_onclick", [[
local wheel = self:GetFrameRef("wheel")
if wheel then
  wheel:Hide()
end
local block = self:GetFrameRef("block")
if block then
  block:Hide()
end
]])

    -- Non-protected helper registered in UISpecialFrames so ESCAPE closes the wheel outside combat
    -- without enabling keyboard capture on the protected wheel (which would block WASD in combat).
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
        if wheel:IsShown() and not FW.CombatLocked() then
            wheel:Hide()
            if block:IsShown() then
                block:Hide()
            end
        end
    end)
    self.flywheelEsc = escFrame

    local units = CreateFrame("Frame", "XiusMB_FlywheelUnits", wheel)
    units:SetAllPoints()
    units:EnableMouse(false)
    units:SetFrameLevel(wheel:GetFrameLevel() + 5)
    units:Hide()
    units:SetScript("OnShow", function()
        XMB:RefreshFlywheelPortrait()
    end)
    self.flywheelUnits = units

    local worlds = CreateFrame("Frame", "XiusMB_FlywheelWorlds", wheel)
    worlds:SetAllPoints()
    worlds:EnableMouse(false)
    worlds:SetFrameLevel(wheel:GetFrameLevel() + 5)
    worlds:Hide()
    self.flywheelWorlds = worlds

    local function SpokeEnter(self)
        if self.icon then
            self.icon:SetSize(C.SPOKE_HOVER, C.SPOKE_HOVER)
        end
        FW.ShowTip(self, self.tipTitle, self.tipLine)
    end

    local function SpokeLeave(self)
        if self.icon then
            self.icon:SetSize(C.SPOKE_SIZE, C.SPOKE_SIZE)
        end
        FW.HideTip()
    end

    local function CenterEnter(self)
        FW.ShowTip(self, self.tipTitle, self.tipLine)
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

    local function AddMark(parentList, parent, name, kind, marker, texture, title, line)
        local btn = FW.MakeActionButton(parent, name)
        btn:SetFrameLevel((parent:GetFrameLevel() or 0) + 20)
        FW.ArmMark(btn, kind, marker)
        btn.tipTitle = title
        btn.tipLine = line
        if marker == 0 then
            btn:SetSize(64, 64)
            btn:SetPoint("CENTER", parent, "CENTER", 0, 0)
            btn:SetScript("OnEnter", CenterEnter)
            btn:SetScript("OnLeave", FW.HideTip)
        else
            AddSpokeIcon(btn, texture, kind == "world")
            FW.PlaceSpoke(parent, btn, marker)
        end
        parentList[#parentList + 1] = btn
        return btn
    end

    local unitCenter = AddMark(
        self.flywheelUnitButtons,
        units,
        "XiusMB_FW_UClear",
        "unit",
        0,
        nil,
        "Clear target mark",
        "Click to remove the mark. Right-click to close."
    )
    local portrait = unitCenter:CreateTexture(nil, "ARTWORK")
    portrait:SetPoint("CENTER")
    portrait:SetSize(60, 60)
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
            self.flywheelUnitButtons,
            units,
            "XiusMB_FW_U" .. i,
            "unit",
            i,
            MARK_TEXTURES[i],
            MARK_NAMES[i],
            "Left-click to mark. Right-click to close."
        )
    end

    local worldCenter = AddMark(
        self.flywheelWorldButtons,
        worlds,
        "XiusMB_FW_WClear",
        "world",
        0,
        nil,
        "Clear world marks",
        "Click to clear all ground markers. Right-click to close."
    )
    local worldIcon = worldCenter:CreateTexture(nil, "ARTWORK")
    worldIcon:SetPoint("CENTER")
    worldIcon:SetSize(32, 32)
    worldIcon:SetTexture("Interface\\Buttons\\UI-GroupLoot-Pass-Up")

    for i = 1, 8 do
        AddMark(
            self.flywheelWorldButtons,
            worlds,
            "XiusMB_FW_W" .. i,
            "world",
            i,
            MARK_TEXTURES[WORLD_ICON[i]],
            WORLD_NAMES[i],
            "Left-click to place or clear ground marker. Right-click to close."
        )
    end

    local function SetupToggleButton(btnName, snippet, enabled)
        local toggle = CreateFrame("Button", btnName, UIParent, "SecureHandlerClickTemplate")
        toggle:SetSize(1, 1)
        toggle:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 0, 0)
        toggle:SetAlpha(0)
        toggle:EnableMouse(false)
        toggle:RegisterForClicks("AnyUp")
        toggle:SetAttribute("enabled", enabled and 1 or 0)
        toggle:SetFrameRef("wheel", wheel)
        toggle:SetFrameRef("block", block)
        toggle:SetFrameRef("units", units)
        toggle:SetFrameRef("worlds", worlds)
        toggle:SetAttribute("_onclick", snippet)
        for i = 1, #self.flywheelUnitButtons do
            toggle:SetFrameRef("u" .. (i - 1), self.flywheelUnitButtons[i])
        end
        for i = 1, #self.flywheelWorldButtons do
            toggle:SetFrameRef("w" .. (i - 1), self.flywheelWorldButtons[i])
        end
        toggle:Show()
        return toggle
    end

    local db = self.db
    self.flywheelToggle = SetupToggleButton(
        "XiusMB_FlywheelToggle",
        UNIT_TOGGLE_SNIPPET,
        not db or db.flywheelUnits ~= false
    )
    self.flywheelWorldToggle = SetupToggleButton(
        "XiusMB_FlywheelWorldToggle",
        WORLD_TOGGLE_SNIPPET,
        not db or db.flywheelWorld ~= false
    )

    wheel:SetFrameRef("block", block)
    wheel:SetAttribute("_onstate-combat", COMBAT_SNIPPET)
    pcall(RegisterStateDriver, wheel, "combat", "[combat] combat; nocombat")

    wheel:SetScript("OnShow", function(self)
        XMB.flywheelOpenedAt = FW.Clock()
        pcall(watcher.RegisterEvent, watcher, "GLOBAL_MOUSE_UP")
        if self:GetAttribute("mode") ~= "world" then
            XMB:RefreshFlywheelPortrait()
        end
        if not FW.CombatLocked() and escFrame then
            escFrame:Show()
        end
    end)

    wheel:SetScript("OnHide", function()
        pcall(watcher.UnregisterEvent, watcher, "GLOBAL_MOUSE_UP")
        FW.HideTip()
        FW.ResetWheelIcons()
        if escFrame and escFrame:IsShown() then
            escFrame:Hide()
        end
        if not FW.CombatLocked() then
            if block:IsShown() then
                block:Hide()
            end
            if XMB.markUnit and XMB.markUnit ~= "target" then
                XMB:UseMarkUnit("target")
            end
        end
    end)
end

-- Do not hooksecurefunc SecureActionButton_OnClick — that taints the secure
-- click path. Close the wheel from an insecure PostClick / deferred timer only.
function FW.CloseWheelAfterMark()
    if FW.CombatLocked() then
        return
    end
    local wheel = XMB.flywheel
    if wheel and wheel:IsShown() then
        wheel:Hide()
    end
    local block = XMB.flywheelBlocker
    if block and block:IsShown() then
        block:Hide()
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
        end
        if not self.xmbWheelMark then
            return
        end
        if self.icon then
            self.icon:SetSize(C.SPOKE_SIZE, C.SPOKE_SIZE)
        end
        if FW.CombatLocked() then
            return
        end
        if C_Timer and C_Timer.After then
            C_Timer.After(0, FW.CloseWheelAfterMark)
        else
            FW.CloseWheelAfterMark()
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
    if S.inUnitClickHook or FW.CombatLocked() or button ~= "LeftButton" then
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
        pcall(hooksecurefunc, "SecureUnitButton_OnClick", FW.OnUnitButtonClick)
    end
    if type(SecureUnitButtonMixin) == "table" and type(SecureUnitButtonMixin.OnClick) == "function" then
        pcall(hooksecurefunc, SecureUnitButtonMixin, "OnClick", FW.OnUnitButtonClick)
    end
end

-- CompactUnitFrame_SetUnit HookScript path removed: it tainted party/raid clicks.
-- SecureUnitButton_OnClick / SecureUnitButtonMixin hooks above cover unit clicks.

function FW.HandleWorldLeftClick()
    local db = XMB.db
    if db and not db.flywheelUnits and not db.flywheelWorld then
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
        if S.inWorldClickHook or FW.CombatLocked() then
            return
        end
        S.inWorldClickHook = true
        if button == "RightButton" then
            if XMB.flywheel and XMB.flywheel:IsShown() and not FW.IsOverWheel() then
                XMB:CloseFlywheel()
            end
            S.inWorldClickHook = false
            return
        end
        if button == "LeftButton" then
            pcall(FW.HandleWorldLeftClick)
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
    if self.flywheel then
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
    if not created or not self.flywheel then
        self.flywheelFailed = true
        self:Print("Could not create the mark wheel. " .. tostring(err or "incomplete wheel"))
    else
        self.flywheelFailed = nil
    end
end

watcher:RegisterEvent("ADDON_LOADED")
watcher:RegisterEvent("PLAYER_ENTERING_WORLD")
watcher:RegisterEvent("PLAYER_LEAVING_WORLD")
watcher:RegisterEvent("PLAYER_REGEN_DISABLED")
watcher:RegisterEvent("PLAYER_TARGET_CHANGED")
pcall(watcher.RegisterEvent, watcher, "NAME_PLATE_UNIT_ADDED")
-- GLOBAL_MOUSE_DOWN is armed by UpdateTargetFrameMonitor when the unit wheel is enabled.
-- Out-of-combat wheel resume uses XiusCore CombatGate (no local PLAYER_REGEN_ENABLED).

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
        if XMB.flywheel and XMB.flywheel:IsShown() and XMB.flywheel:GetAttribute("mode") == "unit" then
            XMB:RefreshFlywheelPortrait()
        end
    elseif event == "GLOBAL_MOUSE_DOWN" then
        -- LeftButton only. RightButton is ignored so TargetFrame UnitPopup stays native.
        if arg1 ~= "LeftButton" or FW.CombatLocked() then
            return
        end
        local db = XMB.db
        if not db or not db.flywheelUnits then
            return
        end
        FW.OnTargetFrameLeftEdge()
    elseif event == "GLOBAL_MOUSE_UP" then
        if not (XMB.flywheel and XMB.flywheel:IsShown()) or FW.CombatLocked() then
            return
        end
        if arg1 ~= "LeftButton" and arg1 ~= "RightButton" then
            return
        end
        if (FW.Clock() - (XMB.flywheelOpenedAt or 0)) > 0.05 and not FW.IsOverWheel() then
            XMB:CloseFlywheel()
        end
    elseif event == "PLAYER_REGEN_DISABLED" then
        -- Secure state driver hides the wheel. Clear insecure state only.
        XMB:ForceCloseFlywheel()
        FW.StopTargetFrameOnUpdate()
        if XMB.markUnit and XMB.markUnit ~= "target" then
            XMB:UseMarkUnit("target")
        end
        FW.QueueFlywheelResume()
    end
end)
