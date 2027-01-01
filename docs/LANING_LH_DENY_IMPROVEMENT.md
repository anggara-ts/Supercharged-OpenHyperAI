# Laning last-hit / deny improvement (design)

Status: design for **#71** (laning LH/deny/stand-off), **#386** (no-wave back-off), **#340** (deny timing). Not implemented until broken into PRs with in-game checks.

Think rate (note of 2027-01-01): "about 3 Hz" for the laning `Think()` in this document is low. A mode's `Think()` runs 5 to 6 times a second (`docs/TICK_AND_PERFORMANCE.md`, "The three clocks"; the look gap of 0.17 s median in section 5 says the same). About 3 times a second is the clock of `GetDesire()`.

## Goals

1. **One timing pipeline** for every hero: pick, walk-in, wind-up release/cancel, and deny use the same ETA and HP-at-land math (`Fu.GetAttackProDelayTime`, `LastHitTiming.Predict`, `LastHitRules.Classify` with **1.5×** early buffer).
2. **Stand where the math can still win**: default wait position should not routinely force `walk-skip why=too-late` for in-lane ranged heroes (e.g. Puck vs longer-range mid).
3. **Deny parity**: ally creeps under **50% HP** use the same pick/score/walk rules as last hits, with deny-specific hero/tower harass gates (`deny_timing.lua`).
4. **FPS-safe**: no full-wave `Predict` every frame; keep heavy work on ~3 Hz laning Think plus per-frame timing only while `_lhTiming` / deny arm is active.

## Non-goals

- Per-hero LH scripts (exceptions stay small: Clinkz bonus, Sniper walk-in term, buggy-hero overlay).
- Replacing Valve modes or adding a 1000-range scan every frame for all creeps on all bots.
- Perfect human-style projectile denial for every chip hit (improve predict, not simulate full combat).

## Current architecture (what we keep)

| Piece | Role |
|--------|------|
| `mode_laning_generic.lua` | Creep lists (enemy **800**, ally **1200**), `GetBestLastHitCreep` / `GetBestDenyCreep`, `WalkInTooLate`, `LaneStandOff`, Think priority (free-wave → no-wave → deny → LH → lh-prep → wait spot). |
| `last_hit_rules.lua` | Pure math: turn rates, **EARLY_HITS = 1.5**, `WalkTooLate(expect, death)`, creep value, wind-up cancel policy. |
| `last_hit_timing.lua` | Per-frame arm/release/cancel; `DeathEta` (creep DPS, heroes optional); `Predict` + tower shot. |
| `deny_timing.lua` | Deny pick with hero-aware `DeathEta`, walk/harass skip, same timing module. |
| `lane_lh_prep.lua` | Step to edge of sub-50% creep when idle (safe spot rules). |
| `lane_no_wave.lua` | Back off when our wave is gone / dying; `denyLast` for one timed deny on last ally creep. |
| `lane_tower_rules.lua` | Close stand-off (**≤425** range, cap **300**), creep aggro pull bait. |

Hero files add harass/escape only; they do not own creep classification.

## Failure modes (evidence)

