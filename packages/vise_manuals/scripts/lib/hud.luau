--!nonstrict
-- The HUD. Layout, formatting and visibility are pure functions (testable);
-- draw only paints, and never calls natives (it runs on the render thread).
--
-- Two styles:
--   "full"      Round analog tachometer with a centre gear disc, MANUAL/AUTO
--               mode label, digital MPH in fixed digit slots, and fuel /
--               engine-condition bars with background chips. Shown in any
--               vehicle (manual or automatic).
--   "indicator" GTA VI-inspired compact deep-purple glass card with one large
--               gear number and the pink shift-light accent (dim normally,
--               steady 500 rpm before redline, flashing at redline, steady in
--               top gear), manual-only.
--   "off"       Nothing.
--
-- The full gauge's visual design follows the victory-mods dial reference,
-- drawn with VISE UI primitives and a muted GTA VI-style palette.

local Hud = {}

local MARGIN = 32
local PANEL_W = 96
local PANEL_H = 96
local RADIUS = 20
local ACCENT_W = 26
local ACCENT_H = 3
local GEAR_FONT_PATH = "@/assets/Roboto-Medium.ttf"
local GEAR_FONT_SIZE = 46
local SHIFT_LIGHT_ON_RPM = 500         -- steady at redline - 500 rpm
local SHIFT_LIGHT_FLASH_RPM = 100      -- flash right at the redline (-100 rpm)
local SHIFT_LIGHT_BLINK_PERIOD = 0.4
local SHIFT_LIGHT_BLINK_ON = 0.2
local ACCENT_NORMAL = { 0.88, 0.62, 0.80, 0.96 }
local ACCENT_DIM = { 0.42, 0.34, 0.48, 0.38 }
local ACCENT_REFUSED = { 0.86, 0.40, 0.36, 0.92 }

-- Full gauge (2.0). Base sizes are for a 1080p viewport and scale with
-- viewport height.
local HUD_FONT_PATH = "@/assets/Roboto-Medium.ttf"
local CLUSTER_BASE_HEIGHT = 1080
local CLUSTER_RADIUS = 150
local CLUSTER_BAR_EXTRA = 26
local CLUSTER_PAD = 4
local CLUSTER_READOUT_H = 46
local CLUSTER_START_DEG = 135        -- bottom-left, clockwise over the top
local CLUSTER_SWEEP_DEG = 270        -- ... to bottom-right
local CLUSTER_BAR_FROM_DEG = 125     -- fuel/engine bars curve round the left
local CLUSTER_BAR_TO_DEG = 235
local CLUSTER_SUBS_PER_STEP = 5
local CLUSTER_RING_SEGMENTS = 28
local CLUSTER_RED_SEGMENTS = 6
local CLUSTER_BAR_SEGMENTS = 12
local MPH_PER_MPS = 2.23693629
local VALID_STYLE = { full = true, indicator = true, off = true }
local DIGITS = { "0", "1", "2", "3", "4", "5", "6", "7", "8", "9" }

-- Muted GTA VI-leaning palette: restrained mint, warm sand/coral, soft whites.
local COL_DISC = { 0.032, 0.038, 0.050 }
local COL_RING = { 0.72, 0.74, 0.77 }
local COL_REDLINE = { 0.78, 0.35, 0.37 }
local COL_NEEDLE = { 0.90, 0.91, 0.93 }
local COL_LABEL = { 0.62, 0.65, 0.70 }
local COL_GEAR = { 0.45, 0.72, 0.62 }
local COL_GEAR_ALERT = { 0.82, 0.39, 0.35 }
local COL_WHITE = { 0.89, 0.90, 0.92 }
local COL_ZEROS = { 0.37, 0.39, 0.43 }
local COL_MANUAL = { 0.86, 0.70, 0.46 }
local COL_AUTO = { 0.56, 0.59, 0.64 }
local COL_TRACK = { 0.15, 0.17, 0.21 }
local COL_CHIP_LABEL = { 0.72, 0.74, 0.77 }
local COL_CHIP_BORDER = { 0.78, 0.80, 0.84 }

Hud.MARGIN = MARGIN
Hud.PANEL_W = PANEL_W
Hud.PANEL_H = PANEL_H
Hud.RADIUS = RADIUS
Hud.MPH_PER_MPS = MPH_PER_MPS
Hud.SHIFT_LIGHT_ON_RPM = SHIFT_LIGHT_ON_RPM
Hud.SHIFT_LIGHT_FLASH_RPM = SHIFT_LIGHT_FLASH_RPM
Hud.SHIFT_LIGHT_BLINK_PERIOD = SHIFT_LIGHT_BLINK_PERIOD
Hud.SHIFT_LIGHT_BLINK_ON = SHIFT_LIGHT_BLINK_ON

-- Reverse is "R" when the car has a reverse index.
function Hud.index_text(gear, reverse)
    if type(gear) ~= "number" or gear < 0 then
        return "--"
    end
    if type(reverse) == "number" and reverse >= 0 and gear == reverse then
        return "R"
    end
    return tostring(math.floor(gear))
end

-- The gear number shown in manual: the gear the driver selected.
function Hud.gear_text(telemetry)
    if type(telemetry) ~= "table" then
        return "--"
    end
    return Hud.index_text(telemetry.gear, telemetry.reverse)
end

-- ---------------------------------------------------------------------------
-- Compact-card shift light (restored from 1.3.0)
-- ---------------------------------------------------------------------------
local function redline_within(telemetry, margin_rpm)
    if type(telemetry) ~= "table" or telemetry.readable ~= true then
        return false
    end
    local rpm = tonumber(telemetry.rpm)
    local redline = tonumber(telemetry.redline)
    if not rpm or not redline or redline <= 0 or rpm <= 0 then
        return false
    end
    if rpm ~= rpm or redline ~= redline then
        return false
    end
    return rpm >= redline - margin_rpm
end

-- True when the selected gear is already the highest allowed gear (there is no
-- gear to shift up into, so the shift light stays steady instead of flashing).
function Hud.in_top_gear(telemetry)
    if type(telemetry) ~= "table" then
        return false
    end
    local gear = tonumber(telemetry.gear)
    local max = tonumber(telemetry.max)
    if not gear or not max or max < 0 then
        return false
    end
    return gear >= max
end

-- Absolute RPM margins work better than a percentage for high-revving cars:
-- the indicator comes on 500 rpm before redline and flashes right at redline
-- (100 rpm before, about 1% on most cars). Both values come from the gearbox
-- update (rpm / redline in telemetry).
function Hud.near_redline(telemetry)
    return redline_within(telemetry, SHIFT_LIGHT_ON_RPM)
