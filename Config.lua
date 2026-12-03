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

local coreLoaded = (_G.XiusCore and _G.XiusCore.isCore)
    or _G.XiusCoreSettingsLib
if not coreLoaded and type(C_AddOns) == "table" and type(C_AddOns.IsAddOnLoaded) == "function" then
    local ok, loaded = pcall(C_AddOns.IsAddOnLoaded, "XiusCore")
    coreLoaded = ok and loaded
end
if not coreLoaded and type(IsAddOnLoaded) == "function" then
    local ok, loaded = pcall(IsAddOnLoaded, "XiusCore")
    coreLoaded = ok and loaded
end
if not coreLoaded then
    XMB.disabled = true
    return
end

XMB.ADDON = ADDON
XMB.TITLE = "Xius Marks Bar"
XMB.VERSION = "1.4.3"
XMB.DB_VERSION = 1

-- Lua 5.1 packing tables (shared across files; keep file-scope locals well under 140).
ns.Data = ns.Data or {}
ns.State = ns.State or {}
ns.Fn = ns.Fn or {}
ns.UI = ns.UI or {}

-- Lazy XiusCore services (SecretValue / CombatGate). Dormant until first use.
function XMB:SecretSvc()
    local state = ns.State
    if state.secrets == nil and _G.XiusCore and _G.XiusCore.UseService then
        state.secrets = _G.XiusCore:UseService("SecretValue") or false
    end
    if state.secrets then
        return state.secrets
    end
end

function XMB:CombatGate()
    local state = ns.State
    if state.combat == nil and _G.XiusCore and _G.XiusCore.UseService then
        state.combat = _G.XiusCore:UseService("CombatGate") or false
    end
    if state.combat then
        return state.combat
    end
end

local function IsSecret(value)
    local svc = XMB:SecretSvc()
    if svc then
        return svc:IsSecret(value)
    end
    -- Fallback if an older XiusCore has no SecretValue service yet.
    if value == nil then
        return false
    end
    if type(issecretvalue) == "function" then
        local ok, secret = pcall(issecretvalue, value)
        if not ok or secret == true then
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

function XMB:CombatLocked()
    local gate = self:CombatGate()
    if gate and gate.InCombat then
        return gate:InCombat()
    end
    if type(InCombatLockdown) ~= "function" then
        return false
    end
    local ok, locked = pcall(InCombatLockdown)
    if not ok or IsSecret(locked) then
        return true
    end
    return locked == true
end

-- Queue out-of-combat UI work on Core's single PLAYER_REGEN_ENABLED listener.
function XMB:DeferCombat(key, fn)
    if type(fn) ~= "function" then
        return false
    end
    local gate = self:CombatGate()
    if gate and gate.Defer then
        return gate:Defer(key, fn)
    end
    if self:CombatLocked() then
        return false
    end
    pcall(fn)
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

_G.BINDING_HEADER_XIUSMARKSBAR = "Xius Marks Bar"
_G["BINDING_NAME_CLICK XiusMB_FlywheelToggle:LeftButton"] = "Open target mark wheel"
_G["BINDING_NAME_CLICK XiusMB_FlywheelWorldToggle:LeftButton"] = "Open world marker wheel"
for i = 1, 8 do
    local icon = "|T" .. XMB.MARK_TEXTURES[i] .. ":14:14:0:0|t "
    _G["BINDING_NAME_CLICK XiusMB_Key_TM" .. i .. ":LeftButton"] = icon .. "Mark Target: " .. XMB.MARK_NAMES[i]
end
_G["BINDING_NAME_CLICK XiusMB_Key_TClear:LeftButton"] =
    "|TInterface\\Buttons\\UI-GroupLoot-Pass-Up:14:14:0:0|t Clear Target Mark"
for i = 1, 8 do
    local icon = "|T" .. XMB.MARK_TEXTURES[XMB.WORLD_ICON[i]] .. ":14:14:0:0|t "
    _G["BINDING_NAME_CLICK XiusMB_Key_WM" .. i .. ":LeftButton"] = icon .. "World Marker: " .. XMB.WORLD_NAMES[i]