1. **Stand-off vs walk-late** — `LaneStandOff()` = `max(attackRange, 250, furthestEnemyAttackRange)`. Ranged-vs-longer-range sits **500–700** from creeps; `WalkInTooLate` uses `delay > DeathEta` with **no slack**, so picks are dropped before any walk-in (`[SHy-LH] walk-skip why=too-late`, dist ~550–700, game ~141 Puck).
2. **Think rate vs prep** — Laning Think ~**3 Hz**; `lh-prep` can place the bot at a safe edge while the next pick still fails walk-late because death estimate uses **current** DPS but bot is still far (`[SHy-LANE] lh-prep` large `dist`).
3. **No-wave vs last creep** — `#386` backs off on `wave=dying` before a walk-in last hit on the remaining enemy creep; `denyLast` only covers **one allied** creep deny, not enemy LH on a dying wave.
4. **Ranged farm safety** — Close stand-off + creep aggro pull is **short-range only** (#356). True ranged cannot pull wave; they depend on stand-off that often conflicts with (1).
5. **Deny walk-late** — Same `WalkTooLate` / `deny-skip why=walk-late` when standing at harass-shaped wait spot.

## Unified model (target behaviour)

For each lane creep `c` in scan set (enemy + ally under deny threshold):

```
delay   = GetAttackProDelayTime(bot, c)     // walk, turn, wind-up, projectile
death   = DeathEta(c, …)                    // LH: mostly lane units; deny: + heroes when in range
landHp  = Predict(c, damage, delay, …)
class   = Classify(landHp, ourHit, …)      // nil | "early" | "sure"
```

**Pick** — Among `class ~= nil`, maximize: sure > early, creep value − walk penalty, earlier `delay` (`LastHitRules.BetterPick`).

**Walk gate (revised)** — Replace binary `expect > death` with a **slack function** of range and class:

```
slack = f(attackRange, class, harassed)
open walk-in if expect <= death + slack
```

Suggested pure rules (tune in `last_hit_rules.lua` + tests):

- **In attack range** (`distance <= attackRange + pad`): always allow pick if `class` is set (walk penalty 0); walk-late should not apply.
- **Out of range, sure**: `slack = min(0.25, 0.15 * (delay - turnTime))` — small grace for think jitter.
- **Out of range, early**: stricter: `slack = 0` or only if `death - expect >= EARLY_MIN_MARGIN` (e.g. wind-up length).
- **Harassed** (`LastHitRisk` / deny harass): no extra slack; optional **ranged-only** “LH from current spot” when already in range (existing rule at &lt;60% HP).

**Stand position (revised)** — Derive wait spot from the **best upcoming pick**, not only `furthestEnemyAttackRange`:

```
target = best creep with class ~= nil and expect <= death + slack_walk
       OR sub-50% creep for lh-prep
if target then
  spot = edge(bot, target, attackRange) clamped by harass safe line
else
  spot = LaneStandOff()  // current formula, but see "ranged cap" below
```

**Ranged cap (outranged but not short-range)** — When `furthestEnemyRange > attackRange` and `attackRange > SHORT_RANGE`, cap stand-off at:

`min(currentStandOff, attackRange + CREEP_FRONT_PAD)` (~100–150)

so the bot sits **one attack range** behind the wave front, not at the enemy’s range. Harass-safe adjustment still applies (`lane_lh_prep_rules` safe point). This is the main fix for Puck-style mids without giving Sniper/Viper the melee pull path.

**Melee / short-range** — Unchanged: `CloseStandOff`, creep aggro pull (#356), `CreepWaitSpot` when safe.

## Phased implementation

### Phase 1 — Walk gate and in-range correctness (#71)

**Files:** `last_hit_rules.lua`, `mode_laning_generic.lua` (`WalkInTooLate`, `GetBestLastHitCreep`), `deny_timing.lua` (mirror walk skip).

**Changes:**

1. `WalkInTooLate`: if `distance <= attackRange + creepRadius`, return false (never walk-skip in range).
2. Add `LastHitRules.WalkSlack(delay, death, walk, class, attackRange)`; use in LH and deny walk skip.
3. Unit tests in `tests/test_last_hit_rules.lua` for slack edges.

**Verify:** `<!-- expect: seen>=1; why!=too-late -->` on `[SHy-LH]` for ranged mid with many walk-skips at dist &lt; attackRange+100; CS by 5:00 up vs baseline log; no new spam.

### Phase 2 — Ranged stand-off cap (#71)

**Files:** `mode_laning_generic.lua` (`LaneStandOff`), `lane_tower_rules.lua` (pure `RangedStandOffCap`), `lane_lh_prep_rules.lua` if prep uses stand-off indirectly.

**Changes:**

1. New pure function: when not `CloseStandOff` and `attackRange > SHORT_RANGE` and outranged, `standOff = min(standOff, attackRange + PAD)`.
2. Log throttle: `[SHy-LANE] stand-cap old= new= furthest=`.

**Verify:** Puck (or any forced ranged mid) spends more time within `attackRange+200` of enemy creeps without standing at enemy max range; LH attempts increase; harass deaths not worse (HP at 3:00, death count).

### Phase 3 — Prep and proactive walk-in (#386 item 2 + #71)

**Files:** `lane_lh_prep.lua`, `mode_laning_generic.lua` Think order.

**Changes:**

1. When `lh-prep` selects a creep, **arm** `LastHitTiming` walk phase immediately if `class` is sure/early and `expect <= death + slack` (same as pick).
2. Optional: if best pick is walk-only and `death - expect < 0.4s`, issue **one** move toward edge this think (don’t wait for prep slot at end of Think).
3. Align prep `CREEP_SCAN` with laning enemy list (800 vs 1600) to avoid targeting creeps the picker never sees — or raise enemy list to **1000** once (`GetNearbyLaneCreeps`) if PerfAb neutral.

**Verify:** `lh-prep` lines with `dist` decreasing before hit; fewer walk-skips on prepped creep; `[SHy-LH] release` after prep.

### Phase 4 — Dying wave last hit (#386)

**Files:** `lane_no_wave_rules.lua`, `lane_no_wave.lua`.

**Changes:**

1. When `wave=dying` and one enemy creep remains with a **sure** LH (`GetBestLastHitCreep` or lightweight sure-only check), **pause** back-off for up to `DEATH_WINDOW` (e.g. `death + 0.3`) or until swing armed.
2. Symmetric: if only enemy creeps left and one is LH-able, don’t `no-wave-back` until walk-in refused or creep dead.
3. Keep tower / deep-tower / harass abort paths.

**Verify:** `[SHy-LANE] no-wave-back wave=dying` not immediately followed by missed LH on that creep; game mid lane “one creep left” scenarios.

### Phase 5 — Optional: ranged “soft” wave pull (design only until measured)

**Idea:** If outranged, harassed at stand-off, and wave is **on enemy side** of bot, A-click enemy hero once and step back (reuse `lane_aggro_step` geometry) for **attackRange > SHORT_RANGE** only when `CloseStandOff` false and cooldown. **Requires PerfAb** — aggro logic is extra API per think.

**Default:** off or short-range only (#356); enable only if Phase 2 insufficient.

## FPS budget

| Work | Frequency | Budget rule |
|------|-----------|-------------|
| `GetNearbyLaneCreeps(800/1200)` | ~3/s per bot in laning | OK today |
| `GetBestLastHitCreep` loop | ~3/s × creeps in list | Keep; no nested 1600 scan per creep |
| `Predict` per creep | same | Already dominant cost; don’t add second full predict pass |
| `last_hit_timing` | per frame when armed | Only when `_lhTiming` or deny equivalent active |
| lh-prep `CREEP_SCAN 1600` | ~3/s when idle | Consider 1000 to match picker after measurement |
| Phase 5 aggro | extra | PerfAb required before merge |

No cache of creep lists across frames (per #251 / frame_cache policy for hero validity, not creep lists).

## Testing strategy

1. **Pure:** extend `tests/test_last_hit_rules.lua`, `tests/test_lane_lh_prep_rules.lua`, `tests/test_lane_no_wave_rules.lua` for slack, stand cap, dying-wave pause.
2. **Stub:** `tests/decision_trace.lua` or dedicated trace for “Puck at 600 dist, creep dies in 0.5s” pick/walk decisions (no new CI on maintainer machine per AGENTS.md — CI on push).
3. **Game:** lineup Puck + longer-range enemy mid; tracker items with `<!-- heroes: puck -->`, grep `walk-skip`, `lh-prep`, `no-wave-back wave=dying`, `[SHy-LH] minute` got/missed.

## Issue / PR mapping

| Phase | Issue | PR scope |
|-------|--------|----------|
| 1 | #71 | `fix(laning): walk-late slack and in-range picks` |
| 2 | #71 | `fix(laning): ranged stand-off cap when outranged` |
| 3 | #71 + #386 | `fix(laning): lh-prep arms timing and walk-in` |
| 4 | #386 | `fix(laning): dying wave enemy last hit before back-off` |
| 5 | #71 | `feat(laning): optional ranged aggro step` (optional) |

Deny-specific hero/tower logic stays in **#340** / `deny_timing.lua`; Phase 1 mirrors walk slack only.

## Open questions (maintainer)

1. **Slack numbers** — Start conservative (Phase 1) or tune from game 141 log replay (`node tools/log-slice.js`)?
2. **Enemy creep scan 800 → 1000** — Accept one API change in Think for slightly better picks?
3. **Phase 5** — Worth complexity vs playing safer at capped stand-off?

---

*After implementation, mute proven noisy logs via `verify.js mute-suggest` and tick #71 / #386 task items with game number.*
## Review and suggested changes (2026-12-14)

Reviewed against the code on test/next 671159b and the laning part (t<=600) of games 138-140
(`local/match-logs/game-138_dire-win.log`, `game-139_radiant-win.log`, `game-140_dire-win.log`). Two readers: the lead
and an independent second review. Where the lead's first draft was wrong, the correction is noted.

### Facts to fix in this doc

- **No "game ~141 Puck".** No game 141 exists yet and no Puck played in games 138-140. Failure mode 1 needs a real log
  line, or should say it is a hypothesis.
- **#340 and #356 are merged PRs, not issues.** The cards are #71 (laning) and #386 (no-wave back-off; its PR #387 is
  still in testing).
- **Phase 1.1 is already in the code.** The walk gate only runs when `GetUnitToUnitDistance(bot, creep) > attackRange`
  (`mode_laning_generic.lua:759-760`): a bot in range is never walk-skipped. (The lead's draft counted skips with
  `dist<=150` and found none; that count is empty by construction.)
- **Phase 3.3's premise is false.** `CREEP_SCAN = 1600` in `lane_lh_prep.lua` is the threat scan (creeps that would
  target the bot at the spot). The prep targets come from the picker's own 800 / 1200 lists. (The lead's draft also
  misread it.)
- **Phase 3.1 is close to dead code.** Prep only runs after the pick returned nil or a safety gate refused it.
- **"Mirror slack into deny" reverses a tested rule.** Deny already has the opposite margin: `DenyRules.WalkInSkip`
  skips when `expect + WALK_MARGIN (0.3) > death` (`deny_rules.lua:224-226`, game 103), with its own discrete-hit
  estimator (`DenyRules.DeathTime`).
- **The Phase 1 verify rule cannot work.** Field rules apply to every matched line (`tools/verify.js`), and the walk-skip
  line always prints `why=too-late`, so `why!=too-late` fails on the first skip.

### Where last hits are really lost (games 138-140, cores pos 1-3, laning)

| Bucket | Count | Detail |
|---|---:|---|
| Got | 337 | |
| Missed, no attack launched | 105 | 83 walk-ins, the creep lived a median 1.03 s after the order; 32 after a cancel |
| Missed, attack launched | 133 | at least 52 creep dead before our hit landed, at least 30 hit landed and the creep lived (early release too soon), 51 unclear |
| Walk-skip (never tried) | 114 | |

- **Opened attempts lose more than the walk gate refuses.** Opening more walk-ins with slack adds to the 105 bucket
  unless the estimate is fixed first.
- **Success falls with the hit's delay.** The core success rate by `expect=` is 0.66 (<=0.6 s), 0.64, 0.54 and 0.41
  (>1.2 s). For example Muerta 49/64 at a median 0.54 s, Bex 18/37 at 1.10 s.
- **Likely cause (unverified):** `Predict` counts only projectiles in flight and creeps already winding up, one hit each
  (`combat.lua` ~441-489), while the walk gate projects full DPS (`last_hit_timing.lua` ~280-296). For a 1.1-1.35 s hit
  the pick opens late and the gate then closes it.
- **Walk-skips sit at the edge of range.** Against each hero's base attack range (game data), 99 of 202 skips are within
  60 of it and 121 within 100 (Visage median +13, Kunkka +15, Phantom Lancer +15, Disruptor +20).
  - **Cause:** lh-prep parks the bot at `range + boundingRadius + 40` (`lane_lh_prep.lua` ~47-51, `EDGE_PAD`), which the
    picker then reads as a walk-in.
  - **Not a fix:** about 120 of 152 ranged skips would still be late with zero walk, so a blanket in-range exemption
    mostly buys wasted swings.
- **Supports:** 222 backup attempts, 24 taken, 108 the core took, 90 lost by both.
  - **Techies' `got=2`:** this is the backup design (16 of 23 skips have `backup=1`), not the walk gate.
  - **Overcounted `missed=`:** a support's `missed=` also counts creeps the core took (`last_hit_timing.lua` ~504-511).
- **Denies:** 233 got, 297 missed, 104 dropped, and 412 `deny-skip why=walk-late` (median 216 past range, against 67
  for last hits). The biggest miss buckets are in range with `phase=off`: 45 killed by a creep, 40 by a hero.

### Revised plan, in priority order

1. **Calibration log first, no behaviour change.** On `[SHy-LH] walk-skip`, add `over=` (distance minus attack range),
   `class=` and `pred-hp=`. When a skipped creep dies, print `[SHy-LH] skip-result eta= real= err= killer=`.
   - **Why:** this shows whether `DeathEta` is biased and whether any slack would have won a hit.
   - **Measure:** `<!-- expect: seen>=20 -->` on `skip-result`, then read the `err=` spread by hand.
2. **One definition of "in range".** A pure `LastHitRules.InRange(dist, range, radius)`, used by the walk gate
   (`mode_laning_generic.lua:759` and the other picks), `deny_timing.lua`, `last_hit_timing.lua` and the lh-prep edge,
   so the prep spot is inside that definition.
   - **Why:** about half the skips are bots standing on their own prep spot.
   - **Measure:** `[SHy-LH] walk-skip` with `<!-- expect: seen>=1; over>60 -->`.
3. **One damage projection.** Classify last hits with the deny-style hitter model over the whole delay, and use it in
   place of hp/dps in the walk gate. It adds per-creep work, so put it behind a `PerfAb` switch (AGENTS.md).
   - **Why:** the success rate falls with delay (above).
   - **Measure:** core `got/(got+missed)` by `expect=` bucket against the 59% baseline, plus a new `lead=` field on
     got/missed (seconds between the order and the predicted death).
4. **Explain the walk-ins that never swing.** Log why the walk phase ended without an attack:
   `[SHy-LH] walk-end why=dead|not-sure|rearm|mode`. Fix after reading it (105 core misses of unknown cause).
5. **Slack only if step 1 shows `real > eta` systematically,** sized to the measured error. Never in deny without
   re-reading game 103's reason for `WALK_MARGIN`.
6. **Support lane as its own card:** the 90 backups lost by both the core and the support.
7. **Phase 2 (ranged stand-off cap): drop, or limit it to range gaps over 150** (Sniper, Dragon Lance).
   - **Why:** in games 138-140 the widest gap was 150 (Razor 475 against 625), so the cap would move a bot 50 at most.
     It also puts an outranged hero inside the enemy's range every wave.
   - **Gate and measure:** an HP / recent-harass gate, measured on HP at 5:00 and lane deaths as well as CS.
8. **Phase 4 (dying wave): after #387 merges.** `NoWave.Think` already runs before the pick and pauses on
   `swingOut` / `denyLast`; Phase 4.2 contradicts #386's purpose. First add `lh-open=0|1` to `no-wave-back`
   (68 `wave=dying` lines in games 138 and 140).
9. **Phase 5: leave out.**

### Unverified

- **Attack reach:** whether hull radii add to the engine's attack range, and the creeps' `GetBoundingRadius`.
- **Cause of the undercount:** the `Predict` undercount (above) is a likely cause, not a proven one.
- **In-game ranges:** they can be above the base value (Templar Assassin), so `over=` is overstated for such heroes.
- **The "late with zero walk" count:** it assumes 300 move speed and full-range projectile flight.
- **Skipped creeps:** whether they were taken later is not matched creep by creep.
- **Actual stand-off distances:** the periodic `standoff=` line is absent from these logs.
- **Game 139:** why it has no `no-wave-back` lines.

## Follow-up review: additions and disagreements (2026-12-14, after game 141)

I re-counted the review's figures independently from games 138-140 (`[SHy-LH]` lines with `t<=600`, parser over
`got|missed` / `walk-skip` / `deny-skip`): 337 got, 238 missed (105 no-launch, 133 launched), walk-ins 83 and 95,
success by `expect=` 0.66 / 0.64 / 0.55 / 0.42, 202 `walk-skip` lines against 213 counted skips, and 412
`deny-skip why=walk-late`. The review's numbers stand. The additions below are what I would change in its plan, and
the code facts are from test/next `00e0629`.

