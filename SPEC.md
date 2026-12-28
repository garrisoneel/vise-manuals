# SPEC — how VISE Manuals drives the game's gearbox

Build: GTA VI Xbox Series `1.0.2.1`. Image base `0x140000000`.
Everything here is an address or a field offset found by reverse engineering; no
game code or data is shipped.

## The gearbox update

`0x145199c60` (RVA `0x5199c60`): called for every simulated vehicle with gears,
every physics step.

- Prologue: `41 57 41 56 41 55 41 54` (`push r15; push r14; push r13; push r12`),
  eight bytes, position independent. VISE's hook moves them to a trampoline.
- Arguments (Windows x64): **14 in total**. Windows x64 assigns argument
  registers by **position**: `rcx`/`xmm0` is position 0, `rdx`/`xmm1` position
  1, `r8`/`xmm2` position 2, `r9`/`xmm3` position 3, then the stack. Because
  `gearbox` occupies position 0 (`rcx`), the game passes its first three floats
  in `xmm1`, `xmm2`, `xmm3` — there is no `xmm0` argument. The caller writes the
  ten stack slots at `[rsp+0x20]`..`[rsp+0x68]` before the call; at entry they
  are `[rsp+0x28]`..`[rsp+0x70]`, and after the prologue the update reads them
  at `[rsp+0x1c0]`..`[rsp+0x208]`.

  | Position | Location | Meaning |
  | :--- | :--- | :--- |
  | 0 | `rcx` | gearbox |
  | 1 | `xmm1` | throttle 0..1, the driver's trigger, lightly smoothed; the game zeroes it while it shifts and at the limiter |
  | 2 | `xmm2` | engine idle speed, rad/s |
  | 3 | `xmm3` | engine top speed, rad/s (the redline) |
  | 4 | stack `[rsp+0x28]` | engine speed now, rad/s |
  | 5 | stack `[rsp+0x30]` | byte/bool `a6` (caller writes only the low byte) |
  | 6..13 | stack `[rsp+0x38]`..`[rsp+0x70]` | eight floats `a7`..`a14` (shift timer, clutch and torque-cut inputs; not interpreted by this mod) |

  The detour must have the game's full true signature. The plugin declares

  ```cpp
  float(void* gearbox, float throttle, float idle, float top,
        float engine_speed, std::uint8_t a6, float a7, float a8, float a9,
        float a10, float a11, float a12, float a13, float a14);
  ```

  and forwards every argument to `original`. Declaring fewer arguments drops
  the stack and leaves the shift logic with garbage (rev in place). Declaring an
  extra `xmm0` float (15 parameters) shifts every stack slot by one and
  forwarding `a7` as `uint8_t` corrupts its upper bytes — automatic
  transmissions (player and traffic) then stay stuck in gear at the limiter.
  Both mistakes are fixed. The return type is a hedge: the update's caller
  ignores the result, so a float is safe either way.

- At its end the update clamps the gear it wants into
  `[+0xdc, +0xd8]` and then shifts toward it with its own shift timer, clutch and
  torque cut. Its limiter (`0x14519e150`) cuts the throttle at the top of a gear.

## Gearbox fields

| Offset | Type | Meaning |
| :--- | :--- | :--- |
| `+0x08` | ptr | handling data |
| `+0x28` | ptr | gear ratios, `f32` per gear index (reverse negative, forwards positive and descending) |
| `+0x50` | i32 | drive state (not used by this mod — no clutch) |
| `+0xc4` | i32 | engaged gear index |
| `+0xcc` | i32 | wanted gear index |
| `+0xd4` | i32 | number of gear indices (reverse + forwards) |
| `+0xd8` | i32 | highest allowed gear |
| `+0xdc` | i32 | lowest allowed gear |
| `+0xe0` | i32 | highest gear the limiter allows at this speed |
| `+0xe4` | i32 | reverse index (−1 if none) |
| `+0xe8` | i32 | first forward gear index |

Typical road car: 7 indices, reverse `0`, first `1`, top `6`.

## What the mod does, per update

For the player's gearbox only, in manual mode:

1. Read `min = +0xdc`, `max = +0xd8`, and the gearbox snapshot (`engaged`,
   `wanted`, `count`, `reverse`, `first`, ratio table).
2. `held = clamp(selected_gear, min, max)` — the game's own limits, and therefore
   mission/script gear caps, always win.
