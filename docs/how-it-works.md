# How it works on VISE

Two halves in one VISE package:

```
packages/vise_manuals/
  vise.mod.json
  scripts/main.luau        input, settings, menu, HUD
  scripts/lib/settings.luau
  scripts/lib/controls.luau
  scripts/lib/hud.luau
  assets/Roboto-Medium.ttf HUD gear font (Apache-2.0, see assets/README.txt)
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
  arguments as they were. The detour declares the update's true 14-argument
  signature (`gearbox` in `rcx`, three floats in `xmm1`–`xmm3`, then ten stack
  slots: engine speed, byte `a6`, and eight floats `a7`–`a14`) and forwards
  every register and stack slot. Declaring fewer arguments drops the shift
  timer/clutch inputs; declaring an extra `xmm0` float shifts the stack by one
  and corrupts `a7`, which leaves automatic cars stuck at the limiter.
- In automatic mode, when disabled/faulted off, or while the phone is open / a
  call is active (`phone_active`), the detour calls the original and returns
  immediately; it does not read or write any gearbox state.
- **Exact vehicle link:** on the script thread, `GET_VEHICLE_PED_IS_USING` gives
  the player's vehicle `scrGuid`; GUID resolver `0x004372D0` gives `CVehicle*`;
  `[CVehicle + 0x9C]` is its ECS handle; the `CVehicleECS_C10` getter RVA
  `0x5056860` returns the handling component; the gearbox is embedded at
  `C10 + 0x10`. That is the exact pointer the hooked update receives. See
  `SPEC.md` and `docs/current-state.md` for the binary proof.
- VISE removes the hook before `vise_plugin_shutdown`, and never unloads a module
  that has hooked, so a game thread inside the detour always finishes safely.

**Thread rules.** The detour runs on whichever game thread calls the gearbox
update, outside VISE's fault guard. It therefore:

- reads the gearbox only in manual mode (not on the phone), and writes only
  `+0xdc`/`+0xd8` around the original call (restoring them afterwards);
  automatic/disabled/faulted/phone states return the original call immediately
  without touching gearbox state;
- clamps only while `manual_ready` is armed by the tick (initialised current
  selection and no pending fresh-snapshot transition);
- uses only `g_original`, the plugin's atomics and the guarded gearbox read;
- never calls a native, never logs, never builds a string;
- publishes its snapshot through a seqlock (single writer) that the tick reads.

Everything else — native calls (`PLAYER_PED_ID`,
`IS_PED_SITTING_IN_ANY_VEHICLE`, `IS_PED_ON_FOOT`, `GET_ENTITY_SPEED`,
`GET_VEHICLE_PED_IS_USING`, `MISC::_GET_PAUSE_STATE_FLAGS`), the exact link
resolver/getter (`0x004372D0` / RVA `0x5056860`), logging, telemetry, the event
bus and the `ui_blocked` gate (`paused || ui_open || host.is_menu_open()`) —
happens in the tick, which VISE runs on the script thread.

**Why a hook and not a native.** `VEHICLE::_SET_VEHICLE_MAXIMUM_AND_MINIMUM_GEAR`
writes a vehicle ECS component, not the clamp the gearbox update reads, and a
script-thread write races the physics step. The clamp has to hold for exactly the
duration of the update, which the detour gives for free.

**What is deliberately absent.** No clutch, no drive-state write, no torque
trickery: the reference's clutch wrote the gearbox's drive state after the update
to cut torque to the wheels, and that is the single riskiest write in the whole
design. LT stays a brake; reverse is only the game's own path (no reverse
setting or selectable R gear), triggered after a complete stop rolls manual back
to 1st. Nothing but the two clamp fields is ever written to the gearbox.

## The Luau half

- `main.luau` polls VISE's input (`vise.input.pad_*`, which sees `vise-mnk`'s
  virtual pad for keyboard players), prefers raw B/X values from the native
  proxy bridge while masked, turns taps into events, keeps the settings in
  `vise.storage` and draws the display from telemetry.
- On a mode change it sends settings; the native side ignores heartbeat repeats,
  resets selection on the real switch, and waits for a snapshot from the target
  car's gearbox before applying manual. Changing cars in manual clears the old
  selection and starts the new car from its lowest forward gear once its own
  snapshot arrives.
- The script checks `vise.gameui.phone.is_open()` and
  `call_state().is_on_call` each tick, reporting `phone_active` to the native
  half. While true the detour passes through to stock automatic, B/X are
  released and the HUD hides; when it clears, the native side waits for a fresh
  snapshot and resumes manual in the car's current gear. The native side
  disarms `manual_ready` before dropping the phone gate to avoid clamping a
  stale gear in the gap.
- Complete-stop roll-to-1st: the native tick watches `GET_ENTITY_SPEED` with a
  `StopTracker` hysteresis (moving > 0.25 m/s, stopped <= 0.05 m/s); one tick
  after a moving car reaches a complete stop, manual selects the lowest forward
  gear so the game's LT reverse works.
- The menu page is optional: if VISE's `menu_bridge` shared library is missing,
  the script still works.
- The HUD runs in `vise.ui.on_hud`, so it never calls a native. It is a compact
  GTA VI-inspired deep-purple glass card with a pink/lilac accent showing only
  the selected gear number. It is hidden in automatic, on foot, and whenever the
  shared UI gate is active (`ui_blocked`: pause/map/phone-or-call/VISE menu);
  the script also hides it on its own `ui_open` tick state. A separate
  input-debug strip is off by default and can be enabled in the menu.
- B and X are hidden from the game through VISE's `xinput1_4` proxy exports
  while manual driving; the mod reads raw B/X through
  `vise_xinput_get_raw_state`. They are released in pause/phone/call/map/VISE
  menus and those menu presses are not turned into shifts.

## Two release shapes

`tools/build-release` emits both from one source tree:

| Shape | Layout | Needs |
| :--- | :--- | :--- |
| package | `packages/vise_manuals/vise.mod.json` + `scripts/` + `plugins/` + `assets/` | a VISE whose `vise-bundle.json` `features` contains `packages` |
| flat | `bin/scripts/vise_manuals.luau`, `bin/scripts/lib/vise_manuals/*.luau`, `bin/scripts/assets/vise_manuals/*`, `bin/plugins/vise-manuals.asi` | any VISE 0.5.x |

The flat tree is generated, not maintained: `require("@/x")` is rewritten to
`require("vise_manuals/x")`, modules move under `scripts/lib/vise_manuals/`
(where VISE's bare `require` looks), `assets/` is copied to
`scripts/assets/vise_manuals/`, and string paths `"@/assets/..."` are rewritten
to `"assets/vise_manuals/..."` so `vise.ui.load_font` resolves the font relative
to the runner's scripts directory. `--install <runner>` reads the runner's
`vise-bundle.json` and copies the matching shape (including assets).

## Relationship to Manual-6

Manual-6 is a **source mod**: it is compiled into a VIctory-family layer, so it
can hook the gearbox update by patching the layer's own code, read the layer's
decoded input, intercept the controller buttons and eat a B press that was meant
as a shift.

VISE Manuals implements the same documented mechanism as an external `.asi`:

- same function, same fields, same "clamp for one update" trick;
- the player's gearbox is linked exactly from the player's own vehicle rather
  than matched by throttle;
- input comes from VISE's pad API instead of the layer, and B/X are hidden from
  the game while manual driving through VISE's xinput bridge (`dpad` and `none`
  mappings remain available);
- no clutch, by choice.

Everything the mod knows about the game comes from the reference's public
`SPEC.md` plus the exact vehicle/component link documented in
`docs/current-state.md`; no Manual-6 code is copied.
