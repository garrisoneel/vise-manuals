# How it works on VISE

Two halves in one VISE package:

```
packages/vise_manuals/
  vise.mod.json
  scripts/main.luau        input, settings, menu, HUD
  scripts/lib/settings.luau
  scripts/lib/controls.luau
  scripts/lib/hud.luau
  plugins/vise-manuals.asi the gearbox hook (build output)
```

## The native half

`vise-manuals.asi` is a C++20 VISE plugin using **SDK ABI 1.6**:

- It asks for the `"hooks"` capability. VISE 0.5.2+ has it on Windows x64; the
  offline SDK host and Linux builds do not, and the plugin then loads and does
  nothing (one log line).
- It registers one hook: `register_hook(0x5199c60, detour, &original, &handle,
  expected_bytes)`. The expected bytes are the gearbox update's prologue, so a
  different game build fails registration with `VISE_ERR_NOT_FOUND` instead of
  patching whatever lives at that offset now.
- VISE moves the first instructions to a trampoline and keeps the function's
  arguments as they were. The detour forwards every register and stack slot.
- VISE removes the hook before `vise_plugin_shutdown`, and never unloads a module
  that has hooked, so a game thread inside the detour always finishes safely.

**Thread rules.** The detour runs on whichever game thread calls the gearbox
update, outside VISE's fault guard. It therefore:

- touches only the gearbox, `g_original`, and atomics;
- never calls a native, never logs, never builds a string;
- publishes its snapshot through a seqlock (single writer) that the tick reads.

Everything else — native calls (`PLAYER_PED_ID`, `IS_PED_SITTING_IN_ANY_VEHICLE`,
`IS_PED_ON_FOOT`, `GET_ENTITY_SPEED`), logging, telemetry, the event bus — happens
in the tick, which VISE runs on the script thread.

**Why a hook and not a native.** `VEHICLE::_SET_VEHICLE_MAXIMUM_AND_MINIMUM_GEAR`
writes a vehicle ECS component, not the clamp the gearbox update reads, and a
script-thread write races the physics step. The clamp has to hold for exactly the
duration of the update, which the detour gives for free.

**What is deliberately absent.** No clutch, no drive-state write, no torque
trickery: the reference's clutch wrote the gearbox's drive state after the update
to cut torque to the wheels, and that is the single riskiest write in the whole
design. LT stays a brake, reverse is a gear, and nothing but the two clamp fields
is ever written.

## The Luau half

- `main.luau` polls VISE's input (`vise.input.pad_*`, which sees `vise-mnk`'s
  virtual pad for keyboard players), turns taps into events, keeps the settings in
  `vise.storage` and draws the display from telemetry.
- The menu page is optional: if VISE's `menu_bridge` shared library is missing,
  the script still works.
- The HUD runs in `vise.ui.on_hud`, so it never calls a native.

## Two release shapes

`tools/build-release` emits both from one source tree:

| Shape | Layout | Needs |
| :--- | :--- | :--- |
| package | `packages/vise_manuals/vise.mod.json` + `scripts/` + `plugins/` | a VISE whose `vise-bundle.json` `features` contains `packages` |
| flat | `bin/scripts/vise_manuals.luau`, `bin/scripts/lib/vise_manuals/*.luau`, `bin/plugins/vise-manuals.asi` | any VISE 0.5.x |

The flat tree is generated, not maintained: `require("@/x")` is rewritten to
`require("vise_manuals/x")` and modules move under `scripts/lib/vise_manuals/`,
which is where VISE's bare `require` looks. `--install <runner>` reads the
runner's `vise-bundle.json` and copies the matching shape.

## Relationship to Manual-6

Manual-6 is a **source mod**: it is compiled into a VIctory-family layer, so it
can hook the gearbox update by patching the layer's own code, read the layer's
decoded input, intercept the controller buttons and eat a B press that was meant
as a shift.

VISE Manuals implements the same documented mechanism as an external `.asi`:

- same function, same fields, same "clamp for one update" trick;
- input comes from VISE's pad API instead of the layer;
- buttons cannot be swallowed, so a B/X tap also reaches the game (the mod offers
  `dpad` and `none` pad mappings for that reason);
- no clutch, by choice.

Everything the mod knows about the game comes from the reference's public
`SPEC.md`; no Manual-6 code is copied.