3. `lowest = held`; if `held == first` and the car has a reverse index below
   `first`, `lowest = reverse` (preserves the game's stock LT brake-to-reverse).
   Write `+0xdc = lowest` and `+0xd8 = held`.
4. Call the original update.
5. Write `+0xdc = min` and `+0xd8 = max` back. Nothing else in the game ever sees
   the changed limits.

In automatic mode, when the mod is disabled or faulted off, **or while the phone
is open / a call is active / a weapon is out**, the detour returns the original
update immediately without reading or writing any gearbox state. The one
read-only exception is automatic with the 2.0 full gauge active
(`hud_style = "full"`): the detour reads a snapshot of the player's exact
linked gearbox once per update and publishes it so the tachometer, redline and
engaged gear are live, then returns the original update — it never clamps or
writes anything, and traffic gearboxes still return before any read. In manual
mode with an exact link, every non-player gearbox (traffic) returns immediately
before any snapshot read; on foot with no exact link the detour also returns
before reading. Only the player's gearbox (or the in-vehicle fallback finder)
reads a snapshot. On foot, in a gearless vehicle, or when the snapshot does not
validate, steps 3–5 are skipped and the mod is a pure pass-through. Clamping is
also gated by `manual_ready`, an atomic armed by the tick only when a current
manual selection is initialised and safe; transitions (mode switches, car
changes, phone/weapon ending, re-identify) disarm it first so a physics thread
can never hold a stale gear.

When the player changes cars while in manual, the old selection is cleared and
the new car starts from its lowest forward gear (normally 1st; mission/script
gear caps still win), after a fresh snapshot from the new car's gearbox arrives.

Switching automatic → manual is not a car change: the first manual in-vehicle
tick adopts the gear that is in the box right now (`adopt_if_needed` /
`manual_start_gear`; reverse becomes the lowest forward gear), even though the
exact vehicle → gearbox link is only resolved on that tick (or was resolved
read-only by the full gauge in automatic). Only a gearbox change while the
selector is already in manual sets the force-first rule; switching to manual on
foot clears it, so the next car entered still starts in its lowest forward gear.
Leaving the car on foot also forgets the remembered car (`last_car_exact = 0`),
so getting back into the same car in manual is a car change too and starts in
its lowest forward gear, never the gear the box was left in (e.g. 5th).

### Phone / calls and weapon out: temporary automatic, resume in current gear

The Luau script watches two independent temporary-auto conditions:

- **Phone/call:** `vise.gameui.phone.is_open()` or
  `vise.gameui.phone.call_state().is_on_call` → sends `phone_active: true`.
- **Weapon out (gunfight detector):** `WEAPON::IS_PED_ARMED(ped, 6)` on the
  player's ped (`PLAYER::PLAYER_PED_ID`) → sends `weapon_out: true`. Flag 6
  covers guns/explosives (bits 2 and 4); melee weapons are excluded, and the
  weapon is checked only for being out/equipped, not merely carried. This
  releases X so reloading works and falls back to automatic while a gun is out.

Either condition sends `ui_open: true` as well (so script-side input/shift
tracking blocks and the HUD hides):

- `ui_blocked` becomes true: the HUD hides, B/X are released so menu/call/action
  buttons work, and shifts are ignored.
- the detour sees `phone_active`/`weapon_out` and bypasses completely, so the
  stock automatic transmission drives the car during the call or gunfight
  (shifting and kickdown work).

The native tick also watches the phone HUD screens (`cellphone`,
`cellphone_camera`); when one becomes active it sets `phone_screen_open`
(disarming `manual_ready` before clearing it) and folds it into the same
`stock_auto` path, so phones opened directly into a text/app are covered too.

When the phone/call ends, the phone screen closes or the weapon is lowered, the
script/native side disarms `manual_ready` before releasing the gate, clears the
old selection, and waits
for a snapshot published *after* that moment (sequence number comparison
against `manual_init_seq`). It then adopts the car's current engaged gear
(`adopt_if_needed` / `manual_start_gear`), so manual resumes in the gear the car
is actually in — 1st at a stoplight or 6th on the highway — rather than the
pre-hold gear. If the car was changed while temporarily automatic, that car's
force-first rule still wins.

### Why a hook and not the native

`VEHICLE::_SET_VEHICLE_MAXIMUM_AND_MINIMUM_GEAR` (`0xAD1695F626AD9EE8`) writes a
vehicle ECS component, not this clamp, and a script-thread write races the
physics step. The clamp has to be in place for exactly the duration of the
gearbox update, which is what the hook gives us.

### Safety: the snapshot must validate first

Before the first write, and again on every update, the snapshot must look like a
real car gearbox (`vm::plausible`):

- snapshot readable and the ratio pointer at `+0x28` is non-null
  (`ratios_ok`)
- `2 <= count <= 24`
- `0 <= min <= max < count`
- `0 <= engaged < count`
- `0 <= first < count`
- `reverse` is `-1`, or `0 <= reverse < count`

`wanted`, the handling pointer and the ratio values are deliberately not part of
the write guard: they can be sentinels or zero while the game is between gears
or starting up. The ratio table is still read inside a guarded call. Reads are
fault-guarded (`read_gearbox_guarded`); a fault increments the fault counter and
after **8** read faults the plugin disables itself for the session with a
`vise-manuals: gearbox read faulted (...)` warning. A snapshot that simply fails
`plausible` is skipped (pure pass-through) rather than blacklisted. The exact
vehicle pointer chain adds a `VirtualQuery`-style readability check of the
gearbox range before the guarded read.

## Which gearbox is the player's (working exact link)

The update is called for every vehicle, and the calls carry no vehicle handle.
The player's gearbox is linked exactly from the player's vehicle on the script
tick thread:

1. `PLAYER_PED_ID` (`0x6471F11FF69D8A77`)
2. `GET_VEHICLE_PED_IS_USING(ped, 0)` (`0xE5D157829F6B52FE`) → 16-byte `scrGuid`
3. GUID resolver `0x004372D0` (RVA `0x4372D0`): `const scrGuid*` → `CVehicle*`
4. `uint32_t ecs = *(uint32_t*)(CVehicle + 0x9C)`
5. `CVehicleECS_C10` getter RVA `0x5056860` with `ecs`
6. **gearbox = `C10 + 0x10`** (the gearbox is embedded in the handling component)

Why `C10 + 0x10` is the pointer the hooked update receives:

- `0x1402C6290` stores the `C10` getter result (`0x145056860`) at
  `vehicle_state + 0x20`.
- `0x145191270` copies `[vehicle_state + 0x20] + 0x10` into the drivetrain
  context at `+0x2A8`.
- `0x145198890` loads `r14 = [rsi + 0x10]`, `rdi = [r14 + 0x2A8]`, and calls the
  wrapper `0x1451998F0` with `rcx = rdi`; the wrapper tail-jumps to `0x145199C60`.
- `C10 + 0x18` is the handling-data pointer, matching `gearbox + 0x08`.

The pointer is validated with a guarded read and `plausible` before use; if the
chain fails, a throttled `exact fail ...` log line says which link broke. The
scored throttle finder remains only as a fallback in manual mode when the exact
pointer is unavailable; it is never used in automatic mode (the detour returns
the original update immediately).

## Gears and stop roll-to-first

Indices are the game's: `reverse` (usually 0), `first` (usually 1) … `count-1`.
The mod only ever selects forward gears (`>= lowest_forward`); it never selects
the reverse index.

- Upshift: `min(selected + 1, max)`. Refused at the top allowed gear.
- Downshift: `selected - 1` when selected is above the lowest forward gear.
  Downshifting at the lowest forward gear does nothing (no reverse selection,
  not an error).
- Reverse is exclusively the game's own path: while the held forward gear is
  `first`, `+0xdc` stays at the reverse index (when one exists below `first`), so
  stopping in 1st and holding LT backs up exactly as in the base game.
- **Near-stop roll to 1st (braking only):** there is no separate RPM/idle
  stall auto-downshift; the roll is the only automatic low-speed downshift.
  `vm::StopTracker` watches player speed with tunable thresholds (defaults
  `roll_speed_mph = 0.5` / `0.22352 m/s` and `moving_speed_mph = 1.0` /
  `0.44704 m/s`; the plugin clamps the moving threshold to at least
  roll + 0.05 m/s). Holding 2nd/3rd in manual keeps the engine coupled at low
  speed and in most cars prevents reaching an exact 0 m/s stop, so the trigger
  is near-stop speed while braking: only after the car has been moving (above
  the re-arm speed) and then slows to at/below the roll speed **while the
  brake condition holds** does the tick roll the selection to `lowest_forward`
  when the selected gear is higher. The brake condition is
  `vm::braking_for_roll`: live pad input known, `brake > brake_threshold`
  (default `75%` LT), and `throttle <= brake_throttle_max` (default `25%` RT);
  setting the brake threshold to 100% disables the roll (LT can never exceed
  1.0). Slowing to a crawl without braking leaves the tracker armed, so pressing
  the brake at a crawl still rolls to 1st. The tracker then disarms until the
  car moves above the re-arm speed again, so manually shifting up while stopped
  or creeping is not fought. This happens only in a vehicle, in manual, not in
  temporary auto (phone/call/weapon out), not awaiting a fresh snapshot, and
  with a valid snapshot. Now in 1st, the car reaches an actual stop and holding
  LT enters reverse through the stock path.
- Manual entry adopts the car's current forward gear (or first if the box is in
  reverse); changing cars resets to the lowest forward gear; returning from
  temporary auto (phone/call/weapon lowered) adopts the current gear from the
  automatic box.
