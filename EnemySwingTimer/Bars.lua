-- Enemy Swing Timer - nameplate bars, cast bar avoidance, combo points.

local _, EST = ...

local issecret = EST.issecret
local Is = EST.Is

local STALE_RATIO    = 1.5    -- hide the bar after this many intervals
local FLASH_DURATION = 0.3
local FALLBACK_DROP  = 18     -- cast bar area, when it can't be measured
local WHITE          = "Interface\\Buttons\\WHITE8X8"

local bars = {}               -- [nameplateN] = bar
local pool = {}               -- unused bars
local styleVersion = 1

------------------------------------------------------------
-- TEXTURES AND SOUNDS
------------------------------------------------------------

local TEXTURES = {
    { "Flat",     WHITE },
    { "Smooth",   "Interface\\TargetingFrame\\UI-StatusBar" },
    { "Classic",  "Interface\\TargetingFrame\\UI-TargetingFrame-BarFill" },
    { "Beveled",  "Interface\\PaperDollInfoFrame\\UI-Character-Skills-Bar" },
}

local SOUNDS = {
    { "Raid warning", 8959 },
    { "Ready check",  8960 },
    { "Map ping",     3175 },
    { "Whisper",      3081 },
    { "Click",        856 },
}

EST.SOUND_NAMES = {}

for i, entry in ipairs(SOUNDS) do
    EST.SOUND_NAMES[i] = entry[1]
end

local function SharedMedia()
    return LibStub and LibStub("LibSharedMedia-3.0", true)
end

