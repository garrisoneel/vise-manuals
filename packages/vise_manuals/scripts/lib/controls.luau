--!nonstrict
-- Turns pad and keyboard state into shift / mode actions.
--
-- Pure and time-based: the caller passes the tick's time and the input snapshot,
-- so the tap/hold/combo rules can be tested without a game.
--
-- The pad's B and X are also the game's own car actions. A short tap is a shift;
-- a hold is left to the game, which has already seen it. Holding B and X
-- together within the combo window switches manual and automatic.

local Controls = {}
Controls.__index = Controls

function Controls.new(config)
    config = config or {}
    return setmetatable({
        pad_shift = config.pad_shift or "b_x",
        tap_seconds = config.tap_seconds or 0.25,
        combo_seconds = config.combo_seconds or 0.12,
        b_down = false,
        x_down = false,
        b_at = 0,
        x_at = 0,
        b_used = false,
        x_used = false,
        combo_done = false,
    }, Controls)
end

local function empty_input()
    return {}
end

-- Drop any held/pending tap state without reporting a shift (used when a menu,
-- phone or shop takes the pad).
function Controls:cancel()
    self.b_down = false
    self.x_down = false
    self.b_used = false
    self.x_used = false
    self.combo_done = false
end

function Controls:update(now, input)
    input = input or empty_input()
    local actions = {}

    local function shift(direction)
        table.insert(actions, { kind = "shift", dir = direction })
    end
    local function toggle()
        table.insert(actions, { kind = "mode" })
    end

    -- Keyboard is always live, whatever the pad mapping is.
    if input.key_up_just then
        shift(1)
    end
    if input.key_down_just then
        shift(-1)
    end
    if input.key_mode_just then
        toggle()
    end

    if self.pad_shift == "dpad" then
        if input.pad_up_just then
            shift(1)
        end
        if input.pad_down_just then
            shift(-1)
        end
    end

    -- B/X are tracked for the mode combo in every pad mapping: the combo is
    -- not a shift. Short taps only shift with pad_shift == "b_x"; with "dpad"
    -- or "none" B/X belong to the game and a tap does nothing here.

    if input.b_just then
        self.b_down = true
        self.b_at = now
        self.b_used = false
    end
    if input.x_just then
        self.x_down = true
        self.x_at = now
        self.x_used = false
    end

    -- B and X held together: switch mode, and neither counts as a tap.
    if self.b_down and self.x_down and not self.combo_done then
        if math.abs(self.b_at - self.x_at) <= self.combo_seconds then
            self.combo_done = true
            self.b_used = true
            self.x_used = true
            toggle()
        end
    end

    if not input.b_down then
        if self.b_down and not self.b_used then
            if now - self.b_at <= self.tap_seconds and self.pad_shift == "b_x" then
                shift(1)
            end
        end
        self.b_down = false
    end

    if not input.x_down then
        if self.x_down and not self.x_used then
            if now - self.x_at <= self.tap_seconds and self.pad_shift == "b_x" then
                shift(-1)
            end
        end
        self.x_down = false
    end

    if not self.b_down and not self.x_down then
        self.combo_done = false
        self.b_used = false
        self.x_used = false
    end

    return actions
end

return Controls
