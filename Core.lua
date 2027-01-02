--[[
    Xius Marks Bar - Core.lua
    Compact raid marking bar for modern World of Warcraft and World of Warcraft Forever.
    Flag opens world marks, star opens target marks, ping opens the ping drawer.
    Pull timers, ready check, and role check stay on the bar.
]]

local addonName, ns = ...
local ADDON, XMB = addonName, ns

-- Private core tables keep main-chunk locals well under the Lua 5.1 limit.
local CF = ns._CF or {}
ns._CF = CF
ns.Fn = ns.Fn or {}
ns.State = ns.State or {}
ns.UI = ns.UI or {}
ns.Data = ns.Data or {}
ns.Fn.Core = CF

local C = {
    PAD = 3,
    HEADER_H = 20,
    BTN = 20,
    GAP = 2,
    GROUP_GAP = 5,
    ROW_GAP = 2,
    DRAWER_GAP = 2,
    GRIP_W = 8,
    NUM_W = 20,
    RC_W = 26,
    ROLE_W = 20,
    MARK = 22,
    ICON = 18,
    DEFAULT_X = 0,
    DEFAULT_Y = -180,
    STRATA = "HIGH",
}
C.COLLAPSED_H = C.PAD + C.HEADER_H + C.PAD
C.ROW_W = (9 * C.MARK) + (8 * C.GAP)
CF.C = C
ns.Data.Core = C

local S = {
    layoutQueued = false,
    visibilityQueued = false,
    lastWorldNoticeAt = -10,
    lastTargetNoticeAt = -10,
    markWatchOn = nil,
    inRightClickHook = false,
    fontPath = nil,
    gradientPairs = nil,
    loginSettled = false,
    barClickAt = 0,
    barClickX = 0,
    barClickY = 0,
}
CF.S = S
ns.State.Core = S

local type = type
local pcall = pcall
local tostring = tostring
local floor = math.floor
local abs = math.abs
local format = string.format
local CreateFrame = CreateFrame
local UIParent = UIParent
local GetTime = GetTime
local IsInGroup = IsInGroup
local IsInRaid = IsInRaid
local IsInInstance = IsInInstance
local UnitIsGroupLeader = UnitIsGroupLeader
local UnitIsGroupAssistant = UnitIsGroupAssistant
local UnitExists = UnitExists
local GetRaidTargetIndex = GetRaidTargetIndex
local GetPhysicalScreenSize = GetPhysicalScreenSize
local CreateColor = CreateColor

local PAD, HEADER_H, BTN, GAP = C.PAD, C.HEADER_H, C.BTN, C.GAP
local GROUP_GAP, ROW_GAP, GRIP_W = C.GROUP_GAP, C.ROW_GAP, C.GRIP_W
local NUM_W, RC_W, ROLE_W = C.NUM_W, C.RC_W, C.ROLE_W
local COLLAPSED_H, ROW_W = C.COLLAPSED_H, C.ROW_W

local COLOR = {
    cardBg = { 0.06, 0.06, 0.08, 0.82 },
    cardEdge = { 0.22, 0.19, 0.13, 0.70 },
    rule = { 0.45, 0.36, 0.16, 0.60 },
    btnTop = { 0.075, 0.068, 0.058, 0.95 },
    btnBottom = { 0.025, 0.025, 0.025, 0.95 },
    btnTopHot = { 0.13, 0.11, 0.07, 1 },
    btnBottomHot = { 0.04, 0.035, 0.03, 1 },
    btnTopOn = { 0.26, 0.20, 0.08, 1 },
    btnBottomOn = { 0.09, 0.07, 0.03, 1 },
    btnEdge = { 0.40, 0.32, 0.15, 0.90 },
    btnEdgeHot = { 0.78, 0.62, 0.26, 1 },
    btnEdgeOn = { 1.00, 0.82, 0.24, 1 },
    gold = { 0.92, 0.76, 0.28 },
    text = { 0.86, 0.72, 0.32 },
    good = { 0.45, 0.78, 0.45 },
    role = { 0.50, 0.68, 0.88 },
    grip = { 0.40, 0.32, 0.15, 0.85 },
    gripLocked = { 0.38, 0.24, 0.20, 0.7 },
    iconAlpha = 0.88,
}

local EDGE_SPECS = {
    { "TOPLEFT", "TOPRIGHT", true, 1, -1, -1, -1 },
    { "BOTTOMLEFT", "BOTTOMRIGHT", true, 1, 1, -1, 1 },
    { "TOPLEFT", "BOTTOMLEFT", false, 1, -1, 1, 1 },
    { "TOPRIGHT", "BOTTOMRIGHT", false, -1, -1, -1, 1 },
}

local IsSecret = XMB.IsSecret
local IsFiniteNumber = XMB.IsFiniteNumber
local MARK_TEXTURES = XMB.MARK_TEXTURES
local MARK_NAMES = XMB.MARK_NAMES
local WORLD_ICON = XMB.WORLD_ICON
local WORLD_NAMES = XMB.WORLD_NAMES
local MARK_BAR_ORDER = XMB.MARK_BAR_ORDER
local WORLD_MARK_BY_ICON = XMB.WORLD_MARK_BY_ICON
local TARGET_MARK_KEYS = XMB.TARGET_MARK_KEYS
local WORLD_MARK_KEYS = XMB.WORLD_MARK_KEYS
local PING_TYPES = XMB.PING_TYPES

-- Raid icon index → left-to-right slot on both mark bars (Clear is always after these).
local MARK_BAR_SLOT = {}
if MARK_BAR_ORDER then
    for slot = 1, #MARK_BAR_ORDER do
        MARK_BAR_SLOT[MARK_BAR_ORDER[slot]] = slot
    end
end

local PULL_TIMES = { 5, 10, 20 }
function CF.ReadNumber(value, fallback)
    if IsFiniteNumber(value) then
        return value
    end
    return fallback
end

function CF.Now()
    if type(GetTime) ~= "function" then
        return 0
    end
    local ok, value = pcall(GetTime)
    if ok and IsFiniteNumber(value) then
        return value
    end
    return 0
end

function CF.CombatLocked()
    return XMB:CombatLocked()
end

-- Coalesce secure bar layout/visibility until combat lockdown ends.
function CF.QueueBarRefresh()
    XMB:DeferCombat("xmb-bar-refresh", function()
        if not XMB.host then
            return
        end
        XMB.pendingLayout = nil
        if not XMB.uiReady then
            return
        end
        XMB:ApplyScale()
        XMB:ApplyVisibility()
        XMB:Layout()
    end)
end

function CF.FrameShown(frame)
    if not frame or type(frame.IsShown) ~= "function" then
        return false
    end
    local ok, shown = pcall(frame.IsShown, frame)
    if not ok or IsSecret(shown) then
        return false
    end
    return shown == true
end

local xmbChromeFrames = setmetatable({}, { __mode = "k" })
local xmbThemeBound = false

local function PaintCardChrome(frame)
    if not frame then
        return
    end
    local core = _G.XiusCore
    if frame.SetBackdrop and type(core) == "table" and type(core.ApplyPanelBackdrop) == "function" then
        core:ApplyPanelBackdrop(frame, "hud")
        return
    end
    local ui = core and core.UI
    if frame.SetBackdrop and ui and ui.ApplyHudBackdrop then
        ui.ApplyHudBackdrop(frame, 10, COLOR.cardBg[4])
    elseif frame.SetBackdrop then
        pcall(frame.SetBackdrop, frame, {
            bgFile = "Interface\\Buttons\\WHITE8X8",
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = false,
            edgeSize = 10,
            insets = { left = 3, right = 3, top = 3, bottom = 3 },
        })
        pcall(frame.SetBackdropColor, frame, COLOR.cardBg[1], COLOR.cardBg[2], COLOR.cardBg[3], COLOR.cardBg[4])
        pcall(frame.SetBackdropBorderColor, frame, 0.86, 0.72, 0.34, 0.95)
    elseif not frame.xmbChrome then
        local bg = frame:CreateTexture(nil, "BACKGROUND", nil, -8)
        bg:SetAllPoints()
        bg:SetColorTexture(COLOR.cardBg[1], COLOR.cardBg[2], COLOR.cardBg[3], COLOR.cardBg[4])
        CF.MakeEdges(frame, "BORDER", COLOR.cardEdge[1], COLOR.cardEdge[2], COLOR.cardEdge[3], COLOR.cardEdge[4], false)
    end
end

function CF.ApplyCardChrome(frame)
    if not frame then
        return
    end
    xmbChromeFrames[frame] = true
    PaintCardChrome(frame)
    frame.xmbChrome = true
    if not xmbThemeBound then
        local core = _G.XiusCore
        if type(core) == "table" and type(core.RegisterThemeCallback) == "function" then
            xmbThemeBound = true
            core:RegisterThemeCallback("XiusMarksBar_Chrome", function()
                for f in pairs(xmbChromeFrames) do
                    PaintCardChrome(f)
                end
            end)
        end
    end
end

function CF.SetFont(fs, size)
    if not S.fontPath and GameFontNormal and GameFontNormal.GetFont then
        local ok, face = pcall(GameFontNormal.GetFont, GameFontNormal)
        if ok and type(face) == "string" and face ~= "" then
            S.fontPath = face
        end
    end
    if not S.fontPath then
        S.fontPath = "Fonts\\FRIZQT__.TTF"
    end
    pcall(fs.SetFont, fs, S.fontPath, size, "OUTLINE")
    if fs.SetShadowColor then
        fs:SetShadowColor(0, 0, 0, 1)
    end
    if fs.SetShadowOffset then
        fs:SetShadowOffset(1, -1)
    end
end

function CF.MakeEdges(frame, layer, r, g, b, a, inset)
    local edges = {}
    local useInset = inset == true
    for i = 1, 4 do
        local spec = EDGE_SPECS[i]
        local t = frame:CreateTexture(nil, layer)
        t:SetColorTexture(r, g, b, a)
        if useInset then
            t:SetPoint(spec[1], frame, spec[1], spec[4], spec[5])
            t:SetPoint(spec[2], frame, spec[2], spec[6], spec[7])
        else
            t:SetPoint(spec[1], frame, spec[1], 0, 0)
            t:SetPoint(spec[2], frame, spec[2], 0, 0)
        end
        if spec[3] then
            t:SetHeight(1)
        else
            t:SetWidth(1)
        end
        edges[i] = t
    end
    return edges
end

function CF.PaintEdges(edges, c)
    for i = 1, #edges do
        edges[i]:SetColorTexture(c[1], c[2], c[3], c[4] or 1)
    end
end

function CF.SetVerticalGradient(tex, top, bottom)
    if not tex.SetGradient or not CreateColor then
        tex:SetColorTexture(top[1], top[2], top[3], top[4] or 1)
        return
    end
    if not S.gradientPairs then
        S.gradientPairs = {}
    end
    local pair = S.gradientPairs[top]
    if not pair then
        pair = {
            CreateColor(bottom[1], bottom[2], bottom[3], bottom[4] or 1),
            CreateColor(top[1], top[2], top[3], top[4] or 1),
        }
        S.gradientPairs[top] = pair
    end
    tex:SetGradient("VERTICAL", pair[1], pair[2])
end

-- Gold edges stop one pixel short of each corner so the frame reads as rounded.
function CF.MakeRoundedEdges(frame, layer)
    local top = frame:CreateTexture(nil, layer)
    top:SetPoint("TOPLEFT", frame, "TOPLEFT", 1, 0)
    top:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -1, 0)
    top:SetHeight(1)
    local bottom = frame:CreateTexture(nil, layer)
    bottom:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 1, 0)
    bottom:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -1, 0)
    bottom:SetHeight(1)
    local left = frame:CreateTexture(nil, layer)
    left:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -1)
    left:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, 1)
    left:SetWidth(1)
    local right = frame:CreateTexture(nil, layer)
    right:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, -1)
    right:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 1)
    right:SetWidth(1)
    return { top, bottom, left, right }
end

function CF.PaintButton(btn)
    if not btn or btn.isPingVisual or not btn.fill then
        return
    end
    local state = 0
    if btn.isOn then
        state = 2
    elseif btn.isHot then
        state = 1
    end
    if btn.paintState == state then
        return
    end
    btn.paintState = state
    local top, bottom, edge = COLOR.btnTop, COLOR.btnBottom, COLOR.btnEdge
    if state == 2 then
        top, bottom, edge = COLOR.btnTopOn, COLOR.btnBottomOn, COLOR.btnEdgeOn
    elseif state == 1 then
        top, bottom, edge = COLOR.btnTopHot, COLOR.btnBottomHot, COLOR.btnEdgeHot
    end
    CF.SetVerticalGradient(btn.fill, top, bottom)
    CF.PaintEdges(btn.edges, edge)
end

function CF.SkinButton(btn)
    local fill = btn:CreateTexture(nil, "BACKGROUND")
    fill:SetPoint("TOPLEFT", 1, -1)
    fill:SetPoint("BOTTOMRIGHT", -1, 1)
    fill:SetTexture("Interface\\Buttons\\WHITE8X8")
    btn.fill = fill

    CF.MakeEdges(btn, "BORDER", 0, 0, 0, 0.55, true)
    btn.edges = CF.MakeRoundedEdges(btn, "ARTWORK")

    local hl = btn:CreateTexture(nil, "HIGHLIGHT")
    hl:SetPoint("TOPLEFT", 2, -2)
    hl:SetPoint("BOTTOMRIGHT", -2, 2)
    hl:SetColorTexture(1, 0.85, 0.45, 0.06)

    CF.PaintButton(btn)
end

function CF.ShowTip(owner, title, line)
    if not XMB.db or not XMB.db.showTooltips or not GameTooltip then
        return
    end
    local anchor = XMB.host
    if anchor then
        if CF.FrameShown(XMB.pingRow) then
            anchor = XMB.pingRow
        elseif CF.FrameShown(XMB.worldRow) then
            anchor = XMB.worldRow
        elseif CF.FrameShown(XMB.targetRow) then
            anchor = XMB.targetRow
        end
        pcall(GameTooltip.SetOwner, GameTooltip, owner, "ANCHOR_NONE")
        GameTooltip:ClearAllPoints()
        if XMB.growUp then
            GameTooltip:SetPoint("BOTTOMLEFT", anchor, "TOPLEFT", 0, 4)
        else
            GameTooltip:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -4)
        end
    else
        pcall(GameTooltip.SetOwner, GameTooltip, owner, "ANCHOR_TOP")
    end
    GameTooltip:SetText(title, COLOR.gold[1], COLOR.gold[2], COLOR.gold[3])
    if line then
        GameTooltip:AddLine(line, 0.85, 0.85, 0.85, true)
    end
    GameTooltip:Show()
end

function CF.HideTip()
    if GameTooltip then
        if GameTooltip.ClearAllPoints then
            pcall(GameTooltip.ClearAllPoints, GameTooltip)
        end
        GameTooltip:Hide()
    end
end

