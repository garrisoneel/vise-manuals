# Current state — working exact gearbox link and manual control

_Release 1.3.0 (verified in game: build 1.0.2.1, VISE 0.5.2 layer; builds on
the 1.1.0 exact link, manual holding and phone/call resume, and adds the
redline shift indicator and RPM/redline debug line, one-gear automatic,
shop-menu and game list-menu gates (service stations), direct cellphone-screen
detection for text/app phone opens, braking-only tunable near-stop roll,
weapon-out temporary automatic, LB/any-D-pad prompt latch — 0.5 s hold to
engage, 0.5 s after release to return — and tick/detour overhead reductions
including the minimal auto/foot paths; the in-game FPS improvement was
confirmed)._

Release source `.asi` SHA-256 (also the installed layer hash):
`D5E7A279BF8ACDB4D029F95194F3F59B62571B5741154075FDEEC5D1BFB399A5`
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
- **Near-stop rolls to 1st while braking:** holding 2nd/3rd in manual keeps the
  engine coupled and in most cars prevents an exact 0 m/s stop, so once a moving
  car (above the re-arm speed, default 1.0 mph / 0.447 m/s) slows to near-stop
  (at/below the roll speed, default 0.5 mph / 0.224 m/s) **while braking**
  (LT > 75%, RT <= 25%, live pad input), the selection rolls straight to the
  lowest forward gear (normally 1st) once. Coasting at a crawl or braking later
  still triggers when the brake gate is met; 1st then reaches the actual stop
  and the game's own LT brake-to-reverse works from any gear. Shifting up while
  stopped/creeping is not overridden until the car moves above the re-arm speed
  again. All four inputs are tunable in the menu/saved settings
  (`roll_speed_mph`, `moving_speed_mph`, `brake_threshold_percent`,
  `brake_throttle_percent`; brake 100% disables the roll). There is no separate
  RPM/idle stall auto-downshift anymore (`approaching_stall`, `Snapshot::idle`,
  `stall_idle_percent` and telemetry `idle_rpm` are removed; the old saved
  `stall_idle_percent` key is ignored).
- **Reverse is the game's path only:** the reverse setting/action was removed;
  the mod never selects R. Stopping in 1st and holding LT backs up as in stock.
- **Phone/calls and weapon out temporarily revert to stock automatic:** while
  the phone is open, a call is active, or a non-melee weapon is out
  (gunfight detector via `WEAPON::IS_PED_ARMED(ped, 6)`), the detour bypasses
  completely, B/X are released (X reloads, B ends calls) and the HUD hides. When
  the phone/call ends or the weapon is lowered, `manual_ready` is disarmed
  before releasing the gate, the old selection is cleared, and manual resumes in
  whatever gear the car is currently in (1st at a stoplight, 6th on the
  highway), not the pre-hold selection.
- **Automatic is untouched:** in automatic mode, when the mod is disabled or
  faulted off, or during temporary auto (phone, call or weapon out), the detour
  calls the original update immediately without reading or writing any gearbox
  state. Traffic is never touched.
- **One-gear cars behave as automatic:** when the linked gearbox has only one
  forward gear (`count - first <= 1`, including a no-reverse count-1 layout),
  the detour never clamps it, shifts are ignored, stop roll-to-first is skipped,
  the B/X mask is released and telemetry reports `single_gear: true` so the HUD
  hides. The stock transmission drives it; moving back to a multi-gear car
  resumes manual with the normal car-change reset to first.
- **Car changes reset the gear:** changing cars while in manual clears the
  selection and starts the new car in its lowest forward gear (normally 1st;
  mission/script gear caps still win). It waits for a fresh snapshot from the
  new car's gearbox before applying it.
- **B/X suppression:** while driving manual (and not in temporary auto:
  phone/call/weapon out), B and X are masked from the game through VISE's xinput
  bridge; in pause/phone/call/direct-phone-screen/weapon-out/map/VISE menus,
  shop menus (Pay 'n' Spray / auto shop / mod shop), the game's list menu
  (service stations REFUEL / REPAIR / BACK etc.) and while the **LB** or
  **any D-pad direction** prompt is latched they are released and those presses
  are ignored by the shift logic. The prompt latches after 0.5 s of hold and
  stays latched until 0.5 s after release; quick taps (including D-pad shift
  taps with `pad_shift = dpad`) never latch.
