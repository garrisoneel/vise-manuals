local H = require("./harness")
local Hud = require("../../packages/vise_manuals/scripts/lib/hud")

H.test("no telemetry shows --", function()
    H.eq(Hud.gear_text(nil), "--")
end)

H.test("manual shows the selected gear", function()
    local t = { manual = true, gear = 3, engaged = 2, reverse = 0 }
    H.eq(Hud.gear_text(t), "3")
end)

H.test("reverse shows R", function()
    local t = { manual = true, gear = 0, engaged = 0, reverse = 0 }
    H.eq(Hud.gear_text(t), "R")
end)

H.test("a car without reverse does not call 0 reverse", function()
    local t = { manual = true, gear = 0, engaged = 0, reverse = -1 }
    H.eq(Hud.gear_text(t), "0")
end)

H.test("a missing gear shows --", function()
    H.eq(Hud.gear_text({ manual = true, gear = -1 }), "--")
    H.eq(Hud.gear_text({ manual = true }), "--")
end)

H.test("the gear panel is hidden in auto and on foot", function()
    local settings = { hud = true }
    H.ok(Hud.visible({ in_vehicle = true, manual = true, gear = 2 }, settings))
    H.not_ok(Hud.visible({ in_vehicle = true, manual = false, gear = 2 }, settings),
        "auto hides the gear panel")
    H.not_ok(Hud.visible({ in_vehicle = false, manual = true, gear = 2 }, settings),
        "on foot hides the gear panel")
    H.not_ok(Hud.visible({ in_vehicle = true, manual = true, gear = 2 }, { hud = false }),
        "the display setting hides the gear panel")
    H.not_ok(Hud.visible({ in_vehicle = true, manual = true, gear = 2, ui_blocked = true },
        settings), "pause/map/phone/VISE menus hide the gear panel")
    H.not_ok(Hud.visible({ in_vehicle = true, manual = true, gear = 1, single_gear = true },
        settings), "one-gear cars hide the gear panel and behave automatic")
    H.not_ok(Hud.visible(nil, settings))
end)

H.test("the panel sits in its corner", function()
    local x, y = Hud.panel_rect("tl", 1920, 1080)
    H.eq(x, Hud.MARGIN)
    H.eq(y, Hud.MARGIN)
    x, y = Hud.panel_rect("br", 1920, 1080)
    H.eq(x, 1920 - Hud.PANEL_W - Hud.MARGIN)
    H.eq(y, 1080 - Hud.PANEL_H - Hud.MARGIN)
    x, y = Hud.panel_rect("tr", 1920, 1080)
    H.eq(x, 1920 - Hud.PANEL_W - Hud.MARGIN)
    H.eq(y, Hud.MARGIN)
    x, y = Hud.panel_rect("bl", 1920, 1080)
    H.eq(x, Hud.MARGIN)
    H.eq(y, 1080 - Hud.PANEL_H - Hud.MARGIN)
end)

H.test("an unknown corner falls back to bottom right", function()
    local x, y = Hud.panel_rect("middle", 1920, 1080)
    H.eq(x, 1920 - Hud.PANEL_W - Hud.MARGIN)
    H.eq(y, 1080 - Hud.PANEL_H - Hud.MARGIN)
end)

H.test("drawing in auto paints nothing", function()
    local painted = 0
    local ui = {
        draw_rect = function() painted += 1 end,
        draw_rect_outline = function() painted += 1 end,
        draw_text = function() painted += 1 end,
        measure_text = function() return 10, 10 end,
        load_font = function() return 1 end,
    }
    Hud.draw(ui, { in_vehicle = true, manual = false, gear = 2 }, { hud = true }, 1920, 1080)
    H.eq(painted, 0)
end)

