# The car menu entry (feature branch)

Branch: `feature/car-menu-toggle`. Off `main` at 0.1.2.

## What changed on this branch

- **The B+X bind is gone.** `controls.luau` no longer reads a combo, and there is
  no `mode` action from the pad at all. B and X are plain shift taps (or the game's
  own car actions, on a hold). The two combo tests are replaced by tests that the
  buttons never switch the mode.
- **One place switches the mode.** `set_manual(value)` in `main.luau` is now the
  only path: the VISE menu toggle, the M key, and the car menu entry all call it.
  M is still read in `read_input` as `key_mode_just`; `main` turns it into
  `set_manual(not manual)`.
- **A place for the car menu.** `scripts/lib/carmenu.luau` asks for
  `vise.gameui.vehicle_menu.add_action{ id, label, on_select }` and, when that is
  not there, logs one line and returns false. The rest of the mod is unchanged.

## The menu being targeted

The vehicle menu: the one that opens in a car and rolls windows down, opens the
trunk and hood, and turns lights on. It is built by the game's own UI scripts,
not by VISE, and VISE 0.5.2 has no API that adds a row to it. What VISE does have
today (`docs/ui/` in the VISE repo):

| API | What it is | Why it is not this |
| :--- | :--- | :--- |
| `vise.gameui.pause_row` | a row in the pause menu | wrong menu |
| `vise.gameui.prompt` | a world interaction prompt | not a menu row |
| `vise.gameui.page` / `notice` | game-styled pages and toasts | not a menu row |
| `list_menu_helpers` | the game's vertical list menu, drawn by us | a second menu, not the car one |

So the row has to come from somewhere new. Two routes, in the order worth trying:

### Route A — add a `vehicle_menu` bridge to VISE (Luau level)

The clean one, and the one `carmenu.luau` already speaks:

```lua
vise.gameui.vehicle_menu.add_action({
    id = "vise_manuals_toggle",
    label = "Manual gearbox",        -- or a text label the game localises
    on_select = function() ... end,
}) -> handle with :remove()
```

Where it would live in VISE: `plugins/luau/src/game_ui*.cpp`, next to the pause
rows, plus the `vise.d.luau` declarations and the validator. Debugging it needs
the row builder inside the game (Route B) anyway, so start there.

### Route B — native hook on the car menu's row builder

Needed if the menu is a fixed script table rather than an API call.

1. Find the menu's own strings in the game image on the Windows box: the labels
   for the window/door/trunk rows, and the menu's title. `findstr` over
   `game_scarlett_master.exe` for the label text, then the label **hashes** the
   scripts pass (`joaat` of the label name) are the anchor.
2. In the VISE profile, `hooks.*` entries name functions by RVA + expected bytes.
   Look for the function that builds the row list: it reads the array of row ids
   and calls the generic row renderer the pause menu also uses. Cross-reference
   the pause-row code VISE already hooks (`core/src/game_ui.cpp`) — the car menu
   is very likely the same renderer with a different row source.
3. Hook that builder, append one row from the plugin, and hand its selection to
   the mod through the existing event bus (`vise:manuals.settings` with
   `{"manual": ...}`), so no new protocol is needed.
4. Guard it exactly like the gearbox hook: expected bytes, a dry-run flag, and a
   fault that turns the row off without touching the rest of the menu.

## What to check first tomorrow

1. `vise.log` on a test drive: `vise-manuals: this VISE has no vehicle menu
   bridge; use M or the VISE menu` — expected today, and it proves the rest of the
   script loaded.
2. Dump what the host actually exposes: a one-line debug script that walks
   `vise.gameui` and logs its keys and value types. That is the cheapest way to
   see whether a bridge already exists under another name.
3. Only then decide Route A or B. The branch is deliberately shaped so that the
   toggle already goes through `set_manual`, and the entry point is one call.

## Out of scope on this branch

- Removing M. It is the only switch that works before the menu row exists.
- Moving the shift taps into the car menu. The user asked for the manual⇄auto
  switch there; shifting stays on B/X taps and PageUp/PageDown.