-- One shared enter/leave pair for every skinned button (avoids dozens of closures).
function CF.HoverEnter(self)
    self.isHot = true
    if self.isPingVisual then
        local ring = self.pingRing
        if ring and self.pingSpec and self.pingSpec.ring then
            local rc = self.pingSpec.ring
            ring:SetColorTexture(rc[1], rc[2], rc[3], 1.0)
        end
        if self.icon then
            self.icon:SetAlpha(1)
        end
    else
        CF.PaintButton(self)
        if self.icon then
            self.icon:SetAlpha(1)
        end
    end
    CF.ShowTip(self, self.tipTitle, self.tipLine)
end

function CF.HoverLeave(self)
    self.isHot = false
    if self.isPingVisual then
        local ring = self.pingRing
        if ring and self.pingSpec and self.pingSpec.ring then
            local rc = self.pingSpec.ring
            ring:SetColorTexture(rc[1], rc[2], rc[3], 0.85)
        end
        if self.icon then
            self.icon:SetAlpha(0.92)
        end
    else
        CF.PaintButton(self)
        if self.icon then
            self.icon:SetAlpha(COLOR.iconAlpha)
        end
    end
    CF.HideTip()
end

function CF.BindHover(btn, title, line)
    btn.tipTitle = title
    btn.tipLine = line
    btn:SetScript("OnEnter", CF.HoverEnter)
    btn:SetScript("OnLeave", CF.HoverLeave)
end

function CF.MakeButton(parent, name, template, width, skipSkin)
    -- Named buttons survive a failed CreateUI attempt; reuse instead of double-skinning.
    local btn = (name and _G[name]) or nil
    if btn and btn.xmbSkinned then
        if parent and btn.SetParent then
            btn:SetParent(parent)
        end
        btn:SetSize(width or BTN, BTN)
        btn:Show()
        return btn
    end
    btn = CreateFrame("Button", name, parent, template)
    btn:SetSize(width or BTN, BTN)
    if not skipSkin then
        CF.SkinButton(btn)
        btn.xmbSkinned = true
    end
    return btn
end

local function SlashCmd(globalName, fallback)
    local raw = _G[globalName]
    if type(raw) == "string" and raw ~= "" then
        return raw
    end
    return fallback
end

function CF.TargetMarkerMacro(marker)
    local cmd = SlashCmd("SLASH_TARGET_MARKER1", "/tm")
    if marker and marker > 0 then
        return cmd .. " !" .. tostring(marker)
    end
    return cmd .. " 0"
end

function CF.WorldMarkerMacro(marker, clear)
    if clear then
        local ccmd = SlashCmd("SLASH_CLEAR_WORLD_MARKER1", "/cwm")
        if marker and marker > 0 then
            return ccmd .. " " .. tostring(marker)
        end
        return ccmd .. " " .. (type(_G.ALL) == "string" and _G.ALL ~= "" and _G.ALL or "all")
    end
    return SlashCmd("SLASH_WORLD_MARKER1", "/wm") .. " " .. tostring(marker)
end

function CF.PingSlash()
    return SlashCmd("SLASH_PING1", "/ping")
end

-- Pre-arms a SecureActionButtonTemplate with Blizzard's native SECURE_ACTIONS.raidtarget
-- (Blizzard_FrameXML/SecureTemplates.lua). Uses action="set" (equivalent to /tm !N) so clicking
-- an already-marked target never accidentally toggles the mark off mid-pull; right-click clears.
function CF.ArmRaidTarget(btn, marker, clearOnRight)
    if not btn or CF.CombatLocked() then
        return
    end
    btn:RegisterForClicks("AnyDown", "AnyUp")
    btn:SetAttribute("useOnKeyDown", false)
    btn:SetAttribute("checkselfcast", false)
    btn:SetAttribute("checkfocuscast", false)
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
        btn:SetAttribute("action", "set")
        btn:SetAttribute("action1", "set")
        btn:SetAttribute("*action1", "set")
    else
        btn:SetAttribute("marker", nil)
        btn:SetAttribute("marker1", nil)
        btn:SetAttribute("*marker1", nil)
        btn:SetAttribute("action", "clear")
        btn:SetAttribute("action1", "clear")
        btn:SetAttribute("*action1", "clear")
    end
    if clearOnRight then
        btn:SetAttribute("type2", "raidtarget")
        btn:SetAttribute("*type2", "raidtarget")
        btn:SetAttribute("action2", "clear")
        btn:SetAttribute("*action2", "clear")
        btn:SetAttribute("macrotext2", nil)
        btn:SetAttribute("*macrotext2", nil)
    else
        btn:SetAttribute("type2", "")
        btn:SetAttribute("*type2", "")
        btn:SetAttribute("action2", nil)
        btn:SetAttribute("*action2", nil)
        btn:SetAttribute("macrotext2", nil)
        btn:SetAttribute("*macrotext2", nil)
    end
end

-- Pre-arms a SecureActionButtonTemplate with slash macros. Writes are illegal in combat.
-- useOnKeyDown=false so RegisterForClicks("AnyDown","AnyUp") only fires the macro on release.
function CF.ArmMacro(btn, macro, macroRight)
    if not btn or CF.CombatLocked() then
        return
    end
    btn:RegisterForClicks("AnyDown", "AnyUp")
    btn:SetAttribute("useOnKeyDown", false)
    btn:SetAttribute("checkselfcast", false)
    btn:SetAttribute("checkfocuscast", false)
    btn:SetAttribute("type", "macro")
    btn:SetAttribute("type1", "macro")
    btn:SetAttribute("*type1", "macro")
    btn:SetAttribute("macrotext", macro)
    btn:SetAttribute("macrotext1", macro)
    btn:SetAttribute("*macrotext1", macro)
    if type(macroRight) == "string" then
        btn:SetAttribute("type2", "macro")
        btn:SetAttribute("*type2", "macro")
        btn:SetAttribute("macrotext2", macroRight)
        btn:SetAttribute("*macrotext2", macroRight)
    else
        btn:SetAttribute("type2", "")
        btn:SetAttribute("*type2", "")
        btn:SetAttribute("macrotext2", "")
        btn:SetAttribute("*macrotext2", "")
    end
end

function CF.SetFrameRef(frame, label, ref)
    if not frame or not label or not ref or CF.CombatLocked() then
        return
    end
    if type(_G.SecureHandlerSetFrameRef) == "function" then
        _G.SecureHandlerSetFrameRef(frame, label, ref)
    elseif frame.SetFrameRef then
        frame:SetFrameRef(label, ref)
    end
end

function CF.WrapScript(header, frame, script, pre, post)
    if not header or not frame or not script or CF.CombatLocked() then
        return false
    end
    if type(_G.SecureHandlerWrapScript) == "function" then
        return pcall(_G.SecureHandlerWrapScript, frame, script, header, pre, post)
    elseif header.WrapScript then
        return pcall(header.WrapScript, header, frame, script, pre, post)
    end
    return false
end

-- Left-click: arm world place mode (/ping [@cursor] on the next world click).
-- Right-click: secure macro pings your current target immediately.
-- xmbSkip=1 ignores the same mouse-up that armed place mode.
CF.PING_LEFT_PLACE_SNIPPET = [[
if down or button ~= "LeftButton" then
  return
end
local placer = self:GetFrameRef("placer")
if not placer then
  return true
end
local id = self:GetAttribute("xmbPingId")
local slash = self:GetAttribute("xmbPingSlash") or "/ping"
local macro = slash .. " [@cursor]"
if id and id ~= "" then
  macro = slash .. " [@cursor] " .. id
end
placer:SetAttribute("type", "macro")
placer:SetAttribute("type1", "macro")
placer:SetAttribute("*type1", "macro")
placer:SetAttribute("macrotext", macro)
placer:SetAttribute("macrotext1", macro)
placer:SetAttribute("*macrotext1", macro)
placer:SetAttribute("type2", "macro")
placer:SetAttribute("*type2", "macro")
placer:SetAttribute("macrotext2", "")
placer:SetAttribute("*macrotext2", "")
placer:SetAttribute("xmbSkip", 1)
placer:Show()
return true
]]

CF.PING_PLACER_PRECLICK = [[
if button == "RightButton" then
  self:SetAttribute("xmbSkip", 0)
  self:Hide()
  return true
end
if self:GetAttribute("xmbSkip") == 1 then
  self:SetAttribute("xmbSkip", 0)
  return true
end
]]

CF.PING_PLACER_POSTCLICK = [[
self:SetAttribute("xmbSkip", 0)
self:Hide()
]]

function CF.EnsurePingPlacer()
    if CF.pingPlacer and CF.pingPlacer.GetObjectType then
        return CF.pingPlacer
    end
    if CF.CombatLocked() then
        return nil
    end
    -- Parent to WorldFrame at LOW strata so UIParent (the marks bar) stays visible above it.
    local parent = WorldFrame or UIParent
    local ok, placer = pcall(
        CreateFrame,
        "Button",
        "XiusMB_PingPlacer",
        parent,
        "SecureActionButtonTemplate,SecureHandlerBaseTemplate"
    )
    if not ok or not placer then
        placer = CreateFrame("Button", "XiusMB_PingPlacer", parent, "SecureActionButtonTemplate")
    end
    placer:SetParent(parent)
    placer:ClearAllPoints()
    placer:SetAllPoints(parent)
    placer:SetFrameStrata("LOW")
    placer:SetFrameLevel(1)
    placer:EnableMouse(true)
    placer:RegisterForClicks("AnyUp")
    placer:SetAttribute("useOnKeyDown", false)
    placer:SetAttribute("xmbSkip", 0)
    placer:SetAlpha(1)
    if not placer.xmbVeil then
        local veil = placer:CreateTexture(nil, "BACKGROUND")
        veil:SetAllPoints(placer)
        veil:SetColorTexture(0.05, 0.08, 0.12, 0.12)
        placer.xmbVeil = veil
    end
    placer:Hide()
    if not placer.xmbCursorHooked then
        placer:SetScript("OnShow", function()
            if type(SetCursor) ~= "function" then
                return
            end
            if not pcall(SetCursor, "CROSSHAIRS") then
                if not pcall(SetCursor, "CROSSHAIRS_CURSOR") then
                    pcall(SetCursor, "Interface\\Cursor\\Crosshairs")
                end
            end
            local host = XMB.host
            if host and not CF.CombatLocked() then
                host:SetFrameStrata("HIGH")
                host:SetFrameLevel(50)
                if not CF.FrameShown(host) then
                    host:Show()
                end
            end
            if XMB.ping then
                XMB.ping.isOn = true
                XMB.ping.paintState = nil
                CF.PaintButton(XMB.ping)
            end
        end)
        placer:SetScript("OnHide", function()
            if type(ResetCursor) == "function" then
                pcall(ResetCursor)
            end
            if XMB.ping and not CF.FrameShown(XMB.pingRow) then
                XMB.ping.isOn = false
                XMB.ping.paintState = nil
                CF.PaintButton(XMB.ping)
            end
        end)
        placer.xmbCursorHooked = true
    end
    pcall(function()
        CF.WrapScript(placer, placer, "PreClick", CF.PING_PLACER_PRECLICK, nil)
        CF.WrapScript(placer, placer, "PostClick", CF.PING_PLACER_POSTCLICK, nil)
    end)
    CF.pingPlacer = placer
    ns.UI.pingPlacer = placer
    return placer
end

function CF.ArmPingSelector(btn, spec, placer, pingRow)
    if not btn or not spec or not placer or CF.CombatLocked() then
        return
    end
    local id = spec.pingId and tostring(spec.pingId) or ""
    local pingSlash = CF.PingSlash()
    local targetMacro = (id ~= "") and (pingSlash .. " [@target,exists] " .. id) or (pingSlash .. " [@target,exists]")
    btn:RegisterForClicks("AnyUp")
    btn:SetAttribute("useOnKeyDown", false)
    btn:SetAttribute("checkselfcast", false)
    btn:SetAttribute("checkfocuscast", false)
    btn:SetAttribute("xmbPingId", id)
    btn:SetAttribute("xmbPingSlash", pingSlash)
    -- Left click is handled by PreClick place mode (no type1 macro).
    btn:SetAttribute("type", "")
    btn:SetAttribute("type1", "")
    btn:SetAttribute("*type1", "")
    btn:SetAttribute("macrotext", "")
    btn:SetAttribute("macrotext1", "")
    btn:SetAttribute("*macrotext1", "")
    btn:SetAttribute("_onclick", nil)
    -- Right click pings the current target.
    btn:SetAttribute("type2", "macro")
    btn:SetAttribute("*type2", "macro")
    btn:SetAttribute("macrotext2", targetMacro)
    btn:SetAttribute("*macrotext2", targetMacro)
    CF.SetFrameRef(btn, "placer", placer)
    if pingRow then
        CF.SetFrameRef(btn, "pingRow", pingRow)
    end
    pcall(function()
        CF.WrapScript(btn, btn, "PreClick", CF.PING_LEFT_PLACE_SNIPPET, nil)
    end)
    if not btn.xmbPingSelectHooked then
        btn:HookScript("PostClick", function(_, button, down)
            if down or button ~= "LeftButton" then
                return
            end
            local host = XMB.host
            if host and not CF.CombatLocked() and not CF.FrameShown(host) then
                host:Show()
            end
            if XMB.pingRow and not CF.CombatLocked() and not CF.FrameShown(XMB.pingRow) then
                XMB.showPingRow = true
                XMB.showTargetRow = false
                XMB.showWorldRow = false
                XMB:UpdateDrawer()
            end
        end)
        btn.xmbPingSelectHooked = true
    end
end

function CF.ArmPingKeyMacro(btn, spec)
    if not btn or not spec or CF.CombatLocked() then
        return
    end
    local pingSlash = CF.PingSlash()
    if spec.pingId then
        CF.ArmMacro(btn, pingSlash .. " [@cursor] " .. spec.pingId)
    else
        CF.ArmMacro(btn, pingSlash .. " [@cursor]")
    end
end

