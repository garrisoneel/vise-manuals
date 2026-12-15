--!nonstrict
-- The gear display. Layout and formatting are pure functions (testable); draw
-- only paints, and never calls natives (it runs on the render thread).
--
-- GTA VI-inspired look: a compact deep-purple glass card with a thin pink/lilac
-- accent and one large gear number. Hidden in automatic and outside a car.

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
local ACCENT_NORMAL = { 0.96, 0.58, 0.86, 0.98 }
local ACCENT_DIM = { 0.42, 0.34, 0.48, 0.38 }

-- Full gauge (2.0): a round analog tachometer whose layout follows the
-- victory-mods dial reference, drawn entirely with VISE UI primitives. Base
-- sizes are for a 1080p viewport and scale with viewport height.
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
local MPH_PER_MPS = 2.23693629
local VALID_STYLE = { full = true, indicator = true, off = true }

Hud.MARGIN = MARGIN
Hud.MPH_PER_MPS = MPH_PER_MPS
Hud.PANEL_W = PANEL_W
Hud.PANEL_H = PANEL_H
Hud.RADIUS = RADIUS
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

-- The gear number shown in manual: the gear the driver selected. Automatic is
-- hidden, so there is no automatic branch here.
function Hud.gear_text(telemetry)
    if type(telemetry) ~= "table" then
        return "--"
    end
    return Hud.index_text(telemetry.gear, telemetry.reverse)
end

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
-- (100 rpm before, about 1% on most cars).
-- Both values come from the gearbox update (rpm / redline in telemetry).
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
-- and also covers one-gear cars (speed, fuel and engine condition are still
-- useful; the stock transmission and HUD-independent one-gear handling are
-- unchanged).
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

-- Digital MPH, three digits with leading zeros (e.g. "057").
function Hud.speed_text(telemetry)
    if type(telemetry) ~= "table" then
        return "000"
    end
    local speed = tonumber(telemetry.speed)
    if not finite(speed) then
        return "000"
    end
    local mph = math.floor(math.abs(speed) * MPH_PER_MPS + 0.5)
    return string.format("%03d", mph)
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

-- "MAN" is the manual indicator light (lit orange in manual, "AUTO" dim in
-- automatic).
function Hud.manual_indicator(telemetry)
    if type(telemetry) == "table" and telemetry.manual == true then
        return "MAN", true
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

function Hud.fuel_tone(percent)
    if not finite(percent) then
        return 0.48, 0.51, 0.56
    end
    if percent <= 15 then
        return 1.0, 0.32, 0.28
    end
    return 1.0, 0.77, 0.36
end

function Hud.engine_tone(percent)
    if not finite(percent) then
        return 0.48, 0.51, 0.56
    end
    if percent >= 60 then
        return 0.32, 0.86, 0.52
    end
    if percent >= 30 then
        return 1.0, 0.75, 0.27
    end
    return 1.0, 0.32, 0.28
end

-- Geometry of the full gauge for a viewport corner (same four corners as the
-- compact card). The dial is a circle of `radius` at (cx, cy); fuel and engine
-- bars curve just outside its left side and the two readouts sit underneath.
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
    local shift = "N"
    if Hud.near_redline(telemetry) then
        shift = Hud.redline_flash(telemetry) and "FLASH" or "ON"
    end
    local rpm_line = string.format("RPM %s / %s (%s) SHIFT=%s",
        number_text(telemetry.rpm), number_text(telemetry.redline), pct, shift)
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
    local width, height = #text * 10, 18
    if ui and type(ui.measure_text) == "function" then
        local ok, w, h = pcall(ui.measure_text, text, font)
        if ok and type(w) == "number" and type(h) == "number" then
            width, height = w, h
        end
    end
    cached_measure_text = text
    cached_measure_font = font
    cached_measure_w = width
    cached_measure_h = height
    return width, height
end

-- Full gauge fonts and measurements, cached by pixel size / text.
local cluster_fonts = {}
local cluster_measures = {}

