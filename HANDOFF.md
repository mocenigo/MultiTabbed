# Handoff — four-side docking implementation

Copyright 2026 Roberto Avanzi. All rights reserved. Distributed under the MIT License.

This document hands off the state of the four-side docking work: what
has landed, what the review process requires next, and the test suite
every phase ships against. It is written to be read with no session
history; the design itself lives in `FOUR-SIDE-DOCKING-PLAN.md`
(approved through 11 review rounds) and is not repeated here.

## Where things stand

- The two-sided docking rewrite shipped through commit `1f5af43`.
  Its S0–S8 checklist ran to completion with every step passing
  (agent-driven synthetic input; the run record lives in the a14d69c
  HANDOFF — `git show a14d69c:HANDOFF.md`), and Phase 2's live
  insertion gap step (S9) passed verified live. The manual-look items
  left over (the close button when the app is inactive, the chevron
  glyphs at real scale) were reviewed by the user and confirmed; the
  user then closed the work. The Rust port in
  `/Users/mocenigo/Code/Programming/MultiTabbed-rs` is complete
  (commit `4582e79`, not pushed).
- The four-side plan was designed and reviewed iteratively by three
  reviewer agents until all approved (round 11); the user settled the
  four open decisions (plan section 6). Plan commits through `a14d69c`.
- **The status bar (the user-requested window-chrome feature) is
  implemented, self-test-verified, and approved through the
  three-reviewer loop** — per-window status bars (hidden at launch)
  with the docking summary as their content, View ▸ Show/Hide
  Status Bar acting on the key window, and the docking bands riding
  the bar: the bottom dock's band sits on the bar's top edge and
  moves with show/hide, the side columns span the shortened surface.
  The architecture: a per-window WindowRootView (lazily installed
  on the bar's first show; StatusBarView + a content area), with the
  docking container (or the plain content view) living in the
  content area — zero engine changes, the bands ride the bar through
  the area's pins. The review loop's folds (two rounds): the
  drop-surface MAJOR (contentScreenFrame, the drop gates, and the
  highlight all read the content AREA once wrapped — the bar is
  chrome by the title-bar argument; the gates additionally gained
  their containment premise, which also closes the pre-existing
  title-bar acceptance); the Tab-Dock-panel and lazy-contract
  guards; and the root-aware install's forced pass (the fresh
  container's zero frame at the first grow — the classic
  contentView assignment sizes synchronously, the adoption does
  not — caught by the PH22c rowAtRest assert after it shipped a
  44 pt sliver row in masked overflow). Self-test: 55 lines
  (the 50 prior + PH22/22d/22e/22b/22c), zero false flags, the
  prior 50 byte-identical; run-to-run byte-identity; zero conflict
  lines; the interactive flows verified (the menu toggle and title
  swap, the band riding the bar byte-exact both ways, the column
  span, the per-window independence across a second window, the
  live drop behavior). **The Rust port is implemented, verified,
  and approved through the same loop** (commit `19cda04`): the mirror
  module `src/window_root_view.rs`, the six controller folds, the
  runtime-built View menu (AppKit injects the tabbing items around
  ours), and the PH22 arm with the flipped-container reads adapted.
  Round 1 CHANGES REQUIRED (Mistral: the summary label never added to
  the hierarchy plus its layout divergence; GLM: a `never_loop` clippy
  ERROR the warning-count evidence could not see) — both folded into
  the exact Swift label mirror (addSubview + centerY/leading-8 pins,
  `secondaryLabelColor`, `ByTruncatingHead`, `summary()` reading the
  label); DeepSeek contributed the `label_installed()` guard required
  at both summaryOk sites (a detached label still returns its
  string). Round 2 APPROVE FOR TESTING from all three, empty
  findings, each after an independent rebuild and suite run. The
  55-line suite byte-identical over the frozen 50-line base, run to
  run; both profiles warning-free; clippy at HEAD's set, zero errors;
  the interactive flows verified with CGEvent drags and AX menu
  presses, including a mechanical A/B capture diff (toggle hide:
  128 rows move).
