--[[
    Xius Marks Bar - Config.lua
    Defaults, saved variables, and slash commands.
    The options window lives in XiusCore.
]]

local addonName, ns = ...
local ADDON, XMB = addonName, ns

local type = type
local pairs = pairs
local tostring = tostring
local tonumber = tonumber
local pcall = pcall
local floor = math.floor
local huge = math.huge
local lower = string.lower
local format = string.format
local match = string.match

-- The TOC lists XiusCore as a hard dependency; every XiusCore call below is optional-guarded,
-- so the bar never disables itself silently.
XMB.ADDON = ADDON
XMB.TITLE = "Xius Marks Bar"
XMB.VERSION = "1.11.1"
XMB.DB_VERSION = 1

-- Lua 5.1 packing tables (shared across files; keep file-scope locals well under 140).
ns.Data = ns.Data or {}
ns.State = ns.State or {}
ns.Fn = ns.Fn or {}
ns.UI = ns.UI or {}

-- Lazy XiusCore SecretValue service. Dormant until first use.
function XMB:SecretSvc()
    local state = ns.State
    if state.secrets == nil and _G.XiusCore and _G.XiusCore.UseService then
        state.secrets = _G.XiusCore:UseService("SecretValue") or false
    end
    if state.secrets then
        return state.secrets
    end
end

---@secret-guard value is-secret
local function IsSecret(value)
    if value == nil then
        return false
    end
    local svc = XMB:SecretSvc()
    if svc then
        return svc:IsSecret(value)
    end
    -- Fallback if an older XiusCore has no SecretValue service yet.
    if type(issecretvalue) == "function" then
        local ok, secret = pcall(issecretvalue, value)
        if not ok or secret == true then
            return true
        end
    end
    if type(issecrettable) == "function" then
        local ok, secret = pcall(issecrettable, value)
        if ok and secret == true then
            return true
        end
    end
    if type(canaccessvalue) == "function" then
        local ok, access = pcall(canaccessvalue, value)
        if not ok or access == false then
            return true
        end
    end
    return false
end

local function IsFiniteNumber(value)
    if IsSecret(value) or type(value) ~= "number" then
        return false
    end
    return value == value and value > -huge and value < huge
end

-- True only while WoW's combat lockdown is explicitly active (the one state in which the
-- client refuses secure attribute/show/move calls). No unit-combat or hidden-value flags.
function XMB:CombatLocked()
    if type(InCombatLockdown) ~= "function" then
        return false
    end
    local ok, locked = pcall(InCombatLockdown)
    if not ok or IsSecret(locked) then
        return true
    end
    return locked == true
end

ns.State.combatQueue = ns.State.combatQueue or { order = {}, fns = {}, seq = 0 }

function XMB:RunCombatQueue()
    local q = ns.State.combatQueue
    if self:CombatLocked() then
        return
    end
    if q.frame then
        q.frame:UnregisterEvent("PLAYER_REGEN_ENABLED")
    end
    local order, fns = q.order, q.fns
    q.order, q.fns = {}, {}
    for i = 1, #order do
        local fn = fns[order[i]]
        if type(fn) == "function" then
            local ok, err = pcall(fn)
            if not ok then
                self:Print("After-combat update failed: " .. tostring(err))
            end
        end
    end
end

local function getCombatGate()
    local cached = ns.State.combatGate
    if cached ~= nil then
        return cached or nil
    end
    local core = _G.XiusCore
    if type(core) == "table" and type(core.UseService) == "function" then
        local ok, svc = pcall(core.UseService, core, "CombatGate")
        if ok and type(svc) == "table" then
            ns.State.combatGate = svc
            return svc
        end
    end
    ns.State.combatGate = false
    return nil
end

