-- Enemy Swing Timer - /est debug, and the optional parry-haste data log.
--
-- The cycle log is off unless /est diag turns it on. It saves one short
-- record per completed swing cycle so the parry-haste rule can be checked
-- against real fights with /est debug or /est export.

local _, EST = ...

local issecret = EST.issecret

local MAX_PARRY_LOG = 1500
local MAX_BASE_LOG  = 600
local MAX_NPC_NAMES = 300

local nameCount = 0

local function Round(value, places)
    local scale = 10 ^ places

    return math.floor(value * scale + 0.5) / scale
end

local function Str(value)
    if issecret(value) then
        return "<secret>"
    end

    return tostring(value)
end

function EST.InitDiagnostics()
    local db = EST.DB

    db.parrySession = db.parrySession + 1
    nameCount = 0

    for _ in pairs(db.npcNames) do
        nameCount = nameCount + 1
    end
end

function EST.ClearLog()
    wipe(EST.DB.parryCycles)
    wipe(EST.DB.baseCycles)
    EST.Print("Saved parry data cleared.")
end

------------------------------------------------------------
-- CYCLE LOG
------------------------------------------------------------

-- Your latest ability before a parry, to tell parried abilities from
-- parried auto-attacks.
function EST.LogParryAbility(data, index, now)
    data.parryAbilities = data.parryAbilities or {}
    data.parryAges = data.parryAges or {}

    local age = EST.lastCastTime and now - EST.lastCastTime

    if age and age <= 1 then
        data.parryAbilities[index] = EST.lastCastSpell or 0
        data.parryAges[index] = Round(age, 2)
    else
        data.parryAbilities[index] = 0
        data.parryAges[index] = -1
    end
end

-- Exclusion codes: u = a parry could not be tracked, m = several enemies
-- were attacking, i = speed not trusted yet, r = outside 0.2x-1.6x the
-- interval, s = a parry came after the predicted swing.
local function ExclusionFor(data, gap, clean)
    local interval = data.cycleInterval
    local ratio = gap / interval

    if data.untrackedParry then
        return "u"
    elseif not clean then
        return "m"
    elseif not data.cycleTrusted then
        return "i"
    elseif ratio < 0.2 or ratio > 1.6 then
        return "r"
    elseif data.parryOffsets then
        local _, consistent = EST.PredictCycle(interval, data.parryOffsets)

        if not consistent then
            return "s"
        end
    end

    return nil
end