function XMB:BroadcastTimer(kind, seconds)
    local sec = tonumber(seconds) or 0
    if sec < 0 then
        sec = 0
    end
    sec = floor(sec + 0.5)
    local chatInfo = _G.C_ChatInfo
    if not (chatInfo and type(chatInfo.SendAddonMessage) == "function") then
        return false
    end
    if type(chatInfo.InChatMessagingLockdown) == "function" then
        local okLock, locked = pcall(chatInfo.InChatMessagingLockdown)
        if okLock and locked and not XMB.IsSecret(locked) then
            return false
        end
    end
    local channel, target
    if _G.IsInRaid and _G.IsInRaid() then
        channel = "RAID"
    elseif _G.IsInGroup and _G.LE_PARTY_CATEGORY_INSTANCE and _G.IsInGroup(_G.LE_PARTY_CATEGORY_INSTANCE) then
        channel = "INSTANCE_CHAT"
    elseif _G.IsInGroup and _G.IsInGroup() then
        channel = "PARTY"
    else
        channel = "WHISPER"
        local pName = _G.UnitName and _G.UnitName("player")
        if type(pName) ~= "string" or pName == "" then
            return false
        end
        target = pName
    end

    local pName = _G.UnitName and _G.UnitName("player") or "Player"
    local realm = (_G.GetRealmName and _G.GetRealmName() or ""):gsub("[%s%-]+", "")
    local dbmPrefix = (channel == "WHISPER") and "" or (pName .. "-" .. realm .. "\t")

    if kind == "break" then
        pcall(chatInfo.SendAddonMessage, "BigWigs", "P^Break^" .. tostring(sec), channel, target)
        pcall(chatInfo.SendAddonMessage, "D5", format("%s1\tBT\t%d", dbmPrefix, sec), channel, target)
    else
        local mapID = 0
        if _G.GetInstanceInfo then
            local okI, _, _, _, _, _, _, _, instID = pcall(_G.GetInstanceInfo)
            if okI and type(instID) == "number" then
                mapID = instID
            end
        end
        pcall(chatInfo.SendAddonMessage, "BigWigs", "P^Pull^" .. tostring(sec), channel, target)
        pcall(chatInfo.SendAddonMessage, "D5", format("%s1\tPT\t%d\t%d", dbmPrefix, sec, mapID), channel, target)
    end
    return true
end

function XMB:StartBreak(minutes)
    local mins = tonumber(minutes)
    if not mins then
        mins = 5
    end
    if mins < 0 then
        mins = 0
    elseif mins > 60 then
        mins = 60
    end
    local sec = floor(mins * 60 + 0.5)
    self:BroadcastTimer("break", sec)
    if sec == 0 then
        self:Print("Break timer cancelled.")
    else
        self:Print(format("Break timer started (%dm, synced to BigWigs/DBM).", mins))
    end
end

function CF.AddLabel(btn, text, color)
    if btn.label then
        btn.label:SetText(text)
        btn.label:SetTextColor(color[1], color[2], color[3], 1)
        return btn.label
    end
    local fs = btn:CreateFontString(nil, "OVERLAY")
    fs:SetPoint("CENTER", 1, 0)
    CF.SetFont(fs, 10)
    fs:SetText(text)
    fs:SetTextColor(color[1], color[2], color[3], 1)
    btn.label = fs
    return fs
end

function CF.ApplyPingAtlas(icon, atlasName, fallbackTex, r, g, b)
    if not icon then
        return false
    end
    local usedAtlas = false
    if atlasName and icon.SetAtlas and C_Texture and C_Texture.GetAtlasInfo then
        local okInfo, info = pcall(C_Texture.GetAtlasInfo, atlasName)
        if okInfo and info and not IsSecret(info) then
            local okSet = pcall(icon.SetAtlas, icon, atlasName, false)
            if okSet then
                if icon.SetTexCoord then
                    icon:SetTexCoord(0, 1, 0, 1)
                end
                icon:SetVertexColor(1, 1, 1, 1)
                usedAtlas = true
            end
        end
    end
    if not usedAtlas then
        icon:SetTexture(fallbackTex or "Interface\\RaidFrame\\Raid-WorldPing")
        if icon.SetTexCoord then
            icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        end
        icon:SetVertexColor(r or 1, g or 1, b or 1, 1)
    end
    return usedAtlas
end

local function ApplyCircleMask(btn, tex)
    if not (btn and tex and btn.CreateMaskTexture and tex.AddMaskTexture) then
        return false
    end
    local okMask, mask = pcall(btn.CreateMaskTexture, btn)
    if okMask and type(mask) == "table" and mask.SetTexture then
        mask:SetAllPoints(tex)
        mask:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
        pcall(tex.AddMaskTexture, tex, mask)
        return true
    end
    return false
end

function CF.ApplyPingButtonVisual(btn, spec, size)
    if not btn or not spec then
        return
    end
    local plateSize = size or C.MARK
    local iconSize = floor(plateSize * 0.68 + 0.5)
    local rc = spec.ring or { spec.r or 0.95, spec.g or 0.78, spec.b or 0.22 }

    btn.isPingVisual = true
    btn.pingSpec = spec
    btn.pingIconBaseSize = iconSize
    btn.pingIconHoverSize = iconSize + 3

    if btn.fill then
        btn.fill:Hide()
    end
    if btn.edges then
        for i = 1, #btn.edges do
            btn.edges[i]:Hide()
        end
    end

    local ring = btn.pingRing
    if not ring then
        ring = btn:CreateTexture(nil, "BORDER", nil, 1)
        ring:SetPoint("CENTER")
        ApplyCircleMask(btn, ring)
        btn.pingRing = ring
    end
    ring:SetSize(plateSize + 2, plateSize + 2)
    ring:SetColorTexture(rc[1], rc[2], rc[3], 0.85)

    local plate = btn.pingPlate
    if not plate then
        plate = btn:CreateTexture(nil, "BORDER", nil, 2)
        plate:SetPoint("CENTER")
        ApplyCircleMask(btn, plate)
        btn.pingPlate = plate
    end
    plate:SetSize(plateSize - 1, plateSize - 1)
    plate:SetColorTexture(0.06, 0.06, 0.08, 0.92)

    local hl = btn.pingHighlight
    if not hl then
        hl = btn:CreateTexture(nil, "HIGHLIGHT", nil, 3)
        hl:SetPoint("CENTER")
        hl:SetBlendMode("ADD")
        ApplyCircleMask(btn, hl)
        btn.pingHighlight = hl
    end
    hl:SetSize(plateSize + 2, plateSize + 2)
    hl:SetColorTexture(rc[1], rc[2], rc[3], 0.28)

    local icon = btn.icon
    if not icon then
        icon = btn:CreateTexture(nil, "ARTWORK", nil, 4)
        icon:SetPoint("CENTER")
        btn.icon = icon
    end
    icon:SetSize(iconSize, iconSize)
    CF.ApplyPingAtlas(icon, spec.atlas, spec.fallback, spec.r, spec.g, spec.b)
    icon:SetAlpha(0.92)
    icon:Show()
end

-- Always bind the 4x4 UI-RaidTargetingIcons sheet BEFORE setting UV coords.
-- SetRaidTargetIconTexture only calls SetTexCoord; calling it on a single-icon file
-- crops a 25% corner or renders blank when per-index files are absent.
function CF.ApplyRaidIcon(icon, index)
    if not icon or not IsFiniteNumber(index) or index < 1 or index > 8 then
        return
    end
    icon:SetTexture("Interface\\TargetingFrame\\UI-RaidTargetingIcons")
    local col = (index - 1) % 4
    local row = floor((index - 1) / 4)
    local x1 = col * 0.25
    local y1 = row * 0.25
    if icon.SetTexCoord then
        icon:SetTexCoord(x1, x1 + 0.25, y1, y1 + 0.25)
    elseif type(SetRaidTargetIconTexture) == "function" then
        pcall(SetRaidTargetIconTexture, icon, index)
    end
    icon:SetSize(C.ICON, C.ICON)
    icon:SetAlpha(1)
    icon:Show()
end

function CF.PresentDrawer(row, buttons, kind)
    if not row or not buttons then
        return
    end
    if kind == true then
        kind = "world"
    elseif kind == false or kind == nil then
        kind = "target"
    end
    local db = XMB.db
    local locked = CF.CombatLocked()
    if not locked then
        local hostLevel = (XMB.host and XMB.host.GetFrameLevel and XMB.host:GetFrameLevel()) or 20
        row:SetFrameStrata(C.STRATA)
        row:SetFrameLevel(hostLevel + 2)
    end
    local btnLevel = (row:GetFrameLevel() or 22) + 2
    if kind == "ping" then
        for i = 1, #buttons do
            local btn = buttons[i]
            local spec = PING_TYPES and PING_TYPES[i]
            if btn and spec then
                local enabled = not db or db[spec.key] ~= false
                if not locked then
                    btn:SetSize(C.MARK, C.MARK)
                    btn:SetFrameLevel(btnLevel)
                    btn:SetShown(enabled)
                end
            end
        end
        return
    end
    local keys = kind == "world" and WORLD_MARK_KEYS or TARGET_MARK_KEYS
    local clearKey = kind == "world" and "showWorldClear" or "showTargetClear"
    for i = 1, #buttons do
        local btn = buttons[i]
        if btn then
            local enabled = true
            if db then
                if i <= 8 then
                    enabled = db[keys[i]] ~= false
                else
                    enabled = db[clearKey] ~= false
                end
            end
            if not locked then
                btn:SetSize(C.MARK, C.MARK)
                btn:SetFrameLevel(btnLevel)
                btn:SetShown(enabled)
            end
            if btn.icon then
                if i <= 8 then
                    CF.ApplyRaidIcon(btn.icon, kind == "world" and WORLD_ICON[i] or i)
                else
                    btn.icon:SetTexture("Interface\\Buttons\\UI-GroupLoot-Pass-Up")
                    if btn.icon.SetTexCoord then
                        btn.icon:SetTexCoord(0, 1, 0, 1)
                    end
                end
                btn.icon:SetSize(C.ICON, C.ICON)
                btn.icon:SetAlpha(1)
                btn.icon:Show()
            end
            if btn.flare then
                btn.flare:SetAlpha(1)
                btn.flare:Show()
            end
        end
    end
end

function CF.AddIcon(btn, texture, size)
    local icon = btn.icon
    if not icon then
        icon = btn:CreateTexture(nil, "ARTWORK")
        icon:SetPoint("CENTER")
        btn.icon = icon
    end
    icon:SetSize(size or (BTN - 6), size or (BTN - 6))
    icon:SetTexture(texture)
    icon:SetAlpha(COLOR.iconAlpha)
    -- Numbered raid-target files are full icons; keep coords explicit for Forever/Retail.
    if icon.SetTexCoord then
        icon:SetTexCoord(0, 1, 0, 1)
    end
    return icon
end

function CF.SafeBool(fn, ...)
    if type(fn) ~= "function" then
        return false
    end
    local ok, val = pcall(fn, ...)
    if not ok or IsSecret(val) then
        return false
    end
    return val and true or false
end

function XMB:NotifyTargetMarkerRequirement(unit)
    local now = CF.Now()
    if now - S.lastTargetNoticeAt < 3 then
        return
    end
    local targetUnit = (type(unit) == "string" and unit ~= "") and unit or "target"
    if type(UnitExists) == "function" then
        local ok, exists = pcall(UnitExists, targetUnit)
        if ok and not IsSecret(exists) and not exists then
            S.lastTargetNoticeAt = now
            self:Print("No target selected to mark.")
            return
        end
    end
    if IsInRaid and CF.SafeBool(IsInRaid) then
        local canMark = CF.SafeBool(UnitIsGroupLeader, "player") or CF.SafeBool(UnitIsGroupAssistant, "player")
        if not canMark then
            S.lastTargetNoticeAt = now
            self:Print("Target markers in a raid require leader or assistant permission.")
        end
    end
end

function XMB:NotifyWorldMarkerRequirement()
    local now = CF.Now()
    if now - S.lastWorldNoticeAt < 3 then
        return
    end
    if IsInGroup and not CF.SafeBool(IsInGroup) then
        S.lastWorldNoticeAt = now
        self:Print("World markers require being in a party or raid.")
        return
    end
    if IsInRaid and CF.SafeBool(IsInRaid) then
        local canMark = CF.SafeBool(UnitIsGroupLeader, "player") or CF.SafeBool(UnitIsGroupAssistant, "player")
        if not canMark then
            S.lastWorldNoticeAt = now
            self:Print("World markers in a raid require leader or assistant permission.")
        end
    end
end

function XMB:NotifyGroupActionRequirement(actionName)
    local now = CF.Now()
    if now - S.lastWorldNoticeAt < 3 then
        return
    end
    if IsInGroup and not CF.SafeBool(IsInGroup) then
        S.lastWorldNoticeAt = now
        self:Print(actionName .. " requires being in a party or raid.")
        return
    end
    local canLead = CF.SafeBool(UnitIsGroupLeader, "player")
        or (IsInRaid and CF.SafeBool(IsInRaid) and CF.SafeBool(UnitIsGroupAssistant, "player"))
    if not canLead then
        S.lastWorldNoticeAt = now
        self:Print(actionName .. " requires group leader or raid assistant permission.")
    end
end

-- Bar pull, ready, role, target, and world buttons execute exclusively via pre-armed slash macros.

function XMB:ResolveGrowUp()
    local db = self.db
    local mode = db and db.growthDirection or "AUTO"
    if mode == "UP" then
        return true
    end
    if mode == "DOWN" then
        return false
    end
    if db and IsFiniteNumber(db.headerBottom) and IsFiniteNumber(db.headerTop) then
        local mid = (db.headerBottom + db.headerTop) / 2
        local uiH = UIParent:GetHeight()
        if IsFiniteNumber(uiH) and uiH > 0 then
            return mid < (uiH * 0.5)
        end
    end
    return true
end

-- Prevent WoW's layout-local.txt from ever overwriting our canonical saved position.
function CF.BlockLayoutLocal(host)
    if not host or CF.CombatLocked() then
        return
    end
    if type(host.SetDontSavePosition) == "function" then
        pcall(host.SetDontSavePosition, host, true)
    end
    if type(host.SetUserPlaced) == "function" then
        pcall(host.SetUserPlaced, host, false)
    end
end

function XMB:HasSavedPosition(db)
    db = db or self.db
    if type(db) ~= "table" then
        return false
    end
    if IsFiniteNumber(db.headerLeft) and IsFiniteNumber(db.headerBottom) and IsFiniteNumber(db.headerTop) then
        return true
    end
    if type(db.pos) == "table" and type(db.pos.point) == "string" and IsFiniteNumber(db.pos.x) and IsFiniteNumber(db.pos.y) then
        return true
    end
    return false
end

function CF.UISize()
    local uiW = CF.ReadNumber(UIParent:GetWidth(), 0)
    local uiH = CF.ReadNumber(UIParent:GetHeight(), 0)
    if uiW <= 0 then
        uiW = 1024
    end
    if uiH <= 0 then
        uiH = 768
    end
    return uiW, uiH
end

function CF.HeaderWidth(host)
    local w = CF.ReadNumber(XMB.headerWidth, 0)
    if w <= 0 and host then
        w = CF.ReadNumber(host:GetWidth(), 0)
    end
    if w <= 0 then
        w = 177
    end
    return w
end

-- Position persistence: db.headerLeft / headerBottom / headerTop (UIParent units) and db.pos (the exact
-- anchor, relative to UIParent) are the single source of truth. XMB.db, XiusMarksBarDB and
-- XiusUIDB.marks are the same table; the helpers below also mirror the position into any copy that is
-- not (the active XiusCore profile snapshot) and into XiusCore's Unlock Frames mover record.
function CF.ActiveProfileMarks()
    if type(XiusUIDB) ~= "table" or type(XiusUIDB.profiles) ~= "table" then
        return nil
    end
    local name = XiusUIDB.activeProfile
    local core = _G.XiusCore
    if core and type(core.ActiveProfileName) == "function" then
        local ok, active = pcall(core.ActiveProfileName, core)
        if ok and type(active) == "string" then
            name = active
        end
    end
    local profile = type(name) == "string" and XiusUIDB.profiles[name] or nil
    if type(profile) == "table" and type(profile.marks) == "table" then
        return profile.marks
    end
    return nil
