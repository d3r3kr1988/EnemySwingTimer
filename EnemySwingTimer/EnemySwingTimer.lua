--[[
    Enemy Swing Timer - core
    WoW Forever (Interface 16001)

    Shows an estimated melee swing timer on the nameplate of every enemy
    that is in combat and targeting you.

    How swings are detected
      The combat log is closed to addons on this client. UNIT_COMBAT for
      "player" still reports each hit, miss, dodge, parry and block, but
      not who caused it, so a swing is credited when exactly one enemy is
      attacking you. The optional multi-enemy mode also matches swings to
      whichever tracked enemy was due.

    How swing speed is known (first match wins)
      1. UnitAttackSpeed, when the client lets addons read it.
      2. The median of that enemy's last three measured gaps.
      3. The speed remembered for that NPC from an earlier fight.

    Files
      EnemySwingTimer.lua  settings, swing tracking, events, commands
      Bars.lua             nameplate bars, cast bar avoidance, combo points
      Options.lua          settings window
      Diagnostics.lua      /est debug, optional cycle log and export

    Nameplate values can be "secret" on this client. A secret value errors
    when compared or tested, so every unit API result goes through Is() or
    EST.issecret() before it is used.
]]

local ADDON_NAME, EST = ...

EST.VERSION = "3.0.0"
EST.PREFIX = "|cffff5555Enemy Swing Timer:|r "

------------------------------------------------------------
-- CONSTANTS
------------------------------------------------------------

local QUALIFY_INTERVAL = 0.15   -- seconds between unit checks
local PRUNE_INTERVAL   = 10     -- seconds between cleanups of old enemies
local PRUNE_AGE        = 60     -- seconds without a swing before cleanup
local MIN_GAP          = 0.25   -- closer swings are one multi-hit attack
local MAX_NPC_ENTRIES  = 2000
local MAX_PLATES       = 40
local DATA_VERSION     = 30

------------------------------------------------------------
-- SETTINGS
------------------------------------------------------------

EST.defaults = {
    enabled = true,
    showOn = "ALL",

    -- Position
    placement = "BELOW",
    castMode = "SLIDE",
    offsets = {
        BELOW = { x = 0,  y = -1 },
        ABOVE = { x = 0,  y = 1 },
        OVER  = { x = 0,  y = 0 },
        LEFT  = { x = -6, y = 0 },
        RIGHT = { x = 6,  y = 0 },
    },
    widthPct = 100,             -- BELOW / ABOVE / OVER, % of the health bar
    width = 100,                -- LEFT / RIGHT, pixels
    height = 6,

    -- Appearance
    style = "FILL",
    texture = "Flat",
    color = { r = 1, g = 0.1, b = 0.1 },
    opacity = 0.85,
    bgColor = { r = 0, g = 0, b = 0 },
    bgOpacity = 0.9,
    borderSize = 1,
    borderColor = { r = 0, g = 0, b = 0 },
    spark = true,
    estimatedLook = "DIM",

    -- Text and alerts
    text = "NONE",
    textPos = "RIGHT",
    fontSize = 10,
    colorMode = "WARN",
    warnColor = { r = 1, g = 0.64, b = 0.64 },
    warnAt = 85,
    flash = false,
    sound = false,
    soundName = "Raid warning",

    -- Extras
    parryMode = "OFF",
    parryAlert = true,
    comboPoints = false,
    comboPlace = "BELOW",
    comboSize = 7,
    multiEnemy = false,
    useThreat = false,
    fillRate = 0,

    -- Data
    diagnostics = false,
    npcIntervals = {},
    parryCycles = {},
    baseCycles = {},
    npcNames = {},
    parrySession = 0,
}

-- Not touched by "Reset to defaults".
local KEEP_ON_RESET = {
    diagnostics = true, npcIntervals = true, parryCycles = true,
    baseCycles = true, npcNames = true, parrySession = true,
}

