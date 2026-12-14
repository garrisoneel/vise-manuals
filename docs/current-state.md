# Current state — working exact gearbox link and manual control

_Release 1.1.0. Verified in game: build 1.0.2.1, VISE 0.5.2 layer._

Current installed `.asi` SHA-256:
`7D307A1F25D0E057A20B7B7565D09A02489627F93588CA840A685FD53D285FD1`
(it will change whenever the native plugin is rebuilt).

The exact player-vehicle → gearbox link is working in game. Manual gear holding
uses that real gearbox pointer, not throttle matching. Automatic is a pure
pass-through.

## What works in game

- **Exact player gearbox:** sitting in a car resolves the player's vehicle
  handle to the car's own gearbox within a tick. The log prints once per car:

  ```
  vise-manuals: exact gearbox 0x... (C10 0x... + 0x10) from the player's vehicle 0x...
  ```

- **Manual gear holding:** B/X taps (or PageUp/PageDown) shift the held gear;
  the game's own gearbox update does the shift, clutch, torque cut and limiter.
  No over-rev blocking: a downshift is always accepted and the game's limiter
  decides what happens. Downshifting at the lowest forward gear does nothing.
- **Complete stop rolls to 1st:** after moving above `0.25 m/s`, braking to a
  complete stop (`<= 0.05 m/s`) automatically selects the lowest forward gear
  (normally 1st) once, so the game's own LT brake-to-reverse works from any
  gear. Shifting up while stopped is not overridden until the car moves again.
- **Reverse is the game's path only:** the reverse setting/action was removed;
  the mod never selects R. Stopping in 1st and holding LT backs up as in stock.
- **Phone/calls temporarily revert to stock automatic:** while the phone is open
  or a call is active, the detour bypasses completely, B/X are released and the
  HUD hides. When the phone/call ends, manual resumes in whatever gear the car
  is currently in (1st at a stoplight, 6th on the highway), not the pre-call
  selection.
- **Automatic is untouched:** in automatic mode, when the mod is disabled or
  faulted off, or while on the phone, the detour calls the original update
  immediately without reading or writing any gearbox state. Traffic is never
  touched.
- **Car changes reset the gear:** changing cars while in manual clears the
  selection and starts the new car in its lowest forward gear (normally 1st;
  mission/script gear caps still win). It waits for a fresh snapshot from the
  new car's gearbox before applying it.
- **B/X suppression:** while driving manual (and not on the phone), B and X are
  masked from the game through VISE's xinput bridge; in pause/phone/call/map/
  VISE menus they are released and menu presses are ignored by the shift logic.
- **HUD:** hidden in automatic, on foot, and whenever the B/X passthrough UI
  gate is active (pause menu, map, phone/call, VISE overlay menu). In manual
  driving it is a compact GTA VI-inspired deep-purple glass card with a
  pink/lilac accent showing only the selected gear number. Input debugging is a
  menu toggle, off by default. The gear number uses the bundled
  `Roboto-Medium.ttf` (falls back to the overlay font if unavailable).

## Exact vehicle → gearbox chain (build 1.0.2.1)

The player is resolved on the script tick thread:

1. `PLAYER_PED_ID` (`0x6471F11FF69D8A77`)
2. `GET_VEHICLE_PED_IS_USING(ped, 0)` (`0xE5D157829F6B52FE`) → 16-byte vehicle
   `scrGuid`.
3. GUID resolver `0x004372D0` (RVA `0x4372D0`): `const scrGuid*` →
   `CVehicle*` (`fwExtensibleBase*`).
4. Read the vehicle's packed ECS handle at `CVehicle + 0x9C` (32-bit).
5. Call the `CVehicleECS_C10` handling-component getter at RVA `0x5056860`
   with that ECS handle.
6. The gearbox pointer is **embedded at `C10 + 0x10`**.

Proof from the game binary:

- `0x145191270` reads `[vehicle_state + 0x20]` (the `C10` pointer stored by
  `0x1402C6290` after it calls `0x145056860`) and writes `C10 + 0x10` into the
  drivetrain context at `+0x2A8`.