-- Built-in textures, then anything other addons share.
function EST.TextureNames()
    local names, seen = {}, {}

    for i, entry in ipairs(TEXTURES) do
        names[i] = entry[1]
        seen[entry[1]] = true
    end

    local media = SharedMedia()

    if media then
        for _, name in ipairs(media:List("statusbar")) do
            if not seen[name] then
                names[#names + 1] = name
            end
        end
    end

    return names
end

local function TexturePath(name)
    for _, entry in ipairs(TEXTURES) do
        if entry[1] == name then
            return entry[2]
        end
    end

    local media = SharedMedia()

    return media and media:Fetch("statusbar", name, true) or WHITE
end

function EST.PlayAlert()
    for _, entry in ipairs(SOUNDS) do
        if entry[1] == EST.DB.soundName then
            pcall(PlaySound, entry[2])
            return
        end
    end

    pcall(PlaySound, SOUNDS[1][2])
end

------------------------------------------------------------
-- BAR CREATION AND STYLE
------------------------------------------------------------

-- Four thin edges, so a translucent interior never shows the border color.
local function CreateEdges(frame, layer)
    local edges = {}

    for i = 1, 4 do
        edges[i] = frame:CreateTexture(nil, layer or "BORDER")
    end

    return edges
end

local function LayoutEdges(edges, owner, size, r, g, b, a)
    local top, bottom, left, right = edges[1], edges[2], edges[3], edges[4]

    for i = 1, 4 do
        edges[i]:ClearAllPoints()
        edges[i]:SetColorTexture(r, g, b, a)
        edges[i]:SetShown(size > 0)
    end

    if size <= 0 then
        return
    end

    top:SetPoint("BOTTOMLEFT", owner, "TOPLEFT", -size, 0)
    top:SetPoint("BOTTOMRIGHT", owner, "TOPRIGHT", size, 0)
    top:SetHeight(size)
    bottom:SetPoint("TOPLEFT", owner, "BOTTOMLEFT", -size, 0)
    bottom:SetPoint("TOPRIGHT", owner, "BOTTOMRIGHT", size, 0)
    bottom:SetHeight(size)
    left:SetPoint("TOPRIGHT", owner, "TOPLEFT", 0, 0)
    left:SetPoint("BOTTOMRIGHT", owner, "BOTTOMLEFT", 0, 0)
    left:SetWidth(size)
    right:SetPoint("TOPLEFT", owner, "TOPRIGHT", 0, 0)
    right:SetPoint("BOTTOMLEFT", owner, "BOTTOMRIGHT", 0, 0)
    right:SetWidth(size)
end

EST.CreateEdges = CreateEdges
EST.LayoutEdges = LayoutEdges

function EST.CreateBar(parent)
    local bar = CreateFrame("Frame", nil, parent or UIParent)

    bar:SetSize(100, 6)
    bar:Hide()

    bar.bg = bar:CreateTexture(nil, "BACKGROUND")
    bar.bg:SetAllPoints()
    bar.edges = CreateEdges(bar)

    local fill = CreateFrame("StatusBar", nil, bar)

    fill:SetAllPoints()
    fill:SetStatusBarTexture(WHITE)
    fill:SetMinMaxValues(0, 1)
    fill:SetValue(0)
    bar.fill = fill
    bar.texturePath = WHITE

    -- Bright line on the leading edge of the fill.
    bar.spark = fill:CreateTexture(nil, "OVERLAY")

    bar.flashTex = fill:CreateTexture(nil, "OVERLAY", nil, 2)
    bar.flashTex:SetAllPoints(bar)
    bar.flashTex:SetColorTexture(1, 1, 1, 1)
    bar.flashTex:SetAlpha(0)

    -- Where a parry-hasted swing would land.
    bar.marker = fill:CreateTexture(nil, "OVERLAY", nil, 3)
    bar.marker:SetColorTexture(0.25, 0.9, 1, 1)
    bar.marker:Hide()

    bar.text = fill:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")

    return bar
end

local function ApplyColor(bar)
    local db = EST.DB
    local c, w, t = db.color, db.warnColor, bar.blend or 0
    local r = c.r + (w.r - c.r) * t
    local g = c.g + (w.g - c.g) * t
    local b = c.b + (w.b - c.b) * t

    if bar.grayed then
        local gray = (r + g + b) / 3

        r = r + (gray - r) * 0.75
        g = g + (gray - g) * 0.75
        b = b + (gray - b) * 0.75
    end

    if db.style == "LINE" then
        bar.fill:SetStatusBarColor(r, g, b, 0)
        bar.spark:SetColorTexture(r, g, b, 1)
    else
        bar.fill:SetStatusBarColor(r, g, b, db.opacity)
        bar.spark:SetColorTexture(1, 1, 1, 0.9)
    end
end

function EST.ApplyStyle(bar)
    local db = EST.DB
    local line = db.style == "LINE"

    bar.blend = 0
    bar.shownText = nil
    bar.markerX = nil
    bar.estimatedState = nil   -- makes ShowBar re-apply the look

    local path = TexturePath(db.texture)

    if bar.texturePath ~= path then
        bar.texturePath = path
        bar.fill:SetStatusBarTexture(path)
    end

    local bg, edge = db.bgColor, db.borderColor

    bar.bg:SetColorTexture(bg.r, bg.g, bg.b, db.bgOpacity)
    LayoutEdges(bar.edges, bar, db.borderSize, edge.r, edge.g, edge.b, db.opacity)

    bar.spark:ClearAllPoints()
    bar.spark:SetPoint("CENTER", bar.fill:GetStatusBarTexture(), "RIGHT", 0, 0)
    bar.spark:SetSize(line and 3 or 2, db.height + 2)
    bar.spark:SetShown(line or db.spark)

    bar.marker:SetSize(2, db.height + 4)

    local text = bar.text

    text:SetFont(STANDARD_TEXT_FONT, db.fontSize, "OUTLINE")
    text:ClearAllPoints()

    if db.textPos == "LEFT" then
        text:SetPoint("RIGHT", bar, "LEFT", -4, 0)
    elseif db.textPos == "INSIDE" then
        text:SetPoint("CENTER", bar, "CENTER", 0, 0)
    else
        text:SetPoint("LEFT", bar, "RIGHT", 4, 0)
    end

    text:SetShown(db.text ~= "NONE")

    ApplyColor(bar)
    bar.styleVersion = styleVersion
end

function EST.StyleChanged()
    styleVersion = styleVersion + 1
end

------------------------------------------------------------
-- NAMEPLATE LOOKUP
------------------------------------------------------------

local function Usable(frame)
    if not frame then
        return false
    end

    if frame.IsForbidden then
        local ok, forbidden = pcall(frame.IsForbidden, frame)

        return ok and not issecret(forbidden) and not forbidden
    end

    return true
end

-- Health and cast bar of a nameplate addon's own frame, if it is in use.
local function CustomParts(frame)
    if not Usable(frame) or not Is(frame.IsShown, frame) then
        return nil
    end

    local health = frame.healthBar or frame.Health or frame.HealthBar
    local cast = frame.castBar or frame.Castbar or frame.CastBar

    if Usable(health) then
        return health, Usable(cast) and cast or nil
    end

    return nil
end

-- Returns the nameplate, its health bar, its cast bar, and the area the
-- cast bar occupies. The last two can be nil.
local function GetPlateParts(unit)
    if not (C_NamePlate and C_NamePlate.GetNamePlateForUnit) then
        return nil
    end

    local ok, plate = pcall(C_NamePlate.GetNamePlateForUnit, unit)

    if not ok or not Usable(plate) then
        return nil
    end

    local health, cast = CustomParts(plate.unitFrame)   -- Plater, ElvUI

    if not health then
        health, cast = CustomParts(plate.kui)           -- KuiNameplates
    end

    if health then
        return plate, health, cast, cast
    end

    local unitFrame = plate.UnitFrame

    if not Usable(unitFrame) then
        return plate, plate
    end

    local holder = unitFrame.HealthBarsContainer

    health = Usable(holder) and holder.healthBar or unitFrame.healthBar

    if not Usable(health) then
        health = unitFrame
    end

    -- The default nameplate reserves this area under the health bar
    -- whether or not something is being cast.
    local area = unitFrame.CastBarsContainer

    cast = Usable(area) and area.castBar or unitFrame.castBar
    cast = Usable(cast) and cast or nil

    return plate, health, cast, Usable(area) and area or cast
end

------------------------------------------------------------
-- CAST BAR AVOIDANCE
------------------------------------------------------------

-- idIndex: position of castBarID, which the client never hides.
local function CastFound(idIndex, ok, ...)
    if not ok then
        return false
    end

    local id, name = select(idIndex, ...), (...)

    return issecret(id) or id ~= nil or issecret(name) or name ~= nil
end

local function IsCasting(unit, castBar)
    -- The cast bar lingers after an interrupt, so look at it as well.
    if castBar and Is(castBar.IsVisible, castBar) then
        return true
    end

    if GetCVarBool and castBar then
        local ok, enabled = pcall(GetCVarBool, "nameplateShowCastBars")

        if ok and enabled == false then
            return false
        end
    end

    return (UnitCastingInfo and CastFound(10, pcall(UnitCastingInfo, unit)))
        or (UnitChannelInfo and CastFound(11, pcall(UnitChannelInfo, unit)))
        or false
end

local function Number(ok, value)
    if ok and not issecret(value) and type(value) == "number" then
        return value
    end

    return nil
end

-- How far the cast bar area reaches below the health bar, in pixels.
-- Zero when it isn't below the health bar at all.
local function MeasureDrop(health, area)
    if not area then
        return 0
    end

    local top = Number(pcall(health.GetBottom, health))
    local bottom = Number(pcall(area.GetBottom, area))

    if top and bottom then
        return math.max(0, top - bottom)
    end

    local height = Number(pcall(area.GetHeight, area))

    return height and height > 0 and height + 2 or FALLBACK_DROP
end

-- Vertical offset for something hanging under the health bar.
local function AvoidCast(y, drop, casting)
    local mode = EST.DB.castMode

    if drop > 0 and (mode == "UNDER" or (casting and mode ~= "NONE")) then
        return math.min(y, -drop - 1)
    end

    return y
end

------------------------------------------------------------
-- POSITIONING
------------------------------------------------------------

function EST.LayoutBar(bar, plate, health, drop, casting)
    local db = EST.DB
    local place = db.placement
    local offset = db.offsets[place]
    local x, y = offset.x, offset.y

    bar:ClearAllPoints()
    bar:SetParent(plate)
    bar:SetFrameStrata(plate:GetFrameStrata())
    bar:SetFrameLevel((health:GetFrameLevel() or 1) + 10)
    bar:SetHeight(db.height)

    if place == "LEFT" then
        bar:SetWidth(db.width)
        bar:SetPoint("RIGHT", health, "LEFT", x, y)
        return
    elseif place == "RIGHT" then
        bar:SetWidth(db.width)
        bar:SetPoint("LEFT", health, "RIGHT", x, y)
        return
    end

    local from, to = "TOP", "BOTTOM"

    if place == "ABOVE" then
        from, to = "BOTTOM", "TOP"
    elseif place == "OVER" then
        from, to = "BOTTOM", "BOTTOM"
    else
        y = AvoidCast(y, drop, casting)
    end

    local width = db.widthPct < 100 and Number(pcall(health.GetWidth, health))

    if width and width > 0 then
        bar:SetWidth(width * db.widthPct / 100)
        bar:SetPoint(from, health, to, x, y)
    else
        -- Full width follows the health bar if the nameplate resizes.
        bar:SetPoint(from .. "LEFT", health, to .. "LEFT", x, y)
        bar:SetPoint(from .. "RIGHT", health, to .. "RIGHT", x, y)
    end
end

------------------------------------------------------------
-- BAR POOL
------------------------------------------------------------

function EST.ReleaseBar(unit)
    local bar = bars[unit]

    if not bar then
        return
    end

    bars[unit] = nil
    bar:Hide()
    bar.key = nil
    bar.data = nil
    pcall(bar.ClearAllPoints, bar)
    pcall(bar.SetParent, bar, UIParent)
    pool[#pool + 1] = bar
end

function EST.ReleaseAllBars()
    for unit in pairs(bars) do
        EST.ReleaseBar(unit)
    end
end

local function AcquireBar(unit)
    local bar = table.remove(pool) or EST.CreateBar()

    bar.unit = unit
    bar.key = nil
    bar.styleVersion = nil
    bar.attached = false
    bars[unit] = bar

    return bar
end

function EST.CountBars()
    local shown = 0

    for _, bar in pairs(bars) do
        if bar:IsShown() then
            shown = shown + 1
        end
    end

    return shown, #pool
end

------------------------------------------------------------
-- PER-UNIT REFRESH (about seven times a second)
------------------------------------------------------------

local function ApplyEstimated(bar, estimated)
    if bar.estimatedState == estimated then
        return
    end

    local look = EST.DB.estimatedLook

    bar.estimatedState = estimated
    bar:SetAlpha(estimated and look == "DIM" and 0.6 or 1)
    bar.grayed = estimated and look == "GRAY"
    ApplyColor(bar)
end

function EST.RefreshUnit(unit, now)
    local db = EST.DB
    local bar = bars[unit]
    local data, key

    if db.enabled then
        if EST.testMode and Is(UnitIsUnit, unit, "target") then
            data, key = EST.testData, "test"
        elseif EST.UnitQualifies(unit)
            and (db.showOn == "ALL" or Is(UnitIsUnit, unit, "target")) then

            key = EST.UnitKey(unit)
            data = key and EST.enemyData[key]
        end
    end

    if not key then
        EST.ReleaseBar(unit)
        return
    end

    if data and data.lastSwing and data ~= EST.testData then
        EST.ReadAttackSpeed(unit, data)
    end

    local length = data and EST.SwingLength(data)

    if not length or not data.lastSwing
        or now - data.lastSwing > length * STALE_RATIO then

        if bar then
            bar:Hide()
        end

        return
    end

    bar = bar or AcquireBar(unit)

    if bar.key ~= key then
        bar.key = key
        bar.attached = false
        bar.warned = false
        bar.flashEnd = nil
        bar.flashTex:SetAlpha(0)
    end

    bar.data = data

    if bar.styleVersion ~= styleVersion then
        EST.ApplyStyle(bar)
        bar.attached = false
    end

    local casting = false
    local plate, health, castBar, area

    if db.placement == "BELOW" and db.castMode ~= "NONE" then
        plate, health, castBar, area = GetPlateParts(unit)
        casting = IsCasting(unit, castBar)

        if casting and db.castMode == "HIDE" then
            bar:Hide()
            return
        end
    end

    if bar.casting ~= casting then
        bar.casting = casting
        bar.attached = false
    end

    if not bar.attached then
        if not plate then
            plate, health, castBar, area = GetPlateParts(unit)
        end

        local ok, err = false, nil

        if plate then
            ok, err = pcall(EST.LayoutBar, bar, plate, health,
                MeasureDrop(health, area), casting)

            if not ok then
                EST.Fail("LayoutBar", err)
            end
        end

        if not ok then
            bar:Hide()
            return
        end

        bar.attached = true
    end

    ApplyEstimated(bar, EST.IsEstimated(data))
    bar:Show()
end

------------------------------------------------------------
-- PER-FRAME DRAWING
------------------------------------------------------------

local function UpdateMarker(bar, db, elapsed, length, width)
    local at = db.parryMode == "MARKER" and bar.data.hastedAt

    -- Goes away shortly after that moment if the swing didn't come early.
    if at and elapsed <= at + 0.3 and width and width > 0 then
        local share = math.min(1, at / length)
        local x = (db.style == "DRAIN" and 1 - share or share) * width

        if bar.markerX ~= x then
            bar.markerX = x
            bar.marker:ClearAllPoints()
            bar.marker:SetPoint("CENTER", bar, "LEFT", x, 0)
            bar.marker:Show()
        end
    elseif bar.markerX or bar.marker:IsShown() then
        bar.markerX = nil
        bar.marker:Hide()
    end
end

-- quiet: no sound (used by the settings preview).
function EST.DrawBar(bar, now, quiet)
    local db = EST.DB
    local data = bar.data
    local length = data and EST.SwingLength(data)

    if not length or not data.lastSwing then
        bar:Hide()
        return
    end

    local elapsed = now - data.lastSwing
    local raw = elapsed / length

    if raw > STALE_RATIO then
        bar:Hide()
        return
    end

    local progress = math.max(0, math.min(1, raw))
    local warnAt = db.warnAt / 100

    bar.fill:SetValue(db.style == "DRAIN" and 1 - progress or progress)
    UpdateMarker(bar, db, elapsed, length, Number(pcall(bar.GetWidth, bar)))

    local blend = 0

    if db.colorMode == "WARN" then
        blend = raw >= warnAt and 1 or 0
    elseif db.colorMode == "GRADIENT" then
        -- No change for the first 40% of the swing, then in 5% steps.
        blend = math.max(0, (progress - 0.4) / 0.6)
        blend = math.floor(blend * 20 + 0.5) / 20
    end

    if blend ~= bar.blend then
        bar.blend = blend
        ApplyColor(bar)
    end

    if raw < warnAt then
        bar.warned = false
    elseif not bar.warned then
        bar.warned = true

        if db.flash then
            bar.flashEnd = now + FLASH_DURATION
        end

        -- Only for your target, so a pack doesn't become a drum roll.
        if db.sound and not quiet and Is(UnitIsUnit, bar.unit, "target") then
            EST.PlayAlert()
        end
    end

    if bar.flashEnd then
        local left = bar.flashEnd - now

        bar.flashTex:SetAlpha(math.max(0, 0.8 * left / FLASH_DURATION))

        if left <= 0 then
            bar.flashEnd = nil
        end
    end

    if db.text ~= "NONE" then
        local tenths = math.floor(math.max(0, length - elapsed) * 10 + 0.5)

        if tenths ~= bar.shownText then
            bar.shownText = tenths

            if db.text == "BOTH" then
                bar.text:SetFormattedText("%.1f / %.1f", tenths / 10, length)
            else
                bar.text:SetFormattedText("%.1f", tenths / 10)
            end
        end
    end
end

function EST.UpdateBars(now)
    for _, bar in pairs(bars) do
        if bar:IsShown() then
            EST.DrawBar(bar, now)
        end
    end
end

------------------------------------------------------------
-- COMBO POINTS
------------------------------------------------------------

local COMBO_MAX = 5
local COMBO_GAP = 2

local combo                  -- frame, created on first use
local comboDirty = true      -- target or nameplate changed
local comboStyle, comboPainted, comboCasting

local function ReadComboPoints()
    if GetComboPoints then
        local points = Number(pcall(GetComboPoints, "player", "target"))

        if points then
            return points
        end
    end

    if UnitPower and Enum and Enum.PowerType and Enum.PowerType.ComboPoints then
        return Number(pcall(UnitPower, "player", Enum.PowerType.ComboPoints)) or 0
    end

    return 0
end

EST.ReadComboPoints = ReadComboPoints

function EST.CreateCombo(parent)
    local frame = CreateFrame("Frame", nil, parent or UIParent)

    frame:Hide()
    frame.pips = {}

    for i = 1, COMBO_MAX do
        local pip = frame:CreateTexture(nil, "ARTWORK")

        frame.pips[i] = pip
        pip.border = frame:CreateTexture(nil, "BACKGROUND")
        pip.border:SetPoint("TOPLEFT", pip, "TOPLEFT", -1, 1)
        pip.border:SetPoint("BOTTOMRIGHT", pip, "BOTTOMRIGHT", 1, -1)
    end

    return frame
end

function EST.PaintCombo(frame, points)
    local a = EST.DB.opacity

    for i, pip in ipairs(frame.pips) do
        if i > points then
            pip:SetColorTexture(0.15, 0.15, 0.15, a * 0.6)
        elseif points >= COMBO_MAX then
            pip:SetColorTexture(1, 0.2, 0.1, a)
        else
            pip:SetColorTexture(1, 0.82, 0.1, a)
        end

        pip.border:SetColorTexture(0, 0, 0, a)
    end
end

function EST.LayoutCombo(frame, plate, health, drop, casting)
    local db = EST.DB
    local size = db.comboSize

    frame:ClearAllPoints()
    frame:SetParent(plate)
    frame:SetFrameStrata(plate:GetFrameStrata())
    frame:SetFrameLevel((health:GetFrameLevel() or 1) + 10)
    frame:SetSize(COMBO_MAX * size + (COMBO_MAX - 1) * COMBO_GAP, size)

    for i, pip in ipairs(frame.pips) do
        pip:ClearAllPoints()
        pip:SetPoint("LEFT", frame, "LEFT", (i - 1) * (size + COMBO_GAP), 0)
        pip:SetSize(size, size)
    end

    local barOffset = db.offsets[db.placement].y

    if db.comboPlace == "ABOVE" then
        local y = 3

        if db.placement == "ABOVE" then
            y = math.max(y, barOffset + db.height + db.borderSize + 2)
        end

        frame:SetPoint("BOTTOM", health, "TOP", 0, y)
        return
    end

    local y = -3

    if db.placement == "BELOW" then
        -- Under the swing bar, wherever that currently is.
        y = AvoidCast(barOffset, drop, casting) - db.height - db.borderSize - 2
    else
        y = AvoidCast(y, drop, casting)
    end

    frame:SetPoint("TOP", health, "BOTTOM", 0, y)
end

local function HideCombo()
    if combo and combo:IsShown() then
        combo:Hide()
        pcall(combo.ClearAllPoints, combo)
        pcall(combo.SetParent, combo, UIParent)
    end

    comboDirty = true
end

-- Your combo points, on your target's nameplate. Doesn't depend on that
-- enemy attacking you.
function EST.UpdateCombo()
    local db = EST.DB

    if not db.comboPoints or not db.enabled
        or not (EST.comboClassOK or EST.testMode) then

        HideCombo()
        return
    end

    local points = EST.testMode and 3 or math.min(ReadComboPoints(), COMBO_MAX)
    local unit = points > 0 and EST.FindTargetPlate()

    if not unit
        or not Is(UnitCanAttack, "player", unit)
        or Is(UnitIsDeadOrGhost, unit) then

        HideCombo()
        return
    end

    local casting = false
    local plate, health, castBar, area

    if db.comboPlace == "BELOW" and db.castMode ~= "NONE" then
        plate, health, castBar, area = GetPlateParts(unit)
        casting = IsCasting(unit, castBar)
    end

    if comboDirty or comboStyle ~= styleVersion or comboCasting ~= casting then
        if not plate then
            plate, health, castBar, area = GetPlateParts(unit)
        end

        if not plate then
            HideCombo()
            return
        end

        combo = combo or EST.CreateCombo()

        local ok, err = pcall(EST.LayoutCombo, combo, plate, health,
            MeasureDrop(health, area), casting)

        if not ok then
            EST.Fail("LayoutCombo", err)
            HideCombo()
            return
        end

        comboDirty = false
        comboStyle = styleVersion
        comboCasting = casting
        comboPainted = nil
        combo:Show()
    end

    if points ~= comboPainted then
        comboPainted = points
        EST.PaintCombo(combo, points)
    end
end

-- The target or its nameplate changed.
function EST.ComboChanged()
    comboDirty = true
    EST.UpdateCombo()
end