### Where I would do it differently

1. **Size the walk-in problem first; a slack scalar cannot fix it (review step 3, extended to the gate).** Of the
   178 core walk-in misses, `took=`/`expect=`/`gap=` split them: **38 died before the planned hit**, 73 are inside
   the look gap (neither), and **67 had our hit land and the creep live**. Both error directions are present at the
   same size, so one `slack` trades one bucket for the other. 64 of the 67 were `early=yes`, and early and sure
   walk-ins convert at the same rate (56.1% of 335 early against 56.3% of 71 sure): the early buffer is not buying
   walk-in hits. Apply the one projection (review step 3) to **`WalkInTooLate` as well as the pick**: the gate
   compares `delay` with a full-DPS `DeathEta` (`last_hit_timing.lua:278-296`) while the pick counts in-flight hits
   (`combat.lua:441-489`), and that disagreement is exactly the two-sided error.
2. **Ask for `range=`, not `over=`.** `walk-skip` already prints `dist=` (`last_hit_timing.lua:582`) and
   `deny-skip` too (`deny_timing.lua:372`), so `over` is a subtraction; what a log cannot recover is the hero's live
   range (items, talents).
3. **`killer=` on a skipped creep would be a prediction, not an observation.** The deny line's `killer=` is
   `DenyRules.DeathTime`'s projected killing hit, read while the creep lives, with the bot's own swing excluded
   (`deny_timing.lua:715-735`). No engine kill/damage event is proven (`InstallDamageCallback` is untested,
   `docs/BOT_API_RUNTIME.md:54`). For a skip probe log `alive=0|1` at `eta` and `gone=` (seconds after the skip), and
   label any projected killer `pred-killer=`.
