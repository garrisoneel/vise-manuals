--!nonstrict
-- Settings for VISE Manuals: defaults, validation and the native payload.
-- Pure: the caller passes vise.storage, so this can be tested offline.

local Settings = {}

-- Bump when a default changes in a way an old saved table should follow once.
-- Version 2: the HUD was redesigned, so the old default-on input debug strip
-- is switched off for existing players; it stays a menu toggle.
-- Version 3 (2.0): the single `hud` on/off flag becomes `hud_style`
-- ("full" | "indicator" | "off"); the full gauge is the new default and an
-- old saved `hud: false` carries over as "off".
Settings.VERSION = 3

local MPH_TO_MPS = 0.44704
Settings.MPH_TO_MPS = MPH_TO_MPS

Settings.DEFAULTS = {
    version = Settings.VERSION,
    enabled = true,
    start_manual = false,
    pad_shift = "b_x",
    hud_style = "full",
    hud_corner = "br",
    input_debug = false,
    over_rev = 115,
    -- Near-stop roll to 1st (braking only) tunables.
    roll_speed_mph = 0.5,
    moving_speed_mph = 1.0,
    brake_threshold_percent = 75,
    brake_throttle_percent = 25,
}

local PAD_SHIFT = { b_x = true, dpad = true, none = true }
local HUD_STYLES = { full = true, indicator = true, off = true }
local CORNERS = { br = true, bl = true, tr = true, tl = true }

Settings.PAD_SHIFT_ORDER = { "b_x", "dpad", "none" }
Settings.HUD_STYLE_ORDER = { "full", "indicator", "off" }

-- Menu actions cycle through these presets. The stored sanitize range is wider,
-- so values can also be hand-edited in the saved JSON.
Settings.ROLL_SPEED_OPTIONS = { 0.5, 1.0, 1.5, 2.0, 2.5, 3.0, 3.5, 4.0, 4.5, 5.0, 6.0, 7.0, 8.0, 10.0, 12.0 }
Settings.MOVING_SPEED_OPTIONS = { 1.0, 1.5, 2.0, 2.5, 3.0, 4.0, 5.0, 5.5, 6.0, 6.7, 7.0, 8.0, 10.0, 12.0, 15.0 }
Settings.BRAKE_OPTIONS = { 0, 5, 10, 15, 20, 25, 30, 40, 50, 60, 70, 75, 80, 90, 100 }
Settings.THROTTLE_OPTIONS = { 0, 5, 10, 15, 20, 25, 30, 40, 50, 75, 100 }

local PAD_SHIFT_LABEL = {
    b_x = "B / X taps",
    dpad = "D-pad",
    none = "off",
}

local HUD_STYLE_LABEL = {
    full = "Full gauge",
    indicator = "Gear indicator",
    off = "Off",
}

function Settings.defaults()
    local copy = {}
    for key, value in Settings.DEFAULTS do
        copy[key] = value
    end
    return copy
end

function Settings.pad_shift_label(value)
    return PAD_SHIFT_LABEL[value] or PAD_SHIFT_LABEL.b_x
end

function Settings.hud_style_label(value)
    return HUD_STYLE_LABEL[value] or HUD_STYLE_LABEL.full
end

function Settings.roll_speed_label(value)
    return string.format("%.1f mph", value)
end

function Settings.moving_speed_label(value)
    return string.format("%.1f mph", value)
end

function Settings.brake_threshold_label(value)
    return string.format("%d%% LT", value)
end

function Settings.brake_throttle_label(value)
    return string.format("%d%% RT", value)
end

local function sanitize_number(raw, low, high, fallback, round_to_int)
    if type(raw) ~= "number" or raw ~= raw then
        return fallback
    end
    local value = math.clamp(raw, low, high)
    if round_to_int then
        return math.floor(value + 0.5)
    end
    return math.floor(value * 10 + 0.5) / 10
end

