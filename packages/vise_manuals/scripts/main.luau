--!nonstrict
-- VISE Manuals — the Luau half.
--
-- Reads the pad (through VISE's input, which sees vise-mnk's virtual pad for
-- keyboard players), turns taps into shift requests, keeps the settings, draws
-- the gear display and offers a page in the VISE menu. The gearbox work itself
-- is in plugins/vise-manuals.asi; this script only asks.

local Settings = require("@/settings")
local Controls = require("@/controls")
local Hud = require("@/hud")
local Carmenu = require("@/carmenu")

local SETTINGS_EVENT = "vise:manuals.settings"
local INPUT_EVENT = "vise:manuals.input"
local TELEMETRY_EVENT = "vise:manuals.telemetry"

local settings = Settings.load(vise.storage)
local manual = settings.start_manual == true
local controls = Controls.new({ pad_shift = settings.pad_shift })
local telemetry = nil
local clock = 0.0
local sync_accum = 0.0
local resend_accum = 0.0
local menu = nil

local function emit(name, payload)
    if vise.events and type(vise.events.emit) == "function" then
        pcall(vise.events.emit, name, payload)
    end
end

local function save_settings()
    if not Settings.save(vise.storage, settings) then
        if vise.log then
            vise.log("vise-manuals: could not save settings")
        end
    end
end

local function send_settings()
    emit(SETTINGS_EVENT, Settings.to_native(settings, manual))
end

local function set_manual(value)
    manual = value == true
    send_settings()
    if menu then
        pcall(menu.page.set_toggle, menu.page, "manual", manual)
    end
end

-- ---------------------------------------------------------------------------
-- Menu (F4 -> Extensions & Custom Menus). Optional: an older VISE without the
-- menu bridge simply has no page.
-- ---------------------------------------------------------------------------
local function bind_menu()
    local ok, MenuBridge = pcall(require, "menu_bridge")
    if not ok or type(MenuBridge) ~= "table" or type(MenuBridge.new) ~= "function" then
        return nil
    end

    local made, bridge = pcall(MenuBridge.new)
    if not made or not bridge then
        return nil
    end

    local page
    local page_ok = pcall(function()
        page = bridge:add_menu("vise_manuals", "VISE Manuals",
            "Hold a gear in the game's own gearbox: no clutch, no shift time of its own.")
    end)
    if not page_ok or not page then
        return nil
    end

    page:add_toggle("enabled", "Enabled", "Hold the selected gear at all.", settings.enabled,
        function(on)
            settings.enabled = on
            save_settings()
            send_settings()
        end)

    page:add_toggle("manual", "Manual now", "Switch between manual and automatic (car menu, or M).",
        manual, function(on)
            set_manual(on)
        end)

    page:add_toggle("start_manual", "Start in manual", "Manual from the first car of a session.",
        settings.start_manual, function(on)
            settings.start_manual = on
            save_settings()
        end)

    page:add_toggle("hud", "Gear display", "Gear, mode and revs while driving.", settings.hud,
        function(on)
            settings.hud = on
            save_settings()
        end)

    page:add_action("pad_shift", "Pad shift: " .. Settings.pad_shift_label(settings.pad_shift),
        "B/X taps, the D-pad, or off. Keyboard PageUp/PageDown always work.", function()
            settings.pad_shift = Settings.next_pad_shift(settings.pad_shift)
            controls.pad_shift = settings.pad_shift
            page:set_label("pad_shift", "Pad shift: " .. Settings.pad_shift_label(settings.pad_shift))
            save_settings()
        end)

    page:add_action("reverse", "Reverse: " .. Settings.reverse_label(settings.reverse),
        "A gear you select, or the game's own brake-to-reverse.", function()
            settings.reverse = Settings.next_reverse(settings.reverse)
            page:set_label("reverse", "Reverse: " .. Settings.reverse_label(settings.reverse))
            save_settings()
            send_settings()
        end)

    page:add_toggle("dry_run", "Dry run (no writes)", "Identify and report only; never touch a gearbox.",
        false, function(on)
            emit(SETTINGS_EVENT, { dry_run = on })
        end)

    pcall(bridge.sync, bridge, true)
    return { bridge = bridge, page = page }
end

menu = bind_menu()