- **One-gear vehicles are automatic.** `vm::has_single_forward_gear(s)` is true
  when the snapshot is readable, has a valid ratio pointer, `1 <= count <= 24`,
  a valid `first` index and valid reverse index, and `count - first <= 1`
  (for example reverse 0 + forward 1 = count 2, or a no-reverse layout with
  count 1, first 0). The exact link accepts such a gearbox so the tick can
  recognise the player's one-gear car, but the detour never clamps it
  (`!has_single_forward_gear` in the write condition), the tick ignores shifts,
  sets `manual_ready = false`, releases the B/X mask, skips stop roll-to-first,
  and reports `single_gear: true` in telemetry, which hides the compact gear
  indicator. The full gauge style still shows speed, fuel, engine condition and
  the car's own gear. The stock transmission drives it; switching back to a
  multi-gear car resumes normal manual (with the usual car-change reset to
  first).

There is no mod-side over-rev guard: downshifts are always passed to the game's
own gearbox update and its limiter decides whether the revs are allowed. The
old `over_rev` setting is kept in the payload for compatibility and ignored.

## B/X masking and the UI gate

While the player is in a vehicle, in manual mode, enabled, not faulted off, the
pad mapping is `pad_shift = "b_x"` (the plugin's `pad_shift_bx` flag from the
settings payload), and no blocking UI is open, the plugin hides B and X
(`0x2000` / `0x4000`) from the game by OR-ing them into VISE's XInput proxy
suppress mask through
`xinput1_4.dll` exports (`vise_xinput_set_suppress_mask` /
`vise_xinput_get_suppress_mask`), preserving every other bit already masked.
When the condition is false it clears only the bits it added. The script reads
B/X for shifting from the proxy's raw-state export
(`vise_xinput_get_raw_state`), so masking them from the game does not hide them
from the mod. With `pad_shift = "dpad"` or `"none"` B and X are not masked:
they stay with the game, the script reads them from the normal pad API, and the
B+X mode combo still works in every mapping (short taps only shift with `b_x`).

