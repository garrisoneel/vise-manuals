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

local SETTINGS_EVENT = "vise:manuals.settings"
local INPUT_EVENT = "vise:manuals.input"
local TELEMETRY_EVENT = "vise:manuals.telemetry"

local settings = Settings.load(vise.storage)
local manual = settings.start_manual == true
local controls = Controls.new({ pad_shift = settings.pad_shift })
local telemetry = nil
local raw_input = nil
local input_debug = {
    pad = false,
    script_manual = manual,
    events = false,
    ui_open = false,
    phone_active = false,
    pad_shift = settings.pad_shift,
    b_down = false,
    x_down = false,
    b_flash = 0,
    x_flash = 0,
    up_flash = 0,
    down_flash = 0,
    dpad_up_flash = 0,
    dpad_down_flash = 0,
    mode_flash = 0,
    rt = 0.0,
    last = "",
    last_age = 0,
}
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

    page:add_toggle("manual", "Manual now", "Switch between manual and automatic (B+X, or M).",
        manual, function(on)
            manual = on
            send_settings()
        end)

    page:add_toggle("start_manual", "Start in manual", "Manual from the first car of a session.",
        settings.start_manual, function(on)
            settings.start_manual = on
            save_settings()
        end)

    page:add_toggle("hud", "Gear display", "Gear number while driving manual.", settings.hud,
        function(on)
            settings.hud = on
            save_settings()
        end)

    page:add_toggle("input_debug", "Input debug",
        "Show shift buttons, script/plugin mode and the last shift on the HUD.",
        settings.input_debug,
        function(on)
            settings.input_debug = on
            save_settings()
        end)

    page:add_action("forget_car", "Re-identify car",
        "Forget the current gearbox and find the player's car again.", function()
            emit(INPUT_EVENT, { forget_car = true })
        end)

    page:add_action("pad_shift", "Pad shift: " .. Settings.pad_shift_label(settings.pad_shift),
        "B/X taps, the D-pad, or off. Keyboard PageUp/PageDown always work.", function()
            settings.pad_shift = Settings.next_pad_shift(settings.pad_shift)
            controls.pad_shift = settings.pad_shift
            page:set_label("pad_shift", "Pad shift: " .. Settings.pad_shift_label(settings.pad_shift))
            save_settings()
        end)

    page:add_toggle("dry_run", "Dry run (no writes)", "Identify and report only; never touch a gearbox.",
        false, function(on)
            emit(SETTINGS_EVENT, { dry_run = on })
        end)

    pcall(bridge.sync, bridge, true)
    return { bridge = bridge, page = page }
end

menu = bind_menu()