- **Phase C (carving order) is implemented, self-test-verified,
  approved by all three reviewers, and its interactive checklist
  passed** — the `DockingCarvingOrder` policy enum
  (`.sidesFirst` default, `.topBottomFirst` the exact transpose), the
  container's policy-dispatched `rebuildStructuralPins()` with the
  end-variant store keyed by the carved side, the D8 restructure
  (deactivate-first across both pin sets, all-sides re-clamp, one
  forced pass, all-occupied-chains refit), the drag-session deferral
  (set → defer → land at session end), the `-DockingCarvingOrder`
  launch key, the Dock ▸ "Toggle Carving Order (Debug)" driver with
  `validateMenuItem` state, and the PH20 self-test arm with its
  session-flag seam. The review loop approved in one round (all three
  reviewers APPROVE FOR TESTING on the same tree; six MINOR findings,
  none blocking — the two actionable ones folded in before the
  closure commit: the init default dropped so inheritance is
  compiler-enforced, and PH20's gap given its own opening witness so
  the close cannot pass vacuously; the rest recorded as decisions in
  the plan). Verification: the 46-line base byte-identical to
  pre-change HEAD (the stale phase-a scratchpad line for PH13d was
  HEAD-incorrect; canonical A=135), run-to-run byte-identity (PH17's
  Dictionary print order is the only noise, a pre-existing Phase B
  scaffold), zero conflict lines, and the interactive checklist below
  (launch under both policies, mid-run toggle both directions with
  byte-exact expected geometry, reborn container after dispose,
  real-drag deferral with the lldb toggle landing at drag end).
  Working tree at closure: `MultiTabbed/UtilityDockingLayout.swift`,
  `UtilityDockingController.swift`, `AppDelegate.swift`,
  `FOUR-SIDE-DOCKING-PLAN.md` (status header, PH20/PH21 renumber, D8
  scope note, Phase D's transposed disabled-band probe), this file.
- **Phase B (rows) is implemented, self-test-verified, approved by all
  three reviewers, and its UI-test stage passed** (implementation
  `b9ca171`; the review loop ran three rounds — round 1 found the
  hit-test coordinate-space defect that deadened the right column and
  top row, the missing strip reserves in both thickness writers, and
  the resize-path equality gap; round 2 the unrecovered over-committed
  opposite column, a false doc claim, and the self-test's live-mouse
  exposure; round 3 approved with no findings on the same tree. Fixes:
  `9d8b134`, `7789eb1`; closure `6e30ee5`. The self-test gained
  PH14–PH19, the EQ row arm, the canonical-geometry pin, and the
  mouse guard). **The UI-test pass — the checklist mirrors (row dock
  frame stability; stacking, handles, scrolling, and the no-collapse
  rule in rows; drop discipline; the new region keys via launch
  arguments; the narrowed-window refit and the window-close teardown;
  the cross-axis refit with the end-variant handover; the masking
  hit-test probe) — ran to completion with every step passing and zero
  autolayout conflict lines from the test instances** (the run record
  is the section "Phase B UI-test results" below).
- **Phase A (axis refactor, no behavior change) is implemented,
  self-test-verified, and approved by all three reviewers** (commit
  `c6c25a7`; the review loop ran three rounds — round 1 found the
  insert-path budget defect, round 2 two one-line handoff slips,
  round 3 approved with no findings on the same tree; closure commit
  `b5195f7`). **Its automated-UI-test stage — the S0–S9 checklist
  below — ran to completion with every step passing and zero
  autolayout conflict lines across the whole run** (the run record is
  the section "S0–S9 run results" below). Phase B (rows) is next.

## The process contract (user-mandated)

1. Design first — done (the plan, approved round 11).
2. Implementation in the plan's phases (A through E, plan section 5).
3. After each phase's implementation: **iterative review rounds with
   the three reviewers until no more defects can be found.** A round
   sends the reviewers the phase's commit and asks for a verdict
   (APPROVED FOR TESTING / CHANGES REQUIRED, numbered findings with
   source-line evidence); findings are fixed and the round repeats
   with the same reviewers until all three approve. Do not start the
   next phase before the current one is approved.
4. **Only after the implementation reviews converge: automated UI
   tests** — the S0–S9 checklist below plus the phase's mirror steps
   (plan section 5 lists them per phase).

The three reviewers (reusable agents, reached through
`tools.agents.send_message` by name; they carry the plan from the
design rounds):

- `plan-review-mistral` (mistral-5-flash-sub)
- `plan-review-glm` (glm-5-3-sub)
- `plan-review-deepseek` (deepseek-v4-1-flash-sub)

## Phase A — the axis refactor (landed; in review)

What changed (no behavior change; the plan's D1 delivered):

- `MultiTabbed/UtilityDockingDocument.swift`: `DockOrientation`
  (vertical/horizontal), `DockSide.orientation`,
  `DockSide.opposite(of:)`. The per-side lookups inside the container
  are switches, which the compiler forces open when the top and
  bottom sides join the enum; the per-side ternaries outside it that
  the plan's D5a audit enumerates (the highlight's x, the column
  divider's drag direction and line, the controller's drop test,
  region reads and trap message, the defaults key name) still compile
  unchanged with two cases and would silently misroute with four —
  they are converted by hand in the later phases, per the audit list.
- `MultiTabbed/UtilityDockingLayout.swift`: the `DockOrientation`
  adapter (extents, chain/divider/thickness pins, the stacking
  attribute, drop-midline test, member minimums, thickness floors,
  length constants) — vertical arms carry today's exact arithmetic,
  horizontal arms trap until the row phase; `resizeSubviews` runs two
  sweeps (all thickness re-clamps, then all length refits) with
  constant-derived budgets; event-context length budgets
  (`fitColumn`, `applySeamDrag`) read the side view's own extent
  instead of the container's; `constantDerivedSideLength` holds the
  layout-pass arithmetic; every per-side accessor is a switch;
  `columnDivider(for:)` added; `updateColumnVisibility` and `isEmpty`
  iterate `DockSide.allCases`.
- `MultiTabbed/AppDelegate.swift`: the self-test's resize phases
  (PH3, PH4, PH9, PH12) log `SELFTEST EQ` lines — the resize path's
  acceptance check.
- Review round 1 (all three reviewers, CHANGES REQUIRED) caught that
  the event-context refit budget was read from the side view's
  *unsolved* extent on a fresh container: the insert path's
  `fitColumn` ran before the just-activated chain's first layout
  pass, so back-to-back docks with no runloop turn between budgeted
  against a zero-height column and squeezed the palettes already
  docked. `insert` now forces one layout pass between the chain
  activation and the refit (the plan's discipline for any refit that
  follows structural change — the same pass Phase B's perpendicular
  refit rule prescribes there), and the self-test gained the PH13d
  probe exercising the path.

Acceptance evidence (2027-01-01, `--args -SelfTestDocking YES`, same
restored window frame as the pre-refactor baseline):

- PH0–PH13 and the width logs (W1–W3) reproduce **bit-for-bit**
  against the baseline captured on the pre-refactor tree.
- `EQ PH3/PH4/PH9/PH12: derived == solved` at every phase (100.0 on
  the short window, 442.0 restored), `match=true`.
- PH13d (new, post-fix): three rapid-fire docks on a fresh container
  leave the earlier palettes at their carried heights minus the
  budget's give-back (A=135, B=129, C=171 in the 442 pt window,
  chain fits) — never the 44 pt floor a squeezed budget would have
  produced (A=44, B=44 pre-fix).
