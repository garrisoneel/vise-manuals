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
  immediately; it does not read or write any gearbox state. With the 2.0 full
  gauge active (`hud_style = "full"`) in automatic, the sole read-only
  exception is the player's exact linked gearbox: it is snapshotted so the
  tachometer/gear are live, then the original runs untouched.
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

- reads the gearbox only in manual mode, plus a read-only snapshot of the
  player's exact linked gearbox in automatic while the full gauge is active
  (never clamped or written), and writes only `+0xdc`/`+0xd8` around the
  original call (restoring them afterwards); automatic (without the full
  gauge)/disabled/faulted/phone/weapon-out states return the original call
  immediately without touching gearbox state;
  with an exact link every traffic gearbox returns before any read, and on foot
  (no exact link) the detour returns without reading as well; a linked one-gear
  gearbox
  (`has_single_forward_gear`: `count - first <= 1`) is read/published so the tick
  can recognise it but is never clamped;
- clamps only while `manual_ready` is armed by the tick (initialised current
  selection, not a one-gear car, and no pending fresh-snapshot transition);
- uses only `g_original`, the plugin's atomics and the guarded gearbox read;
- never calls a native, never logs, never builds a string;
- publishes its snapshot through a seqlock (single writer) that the tick reads.

Everything else — native calls (`PLAYER_PED_ID`,
`IS_PED_SITTING_IN_ANY_VEHICLE`, `IS_PED_ON_FOOT`, `GET_ENTITY_SPEED`,
`GET_VEHICLE_PED_IS_USING`, `MISC::_GET_PAUSE_STATE_FLAGS`, and for the 2.0
full gauge at 4 Hz `VEHICLE::_GET_VEHICLE_PETROL_CAPACITY_AND_LEVEL`
(`0x9D3825FF88C2ACF0`) and `VEHICLE::GET_VEHICLE_ENGINE_HEALTH`
(`0xBC4DDF7E6F240053`), both VISE-verified natives), the exact link
resolver/getter (`0x004372D0` / RVA `0x5056860`), logging, telemetry, the event
bus and the `ui_blocked` gate (`paused || ui_open || phone_active ||
phone_screen_open || weapon_out || host.is_menu_open() || shop_menu_open ||
list_menu_open`, where `paused` is `game_paused_now()`: the pause-state native
OR the game's out-of-play flags OR the visible `PauseMenu`/`QuickSelect` HUD
screens, read every tick without calling the game) — happens in the tick, which
VISE runs on the script thread.
When `hud_style` is `"full"`, the automatic in-vehicle tick also runs the player,
speed, exact-link, snapshot and UI-gate work so the gauge is live and hides
behind menus; on foot and with `indicator`/`off` the minimal heartbeat paths are
kept.
Only while in a vehicle, direct SEH-guarded reads check:
- the HUD screen table (`image_base + 0x0999ABD8` manager -> `+0x20` sorted
  16-byte entries / `+0x28` count) for `ShopMenu = 0x4CE02008` and the phone
  screens `cellphone = 0xC44A10D7` / `cellphone_camera = 0x85F484DE`, matching
  getter `vtable+0x28 == image_base + 0x04DF8430` and state byte `2 || 3`;
- the global UI manager (`image_base + 0x074F8AE8`, list row count `+0x16C` and
  item pointer `+0x170`) for the game's vertical list menu (service station
  REFUEL / REPAIR / BACK etc.) so its rows release B/X and hide the HUD.

A `cellphone`/`cellphone_camera` screen sets `phone_screen_open` into the
temporary-auto path, covering phones opened directly into an app/text prompt
where VISE's `phone.is_open()` stays false. None of these checks call the game
and all reads sit under the SEH guard. On foot the tick skips the pause native
and all screen/list-menu reads entirely (mask/HUD are inactive there).

**Why a hook and not a native.** `VEHICLE::_SET_VEHICLE_MAXIMUM_AND_MINIMUM_GEAR`
writes a vehicle ECS component, not the clamp the gearbox update reads, and a
script-thread write races the physics step. The clamp has to hold for exactly the
duration of the update, which the detour gives for free.

**What is deliberately absent.** No clutch, no drive-state write, no torque
trickery: the reference's clutch wrote the gearbox's drive state after the update
to cut torque to the wheels, and that is the single riskiest write in the whole
design. LT stays a brake; reverse is only the game's own path (no reverse
setting or selectable R gear), triggered by the braking-only near-stop roll
moving manual back to 1st. Nothing but the two clamp fields is ever written to
the gearbox.

