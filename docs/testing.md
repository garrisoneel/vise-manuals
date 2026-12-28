# Testing

## Offline (any machine)

```bash
# pure gear/selection logic, no game, no Windows
cmake -S native -B native/build-linux -DVISE_MANUALS_LOGIC_ONLY=ON
cmake --build native/build-linux
ctest --test-dir native/build-linux --output-on-failure

# Luau pure suites (needs the standalone luau CLI)
cd tests/luau && luau run_all.luau
# or: ./tools/check-luau.sh
# Without the CLI, the suites can also be loaded through VISE's
# `vise-offline-demo.exe --watch <dir>` (copies of the suites under lib/,
# requiring the pure modules by name); current result: 64 passed, 0 failed.
```

```powershell
# Windows x64: build the plugin + native logic tests
.\tools\build-windows.ps1 -ViseSdk "$HOME\gta\vise-0.5.2-release\sdk\include"
# -> packages\vise_manuals\plugins\vise-manuals.asi

# run the native logic tests (current build: 411 checks, 0 failed)
.\native\build\Release\manuals_logic_tests.exe
```

The helper uses the Visual Studio generator (`-A x64`); don't pass `-G Ninja`
on this toolchain. `tools/build-windows.ps1` wipes and reconfigures
`native/build`.

**Offline SDK host check** (loads the plugin and expects the host to report that
it has no function hooks):

```powershell
& "<path-to-vise>\build\hosts\offline-demo\vise-sdk-host.exe" `
    (Resolve-Path .\packages\vise_manuals\plugins\vise-manuals.asi).Path
