--!nonstrict
-- The gear display. Layout and formatting are pure functions (testable); draw
-- only paints, and never calls natives (it runs on the render thread).

local Hud = {}

local MARGIN = 28
local PANEL_W = 196
local PANEL_H = 66

Hud.MARGIN = MARGIN
Hud.PANEL_W = PANEL_W
Hud.PANEL_H = PANEL_H

-- Which gear to show: the driver's selection in manual, the box's own gear in
-- automatic. Reverse is "R" when the car has a reverse index.
function Hud.gear_text(telemetry)
    if type(telemetry) ~= "table" then
        return "--"
    end
    local gear = telemetry.gear
    if telemetry.manual ~= true then
        gear = telemetry.engaged
    end
    if type(gear) ~= "number" or gear < 0 then
        return "--"
    end
    if type(telemetry.reverse) == "number" and telemetry.reverse >= 0
        and gear == telemetry.reverse then
        return "R"
    end
    return tostring(math.floor(gear))
end

function Hud.mode_text(telemetry)
    if type(telemetry) ~= "table" then
        return "AUTO"
    end
    return telemetry.manual == true and "MANUAL" or "AUTO"
end

function Hud.bar_fraction(rpm, redline)
    if type(rpm) ~= "number" or type(redline) ~= "number" or redline <= 0 then
        return 0
    end
    return math.clamp(rpm / redline, 0, 1)
end

-- Green, then amber, then red as the revs climb; a refused downshift flashes red.
function Hud.bar_color(fraction, refused)
    if refused then
        return 1.0, 0.22, 0.18, 1.0
    end
    if fraction >= 0.88 then
        return 0.95, 0.25, 0.20, 1.0
    end
    if fraction >= 0.70 then
        return 0.98, 0.72, 0.20, 1.0
    end
    return 0.42, 0.86, 0.44, 1.0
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

function Hud.format_rpm(rpm)
    if type(rpm) ~= "number" or rpm ~= rpm or rpm < 0 then
        return ""
    end
    local rounded = math.floor(rpm + 0.5)
    if rounded >= 10000 then
        return string.format("%d", rounded)
    end
    return string.format("%d", rounded)
end

local function text_width(ui, text)
    if ui and type(ui.measure_text) == "function" then
        local ok, width = pcall(ui.measure_text, text)
        if ok and type(width) == "number" then
            return width
        end
    end
    return #text * 7
end

function Hud.draw(ui, telemetry, settings, viewport_w, viewport_h)
    if not ui or viewport_w <= 0 or viewport_h <= 0 then
        return
    end
    if type(telemetry) ~= "table" or telemetry.in_vehicle ~= true then
        return
    end

    local corner = settings and settings.hud_corner or "br"
    local x, y = Hud.panel_rect(corner, viewport_w, viewport_h)

    local refused = telemetry.refused == true
    local manual = telemetry.manual == true
    local valid = telemetry.valid == true

    -- Panel and a one-pixel-ish border.
    ui.draw_rect(x, y, PANEL_W, PANEL_H, 0.05, 0.05, 0.06, 0.72, 6)
    if refused then
        ui.draw_rect_outline(x, y, PANEL_W, PANEL_H, 1.0, 0.25, 0.2, 0.9, 6, 1.5)
    else
        ui.draw_rect_outline(x, y, PANEL_W, PANEL_H, 1.0, 1.0, 1.0, 0.10, 6, 1.0)
    end

    -- Mode, top left.
    local mode_color = manual and { 0.98, 0.76, 0.32 } or { 0.62, 0.66, 0.72 }
    ui.draw_text(x + 12, y + 9, Hud.mode_text(telemetry), mode_color[1], mode_color[2],
        mode_color[3], 0.95)

    -- Revs, top right.
    local rpm_text = Hud.format_rpm(telemetry.rpm)
    if rpm_text ~= "" then
        local width = text_width(ui, rpm_text)
        ui.draw_text(x + PANEL_W - 12 - width, y + 9, rpm_text, 0.86, 0.88, 0.92, 0.9)
    end

    -- Gear chip.
    local chip = 28
    local chip_y = y + 28
    ui.draw_rect(x + 12, chip_y, chip, chip, 0.11, 0.12, 0.14, 0.95, 4)
    local gear_text = Hud.gear_text(telemetry)
    local gear_color = refused and { 1.0, 0.3, 0.25 } or { 0.96, 0.97, 1.0 }
    local gear_width = text_width(ui, gear_text)
    ui.draw_text(x + 12 + (chip - gear_width) / 2, chip_y + 6, gear_text, gear_color[1],
        gear_color[2], gear_color[3], 1.0)

    -- Rev bar: track, then fill.
    local bar_x = x + 12 + chip + 10
    local bar_w = PANEL_W - (bar_x - x) - 12
    local bar_y = y + 28 + chip - 9
    ui.draw_rect(bar_x, bar_y, bar_w, 7, 1, 1, 1, 0.10, 3)
    if valid then
        local fraction = Hud.bar_fraction(telemetry.rpm, telemetry.redline)
        if fraction > 0 then
            local r, g, b, a = Hud.bar_color(fraction, refused)
            ui.draw_rect(bar_x, bar_y, math.max(2, bar_w * fraction), 7, r, g, b, a, 3)
        end
    end

    -- A shift in progress: the box is still in the old gear.
    if manual and valid and type(telemetry.engaged) == "number"
        and type(telemetry.gear) == "number" and telemetry.engaged ~= telemetry.gear then
        local pending = "-> " .. tostring(telemetry.engaged)
        local width = text_width(ui, pending)
        ui.draw_text(x + PANEL_W - 12 - width, y + PANEL_H - 17, pending, 0.75, 0.78, 0.84, 0.8)
    end
end

return Hud
