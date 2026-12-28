# PROTOCOL — Luau ⇄ native

Both halves live in the same process. They talk over the VISE host event bus
(ABI 1.3), so there is no file, socket or polling. Payloads are flat JSON
objects; the native side parses only what it needs (`native/src/json_lite.hpp`)
and ignores the rest.

The native half works with no Luau at all: it starts in automatic (pure
pass-through) and holds nothing. The Luau half works with no native: settings
and HUD are harmless, and shifts go nowhere.

## Luau → native

### `vise:manuals.input` — pad throttle (in a vehicle; changes + 10 Hz keepalive)

```json
{"throttle": 0.42, "brake": 0.0, "manual": true}
```

The pad's RT/`throttle` and LT/`brake`, 0..1, plus the script's manual flag. The
primary player-gearbox link is the exact vehicle → gearbox chain (see `SPEC.md`
/ `docs/current-state.md`); the plugin still records driver throttle for
telemetry (`RT`), the scored-finder fallback, and uses both throttle and brake
for the near-stop roll's brake gate. Either key refreshes
`last_throttle_tick`/`throttle_known`. To keep the event bus quiet the script
sends this only while in a vehicle, immediately when a trigger changes by more
than 0.01 and otherwise as a 10 Hz keepalive (no 60 Hz stream; nothing on foot).

### `vise:manuals.input` — shift request

```json
{"shift": "up"}
{"shift": "down"}
```

The plugin decides whether the shift is allowed (top gear, mission cap) using
the gearbox it read this physics step, and reports the result in telemetry.
Downshifting at the lowest forward gear does nothing; the mod never selects
reverse. There is no mod-side over-rev block; the game's limiter decides. Shifts
are ignored unless the player is in a vehicle, in manual mode, and not in
temporary automatic (phone/call or weapon out); in manual the tick rolls the
selection straight to the lowest forward gear at the tunable near-stop speed
while braking (LT/RT thresholds, see `SPEC.md`). There is no RPM/idle
auto-downshift.

### `vise:manuals.input` — UI state / phone / forget car / mode

```json
{"ui_open": true, "manual": true}
{"phone_active": true, "manual": true}
{"weapon_out": true, "manual": true}
{"forget_car": true}
{"manual": false}
```

- `ui_open` is sent on change when the script's `game_ui_open()` changes (phone
  open/call active, weapon out, the LB/D-pad prompt latched, or
  `MISC::_GET_PAUSE_STATE_FLAGS` true). While true, the script ignores shift
  actions and resets raw B/X edges; the keyboard `M` mode toggle stays live, so
  a manual request made during the gate (or its closing tail) is applied as
  soon as the gate clears. The native side includes `ui_open` in the shared
  `ui_blocked` gate (releasing B/X back to the game, hiding the HUD). The LB or
  any-D-pad prompt latches after a 0.5 s hold and stays latched until released
  for 0.5 s; quick taps (including D-pad shift taps with `pad_shift = dpad`)
  never latch. These checks run while driving manual in a vehicle and, with
  `hud_style: "full"`, while in a vehicle in automatic as well (so the full
  gauge hides behind the same gates).
- `phone_active` is sent on change when `vise.gameui.phone.is_open()` or
  `phone.call_state().is_on_call` changes. On true the native detour bypasses to
  stock automatic and `ui_blocked` releases B/X/hides the HUD; on false the
  native side disarms `manual_ready` before releasing the phone gate, clears the
  manual selection, and waits for a fresh gearbox snapshot to adopt the car's
  current gear before resuming manual. Independently of this event, the native
  tick checks the `cellphone`/`cellphone_camera` HUD screens; a phone opened
  directly into an app/text prompt (where `phone.is_open()` can stay false)
  sets `phone_screen_open` into the same temporary-auto path.
- `weapon_out` is sent on change when `WEAPON::IS_PED_ARMED(ped, 6)` on
  `PLAYER::PLAYER_PED_ID` changes (any non-melee weapon out; gunfight detector).
  It follows the exact same contract as `phone_active`: bypass clamping to stock
  automatic, release B/X (so X can reload), hide the HUD, and on lowering the
  weapon re-adopt the car's current gear before resuming manual.
