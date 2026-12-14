local H = require("./harness")
local Controls = require("../../packages/vise_manuals/scripts/lib/controls")

local function kinds(actions)
    local out = {}
    for _, action in actions do
        table.insert(out, action.kind .. (action.dir and (action.dir > 0 and "+" or "-") or ""))
    end
    return table.concat(out, ",")
end

H.test("a B tap shifts up on release", function()
    local c = Controls.new({ pad_shift = "b_x" })
    H.eq(#c:update(0.0, { b_just = true, b_down = true }), 0)
    H.eq(#c:update(0.1, { b_down = true }), 0)
    local actions = c:update(0.2, { b_down = false })
    H.eq(#actions, 1)
    H.eq(actions[1].kind, "shift")
    H.eq(actions[1].dir, 1)
end)

H.test("an X tap shifts down on release", function()
    local c = Controls.new({ pad_shift = "b_x" })
    c:update(0.0, { x_just = true, x_down = true })
    local actions = c:update(0.15, { x_down = false })
    H.eq(#actions, 1)
    H.eq(actions[1].dir, -1)
end)

H.test("holding B is the game's own action, not a shift", function()
    local c = Controls.new({ pad_shift = "b_x", tap_seconds = 0.25 })
    c:update(0.0, { b_just = true, b_down = true })
    c:update(0.3, { b_down = true })
    local actions = c:update(0.6, { b_down = false })
    H.eq(#actions, 0)
end)

H.test("B and X are independent shifts, no combo", function()
    local c = Controls.new({ pad_shift = "b_x" })
    H.eq(#c:update(0.0, { b_just = true, b_down = true }), 0)
    H.eq(#c:update(0.05, { b_down = true, x_just = true, x_down = true }), 0)
    H.eq(kinds(c:update(0.10, { x_down = true })), "shift+")
    H.eq(kinds(c:update(0.15, {})), "shift-")
end)

H.test("both released at once are two taps", function()
    local c = Controls.new({ pad_shift = "b_x" })
    c:update(0.0, { b_just = true, b_down = true })
    c:update(0.05, { b_down = true, x_just = true, x_down = true })
    H.eq(kinds(c:update(0.10, {})), "shift+,shift-")
end)

H.test("a tap exactly at the limit still counts", function()
    local c = Controls.new({ pad_shift = "b_x", tap_seconds = 0.25 })
    c:update(0.0, { b_just = true, b_down = true })
    H.eq(kinds(c:update(0.25, {})), "shift+")
end)

H.test("a tap past the limit does not", function()
    local c = Controls.new({ pad_shift = "b_x", tap_seconds = 0.25 })
    c:update(0.0, { b_just = true, b_down = true })
    H.eq(#c:update(0.251, {}), 0)
end)

H.test("dpad mode shifts on the D-pad and not on B", function()
    local c = Controls.new({ pad_shift = "dpad" })
    H.eq(kinds(c:update(0.0, { pad_up_just = true })), "shift+")
    H.eq(kinds(c:update(0.1, { pad_down_just = true })), "shift-")
    c:update(0.2, { b_just = true, b_down = true })
    H.eq(#c:update(0.3, {}), 0)
end)

H.test("dpad mode does not bind B and X to anything", function()
    local c = Controls.new({ pad_shift = "dpad" })
    c:update(0.0, { b_just = true, b_down = true })
    H.eq(#c:update(0.05, { b_down = true, x_just = true, x_down = true }), 0)
    H.eq(#c:update(0.10, {}), 0)
end)

H.test("pad shifting off leaves the pad alone", function()
    local c = Controls.new({ pad_shift = "none" })
    c:update(0.0, { b_just = true, b_down = true })
    H.eq(#c:update(0.1, {}), 0)
    c:update(0.2, { x_just = true, x_down = true })
    H.eq(#c:update(0.3, {}), 0)
    H.eq(#c:update(0.4, { pad_up_just = true }), 0)
end)

H.test("keyboard always works, whatever the pad mapping", function()
    local c = Controls.new({ pad_shift = "none" })
    H.eq(kinds(c:update(0.0, { key_up_just = true })), "shift+")
    H.eq(kinds(c:update(0.1, { key_down_just = true })), "shift-")
end)

H.test("two taps are two shifts", function()
    local c = Controls.new({ pad_shift = "b_x" })
    local total = 0
    total += #c:update(0.0, { b_just = true, b_down = true })
    total += #c:update(0.1, { b_down = true })
    total += #c:update(0.2, {})
    total += #c:update(0.3, { b_just = true, b_down = true })
    total += #c:update(0.4, {})
    H.eq(total, 2)
end)

H.test("a held button does not leak into the next press", function()
    local c = Controls.new({ pad_shift = "b_x" })
    c:update(0.0, { b_just = true, b_down = true })
    H.eq(#c:update(0.5, {}), 0) -- a hold, no shift
    c:update(0.6, { b_just = true, b_down = true })
    H.eq(kinds(c:update(0.7, {})), "shift+")
end)

return true
