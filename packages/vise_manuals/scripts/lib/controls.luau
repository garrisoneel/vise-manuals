--!nonstrict
-- Turns pad and keyboard state into shift actions.
--
-- Pure and time-based: the caller passes the tick's time and the input snapshot,
-- so the tap/hold rules can be tested without a game.
--
-- The pad's B and X are also the game's own car actions. A short tap is a shift;
-- a hold is left to the game, which has already seen it. Switching manual and
-- automatic is not a pad bind: it lives in the car menu (docs/car-menu.md), the
-- VISE menu, and on M.

local Controls = {}
Controls.__index = Controls

function Controls.new(config)
    config = config or {}
    return setmetatable({
        pad_shift = config.pad_shift or "b_x",
        tap_seconds = config.tap_seconds or 0.25,
        b_down = false,
        x_down = false,
        b_at = 0,
        x_at = 0,
    }, Controls)
end

local function empty_input()
    return {}
end

function Controls:update(now, input)
    input = input or empty_input()
    local actions = {}

    local function shift(direction)
        table.insert(actions, { kind = "shift", dir = direction })
    end

    -- Keyboard is always live, whatever the pad mapping is.
    if input.key_up_just then
        shift(1)
    end
    if input.key_down_just then
        shift(-1)
    end

    if self.pad_shift == "dpad" then
        if input.pad_up_just then
            shift(1)
        end
        if input.pad_down_just then
            shift(-1)
        end
    end

    if self.pad_shift == "none" then
        return actions
    end

    if input.b_just then
        self.b_down = true
        self.b_at = now
    end
    if input.x_just then
        self.x_down = true
        self.x_at = now
    end

    if not input.b_down then
        if self.b_down and now - self.b_at <= self.tap_seconds and self.pad_shift == "b_x" then
            shift(1)
        end
        self.b_down = false
    end

    if not input.x_down then
        if self.x_down and now - self.x_at <= self.tap_seconds and self.pad_shift == "b_x" then
            shift(-1)
        end
        self.x_down = false
    end

    return actions
end

return Controls
