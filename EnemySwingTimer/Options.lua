-- Enemy Swing Timer - settings window with a live preview.

local _, EST = ...

local WHITE = "Interface\\Buttons\\WHITE8X8"

local WIDTH, HEIGHT   = 640, 560
local HEADER, FOOTER  = 40, 48
local SIDEBAR         = 132
local PREVIEW_HEIGHT  = 120
local ROW_HEIGHT      = 30
local LABEL_WIDTH     = 142
local CONTROL_WIDTH   = 334

local ACCENT = { 0.86, 0.27, 0.27 }

local window          -- created on first use
local pages = {}
local rows = {}       -- every control row, for syncing

------------------------------------------------------------
-- BUILDING BLOCKS
------------------------------------------------------------

local function Fill(frame, r, g, b, a, layer)
    local texture = frame:CreateTexture(nil, layer or "BACKGROUND")

    texture:SetAllPoints()
    texture:SetColorTexture(r, g, b, a or 1)

    return texture
end

-- 1px outline just inside a frame.
local function Outline(frame, r, g, b)
    local edges = EST.CreateEdges(frame)
    local inner = CreateFrame("Frame", nil, frame)

    inner:SetPoint("TOPLEFT", 1, -1)
    inner:SetPoint("BOTTOMRIGHT", -1, 1)
    EST.LayoutEdges(edges, inner, 1, r, g, b, 1)

    return edges
end

local function Tint(edges, r, g, b)
    for i = 1, 4 do
        edges[i]:SetColorTexture(r, g, b, 1)
    end
end

local function Text(parent, font, text)
    local label = parent:CreateFontString(nil, "OVERLAY", font)

    label:SetText(text or "")

    return label
end

local function Button(parent, width, height, text, onClick)
    local button = CreateFrame("Button", nil, parent)

    button:SetSize(width, height)
    button.fill = Fill(button, 0.17, 0.17, 0.2)
    button.label = Text(button, "GameFontHighlightSmall", text)
    button.label:SetPoint("CENTER")

    function button:Paint()
        if self.selected then
            self.fill:SetColorTexture(ACCENT[1], ACCENT[2], ACCENT[3], 0.85)
        elseif self.hover then
            self.fill:SetColorTexture(0.27, 0.27, 0.31, 1)
        else
            self.fill:SetColorTexture(0.17, 0.17, 0.2, 1)
        end
    end

    button:SetScript("OnEnter", function(self)
        self.hover = true
        self:Paint()
    end)

    button:SetScript("OnLeave", function(self)
        self.hover = false
        self:Paint()
    end)

    button:SetScript("OnClick", onClick)

    return button
end

-- Every change goes through here.
local function Changed()
    EST.RefreshSettings()
    EST.SyncOptions()
end

------------------------------------------------------------
-- ROWS
------------------------------------------------------------