## The Luau half

- `main.luau` polls VISE's input (`vise.input.pad_*`, which sees `vise-mnk`'s
  virtual pad for keyboard players), prefers raw B/X values from the native
  proxy bridge only while telemetry `masked` is true, turns taps into events,
  keeps the settings in `vise.storage` and draws the display from telemetry.
  To keep the event bus light: raw B/X is polled/emitted by the native tick
  only while B/X are masked and only on state changes; throttle/brake are sent
  only while manual in a vehicle, on trigger changes or a 10 Hz keepalive;
  weapon-out/pause/phone native queries, prompt D-pad reads and pad-axis reads
  are skipped in automatic mode and on foot; automatic modes take a minimal
  native tick; the HUD callback returns before querying the viewport when
  nothing is drawn and caches its font and text measurement; the optional menu
  bridge polls at 10 Hz instead of every tick.
- On a mode change it sends settings; the native side ignores heartbeat repeats,
  resets selection on the real switch, and waits for a snapshot from the target
  car's gearbox before applying manual. Entering manual from automatic adopts
  the gear that is in the box (lowest forward if in reverse) — the freshly
  linked gearbox is not treated as a new car. Changing cars in manual clears the
  old selection and starts the new car from its lowest forward gear once its own
  snapshot arrives.
- The script checks `vise.gameui.phone.is_open()` and
  `call_state().is_on_call` each tick, reporting `phone_active` to the native
  half. It also checks `WEAPON::IS_PED_ARMED(playerPed, 6)` (any non-melee
  weapon out) and reports `weapon_out`. Either condition is temporary stock
  automatic: the detour passes through, B/X are released, the HUD hides, and
  shifts/roll are skipped; when it clears, the native side waits for a fresh
  snapshot and resumes manual in the car's current gear. The native side
  disarms `manual_ready` before dropping either gate to avoid clamping a stale
  gear in the gap.
- Near-stop roll-to-1st (braking only): the native tick watches
  `GET_ENTITY_SPEED` with a `StopTracker` hysteresis (defaults: re-arm above
  1.0 mph / 0.447 m/s, roll at/below 0.5 mph / 0.224 m/s) and gates it with
  `braking_for_roll` (live pad input, LT > 75%, RT <= 25%; all four tunable in
  the menu). Once a car that was moving above the re-arm speed is at a crawl
  while braking, manual selects the lowest forward gear; coasting at a crawl
  keeps the current gear until LT is pressed. This exists because holding
  2nd/3rd keeps the engine coupled and in most cars prevents an exact 0 m/s
  stop; 1st then reaches the stop and the game's LT reverse works. The earlier
  RPM/idle stall auto-downshift experiment is removed.
- One-gear cars (`count - first <= 1`) are treated as automatic: the exact link
  still resolves them, but the detour never clamps, shifts are ignored, stop
  roll-to-first is skipped, B/X are released (`manual_ready` stays false) and
  telemetry's `single_gear: true` hides the compact indicator (the full gauge
  can still show speed, fuel, engine condition and gear).
- The menu page is optional: if VISE's `menu_bridge` shared library is missing,
  the script still works. Its **HUD: ...** action cycles `hud_style` through
  `Full gauge -> Gear indicator -> Off`.