local ALLOWED = {
    showOn        = { ALL = true, TARGET = true },
    placement     = { BELOW = true, ABOVE = true, OVER = true, LEFT = true, RIGHT = true },
    castMode      = { SLIDE = true, UNDER = true, HIDE = true, NONE = true },
    style         = { FILL = true, DRAIN = true, LINE = true },
    estimatedLook = { DIM = true, GRAY = true, NONE = true },
    text          = { NONE = true, REMAIN = true, BOTH = true },
    textPos       = { LEFT = true, INSIDE = true, RIGHT = true },
    colorMode     = { NONE = true, WARN = true, GRADIENT = true },
    parryMode     = { OFF = true, MARKER = true, ADJUST = true },
    comboPlace    = { BELOW = true, ABOVE = true },
    fillRate      = { [0] = true, [30] = true, [60] = true, [120] = true },
}

EST.RANGE = {
    widthPct   = { 30, 100, 5 },
    width      = { 20, 200, 5 },
    height     = { 2, 20, 1 },
    opacity    = { 0.1, 1, 0.05 },
    bgOpacity  = { 0, 1, 0.05 },
    borderSize = { 0, 3, 1 },
    fontSize   = { 7, 18, 1 },
    warnAt     = { 50, 95, 5 },
    comboSize  = { 4, 14, 1 },
    offset     = { -40, 40, 1 },
}

local DB = {}   -- the real table is picked up on ADDON_LOADED
EST.DB = DB

local npcCount = 0

local function DeepCopy(value)
    if type(value) ~= "table" then
        return value
    end

    local copy = {}

    for k, v in pairs(value) do
        copy[k] = DeepCopy(v)
    end

    return copy
end

