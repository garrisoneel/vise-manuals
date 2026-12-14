# PROTOCOL — Luau ⇄ native

Both halves live in the same process. They talk over the VISE host event bus
(ABI 1.3), so there is no file, socket or polling. Payloads are flat JSON
objects; the native side parses only what it needs (`native/src/json_lite.hpp`)
and ignores the rest.

The native half works with no Luau at all: defaults apply and it holds nothing.
The Luau half works with no native: settings and HUD are harmless, and shifts go
nowhere.

## Luau → native

### `vise:manuals.input` (every tick while a pad is connected)

```json
{"throttle": 0.42}
```

The pad's RT, 0..1, for identifying the player's gearbox (see SPEC). Sent only
when `vise.input.pad_connected()`; without it the plugin stops trusting the
match rather than guessing.

### `vise:manuals.input` (on a shift request)

```json
{"shift": "up"}
{"shift": "down"}
```

The plugin decides whether the shift is allowed (top gear, over-rev, reverse
speed, mission cap) using the gearbox it read this physics step, and reports the
result in telemetry.

### `vise:manuals.settings` (at load, and on every change)

```json
{"enabled": true, "manual": false, "reverse": "gear", "over_rev": 115}
{"dry_run": true}
{"manual": true}
```

| Key | Type | Meaning |
| :--- | :--- | :--- |
| `enabled` | bool | Master switch; off = pure pass-through |
| `manual` | bool | Manual or automatic |
| `reverse` | `"gear"` / `"stock"` | Whether R is a selectable gear |
| `over_rev` | number 100..200 | Refusal threshold, % of redline |
| `dry_run` | bool | Identify and report, never write |

Keys not in a payload are left as they are, so the Luau side can send a single
change.

## native → Luau

### `vise:manuals.telemetry` (10 Hz, and at once after a refusal)

```json
{
  "in_vehicle": true,
  "identified": true,
  "valid": true,
  "manual": true,
  "enabled": true,
  "dry_run": false,
  "gear": 3,
  "engaged": 2,
  "wanted": 2,
  "gears": 7,
  "reverse": 0,
  "rpm": 3210.0,
  "redline": 6000.0,
  "ratio": 1.75,
  "speed": 24.6,
  "refused": false,
  "reason": ""
}
```

| Field | Meaning |
| :--- | :--- |
| `in_vehicle` | The player is sitting in a vehicle, by the game's own word |
| `identified` | A gearbox has been matched to the player |
| `valid` | The gearbox snapshot passed the field checks |
| `gear` | The driver's selected gear (−1 when automatic or none) |
| `engaged` / `wanted` | The box's own gears; `engaged != wanted` means a shift is under way |
| `gears` / `reverse` | Index count and reverse index from the gearbox |
| `rpm` / `redline` | From the update's engine speed and top speed (rad/s → rpm) |
| `speed` | The player's vehicle speed, m/s |
| `refused` / `reason` | A refusal in the last 0.9 s: `top`, `over_rev`, `reverse_speed`, `no_reverse`, `limit` |

The HUD only reads this; it never calls a native (it runs on the render thread).