- `forget_car` clears the candidate/finder, the selection and the exact
  vehicle → gearbox link (vehicle handles, `exact_gearbox`, published snapshot
  id), then re-runs the link lookup: on the next manual tick, or by a one-shot
  lookup in the minimal automatic path, so **Re-identify car** works in every
  HUD style and in automatic (`identified` becomes true again without changing
  cars) and the current gear is adopted rather than 1st.
- `manual` can also be carried on input events as a mode request.

### `vise:manuals.settings` — load, change, and 5 s heartbeat

```json
{"enabled": true, "manual": false, "over_rev": 115,
 "roll_speed_mps": 0.22352, "moving_speed_mps": 0.44704,
 "brake_threshold_percent": 75, "brake_throttle_percent": 25,
 "hud_style": "full", "pad_shift": "b_x"}
{"dry_run": true}
{"manual": true}
```

| Key | Type | Meaning |
| :--- | :--- | :--- |
| `enabled` | bool | Master switch; off = pure pass-through |
| `manual` | bool | Manual or automatic (automatic/disabled/faulted/phone/weapon out bypass the detour; repeated heartbeat values do not reset the selection) |
| `over_rev` | number 100..200 | Legacy, ignored (clamped by the plugin; the game's limiter decides) |
| `dry_run` | bool | Identify and report, never write (menu-only one-shot, not saved) |
| `roll_speed_mps` | number 0.1..15.0 | Near-stop roll-to-1st speed in m/s; Luau sends `roll_speed_mph * 0.44704` |
| `moving_speed_mps` | number 0.2..25.0 | Re-arm speed in m/s (clamped to > roll + 0.05); Luau sends `moving_speed_mph * 0.44704` |
| `brake_threshold_percent` | number 0..100 | LT threshold for the near-stop roll (`/100`; 100 disables it) |
| `brake_throttle_percent` | number 0..100 | Max RT while the near-stop roll can trigger (`/100`) |
| `hud_style` | string | `"full"`, `"indicator"` or `"off"`. Only `"full"` sets the plugin's `hud_full` flag (live per-tick telemetry and full-gauge tick in automatic, read-only player-gearbox snapshot in automatic, 4 Hz fuel/engine health sampling). Missing key leaves the flag unchanged; the removed `hud` key is never read by the plugin |
| `pad_shift` | string | `"b_x"`, `"dpad"` or `"none"`. Only `"b_x"` sets the plugin's `pad_shift_bx` flag (B/X masked from the game as the shift buttons); `"dpad"`/`"none"` leave B/X with the game (the B+X mode combo still works through the normal pad API). Missing key leaves the flag unchanged (default true) |

The removed `stall_idle_percent` key is ignored if an older payload or saved
settings file still carries it.

Keys not in a payload are left as they are, so the Luau side can send a single
change. The old `reverse` key was removed and is ignored if present. The script
sends `Settings.to_native(settings, manual)` at init, on changes, and every 5
seconds as a heartbeat.

## native → Luau

### `vise:manuals.telemetry`

Emitted at **10 Hz**, immediately after a refused shift, and immediately when
`ui_blocked`, `single_gear`, `masked` or `in_vehicle` changes. With
`hud_style: "full"` the emit rate is about **30 Hz while in a vehicle**
(`kFullTelemetryInterval = 0.033`, both manual and automatic) so the tachometer
needle and MPH are smooth without a 60 Hz event stream; on foot the 10 Hz
heartbeat is kept. In automatic with the full gauge on, the tick runs the
player/in-vehicle/speed query and read-only snapshot every tick, the exact
gearbox link check at 4 Hz (immediate on entering/leaving), fuel/engine health
at 4 Hz, the pause test every tick (so the gauge hides as soon as the pause menu
opens, with an immediate telemetry flush on a `ui_blocked` change) and the
heavier HUD screen/list-menu checks at 10 Hz (cheap `ui_open`, phone/weapon and
VISE-menu flags still every tick). With the indicator, off, or
on foot it uses the minimal pass-through heartbeat (low-rate in-vehicle query at
heartbeat time, per-tick gearbox/screen/raw checks skipped).

```json
{
  "in_vehicle": true,
  "identified": true,
  "valid": true,
  "readable": true,
  "manual": true,
  "enabled": true,
  "dry_run": false,
  "ui_blocked": false,
  "weapon_out": false,
  "phone_active": false,
  "phone_screen": false,
  "single_gear": false,
  "masked": false,
  "gear": 3,
  "engaged": 2,
  "wanted": 2,
  "gears": 7,
  "reverse": 0,
  "min": 0,
  "max": 6,
  "first": 1,
  "rpm": 3210.0,
  "redline": 6000.0,
  "ratio": 1.75,
  "speed": 24.6,
  "fuel": 0.380,
  "engine_health": 0.960,
  "throttle": 0.34,
  "brake": 0.0,
  "call_throttle": 0.33,
  "throttle_known": true,
  "refused": false,
  "reason": ""
}
```

| Field | Meaning |
| :--- | :--- |
| `in_vehicle` | The player is sitting in a vehicle, by the game's own word |
| `identified` | A gearbox has been matched/linked to the player (`candidate != 0`) |
| `valid` / `readable` | The last published snapshot passed the field checks / was readable |
| `manual` | Native selector mode (true = manual, false = automatic) |
| `enabled` / `dry_run` | Current switches |
| `ui_blocked` | Pause/out-of-play/map/phone-or-call/direct phone screens/weapon-out/VISE menu/shop-menu/game list-menu gate: hides the HUD and releases B/X. Pause is true when `MISC::_GET_PAUSE_STATE_FLAGS` is true **or** any game out-of-play flag (front end, user/menu/system/extra pause, modal/alert) is non-zero **or** the `PauseMenu`/`QuickSelect` HUD screens are visible |
| `weapon_out` | Script reports a non-melee weapon out (`IS_PED_ARMED` flags 6): temporary stock automatic, like the phone |
| `phone_active` | The VISE phone flag as received from the script (`vise.gameui.phone.is_open()` or a call active): part of temporary stock automatic. Shown so a stuck phone gate can be told apart from `phone_screen` |
| `phone_screen` | The native `cellphone`/`cellphone_camera` HUD screen state (relaxed `state == 2 || 3` check): part of temporary stock automatic. In the minimal automatic path (indicator/off) it is not checked and stays false |
| `single_gear` | True for a one-forward-gear car: no clamp, HUD hidden, B/X released, skip shifts; treated as automatic |
| `masked` | True while the plugin is suppressing B/X; the script prefers raw B/X only then (normal pad API otherwise) |
| `gear` | The driver's selected forward gear (−1 when automatic or none; never the reverse index) |
| `engaged` / `wanted` | The box's own gears; `engaged != wanted` means a shift is under way |
| `gears` / `reverse` / `min` / `max` / `first` | Gearbox index fields (from the snapshot; `reverse` is the game's reverse index, not selectable by the mod) |
| `rpm` / `redline` | From `engine_speed` (stack argument) and `top` (`xmm3`), rad/s → rpm |
| `ratio` | Ratio of the engaged gear |
| `speed` | The player's vehicle speed, m/s |
| `fuel` | Fuel level fraction 0..1 from `VEHICLE::_GET_VEHICLE_PETROL_CAPACITY_AND_LEVEL` (level / summed capacity), sampled at 4 Hz while the full gauge is active in a vehicle; `-1` = unknown/not sampled |
| `engine_health` | Engine condition fraction 0..1 from `VEHICLE::GET_VEHICLE_ENGINE_HEALTH` (normalized in GTA VI, 1 = undamaged), same 4 Hz sampling; `-1` = unknown/not sampled |
| `throttle` | Driver/pad RT sent from Luau, 0..1 |
| `brake` | Driver/pad LT sent from Luau, 0..1 (near-stop roll brake gate) |
| `call_throttle` | `xmm1` throttle passed into the player's gearbox update (`CT`), 0..1 |
| `throttle_known` | Whether a pad RT reading arrived recently (`kThrottleStaleTicks`) |
| `refused` / `reason` | A refusal in the last 0.9 s: `top` — an upshift requested while the selection is already at the top allowed gear (the only refusal; a downshift at the lowest forward gear is a no-op). The legacy `limit`, `over_rev`, `reverse_speed` and `no_reverse` names are gone |

In automatic mode, while the phone is open / on a call / a weapon is out, or
when the mod is disabled/faulted off, the detour bypasses all gearbox reads, so
the snapshot-derived fields keep their previous values; `manual`, `in_vehicle`,
`enabled`, `ui_blocked`, `weapon_out`, `single_gear`, `throttle` and the mode
fields still update. Exception: in automatic with `hud_style: "full"` the
detour reads a read-only snapshot of the player's exact linked gearbox once per
update (never clamped or written) so the tachometer and engaged gear stay live;
this is still skipped when disabled/faulted/temporary-auto. During a phone call
or with a weapon out `manual` stays true conceptually; `ui_blocked` is true and
the snapshot updates resume when the call ends / weapon is lowered and manual
re-arms. For a one-gear car in manual, the detour still reads/publishes the
snapshot (so `single_gear` can be determined) but never clamps it and the tick
releases B/X, ignores shifts and hides the compact indicator; the full gauge
still shows in such a car (speed, fuel, engine condition and gear). Telemetry
flushes immediately when `ui_blocked` or `single_gear` changes.

The script treats `telemetry.ui_blocked` (shop menus, VISE overlay, etc.) as an
input block for shift detection as well: it drops the raw B/X edge, cancels any
pending tap in `Controls:cancel`, and does not echo that back into the
`ui_open` event; pause/map/phone state still travels through `ui_open` as
described above.

On foot the native tick skips the pause, shop/list-menu and phone-screen checks
(B/X masking and the HUD are inactive there) and the script skips the
weapon-out/pause native queries unless already open or in a vehicle; that keeps
the on-foot tick light. In a vehicle, an active game list menu (service station
REFUEL / REPAIR / BACK etc.) or active phone screen sets `ui_blocked` and flushes
telemetry immediately, just like the HUD ShopMenu screen.

The HUD only reads telemetry; it never calls a native (it runs on the render
thread). `Hud.style(settings)` picks the display: `"full"` draws the round
gauge (`Hud.draw_cluster`) in any vehicle; `"indicator"` draws the compact gear
card in manual only; `"off"` draws nothing. The Luau HUD callback hides either
style while LB or any D-pad direction is held for 0.5 s (cached from
`vise.input.pad_is_down` on the tick), and stays hidden until 0.5 s after
release so the game's prompt/wheel rows and options finish animating out; the
same latch also enters the script's `ui_open` prompt gate so B/X belong to
those options, and returns with it 0.5 s after release. While the full gauge is
active in automatic, the script runs the prompt latch every tick in a vehicle
and throttles its phone/weapon/pause native queries to 10 Hz (manual keeps the
every-tick checks; on foot and with indicator/off they are skipped as before).
The full gauge has no shift-light logic (removed in 2.0); its single
`MANUAL`/`AUTO` label, fixed MPH digit slots and fixed-width semitransparent
fuel/engine chips are drawn from cached metrics/geometry without per-frame
`measure_text` or `load_font` calls.

### `vise:manuals.raw_input` — on B/X state changes

```json
{"b_down": false, "b_just": false, "x_down": false, "x_just": false}
```

Only while telemetry `masked` is true (the plugin is suppressing B/X), the
native tick reads the real pad through VISE's XInput proxy export
`vise_xinput_get_raw_state` (past the proxy's virtual pad and its suppress
mask), so raw `B` and `X` edges still reach the script while B/X are masked
from the game. It emits this event only on the first masked poll and when `B`
or `X` changes (not every tick); the script keeps the last payload while
`masked` stays true and otherwise reads the normal pad API. No raw poll or
event happens in automatic mode, on foot, or behind a menu. If the proxy
exports are unavailable, it falls back to the pad API.
