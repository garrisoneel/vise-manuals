# Changelog

## 2.0.0 — 2026-12-28

### Fixes since the 2.0 branch

- **Compact gear indicator: 1.3.0 shift light restored.** The 2.0 HUD rewrite
  flattened the compact card's pink accent to a constant color. The accent is
  the shift indicator light again: dim by default, steady normal pink from
  500 rpm before redline, flashing 0.2 s on / 0.2 s off (2.5 Hz) within
  100 rpm of redline, steady in the top gear; the border and gear number never
  blink, and a refused shift still turns the card muted red. `Hud.near_redline`,
  `Hud.redline_flash`, `Hud.shift_light_on`, `Hud.in_top_gear` and the
  `SHIFT_LIGHT_*` constants are back with the 1.3.0 tests. The full gauge is
  unchanged (tachometer + redline band, no pill).
- **Automatic → manual in a moving car adopts the current gear.** The freshly
  linked gearbox was treated as a "new car" on the first manual tick, so
  switching to manual while driving forced 1st. Manual entry now adopts the
  gear in the box (lowest forward when in reverse); only a car change while
  already in manual forces the lowest forward gear, and switching to manual on
  foot clears the adopt flag so the next car still starts in 1st. This also
  fixes the "leave a car and get back in" bug: leaving in manual used to keep
  the old car's gearbox pointer as the remembered car, so re-entering the same
  car skipped the new-car rule and re-adopted the gear it was left in (e.g.
  5th). Leaving the car now clears the remembered car (`last_car_exact = 0` on
  foot), so re-entering the same car counts as a new car and starts in its
  lowest forward gear.
- **Re-identify car actually re-identifies the car.** `forget_car` now clears
  the exact vehicle → gearbox link (vehicle handles, `exact_gearbox`, published
  snapshot id) as well as the candidate/finder, so the pointer chain runs
  again; the minimal automatic path (indicator/off) does one lookup on its next
  heartbeat. The selection is cleared and the current gear is adopted, not 1st.
- **Compact gear card no longer caches a bogus first-frame measurement.**
  `measure()` kept the `#text * 10, 18` estimate when `measure_text` returned
  0,0 on the first frame (fonts are built after the HUD callback), leaving the
  number off-centre until the gear text changed; the estimate is now used for
  that frame only and never cached.
- **Refused-shift cleanup.** `ShiftOutcome::RefusedLimit` was unreachable (a
  downshift above the lowest forward gear always lands inside the allowed
  range and is always accepted), so it is removed; the only refusal is
  `RefusedTop` (`reason: "top"`, an upshift at the top allowed gear). Docs, HUD
  comments and the HUD test name now say refused shift/upshift instead of
  "refused downshift".
- **`pad_shift = dpad` / `none` leave B/X to the game.** The plugin only masks
  B/X from the game when the pad mapping is `b_x` (new `pad_shift` field in the
  settings payload and `pad_shift_bx` flag, default true for older scripts);
  previously B/X were masked in every mapping. The B+X mode combo now works in
  every mapping, including `none` (the early return before the combo check is
  gone). Changing the mapping in the menu sends settings immediately.
- **`VISE_MANUALS_LOG=1` summary prints on every path.** The once-a-second
  `car=… gear=… mode=… writes=…` line sat at the end of the manual in-vehicle
  tick only, so automatic, full-gauge automatic and on-foot ticks never printed
  it (the dry-run flow never switches to manual).
- **Native plugin reports version 2.0.0** to VISE (was 0.1.2 since 1.0.0);
  `native/CMakeLists.txt` project version is 2.0.0 too.
- **Pause HUD: pause is detected on every pause path, every tick.** The
  undocumented `MISC::_GET_PAUSE_STATE_FLAGS` native alone missed some pause
  paths (and was only polled at 10 Hz in automatic full-gauge, with no
  telemetry flush on a `ui_blocked` change), so the gauge could stay on screen
  for a moment or through a pause on some setups. `game_paused_now()` now
  combines that native with the game's out-of-play flags (front end, user/menu/
  system/extra pause, modal/alert) and the `PauseMenu` / `QuickSelect` HUD
  screens checked with the game's own visibility rule; it runs every tick in
  the manual and automatic full-gauge paths, telemetry flushes at once on a
  `ui_blocked` change, and the script's pause-only query runs every tick while
  the HUD is watched (phone/weapon queries remain 10 Hz in automatic).
- **Phone/input gate hardening and diagnostics.** The keyboard `M` mode toggle
  now stays live while the script's input gate is closed (phone, pause,
  prompt), so a manual request made during the phone-closing tail is applied
  as soon as the gate clears instead of being silently dropped. Telemetry now
  carries `phone_active` (VISE phone flag) and `phone_screen` (native
  cellphone/camera screen) so a stuck phone gate can be told apart.