The same `ui_blocked` gate drives both input passthrough and HUD visibility:

```
ui_blocked = paused(game_paused_now())
             || script ui_open (phone/call, weapon out, LB/D-pad prompt hold or pause/map state)
             || phone_active (VISE phone-home open or call active)
             || phone_screen_open (cellphone/cellphone_camera HUD screen active)
             || weapon_out (non-melee weapon out)
             || VISE host is_menu_open()
             || shop_menu_open (active HUD screen ShopMenu)
             || list_menu_open (game vertical list menu, e.g. service station)
```

`game_paused_now()` (both tick paths, every tick in a vehicle) is true when the
undocumented pause-state native `MISC::_GET_PAUSE_STATE_FLAGS` returns true, or
any of the game's own out-of-play flags (1.0.2.1, VISE RE reference 8.3) is
non-zero — front end active `0x09848C01` (u8), user pause `0x0ABBE2E0` (u8),
menu pause `0x0ABBE2E1` (u8), system pause `0x07446278` (u8), extra pause
`0x07453ED0` (u32), modal/alert `[0x09E24DF8] + 0x14` (u32) — or the
`PauseMenu` (`0x01C46AD2`) / `QuickSelect` (`0x2C790E9C`) HUD screens pass the
game's own visibility rule (helper `0x052295A0`: state byte `+0x3A == 2`,
reserved word `+0x38 == 0`, visibility `+0x34`: `(vis & 2) || !(vis & 1)`).
All direct reads sit in one SEH guard and never call the game. The pause test
runs every tick in the manual path and in the automatic full-gauge path (with
an immediate telemetry flush when `ui_blocked` changes), so the HUD hides the
moment any pause menu opens; the script also runs its pause-only native query
every tick while the HUD is watched (only its phone/weapon queries stay at
10 Hz in automatic full-gauge). The phone/shop/list checks keep the relaxed
`state == 2 || 3` rule (closing animation included). `phone_active` and
`phone_screen` are also reported in telemetry to tell a stuck VISE phone flag
apart from a stuck phone-screen read.

