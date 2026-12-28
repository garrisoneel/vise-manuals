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
    H.eq(lines[6], "RPM 3210 / 6000 (54%)")
end)

H.test("input debug survives missing telemetry", function()
    local lines = Hud.input_debug_lines({ script_manual = true }, nil)
    H.eq(lines[1], "IN pad=? scr=M plg=? map=? evt=? ui=?")
    H.eq(lines[3], "G sel=- eng=- want=- v=? id=? en=? dry=?")
    H.eq(lines[4], "R min=- max=- first=- rev=- ref=-")
    H.eq(lines[5], "CAR=? RT=0.00 CT=0.00 KN=? last=-")
    H.eq(lines[6], "RPM - / - (-)")
end)

H.test("compact card accent is the shift light: dim, steady, flashing, red on refusal", function()
    local accent = nil
    local border = nil
    local gear_colour = nil
    local ui = {
        draw_rect = function(_, _, w, _, r, g, b, a)
            if w == 26 then
                accent = { r, g, b, a }
            end
        end,
        draw_rect_outline = function(_, _, _, _, r, g, b, a)
            border = { r, g, b, a }
        end,
        draw_text = function(_, _, _, r, g, b)
            gear_colour = { r, g, b }
        end,
        measure_text = function() return 10, 40 end,
        load_font = function() return 1 end,
    }
    local telemetry = {
        in_vehicle = true,
        manual = true,
        gear = 3,
        reverse = 0,
        readable = true,
        rpm = 4000,
        redline = 7000,
        max = 6,
    }
    -- Below redline - 500 rpm: accent dim, border normal and steady.
    Hud.draw(ui, telemetry, { hud = true }, 1920, 1080, 0.05)
    H.ok(accent[1] < 0.5 and accent[4] < 0.5, "dim accent below the shift light")
    H.ok(border[2] > 0.5, "normal muted border")

    -- 500 rpm before redline: steady normal accent at any clock phase.
    telemetry.rpm = 6500
    Hud.draw(ui, telemetry, { hud = true }, 1920, 1080, 0.05)
    local steady = { accent[1], accent[2], accent[3], accent[4] }
    H.ok(steady[1] > 0.8 and steady[2] < 0.7 and steady[4] > 0.9, "muted steady pink accent")
    Hud.draw(ui, telemetry, { hud = true }, 1920, 1080, 0.25)
    H.eq(accent[4], steady[4])

    -- Right at redline (within 100 rpm): flashes 0.2 s on / 0.2 s off; border
    -- and gear number never blink.
    telemetry.rpm = 6950
    Hud.draw(ui, telemetry, { hud = true }, 1920, 1080, 0.05)
    H.eq(accent[4], steady[4]) -- flash on
    H.eq(border[2], 0.66)
    Hud.draw(ui, telemetry, { hud = true }, 1920, 1080, 0.25)
    H.ok(accent[4] < 0.5, "dim accent between flashes")
    H.eq(border[2], 0.66)
    H.ok(gear_colour[1] > 0.8 and gear_colour[2] > 0.8, "gear number does not flash")
    Hud.draw(ui, telemetry, { hud = true }, 1920, 1080, 0.45)
    H.eq(accent[4], steady[4]) -- flash on again

    -- Top gear: steady on instead of flashing.
    telemetry.gear = 6
    Hud.draw(ui, telemetry, { hud = true }, 1920, 1080, 0.25)
    H.eq(accent[4], steady[4])

    telemetry.gear = 3
    telemetry.refused = true
    Hud.draw(ui, telemetry, { hud = true }, 1920, 1080, 0.05)
    H.ok(accent[1] > 0.8 and accent[2] < 0.5, "refused accent turns muted red")
    H.ok(border[1] > 0.8 and border[2] < 0.5, "refused border turns muted red")
    H.ok(gear_colour[1] > 0.8 and gear_colour[2] < 0.5, "refused gear number turns muted red")
end)