end

function CF.CopyPosition(dst, src)
    if type(dst) ~= "table" or dst == src then
        return
    end
    dst.headerLeft, dst.headerBottom, dst.headerTop = src.headerLeft, src.headerBottom, src.headerTop
    if type(src.pos) == "table" then
        dst.pos = {
            point = src.pos.point,
            relativePoint = src.pos.relativePoint,
            x = src.pos.x,
            y = src.pos.y,
        }
    else
        dst.pos = nil
    end
end

function CF.MirrorPosition(db)
    CF.CopyPosition(XiusMarksBarDB, db)
    if type(XiusUIDB) == "table" then
        CF.CopyPosition(XiusUIDB.marks, db)
    end
    CF.CopyPosition(CF.ActiveProfileMarks(), db)
end

-- Wipes the saved position from every store together (reset, or corrupt data).
function CF.ClearSavedPosition(db)
    if type(db) == "table" then
        db.headerLeft, db.headerBottom, db.headerTop, db.pos = nil, nil, nil, nil
        CF.MirrorPosition(db)
    end
    local core = _G.XiusCore
    if core and core.Movers and core.Movers.ClearSavedPosition then
        pcall(core.Movers.ClearSavedPosition, core.Movers, "Marks")
    end
    XMB.positionDirty = true
end

function CF.HasHeaderCoords(db)
    return type(db) == "table"
        and IsFiniteNumber(db.headerLeft)
        and IsFiniteNumber(db.headerBottom)
        and IsFiniteNumber(db.headerTop)
        and db.headerTop > db.headerBottom
end

-- Load-time check. A saved position is discarded only when the data itself is corrupt (not numbers,
-- or top below bottom). It is never judged against UIParent's size: while addons load, UIParent still
-- reports its unscaled 1365 x 768 size, before the UI scale is applied, so an "off screen" test made
-- then wipes a perfectly good position and replaces it with a default. SetClampedToScreen keeps the
-- bar reachable if the screen really did shrink.
function CF.ValidateSavedPosition()
    local db = XMB.db
    if not db then
        return nil
    end
    local l, b, t = db.headerLeft, db.headerBottom, db.headerTop
    if l == nil and b == nil and t == nil then
        return nil
    end
    if CF.HasHeaderCoords(db) then
        return nil
    end
    CF.ClearSavedPosition(db)
    return "saved position was corrupted"
end

function CF.SafeScale(frame)
    if not frame then
        return 1
    end
    local scale
    if frame.GetEffectiveScale then
        local ok, value = pcall(frame.GetEffectiveScale, frame)
        if ok then
            scale = value
        end
    end
    if (not IsFiniteNumber(scale) or scale <= 0) and frame.GetScale then
        local ok, value = pcall(frame.GetScale, frame)
        if ok then
            scale = value
        end
    end
    if not IsFiniteNumber(scale) or scale <= 0 then
        return 1
    end
    return scale
end

-- GetLeft is in the frame's effective scale. Saved coordinates are stored in UIParent space.
function CF.ToParentCoord(host, value)
    return value * CF.SafeScale(host) / CF.SafeScale(UIParent)
end

function CF.ParentPixel()
    local physH
    if type(GetPhysicalScreenSize) == "function" then
        local ok, _, height = pcall(GetPhysicalScreenSize)
        if ok and IsFiniteNumber(height) and height > 0 then
            physH = height
        end
    end
    local eff = CF.SafeScale(UIParent)
    if physH then
        return 768 / physH / eff
    end
    return 1
end

function CF.SnapToPixel(value, pixel)
    if not IsFiniteNumber(value) or not IsFiniteNumber(pixel) or pixel <= 0 then
        return value or 0
    end
    return floor(value / pixel + 0.5) * pixel
end

function XMB:RestorePosition()
    local db, host = self.db, self.host
    if not db or not host then
        return
    end
    if CF.CombatLocked() then
        self.positionDirty = true
        CF.QueueBarRefresh()
        return
    end
    self.growUp = self:ResolveGrowUp()
    local s = CF.ReadNumber(host:GetScale(), 1)
    if not IsFiniteNumber(s) or s <= 0 then
        s = 1
    end
    local core = _G.XiusCore
    CF.BlockLayoutLocal(host)
    host:ClearAllPoints()
    if CF.HasHeaderCoords(db) then
        local pixel = CF.ParentPixel()
        local x = CF.SnapToPixel(db.headerLeft, pixel) / s
        local point, y
        if self.growUp then
            point = "BOTTOMLEFT"
            y = CF.SnapToPixel(db.headerBottom, pixel) / s
        else
            point = "TOPLEFT"
            y = CF.SnapToPixel(db.headerTop, pixel) / s
        end
        host:SetPoint(point, UIParent, "BOTTOMLEFT", x, y)
        db.pos = {
            point = point,
            relativePoint = "BOTTOMLEFT",
            x = x,
            y = y,
        }
        CF.MirrorPosition(db)
        if core and core.Movers and core.Movers.SyncSavedPosition then
            core.Movers:SyncSavedPosition("Marks", point, "BOTTOMLEFT", x, y)
        end
    elseif type(db.pos) == "table" and type(db.pos.point) == "string" and IsFiniteNumber(db.pos.x) and IsFiniteNumber(db.pos.y) then
        local rel = type(db.pos.relativePoint) == "string" and db.pos.relativePoint or db.pos.point
        host:SetPoint(db.pos.point, UIParent, rel, db.pos.x, db.pos.y)
        CF.MirrorPosition(db)
        if core and core.Movers and core.Movers.SyncSavedPosition then
            core.Movers:SyncSavedPosition("Marks", db.pos.point, rel, db.pos.x, db.pos.y)
        end
    else
        -- Nothing saved: centered default relative to UIParent.
        host:SetPoint("CENTER", UIParent, "CENTER", C.DEFAULT_X / s, C.DEFAULT_Y / s)
        if core and core.Movers and core.Movers.ClearSavedPosition then
            core.Movers:ClearSavedPosition("Marks")
        end
    end
    self.positionApplied = true
    self.positionDirty = nil
end

function XMB:SavePosition(anchorPoint, anchorRelPoint, anchorX, anchorY)
    local db, host = self.db, self.host
    if not db or not host then
        return
    end
    CF.BlockLayoutLocal(host)
    local left, bottom, top = CF.ReadNumber(host:GetLeft()), CF.ReadNumber(host:GetBottom()), CF.ReadNumber(host:GetTop())
    local s = CF.ReadNumber(host:GetScale(), 1)
    if not IsFiniteNumber(s) or s <= 0 then
        s = 1
    end
    if IsFiniteNumber(left) and IsFiniteNumber(bottom) and IsFiniteNumber(top) then
        local span = COLLAPSED_H * s
        db.headerLeft = CF.ToParentCoord(host, left)
        if self.growUp then
            db.headerBottom = CF.ToParentCoord(host, bottom)
            db.headerTop = db.headerBottom + span
        else
            db.headerTop = CF.ToParentCoord(host, top)
            db.headerBottom = db.headerTop - span
        end
        local growAfter = self:ResolveGrowUp()
        local pixel = CF.ParentPixel()
        local savePt = growAfter and "BOTTOMLEFT" or "TOPLEFT"
        local saveX = CF.SnapToPixel(db.headerLeft, pixel) / s
        local saveY = CF.SnapToPixel(growAfter and db.headerBottom or db.headerTop, pixel) / s
        db.pos = {
            point = savePt,
            relativePoint = "BOTTOMLEFT",
            x = saveX,
            y = saveY,
        }
    elseif type(anchorPoint) == "string" and IsFiniteNumber(anchorX) and IsFiniteNumber(anchorY) then
        db.headerLeft, db.headerBottom, db.headerTop = nil, nil, nil
        db.pos = {
            point = anchorPoint,
            relativePoint = type(anchorRelPoint) == "string" and anchorRelPoint or anchorPoint,
            x = anchorX,
            y = anchorY,
        }
    else
        return
    end
    -- Write normalized UIParent coordinates to XiusMarksBarDB, XiusUIDB.marks, active profile, and XiusCore Movers.
    CF.MirrorPosition(db)
    local core = _G.XiusCore
    if core and core.Movers and core.Movers.SyncSavedPosition then
        core.Movers:SyncSavedPosition("Marks", db.pos.point, db.pos.relativePoint, db.pos.x, db.pos.y)
    end
end

function XMB:OnMoverSaved(_, point, relativePoint, x, y)
    if not self.host or not self.db then
        return
    end
    CF.BlockLayoutLocal(self.host)
    self:SavePosition(point, relativePoint, x, y)
    if not CF.CombatLocked() then
        self.positionDirty = true
        self:Layout()
    else
        self.positionDirty = true
        CF.QueueBarRefresh()
    end
end

function XMB:PlaceHeader(btn, x, h)
    btn:ClearAllPoints()
    local y = PAD + floor((HEADER_H - h) / 2)
    if self.growUp then
        btn:SetPoint("BOTTOMLEFT", self.host, "BOTTOMLEFT", x, y)
    else
        btn:SetPoint("TOPLEFT", self.host, "TOPLEFT", x, -y)
    end
end

function CF.SyncMarkWatchEvents()
    local host = XMB.host
    local want = XMB.uiReady
        and host
        and CF.FrameShown(host)
        and XMB.lastShowT
        and true
        or false
    if want == S.markWatchOn then
        return
    end
    S.markWatchOn = want
    local frame = S.eventFrame
    if not frame then
        return
    end
    if want then
        frame:RegisterEvent("PLAYER_TARGET_CHANGED")
        frame:RegisterEvent("RAID_TARGET_UPDATE")
    else
        frame:UnregisterEvent("PLAYER_TARGET_CHANGED")
        frame:UnregisterEvent("RAID_TARGET_UPDATE")
    end
end

-- Safe in and out of combat: it only reads frame visibility and repaints textures / db flags.
-- The real frame state is the source of truth, because the secure [Flag] snippet can open or
-- close the world drawer during lockdown without any addon code running first.
function XMB:UpdateActive()
    local showT = CF.FrameShown(self.targetRow)
    local showW = CF.FrameShown(self.worldRow)
    local showP = CF.FrameShown(self.pingRow)
    self.showTargetRow = showT
    self.showWorldRow = showW
    self.showPingRow = showP
    if showT == self.lastShowT and showW == self.lastShowW and showP == self.lastShowP then
        CF.SyncMarkWatchEvents()
        return
    end
    self.lastShowT = showT
    self.lastShowW = showW
    self.lastShowP = showP
    if self.star then
        self.star.isOn = showT
        self.star.paintState = nil
        CF.PaintButton(self.star)
    end
    if self.flag then
        self.flag.isOn = showW
        self.flag.paintState = nil
        CF.PaintButton(self.flag)
    end
    if self.ping then
        self.ping.isOn = showP
        self.ping.paintState = nil
        CF.PaintButton(self.ping)
    end
    if self.db then
        self.db.showTarget = showT
        self.db.showWorld = showW
        self.db.showPing = showP
    end
    if showT and self.RefreshTargetMarks then
        self.activeTargetMark = -1
        self:RefreshTargetMarks()
    end
    CF.SyncMarkWatchEvents()
end

-- Drawers share one slot against the header; only one is ever open. Laid out out of combat so
-- opening or closing one in combat never needs a layout call.
function CF.PrepareDrawer(row, buttons, kind, growUp)
    local host = XMB.host
    if kind == true then
        kind = "world"
    elseif kind == false or kind == nil then
        kind = "target"
    end
    CF.PresentDrawer(row, buttons, kind)
    local width = CF.PackRow(XMB, row, buttons, kind)
    if kind == "world" then
        XMB.worldRowWidth = width
    elseif kind == "ping" then
        XMB.pingRowWidth = width
    else
        XMB.targetRowWidth = width
    end
    local yGap = C.DRAWER_GAP or 2
    row:ClearAllPoints()
    if growUp then
        row:SetPoint("BOTTOMLEFT", host, "TOPLEFT", 0, yGap)
    else
        row:SetPoint("TOPLEFT", host, "BOTTOMLEFT", 0, -yGap)
    end
    return row.xmbShownCount or 0
end

function XMB:UpdateDrawer()
    local host, db = self.host, self.db
    if not host or not self.targetRow or not self.worldRow or not self.pingRow then
        return
    end
    if CF.CombatLocked() then
        CF.QueueBarRefresh()
        return
    end
    local canT = (not db or db.enableTargetMarks ~= false)
    local canW = (not db or db.enableWorldMarks ~= false)
    local canP = (not db or db.enablePings ~= false)
    local showT = (self.showTargetRow == true) and canT
    local showW = (self.showWorldRow == true) and canW
    local showP = (self.showPingRow == true) and canP
    if showT and showW then
        showW = false
    end
    if showT and showP then
        showP = false
    end
    if showW and showP then
        showP = false
    end
    local growUp = self:ResolveGrowUp()
    self.growUp = growUp

    -- Visibility hooks stay quiet while this function rewrites the rows.
    S.drawerBusy = true
    local countT = CF.PrepareDrawer(self.targetRow, self.targetButtons, "target", growUp)
    local countW = CF.PrepareDrawer(self.worldRow, self.worldButtons, "world", growUp)
    local countP = CF.PrepareDrawer(self.pingRow, self.pingButtons, "ping", growUp)
    if countT <= 0 then
        showT = false
    end
    if countW <= 0 then
        showW = false
    end
    if countP <= 0 then
        showP = false
    end
    if not showT then
        self.targetRow:Hide()
    end
    if not showW then
        self.worldRow:Hide()
    end
    if not showP then
        self.pingRow:Hide()
    end
    if showT then
        self.targetRow:Show()
    end
    if showW then
        self.worldRow:Show()
    end
    if showP then
        self.pingRow:Show()
    end
    S.drawerBusy = nil

    self.showTargetRow = showT
    self.showWorldRow = showW
    self.showPingRow = showP
    self:UpdateActive()
end

-- Hooked on both drawers (OnShow / OnHide) so the gold highlights follow the real frame state,
-- including changes made by the secure [Flag] snippet.
function CF.OnDrawerVisibility()
    if S.drawerBusy or not XMB.uiReady then
        return
    end
    XMB:UpdateActive()
end

-- Opens or closes the Raid Marks drawer outside combat; in combat the secure [Star] snippet handles it.
function CF.SetTargetDrawer(show)
    local row = XMB.targetRow
    if not row or not XMB.worldRow or not XMB.pingRow then
        return
    end
    local db = XMB.db
    if show and db and db.enableTargetMarks == false then
        show = false
    end
    if CF.CombatLocked() then
        XMB:DeferCombat("xmb-drawer-sync", function()
            CF.SetTargetDrawer(show)
        end)
        return
    end
    XMB.showTargetRow = show and true or false
    if show then
        XMB.showWorldRow = false
        XMB.showPingRow = false
    end
    XMB:UpdateDrawer()
