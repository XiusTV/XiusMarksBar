--[[
    Xius Marks Bar - Core.lua
    Compact raid marking bar for modern World of Warcraft and World of Warcraft Forever.
    Flag opens world marks, star opens target marks.
    Pull timers, ready check, and role check stay on the bar.
]]

local addonName, ns = ...
local ADDON, XMB = addonName, ns

if XMB.disabled then
    return
end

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
    ROW_GAP = 5,
    GRIP_W = 8,
    NUM_W = 20,
    RC_W = 26,
    ROLE_W = 20,
}
C.COLLAPSED_H = C.PAD + C.HEADER_H + C.PAD
C.ROW_W = (9 * C.BTN) + (8 * C.GAP)
CF.C = C
ns.Data.Core = C

local S = {
    pullSerial = 0,
    activePullSec = nil,
    activePullEnd = 0,
    pullTicker = nil,
    layoutQueued = false,
    visibilityQueued = false,
    lastWorldNoticeAt = -10,
    markWatchOn = nil,
    inRightClickHook = false,
    fontPath = nil,
    gradientPairs = nil,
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
local GetRaidTargetIndex = GetRaidTargetIndex
local GetPhysicalScreenSize = GetPhysicalScreenSize
local CreateColor = CreateColor

local PAD, HEADER_H, BTN, GAP = C.PAD, C.HEADER_H, C.BTN, C.GAP
local GROUP_GAP, ROW_GAP, GRIP_W = C.GROUP_GAP, C.ROW_GAP, C.GRIP_W
local NUM_W, RC_W, ROLE_W = C.NUM_W, C.RC_W, C.ROLE_W
local COLLAPSED_H, ROW_W = C.COLLAPSED_H, C.ROW_W

local COLOR = {
    cardBg = { 0.015, 0.015, 0.015, 0.78 },
    cardEdge = { 0.22, 0.19, 0.13, 0.70 },
    rule = { 0.45, 0.36, 0.16, 0.60 },
    btnTop = { 0.075, 0.068, 0.058, 0.95 },
    btnBottom = { 0.025, 0.025, 0.025, 0.95 },
    btnTopHot = { 0.13, 0.11, 0.07, 1 },
    btnBottomHot = { 0.04, 0.035, 0.03, 1 },
    btnTopOn = { 0.20, 0.16, 0.07, 1 },
    btnBottomOn = { 0.07, 0.055, 0.03, 1 },
    btnEdge = { 0.40, 0.32, 0.15, 0.90 },
    btnEdgeHot = { 0.72, 0.58, 0.24, 1 },
    btnEdgeOn = { 0.85, 0.68, 0.26, 1 },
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
local TARGET_MARK_KEYS = XMB.TARGET_MARK_KEYS
local WORLD_MARK_KEYS = XMB.WORLD_MARK_KEYS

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

-- Coalesce secure bar layout/visibility through XiusCore CombatGate.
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

-- WoW lowercases attribute names before OnAttributeChanged sees them.
local HOST_SNIPPET = [[
if name ~= "panel" and name ~= "relayout" then
  return
end
local trow = self:GetFrameRef("trow")
local wrow = self:GetFrameRef("wrow")
if not trow or not wrow then
  return
end
local pad = self:GetAttribute("pad") or 5
local headerH = self:GetAttribute("headerh") or 22
local rowH = self:GetAttribute("rowh") or 22
local gap = self:GetAttribute("rowgap") or 4
local up = self:GetAttribute("growup") == 1
local panel = self:GetAttribute("panel") or 0
local showT = panel == 1
local showW = panel == 2
local width = self:GetAttribute("headerw")
if showT or showW then
  local rowWidth = showT and self:GetAttribute("troww") or self:GetAttribute("wroww")
  if rowWidth and (not width or rowWidth > width) then
    width = rowWidth
  end
end
if width and width > 0 then
  self:SetWidth(width)
end
local y = pad + headerH
if showT then
  y = y + gap
  trow:ClearAllPoints()
  if up then
    trow:SetPoint("BOTTOMLEFT", self, "BOTTOMLEFT", pad, y)
  else
    trow:SetPoint("TOPLEFT", self, "TOPLEFT", pad, -y)
  end
  y = y + rowH
  trow:Show()
else
  trow:Hide()
end
if showW then
  y = y + gap
  wrow:ClearAllPoints()
  if up then
    wrow:SetPoint("BOTTOMLEFT", self, "BOTTOMLEFT", pad, y)
  else
    wrow:SetPoint("TOPLEFT", self, "TOPLEFT", pad, -y)
  end
  y = y + rowH
  wrow:Show()
else
  wrow:Hide()
end
self:SetHeight(y + pad)
]]

local TOGGLE_TARGET = [[
local host = self:GetFrameRef("host")
if not host then
  return
end
if host:GetAttribute("panel") == 1 then
  host:SetAttribute("panel", 0)
else
  host:SetAttribute("panel", 1)
end
]]

local TOGGLE_WORLD = [[
local host = self:GetFrameRef("host")
if not host then
  return
end
if host:GetAttribute("panel") == 2 then
  host:SetAttribute("panel", 0)
else
  host:SetAttribute("panel", 2)
end
]]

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
    local host = XMB.host
    if host then
        pcall(GameTooltip.SetOwner, GameTooltip, owner, "ANCHOR_NONE")
        GameTooltip:ClearAllPoints()
        if XMB.growUp then
            GameTooltip:SetPoint("BOTTOMLEFT", host, "TOPLEFT", 0, 4)
        else
            GameTooltip:SetPoint("TOPLEFT", host, "BOTTOMLEFT", 0, -4)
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
        GameTooltip:Hide()
    end
end

-- One shared enter/leave pair for every skinned button (avoids dozens of closures).
function CF.HoverEnter(self)
    self.isHot = true
    CF.PaintButton(self)
    if self.icon then
        self.icon:SetAlpha(1)
    end
    CF.ShowTip(self, self.tipTitle, self.tipLine)
end

function CF.HoverLeave(self)
    self.isHot = false
    CF.PaintButton(self)
    if self.icon then
        self.icon:SetAlpha(COLOR.iconAlpha)
    end
    CF.HideTip()
end

function CF.BindHover(btn, title, line)
    btn.tipTitle = title
    btn.tipLine = line
    btn:SetScript("OnEnter", CF.HoverEnter)
    btn:SetScript("OnLeave", CF.HoverLeave)
end

function CF.MakeButton(parent, name, template, width)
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
    CF.SkinButton(btn)
    btn.xmbSkinned = true
    return btn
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

function CF.TryChannel(msg, channel)
    if not channel then
        return false
    end
    local sendFn = (C_ChatInfo and C_ChatInfo.SendChatMessage) or SendChatMessage
    if type(sendFn) ~= "function" then
        return false
    end
    local ok, sent = pcall(sendFn, msg, channel)
    if not ok then
        return false
    end
    -- A false return means that channel refused the message. nil means it was sent.
    return sent ~= false
end

function CF.Say(msg)
    local instCat = LE_PARTY_CATEGORY_INSTANCE or 2
    local homeCat = LE_PARTY_CATEGORY_HOME or 1
    local inInstanceGroup = CF.SafeBool(IsInGroup, instCat)
    local inHomeRaid = CF.SafeBool(IsInRaid, homeCat)
    local inAnyRaid = CF.SafeBool(IsInRaid)
    local inHomeGroup = CF.SafeBool(IsInGroup, homeCat)
    local inAnyGroup = CF.SafeBool(IsInGroup)
    local leader = CF.SafeBool(UnitIsGroupLeader, "player") or CF.SafeBool(UnitIsGroupAssistant, "player")

    if inAnyRaid and leader and CF.TryChannel(msg, "RAID_WARNING") then
        return
    end
    if inInstanceGroup and CF.TryChannel(msg, "INSTANCE_CHAT") then
        return
    end
    if inHomeRaid and CF.TryChannel(msg, "RAID") then
        return
    end
    if inHomeGroup and CF.TryChannel(msg, "PARTY") then
        return
    end
    if not inInstanceGroup and inAnyRaid and CF.TryChannel(msg, "RAID") then
        return
    end
    if not inInstanceGroup and inAnyGroup and CF.TryChannel(msg, "PARTY") then
        return
    end
    XMB:Print(msg)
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

function CF.CancelPull(silent)
    S.pullSerial = S.pullSerial + 1
    local hadTicker = S.pullTicker ~= nil
    if S.pullTicker then
        S.pullTicker:Cancel()
        S.pullTicker = nil
    end
    S.activePullSec = nil
    S.activePullEnd = 0
    if C_PartyInfo and C_PartyInfo.DoCountdown then
        local ok = pcall(C_PartyInfo.DoCountdown, 0)
        if ok and not hadTicker then
            return
        end
    end
    if hadTicker and not silent then
        CF.Say("Pull cancelled!")
    end
end

function CF.DoPull(seconds, button)
    local now = CF.Now()
    local isRunning = (S.pullTicker ~= nil) or (S.activePullEnd > now)
    if button == "RightButton" or (isRunning and S.activePullSec == seconds) then
        if isRunning then
            CF.CancelPull(false)
        end
        return
    end
    if isRunning then
        CF.CancelPull(true)
    end

    S.pullSerial = S.pullSerial + 1
    local serial = S.pullSerial
    if S.pullTicker then
        S.pullTicker:Cancel()
        S.pullTicker = nil
    end
    S.activePullSec = seconds
    S.activePullEnd = now + seconds

    local canBlizzCountdown = C_PartyInfo and type(C_PartyInfo.DoCountdown) == "function"
    if canBlizzCountdown and CF.SafeBool(IsInRaid) then
        if not CF.SafeBool(UnitIsGroupLeader, "player") and not CF.SafeBool(UnitIsGroupAssistant, "player") then
            canBlizzCountdown = false
        end
    end
    if canBlizzCountdown then
        local ok, started = pcall(C_PartyInfo.DoCountdown, seconds)
        if ok and started ~= false then
            return
        end
    end

    CF.Say(format("Pull in %d", seconds))
    if not C_Timer or not C_Timer.NewTicker then
        return
    end
    local elapsed = 0
    S.pullTicker = C_Timer.NewTicker(1, function(ticker)
        if serial ~= S.pullSerial then
            if S.pullTicker == ticker then
                S.pullTicker = nil
            end
            ticker:Cancel()
            return
        end
        elapsed = elapsed + 1
        local left = seconds - elapsed
        if left > 0 then
            CF.Say(tostring(left))
            return
        end
        S.activePullSec = nil
        S.activePullEnd = 0
        CF.Say("GO!")
        if S.pullTicker == ticker then
            S.pullTicker = nil
        end
        ticker:Cancel()
    end, seconds)
end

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

function XMB:EnsurePosition()
    local db, host = self.db, self.host
    if IsFiniteNumber(db.headerLeft) and IsFiniteNumber(db.headerBottom) and IsFiniteNumber(db.headerTop) then
        return
    end
    local s = CF.ReadNumber(host:GetScale(), 1)
    if s <= 0 then
        s = 1
    end
    local w = CF.ReadNumber(host:GetWidth(), 300) * s
    local uiW = CF.ReadNumber(UIParent:GetWidth(), 1024)
    db.headerLeft = floor((uiW - w) / 2 + 0.5)
    db.headerBottom = 200
    db.headerTop = db.headerBottom + COLLAPSED_H * s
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
    self:EnsurePosition()
    local s = CF.ReadNumber(host:GetScale(), 1)
    if not IsFiniteNumber(s) or s <= 0 then
        s = 1
    end
    local pixel = CF.ParentPixel()
    local x = CF.SnapToPixel(db.headerLeft, pixel) / s
    host:ClearAllPoints()
    if self.growUp then
        host:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", x, CF.SnapToPixel(db.headerBottom, pixel) / s)
    else
        host:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", x, CF.SnapToPixel(db.headerTop, pixel) / s)
    end
    self.positionApplied = true
    self.positionDirty = nil
end

function XMB:SavePosition()
    local db, host = self.db, self.host
    if not db or not host then
        return
    end
    local left, bottom, top = host:GetLeft(), host:GetBottom(), host:GetTop()
    if not IsFiniteNumber(left) or not IsFiniteNumber(bottom) or not IsFiniteNumber(top) then
        return
    end
    local s = CF.ReadNumber(host:GetScale(), 1)
    if not IsFiniteNumber(s) or s <= 0 then
        s = 1
    end
    local span = COLLAPSED_H * s
    db.headerLeft = CF.ToParentCoord(host, left)
    if self.growUp then
        db.headerBottom = CF.ToParentCoord(host, bottom)
        db.headerTop = db.headerBottom + span
    else
        db.headerTop = CF.ToParentCoord(host, top)
        db.headerBottom = db.headerTop - span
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

function XMB:UpdateActive()
    local showT = CF.FrameShown(self.targetRow)
    local showW = CF.FrameShown(self.worldRow)
    if showT == self.lastShowT and showW == self.lastShowW then
        CF.SyncMarkWatchEvents()
        return
    end
    self.lastShowT = showT
    self.lastShowW = showW
    if self.star then
        self.star.isOn = showT
        CF.PaintButton(self.star)
    end
    if self.flag then
        self.flag.isOn = showW
        CF.PaintButton(self.flag)
    end
    if self.rule then
        self.rule:SetShown(showT or showW)
    end
    if self.db then
        self.db.showTarget = showT
        self.db.showWorld = showW
    end
    if showT and self.RefreshTargetMarks then
        self.activeTargetMark = -1
        self:RefreshTargetMarks()
    end
    CF.SyncMarkWatchEvents()
end

function XMB:RefreshTargetMarks()
    if not self.lastShowT or not self.targetButtons or not CF.FrameShown(self.host) then
        return
    end
    local markIndex = 0
    if type(GetRaidTargetIndex) == "function" then
        local ok, value = pcall(GetRaidTargetIndex, "target")
        -- Forever 16001: secret/nil mark indices must never enter arithmetic.
        if ok and not IsSecret(value) and IsFiniteNumber(value) and value > 0 and value <= 8 then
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

function CF.PackRow(self, row, buttons)
    local shown = 0
    local xOff = 0
    if row and buttons then
        for i = 1, #buttons do
            local btn = buttons[i]
            if btn and btn.IsShown and btn:IsShown() then
                shown = shown + 1
                btn:ClearAllPoints()
                btn:SetPoint("LEFT", row, "LEFT", xOff, 0)
                xOff = xOff + BTN + GAP
            end
        end
    end
    local strip = 0
    if shown > 0 then
        strip = xOff - GAP
    end
    if row then
        row:SetWidth(strip > 0 and strip or 1)
        row:SetHeight(BTN)
    end
    if strip > 0 then
        return PAD + strip + PAD
    end
    return self.headerWidth or (PAD + PAD)
end

function XMB:Layout()
    if CF.CombatLocked() then
        CF.QueueBarRefresh()
        return
    end
    local host, db = self.host, self.db
    if not host or not db or not self.pulls or not self.ready or not self.role or not self.grip then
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

    local showFlag = (db.enableWorldMarks ~= false) and (worldRowSig > 0)
    local showStar = (db.enableTargetMarks ~= false) and (targetRowSig > 0)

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

    local headerChanged = headerSig ~= self.headerSig
    if headerChanged then
        local panel = host:GetAttribute("panel") or 0
        if (panel == 1 and not showStar) or (panel == 2 and not showFlag) then
            host:SetAttribute("panel", 0)
            self:UpdateActive()
        end

        self.flag:SetShown(showFlag)
        self.star:SetShown(showStar)

        local x = PAD
        local placedMark = false
        if showFlag then
            self:PlaceHeader(self.flag, x, BTN)
            x = x + BTN
            placedMark = true
        end
        if showStar then
            if placedMark then
                x = x + GAP
            end
            self:PlaceHeader(self.star, x, BTN)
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

        local ruleY = PAD + HEADER_H + floor(ROW_GAP / 2)
        self.rule:ClearAllPoints()
        if growUp then
            self.rule:SetPoint("BOTTOMLEFT", host, "BOTTOMLEFT", PAD, ruleY)
            self.rule:SetPoint("BOTTOMRIGHT", host, "BOTTOMRIGHT", -PAD, ruleY)
        else
            self.rule:SetPoint("TOPLEFT", host, "TOPLEFT", PAD, -ruleY)
            self.rule:SetPoint("TOPRIGHT", host, "TOPRIGHT", -PAD, -ruleY)
        end
        self.rule:SetHeight(1)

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
        self.targetRowWidth = CF.PackRow(self, self.targetRow, self.targetButtons)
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
        self.worldRowWidth = CF.PackRow(self, self.worldRow, self.worldButtons)
    end

    local headerWidth = self.headerWidth or (PAD + ROW_W + PAD)
    -- SetAttribute is combat-locked elsewhere; only write when the value changes.
    if host:GetAttribute("headerw") ~= headerWidth then
        host:SetAttribute("headerw", headerWidth)
    end
    if host:GetAttribute("troww") ~= self.targetRowWidth then
        host:SetAttribute("troww", self.targetRowWidth)
    end
    if host:GetAttribute("wroww") ~= self.worldRowWidth then
        host:SetAttribute("wroww", self.worldRowWidth)
    end
    local panel = host:GetAttribute("panel") or 0
    local width = headerWidth
    if panel == 1 and self.targetRowWidth > width then
        width = self.targetRowWidth
    elseif panel == 2 and self.worldRowWidth > width then
        width = self.worldRowWidth
    end
    local height = COLLAPSED_H
    if panel == 1 or panel == 2 then
        height = PAD + HEADER_H + ROW_GAP + BTN + PAD
    end
    local curW, curH = host:GetWidth(), host:GetHeight()
    if curW ~= width or curH ~= height then
        host:SetSize(width, height)
    end

    -- Mark rows are anchored by the secure handler. Rerun it only when the
    -- grow direction changes. Header toggles and zone changes do not move them.
    if growChanged or not self.rowsReady then
        local growVal = growUp and 1 or 0
        if growChanged and host:GetAttribute("growup") ~= growVal then
            host:SetAttribute("growup", growVal)
        end
        self.relayoutCount = (self.relayoutCount or 0) + 1
        host:SetAttribute("relayout", self.relayoutCount)
        self.rowsReady = true
    end

    if self.positionDirty or growChanged or not self.positionApplied then
        self:RestorePosition()
    end

    self:UpdateGrip()
    self:UpdateActive()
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

function CF.SetSecureShown(frame, shown)
    if not frame or CF.CombatLocked() then
        return false
    end
    if shown then
        if type(frame.Show) == "function" then
            frame:Show()
        end
    elseif type(frame.Hide) == "function" then
        frame:Hide()
    end
    return true
end

function XMB:ApplyVisibility()
    local host = self.host
    if not host or not self.uiReady then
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
    if not CF.SetSecureShown(host, show) then
        CF.QueueBarRefresh()
        return
    end
    self.appliedShown = show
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
        self:Print("Saved. The bar will update when combat ends.")
        return
    end
    self:ApplyScale()
    self:ApplyVisibility()
    self:Layout()
end

function XMB:SetRows(showTarget, showWorld)
    if not self.host then
        return
    end
    if CF.CombatLocked() then
        self:Print("Leave combat to show or hide the marks from a command.")
        return
    end
    local panel = 0
    if showTarget then
        panel = 1
    elseif showWorld then
        panel = 2
    end
    if self.host:GetAttribute("panel") ~= panel then
        self.host:SetAttribute("panel", panel)
    end
    self:UpdateActive()
end

function XMB:ResetPosition()
    if not self.db or not self.host then
        return
    end
    if CF.CombatLocked() then
        self:Print("Leave combat to reset the position.")
        return
    end
    self.db.headerLeft = nil
    self.db.headerBottom = nil
    self.db.headerTop = nil
    self.positionDirty = true
    self:Layout()
    self:Print("Bar moved back above the action bar.")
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
end

function XMB:StopMove()
    if not self.host or not self.moving then
        return
    end
    self.moving = false
    local host = self.host
    pcall(host.StopMovingOrSizing, host)
    if not CF.CombatLocked() then
        pcall(host.SetUserPlaced, host, false)
    end
    CF.HideTip()
    self:SavePosition()
    self.positionDirty = true
    if CF.CombatLocked() then
        CF.QueueBarRefresh()
        return
    end
    self:Layout()
end

function CF.RowActiveChanged()
    XMB:UpdateActive()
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

    local db = self.db

    -- Reuse a named frame from a prior failed attempt; never show until buttons are ready.
    local host = _G.XiusMarksBarFrame
    if host and host.xmbBuilt then
        self.host = host
        self.uiReady = true
        self.barFailed = nil
        self:ApplyScale()
        self:Layout()
        self:ApplyVisibility()
        return
    end
    if not host then
        host = CreateFrame("Frame", "XiusMarksBarFrame", UIParent, "SecureHandlerAttributeTemplate")
    end
    host:Hide()
    host:SetSize(300, COLLAPSED_H)
    host:ClearAllPoints()
    host:SetPoint("BOTTOM", UIParent, "BOTTOM", 0, 200)
    host:SetFrameStrata("MEDIUM")
    host:SetFrameLevel(20)
    host:SetClampedToScreen(true)
    host:SetMovable(true)
    host:EnableMouse(false)
    -- self.host stays nil until every header/mark button is armed (avoids empty backdrop stall).

    local core = _G.XiusCore
    if core and type(core.RegisterMover) == "function" then
        core:RegisterMover("Marks", host, "Marks Bar", function(unlocked)
            XMB:SetLocked(not unlocked)
        end)
    end

    if not host.xmbChrome then
        local bg = host:CreateTexture(nil, "BACKGROUND", nil, -8)
        bg:SetAllPoints()
        bg:SetColorTexture(COLOR.cardBg[1], COLOR.cardBg[2], COLOR.cardBg[3], COLOR.cardBg[4])
        CF.MakeEdges(host, "BORDER", COLOR.cardEdge[1], COLOR.cardEdge[2], COLOR.cardEdge[3], COLOR.cardEdge[4], false)

        local rule = host:CreateTexture(nil, "BORDER")
        rule:SetColorTexture(COLOR.rule[1], COLOR.rule[2], COLOR.rule[3], COLOR.rule[4])
        rule:Hide()
        self.rule = rule
        host.xmbChrome = true
    elseif not self.rule then
        local rule = host:CreateTexture(nil, "BORDER")
        rule:SetColorTexture(COLOR.rule[1], COLOR.rule[2], COLOR.rule[3], COLOR.rule[4])
        rule:Hide()
        self.rule = rule
    end

    local flag = CF.MakeButton(host, "XiusMB_Flag", "SecureHandlerClickTemplate")
    CF.AddIcon(flag, "Interface\\Icons\\INV_BannerPVP_02", BTN - 6)
    flag.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    flag:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    flag:SetFrameRef("host", host)
    flag:SetAttribute("_onclick", [[
if button == "RightButton" then
  return
end
]] .. TOGGLE_WORLD)
    -- PostClick runs after the secure click finishes, so combat toggles stay untainted.
    if not flag.xmbPostHooked then
        flag:HookScript("PostClick", CF.OnRightClickOpenOptions)
        flag.xmbPostHooked = true
    end
    CF.BindHover(flag, "World marks", "Click to show or hide ground markers. Right-click for options.")
    self.flag = flag

    local star = CF.MakeButton(host, "XiusMB_Star", "SecureHandlerClickTemplate")
    CF.AddIcon(star, MARK_TEXTURES[1], BTN - 6)
    star:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    star:SetFrameRef("host", host)
    star:SetAttribute("_onclick", [[
if button == "RightButton" then
  return
end
]] .. TOGGLE_TARGET)
    if not star.xmbPostHooked then
        star:HookScript("PostClick", CF.OnRightClickOpenOptions)
        star.xmbPostHooked = true
    end
    CF.BindHover(star, "Target marks", "Click to show or hide target markers. Right-click for options.")
    self.star = star

    self.pulls = {}
    for i = 1, #PULL_TIMES do
        local sec = PULL_TIMES[i]
        local btn = CF.MakeButton(host, nil, nil, NUM_W)
        CF.AddLabel(btn, tostring(sec), COLOR.text)
        btn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        btn:SetScript("OnClick", function(_, button)
            CF.DoPull(sec, button)
        end)
        btn.seconds = sec
        CF.BindHover(btn, "Pull in " .. sec .. " seconds", "Left-click starts a countdown. Click again or right-click to cancel.")
        self.pulls[#self.pulls + 1] = btn
    end

    local ready = CF.MakeButton(host, "XiusMB_Ready", "SecureActionButtonTemplate", RC_W)
    CF.AddLabel(ready, "RC", COLOR.good)
    ready:RegisterForClicks("AnyUp", "AnyDown")
    ready:SetAttribute("useOnKeyDown", false)
    ready:SetAttribute("type", "macro")
    ready:SetAttribute("macrotext", "/readycheck")
    ready:SetAttribute("type1", "macro")
    ready:SetAttribute("*type1", "macro")
    ready:SetAttribute("macrotext1", "/readycheck")
    ready:SetAttribute("*macrotext1", "/readycheck")
    CF.BindHover(ready, "Ready check", "Asks the group if they are ready. Leader or assistant only.")
    self.ready = ready

    -- Secure macro avoids protected InitiateRolePoll taint / combat blocks.
    local role = CF.MakeButton(host, "XiusMB_Role", "SecureActionButtonTemplate", ROLE_W)
    CF.AddLabel(role, "R", COLOR.role)
    role:RegisterForClicks("AnyUp", "AnyDown")
    role:SetAttribute("useOnKeyDown", false)
    role:SetAttribute("type", "macro")
    role:SetAttribute("macrotext", "/rolepoll")
    role:SetAttribute("type1", "macro")
    role:SetAttribute("*type1", "macro")
    role:SetAttribute("macrotext1", "/rolepoll")
    role:SetAttribute("*macrotext1", "/rolepoll")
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
            CF.ShowTip(self, "Locked", "Unlock the bar from /xmark.")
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

    local function MakeRow(name)
        local row = CreateFrame("Frame", name, host)
        row:SetSize(ROW_W, BTN)
        row:EnableMouse(false)
        row:Hide()
        row:SetScript("OnShow", CF.RowActiveChanged)
        row:SetScript("OnHide", CF.RowActiveChanged)
        return row
    end

    local targetRow = MakeRow("XiusMB_TargetRow")
    local worldRow = MakeRow("XiusMB_WorldRow")
    self.targetRow = targetRow
    self.worldRow = worldRow
    self.targetButtons = {}
    self.worldButtons = {}

    local function PlaceInRow(row, btn, index)
        btn:ClearAllPoints()
        btn:SetPoint("LEFT", row, "LEFT", (index - 1) * (BTN + GAP), 0)
    end

    -- SetRaidTarget is protected. Left click toggles that icon. Right click and the clear button always remove it.
    local function ArmRaidTarget(btn, marker, clearOnRight)
        btn:RegisterForClicks("AnyUp", "AnyDown")
        btn:SetAttribute("useOnKeyDown", false)
        btn:SetAttribute("checkselfcast", false)
        btn:SetAttribute("checkfocuscast", false)
        btn:SetAttribute("type", "raidtarget")
        btn:SetAttribute("type1", "raidtarget")
        btn:SetAttribute("*type1", "raidtarget")
        btn:SetAttribute("unit", "target")
        btn:SetAttribute("unit1", "target")
        btn:SetAttribute("*unit1", "target")
        local action = marker == 0 and "clear" or "toggle"
        btn:SetAttribute("marker", marker)
        btn:SetAttribute("marker1", marker)
        btn:SetAttribute("*marker1", marker)
        btn:SetAttribute("action", action)
        btn:SetAttribute("action1", action)
        btn:SetAttribute("*action1", action)
        if clearOnRight then
            btn:SetAttribute("type2", "raidtarget")
            btn:SetAttribute("*type2", "raidtarget")
            btn:SetAttribute("unit2", "target")
            btn:SetAttribute("*unit2", "target")
            btn:SetAttribute("marker2", 0)
            btn:SetAttribute("*marker2", 0)
            btn:SetAttribute("action2", "clear")
            btn:SetAttribute("*action2", "clear")
        end
    end

    for i = 1, 8 do
        local btn = CF.MakeButton(targetRow, "XiusMB_TM" .. i, "SecureActionButtonTemplate")
        btn.markIndex = i
        ArmRaidTarget(btn, i, true)
        CF.AddIcon(btn, MARK_TEXTURES[i])
        PlaceInRow(targetRow, btn, i)
        self.targetButtons[#self.targetButtons + 1] = btn
        CF.BindHover(btn, MARK_NAMES[i], "Left click marks your target. Click the same mark again to remove it. Right click clears it.")
    end

    local clearTarget = CF.MakeButton(targetRow, "XiusMB_TClear", "SecureActionButtonTemplate")
    ArmRaidTarget(clearTarget, 0, false)
    self.targetButtons[#self.targetButtons + 1] = clearTarget
    CF.AddIcon(clearTarget, "Interface\\Buttons\\UI-GroupLoot-Pass-Up")
    PlaceInRow(targetRow, clearTarget, 9)
    CF.BindHover(clearTarget, "Clear target mark", "Removes the mark from your current target.")

    -- World marks stay on the secure worldmarker action. Left toggles, right clears that flare.
    local function ArmWorldMarker(btn, marker, clearOnRight)
        btn:RegisterForClicks("AnyUp", "AnyDown")
        btn:SetAttribute("useOnKeyDown", false)
        btn:SetAttribute("checkselfcast", false)
        btn:SetAttribute("checkfocuscast", false)
        btn:SetAttribute("type", "worldmarker")
        btn:SetAttribute("type1", "worldmarker")
        btn:SetAttribute("*type1", "worldmarker")
        if marker and marker > 0 then
            btn:SetAttribute("marker", marker)
            btn:SetAttribute("marker1", marker)
            btn:SetAttribute("*marker1", marker)
            btn:SetAttribute("action", "toggle")
            btn:SetAttribute("action1", "toggle")
            btn:SetAttribute("*action1", "toggle")
            if clearOnRight then
                btn:SetAttribute("type2", "worldmarker")
                btn:SetAttribute("*type2", "worldmarker")
                btn:SetAttribute("marker2", marker)
                btn:SetAttribute("*marker2", marker)
                btn:SetAttribute("action2", "clear")
                btn:SetAttribute("*action2", "clear")
            end
            btn.xmbWorldMarker = marker
        else
            btn:SetAttribute("action", "clear")
            btn:SetAttribute("action1", "clear")
            btn:SetAttribute("*action1", "clear")
        end
    end

    for i = 1, 8 do
        local btn = CF.MakeButton(worldRow, "XiusMB_WM" .. i, "SecureActionButtonTemplate")
        ArmWorldMarker(btn, i, true)
        CF.AddIcon(btn, MARK_TEXTURES[WORLD_ICON[i]])
        local flare = btn:CreateTexture(nil, "OVERLAY")
        flare:SetTexture("Interface\\RaidFrame\\Raid-WorldPing")
        flare:SetSize(10, 10)
        flare:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", -1, 1)
        PlaceInRow(worldRow, btn, i)
        self.worldButtons[#self.worldButtons + 1] = btn
        CF.BindHover(btn, WORLD_NAMES[i], "Left click places or removes the world marker. Right click removes it.")
    end

    local clearWorld = CF.MakeButton(worldRow, "XiusMB_WClear", "SecureActionButtonTemplate")
    ArmWorldMarker(clearWorld, 0, false)
    CF.AddIcon(clearWorld, "Interface\\Buttons\\UI-GroupLoot-Pass-Up")
    PlaceInRow(worldRow, clearWorld, 9)
    self.worldButtons[#self.worldButtons + 1] = clearWorld
    CF.BindHover(clearWorld, "Clear world marks", "Removes every world marker.")

    if not self.keybindButtonsCreated then
        self.keybindButtonsCreated = true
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
            local tBtn = MakeKeyButton("XiusMB_Key_TM" .. i)
            ArmRaidTarget(tBtn, i, false)
            local wBtn = MakeKeyButton("XiusMB_Key_WM" .. i)
            ArmWorldMarker(wBtn, i, false)
        end
        local tClearKey = MakeKeyButton("XiusMB_Key_TClear")
        ArmRaidTarget(tClearKey, 0, false)
        local wClearKey = MakeKeyButton("XiusMB_Key_WClear")
        ArmWorldMarker(wClearKey, 0, false)
    end

    host:SetFrameRef("trow", targetRow)
    host:SetFrameRef("wrow", worldRow)
    self.growUp = self:ResolveGrowUp()
    host:SetAttribute("pad", PAD)
    host:SetAttribute("headerh", HEADER_H)
    host:SetAttribute("rowh", BTN)
    host:SetAttribute("rowgap", ROW_GAP)
    host:SetAttribute("growup", self.growUp and 1 or 0)
    host:SetAttribute("_onattributechanged", HOST_SNIPPET)
    local panel = 0
    if db.showTarget then
        panel = 1
    elseif db.showWorld then
        panel = 2
    end
    host:SetAttribute("panel", panel)

    host.xmbBuilt = true
    self.host = host
    ns.UI.host = host
    self.uiReady = true
    self.barFailed = nil
    -- Layout synchronously before first Show so the backdrop is never empty.
    self:ApplyScale()
    self:Layout()
    self:ApplyVisibility()
end

local eventFrame = CreateFrame("Frame")
S.eventFrame = eventFrame
ns.UI.eventFrame = eventFrame
local LOADED_TEXT = "Loaded. Click the flag for world marks, the star for target marks. /xmark for options."

function CF.CreateBarCall()
    XMB:CreateUI()
end

function CF.CreateBar()
    if XMB.host and XMB.uiReady then
        XMB.pendingCreate = nil
        XMB.barFailed = nil
        return "ready"
    end
    if CF.CombatLocked() then
        XMB.pendingCreate = true
        XMB:DeferCombat("xmb-create", function()
            local hadHost = XMB.host and XMB.uiReady
            local state = CF.CreateBar()
            if state == "ready" and not hadHost then
                XMB:Print(LOADED_TEXT)
            end
        end)
        return "combat"
    end
    -- Drop a half-built host so CreateUI can finish cleanly (never stall on barFailed).
    if XMB.host and not XMB.uiReady then
        pcall(XMB.host.Hide, XMB.host)
        XMB.host = nil
    end
    XMB.barFailed = nil
    XMB.pendingCreate = nil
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

function CF.RunQueuedTargetMarkRefresh()
    XMB.targetMarkRefreshQueued = nil
    if XMB.RefreshTargetMarks then
        XMB:RefreshTargetMarks()
    end
end

function CF.OnTargetMarkTimer()
    CF.RunQueuedTargetMarkRefresh()
end

eventFrame:RegisterEvent("ADDON_LOADED")
eventFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
eventFrame:RegisterEvent("PLAYER_REGEN_DISABLED")
eventFrame:RegisterEvent("UI_SCALE_CHANGED")
-- PLAYER_TARGET_CHANGED / RAID_TARGET_UPDATE arm only while the target-mark row is shown.
-- Out-of-combat create/layout flush uses XiusCore CombatGate (no local PLAYER_REGEN_ENABLED).
pcall(eventFrame.RegisterEvent, eventFrame, "GROUP_ROSTER_UPDATE")
pcall(eventFrame.RegisterEvent, eventFrame, "GROUP_JOINED")
pcall(eventFrame.RegisterEvent, eventFrame, "GROUP_LEFT")
eventFrame:SetScript("OnEvent", function(_, event, name)
    if event == "ADDON_LOADED" and name == ADDON then
        eventFrame:UnregisterEvent("ADDON_LOADED")
        XMB.barFailed = nil
        XMB:InitDB()
        local state = CF.CreateBar()
        if state == "combat" then
            XMB:Print("Loaded. The bar will appear when combat ends.")
        elseif state == "ready" then
            XMB:Print(LOADED_TEXT)
        end
    elseif event == "PLAYER_ENTERING_WORLD" or event == "UI_SCALE_CHANGED" then
        if not XMB.host or not XMB.uiReady then
            return
        end
        XMB.positionDirty = true
        XMB:RequestLayout()
        if event == "PLAYER_ENTERING_WORLD" then
            XMB:ApplyVisibility()
        end
    elseif event == "GROUP_ROSTER_UPDATE" or event == "GROUP_JOINED" or event == "GROUP_LEFT" then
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
        if XMB.moving then
            XMB:StopMove()
        end
        -- Queue layout/visibility/scale on CombatGate so combat never writes secure attributes.
        if XMB.host then
            CF.QueueBarRefresh()
        end
    end
end)