- `0x145198890` (drivetrain update) loads `r14 = [rsi + 0x10]`,
  `rdi = [r14 + 0x2A8]`, and calls the gearbox wrapper `0x1451998F0` with
  `rcx = rdi`.
- The wrapper tail-jumps to the hooked gearbox update `0x145199C60`.
- `C10 + 0x18` is the `CHandlingData*`, matching `gearbox + 0x08` in the
  gearbox layout.

The pointer is accepted only if it is readable and passes the guarded snapshot
validation (`plausible`: gear count 2..24, valid range/engaged/first/reverse,
handling pointer non-null, ratios pointer readable). The scored finder remains
only as a fallback if the exact chain fails.

## Gearbox update hook ABI

Hooked function: RVA `0x5199C60` (VA `0x145199C60`), prologue
`41 57 41 56 41 55 41 54`.

**Windows x64 assignment is positional.** With `gearbox` in `rcx` (position 0),
the first three floats are in `xmm1`–`xmm3` — there is no `xmm0` argument.
The exact 14-argument signature is:

```cpp
float(void* gearbox, float throttle, float idle, float top,
      float engine_speed, std::uint8_t a6, float a7, float a8,
      float a9, float a10, float a11, float a12, float a13, float a14);
```

| Position | Location | Meaning |
| :--- | :--- | :--- |
| 0 | `rcx` | gearbox pointer |
| 1 | `xmm1` | throttle (0..1, smoothed; the driver's trigger) |
| 2 | `xmm2` | engine idle speed (rad/s) |
| 3 | `xmm3` | engine top speed / redline (rad/s) |
| 4 | stack entry `[rsp+0x28]` | engine speed now (float) |
| 5 | stack entry `[rsp+0x30]` | byte/bool `a6` (only its low byte is written/read) |
| 6..13 | stack entry `[rsp+0x38]`..`[rsp+0x70]` | eight floats `a7..a14` (shift timer, clutch, torque cut) |

An earlier build declared an extra `a1` in `xmm0` (15 parameters). On Windows
x64 that shifted every stack parameter by one slot and forwarded `a7` through
`uint8_t`, losing its upper bytes. Manual still worked because the clamp forced
shifts, but every automatic transmission (player and traffic) was left stuck in
gear at the redline. The signature above fixes that; `CT` in telemetry is now
`xmm1` (the real throttle passed to the update).

## Per-update behavior

- Automatic / disabled / faulted off / phone active: return `original(...)`
  immediately; no gearbox read or write. Manual selection is armed only when
  `manual_ready` is true.
- Manual: only the exact gearbox pointer matches. Read a snapshot, clamp
  `+0xdc` (lowest allowed) and `+0xd8` (highest allowed) to the selected forward
  gear (with the reverse index allowed while held in 1st so stock LT reverse
  works), call `original(...)`, restore the saved range. Only those two fields
  are ever written. A complete stop rolls the selection to the lowest forward
  gear once; `manual_ready` disarms across phone/mode/car transitions until a
  fresh snapshot is adopted.

## Phone / call flow

- Script checks `vise.gameui.phone.is_open()` and
  `call_state().is_on_call`; on change it emits `{phone_active=..., manual=...}`
  (plus `ui_open` for the shared UI gate).
- Native on `phone_active: true`: `manual_ready=false`, `phone_active=true`;
  detour bypasses (stock automatic), `ui_blocked` hides HUD/releases B/X.
- Native on `phone_active: false`: `manual_ready=false` **before** clearing
  `phone_active`; tick clears selection and waits for a snapshot with a higher
  sequence number, then adopts the current engaged gear and re-arms
  `manual_ready`. A car change during the call keeps its force-first rule.

## Log lines to check

- `vise-manuals: exact gearbox 0x... (C10 0x... + 0x10) from the player's vehicle 0x...`
  — exact link succeeded.
- `vise-manuals: manual mode` / `vise-manuals: automatic mode (pass-through)`
  — mode changes.
- `vise-manuals: exact fail veh=... ecs=... handling=... gearbox=... ...`
  — pointer chain or validation failed (throttled once per second).

## Still open / next

- Adding more gear info to the HUD later if wanted.
- Luau test suites exist in `tests/luau/` but need the standalone `luau` CLI
  (not installed on the build machine). Native checks currently: 382.