`shop_menu_open`, `phone_screen_open` and the other HUD screen checks are read
from the game's HUD screen table on the script tick only while in a vehicle
(build 1.0.2.1, direct reads inside the SEH guard — no per-pointer `VirtualQuery`
calls, no game calls):

1. `manager = *(void**)(image_base + 0x0999ABD8)`
2. `entries = *(void**)(manager + 0x20)`, `count = *(uint16_t*)(manager + 0x28)`
   — a JOAAT-sorted array of 16-byte entries `{ u32 hash; u32 pad; void*
   component }`.
3. Binary-search for the screen hash and take the entry's component.
4. Check `vtable+0x28 == image_base + 0x04DF8430` and state byte
   `[component+0x3A] == 2 || 3` (matching the game's `0x06E5D0 -> 0x555BDF0`
   helper; state 1 is closed, 3 is the closing animation).

`ShopMenu = 0x4CE02008` covers Pay 'n' Spray, auto shop and mod shop menus.
`cellphone = 0xC44A10D7` and `cellphone_camera = 0x85F484DE` are checked the
same way: either active sets `phone_screen_open`, which is part of
`stock_auto`, so a phone opened directly into an app/text prompt (without VISE's
phone-home registration, which is all `vise.gameui.phone.is_open()` tracks)
bypasses manual clamping to stock automatic, releases B/X and hides the HUD, and
resumes manual in the current gear when it closes.

The game's vertical list menu (service station REFUEL / REPAIR / BACK, shop
lists, fridge/cupboard lists, etc.) is not in the HUD screen table. The tick
reads the global UI manager (the singleton used by
`HUD::_OPEN_LIST_MENU_AT_COORDS`):

1. `manager = *(void**)(image_base + 0x074F8AE8)` (SEH-guarded direct reads)
2. `rows = *(uint32_t*)(manager + 0x16C)`, `items = *(void**)(manager + 0x170)`

A row count of `1..64` with a non-null `items` pointer means the list menu is
open (`list_menu_open`), which joins `ui_blocked` (B/X released so B can back
out, HUD hidden). On foot these native checks are skipped.

When `ui_blocked`
is true, B/X are released and the gear card is hidden. The script also drops
shift actions while its own `ui_open` is true and treats telemetry `ui_blocked`
(which includes VISE overlay and shop screens) as input-blocking, cancelling
pending taps (`Controls:cancel`) and dropping raw B/X edges rather than echoing
it back into `ui_open` (which would keep the gate stuck on). Thus a menu or call
press does not become a shift when it closes. `phone_active` and `weapon_out`
additionally bypass manual clamping (see above). B/X are only masked while
`manual_ready` is armed; one-gear cars, mode/car/phone/weapon transitions and
auto keep them released. Telemetry reports `single_gear: true`, which hides
the compact gear indicator for one-gear vehicles (the full gauge stays up).

On the Luau side, holding **LB** or **any D-pad direction** opens the game's
prompt/wheel rows and option screens, which sit in the bottom corner and use
B/X. The prompt latches only after the button has been held for
`PROMPT_HOLD_DELAY = 0.5 s` (so quick taps, including D-pad shift taps with
`pad_shift = dpad`, leave the HUD and B/X alone). Once latched, `prompt_latched`
is exposed as `prompt_held` (used by the HUD callback to hide either HUD style)
and folded into `ui_open` so the native side releases the B/X mask via `ui_blocked`,
while script-side `block_input` drops raw edges and cancels pending taps
(`Controls:cancel`); closing the prompt does not cause a shift. After release
the latch stays active for `PROMPT_HOLD_LINGER = 0.5 s` (re-pressing keeps it
active), so both the input gate and the card wait for the game's slow
prompt/wheel close animation before returning.

## Settings owned by the plugin

