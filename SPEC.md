# SPEC — how VISE Manuals drives the game's gearbox

Build: GTA VI Xbox Series `1.0.2.1`. Image base `0x140000000`.
Everything here is an address or a field offset found by reverse engineering; no
game code or data is shipped.

## The gearbox update

`0x145199c60` (RVA `0x5199c60`): called for every simulated vehicle with gears,
every physics step.

- Prologue: `41 57 41 56 41 55 41 54` (`push r15; push r14; push r13; push r12`),
  eight bytes, position independent. VISE's hook moves them to a trampoline.
- Arguments (Windows x64):

  | Slot | Meaning |
  | :--- | :--- |
  | `rcx` | gearbox |
  | `xmm0` | not used by this mod (passed through untouched) |
  | `xmm1` | throttle 0..1, the driver's trigger, lightly smoothed; the game zeroes it while it shifts and at the limiter |
  | `xmm2` | engine idle speed, rad/s |
  | `xmm3` | engine top speed, rad/s (the redline) |
  | stack `[rsp+0x28]` | engine speed now, rad/s |

  The detour is declared `float(void*, float, float, float, float, float)` so
  every incoming register and stack slot is forwarded unchanged. The return type
  is a hedge: a `void` function's caller ignores `xmm0`, so returning the
  original's float is safe for `void` and correct if the function returns one.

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
3. Write `+0xdc = held` and `+0xd8 = held`.
4. Call the original update.
5. Write `+0xdc = min` and `+0xd8 = max` back. Nothing else in the game ever sees
   the changed limits.

In automatic mode, on foot, in a gearless vehicle, or when the snapshot does not
validate, steps 3–5 are skipped and the mod is a pure pass-through.

### Why a hook and not the native

`VEHICLE::_SET_VEHICLE_MAXIMUM_AND_MINIMUM_GEAR` (`0xAD1695F626AD9EE8`) writes a
vehicle ECS component, not this clamp, and a script-thread write races the
physics step. The clamp has to be in place for exactly the duration of the
gearbox update, which is what the hook gives us.

### Safety: the snapshot must validate first

Before the first write, and again on every update, the snapshot must look like a
real car gearbox:

- `2 <= count <= 24`
- `0 <= min <= max < count`
- `0 <= engaged < count` and `0 <= wanted < count`
- `reverse` is `-1`, or `0 <= reverse < count`
- handling pointer `+0x08` and ratio pointer `+0x28` are non-null and readable
- `ratio[engaged]` is finite and `0.01 <= abs(ratio) <= 30`

A gearbox that fails this is blacklisted for the session with one log line, so a
different build can never be written to by guesswork.

## Which gearbox is the player's

The update is called for every vehicle, and the calls carry no vehicle handle.
The player's gearbox is found the same way the reference does it: by its throttle.

- The Luau half polls the pad's RT (`vise.input.pad_axis("RT")`, which sees
  `vise-mnk`'s virtual pad for keyboard players) and sends the value to the
  plugin every tick.
- The plugin also knows, from natives, whether the player is sitting in a vehicle
  (`IS_PED_SITTING_IN_ANY_VEHICLE` and not `IS_PED_ON_FOOT`).

Matching, per update:

- `held_shut` = the game is shifting (`engaged != wanted`) or the revs are at
  `>= 95%` of the top; the update's throttle is not the driver's then.
- **Strong evidence**: the pad is partly pressed (`0.05..0.95`) and the update's
  throttle is within `0.1` of it. Adopt that gearbox.
- **Disagreement**: the update's throttle differs by more than `0.1` while not
  `held_shut`. Drop the current candidate.
- The candidate keeps its place until its own evidence fails, or it has not been
  seen for 90 ticks (~1.5 s). Leaving the vehicle clears it.

Traffic never supplies strong evidence (its throttle is AI-driven and does not
track the pad), and coasting never adopts anything, because adoption requires a
partly pressed trigger.

## Gears and reverse

Indices are the game's: `reverse` (usually 0), `first` (usually 1) … `count-1`.

- Upshift: `min(selected + 1, max)`. Refused at the top allowed gear.
- Downshift: `selected - 1`, never below `first` — except from `first` to
  `reverse`, allowed only when
  - a reverse index exists,
  - the player's vehicle speed is under **2.0 m/s**, and
  - `reverse` mode is `gear` (the default).
- Reverse is held like any other gear (`min = max = reverse`), so RT drives
  backwards through the game's own negative ratio. LT stays a brake.
- From reverse, upshift returns to `first`.

Over-rev guard, on a downshift inside the forward range:

```
revs_after = engine_speed * ratio[target] / ratio[engaged]
refuse when revs_after > over_rev_percent/100 * top
```

The refusal is reported to the HUD, which flashes red.

## Settings owned by the plugin

| Setting | Default | Effect |
| :--- | :--- | :--- |
| `enabled` | true | Off = pass-through |
| `start_manual` | false | Mode at load |
| `reverse` | `gear` | `stock` leaves reverse to the game: in 1st the lowest allowed gear stays at the reverse index, so stopping and holding LT reverses as in the base game |
| `over_rev_percent` | 115 | Guard threshold |
| `dry_run` | false | Identify and report, never write |

`hud`, `hud_corner` and `pad_shift` are Luau-only settings; they never reach the
plugin.