```

Expected tail:

```
vise-manuals: this host has no function hooks; nothing to do
vise-manuals: shutdown
VISE SDK host finished.
```

**Release trees and zips**:

```powershell
python tools\build-release --out dist                  # package + flat trees and zips
python tools\build-release --out dist --allow-missing-native   # source-only check
```

The flat tree rewrites `"@/assets/..."` paths to `"assets/vise_manuals/..."` and
copies `scripts/assets/vise_manuals/`; check the zip contains both
`bin/scripts/lib/vise_manuals/*.luau` and `bin/scripts/assets/vise_manuals/`.

## In game — GTA VI 1.0.2.1 on VISE 0.5.x

The plugin needs VISE with the **`hooks` capability** (SDK ABI 1.6, 0.5.2+). A
0.5.2-packages bundle built from the 0.5.2 source has it even though its
`vise-bundle.json` `features` list only says `packages`; that list is launcher
metadata, not the runtime capability.

The first log line tells you which applies:

```
vise-manuals: hooked the gearbox update (rva 0x5199c60); starting in automatic
vise-manuals: this host has no function hooks; nothing to do
```

### 1. Dry run first

Set these environment variables for the runner:

```
VISE_MANUALS_DRY_RUN=1
VISE_MANUALS_LOG=1
```

`VISE_MANUALS_DRY_RUN=1` is read by the native plugin before the script loads
and suppresses all gearbox writes. `VISE_MANUALS_LOG=1` enables the once-a-second
summary line on every path — manual in a car, automatic (full gauge or not) and
on foot — so the dry-run flow prints it in automatic too (`car=yes … mode=auto
writes=0`; `gear=-1 engaged=-1` when no snapshot is read). `VISE_MANUALS_START_MANUAL=1` is a native-only default; the Luau
script sends its saved settings on load and can override it, so use the in-game
menu for `Start in manual`.

Sit in a car (the exact link works at rest; a partly pressed RT is only needed
for the fallback scored finder). In `vise.log` you should see:

```
vise-manuals: exact gearbox 0x... (C10 0x... + 0x10) from the player's vehicle 0x...
```

and once a second (with `VISE_MANUALS_LOG=1`):

```
vise-manuals: car=yes gearbox=0x000001A2B3C4D5E0 gear=2 engaged=2 wanted=2 rpm=2400 throttle=0.34 mode=manual writes=0
```

What to check:

- `car=yes` only while sitting in a vehicle (not on foot, not in a bike menu).
- The `exact gearbox` line appears once per car and keeps the same address for
  that car. If instead you see `exact fail veh=... ecs=... handling=... gearbox=...`,
  the exact pointer chain broke; the log shows which step failed.
- `gear=` follows your shift taps; `engaged=`/`wanted=` follow the game's own
  shifts; `rpm=` tracks the engine (engine speed / top speed from the gearbox
  update's arguments).
- `writes=0` — dry run never touches the box.

### 2. Then for real

Unset `VISE_MANUALS_DRY_RUN`, keep `VISE_MANUALS_LOG=1` for the first session.
Checks, in order of importance:

1. **Exact link.** Sit in a car: `vise-manuals: exact gearbox ... (C10 ... +
   0x10)` appears in `vise.log`; the address stays stable for that car.
2. **A gear is held.** Switch to manual, shift to 3rd at low speed and
   accelerate: the car stays in 3rd, bogs, and pulls to the limiter. The game's
   limiter cuts it — the mod does not.
3. **A shift takes time.** A tap changes the HUD number at once (it shows the
   selected gear), but `engaged` lags and the car's own shift feel (torque cut,
   clutch) is unchanged.
4. **Too-early upshift bogs**, holding a gear through a corner works, and a
   downshift brings the revs up.
5. **Downshifts are left to the game.** Try 5th → 1st at speed: the gear is
   selected and the game's own rev limiter decides what happens; there is no
   mod-side refusal.
6. **Automatic is untouched.** B+X back to AUTO and the car shifts and kickdowns
   exactly as stock; traffic cars shift normally too. With the default full
   gauge the auto HUD still shows speed, live tach, engaged gear, fuel and
   engine condition with **AUTO** dim; with `hud_style = indicator` the gear
   card hides in auto and on foot and shows only the gear number in manual.
   In automatic the plugin's read-only snapshot/log may still resolve the exact
   link for the gauge, but `writes=` and shifting stay stock (no clamp).
7. **Changing cars resets the gear; switching from automatic keeps the gear.**
   While in manual, exit and enter another car (even one moving in 3rd): the new
   car starts in 1st / its lowest allowed forward gear. The same holds for
   getting back into the *same* car after leaving it on foot in manual — park in
   5th, get out, get back in: it starts in 1st, not 5th. By contrast, driving in
   automatic in 5th/6th and pressing B+X or M enters manual in that same gear
   (reverse becomes 1st); switching to manual on foot and then entering a car
   starts that car in 1st. **Re-identify car** (F4 → VISE Manuals) in manual or
   in automatic logs `exact gearbox cleared (re-identify car)` followed by a
   fresh `exact gearbox 0x...` line, keeps the current gear and leaves
   `identified` true (the input-debug strip is not red).
8. **Near-stop rolls to 1st while braking; LT reverse is stock.** Drive in
   2nd–6th above the re-arm speed (default 1.0 mph), then brake to a crawl:
   once the car is at/below the roll speed (default 0.5 mph) while LT is past
   the brake threshold (default 75% LT) and RT is at or below 25%, the gear card
   rolls straight to 1st so the car can actually reach a full stop. Coasting at
   a crawl without braking (or with RT pressed) should keep the current gear,
   and pressing the brake at the crawl should then roll to 1st. Hold LT: the
   car backs up through the game's own reverse path. While moving, LT is still
   only a brake. Tapping up while stopped/creeping should hold the chosen gear
   until you move above the re-arm speed and slow again. There is no RPM/idle
   stall downshift anymore; telemetry/log has `rpm`/`brake` but no `idle_rpm`.
   **Tuning:** in F4 -> Extensions -> VISE Manuals cycle `Near-stop roll`,
   `Re-arm above`, `Roll brake` and `Roll max throttle` (values apply
   immediately and are saved); setting `Roll brake` to 100% disables the roll.
   If the roll triggers too early or too late, adjust `Near-stop roll` and/or
   `Roll brake`.
9. **Phone/call temporarily uses automatic.** In manual on the highway (say 6th),
   open the phone or start a call: the HUD hides, B/X are released (B can end the
   call), and the car shifts automatically while on the phone. End the phone/call:
   the card returns in manual, holding whatever gear the car is in now (e.g. 1st
   at a stoplight, 6th still on the highway).
10. **Gun out temporarily uses automatic.** In manual in a car (or on foot then
    entering a car), draw a gun: the HUD hides, X reloads again (and B is not
    captured), and the car shifts automatically while the gun is out. Lower the
    weapon: manual resumes in whatever gear the car is in now. Pulling out a
    melee weapon should not trigger this; telemetry shows `weapon_out`.
11. **Traffic and other cars are normal.** No traffic car should ever hold a
    gear; automatic traffic shifts normally.
12. **One-gear vehicles behave as automatic.** In a car with only one forward
    gear (telemetry `single_gear: true`, e.g. `gears` minus `first` <= 1), even
    with manual selected: no compact indicator card, B/X are released to the
    game (no capture, no shifting), shifts do nothing, and the stock
    transmission drives normally. The full gauge still shows speed, fuel, engine
    condition, gear and MAN/AUTO. Switching to a multi-gear car resumes manual
    in 1st.
13. **Electric/no-gear vehicles** are left alone (`gears` in telemetry, and no
    writes in the log).
14. **On foot nothing changes**, and no shift taps are taken while walking.
15. **B/X and menus.** While driving manual with `pad_shift = b_x` (the
    default), B/X taps shift and do not trigger the game's own car actions. Open
    pause, map, phone and the VISE menu: B/X work in those menus and release
    back to the game; closing the menu does not cause a shift. The gear card
    hides while any of those menus/calls is open. With `pad_shift = dpad` or
    `none` (menu **Pad shift: ...**), B/X stay with the game even in manual
    (`masked` is false in the debug strip) and the B+X mode combo still toggles
    manual/automatic; the change applies at once.
16. **Shop and list menus.** Drive manual into a Pay 'n' Spray / auto shop / mod
    shop and open its menu: the HUD hides, B/X navigate the shop normally (no
    button capture, no gear shifts, no shift on close), and once the shop menu
    closes the HUD returns in manual with the same selection. Do the same at a
    service station (REFUEL / REPAIR / BACK vertical list menu): the HUD hides
    and B backs out of the list; closing it resumes manual normally. Also check
    a text/message prompt that opens the phone directly into the text app: the
    HUD hides, B/X are released and the car runs stock automatic while it is
    open, then manual resumes in the current gear when the phone closes.
17. **HUD styles, toggle and corners.** In F4 → Extensions → VISE Manuals the
    **HUD: ...** action cycles `Full gauge -> Gear indicator -> Off` (saved and
    applied immediately). `Full gauge` (default): round dial in a corner; the
    other three corners can be tried by editing `hud_corner` in saved settings.
    `Gear indicator`: the pre-2.0 deep-purple/pink compact card with a steady
    accent and only the selected gear number, shown only in manual in a car.
    `Off`: no HUD at all. Old saved settings with `hud: false` start on `Off`.
18. **Full gauge checklist.** In a car (manual and automatic):
    - Dial: muted GTA VI-leaning palette (restrained sage gear ring, warm sand
      fuel/MANUAL, soft coral redline/refusal, warm whites), numbered ticks
      0..N in thousands (centred, including 1), minor ticks, redline band near
      the top end, needle follows revs smoothly (~30 Hz updates). Centre disc
      shows the selected gear (manual) or engaged gear including R (automatic).
      **MANUAL** (lit sand) or **AUTO** (dim) appears in exactly one place, left
      of the gear disc; `MPH` on the right. There is no shift light / pink pill.
    - Digital MPH sits inside the lower dial in three fixed digit slots: at
      0 mph two dim zeros and a bright 0; at 1–9 mph two dim zeros and one
      bright digit; at 10–99 mph one dim zero and two bright digits; at 100+
      all bright. Digits stay in the same columns the whole time (no horizontal
      shifting, no ghosted zero behind the tens digit).
    - **FUEL** and **ENGINE** appear in separate semitransparent rounded chips
      under the dial with dark pill backgrounds, never overlapping and never
      changing width; the percentages are right-aligned and update about 4
      times a second. The inner curved bar is fuel (muted coral→sand→sage) and
      the outer bar is engine condition (sage healthy, sand worn, coral low);
      damage a car to see engine % drop. `--` appears if a sensor is
      unavailable.
    - A refused upshift at the top allowed gear turns the centre gear ring
      coral briefly; revving to the redline changes no accent/pill because the
      shift light is gone.
    - Gauge hides on foot, behind pause/map/phone/call/direct phone screens,
      VISE menu, shop menus and the service-station REFUEL / REPAIR / BACK list,
      with a gun out, and in automatic when LB or any D-pad direction is held
      for 0.5 s (returns 0.5 s after release; quick taps do not hide it). In
      manual the same prompt latch also hides the compact card and releases
      B/X. In a one-gear car the full gauge still shows speed/fuel/engine/gear.
19. **HUD and D-pad/LB prompts (compact indicator).** With `hud_style =
    indicator`, manual in a car shows only the gear number in the
    deep-purple/pink glass card; auto, on foot, one-gear cars and gun-out hide
    it. The pink accent is the shift indicator light: dim below the redline
    margin, steady from 500 rpm before the redline, flashing 0.2 s on / 0.2 s
    off within 100 rpm of the redline, and steady in the top gear; the accent,
    border and gear number turn soft coral-red when a shift is refused (an
    upshift at the top allowed gear). The border and gear number never blink,
    and the first gear number shown is centred from its first
    frame. Hold LB or
    **any D-pad direction** in the car: a quick tap under 0.5 s should leave
    the card and B/X alone (D-pad shift taps still shift). Hold past 0.5 s: the
    card hides and B/X are released to the game (for example a mission option
    like autotrigger should be selectable with X/B). Release: the card stays
    hidden and the prompt gate stays active until 0.5 s after release (waiting
    for the game's prompt/wheel rows to finish animating out), then the card
    returns and B/X driving input resumes; no gear shift should happen from the
    prompt press/release. Re-pressing during that 0.5 s keeps the prompt active.
20. **Input debug.** `Input debug` (menu toggle, off by default) shows the
    diagnostic strip when needed (`CT` should track `RT`) and includes
    `RPM xxxx / yyyy (zz%)`.
21. **FPS sanity check.** Compare standing on foot in auto, manual, and with
    the `vise_manuals` package removed/disabled (still running VISE). On foot in
    manual the detour now returns every traffic gearbox before reading memory
    and the tick skips pause/shop/weapon/pad-axis work, so this package should
    cost near zero there. With `hud_style = indicator` or `off`, automatic
    in a car also keeps the minimal heartbeat tick; with `full` it runs the
    full-gauge in-vehicle work (30 Hz telemetry, 4 Hz link/sensors, 10 Hz
    auto UI checks, cached HUD drawing); compare FPS against the previous 2.0
    build and against `indicator` to see the remaining cost. If FPS stays low
    with the package disabled, the cost is VISE itself or another mod.

### 3. Leaving the car

The mod writes nothing after the gearbox update returns, so there is nothing to
restore. `writes=` stops climbing when you park. Leaving a car clears the exact
link and selection; entering another car in manual resets to its lowest forward
gear.

## If something is wrong

- `vise-manuals: no gearbox hook, …` — the game build is not 1.0.2.1, another
  plugin hooks the same function, or VISE is older than ABI 1.6. Nothing is
  written.
- `vise-manuals: exact fail ...` — the exact vehicle → gearbox pointer chain
  failed validation or a step was unreadable; the fields `veh`, `ecs`,
  `handling`, `gearbox`, `rd`, `ok`, `cnt`, `min`, `max`, `eng`, `want`,
  `first`, `rev`, `h`, `r` show where it broke. In manual the scored throttle
  finder is the only fallback.
- `vise-manuals: exact gearbox unavailable; using the scored finder` — the exact
  link dropped after previously working; the fallback is active.
- `vise-manuals: gearbox read faulted (N); ...` — a guarded gearbox read
  faulted; at 8 faults the mod turns itself off for the session.
- `vise-manuals: manual mode` / `vise-manuals: automatic mode (pass-through)`
  — real mode changes received from the script.
- `vise-manuals: phone/call/weapon ended; resuming manual in the current gear`
  — the temporary-auto gate (phone/call or weapon lowered) cleared while in a car
  in manual; the plugin is waiting for a fresh snapshot before re-arming the
  clamp.
- A crash: nothing in the detour allocates or calls out, so first check another
  plugin hooking the same function, then whether the game build matches 1.0.2.1.
- Any doubt: `VISE_MANUALS_DRY_RUN=1` reproduces the read-only behaviour without
  touching the gearbox.