| Setting | Default | Effect |
| :--- | :--- | :--- |
| `enabled` | true | Off = pure pass-through |
| `manual` | false at load | `false` = automatic (bypass); `true` = manual (sent by Luau on load and mode changes) |
| `dry_run` | false | Identify and report, never write (menu-only, not saved by the script) |
| `over_rev` | 115 (legacy) | Accepted in the range 100..200 and ignored; the game's limiter decides |
| `roll_speed_mps` | 0.22352 (0.5 mph) | Near-stop roll speed; plugin clamps 0.1..15.0 m/s |
| `moving_speed_mps` | 0.44704 (1.0 mph) | Re-arm speed; plugin clamps 0.2..25.0 m/s and enforces > roll + 0.05 |
| `brake_threshold_percent` | 75 | Minimum LT for the near-stop roll; plugin clamps 0..100 → 0..1 (100 = disabled) |
| `brake_throttle_percent` | 25 | Max RT for the near-stop roll; plugin clamps 0..100 → 0..1 |
| `hud_style` | `"full"` | `"full"` enables live full-gauge telemetry, the automatic full-gauge tick and 4 Hz fuel/engine-health sampling; `"indicator"`/`"off"` keep the minimal paths |
| `pad_shift` | `"b_x"` | `"b_x"` masks B/X from the game and uses them as the shift buttons; `"dpad"`/`"none"` leave B/X with the game (the B+X mode combo still works through the pad) |

The old `reverse` setting has been removed; a `reverse` key in old settings or
payloads is ignored. There is no selectable R gear. The `stall_idle_percent`
key from the removed stall-downshift experiment is likewise ignored.

Luau saved settings (`vise_manuals.json`): `start_manual`, `pad_shift`,
`hud_style` (`"full"` default, or `"indicator"` / `"off"`; version < 3 saved
`hud: false` migrates to `"off"`), `hud_corner`, `input_debug`, and the four
near-stop tunables stored in user-facing units: `roll_speed_mph` (default 0.5,
0.5..15.0), `moving_speed_mph` (default 1.0, 1.0..30.0, kept >= roll + 0.5),
`brake_threshold_percent` (default 75, 0..100) and `brake_throttle_percent`
(default 25, 0..100). `Settings.to_native` converts mph to m/s for the payload
and sends `hud_style` and `pad_shift`; the VISE menu exposes each tunable as a cycling action
stepping through presets (`Near-stop roll`, `Re-arm above`, `Roll brake`,
`Roll max throttle`) and **HUD: ...** cycles `Full gauge -> Gear indicator ->
Off`. `over_rev` is still stored in `vise.storage` and sent to the plugin for
compatibility. `dry_run` is sent as a one-shot settings event when toggled in
the menu.

## 2.0 full gauge (HUD style `full`)

The Luau `hud.luau` draws everything with `vise.ui` primitives on the render
thread (`Hud.draw_cluster`), using `Roboto-Medium.ttf` and no natives, in a
muted GTA VI-leaning palette (sage green, sand, soft coral, warm whites):

- Round tachometer: open ring arc from 135° sweeping 270° clockwise; scale built
  from `telemetry.redline` (`Hud.rpm_scale`: one numbered step per 1000 rpm up
  to one thousand past the redline, every 2000 rpm numbered above 9000; redline
  band from `red/1000` of the sweep to the end), minor ticks (4 between each
  numbered step, i.e. 5 sub-intervals per step),
  thousand-rpm labels (centred using one cached digit-slot width, so the first
  frame never draws from an unmeasured font), thin needle at `rpm / top`.
- Centre gear disc: radius 0.2R ring and gear text in muted sage green, soft
  coral when `refused`; manual shows the driver's selected gear
  (`telemetry.gear`), automatic shows the engaged gear (`telemetry.engaged` /
  `reverse`) when the snapshot is readable.
