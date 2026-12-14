local H = require("./harness")
local Hud = require("../../packages/vise_manuals/scripts/lib/hud")

H.test("no telemetry draws nothing", function()
    H.eq(Hud.gear_text(nil), "--")
    H.eq(Hud.mode_text(nil), "AUTO")
end)

H.test("manual shows the selected gear", function()
    local t = { manual = true, gear = 3, engaged = 2, reverse = 0 }
    H.eq(Hud.gear_text(t), "3")
end)

H.test("automatic shows the gear in the box", function()
    local t = { manual = false, gear = 5, engaged = 2, reverse = 0 }
    H.eq(Hud.gear_text(t), "2")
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

H.test("mode text", function()
    H.eq(Hud.mode_text({ manual = true }), "MANUAL")
    H.eq(Hud.mode_text({ manual = false }), "AUTO")
end)

H.test("the rev bar is a share of the redline, clamped", function()
    H.near(Hud.bar_fraction(3000, 6000), 0.5, 0.0001)
    H.near(Hud.bar_fraction(9000, 6000), 1.0, 0.0001)
    H.near(Hud.bar_fraction(-5, 6000), 0.0, 0.0001)
    H.near(Hud.bar_fraction(3000, 0), 0.0, 0.0001)
    H.near(Hud.bar_fraction(nil, 6000), 0.0, 0.0001)
end)

H.test("the bar goes green, amber, red", function()
    local r1, g1 = Hud.bar_color(0.2, false)
    local r2, g2 = Hud.bar_color(0.75, false)
    local r3, g3 = Hud.bar_color(0.95, false)
    H.ok(g1 > r1, "green at low revs")
    H.ok(r2 > g2, "amber in the middle")
    H.ok(r3 > g3, "red at the top")
end)

H.test("a refusal is red whatever the revs", function()
    local r, g, b = Hud.bar_color(0.1, true)
    H.ok(r > 0.9 and g < 0.5 and b < 0.5, "refusal red")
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

H.test("rpm text is whole and never negative", function()
    H.eq(Hud.format_rpm(2999.6), "3000")
    H.eq(Hud.format_rpm(-4), "")
    H.eq(Hud.format_rpm(0 / 0), "")
end)

return true
