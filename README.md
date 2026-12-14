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
                 │  vise-manuals.asi (C++20)    │  exact car→gearbox link,
                 │  VISE hook, ABI 1.6          │  per-step gear clamp, auto bypass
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

- **Reverse is stock by default.** Stop in 1st and hold LT, as in the base game.
  Optionally set `reverse = gear`: tap down from 1st while the car is (nearly)
  stopped and you select **R**; then RT drives backwards, and LT is brake only.
  Reverse-as-a-gear is the experimental path; stock is the proven one.
- A downshift is always accepted; the game's own rev limiter decides what
  happens (there is no mod-side over-rev block).
- Mission/script gear limits win: a gear the game does not allow right now is not
  held.
- Changing cars while in manual resets the selection to the new car's lowest
  forward gear (normally 1st).
- Electric cars and anything without gears are left alone.
- On foot nothing changes; the mod only acts while you are sitting in a vehicle.
- Automatic is a pure pass-through: the gearbox hook reads and writes nothing in
  auto, so stock shifting (and traffic) is untouched.

While driving manual, B and X are masked from the game through VISE's xinput
bridge so taps do not trigger the game's own car actions. In the pause menu,
phone, map and VISE menus they are released and menu presses do not shift. If
you prefer the D-pad or keyboard, use the `pad_shift` setting below.

The HUD is a compact GTA VI-inspired glass card that shows only the selected
gear number, and only while driving manual in a car. It is hidden in automatic,
on foot, and whenever the pause menu, map, phone or VISE menus are open (the
same gate that releases B/X back to the game).

## Settings

Stored per player by VISE (`vise.storage`) and editable in **F4 → Extensions →
VISE Manuals**:

| Setting | Default | Meaning |
| :--- | :--- | :--- |
| `enabled` | on | Master switch for the gearbox hook's effect |
| `start_manual` | off | Start in manual instead of automatic |
| `pad_shift` | `b_x` | `b_x`, `dpad` or `none` |
| `hud` | on | Gear-number card while driving manual (hidden in automatic and on foot) |
| `hud_corner` | `br` | `br`, `bl`, `tr`, `tl` |
| `input_debug` | off | Top-left diagnostic strip for testing (off by default; toggle in the menu) |
| `reverse` | `stock` | `stock` = leave reverse to the game (stopping in 1st and holding LT reverses); `gear` = R is a selectable gear |

Environment variables, for a first look before any config exists:

| Variable | Effect |
| :--- | :--- |
| `VISE_MANUALS_LOG=1` | One line a second: the exact gearbox found, the held gear, the throttle |
| `VISE_MANUALS_DRY_RUN=1` | Identify and log, never write to the gearbox |
| `VISE_MANUALS_START_MANUAL=1` | Start in manual |
| `VISE_MANUALS_REVERSE=gear` | Select R as a gear instead of the stock brake-to-reverse |

## Install

Two shapes, one source tree.

**Package (VISE with `packages` support).** Copy the folder so the runner has
`packages/vise_manuals/vise.mod.json` plus its `scripts/` and `plugins/`.

**Flat (any VISE 0.5.x).** Merge the flat zip's `bin/` into the runner's
`bin/`: `scripts/vise_manuals.luau`, `scripts/lib/vise_manuals/*`,
`scripts/assets/vise_manuals/*`, `plugins/vise-manuals.asi`.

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

- **In game:** the exact player vehicle → gearbox link works and manual gear
  holding works through the game's own gearbox update. Automatic is a pure
  pass-through. See [`docs/current-state.md`](docs/current-state.md) for the
  verified address chain, the exact hook ABI and what is still open.
- The gearbox mechanism and gear-selection logic are covered by host tests
  (`native/tests/`). In-game fields, the hook target and the gearbox pointer
  chain are guarded and validated before any write; if the build, hook bytes or
  gearbox fields do not look right, the plugin logs why and does nothing.
- Reverse is stock by default (stop in 1st, hold LT). Reverse-by-gear
  (`reverse = gear`, select R and drive with RT) remains experimental.

See `SPEC.md` for the mechanism, `docs/current-state.md` for the verified
current state and `docs/testing.md` for the in-game checklist.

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