4. **Probe skipped creeps per frame, not at the laning look.** `took=` is seen at the next look: games 138-140 have a
   look gap of median 0.17 s and p90 0.33 s (the `gap=` field), the same size as the slack to be tuned (0.1-0.25 s).
   A 3 Hz probe cannot resolve the effect it is measuring. Keep the skip records in `last_hit_timing` (its `Tick`
   runs every frame) and print the summary from the mode think.
5. **Deny needs its own numbered step.** The review correctly drops "mirror slack into deny", but leaves deny with no
   plan although deny `walk-late` skips (412) are twice the last-hit walk-skips (213). Its largest miss buckets are in
   range with `phase=off` (45 killed by a creep, 40 by a hero): at the last look no per-frame timing was on the creep
   (`deny_timing.lua:731-735`), so the 3 Hz Think's swing decided it. `phase=` is a real state (in the test/next games 138 and
   140, 253 of 374 laning deny attempts print `off`, against 18 `attack`, 50 `released` and 36 `decided`), so it can be
   counted. Log why the
   watch ended (`phase-end why=` beside `deny-cancelled=`), re-arm on every pick, and run the same skip probe on
   denies.
6. **Name every existing "in range" boundary in review step 2.** They are: the walk gate `dist > attackRange`
   (`mode_laning_generic.lua:759`), the prep spot `attackRange + creepRadius + 40` (`lane_lh_prep_rules.lua:19`,
   `lane_lh_prep.lua:50`), and `Fu.GetAttackProDelayTime`'s own walk term (`attackRange + projectileOffset/1.2`
   ranged, `attackRange + 50` melee, travel clamped to `attackRange - 32`, `combat.lua:419-437`). The new
   `LastHitRules.InRange` should be the delay function's own boundary, with a test that the delay's walk term is 0
   exactly when `InRange` is true; otherwise step 2 adds a fourth.