-- opts: label, tip, get, set, enabled (optional function)
local function Row(page, opts)
    local row = CreateFrame("Frame", nil, page)

    page.count = (page.count or 0) + 1
    row:SetSize(LABEL_WIDTH + CONTROL_WIDTH, ROW_HEIGHT)
    row:SetPoint("TOPLEFT", 0, -(page.count - 1) * ROW_HEIGHT)
    row.opts = opts

    local label = Text(row, "GameFontHighlight", opts.label)

    label:SetPoint("LEFT", 0, 0)
    label:SetWidth(LABEL_WIDTH - 8)
    label:SetJustifyH("LEFT")

    if opts.tip then
        row:EnableMouse(true)

        row:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOPLEFT")
            GameTooltip:SetText(opts.label)
            GameTooltip:AddLine(opts.tip, 1, 1, 1, true)
            GameTooltip:Show()
        end)

        row:SetScript("OnLeave", function()
            GameTooltip:Hide()
        end)
    end

    -- Grays the row out and blocks clicks while it has no effect.
    local shield = CreateFrame("Frame", nil, row)

    shield:SetPoint("TOPLEFT", LABEL_WIDTH, 0)
    shield:SetPoint("BOTTOMRIGHT")
    shield:SetFrameLevel(row:GetFrameLevel() + 20)
    shield:EnableMouse(true)
    shield:Hide()
    row.shield = shield

    function row:Sync()
        local enabled = not opts.enabled or opts.enabled(EST.DB)

        self:SetAlpha(enabled and 1 or 0.35)
        self.shield:SetShown(not enabled)
        self:Update(opts.get())
    end

    rows[#rows + 1] = row

    return row
end

-- Shorthand for a row bound directly to one setting.
local function Bind(key, opts)
    opts.get = function() return EST.DB[key] end
    opts.set = function(value) EST.DB[key] = value end

    return opts
end

local function CheckRow(page, opts)
    local row = Row(page, opts)
    local box = CreateFrame("Button", nil, row)

    box:SetSize(18, 18)
    box:SetPoint("LEFT", LABEL_WIDTH, 0)
    Fill(box, 0.12, 0.12, 0.14)
    Outline(box, 0.36, 0.36, 0.4)

    local mark = box:CreateTexture(nil, "ARTWORK")

    mark:SetPoint("TOPLEFT", 4, -4)
    mark:SetPoint("BOTTOMRIGHT", -4, 4)
    mark:SetColorTexture(ACCENT[1], ACCENT[2], ACCENT[3], 1)

    if opts.note then
        local note = Text(row, "GameFontDisableSmall", opts.note)

        note:SetPoint("LEFT", box, "RIGHT", 8, 0)
    end

    box:SetScript("OnClick", function()
        opts.set(not opts.get())
        Changed()
    end)

    function row:Update(value)
        mark:SetShown(value and true or false)
    end
end

-- opts.choices: { { value, label }, ... }, all visible side by side.
local function ChoiceRow(page, opts)
    local row = Row(page, opts)
    local gap = 2
    local count = #opts.choices
    local width = (CONTROL_WIDTH - gap * (count - 1)) / count
    local buttons = {}

    for i, choice in ipairs(opts.choices) do
        local button = Button(row, width, 22, choice[2], function()
            opts.set(choice[1])
            Changed()
        end)

        button:SetPoint("LEFT", LABEL_WIDTH + (i - 1) * (width + gap), 0)
        button.value = choice[1]
        buttons[i] = button
    end

    function row:Update(value)
        for _, button in ipairs(buttons) do
            button.selected = button.value == value
            button:Paint()
        end
    end
end

-- opts.names: function returning the list; for lists of unknown length.
local function PickerRow(page, opts)
    local row = Row(page, opts)

    local function Step(direction)
        local names = opts.names()
        local index = 1

        for i, name in ipairs(names) do
            if name == opts.get() then
                index = i
                break
            end
        end

        opts.set(names[(index - 1 + direction) % #names + 1])
        Changed()

        if opts.picked then
            opts.picked()
        end
    end

    local back = Button(row, 24, 22, "<", function() Step(-1) end)
    local forward = Button(row, 24, 22, ">", function() Step(1) end)

    back:SetPoint("LEFT", LABEL_WIDTH, 0)
    forward:SetPoint("RIGHT", 0, 0)

    local name = Text(row, "GameFontHighlightSmall")

    name:SetPoint("LEFT", back, "RIGHT", 4, 0)
    name:SetPoint("RIGHT", forward, "LEFT", -4, 0)

    function row:Update(value)
        name:SetText(value)
    end
end

local function SliderRow(page, opts)
    local row = Row(page, opts)
    local slider = CreateFrame("Slider", nil, row)
    local syncing = false

    slider:SetOrientation("HORIZONTAL")
    slider:SetSize(CONTROL_WIDTH - 54, 20)
    slider:SetPoint("LEFT", LABEL_WIDTH, 0)

    local track = slider:CreateTexture(nil, "BACKGROUND")

    track:SetPoint("LEFT", 0, 0)
    track:SetPoint("RIGHT", 0, 0)
    track:SetHeight(4)
    track:SetColorTexture(0.26, 0.26, 0.3, 1)

    slider:SetThumbTexture(WHITE)

    local thumb = slider:GetThumbTexture()

    thumb:SetSize(8, 16)
    thumb:SetVertexColor(ACCENT[1], ACCENT[2], ACCENT[3])

    local value = Text(row, "GameFontHighlightSmall")

    value:SetPoint("RIGHT", 0, 0)

    slider:SetScript("OnValueChanged", function(_, raw)
        if syncing then
            return
        end

        local range = opts.range()
        local step = range[3]
        local rounded = math.floor(raw / step + 0.5) * step

        -- Hides float noise such as 0.8500000001.
        rounded = math.floor(rounded * 100 + 0.5) / 100

        if rounded ~= opts.get() then
            opts.set(rounded)
            Changed()
        end
    end)

    function row:Update(current)
        local range = opts.range()

        syncing = true
        slider:SetMinMaxValues(range[1], range[2])
        slider:SetValueStep(range[3])
        slider:SetObeyStepOnDrag(true)
        slider:SetValue(current)
        syncing = false

        local percent = opts.percent

        if type(percent) == "function" then
            percent = percent()
        end

        if percent then
            value:SetText(string.format("%d%%", current * percent + 0.5))
        else
            value:SetText(string.format("%d px", current))
        end
    end
end

local function RangeOf(key)
    return function() return EST.RANGE[key] end
end

local PRESETS = {
    { 1, 0.1, 0.1 }, { 1, 0.45, 0.05 }, { 1, 0.9, 0.05 }, { 0.1, 1, 0.1 },
    { 0.05, 0.9, 1 }, { 0.15, 0.35, 1 }, { 0.7, 0.2, 1 }, { 1, 1, 1 },
}

-- For backgrounds and borders.
local NEUTRALS = {
    { 0, 0, 0 }, { 0.15, 0.15, 0.17 }, { 0.4, 0.4, 0.43 }, { 1, 1, 1 },
    { 0.3, 0.05, 0.05 }, { 0.05, 0.12, 0.3 }, { 0.05, 0.22, 0.1 },
    { 0.8, 0.62, 0.2 },
}

local function PickColor(color)
    local function Set(r, g, b)
        color.r, color.g, color.b = r, g, b
        Changed()
    end

    local oldR, oldG, oldB = color.r, color.g, color.b

    ColorPickerFrame:SetupColorPickerAndShow({
        r = oldR, g = oldG, b = oldB,
        hasOpacity = false,
        swatchFunc = function()
            Set(ColorPickerFrame:GetColorRGB())
        end,
        cancelFunc = function()
            Set(oldR, oldG, oldB)
        end,
    })
end

local function ColorRow(page, key, opts)
    opts.get = function() return EST.DB[key] end

    local row = Row(page, opts)
    local presets = opts.presets or PRESETS

    local custom = CreateFrame("Button", nil, row)

    custom:SetSize(46, 20)
    custom:SetPoint("LEFT", LABEL_WIDTH, 0)

    local current = Fill(custom, 1, 1, 1)

    Outline(custom, 0.6, 0.6, 0.65)
    custom:SetScript("OnClick", function() PickColor(EST.DB[key]) end)

    local swatches = {}

    for i, preset in ipairs(presets) do
        local swatch = CreateFrame("Button", nil, row)

        swatch:SetSize(20, 20)
        swatch:SetPoint("LEFT", LABEL_WIDTH + 62 + (i - 1) * 26, 0)
        Fill(swatch, preset[1], preset[2], preset[3])
        swatch.edges = Outline(swatch, 0, 0, 0)

        swatch:SetScript("OnClick", function()
            local c = EST.DB[key]

            c.r, c.g, c.b = preset[1], preset[2], preset[3]
            Changed()
        end)

        swatches[i] = swatch
    end

    function row:Update(c)
        current:SetColorTexture(c.r, c.g, c.b, 1)

        for i, preset in ipairs(presets) do
            local same = math.abs(c.r - preset[1]) < 0.01
                and math.abs(c.g - preset[2]) < 0.01
                and math.abs(c.b - preset[3]) < 0.01

            Tint(swatches[i].edges, same and 1 or 0.1, same and 1 or 0.1,
                same and 1 or 0.12)
        end
    end
end

------------------------------------------------------------
-- PAGES
------------------------------------------------------------

local function IsSide(db)
    return db.placement == "LEFT" or db.placement == "RIGHT"
end

local function BuildPosition(page)
    CheckRow(page, Bind("enabled", { label = "Show swing timers" }))

    ChoiceRow(page, Bind("showOn", {
        label = "Show on",
        choices = { { "ALL", "Every attacker" }, { "TARGET", "My target only" } },
    }))

    ChoiceRow(page, Bind("placement", {
        label = "Position",
        tip = "Relative to the enemy's health bar. \"Above\" can cover the "
            .. "enemy's name; raise the vertical offset if it does.",
        choices = {
            { "BELOW", "Below" }, { "ABOVE", "Above" }, { "OVER", "On it" },
            { "LEFT", "Left" }, { "RIGHT", "Right" },
        },
    }))

    ChoiceRow(page, Bind("castMode", {
        label = "During enemy casts",
        tip = "The enemy's cast bar appears right under its health bar, the "
            .. "same place as the swing bar. Choose whether the swing bar "
            .. "drops below the cast bar while it is up, always stays below "
            .. "that area, hides, or stays put. Combo points shown below the "
            .. "health bar move out of the way too.",
        enabled = function(db)
            return db.placement == "BELOW"
                or (db.comboPoints and db.comboPlace == "BELOW")
        end,
        choices = {
            { "SLIDE", "Move below" }, { "UNDER", "Always below" },
            { "HIDE", "Hide" }, { "NONE", "Do nothing" },
        },
    }))

    SliderRow(page, {
        label = "Width",
        tip = "A percentage of the health bar, or pixels when the bar is on "
            .. "the left or right.",
        get = function()
            return IsSide(EST.DB) and EST.DB.width or EST.DB.widthPct
        end,
        set = function(value)
            EST.DB[IsSide(EST.DB) and "width" or "widthPct"] = value
        end,
        range = function()
            return EST.RANGE[IsSide(EST.DB) and "width" or "widthPct"]
        end,
        percent = function() return not IsSide(EST.DB) and 1 or nil end,
    })

    SliderRow(page, Bind("height", { label = "Height", range = RangeOf("height") }))

    for _, axis in ipairs({ { "x", "Horizontal offset" }, { "y", "Vertical offset" } }) do
        SliderRow(page, {
            label = axis[2],
            tip = "Remembered separately for each position.",
            get = function()
                return EST.DB.offsets[EST.DB.placement][axis[1]]
            end,
            set = function(value)
                EST.DB.offsets[EST.DB.placement][axis[1]] = value
            end,
            range = RangeOf("offset"),
        })
    end
end

local function BuildAppearance(page)
    ChoiceRow(page, Bind("style", {
        label = "Style",
        tip = "Fill grows until the swing lands. Drain shrinks to nothing. "
            .. "Line is just a moving marker on the background.",
        choices = { { "FILL", "Fill" }, { "DRAIN", "Drain" }, { "LINE", "Line" } },
    }))

    PickerRow(page, Bind("texture", {
        label = "Texture",
        tip = "Also lists textures shared by other addons through "
            .. "LibSharedMedia.",
        names = EST.TextureNames,
        enabled = function(db) return db.style ~= "LINE" end,
    }))

    ColorRow(page, "color", {
        label = "Bar color",
        tip = "Click the wide swatch for any color.",
    })

    SliderRow(page, Bind("opacity", {
        label = "Bar opacity", range = RangeOf("opacity"), percent = 100,
    }))

    ColorRow(page, "bgColor", {
        label = "Background color", presets = NEUTRALS,
    })

    SliderRow(page, Bind("bgOpacity", {
        label = "Background opacity", range = RangeOf("bgOpacity"), percent = 100,
    }))

    SliderRow(page, Bind("borderSize", {
        label = "Border thickness", range = RangeOf("borderSize"),
    }))

    ColorRow(page, "borderColor", {
        label = "Border color", presets = NEUTRALS,
        enabled = function(db) return db.borderSize > 0 end,
    })

    CheckRow(page, Bind("spark", {
        label = "Leading edge", note = "Bright line at the end of the bar",
        enabled = function(db) return db.style ~= "LINE" end,
    }))

    ChoiceRow(page, Bind("estimatedLook", {
        label = "Uncertain timers",
        tip = "How to draw a bar whose speed is remembered from an earlier "
            .. "fight, or whose swing was matched by timing.",
        choices = { { "DIM", "Dimmed" }, { "GRAY", "Grayed" }, { "NONE", "Normal" } },
    }))
end

local function BuildAlerts(page)
    ChoiceRow(page, Bind("text", {
        label = "Time text",
        choices = {
            { "NONE", "Off" }, { "REMAIN", "Remaining" },
            { "BOTH", "Remaining / total" },
        },
    }))

    local function HasText(db)
        return db.text ~= "NONE"
    end

    ChoiceRow(page, Bind("textPos", {
        label = "Text position", enabled = HasText,
        choices = { { "LEFT", "Left" }, { "INSIDE", "Inside" }, { "RIGHT", "Right" } },
    }))

    SliderRow(page, Bind("fontSize", {
        label = "Text size", range = RangeOf("fontSize"), enabled = HasText,
    }))

    SliderRow(page, Bind("warnAt", {
        label = "Warning starts at", range = RangeOf("warnAt"), percent = 1,
        tip = "How far through the swing the color change, flash and sound "
            .. "happen.",
        enabled = function(db)
            return db.colorMode == "WARN" or db.flash or db.sound
        end,
    }))

    ChoiceRow(page, Bind("colorMode", {
        label = "Color change",
        choices = {
            { "NONE", "Off" }, { "WARN", "At the warning" },
            { "GRADIENT", "Gradual" },
        },
    }))

    ColorRow(page, "warnColor", {
        label = "Warning color",
        enabled = function(db) return db.colorMode ~= "NONE" end,
    })

    CheckRow(page, Bind("flash", { label = "Flash" }))

    CheckRow(page, Bind("sound", {
        label = "Sound", note = "For your current target only",
    }))

    PickerRow(page, Bind("soundName", {
        label = "Sound choice",
        names = function() return EST.SOUND_NAMES end,
        picked = EST.PlayAlert,
        enabled = function(db) return db.sound end,
    }))
end

local function BuildExtras(page)
    ChoiceRow(page, Bind("parryMode", {
        label = "Parry haste",
        tip = "An enemy that parries you can swing sooner. Mark shows where "
            .. "that swing would land. Move the bar shortens the timer "
            .. "itself. Not every parry hastes, so treat both as a hint.",
        choices = { { "OFF", "Off" }, { "MARKER", "Mark" }, { "ADJUST", "Move the bar" } },
    }))

    CheckRow(page, Bind("parryAlert", {
        label = "Parry message", note = "Chat message when the bar is moved",
        enabled = function(db) return db.parryMode == "ADJUST" end,
    }))

    CheckRow(page, Bind("comboPoints", {
        label = "Combo points", note = "Rogue, or druid in Cat Form",
        tip = "Shows your combo points on your target's nameplate.",
    }))

    local function HasCombo(db)
        return db.comboPoints
    end

    ChoiceRow(page, Bind("comboPlace", {
        label = "Combo position", enabled = HasCombo,
        choices = { { "BELOW", "Below" }, { "ABOVE", "Above" } },
    }))

    SliderRow(page, Bind("comboSize", {
        label = "Combo size", range = RangeOf("comboSize"), enabled = HasCombo,
    }))

    CheckRow(page, Bind("multiEnemy", {
        label = "Multiple attackers", note = "Experimental",
        tip = "The game doesn't tell addons which enemy hit you, so normally "
            .. "swings only count while a single enemy is attacking. This "
            .. "matches each swing to the enemy that was due. Expect "
            .. "occasional mistakes.",
    }))

    CheckRow(page, Bind("useThreat", {
        label = "Threat check", note = "Skip enemies you have no threat on",
    }))

    ChoiceRow(page, Bind("fillRate", {
        label = "Redraws per second",
        tip = "Max is smoothest. Lower it to save a little processing time.",
        choices = { { 0, "Max" }, { 120, "120" }, { 60, "60" }, { 30, "30" } },
    }))
end

local PAGES = {
    { "Position", BuildPosition },
    { "Appearance", BuildAppearance },
    { "Text and alerts", BuildAlerts },
    { "Extras", BuildExtras },
}

------------------------------------------------------------
-- LIVE PREVIEW
------------------------------------------------------------

local PREVIEW_DROP = 20      -- cast bar area of the mock nameplate
local CAST_EVERY   = 7
local CAST_LENGTH  = 2.5

local function BuildPreview(parent)
    local panel = CreateFrame("Frame", nil, parent)

    Fill(panel, 0.13, 0.15, 0.14)
    Outline(panel, 0.22, 0.22, 0.25)
    panel:SetClipsChildren(true)

    local caption = Text(panel, "GameFontDisableSmall", "Preview")

    caption:SetPoint("TOPLEFT", 8, -7)

    local health = CreateFrame("Frame", nil, panel)

    health:SetSize(150, 14)
    health:SetPoint("TOP", 0, -34)
    Fill(health, 0.62, 0.13, 0.1)
    Outline(health, 0, 0, 0)

    local name = Text(health, "GameFontHighlightSmall", "Enemy")

    name:SetPoint("BOTTOM", health, "TOP", 0, 3)

    local cast = CreateFrame("StatusBar", nil, panel)

    cast:SetPoint("TOPLEFT", health, "BOTTOMLEFT", 0, -3)
    cast:SetPoint("TOPRIGHT", health, "BOTTOMRIGHT", 0, -3)
    cast:SetHeight(PREVIEW_DROP - 4)
    Fill(cast, 0.08, 0.08, 0.08)
    cast:SetStatusBarTexture(WHITE)
    cast:SetStatusBarColor(0.85, 0.62, 0.12, 1)
    cast:SetMinMaxValues(0, 1)
    cast:Hide()

    local spell = Text(cast, "GameFontHighlightSmall", "Enemy cast")

    spell:SetPoint("CENTER")

    local bar = EST.CreateBar(panel)
    local combo = EST.CreateCombo(panel)

    bar.data = { interval = 2.4, lastSwing = 0, hastedAt = 1.5 }

    local started = GetTime()
    local lastCasting

    function panel:Restyle()
        EST.ApplyStyle(bar)
        lastCasting = nil
    end

    panel:SetScript("OnShow", function()
        started = GetTime()
        panel:Restyle()
    end)

    panel:SetScript("OnUpdate", function()
        local db = EST.DB
        local now = GetTime()
        local phase = (now - started) % CAST_EVERY
        local castTime = phase - (CAST_EVERY - CAST_LENGTH)
        local casting = castTime >= 0

        if casting ~= lastCasting then
            lastCasting = casting
            cast:SetShown(casting)
            EST.LayoutBar(bar, panel, health, PREVIEW_DROP, casting)
            EST.LayoutCombo(combo, panel, health, PREVIEW_DROP, casting)
            EST.PaintCombo(combo, 3)
            combo:SetShown(db.comboPoints)
            bar:SetShown(not (casting and db.placement == "BELOW"
                and db.castMode == "HIDE"))
        end

        if casting then
            cast:SetValue(castTime / CAST_LENGTH)
        end

        if now - bar.data.lastSwing >= bar.data.interval then
            bar.data.lastSwing = now
        end

        if bar:IsShown() then
            EST.DrawBar(bar, now, true)
        end
    end)

    return panel
end

------------------------------------------------------------
-- WINDOW
------------------------------------------------------------

-- Shared by the settings and the debug window.
function EST.CreateWindow(globalName, width, height, title)
    local frame = CreateFrame("Frame", globalName, UIParent)

    frame:SetSize(width, height)
    frame:SetPoint("CENTER")
    frame:SetFrameStrata("HIGH")
    frame:SetToplevel(true)
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:Hide()

    Fill(frame, 0.07, 0.07, 0.085, 0.97)
    Outline(frame, 0.24, 0.24, 0.28)

    local header = CreateFrame("Frame", nil, frame)

    header:SetPoint("TOPLEFT", 1, -1)
    header:SetPoint("TOPRIGHT", -1, -1)
    header:SetHeight(HEADER - 1)
    Fill(header, 0.11, 0.11, 0.13)
    header:EnableMouse(true)
    header:RegisterForDrag("LeftButton")
    header:SetScript("OnDragStart", function() frame:StartMoving() end)
    header:SetScript("OnDragStop", function() frame:StopMovingOrSizing() end)

    local label = Text(header, "GameFontNormalLarge", title)

    label:SetPoint("LEFT", 14, 0)
    label:SetTextColor(1, 1, 1)

    local close = Button(header, 24, 24, "X", function() frame:Hide() end)

    close:SetPoint("RIGHT", -7, 0)

    -- Escape closes it.
    tinsert(UISpecialFrames, globalName)

    frame.header = header
    frame.title = label

    return frame
end

local function SelectPage(index)
    for i, page in ipairs(pages) do
        page:SetShown(i == index)
        page.tab.selected = i == index
        page.tab:Paint()
    end
end

local function CreateOptions()
    window = EST.CreateWindow("EnemySwingTimerSettings", WIDTH, HEIGHT,
        "Enemy Swing Timer")

    local version = Text(window.header, "GameFontDisableSmall", EST.VERSION)

    version:SetPoint("LEFT", window.title, "RIGHT", 8, -1)

    local left = SIDEBAR + 16

    window.preview = BuildPreview(window)
    window.preview:SetPoint("TOPLEFT", left, -HEADER - 12)
    window.preview:SetPoint("TOPRIGHT", -16, -HEADER - 12)
    window.preview:SetHeight(PREVIEW_HEIGHT)

    for i, entry in ipairs(PAGES) do
        local page = CreateFrame("Frame", nil, window)

        page:SetPoint("TOPLEFT", left, -HEADER - PREVIEW_HEIGHT - 24)
        page:SetPoint("BOTTOMRIGHT", -16, FOOTER)

        page.tab = Button(window, SIDEBAR - 16, 28, entry[1], function()
            SelectPage(i)
        end)

        page.tab:SetPoint("TOPLEFT", 12, -HEADER - 12 - (i - 1) * 32)
        page.tab.label:ClearAllPoints()
        page.tab.label:SetPoint("LEFT", 10, 0)

        pages[i] = page
        entry[2](page)
    end

    -- Asks for a second click instead of opening a dialog.
    local armed = false

    local reset = Button(window, 140, 24, "Reset to defaults", function(self)
        if armed then
            EST.ResetToDefaults()
            EST.SyncOptions()
        end

        armed = not armed
        self.label:SetText(armed and "Click again to reset" or "Reset to defaults")
    end)

    reset:SetPoint("BOTTOMLEFT", left, 14)

    reset:HookScript("OnLeave", function(self)
        armed = false
        self.label:SetText("Reset to defaults")
    end)

    local test = Button(window, 160, 24, "", function()
        EST.SetTestMode(not EST.testMode)
        EST.SyncOptions()
    end)

    test:SetPoint("BOTTOMRIGHT", -16, 14)
    window.test = test

    window:SetScript("OnHide", function()
        if EST.testMode then
            EST.SetTestMode(false)
        end
    end)

    SelectPage(1)
end

-- Makes every control match the settings.
function EST.SyncOptions()
    if not window then
        return
    end

    for _, row in ipairs(rows) do
        row:Sync()
    end

    window.test.selected = EST.testMode
    window.test.label:SetText(EST.testMode
        and "Stop target preview" or "Preview on my target")
    window.test:Paint()
    window.preview:Restyle()
end

function EST.ToggleOptions()
    if not window then
        CreateOptions()
    end

    if window:IsShown() then
        window:Hide()
    else
        EST.SyncOptions()
        window:Show()
    end
end

-- Entry under Options > AddOns that opens the window.
function EST.RegisterOptionsPanel()
    if not (Settings and Settings.RegisterCanvasLayoutCategory
        and Settings.RegisterAddOnCategory) then

        return
    end

    local panel = CreateFrame("Frame")

    panel:Hide()

    local title = Text(panel, "GameFontNormalLarge", "Enemy Swing Timer")

    title:SetPoint("TOPLEFT", 16, -16)

    local hint = Text(panel, "GameFontHighlight",
        "Settings open in their own window. You can also type /est.")

    hint:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -10)

    local open = Button(panel, 140, 26, "Open settings", function()
        if SettingsPanel and not InCombatLockdown() then
            SettingsPanel:Hide()
        end

        if not (window and window:IsShown()) then
            EST.ToggleOptions()
        end
    end)

    open:SetPoint("TOPLEFT", hint, "BOTTOMLEFT", 0, -14)

    local ok, err = pcall(function()
        Settings.RegisterAddOnCategory(
            Settings.RegisterCanvasLayoutCategory(panel, "Enemy Swing Timer"))
    end)

    if not ok then
        EST.Fail("RegisterOptionsPanel", err)
    end
end
