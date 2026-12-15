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
| **LT** | Brake. At a complete stop in 1st, holding LT backs up (the game's reverse path) |
| **RT** | Throttle. In reverse it drives backwards |

- **Reverse is the game's own path.** There is no reverse setting or selectable
  R gear: braking to a near-stop rolls the selection back to 1st, then holding
  LT puts it in reverse as in the base game.
- **Near-stop → 1st, only while braking.** Holding 2nd/3rd in manual keeps the
  engine coupled and usually prevents an exact 0 m/s stop, so once a moving car
  (above the re-arm speed, default 1.0 mph) slows to near-stop (default 0.5 mph)
  while braking (LT past 75%, RT at or below 25%), the selection rolls straight
  back to the lowest forward gear (normally 1st). Coasting or accelerating at a
  crawl leaves the gear alone. 1st then handles the actual stop and the stock LT
  reverse; shifting up while stationary/creeping is respected until the car
  moves above the re-arm speed again. Roll speed, re-arm speed, brake threshold
  and max throttle are tunable in the menu. There is no separate RPM/idle
  stall-downshift logic.
- A downshift is always accepted; the game's own rev limiter decides what
  happens (there is no mod-side over-rev block). Downshifting at the lowest
  forward gear does nothing; R is never selected by the mod.
- Mission/script gear limits win: a gear the game does not allow right now is not
  held.
- Changing cars while in manual resets the selection to the new car's lowest
  forward gear (normally 1st).
- **Phone/calls and having a gun out temporarily use automatic.** While the
  phone is open, a call is active, or a non-melee weapon is out (gunfight
  detector), the gearbox hook passes through to the stock automatic
  transmission, B/X are released (so B can end calls, X can reload, etc.) and
  the HUD hides. When the phone/call ends or the weapon is lowered, manual
  resumes in whatever gear the car is currently in (e.g. 1st at a stoplight, 6th
  on the highway), not the old pre-hold selection.
- **One-gear vehicles behave as automatic.** If a car only has one forward gear
  (`count - first <= 1`), the mod does not clamp it, hides the gear card,
  releases B/X back to the game and ignores shifts; the stock transmission just
  drives it.
- Electric cars and anything without gears are left alone.
- On foot nothing changes; the mod only acts while you are sitting in a vehicle.
- Automatic is a pure pass-through: the gearbox hook reads and writes nothing in
  auto, so stock shifting (and traffic) is untouched.

While driving manual, B and X are masked from the game through VISE's xinput
bridge so taps do not trigger the game's own car actions; the mod still reads
them through the raw-state export, so the B+X mode combo works. In the pause
menu, phone (including phones opened directly into a text/app), map, VISE menus,
shop menus (Pay 'n' Spray / auto shop / mod shop) and the game's list menus
(service station REFUEL / REPAIR / BACK etc.), and once **LB** or **any D-pad
direction** has been held for **0.5 s** (prompt/wheel options that use B/X),
they are released and those presses do not shift; the
prompt stays active until released for **0.5 s**. Quick taps shorter than 0.5 s
(including D-pad shift taps with `pad_shift = dpad`) leave B/X and the HUD
alone. If you prefer the D-pad or keyboard, use the `pad_shift` setting below.

The HUD is a compact GTA VI-inspired dark purple glass card with a pink/lilac
accent that shows only the selected gear number, and only while driving manual
in a car. The small pink accent light is the shift indicator: it is dim by
default, comes on steadily 500 rpm before redline, and flashes right at redline
(100 rpm before; the card border never flashes; it never flashes in top gear,
where it stays steady). RPM margins work better than percentages for
high-revving cars. It is hidden in automatic, on foot, with a weapon out, once **LB** or
**any D-pad direction** has been held for **0.5 s** (whose on-screen button
prompts/options sit in the same corner), staying hidden until **0.5 s after
release** so it waits for the game's prompt/wheel rows to finish animating out,
and whenever the pause menu, map, phone/call (including direct text/app phone
screens), VISE menus, shop menus (Pay 'n' Spray / auto shop / mod shop) or the
game's list menu (service station REFUEL / REPAIR / BACK etc.) are open — the
same gate that releases B/X back to the game.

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
| `roll_speed_mph` | `0.5` | Near-stop roll to 1st speed while braking, mph (0.5..15.0; menu presets) |
| `moving_speed_mph` | `1.0` | Speed above which the near-stop roll re-arms, mph (1.0..30.0, at least roll + 0.5) |
| `brake_threshold_percent` | `75` | How far LT must be held for the near-stop roll (0..100; 100 disables it) |
| `brake_throttle_percent` | `25` | Max RT allowed while the near-stop roll runs (0..100) |

The four near-stop tuning values are cycle actions in the VISE menu (click to
step through presets: `Near-stop roll`, `Re-arm above`, `Roll brake`,
`Roll max throttle`). They are also plain numbers in the saved settings, so any
value inside the clamped ranges can be hand-edited. Removed: `stall_idle_percent`
(old stall-downshift key) is ignored if still present in saved settings.

Legacy/removed: `over_rev` is still accepted in saved settings/native payloads
for compatibility but ignored; the game's limiter decides. The old `reverse`
setting has been removed and is ignored; reverse is always the game's own
brake-to-reverse path. `dry_run` in the menu sends a one-shot `dry_run` setting
for the session without saving it.

Environment variables, for a first look before any config exists:

| Variable | Effect |
| :--- | :--- |
| `VISE_MANUALS_LOG=1` | One line a second: the exact gearbox found, the held gear, the throttle |
| `VISE_MANUALS_DRY_RUN=1` | Identify and log, never write to the gearbox (does not persist) |
| `VISE_MANUALS_START_MANUAL=1` | Native-only initial mode; the Luau script sends its saved `start_manual` setting on load and can override it |

Use the in-game menu for `Start in manual` when the Luau script is running.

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
anywhere. The current build passes **411 host checks** (`0 failed`) and loads in
the offline SDK host.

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

- **Version 1.3.0.** Redline shift indicator (dim accent normally, steady pink
  from 500 rpm before redline, flashing only right at redline, steady in top
  gear) and RPM/redline debug line; one-gear automatic, shop-menu and game
  list-menu gates (service stations etc.), direct phone-screen detection for
  text/app opens, braking-only tunable near-stop roll, weapon-out temporary
  automatic, LB/D-pad prompt timing (0.5 s hold / 0.5 s release linger) and
  B/X release, and reduced tick/detour overhead in auto and on foot (large FPS
  improvement in game). In game, the exact player vehicle → gearbox link works
  and manual gear
  holding works through the game's own gearbox update. Automatic, disabled,
  faulted and temporary-auto (phone/call/weapon out) states are a pure
  pass-through, so player and traffic transmissions stay stock. See
  [`docs/current-state.md`](docs/current-state.md) for the verified address
  chain, the exact hook ABI, HUD/UI gating, phone/call/weapon handling and what
  is still open.
- The gearbox mechanism and gear-selection logic are covered by host tests
  (`native/tests/`). In-game fields, the hook target and the gearbox pointer
  chain are guarded and validated before any write; if the build, hook bytes or
  gearbox fields do not look right, the plugin logs why and does nothing.
- Manual rolls to 1st at near-stop speed while braking (because holding 2nd/3rd
  prevents a full stop in most cars), with tunable roll/re-arm speeds and
  brake/throttle gates, then uses the game's stock brake-to-reverse path;
  phone/call and weapon-out temporarily pass through to stock automatic then
  resume manual in the current gear.
- One-gear cars are treated as automatic: no clamp, no HUD card, no B/X
  interception.
- The Luau pure suites live in `tests/luau/`. The standalone `luau` CLI is not
  installed on the build machine; the suites were run through VISE's offline
  Luau host instead (45 passed, 0 failed). Native host checks: 411 passed, 0
  failed.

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