end

-- Runs after the secure click on [Star]. Restricted _onclick has already toggled targetRow and closed siblings.
function CF.OnStarPostClick(_, button, down)
    if down then
        return
    end
    if button == "RightButton" then
        XMB:OpenOptions()
        return
    end
    if button ~= "LeftButton" then
        return
    end
    if not XMB.drawersArmed and not CF.CombatLocked() then
        XMB.showTargetRow = not CF.FrameShown(XMB.targetRow)
        XMB.showWorldRow = false
        XMB.showPingRow = false
        XMB:UpdateDrawer()
        return
    end
    XMB:UpdateActive()
end

-- Runs after the secure click on [Flag]. Restricted _onclick has already toggled worldRow and closed siblings.
function CF.OnFlagPostClick(_, button, down)
    if down then
        return
    end
    if button == "RightButton" then
        XMB:OpenOptions()
        return
    end
    if button ~= "LeftButton" then
        return
    end
    if not XMB.drawersArmed and not CF.CombatLocked() then
        XMB.showWorldRow = not CF.FrameShown(XMB.worldRow)
        XMB.showTargetRow = false
        XMB.showPingRow = false
        XMB:UpdateDrawer()
        return
    end
    XMB:UpdateActive()
end

-- Runs after the secure click on [Ping]. Restricted _onclick has already toggled pingRow and closed siblings.
function CF.OnPingPostClick(_, button, down)
    if down then
        return
    end
    if button == "RightButton" then
        XMB:OpenOptions()
        return
    end
    if button ~= "LeftButton" then
        return
    end
    -- Cancel an armed place-mode catcher whenever the ping header is clicked.
    local placer = CF.pingPlacer
    if placer and placer.IsShown and placer:IsShown() and not CF.CombatLocked() then
        placer:SetAttribute("xmbSkip", 0)
        placer:Hide()
    end
    if not XMB.drawersArmed and not CF.CombatLocked() then
        XMB.showPingRow = not CF.FrameShown(XMB.pingRow)
        XMB.showTargetRow = false
        XMB.showWorldRow = false
        XMB:UpdateDrawer()
        return
    end
    XMB:UpdateActive()
end

-- Restricted snippets: Blizzard's secure environment shows and hides protected drawers,
-- so [Flag], [Star], and [Ping] toggle and switch cleanly during InCombatLockdown().
CF.FLAG_SNIPPET = [[
if down or button ~= "LeftButton" then
  return
end
local world = self:GetFrameRef("world")
local target = self:GetFrameRef("target")
local ping = self:GetFrameRef("ping")
if not world then
  return
end
if world:IsShown() then
  world:Hide()
else
  if target and target:IsShown() then
    target:Hide()
  end
  if ping and ping:IsShown() then
    ping:Hide()
  end
  world:Show()
end
]]

CF.STAR_SNIPPET = [[
if down or button ~= "LeftButton" then
  return
end
local target = self:GetFrameRef("target")
local world = self:GetFrameRef("world")
local ping = self:GetFrameRef("ping")
if not target then
  return
end
if target:IsShown() then
  target:Hide()
else
  if world and world:IsShown() then
    world:Hide()
  end
  if ping and ping:IsShown() then
    ping:Hide()
  end
  target:Show()
end
]]

CF.PING_SNIPPET = [[
if down or button ~= "LeftButton" then
  return
end
local ping = self:GetFrameRef("ping")
local world = self:GetFrameRef("world")
local target = self:GetFrameRef("target")
if not ping then
  return
end
if ping:IsShown() then
  ping:Hide()
else
  if world and world:IsShown() then
    world:Hide()
  end
  if target and target:IsShown() then
    target:Hide()
  end
  ping:Show()
end
]]

-- Out-of-combat arming pass for the secure drawer toggles (frame refs + restricted _onclick snippets).
function CF.ArmDrawerHandlers(flag, star, ping, targetRow, worldRow, pingRow)
    if not flag or not star or not ping or not targetRow or not worldRow or not pingRow then
        return
    end
    if CF.CombatLocked() then
        XMB:DeferCombat("xmb-arm-drawers", function()
            CF.ArmDrawerHandlers(flag, star, ping, targetRow, worldRow, pingRow)
        end)
        return
    end
    local ok = pcall(function()
        CF.SetFrameRef(flag, "world", worldRow)
        CF.SetFrameRef(flag, "target", targetRow)
        CF.SetFrameRef(flag, "ping", pingRow)
        flag:SetAttribute("_onclick", CF.FLAG_SNIPPET)
        CF.SetFrameRef(star, "target", targetRow)
        CF.SetFrameRef(star, "world", worldRow)
        CF.SetFrameRef(star, "ping", pingRow)
        star:SetAttribute("_onclick", CF.STAR_SNIPPET)
        CF.SetFrameRef(ping, "ping", pingRow)
        CF.SetFrameRef(ping, "world", worldRow)
        CF.SetFrameRef(ping, "target", targetRow)
        ping:SetAttribute("_onclick", CF.PING_SNIPPET)
    end)
    XMB.drawersArmed = ok and true or false
    XMB.worldToggleArmed = XMB.drawersArmed
end

function XMB:ToggleDrawer(which)
    if not self.host or not self.targetRow or not self.worldRow or not self.pingRow then
        return
    end
    if CF.CombatLocked() then
        XMB:DeferCombat("xmb-drawer-sync", function()
            XMB:ToggleDrawer(which)
        end)
        return
    end
    if which == "target" then
        CF.SetTargetDrawer(not CF.FrameShown(self.targetRow))
    elseif which == "world" then
        self.showTargetRow = false
        self.showPingRow = false
        self.showWorldRow = not CF.FrameShown(self.worldRow)
        self:UpdateDrawer()
    elseif which == "ping" then
        self.showTargetRow = false
        self.showWorldRow = false
        self.showPingRow = not CF.FrameShown(self.pingRow)
        self:UpdateDrawer()
    else
        self.showTargetRow = false
        self.showWorldRow = false
        self.showPingRow = false
        self:UpdateDrawer()
    end
end
function XMB:RefreshTargetMarks()
    if not self.lastShowT or not self.targetButtons or not CF.FrameShown(self.host) then
        return
    end
    local markIndex = 0
    if type(GetRaidTargetIndex) == "function" then
        local ok, value = pcall(GetRaidTargetIndex, "target")
        -- Secret/nil mark indices must never enter arithmetic.
        if ok and canaccessvalue(value) and IsFiniteNumber(value) and value > 0 and value <= 8 then
            markIndex = value
        end
    end
    if markIndex == self.activeTargetMark then
        return
    end
    self.activeTargetMark = markIndex
    for i = 1, 8 do
        local btn = self.targetButtons[i]
        if btn then
            local on = (i == markIndex)
            if btn.isOn ~= on then
                btn.isOn = on
                btn.paintState = nil
                CF.PaintButton(btn)
            end
        end
    end
end

function XMB:UpdateGrip()
    local grip = self.grip
    if not grip then
        return
    end
    local locked = (self.db and self.db.isLocked) and true or false
    if grip.paintLocked == locked then
        return
    end
    grip.paintLocked = locked
    local c = locked and COLOR.gripLocked or COLOR.grip
    grip.b1:SetColorTexture(c[1], c[2], c[3], c[4])
    grip.b2:SetColorTexture(c[1], c[2], c[3], c[4])
end

function CF.RunQueuedLayout()
    S.layoutQueued = false
    if not XMB.host then
        return
    end
    if CF.CombatLocked() then
        CF.QueueBarRefresh()
        return
    end
    XMB:Layout()
end

-- Stable timer callback (pre-allocated; never pass a bare nil name to C_Timer.After).
function CF.OnLayoutTimer()
    CF.RunQueuedLayout()
end

function XMB:RequestLayout()
    if S.layoutQueued then
        return
    end
    S.layoutQueued = true
    local callback = CF.OnLayoutTimer
    if C_Timer and C_Timer.After and type(callback) == "function" then
        C_Timer.After(0, callback)
    elseif type(CF.RunQueuedLayout) == "function" then
        CF.RunQueuedLayout()
    end
end

function CF.PackRow(self, row, buttons, kind)
    local shown = 0
    local xOff = PAD
    if row and buttons then
        local function place(btn)
            if btn and btn.IsShown and btn:IsShown() then
                shown = shown + 1
                btn:ClearAllPoints()
                btn:SetPoint("LEFT", row, "LEFT", xOff, 0)
                xOff = xOff + C.MARK + GAP
            end
        end

        -- Target and world drawers share MARK_BAR_ORDER (Skull → Star); Clear stays last.
        if (kind == "target" or kind == "world") and MARK_BAR_ORDER then
            local byIcon = (kind == "world") and WORLD_MARK_BY_ICON or nil
            for oi = 1, #MARK_BAR_ORDER do
                local iconIndex = MARK_BAR_ORDER[oi]
                local id = iconIndex
                if byIcon then
                    id = byIcon[iconIndex] or iconIndex
                end
                place(buttons[id])
            end
            place(buttons[9])
        else
            for i = 1, #buttons do
                place(buttons[i])
            end
        end
    end
    local strip = 0
    if shown > 0 then
        strip = (xOff - PAD) - GAP
    end
    local totalW = strip > 0 and (PAD + strip + PAD) or (self.headerWidth or (PAD + PAD))
    local totalH = PAD + C.MARK + PAD
    if row then
        row.xmbShownCount = shown
        row:SetSize(totalW, totalH)
    end
    return totalW
end

function XMB:Layout()
    if CF.CombatLocked() then
        CF.QueueBarRefresh()
        return
    end
    local host, db = self.host, self.db
    if not host or not db or not self.pulls or not self.ready or not self.role or not self.grip or not self.flag or not self.star or not self.ping then
        return
    end

    local growUp = self:ResolveGrowUp()
    local growChanged = (self.growUp ~= growUp)
    self.growUp = growUp

    local targetRowSig = 0
    local bitVal = 1
    for i = 1, 8 do
        if db[TARGET_MARK_KEYS[i]] ~= false then
            targetRowSig = targetRowSig + bitVal
        end
        bitVal = bitVal * 2
    end
    if db.showTargetClear ~= false then
        targetRowSig = targetRowSig + bitVal
    end

    local worldRowSig = 0
    bitVal = 1
    for i = 1, 8 do
        if db[WORLD_MARK_KEYS[i]] ~= false then
            worldRowSig = worldRowSig + bitVal
        end
        bitVal = bitVal * 2
    end
    if db.showWorldClear ~= false then
        worldRowSig = worldRowSig + bitVal
    end

    local pingRowSig = 0
    bitVal = 1
    if PING_TYPES then
        for i = 1, #PING_TYPES do
            local spec = PING_TYPES[i]
            if spec and db[spec.key] ~= false then
                pingRowSig = pingRowSig + bitVal
            end
            bitVal = bitVal * 2
        end
    end

    local showFlag = (db.enableWorldMarks ~= false) and (worldRowSig > 0)
    local showStar = (db.enableTargetMarks ~= false) and (targetRowSig > 0)
    local showPing = (db.enablePings ~= false) and (pingRowSig > 0)

    local defaultPull = db.showCountdown ~= false
    local pull5 = (db.showPull5 == nil and defaultPull) or (db.showPull5 and true or false)
    local pull10 = (db.showPull10 == nil and defaultPull) or (db.showPull10 and true or false)
    local pull20 = (db.showPull20 == nil and defaultPull) or (db.showPull20 and true or false)

    local headerSig = (growUp and 1 or 0)
        + (pull5 and 2 or 0)
        + (pull10 and 4 or 0)
        + (pull20 and 8 or 0)
        + (db.showReady and 16 or 0)
        + (db.showRole and 32 or 0)
        + (showStar and 64 or 0)
        + (showFlag and 128 or 0)
        + (showPing and 256 or 0)

    local headerChanged = headerSig ~= self.headerSig
    if headerChanged then
        if self.showTargetRow and not showStar then
            self.showTargetRow = false
        end
        if self.showWorldRow and not showFlag then
            self.showWorldRow = false
        end
        if self.showPingRow and not showPing then
            self.showPingRow = false
        end

        self.flag:SetShown(showFlag)
        self.star:SetShown(showStar)
        if self.ping then
            self.ping:SetShown(showPing)
        end

        -- Header order: target symbols (star), world flag, then ping.
        local x = PAD
        local placedMark = false
        if showStar then
            self:PlaceHeader(self.star, x, BTN)
            x = x + BTN
            placedMark = true
        end
        if showFlag then
            if placedMark then
                x = x + GAP
            end
            self:PlaceHeader(self.flag, x, BTN)
            x = x + BTN
            placedMark = true
        end
        if showPing and self.ping then
            if placedMark then
                x = x + GAP
            end
            self:PlaceHeader(self.ping, x, BTN)
            x = x + BTN
            placedMark = true
        end

        local anyUtil = pull5 or pull10 or pull20 or db.showReady or db.showRole
        if anyUtil and placedMark then
            x = x + GROUP_GAP
        end

        local placed = false
        for i = 1, #self.pulls do
            local btn = self.pulls[i]
            local sec = btn.seconds or PULL_TIMES[i]
            local on = (sec == 5 and pull5) or (sec == 10 and pull10) or (sec == 20 and pull20)
            btn:SetShown(on and true or false)
            if on then
                if placed then
                    x = x + GAP
                end
                self:PlaceHeader(btn, x, BTN)
                x = x + NUM_W
                placed = true
            end
        end

        if self.breakBtn then
            local showBreak = (pull5 or pull10 or pull20) and true or false
            self.breakBtn:SetShown(showBreak)
            if showBreak then
                if placed then
                    x = x + GAP
                end
                self:PlaceHeader(self.breakBtn, x, BTN)
                x = x + RC_W
                placed = true
            end
        end

        self.ready:SetShown(db.showReady and true or false)
        if db.showReady then
            if placed then
                x = x + GAP
            end
            self:PlaceHeader(self.ready, x, BTN)
            x = x + RC_W
            placed = true
        end

        self.role:SetShown(db.showRole and true or false)
        if db.showRole then
            if placed then
                x = x + GAP
            end
            self:PlaceHeader(self.role, x, BTN)
            x = x + ROLE_W
        end

        x = x + GAP
        self:PlaceHeader(self.grip, x, HEADER_H)
        x = x + GRIP_W

        self.headerWidth = x + PAD
        self.headerSig = headerSig
    end

    if targetRowSig ~= self.targetRowSig or headerChanged then
        if self.targetButtons and targetRowSig ~= self.targetRowSig then
            for i = 1, 8 do
                local btn = self.targetButtons[i]
                if btn then
                    btn:SetShown(db[TARGET_MARK_KEYS[i]] ~= false)
                end
            end
            local clearBtn = self.targetButtons[9]
            if clearBtn then
                clearBtn:SetShown(db.showTargetClear ~= false)
            end
        end
        self.targetRowSig = targetRowSig
        self.targetRowWidth = CF.PackRow(self, self.targetRow, self.targetButtons, "target")
    end

    if worldRowSig ~= self.worldRowSig or headerChanged then
        if self.worldButtons and worldRowSig ~= self.worldRowSig then
            for i = 1, 8 do
                local btn = self.worldButtons[i]
                if btn then
                    btn:SetShown(db[WORLD_MARK_KEYS[i]] ~= false)
                end
            end
            local clearBtn = self.worldButtons[9]
            if clearBtn then
                clearBtn:SetShown(db.showWorldClear ~= false)
            end
        end
        self.worldRowSig = worldRowSig
        self.worldRowWidth = CF.PackRow(self, self.worldRow, self.worldButtons, "world")
    end

    if pingRowSig ~= self.pingRowSig or headerChanged then
        if self.pingButtons and PING_TYPES and pingRowSig ~= self.pingRowSig then
            for i = 1, #PING_TYPES do
                local btn = self.pingButtons[i]
                local spec = PING_TYPES[i]
                if btn and spec then
                    btn:SetShown(db[spec.key] ~= false)
                end
            end
        end
        self.pingRowSig = pingRowSig
        self.pingRowWidth = CF.PackRow(self, self.pingRow, self.pingButtons)
    end

    local width = self.headerWidth or (PAD + ROW_W + PAD)
    if not IsFiniteNumber(width) or width < PAD + BTN + PAD then
        width = PAD + ROW_W + PAD
    end
    local height = COLLAPSED_H
    local curW, curH = CF.ReadNumber(host:GetWidth()), CF.ReadNumber(host:GetHeight())
    if curW ~= width or curH ~= height then
        host:SetSize(width, height)
    end

    if self.positionDirty or growChanged or not self.positionApplied then
        self:RestorePosition()
    end

    self:UpdateGrip()
    self:UpdateDrawer()