end

function Hud.redline_flash(telemetry)
    if Hud.in_top_gear(telemetry) then
        return false
    end
    return redline_within(telemetry, SHIFT_LIGHT_FLASH_RPM)
end

-- Blink phase for the shift light: before the flash margin it is steadily on;
-- right at redline it toggles every 0.2 s (2.5 Hz). Without a clock value the
-- light is treated as on (steady warning).
function Hud.shift_light_on(telemetry, clock)
    if not Hud.near_redline(telemetry) then
        return false
    end
    if not Hud.redline_flash(telemetry) then
        return true
    end
    if type(clock) ~= "number" or clock ~= clock then
        return true
    end
    local phase = clock % SHIFT_LIGHT_BLINK_PERIOD
    return phase < SHIFT_LIGHT_BLINK_ON
end

-- HUD style: "full" (round gauge), "indicator" (the compact gear card) or
-- "off". Settings saved before 2.0 have only the boolean `hud`; they keep the
-- old indicator card unless `hud` was off.
function Hud.style(settings)
    if type(settings) == "table" then
        local style = settings.hud_style
        if type(style) == "string" and VALID_STYLE[style] then
            return style
        end
        if settings.hud == false then
            return "off"
        end
    end
    return "indicator"
end

-- The compact indicator card is shown only while driving manual in a car (and
-- when enabled). The full gauge is shown in any vehicle, manual or automatic,
-- and also covers one-gear cars.
function Hud.visible(telemetry, settings)
    local style = Hud.style(settings)
    if style == "off" then
        return false
    end
    if type(telemetry) ~= "table" then
        return false
    end
    if telemetry.ui_blocked == true then
        return false
    end
    if style == "full" then
        return telemetry.in_vehicle == true
    end
    if telemetry.single_gear == true then
        return false
    end
    return telemetry.in_vehicle == true and telemetry.manual == true
end

-- ---------------------------------------------------------------------------
-- Full gauge data (pure helpers, testable without a viewport)
-- ---------------------------------------------------------------------------
local function finite(value)
    return type(value) == "number" and value == value
end

local function clamp(value, low, high)
    if value < low then
        return low
    end
    if value > high then
        return high
    end
    return value
end

-- Digital MPH as an integer.
function Hud.speed_mph(telemetry)
    if type(telemetry) ~= "table" then
        return 0
    end
    local speed = tonumber(telemetry.speed)
    if not finite(speed) then
        return 0
    end
    return math.floor(math.abs(speed) * MPH_PER_MPS + 0.5)
end

-- Digital MPH, three digits with leading zeros (e.g. "057").
function Hud.speed_text(telemetry)
    return string.format("%03d", math.min(Hud.speed_mph(telemetry), 9999))
end

-- How many leading zeros are dimmed (the last digit always stays bright).
function Hud.leading_zeros(text)
    if type(text) ~= "string" then
        return 0
    end
    local count = 0
    for index = 1, #text - 1 do
        if string.sub(text, index, index) ~= "0" then
            break
        end
        count += 1
    end
    return count
end

-- Tachometer scale from the engine's redline: numbers every 1000 rpm, one
-- extra thousand past the redline, and every other thousand numbered above
-- 9000 rpm so the labels do not crowd. `red` is the redline band start as a
-- fraction of the sweep (nil when the redline is unreadable).
function Hud.rpm_scale(redline)
    if finite(redline) and redline >= 1000 then
        local thousands = math.max(math.ceil(redline / 1000), 3) + 1
        local top
        local step
        if thousands > 9 then
            top = math.ceil(thousands / 2) * 2 * 1000
            step = 2000
        else
            top = thousands * 1000
            step = 1000
        end
        return { top = top, step = step, red = redline / top }
    end
    return { top = 8000, step = 1000, red = nil }
end

function Hud.needle_fraction(telemetry, scale)
    if type(telemetry) ~= "table" or type(scale) ~= "table"
        or telemetry.readable ~= true then
        return 0
    end
    local rpm = tonumber(telemetry.rpm)
    local top = tonumber(scale.top)
    if not finite(rpm) or not finite(top) or top <= 0 then
        return 0
    end
    return clamp(rpm / top, 0, 1)
end

-- Manual shows the driver's selected gear; automatic shows the car's own
-- engaged gear (R, 1..n) from the live gearbox snapshot.
function Hud.cluster_gear_text(telemetry)
    if type(telemetry) ~= "table" then
        return "--"
    end
    if telemetry.manual == true then
        return Hud.gear_text(telemetry)
    end
    if telemetry.readable ~= true then
        return "--"
    end
    return Hud.index_text(telemetry.engaged, telemetry.reverse)
end

-- One mode label, always in the same place: "MANUAL" (lit) or "AUTO" (dim).
function Hud.manual_indicator(telemetry)
    if type(telemetry) == "table" and telemetry.manual == true then
        return "MANUAL", true
    end
    return "AUTO", false
end

-- A 0..1 level (fuel / engine health) as a 0..100 percentage; negative, missing
-- or NaN values mean unknown (nil).
function Hud.percent_of(value)
    value = tonumber(value)
    if not finite(value) or value < 0 then
        return nil
    end
    return math.floor(clamp(value, 0, 1) * 100 + 0.5)
end

function Hud.fuel_percent(telemetry)
    if type(telemetry) ~= "table" then
        return nil
    end
    return Hud.percent_of(telemetry.fuel)
end

function Hud.engine_percent(telemetry)
    if type(telemetry) ~= "table" then
        return nil
    end
    return Hud.percent_of(telemetry.engine_health)
end

function Hud.percent_text(percent)
    if not finite(percent) then
        return "--"
    end
    return string.format("%d%%", math.floor(percent + 0.5))
end

local function tone_of(tone, percent)
    if not finite(percent) then
        return tone.unknown[1], tone.unknown[2], tone.unknown[3]
    end
    if percent <= tone.low_at then
        return tone.low[1], tone.low[2], tone.low[3]
    end
    if percent >= tone.high_at then
        return tone.high[1], tone.high[2], tone.high[3]
    end
    return tone.mid[1], tone.mid[2], tone.mid[3]
end

local FUEL_TONES = {
    unknown = { 0.48, 0.51, 0.56 },
    low = { 0.82, 0.43, 0.38 },
    low_at = 15,
    mid = { 0.84, 0.68, 0.44 },
    high = { 0.84, 0.68, 0.44 },
    high_at = 101,
}

local ENGINE_TONES = {
    unknown = { 0.48, 0.51, 0.56 },
    low = { 0.82, 0.41, 0.37 },
    low_at = 29,
    mid = { 0.84, 0.68, 0.42 },
    high = { 0.50, 0.72, 0.60 },
    high_at = 60,
}