local function cluster_font(ui, size)
    local px = math.floor(clamp(size + 0.5, 6, 128))
    if cluster_fonts[px] ~= nil then
        return cluster_fonts[px]
    end
    if not ui or type(ui.load_font) ~= "function" then
        return nil
    end
    local ok, font = pcall(ui.load_font, HUD_FONT_PATH, px)
    if ok and font then
        cluster_fonts[px] = font
        return font
    end
    return nil
end

local function cluster_measure(ui, text, font)
    local key = tostring(font) .. "|" .. text
    local cached = cluster_measures[key]
    if cached then
        return cached[1], cached[2]
    end
    local width, height = #text * 10, 18
    if ui and type(ui.measure_text) == "function" then
        local ok, w, h = pcall(ui.measure_text, text, font)
        if ok and type(w) == "number" and type(h) == "number" then
            width, height = w, h
        end
    end
    if cluster_measures[key] == nil and #cluster_measures >= 256 then
        cluster_measures = {}
    end
    cluster_measures[key] = { width, height }
    return width, height
end

local function cluster_draw_text(ui, x, y, text, r, g, b, a, font)
    if font then
        ui.draw_text(x, y, text, r, g, b, a, font)
    else
        ui.draw_text(x, y, text, r, g, b, a)
    end
end

local function cluster_text_centered(ui, x, y, text, r, g, b, a, font)
    local tw, th = cluster_measure(ui, text, font)
    cluster_draw_text(ui, x - tw / 2, y - th / 2, text, r, g, b, a, font)
end

local function draw_arc(ui, cx, cy, radius, start_rad, sweep_rad, segments, r, g, b, a, thickness)
    segments = math.max(1, math.floor(segments))
    local step = sweep_rad / segments
    local prev_x = cx + math.cos(start_rad) * radius
    local prev_y = cy + math.sin(start_rad) * radius
    for index = 1, segments do
        local angle = start_rad + step * index
        local x = cx + math.cos(angle) * radius
        local y = cy + math.sin(angle) * radius
        ui.draw_line(prev_x, prev_y, x, y, r, g, b, a, thickness)
        prev_x, prev_y = x, y
    end
end

local function mix(a, b, t)
    return a + (b - a) * t
end

-- Fuel bar colour along the track: red at empty, amber mid, green full.
local function fuel_gradient(t)
    if t < 0.5 then
        local u = t * 2
        return mix(0.95, 1.0, u), mix(0.22, 0.75, u), mix(0.16, 0.27, u)
    end
    local u = t * 2 - 1
    return mix(1.0, 0.32, u), mix(0.75, 0.86, u), mix(0.27, 0.46, u)
end

-- A rounded level bar curved round the dial's left side, lit from its lower
-- end. `gradient` selects the fuel red-amber-green ramp, otherwise the solid
-- colour (sr, sg, sb) is used.
local function draw_level_bar(ui, cx, cy, radius, from_rad, to_rad, fill, thickness,
    gradient, sr, sg, sb)
    local half = thickness / 2
    local sweep = to_rad - from_rad
    draw_arc(ui, cx, cy, radius, from_rad, sweep, 28, 0.17, 0.19, 0.25, 0.60, thickness)
    for _, angle in ipairs({ from_rad, to_rad }) do
        local ex = cx + math.cos(angle) * radius
        local ey = cy + math.sin(angle) * radius
        ui.draw_rect(ex - half, ey - half, thickness, thickness, 0.17, 0.19, 0.25, 0.60, half)
    end
    fill = clamp(fill or 0, 0, 1)
    if fill <= 0 then
        return
    end
    local lit_sweep = sweep * fill
    local segments = math.max(2, math.ceil(28 * fill))
    local step = lit_sweep / segments
    local start_x = cx + math.cos(from_rad) * radius
    local start_y = cy + math.sin(from_rad) * radius
    local r0, g0, b0 = sr, sg, sb
    if gradient then
        r0, g0, b0 = fuel_gradient(0)
    end
    ui.draw_rect(start_x - half, start_y - half, thickness, thickness, r0, g0, b0, 1.0, half)
    local prev_x, prev_y = start_x, start_y
    for index = 1, segments do
        local angle = from_rad + step * index
        local x = cx + math.cos(angle) * radius
        local y = cy + math.sin(angle) * radius
        local r, g, b = sr, sg, sb
        if gradient then
            r, g, b = fuel_gradient(((angle - step * 0.5) - from_rad) / sweep)
        end
        ui.draw_line(prev_x, prev_y, x, y, r, g, b, 1.0, thickness)
        prev_x, prev_y = x, y
    end
    local end_angle = from_rad + lit_sweep
    local end_x = cx + math.cos(end_angle) * radius
    local end_y = cy + math.sin(end_angle) * radius
    local re, ge, be = sr, sg, sb
    if gradient then
        re, ge, be = fuel_gradient(fill)
    end
    ui.draw_rect(end_x - half, end_y - half, thickness, thickness, re, ge, be, 1.0, half)
