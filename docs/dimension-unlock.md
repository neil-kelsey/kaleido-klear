# Dimension unlock rule and unlock ceremony

## Rule (`LevelCatalog.is_dimension_unlocked`)

- **Tutorial** (side branch) starts unlocked.
- **Twinkle Drift** (main section 0) opens when **all 20 Tutorial levels** have a star.
- **Every later main dimension** opens when **every level of the previous dimension has a star**: both
  30-level chapters, all 60 levels (`LevelCatalog.is_dimension_complete(section - 1)`). Finishing only
  the first chapter no longer opens the next dimension.
- **Legacy safety:** a dimension that already has any star stays open (`dimension_has_progress`), and any
  main-path star keeps Twinkle Drift open, so existing players are never locked out of a world they started.
- Develop mode (debug builds) opens every dimension that has levels.

Changed on 15 Dec 2026 (Neil): the previous rule opened the next dimension after the first 30-level chapter.
Upgrading players who had opened a dimension under the old rule but not yet starred anything in it, and
who haven't finished the whole previous dimension, will see it locked again until they do.

## Unlock ceremony

Detection (`GameSession.record_level_stars`): the set of open dimensions is snapshotted before a win is
recorded and compared afterwards; every newly open dimension is queued in
`GameSession.pending_dimension_unlocks` as `{dimension, from, level}` and saved in `progress.json`
(`pending_dimension_unlocks`). Nothing is queued for develop mode, playtests, level-audit play, daily
puzzles / any playlist, or dimensions that were already open (legacy progress).

Routing: on that win the level-complete button reads "Continue" and **Next goes to the dimension map**
(`GameSession.next_routes_to_unlock_ceremony`, used by `Main._advance_to_next_level`).

Map (`DimensionMap`): when the map opens with a pending unlock it plays the ceremony once (even if the app
was closed in between) and then consumes it. Input is blocked while it plays; a tap or Back
fast-forwards to the end state and never opens a tile.

1. 0.35 s hold on the dimension just finished.
2. 1.2 s eased scroll up the path to the new dimension (focus swaps in the last 0.35 s).
3. The padlock opens (shackle lifts and swings clear, `FaVector.draw_lock_opening`, 0.55 s).
4. The lock pops and fades while the diamond fades from disabled to enabled styling (0.6 s) under the
   same diamond confetti as the level-cleared sting (`ConfettiBurst`, shared with `LevelKlearedOverlay`),
   with the existing swoosh and a haptic tick. The CURRENT badge moves to the new dimension.
5. 0.35 s settle, then input returns; the new dimension is highlighted and CURRENT, and tapping it opens it as usual.

Checks: `scritps/tools/dimension_unlock_checks.gd` (rule, detection, persistence, one-shot, exclusions,
routing, map ceremony); the rule itself is also covered by `campaign_layout_checks.gd` and
`tutorial_gate_checks.gd`.
