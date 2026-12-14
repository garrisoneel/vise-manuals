# PROTOCOL — Luau ⇄ native

Both halves live in the same process. They talk over the VISE host event bus
(ABI 1.3), so there is no file, socket or polling. Payloads are flat JSON
objects; the native side parses only what it needs (`native/src/json_lite.hpp`)
and ignores the rest.

The native half works with no Luau at all: it starts in automatic (pure
pass-through) and holds nothing. The Luau half works with no native: settings
and HUD are harmless, and shifts go nowhere.

## Luau → native

### `vise:manuals.input` — pad throttle (every tick while a pad is connected)

```json
{"throttle": 0.42, "manual": true}
```

The pad's RT, 0..1, plus the script's manual flag. The primary player-gearbox
link is the exact vehicle → gearbox chain (see `SPEC.md` /
`docs/current-state.md`); the plugin still records driver throttle for
telemetry (`RT`) and the scored-finder fallback.

### `vise:manuals.input` — shift request

```json
{"shift": "up"}
{"shift": "down"}
```

The plugin decides whether the shift is allowed (top gear, reverse speed,
mission cap) using the gearbox it read this physics step, and reports the result
in telemetry. There is no mod-side over-rev block; the game's limiter decides.
Shifts are ignored unless the player is in a vehicle and in manual mode.

### `vise:manuals.input` — UI state / forget car / mode

```json
{"ui_open": true, "manual": true}
{"forget_car": true}
{"manual": false}
```

- `ui_open` is sent on change when the script's `game_ui_open()` changes (phone
  open or `MISC::_GET_PAUSE_STATE_FLAGS` true). While true, the script ignores
  shift actions and resets raw B/X edges; the native side includes it in the
  shared `ui_blocked` gate.
- `forget_car` clears the candidate/finder and selection so the current car can
  be re-identified (menu action **Re-identify car**).
- `manual` can also be carried on input events as a mode request.

### `vise:manuals.settings` — load, change, and 5 s heartbeat

```json
{"enabled": true, "manual": false, "reverse": "stock", "over_rev": 115}
{"dry_run": true}
{"manual": true}
```

| Key | Type | Meaning |
| :--- | :--- | :--- |
| `enabled` | bool | Master switch; off = pure pass-through |
| `manual` | bool | Manual or automatic (automatic/disabled/faulted bypass the detour; repeated heartbeat values do not reset the selection) |
| `reverse` | `"gear"` / `"stock"` | Whether R is a selectable gear |
| `over_rev` | number 100..200 | Legacy, ignored (clamped by the plugin; the game's limiter decides) |
| `dry_run` | bool | Identify and report, never write (menu-only one-shot, not saved) |

Keys not in a payload are left as they are, so the Luau side can send a single
change. The script sends `Settings.to_native(settings, manual)` at init, on
changes, and every 5 seconds as a heartbeat.

## native → Luau

### `vise:manuals.telemetry`

Emitted at **10 Hz**, immediately after a refused shift, and immediately when
`ui_blocked` changes.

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
  "throttle": 0.34,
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
| `ui_blocked` | Pause/map/phone/VISE menu gate: hides the HUD and releases B/X |
| `gear` | The driver's selected gear (−1 when automatic or none) |
| `engaged` / `wanted` | The box's own gears; `engaged != wanted` means a shift is under way |
| `gears` / `reverse` / `min` / `max` / `first` | Gearbox index fields (from the snapshot) |
| `rpm` / `redline` | From `engine_speed` (stack argument) and `top` (`xmm3`), rad/s → rpm |
| `ratio` | Ratio of the engaged gear |
| `speed` | The player's vehicle speed, m/s |
| `throttle` | Driver/pad RT sent from Luau, 0..1 |
| `call_throttle` | `xmm1` throttle passed into the player's gearbox update (`CT`), 0..1 |
| `throttle_known` | Whether a pad RT reading arrived recently (`kThrottleStaleTicks`) |
| `refused` / `reason` | A refusal in the last 0.9 s: `top`, `reverse_speed`, `no_reverse`, `limit` (the legacy `over_rev` name is unreachable) |

In automatic mode the detour bypasses all gearbox reads, so the snapshot-derived
fields keep their previous values; `manual`, `in_vehicle`, `enabled`,
`ui_blocked`, `throttle` and the mode fields still update.

The HUD only reads telemetry; it never calls a native (it runs on the render
thread).

### `vise:manuals.raw_input` — every native tick

```json
{"b_down": false, "b_just": false, "x_down": false, "x_just": false}
```

Reads the real pad through VISE's XInput proxy export
`vise_xinput_get_raw_state` (past the proxy's virtual pad and its suppress
mask), so raw `B` and `X` edges still reach the script while the plugin has
masked them from the game. The script prefers these values over
`vise.input.pad_*`; if the proxy exports are unavailable, it falls back to the
pad API.