if vise.events and type(vise.events.on) == "function" then
    pcall(vise.events.on, TELEMETRY_EVENT, function(payload)
        if type(payload) == "table" then
            telemetry = payload
        end
    end)
    pcall(vise.events.on, "vise:manuals.raw_input", function(payload)
        if type(payload) == "table" then
            raw_input = payload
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

local function merged(raw, key, fallback)
    if type(raw) == "table" and type(raw[key]) == "boolean" then
        return raw[key]
    end
    return fallback
end

local function read_input(pad, raw, ui_open)
    local input = vise.input
    if ui_open then
        -- A menu owns B/X now. Pass them through to the game and do not turn
        -- the same press into a shift when the menu closes.
        return {
            b_down = false,
            b_just = false,
            x_down = false,
            x_just = false,
            pad_up_just = false,
            pad_down_just = false,
            key_up_just = false,
            key_down_just = false,
            key_mode_just = false,
        }
    end
    return {
        b_down = merged(raw, "b_down", pad_down(pad, "B")),
        b_just = merged(raw, "b_just", pad_just(pad, "B")),
        x_down = merged(raw, "x_down", pad_down(pad, "X")),
        x_just = merged(raw, "x_just", pad_just(pad, "X")),
        pad_up_just = pad_just(pad, "DPAD_UP"),
        pad_down_just = pad_just(pad, "DPAD_DOWN"),
        key_up_just = key_just(input, "PAGEUP"),
        key_down_just = key_just(input, "PAGEDOWN"),
        key_mode_just = key_just(input, "M"),
    }
end

-- Phone screen open or a call active (the phone UI may be hidden during a call,
-- but the call state still reports is_on_call).
local function game_phone_active()
    local phone = vise.gameui and vise.gameui.phone
    if not phone then
        return false
    end
    if type(phone.is_open) == "function" then
        local ok, open = pcall(phone.is_open)
        if ok and open == true then
            return true
        end
    end
    if type(phone.call_state) == "function" then
        local ok, state = pcall(phone.call_state)
        if ok and type(state) == "table" and state.is_on_call == true then
            return true
        end
    end
    return false
end

local function game_ui_open(phone_active)
    if phone_active then
        return true
    end
    if vise.native and type(vise.native.call) == "function" then
        local ok, paused = pcall(vise.native.call, "MISC::_GET_PAUSE_STATE_FLAGS", "->b")
        if ok and paused == true then
            return true
        end
    end
    return false
end

vise.on_tick(function(dt)
    local step = type(dt) == "number" and dt or 0.0
    if step < 0 or step > 0.5 then
        step = 0.0
    end
    clock = clock + step

    local phone_active = game_phone_active()
    if phone_active ~= input_debug.phone_active then
        input_debug.phone_active = phone_active
        raw_input = nil
        emit(INPUT_EVENT, { phone_active = phone_active, manual = manual })
    end

    local ui_open = game_ui_open(phone_active)
    if ui_open ~= input_debug.ui_open then
        input_debug.ui_open = ui_open
        raw_input = nil -- drop a B/X edge that belonged to the menu/phone
        emit(INPUT_EVENT, { ui_open = ui_open, manual = manual })
    end

    local pad = read_pad()
    local input = read_input(pad, raw_input, ui_open)
    local actions = controls:update(clock, input)

    local function flash(previous, just)
        if just == true then
            return 0.3
        end
        return math.max(0, (previous or 0) - step)
    end

    input_debug.pad = pad ~= nil
    input_debug.pad_shift = settings.pad_shift
    input_debug.events = vise.events ~= nil and type(vise.events.emit) == "function"
    input_debug.b_down = input.b_down == true
    input_debug.x_down = input.x_down == true
    input_debug.b_flash = flash(input_debug.b_flash, input.b_just)
    input_debug.x_flash = flash(input_debug.x_flash, input.x_just)
    input_debug.up_flash = flash(input_debug.up_flash, input.key_up_just)
    input_debug.down_flash = flash(input_debug.down_flash, input.key_down_just)
    input_debug.dpad_up_flash = flash(input_debug.dpad_up_flash, input.pad_up_just)
    input_debug.dpad_down_flash = flash(input_debug.dpad_down_flash, input.pad_down_just)
    input_debug.mode_flash = flash(input_debug.mode_flash, input.key_mode_just)

    local last = nil
    for _, action in actions do
        if action.kind == "shift" then
            last = action.dir > 0 and "UP" or "DN"
            emit(INPUT_EVENT, { shift = action.dir > 0 and "up" or "down" })
        elseif action.kind == "mode" then
            last = "MODE"
            manual = not manual
            send_settings()
            if menu then
                pcall(menu.page.set_toggle, menu.page, "manual", manual)
            end
        end
    end
    if last ~= nil then
        input_debug.last = last
        input_debug.last_age = 0
    else
        input_debug.last_age = (input_debug.last_age or 0) + step
        if input_debug.last_age > 1.2 then
            input_debug.last = ""
        end
    end
    input_debug.script_manual = manual

    input_debug.rt = 0.0
    if pad and type(pad.pad_axis) == "function" then
        local ok, value = pcall(pad.pad_axis, "RT")
        if ok and type(value) == "number" then
            local rt = math.clamp(value, 0, 1)
            input_debug.rt = rt
            emit(INPUT_EVENT, { throttle = rt, manual = manual })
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
        local width, height = 0, 0
        if type(vise.ui.viewport_size) == "function" then
            local ok, w, h = pcall(vise.ui.viewport_size)
            if ok then
                width, height = w, h
            end
        end
        if settings.input_debug == true then
            Hud.draw_input_debug(vise.ui, input_debug, telemetry, width, height)
        end
        if input_debug.ui_open == true or not Hud.visible(telemetry, settings) then
            return
        end
        Hud.draw(vise.ui, telemetry, settings, width, height)
    end)
end