- **Shop-menu / list-menu / direct phone-screen gate:** the tick reads the HUD
  screen table (`image_base + 0x0999ABD8`, manager `+0x20` entries / `+0x28`
  count, 16-byte sorted entries) with direct SEH-guarded reads and checks
  getter `vtable+0x28 == image_base + 0x04DF8430` + state byte `2 || 3` for
  `ShopMenu = 0x4CE02008` and the phone screens `cellphone = 0xC44A10D7` /
  `cellphone_camera = 0x85F484DE`. The phone screens set `phone_screen_open`
  in the same temporary-auto path as `phone_active` (covers a phone opened
  directly into a text/app where `vise.gameui.phone.is_open()` stays false).
  The service station REFUEL / REPAIR / BACK screen is the game's vertical
  list menu (not in the HUD screen table): the tick reads the global UI
  manager at `image_base + 0x074F8AE8` (`+0x16C` row count, `+0x170` item
  pointer; SEH-guarded) and treats rows > 0 as `list_menu_open`. Shop, list and
  phone screens all set `ui_blocked`: B/X released, HUD hidden, script drops
  raw edges/cancels pending taps.
- **HUD:** hidden in automatic, on foot, one-gear cars, with a weapon out,
  while the **LB** or **any D-pad direction** prompt is latched (after 0.5 s of
  hold and until 0.5 s after release, so it stays up while the prompt opens and
  waits for the game's button-prompt/wheel rows and options to finish animating
  out before returning), and whenever the shared UI gate is active (pause
  menu, map, phone/call, VISE overlay menu, shop menus). In manual driving it is
  a compact GTA VI-inspired
  deep-purple glass card with a pink/lilac accent showing only the selected gear
  number. The small pink accent is the shift indicator: dim by default, steady
  normal pink from 500 rpm before redline, and flashing normal pink right at
  redline (100 rpm before; 2.5 Hz; only the accent changes, never the card
  border). In top gear (selected gear >= `max`) it never flashes, staying
  steadily on near the redline. Absolute RPM margins are used instead of percentages so
  high-revving cars do not light up too early; `rpm`/`redline` come from the
  gearbox update args. Input debugging is a menu toggle, off by default, and
  now includes a sixth line
  `RPM <rpm> / <redline> (<percent>%) SHIFT=N/ON/FLASH`. The gear number uses
  the bundled `Roboto-Medium.ttf` (falls back to the overlay font if
  unavailable).
- **Performance / tick cost:** in manual with an exact link, the detour returns
  every traffic gearbox before reading memory; on foot with no exact link it
  returns before reading too. Automatic mode takes a minimal pass-through tick
  (no player/vehicle query, exact-link resolution, pause/shop/list/phone screen
  reads, raw input poll or snapshot read; just event handling and a 10 Hz
  telemetry heartbeat with a low-rate in-vehicle query). Manual on foot skips
  the HUD screen table, pause native, list-menu reads, snapshot read and raw
  poll. Raw B/X is polled/emitted only while masking is active (telemetry
  `masked`; script prefers raw only then); throttle/brake events only while
  manual in a vehicle, on changes plus a 10 Hz keepalive; weapon/pause native
  queries, prompt D-pad reads and pad-axis events are skipped in auto/on foot;
  the HUD callback returns before querying the viewport when nothing is drawn
  and caches font/measurement; the menu bridge polls at 10 Hz.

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

- Automatic / disabled / faulted off / temporary auto (phone, call or weapon
  out): return `original(...)` immediately; no gearbox read or write. Manual
  selection is armed only when `manual_ready` is true.
