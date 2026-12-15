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

return true
