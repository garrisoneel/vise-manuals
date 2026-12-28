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
    weapon_out = false,
    masked = false,
    prompt_held = false,
    native_blocked = false,
    block_input = false,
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
    lt = 0.0,
    last = "",
    last_age = 0,
}
local PROMPT_HOLD_DELAY = 0.5
local PROMPT_HOLD_LINGER = 0.5
local clock = 0.0
local prompt_hold = 0.0
local prompt_linger = 0.0
local prompt_latched = false
local sync_accum = 0.0
local resend_accum = 0.0
local input_send_accum = 0.0
local last_sent_throttle = -1.0
local last_sent_brake = -1.0
local menu_poll_accum = 0.0
local full_ui_accum = 0.0
local full_ui_due = true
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

    page:add_action("hud_style", "HUD: " .. Settings.hud_style_label(settings.hud_style),
        "Full round gauge (tach, MPH, gear, fuel, engine), the compact gear indicator, or off.",
        function()
            settings.hud_style = Settings.next_hud_style(settings.hud_style)
            page:set_label("hud_style", "HUD: " .. Settings.hud_style_label(settings.hud_style))
            save_settings()
            send_settings()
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
            send_settings() -- apply B/X masking (b_x only) at once
        end)

    local function tuning_labels()
        page:set_label("roll_speed", "Near-stop roll: " .. Settings.roll_speed_label(settings.roll_speed_mph))
        page:set_label("moving_speed", "Re-arm above: " .. Settings.moving_speed_label(settings.moving_speed_mph))
        page:set_label("brake_threshold", "Roll brake: " .. Settings.brake_threshold_label(settings.brake_threshold_percent))
        page:set_label("brake_throttle", "Roll max throttle: " .. Settings.brake_throttle_label(settings.brake_throttle_percent))
    end

    local function apply_tuning()
        settings = Settings.sanitize(settings)
        tuning_labels()
        save_settings()
        send_settings()
    end

    page:add_action("roll_speed", "Near-stop roll: " .. Settings.roll_speed_label(settings.roll_speed_mph),
        "When braking in a moving car, roll the gear selection straight down to 1st at this speed.", function()
            settings.roll_speed_mph = Settings.next_roll_speed(settings.roll_speed_mph)
            apply_tuning()
        end)

    page:add_action("moving_speed", "Re-arm above: " .. Settings.moving_speed_label(settings.moving_speed_mph),
        "The car must drive faster than this before the near-stop roll can trigger again.", function()
            settings.moving_speed_mph = Settings.next_moving_speed(settings.moving_speed_mph)
            apply_tuning()
        end)

    page:add_action("brake_threshold", "Roll brake: " .. Settings.brake_threshold_label(settings.brake_threshold_percent),
        "How far LT must be held for the near-stop roll to trigger (100% disables it).", function()
            settings.brake_threshold_percent = Settings.next_brake_threshold(settings.brake_threshold_percent)
            apply_tuning()
        end)

    page:add_action("brake_throttle", "Roll max throttle: " .. Settings.brake_throttle_label(settings.brake_throttle_percent),
        "Near-stop roll only runs while RT is at or below this (launches are unaffected).", function()
            settings.brake_throttle_percent = Settings.next_brake_throttle(settings.brake_throttle_percent)
            apply_tuning()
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
        -- A menu/phone/prompt owns B/X and the shift keys now. Pass them
        -- through to the game and do not turn the same press into a shift when
        -- the gate closes. The keyboard M mode toggle has no game binding in a
        -- menu, so it stays live: manual can always be requested during a
        -- phone/pause tail and the plugin arms it once the gate clears.
        return {
            b_down = false,
            b_just = false,
            x_down = false,
            x_just = false,
            pad_up_just = false,
            pad_down_just = false,
            key_up_just = false,
            key_down_just = false,
            key_mode_just = key_just(input, "M"),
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

-- A gun (or other non-melee weapon) out: the player may be in a gunfight, so
-- treat it like the phone and fall back to stock automatic until it is lowered.
-- IS_PED_ARMED typeFlags: 1 melee, 2 explosive, 4 other weapons; 6 = any gun.
local function game_weapon_out()
    local native = vise.native
    if not native or type(native.call) ~= "function" then
        return false
    end
    local ok, ped = pcall(native.call, "PLAYER::PLAYER_PED_ID", "->h")
    if not ok or ped == nil then
        return false
    end
    if type(native.handle_valid) == "function" then
        local valid_ok, valid = pcall(native.handle_valid, ped)
        if not valid_ok or not valid then
            return false
        end
    end
    local armed_ok, armed = pcall(native.call, "WEAPON::IS_PED_ARMED", "h,i32->b", ped, 6)
    return armed_ok and armed == true
end

local function game_ui_open(phone_active, weapon_out, prompt_blocks, check_pause)
    if phone_active or weapon_out or prompt_blocks then
        return true
    end
    if check_pause and vise.native and type(vise.native.call) == "function" then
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

    local have_telemetry = type(telemetry) == "table"
    local in_vehicle = have_telemetry and telemetry.in_vehicle == true
    local manual_active = manual == true
    local hud_full = Hud.style(settings) == "full"
    -- The full gauge is also shown in automatic, so in automatic + full style
    -- it needs the same UI/prompt/phone/weapon gating as the manual HUD. In
    -- automatic those native queries are throttled to 10 Hz (manual keeps the
    -- every-tick checks); the prompt latch still polls the pad every tick.
    local watch_hud = in_vehicle and (manual_active or hud_full)
    local throttle_ui = (not manual_active) and watch_hud
    local poll_ui = true
    if throttle_ui then
        full_ui_accum = full_ui_accum + step
        if full_ui_accum >= 0.1 then
            full_ui_accum = 0.0
            full_ui_due = true
        end
        poll_ui = full_ui_due
    else
        full_ui_accum = 0.0
        full_ui_due = true
    end
    local pad = read_pad()
    -- LB or any D-pad direction opens the game's prompt/wheel rows and options;
    -- tracked in manual (and in automatic while the full gauge is shown; the
    -- compact card is hidden in auto and shifts are ignored).
    -- The prompt only takes over once the button has been held for 0.5 s (quick
    -- taps, including D-pad shift taps, leave the HUD and B/X alone), and then
    -- stays active until it has been released for 0.5 s so the HUD waits for
    -- the game's slow prompt/wheel close animation. While active it hides the
    -- HUD and enters the script ui_open gate (B/X released, shift edges
    -- dropped and pending taps cancelled).
    local prompt_down = false
    if manual_active or watch_hud then
        local dpad_any = pad_down(pad, "DPAD_UP") or pad_down(pad, "DPAD_DOWN")
            or pad_down(pad, "DPAD_LEFT") or pad_down(pad, "DPAD_RIGHT")
        local lb_down = pad_down(pad, "LB")
        prompt_down = lb_down or dpad_any
    end
    if prompt_down then
        prompt_hold = prompt_hold + step
        if prompt_latched then
            prompt_linger = PROMPT_HOLD_LINGER
        elseif prompt_hold >= PROMPT_HOLD_DELAY then
            prompt_latched = true
            prompt_linger = PROMPT_HOLD_LINGER
        end
    else
        prompt_hold = 0.0
        if prompt_latched then
            prompt_linger = math.max(0.0, prompt_linger - step)
            if prompt_linger <= 0.0 then
                prompt_latched = false
            end
        end
    end
    input_debug.prompt_held = prompt_latched
    local prompt_blocks = prompt_latched

    -- Phone/weapon/pause native checks only matter while driving manual in a
    -- vehicle, or while the full gauge is shown in a vehicle. Otherwise in auto
    -- they are skipped (detour is already pass-through, HUD is hidden, B/X are
    -- unmasked), and on foot the phone/weapon/pause state does not affect the
    -- manual gearbox. Keep checking an already-open flag so it can clear after
    -- switching to auto or leaving the car.
    local phone_active = input_debug.phone_active == true
    if (poll_ui and (watch_hud or input_debug.phone_active)) or not have_telemetry then
        phone_active = game_phone_active()
    end
    if phone_active ~= input_debug.phone_active then
        input_debug.phone_active = phone_active
        raw_input = nil
        emit(INPUT_EVENT, { phone_active = phone_active, manual = manual })
    end

    local weapon_out = input_debug.weapon_out == true
    if (poll_ui and (watch_hud or input_debug.weapon_out)) or not have_telemetry then
        weapon_out = game_weapon_out()
    end
    if weapon_out ~= input_debug.weapon_out then
        input_debug.weapon_out = weapon_out
        raw_input = nil
        emit(INPUT_EVENT, { weapon_out = weapon_out, manual = manual })
    end

    -- The pause query is a single cheap native and the HUD must hide the
    -- moment the pause menu opens, so it runs every tick while the HUD is
    -- watched (also in automatic with the full gauge); only the phone/weapon
    -- native queries stay on the 10 Hz automatic poll above.
    local check_pause = watch_hud or input_debug.ui_open or not have_telemetry
    local ui_open = game_ui_open(phone_active, weapon_out, prompt_blocks, check_pause)
    if throttle_ui and poll_ui then
        full_ui_due = false
    end
    if ui_open ~= input_debug.ui_open then
        input_debug.ui_open = ui_open
        raw_input = nil -- drop a B/X edge that belonged to the menu/phone/weapon/prompt
        emit(INPUT_EVENT, { ui_open = ui_open, manual = manual })
    end

    -- The native side also reports VISE-menu/shop/list/phone screens through
    -- ui_blocked; ignore B/X for shifts while any of those owns the pad, without
    -- feeding it back into ui_open (which would keep the gate stuck on).
    local native_blocked = have_telemetry and telemetry.ui_blocked == true
    input_debug.native_blocked = native_blocked
    local block_input = ui_open or native_blocked
    if block_input ~= input_debug.block_input then
        input_debug.block_input = block_input
        raw_input = nil -- drop a B/X edge that belonged to a menu/phone/prompt/shop
        if block_input and type(controls.cancel) == "function" then
            controls:cancel()
        end
    end

    -- Raw B/X values (from the native proxy, past the suppress mask) are only
    -- polled/emitted while the plugin is actually masking B/X; otherwise the
    -- normal pad API is authoritative.
    local masked = have_telemetry and telemetry.masked == true
    if masked ~= input_debug.masked then
        input_debug.masked = masked
        raw_input = nil
    end
    local raw_for_input = if masked then raw_input else nil
    local input = read_input(pad, raw_for_input, block_input)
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
    input_debug.lt = 0.0
    -- Pad triggers are only consumed by the plugin while manual in a vehicle
    -- (fallback finder and near-stop brake gate). Send changes at once and a
    -- 10 Hz keepalive; skip entirely on foot and in automatic mode.
    if manual_active and (in_vehicle or not have_telemetry) and pad
        and type(pad.pad_axis) == "function" then
        local rt = 0.0
        local lt = 0.0
        local ok, value = pcall(pad.pad_axis, "RT")
        if ok and type(value) == "number" then
            rt = math.clamp(value, 0, 1)
        end
        local ok_lt, value_lt = pcall(pad.pad_axis, "LT")
        if ok_lt and type(value_lt) == "number" then
            lt = math.clamp(value_lt, 0, 1)
        end
        input_debug.rt = rt
        input_debug.lt = lt
        input_send_accum = input_send_accum + step
        local changed = math.abs(rt - last_sent_throttle) > 0.01
            or math.abs(lt - last_sent_brake) > 0.01
        if changed or input_send_accum >= 0.1 then
            input_send_accum = 0.0
            last_sent_throttle = rt
            last_sent_brake = lt
            emit(INPUT_EVENT, { throttle = rt, brake = lt, manual = manual })
        end
    else
        input_send_accum = 0.0
        last_sent_throttle = -1.0
        last_sent_brake = -1.0
    end

    resend_accum = resend_accum + step
    if resend_accum >= 5.0 then
        resend_accum = 0
        send_settings()
    end

    if menu then
        menu_poll_accum = menu_poll_accum + step
        if menu_poll_accum >= 0.1 then
            menu_poll_accum = 0.0
            pcall(menu.bridge.poll, menu.bridge)
        end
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
        local debug = settings.input_debug == true
        local blocked = input_debug.ui_open == true or input_debug.native_blocked == true
            or input_debug.prompt_held == true
        local show_gear = not blocked and Hud.visible(telemetry, settings)
        if not debug and not show_gear then
            return
        end
        local width, height = 0, 0
        if type(vise.ui.viewport_size) == "function" then
            local ok, w, h = pcall(vise.ui.viewport_size)
            if ok then
                width, height = w, h
            end
        end
        if debug then
            Hud.draw_input_debug(vise.ui, input_debug, telemetry, width, height)
        end
        if not show_gear then
            return
        end
        Hud.draw(vise.ui, telemetry, settings, width, height, clock)
    end)
end
