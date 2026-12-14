# Changelog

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
