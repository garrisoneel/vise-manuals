local H = require("./harness")
local Settings = require("../../packages/vise_manuals/scripts/lib/settings")

H.test("defaults are what the README says", function()
    local s = Settings.defaults()
    H.eq(s.enabled, true)
    H.eq(s.start_manual, false)
    H.eq(s.pad_shift, "b_x")
    H.eq(s.hud, true)
    H.eq(s.hud_corner, "br")
    H.eq(s.input_debug, false)
    H.eq(s.over_rev, 115)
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
        hud = false,
        hud_corner = "tl",
        input_debug = true,
        over_rev = 130,
    })
    H.eq(s.enabled, false)
    H.eq(s.start_manual, true)
    H.eq(s.pad_shift, "dpad")
    H.eq(s.hud, false)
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

H.test("the native payload carries what the plugin acts on", function()
    local s = Settings.defaults()
    local payload = Settings.to_native(s, true)
    H.eq(payload.enabled, true)
    H.eq(payload.manual, true)
    H.eq(payload.over_rev, 115)
    H.eq(payload.reverse, nil) -- reverse is gone; the game owns brake-to-reverse
    H.eq(payload.pad_shift, nil) -- the plugin never sees the interface settings
    H.eq(payload.input_debug, nil)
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
end)

return true