end

function XMB:ApplyScale()
    if not self.host then
        return
    end
    if CF.CombatLocked() then
        CF.QueueBarRefresh()
        return
    end
    local scale = (self.db and self.db.scale) or 1
    if not IsFiniteNumber(scale) or scale < 0.6 or scale > 1.6 then
        scale = 1
    end
    local current = CF.ReadNumber(self.host:GetScale(), nil)
    if current and abs(current - scale) < 0.001 then
        return
    end
    self.host:SetScale(scale)
    if self.positionApplied then
        self:RestorePosition()
    end
end

function CF.SafeGroupFlag(fn, ...)
    if type(fn) ~= "function" then
        return false
    end
    local ok, value = pcall(fn, ...)
    if not ok or IsSecret(value) then
        return nil
    end
    return value == true
end

function CF.SafeInInstance()
    if type(IsInInstance) ~= "function" then
        return false
    end
    local ok, inInstance, instanceType = pcall(IsInInstance)
    if not ok or IsSecret(inInstance) or IsSecret(instanceType) then
        return nil
    end
    if inInstance ~= true then
        return false
    end
    if type(instanceType) == "string" and instanceType ~= "" and instanceType ~= "none" then
        return true
    end
    if instanceType == nil then
        return true
    end
    return false
end

function CF.KnownLeader()
    local lead = CF.SafeGroupFlag(UnitIsGroupLeader, "player")
    if lead == true then
        return true
    end
    local assist = CF.SafeGroupFlag(UnitIsGroupAssistant, "player")
    if assist == true then
        return true
    end
    if lead == nil or assist == nil then
        return nil
    end
    return false
end

function CF.ShouldShowForGroupRule(db)
    if not db or db.enabled == false then
        return false
    end
    local mode = db.visibility
    if mode ~= "group" and mode ~= "leader" then
        mode = db.onlyInGroup and "group" or "always"
    end
    if mode == "always" then
        return true
    end
    if mode == "leader" then
        local leader = CF.KnownLeader()
        return leader ~= false
    end
    if _G.XiusCore and _G.XiusCore.UseService then
        local rb = XMB.rosterBus
        if rb == nil then
            rb = _G.XiusCore:UseService("RosterBus") or false
            XMB.rosterBus = rb
        end
        if rb and rb.IsInGroup and rb:IsInGroup() then
            return true
        end
    end
    local inGroup = CF.SafeGroupFlag(IsInGroup)
    if inGroup == true then
        return true
    end
    local inRaid = CF.SafeGroupFlag(IsInRaid)
    if inRaid == true then
        return true
    end
    local inInstance = CF.SafeInInstance()
    if inInstance == true then
        return true
    end
    if inGroup == nil or inRaid == nil or inInstance == nil then
        return true
    end
    return false
end

-- Strata, clamp, and alpha are plain frame state; Show is the only call WoW blocks in lockdown.
function CF.ApplyHostLook(host)
    if host:GetFrameStrata() ~= C.STRATA then
        host:SetFrameStrata(C.STRATA)
    end
    host:SetClampedToScreen(true)
    if CF.ReadNumber(host:GetAlpha(), 1) < 1 then
        host:SetAlpha(1)
    end
end

function XMB:ApplyVisibility()
    local host = self.host
    if not host then
        -- Only reachable before CreateUI finishes; CreateUI ends by calling ApplyVisibility.
        return
    end
    if CF.CombatLocked() then
        CF.QueueBarRefresh()
        return
    end
    local show = CF.ShouldShowForGroupRule(self.db)
    if self.appliedShown == show and CF.FrameShown(host) == show then
        return
    end
    self.appliedShown = show
    if not show then
        host:Hide()
        CF.SyncMarkWatchEvents()
        return
    end
    CF.ApplyHostLook(host)
    CF.BlockLayoutLocal(host)
    if not self.positionApplied or self.positionDirty then
        self:RestorePosition()
    end
    host:Show()
    -- Drop the layout caches so Layout re-runs SetShown/Show on every enabled button.
    self.headerSig, self.targetRowSig, self.worldRowSig, self.pingRowSig = nil, nil, nil, nil
    self:Layout()
    CF.SyncMarkWatchEvents()
end

function CF.RunQueuedVisibility()
    S.visibilityQueued = false
    if XMB.host then
        XMB:ApplyVisibility()
    end
end

function CF.OnVisibilityTimer()
    CF.RunQueuedVisibility()
end

function XMB:RequestVisibility()
    local db = self.db
    if not self.host or not db then
        return
    end
    local mode = db.visibility
    if mode ~= "group" and mode ~= "leader" and not db.onlyInGroup then
        local want = db.enabled ~= false
        if self.appliedShown == want then
            return
        end
    end
    if S.visibilityQueued then
        return
    end
    S.visibilityQueued = true
    local callback = CF.OnVisibilityTimer
    if C_Timer and C_Timer.After and type(callback) == "function" then
        C_Timer.After(0, callback)
    elseif type(CF.RunQueuedVisibility) == "function" then
        CF.RunQueuedVisibility()
    end
end

function XMB:ApplySettings()
    if self.SyncProfileDB then
        self:SyncProfileDB()
    end
    if self.ApplyFlywheelSettings then
        self:ApplyFlywheelSettings()
    end
    if not self.host then
        return
    end
    if self.db and not self.db.showTooltips then
        CF.HideTip()
    end
    self:UpdateGrip()
    self.positionDirty = true
    if CF.CombatLocked() then
        self.appliedShown = nil
        CF.QueueBarRefresh()
        if S.loginSettled then
            self:Print("Saved. The bar will update when combat ends.")
        end
        return
    end
    self:ApplyScale()
    self:ApplyVisibility()
    self:Layout()
end

function XMB:SetRows(showTarget, showWorld, showPing)
    if not self.host then
        return
    end
    if CF.CombatLocked() then
        XMB:DeferCombat("xmb-set-rows", function()
            XMB:SetRows(showTarget, showWorld, showPing)
        end)
        return
    end
    self.showTargetRow = showTarget and true or false
    self.showWorldRow = showWorld and true or false
    self.showPingRow = showPing and true or false
    self:UpdateDrawer()
end

-- Login opens the drawer chosen in settings (target marks by default), not the last drawer used.
function CF.LoginBarChoice(db)
    local choice = db and db.loginBar
    if choice == "world" or choice == "ping" or choice == "none" then
        return choice
    end
    return "marks"
end

function XMB:ApplyLoginBar()
    local db = self.db
    local choice = CF.LoginBarChoice(db)
    if db then
        db.loginBar = choice
    end
    local showT = choice == "marks" and (not db or db.enableTargetMarks ~= false)
    local showW = choice == "world" and (not db or db.enableWorldMarks ~= false)
    local showP = choice == "ping" and (not db or db.enablePings ~= false)
    self.showTargetRow = showT and true or false
    self.showWorldRow = showW and true or false
    self.showPingRow = showP and true or false
    if not self.host then
        return
    end
    self:SetRows(self.showTargetRow, self.showWorldRow, self.showPingRow)
end

function XMB:ResetPosition()
    if not self.db or not self.host then
        return false
    end
    if CF.CombatLocked() then
        self:Print("Leave combat to reset the position.")
        return false
    end
    local s = CF.ReadNumber(self.host:GetScale(), 1)
    if not IsFiniteNumber(s) or s <= 0 then
        s = 1
    end
    self.db.headerLeft, self.db.headerBottom, self.db.headerTop = nil, nil, nil
    self.db.pos = {
        point = "CENTER",
        relativePoint = "CENTER",
        x = C.DEFAULT_X / s,
        y = C.DEFAULT_Y / s,
    }
    CF.BlockLayoutLocal(self.host)
    CF.MirrorPosition(self.db)
    local core = _G.XiusCore
    if core and core.Movers and core.Movers.SyncSavedPosition then
        core.Movers:SyncSavedPosition("Marks", "CENTER", "CENTER", self.db.pos.x, self.db.pos.y)
    end
    self.positionDirty = true
    self:Layout()
    self:Print("Bar re-centered on screen.")
    return true
end

function CF.Call(frame, method)
    local fn = frame and frame[method]
    if type(fn) ~= "function" then
        return nil
    end
    local ok, a, b, c, d = pcall(fn, frame)
    if not ok then
        return nil
    end
    return a, b, c, d
end

function CF.Num(value)
    if not IsFiniteNumber(value) then
        return "nil"
    end
    return format("%.1f", value)
end

-- Raw frame state straight from the WoW API, so visibility is verifiable in chat.
function CF.ReportStatus()
    local host, db = XMB.host, XMB.db
    if not host then
        XMB:Print("XiusMarksBarFrame does not exist (build failed). See the error printed at login.")
        return
    end
    local w, h = CF.Call(host, "GetSize")
    local l, b, rw, rh = CF.Call(host, "GetRect")
    XMB:Print(format("IsShown()=%s  IsVisible()=%s  GetEffectiveAlpha()=%s  GetFrameStrata()=%s  level=%s",
        tostring(CF.Call(host, "IsShown")),
        tostring(CF.Call(host, "IsVisible")),
        CF.Num(CF.Call(host, "GetEffectiveAlpha")),
        tostring(CF.Call(host, "GetFrameStrata")),
        tostring(CF.Call(host, "GetFrameLevel"))))
    XMB:Print(format("GetSize()=%s x %s  GetRect()=left %s, bottom %s, %s x %s  scale=%s",
        CF.Num(w), CF.Num(h), CF.Num(l), CF.Num(b), CF.Num(rw), CF.Num(rh),
        CF.Num(CF.Call(host, "GetEffectiveScale"))))
    local uiW, uiH = CF.UISize()
    XMB:Print(format("UIParent %s x %s (shown=%s)  enabled=%s  visibility=%s  combat lockdown=%s",
        CF.Num(uiW), CF.Num(uiH), tostring(CF.Call(UIParent, "IsShown")),
        tostring(db and db.enabled), tostring(db and db.visibility), tostring(CF.CombatLocked())))
end

-- /xmarks show: enable the bar, make it visible solo, build it if needed, and report where it is.
function XMB:ForceShow()
    if not self.db then
        self:InitDB()
    end
    local db = self.db
    db.enabled = true
    if db.visibility ~= "always" or db.onlyInGroup then
        db.visibility = "always"
        db.onlyInGroup = false
        self:Print("Visibility set to Always.")
    end
    local Lib = _G.XiusCoreSettingsLib
    if Lib and type(Lib.RefreshPage) == "function" then
        pcall(Lib.RefreshPage, Lib)
    end
    self.appliedShown = nil
    self.positionDirty = true
    if not (self.host and self.uiReady) and CF.CreateBar() ~= "ready" then
        CF.ReportStatus()
        return
    end
    if CF.CombatLocked() then
        CF.QueueBarRefresh()
        self:Print("Combat lockdown is active, and WoW refuses to show secure frames until it ends. The bar shows then.")
        CF.ReportStatus()
        return
    end
    self:ApplyScale()
    self:ApplyVisibility()
    CF.ReportStatus()
end

function XMB:StartMove()
    if not self.host then
        return
    end
    if self.db and self.db.isLocked then
        return
    end
    if CF.CombatLocked() then
        self:Print("You can't move the bar in combat.")
        return
    end
    self.moving = true
    self.host:StartMoving()
    local core = _G.XiusCore
    if core and core.framesUnlocked and core.Movers and core.Movers.BeginDragKey then
        core.Movers:BeginDragKey("Marks")
    end
end

function XMB:StopMove()
    if not self.host or not self.moving then
        return
    end
    if _G.XiusCore.Mover:Defer("MarksStop", function() self:StopMove() end) then return end
    self.moving = false
    local host = self.host
    pcall(host.StopMovingOrSizing, host)
    CF.BlockLayoutLocal(host)
    CF.HideTip()
    local core = _G.XiusCore
    if core and core.framesUnlocked and core.Movers and core.Movers.EndDragKey then
        core.Movers:EndDragKey("Marks")
    end
    self:SavePosition()
    self.positionDirty = true
    if CF.CombatLocked() then
        CF.QueueBarRefresh()
        return
    end
    self:Layout()
end

function CF.OnRightClickOpenOptions(_, button)
    if S.inRightClickHook or button ~= "RightButton" then
        return
    end
    S.inRightClickHook = true
    pcall(function()
        XMB:OpenOptions()
    end)
    S.inRightClickHook = false
end