H.test("drawing in manual shows only the gear number", function()
    local texts = {}
    local ui = {
        draw_rect = function() end,
        draw_rect_outline = function() end,
        draw_text = function(_, _, text) table.insert(texts, text) end,
        measure_text = function(text) return #text * 20, 40 end,
        load_font = function() return 1 end,
    }
    Hud.draw(ui, { in_vehicle = true, manual = true, gear = 3, reverse = 0 },
        { hud = true, hud_corner = "br" }, 1920, 1080)
    H.eq(#texts, 1)
    H.eq(texts[1], "3")
end)

H.test("input debug shows buttons, mode and gearbox state", function()
    local lines = Hud.input_debug_lines({
        pad = true,
        script_manual = false,
        pad_shift = "b_x",
        events = true,
        ui_open = false,
        b_down = true,
        b_flash = 0.2,
        x_down = false,
        x_flash = 0,
        up_flash = 0.2,
        down_flash = 0,
        dpad_up_flash = 0,
        dpad_down_flash = 0,
        mode_flash = 0,
        rt = 0.34,
        last = "UP",
    }, {
        manual = true,
        gear = 1,
        engaged = 1,
        wanted = 1,
        valid = true,
        readable = true,
        identified = true,
        enabled = true,
        dry_run = false,
        in_vehicle = true,
        min = 0,
        max = 6,
        first = 1,
        reverse = 0,
        call_throttle = 0.33,
        throttle_known = true,
        rpm = 3210,
        redline = 6000,
    })
    H.eq(lines[1], "IN pad=Y scr=A plg=M map=b_x evt=Y ui=N")
    H.eq(lines[2], "B:DT X:-- PU:T PD:- DU:- DD:- M:-")
    H.eq(lines[3], "G sel=1 eng=1 want=1 v=Y id=Y en=Y dry=N")
    H.eq(lines[4], "R min=0 max=6 first=1 rev=0 ref=-")
    H.eq(lines[5], "CAR=Y RT=0.34 CT=0.33 KN=Y last=UP")
    H.eq(lines[6], "RPM 3210 / 6000 (54%) SHIFT=N")
end)

H.test("input debug survives missing telemetry", function()
    local lines = Hud.input_debug_lines({ script_manual = true }, nil)
    H.eq(lines[1], "IN pad=? scr=M plg=? map=? evt=? ui=?")
    H.eq(lines[3], "G sel=- eng=- want=- v=? id=? en=? dry=?")
    H.eq(lines[4], "R min=- max=- first=- rev=- ref=-")
    H.eq(lines[5], "CAR=? RT=0.00 CT=0.00 KN=? last=-")
    H.eq(lines[6], "RPM - / - (-) SHIFT=N")
end)

H.test("near redline triggers 500 rpm before the redline", function()
    H.ok(Hud.near_redline({ readable = true, rpm = 6500, redline = 7000 }))
    H.ok(Hud.near_redline({ readable = true, rpm = 7000, redline = 7000 }))
    H.not_ok(Hud.near_redline({ readable = true, rpm = 6499, redline = 7000 }))
    H.ok(Hud.near_redline({ readable = true, rpm = 8500, redline = 9000 }))
    H.not_ok(Hud.near_redline({ readable = true, rpm = 8499, redline = 9000 }))
    H.not_ok(Hud.near_redline({ readable = true, rpm = 6500, redline = 0 }))
    H.not_ok(Hud.near_redline({ readable = false, rpm = 7000, redline = 7000 }))
    H.not_ok(Hud.near_redline({ readable = true, rpm = 0 / 0, redline = 7000 }))
    H.not_ok(Hud.near_redline(nil))
end)

H.test("shift light is steady at 500 rpm and flashes right at redline", function()
    local steady = { readable = true, rpm = 6600, redline = 7000 }
    H.ok(Hud.shift_light_on(steady, 0.0))
    H.ok(Hud.shift_light_on(steady, 0.25))
    H.ok(Hud.shift_light_on(steady, nil))

    H.ok(Hud.redline_flash({ readable = true, rpm = 6900, redline = 7000 }))
    H.not_ok(Hud.redline_flash(steady))
    H.not_ok(Hud.redline_flash({ readable = true, rpm = 6899, redline = 7000 }))

    -- Never flash in the top gear: stay steady on near the redline instead.
    local top = { readable = true, rpm = 6950, redline = 7000, gear = 6, max = 6 }
    H.ok(Hud.in_top_gear(top))
    H.not_ok(Hud.redline_flash(top))
    H.ok(Hud.shift_light_on(top, 0.0))
    H.ok(Hud.shift_light_on(top, 0.25))
    H.ok(Hud.near_redline(top))
    H.not_ok(Hud.in_top_gear({ gear = 5, max = 6 }))
    H.not_ok(Hud.in_top_gear({ gear = 3 }))

    local flashing = { readable = true, rpm = 6950, redline = 7000 }
    H.ok(Hud.shift_light_on(flashing, 0.0))
    H.ok(Hud.shift_light_on(flashing, 0.19))
    H.not_ok(Hud.shift_light_on(flashing, 0.2))
    H.not_ok(Hud.shift_light_on(flashing, 0.39))
    H.ok(Hud.shift_light_on(flashing, 0.4))
    H.ok(Hud.shift_light_on(flashing, nil)) -- steady warning without a clock
    H.not_ok(Hud.shift_light_on({ readable = true, rpm = 5000, redline = 7000 }, 0.0))
end)

H.test("only the pink accent changes for the shift light", function()
    local alpha = 0
    local border_alpha = 0
    local ui = {
        draw_rect = function(_, _, w, _, _, _, _, a)
            if w == 26 then
                alpha = a
            end
        end,
        draw_rect_outline = function(_, _, _, _, _, _, _, a)
            border_alpha = a
        end,
        draw_text = function() end,
        measure_text = function() return 10, 40 end,
        load_font = function() return 1 end,
    }
    local telemetry = {
        in_vehicle = true,
        manual = true,
        gear = 3,
        reverse = 0,
        readable = true,
        rpm = 6950,
        redline = 7000,
        gear = 3,
        max = 6,
    }
    Hud.draw(ui, telemetry, { hud = true }, 1920, 1080, 0.05)
    H.ok(alpha > 0.9, "bright accent during the flash")
    H.ok(border_alpha < 0.3, "border does not flash")
    Hud.draw(ui, telemetry, { hud = true }, 1920, 1080, 0.25)
    H.ok(alpha < 0.5, "dim accent between flashes")
    H.ok(border_alpha < 0.3, "border stays steady between flashes")

    telemetry.rpm = 6600 -- steady on, no flash yet
    Hud.draw(ui, telemetry, { hud = true }, 1920, 1080, 0.25)
    H.ok(alpha > 0.9, "steady accent from 500 rpm before redline")

    telemetry.rpm = 6400 -- below the shift light
    Hud.draw(ui, telemetry, { hud = true }, 1920, 1080, 0.25)
    H.ok(alpha < 0.5, "dim accent below the on margin")
end)

-- ---------------------------------------------------------------------------
-- 2.0 full gauge
-- ---------------------------------------------------------------------------
H.test("HUD style resolves the new setting and the legacy hud flag", function()
    H.eq(Hud.style(nil), "indicator")
    H.eq(Hud.style({}), "indicator")
    H.eq(Hud.style({ hud = true }), "indicator")
    H.eq(Hud.style({ hud = false }), "off")
    H.eq(Hud.style({ hud_style = "full" }), "full")
    H.eq(Hud.style({ hud_style = "indicator" }), "indicator")
    H.eq(Hud.style({ hud_style = "off" }), "off")
    H.eq(Hud.style({ hud_style = "nonsense" }), "indicator")
    H.eq(Hud.style({ hud_style = "full", hud = false }), "full")
end)

H.test("the full gauge is shown in any vehicle but not on foot or behind menus", function()
    local full = { hud_style = "full" }
    H.ok(Hud.visible({ in_vehicle = true, manual = true, gear = 2 }, full))
    H.ok(Hud.visible({ in_vehicle = true, manual = false, engaged = 2, readable = true }, full))
    H.ok(Hud.visible({ in_vehicle = true, manual = true, gear = 1, single_gear = true }, full),
        "speed/fuel/engine are still useful in a one-gear car")
    H.not_ok(Hud.visible({ in_vehicle = false, manual = true }, full))
    H.not_ok(Hud.visible({ in_vehicle = true, manual = true, ui_blocked = true }, full))
    H.not_ok(Hud.visible({ in_vehicle = true, manual = true }, { hud_style = "off" }))
    H.not_ok(Hud.visible({ in_vehicle = true, manual = false }, { hud = true }),
        "legacy hud=true keeps the manual-only indicator")
end)

H.test("digital MPH is three digits with dimmed leading zeros", function()
    H.eq(Hud.speed_text(nil), "000")
    H.eq(Hud.speed_text({ speed = 0 }), "000")
    H.eq(Hud.speed_text({ speed = 24.6 }), "055")
    H.eq(Hud.speed_text({ speed = 44.704 }), "100")
    H.eq(Hud.speed_text({ speed = 0 / 0 }), "000")
    H.eq(Hud.leading_zeros("057"), 1)
    H.eq(Hud.leading_zeros("007"), 2)
    H.eq(Hud.leading_zeros("000"), 2)
    H.eq(Hud.leading_zeros("120"), 0)
    H.eq(Hud.leading_zeros("9"), 0)
end)

H.test("tachometer scale comes from the redline", function()
    local s = Hud.rpm_scale(7000)
    H.eq(s.top, 8000)
    H.eq(s.step, 1000)
    H.near(s.red, 7000 / 8000, 1e-9)
    s = Hud.rpm_scale(6000)
    H.eq(s.top, 7000)
    H.eq(s.step, 1000)
    H.near(s.red, 6000 / 7000, 1e-9)
    s = Hud.rpm_scale(1500)
    H.eq(s.top, 4000)
    H.eq(s.step, 1000)
    H.near(s.red, 1500 / 4000, 1e-9)
    s = Hud.rpm_scale(9500)
    H.eq(s.top, 12000)
    H.eq(s.step, 2000)
    H.near(s.red, 9500 / 12000, 1e-9)
    s = Hud.rpm_scale(nil)
    H.eq(s.top, 8000)
    H.eq(s.step, 1000)
    H.eq(s.red, nil)
    s = Hud.rpm_scale(0)
    H.eq(s.red, nil)
end)

H.test("needle follows live rpm and clamps to the scale", function()
    local scale = Hud.rpm_scale(7000)
    H.near(Hud.needle_fraction({ readable = true, rpm = 4000 }, scale), 0.5, 1e-9)
    H.near(Hud.needle_fraction({ readable = true, rpm = 99999 }, scale), 1, 1e-9)
    H.near(Hud.needle_fraction({ readable = true, rpm = -50 }, scale), 0, 1e-9)
    H.near(Hud.needle_fraction({ readable = false, rpm = 4000 }, scale), 0, 1e-9)
    H.near(Hud.needle_fraction({ readable = true, rpm = 0 / 0 }, scale), 0, 1e-9)
    H.near(Hud.needle_fraction(nil, scale), 0, 1e-9)
end)

H.test("full gauge gear and manual light follow the mode", function()
    H.eq(Hud.cluster_gear_text({ manual = true, gear = 3, reverse = 0 }), "3")
    H.eq(Hud.cluster_gear_text({ manual = false, readable = true, engaged = 2, reverse = 0 }), "2")
    H.eq(Hud.cluster_gear_text({ manual = false, readable = true, engaged = 0, reverse = 0 }), "R")
    H.eq(Hud.cluster_gear_text({ manual = false, readable = false, engaged = 2, reverse = 0 }), "--")
    H.eq(Hud.cluster_gear_text(nil), "--")
    local label, lit = Hud.manual_indicator({ manual = true })
    H.eq(label, "MAN")
    H.ok(lit)
    label, lit = Hud.manual_indicator({ manual = false })
    H.eq(label, "AUTO")
    H.not_ok(lit)
    label, lit = Hud.manual_indicator(nil)
    H.eq(label, "AUTO")
    H.not_ok(lit)
end)

H.test("fuel and engine condition percentages and tones", function()
    H.eq(Hud.fuel_percent({ fuel = 0.384 }), 38)
    H.eq(Hud.fuel_percent({ fuel = 0.999 }), 100)
    H.eq(Hud.fuel_percent({ fuel = 0 }), 0)
    H.eq(Hud.fuel_percent({ fuel = -1 }), nil)
    H.eq(Hud.fuel_percent({}), nil)
    H.eq(Hud.fuel_percent(nil), nil)
    H.eq(Hud.engine_percent({ engine_health = 0.96 }), 96)
    H.eq(Hud.engine_percent({ engine_health = 1.4 }), 100)
    H.eq(Hud.engine_percent({ engine_health = -1 }), nil)
    H.eq(Hud.percent_text(38), "38%")
    H.eq(Hud.percent_text(nil), "--")
    local r, g, b = Hud.engine_tone(96)
    H.ok(g > r and g > b)
    r, g, b = Hud.engine_tone(40)
    H.ok(r > 0.9 and g > 0.6 and b < 0.4)
    r, g, b = Hud.engine_tone(10)
    H.ok(r > 0.9 and g < 0.4)
    r, g, b = Hud.engine_tone(nil)
    H.ok(r < 0.6 and g < 0.6)
    r, g, b = Hud.fuel_tone(50)
    H.ok(r > 0.9 and g > 0.6)
    r, g, b = Hud.fuel_tone(10)
    H.ok(g < 0.4)
end)

H.test("full gauge layout follows corner and scales with height", function()
    local tl = Hud.cluster_layout("tl", 1920, 1080)
    H.near(tl.scale, 1, 1e-9)
    H.near(tl.radius, 150, 1e-9)
    H.near(tl.x, 32, 1e-9)
    H.near(tl.y, 32, 1e-9)
    H.ok(tl.cx > tl.x + tl.radius, "the bars have room on the left of the dial")
    local br = Hud.cluster_layout("br", 1920, 1080)
    H.near(br.x + br.w, 1920 - 32, 1e-9)
    H.near(br.y + br.h, 1080 - 32, 1e-9)
    local tr = Hud.cluster_layout("tr", 1920, 1080)
    H.near(tr.x + tr.w, 1920 - 32, 1e-9)
    H.near(tr.y, 32, 1e-9)
    local bl = Hud.cluster_layout("bl", 1920, 1080)
    H.near(bl.x, 32, 1e-9)
    H.near(bl.y + bl.h, 1080 - 32, 1e-9)
    local hd = Hud.cluster_layout("tl", 3840, 2160)
    H.near(hd.scale, 2, 1e-9)
    H.near(hd.radius, 300, 1e-9)
    H.near(hd.x, 64, 1e-9)
    local small = Hud.cluster_layout("tl", 1280, 720)
    H.near(small.scale, 720 / 1080, 1e-9)
    local unknown = Hud.cluster_layout("middle", 1920, 1080)
    H.near(unknown.x, br.x, 1e-9)
    H.near(unknown.y, br.y, 1e-9)
end)

local function cluster_ui()
    local record = { texts = {}, rects = {}, outlines = {}, lines = 0 }
    record.ui = {
        draw_rect = function(x, y, w, h, r, g, b, a, rounding)
            table.insert(record.rects, { x = x, y = y, w = w, h = h, r = r, g = g, b = b, a = a })
        end,
        draw_rect_outline = function(x, y, w, h, r, g, b, a)
            table.insert(record.outlines, { r = r, g = g, b = b, a = a, w = w, h = h })
        end,
        draw_line = function() record.lines += 1 end,
        draw_text = function(x, y, text) table.insert(record.texts, tostring(text)) end,
        measure_text = function(text) return #text * 10, 20 end,
        load_font = function() return 1 end,
    }
    return record
end

local function has_text(record, value)
    for _, text in ipairs(record.texts) do
        if text == value then
            return true
        end
    end
    return false
end

H.test("full gauge draws the dial, gear, speed, fuel and engine condition", function()
    local record = cluster_ui()
    local telemetry = {
        in_vehicle = true,
        manual = true,
        readable = true,
        gear = 3,
        reverse = 0,
        max = 6,
        rpm = 4000,
        redline = 7000,
        speed = 25.5,
        fuel = 0.384,
        engine_health = 0.96,
    }
    Hud.draw(record.ui, telemetry, { hud_style = "full", hud_corner = "br" }, 1920, 1080, 0.1)
    H.ok(record.lines > 100, "dial arc, ticks, needle and bars are drawn")
    H.ok(#record.rects > 5)
    H.ok(#record.outlines >= 1, "centre gear ring")
    H.ok(has_text(record, "MAN"), "manual indicator light")
    H.ok(has_text(record, "MPH"), "units")
    H.ok(has_text(record, "0") and has_text(record, "57"), "057 with dimmed leading zero")
    H.ok(has_text(record, "3"), "gear in the centre")
    H.ok(has_text(record, "FUEL 38%"))
    H.ok(has_text(record, "ENGINE 96%"))
    for _, digit in ipairs({ "1", "2", "4", "5", "6", "7", "8" }) do
        H.ok(has_text(record, digit), "scale number " .. digit)
    end
end)

H.test("full gauge shows AUTO and the car's own gear while automatic", function()
    local record = cluster_ui()
    local telemetry = {
        in_vehicle = true,
        manual = false,
        readable = true,
        engaged = 0,
        reverse = 0,
        rpm = 1200,
        redline = 7000,
        speed = 0,
        fuel = -1,
        engine_health = -1,
    }
    Hud.draw(record.ui, telemetry, { hud_style = "full" }, 1920, 1080, 0.1)
    H.ok(has_text(record, "AUTO"))
    H.ok(not has_text(record, "MAN"))
    H.ok(has_text(record, "R"), "reverse on the centre disc")
    H.ok(has_text(record, "FUEL --") and has_text(record, "ENGINE --"),
        "unknown sensors show --")
end)

H.test("full gauge marks a refused downshift red and keeps the shift light", function()
    local record = cluster_ui()
    local telemetry = {
        in_vehicle = true,
        manual = true,
        readable = true,
        gear = 3,
        reverse = 0,
        max = 6,
        rpm = 6950,
        redline = 7000,
        speed = 25.5,
        fuel = 0.5,
        engine_health = 1.0,
        refused = true,
    }
    -- Shift-light pill: width 26 * 0.85 at scale 1.
    local function newest_pill()
        local found
        for _, rect in ipairs(record.rects) do
            if math.abs(rect.w - 22.1) < 0.01 then
                found = rect
            end
        end
        return found
    end
    Hud.draw(record.ui, telemetry, { hud_style = "full" }, 1920, 1080, 0.05)
    local ring = record.outlines[1]
    H.ok(ring.r > 0.9 and ring.g < 0.4, "refused gear ring is red")
    H.ok(newest_pill().a > 0.9, "bright pill right at redline (flash on)")

    telemetry.refused = false
    Hud.draw(record.ui, telemetry, { hud_style = "full" }, 1920, 1080, 0.25)
    ring = record.outlines[#record.outlines]
    H.ok(ring.g > 0.8, "normal gear ring is green")
    H.ok(newest_pill().a < 0.5, "dim pill between flashes")

    telemetry.rpm = 6600
    Hud.draw(record.ui, telemetry, { hud_style = "full" }, 1920, 1080, 0.25)
    H.ok(newest_pill().a > 0.9, "steady pink pill from 500 rpm before redline")
end)

H.test("off style paints nothing and full gauge respects ui_blocked", function()
    local painted = 0
    local ui = {
        draw_rect = function() painted += 1 end,
        draw_rect_outline = function() painted += 1 end,
        draw_line = function() painted += 1 end,
        draw_text = function() painted += 1 end,
        measure_text = function() return 10, 10 end,
        load_font = function() return 1 end,
    }
    local telemetry = { in_vehicle = true, manual = true, gear = 3, readable = true, rpm = 3000,
        redline = 7000, speed = 10 }
    Hud.draw(ui, telemetry, { hud_style = "off" }, 1920, 1080)
    H.eq(painted, 0)
    Hud.draw(ui, telemetry, { hud = false }, 1920, 1080)
    H.eq(painted, 0)
    Hud.draw(ui, { in_vehicle = true, manual = false, ui_blocked = true },
        { hud_style = "full" }, 1920, 1080)
    H.eq(painted, 0)
end)

return true