### Answers to points the review left open

- **`standoff=` absence is explained, not unverified.** The line is muted: `^%[SHy%-LANE%] t=%S+ %S+ pos=%d` in
  `bots/lib/systems/global_overrides.lua:27`; it prints every 20 s (`LogLaning`, `_laneLogAt = now + 20`). A stand-off
  measurement PR must lift that mute, and a new line must not carry a `pos=` field or it is muted too.
- **Game 139 has no `no-wave-back` lines because it is the release build** `2026.12.05-310`
  (`[SHy-BUILD] commit=release`), which predates #386 (`c47ead8f`, 2026-12-13) and the camp pull (`395a243e`,
  2026-12-14; game 139 also has 0 `[SHy-PULL]` lines). Games 138 (`64496b0`) and 140 (`671159b`) are test/next, so
  pooling 139 with them mixes builds; each number should say which build it came from.
- **The 150-wide range gap behind "drop Phase 2" was measured before items.** `furthestEnemyAttackRange` reads live
  `GetAttackRange()`, so Dragon Lance, Hurricane Pike and range talents widen it later in the game. If Phase 2 is
  revived, gate it on the live gap and the harass/HP state, not only on the hero.

### Game 141: the Puck lines failure mode 1 was missing

The review said no game 141 existed and no Puck played in games 138-140. Game 141 has since been played on test/next
(`00e0629`) with a Puck at pos 2, so failure mode 1 now has real lines:

```
[SHy-LH] t=36  puck walk-skip creep-hp=64  expect=1.81 death=1.68 dist=669
[SHy-LH] t=45  puck walk-skip creep-hp=87  expect=1.48 death=1.45 dist=555
[SHy-LH] t=264 puck walk-skip creep-hp=229 expect=2.06 death=1.74 dist=889
```

Puck's base range is 550, so `t=45` (5 past range, 0.03 s late) is a bot on its prep edge; `t=36` and `t=264` are
119 and 339 past range and 0.13 / 0.32 s late (the last against a creep at 3.4 hits of 67 damage). So the problem is
real but **not routine**: 3 skips in the game. Puck's lane was lossy for other reasons: 23 attempts, 11 got, 16
`early=yes`, and 9 of its 12 misses are creeps at 147-261 HP against 63-72 damage that died 0.43-2.0 s after the order,
i.e. the projection, not the walk gate. That supports doing the projection (review step 3) before the stand-off (Phase 2).

## Corrections to the follow-up review (2026-12-14, Claude, rechecked with Fable)

This section does not edit the sections above. It rechecks the follow-up review's numbers and reasoning against the
logs and the code, says which hold, and corrects the ones that do not. Where the first review (Claude + Fable) was wrong,
that is said too.

### Data and method

| Game | Build | Log | Used for |
|---|---|---|---|
| 138 | test/next `64496b0` | `local/match-logs/game-138_dire-win.log` | last hits, denies |
| 139 | release build of main `8da398c` (`[SHy-BUILD] version=2026.12.05-310 commit=release`) | `game-139_radiant-win.log` | last hits only; no #386 / #409 code (see below) |
| 140 | test/next `671159b` | `game-140_dire-win.log` | last hits, denies |
| 141 | test/next `00e0629` | `game-141_*.log` | the Puck lines only |

- Laning only: lines with `t<=600`.
- "Core" is pos 1-3.
- Last-hit attempts are the `[SHy-LH] ... got|missed` lines, with their fields `expect=` (planned hit time after the
  order), `took=` (seconds from the order to the creep's death, read at the next look), `gap=` (time between laning
  looks), `launch=` (`-1`: no attack released) and `early=yes|no`.
- Skips are `[SHy-LH] walk-skip why=too-late` lines and the per-minute `walk-skip=` counts.
- Denies are the deny `got|missed|dropped` lines with `phase=`.
- The counts were made with a Node script over those lines (kept outside the repo); every figure below can be
  recounted from the fields named.

### Numbers that hold

- **Core walk-in misses:** 178 (83 that never launched + 95 that launched), games 138-140.
- **`early=yes`:** 64 of the 67 creeps the follow-up puts in "lived" had it.
- **Conversion rates:** walk-ins convert at the same rate early or sure: 188 of 335 early (56.1%) against 40 of 71 sure
  (56.3%).
