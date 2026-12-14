# Changelog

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
  (no `xmm0` argument) and ten stack slots. The previous 15-argument signature
  shifted the stack by one slot and forwarded `a7` through `uint8_t`, corrupting
  the shift-timer float. Automatic (and disabled/faulted) now returns the
  original update immediately without reading or writing any gearbox.
- **Changing cars resets to first gear.** In manual, a new car clears the old
  selection and starts from that car's lowest forward gear (mission gear caps
  still win) once its own snapshot arrives.
- **HUD revamp.** GTA VI-inspired dark glass gear card with a warm accent and a
  single centred gear number; hidden in automatic and on foot. The old mode,
  "want" label and rev bar are gone. The HUD also hides through the same UI
  gate as B/X passthrough (pause menu, map, phone, VISE overlay menu).
  Input debug is off by default for new and existing saved settings (settings
  migration), still available in the menu.
- Manual mode never adopts reverse on entry; it starts from the lowest forward
  gear. Reverse is stock again by default (`reverse = stock`), with
  reverse-as-a-gear kept as an opt-in experiment.
- The gearbox detour declares the update's full true 14-argument signature and
  forwards all ten stack arguments. Earlier shorter declarations dropped the
  game's shift timer and clutch inputs (rev in place); the later 15-argument
  one corrupted `a7` (stuck automatic). Both are fixed.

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