-- Anything missing or wrong falls back to its default rather than reaching the
-- native as a surprise.
function Settings.sanitize(raw)
    local out = Settings.defaults()
    if type(raw) ~= "table" then
        return out
    end
    local legacy = type(raw.version) ~= "number" or raw.version < Settings.VERSION
    out.version = Settings.VERSION
    if type(raw.enabled) == "boolean" then
        out.enabled = raw.enabled
    end
    if type(raw.start_manual) == "boolean" then
        out.start_manual = raw.start_manual
    end
    if type(raw.hud_style) == "string" and HUD_STYLES[raw.hud_style] then
        out.hud_style = raw.hud_style
    elseif legacy and raw.hud == false then
        out.hud_style = "off"
    end
    if type(raw.input_debug) == "boolean" and not legacy then
        out.input_debug = raw.input_debug
    end
    if type(raw.pad_shift) == "string" and PAD_SHIFT[raw.pad_shift] then
        out.pad_shift = raw.pad_shift
    end
    if type(raw.hud_corner) == "string" and CORNERS[raw.hud_corner] then
        out.hud_corner = raw.hud_corner
    end
    local over = raw.over_rev
    if type(over) == "number" and over == over then
        out.over_rev = math.floor(math.clamp(over, 100, 200) + 0.5)
    end
    out.roll_speed_mph = sanitize_number(raw.roll_speed_mph, 0.5, 15.0,
        out.roll_speed_mph, false)
    out.moving_speed_mph = sanitize_number(raw.moving_speed_mph, 1.0, 30.0,
        out.moving_speed_mph, false)
    -- Keep the hysteresis: the car must re-arm above the roll speed.
    local min_moving = math.floor((out.roll_speed_mph + 0.5) * 10 + 0.5) / 10
    if out.moving_speed_mph < min_moving then
        out.moving_speed_mph = math.min(30.0, min_moving)
    end
    out.brake_threshold_percent = sanitize_number(raw.brake_threshold_percent, 0, 100,
        out.brake_threshold_percent, true)
    out.brake_throttle_percent = sanitize_number(raw.brake_throttle_percent, 0, 100,
        out.brake_throttle_percent, true)
    return out
end

function Settings.load(storage)
    if not storage or type(storage.get) ~= "function" then
        return Settings.defaults()
    end
    local ok, raw = pcall(storage.get, "settings")
    if not ok then
        return Settings.defaults()
    end
    return Settings.sanitize(raw)
end

function Settings.save(storage, settings)
    if not storage or type(storage.set) ~= "function" then
        return false
    end
    local ok, result = pcall(storage.set, "settings", settings)
    return ok and result ~= false
end

-- The native half only needs what it acts on. Distances go over in m/s (the
-- plugin's unit); the saved settings stay in mph for the menu.
function Settings.to_native(settings, manual)
    return {
        enabled = settings.enabled,
        manual = manual == true,
        over_rev = settings.over_rev,
        roll_speed_mps = settings.roll_speed_mph * MPH_TO_MPS,
        moving_speed_mps = settings.moving_speed_mph * MPH_TO_MPS,
        brake_threshold_percent = settings.brake_threshold_percent,
        brake_throttle_percent = settings.brake_throttle_percent,
        hud_style = settings.hud_style,
        -- The plugin only masks B/X from the game when they are the shift
        -- buttons ("b_x"); with "dpad" or "none" the game keeps B/X.
        pad_shift = settings.pad_shift,
    }
end

local function next_in(order, current)
    for index = 1, #order do
        if order[index] == current then
            return order[(index % #order) + 1]
        end
    end
    return order[1]
end

local function next_option(order, current)
    if type(current) ~= "number" or current ~= current then
        return order[1]
    end
    for index = 1, #order do
        if order[index] > current + 1e-6 then
            return order[index]
        end
    end
    return order[1]
end

function Settings.next_pad_shift(current)
    return next_in(Settings.PAD_SHIFT_ORDER, current)
end

function Settings.next_hud_style(current)
    return next_in(Settings.HUD_STYLE_ORDER, current)
end

function Settings.next_roll_speed(current)
    return next_option(Settings.ROLL_SPEED_OPTIONS, current)
end

function Settings.next_moving_speed(current)
    return next_option(Settings.MOVING_SPEED_OPTIONS, current)
end

function Settings.next_brake_threshold(current)
    return next_option(Settings.BRAKE_OPTIONS, current)
end

function Settings.next_brake_throttle(current)
    return next_option(Settings.THROTTLE_OPTIONS, current)
end

return Settings