- Zero "Unable to simultaneously satisfy constraints" lines; window
  frame identical before and after.

Still owed by Phase A per the plan: the full S0–S9 checklist re-run
(part of the automated-UI-test stage, after the reviews converge).

## Next steps

1. ~~Send the Phase A commit to the three reviewers~~ — done
   (approved round 3, closure `b5195f7`).
2. ~~The automated UI test stage (the S0–S9 checklist below)~~ —
   done (all steps passed; see "S0–S9 run results").
3. ~~Phase B (rows): implement, review loop, UI-test pass~~ — done
   (approved round 3 at `7789eb1`; the UI-test mirrors passed — see
   "Phase B UI-test results").
4. ~~Phase C (carving order): implement, review loop, checklist~~ —
   done (approved round 1; see the Phase C section below).
5. ~~The status bar: implement, review loop, interactive checks —
   Swift and the Rust port~~ — done on both sides (see the
   status-bar bullet above; Rust closure `19cda04`).
6. Phase D (the rail), then E (README/API/HANDOFF).

## The S0–S9 checklist (the base suite; phase mirrors extend it)

Global pass criteria, across the whole run: the unified log
(`/usr/bin/log stream --predicate 'process == "MultiTabbed"'`) shows
zero "Unable to simultaneously satisfy constraints" lines, and the
host window's frame is identical before and after every step that
touches the docking container (S1–S4, S7's docked phases, S8's close,
S9's reorder; in S8's resize step the frame may change only by the
user's own drag) — recorded before/after each. Run in order; after
each step, if anything fails, stop and note it.

0. **S0 — baseline.** The phase's changes are implemented; build into
   `build/DerivedData`. Quit any running instance
   (`osascript -e 'quit app "MultiTabbed"'`; assert `pgrep -x
   MultiTabbed` is empty), `open
   build/DerivedData/Build/Products/Debug/MultiTabbed.app`, assert
   the running binary's path is the DerivedData one
   (`ps -p <pid> -o comm=`). Three floating palettes visible, all
   content inside each panel's viewport, and zero conflict lines
   after launch, before S1. Log stream live; record the window
   frame. Validate the S7 drivers here: relaunch once with
   `open … --args -DockingRightLandingWidth 120` and confirm the
   region took (launch arguments reach UserDefaults even sandboxed —
   no cleanup needed); confirm Dock ▸ Toggle Left Docking (Debug)
   flips the left region and its menu state follows. Validate the
   self-test driver here too: relaunch once with
   `open … --args -SelfTestDocking YES` (per-launch, nothing to clean
   up), read the `selftest` subsystem lines, and check the
   relationships — not the absolute numbers, which follow the
   restored window size: the extended palette gives back exactly the
   uncollapsed growth; the chain bottom stays inside; the short-window
   case squeezes everything to its minimum with the accepted
   overflow; the restored window keeps the squeezed heights; the
   torn-and-redocked palette carries its floating height; the seam
   move keeps the moved stack's sizes and caps them at the floor; a
   middle-seam drag leaves the palettes above the seam untouched; an
   overflow drag leaves the held palette's height unchanged (no
   snap); the bottom palette's uncollapse takes from the palettes
   above when the ones below are at their minimums; the EQ lines read
   derived == solved; the back-to-back docks on a fresh container
   (PH13d) leave the earlier palettes at their carried heights minus
   the budget's give-back, never at the 44 pt floor; the window frame
   is identical before and after; and there are zero conflict lines.
   The run leaves the three palettes docked (at the PH13d probe's
   re-docked heights), so relaunch clean (no argument) before S1.
