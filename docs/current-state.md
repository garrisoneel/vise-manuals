# Current state — working exact gearbox link and manual control

_2.0.0, released 2026-12-28 (builds on release 1.3.0: verified in game, build
1.0.2.1, VISE 0.5.2 layer). 2.0.0 adds the full round HUD gauge
(analog tachometer, digital MPH, centre gear, MANUAL/AUTO label, fuel level,
engine condition), the three-way `hud_style` setting (default `full`),
VISE-native fuel/engine-health sampling, and the post-branch fixes: the
restored compact-card shift light (1.3.0 behavior), S1–S7, the pause/out-of-play
HUD gate and the phone/input-gate hardening. The package is installed into the
Cheese Launcher LARP More Better layer
(`%LOCALAPPDATA%\cheese-launcher\layers\larp-more-better\bin\packages\vise_manuals`)
as of 2026-12-28. That layer had been running the 1.3.0 package (all six files
matched `dist\package` 1.3.0); the old install is backed up under
`...\larp-more-better\settings-backup\vise_manuals-1.3.0-20261228-155917`._

Installed layer `.asi` SHA-256 (2.0.0, 2026-12-28; release 1.3.0 was
`D5E7A279BF8ACDB4D029F95194F3F59B62571B5741154075FDEEC5D1BFB399A5`):
`2427637FAFD7DC97B4B3B657F8579501D84CB4698B8DB4B8E440EF8AA5A3FAA1`
(installed `main.luau` `1F795CCF...`, `hud.luau` `A39DD3E9...`,
`settings.luau` `DC7D7D05...`, `controls.luau` `AD8B2733...`,
`vise.mod.json` `A25F2873...` version `2.0.0`; the `.asi` hash changes
whenever the native plugin is rebuilt). `hud.luau` was hot-reloaded into the
running layer on 2026-12-28 after restoring the compact-card shift light
(package watcher, no restart; `vise.log` showed `vise-manuals: ready
(manual)`); the layer package matched the repo package again afterwards.
Saved player settings in
`bin\scripts\.data\vise_manuals.json` were left untouched (still version 2
with `hud: true` and `start_manual: true`; the 2.0 script migrates them in
memory to `hud_style = "full"`).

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
  new car's gearbox before applying it. Switching automatic → manual is not a
  car change: the first manual in-vehicle tick adopts the gear the car is in
  right now (1st if the box is in reverse), even though the exact link is only
  resolved on that tick. Leaving the car on foot forgets the remembered car
  (`last_car_exact = 0`), so getting back into the same car in manual starts in
  its lowest forward gear instead of the gear it was left in (e.g. 5th).
- **B/X suppression:** while driving manual with `pad_shift = b_x` (the
  default) and not in temporary auto (phone/call/weapon out), B and X are
  masked from the game through VISE's xinput bridge; with `pad_shift = dpad` or
  `none` they stay with the game (not masked) and the B+X mode combo works
  through the normal pad API in every mapping. In
  pause/phone/call/direct-phone-screen/weapon-out/map/VISE menus,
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
- **Pause / out-of-play gate:** `game_paused_now()` is true when
  `MISC::_GET_PAUSE_STATE_FLAGS` is true, or any game out-of-play flag is
  non-zero (front end `0x09848C01`, user pause `0x0ABBE2E0`, menu pause
  `0x0ABBE2E1`, system pause `0x07446278`, extra pause `0x07453ED0`, modal
  `[0x09E24DF8]+0x14`; VISE RE reference 8.3), or the `PauseMenu`
  (`0x01C46AD2`) / `QuickSelect` (`0x2C790E9C`) HUD screens pass the game's
  visibility rule (`0x052295A0`: state 2, reserved `+0x38 == 0`,
  `(vis & 2) || !(vis & 1)`). It runs every tick in the manual path and in the
  automatic full-gauge path (telemetry flushes immediately on a `ui_blocked`
  change), and the script runs its pause-only native query every tick while the
  HUD is watched. The phone/shop/list screens keep the relaxed state 2/3 rule.
  Telemetry also reports `phone_active` (VISE phone flag) and `phone_screen`
  (native cellphone/camera screen) so a stuck phone gate can be diagnosed.
