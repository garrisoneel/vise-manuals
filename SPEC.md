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
is open / a call is active**, the detour returns the original update immediately
without reading or writing any gearbox state. On foot, in a gearless vehicle, or
when the snapshot does not validate, steps 3–5 are skipped and the mod is a pure
pass-through. Clamping is also gated by `manual_ready`, an atomic armed by the
tick only when a current manual selection is initialised and safe; transitions
(mode switches, car changes, phone ending, re-identify) disarm it first so a
physics thread can never hold a stale gear.

When the player changes cars while in manual, the old selection is cleared and
the new car starts from its lowest forward gear (normally 1st; mission/script
gear caps still win), after a fresh snapshot from the new car's gearbox arrives.

### Phone / calls: temporary automatic, resume in current gear

The Luau script watches `vise.gameui.phone.is_open()` and
`vise.gameui.phone.call_state().is_on_call`. When either is true it sends
`phone_active: true` (and `ui_open: true`) to the plugin:

- `ui_blocked` becomes true: the HUD hides, B/X are released so menu/call
  buttons work, and shifts are ignored.
- the detour sees `phone_active` and bypasses completely, so the stock automatic
  transmission drives the car during the call (shifting and kickdown work).

When the phone/call ends, the script sends `phone_active: false`. The native
side disarms `manual_ready` before releasing the phone gate, clears the old
selection, and waits for a snapshot published *after* that moment (sequence
number comparison against `manual_init_seq`). It then adopts the car's current
engaged gear (`adopt_if_needed` / `manual_start_gear`), so manual resumes in the
gear the car is actually in — 1st at a stoplight or 6th on the highway — rather
than the pre-call gear. If the car was changed while on the phone, that car's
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
- **Complete-stop roll to 1st:** `vm::StopTracker` (thresholds
  `kStopSpeedMps = 0.05 m/s`, `kMovingSpeedMps = 0.25 m/s`) watches player speed.
  Only after the car has been moving (> 0.25 m/s) and then crosses to a complete
  stop (<= 0.05 m/s) does the tick roll the selection to `lowest_forward` when
  the selected gear is higher. The tracker then disarms until the car moves
  again, so manually shifting up while stopped is not fought. This happens only
  in a vehicle, in manual, not on the phone, not awaiting a fresh snapshot, and
  with a valid snapshot. Since the car is now in 1st, holding LT immediately
  enters reverse through the stock path.
- Manual entry adopts the car's current forward gear (or first if the box is in
  reverse); changing cars resets to the lowest forward gear; returning from a
  phone call adopts the current gear from the automatic box.

There is no mod-side over-rev guard: downshifts are always passed to the game's
own gearbox update and its limiter decides whether the revs are allowed. The
old `over_rev` setting is kept in the payload for compatibility and ignored.

## B/X masking and the UI gate

While the player is in a vehicle, in manual mode, enabled, not faulted off, and
no blocking UI is open, the plugin hides B and X (`0x2000` / `0x4000`) from the
game by OR-ing them into VISE's XInput proxy suppress mask through
`xinput1_4.dll` exports (`vise_xinput_set_suppress_mask` /
`vise_xinput_get_suppress_mask`), preserving every other bit already masked.
When the condition is false it clears only the bits it added. The script reads
B/X for shifting from the proxy's raw-state export
(`vise_xinput_get_raw_state`), so masking them from the game does not hide them
from the mod.

The same `ui_blocked` gate drives both input passthrough and HUD visibility:

```
ui_blocked = paused(MISC::_GET_PAUSE_STATE_FLAGS)
             || script ui_open (phone/call or pause/map state)
             || phone_active (phone open or call active)
             || VISE host is_menu_open()
```

When `ui_blocked` is true, B/X are released and the gear card is hidden. The
script also drops shift actions while its own `ui_open` is true, so a menu or
call press does not become a shift when it closes. `phone_active` additionally
bypasses manual clamping (see above).

## Settings owned by the plugin

| Setting | Default | Effect |
| :--- | :--- | :--- |
| `enabled` | true | Off = pure pass-through |
| `manual` | false at load | `false` = automatic (bypass); `true` = manual (sent by Luau on load and mode changes) |
| `dry_run` | false | Identify and report, never write (menu-only, not saved by the script) |
| `over_rev` | 115 (legacy) | Accepted in the range 100..200 and ignored; the game's limiter decides |

The old `reverse` setting has been removed; a `reverse` key in old settings or
payloads is ignored. There is no selectable R gear.

Luau-only settings: `start_manual`, `pad_shift`, `hud`, `hud_corner` and
`input_debug`. `over_rev` is still stored in `vise.storage` and sent to the
plugin for compatibility. `dry_run` is sent as a one-shot settings event when
toggled in the menu.