1. **S1 — frame stability on dock.** Dock the Toolbox by dragging
   into the right edge stripe. The window frame must not change; the
   palette appears at the top of the right column at its floating
   size; no conflict in the log.
2. **S2 — stacking, chevrons, collapse, reordering.** Dock a second
   palette below the first. Each docked chevron sits between the
   close button and the title and reads `⌄` while expanded. Collapse
   both (glyph `›`, header-only); the frame must not change. With
   both collapsed, every divider is inert. Expand the upper palette
   only: the seam between them drags and carries the lower palette's
   30 pt header along, while the bottom handle below the lower
   palette stays inert; collapse the upper one too and both dividers
   are inert again. Expand both; the stack restacks with no gaps. The
   refit: collapse the upper palette, extend the lower one to the
   window's floor with the bottom handle, then expand the upper one —
   the lower gives the growth back and the bottom handle stays inside
   the viewport. Then tear the top palette out and drop it back
   inside the column, below the lower one's midline: it docks below
   it; above the midline: above it. (Once a palette is docked, the
   side's drop region is the column — a drop ~200 pt from the edge,
   in the old stripe zone, correctly refuses.)
3. **S3 — handles and scrolling.** Seam drag between the two
   palettes: the palette above resizes; the one below rides along at
   its size toward the bottom, capping only at the window's floor and
   restoring live when the seam moves back. With a third palette
   docked, drag the seam between the second and third palettes to its
   bottom: the top palette's height must not change; the growth clamps
   at the floor. A seam whose palette below is collapsed drags it
   along at its header height. Bottom handle (grows into free space
   only, never past the floor; inert while its palette is collapsed).
   Column divider (never below the widest palette's width; the
   content keeps its 200 pt strip when the window has room). Then
   squeeze the lower palette below its content height (re-expand any
   palette you collapsed for the passenger check first): extend it
   to the floor with the bottom handle, then drag the seam above it
   further down — the scroller appears and the content scrolls,
   nothing clips; collapse that palette: no conflict in the log;
   expand: the scroll view and its pins return.
4. **S4 — collapsed tear-out and redock.** Collapse a docked palette
   via its chevron, then drag it out mid-window: it comes back
   floating expanded, at least its natural height, with no chevron,
   and its buttons must click. Redock it: the chevron reappears.
5. **S5 — floating resize.** Bottom edge: drag down — the palette
   grows, the top edge stays fixed; drag up — it shrinks; 64 pt
   minimum. Side edges: horizontal resize, content width minimum.
6. **S6 — drop discipline.** First tear every docked palette out (drag
   each out mid-window; none may re-dock mid-drag) so no column
   shifts the boundaries. Drop mid-window: no dock. Drop inside the
   window but just past the stripe (effective width + ~20 pt from
   the edge, ±10 pt tolerance around the visual edge — with nothing
   docked, the effective width is the stripe): no dock. A plain
   click over a stripe: no dock. With two overlapping document
   windows: the front window's stripe wins and the drop docks into
   it. (Setup for the last case: the "+" button creates a tab of the
   same window, not a second window — park a tab with Collect Tab in
   Dock, restore it as a new window from the Tab Dock's context
   menu, and drag the two windows to overlap.)
7. **S7 — programmable regions.** Driven by launch arguments
   (`open … --args -Key Value`, relaunch per case — no cleanup
   needed): (a) `-DockingLeftEnabled NO` — the left stripe never
   highlights and never docks; the right side still docks; relaunch
   clean — left docks again. (b) `-DockingRightLandingWidth 120` —
   the right stripe narrows (a drop ~150 pt from the edge no longer
   docks, ~100 pt does, ±10 pt); the left side keeps 220 (per-side
   isolation). (c) `-DockingRightLandingWidth 5000` — the stripe caps
   at (window width − 40) / 2; a mid-window drop still does not dock.
   (d) With a palette docked on the left, use Dock ▸ Toggle Left
   Docking (Debug): the docked palette keeps working while new left
   drops are refused; toggle back — drops return. (e) Launch with no
   arguments: both sides dock at 220.
8. **S8 — window lifecycle (last; it destroys the docked state).**
   Resize the window with docked palettes, both wider and narrower
   than the columns' total (content follows; the frame changes only by
   the user's own drag; the narrower case squeezes the columns
   without a conflict in the log, and the stack refits so the bottom
   handle stays inside the viewport). Close the window: docked
   palettes tear away and hide; the Dock menu brings them back.
   Relaunch: the window frame is restored; the three palettes come
   back floating — docking state is not persisted.