function Hud.fuel_tone(percent)
    return tone_of(FUEL_TONES, percent)
end

function Hud.engine_tone(percent)
    return tone_of(ENGINE_TONES, percent)
end

-- Geometry of the full gauge for a viewport corner (same four corners as the
-- compact card). The dial is a circle of `radius` at (cx, cy); fuel and engine
-- bars curve just outside its left side and the two readout chips sit under it.
function Hud.cluster_layout(corner, viewport_w, viewport_h)
    local k = clamp(viewport_h / CLUSTER_BASE_HEIGHT, 0.5, 2.0)
    local radius = CLUSTER_RADIUS * k
    local bar_extra = CLUSTER_BAR_EXTRA * k
    local pad = CLUSTER_PAD * k
    local readout_h = CLUSTER_READOUT_H * k
    local box_w = radius * 2 + bar_extra + pad
    local box_h = radius * 2 + readout_h
    local margin = MARGIN * k
    local x, y
    if corner == "bl" then
        x, y = margin, viewport_h - box_h - margin
    elseif corner == "tr" then
        x, y = viewport_w - box_w - margin, margin
    elseif corner == "tl" then
        x, y = margin, margin
    else
        x, y = viewport_w - box_w - margin, viewport_h - box_h - margin
    end
    return {
        scale = k,
        radius = radius,
        cx = x + bar_extra + radius,
        cy = y + radius,
        x = x,
        y = y,
        w = box_w,
        h = box_h,
        margin = margin,
        readout_y = y + radius * 2 + 13 * k,
    }
end

-- ---------------------------------------------------------------------------
-- Input debug strip
-- ---------------------------------------------------------------------------
local function yes_no(value)
    if value == true then
        return "Y"
    end
    if value == false then
        return "N"
    end
    return "?"
end

local function mode_letter(value)
    if value == true then
        return "M"
    end
    if value == false then
        return "A"
    end
    return "?"
end

local function number_text(value)
    if type(value) == "number" then
        return tostring(math.floor(value))
    end
    return "-"
end

local function down_text(value)
    return value == true and "D" or "-"
end

local function tap_text(value)
    return type(value) == "number" and value > 0 and "T" or "-"
end

-- Input/mode diagnostics for a first test drive. `debug` is the script-side
-- snapshot; `telemetry` is the native plugin's last report, so the panel can
-- show a script/plugin mode disagreement and a missing gearbox match at once.
function Hud.input_debug_lines(debug, telemetry)
    debug = type(debug) == "table" and debug or {}
    telemetry = type(telemetry) == "table" and telemetry or {}
    local header = string.format("IN pad=%s scr=%s plg=%s map=%s evt=%s ui=%s",
        yes_no(debug.pad), mode_letter(debug.script_manual), mode_letter(telemetry.manual),
        tostring(debug.pad_shift or "?"), yes_no(debug.events), yes_no(debug.ui_open))
    local buttons = string.format("B:%s%s X:%s%s PU:%s PD:%s DU:%s DD:%s M:%s",
        down_text(debug.b_down), tap_text(debug.b_flash),
        down_text(debug.x_down), tap_text(debug.x_flash),
        tap_text(debug.up_flash), tap_text(debug.down_flash),
        tap_text(debug.dpad_up_flash), tap_text(debug.dpad_down_flash),
        tap_text(debug.mode_flash))
    local gear = string.format("G sel=%s eng=%s want=%s v=%s id=%s en=%s dry=%s",
        number_text(telemetry.gear), number_text(telemetry.engaged),
        number_text(telemetry.wanted), yes_no(telemetry.valid),
        yes_no(telemetry.identified), yes_no(telemetry.enabled),
        yes_no(telemetry.dry_run))
    local refusal = telemetry.refused == true and tostring(telemetry.reason or "?") or "-"
    local raw = string.format("R min=%s max=%s first=%s rev=%s ref=%s",
        number_text(telemetry.min), number_text(telemetry.max),
        number_text(telemetry.first), number_text(telemetry.reverse), refusal)
    local car = string.format("CAR=%s RT=%.2f CT=%.2f KN=%s last=%s",
        yes_no(telemetry.in_vehicle), tonumber(debug.rt) or 0.0,
        tonumber(telemetry.call_throttle) or 0.0, yes_no(telemetry.throttle_known),
        tostring(debug.last or "-"))
    local pct = "-"
    if type(telemetry.rpm) == "number" and type(telemetry.redline) == "number"
        and telemetry.redline > 0 then
        pct = string.format("%d%%", math.floor(telemetry.rpm / telemetry.redline * 100 + 0.5))
    end
    local rpm_line = string.format("RPM %s / %s (%s)",
        number_text(telemetry.rpm), number_text(telemetry.redline), pct)
    return { header, buttons, gear, raw, car, rpm_line }
end

local cached_font = nil
local cached_measure_text = nil
local cached_measure_font = nil
local cached_measure_w = 0
local cached_measure_h = 0

local function gear_font(ui)
    if cached_font ~= nil then
        return cached_font
    end
    if not ui or type(ui.load_font) ~= "function" then
        return nil
    end
    local ok, font = pcall(ui.load_font, GEAR_FONT_PATH, GEAR_FONT_SIZE)
    if ok and font then
        cached_font = font
        return font
    end
    return nil
end

local function measure(ui, text, font)
    if text == cached_measure_text and font == cached_measure_font then
        return cached_measure_w, cached_measure_h
    end
    if ui and type(ui.measure_text) == "function" then
        local ok, w, h = pcall(ui.measure_text, text, font)
        if ok and type(w) == "number" and type(h) == "number" and w > 0 and h > 0 then
            cached_measure_text = text
            cached_measure_font = font
            cached_measure_w = w
            cached_measure_h = h
            return w, h
        end
    end
    -- Font not built yet (measure_text returns 0,0 on the first frame) or no
    -- measure_text: use the estimate for this frame only and never cache it,
    -- so the card re-measures as soon as the real metrics are available.
    return #text * 10, 18
end

-- ---------------------------------------------------------------------------
-- Full gauge renderer: caches and drawing helpers
-- ---------------------------------------------------------------------------
-- Caches are per `vise.ui` table (one stable table in game, fresh in tests), so
-- after warm-up the steady-state draw does no measure_text/load_font calls and
-- no per-frame geometry allocation.
local cache_ui = nil
local font_cache = {}
local static_measure_cache = {}
local metrics_layout = nil
local metrics_value = nil
local metrics_misses = 0
local percent_cache = {}
local layout_cache_corner, layout_cache_w, layout_cache_h, layout_cache_value = nil, nil, nil, nil
local scale_cache_redline, scale_cache_value = nil, nil
local geo_layout, geo_top, geo_step, geo_red, geo_value = nil, nil, nil, nil, nil

