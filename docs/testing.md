# Testing

## Offline (any machine)

```bash
# pure gear/selection/identity logic
cmake -S native -B native/build-linux -G Ninja -DVISE_MANUALS_LOGIC_ONLY=ON
cmake --build native/build-linux
ctest --test-dir native/build-linux --output-on-failure
# or: ./native/build-linux/manuals_logic_tests

# compile the plugin itself (syntax + VISE SDK types; a .so on Linux)
cmake -S native -B native/build-plugin -G Ninja -DVISE_SDK_INCLUDE_DIR=../vise-pr/sdk/include
cmake --build native/build-plugin

# Luau halves (needs the standalone luau CLI)
cd tests/luau && luau run_all.luau

# release trees and zips
./tools/build-release --out dist --allow-missing-native   # source only
./tools/build-release --out dist                          # requires a built .asi
```

## Windows build

From a VS developer prompt (`vcvars64.bat`), or `tools/build-windows.ps1`:

```powershell
cmake -S native -B native/build -G Ninja -DVISE_SDK_INCLUDE_DIR=C:\path\to\VISE\sdk\include
cmake --build native/build
# -> packages\vise_manuals\plugins\vise-manuals.asi
```

Then the offline host check, which must load the plugin cleanly and report that
this host has no hooks:

```powershell
.\build\luau-x64\hosts\offline-demo\Release\vise-sdk-host.exe packages\vise_manuals\plugins\vise-manuals.asi
```

## In game — disposable layer only

Never the layer being played. Use a second managed layer. The plugin needs VISE
with the **`hooks` capability** (SDK ABI 1.6, 0.5.2+). A 0.5.2-packages bundle
built from the 0.5.2 source has it even though its `vise-bundle.json` `features`
list only says `packages`; that list is launcher metadata, not the runtime
capability. The first log line tells you which applies:

```
vise-manuals: hooked the gearbox update (rva 0x5199c60); starting in automatic
vise-manuals: this host has no function hooks; nothing to do
```

### 1. Dry run first

Set, for that layer only:

```
VISE_MANUALS_DRY_RUN=1
VISE_MANUALS_LOG=1
VISE_MANUALS_START_MANUAL=1
```

Drive at a steady *part* throttle (about a third). In `vise.log` you should see
once a second:

```
vise-manuals: car=yes gearbox=0x000001A2B3C4D5E0 gear=2 engaged=2 wanted=2 rpm=2400 throttle=0.34 mode=manual writes=0
```

What to check:

- `car=yes` only while sitting in a vehicle (not on foot, not in a bike menu).
- `gearbox=` fills in within a second or two of driving, and stops changing. If
  it keeps switching between addresses, the throttle match is not holding.
- `gear=` follows your shift taps, `engaged=`/`wanted=` follow the game's own
  shifts, `rpm=` tracks the tach.
- `writes=0` — dry run never touches the box.

If `gearbox=` stays `(nil)` while you drive at part throttle, the pad's RT is not
reaching the mod: check `vise.input.pad_connected()` and that the pad is the one
the game is using.

### 2. Then for real

Unset `DRY_RUN`, keep `LOG=1` for the first session. Checks, in order of
importance:

1. **A gear is held.** Shift to 3rd at low speed and accelerate: the car stays in
   3rd, bogs, and pulls to the redline. The game's limiter cuts it — the mod does
   not.
2. **A shift takes time.** A tap changes the display at once but `engaged` lags,
   and the car's own shift feel (torque cut, clutch) is unchanged.
3. **Too-early upshift bogs**, holding a gear through a corner works, and a
   downshift brings the revs up.
4. **A refused downshift** (try 5th → 1st at speed) flashes the display red and
   leaves the gear alone.
5. **Automatic is untouched.** M (or the car menu) back to AUTO and the car drives exactly as
   before, including stock kickdown.
6. **LT is only ever a brake.** Stop in 1st and hold LT: the car brakes and
   stays in 1st. It does not creep backwards.
7. **Reverse is a gear.** Stop, tap down from 1st → `R` on the display, then RT
   drives backwards. This is the behaviour most likely to need adjustment: if R
   will not engage, or engages but RT does nothing, set `reverse = stock` in the
   menu and report what you saw.
8. **Traffic and other cars are normal.** No traffic car should ever hold a gear.
9. **Electric/no-gear vehicles** are left alone (`gears` in telemetry, and no
   writes in the log).
10. **On foot nothing changes**, and no shift taps are taken while walking.

### 3. Leaving the car

The mod writes nothing after the gearbox update returns, so there is nothing to
restore. `writes=` stops climbing when you park.

## If something is wrong

- `vise-manuals: no gearbox hook, …` — the game build is not 1.0.2.1, another
  plugin hooks the same function, or VISE is older than ABI 1.6. Nothing is
  written.
- `car=yes` but `gearbox=(nil)` — no identification; see the throttle note above.
- A crash: nothing in the detour allocates or calls out, so the first thing to
  check is another plugin hooking the same function, then the game build.
- Any doubt: `VISE_MANUALS_DRY_RUN=1` reproduces the read-only behaviour without
  touching the gearbox.