9. **S9 — the live insertion gap (Phase 2's step, carried forward).**
   With three palettes docked, drag the middle one out and slowly
   across its own column — the stack parts at the slot under the
   cursor and the gap tracks the cursor; release to land it there;
   verify the new order, an unchanged window frame, and zero
   conflict lines. Leaving the column mid-drag closes the gap;
   dropping outside leaves the stack untouched.

Also worth a manual look: the close button's hover/press behavior when
the app is inactive, the chevron glyphs at real scale, scroll behavior
when a palette is shorter than its content, and state restoration
across relaunches.

## S0–S9 run results (Phase A's UI-test stage; all passed)

Agent-driven synthetic input (cliclick gestures, AX reads as ground
truth, screencapture/connector screenshots); every step verified
against the live app with the frame read before/after and
`log show` greps for "Unable to simultaneously" — **zero conflict
lines across the entire run**. Per-step highlights:

- **S0–S3** (driver probes, dock below midline, collapse/expand › ⌄,
  seam drags with collapsed riders, inert dividers, floor refit with
  exact handback, reorder above/below the midline, old-zone refusal,
  seam floor clamps, divider minimum, scroller): all passed. S3's
  per-step numbers predate a context compaction; the pass verdicts
  were recorded before it.
- **S4** (collapsed tear-out/redock): chevron collapse hides the body
  from AX; a collapsed docked palette torn out returns to floating
  at its natural expanded size (111×171) with no chevron and its
  click counter preserved; body buttons click; redock restores the
  ⌄ chevron and docks expanded; the window frame never moved.
- **S5** (floating resize): every edge exact — bottom +103 → 240,
  min-clamp at exactly 64 pt, side edges pin the opposite edge, and
  width clamps at each palette's content minimum (117/121).
- **S6** (drop discipline): mid-window (the band between the two
  stripes) never docks; just-past-stripe drops at 240/250 pt from
  the edge refuse while 5 pt inside docks; plain clicks never dock;
  with two overlapping windows the front window's stripe wins in
  both directions (verified with the tab-park/restore setup).
- **S7** (programmable regions, relaunch per case): left disabled
  refuses and shows no mid-drag highlight while the right still
  docks; width 120 brackets (150/130 refuse, 100 docks) with the left
  keeping 220; width 5000 caps at budget/2 = 308 (318/374 refuse,
  280/298 dock), matching `effectiveLandingWidths` (budget = width −
  40); the Debug toggle keeps a docked-left palette working while
  refusing new left drops, and drops return on toggle-back; no-args
  gives both sides 220.
- **S8** (lifecycle): wider/narrower resizes move the frame only by
  the user's drag, columns re-anchor, a 244 pt squeeze keeps both
  columns alive with handles in the viewport; closing the window
  tears docked palettes away and hides them, and the Dock menu
  brings them back; relaunch restores the open window's frame
  bit-exact (verified with a resized frame) and all palettes come
  back floating — docking never persists.
- **S9** (live insertion gap): with three docked, dragging the middle
  one out compacts the stack; hovering back inside the column parts
  the stack at the slot under the cursor and the gap tracks it
  (captured mid-drag); release lands it in the slot (order
  Inspector→Snippets→Toolbox verified by AX); leaving the column
  closes the gap mid-drag; dropping outside leaves the stack
  untouched.

Non-app findings (input artifacts, kept for the record): the
computer-use connector's drag path is broken (cliclick used instead);
a pre-run mishap dropped a palette over the tab bar (undone by
relaunch); mid-run the virtual display hosting the app disconnected
and macOS stranded the floating palettes offscreen (recovered via
AX position sets — the app could clamp palette frames on
screen-change as a nice-to-have); the window's physical close-button
click did not register once (AXPress worked); one marginal 20 pt
boundary drag mis-docked where long drags dock (boundary probes
need ≥40 pt approaches); after toggling the Tab Dock off, AX kept
two stale duplicate window entries.

## Phase B UI-test results (the mirrors; all passed)

Run against `7789eb1`'s tree, agent-driven synthetic input, zero
"Unable to simultaneously satisfy constraints" lines from the test
instances across the whole run.

- **Row dock, frame stability** (S1 mirror): dock by header drag;
  the band hugs its side's content edge exactly, full width; the
  window frame never moved.
- **Stacking, handles, scrolling** (S2/S3 mirrors, no collapse
  steps): the drop's x-position sets the slot (before/after the
  hovered member's midline); seam grips between members; the
  trailing handle after the last member; the row divider drags both
  ways (the band grew and shrank back); no chevron on row-docked
  palettes, chevron present on column-docked ones.
- **Drop discipline** (S6 mirror): a tear-out releases outside → the
  palette floats and the row compacts; a hover through the content
  (dwell inside stripe territory) never docks — only an in-stripe
  release docks; a deep-stripe re-dock restores the exact order.
- **The new region keys** (S7 mirror, cold relaunch with
  `-DockingTopEnabled NO -DockingBottomLandingWidth 300`; window
  grown so the 300 stripe escapes the per-axis cap): a drop in the
  top's territory between the side stripes refuses (no band, the
  palette stays floating); a bottom drop at depth 250 — beyond the
  220 default — docks (the key took effect); the enabled sides dock
  while one is disabled.