local function cached_layout(corner, viewport_w, viewport_h)
    if layout_cache_value ~= nil and layout_cache_corner == corner
        and layout_cache_w == viewport_w and layout_cache_h == viewport_h then
        return layout_cache_value
    end
    local value = Hud.cluster_layout(corner, viewport_w, viewport_h)
    layout_cache_corner, layout_cache_w, layout_cache_h, layout_cache_value =
        corner, viewport_w, viewport_h, value
    return value
end

local function cached_scale(telemetry)
    local redline = type(telemetry) == "table" and telemetry.redline or nil
    if scale_cache_value ~= nil and scale_cache_redline == redline then
        return scale_cache_value
    end
    local value = Hud.rpm_scale(redline)
    scale_cache_redline, scale_cache_value = redline, value
    return value
end

local function get_font(ui, px)
    local cached = font_cache[px]
    if cached ~= nil then
        if cached == false then
            return nil
        end
        return cached
    end
    if not ui or type(ui.load_font) ~= "function" then
        font_cache[px] = false
        return nil
    end
    local ok, handle = pcall(ui.load_font, HUD_FONT_PATH, px)
    if ok and handle and handle ~= false then
        font_cache[px] = handle
        return handle
    end
    font_cache[px] = false
    return nil
end

-- Measures a static string once. Returns nil while the overlay font is not
-- built yet (measure_text returns 0,0 on the first frame) so nothing is ever
-- cached from a not-ready font.
local function static_measure(ui, px, font, text)
    local bucket = static_measure_cache[px]
    if not bucket then
        bucket = {}
        static_measure_cache[px] = bucket
    end
    local cached = bucket[text]
    if cached then
        return cached[1], cached[2]
    end
    if not ui or type(ui.measure_text) ~= "function" then
        return nil
    end
    local ok, w, h = pcall(ui.measure_text, text, font)
    if ok and type(w) == "number" and type(h) == "number" and w > 0 and h > 0 then
        bucket[text] = { w, h }
        return w, h
    end
    return nil
end

local function reset_render_caches(ui)
    if cache_ui == ui then
        return
    end
    cache_ui = ui
    font_cache = {}
    static_measure_cache = {}
    metrics_layout = nil
    metrics_value = nil
    metrics_misses = 0
    percent_cache = {}
end

local function digit_metrics(ui, px)
    local font = get_font(ui, px)
    local w, h = static_measure(ui, px, font, "0")
    if not w then
        return nil
    end
    return { px = px, font = font, digit_w = w, text_h = h }
end

local function build_metrics(ui, layout)
    local k = layout.scale
    local label_px = math.floor(clamp(20 * k + 0.5, 6, 128))
    local small_px = math.floor(clamp(13 * k + 0.5, 6, 128))
    local gear_px = math.floor(clamp(38 * k + 0.5, 6, 128))
    local speed_px = math.floor(clamp(56 * k + 0.5, 6, 128))
    local readout_px = math.floor(clamp(15 * k + 0.5, 6, 128))

    local label = digit_metrics(ui, label_px)
    local small_digits = digit_metrics(ui, small_px)
    local gear = digit_metrics(ui, gear_px)
    local speed = digit_metrics(ui, speed_px)
    local readout = digit_metrics(ui, readout_px)
    if not (label and small_digits and gear and speed and readout) then
        return nil
    end

    local small_font = small_digits.font
    local manual_w, small_h = static_measure(ui, small_px, small_font, "MANUAL")
    local auto_w = static_measure(ui, small_px, small_font, "AUTO")
    local mph_w = static_measure(ui, small_px, small_font, "MPH")
    if not (manual_w and auto_w and mph_w) then
        return nil
    end

    local readout_font = readout.font
    local fuel_word_w = static_measure(ui, readout_px, readout_font, "FUEL")
    local engine_word_w = static_measure(ui, readout_px, readout_font, "ENGINE")
    local pct_w = static_measure(ui, readout_px, readout_font, "%")
    if not (fuel_word_w and engine_word_w and pct_w) then
        return nil
    end

    local pad = 8 * k
    local inner_gap = 5 * k
    local chip_gap = 8 * k
    local value_area = 3 * readout.digit_w + pct_w
    local fuel_w = pad * 2 + fuel_word_w + inner_gap + value_area
    local engine_w = pad * 2 + engine_word_w + inner_gap + value_area
    local total_w = fuel_w + chip_gap + engine_w
    local left = layout.cx - total_w / 2
    local text_h = readout.text_h
    local chip_h = text_h + 8 * k
    local chip_y = layout.cy + layout.radius
        + (CLUSTER_READOUT_H * k - chip_h) / 2

    return {
        label = label,
        small = { px = small_px, font = small_font, text_h = small_h },
        gear = gear,
        speed = speed,
        readout = { px = readout_px, font = readout_font, digit_w = readout.digit_w,
            text_h = text_h, pct_w = pct_w },
        manual_w = manual_w,
        auto_w = auto_w,
        mph_w = mph_w,
        chips = {
            fuel_x = left,
            fuel_w = fuel_w,
            engine_x = left + fuel_w + chip_gap,
            engine_w = engine_w,
            y = chip_y,
            h = chip_h,
            pad = pad,
            inner_gap = inner_gap,
            value_area = value_area,
        },
    }
end