- Mode label: exactly one label, at a fixed slot left of the gear disc:
  `MANUAL` in muted sand when `telemetry.manual` is true, `AUTO` dim otherwise;
  `MPH` occupies the mirrored slot on the right. Centring uses measured widths
  of the two static strings so the label stays in the same place in both modes.
  There is no shift light on the full gauge (its pink pill was removed in 2.0;
  the tachometer's needle and redline band show the revs).
- Digital MPH: `speed` (m/s) × 2.23693629, rounded to an integer
  (`Hud.speed_mph` / `Hud.speed_text`) and drawn in fixed tabular digit slots
  (three slots below 1000 mph, centred on the dial; four at 1000+). Each slot's
  x comes from the cached width of `"0"`, never from measuring the changing
  number, so digits never move between 00, 0-9, 10-99 and 100+ mph; a leading
  zero dims only its own slot.
- Fuel and engine condition: curved bars round the dial's left side (fuel inner,
  muted coral→sand→sage gradient along the track; engine outer, solid
  sage/sand/coral by level) plus semitransparent rounded **FUEL** and
  **ENGINE** chips under the dial with the percentage values right-aligned in
  fixed value areas (three digit slots plus `%`, so chip widths never change
  and the chips never overlap); nil shows `--`. Values come from the plugin's
  telemetry fields `fuel` and `engine_health` (normalized 0..1; -1 unknown).
- Geometry scales with `viewport_h / 1080` (clamped 0.5..2.0) and is anchored
  to `hud_corner` with the same 32-unit margin as the compact card.
- Performance: font handles, static string measurements, the digit-slot width,
  chip metrics, layout, scale and precomputed dial/bar point geometry are
  cached per `vise.ui` table / layout / redline. `measure_text` returning 0,0
  (fonts are built after the first HUD callback) is never cached; the first
  frame waits without painting text instead. Steady-state frames make no
  `measure_text`/`load_font` calls, no per-frame table/string allocation for
  static labels and no trig for the dial/track; ring/redline/bar segment counts
  are fixed at 28/6/12.

### Compact gear indicator (HUD style `indicator`)

The pre-2.0 GTA VI-inspired deep-purple glass card, shown only while driving
manual in a car. Its pink accent is the shift indicator light (restored from
1.3.0): dim (`ACCENT_DIM`) by default; steady normal pink (`ACCENT_NORMAL`)
from 500 rpm before the redline (`Hud.near_redline`); flashing 0.2 s on /
0.2 s off (2.5 Hz, period 0.4 s) within 100 rpm of the redline
(`Hud.redline_flash` + `Hud.shift_light_on(telemetry, clock)` using the draw
clock); steady in the top gear (`Hud.in_top_gear`: `gear >= max`). The border
and gear number never blink. A refused upshift turns the accent, border and
gear number muted red. The gear-number text measurement is cached only after
`measure_text` returns a real size (the first-frame estimate is used for that
frame only and never cached).

Data sources in the native plugin (tick thread only): the tachometer/redline and
automatic gear come from the existing gearbox snapshot (`rpm`, `redline`,
`engaged`, `reverse`); speed from the existing `GET_ENTITY_SPEED` query; fuel
from `VEHICLE::_GET_VEHICLE_PETROL_CAPACITY_AND_LEVEL` (hash
`0x9D3825FF88C2ACF0`, out-floats `capacity` and `level`, fraction =
`level / capacity` clamped 0..1); engine condition from
`VEHICLE::GET_VEHICLE_ENGINE_HEALTH` (hash `0xBC4DDF7E6F240053`, normalized
0..1 in GTA VI, clamped). Fuel and engine health sample at 4 Hz while
`hud_style = "full"` and in a vehicle. Telemetry emits at ~30 Hz
(`kFullTelemetryInterval = 0.033`) in a vehicle when `hud_style = "full"` and
10 Hz otherwise. In automatic with the full gauge, the exact-link refresh is
4 Hz (`kAutoLinkCheckInterval = 0.25`, immediate on entering/leaving), the
heavier HUD screen/list-menu reads are 10 Hz (`kAutoUiCheckInterval = 0.1`;
the pause test, cheap flags such as `ui_open`/phone/weapon/VISE menu still run
every tick), and the script's automatic-mode phone/weapon native queries are
10 Hz while the pause query and pad prompt latch run every tick. Manual mode and
the indicator/off styles keep the existing paths.

Visibility: the full gauge is visible for any `in_vehicle == true` telemetry
(manual, automatic, one-gear cars) and hidden when `ui_blocked` is true, on
foot, and through the script's `ui_open` / prompt-latch gate. In automatic with
the full gauge on, the script runs the same prompt/phone/weapon/pause checks in
a vehicle as manual (throttled as above), and the plugin tick runs the pause,
phone-screen, shop/list menu, VISE-menu and `ui_open`/`weapon_out` checks to
populate `ui_blocked`, so the gauge hides behind the same menus/calls/prompts as
the compact card. The indicator and off styles leave the 1.2/1.3 minimal
automatic path and 10 Hz telemetry untouched.