H.test("compact card does not cache a not-ready first-frame measurement", function()
    local ready = false
    local drawn = nil
    local ui = {
        draw_rect = function() end,
        draw_rect_outline = function() end,
        draw_text = function(x, y, text)
            drawn = { x = x, y = y, text = text }
        end,
        measure_text = function(text)
            if not ready then
                return 0, 0
            end
            return #text * 30, 60
        end,
        load_font = function() return 1 end,
    }
    local telemetry = { in_vehicle = true, manual = true, gear = 8, reverse = 0 }
    local settings_table = { hud = true, hud_corner = "br" }
    -- First frame: fonts are still building, so draw with the estimate but do
    -- not remember it.
    Hud.draw(ui, telemetry, settings_table, 1920, 1080, 0.0)
    H.ok(drawn ~= nil and drawn.text == "8", "first frame still paints the gear")
    H.eq(drawn.x, 1792 + (Hud.PANEL_W - 10) / 2)

    -- Next frame: the real metrics are used for the same gear text.
    ready = true
    Hud.draw(ui, telemetry, settings_table, 1920, 1080, 0.016)
    H.eq(drawn.text, "8")
    H.eq(drawn.x, 1792 + (Hud.PANEL_W - 30) / 2)
    H.eq(drawn.y, 952 + 8 + (Hud.PANEL_H - 8 - 60) / 2)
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

H.test("shift light is steady 500 rpm before redline and flashes right at redline", function()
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

H.test("full gauge gear and the single mode label follow the mode", function()
    H.eq(Hud.cluster_gear_text({ manual = true, gear = 3, reverse = 0 }), "3")
    H.eq(Hud.cluster_gear_text({ manual = false, readable = true, engaged = 2, reverse = 0 }), "2")
    H.eq(Hud.cluster_gear_text({ manual = false, readable = true, engaged = 0, reverse = 0 }), "R")
    H.eq(Hud.cluster_gear_text({ manual = false, readable = false, engaged = 2, reverse = 0 }), "--")
    H.eq(Hud.cluster_gear_text(nil), "--")
    local label, lit = Hud.manual_indicator({ manual = true })
    H.eq(label, "MANUAL")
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
    -- Muted GTA VI-leaning tones: sage green, sand amber, soft coral, never neon.
    local r, g, b = Hud.engine_tone(96)
    H.ok(g > r and g > b, "healthy engine is muted green")
    H.ok(g < 0.8, "green is muted, not neon")
    local hr, hg, hb = r, g, b
    r, g, b = Hud.engine_tone(60)
    H.ok(r == hr and g == hg and b == hb, "healthy threshold")
    r, g, b = Hud.engine_tone(40)
    H.ok(r > 0.7 and g > 0.5 and b < 0.5, "worn engine is muted amber")
    local mr, mg, mb = r, g, b
    r, g, b = Hud.engine_tone(30)
    H.ok(r == mr and g == mg and b == mb, "warn threshold")
    r, g, b = Hud.engine_tone(10)
    H.ok(r > 0.7 and g < 0.5, "damaged engine is muted red")
    local lr, lg, lb = r, g, b
    r, g, b = Hud.engine_tone(29)
    H.ok(r == lr and g == lg and b == lb, "low threshold")
    r, g, b = Hud.engine_tone(nil)
    H.ok(r < 0.6 and g < 0.6)
    r, g, b = Hud.fuel_tone(50)
    H.ok(r > 0.7 and g > 0.5 and g < 0.8, "fuel is warm sand")
    local fr, fg, fb = r, g, b
    r, g, b = Hud.fuel_tone(16)
    H.ok(r == fr and g == fg and b == fb, "normal fuel tone")
    r, g, b = Hud.fuel_tone(10)
    H.ok(r > 0.7 and g < 0.5, "low fuel is muted red")
    local dr, dg, db = r, g, b
    r, g, b = Hud.fuel_tone(15)
    H.ok(r == dr and g == dg and b == db, "low fuel threshold")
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

local function cluster_ui(options)
    options = options or {}
    local record = {
        texts = {},
        rects = {},
        outlines = {},
        lines = 0,
        measure_calls = 0,
        load_calls = 0,
    }
    record.ui = {
        draw_rect = function(x, y, w, h, r, g, b, a, rounding)
            table.insert(record.rects, { x = x, y = y, w = w, h = h, r = r, g = g, b = b, a = a,
                rounding = rounding })
        end,
        draw_rect_outline = function(x, y, w, h, r, g, b, a, rounding, thickness)
            table.insert(record.outlines, { x = x, y = y, w = w, h = h, r = r, g = g, b = b, a = a,
                rounding = rounding, thickness = thickness })
        end,
        draw_line = function()
            record.lines += 1
        end,
        draw_text = function(x, y, text, r, g, b, a, font)
            table.insert(record.texts, { x = x, y = y, text = tostring(text), r = r, g = g, b = b,
                a = a, font = font })
        end,
        measure_text = function(text, font)
            record.measure_calls += 1
            if options.measure_text then
                return options.measure_text(text, font)
            end
            return #text * 10, 20
        end,
        load_font = function()
            record.load_calls += 1
            return 1
        end,
    }
    return record
end

local function find_text(record, value)
    for _, item in ipairs(record.texts) do
        if item.text == value then
            return item
        end
    end
    return nil
end

local function has_text(record, value)
    return find_text(record, value) ~= nil
end

local function count_rects_width(record, width)
    local count = 0
    for _, rect in ipairs(record.rects) do
        if math.abs(rect.w - width) < 0.01 then
            count += 1
        end
    end
    return count
end

H.test("full gauge draws the dial, gear, speed, fuel and engine chips", function()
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
    H.ok(record.lines > 90, "dial arc, ticks, needle and bars are drawn")
    H.ok(record.lines < 190, "draw call count stays bounded")
    H.ok(#record.rects > 5)
    H.ok(#record.outlines >= 3, "gear ring and two chip outlines")
    H.ok(has_text(record, "MANUAL"), "single mode label")
    H.eq(find_text({ texts = record.texts }, "MAN") == nil, true)
    H.eq(find_text({ texts = record.texts }, "AUTO") == nil, true)
    H.eq(find_text({ texts = record.texts }, "MANUAL") ~= nil, true)
    H.ok(has_text(record, "MPH"), "units")
    H.ok(has_text(record, "FUEL") and has_text(record, "38%"), "fuel chip text")
    H.ok(has_text(record, "ENGINE") and has_text(record, "96%"), "engine chip text")
    -- Scale labels 0..8 are all present.
    for _, digit in ipairs({ "0", "1", "2", "3", "4", "5", "6", "7", "8" }) do
        H.ok(has_text(record, digit), "scale number " .. digit)
    end
    -- No shift-light pill remains (old pill width was 26 * 0.85).
    H.eq(count_rects_width(record, 22.1), 0)
end)

H.test("full gauge scale labels are centred at their radial slots (including 1)", function()
    local record = cluster_ui()
    local layout = Hud.cluster_layout("br", 1920, 1080)
    Hud.draw(record.ui, {
        in_vehicle = true, manual = true, readable = true, gear = 3, reverse = 0,
        rpm = 4000, redline = 7000, speed = 25.5, fuel = 0.5, engine_health = 1.0,
    }, { hud_style = "full" }, 1920, 1080, 0.1)
    local start = math.rad(135)
    local sweep = math.rad(270)
    for index = 0, 8 do
        local angle = start + sweep * (index / 8)
        local ex = layout.cx + math.cos(angle) * layout.radius * 0.72
        local ey = layout.cy + math.sin(angle) * layout.radius * 0.72
        local found = false
        for _, item in ipairs(record.texts) do
            if item.text == tostring(index) and math.abs(item.y - (ey - 10)) < 1e-6
                and math.abs(item.x - (ex - 5)) < 1e-6 then
                found = true
                break
            end
        end
        H.ok(found, "scale label " .. index .. " is centred on its radial slot")
    end
end)

H.test("full gauge text is not drawn from a not-ready font and is cached after warm-up", function()
    local ready = false
    local record = cluster_ui({
        measure_text = function(text)
            if not ready then
                return 0, 0
            end
            return #text * 10, 20
        end,
    })
    local telemetry = {
        in_vehicle = true,
        manual = true,
        readable = true,
        gear = 3,
        reverse = 0,
        rpm = 4000,
        redline = 7000,
        speed = 25.5,
        fuel = 0.384,
        engine_health = 0.96,
    }
    -- First frame: fonts are still building; nothing is painted from zero metrics.
    Hud.draw(record.ui, telemetry, { hud_style = "full" }, 1920, 1080, 0.1)
    H.eq(#record.texts, 0)
    H.eq(record.lines, 0)
    H.eq(#record.rects, 0)

    ready = true
    Hud.draw(record.ui, telemetry, { hud_style = "full" }, 1920, 1080, 0.1)
    H.ok(has_text(record, "MANUAL") and has_text(record, "MPH"))
    H.ok(has_text(record, "FUEL") and has_text(record, "38%"))
    H.ok(has_text(record, "ENGINE") and has_text(record, "96%"))
    local measures = record.measure_calls
    local loads = record.load_calls
    H.ok(measures > 0 and loads > 0)

    -- Steady state: no measure_text or load_font calls at all.
    Hud.draw(record.ui, telemetry, { hud_style = "full" }, 1920, 1080, 0.2)
    H.eq(record.measure_calls, measures)
    H.eq(record.load_calls, loads)
end)

H.test("full gauge speed digits use fixed slots and leading zeros dim only their slot", function()
    local record = cluster_ui()
    local layout = Hud.cluster_layout("br", 1920, 1080)
    local speed_y = layout.cy + layout.radius * 0.35
    local function speed_draws(mph)
        record.texts = {}
        Hud.draw(record.ui, {
            in_vehicle = true, manual = true, readable = true, gear = 3, reverse = 0,
            rpm = 4000, redline = 7000,
            speed = mph / Hud.MPH_PER_MPS,
            fuel = 0.5, engine_health = 1.0,
        }, { hud_style = "full" }, 1920, 1080, 0.1)
        local slots = {}
        for _, item in ipairs(record.texts) do
            if math.abs(item.y - speed_y) < 0.01 then
                table.insert(slots, item)
            end
        end
        table.sort(slots, function(a, b) return a.x < b.x end)
        return slots
    end
    local base = speed_draws(0)
    H.eq(#base, 3)
    H.eq(base[1].text .. base[2].text .. base[3].text, "000")
    H.ok(base[1].r < 0.5 and base[2].r < 0.5 and base[3].r > 0.8,
        "leading zeros dim, last digit bright")
    local xs = { base[1].x, base[2].x, base[3].x }

    local function check_slots(mph, digits, dim)
        local slots = speed_draws(mph)
        H.eq(#slots, 3, "three fixed slots at " .. mph .. " mph")
        local joined = ""
        for i = 1, 3 do
            H.near(slots[i].x, xs[i], 1e-6, "slot x never moves at " .. mph .. " mph")
            joined = joined .. slots[i].text
            if dim[i] then
                H.ok(slots[i].r < 0.5, "dim slot " .. i .. " at " .. mph)
            else
                H.ok(slots[i].r > 0.8, "bright slot " .. i .. " at " .. mph)
            end
        end
        H.eq(joined, digits)
    end
    check_slots(5, "005", { true, true, false })
    check_slots(57, "057", { true, false, false })
    check_slots(100, "100", { false, false, false })
end)

H.test("full gauge chips have fixed non-overlapping semitransparent backgrounds", function()
    local record = cluster_ui()
    local telemetry = {
        in_vehicle = true,
        manual = true,
        readable = true,
        gear = 3,
        reverse = 0,
        rpm = 4000,
        redline = 7000,
        speed = 25.5,
        fuel = 0.384,
        engine_health = 0.96,
    }
    Hud.draw(record.ui, telemetry, { hud_style = "full" }, 1920, 1080, 0.1)
    local chips = {}
    for _, rect in ipairs(record.rects) do
        if rect.w > 80 and rect.h > 15 and rect.h < 45 then
            table.insert(chips, rect)
        end
    end
    table.sort(chips, function(a, b) return a.x < b.x end)
    H.eq(#chips, 2)
    local fuel_chip, engine_chip = chips[1], chips[2]
    H.ok(fuel_chip.x + fuel_chip.w < engine_chip.x, "chips do not overlap")
    H.ok(fuel_chip.w > 80 and engine_chip.w > 80)
    H.ok(fuel_chip.a > 0.5 and fuel_chip.a < 1.0, "semitransparent chip background")
    H.eq(fuel_chip.rounding, fuel_chip.h / 2, "pill rounding")
    H.eq(engine_chip.rounding, engine_chip.h / 2)
    H.eq(fuel_chip.y, engine_chip.y)

    local fuel_label = find_text(record, "FUEL")
    local fuel_val = find_text(record, "38%")
    local engine_label = find_text(record, "ENGINE")
    local engine_val = find_text(record, "96%")
    H.ok(fuel_label.x >= fuel_chip.x and fuel_label.x < fuel_chip.x + fuel_chip.w)
    H.ok(fuel_val.x > fuel_label.x and fuel_val.x + 30 <= fuel_chip.x + fuel_chip.w)
    H.ok(engine_label.x >= engine_chip.x and engine_label.x < engine_chip.x + engine_chip.w)
    H.ok(engine_val.x > engine_label.x and engine_val.x + 30 <= engine_chip.x + engine_chip.w)
    -- Chip widths stay fixed when the values change (100% uses the reserved slots).
    local before = { fuel_chip.w, engine_chip.w }
    record.rects = {}
    record.texts = {}
    telemetry.fuel = 1.0
    telemetry.engine_health = 0.05
    Hud.draw(record.ui, telemetry, { hud_style = "full" }, 1920, 1080, 0.2)
    local after = {}
    for _, rect in ipairs(record.rects) do
        if rect.w > 80 and rect.h > 15 and rect.h < 45 then
            table.insert(after, rect)
        end
    end
    table.sort(after, function(a, b) return a.x < b.x end)
    H.eq(#after, 2)
    H.eq(after[1].w, before[1])
    H.eq(after[2].w, before[2])
    H.ok(has_text(record, "100%") and has_text(record, "5%"))
end)

H.test("full gauge shows one AUTO label and the car's own gear while automatic", function()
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
    local auto_text = find_text(record, "AUTO")
    H.ok(auto_text ~= nil)
    H.eq(find_text({ texts = record.texts }, "MANUAL") == nil, true)
    H.ok(has_text(record, "R"), "reverse on the centre disc")
    local dashes = 0
    for _, item in ipairs(record.texts) do
        if item.text == "--" then
            dashes += 1
        end
    end
    H.eq(dashes, 2, "both unknown sensor chips show --")

    -- MANUAL and AUTO share the exact same centre position.
    local manual_record = cluster_ui()
    telemetry.manual = true
    telemetry.gear = 3
    telemetry.readable = true
    Hud.draw(manual_record.ui, telemetry, { hud_style = "full" }, 1920, 1080, 0.1)
    local manual_text = find_text(manual_record, "MANUAL")
    H.ok(manual_text ~= nil)
    local auto_centre = auto_text.x + 4 * 10 / 2
    local manual_centre = manual_text.x + 6 * 10 / 2
    H.near(manual_centre, auto_centre, 1e-6, "mode label stays in one place")
    H.eq(record.lines, manual_record.lines)
end)

H.test("full gauge marks a refused shift red and has no shift light", function()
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
    Hud.draw(record.ui, telemetry, { hud_style = "full" }, 1920, 1080, 0.05)
    local ring = record.outlines[1]
    H.ok(ring.r > 0.75 and ring.g < 0.5, "refused gear ring is muted red")
    H.eq(count_rects_width(record, 22.1), 0, "no shift indicator pill")

    telemetry.refused = false
    record.outlines = {}
    Hud.draw(record.ui, telemetry, { hud_style = "full" }, 1920, 1080, 0.25)
    ring = record.outlines[1]
    H.ok(ring.g > 0.65 and ring.r < 0.6, "normal gear ring is muted green")
    H.eq(count_rects_width(record, 22.1), 0)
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
