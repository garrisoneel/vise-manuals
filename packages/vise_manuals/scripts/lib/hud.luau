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

Hud.MARGIN = MARGIN
Hud.PANEL_W = PANEL_W
Hud.PANEL_H = PANEL_H
Hud.RADIUS = RADIUS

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

-- Only shown while driving manual in a car (and when the display is enabled).
function Hud.visible(telemetry, settings)
    if type(settings) == "table" and settings.hud == false then
        return false
    end
    if type(telemetry) ~= "table" then
        return false
    end
    if telemetry.ui_blocked == true or telemetry.single_gear == true then
        return false
    end
    return telemetry.in_vehicle == true and telemetry.manual == true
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
    return { header, buttons, gear, raw, car }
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

function Hud.draw(ui, telemetry, settings, viewport_w, viewport_h)
    if not ui or viewport_w <= 0 or viewport_h <= 0 then
        return
    end
    if not Hud.visible(telemetry, settings) then
        return
    end

    local corner = settings and settings.hud_corner or "br"
    local x, y = Hud.panel_rect(corner, viewport_w, viewport_h)
    local refused = telemetry.refused == true
    local text = Hud.gear_text(telemetry)

    -- Soft deep-purple shadow, dark purple glass card, pink-tinted border.
    ui.draw_rect(x - 2, y + 5, PANEL_W + 4, PANEL_H + 4, 0.025, 0.015, 0.050, 0.28, RADIUS + 2)
    ui.draw_rect(x, y, PANEL_W, PANEL_H, 0.105, 0.075, 0.160, 0.84, RADIUS)
    if refused then
        ui.draw_rect_outline(x, y, PANEL_W, PANEL_H, 1.0, 0.28, 0.24, 0.90, RADIUS, 1.5)
    else
        ui.draw_rect_outline(x, y, PANEL_W, PANEL_H, 0.96, 0.70, 0.92, 0.22, RADIUS, 1.2)
    end

    -- A small pink/lilac accent at the top, matching the VI palette.
    local ax = x + (PANEL_W - ACCENT_W) / 2
    local ay = y + 13
    if refused then
        ui.draw_rect(ax, ay, ACCENT_W, ACCENT_H, 1.0, 0.24, 0.20, 0.95, 2)
    else
        ui.draw_rect(ax, ay, ACCENT_W, ACCENT_H, 0.96, 0.58, 0.86, 0.98, 2)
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
    local width, height = 420, 116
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
end

return Hud