- The HUD runs in `vise.ui.on_hud`, so it never calls a native, and has two
  draws selected by `Hud.style(settings)`:
  - **Full gauge** (`hud_style = "full"`, default): `Hud.draw_cluster` draws the
    muted-palette round analog tachometer, centre gear disc, one fixed
    `MANUAL`/`AUTO` label with `MPH` opposite, fixed-slot three-digit MPH with
    dimmed leading zeros, and curved fuel/engine bars with semitransparent
    rounded FUEL/ENGINE chips using `vise.ui` rectangles, lines, outlines and
    fonts. Layout, fonts, static measurements, digit-slot widths, chip metrics
    and dial/bar point geometry are cached (no steady-state `measure_text`/
    `load_font` calls; measurements are not cached until the font is ready).
    Shown in any vehicle (manual, automatic, one-gear), hidden on foot, behind
    `ui_blocked`, or by the script's prompt/pause/phone/weapon gate. Fuel and
    engine condition are plugin telemetry fields (`fuel`, `engine_health`,
    `--` when unknown, sampled 4 Hz; telemetry ~30 Hz in a vehicle); automatic
    tach/gear comes from the read-only exact gearbox snapshot, with automatic
    link/UI reads throttled (4 Hz / 10 Hz) and the script's automatic
    phone/weapon/pause native queries at 10 Hz (manual unchanged).
  - **Gear indicator** (`hud_style = "indicator"`): the pre-2.0 compact GTA
    VI-inspired deep-purple glass card showing only the selected gear number
    while driving manual in a car, with the restored 1.3.0 pink shift-light
    accent (dim normally, steady from 500 rpm before redline, flashing 0.2 s
    on / off within 100 rpm of redline, steady in the top gear; border and gear
    number never blink). Hidden in automatic, on foot, for one-gear cars
    (`single_gear`), and behind the same gates.
  - **Off**: nothing.
  The full gauge has no shift light (its pink pill was removed in 2.0; the
  tachometer's needle and redline band show the revs). A
  refused shift — an upshift at the top allowed gear, the only refusal the mod
  makes — turns the card border/accent/gear or the gauge's gear ring soft
  coral-red. The HUD hides whenever the shared UI gate is active
  (`ui_blocked`: pause/map/phone-or-call/weapon-out/VISE menu/shop/list menu)
  and while the LB or any-D-pad prompt is latched: after 0.5 s of hold, then
  until 0.5 s after release (cached on the tick as `prompt_held`, so the HUD
  stays up while the prompt opens, the prompt/wheel rows and options are never
  covered, and the HUD waits for their close animation); the script also hides
  it on its own `ui_open` tick state. With the full gauge on, those script
  checks run in a vehicle in automatic as well (throttled as above; the prompt
  latch still polls the pad every tick). The input `ui_open` prompt gate follows
  the same latch, releasing B/X while latched and returning 0.5 s after release.
  A separate input-debug strip is off by default and can be enabled in the
  menu.
- With `pad_shift = b_x` (the default), B and X are hidden from the game
  through VISE's `xinput1_4` proxy exports while manual driving is armed
  (`manual_ready`); the mod reads raw B/X through `vise_xinput_get_raw_state`.
  With `pad_shift = dpad` or `none` the plugin leaves B/X to the game (its
  `pad_shift_bx` flag is false) and the script reads B/X from the normal pad
  API, so the B+X mode combo keeps working in every mapping. B/X are released
  in pause/phone/call/map/VISE
  menus, shop menus, and while the LB or any-D-pad prompt latch is active
  (`ui_open`: latches after 0.5 s of hold, stays active until 0.5 s after
  release; quick taps, including `pad_shift = dpad` shift taps, never latch),
  for one-gear cars, and during mode/car/phone transitions; those presses are
  not turned into shifts. The script treats
  telemetry `ui_blocked` as an input block too (drops raw edges, calls
  `Controls:cancel`, hides the card) without echoing it back into `ui_open`, so
  shop/VISE-menu/prompt pad input is never consumed as a shift and the gate
  cannot stick on. While that input gate is closed, the script keeps the
  keyboard `M` mode toggle live (no game menu uses it) so manual can still be
  requested and is armed as soon as the gate clears; telemetry `phone_active`
  and `phone_screen` expose the two halves of the phone gate for diagnosis.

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
- input comes from VISE's pad API instead of the layer, and with the default
  `pad_shift = b_x` B/X are hidden from the game while manual driving through
  VISE's xinput bridge (`dpad` and `none` leave B/X with the game);
- no clutch, by choice.

Everything the mod knows about the game comes from the reference's public
`SPEC.md` plus the exact vehicle/component link documented in
`docs/current-state.md`; no Manual-6 code is copied.

## Relationship to victory-mods

The 2.0 full gauge's visual design (round dial, tick scale, redline band,
centre gear ring, MAN/AUTO label, left-side bars and readouts) was inspired by
the speedometer dial in **Villain-GH/victory-mods** (GPL-3.0). That project is
a set of patches for different forks of the game layer; VISE Manuals stays a
VISE framework mod and implements the look independently in Luau with
`vise.ui` primitives and telemetry. No victory-mods code is copied. Fuel and
engine health use VISE's own verified 1.0.2.1 natives through the plugin's
native invoker rather than raw title globals.