- **Narrowed window and close** (S8 mirror): an edge drag narrows the
  window exactly by the drag; the row's member clamps at its floor
  with masked overflow; the window close (AXPress) tears away and
  hides every docked palette; the frame restores bit-exact across
  relaunches.
- **Cross-axis refit**: a column docked beside a row flips the row's
  near end flush→inset; the seam grip widens a row member; widening
  the column by its divider makes the row's member give width back
  (the floored trailing member holds, the member with giveable width
  gives) and the trailing handle stays reachable.
- **Masking hit-test probe**: with a row member at its floor
  overflowing its extent over a column band, a click on the column
  palette's close button — inside the clipped member's extended
  frame — closes the column's palette: the column receives the
  click, the clipped member does not.

Input techniques beyond Phase A's: the top-left/appkit conversion
(AppKit_y = 1206 − screen_y; cliclick and AX speak top-left, the app
speaks AppKit); the tear-out leaves the palette centered on the
release point; the row divider's 8 pt strip sits on the content side
of the row's inner edge.

## Phase C — carving order (landed; approved and verified)

Implementation: the three-file diff against `1dbb8ce` (layout,
controller, app delegate — the enum, `rebuildStructuralPins()`, the
end-variant store as `endVariants: [DockSide: [EndVariantPair]]`,
`setCarvingOrder` restructure, the carved helpers with the deliberate
120-vs-44 rebalance-floor asymmetry, policy-dispatched
`setSideThickness`/`grow`/`constantDerivedSideLength`, the
controller's deferral with `applyCarvingOrderNow()` closing gaps on
every container, install-time policy inheritance, the launch key, the
menu driver, the PH20 arm with the DEBUG seam).

## Phase D3a — the dividers' final look (landed; approved and verified)

Implementation: the five-file diff against `1dbb8ce` (Swift commit
`a21f20c`; the Rust port at `MultiTabbed-rs` commit `c432ffd`,
HEAD `19cda04`). Band dividers are double rules straddling the band
edge: strips of `hitWidth + 1` reach 1 pt into the band so the
band-side hairline fuses with the palettes' own border row; the bore
channel between the hairlines is API (`dividerBoreColor`/
`dividerBoreWidth` on the container, `setDividerBore` on the
controller with install inheritance, launch keys
`DockingDividerBoreColor` — r,g,b in 0...1 or hex RRGGBB — and
`DockingDividerBoreWidth`); the second hairline sits at
`1 + boreWidth` on the content side. Zero-spacing attachment: the
perpendicular band's end inset = band width + `dividerBoreWidth`,
the end palette's border landing on the pair's outer hairline, with
the band-end inset pins collected by band identity (never by
position — the `topBottomFirst` stores interleave bands and strips)
and updated live when the bore width changes. Junctions close as
pipe elbows: no hairline crosses a channel, the bore fill is the
mouth covering the perpendicular pair's second hairline, both
hairlines stop at `1 + boreWidth` at inset ends. The seam reverts to
the single-line design (members touch edge to edge; the divider
draws only the grip pill) and the pills — seam and trailing — are
governed by `dividerHandlesVisible` (View menu "Show Divider
Handles", launch key `DockingDividerHandles`; the Rust port reads
the literal `NO` only, per its boolean convention). The docked
palette's scroll view runs its content to the panel edge.