-- The car menu entry, when this VISE grows one (docs/car-menu.md). Without a
-- bridge it logs once and the toggle stays on M and in the VISE menu.
Carmenu.attach(function()
    set_manual(not manual)
end)

if vise.events and type(vise.events.on) == "function" then
    pcall(vise.events.on, TELEMETRY_EVENT, function(payload)
        if type(payload) == "table" then
            telemetry = payload
        end
    end)
end

-- The native plugin may not have subscribed yet when this script initialises
-- (plugins load before scripts), so the settings go out once now and again on a
-- slow heartbeat. Re-sending an unchanged payload changes nothing.
send_settings()

if vise.log then
    vise.log("vise-manuals: ready (" .. (manual and "manual" or "automatic") .. ")")
end

-- ---------------------------------------------------------------------------
-- Input
-- ---------------------------------------------------------------------------
local function read_pad()
    local pad = vise.input
    if not pad then
        return nil
    end
    local connected = false
    if type(pad.pad_connected) == "function" then
        local ok, value = pcall(pad.pad_connected)
        connected = ok and value == true
    end
    if not connected then
        return nil
    end
    return pad
end

local function pad_down(pad, name)
    if not pad or type(pad.pad_is_down) ~= "function" then
        return false
    end
    local ok, value = pcall(pad.pad_is_down, name)
    return ok and value == true
end

local function pad_just(pad, name)
    if not pad or type(pad.pad_just_pressed) ~= "function" then
        return false
    end
    local ok, value = pcall(pad.pad_just_pressed, name)
    return ok and value == true
end

local function key_just(input, name)
    if not input or type(input.just_pressed) ~= "function" then
        return false
    end
    local ok, value = pcall(input.just_pressed, name)
    return ok and value == true
end

local function read_input(pad)
    local input = vise.input
    return {
        b_down = pad_down(pad, "B"),
        b_just = pad_just(pad, "B"),
        x_down = pad_down(pad, "X"),
        x_just = pad_just(pad, "X"),
        pad_up_just = pad_just(pad, "DPAD_UP"),
        pad_down_just = pad_just(pad, "DPAD_DOWN"),
        key_up_just = key_just(input, "PAGEUP"),
        key_down_just = key_just(input, "PAGEDOWN"),
        key_mode_just = key_just(input, "M"),
    }
end

vise.on_tick(function(dt)
    local step = type(dt) == "number" and dt or 0.0
    if step < 0 or step > 0.5 then
        step = 0.0
    end
    clock = clock + step

    local pad = read_pad()
    local input = read_input(pad)
    local actions = controls:update(clock, input)

    -- M is the switch that works before any menu row exists.
    if input.key_mode_just then
        set_manual(not manual)
    end

    for _, action in actions do
        if action.kind == "shift" then
            emit(INPUT_EVENT, { shift = action.dir > 0 and "up" or "down" })
        end
    end

    if pad and type(pad.pad_axis) == "function" then
        local ok, value = pcall(pad.pad_axis, "RT")
        if ok and type(value) == "number" then
            emit(INPUT_EVENT, { throttle = math.clamp(value, 0, 1) })
        end
    end

    resend_accum = resend_accum + step
    if resend_accum >= 5.0 then
        resend_accum = 0
        send_settings()
    end

    if menu then
        pcall(menu.bridge.poll, menu.bridge)
        sync_accum = sync_accum + step
        if sync_accum >= 0.25 then
            sync_accum = 0
            local dirty_ok, dirty = pcall(menu.bridge.is_dirty, menu.bridge)
            if dirty_ok and dirty then
                pcall(menu.bridge.sync, menu.bridge, false)
            end
        end
    end
end)

-- ---------------------------------------------------------------------------
-- Display
-- ---------------------------------------------------------------------------
if vise.ui and type(vise.ui.on_hud) == "function" then
    pcall(vise.ui.on_hud, function()
        if settings.hud ~= true or type(telemetry) ~= "table" or telemetry.in_vehicle ~= true then
            return
        end
        local width, height = 0, 0
        if type(vise.ui.viewport_size) == "function" then
            local ok, w, h = pcall(vise.ui.viewport_size)
            if ok then
                width, height = w, h
            end
        end
        Hud.draw(vise.ui, telemetry, settings, width, height)
    end)
end
