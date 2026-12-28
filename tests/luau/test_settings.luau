local H = require("./harness")
local Settings = require("../../packages/vise_manuals/scripts/lib/settings")

H.test("defaults are what the README says", function()
    local s = Settings.defaults()
    H.eq(s.enabled, true)
    H.eq(s.start_manual, false)
    H.eq(s.pad_shift, "b_x")
    H.eq(s.hud_style, "full")
    H.eq(s.hud, nil) -- old on/off flag is replaced by hud_style
    H.eq(s.hud_corner, "br")
    H.eq(s.input_debug, false)
    H.eq(s.over_rev, 115)
    H.eq(s.roll_speed_mph, 0.5)
    H.eq(s.moving_speed_mph, 1.0)
    H.eq(s.stall_idle_percent, nil) -- stall downshift was removed
    H.eq(s.brake_threshold_percent, 75)
    H.eq(s.brake_throttle_percent, 25)
    H.eq(s.reverse, nil)
end)

H.test("defaults are a copy, not the table", function()
    local a = Settings.defaults()
    a.enabled = false
    H.eq(Settings.defaults().enabled, true)
end)

H.test("junk in storage falls back to defaults", function()
    local s = Settings.sanitize(nil)
    H.eq(s.pad_shift, "b_x")
    s = Settings.sanitize("nonsense")
    H.eq(s.enabled, true)
    s = Settings.sanitize({ pad_shift = "spacebar", hud_corner = "middle" })
    H.eq(s.pad_shift, "b_x")
    H.eq(s.hud_corner, "br")
end)

H.test("valid values survive", function()
    local s = Settings.sanitize({
        version = Settings.VERSION,
        enabled = false,
        start_manual = true,
        pad_shift = "dpad",
        hud_style = "indicator",
        hud_corner = "tl",
        input_debug = true,
        over_rev = 130,
    })
    H.eq(s.enabled, false)
    H.eq(s.start_manual, true)
    H.eq(s.pad_shift, "dpad")
    H.eq(s.hud_style, "indicator")
    H.eq(s.hud_corner, "tl")
    H.eq(s.input_debug, true)
    H.eq(s.over_rev, 130)
end)

H.test("old saved settings drop the debug overlay once", function()
    local s = Settings.sanitize({ input_debug = true, reverse = "gear" })
    H.eq(s.input_debug, false)
    H.eq(s.reverse, nil) -- the removed reverse setting is ignored
    H.eq(s.version, Settings.VERSION)
end)

H.test("the old hud flag migrates to hud_style", function()
    -- Existing saved tables (version < 3): an explicit off stays off, on
    -- upgrades to the new full gauge default.
    H.eq(Settings.sanitize({ version = 2, hud = false }).hud_style, "off")
    H.eq(Settings.sanitize({ version = 2, hud = true }).hud_style, "full")
    H.eq(Settings.sanitize({ hud = false }).hud_style, "off")
    H.eq(Settings.sanitize({ hud = false }).hud, nil)
    -- A current-version table ignores the removed key.
    H.eq(Settings.sanitize({ version = Settings.VERSION, hud = false }).hud_style, "full")
    -- Invalid styles fall back to the default; all three valid ones survive.
    H.eq(Settings.sanitize({ version = Settings.VERSION, hud_style = "neon" }).hud_style, "full")
    for _, style in Settings.HUD_STYLE_ORDER do
        H.eq(Settings.sanitize({ version = Settings.VERSION, hud_style = style }).hud_style, style)
    end
end)

H.test("over_rev is clamped and rounded", function()
    H.eq(Settings.sanitize({ over_rev = 40 }).over_rev, 100)
    H.eq(Settings.sanitize({ over_rev = 300 }).over_rev, 200)
    H.eq(Settings.sanitize({ over_rev = 117.6 }).over_rev, 118)
    H.eq(Settings.sanitize({ over_rev = 0 / 0 }).over_rev, 115)
    H.eq(Settings.sanitize({ over_rev = "high" }).over_rev, 115)
end)

H.test("load and save go through storage", function()
    local stored = { settings = { pad_shift = "dpad" } }
    local storage = {
        get = function(key)
            return stored[key]
        end,
        set = function(key, value)
            stored[key] = value
            return true
        end,
    }
    H.eq(Settings.load(storage).pad_shift, "dpad")
    local s = Settings.defaults()
    s.pad_shift = "none"
    H.ok(Settings.save(storage, s))
    H.eq(stored.settings.pad_shift, "none")
end)

H.test("storage that throws is not fatal", function()
    local storage = {
        get = function()
            error("no")
        end,
        set = function()
            error("no")
        end,
    }
    H.eq(Settings.load(storage).enabled, true)
    H.not_ok(Settings.save(storage, Settings.defaults()))
    H.eq(Settings.load(nil).enabled, true)
end)