-- Converts settings saved by 2.x. Runs once, before defaults are filled in.
local function MigrateFrom2x(db)
    if db.placement ~= nil or db.belowX ~= nil or db.opacity ~= nil then
        local offsets = DeepCopy(EST.defaults.offsets)

        offsets.BELOW.x = tonumber(db.belowX) or offsets.BELOW.x
        offsets.BELOW.y = tonumber(db.belowY) or offsets.BELOW.y
        offsets.RIGHT.x = tonumber(db.offsetX) or offsets.RIGHT.x
        offsets.RIGHT.y = tonumber(db.offsetY) or offsets.RIGHT.y
        db.offsets = offsets

        if db.border == false then
            -- Without the outline the old background was more transparent.
            db.borderSize = 0
            db.bgOpacity = (tonumber(db.opacity) or 0.85) * 0.45
        end

        if db.showText then
            db.text = "REMAIN"
        end

        if db.gradient then
            db.colorMode = "GRADIENT"
        elseif db.urgency == false then
            db.colorMode = "NONE"
        end

        -- 2.x blended the bar color 60% of the way to white near the swing.
        if type(db.color) == "table" then
            local function Lighten(v)
                v = tonumber(v) or 0
                return v + (1 - v) * 0.6
            end

            db.warnColor = {
                r = Lighten(db.color.r),
                g = Lighten(db.color.g),
                b = Lighten(db.color.b),
            }
        end

        if db.parryHaste ~= false then
            if db.parryMeasureOnly == false then
                db.parryMode = "ADJUST"
            elseif db.parryMarker then
                db.parryMode = "MARKER"
            end
        end

        -- Keep collecting for anyone who already has a cycle log.
        if (type(db.parryCycles) == "table" and #db.parryCycles > 0)
            or (type(db.baseCycles) == "table" and #db.baseCycles > 0) then

            db.diagnostics = true
        end
    end

    -- Speeds saved before 2.6 could come from other attackers' swings.
    if (tonumber(db.dataVersion) or 0) < 26 then
        db.npcIntervals = nil
    end

    for _, key in ipairs({
        "belowX", "belowY", "offsetX", "offsetY", "border", "showText",
        "gradient", "urgency", "parryHaste", "parryMeasureOnly",
        "parryMarker", "useCombatLog",
    }) do
        db[key] = nil
    end
end

-- Fills in missing values and replaces anything invalid.
local function Validate(db, defaults)
    for key, default in pairs(defaults) do
        local value = db[key]
        local range = EST.RANGE[key]

        if type(value) ~= type(default) then
            db[key] = DeepCopy(default)
        elseif ALLOWED[key] and not ALLOWED[key][value] then
            db[key] = default
        elseif range and (value < range[1] or value > range[2]) then
            db[key] = default
        elseif type(default) == "table" and next(default) ~= nil then
            Validate(value, default)
        end
    end
end

local function InitializeDB()
    if type(EnemySwingTimerDB) ~= "table" then
        EnemySwingTimerDB = {}
    end

    DB = EnemySwingTimerDB
    EST.DB = DB

    if (tonumber(DB.dataVersion) or 0) < DATA_VERSION then
        MigrateFrom2x(DB)
        DB.dataVersion = DATA_VERSION
    end

    Validate(DB, EST.defaults)

    npcCount = 0

    for _ in pairs(DB.npcIntervals) do
        npcCount = npcCount + 1
    end
end

function EST.ResetToDefaults()
    for key, default in pairs(EST.defaults) do
        if not KEEP_ON_RESET[key] then
            DB[key] = DeepCopy(default)
        end
    end

    EST.RefreshSettings()
end

------------------------------------------------------------
-- STATE
------------------------------------------------------------

local eventFrame = CreateFrame("Frame")

local loaded = false
local updating = false

EST.inCombat = false
EST.testMode = false

local enemyData = {}     -- [enemy key] = swing data
local activeUnits = {}   -- [nameplateN] = true

EST.enemyData = enemyData
EST.activeUnits = activeUnits

EST.testData = { interval = 2, lastSwing = 0, hastedAt = 1.2 }

EST.stats = {
    signals = 0,        -- UNIT_COMBAT events for the player
    credited = 0,       -- swings credited to the only attacker
    matched = 0,        -- swings matched by timing (multi-enemy mode)
    unmatched = 0,      -- swings that could not be credited
    enemyParries = 0,
    secretGuids = 0,
    speedReads = 0,     -- UnitAttackSpeed gave a usable number
    speedSecret = 0,    -- UnitAttackSpeed was hidden
    errors = 0,
}

local stats = EST.stats

EST.refusedEvents = {}

local plateTokens, targetTokens = {}, {}

for i = 1, MAX_PLATES do
    plateTokens[i] = "nameplate" .. i
    targetTokens["nameplate" .. i] = "nameplate" .. i .. "target"
end

------------------------------------------------------------
-- SAFETY HELPERS
------------------------------------------------------------

local issecret = _G.issecretvalue or function()
    return false
end

EST.issecret = issecret

local errorPrinted = false

function EST.Print(text)
    print(EST.PREFIX .. text)
end

function EST.Fail(where, err)
    stats.errors = stats.errors + 1
    EST.lastError = tostring(where) .. ": " .. tostring(err)

    if not errorPrinted then
        errorPrinted = true
        EST.Print("caught an error (" .. EST.lastError
            .. "). Use /est debug for details.")
    end
end

-- Calls a yes/no API. Errors and secret results count as "no".
local function Is(fn, ...)
    if not fn then
        return false
    end

    local ok, value = pcall(fn, ...)

    if not ok or issecret(value) then
        return false
    end

    return value and true or false
end

EST.Is = Is

------------------------------------------------------------
-- UNITS
------------------------------------------------------------

local function UnitQualifies(unit)
    if not Is(UnitExists, unit)
        or not Is(UnitCanAttack, "player", unit)
        or Is(UnitIsDeadOrGhost, unit)
        or not Is(UnitAffectingCombat, unit)
        or not Is(UnitIsUnit, targetTokens[unit] or (unit .. "target"), "player") then

        return false
    end

    if DB.useThreat and UnitThreatSituation then
        local ok, status = pcall(UnitThreatSituation, "player", unit)

        -- Only reject when clearly not on the threat table.
        if ok and not issecret(status) and status == nil then
            return false
        end
    end

    return true
end

EST.UnitQualifies = UnitQualifies

-- A key identifying the enemy behind a nameplate. Creature GUIDs are
-- hidden inside dungeons; there the nameplate token is used instead and
-- its data is dropped when the nameplate goes away.
local function UnitKey(unit)
    local ok, guid = pcall(UnitGUID, unit)

    if not ok then
        return nil
    end

    if issecret(guid) then
        stats.secretGuids = stats.secretGuids + 1
        return unit
    end

    return guid
end

EST.UnitKey = UnitKey

local function SafeName(unit)
    local ok, name = pcall(UnitName, unit)

    if ok and not issecret(name) and type(name) == "string" then
        return name
    end

    return nil
end

EST.SafeName = SafeName

function EST.FindTargetPlate()
    for unit in pairs(activeUnits) do
        if Is(UnitIsUnit, unit, "target") then
            return unit
        end
    end

    return nil
end

local function NpcIDFromKey(key)
    local kind, _, _, _, _, id = strsplit("-", key)

    if kind == "Creature" or kind == "Vehicle" then
        return tonumber(id)
    end

    return nil
end

------------------------------------------------------------
-- SWING SPEED
------------------------------------------------------------

-- The swing length to display, in seconds, or nil when unknown.
local function SwingLength(data)
    local api = data.apiInterval

    if api then
        -- Trust three consistent measured gaps over an API value that
        -- clearly disagrees with them.
        if not (data.trusted and data.interval
            and math.abs(api - data.interval) > data.interval * 0.3) then

            return api
        end
    end

    return data.interval
end

EST.SwingLength = SwingLength

function EST.IsEstimated(data)
    if data.inferred then
        return true
    end

    return data.estimated and not data.apiInterval or false
end

local function ReadAttackSpeed(unit, data)
    if not UnitAttackSpeed then
        return
    end

    local ok, speed = pcall(UnitAttackSpeed, unit)

    if ok and issecret(speed) then
        stats.speedSecret = stats.speedSecret + 1
    elseif ok and type(speed) == "number" and speed >= 0.3 and speed <= 10 then
        stats.speedReads = stats.speedReads + 1
        data.apiInterval = speed
        return
    end

    data.apiInterval = nil
end

EST.ReadAttackSpeed = ReadAttackSpeed

local function RememberInterval(data)
    local id = data.npcID

    if not id or not data.trusted then
        return
    end

    if DB.npcIntervals[id] == nil then
        if npcCount >= MAX_NPC_ENTRIES then
            wipe(DB.npcIntervals)
            npcCount = 0
        end

        npcCount = npcCount + 1
    end

    DB.npcIntervals[id] = math.floor(data.interval * 100 + 0.5) / 100
end

-- Median of three resists one missed or misplaced swing.
local function Median(a, b, c)
    return math.max(math.min(a, b), math.min(math.max(a, b), c))
end

local function LearnGap(data, gap)
    if data.n >= 2
        and (gap > data.interval * 1.6 or gap < data.interval * 0.7) then

        -- Probably a missed swing (out of range, stunned) or someone
        -- else's. Three in a row means the speed really changed.
        data.rejects = data.rejects + 1

        if data.rejects < 3 then
            return
        end

        data.n = 0
        data.trusted = false
    end

    data.rejects = 0

    local list = data.gaps

    if data.n < 3 then
        data.n = data.n + 1
        list[data.n] = gap
    else
        list[1], list[2], list[3] = list[2], list[3], gap
    end

    if data.n == 1 then
        data.interval = gap
    elseif data.n == 2 then
        data.interval = (list[1] + list[2]) / 2
    else
        local a, b, c = list[1], list[2], list[3]

        data.interval = Median(a, b, c)
        data.trusted =
            math.max(a, b, c) - math.min(a, b, c) <= 0.25 * data.interval
    end

    data.estimated = false
    RememberInterval(data)
end

------------------------------------------------------------
-- SWING TRACKING
------------------------------------------------------------

local function GetEnemy(key)
    local data = enemyData[key]

    if not data then
        data = { gaps = {}, n = 0, rejects = 0, npcID = NpcIDFromKey(key) }

        local remembered = data.npcID and DB.npcIntervals[data.npcID]

        if remembered then
            data.interval = remembered
            data.estimated = true
        end

        enemyData[key] = data
    end

    return data
end

-- inferred: matched by timing rather than being the only attacker, so the
-- gap must not teach us anything about this enemy's speed.
local function RecordSwing(key, unit, action, inferred)
    local now = GetTime()
    local data = GetEnemy(key)
    local gap = data.cycleStart and (now - data.cycleStart)

    if gap and gap < MIN_GAP then
        return
    end

    ReadAttackSpeed(unit, data)

    local clean = not inferred and not data.gapDirty

    -- A parried cycle may be shortened by parry haste: never learn from it.
    if gap and clean and not data.parryShortens and gap >= 0.4 and gap <= 10 then
        LearnGap(data, gap)
    end

    if DB.diagnostics and gap and data.cycleInterval then
        data.name = data.name or SafeName(unit)
        EST.LogCycle(data, gap, action, clean)
    end

    data.parryOffsets = nil
    data.parryAbilities = nil
    data.parryAges = nil
    data.parryShortens = nil
    data.untrackedParry = nil
    data.hastedAt = nil

    -- The next cycle is judged against the speed known right now, so a
    -- cycle can never help define its own yardstick.
    data.cycleInterval = data.interval
    data.cycleTrusted = data.trusted
    data.cycleEstimated = data.estimated

    data.gapDirty = inferred
    data.inferred = inferred
    data.cycleStart = now
    data.lastSwing = now

    EST.ForceRefresh()
end

-- Several enemies are attacking: credit the one whose swing was due.
-- Returns nil when it is a close call.
local function MatchSwing(now, attackers)
    local bestKey, bestError, secondError
    local unknownKey, unknownCount = nil, 0

    for key in pairs(attackers) do
        local data = enemyData[key]
        local length = data and data.lastSwing and SwingLength(data)

        if length then
            local elapsed = now - data.lastSwing
            local cycles = math.max(1, math.floor(elapsed / length + 0.5))
            local off = math.abs(elapsed - cycles * length)

            if off <= math.max(0.2, length * 0.12) then
                if not bestError or off < bestError then
                    bestKey, bestError, secondError = key, off, bestError
                elseif not secondError or off < secondError then
                    secondError = off
                end
            end
        else
            unknownKey = key
            unknownCount = unknownCount + 1
        end
    end

    if bestKey then
        if secondError and secondError - bestError < 0.15 then
            return nil
        end

        return bestKey
    end

    if unknownCount == 1 then
        return unknownKey
    end

    return nil
end

local AVOIDED = { DODGE = true, PARRY = true, BLOCK = true, MISS = true }

local attackers = {}   -- reused: [enemy key] = nameplate unit

local function HandlePlayerCombat(action, _, _, school)
    if issecret(action) or type(action) ~= "string" then
        return
    end

    stats.signals = stats.signals + 1

    local isSwing = AVOIDED[action]
        or (action == "WOUND"
            and (school == nil or issecret(school) or school == 1))

    if not isSwing then
        return
    end

    wipe(attackers)

    local count, key, unit = 0, nil, nil

    for plateUnit in pairs(activeUnits) do
        if UnitQualifies(plateUnit) then
            local plateKey = UnitKey(plateUnit)

            if plateKey then
                count = count + 1
                key, unit = plateKey, plateUnit
                attackers[plateKey] = plateUnit
            end
        end
    end

    if count == 0 then
        return
    end

    if count == 1 then
        stats.credited = stats.credited + 1
        RecordSwing(key, unit, action, false)
        return
    end

    local matched = DB.multiEnemy and MatchSwing(GetTime(), attackers) or nil

    -- This swing may belong to any of them, so none of their current gaps
    -- can be trusted for learning.
    for attackerKey in pairs(attackers) do
        if attackerKey ~= matched and enemyData[attackerKey] then
            enemyData[attackerKey].gapDirty = true
        end
    end

    if matched then
        stats.matched = stats.matched + 1
        RecordSwing(matched, attackers[matched], action, true)
    else
        stats.unmatched = stats.unmatched + 1
    end
end

------------------------------------------------------------
-- PARRY HASTE
------------------------------------------------------------

-- Applies the classic parry-haste rule to each parry in a cycle, in order:
-- 40% of the interval comes off the remaining time, never leaving less
-- than 20%. Returns the predicted swing time in seconds after the previous
-- swing, and false when a parry came after that swing was already due.
function EST.PredictCycle(interval, offsets)
    local swingAt = interval
    local floorTime = interval * 0.20
    local cut = interval * 0.40

    for i = 1, #offsets do
        local offset = offsets[i]

        if offset >= swingAt then
            return swingAt, false
        end

        local remaining = swingAt - offset

        if remaining > floorTime then
            swingAt = offset + math.max(remaining - cut, floorTime)
        end
    end

    return swingAt, true
end

-- An enemy nameplate reported PARRY. The event does not say whose attack
-- was parried, so only your current target counts, while it targets you.
local function HandleEnemyParry(unit)
    if DB.parryMode == "OFF" and not DB.diagnostics then
        return
    end

    if not Is(UnitIsUnit, unit, "target") or not UnitQualifies(unit) then
        return
    end

    local key = UnitKey(unit)
    local data = key and enemyData[key]

    if not data or not data.lastSwing then
        return
    end

    local length = SwingLength(data)

    if not length then
        data.untrackedParry = true
        return
    end

    stats.enemyParries = stats.enemyParries + 1

    local now = GetTime()
    local offsets = data.parryOffsets

    if not offsets then
        offsets = {}
        data.parryOffsets = offsets
    end

    if #offsets < 8 then
        offsets[#offsets + 1] = now - data.cycleStart

        if DB.diagnostics then
            EST.LogParryAbility(data, #offsets, now)
        end
    end

    local predicted, consistent = EST.PredictCycle(length, offsets)

    if predicted < length then
        data.parryShortens = true
    end

    data.hastedAt =
        consistent and length - predicted >= 0.15 and predicted or nil

    if DB.parryMode ~= "ADJUST" then
        return
    end

    local remaining = length - (now - data.lastSwing)
    local floorTime = length * 0.20

    if remaining > floorTime then
        local newRemaining = math.max(floorTime, remaining - length * 0.40)

        data.lastSwing = now - (length - newRemaining)
        EST.ForceRefresh()

        if DB.parryAlert then
            EST.Print(string.format(
                "%s parried and is hasted: next swing in about %.1fs.",
                SafeName(unit) or "Enemy", newRemaining))
        end
    end
end

------------------------------------------------------------
-- UPDATE LOOP (combat or preview only)
------------------------------------------------------------

local qualifyElapsed = QUALIFY_INTERVAL
local fillElapsed = 0
local pruneElapsed = 0

function EST.ForceRefresh()
    qualifyElapsed = QUALIFY_INTERVAL
end

local function PruneData(now)
    for key, data in pairs(enemyData) do
        if now - (data.cycleStart or 0) > PRUNE_AGE then
            enemyData[key] = nil
        end
    end
end

local function UpdateAll(elapsed)
    qualifyElapsed = qualifyElapsed + elapsed
    fillElapsed = fillElapsed + elapsed
    pruneElapsed = pruneElapsed + elapsed

    local step = DB.fillRate > 0 and (1 / DB.fillRate) or 0
    local doQualify = qualifyElapsed >= QUALIFY_INTERVAL
    local doFill = fillElapsed >= step

    if not doQualify and not doFill then
        return
    end

    if doFill then
        -- Keep the remainder so the cadence stays even.
        fillElapsed = step > 0 and (fillElapsed % step) or 0
    end

    local now = GetTime()
    local test = EST.testData

    if EST.testMode and now - test.lastSwing >= test.interval then
        test.lastSwing = now
    end

    if doQualify then
        qualifyElapsed = 0

        for unit in pairs(activeUnits) do
            EST.RefreshUnit(unit, now)
        end

        EST.UpdateCombo()
    end

    if doFill then
        EST.UpdateBars(now)
    end

    if pruneElapsed >= PRUNE_INTERVAL then
        pruneElapsed = 0
        PruneData(now)
    end
end

local function OnUpdate(_, elapsed)
    local ok, err = pcall(UpdateAll, elapsed)

    if not ok then
        EST.Fail("OnUpdate", err)
    end
end

local function SetUpdating(on)
    if on ~= updating then
        updating = on
        eventFrame:SetScript("OnUpdate", on and OnUpdate or nil)
    end
end

local function ScanPlates()
    for i = 1, MAX_PLATES do
        local unit = plateTokens[i]

        if Is(UnitExists, unit) then
            activeUnits[unit] = true
        elseif activeUnits[unit] then
            activeUnits[unit] = nil
            EST.ReleaseBar(unit)
        end
    end

    EST.ForceRefresh()
end

local function EnterCombat()
    EST.inCombat = true
    SetUpdating(true)
    ScanPlates()
end

local function LeaveCombat()
    EST.inCombat = false
    EST.ReleaseAllBars()
    wipe(enemyData)
    SetUpdating(EST.testMode)
end

function EST.SetTestMode(on)
    EST.testMode = on and true or false

    if EST.testMode then
        EST.testData.lastSwing = GetTime()
    else
        EST.ReleaseAllBars()
    end

    SetUpdating(EST.testMode or EST.inCombat)
    ScanPlates()
    EST.ComboChanged()
end

function EST.RefreshSettings()
    EST.StyleChanged()
    EST.ForceRefresh()

    if not DB.enabled then
        EST.ReleaseAllBars()
    end

    EST.UpdateCombo()
end

------------------------------------------------------------
-- SLASH COMMANDS
------------------------------------------------------------

local function Toggle(key, label)
    DB[key] = not DB[key]
    EST.RefreshSettings()
    EST.SyncOptions()
    EST.Print(label .. (DB[key] and " on." or " off."))
end

local COMMANDS = {
    show = function()
        DB.enabled = true
        EST.RefreshSettings()
        EST.SyncOptions()
        EST.Print("Enabled.")
    end,

    hide = function()
        DB.enabled = false
        EST.RefreshSettings()
        EST.SyncOptions()
        EST.Print("Disabled.")
    end,

    test = function()
        EST.SetTestMode(not EST.testMode)
        EST.SyncOptions()
        EST.Print(EST.testMode
            and "Preview on. Target an enemy with a nameplate."
            or "Preview off.")
    end,

    combo = function()
        Toggle("comboPoints", "Combo points")

        if DB.comboPoints and not EST.comboClassOK then
            EST.Print("Only rogues, and druids in Cat Form, have combo points.")
        end
    end,

    marker = function()
        DB.parryMode = DB.parryMode == "MARKER" and "OFF" or "MARKER"
        EST.RefreshSettings()
        EST.SyncOptions()
        EST.Print("Parry marker "
            .. (DB.parryMode == "MARKER" and "on." or "off."))
    end,

    threat = function()
        Toggle("useThreat", "Threat check")
    end,

    reset = function()
        wipe(enemyData)
        wipe(DB.npcIntervals)
        npcCount = 0
        EST.ReleaseAllBars()
        EST.Print("Learned swing speeds cleared.")
    end,

    diag = function()
        Toggle("diagnostics", "Parry data collection")
    end,

    debug = function() EST.ShowDebug() end,
    export = function() EST.ShowExport() end,
    probe = function() EST.StartProbe() end,
    parryreset = function() EST.ClearLog() end,

    help = function()
        EST.Print("commands")
        print("  /est - open settings")
        print("  /est show, /est hide - turn the bars on or off")
        print("  /est test - looping preview on your target")
        print("  /est combo, marker, threat - toggle an option")
        print("  /est reset - forget learned swing speeds")
        print("  /est debug - report to include with a bug report")
    end,
}

SLASH_ENEMYSWINGTIMER1 = "/est"

SlashCmdList["ENEMYSWINGTIMER"] = function(message)
    if not loaded then
        return
    end

    message = strlower(strtrim(message or ""))

    if message == "" then
        EST.ToggleOptions()
    else
        (COMMANDS[message] or COMMANDS.help)()
    end
end

function EnemySwingTimer_OnAddonCompartmentClick()
    if loaded then
        EST.ToggleOptions()
    end
end

------------------------------------------------------------
-- EVENTS
------------------------------------------------------------

local function CastStarted(unit)
    -- React right away so the bar never sits on a fresh cast bar.
    if not issecret(unit) and activeUnits[unit] then
        EST.ForceRefresh()
    end
end

local HANDLERS = {
    UNIT_COMBAT = function(unit, action, ...)
        if issecret(unit) then
            return
        end

        if unit == "player" then
            HandlePlayerCombat(action, ...)
        elseif activeUnits[unit]
            and not issecret(action) and action == "PARRY" then

            HandleEnemyParry(unit)
        end
    end,

    UNIT_SPELLCAST_START = CastStarted,
    UNIT_SPELLCAST_CHANNEL_START = CastStarted,

    UNIT_SPELLCAST_SUCCEEDED = function(_, _, spellID)
        if DB.diagnostics then
            EST.lastCastTime = GetTime()
            EST.lastCastSpell = not issecret(spellID)
                and type(spellID) == "number" and spellID or 0
        end
    end,

    NAME_PLATE_UNIT_ADDED = function(unit)
        EST.ReleaseBar(unit)
        enemyData[unit] = nil
        activeUnits[unit] = true
        EST.ForceRefresh()
        EST.ComboChanged()
    end,

    NAME_PLATE_UNIT_REMOVED = function(unit)
        activeUnits[unit] = nil
        enemyData[unit] = nil   -- only set when the GUID was hidden
        EST.ReleaseBar(unit)
        EST.ComboChanged()
    end,

    PLAYER_TARGET_CHANGED = function()
        EST.ForceRefresh()
        EST.ComboChanged()
    end,

    UNIT_POWER_FREQUENT = function() EST.UpdateCombo() end,

    PLAYER_REGEN_DISABLED = EnterCombat,
    PLAYER_REGEN_ENABLED = LeaveCombat,

    PLAYER_ENTERING_WORLD = function()
        local _, class = UnitClass("player")

        EST.comboClassOK = class == "ROGUE" or class == "DRUID"
        ScanPlates()
        EST.ComboChanged()

        if Is(UnitAffectingCombat, "player") then
            EnterCombat()
        elseif EST.inCombat then
            LeaveCombat()
        end
    end,
}

-- These only matter for the player.
local PLAYER_ONLY = {
    UNIT_SPELLCAST_SUCCEEDED = true,
    UNIT_POWER_FREQUENT = true,
}

local function RegisterEvents()
    for event in pairs(HANDLERS) do
        local ok, err

        -- Guarded: a refused event must not stop the addon from loading.
        if PLAYER_ONLY[event] then
            ok, err = pcall(eventFrame.RegisterUnitEvent, eventFrame, event, "player")
        else
            ok, err = pcall(eventFrame.RegisterEvent, eventFrame, event)
        end

        if not ok then
            EST.refusedEvents[event] = tostring(err)
        end
    end
end

eventFrame:RegisterEvent("ADDON_LOADED")

eventFrame:SetScript("OnEvent", function(_, event, ...)
    if event == "ADDON_LOADED" then
        if ... == ADDON_NAME then
            eventFrame:UnregisterEvent("ADDON_LOADED")
            InitializeDB()
            EST.InitDiagnostics()
            loaded = true
            RegisterEvents()
            EST.RegisterOptionsPanel()
        end

        return
    end

    local ok, err = pcall(HANDLERS[event], ...)

    if not ok then
        EST.Fail(event, err)
    end
end)