- **Docs:** README release install command uses `--install <runner>` (not
  `<runner>\bin`); Luau suites are 65 tests; minor-tick wording and MPH dimming
  text corrected; `pad_shift` added to the payload/settings tables; pause
  detection and the new telemetry fields documented.

### 2.0 feature work

- **Full round HUD gauge (`hud_style = "full"`, new default).** A VISE-native
  Luau drawing in `hud.luau` (`Hud.draw_cluster`) with the round dial look of
  Villain-GH/victory-mods' speedometer reference: open arc ring with a redline
  band derived from the live redline, numbered thousand-RPM ticks with minor
  ticks, a thin needle, a centre gear disc (muted sage green, soft coral when a
  shift is refused, i.e. an upshift at the top allowed gear), one **MANUAL**
  (lit sand) / **AUTO** (dim) mode label
  at a fixed slot left of the gear, **MPH** on the right, a large digital
  three-digit MPH readout in fixed digit slots with dimmed leading zeros
  superimposed on the dial, and curved **FUEL** and **ENGINE** condition bars
  in a muted GTA VI-leaning palette with semitransparent rounded **FUEL** /
  **ENGINE** background chips under the dial (fixed widths, so values never
  overlap or move the chips). The gauge is anchored to `hud_corner`, scales
  with viewport height, and is visible in any vehicle (manual or automatic,
  including one-gear cars). Unknown fuel/engine values show `--`.
- **Full-gauge shift pill removed.** The full gauge's pink shift pill is gone;
  the tachometer's needle and redline band show the revs directly. (The compact
  indicator card's 1.3.0 near-redline shift light was also dropped on the 2.0
  branch and was restored before release — see "Fixes since the 2.0 branch"
  above; the card still turns coral-red on a refused shift, an upshift at the
  top allowed gear.) The input-debug sixth line is now `RPM x / y (zz%)`.
- **HUD feedback fixes and performance work.** Fixed the first-frame
  `measure_text` zero-cache bug (fonts are built after the HUD callback, so
  zero widths were cached forever and wider cache clears caused measure bursts),
  added fixed digit-slot MPH rendering, non-overlapping fixed-width chip
  layout, one fixed MANUAL/AUTO slot, and cached dial geometry/metrics/static
  strings (no per-frame `measure_text`, `load_font`, trig, or per-frame table
  allocation in steady state). Reduced per-frame draw calls (about 222 → 151
  in the Lua-level benchmark; line calls about 195 → 117) by trimming arc/bar
  segments and removing the shift pill. Full-gauge telemetry now emits at
  ~30 Hz in a vehicle instead of every tick, fuel/engine health stays 4 Hz, and
  automatic full-gauge link/UI checks are throttled (4 Hz link, 10 Hz HUD
  screen checks, pause every tick; the script's automatic-mode phone/weapon
  native queries are 10 Hz, pause and prompt latch every tick) while manual
  mode and indicator/off keep the existing paths.
- **HUD style setting replaces the `hud` toggle.** `hud_style` is `full`,
  `indicator` (the compact gear card, manual-only, with the 1.3.0 shift-light
  accent) or `off`; the VISE menu action **HUD: ...** cycles
  `Full gauge -> Gear indicator -> Off`.
  Saved settings from version < 3 migrate: old `hud: false` becomes
  `"off"`; `hud: true`/missing follows the new `"full"` default. `hud_corner`
  still controls the corner for both styles.
- **Fuel and engine condition from VISE's verified natives.** The native tick
  samples `VEHICLE::_GET_VEHICLE_PETROL_CAPACITY_AND_LEVEL`
  (`0x9D3825FF88C2ACF0`, capacity/level out-floats summed across fuel tanks)
  and `VEHICLE::GET_VEHICLE_ENGINE_HEALTH` (`0xBC4DDF7E6F240053`, normalized
  0..1 in GTA VI) at 4 Hz while the full gauge is active and the player is in
  a vehicle, publishing `fuel` and `engine_health` (-1 = unknown) in telemetry.