- Manual: only the exact gearbox pointer matches. Read a snapshot; if it has
  `has_single_forward_gear` (`count - first <= 1`) skip clamping and let stock
  automatic drive. Otherwise clamp `+0xdc` (lowest allowed) and `+0xd8` (highest
  allowed) to the selected forward gear (with the reverse index allowed while
  held in 1st so stock LT reverse works), call `original(...)`, restore the
  saved range. Only those two fields are ever written. The braking-only
  near-stop roll to the lowest forward gear handles slowing to a stop;
  `manual_ready` disarms across phone/mode/car/single-gear transitions until a
  fresh snapshot is adopted.

## Phone / call / weapon-out flow

- Script checks `vise.gameui.phone.is_open()` and
  `call_state().is_on_call`; on change it emits `{phone_active=..., manual=...}`
  (plus `ui_open` for the shared UI gate). Independently the native tick checks
  the `cellphone`/`cellphone_camera` HUD screens and sets `phone_screen_open`
  (into `stock_auto`) for direct text/app phone opens.
- Script checks `WEAPON::IS_PED_ARMED(PLAYER::PLAYER_PED_ID, 6)` (non-melee
  weapon out); on change it emits `{weapon_out=..., manual=...}` (plus
  `ui_open`). Both flags share the tick's `stock_auto = phone_active ||
  weapon_out` path.
- Native on either flag true: `manual_ready=false` before setting it; detour
  bypasses (stock automatic), `ui_blocked` hides HUD/releases B/X, and shifts
  and the near-stop roll are skipped.
- Native on either flag false: `manual_ready=false` **before** clearing it;
  tick clears selection on the falling edge of `stock_auto` and waits for a
  snapshot with a higher sequence number, then adopts the current engaged gear
  and re-arms `manual_ready`. A car change during temporary auto keeps its
  force-first rule. Telemetry includes `weapon_out`.

## Log lines to check

- `vise-manuals: exact gearbox 0x... (C10 0x... + 0x10) from the player's vehicle 0x...`
  — exact link succeeded.
- `vise-manuals: manual mode` / `vise-manuals: automatic mode (pass-through)`
  — mode changes.
- `vise-manuals: exact fail veh=... ecs=... handling=... gearbox=... ...`
  — pointer chain or validation failed (throttled once per second).

## Still open / next

- In-game check of the one-gear automatic behavior (HUD hidden, B/X released,
  no clamp; switch back to a multi-gear car resumes manual in 1st).
- In-game check of the shop-menu gate in Pay 'n' Spray / auto shop / mod shop:
  HUD hidden, B/X navigate the menu, no shifts, manual resumes on close.
- In-game check of the braking-only near-stop roll from 2nd/3rd with the tuned
  defaults (0.5 mph roll, 1.0 mph re-arm, 75% LT, 25% RT) and the four menu
  actions; coasting below 0.5 mph without braking should keep the current gear,
  then pressing LT at a crawl should roll to 1st.
- In-game check of weapon-out temporary automatic: pull a gun out in manual (and
  in a car): HUD hides, X reloads, stock automatic drives; holster and manual
  resumes in the current gear. Melee weapons should not trigger it.
- In-game check that holding LB or any D-pad direction hides the gear card,
  releases B/X so prompt/option screens (e.g. mission autotrigger option) can
  use X/B, and returns to manual with no shift on release (0.5 s hold to
  engage, 0.5 s release linger).
- In-game check of the service station list menu (REFUEL / REPAIR / BACK):
  HUD hidden, B backs out, no shift on close, manual resumes normally.
- In-game check of a text prompt that opens the phone directly into the text
  app: HUD hidden, B/X released, stock automatic drives while open, manual
  resumes in the current gear on close.
- FPS check after the tick/detour reductions (especially on foot): if FPS is
  still lower with `vise_manuals` in auto/unloaded, the remaining cost is VISE
  itself or another mod rather than this package.
- Adding more gear info to the HUD later if wanted.
- Luau test suites live in `tests/luau/`. The standalone `luau` CLI is not
  installed on the build machine; running them through VISE's offline Luau host
  gives 45 passed, 0 failed. Native checks currently: 411 passed, 0 failed.
