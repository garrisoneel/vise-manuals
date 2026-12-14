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
| **D-pad up / down** (when `pad_shift = dpad`) | Shift up / down |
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
bridge so taps do not trigger the game's own car actions; the mod still reads
them through the raw-state export, so the B+X mode combo works. In the pause
menu, phone, map and VISE menus they are released and menu presses do not
shift. If you prefer the D-pad or keyboard, use the `pad_shift` setting below.

The HUD is a compact GTA VI-inspired glass card that shows only the selected
gear number, and only while driving manual in a car. It is hidden in automatic,
on foot, and whenever the pause menu, map, phone or VISE menus are open (the
same gate that releases B/X back to the game).

## Settings

Stored per player by VISE (`vise.storage`) and editable in **F4 → Extensions →
VISE Manuals** (the `dry_run` toggle is menu-only for the session; `hud_corner`
is a stored setting):

| Setting | Default | Meaning |
| :--- | :--- | :--- |
| `enabled` | on | Master switch for the gearbox hook's effect |
| `start_manual` | off | Start in manual instead of automatic |
| `pad_shift` | `b_x` | `b_x`, `dpad` or `none` |
| `hud` | on | Gear-number card while driving manual (hidden in automatic, on foot and behind game/VISE menus) |
| `hud_corner` | `br` | `br`, `bl`, `tr`, `tl` |
| `input_debug` | off | Top-left diagnostic strip for testing (off by default; toggle in the menu) |
| `reverse` | `stock` | `stock` = leave reverse to the game (stopping in 1st and holding LT reverses); `gear` = R is a selectable gear |

Legacy: `over_rev` is still accepted in saved settings/native payloads for
compatibility but ignored; the game's limiter decides. `dry_run` in the menu
sends a one-shot `dry_run` setting for the session without saving it.

Environment variables, for a first look before any config exists:

| Variable | Effect |
| :--- | :--- |
| `VISE_MANUALS_LOG=1` | One line a second: the exact gearbox found, the held gear, the throttle |
| `VISE_MANUALS_DRY_RUN=1` | Identify and log, never write to the gearbox (does not persist) |
| `VISE_MANUALS_START_MANUAL=1` | Native-only initial mode; the Luau script sends its saved `start_manual` setting on load and can override it |
| `VISE_MANUALS_REVERSE=gear` | Native-only initial reverse mode; the script sends its saved `reverse` setting on load and can override it |

Use the in-game menu for `Start in manual` and `Reverse` when the Luau script is
running.

## Install

Two shapes, one source tree.

**Package (VISE with `packages` support).** Copy the folder so the runner has
`packages/vise_manuals/vise.mod.json` plus its `scripts/`, `plugins/` and
`assets/` folders.

**Flat (any VISE 0.5.x).** Extract the flat zip's `bin/` contents into the
runner's `bin/`: `scripts/vise_manuals.luau`, `scripts/lib/vise_manuals/*`,
`scripts/assets/vise_manuals/*`, `plugins/vise-manuals.asi`.

The release builder emits both from the same sources:

```powershell
python tools\build-release --out dist            # both trees, plus zips
python tools\build-release --out dist --install <runner>\bin   # asks vise-bundle.json
```

It reads `vise-bundle.json` `features` to pick the layout and never guesses from
a version string. For the flat tree it rewrites `require("@/...")` to
`require("vise_manuals/...")`, copies `assets/` under
`scripts/assets/vise_manuals/`, and rewrites `"@/assets/..."` paths to match.

## Build

The `.asi` is Windows x64 (VISE hooks are Windows-only). The logic tests build
anywhere. **Release 1.0.0** was verified with **379 host checks** (`0 failed`)
and the offline SDK host.

```powershell
# Windows x64: configures VS (x64), builds the plugin and logic tests, prints the .asi hash
.\tools\build-windows.ps1 -ViseSdk "$HOME\gta\vise-0.5.2-release\sdk\include"
# -> packages\vise_manuals\plugins\vise-manuals.asi
.\native\build\Release\manuals_logic_tests.exe
```

The helper uses the Visual Studio generator; do not pass `-G Ninja` on this
toolchain. A manual CMake configure is also possible with `-A x64` and
`-DVISE_SDK_INCLUDE_DIR=<path\to\VISE\sdk\include>`.

```bash
# pure logic, no game, no Windows
cmake -S native -B native/build-linux -DVISE_MANUALS_LOGIC_ONLY=ON
cmake --build native/build-linux && ctest --test-dir native/build-linux --output-on-failure
```

## Status

- **Version 1.0.0.** In game, the exact player vehicle → gearbox link works and
  manual gear holding works through the game's own gearbox update. Automatic,
  disabled and faulted states are a pure pass-through, so player and traffic
  transmissions stay stock. See [`docs/current-state.md`](docs/current-state.md)
  for the verified address chain, the exact hook ABI, HUD/UI gating and what is
  still open.
- The gearbox mechanism and gear-selection logic are covered by host tests
  (`native/tests/`). In-game fields, the hook target and the gearbox pointer
  chain are guarded and validated before any write; if the build, hook bytes or
  gearbox fields do not look right, the plugin logs why and does nothing.
- Reverse is stock by default (stop in 1st, hold LT). Reverse-by-gear
  (`reverse = gear`, select R and drive with RT) remains experimental.
- The Luau pure suites live in `tests/luau/` and require the standalone `luau`
  CLI; the 1.0.0 build machine did not have it, so native host checks were run
  instead.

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
field offsets found by reverse engineering. The HUD bundles `Roboto-Medium.ttf`
from Dear ImGui's fonts under the Apache License 2.0 (see
`packages/vise_manuals/assets/README.txt`).