- **Live full gauge in automatic without touching the stock transmission.**
  When `hud_style` is `"full"` and the player is in a vehicle in automatic, the
  detour reads a read-only snapshot of the player's exact linked gearbox (so
  the tachometer, redline and engaged gear are live) and still returns the
  original update untouched — no clamping, no writes, traffic never read. The
  auto tick runs the same UI gate there (pause, phone screens, weapon out,
  shop/list menus, VISE menu), with the pause test every tick and the heavier
  screen/list reads throttled to 10 Hz (cheap flags still every tick); the
  script runs the pause query and prompt latch every tick and throttles its
  automatic-mode phone/weapon native queries to 10 Hz. Full-gauge telemetry
  emits at ~30 Hz in a vehicle (10 Hz on foot) so needle and MPH stay smooth
  without a 60 Hz event stream. Indicator/off keep the 1.2/1.3 minimal
  pass-through path, and disabled/faulted/temporary-auto detours still read
  nothing.
- **Tests/docs.** Luau pure suites are 65 tests (HUD style/migration, full
  gauge data helpers, layout, fixed MPH digit slots, chip layout/backgrounds,
  single mode-label slot, font-readiness/caching, draw-call bounds, compact-card
  shift light, pad mapping and payload); native host checks remain 411 passed,
  0 failed. README, PROTOCOL, SPEC,
  docs/current-state, docs/how-it-works, docs/testing updated; credits note the
  visual inspiration from Villain-GH/victory-mods (independent implementation,
  no code copied).

## 1.3.0

- **Redline shift light and RPM debug line.** Telemetry already carried `rpm`
  and `redline` from the gearbox update (`engine_speed` stack arg and `top`
  `xmm3`, converted rad/s → rpm). The HUD's small pink accent is now the shift
  indicator: dim by default, steadily normal pink from 500 rpm before redline
  (`SHIFT_LIGHT_ON_RPM = 500`), then flashing normal pink right at redline
  (`SHIFT_LIGHT_FLASH_RPM = 100`, about 1%) at 2.5 Hz (0.2 s on/off); in the top
  gear it stays steadily on instead of flashing. Absolute RPM margins avoid the
  10%-of-redline problem on high-revving cars. Only the accent changes; the card
  border never flashes. The input-debug strip now
  shows `RPM <rpm> / <redline> (<percent>%) SHIFT=N/ON/FLASH` as a sixth line
  and the debug box is slightly taller.

## 1.2.1

- **Further idle/auto/foot tick trimming.** Automatic-mode ticks now take a
  minimal pass-through path: no player/vehicle query every tick, no exact
  gearbox resolution, no pause/shop/list/phone screen reads, no raw XInput
  poll and no snapshot read; only pending mode/forget handling, input
  unmasking, and a 10 Hz telemetry heartbeat (with a low-rate in-vehicle query
  at heartbeat time) run. Manual on foot skips the HUD screen table, pause
  native, list-menu reads, snapshot read and raw poll too. Raw B/X polling and
  events now run only while the plugin is actually masking B/X (telemetry has a
  `masked` flag the script uses to decide whether to prefer raw input over the
  normal pad API). The script skips phone/weapon/pause native queries, prompt
  pad reads and pad-axis events in automatic mode, and only reads pad axes
  while manual in a vehicle.
- **Game list menu (service stations etc.) and direct phone screens join the
  UI gate.** The service station REFUEL / REPAIR / BACK screen is the game's
  vertical list menu, not a HUD-screen-table entry. The tick reads the global
  UI manager (`image_base + 0x074F8AE8`, list row count at `+0x16c` and item
  array pointer at `+0x170`, all SEH-guarded); while it has rows the list menu
  is open, so `ui_blocked` releases B/X (B backs out) and hides the HUD. The
  phone HUD screens (`cellphone = 0xC44A10D7`, `cellphone_camera = 0x85F484DE`)
  are now read from the HUD screen table (state byte 2 or 3 after the getter
  check) and treated as `phone_screen_open`: a phone opened directly into an
  app/text prompt (without VISE's phone-home object, so `phone.is_open()` is
  false) bypasses manual to stock automatic, releases B/X, hides the HUD and
  resumes in the current gear on close. `ShopMenu` now uses the same game
  state-byte check (`+0x3A == 2 || 3`); the old extra visibility-bits/word
  check is gone.
- **Prompt/HUD timing clarified.** Holding LB or any D-pad direction now latches
  the prompt only after **0.5 s** of hold (quick taps, including D-pad shift
  taps, leave the HUD and B/X alone), and the latched state stays active until
  the button has been **released for 0.5 s** (re-pressing keeps it active). Both
  the gear-card hide and the B/X prompt gate follow that latch, so the card
  stays up while the prompt is first opening and does not return until the
  game's prompt/wheel rows have finished animating out.

## 1.2.0