- **Look gap (`gap=`):** median 0.17 s. Its p90 is 0.33 s on core lines (0.30 s on all got/missed lines).
- **Deny `phase=` counts (games 138 and 140):** off 253, attack 18, released 50, decided 36.
- **Puck (game 141):**
  - The three walk-skip lines are exact and are the only three in the game.
  - Base attack range 550 (game data, `npc_dota_hero_puck.txt`).
  - 23 attempts, 11 got, 16 `early=yes`.
- **Code facts that hold:**
  - The `standoff=` summary is muted (`global_overrides.lua`, pattern `^%[SHy%-LANE%] t=%S+ %S+ pos=%d`).
  - Game 139 is the release build, with 0 `[SHy-PULL]` lines.
  - The commit dates of `c47ead8f` (#386) and `395a243e` (#409).
  - The recount line: 83 and 95 walk-ins, 213 counted skips.
- **The `InstallDamageCallback` citation holds.** The `WasRecentlyDamagedByHero` bullet in `docs/BOT_API_RUNTIME.md`
  ends with "`InstallDamageCallback` is untested (#122)". An earlier reading in this thread called it a bad citation;
  that was wrong (the line had been read only in part).

### Corrections

1. **"67 had our hit land and the creep live" is wrong for 28 of them.**
   - **What the log shows:** those 28 have `launch=-1`, so no attack was released. Only 39 of the 67 swung.
   - **Why it matters:** the argument "both error directions are present at the same size, so one slack trades one for
     the other" rests on this bucket. With 39 the "lived" side is smaller, and the never-swung walk-in becomes a larger
     share of the losses (see the plan below).
2. **The 38 / 73 / 67 split uses uneven cut-offs.**
   - **The rules it used:** "died before" is `took + gap < expect`, but "lived" is `took - gap > expect + 0.1`. The
     extra 0.1 s is not stated.
   - **With even cut-offs** (`took - gap > expect`) the split is **38 / 60 / 80**.
3. **Puck, game 141: "9 of its 12 misses ... at 63-72 damage" should be 8 of 12, at 63-71 damage.** The ninth (t=539)
   is a 102 HP creep against 72 damage. The 0.43-2.0 s death range holds for the 8.
4. **"i.e. the projection, not the walk gate" is not shown for Puck.** 5 of those 8 high-HP misses never launched
   (`launch=-1`): the walk-in ended without a swing, which neither the projection nor the gate explains on its own.
5. **"The early buffer is not buying walk-in hits" does not follow** from equal conversion rates. Early and sure picks
   are different sets of creeps (early picks are creeps above one hit of HP), so equal rates say nothing about what
   those creeps would convert at without the early buffer.
6. **"Deny walk-late skips (412) are twice the last-hit walk-skips (213)" compares different units.**
   - **The two counts:** 412 is throttled `deny-skip` log lines (at most one per 3 s per bot), pooled over games
     138-140. 213 is unique creeps per minute from the `walk-skip=` counts.
   - **Game 139 is in the pool,** which the same section says not to mix with test/next games.
   - **Compared in the same unit** (throttled lines, test/next games 138 + 140, `t<=600`): 303 `deny-skip why=walk-late`
     lines (147 + 156) against 141 `walk-skip why=too-late` lines (67 + 74), about 2.1x. So the number was wrong, not the
     conclusion: deny keeps its own step (PR #432 review, recounted).
7. **The deny filter is not stated.** The `phase=` counts are over 374 attempts: games 138 and 140 have 457 deny
   attempts, and 83 `dropped` are left out. Of the 253 `off`, 101 were got, 121 missed and 31 cancelled.
8. **"Re-arm on every pick" is already in the code.** `DenyTiming.Order` (`deny_timing.lua`, `X.Order`) arms the watch
   on every order. `phase=off` means the laning Think stopped picking that creep, not that the watch failed to arm.
   - **Not shown:** "the 3 Hz swing decided it" is an inference, and 101 of the `off` attempts were still got.
9. **The "in range" boundary list misses one.** Besides the walk gate (`mode_laning_generic.lua`, `dist > attackRange`),
   the prep spot (`lane_lh_prep_rules.lua`, range + bounding radius + `EDGE_PAD` 40) and `Fu.GetAttackProDelayTime`'s
   walk term (`combat.lua`), there is the early-swing check in `last_hit_timing.lua` (`attack range + the creep's
   bounding radius`, line 1144 on test/next `671159b`). `LastHitRules.InRange` should replace all four.

### Superseded lines in the first review

- "No game 141 exists yet and no Puck played in games 138-140": true when written. Game 141 (test/next `00e0629`) has a
  pos 2 Puck, and failure mode 1 now has three real lines (above).
- "Game 139: why it has no `no-wave-back` lines": answered. It is the release build, which has neither #386's change
  (`c47ead8f`, still only on PR #387's branch) nor the camp pull.

### The plan after all three reviews

1. **Calibration log, no behaviour change.**
   - **Log:** for every skipped creep, record when it really died against `DeathEta`, probed every frame (the skip
     record kept in `last_hit_timing`'s per-frame `Tick`, printed from the mode Think). A 3 Hz probe has the same error
     as the slack it would tune.
   - **Fields:** `alive=0|1` at the estimate and `gone=` (seconds after the skip); any projected killer as
     `pred-killer=`, not `killer=`.
   - **Measure:** `<!-- expect: seen>=20 -->`, then read the error spread by hand.
2. **Explain the walk-ins that never swing.**
   - **Why:** 83 core walk-in misses in games 138-140 never released an attack (`launch=-1`); the 28 above are part of
     these 83, not extra (PR #432 review: the first version of this line counted them twice as 111). Game 141 adds 5 of
     Puck's 8 high-HP misses as a separate example.
   - **Log:** `[SHy-LH] walk-end why=dead|not-sure|rearm|mode`. Fix after reading it.
3. **One shared "in range" (`LastHitRules.InRange`)** for the four boundaries above, with a test that the delay's walk
   term is 0 exactly when it is true.
   - **Measure:** walk-skip lines carry `range=` (the live range, items and talents included) so `dist - range` can be
     read.
4. **One damage projection** for the pick and the walk gate. It changes decisions on purpose, so the `PerfAb` harness
   (script time, no decision change) cannot measure it; its cost can be (see the design section, 8).
   - **Measure:** core `got/(got+missed)` by `expect=` bucket against the baseline (0.66 / 0.64 / 0.54 / 0.41 in games
     138-140), per build.
5. **Slack only if step 1 shows `real > eta`,** sized to the measured error. None in deny (`DenyRules.WALK_MARGIN`,
   game 103).
6. **Deny as its own step:** log why a deny watch ended (`phase-end why=`), and run the step 1 probe on deny skips too.
7. **Phase 2 only for wide range gaps** read live (`furthestEnemyAttackRange` from `GetAttackRange()`: items and talents
   widen it), with an HP / harass gate, measured on HP at 5:00 and lane deaths as well as CS.
8. **Phase 4 after #387 merges;** first add `lh-open=0|1` to `no-wave-back`.

Every count should name its game and build: games 138, 140 and 141 are test/next builds and game 139 is the release
build, so pooled figures mix code.

## Design: one formula for last hit and deny (2026-12-14, Claude, after the PR #432 discussion)

Status: a design and a hypothesis. Plan steps 1 and 2 are implemented as logs only (PR #432: the `eta-check` probe in
`bots/lib/systems/hp_timeline.lua` with the pure timeline in `hp_timeline_rules.lua`, and `walk-end` in
`last_hit_timing.lua`); no decision reads the timeline yet. It replaces the "Unified model" slack function and the Phase 1 rules at
the top of this file (left unedited). The current logs carry no hitter state, so nothing here can be replayed on the
walk-ins that never swung (83, games 138-140) or swung and outlived `expect=` (47, DeepSeek's
recount on PR #432, not rechecked); the calibration log (plan step 1) is what tests it.

### 1. The physics: one HP timeline per creep

For a creep `c` at time `now` (`t` is seconds from now):

- `H0` is `c:GetHealth()` and `r` is `c:GetHealthRegen()`.
- **Hitters `h_i`**, our own hits left out. Each has `hit_i` (its damage after armour, `GetActualIncomingDamage`),
  `first_i` (seconds until its next hit lands) and `interval_i` (seconds per attack; none for a projectile in flight).
  - Attacks in flight: one hit each, `first` = distance / projectile speed.
  - Units attacking `c`: `first` = next release (last attack + seconds per attack, or the remaining wind-up) + flight
    for a ranged unit or tower.
  - Which units count is policy (table in section 3).
- **HP over time:** `hp(t) = H0 + r*t - (sum of hit_i landing at or before t)`.
- **`D`**, when the creep dies without us: the first landing that takes `hp` to 0. It is built on
  `DenyRules.DeathTime`'s queue (horizon `DEATH_HORIZON` 6 s), which needs two additions: the regen term, and a read of
  the HP at a given `T` (today it returns the death time and the HP just before the killing hit).
- **Our hit:**
  - `T`: when it lands, from `Fu.GetAttackProDelayTime` (turn or cooldown, wind-up, walk, flight).
  - `A`: its damage after armour.
  - `hpT`: the HP left just before it lands, every landing before `T` counted.

The decision is the same for last hit and deny:

| Case | Condition | Action |
|---|---|---|
| too late | `D_e <= T + m` | no walk-in, no swing (the walk gate) |
| sure | `D_e > T + m` and `hpT_l <= A` | swing |
| early | `D_e > T + m`, `hpT_l > A` and `hpT_e <= EARLY_HITS * A`, and something hits `c` | start the swing; the per-frame wind-up watch times or cancels it |
| wait | `hpT_e > EARLY_HITS * A` | hold |

`_e` and `_l` are the early and late bounds (section 2). `m` is the margin (section 3). `EARLY_HITS` is 1.5 (`last_hit_rules.lua`, maintainer, game 063); "something hits `c`"
is today's rule (`DenyRules.Classify`, game 102).

**What changes:** the walk gate and the pick read one `D` and one `hpT`. Today they disagree:
- **The walk gate** (`LastHitTiming.DeathEta`) spreads the creeps' and towers' DPS evenly over time.
- **The pick** (`LastHitTiming.Predict` via `Fu.GetTotalAttackWillRealDamage`) counts wind-ups and projectiles inside
  the window, with scale factors that shrink the window by level (`0.99 - level/300`, `0.98 - level/200`,
  `0.9 - level/150` in `combat.lua`).
- **Deny** already uses the queue; last hit would join it.
- **The pick's own terms go with its sum:** the `+0.8` HP in `Predict`, the `- 1` in `OthersKill`, the level scale
  factors, the `towerShot` term and the 0.2 s last-attack filter. Dropping them is a behaviour change, part of what
  step 4 measures; `towerShot` (a tower shot landing first) becomes an ordinary hitter in the queue.

### 2. Two bounds, not one biased estimate

`DenyTiming`'s `unitHitter` reads an attacker that has not swung for a full attack as releasing now ("the early end,
so a walk-in is not opened on it"). That bias is safe for the too-late test, but wrong for "does our hit kill": it
makes `hpT` look lower than it will be, so a sure swing lands on a creep that lives. So the timeline is built twice:

- **Early bound** (`D_e`, `hpT_e`): an idle attacker releases now. Used for **too late**: do not walk in on a creep
  that may already be dead.
- **Late bound** (`D_l`, `hpT_l`): an idle attacker releases only after a full wind-up from now. Used for **sure**:
  `hpT_l <= A`, our hit kills even if the others are slow.
- **Between the bounds:** the uncertain band is a creep with `D_e <= T + m < D_l` (skipped, though the late bound has it
  alive) or `hpT_e <= A < hpT_l` (an early swing, not a sure one). Today's two functions land on opposite sides of it. The calibration log decides which way to lean; nothing in the design picks a
  direction now.

The reviews disagree on the direction:
- **Fable's hypothesis:** `Predict` undercounts.
- **DeepSeek:** the 47 swung walk-ins that outlived `expect` show an overcount.
- **Neither is shown:** 64 of the 67 "lived" were `early=yes` picks (28 of the 67 never swung), and an early pick starts
  above one hit by design.

### 3. Policy: what differs between last hit and deny

| | Last hit | Deny |
|---|---|---|
| Creep | enemy lane creep | allied lane creep below `DenyRules.DENY_HP` (0.49) at the order. The engine refuses the order above half HP; whether an early swing that starts above half and lands below is accepted is unverified (comment at `DENY_HP`). |
| Hitters | our lane creeps and towers; allied heroes' swings through `AllySwings` with the #309 position rule | enemy lane creeps and towers; enemy heroes read by `HeroNextHit` when in range (`precise`, game 106) |
| Margin `m` | 0 until the calibration log shows a bias | `WALK_MARGIN` 0.3 s for walk-ins (game 103). In range, the enemy-hero race rules stay as they are: `InRangeHero` (`BEAT_MARGIN` 0.25, games 108-109) and `HeroCloseRelease` (`HERO_CLOSE`, `HERO_CLOSE_BEAT`, `HERO_CLOSE_NEAR` and their floors). |
| Early start | `EARLY_HITS` 1.5, something hitting | the same |

Policy layers stay outside the formula, unchanged, so merging the physics does not silently change them:
- the #309 position yield;
- the backup behind a core (`BACKUP_MARGIN` 0.15);
- the deny-or-hit choice;
- the harass gate (`HARASS_SECONDS` 2);
- the cancel caps (`MAX_EARLY_RESTARTS`, `CANCEL_CAP`, `CANCEL_DROP` 2 under creep aggro, #223) and the decided-release
  recheck (`RECHECK_CANCEL`);
- the pick score (`KIND_VALUE`, `WALK_PENALTY` 1.5).

Not modelled for last hit, as today: an enemy hero's deny of its own creep.

### 4. One "in range"

`InRange(bot, c)` is true exactly when `Fu.GetAttackProDelayTime`'s walk term is 0:
- ranged: `dist <= range + offset / 1.2` (offset 39, or 59 for an intelligence hero);
- melee: `dist <= range + 50`.

The delay function has exceptions that `InRange` must keep or change on purpose:
- Sniper gets no walk term at any distance, so "walk term is 0" would make him always in range: for him `InRange` uses
  the ranged formula and the delay function's exception stays a delay-only rule.
- Templar Assassin takes the ranged branch whatever her range.
- A range of 321-325 gets both walk terms (ranged above 320, melee below 326).

The four boundaries in correction 9 move to it, and a test pins that the walk term is 0 if and only if `InRange`.
Whether the engine measures attack range between hull edges (so the bounding radii count) is unverified; that is why
the boundary is the delay function's own, not a new radius.

### 5. When it is re-evaluated

- **At the laning look (about 3 Hz):** the pick and the walk gate. The look gap is 0.17 s median and 0.33 s p90 (games
  138-140), the same size as the margins.
- **Every frame:** once a swing is armed, the wind-up watch in `LastHitTiming.Tick` / `DenyTiming` re-reads `hpT_l`
  and `D_e` and releases or cancels, as it does today with its own sums.
- **Not modelled:** an attacker that retargets or dies after the snapshot, a new attacker arriving, and creep aggro
  switching to a hero. These are the expected sources of the error that the margins absorb.

### 6. Calibration: what sets the margins

- **Before the timeline drives anything,** log it next to today's decision: `[SHy-LH] t=<s> <hero> eta-check
  kind=lh|deny dec=sure|early|skip T= De= Dl= hpTe= hpTl= A=`, with the per-frame probe (plan step 1) adding the creep's real death
  time and its real HP at `T`.
- **Read:** the signed errors `De - real`, `Dl - real` and `hpTl - hpT_real`, by `expect=` bucket and creep class.
- **Set:**
  - the last-hit `m` from the spread of `De - real` (0 if centred);
  - the deny `WALK_MARGIN` re-checked against the same numbers;
  - which bound the uncertain band follows.

### 7. What the formula does not explain

The 83 core walk-in misses that never released an attack (`launch=-1`, games 138-140) are not a timing error. The
`walk-end why=` log (plan step 2) comes before the formula, and its answer may change step 4's scope.

### 8. Cost and rollout

- **Cost:** two hitter queues per candidate creep per look. That is a few hitters each, and `DeathTime` caps at 200
  steps.
- **Rollout:**
  - **Cost (step 1):** the shadow `eta-check` timeline is built only when a creep is first ordered or skipped (once per
    creep per bot, at most 6 open, laning phase only), not per creep per look, so its cost is bounded by construction
    and it carries no `PerfAb.Define` (which could not merge). If step 4 builds the timeline per candidate per look,
    that version gets the `PerfAb` measurement.
  - **Behaviour (step 4):** switching the pick and the walk gate changes decisions by design, which the harness does
    not allow. It is measured per build across games: core CS by `expect=` bucket against the baseline in plan step 4,
    each figure naming its build.
  - No cache across frames (AGENTS.md "Per-frame answers").
- **Order inside the plan:**
  - step 1 logs `eta-check` (no behaviour change);
  - step 2 adds `walk-end`;
  - step 3 adds `InRange`;
  - step 4 switches the pick and the walk gate to the timeline;
  - step 5 sets `m` from step 1.