Review: two rounds per repo, three APPROVE verdicts each on the
final trees. Round 1's MAJOR (both repos): the band-end inset pins
were collected positionally — under `topBottomFirst` the divider
strips' constant-0 end pins got rewritten and one band's pins were
missed; fixed identity-based and verified live (a runtime
`setDividerBore` on a `topBottomFirst` window tracks both columns).
The Rust round 1's MAJOR: `ColumnDividerView::is_end_inset` copied
the Swift y-predicate verbatim, but the Rust container is flipped —
the visual top reads at `frame.min.y`; fixed with the transposed
reads and verified by reviewer harness (span `[202, 478]` at bore 1)
and by pixel capture (bore 4: the vertical bore's top end covers the
below-hairline for its width, the hairlines stop at the channel
edge, the flush end runs to the container's edge with no gap).

The round's debugging lesson, for the record: the "stale render /
blank band" that consumed hours was never a compositing bug — the
row divider's draw used flipped-style math in a non-flipped view
(painting the pair 8 pt off the band edge), and the session's pixel
probes misread captures throughout; the vision-agent eyewitness was
the trustworthy instrument (probe reads of palette content vs. what
was actually on screen disagreed repeatedly). Trust instrument
hierarchy going in: app-internal logs > an independent vision read >
hand-rolled pixel probes.

Verification: both suites 55 arms, 0 false, byte-identical to their
baselines modulo the tolerated origin/PH17-order noise; bore launch
args verified live at widths 1, 2, 4 (PH14b `minX = colW +
boreWidth`); the handles toggle removes exactly the three pills
(pixel-diff verified in both apps); the default and `topBottomFirst`
junctions pixel-verified in both apps.

Deferred follow-ups (advisory, from the reviewers): a
`debugDividerFrame` self-test probe pinning divider strips' frames
under both policies; the pre-existing `topBottomFirst` launch-arg
fragility of the suite (identical on pristine HEAD).

## Phase D3b — the single-line style (landed; approved and verified)

Implementation: the five-commit arc (Swift `a9f89c3` + the
hermeticity follow-up `57d925a`; the Rust port `eef478c`, HEAD
`c432ffd`). An application-global `DockingDividerStyle` —
`doubleLine` (the D3a design, byte-identical default) or
`singleLine` — rides the controller (`setDividerStyle` with install
inheritance, launch key `DockingDividerStyle`, View menu item Use
Single-Line Dividers). The switch preserves the members'
THICKNESSES: each occupied band shifts by +/−(w + 2s) through the
thickness clamp, then the structural pins, chains, and refits
rebuild; the LENGTH budgets absorb the paddings and (n−1) seam gaps.
Single-line arithmetic (s = `dividerSpacing` default 8, w =
`dividerLineWidth` default 1 — launch keys, API, and the View
preset submenus 4/8/12/16 and 1/2/3): the line occupies w rows on
the band's inner edge; member thickness T − w − 2s (inset s from
the window border and from the line); members separated by s (the
seam fills the gap and draws nothing — the gap is the grab); the
divider strip spans the s-gap + the line + the unchanged 8pt
content-side grab. Pills never draw in single mode — the resize
regions are the member gap, the palette's own edge line, and the
gap-and-over strip. JUNCTION RULE (pixel-corrected mid-round): the
inset band's line stops ADJACENT to the perpendicular band's
full-length line, which owns the crossing square alone — the
original corner extension stacked the two separator fills and
rendered a darker blend at every junction. Live spacing and width
changes RIDE (no thickness shift; members change by 2Δs and Δw).
The double-line separation (the bore width) joined the View
submenus (1/2/4/8). The spacing/width setters and didSets carry
same-value guards; the Rust pub container setters additionally
harden with `!is_finite` clamps.

