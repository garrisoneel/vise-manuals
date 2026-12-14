--!nonstrict
-- Settings for VISE Manuals: defaults, validation and the native payload.
-- Pure: the caller passes vise.storage, so this can be tested offline.

local Settings = {}

-- Bump when a default changes in a way an old saved table should follow once.
-- Version 2: the HUD was redesigned, so the old default-on input debug strip
-- is switched off for existing players; it stays a menu toggle.
Settings.VERSION = 2

Settings.DEFAULTS = {
    version = Settings.VERSION,
    enabled = true,
    start_manual = false,
    pad_shift = "b_x",
    hud = true,
    hud_corner = "br",
    input_debug = false,
    reverse = "stock",
    over_rev = 115,
}

local PAD_SHIFT = { b_x = true, dpad = true, none = true }
local CORNERS = { br = true, bl = true, tr = true, tl = true }
local REVERSE = { gear = true, stock = true }

Settings.PAD_SHIFT_ORDER = { "b_x", "dpad", "none" }
Settings.REVERSE_ORDER = { "stock", "gear" }

local PAD_SHIFT_LABEL = {
    b_x = "B / X taps",
    dpad = "D-pad",
    none = "off",
}

local REVERSE_LABEL = {
    gear = "a gear",
    stock = "the game's",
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

function Settings.reverse_label(value)
    return REVERSE_LABEL[value] or REVERSE_LABEL.gear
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
    if type(raw.hud) == "boolean" then
        out.hud = raw.hud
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
    if type(raw.reverse) == "string" and REVERSE[raw.reverse] then
        out.reverse = raw.reverse
    end
    local over = raw.over_rev
    if type(over) == "number" and over == over then
        out.over_rev = math.floor(math.clamp(over, 100, 200) + 0.5)
    end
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

-- The native half only needs what it acts on.
function Settings.to_native(settings, manual)
    return {
        enabled = settings.enabled,
        manual = manual == true,
        reverse = settings.reverse,
        over_rev = settings.over_rev,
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

function Settings.next_pad_shift(current)
    return next_in(Settings.PAD_SHIFT_ORDER, current)
end

function Settings.next_reverse(current)
    return next_in(Settings.REVERSE_ORDER, current)
end

return Settings
