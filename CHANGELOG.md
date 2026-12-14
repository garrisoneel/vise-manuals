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