Review: one round per repo plus the mid-round pixel correction;
three APPROVE verdicts each. The Rust round's empirical flips:
the container is flipped (all four sides put the w rows on the
inner edge only — a probe verified); the 22px-vs-24px gap
question resolved to the Rust palette's border stroke straddling
its frame edge (the pre-existing deviation-c rendering, inside-out
vs the Swift's layer border) — on record, unchanged, since
insetting it would shift the verified double-mode fusion.

Verification: both suites 60 arms (the 55 baseline payload-identical
plus PH23–PH27: single basics, the member gap, the junction
adjacency, the line-width arithmetic, the ride semantics), 0 false,
byte-identical payloads under any combination of the three D3b
launch keys (the suites pin all three knobs at their start). GUI:
launch args verified at s=8/12, w=1/3; the live menu presets
verified on screen (16pt/1pt); the junction adjacency and the
absence of pills pixel-verified in both apps; the toggle round-trip
restores the D3a design with the shifts measuring exactly ±(w + 2s).

Deferred follow-ups (advisory): a seam-extent assert (the gap pin's
sign is only implied by PH24); the top-anchor chrome-separator
coincident pixel (pre-existing in both styles, color-on-color like
the intended fusion).

Review: one round, three APPROVE verdicts on the same tree
(plan-review-mistral, plan-review-glm, plan-review-deepseek; each
re-ran the build and the self-test independently). Folded in before
closure: the init default dropped (inheritance now compiler-enforced
— the only construction site is the controller's install), PH20's
gap-opening witness + `gapHeld` through the deferral. Recorded as
decisions, no action: divider-drag loops stay outside the deferral
(D8 scope note in the plan), PH17's Dictionary print order
(pre-existing Phase B scaffold), PH20's assertion interdependence
(each still pins a distinct invariant), the session flag as a bool
(no reachable re-entrancy today), the deliberate double gap-close.

### Phase C verification results (all passed)

- **Self-test**: 50 lines, zero false flags; PH20 `untouched=true
  gapOpened=true gapHeld=true`, PH20b all true (rowH=200, colW=121
  kept through the bidirectional re-clamp), EQ PH20 both sides
  match=true (left derived 234 = 442−200−8; top 656), PH20c byte-exact
  return trip.
- **Base regression**: the 46 pre-PH20 lines byte-identical to
  pre-change HEAD (built and run from `1dbb8ce` itself for the
  comparison); PH13d's canonical `A=135 B=129 C=171` — the phase-a
  scratchpad baseline line (A=137) was stale, not a regression.
- **Byte-identity**: consecutive runs identical except PH17's
  Dictionary iteration order (per-process hash seeding, same values).
- **Constraint conflicts**: zero across every run.
- **Interactive checklist** (DerivedData build, `-DockingCarvingOrder
  topBottom` at launch; band frames read through lldb
  `className`-matched container dumps — the app module name does not
  import in lldb, so no type casts):
  - Born under `.topBottomFirst` (launch arg, first dock installs the
    container): top row full width (656), its divider full width
    below it, right column inset between the rows (height
    442−137−8=297), the column divider matching, strips meeting
    without overlap; the transpose is byte-exact.
  - Menu toggle to `.sidesFirst` with row + column docked: row and
    its divider inset to 527 (=656−121−8), column and its strip
    full height (442) — byte-exact expected values; the open menu
    shows the checkmark; toggling back restores byte-exact.
  - Reborn container: both palettes torn out (container disposes),
    re-docked under `.topBottomFirst` — byte-identical geometry.
  - Real-drag deferral: a held palette drag (cliclick dd/dm, no du),
    the policy set from lldb mid-drag — geometry untouched (deferred)
    and the gap-free palette unmoved; on release the restructure
    lands byte-exact at the drag's end via `endDragSession`.
  - Window inheritance: the app-level controller hands every install
    its current policy (the only construction site passes it);
    launch-born and mid-run reborn installs both verified.
- Instruments worth keeping: the lldb frame dump
  (`NSApp.windows … contentView className contains
  "DockingContainerView" → subviews' frames`; container coords
  unflipped, y=0 at the bottom), the AX menu-mark caveat
  (`AXMenuItemMarkChar` reads missing — screenshot the open menu
  instead), and the palette-header grab point (never at the
  header's left edge: the 20×20 close button sits at the panel
  origin's +7/+5; grabbing it hides the palette — verified as the
  designed `hide()` behavior, not a defect).

## Repository state

HEAD: `36032e1` (the status bar; Phase C approved and closed at
`6636369`, Phase B at `6e30ee5`, the pair-rebalance fix `7789eb1`,
the round-1 fix `9d8b134`, the rows implementation `b9ca171`; Phase A
approved and closed at `b5195f7`, the axis refactor `c6c25a7`; the
plan with decisions settled `a14d69c`). The Rust port in
`../MultiTabbed-rs` stands at `19cda04` (the status-bar mirror; the
Phase C port `db450c4`, Phase B `87facfc`): both repos are feature
complete and tested for the four-sided docking, the carving order,
and the status bar — nothing pending in either working tree.
Untracked: `Snippets Window.jpg` — never commit it. Do not push
unless asked.

## Build and run

```sh
xcodebuild -project MultiTabbed.xcodeproj -scheme MultiTabbed \
  -configuration Debug -derivedDataPath build/DerivedData build
```

Launch with care: `open` goes through LaunchServices and activates an
already-running instance with the same bundle id instead of the
specified build — quit any running instance first, then `open`, then
assert the running binary's path. The app is sandboxed; direct binary
launches die silently within seconds.

Self-test: `open build/DerivedData/Build/Products/Debug/MultiTabbed.app
--args -SelfTestDocking YES` — subsystem
`de.christiantietze.MultiTabbed`, category `selftest`.

## Known quirks to keep in mind

- macOS state restoration restores the window frame from the last
  save; resizing the window persists the good frame.
- With the Tab Dock visible, two windows can be titled "Window #1";
  dock targets are chosen by frame + occlusion state, not by title.
- A palette docked with a height larger than its column's free space
  overflows the window's bottom edge until a later refit takes it
  back — no layout conflict, nothing demands a frame change.
- The app is sandboxed; NSLog reaches the unified log
  (`/usr/bin/log …` — zsh shadows `log`); the constraint engine names
  its conflicts there.
- The lldb recipe validates only through a Terminal.app TTY; the
  region reads it was for are covered behaviorally by S7(b).
- Synthetic input needs `de.christiantietze.MultiTabbed` in the
  computer-use connector's `COMPUTER_USE_ALLOWED_APPS`
  (`~/.vibex/config.toml`), picked up only after a vibe session
  restart; the user-activity guard needs an idle window during each
  step (the user agreed to pause while steps run).
- Window edge resizes via synthetic events only engage when the
  first mouse-move after the press is tiny (~2 pt); single-jump
  drags never start AppKit's resize session. The window's
  traffic-light close sometimes ignores a synthetic click at its
  center — AXPress (`click button N of window …`, N by every-button
  order) is the reliable path.
- Boundary probes (stripe edges) need drag approaches of at least
  ~40 pt; a marginal 20 pt drag once refused a drop that long drags
  accept at the same point.