H.test("tuning values are sanitized, clamped and rounded", function()
    local s = Settings.sanitize({
        version = Settings.VERSION,
        roll_speed_mph = 1.54,
        moving_speed_mph = 3.27,
        brake_threshold_percent = 27.4,
        brake_throttle_percent = 33.5,
        stall_idle_percent = 111.6, -- removed stall-downshift key is ignored
    })
    H.eq(s.roll_speed_mph, 1.5)
    H.eq(s.moving_speed_mph, 3.3)
    H.eq(s.brake_threshold_percent, 27)
    H.eq(s.brake_throttle_percent, 34)
    H.eq(s.stall_idle_percent, nil)

    s = Settings.sanitize({
        roll_speed_mph = 99,
        moving_speed_mph = 99,
        brake_threshold_percent = 500,
        brake_throttle_percent = -4,
    })
    H.eq(s.roll_speed_mph, 15)
    H.eq(s.moving_speed_mph, 30)
    H.eq(s.brake_threshold_percent, 100)
    H.eq(s.brake_throttle_percent, 0)

    s = Settings.sanitize({
        roll_speed_mph = 0 / 0,
        moving_speed_mph = "fast",
        brake_threshold_percent = "half",
        brake_throttle_percent = 0 / 0,
    })
    H.eq(s.roll_speed_mph, 0.5)
    H.eq(s.moving_speed_mph, 1.0)
    H.eq(s.brake_threshold_percent, 75)
    H.eq(s.brake_throttle_percent, 25)
end)

H.test("saved user tuning survives a load", function()
    local s = Settings.sanitize({
        version = Settings.VERSION,
        roll_speed_mph = 0.5,
        moving_speed_mph = 1,
        brake_threshold_percent = 75,
        brake_throttle_percent = 25,
        stall_idle_percent = 125,
    })
    H.eq(s.roll_speed_mph, 0.5)
    H.eq(s.moving_speed_mph, 1.0)
    H.eq(s.brake_threshold_percent, 75)
    H.eq(s.brake_throttle_percent, 25)
    H.eq(s.stall_idle_percent, nil)
end)

H.test("re-arm speed always stays above the roll speed", function()
    local s = Settings.sanitize({
        roll_speed_mph = 8.0,
        moving_speed_mph = 5.0,
    })
    H.eq(s.roll_speed_mph, 8.0)
    H.eq(s.moving_speed_mph, 8.5)
end)

H.test("tuning actions cycle through their presets and wrap", function()
    H.eq(Settings.next_roll_speed(0.5), 1.0)
    H.eq(Settings.next_roll_speed(12.0), 0.5)
    H.eq(Settings.next_roll_speed(0 / 0), 0.5)
    H.eq(Settings.next_moving_speed(1.0), 1.5)
    H.eq(Settings.next_moving_speed(15.0), 1.0)
    H.eq(Settings.next_brake_threshold(75), 80)
    H.eq(Settings.next_brake_threshold(100), 0)
    H.eq(Settings.next_brake_throttle(25), 30)
    H.eq(Settings.next_brake_throttle(100), 0)
    H.eq(Settings.next_roll_speed(3.7), 4.0) -- hand-edited values advance to next preset
    H.eq(Settings.next_stall_idle, nil) -- stall downshift was removed
end)

H.test("tuning labels show units", function()
    H.eq(Settings.roll_speed_label(0.5), "0.5 mph")
    H.eq(Settings.moving_speed_label(1.0), "1.0 mph")
    H.eq(Settings.brake_threshold_label(75), "75% LT")
    H.eq(Settings.brake_throttle_label(25), "25% RT")
end)

H.test("the native payload carries what the plugin acts on", function()
    local s = Settings.defaults()
    local payload = Settings.to_native(s, true)
    H.eq(payload.enabled, true)
    H.eq(payload.manual, true)
    H.eq(payload.over_rev, 115)
    H.eq(payload.reverse, nil) -- reverse is gone; the game owns brake-to-reverse
    H.eq(payload.pad_shift, "b_x") -- the plugin masks B/X only for b_x
    H.eq(payload.input_debug, nil) -- the plugin never sees the interface settings
    local dpad = Settings.defaults()
    dpad.pad_shift = "dpad"
    H.eq(Settings.to_native(dpad, true).pad_shift, "dpad")
    dpad.pad_shift = "none"
    H.eq(Settings.to_native(dpad, true).pad_shift, "none")
    H.ok(math.abs(payload.roll_speed_mps - 0.5 * 0.44704) < 1e-9)
    H.ok(math.abs(payload.moving_speed_mps - 1.0 * 0.44704) < 1e-9)
    H.eq(payload.stall_idle_percent, nil)
    H.eq(payload.brake_threshold_percent, 75)
    H.eq(payload.brake_throttle_percent, 25)
    H.eq(payload.hud_style, "full") -- tells the plugin to run the live full gauge
    local indicator = Settings.defaults()
    indicator.hud_style = "indicator"
    H.eq(Settings.to_native(indicator, false).hud_style, "indicator")
end)

H.test("hud style cycles full -> indicator -> off and wraps", function()
    H.eq(Settings.next_hud_style("full"), "indicator")
    H.eq(Settings.next_hud_style("indicator"), "off")
    H.eq(Settings.next_hud_style("off"), "full")
    H.eq(Settings.next_hud_style("garbage"), "full")
    H.eq(Settings.hud_style_label("full"), "Full gauge")
    H.eq(Settings.hud_style_label("indicator"), "Gear indicator")
    H.eq(Settings.hud_style_label("off"), "Off")
    H.eq(Settings.hud_style_label(nil), "Full gauge")
end)

H.test("cycles wrap", function()
    H.eq(Settings.next_pad_shift("b_x"), "dpad")
    H.eq(Settings.next_pad_shift("dpad"), "none")
    H.eq(Settings.next_pad_shift("none"), "b_x")
    H.eq(Settings.next_pad_shift("garbage"), "b_x")
end)

H.test("labels exist for every value", function()
    for _, value in Settings.PAD_SHIFT_ORDER do
        H.ok(#Settings.pad_shift_label(value) > 0)
    end
    for _, value in Settings.HUD_STYLE_ORDER do
        H.ok(#Settings.hud_style_label(value) > 0)
    end
end)

return true