- **HUD styles (`hud_style`, default `full`):**
  - **`full` — round full gauge.** Drawn in Luau with `vise.ui` primitives
    (`Hud.draw_cluster` in `hud.luau`, no natives on the render thread), look
    inspired by Villain-GH/victory-mods' speedometer dial, in a muted GTA
    VI-leaning palette (sage, sand, soft coral, warm whites). Shows an open ring
    arc (135° start, 270° sweep) with a redline band derived from the live
    redline, 1000-rpm numbered ticks with 4 minor ticks per step (labels centred
    with one cached digit width), a soft-white needle at live `rpm/redline`, a
    sage centre gear disc/ring (soft coral when `refused`), one **MANUAL** (lit
    sand) / **AUTO** (dim) label at a fixed slot left of the gear with `MPH` on
    the right, digital MPH (`speed` m/s × 2.23693629) in fixed tabular digit
    slots centred on the dial (leading zeros dim only their own slot; digits
    never shift), and curved **FUEL** / **ENGINE** condition bars on the left
    with semitransparent rounded **FUEL** / **ENGINE** chips under the dial
    (fixed widths, right-aligned percentages, `--` when unknown) so nothing
    overlaps. Anchored to `hud_corner`, scales with viewport height
    (`viewport_h/1080`, clamped 0.5..2.0).
  - **`indicator` — compact gear card.** The pre-2.0 GTA VI-inspired
    deep-purple glass card with the selected gear number and the restored 1.3.0
    shift-light accent: dim by default, steady normal pink from 500 rpm before
    redline (`Hud.near_redline`), flashing 0.2 s on / 0.2 s off (2.5 Hz)
    within 100 rpm of the redline (`Hud.redline_flash` + `Hud.shift_light_on`
    with the draw clock), steady in the top gear (`Hud.in_top_gear`); the
    border and gear number never blink, and a refused shift (an upshift at the
    top allowed gear) turns accent/border/gear muted red. Shown only in manual
    in a car; hidden in automatic, on foot, in one-gear cars and with
    `ui_blocked`. Its text measurement is cached only after `measure_text`
    returns a real size (the first-frame estimate is used for that frame alone
    and never stored).
  - **`off` — no HUD.**
  - Both styles hide on foot, with a weapon out, while **LB** or **any D-pad
    direction** is latched (0.5 s hold, 0.5 s after release), and whenever the
    shared UI gate is active (pause, map, phone/call/direct phone screens, VISE
    overlay menu, shop/list menus, prompt latch). The full gauge is shown in
    any vehicle, manual or automatic, and in one-gear cars.
  - **Full-gauge data:** RPM/redline and the automatic gear come from the
    existing gearbox snapshot; in automatic with `hud_style = "full"` the tick
    resolves the player's exact gearbox link and the detour publishes a
    read-only snapshot of that exact gearbox once per update (no clamp, no
    write; traffic still returns before any read; disabled/faulted/phone/weapon
    still read nothing). Fuel is sampled at 4 Hz through VISE's verified
    `VEHICLE::_GET_VEHICLE_PETROL_CAPACITY_AND_LEVEL` (`0x9D3825FF88C2ACF0`,
    out-floats capacity/level → level/capacity clamped 0..1) and engine
    condition through `VEHICLE::GET_VEHICLE_ENGINE_HEALTH`
    (`0xBC4DDF7E6F240053`, normalized 0..1 in GTA VI), exposed as telemetry
    `fuel` and `engine_health` (-1 = unknown). Telemetry is emitted at ~30 Hz
    in a vehicle while `full` is active (10 Hz otherwise).
  - The full gauge's auto-mode tick also runs the UI gates (pause/phone-screen/
    shop/list-menu/VISE menu) and the script runs its prompt/phone/weapon/pause
    checks in a vehicle while the full gauge is on, so the gauge hides behind
    the same gates as the compact card. In automatic full mode the heavier
    checks are throttled: exact-link refresh 4 Hz (immediate on entering/
    leaving), plugin screen/pause reads 10 Hz, script phone/weapon/pause native
    queries 10 Hz (prompt latch still every tick; manual unchanged).
  - No shift light on the full gauge: its pink pill is removed and the
    tachometer shows the revs. The compact card's 1.3.0 shift light
    (`near_redline`, `redline_flash`, `shift_light_on`, `in_top_gear`) is
    restored (see the `indicator` bullet). Input debugging is a menu
    toggle, off by default, with a sixth line
    `RPM <rpm> / <redline> (<percent>%)`. Both styles use the bundled
    `Roboto-Medium.ttf` (falls back to the overlay font if unavailable).
  - **HUD performance/caching:** `cluster_measure`-style caches never store the
    0,0 measurements returned while VISE builds a new font (the first HUD frame
    waits without text); after warm-up there are no `measure_text`/`load_font`
    calls per frame. Static dial/bar geometry, layout, scale, fonts, digit-slot
    width and chip metrics are cached; speed/percent values use fixed tabular
    slots and a 0..100 string cache; ring/redline/bar segment counts are
    28/6/12 (draw calls roughly 222 → 151 and line calls ~195 → 117 vs the
    first 2.0 build in the offline benchmark).