end

function Hud.draw_cluster(ui, telemetry, settings, viewport_w, viewport_h, clock)
    if not ui or viewport_w <= 0 or viewport_h <= 0 then
        return
    end
    local settings_table = type(settings) == "table" and settings or {}
    local layout = Hud.cluster_layout(settings_table.hud_corner or "br", viewport_w, viewport_h)
    local k = layout.scale
    local cx, cy, R = layout.cx, layout.cy, layout.radius
    local t = type(telemetry) == "table" and telemetry or {}
    local refused = t.refused == true
    local manual = t.manual == true
    local start_rad = math.rad(CLUSTER_START_DEG)
    local sweep_rad = math.rad(CLUSTER_SWEEP_DEG)
    local scale = Hud.rpm_scale(t.redline)
    local ring_r = R * 0.97

    -- Faint dark glass disc so the dial stays legible over any scene.
    local disc_r = R * 0.985
    ui.draw_rect(cx - disc_r, cy - disc_r, disc_r * 2, disc_r * 2, 0.035, 0.04, 0.055, 0.50, disc_r)

    -- Ring arc with the redline band at its end.
    draw_arc(ui, cx, cy, ring_r, start_rad, sweep_rad, 44, 0.82, 0.84, 0.88, 0.75, 1.8 * k)
    if finite(scale.red) and scale.red < 1 then
        local red_start = start_rad + sweep_rad * clamp(scale.red, 0, 1)
        draw_arc(ui, cx, cy, ring_r, red_start, start_rad + sweep_rad - red_start, 14,
            0.93, 0.27, 0.35, 0.95, 4.6 * k)
    end

    -- Ticks hanging inside the ring (major every numbered step).
    local steps = math.max(1, math.floor(scale.top / scale.step + 0.5))
    local total_ticks = steps * CLUSTER_SUBS_PER_STEP
    for index = 0, total_ticks do
        local angle = start_rad + sweep_rad * (index / total_ticks)
        local cos_a, sin_a = math.cos(angle), math.sin(angle)
        local major = index % CLUSTER_SUBS_PER_STEP == 0
        local length = (major and 11.5 or 6.0) * k
        local outer = ring_r - 1.8 * k
        local inner = outer - length
        local thickness = (major and 2.3 or 1.25) * k
        local alpha = major and 0.92 or 0.62
        ui.draw_line(cx + cos_a * inner, cy + sin_a * inner, cx + cos_a * outer,
            cy + sin_a * outer, 0.82, 0.84, 0.88, alpha, thickness)
    end

    -- Scale numbers in thousands inside the ticks.
    local label_font = cluster_font(ui, 20 * k)
    for index = 0, steps do
        local text = tostring(math.floor(index * scale.step / 1000 + 0.5))
        local angle = start_rad + sweep_rad * (index / steps)
        local px = cx + math.cos(angle) * R * 0.72
        local py = cy + math.sin(angle) * R * 0.72
        cluster_text_centered(ui, px, py, text, 0.69, 0.72, 0.78, 1.0, label_font)
    end

    -- Centre gear disc and ring (red when a downshift was refused).
    local gear_r = R * 0.20
    local gear_cr, gear_cg, gear_cb = 0.24, 0.90, 0.60
    if refused then
        gear_cr, gear_cg, gear_cb = 1.0, 0.30, 0.26
    end
    ui.draw_rect(cx - gear_r, cy - gear_r, gear_r * 2, gear_r * 2, 0.035, 0.04, 0.055, 0.86, gear_r)
    ui.draw_rect_outline(cx - gear_r, cy - gear_r, gear_r * 2, gear_r * 2,
        gear_cr, gear_cg, gear_cb, 1.0, gear_r, 3.0 * k)
    local gear_font = cluster_font(ui, 38 * k)
    local gear_text = Hud.cluster_gear_text(t)
    cluster_text_centered(ui, cx, cy - 1 * k, gear_text, gear_cr, gear_cg, gear_cb, 1.0, gear_font)

    -- Manual indicator light ("MAN" lit orange; "AUTO" dim), the carried-over
    -- pink shift light under it, and the units on the right.
    local small_font = cluster_font(ui, 15 * k)
    local indicator_text, manual_on = Hud.manual_indicator(t)
    local side_x = cx - R * 0.52
    if manual_on then
        cluster_text_centered(ui, side_x, cy - 9 * k, indicator_text, 1.0, 0.59, 0.235, 1.0, small_font)
    else
        cluster_text_centered(ui, side_x, cy - 9 * k, indicator_text, 0.50, 0.53, 0.60, 0.90, small_font)
    end
    local near = manual and Hud.near_redline(t)
    local light_on = manual and Hud.shift_light_on(t, clock)
    local pill_w, pill_h = ACCENT_W * k * 0.85, 3.0 * k
    local pr, pg, pb, pa
    if refused then
        pr, pg, pb, pa = 1.0, 0.24, 0.20, 0.95
    elseif near and light_on then
        pr, pg, pb, pa = ACCENT_NORMAL[1], ACCENT_NORMAL[2], ACCENT_NORMAL[3], ACCENT_NORMAL[4]
    else
        pr, pg, pb, pa = ACCENT_DIM[1], ACCENT_DIM[2], ACCENT_DIM[3], ACCENT_DIM[4]
    end
    ui.draw_rect(side_x - pill_w / 2, cy + 8 * k - pill_h / 2, pill_w, pill_h,
        pr, pg, pb, pa, pill_h / 2)
    cluster_text_centered(ui, cx + R * 0.52, cy - 9 * k, "MPH", 0.69, 0.72, 0.78, 1.0, small_font)

    -- Needle from the gear ring out to the ticks.
    local needle_fraction = Hud.needle_fraction(t, scale)
    local needle_angle = start_rad + sweep_rad * needle_fraction
    local needle_x, needle_y = math.cos(needle_angle), math.sin(needle_angle)
    local needle_from = gear_r + 3.5 * k
    local needle_to = R * 0.86
    ui.draw_line(cx + needle_x * needle_from, cy + needle_y * needle_from,
        cx + needle_x * needle_to, cy + needle_y * needle_to,
        0.96, 0.97, 0.99, 0.96, 2.4 * k)

    -- Digital MPH superimposed on the lower part of the dial: three digits,
    -- leading zeros dim.
    local speed_font = cluster_font(ui, 60 * k)
    local speed = Hud.speed_text(t)
    local zeros = Hud.leading_zeros(speed)
    local ty = cy + R * 0.36
    if zeros > 0 then
        local zero_text = string.sub(speed, 1, zeros)
        local rest = string.sub(speed, zeros + 1)
        local zw = cluster_measure(ui, zero_text, speed_font)
        local rw = cluster_measure(ui, rest, speed_font)
        local px = cx - (zw + rw) / 2
        cluster_draw_text(ui, px, ty, zero_text, 0.43, 0.45, 0.50, 1.0, speed_font)
        cluster_draw_text(ui, px + zw, ty, rest, 0.94, 0.957, 0.98, 1.0, speed_font)
    else
        local tw = cluster_measure(ui, speed, speed_font)
        cluster_draw_text(ui, cx - tw / 2, ty, speed, 0.94, 0.957, 0.98, 1.0, speed_font)
    end

    -- Fuel and engine-condition bars curved round the dial's left side.
    local fuel_pct = Hud.fuel_percent(t)
    local engine_pct = Hud.engine_percent(t)
    local fuel_fill = fuel_pct and fuel_pct / 100 or 0
    local engine_fill = engine_pct and engine_pct / 100 or 0
    local er, eg, eb = Hud.engine_tone(engine_pct)
    local bar_thickness = 6 * k
    local bar_from = math.rad(CLUSTER_BAR_FROM_DEG)
    local bar_to = math.rad(CLUSTER_BAR_TO_DEG)
    draw_level_bar(ui, cx, cy, R + 7 * k, bar_from, bar_to, fuel_fill, bar_thickness,
        true, 1.0, 0.77, 0.36)
    draw_level_bar(ui, cx, cy, R + 17 * k, bar_from, bar_to, engine_fill, bar_thickness,
        false, er, eg, eb)

    -- Readouts under the dial.
    local readout_font = cluster_font(ui, 16 * k)
    local fuel_text = "FUEL " .. Hud.percent_text(fuel_pct)
    local engine_text = "ENGINE " .. Hud.percent_text(engine_pct)
    local fw = cluster_measure(ui, fuel_text, readout_font)
    local ew = cluster_measure(ui, engine_text, readout_font)
    local gap = 20 * k
    local left = cx - (fw + gap + ew) / 2
    local fr, fg, fb = Hud.fuel_tone(fuel_pct)
    local readout_y = layout.readout_y
    cluster_draw_text(ui, left, readout_y, fuel_text, fr, fg, fb, 1.0, readout_font)
    cluster_draw_text(ui, left + fw + gap, readout_y, engine_text, er, eg, eb, 1.0, readout_font)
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

    -- Soft deep-purple shadow, dark purple glass card, pink-tinted border.
    ui.draw_rect(x - 2, y + 5, PANEL_W + 4, PANEL_H + 4, 0.025, 0.015, 0.050, 0.28, RADIUS + 2)
    ui.draw_rect(x, y, PANEL_W, PANEL_H, 0.105, 0.075, 0.160, 0.84, RADIUS)
    if refused then
        ui.draw_rect_outline(x, y, PANEL_W, PANEL_H, 1.0, 0.28, 0.24, 0.90, RADIUS, 1.5)
    else
        ui.draw_rect_outline(x, y, PANEL_W, PANEL_H, 0.96, 0.70, 0.92, 0.22, RADIUS, 1.2)
    end

    -- A small pink/lilac accent at the top, matching the VI palette. It is the
    -- shift indicator: dim by default, steady normal pink from 500 rpm before
    -- redline, then flashing normal pink right at redline. The card border
    -- never blinks.
    local ax = x + (PANEL_W - ACCENT_W) / 2
    local ay = y + 13
    if refused then
        ui.draw_rect(ax, ay, ACCENT_W, ACCENT_H, 1.0, 0.24, 0.20, 0.95, 2)
    elseif near_redline and light_on then
        ui.draw_rect(ax, ay, ACCENT_W, ACCENT_H, ACCENT_NORMAL[1], ACCENT_NORMAL[2],
            ACCENT_NORMAL[3], ACCENT_NORMAL[4], 2)
    else
        ui.draw_rect(ax, ay, ACCENT_W, ACCENT_H, ACCENT_DIM[1], ACCENT_DIM[2],
            ACCENT_DIM[3], ACCENT_DIM[4], 2)
    end

    -- The gear number, large and centred, in a soft pink-white.
    local font = gear_font(ui)
    local tw, th = measure(ui, text, font)
    local tx = x + (PANEL_W - tw) / 2
    local ty = y + 8 + (PANEL_H - 8 - th) / 2
    local r, g, b = 1.0, 0.95, 0.99
    if refused then
        r, g, b = 1.0, 0.32, 0.27
    end
    if font then
        ui.draw_text(tx, ty, text, r, g, b, 1.0, font)
    else
        ui.draw_text(tx, ty, text, r, g, b, 1.0)
    end
end

-- Top-left diagnostic strip. It is deliberately separate from the gear panel:
-- it stays up on foot and before a gearbox has been identified.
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
    local near = Hud.near_redline(telemetry)
    local shift_colour = near and { 1.0, 0.42, 0.76 } or { 0.70, 0.73, 0.78 }
    ui.draw_text(x + 10, y + 112, lines[6], shift_colour[1], shift_colour[2],
        shift_colour[3], 1.0)
end

return Hud