-- If measure_text never works (unusual host), fall back to estimate sizes
-- after a short grace period so the gauge still draws.
local function build_fallback_metrics(ui, layout)
    local k = layout.scale
    local function approx(px, text)
        local font = get_font(ui, px)
        local dw = px * 0.56
        local th = px
        local w = (type(text) == "string" and #text or 1) * dw
        return font, dw, th, w
    end
    local label_px = math.floor(clamp(20 * k + 0.5, 6, 128))
    local small_px = math.floor(clamp(13 * k + 0.5, 6, 128))
    local gear_px = math.floor(clamp(38 * k + 0.5, 6, 128))
    local speed_px = math.floor(clamp(56 * k + 0.5, 6, 128))
    local readout_px = math.floor(clamp(15 * k + 0.5, 6, 128))
    local label_font, label_dw, label_th = approx(label_px)
    local small_font, small_dw, small_th = approx(small_px)
    local gear_font_, gear_dw, gear_th = approx(gear_px)
    local speed_font_, speed_dw, speed_th = approx(speed_px)
    local readout_font, readout_dw, readout_th = approx(readout_px)
    local fuel_w = 4 * small_dw
    local engine_w = 5 * small_dw
    local pct_w = 0.7 * readout_dw
    local manual_w = 6 * small_dw
    local auto_w = 4 * small_dw
    local mph_w = 3 * small_dw
    local pad = 8 * k
    local inner_gap = 5 * k
    local chip_gap = 8 * k
    local value_area = 3 * readout_dw + pct_w
    local fuel_chip_w = pad * 2 + fuel_w + inner_gap + value_area
    local engine_chip_w = pad * 2 + engine_w + inner_gap + value_area
    local total_w = fuel_chip_w + chip_gap + engine_chip_w
    local left = layout.cx - total_w / 2
    local chip_h = readout_th + 8 * k
    local chip_y = layout.cy + layout.radius
        + (CLUSTER_READOUT_H * k - chip_h) / 2
    return {
        label = { px = label_px, font = label_font, digit_w = label_dw, text_h = label_th },
        small = { px = small_px, font = small_font, text_h = small_th },
        gear = { px = gear_px, font = gear_font_, digit_w = gear_dw, text_h = gear_th },
        speed = { px = speed_px, font = speed_font_, digit_w = speed_dw, text_h = speed_th },
        readout = { px = readout_px, font = readout_font, digit_w = readout_dw,
            text_h = readout_th, pct_w = pct_w },
        manual_w = manual_w,
        auto_w = auto_w,
        mph_w = mph_w,
        chips = {
            fuel_x = left,
            fuel_w = fuel_chip_w,
            engine_x = left + fuel_chip_w + chip_gap,
            engine_w = engine_chip_w,
            y = chip_y,
            h = chip_h,
            pad = pad,
            inner_gap = inner_gap,
            value_area = value_area,
        },
    }
end

local function get_metrics(ui, layout)
    if metrics_value ~= nil and metrics_layout == layout then
        return metrics_value
    end
    local value = build_metrics(ui, layout)
    if value == nil then
        metrics_misses += 1
        if metrics_misses < 30 then
            return nil
        end
        value = build_fallback_metrics(ui, layout)
    end
    metrics_layout = layout
    metrics_value = value
    return value
end

local function arc_points(cx, cy, radius, a0, a1, segments)
    local pts = {}
    local step = (a1 - a0) / segments
    local index = 1
    for i = 0, segments do
        local angle = a0 + step * i
        pts[index] = cx + math.cos(angle) * radius
        pts[index + 1] = cy + math.sin(angle) * radius
        index += 2
    end
    return pts
end

local function dial_geometry(layout, scale)
    if geo_value ~= nil and geo_layout == layout and geo_top == scale.top
        and geo_step == scale.step and geo_red == scale.red then
        return geo_value
    end
    local k = layout.scale
    local cx, cy, R = layout.cx, layout.cy, layout.radius
    local start_rad = math.rad(CLUSTER_START_DEG)
    local sweep_rad = math.rad(CLUSTER_SWEEP_DEG)
    local finish_rad = start_rad + sweep_rad
    local ring_r = R * 0.97

    local ring_pts = arc_points(cx, cy, ring_r, start_rad, finish_rad,
        CLUSTER_RING_SEGMENTS)
    local red_pts = nil
    if finite(scale.red) and scale.red < 1 then
        local red_start = start_rad + sweep_rad * clamp(scale.red, 0, 1)
        red_pts = arc_points(cx, cy, ring_r, red_start, finish_rad, CLUSTER_RED_SEGMENTS)
    end

    local steps = math.max(1, math.floor(scale.top / scale.step + 0.5))
    local total_ticks = steps * CLUSTER_SUBS_PER_STEP
    local major = {}
    local minor = {}
    local mi, ni = 1, 1
    local outer = ring_r - 1.8 * k
    for index = 0, total_ticks do
        local angle = start_rad + sweep_rad * (index / total_ticks)
        local cos_a, sin_a = math.cos(angle), math.sin(angle)
        local is_major = index % CLUSTER_SUBS_PER_STEP == 0
        local length = (is_major and 11.5 or 6.0) * k
        local inner = outer - length
        local x1, y1 = cx + cos_a * inner, cy + sin_a * inner
        local x2, y2 = cx + cos_a * outer, cy + sin_a * outer
        if is_major then
            major[mi], major[mi + 1], major[mi + 2], major[mi + 3] = x1, y1, x2, y2
            mi += 4
        else
            minor[ni], minor[ni + 1], minor[ni + 2], minor[ni + 3] = x1, y1, x2, y2
            ni += 4
        end
    end

    local labels = {}
    for index = 0, steps do
        local angle = start_rad + sweep_rad * (index / steps)
        local value = math.floor(index * scale.step / 1000 + 0.5)
        labels[index + 1] = {
            cx + math.cos(angle) * R * 0.72,
            cy + math.sin(angle) * R * 0.72,
            tostring(value),
        }
    end

    local bar_from = math.rad(CLUSTER_BAR_FROM_DEG)
    local bar_to = math.rad(CLUSTER_BAR_TO_DEG)
    local fuel_pts = arc_points(cx, cy, R + 7 * k, bar_from, bar_to, CLUSTER_BAR_SEGMENTS)
    local engine_pts = arc_points(cx, cy, R + 17 * k, bar_from, bar_to, CLUSTER_BAR_SEGMENTS)

    geo_layout, geo_top, geo_step, geo_red = layout, scale.top, scale.step, scale.red
    geo_value = {
        start_rad = start_rad,
        sweep_rad = sweep_rad,
        ring_pts = ring_pts,
        red_pts = red_pts,
        major = major,
        minor = minor,
        labels = labels,
        fuel_pts = fuel_pts,
        engine_pts = engine_pts,
    }
    return geo_value
end

local function draw_text_font(ui, x, y, text, r, g, b, a, font)
    if font then
        ui.draw_text(x, y, text, r, g, b, a, font)
    else
        ui.draw_text(x, y, text, r, g, b, a)
    end
end

local function stroke_points(ui, pts, r, g, b, a, thickness)
    local count = #pts // 2
    for i = 1, count - 1 do
        local j = (i - 1) * 2
        ui.draw_line(pts[j + 1], pts[j + 2], pts[j + 3], pts[j + 4], r, g, b, a, thickness)
    end
end

local function stroke_segments(ui, segs, r, g, b, a, thickness)
    for i = 1, #segs, 4 do
        ui.draw_line(segs[i], segs[i + 1], segs[i + 2], segs[i + 3], r, g, b, a, thickness)
    end
end

-- Fuel bar colour along the track: muted coral -> sand -> sage.
local function bar_fuel_colour(t)
    if t <= 0.5 then
        local u = t * 2
        return 0.68 + (0.84 - 0.68) * u, 0.34 + (0.66 - 0.34) * u,
            0.31 + (0.40 - 0.31) * u
    end
    local u = t * 2 - 1
    return 0.84 + (0.48 - 0.84) * u, 0.66 + (0.68 - 0.66) * u,
        0.40 + (0.56 - 0.40) * u
end

local function draw_level_bar(ui, pts, fill, thickness, gradient, sr, sg, sb)
    local n = #pts // 2 - 1
    local half = thickness / 2
    stroke_points(ui, pts, COL_TRACK[1], COL_TRACK[2], COL_TRACK[3], 0.55, thickness)
    local end_tx, end_ty = pts[#pts - 1], pts[#pts]
    ui.draw_rect(pts[1] - half, pts[2] - half, thickness, thickness,
        COL_TRACK[1], COL_TRACK[2], COL_TRACK[3], 0.55, half)
    ui.draw_rect(end_tx - half, end_ty - half, thickness, thickness,
        COL_TRACK[1], COL_TRACK[2], COL_TRACK[3], 0.55, half)
    fill = clamp(fill or 0, 0, 1)
    if fill <= 0 then
        return
    end
    local span = n * fill
    local whole = math.floor(span)
    local frac = span - whole
    local r0, g0, b0 = sr, sg, sb
    if gradient then
        r0, g0, b0 = bar_fuel_colour(0)
    end
    ui.draw_rect(pts[1] - half, pts[2] - half, thickness, thickness, r0, g0, b0, 1.0, half)
    for i = 0, whole - 1 do
        local j = i * 2
        local r, g, b = sr, sg, sb
        if gradient then
            r, g, b = bar_fuel_colour((i + 0.5) / n)
        end
        ui.draw_line(pts[j + 1], pts[j + 2], pts[j + 3], pts[j + 4], r, g, b, 1.0, thickness)
    end
    local end_x, end_y
    if frac > 0.01 and whole < n then
        local j = whole * 2
        local x1, y1, x2, y2 = pts[j + 1], pts[j + 2], pts[j + 3], pts[j + 4]
        end_x = x1 + (x2 - x1) * frac
        end_y = y1 + (y2 - y1) * frac
        local r, g, b = sr, sg, sb
        if gradient then
            r, g, b = bar_fuel_colour((whole + frac * 0.5) / n)
        end
        ui.draw_line(x1, y1, end_x, end_y, r, g, b, 1.0, thickness)
    else
        local index = math.min(whole, n)
        end_x, end_y = pts[index * 2 + 1], pts[index * 2 + 2]
    end
    local re, ge, be = sr, sg, sb
    if gradient then
        re, ge, be = bar_fuel_colour(fill)
    end
    ui.draw_rect(end_x - half, end_y - half, thickness, thickness, re, ge, be, 1.0, half)
end

local function percent_value_width(percent, digit_w, pct_w)
    if not finite(percent) then
        return 2 * digit_w
    end
    if percent >= 100 then
        return 3 * digit_w + pct_w
    elseif percent >= 10 then
        return 2 * digit_w + pct_w
    end
    return digit_w + pct_w
end

local function percent_value_text(percent)
    if not finite(percent) then
        return "--"
    end
    local cached = percent_cache[percent]
    if cached == nil then
        cached = tostring(percent) .. "%"
        percent_cache[percent] = cached
    end
    return cached
end

function Hud.draw_cluster(ui, telemetry, settings, viewport_w, viewport_h, clock)
    if not ui or viewport_w <= 0 or viewport_h <= 0 then
        return
    end
    reset_render_caches(ui)
    local settings_table = type(settings) == "table" and settings or {}
    local layout = cached_layout(settings_table.hud_corner or "br", viewport_w, viewport_h)
    local metrics = get_metrics(ui, layout)
    if metrics == nil then
        return -- overlay fonts are still building (first frame only)
    end
    local k = layout.scale
    local cx, cy, R = layout.cx, layout.cy, layout.radius
    local t = type(telemetry) == "table" and telemetry or {}
    local scale = cached_scale(t)
    local geo = dial_geometry(layout, scale)

    -- Faint dark glass disc so the dial stays legible over any scene.
    local disc_r = R * 0.985
    ui.draw_rect(cx - disc_r, cy - disc_r, disc_r * 2, disc_r * 2,
        COL_DISC[1], COL_DISC[2], COL_DISC[3], 0.46, disc_r)

    -- Ring arc with the redline band at its end.
    stroke_points(ui, geo.ring_pts, COL_RING[1], COL_RING[2], COL_RING[3], 0.68, 1.8 * k)
    if geo.red_pts then
        stroke_points(ui, geo.red_pts, COL_REDLINE[1], COL_REDLINE[2], COL_REDLINE[3],
            0.88, 4.2 * k)
    end

    -- Ticks and scale labels in thousands.
    stroke_segments(ui, geo.major, COL_RING[1], COL_RING[2], COL_RING[3], 0.88, 2.2 * k)
    stroke_segments(ui, geo.minor, COL_RING[1], COL_RING[2], COL_RING[3], 0.50, 1.2 * k)
    local label = metrics.label
    local label_font = label.font
    local label_dw = label.digit_w
    local label_th = label.text_h
    for index = 1, #geo.labels do
        local item = geo.labels[index]
        local text = item[3]
        local tw = #text * label_dw
        draw_text_font(ui, item[1] - tw / 2, item[2] - label_th / 2, text,
            COL_LABEL[1], COL_LABEL[2], COL_LABEL[3], 1.0, label_font)
    end

    -- Centre gear disc and ring (muted coral when a shift was refused, i.e.
    -- an upshift at the top allowed gear).
    local refused = t.refused == true
    local manual = t.manual == true
    local gear_cr, gear_cg, gear_cb
    if refused then
        gear_cr, gear_cg, gear_cb = COL_GEAR_ALERT[1], COL_GEAR_ALERT[2], COL_GEAR_ALERT[3]
    else
        gear_cr, gear_cg, gear_cb = COL_GEAR[1], COL_GEAR[2], COL_GEAR[3]
    end
    local gear_r = R * 0.20
    ui.draw_rect(cx - gear_r, cy - gear_r, gear_r * 2, gear_r * 2,
        COL_DISC[1], COL_DISC[2], COL_DISC[3], 0.80, gear_r)
    ui.draw_rect_outline(cx - gear_r, cy - gear_r, gear_r * 2, gear_r * 2,
        gear_cr, gear_cg, gear_cb, 1.0, gear_r, 3.0 * k)
    local gear_text = Hud.cluster_gear_text(t)
    local gear_m = metrics.gear
    local gw = static_measure(ui, gear_m.px, gear_m.font, gear_text) or (#gear_text * gear_m.digit_w)
    draw_text_font(ui, cx - gw / 2, cy - gear_m.text_h / 2 - k, gear_text,
        gear_cr, gear_cg, gear_cb, 1.0, gear_m.font)

    -- One fixed mode label slot left of the gear disc: MANUAL or AUTO.
    local mode_text = manual and "MANUAL" or "AUTO"
    local mode_w = manual and metrics.manual_w or metrics.auto_w
    local small = metrics.small
    local side_y = cy - 8 * k
    if manual then
        draw_text_font(ui, cx - R * 0.52 - mode_w / 2, side_y - small.text_h / 2, mode_text,
            COL_MANUAL[1], COL_MANUAL[2], COL_MANUAL[3], 0.96, small.font)
    else
        draw_text_font(ui, cx - R * 0.52 - mode_w / 2, side_y - small.text_h / 2, mode_text,
            COL_AUTO[1], COL_AUTO[2], COL_AUTO[3], 0.90, small.font)
    end
    -- Units in the mirrored slot on the right.
    draw_text_font(ui, cx + R * 0.52 - metrics.mph_w / 2, side_y - small.text_h / 2, "MPH",
        COL_LABEL[1], COL_LABEL[2], COL_LABEL[3], 0.95, small.font)

    -- Needle from the gear ring out to the ticks.
    local needle_fraction = Hud.needle_fraction(t, scale)
    local needle_angle = geo.start_rad + geo.sweep_rad * needle_fraction
    local nx, ny = math.cos(needle_angle), math.sin(needle_angle)
    local needle_from = gear_r + 3.5 * k
    local needle_to = R * 0.86
    ui.draw_line(cx + nx * needle_from, cy + ny * needle_from,
        cx + nx * needle_to, cy + ny * needle_to,
        COL_NEEDLE[1], COL_NEEDLE[2], COL_NEEDLE[3], 0.95, 2.2 * k)

    -- Digital MPH in fixed digit slots centred on the dial: digits never move
    -- and a leading zero only dims its own slot.
    local speed = metrics.speed
    local slot_w = speed.digit_w
    local speed_font = speed.font
    local mph = math.min(Hud.speed_mph(t), 9999)
    local slot_count = 3
    local d0 = 0
    if mph >= 1000 then
        slot_count = 4
        d0 = math.floor(mph / 1000) % 10
    end
    local d1 = math.floor(mph / 100) % 10
    local d2 = math.floor(mph / 10) % 10
    local d3 = mph % 10
    local dim_count = 0
    if slot_count == 3 then
        if mph < 10 then
            dim_count = 2
        elseif mph < 100 then
            dim_count = 1
        end
    end
    local speed_x = cx - slot_w * slot_count / 2
    local speed_y = cy + R * 0.35
    for slot = 0, slot_count - 1 do
        local digit
        if slot_count == 4 then
            digit = slot == 0 and d0 or (slot == 1 and d1 or (slot == 2 and d2 or d3))
        else
            digit = slot == 0 and d1 or (slot == 1 and d2 or d3)
        end
        local x = speed_x + slot * slot_w
        if slot < dim_count then
            draw_text_font(ui, x, speed_y, DIGITS[digit + 1],
                COL_ZEROS[1], COL_ZEROS[2], COL_ZEROS[3], 0.95, speed_font)
        else
            draw_text_font(ui, x, speed_y, DIGITS[digit + 1],
                COL_WHITE[1], COL_WHITE[2], COL_WHITE[3], 0.98, speed_font)
        end
    end

    -- Fuel and engine-condition bars curved round the dial's left side.
    local fuel_pct = Hud.fuel_percent(t)
    local engine_pct = Hud.engine_percent(t)
    local fuel_fill = fuel_pct and fuel_pct / 100 or 0
    local engine_fill = engine_pct and engine_pct / 100 or 0
    local er, eg, eb = Hud.engine_tone(engine_pct)
    local fr, fg, fb = Hud.fuel_tone(fuel_pct)
    local bar_thickness = 6 * k
    draw_level_bar(ui, geo.fuel_pts, fuel_fill, bar_thickness, true, 1.0, 0.77, 0.36)
    draw_level_bar(ui, geo.engine_pts, engine_fill, bar_thickness, false, er, eg, eb)

    -- Fuel / engine readout chips: fixed widths, semitransparent rounded
    -- backgrounds so the values stay legible over any scene.
    local chips = metrics.chips
    local readout = metrics.readout
    local rfont = readout.font
    local r_digit_w = readout.digit_w
    local r_pct_w = readout.pct_w
    local text_y = chips.y + (chips.h - readout.text_h) / 2
    local label_y = chips.y + (chips.h - readout.text_h) / 2

    -- Fuel chip.
    ui.draw_rect(chips.fuel_x, chips.y, chips.fuel_w, chips.h,
        COL_DISC[1], COL_DISC[2], COL_DISC[3], 0.66, chips.h / 2)
    ui.draw_rect_outline(chips.fuel_x, chips.y, chips.fuel_w, chips.h,
        COL_CHIP_BORDER[1], COL_CHIP_BORDER[2], COL_CHIP_BORDER[3], 0.10,
        chips.h / 2, 1.0 * k)
    draw_text_font(ui, chips.fuel_x + chips.pad, label_y, "FUEL",
        COL_CHIP_LABEL[1], COL_CHIP_LABEL[2], COL_CHIP_LABEL[3], 0.92, rfont)
    local fuel_val = percent_value_text(fuel_pct)
    local fuel_vw = percent_value_width(fuel_pct, r_digit_w, r_pct_w)
    draw_text_font(ui, chips.fuel_x + chips.fuel_w - chips.pad - fuel_vw, text_y, fuel_val,
        fr, fg, fb, 0.98, rfont)

    -- Engine chip.
    ui.draw_rect(chips.engine_x, chips.y, chips.engine_w, chips.h,
        COL_DISC[1], COL_DISC[2], COL_DISC[3], 0.66, chips.h / 2)
    ui.draw_rect_outline(chips.engine_x, chips.y, chips.engine_w, chips.h,
        COL_CHIP_BORDER[1], COL_CHIP_BORDER[2], COL_CHIP_BORDER[3], 0.10,
        chips.h / 2, 1.0 * k)
    draw_text_font(ui, chips.engine_x + chips.pad, label_y, "ENGINE",
        COL_CHIP_LABEL[1], COL_CHIP_LABEL[2], COL_CHIP_LABEL[3], 0.92, rfont)
    local engine_val = percent_value_text(engine_pct)
    local engine_vw = percent_value_width(engine_pct, r_digit_w, r_pct_w)
    draw_text_font(ui, chips.engine_x + chips.engine_w - chips.pad - engine_vw, text_y,
        engine_val, er, eg, eb, 0.98, rfont)
end

function Hud.draw(ui, telemetry, settings, viewport_w, viewport_h, clock)
    if not ui or viewport_w <= 0 or viewport_h <= 0 then
        return
    end
    if Hud.style(settings) == "full" then
        if not Hud.visible(telemetry, settings) then
            return
        end
        Hud.draw_cluster(ui, telemetry, settings, viewport_w, viewport_h, clock)
        return
    end
    if not Hud.visible(telemetry, settings) then
        return
    end

    local corner = settings and settings.hud_corner or "br"
    local x, y = Hud.panel_rect(corner, viewport_w, viewport_h)
    local refused = telemetry.refused == true
    local near_redline = Hud.near_redline(telemetry)
    local light_on = Hud.shift_light_on(telemetry, clock)
    local text = Hud.gear_text(telemetry)

    -- Soft deep-purple shadow, dark purple glass card, muted pink-lilac border.
    ui.draw_rect(x - 2, y + 5, PANEL_W + 4, PANEL_H + 4, 0.025, 0.015, 0.050, 0.28, RADIUS + 2)
    ui.draw_rect(x, y, PANEL_W, PANEL_H, 0.10, 0.085, 0.145, 0.84, RADIUS)
    if refused then
        ui.draw_rect_outline(x, y, PANEL_W, PANEL_H, 0.86, 0.40, 0.36, 0.88, RADIUS, 1.5)
    else
        ui.draw_rect_outline(x, y, PANEL_W, PANEL_H, 0.82, 0.66, 0.82, 0.22, RADIUS, 1.2)
    end

    -- The pink-lilac accent doubles as the shift indicator light (1.3.0
    -- behavior): dim by default, steady normal pink from 500 rpm before
    -- redline, flashing normal pink 0.2 s on / 0.2 s off right at redline,
    -- steady in the top gear. The border and gear number never blink. A
    -- refused shift (upshift at the top allowed gear) turns the accent muted
    -- red.
    local ax = x + (PANEL_W - ACCENT_W) / 2
    local ay = y + 13
    if refused then
        ui.draw_rect(ax, ay, ACCENT_W, ACCENT_H, ACCENT_REFUSED[1], ACCENT_REFUSED[2],
            ACCENT_REFUSED[3], ACCENT_REFUSED[4], 2)
    elseif near_redline and light_on then
        ui.draw_rect(ax, ay, ACCENT_W, ACCENT_H, ACCENT_NORMAL[1], ACCENT_NORMAL[2],
            ACCENT_NORMAL[3], ACCENT_NORMAL[4], 2)
    else
        ui.draw_rect(ax, ay, ACCENT_W, ACCENT_H, ACCENT_DIM[1], ACCENT_DIM[2],
            ACCENT_DIM[3], ACCENT_DIM[4], 2)
    end

    -- The gear number, large and centred, in a soft warm white.
    local font = gear_font(ui)
    local tw, th = measure(ui, text, font)
    local tx = x + (PANEL_W - tw) / 2
    local ty = y + 8 + (PANEL_H - 8 - th) / 2
    local r, g, b = 0.90, 0.89, 0.92
    if refused then
        r, g, b = 0.86, 0.42, 0.38
    end
    if font then
        ui.draw_text(tx, ty, text, r, g, b, 1.0, font)
    else
        ui.draw_text(tx, ty, text, r, g, b, 1.0)
    end
end

function Hud.panel_rect(corner, viewport_w, viewport_h)
    local x, y
    if corner == "bl" then
        x, y = MARGIN, viewport_h - PANEL_H - MARGIN
    elseif corner == "tr" then
        x, y = viewport_w - PANEL_W - MARGIN, MARGIN
    elseif corner == "tl" then
        x, y = MARGIN, MARGIN
    else
        x, y = viewport_w - PANEL_W - MARGIN, viewport_h - PANEL_H - MARGIN
    end
    return x, y
end

-- Top-left diagnostic strip. It is deliberately separate from the HUD: it
-- stays up on foot and before a gearbox has been identified.
function Hud.draw_input_debug(ui, debug, telemetry, viewport_w, viewport_h)
    if not ui or viewport_w <= 0 or viewport_h <= 0 then
        return
    end
    local lines = Hud.input_debug_lines(debug, telemetry)
    local width, height = 420, 138
    local x, y = MARGIN, MARGIN
    ui.draw_rect(x, y, width, height, 0.05, 0.05, 0.06, 0.82, 6)
    ui.draw_rect_outline(x, y, width, height, 1.0, 1.0, 1.0, 0.12, 6, 1.0)

    local mismatch = type(debug) == "table" and debug.script_manual ~= nil
        and type(telemetry) == "table" and telemetry.manual ~= nil
        and debug.script_manual ~= telemetry.manual
    local header = mismatch and { 1.0, 0.35, 0.3 } or { 0.76, 0.79, 0.85 }
    ui.draw_text(x + 10, y + 7, lines[1], header[1], header[2], header[3], 1.0)

    local pressed = type(debug) == "table" and (debug.b_down == true or debug.x_down == true
        or (debug.b_flash or 0) > 0 or (debug.x_flash or 0) > 0
        or (debug.up_flash or 0) > 0 or (debug.down_flash or 0) > 0
        or (debug.dpad_up_flash or 0) > 0 or (debug.dpad_down_flash or 0) > 0
        or (debug.mode_flash or 0) > 0)
    local buttons = pressed and { 1.0, 0.85, 0.35 } or { 0.62, 0.66, 0.72 }
    ui.draw_text(x + 10, y + 28, lines[2], buttons[1], buttons[2], buttons[3], 1.0)

    local bad = type(telemetry) ~= "table" or telemetry.valid ~= true
        or telemetry.identified ~= true
    local gear = bad and { 1.0, 0.42, 0.36 } or { 0.62, 0.82, 0.65 }
    ui.draw_text(x + 10, y + 49, lines[3], gear[1], gear[2], gear[3], 1.0)
    ui.draw_text(x + 10, y + 70, lines[4], 0.70, 0.73, 0.78, 1.0)
    ui.draw_text(x + 10, y + 91, lines[5], gear[1], gear[2], gear[3], 1.0)
    ui.draw_text(x + 10, y + 112, lines[6], 0.70, 0.73, 0.78, 1.0)
end

return Hud