-- Runs fn now when out of lockdown; otherwise once on combat leave (keyed, coalesced).
-- Prefers XiusCore CombatGate (single shared regen listener); falls back to a local regen frame.
function XMB:DeferCombat(key, fn)
    if type(fn) ~= "function" then
        return false
    end
    if not self:CombatLocked() then
        local ok, err = pcall(fn)
        if not ok then
            self:Print("Update failed: " .. tostring(err))
        end
        return true
    end
    local q = ns.State.combatQueue
    local cg = getCombatGate()
    if cg and type(cg.Defer) == "function" then
        local k = key
        if k == nil then
            q.seq = q.seq + 1
            k = q.seq
        end
        local ok = pcall(cg.Defer, cg, "XMB_" .. tostring(k), fn)
        if ok then
            return true
        end
    end
    if key == nil then
        q.seq = q.seq + 1
        key = q.seq
    end
    if q.fns[key] == nil then
        q.order[#q.order + 1] = key
    end
    q.fns[key] = fn
    if not q.frame and type(CreateFrame) == "function" then
        q.frame = CreateFrame("Frame")
        q.frame:SetScript("OnEvent", function()
            XMB:RunCombatQueue()
        end)
    end
    if q.frame then
        q.frame:RegisterEvent("PLAYER_REGEN_ENABLED")
    end
    return true
end

XMB.IsSecret = IsSecret
XMB.IsFiniteNumber = IsFiniteNumber

ns.Data.MARK_TEXTURES = ns.Data.MARK_TEXTURES or {}
ns.Data.TARGET_MARK_KEYS = ns.Data.TARGET_MARK_KEYS or {}
ns.Data.WORLD_MARK_KEYS = ns.Data.WORLD_MARK_KEYS or {}
XMB.MARK_TEXTURES = ns.Data.MARK_TEXTURES
XMB.TARGET_MARK_KEYS = ns.Data.TARGET_MARK_KEYS
XMB.WORLD_MARK_KEYS = ns.Data.WORLD_MARK_KEYS
for i = 1, 8 do
    XMB.MARK_TEXTURES[i] = "Interface\\TargetingFrame\\UI-RaidTargetingIcon_" .. i
    XMB.TARGET_MARK_KEYS[i] = "showTargetMark" .. i
    XMB.WORLD_MARK_KEYS[i] = "showWorldMark" .. i
end

ns.Data.MARK_NAMES = {
    "Star",
    "Circle",
    "Diamond",
    "Triangle",
    "Moon",
    "Square",
    "Cross",
    "Skull",
}
XMB.MARK_NAMES = ns.Data.MARK_NAMES

ns.Data.WORLD_ICON = { 6, 4, 3, 7, 1, 2, 5, 8 }
XMB.WORLD_ICON = ns.Data.WORLD_ICON
ns.Data.WORLD_NAMES = {
    "Blue Square",
    "Green Triangle",
    "Purple Diamond",
    "Red Cross",
    "Yellow Star",
    "Orange Circle",
    "Silver Moon",
    "White Skull",
}
XMB.WORLD_NAMES = ns.Data.WORLD_NAMES

-- Shared left-to-right order for target-mark and world-marker bars (Skull â†’ Star).
-- Values are raid-targeting icon indices (UI-RaidTargetingIcon_N). Clear stays last in layout.
ns.Data.MARK_BAR_ORDER = { 8, 7, 6, 5, 4, 3, 2, 1 }
XMB.MARK_BAR_ORDER = ns.Data.MARK_BAR_ORDER

-- Map raid icon index â†’ world marker index (/wm N) from WORLD_ICON so both bars share MARK_BAR_ORDER.
ns.Data.WORLD_MARK_BY_ICON = {}
for wm = 1, 8 do
    local icon = XMB.WORLD_ICON[wm]
    if icon then
        ns.Data.WORLD_MARK_BY_ICON[icon] = wm
    end
end
XMB.WORLD_MARK_BY_ICON = ns.Data.WORLD_MARK_BY_ICON

-- Ping types. Numbers match /ping (1 Attack â€¦ 6 Threat); Quick has no type id.
-- Bar buttons enter click-to-place mode; key bindings fire /ping [@cursor] immediately.
ns.Data.PING_TYPES = {
    {
        key = "showPingAttack",
        name = "Attack",
        label = "A",
        pingId = 1,
        atlas = "Ping_Marker_Icon_Attack",
        fallback = "Interface\\TargetingFrame\\UI-RaidTargetingIcon_8",
        tip = "Left-click, then click the world to place. Right-click pings your current target.",
        r = 0.96,
        g = 0.28,
        b = 0.28,
        ring = { 0.95, 0.22, 0.22 },
    },
    {
        key = "showPingWarning",
        name = "Warning",
        label = "!",
        pingId = 2,
        atlas = "Ping_Marker_Icon_Warning",
        fallback = "Interface\\DialogFrame\\UI-Dialog-Icon-AlertNew",
        tip = "Left-click, then click the world to place. Right-click pings your current target.",
        r = 0.98,
        g = 0.76,
        b = 0.18,
        ring = { 0.98, 0.72, 0.14 },
    },
    {
        key = "showPingOnMyWay",
        name = "On My Way",
        label = ">",
        pingId = 3,
        atlas = "Ping_Marker_Icon_OnMyWay",
        fallback = "Interface\\Minimap\\Minimap-Waypoint-MapPin-Untracked",
        tip = "Left-click, then click the world to place. Right-click pings your current target.",
        r = 0.22,
        g = 0.86,
        b = 0.70,
        ring = { 0.18, 0.84, 0.68 },
    },
    {
        key = "showPingAssist",
        name = "Assist",
        label = "+",
        pingId = 4,
        atlas = "Ping_Marker_Icon_Assist",
        fallback = "Interface\\RaidFrame\\ReadyCheck-Ready",
        tip = "Left-click, then click the world to place. Right-click pings your current target.",
        r = 0.30,
        g = 0.66,
        b = 0.98,
        ring = { 0.26, 0.62, 0.98 },
    },
    {
        key = "showPingLook",
        name = "Look",
        label = "?",
        pingId = 5,
        atlas = "Ping_Marker_Icon_NonThreat",
        fallback = "Interface\\Minimap\\Tracking\\None",
        tip = "Left-click, then click the world to place. Right-click pings your current target.",
        r = 0.90,
        g = 0.92,
        b = 0.96,
        ring = { 0.86, 0.88, 0.94 },
    },
    {
        key = "showPingThreat",
        name = "Threat",
        label = "T",
        pingId = 6,
        atlas = "Ping_Marker_Icon_Threat",
        fallback = "Interface\\TargetingFrame\\UI-RaidTargetingIcon_7",
        tip = "Left-click, then click the world to place. Right-click pings your current target.",
        r = 0.96,
        g = 0.50,
        b = 0.18,
        ring = { 0.96, 0.48, 0.16 },
    },
    {
        key = "showPingQuick",
        name = "Quick Ping",
        label = "Q",
        pingId = nil,
        atlas = "Ping_Marker_Icon_NonThreat",
        fallback = "Interface\\RaidFrame\\Raid-WorldPing",
        tip = "Left-click, then click the world to place. Right-click quick-pings your current target.",
        r = 0.96,
        g = 0.80,
        b = 0.24,
        ring = { 0.95, 0.78, 0.22 },
    },
}
XMB.PING_TYPES = ns.Data.PING_TYPES

local function RaidIconMarkup(index)
    local col = (index - 1) % 4
    local row = floor((index - 1) / 4)
    local x1 = col * 64
    local y1 = row * 64
    return format("|TInterface\\TargetingFrame\\UI-RaidTargetingIcons:14:14:0:0:256:256:%d:%d:%d:%d|t ", x1, x1 + 64, y1, y1 + 64)
end
XMB.RaidIconMarkup = RaidIconMarkup

_G.BINDING_HEADER_XIUSMARKSBAR = "Xius Marks Bar"
_G["BINDING_NAME_CLICK XiusMB_FlywheelToggle:LeftButton"] = "Open target mark wheel"
_G["BINDING_NAME_CLICK XiusMB_FlywheelWorldToggle:LeftButton"] = "Open world marker wheel"
_G["BINDING_NAME_CLICK XiusMB_FlywheelPingToggle:LeftButton"] = "Open ping wheel"
for i = 1, 8 do
    local icon = RaidIconMarkup(i)
    _G["BINDING_NAME_CLICK XiusMB_Key_TM" .. i .. ":LeftButton"] = icon .. "Mark Target: " .. XMB.MARK_NAMES[i]
end
_G["BINDING_NAME_CLICK XiusMB_Key_TClear:LeftButton"] =
    "|TInterface\\Buttons\\UI-GroupLoot-Pass-Up:14:14:0:0|t Clear Target Mark"
for i = 1, 8 do
    local icon = RaidIconMarkup(XMB.WORLD_ICON[i])
    _G["BINDING_NAME_CLICK XiusMB_Key_WM" .. i .. ":LeftButton"] = icon .. "World Marker: " .. XMB.WORLD_NAMES[i]
end
_G["BINDING_NAME_CLICK XiusMB_Key_WClear:LeftButton"] =
    "|TInterface\\Buttons\\UI-GroupLoot-Pass-Up:14:14:0:0|t Clear World Markers"
for i = 1, #XMB.PING_TYPES do
    local ping = XMB.PING_TYPES[i]
    _G["BINDING_NAME_CLICK XiusMB_Key_Ping" .. i .. ":LeftButton"] = "Ping: " .. ping.name
end

XMB.defaults = {
    dbVersion = 1,
    enabled = true,
    isLocked = false,
    showTooltips = true,
    onlyInGroup = false,
    visibility = "always",
    showCountdown = true,
    showPull5 = true,
    showPull10 = true,
    showPull20 = true,
    showReady = true,
    showRole = true,
    enableTargetMarks = true,
    enableWorldMarks = true,
    enablePings = true,
    showPingAttack = true,
    showPingWarning = true,
    showPingOnMyWay = true,
    showPingAssist = true,
    showPingLook = true,
    showPingThreat = true,
    showPingQuick = true,
    showTargetMark1 = true,
    showTargetMark2 = true,
    showTargetMark3 = true,
    showTargetMark4 = true,
    showTargetMark5 = true,
    showTargetMark6 = true,
    showTargetMark7 = true,
    showTargetMark8 = true,
    showTargetClear = true,
    showWorldMark1 = true,
    showWorldMark2 = true,
    showWorldMark3 = true,
    showWorldMark4 = true,
    showWorldMark5 = true,
    showWorldMark6 = true,
    showWorldMark7 = true,
    showWorldMark8 = true,
    showWorldClear = true,
    showTarget = false,
    showWorld = false,
    showPing = false,
    -- Which drawer opens on login: marks (target), world, ping, or none.
    loginBar = "marks",
    flywheelUnits = true,
    flywheelWorld = true,
    flywheelPings = true,
    -- Mark wheels: double left-click (optional Shift/Alt/Ctrl). Ping wheel: modified double left-click.
    flywheelModifier = "NONE",
    pingWheelModifier = "SHIFT_DOUBLE",
    growthDirection = "AUTO",
    scale = 1,
}

local function CopyDefaults(src, dst)
    if type(dst) ~= "table" then
        dst = {}
    end
    for k, v in pairs(src) do
        if type(v) == "table" then
            dst[k] = CopyDefaults(v, dst[k])
        elseif dst[k] == nil or type(dst[k]) ~= type(v) or IsSecret(dst[k]) then
            dst[k] = v
        end
    end
    return dst
end

function XMB:GetDB()
    return self.db
end

-- Xius Core copies this addon into XiusUIDB.marks for profiles, then
-- points the saved-variable name at that table. The saved file loads later
-- and splits them. Join them again so a profile switch changes this bar.
local function AdoptCoreDB()
    local uiDB = _G.XiusUIDB
    if type(uiDB) ~= "table" then
        return
    end
    local profile = uiDB.marks
    if type(profile) ~= "table" then
        profile = {}
        uiDB.marks = profile
    end
    local saved = XiusMarksBarDB
    if type(saved) ~= "table" then
        XiusMarksBarDB = profile
        return
    end
    if saved == profile then
        return
    end
    -- If XiusMarksBarDB loaded empty without a position while XiusUIDB.marks holds one, preserve it.
    local savedHasPos = IsFiniteNumber(saved.headerLeft) or type(saved.pos) == "table"
    local profHasPos = IsFiniteNumber(profile.headerLeft) or type(profile.pos) == "table"
    if not savedHasPos and profHasPos then
        saved.headerLeft = profile.headerLeft
        saved.headerBottom = profile.headerBottom
        saved.headerTop = profile.headerTop
        if type(profile.pos) == "table" then
            saved.pos = {
                point = profile.pos.point,
                relativePoint = profile.pos.relativePoint,
                x = profile.pos.x,
                y = profile.pos.y,
            }
        end
    end
    -- Keep the live bar table unified across XiusUIDB.marks and XiusMarksBarDB.
    XiusUIDB.marks = saved
    XiusMarksBarDB = saved
end

local function SanitizeDB(db, defaults, hadVisibility, wasGrouped, oldCountdown, hadPull5, hadPull10, hadPull20, hadPingMod)
    CopyDefaults(defaults, db)
    if oldCountdown == false then
        if not hadPull5 then
            db.showPull5 = false
        end
        if not hadPull10 then
            db.showPull10 = false
        end
        if not hadPull20 then
            db.showPull20 = false
        end
    end
    if not hadVisibility then
        db.visibility = wasGrouped and "group" or "always"
    elseif db.visibility ~= "group" and db.visibility ~= "leader" then
        db.visibility = "always"
    end
    db.onlyInGroup = db.visibility == "group"
    if db.enabled == nil then
        db.enabled = true
    end
    if db.growthDirection ~= "UP" and db.growthDirection ~= "DOWN" then
        db.growthDirection = "AUTO"
    end
    if db.loginBar ~= "world" and db.loginBar ~= "ping" and db.loginBar ~= "none" then
        db.loginBar = "marks"
    end
    -- Legacy mark-wheel single-click modifiers become double-click equivalents.
    if db.flywheelModifier == "SHIFT" then
        db.flywheelModifier = "SHIFT_DOUBLE"
    elseif db.flywheelModifier == "ALT" then
        db.flywheelModifier = "ALT_DOUBLE"
    elseif db.flywheelModifier == "CTRL" then
        db.flywheelModifier = "CTRL_DOUBLE"
    end
    if db.flywheelModifier ~= "NONE"
        and db.flywheelModifier ~= "SHIFT_DOUBLE"
        and db.flywheelModifier ~= "ALT_DOUBLE"
        and db.flywheelModifier ~= "CTRL_DOUBLE" then
        db.flywheelModifier = "NONE"
    end
    -- Legacy ping-wheel single-click modifiers become double-click equivalents.
    if db.pingWheelModifier == "SHIFT" then
        db.pingWheelModifier = "SHIFT_DOUBLE"
    elseif db.pingWheelModifier == "ALT" then
        db.pingWheelModifier = "ALT_DOUBLE"
    elseif db.pingWheelModifier == "CTRL" then
        db.pingWheelModifier = "CTRL_DOUBLE"
    end
    -- Ping wheel uses modified double left-clicks.
    if db.pingWheelModifier ~= "SHIFT_DOUBLE"
        and db.pingWheelModifier ~= "ALT_DOUBLE"
        and db.pingWheelModifier ~= "CTRL_DOUBLE" then
        db.pingWheelModifier = "SHIFT_DOUBLE"
    end
    -- First-time ping-wheel install: avoid clashing with an existing Shift+Double mark trigger.
    if not hadPingMod and db.flywheelModifier == "SHIFT_DOUBLE" and db.pingWheelModifier == "SHIFT_DOUBLE" then
        db.pingWheelModifier = "ALT_DOUBLE"
    end
    if not IsFiniteNumber(db.scale) then
        db.scale = 1
    elseif db.scale < 0.6 then
        db.scale = 0.6
    elseif db.scale > 1.6 then
        db.scale = 1.6
    end
    if not IsFiniteNumber(db.headerLeft) or not IsFiniteNumber(db.headerBottom) or not IsFiniteNumber(db.headerTop) then
        db.headerLeft = nil
        db.headerBottom = nil
        db.headerTop = nil
    end
    if type(db.pos) == "table" then
        local pt, rpt, px, py = db.pos.point, db.pos.relativePoint, db.pos.x, db.pos.y
        if type(pt) ~= "string" or IsSecret(pt) or not IsFiniteNumber(px) or not IsFiniteNumber(py) then
            db.pos = nil
        elseif type(rpt) ~= "string" or IsSecret(rpt) then
            db.pos.relativePoint = pt
        end
    else
        db.pos = nil
    end
    db.dbVersion = XMB.DB_VERSION
end

function XMB:InitDB()
    AdoptCoreDB()
    local saved = XiusMarksBarDB
    local isTbl = type(saved) == "table"
    local hadPull5 = isTbl and saved.showPull5 ~= nil
    local hadPull10 = isTbl and saved.showPull10 ~= nil
    local hadPull20 = isTbl and saved.showPull20 ~= nil
    local oldCountdown = isTbl and saved.showCountdown
    local hadVisibility = isTbl and type(saved.visibility) == "string"
    local wasGrouped = isTbl and saved.onlyInGroup == true
    local hadPingMod = isTbl and type(saved.pingWheelModifier) == "string"
    if not isTbl then
        saved = {}
        XiusMarksBarDB = saved
        local uiDB = _G.XiusUIDB
        if type(uiDB) == "table" then
            uiDB.marks = saved
        end
    end
    self.db = saved
    SanitizeDB(saved, self.defaults, hadVisibility, wasGrouped, oldCountdown, hadPull5, hadPull10, hadPull20, hadPingMod)
end

-- Ensures XiusCore profile switches keep XMB.db, XiusMarksBarDB, and XiusUIDB.marks unified.
function XMB:SyncProfileDB()
    local uiDB = _G.XiusUIDB
    if type(uiDB) == "table" and type(uiDB.marks) == "table" then
        if self.db ~= uiDB.marks then
            self.db = uiDB.marks
        end
        if XiusMarksBarDB ~= uiDB.marks then
            XiusMarksBarDB = uiDB.marks
        end
    end
    if type(self.db) == "table" then
        local db = self.db
        local hadVisibility = type(db.visibility) == "string"
        local wasGrouped = db.onlyInGroup == true
        local hadPingMod = type(db.pingWheelModifier) == "string"
        SanitizeDB(db, self.defaults, hadVisibility, wasGrouped, nil, true, true, true, hadPingMod)
    end
end

function XMB:NotifySettingsChanged()
    if self.ApplySettings then
        self:ApplySettings()
    end
end

function XMB:Print(msg)
    if DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.AddMessage then
        DEFAULT_CHAT_FRAME:AddMessage("|cffFFD100[Xius Marks Bar]|r " .. tostring(msg))
    end
end

local FLYWHEEL_KEYS = {
    flywheelUnits = true,
    flywheelWorld = true,
    flywheelModifier = true,
    flywheelPings = true,
    pingWheelModifier = true,
}

function XMB:SetDBValue(key, value)
    local db = self.db
    if not db then
        return
    end
    if key == "visibility" then
        if value ~= "group" and value ~= "leader" then
            value = "always"
        end
        db.visibility = value
        db.onlyInGroup = value == "group"
    elseif key == "onlyInGroup" then
        local on = value and true or false
        db.onlyInGroup = on
        db.visibility = on and "group" or "always"
    elseif key == "enabled" then
        db.enabled = value ~= false
    elseif key == "loginBar" then
        if value ~= "world" and value ~= "ping" and value ~= "none" then
            value = "marks"
        end
        db.loginBar = value
        if self.ApplyLoginBar then
            self:ApplyLoginBar()
        end
        self:NotifySettingsChanged()
        return
    else
        db[key] = value
    end
    if FLYWHEEL_KEYS[key] then
        if self.ApplyFlywheelSettings then
            self:ApplyFlywheelSettings()
        end
        return
    end
    self:NotifySettingsChanged()
end

function XMB:SetLocked(locked)
    local isLocked = locked and true or false
    if self.db then
        if self.db.isLocked == isLocked then
            return
        end
        self.db.isLocked = isLocked
    end
    if self.UpdateGrip then
        self:UpdateGrip()
    end
end

function XMB:ResetToDefaults()
    if not self.db then
        self:InitDB()
    end
    local db = self.db
    for k, v in pairs(self.defaults) do
        db[k] = v
    end
    if self.ApplyFlywheelSettings then
        self:ApplyFlywheelSettings()
    end
    if self.ApplyLoginBar then
        self:ApplyLoginBar()
    end
    self:NotifySettingsChanged()
    local Lib = _G.XiusCoreSettingsLib
    if Lib and Lib.RefreshPage then
        Lib:RefreshPage()
    end
end

function XMB:UnlockFrames()
    self:SetLocked(false)
end

function XMB:OpenOptions(subTab)
    local function openNow()
        local Lib = _G.XiusCoreSettingsLib
        if Lib and type(Lib.OpenModule) == "function" then
            Lib:OpenModule("Marks", subTab)
            return
        end
        self:Print("Xius Core is required to open options.")
    end
    if self:CombatLocked() then
        self:Print("Options open after combat.")
        self:DeferCombat("xmb-open-options", openNow)
        return
    end
    openNow()
end

function XMB:HandleSlash(msg)
    if not self.db then
        self:InitDB()
    end
    local cmd, arg = match(msg or "", "^%s*(%S*)%s*(.-)%s*$")
    cmd = lower(cmd or "")
    if cmd == "" or cmd == "config" or cmd == "options" then
        self:OpenOptions()
    elseif cmd == "show" then
        if self.ForceShow then
            self:ForceShow()
        end
    elseif cmd == "reset" or cmd == "center" then
        if self.ResetPosition and self:ResetPosition() and self.ForceShow then
            self:ForceShow()
        end
    elseif cmd == "lock" or cmd == "unlock" then
        self:SetLocked(cmd == "lock")
        self:Print(cmd == "lock" and "Bar locked." or "Bar unlocked.")
    elseif cmd == "collapse" or cmd == "hide" then
        if self.SetRows then
            self:SetRows(false, false, false)
        end
    elseif cmd == "scale" then
        local val = tonumber(arg)
        if val and val > 5 then
            val = val / 100
        end
        if not val or not IsFiniteNumber(val) or val < 0.6 or val > 1.6 then
            self:Print("Usage: /xmarks scale 60-160 (or 0.6-1.6)")
            return
        end
        self:SetDBValue("scale", val)
        self:Print(format("Scale set to %d%%.", floor(val * 100 + 0.5)))
    elseif cmd == "break" then
        local mins = tonumber(arg)
        if self.StartBreak then
            self:StartBreak(mins or 5)
        end
    elseif cmd == "help" then
        self:Print("Commands: /xmarks (options), /xmarks show, /xmarks reset, /xmarks lock, /xmarks unlock, /xmarks scale 60-160, /xmarks break [min], /xmarks collapse")
    else
        self:OpenOptions()
    end
end

do
    local core = _G.XiusCore
    if core and core.RegisterModule then
        core:RegisterModule("Marks", XMB)
    end
end

_G.SLASH_XIUSMARKSBAR1 = "/xmarks"
_G.SLASH_XIUSMARKSBAR2 = "/xmark"
-- Legacy alias stays bound silently so old macros keep working.
_G.SLASH_XIUSMARKSBAR3 = "/xmb"
_G.SlashCmdList.XIUSMARKSBAR = function(msg)
    XMB:HandleSlash(msg)
end