- **Tick/detour overhead reduced (FPS work).** The gearbox detour no longer
  reads traffic gearboxes in manual mode when the exact player link is known
  (non-player pointers return before any snapshot read), and on foot with no
  exact link it returns without reading gearbox memory at all. The native tick
  skips the pause native and shop-menu screen check on foot, and reads the HUD
  screen table with direct SEH-guarded reads instead of per-pointer
  `VirtualQuery` calls. Raw B/X events are emitted only on state changes rather
  than every tick; the script sends throttle/brake only in a vehicle, on trigger
  changes or a 10 Hz keepalive (previously 60 Hz everywhere); weapon-out/pause
  native queries are skipped on foot; telemetry flushes immediately when
  `in_vehicle` changes; the HUD callback exits before querying the viewport when
  nothing is drawn and caches the font/measurement; the menu bridge polls at
  10 Hz.
- **Near-stop roll to 1st is braking-only and tunable; stall auto-downshift is
  removed.** Holding 2nd/3rd keeps the engine coupled and in most cars prevents
  an exact 0 m/s stop, so the roll remains the way to reach a stop and the stock
  LT reverse. It now requires the brake condition (`vm::braking_for_roll`: live
  pad input, `brake > brake_threshold_percent`, `throttle <=
  brake_throttle_percent`) and fires only when a car that was moving above the
  re-arm speed slows to at/below the roll speed. Defaults follow the tuned
  values: `roll_speed_mph = 0.5`, `moving_speed_mph = 1.0`,
  `brake_threshold_percent = 75` (100 disables the roll) and
  `brake_throttle_percent = 25`. The four values are cycling actions in the
  VISE menu (`Near-stop roll`, `Re-arm above`, `Roll brake`,
  `Roll max throttle`) and live atomics in the plugin. The RPM/idle stall
  downshift experiment (`approaching_stall`, `Snapshot::idle`,
  `stall_idle_percent`, telemetry `idle_rpm`) is deleted; an old
  `stall_idle_percent` saved key is ignored.
- **Weapon out temporarily defaults to automatic (gunfight detector).** The
  script checks `WEAPON::IS_PED_ARMED(playerPed, 6)` (guns/explosives, not
  melee) each tick and emits `weapon_out`. While a non-melee weapon is out the
  detour bypasses to stock automatic, B/X are released (X reloads again), the
  HUD hides, and shifts/roll are ignored. Lowering the weapon disarms
  `manual_ready`, waits for a fresh snapshot and resumes manual in the car's
  current gear, exactly like the phone flow. Telemetry reports `weapon_out`.
- **HUD hides and B/X are released while holding LB or any D-pad direction.**
  The LB wheel and D-pad prompt rows/options share the bottom corner and use
  B/X. `input_debug.prompt_held` (from `vise.input.pad_is_down` for LB or any
  D-pad direction) hides the gear card at once, and the hold enters the
  script's `ui_open` prompt gate: raw B/X edges are dropped, pending taps are
  cancelled, and the native `ui_blocked` gate releases the B/X mask so options
  can be selected. The card hide lingers for 0.5 s after release so it does not
  pop back in before the game's slow prompt/wheel close animation finishes
  (the B/X input gate still releases with the button). With `pad_shift = dpad`,
  a direction must be held past 0.25 s before it blocks so quick D-pad taps
  still shift; releasing the prompt never causes a shift.
- **Shop menus participate in the UI gate (Pay 'n' Spray / auto shop / mod
  shop).** The native tick reads the game's HUD screen table
  (`image_base + 0x0999ABD8` -> manager -> sorted 16-byte entries) and checks
  the `ShopMenu` screen (`0x4CE02008`) with the same state/getter/visibility
  rules the game uses (`vtable+0x28 == image_base+0x04DF8430`, state `+0x3A ==
  2`, `+0x38 == 0`, visibility `+0x34`: `(vis & 2) || !(vis & 1)`), all under
  the SEH guard. A visible `ShopMenu` sets `ui_blocked`, releasing
  B/X back to the game, hiding the HUD and flushing telemetry. The Luau script
  also treats telemetry `ui_blocked` as input-blocking (dropping raw B/X edges
  and cancelling pending taps) without feeding it back into `ui_open`.
- **One-gear vehicles now run as automatic.** `vm::has_single_forward_gear`
  detects a gearbox with only one forward gear (`count - first <= 1`, including
  a no-reverse count-1 layout). The exact link still recognises the player's car
  so the plugin can switch behavior, but it never clamps the gearbox, ignores
  shifts, skips stop roll-to-first, hides the HUD (`single_gear` in telemetry)
  and releases B/X back to the game. The stock transmission drives it; switching
  back to a multi-gear car resumes manual normally.

## 1.1.0