- **Performance / tick cost:** in manual with an exact link, the detour returns
  every traffic gearbox before reading memory; on foot with no exact link it
  returns before reading too. With `hud_style = "indicator"` or `"off"`,
  automatic mode takes a minimal pass-through tick (no player/vehicle query,
  exact-link resolution, pause/shop/list/phone screen reads, raw input poll or
  snapshot read; just event handling and a 10 Hz telemetry heartbeat with a
  low-rate in-vehicle query — plus one exact-link lookup after **Re-identify
  car**, and only then). With `hud_style = "full"`, automatic while in a
  vehicle additionally runs the per-tick player/speed query, read-only snapshot
  read and cheap UI flags, a 4 Hz exact-link refresh, 10 Hz screen/pause checks,
  4 Hz fuel/health sampling and ~30 Hz telemetry; on foot it still only runs the
  10 Hz heartbeat. Manual on foot skips the HUD screen table, pause native,
  list-menu reads, snapshot read and raw poll. Raw B/X is polled/emitted only
  while masking is active (telemetry `masked`; script prefers raw only then);
  throttle/brake events only while manual in a vehicle, on changes plus a 10 Hz
  keepalive; weapon/pause native queries, prompt D-pad reads and pad-axis events
  are skipped in auto/on foot unless the full gauge is showing in a vehicle
  (where the phone/weapon/pause queries are 10 Hz); the HUD callback returns
  before querying the viewport when nothing is drawn and caches its font,
  measurements, geometry and metrics; the menu bridge polls at 10 Hz.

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
  fresh snapshot is adopted. Manual entry (automatic → manual) adopts the gear
  in the box (`manual_entry_adopt` keeps the first linked gearbox from being
  treated as a new car); a gearbox change while already in manual forces the
  lowest forward gear. `forget_car` also clears the exact link and re-runs the
  pointer chain.

## Phone / call / weapon-out flow

- Script checks `vise.gameui.phone.is_open()` and
  `call_state().is_on_call`; on change it emits `{phone_active=..., manual=...}`
  (plus `ui_open` for the shared UI gate). Independently the native tick checks
  the `cellphone`/`cellphone_camera` HUD screens and sets `phone_screen_open`
  (into `stock_auto`) for direct text/app phone opens.
- Script checks `WEAPON::IS_PED_ARMED(PLAYER::PLAYER_PED_ID, 6)` (non-melee
  weapon out); on change it emits `{weapon_out=..., manual=...}` (plus
  `ui_open`). Both flags share the tick's `stock_auto = phone_active ||
  phone_screen_open || weapon_out` path.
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

- **2.0 full gauge in-game verification (2026-12-28 build with S1–S7, pause
  HUD and phone-gate fixes installed; first run from 1.3.0 settings):** confirm the round
  gauge rendering matches the muted dial design (arc/ticks/labels, redline
  band, needle, centre gear ring, one MANUAL/AUTO slot, fixed-slot digital MPH
  with dimmed leading zeros, curved fuel/engine bars and non-overlapping
  semitransparent chips, resolution scaling and all four corners), and compare
  FPS before/after this feedback build. Confirm `fuel` (`VEHICLE::_GET_VEHICLE_PETROL_CAPACITY_AND_LEVEL`)
  and `engine_health` (`VEHICLE::GET_VEHICLE_ENGINE_HEALTH`) read plausible
  0..100% values on gas and electric/damaged cars (and `--` when unavailable).
  Confirm live RPM/gear in automatic with the full gauge does not alter shifting
  or traffic (`writes=0`, no clamp) and that the gauge hides behind pause/map/
  phone/call/weapon/shop/service-station/VISE menus and the LB/D-pad prompt
  latch in automatic as well as manual. Confirm the **HUD: ...** menu cycle and
  old-settings migration (`hud: false` → off).
- In-game check of the one-gear automatic behavior (compact indicator hidden,
  B/X released, no clamp; full gauge still shows speed/fuel/engine/gear; switch
  back to a multi-gear car resumes manual in 1st).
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
- In-game check of pause detection: open the pause menu (Esc / Start), the map,
  PauseMenu sub-menus and the quick-select wheel in manual and in automatic
  with the full gauge — the HUD hides on the first frame and returns on close;
  check with `VISE_MANUALS_LOG=1` / input debug that `ui_blocked` is true while
  paused. If the phone gate ever sticks, telemetry `phone_active` vs
  `phone_screen` shows which half is stuck; keyboard `M` should always toggle
  the requested mode (it engages once the gate clears).
- In-game check of the S1–S7 fixes once rebuilt: (S1) drive in automatic in
  5th/6th and press B+X / M — manual starts in that gear, not 1st; a car change
  while in manual still starts in 1st, and switching to manual on foot then
  entering a car starts in 1st. (S2) **Re-identify car** in automatic
  (full/indicator/off) and in manual logs `exact gearbox cleared (re-identify
  car)` then `exact gearbox 0x...` again, keeps the current gear and
  `identified` stays true. (S3) the compact gear card's first gear number is
  centred from its first frame. (Shift light) on the compact gear card the pink
  accent is dim below the redline margin, steady from 500 rpm before the
  redline, flashes 0.2 s on / 0.2 s off within 100 rpm of the redline, and is
  steady in the top gear; the border and gear number never blink. (S5)
  `pad_shift = dpad`/`none` leaves B/X to
  the game (no masking; `masked: false`) and B+X still toggles mode. (S6)
  `VISE_MANUALS_LOG=1` prints the once-a-second `car=… mode=auto …` summary in
  automatic and on foot too.
- FPS check after the tick/detour reductions (especially on foot): if FPS is
  still lower with `vise_manuals` in auto/unloaded, the remaining cost is VISE
  itself or another mod rather than this package.
- Luau test suites live in `tests/luau/` (run with `luau run_all.luau` or VISE's
  offline Luau host): 64 passed, 0 failed. Native checks currently: 411 passed,
  0 failed.