function XMB:CreateUI()
    if self.uiReady and self.host then
        return
    end

    -- Secure attribute writes collected here run at the end of the build (or after lockdown).
    local arm = {}

    -- Reuse a named frame from a prior failed attempt; never show until buttons are ready.
    local host = _G.XiusMarksBarFrame
    if host and host.xmbBuilt then
        self.host = host
        self.uiReady = true
        self.barFailed = nil
        self:ApplyLoginBar()
        self:ApplyScale()
        self:Layout()
        self:ApplyVisibility()
        return
    end
    if not host then
        local tpl = BackdropTemplateMixin and "SecureHandlerClickTemplate,BackdropTemplate" or "SecureHandlerClickTemplate"
        local okHost, f = pcall(CreateFrame, "Button", "XiusMarksBarFrame", UIParent, tpl)
        if okHost and f then
            host = f
        else
            local okSecure, sf = pcall(CreateFrame, "Button", "XiusMarksBarFrame", UIParent, "SecureHandlerClickTemplate")
            if okSecure and sf then
                host = sf
            else
                host = CreateFrame("Button", "XiusMarksBarFrame", UIParent)
            end
        end
    end
    host:Hide()
    host:SetSize(300, COLLAPSED_H)
    CF.BlockLayoutLocal(host)
    host:SetFrameStrata(C.STRATA)
    host:SetFrameLevel(20)
    host:SetClampedToScreen(true)
    host:SetAlpha(1)
    host:SetMovable(true)
    host:EnableMouse(true)
    host:RegisterForClicks("LeftButtonUp")
    host:RegisterForDrag("LeftButton")
    host:SetScript("OnDragStart", function()
        XMB:StartMove()
    end)
    host:SetScript("OnDragStop", function()
        XMB:StopMove()
    end)
    -- Shift + Double Left-Click on the bar chrome uses a restricted OnDoubleClick wrap when armed;
    -- insecure fallback applies only when unwrapped and outside combat lockdown.
    if not host.xmbFlywheelClickHooked then
        host:HookScript("OnMouseUp", function(_, button)
            if button ~= "LeftButton" or XMB.moving or host.xmbBarFlywheelWrapped or CF.CombatLocked() then
                return
            end
            if XMB.NoteFlywheelClick then
                XMB:NoteFlywheelClick("world")
            end
        end)
        host.xmbFlywheelClickHooked = true
    end
    -- self.host stays nil until every header/mark button is armed (avoids empty backdrop stall).

    CF.ApplyCardChrome(host)

    local headerLevel = (host:GetFrameLevel() or 20) + 4
    -- [Flag] is a secure click handler. Its restricted _onclick snippet (armed at load) toggles the
    -- protected world drawer, so the drawer opens and closes inside InCombatLockdown().
    -- Do not SetScript("OnClick") on it: that would replace the secure handler.
    local flag = CF.MakeButton(host, "XiusMB_Flag", "SecureHandlerClickTemplate")
    flag:SetFrameLevel(headerLevel)
    -- Flare icon = ground world markers (distinct from the ping callout icon).
    CF.AddIcon(flag, "Interface\\RaidFrame\\Raid-WorldPing", BTN - 4)
    if flag.icon and flag.icon.SetTexCoord then
        flag.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    end
    flag:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    if not flag.xmbDrawerHooked then
        flag:HookScript("PostClick", CF.OnFlagPostClick)
        flag.xmbDrawerHooked = true
    end
    CF.BindHover(flag, "World marks", "Click to open or close world markers. Right-click for options.")
    self.flag = flag

    -- [Star] opens the plain Raid Marks drawer from a non-secure PostClick. It is a secure handler
    -- only so a script wrap can close the protected world drawer first (works in combat).
    local star = CF.MakeButton(host, "XiusMB_Star", "SecureHandlerClickTemplate")
    star:SetFrameLevel(headerLevel)
    CF.AddIcon(star, "Interface\\TargetingFrame\\UI-RaidTargetingIcons", BTN - 4)
    CF.ApplyRaidIcon(star.icon, 1)
    star.icon:SetSize(BTN - 4, BTN - 4)
    star:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    if not star.xmbDrawerHooked then
        star:HookScript("PostClick", CF.OnStarPostClick)
        star.xmbDrawerHooked = true
    end
    CF.BindHover(star, "Target marks", "Click to open or close raid target marks. Right-click for options.")
    self.star = star

    -- [Ping] toggles the ping drawer. Uses Blizzard's Ping_Marker_Icon_NonThreat atlas with fallback.
    local ping = CF.MakeButton(host, "XiusMB_Ping", "SecureHandlerClickTemplate")
    ping:SetFrameLevel(headerLevel)
    CF.AddIcon(ping, "Interface\\GossipFrame\\ChatBubbleGossipIcon", BTN - 5)
    CF.ApplyPingAtlas(ping.icon, "Ping_Marker_Icon_NonThreat", "Interface\\GossipFrame\\ChatBubbleGossipIcon", 0.95, 0.78, 0.22)
    ping:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    if not ping.xmbDrawerHooked then
        ping:HookScript("PostClick", CF.OnPingPostClick)
        ping.xmbDrawerHooked = true
    end
    CF.BindHover(ping, "Pings", "Click to open or close group pings. Choose a type, then click the world to place. Right-click for options.")
    self.ping = ping

    -- Pull / ready / role: forever forbids DoCountdown / DoReadyCheck / InitiateRolePoll from addon
    -- Lua (ADDON_ACTION_FORBIDDEN UNKNOWN). Every click goes through a pre-armed secure macro.
    self.pulls = {}
    for i = 1, #PULL_TIMES do
        local sec = PULL_TIMES[i]
        local btn = CF.MakeButton(host, "XiusMB_Pull" .. sec, "SecureActionButtonTemplate", NUM_W)
        btn:SetFrameLevel(headerLevel)
        CF.AddLabel(btn, tostring(sec), COLOR.text)
        btn.seconds = sec
        arm[#arm + 1] = function()
            CF.ArmMacro(btn, "/countdown " .. sec, "/countdown 0")
        end
        if not btn.xmbPermHooked then
            btn:HookScript("PostClick", function(_, button, down)
                if not down then
                    if button == "LeftButton" then
                        XMB:NotifyGroupActionRequirement("Pull timers in a raid")
                        XMB:BroadcastTimer("pull", sec)
                    elseif button == "RightButton" then
                        XMB:BroadcastTimer("pull", 0)
                    end
                end
            end)
            btn.xmbPermHooked = true
        end
        CF.BindHover(btn, "Pull in " .. sec .. " seconds", "Left-click starts a countdown (synced to BigWigs/DBM). Right-click cancels.")
        self.pulls[#self.pulls + 1] = btn
    end

    local brk = CF.MakeButton(host, "XiusMB_Break", nil, RC_W)
    brk:SetFrameLevel(headerLevel)
    CF.AddLabel(brk, "BRK", COLOR.text)
    brk:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    brk:SetScript("OnClick", function(_, button)
        if button == "RightButton" then
            XMB:StartBreak(0)
        else
            XMB:StartBreak(5)
        end
    end)
    CF.BindHover(brk, "Break timer (5m)", "Left-click starts a 5-minute break timer (BigWigs/DBM). Right-click cancels. Use /xmarks break <min> for custom duration.")
    self.breakBtn = brk

    local ready = CF.MakeButton(host, "XiusMB_Ready", "SecureActionButtonTemplate", RC_W)
    ready:SetFrameLevel(headerLevel)
    CF.AddLabel(ready, "RC", COLOR.good)
    arm[#arm + 1] = function()
        CF.ArmMacro(ready, "/readycheck")
    end
    if not ready.xmbPermHooked then
        ready:HookScript("PostClick", function(_, button, down)
            if not down and button == "LeftButton" then
                XMB:NotifyGroupActionRequirement("Ready check")
            end
        end)
        ready.xmbPermHooked = true
    end
    CF.BindHover(ready, "Ready check", "Asks the group if they are ready. Leader or assistant only.")
    self.ready = ready

    local role = CF.MakeButton(host, "XiusMB_Role", "SecureActionButtonTemplate", ROLE_W)
    role:SetFrameLevel(headerLevel)
    CF.AddLabel(role, "R", COLOR.role)
    arm[#arm + 1] = function()
        CF.ArmMacro(role, "/rolecheck")
    end
    if not role.xmbPermHooked then
        role:HookScript("PostClick", function(_, button, down)
            if not down and button == "LeftButton" then
                XMB:NotifyGroupActionRequirement("Role check")
            end
        end)
        role.xmbPermHooked = true
    end
    CF.BindHover(role, "Role check", "Asks everyone to pick a role.")
    self.role = role

    local grip = CreateFrame("Button", nil, host)
    grip:SetSize(GRIP_W, HEADER_H)
    local function GripBar(xOff)
        local t = grip:CreateTexture(nil, "ARTWORK")
        t:SetSize(1, 12)
        t:SetPoint("CENTER", grip, "CENTER", xOff, 0)
        return t
    end
    grip.b1 = GripBar(-1)
    grip.b2 = GripBar(2)
    grip:RegisterForDrag("LeftButton")
    grip:SetScript("OnMouseDown", function(_, button)
        if button == "LeftButton" then
            local core = _G.XiusCore
            if core and core.framesUnlocked and core.Movers and core.Movers.SelectKey then
                core.Movers:SelectKey("Marks")
            end
        end
    end)
    grip:SetScript("OnDragStart", function()
        XMB:StartMove()
    end)
    grip:SetScript("OnDragStop", function()
        XMB:StopMove()
    end)
    grip:SetScript("OnHide", function()
        if XMB.moving then
            XMB:StopMove()
        end
    end)
    grip:SetScript("OnMouseUp", CF.OnRightClickOpenOptions)
    grip:SetScript("OnEnter", function(self)
        if XMB.db and XMB.db.isLocked then
            CF.ShowTip(self, "Locked", "Unlock the bar from /xmarks unlock.")
        else
            CF.ShowTip(self, "Move", "Drag to move the bar. Right-click for options.")
            self.paintLocked = nil
            self.b1:SetColorTexture(COLOR.gold[1], COLOR.gold[2], COLOR.gold[3], 1)
            self.b2:SetColorTexture(COLOR.gold[1], COLOR.gold[2], COLOR.gold[3], 1)
        end
    end)
    grip:SetScript("OnLeave", function()
        CF.HideTip()
        XMB:UpdateGrip()
    end)
    self.grip = grip

    -- The Raid Marks drawer is a plain frame. The World Flags drawer carries SecureFrameTemplate so
    -- it is protected and the restricted [Flag] / [Star] snippets are allowed to show and hide it.
    local function MakeRow(name, secure)
        local tpl = BackdropTemplateMixin and "BackdropTemplate" or nil
        if secure then
            tpl = tpl and ("SecureFrameTemplate," .. tpl) or "SecureFrameTemplate"
        end
        local okRow, row = pcall(CreateFrame, "Frame", name, host, tpl)
        if not okRow or not row then
            row = CreateFrame("Frame", name, host, secure and "SecureFrameTemplate" or nil)
        end
        row:SetSize(PAD + C.ROW_W + PAD, PAD + C.MARK + PAD)
        row:SetFrameStrata(C.STRATA)
        row:SetFrameLevel((host:GetFrameLevel() or 20) + 2)
        row:EnableMouse(true)
        CF.ApplyCardChrome(row)
        row:Hide()
        return row
    end

    local targetRow = MakeRow("XiusMB_TargetRow", true)
    local worldRow = MakeRow("XiusMB_WorldRow", true)
    local pingRow = MakeRow("XiusMB_PingRow", true)
    self.targetRow = targetRow
    self.worldRow = worldRow
    self.pingRow = pingRow
    -- Non-secure hooks keep the gold highlights on [Flag] / [Star] / [Ping] in sync with the real frame state.
    if not targetRow.xmbDrawerHooked then
        targetRow:HookScript("OnShow", CF.OnDrawerVisibility)
        targetRow:HookScript("OnHide", CF.OnDrawerVisibility)
        targetRow.xmbDrawerHooked = true
    end
    if not worldRow.xmbDrawerHooked then
        worldRow:HookScript("OnShow", CF.OnDrawerVisibility)
        worldRow:HookScript("OnHide", CF.OnDrawerVisibility)
        worldRow.xmbDrawerHooked = true
    end
    if not pingRow.xmbDrawerHooked then
        pingRow:HookScript("OnShow", CF.OnDrawerVisibility)
        pingRow:HookScript("OnHide", CF.OnDrawerVisibility)
        pingRow.xmbDrawerHooked = true
    end
    self.targetButtons = {}
    self.worldButtons = {}
    self.pingButtons = {}

    local function PlaceInRow(row, btn, index)
        btn:ClearAllPoints()
        btn:SetPoint("LEFT", row, "LEFT", PAD + (index - 1) * (C.MARK + GAP), 0)
    end

    -- Target marks use Blizzard's native secure "raidtarget" action type (executes SetRaidTarget
    -- inside untainted SecureTemplates.lua; works in combat and avoids insecure /tm).
    local function ArmRaidTargetNow(btn, marker, clearOnRight)
        CF.ArmRaidTarget(btn, marker, clearOnRight)
    end
    local function ArmRaidTarget(btn, marker, clearOnRight)
        btn.markIndex = marker
        arm[#arm + 1] = function()
            ArmRaidTargetNow(btn, marker, clearOnRight)
        end
        if not btn.xmbTargetNoticeHooked then
            btn:HookScript("PostClick", function(_, button, down)
                if not down and (button == "LeftButton" or (clearOnRight and button == "RightButton")) then
                    XMB:NotifyTargetMarkerRequirement("target")
                end
            end)
            btn.xmbTargetNoticeHooked = true
        end
    end

    for i = 1, 8 do
        local btn = CF.MakeButton(targetRow, "XiusMB_TM" .. i, "SecureActionButtonTemplate", C.MARK)
        btn:SetFrameLevel((targetRow:GetFrameLevel() or 1) + 2)
        ArmRaidTarget(btn, i, true)
        CF.AddIcon(btn, MARK_TEXTURES[i], C.ICON)
        CF.ApplyRaidIcon(btn.icon, i)
        PlaceInRow(targetRow, btn, MARK_BAR_SLOT[i] or i)
        self.targetButtons[#self.targetButtons + 1] = btn
        CF.BindHover(btn, MARK_NAMES[i], "Left click marks your target. Right click clears it.")
    end

    local clearTarget = CF.MakeButton(targetRow, "XiusMB_TClear", "SecureActionButtonTemplate", C.MARK)
    clearTarget:SetFrameLevel((targetRow:GetFrameLevel() or 22) + 2)
    ArmRaidTarget(clearTarget, 0, false)
    self.targetButtons[#self.targetButtons + 1] = clearTarget
    CF.AddIcon(clearTarget, "Interface\\Buttons\\UI-GroupLoot-Pass-Up", C.ICON)
    PlaceInRow(targetRow, clearTarget, 9)
    CF.BindHover(clearTarget, "Clear target mark", "Removes the mark from your current target.")

    -- Protected world-marker APIs are forbidden from addon Lua (ADDON_ACTION_FORBIDDEN
    -- UNKNOWN). The secure "worldmarker" action type ends up in that same path, so world flags use
    -- pre-armed /wm and /cwm macros instead. Attributes are written once at load (never in combat).
    -- Left-click /wm N (no [@cursor]) arms Blizzard's green ground-target reticle; move and
    -- left-click the world to place. Right-click /cwm N clears that flare. Clear-all uses
    -- "/cwm all" (modern clients ignore "/cwm 0").
    local function ArmWorldMarkerNow(btn, marker, clearOnRight)
        if marker and marker > 0 then
            btn.xmbWorldMarker = marker
            CF.ArmMacro(
                btn,
                CF.WorldMarkerMacro(marker, false),
                clearOnRight and CF.WorldMarkerMacro(marker, true) or nil
            )
        else
            CF.ArmMacro(btn, CF.WorldMarkerMacro(0, true))
        end
    end
    local function ArmWorldMarker(btn, marker, clearOnRight)
        if marker and marker > 0 then
            btn.xmbWorldMarker = marker
        end
        arm[#arm + 1] = function()
            ArmWorldMarkerNow(btn, marker, clearOnRight)
        end
    end

    for i = 1, 8 do
        local btn = CF.MakeButton(worldRow, "XiusMB_WM" .. i, "SecureActionButtonTemplate", C.MARK)
        btn:SetFrameLevel((worldRow:GetFrameLevel() or 1) + 2)
        ArmWorldMarker(btn, i, true)
        CF.AddIcon(btn, MARK_TEXTURES[WORLD_ICON[i]], C.ICON)
        CF.ApplyRaidIcon(btn.icon, WORLD_ICON[i])
        local flare = btn.flare
        if not flare then
            flare = btn:CreateTexture(nil, "OVERLAY")
            flare:SetTexture("Interface\\RaidFrame\\Raid-WorldPing")
            flare:SetSize(11, 11)
            flare:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", -1, 1)
            btn.flare = flare
        end
        flare:Show()
        if not btn.xmbWorldNoticeHooked then
            btn:HookScript("PostClick", function(_, button, down)
                if not down and button == "LeftButton" then
                    XMB:NotifyWorldMarkerRequirement()
                end
            end)
            btn.xmbWorldNoticeHooked = true
        end
        PlaceInRow(worldRow, btn, MARK_BAR_SLOT[WORLD_ICON[i]] or i)
        self.worldButtons[#self.worldButtons + 1] = btn
        CF.BindHover(btn, WORLD_NAMES[i], "Left click shows the ground-target reticle; left-click the world to place. Right click removes it.")
    end

    local clearWorld = CF.MakeButton(worldRow, "XiusMB_WClear", "SecureActionButtonTemplate", C.MARK)
    clearWorld:SetFrameLevel((worldRow:GetFrameLevel() or 24) + 2)
    ArmWorldMarker(clearWorld, 0, false)
    if not clearWorld.xmbWorldNoticeHooked then
        clearWorld:HookScript("PostClick", function(_, button, down)
            if not down and button == "LeftButton" then
                XMB:NotifyWorldMarkerRequirement()
            end
        end)
        clearWorld.xmbWorldNoticeHooked = true
    end
    CF.AddIcon(clearWorld, "Interface\\Buttons\\UI-GroupLoot-Pass-Up", C.ICON)
    PlaceInRow(worldRow, clearWorld, 9)
    self.worldButtons[#self.worldButtons + 1] = clearWorld
    CF.BindHover(clearWorld, "Clear world marks", "Removes every world marker.")

    -- Ping drawer: pick a type, then left-click the world (secure placer + /ping [@cursor]).
    -- Key bindings fire /ping [@cursor] immediately (cursor is already where you want).
    if PING_TYPES then
        for i = 1, #PING_TYPES do
            local spec = PING_TYPES[i]
            local btn = CF.MakeButton(
                pingRow,
                "XiusMB_Ping" .. i,
                "SecureActionButtonTemplate,SecureHandlerBaseTemplate",
                C.MARK,
                true
            )
            btn:SetFrameLevel((pingRow:GetFrameLevel() or 1) + 2)
            CF.ApplyPingButtonVisual(btn, spec, C.MARK)
            PlaceInRow(pingRow, btn, i)
            self.pingButtons[#self.pingButtons + 1] = btn
            CF.BindHover(btn, spec.name, spec.tip)
            arm[#arm + 1] = function()
                local placer = CF.EnsurePingPlacer()
                if placer then
                    CF.ArmPingSelector(btn, spec, placer, pingRow)
                end
            end
        end
    end

    -- All three drawers use SecureFrameTemplate so [Flag] / [Star] / [Ping] toggle in combat.
    arm[#arm + 1] = function()
        CF.EnsurePingPlacer()
        CF.ArmDrawerHandlers(flag, star, ping, targetRow, worldRow, pingRow)
    end

    -- Hidden 1x1 secure buttons for key bindings: created and armed in the arming pass.
    if not self.keybindButtonsCreated then
        arm[#arm + 1] = function()
            if XMB.keybindButtonsCreated then
                return
            end
            XMB.keybindButtonsCreated = true
            local function MakeKeyButton(name)
                local btn = CreateFrame("Button", name, UIParent, "SecureActionButtonTemplate")
                btn:SetSize(1, 1)
                btn:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 0, 0)
                btn:SetAlpha(0)
                btn:EnableMouse(false)
                btn:Show()
                return btn
            end
            for i = 1, 8 do
                ArmRaidTargetNow(MakeKeyButton("XiusMB_Key_TM" .. i), i, false)
                ArmWorldMarkerNow(MakeKeyButton("XiusMB_Key_WM" .. i), i, false)
            end
            ArmRaidTargetNow(MakeKeyButton("XiusMB_Key_TClear"), 0, false)
            ArmWorldMarkerNow(MakeKeyButton("XiusMB_Key_WClear"), 0, false)
            if PING_TYPES then
                for i = 1, #PING_TYPES do
                    CF.ArmPingKeyMacro(MakeKeyButton("XiusMB_Key_Ping" .. i), PING_TYPES[i])
                end
            end
        end
    end

    self.growUp = self:ResolveGrowUp()
    self:ApplyLoginBar()

    host.xmbBuilt = true
    self.host = host
    ns.UI.host = host
    self.uiReady = true
    self.barFailed = nil
    if self.ArmBarFlywheelOpener then
        arm[#arm + 1] = function()
            if XMB.ArmBarFlywheelOpener then
                XMB:ArmBarFlywheelOpener()
            end
        end
    end

    local function RunArm()
        for i = 1, #arm do
            arm[i]()
        end
    end
    if CF.CombatLocked() then
        -- Only reachable on a /reload during combat lockdown: WoW refuses secure attribute
        -- writes until it ends, so the arming pass (and the first Show) waits for PLAYER_REGEN_ENABLED.
        XMB:DeferCombat("xmb-arm", function()
            RunArm()
            XMB.rowsReady = nil
            XMB.appliedShown = nil
            XMB:Layout()
            XMB:ApplyVisibility()
        end)
        self:Print("Built during combat lockdown. The mark buttons arm and the bar shows the moment combat ends.")
    else
        RunArm()
    end

    local reason = CF.ValidateSavedPosition()
    if reason then
        self:Print("Bar placed at screen center (" .. reason .. ").")
    end
    -- Layout synchronously before first Show so the backdrop is never empty and
    -- the canonical saved position is applied BEFORE registering with XiusCore Movers.
    self:ApplyScale()
    self:Layout()
    self:ApplyVisibility()

    local core = _G.XiusCore
    if core and type(core.RegisterMover) == "function" then
        core:RegisterMover("Marks", host, "Marks Bar", nil, function()
            XMB:ResetPosition()
        end, function(frame, point, relativePoint, x, y)
            XMB:OnMoverSaved(frame, point, relativePoint, x, y)
        end)
        -- Unlock Frames starts from the bar's real saved position (or, with nothing saved, the centered
        -- default) and never from a cached coordinate.
        if core.Movers and core.Movers.SetDefaultPosition then
            core.Movers:SetDefaultPosition("Marks", "CENTER", "CENTER", C.DEFAULT_X, C.DEFAULT_Y)
        end
        self.positionDirty = true
        self:RestorePosition()
    end
end

local eventFrame = CreateFrame("Frame")
S.eventFrame = eventFrame
ns.UI.eventFrame = eventFrame
local LOADED_TEXT = "Loaded. Flag = world marks, star = target marks, ping = group pings. /xmarks for options, /xmarks show if the bar is missing."

function CF.CreateBarCall()
    XMB:CreateUI()
end

function CF.CreateBar()
    if XMB.host and XMB.uiReady then
        XMB.barFailed = nil
        return "ready"
    end
    if not XMB.db then
        XMB:InitDB()
    end
    if CF.CombatLocked() then
        XMB:DeferCombat("xmb-create", function()
            if CF.CreateBar() == "ready" then
                XMB:ApplyScale()
                XMB:Layout()
                XMB:ApplyVisibility()
            end
        end)
        return "deferred"
    end
    -- Drop a half-built host so CreateUI can finish cleanly (never stall on barFailed).
    if XMB.host and not XMB.uiReady then
        pcall(XMB.host.Hide, XMB.host)
        XMB.host = nil
    end
    XMB.barFailed = nil
    local created, err = pcall(CF.CreateBarCall)
    if not created or not XMB.uiReady or not XMB.host then
        XMB.uiReady = nil
        if XMB.host then
            pcall(function()
                XMB.host:Hide()
            end)
            XMB.host = nil
        end
        XMB.barFailed = true
        XMB:Print("Could not create the bar. " .. tostring(err or "incomplete UI"))
        return "failed"
    end
    XMB.barFailed = nil
    return "ready"
end

-- If the bar should be visible but is not, force it and say so (never stays hidden silently).
function CF.VerifyVisible()
    local host, db = XMB.host, XMB.db
    if not host or not db or CF.CombatLocked() or XMB.moving then
        return
    end
    if not CF.ShouldShowForGroupRule(db) or not UIParent:IsShown() then
        return
    end
    if CF.FrameShown(host) and host:IsVisible() and CF.ReadNumber(host:GetWidth(), 0) > 0 then
        return
    end
    XMB.appliedShown = nil
    XMB.positionDirty = true
    XMB:ApplyVisibility()
    XMB:Print("The bar was not visible after login, so it was forced on:")
    CF.ReportStatus()
end

function CF.OnLoginSettle()
    S.loginSettled = true
    if XMB.host and XMB.uiReady and not XMB.moving and not CF.CombatLocked() then
        CF.BlockLayoutLocal(XMB.host)
        XMB:RestorePosition()
        CF.VerifyVisible()
    end
end

function CF.RunQueuedTargetMarkRefresh()
    XMB.targetMarkRefreshQueued = nil
    if XMB.RefreshTargetMarks then
        XMB:RefreshTargetMarks()
    end
end

function CF.OnTargetMarkTimer()
    CF.RunQueuedTargetMarkRefresh()
end

function CF.OnCombatEnter()
    if XMB.moving then
        XMB:StopMove()
    end
    -- Queue layout/visibility/scale until lockdown ends so combat never writes secure attributes.
    if XMB.host then
        CF.QueueBarRefresh()
    end
end

eventFrame:RegisterEvent("ADDON_LOADED")
eventFrame:RegisterEvent("PLAYER_LOGIN")
eventFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
eventFrame:RegisterEvent("ZONE_CHANGED_NEW_AREA")
local useCoreCombat = _G.XiusCore and _G.XiusCore.RegisterCallback
if useCoreCombat then
    _G.XiusCore:RegisterCallback("XIUS_COMBAT_ENTER", CF, CF.OnCombatEnter)
else
    eventFrame:RegisterEvent("PLAYER_REGEN_DISABLED")
end
eventFrame:RegisterEvent("UI_SCALE_CHANGED")
eventFrame:RegisterEvent("DISPLAY_SIZE_CHANGED")
-- PLAYER_TARGET_CHANGED / RAID_TARGET_UPDATE arm only while the target-mark row is shown.
-- Out-of-combat create/layout flush uses XMB:DeferCombat (regen listener armed only while queued).
-- Prefer XiusCore RosterBus (debounced single scan) over duplicate GROUP_ROSTER_UPDATE listeners.
local useCoreRoster = _G.XiusCore and _G.XiusCore.UseService and _G.XiusCore.RegisterCallback and _G.XiusCore:UseService("RosterBus")
if useCoreRoster then
    XMB.rosterBus = useCoreRoster
    _G.XiusCore:RegisterCallback("XIUS_ROSTER_UPDATED", XMB, function()
        if XMB.host and not CF.CombatLocked() then
            CF.BlockLayoutLocal(XMB.host)
        end
        XMB:RequestVisibility()
    end)
else
    pcall(eventFrame.RegisterEvent, eventFrame, "GROUP_ROSTER_UPDATE")
    pcall(eventFrame.RegisterEvent, eventFrame, "GROUP_JOINED")
    pcall(eventFrame.RegisterEvent, eventFrame, "GROUP_LEFT")
end
eventFrame:SetScript("OnEvent", function(_, event, name)
    if event == "ADDON_LOADED" and name == ADDON then
        eventFrame:UnregisterEvent("ADDON_LOADED")
        XMB.barFailed = nil
        XMB:InitDB()
        if CF.CreateBar() == "ready" then
            XMB:Print(LOADED_TEXT)
        end
    elseif event == "ZONE_CHANGED_NEW_AREA" then
        if not (InCombatLockdown and InCombatLockdown()) then
            XMB:ApplyVisibility()
        end
    elseif event == "PLAYER_LOGIN" or event == "PLAYER_ENTERING_WORLD" or event == "UI_SCALE_CHANGED" or event == "DISPLAY_SIZE_CHANGED" then
        if not XMB.host or not XMB.uiReady then
            -- A failed ADDON_LOADED build retries at login (the failure message already printed).
            if event ~= "UI_SCALE_CHANGED" and event ~= "DISPLAY_SIZE_CHANGED" and (not XMB.barFailed or event == "PLAYER_LOGIN") then
                if CF.CreateBar() == "ready" then
                    XMB:Print(LOADED_TEXT)
                end
            end
            if not XMB.host or not XMB.uiReady then
                return
            end
        end
        CF.BlockLayoutLocal(XMB.host)
        XMB.positionDirty = true
        XMB:RequestLayout()
        if event == "PLAYER_ENTERING_WORLD" or event == "PLAYER_LOGIN" then
            XMB:ApplyVisibility()
            -- Next frame: re-assert the saved position (beats a same-tick layout-local.txt restore),
            -- then verify the bar really is on screen.
            if C_Timer and C_Timer.After then
                C_Timer.After(0, CF.OnLoginSettle)
            end
        end
    elseif event == "GROUP_ROSTER_UPDATE" or event == "GROUP_JOINED" or event == "GROUP_LEFT" then
        if XMB.host and not CF.CombatLocked() then
            CF.BlockLayoutLocal(XMB.host)
        end
        XMB:RequestVisibility()
    elseif event == "PLAYER_TARGET_CHANGED" or event == "RAID_TARGET_UPDATE" then
        if not XMB.lastShowT or not CF.FrameShown(XMB.host) then
            return
        end
        -- These events can fire inside a secure raid-target macro. Read the index next frame.
        local callback = CF.OnTargetMarkTimer
        if not XMB.targetMarkRefreshQueued and C_Timer and C_Timer.After and type(callback) == "function" then
            XMB.targetMarkRefreshQueued = true
            C_Timer.After(0, callback)
        elseif type(CF.RunQueuedTargetMarkRefresh) == "function" then
            CF.RunQueuedTargetMarkRefresh()
        end
    elseif event == "PLAYER_REGEN_DISABLED" then
        CF.OnCombatEnter()
    end
end)