end
_G["BINDING_NAME_CLICK XiusMB_Key_WClear:LeftButton"] =
    "|TInterface\\Buttons\\UI-GroupLoot-Pass-Up:14:14:0:0|t Clear World Markers"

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
    flywheelUnits = true,
    flywheelWorld = true,
    flywheelModifier = "NONE",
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
    if type(XiusUIDB) ~= "table" then
        return
    end
    local profile = XiusUIDB.marks
    if type(profile) ~= "table" then
        profile = {}
        XiusUIDB.marks = profile
    end
    local saved = XiusMarksBarDB
    if type(saved) ~= "table" then
        XiusMarksBarDB = profile
        return
    end
    if saved == profile then
        return
    end
    -- The addon's own file is the bar the player has been using.
    -- Core's copy was taken before that file loaded, so keep the live table.
    XiusUIDB.marks = saved
    XiusMarksBarDB = saved
end

local function SanitizeDB(db, defaults, hadVisibility, wasGrouped, oldCountdown, hadPull5, hadPull10, hadPull20)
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
    if db.flywheelModifier ~= "SHIFT" and db.flywheelModifier ~= "ALT" and db.flywheelModifier ~= "CTRL" then
        db.flywheelModifier = "NONE"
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
    if not isTbl then
        saved = {}
        XiusMarksBarDB = saved
        if type(XiusUIDB) == "table" then
            XiusUIDB.marks = saved
        end
    end
    self.db = saved
    SanitizeDB(saved, self.defaults, hadVisibility, wasGrouped, oldCountdown, hadPull5, hadPull10, hadPull20)
end

-- Ensures XiusCore profile switches keep XMB.db, XiusMarksBarDB, and XiusUIDB.marks unified.
function XMB:SyncProfileDB()
    if type(XiusUIDB) == "table" and type(XiusUIDB.marks) == "table" then
        if self.db ~= XiusUIDB.marks then
            self.db = XiusUIDB.marks
        end
        if XiusMarksBarDB ~= XiusUIDB.marks then
            XiusMarksBarDB = XiusUIDB.marks
        end
    end
    if type(self.db) == "table" then
        local db = self.db
        local hadVisibility = type(db.visibility) == "string"
        local wasGrouped = db.onlyInGroup == true
        SanitizeDB(db, self.defaults, hadVisibility, wasGrouped, nil, true, true, true)
    end
end

function XMB:NotifySettingsChanged()
    if self.ApplySettings then
        self:ApplySettings()
    end
end

function XMB:Print(msg)
    if DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.AddMessage then
        DEFAULT_CHAT_FRAME:AddMessage("|cffe6c866Xius Marks Bar|r: " .. tostring(msg))
    end
end

local FLYWHEEL_KEYS = {
    flywheelUnits = true,
    flywheelWorld = true,
    flywheelModifier = true,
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
    if self:CombatLocked() then
        self:Print("Leave combat to open options.")
        return
    end
    local Lib = _G.XiusCoreSettingsLib
    if Lib and type(Lib.OpenModule) == "function" then
        Lib:OpenModule("Marks", subTab)
        return
    end
    self:Print("Xius Core is required to open options.")
end

function XMB:HandleSlash(msg)
    if not self.db then
        self:InitDB()
    end
    local cmd, arg = match(msg or "", "^%s*(%S*)%s*(.-)%s*$")
    cmd = lower(cmd or "")
    if cmd == "" or cmd == "config" or cmd == "options" then
        self:OpenOptions()
    elseif cmd == "reset" then
        if self.ResetPosition then
            self:ResetPosition()
        end
    elseif cmd == "lock" or cmd == "unlock" then
        self:SetLocked(cmd == "lock")
        self:Print(cmd == "lock" and "Bar locked." or "Bar unlocked.")
    elseif cmd == "collapse" or cmd == "hide" then
        if self.SetRows then
            self:SetRows(false, false)
        end
    elseif cmd == "scale" then
        local val = tonumber(arg)
        if val and val > 5 then
            val = val / 100
        end
        if not val or not IsFiniteNumber(val) or val < 0.6 or val > 1.6 then
            self:Print("Usage: /xmark scale 60-160 (or 0.6-1.6)")
            return
        end
        self:SetDBValue("scale", val)
        self:Print(format("Scale set to %d%%.", floor(val * 100 + 0.5)))
    elseif cmd == "help" then
        self:Print("Commands: /xmark, /xmark reset, /xmark lock, /xmark unlock, /xmark scale 60-160, /xmark collapse")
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

_G.SLASH_XIUSMARKSBAR1 = "/xmark"
-- Legacy alias stays bound silently so old macros keep working.
_G.SLASH_XIUSMARKSBAR2 = "/xmb"
_G.SlashCmdList.XIUSMARKSBAR = function(msg)
    XMB:HandleSlash(msg)
end