- **Removed reverse-as-a-gear entirely.** The `reverse` setting, menu action,
  environment variable, protocol key and selector path are gone. Reverse is only
  the game's own path: the mod never selects R, and while held in 1st the lowest
  allowed gear stays at the reverse index so holding LT backs up normally.
- **Complete-stop roll to 1st.** In manual, a car that has been moving
  (`> 0.25 m/s`) and comes to a complete stop (`<= 0.05 m/s`) rolls the selection
  back to its lowest forward gear (normally 1st) once per stop, so the stock LT
  brake-to-reverse works from any gear. Shifting up while stationary is not
  fought until the car moves again.
- **Phone/calls temporarily revert to automatic.** While the phone is open or a
  call is active (`phone.is_open()` or `call_state().is_on_call`), the script
  reports `phone_active`; the detour passes through to the stock automatic
  transmission, B/X are released and the HUD hides. When the phone/call ends,
  `manual_ready` is disarmed before the gate drops, the old selection is
  cleared, and manual resumes in the gear the car is currently in from a fresh
  snapshot (1st at a light, 6th on the highway) instead of the pre-call gear.
- **HUD palette update.** The gear card now uses deep-purple glass with a
  pink/lilac accent, border and soft pink-white gear number taken from the GTA
  VI purple/pink palette.
- `manual_ready` gating: the detour only clamps when the tick has a current,
  initialised manual selection, preventing stale-gear holds during phone,
  mode-switch and car-change transitions.

## 1.0.0

- **Exact player vehicle → gearbox link (working in game).** The plugin now
  resolves the player's vehicle handle (`GET_VEHICLE_PED_IS_USING`) through the
  GUID resolver `0x004372D0` to `CVehicle*`, reads the ECS handle at `+0x9C`,
  calls the `CVehicleECS_C10` handling-component getter RVA `0x5056860`, and
  uses the embedded gearbox at `C10 + 0x10`. Throttle matching is no longer used
  when the exact pointer is available; `CT` telemetry is now the real `xmm1`
  throttle.
- **Gearbox hook ABI fixed (automatic stuck at redline, including traffic).**
  The update takes 14 arguments: `gearbox` in `rcx`, floats in `xmm1`–`xmm3`
  (no `xmm0` argument) and ten stack slots. Earlier shorter declarations dropped
  the shift timer/clutch inputs (rev in place); the later 15-argument signature
  shifted the stack by one slot and forwarded `a7` through `uint8_t`, corrupting
  the shift-timer float. Both are fixed, all ten stack slots are forwarded, and
  automatic (plus disabled/faulted off) now returns the original update
  immediately without reading or writing any gearbox.
- **Changing cars resets to first gear.** In manual, a new car clears the old
  selection and starts from that car's lowest forward gear (mission gear caps
  still win) once a fresh snapshot from its own gearbox arrives.
- **HUD revamp.** GTA VI-inspired dark glass gear card with a warm accent and a
  single centred gear number; hidden in automatic and on foot. The old mode,
  "want" label and rev bar are gone. The HUD also hides through the same UI
  gate as B/X passthrough (pause menu, map, phone, VISE overlay menu), and
  telemetry flushes immediately when that gate changes. Input debug is off by
  default for new and existing saved settings (settings migration), still
  available in the menu. The card uses a bundled Roboto-Medium font asset
  (falls back to the overlay font if unavailable).
- **B/X masking and raw input.** While driving manual (and no blocking UI is
  open), B and X are hidden from the game through VISE's XInput proxy suppress
  mask; the script reads raw B/X through the proxy's raw-state export so
  shifting and the B+X mode combo still work. Pause/phone/map/VISE menus
  release them and their presses do not shift.
- Manual mode never adopts reverse on entry; it starts from the lowest forward
  gear. Reverse is stock again by default (`reverse = stock`), with
  reverse-as-a-gear kept as an opt-in experiment.
- Release tooling: `tools/build-release` now copies `assets/` into the flat
  layout under `scripts/assets/<id>/` and rewrites `"@/assets/..."` string paths
  so the HUD font works in both package and flat shapes.

## 0.1.2

- The gearbox read is guarded: a build whose layout does not match, or a fault
  while reading, turns the mod off for the session instead of taking the game
  down from a physics thread. One warning in `vise.log` says so.

## 0.1.1

- A menu toggle that is not bound (an older VISE menu bridge) can no longer stop
  the script: the state sync is guarded.

## 0.1.0

- First usable build: the gearbox hook, gear selection, over-rev guard, reverse
  as a gear, dry-run mode, settings, tap/hold/combo input, gear display and the
  VISE menu page.
- Package and flat release layouts from one source tree.
