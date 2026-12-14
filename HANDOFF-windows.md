# Windows handoff — debugging VISE Manuals

You are picking up a working mod that has never been driven in the game. The
offline side is tested; the in-game side is the job.

## What it is

A manual gearbox for GTA VI 1.0.2.1 on VISE. It does not replace the game's
transmission: `vise-manuals.asi` detours the game's gearbox update (RVA
`0x5199c60`, prologue `41 57 41 56 41 55 41 54`) and, for the player's gearbox
only, clamps the gearbox's own lowest/highest allowed gear (`+0xdc`/`+0xd8`) to
the selected gear for the duration of that call, then restores them. The game's
clutch, shift timing, torque cut, limiter and engine braking do the rest.

- No clutch. LT is only ever a brake. Reverse is a gear you select from 1st while
  stopped, then RT drives backwards (`reverse = stock` restores the game's
  brake-to-reverse).
- Only the player's car: identified by matching the update's throttle against the
  pad's RT, gated by `IS_PED_SITTING_IN_ANY_VEHICLE` / `IS_PED_ON_FOOT`.
- Mission gear caps win; electric/gearless cars and traffic are untouched.
- Every write is preceded by a strict snapshot check, and reads are guarded: a
  fault turns the mod off for the session instead of crashing the game.

Read first, in this order: `README.md`, `SPEC.md`, `PROTOCOL.md`,
`docs/how-it-works.md`, `docs/testing.md`. The in-game checklist is
`docs/testing.md` and it is the thing to follow.

## Where things are (this machine)

| What | Path |
| :--- | :--- |
| Repo clone | `$HOME\gta\vise-manuals` (branch `main`, 0.1.2) |
| VISE SDK used to build | `$HOME\gta\vise-0.5.2-release\sdk\include` |
| Offline host for the smoke test | `$HOME\gta\vise-build\build\hosts\offline-demo\vise-sdk-host.exe` |
| Game layer (VISE 0.5.2-packages) | `%LOCALAPPDATA%\cheese-launcher\layers\larpcity\Larp\bin` |
| Release zips (in the clone) | not built on this machine; build with `tools\build-release` |

`larpcity` is the layer the user plays on. **Do not modify it and do not run the
game against it.** Use a second managed layer for testing.

## State

- `main` = 0.1.2 (`03906a7`), released on GitHub (assets) and tagged on Gitea.
- `feature/car-menu-toggle` (`0e67722`), pushed to both remotes, not merged:
  the B+X mode bind is removed, `set_manual` is the single switch, and
  `scripts/lib/carmenu.luau` waits for a `vise.gameui.vehicle_menu` bridge that
  VISE 0.5.2 does not have. `docs/car-menu.md` is the brief.
- Verified offline only: 124 host checks on MSVC, 36 Luau checks, plugin loads in
  the offline host and reports "this host has no function hooks".

## Build and check

```powershell
cd $HOME\gta\vise-manuals
git pull
.\tools\build-windows.ps1 -ViseSdk "$HOME\gta\vise-0.5.2-release\sdk\include"
# -> packages\vise_manuals\plugins\vise-manuals.asi
.\native\build\Release\manuals_logic_tests.exe      # expect: 124 checks, 0 failed
& "$HOME\gta\vise-build\build\hosts\offline-demo\vise-sdk-host.exe" (Resolve-Path .\packages\vise_manuals\plugins\vise-manuals.asi).Path
```

The build script imports `vcvars64` itself and uses the Visual Studio generator
(Ninja's MSVC rule file does not parse on this toolchain). Do not pass `-G Ninja`.

## Install for a test drive

```powershell
# package layout, chosen from the runner's vise-bundle.json features
python tools\build-release --install "<layer>\Larp\bin"
```

or copy the built folder to `<layer>\Larp\bin\packages\vise_manuals\`. The flat
layout (`bin\scripts\...`, `bin\plugins\...`) is for a VISE without `packages`.

First session, dry run:

```
VISE_MANUALS_DRY_RUN=1
VISE_MANUALS_LOG=1
VISE_MANUALS_START_MANUAL=1
```

Then watch `vise.log` (in the layer's `Larp\bin`). The lines that matter:

```
vise-manuals: hooked the gearbox update (rva 0x5199c60); starting in manual
vise-manuals: this host has no function hooks; nothing to do
vise-manuals: car=yes gearbox=0x... gear=2 engaged=2 wanted=2 rpm=2400 throttle=0.34 mode=manual writes=0
```

`gearbox=` must fill in within a second or two of steady part throttle and stop
changing. `writes=0` in dry run. If the hook line is missing, the host lacks the
`hooks` capability — stop and report that, nothing else will work.

## What is most likely broken (in this order)

1. **Hooks capability.** The layer's `vise-bundle.json` says `features:
   ["packages"]` and `abi: 1.1` even though it is built from the 0.5.2 source that
   has ABI 1.6 hooks. The bundle manifest is launcher metadata; the runtime
   capability is what the plugin asks for. The first log line settles it.
2. **Reverse as a gear.** Selecting R and driving with RT is the behaviour with
   no offline proof. If R engages but RT does nothing, or R will not engage, set
   `reverse = stock` and compare; report exactly what the HUD and `engaged`
   showed.
3. **Player-gearbox identification.** If `gearbox=` keeps changing or stays
   empty, the throttle match is not holding. Log `throttle=` next to the pad's RT.
4. **B/X taps also reach the game** (window smash / duck), because a VISE mod
   cannot swallow game input. `pad_shift = dpad` or `none` in the VISE menu is the
   escape hatch. On the car-menu branch, B+X no longer toggles the mode; M does.
5. **The car menu row does not exist yet.** `docs/car-menu.md` has the two routes
   and the first three checks. Do not invent a VISE API for it.

## Rules

- Do not touch `larpcity`; test on a disposable layer.
- Do not publish releases or tags. The user publishes.
- `main` is released: fix forward on a branch, or ask before changing it.
- Commit messages: what changed and why, no version bumps unless asked.
- Push to `origin` (Gitea) and `github`. Both are already configured.
- Report back with: the log lines you saw, what worked, what did not, and the
  exact build hash of the `.asi` you tested (`Get-FileHash`).
