# VISE Manuals

A manual gearbox for GTA VI that **drives the game's own transmission** instead of
replacing it.

The mod never models a clutch, torque or shift time. Every physics step it tells
the car's real gearbox which gear it is allowed to be in, by clamping the
gearbox's own "lowest/highest allowed gear" fields for the duration of the game's
gearbox update, then putting them back. The game's clutch, shift timing, torque
cut, rev limiter and engine braking do all the work.

So it feels native: shifts take the time the car's handling data says, a
too-early upshift bogs, holding a gear through a corner works, and a downshift
brings the revs up to the top.

Only **your** car is touched. Traffic drives as normal.

```
                 ┌──────────────────────────────┐
  pad / keyboard │  vise_manuals (Luau)         │  input, settings, menu, HUD
                 │  scripts/main.luau           │
                 └──────────────┬───────────────┘
                                │  event bus (ABI 1.3)
                 ┌──────────────┴───────────────┐
                 │  vise-manuals.asi (C++20)    │  gear choice, over-rev guard,
                 │  VISE hook, ABI 1.6          │  the per-step gear clamp
                 └──────────────┬───────────────┘
                                │  detour on the gearbox update
                 ┌──────────────┴───────────────┐
                 │  the game's own gearbox      │  clutch, shift time, torque
                 └──────────────────────────────┘  cut, limiter, engine braking
```

## Controls

| Input | In a car |
| :--- | :--- |
| **B + X together** (pad) | Switch manual ⇄ automatic |
| **B tap** (pad) / **PageUp** | Shift up |
| **X tap** (pad) / **PageDown** | Shift down |
| **M** | Switch manual ⇄ automatic |
| **LT** | Brake, always. It never shifts and never reverses |
| **RT** | Throttle. In reverse gear it drives backwards |

- **Reverse is a gear.** From 1st, tap down while the car is (nearly) stopped and
  you select **R**. Then RT drives backwards. LT is brake only — stopping in 1st
  and holding LT no longer reverses the car.
- A downshift that would take the engine past ~115% of the redline is refused;
  the gear display flashes red.
- Mission/script gear limits win: a gear the game does not allow right now is not
  held.
- Electric cars and anything without gears are left alone.
- On foot nothing changes; the mod only acts while you are sitting in a vehicle.

The pad's B and X are also the game's own car actions, so a tap does both: shift,
and whatever the game does with that button. If that bothers you, set the pad
shift mode to `dpad` or `none` in the mod's menu and use the keyboard, or keep
`b_x` and accept it. See **Settings**.

## Settings

Stored per player by VISE (`vise.storage`) and editable in **F4 → Extensions →
VISE Manuals**:

| Setting | Default | Meaning |
| :--- | :--- | :--- |
| `enabled` | on | Master switch for the gearbox hook's effect |
| `start_manual` | off | Start in manual instead of automatic |
| `pad_shift` | `b_x` | `b_x`, `dpad` or `none` |
| `hud` | on | Gear / mode / rev display |
| `hud_corner` | `br` | `br`, `bl`, `tr`, `tl` |
| `reverse` | `gear` | `gear` = R is a selectable gear; `stock` = leave reverse to the game (stopping in 1st and holding LT reverses) |
| `over_rev_percent` | 115 | Refuse a downshift above this share of the redline |

Environment variables, for a first look before any config exists:

| Variable | Effect |
| :--- | :--- |
| `VISE_MANUALS_LOG=1` | One line a second: the gearbox found, the held gear, the throttle match |
| `VISE_MANUALS_DRY_RUN=1` | Identify and log, never write to the gearbox |
| `VISE_MANUALS_START_MANUAL=1` | Start in manual |
| `VISE_MANUALS_REVERSE=stock` | Leave reverse to the game |

## Install

Two shapes, one source tree.

**Package (VISE with `packages` support).** Copy the folder so the runner has
`packages/vise_manuals/vise.mod.json` plus its `scripts/` and `plugins/`.

**Flat (any VISE 0.5.x).** Copy the contents of the flat zip's `bin/` into the
runner's `scripts/` and `plugins/` folders:
`scripts/vise_manuals.luau`, `scripts/vise_manuals/*`, `plugins/vise-manuals.asi`.

The release builder emits both from the same sources:

```bash
./tools/build-release --out dist            # both trees, plus zips
./tools/build-release --out dist --install /path/to/runner   # asks the bundle
```

It reads `vise-bundle.json` `features` to pick the layout and never guesses from
a version string.

## Build

The `.asi` is Windows x64 (VISE hooks are Windows-only). The logic tests build
anywhere.

```powershell
# Windows x64, from a VS developer prompt (or run tools/build-windows.ps1)
cmake -S native -B native/build -G Ninja -DVISE_SDK_INCLUDE_DIR=C:\path\VISE\sdk\include
cmake --build native/build
# -> packages/vise_manuals/plugins/vise-manuals.asi
```

```bash
# pure logic, no game, no Windows
cmake -S native -B native/build-linux -DVISE_MANUALS_LOGIC_ONLY=ON
cmake --build native/build-linux && ctest --test-dir native/build-linux --output-on-failure
```

## Status

- The gearbox mechanism, the over-rev guard and the gear-selection logic are
  covered by host tests (`native/tests/`). They run on Linux and Windows.
- **In-game** verification is the open item: the hook's target address and the
  gearbox field offsets come from the reference work on build `1.0.2.1`
  (Manual-6, GPL-3.0, itself derived from VIctory) and are cross-checked by the
  plugin before it writes anything. If the build, the hook bytes or the gearbox
  fields do not look exactly as expected, the plugin logs why and does nothing.
- Reverse-by-gear (selecting R and driving with RT) is the behaviour that most
  needs a live test. `reverse = stock` restores the game's own reverse for a
  comparison run.

See `SPEC.md` for the mechanism and `docs/testing.md` for the in-game checklist.

## Credits and licence

- The gearbox layout and the "clamp the allowed range for one update" mechanism
  were documented by **jackonick/Manual-6** (GPL-3.0-or-later), which is the
  reference this mod implements on VISE. No Manual-6 code is used; this is an
  independent implementation of the same documented behaviour.
- VIctory and its forks supplied the reverse engineering the reference builds on.
- Built on **VISE** (Vice Script Engine): the plugin SDK, the ABI 1.6 function
  hook, the Luau runtime and the menu. See `docs/how-it-works.md`.

MIT. No game files, game code or game assets are included; only addresses and
field offsets found by reverse engineering.