function EST.LogCycle(data, gap, action, clean)
    local db = EST.DB
    local offsets = data.parryOffsets
    local list = offsets and db.parryCycles or db.baseCycles
    local cap = offsets and MAX_PARRY_LOG or MAX_BASE_LOG

    local entry = {
        s = db.parrySession,
        t = time(),
        n = data.npcID,
        i = Round(data.cycleInterval, 3),
        g = Round(gap, 3),
        a = action,
        x = ExclusionFor(data, gap, clean),
        tr = data.cycleTrusted and 1 or nil,
        e = data.cycleEstimated and 1 or nil,
    }

    if offsets then
        entry.p = {}

        for i, offset in ipairs(offsets) do
            entry.p[i] = Round(offset, 3)
        end

        entry.ab = data.parryAbilities
        entry.ag = data.parryAges
    end

    list[#list + 1] = entry

    if #list > cap then
        table.remove(list, 1)
    end

    if data.npcID and data.name and not db.npcNames[data.npcID]
        and nameCount < MAX_NPC_NAMES then

        db.npcNames[data.npcID] = data.name
        nameCount = nameCount + 1
    end
end

------------------------------------------------------------
-- TEXT WINDOW
------------------------------------------------------------

local textWindow

local function ShowText(text)
    if not textWindow then
        textWindow = EST.CreateWindow("EnemySwingTimerDebugFrame", 580, 460,
            "Copy with Ctrl+A, Ctrl+C")

        local scroll = CreateFrame("ScrollFrame", "EnemySwingTimerDebugScroll",
            textWindow, "UIPanelScrollFrameTemplate")

        scroll:SetPoint("TOPLEFT", 14, -52)
        scroll:SetPoint("BOTTOMRIGHT", -34, 14)

        local edit = CreateFrame("EditBox", nil, scroll)

        edit:SetMultiLine(true)
        edit:SetMaxLetters(0)
        edit:SetAutoFocus(false)
        edit:SetFontObject(ChatFontNormal)
        edit:SetWidth(524)
        edit:SetScript("OnEscapePressed", function() textWindow:Hide() end)
        scroll:SetScrollChild(edit)
        textWindow.edit = edit
    end

    textWindow.edit:SetText(text)
    textWindow:Show()
    textWindow.edit:SetFocus()
    textWindow.edit:HighlightText()
end

------------------------------------------------------------
-- PARRY RULE COMPARISON
------------------------------------------------------------

-- Same as EST.PredictCycle, but a parry can bring the swing all the way
-- down to "right now".
local function PredictNoFloor(interval, offsets)
    local swingAt = interval

    for _, offset in ipairs(offsets) do
        if offset < swingAt then
            swingAt = math.max(offset, swingAt - interval * 0.40)
        end
    end

    return swingAt
end

local function PredictNone(interval)
    return interval
end

-- Typical error in seconds, and the share of the predicted shortening
-- that was actually seen with its standard error.
local function Fit(list, baseMean, predict)
    local n, sse = #list, 0
    local sumA, sumB, sumA2, sumB2, sumAB = 0, 0, 0, 0, 0

    for _, entry in ipairs(list) do
        local swing = predict(entry.i, entry.p)
        local a = baseMean - entry.g / entry.i
        local b = baseMean - swing / entry.i

        sse = sse + (entry.g - swing) ^ 2
        sumA, sumB = sumA + a, sumB + b
        sumA2, sumB2, sumAB = sumA2 + a * a, sumB2 + b * b, sumAB + a * b
    end

    local share, err

    if n > 1 and sumB > 0.0001 then
        share = sumA / sumB

        local rss = math.max(0,
            sumA2 - 2 * share * sumAB + share * share * sumB2)

        err = math.sqrt(rss / (n - 1) / n) / (sumB / n)
    end

    return math.sqrt(sse / n), share, err
end

local function RightAfterAbility(entry)
    for _, age in ipairs(entry.ag) do
        if age >= 0 and age <= 0.35 then
            return true
        end
    end

    return false
end

local function AddParryReport(Add)
    local db = EST.DB

    Add("")
    Add("-- Parry data --")
    Add("Collection: %s (/est diag), session %d",
        db.diagnostics and "on" or "off", db.parrySession)
    Add("Saved cycles: %d with parries, %d without",
        #db.parryCycles, #db.baseCycles)

    local baseSum, baseSq, baseN = 0, 0, 0

    for _, entry in ipairs(db.baseCycles) do
        if entry.tr == 1 and not entry.x and entry.i > 0 then
            local ratio = entry.g / entry.i

            baseN = baseN + 1
            baseSum = baseSum + ratio
            baseSq = baseSq + ratio * ratio
        end
    end

    local all, abilities, autos = {}, {}, {}

    for _, entry in ipairs(db.parryCycles) do
        if entry.tr == 1 and entry.i > 0 and entry.p and #entry.p > 0
            and (entry.x == nil or entry.x == "s") then

            all[#all + 1] = entry

            if entry.ag then
                local list = RightAfterAbility(entry) and abilities or autos

                list[#list + 1] = entry
            end
        end
    end

    if baseN < 10 or #all < 5 then
        Add("Rule comparison needs 10 usable cycles without a parry and 5 with one (now %d and %d).",
            baseN, #all)
        return
    end

    local mean = baseSum / baseN
    local sd = math.sqrt(math.max(0, (baseSq - baseN * mean * mean) / (baseN - 1)))

    Add("Without parries: mean %.3f of the interval, spread %.3f (n=%d)",
        mean, sd, baseN)

    for _, group in ipairs({
        { "All parry cycles", all },
        { "Right after an ability", abilities },
        { "No ability just before", autos },
    }) do
        local label, list = group[1], group[2]

        if #list == 0 then
            Add("%s: none", label)
        else
            local none = Fit(list, mean, PredictNone)
            local floor, share, err = Fit(list, mean, EST.PredictCycle)
            local noFloor = Fit(list, mean, PredictNoFloor)

            Add("%s (n=%d): error with no haste %.2fs, classic rule %.2fs, no-floor rule %.2fs; share of classic shortening seen %s",
                label, #list, none, floor, noFloor,
                share and string.format("%.2f +/- %.2f", share, err) or "n/a")
        end
    end
end

------------------------------------------------------------
-- /est probe: which UNIT_COMBAT results reach addons
------------------------------------------------------------

local MAX_PROBE_KEYS = 40

local probeFrame
local probeCounts, probeOrder = {}, {}

function EST.StartProbe()
    if not probeFrame then
        probeFrame = CreateFrame("Frame")

        probeFrame:SetScript("OnEvent", function(_, _, unit, action)
            local key = Str(unit) .. " | " .. Str(action)

            if probeCounts[key] then
                probeCounts[key] = probeCounts[key] + 1
            elseif #probeOrder < MAX_PROBE_KEYS then
                probeCounts[key] = 1
                probeOrder[#probeOrder + 1] = key
            end
        end)
    end

    pcall(probeFrame.RegisterEvent, probeFrame, "UNIT_COMBAT")
    EST.Print("Probe started. Fight for about 15 seconds, then run /est debug.")
end

------------------------------------------------------------
-- /est debug
------------------------------------------------------------

function EST.ShowDebug()
    if textWindow and textWindow:IsShown() then
        textWindow:Hide()
        return
    end

    local db, stats = EST.DB, EST.stats
    local lines = {}

    local function Add(fmt, ...)
        lines[#lines + 1] = string.format(fmt, ...)
    end

    local version, build, _, toc = GetBuildInfo()

    Add("Enemy Swing Timer %s", EST.VERSION)
    Add("Client %s build %s, interface %s", Str(version), Str(build), Str(toc))
    Add("Errors caught: %d, last: %s", stats.errors, Str(EST.lastError))

    for event, err in pairs(EST.refusedEvents) do
        Add("Refused event %s: %s", event, err)
    end

    Add("")
    Add("-- Swings --")
    Add("Combat signals for you: %d", stats.signals)
    Add("Credited to a single attacker: %d", stats.credited)
    Add("Matched by timing: %d, not credited: %d", stats.matched, stats.unmatched)
    Add("Enemy parries on your target: %d", stats.enemyParries)
    Add("Enemy attack speed: readable %d times, hidden %d times",
        stats.speedReads, stats.speedSecret)
    Add("Hidden enemy GUIDs: %d", stats.secretGuids)

    Add("")
    Add("-- State --")

    local shown, pooled = EST.CountBars()

    Add("In combat: %s, bars shown: %d, spare bars: %d",
        Str(EST.inCombat), shown, pooled)
    Add("Combo points: class ok %s, current %d",
        Str(EST.comboClassOK), EST.ReadComboPoints())

    local count = 0

    for unit in pairs(EST.activeUnits) do
        count = count + 1

        if count <= 10 then
            local key = EST.UnitKey(unit)
            local data = key and EST.enemyData[key]
            local function Speed(value)
                return value and string.format("%.2f", value) or "-"
            end

            Add("%s %s: attacking you %s, speed read %s, measured %s%s",
                unit, EST.SafeName(unit) or "<hidden>",
                Str(EST.UnitQualifies(unit)),
                Speed(data and data.apiInterval), Speed(data and data.interval),
                data and data.trusted and " (trusted)" or "")
        end
    end

    Add("Nameplates: %d", count)

    Add("")
    Add("-- Settings --")

    local keys = {}

    for key, value in pairs(EST.defaults) do
        if type(value) ~= "table" then
            keys[#keys + 1] = key
        end
    end

    table.sort(keys)

    for i, key in ipairs(keys) do
        keys[i] = key .. "=" .. Str(db[key])
    end

    Add("%s", table.concat(keys, ", "))

    AddParryReport(Add)

    if probeFrame then
        Add("")
        Add("-- Probe: UNIT_COMBAT by unit and result --")

        for _, key in ipairs(probeOrder) do
            Add("%s: %d", key, probeCounts[key])
        end
    end

    ShowText(table.concat(lines, "\n"))
end

------------------------------------------------------------
-- /est export
------------------------------------------------------------

local function Join(list, fmt)
    local parts = {}

    for i, value in ipairs(list or {}) do
        parts[i] = string.format(fmt, value)
    end

    return table.concat(parts, ";")
end

function EST.ShowExport()
    local db = EST.DB
    local version, build = GetBuildInfo()

    local lines = {
        string.format("# Enemy Swing Timer %s cycle export (client %s build %s)",
            EST.VERSION, Str(version), Str(build)),
        "# kind: P = 1+ enemy parries, B = none",
        "# excluded: r = outside 0.2x-1.6x interval, s = parry after predicted swing, u = untracked parry, i = interval not trusted, m = several attackers, o = odd damage (2.x)",
        "kind,session,time,npcID,npcName,interval,gap,closing,excluded,trusted,estimated,parryOffsets,abilityIds,abilityAges",
    }

    local function Dump(list, kind, limit)
        for i = math.max(1, #list - limit + 1), #list do
            local e = list[i]
            local name = string.gsub(e.n and db.npcNames[e.n] or "", ",", " ")

            lines[#lines + 1] = table.concat({
                kind, e.s or 0, e.t or 0, e.n or "", name,
                string.format("%.3f", e.i or 0), string.format("%.3f", e.g or 0),
                e.a or "", e.x or "", e.tr or 0, e.e or 0,
                Join(e.p, "%.3f"), Join(e.ab, "%d"), Join(e.ag, "%.2f"),
            }, ",")
        end
    end

    Dump(db.parryCycles, "P", 500)
    Dump(db.baseCycles, "B", 250)

    ShowText(table.concat(lines, "\n"))
end
