# Handoff — utility docking reimplementation

Copyright 2026 Roberto Avanzi. All rights reserved. Distributed under the MIT License.

This document hands off the state of the utility-docking reimplementation
and the plan for its next phase. It is written to be read with no session
history: everything needed to continue lives here or in the source. The
README documents the feature and its API reference; this file documents
where the work stands and what happens next.

## What happened this session

The docking implementation was rewritten from scratch (the user's
instruction: plan first, then reimplement; do not iterate by trial and
error). The old single-file `UtilityDocking.swift` (~1700 lines) is gone,
replaced by four files; `project.pbxproj` was updated accordingly.

The rewrite was driven by a root-caused bug that collapsed the document
window to its chrome (title bar + tab bar only) on the first dock:

**Root cause.** AppKit's panel `contentView` setter leaves
`translatesAutoresizingMaskIntoConstraints = true` on the palette view. When
the palette was adopted into the dock column, AppKit synthesized required
autoresizing constraints captured against the *empty* (0x0) column —
`palette.bottom == column.bottom + 171` and friends. Combined with the
chain pin `palette.top == column.top` and the palette's height, the only
satisfiable solve was column height 0, so the engine
(`-[NSWindow _changeWindowFrameFromConstraintsIfNecessary]`) resized the
document window until its content area was zero. Evidence: the constraint
conflict log ("Unable to simultaneously satisfy constraints", naming the
`NSAutoresizingMaskLayoutConstraint h=-&- v=-&-` on UtilityPanelView)
captured in the unified log during a dock.

The pre-rewrite implementation was preserved in history as commit
`11d1af0` ("Add docked-column and palette resizing with content-driven
widths", 2026-12-31). The rewrite sits uncommitted in the working tree on
top of it.

## The files

| File | Contents |
| --- | --- |
| `MultiTabbed/UtilityDockingDocument.swift` | `DockSide`, `UtilityKind`, `UtilityDocument` (state machine, floating panel window) |
| `MultiTabbed/UtilityPaletteView.swift` | `UtilityPanelView`, `UtilityCloseButton`, `UtilityChevronButton`, `UtilityBodyView` |
| `MultiTabbed/UtilityDockingLayout.swift` | `eventMouseLocation`, `ZoneHighlightView`, `PaletteDividerView`, `ColumnDividerView`, `PaletteColumnView`, `DockingContainerView` |
| `MultiTabbed/UtilityDockingController.swift` | `UtilityDockingController` (drag sessions, dock/tearAway, highlight) |

The invariants are documented in the file headers and at the code sites
that enforce them; the README's "Utility docking" API section describes
the ownership model and each class.

## Design invariants (the contract)

1. The document window's frame is owned by the user only. Nothing in
   the docking graph may ever demand a window-frame change. The container
   is the window's content view with TAMIC on (it follows the window); a
   column's palette chain hangs from the column top and is never pinned
   to the column bottom.
2. One owner per dimension; ownership transfers are priority flips only
   (required / 999 / 250). The single sanctioned exception: collapsing a
   palette deactivates its scroll view's pins (a header-only palette must
   carry no height demands).
3. Adoption hygiene: `translatesAutoresizingMaskIntoConstraints = false`
   at every adoption site — `DockingContainerView.insert` (into the
   column) and `tearAway` (back into the panel window). This is the fix
   for the collapse bug and must never be "simplified away".
4. Structural mutations (insert/remove/rebuild chain) run from event
   contexts only (dock, undock), never from a layout pass.
5. `dock()` applies the docked ownership (markDocked) *before* adoption,
   so the palette never enters the column still claiming a required
   width.

## The plan for the next phase

Written after the user reviewed the plan, then revised after two external
reviewer agents (Mistral 5 Flash and DeepSeek V4.1 Flash) reviewed the
plan and the checklist against the code. Their verdicts: CHANGES
REQUIRED; every finding below is either adopted into this plan or
explicitly deferred.

### Baseline (requirement 1) — confirmed by the user

The user's instruction was to start from the version that is compiled,
citing the app at `build/Build/Products/Debug/MultiTabbed.app` (built
2026-12-30, 17:37). **The user confirmed on 2026-12-31: the base for all
further work is the rewritten tree** — the four files in the working
tree, compiled into `build/DerivedData/Build/Products/Debug/MultiTabbed.app`
(2026-12-31 19:32). The Dec 30 app is the pre-rewrite build the user
pointed at; it is not a behavioral reference (its binary predates five of
its own era's source edits, and it contains the window-collapse bug). The
old implementation is archived at `11d1af0`. Step 0 rebuilds and
relaunches the current tree; the code changes below land *before* that
one build, and the whole checklist runs on it.

### The requirements, and where the code stands

The user's seven, plus three added mid-review.

1. **Baseline** — settled above. Step 0 executes it.
2. **Side docking regions programmable by the application; resizable
   with a little handle.** The user confirmed the "little handle" is the
   docked column's divider — `ColumnDividerView` EXISTS and resizes the
   column. The programmatic part was the gap; the regions API below adds
   it, driven by a small defaults-key wiring in the demo's AppDelegate
   (a compiling caller — the API is never dead code).
3. **Handles between each two adjacent docked palettes, and a bottom
   element; both draggable.** EXISTS: `PaletteDividerView` — the seam
   between neighbors (resizes the palette above and moves the stack
   below at their sizes, capping at the window's floor; a seam whose
   palette above is collapsed is inert — a collapsed header cannot
   be resized — while a seam whose palette below is collapsed still
   drags, the collapsed header riding along) and the bottom handle
   below the last palette (grows into free space, never past the
   column floor; inert while its palette is collapsed). Checklist S3.
4. **Scrollability when the palette gets smaller.** EXISTS: the body
   sits in an `NSScrollView`; collapse hides it and deactivates its pins
   (invariant 2's sanctioned exception). The user found a real bug
   here: the body followed the clip view through autoresizing, whose
   first-pass delta against the zero-sized clip grew the body to
   fitting + clip width (measured: 212 pt inside a 117 pt viewport),
   so the buttons' right side fell outside the viewport. Fixed: the
   body starts at zero width, so the first delta lands it exactly at
   the clip's width (re-measured: body == clip == 117 pt, buttons end
   at 105 pt) — autoresizing kept, because anchor ties would fight
   NSClipView scrolling and this SDK has no content layout guide.
   S3 also gained an executable scrolling criterion.
5. **A chevron between the close button and the title; `⌄` expanded,
   `›` collapsed; collapse to the title bar or restore.** The chevron
   EXISTS and sits between close button and title — and its arithmetic
   was correct all along: `NSButton` is flipped (verified at runtime:
   `NSButton().isFlipped == true`), so the vertex at the larger bounds
   y is the glyph's lowest point. Round 1's "inverted glyph" blocker
   was a misanalysis that assumed unflipped coordinates; the "fix"
   that followed it inverted a correct glyph and has been reverted.
   The comment now records the flipped fact. S2 verifies the glyph
   live.
6. **Tearing out a docked palette expands it and hides the chevron;
   redocking brings the chevron back.** EXISTS in code
   (`beginDraggingUtility` un-collapses before `tearAway`;
   `markFloating`/`markDocked` flip the chevron). The review found the
   checklist never exercised the transition — S4 now starts from a
   collapsed palette.
7. **Docking requires being relatively close to the window's sides.**
   EXISTS: `dropTarget(mouse:)` docks only inside a side's drop region.
   The review found two holes, fixed in this phase: on windows narrower
   than 440 pt the two 220 pt stripes cover the whole window, and a
   per-side half-window clamp would still permit exactly that — the
   clamp now keeps a 40 pt clear band mid-window; and the region's
   relation to a docked column was wrong in both directions — per the
   user's rule, a side with a docked column is its column exactly:
   the drop region and the highlight match the column's width (capped
   at (window width − 40), so a near-window-wide column still leaves
   the band), drops past the column's inner edge stay over the
   content, and when a column and the opposite stripe would jointly
   cover the window, the column keeps its region while the stripe
   yields.
8. **Stack reordering (added by the user mid-review): a palette
   dropped above another docked palette's vertical midline inserts
   above it; below the midline, below it.** NEW in this phase:
   `dropTarget` returns the insertion index
   (`DockingContainerView.insertionIndex(at:in:)` — the first palette
   whose midline lies below the drop point marks the position; past
   the last midline, the end); `dock(_:inWindow:side:at:)` takes it
   (nil appends at the end); `insert(_:inColumn:at:)` places the
   palette. S2 verifies both directions.
9. **Uncollapse must not push the stack past the window (added by the
   user mid-review): when a docked palette's height grows — an
   uncollapse, an insertion, a window resize — the other palettes
   give the growth back, bottom-up among themselves (the user's
   confirmed policy: "all others give back" — the ones below the
   growth run out first, then the ones above; the grown palette never
   gives), each only down to its minimum (44 pt expanded, header
   height when collapsed), so the bottom handle stays inside the
   window's viewport. Only when even the minimums overflow does the
   bottom stay past the viewport (the accepted extreme case); heights
   are never auto-restored afterwards.** NEW in this phase:
   `DockingContainerView.fitColumn(for:excluding:)` runs after every
   uncollapse (`toggleCollapse`), every insertion (`insert`), and
   every window resize (`resizeSubviews`).
10. **A seam drag moves the stack below it (added by the user after
   round 5): dragging a seam resizes the palette above it; the
   palettes below ride along at their sizes — they move toward
   the bottom, their sizes capped only when they hit the window's
   bottom (capping bottom-up, the last palette first), restoring live
   while the seam moves back. The growth clamps where even the below
   minimums could not fit — and never pulls the anchor below its
   start height: in a chain already past the floor, growth simply
   pins there.** NEW in this phase:
   `DockingContainerView.applySeamDrag(above:toHeight:restoring:)`
   with `seamDragStartHeights(above:)`; the divider's seam branch
   feeds it, and the refit pass does the capping. This replaces the
   old neighbor trade: dragging a seam no longer resizes the palette
   below it; to squeeze the bottom-most palette, push it to the floor
   first, then keep dragging.

### The code changes (all reviewed; land before the one build)

1. **Chevron comment fix** — `UtilityChevronButton.drawChevron(in:)`:
   the arithmetic is unchanged from the rewrite and correct
   (`NSButton` is flipped — verified at runtime); a round-1 "fix"
   based on a misanalysis inverted it and has been reverted; the
   comment now records the flipped fact so the assumption cannot
   regress.
2. **Floating bottom-edge resize fix** — `UtilityPanelView`
   `runFloatingResize`: the vertical resize was mirrored (drag down
   shrank the palette; the sign contradicts the file's own drag
   convention, see `PaletteDividerView`). Use
   `startFrame.height - dy`; the top edge stays fixed.
3. **Scrollable body fix (user-found)** — `UtilityPaletteView`: the
   body's `autoresizingMask = .width` applied its first delta against
   the clip view's zero initial width, growing the body to
   fitting + clip width (212 pt inside a 117 pt palette — the
   buttons fell outside the viewport). The fix keeps autoresizing —
   ties to the clip view's frame anchors would fight NSClipView
   scrolling, and this SDK's NSScrollView has no content layout
   guide — and starts the body at zero width, so the first delta
   lands it exactly at the clip's width (0 + 117 = 117; verified at
   runtime after the change: body == clip == 117, buttons end at
   105, zero conflict lines). bodyFit is captured before the frame
   is zeroed and feeds contentWidth and expandedHeight;
   autoresizing never runs in a layout pass, so it cannot fight the
   scroll.
4. **Programmable docking regions (requirement 2)** —
   `UtilityDockingController`:
   - `struct DockingRegion { var isEnabled = true; var landingWidth: CGFloat = 220 }`;
     `DockSide: CaseIterable`.
   - `func region(for:)` / `func setRegion(_:for:)` — the setter
     validates the width (finite, floored at 20) and clears a live
     highlight; `var landingWidth` stays as a computed convenience
     (reads the left side's, writes both sides').
   - `dropTarget(mouse:)` walks `NSApp.orderedWindows` front to back
     (window numbers are creation counters, not z-order); the first
     window under the cursor decides — a window behind cannot win
     through the front one's middle.
   - The drop region and the highlight per side: the side's docked
     column at its own width when one is docked (the user's rule: the
     region is the column — drops past its inner edge stay over the
     content); otherwise the stripe capped at
     (window width − 40) / 2 — the two stripes always leave a 40 pt
     band; and when a column and the opposite stripe would jointly
     cover the window, the column keeps its region while the stripe
     yields (`effectiveLandingWidths`).
   - `dock(_:inWindow:side:)` refuses a disabled side: a debug trap
     (`assertionFailure`) and a silent refusal in release.
   - `AppDelegate` reads per-side defaults at launch through the API
     (a number or a numeric launch-argument string — the argument
     domain delivers strings; a non-numeric value leaves the region
     untouched), and the Dock menu gains "Toggle Left Docking
     (Debug)" with its state shown — a runtime `setRegion` driver
     for the mid-run cases. `utilityDocking` is now internal, so
     lldb can drive it too.
5. **Invariant-1 caps and hover hygiene in the container** —
   `DockingContainerView`: `growColumn` and `setColumnWidth` never
   demand more than the window holds (an over-wide palette squeezes
   instead of forcing an unsatisfiable solve);
   `resizeSubviews(withOldSize:)` re-clamps non-empty columns on
   every window resize (stale wide constants on a shrunken window were
   the same conflict class; empty sides keep their zero width — a
   re-clamp would resurrect a hidden 120 pt column that steals the
   content's space). The bottom handle reserves its own 7 pt extent,
   so it stays fully inside the column. Both divider views re-derive
   their hover state when a drag ends (user-found): the manual
   event-tracking loop suspends the tracking machinery, so the
   exited event for a cursor that left mid-drag never arrived — the
   separator stayed dark with its grip drawn; the state now follows
   the cursor's actual position, and the cursor resets with it.
6. **ZoneHighlightView** — the controller owns the caps; the view's
   dead 220 default is gone (0; it draws nothing until fed) and its
   internal clamp with the wrong denominator was removed.
7. **Stack reordering (requirement added by the user mid-review)** —
   `dock(_:inWindow:side:at:)` takes a stack index (nil appends);
   `dropTarget` derives it via `DockingContainerView`
   `insertionIndex(at:in:)`: a drop above a docked palette's vertical
   midline inserts above it, below the midline below it, and past the
   last midline at the end. `insert(_:inColumn:at:)` places the
   palette. S2 verifies both directions.
8. **README** — the stripe bullet (per-side programmable, the exact
   (width − 40)/2 cap, column-aware with the yield rule,
   disabled-side semantics), the close/park bullet (closing tears
   panels away and hides them — the Dock menu brings them back;
   parking keeps them docked), the "column grows to fit it, never
   past what the window holds" bullet, the API entries
   (`DockingRegion`, `region(for:)`/`setRegion`, the `landingWidth`
   convenience, `dock` refusing a disabled side), and
   `ZoneHighlightView`'s description (it shows the
   controller-computed effective region). The 200 pt
   content strip is qualified ("when the window has room").
9. **Uncollapse refit (requirement 9, user-found)** —
   `DockingContainerView.fitColumn(for:excluding:)`: after a palette's
   docked height grows (an uncollapse via `toggleCollapse`, an
   insertion via `insert`, or the window shrinking via
   `resizeSubviews`), the other palettes give back height bottom-up
   among themselves (the user's confirmed "all others give back":
   the ones below the growth run out first, then the ones above; the
   grown palette never gives), each only down to its minimum (44 pt
   expanded, header height when collapsed); when even the minimums
   overflow, the chain keeps its heights and the bottom stays past
   the viewport — nothing demands a frame change, so invariant 1
   holds. A non-member anchor is a debug trap, not a silent refit.
   `side(of:)` exposes the membership lookup `toggleCollapse` needs.
   No restore: heights stay squeezed after the window recovers (the
   user accepted this). Verified by the debug self-test: an
   uncollapse with the stack below extended to the floor took back
   exactly the growth from the extended palette (PH2), and on a
   tight window the palette above gave exactly the missing height
   for the bottom palette's uncollapse (PH8).
10. **Two constraint-conflict classes fixed (three conflicts logged at
    dock in the user's session)** — `UtilityPanelView`
    `setDockedLayout`: the title's two leading pins (after the close
    button, after the chevron) were toggled activate-then-deactivate;
    a synchronous solve between the statements saw the title pinned
    to two places at once (close+8 and close+30) and broke a
    constraint. Round 5 caught that the first fix covered the dock
    direction only — the tearing direction kept the old
    activate-then-deactivate pattern, safe solely through a
    call-site invariant (the flip runs while the palette is
    windowless), not by the function's own contract. The pins now
    hand over deactivate-first in both directions (an explicit
    branch), so no solve can ever see both active. `DockingContainerView.insert`:
    `growColumn` ran after `rebuildChain`, so the first solve after
    adoption could see the palette pinned into a
    still-zero-width column; the column now reaches its final width
    before the chain pins activate. Zero conflict lines after the fix
    (self-test run: 4 adoptions, 4 collapse toggles, a tear-out,
    4 seam drags, 6 window resizes — both pin directions exercised).
11. **Debug self-test hook** — `AppDelegate.runDockingSelfTest()`
    (DEBUG-only; runs at launch when the `SelfTestDocking` launch
    argument is YES — `open … --args -SelfTestDocking YES`, the same
    argument-domain route S7 uses, per-launch, nothing to clean up):
    docks all three palettes on the right and walks the scenarios
    PH0–PH12, logging solved geometry through `os.Logger` (subsystem
    `de.christiantietze.MultiTabbed`, category `selftest`) — NSLog
    proved invisible to the unified log, so the self-test logs with
    public interpolation. The verification numbers below come from
    the runs; the window frame was identical before and after in
    both. The palettes end the run docked at squeezed heights, so
    relaunch clean (no argument) before the checklist.
12. **Seam move semantics (requirement 10, user-found after round 5)**
    — `DockingContainerView.seamDragStartHeights(above:)` snapshots
    the anchor's and the below stack's heights at drag start;
    `applySeamDrag(above:toHeight:restoring:)` sets the anchor's
    height (clamped: 44 pt minimum; maximum
    budget − above-stack extent − below minimums — so a seam with
    palettes above it never takes from them while the chain fits,
    and the drag never pushes the chain past the floor), restores the below stack to
    its gesture-start sizes, and runs the refit, which caps them
    bottom-up at the floor. A non-member anchor is the same debug
    trap as `fitColumn`'s. `PaletteDividerView.mouseDown`'s seam
    branch feeds it (the bottom-handle branch is unchanged); the old
    neighbor trade is gone. Within the clamp the seam moves the
    stack below at their sizes; the capped sizes restore live while
    the seam moves back, and the clamp is growth-only and anchored to
    the gesture's start height (the snapshot's own entry) — in a
    chain already past the floor it pins the anchor there instead
    of snapping it down, and the drag stays path-independent (a
    shrink and a grow-back meet at the same height); in the
    already-overflowing extreme the refit follows the
    all-others-give-back policy and may take what it can from the
    palettes above too (verified in PH11: a 300 pt anchor in a 100 pt
    window kept its height through a drag requesting 350). The divider's inert rule is
    above-only now (`isEnabled = !above.isCollapsed`): with the
    trade gone, a collapsed palette below a seam is a passenger —
    its header rides along, and the drag's restore and the refit's
    minimums already account for it; a divider whose palette above
    is collapsed stays inert (a collapsed header cannot be
    resized), which also covers the bottom handle while its palette
    is collapsed.

The old "deferred" note (clamping a docked height to the column's
available space) is superseded: requirement 9's refit covers the
user-reported case with the palettes-below-give-first policy. A
palette taller than the entire window still overflows on first dock
into an empty column (its own height is never squeezed by its own
docking); the bottom handle drag and a window resize remain the
manual remedy, and the fit runs on every subsequent change.

### The review (2026-12-31)

Two independent reviewer agents — `mistral-5-flash-sub` (Mistral 5
Flash) and `deepseek-v4-1-flash-sub` (DeepSeek V4.1 Flash) — reviewed
the plan and checklist against the source. Both returned CHANGES
REQUIRED. Adopted: the chevron-glyph blocker; the mirrored floating
resize; the invariant-1 holes in `growColumn`/`setColumnWidth`; the
pair-aware stripe clamp (a per-side half-window clamp still permits the
whole-window dead zone the requirement forbids); the column-aware drop
region; frontmost-first drop targeting; the `DockingRegion` API shape
(keeps the documented `landingWidth`); the setter validation and
highlight clearing; the defaults-key demo wiring instead of relying on
lldb for S7; the launch discipline (quit stale instances before `open`,
then assert the running binary's path); global checklist criteria
(window frame plus a clean unified log across every container-touching
step); the reordered checklist with executable scrolling and
collapsed-tear-out steps. Deferred: the docked-height clamp (above).
The user answered the reviewers' two blocking questions: the rewritten
tree is the base; the "little handle" is the column divider.

Round 2 (same two reviewers, over the fixes; both again CHANGES
REQUIRED) found the pair-cap hole (a widened column made every drop
dock), the z-order fallacy (`windowNumber` is a creation counter, not
stacking order), a window-shrink conflict only the log criterion would
have caught, the sandboxed defaults domain, the private ivar behind
the lldb recipe, the release-trapping `dock`, and the README's cap
arithmetic. Its decisive catch: a runtime probe showed `NSButton()` is
flipped — the original chevron was correct, round 1's inversion
claim was a misanalysis, and the round-1 "fix" had inverted a correct
glyph; confirmed by a standalone probe and reverted. Mid-round the
user reported the panel defect (buttons outside the viewport on the
right); runtime measurement showed the body at 212 pt inside a 117 pt
clip — an autoresizing delta against the zero-sized clip view — and
the constraint-tie fix is verified in place. Every round-2 finding is
folded into the code-changes list and the checklist; round 3 reviews
the result.

Rounds 3 and 4 (same two reviewers, over the accumulated fixes):
round 3 landed the reordering requirement (item 8,
`insertionIndex`, the insert clamp, the event-based hover
re-derivation on both dividers, the README/API pass); round 4 —
DeepSeek APPROVED FOR TESTING (its seven doc-level findings all
fixed), Mistral CHANGES REQUIRED (HANDOFF staleness, commit-message
wording, a duplicate list item, the sandbox clause, the
verification-status rewrite, the insert clamp's index bounds, and
the hover re-derivation — all fixed). Round 5 (both reviewers, CHANGES REQUIRED, all findings addressed):
DeepSeek's blocker — the deactivate-first title-pin fix covered the
dock direction only; the tearing direction kept the old
activate-then-deactivate pattern, safe solely through a call-site
invariant (the flip runs while the palette is windowless after
`removeFromSuperview`), not by the function's own contract. The
handover is now an explicit branch, deactivate-first both ways, and
the self-test gained PH5 (tear-out and redock) so the harness covers
both directions. Both reviewers: drive the self-test through the
launch-argument domain (`--args -SelfTestDocking YES`), not
`defaults write` (S0 and item 11 updated; the arg route verified in
the re-run); the README's `DockingContainerView` entry now documents
`fitColumn` and `side(of:)`; the commit message and the
repository-state list now record the refit, the conflict fixes, and
the self-test. DeepSeek: S2's refit step contradicted its own
preceding sentence (rewritten); the self-test evidence miscounted
the toggles and overstated coverage (corrected); `setCollapsed`'s
raw-transition refit contract
documented at the source and in the README (a callback would
wrongly shrink palettes during the drag loop's
uncollapse-before-tearAway); `fitColumn`'s anchor contract is now a
documented debug trap (a non-member anchor refuses instead of
silently refitting everything). Mistral: the bottom-most-palette
growth gap — uncollapsing or inserting at the end has no candidates
below, so the bottom can overflow while palettes above still have
room — was put to the user as a policy question; the user chose "all
others give back" (the fit's candidates are now every palette except
the anchor, giving bottom-up among themselves, and requirement 9's
wording says so); the user then reported the seam-trade defect, which
became requirement 10 (the seam drag moves the stack below at their
sizes, capping bottom-up at the floor; the neighbor trade is gone);
the verification numbers are relationship-based now (two runs at
different window sizes agree); the requirements count and the
Known-quirks overflow entry are current again. Round 6 reviews the
result: the round-5 resolutions, requirement 10 and the seam move,
the confirmed bottom-growth policy, and the extended self-test
(PH6-PH9).

Round 6 (both reviewers, CHANGES REQUIRED; the code verified sound —
both re-derived every PH number from the source): DeepSeek's blocker
— the seam drag's clamp ignored the palettes above the seam, so
dragging a middle seam could grow the anchor into the top palette's
space and the refit would then shrink that top palette, which the
gesture never touched; the clamp now subtracts the above stack's
extent (maximum = budget − above extent − below minimums), the
self-test gained PH10 (a middle-seam drag: requesting 500 clamped
the anchor to 291, the top palette untouched at 100, the below stack
capped at the floor), and S3 gained the regression step. DeepSeek
also: README's `PaletteDividerView` entry rewritten to the move
semantics; the seam's inert rule lifted to above-only
(`isEnabled = !above.isCollapsed` — with the trade gone, a collapsed
palette below a seam is a passenger whose header rides along, and
the drag's snapshot restore plus the refit's header minimum already
account for it; a divider whose palette above is collapsed stays
inert, which also covers the bottom handle while its palette is
collapsed); `applySeamDrag` now traps a non-member anchor exactly like
`fitColumn`. Mistral (documentation): the commit message's refit
paragraph updated to the confirmed policy with the seam move added;
item 11's phase range corrected (PH0–PH12); the operation counts
corrected everywhere (4 adoptions, 4 collapse toggles, a tear-out,
4 seam drags, 6 window resizes); the round-5 title-pin narrative
corrected — the tearing direction's old pattern was safe through a
call-site invariant (the flip runs while the palette is windowless),
and the explicit branch is contract hardening, not the repair of a
live conflict window; and the repository-state bullet brought
current. Round 7: Mistral APPROVED FOR TESTING (empty findings list —
the clamp claim proved, PH10 reproduced from the source); DeepSeek
CHANGES REQUIRED with three findings, all addressed: the
collapsed-seam rule was stated inverted in every prose mention (the
code was right: a seam is inert when the palette above it is
collapsed; a seam whose palette below is collapsed drags, the
collapsed header riding along) — requirement 3, S2 (re-staged — the
staging itself was still inverted, caught in the next round), S3, item 12,
the round-6 history, README's bullet and API entry, and both code
comments now phrase it by the neighbor, not by the seam's position;
S3's regression step names the seam (between the second and third
palettes — the one with a palette above it), so it cannot pass
vacuously on the upper seam; and the seam clamp is growth-only now
(`max(maximum, anchor's current height)`) — in a chain already past
the floor the drag pins the anchor at its start height instead of
snapping it down, verified by PH11 (a 300 pt anchor in a 100 pt
window kept its height through a drag requesting 350) and PH12 (the
recovered window settles the chain back inside).

Round 8 (both reviewers, CHANGES REQUIRED; all doc-level, all
addressed): DeepSeek — S2's re-staging was still inverted (from the
both-collapsed state, the UPPER palette must be expanded: the seam
between them then drags, carrying the lower palette's collapsed
header, while the bottom handle below the lower palette stays
inert; the round-7 wording had the tester expand the lower palette,
which leaves the seam inert and the bottom handle enabled); and the
growth-only clamp read the anchor's current height, making the drag
path-dependent — the cap now reads the gesture-start height from the
snapshot the caller passes, so the "never pulled below its start
height" promise is literal and the drag path-independent (a shrink
and a grow-back meet at the same height), and the "palettes above
the seam are never touched" absolves are qualified to the fitting
case (in the already-overflowing extreme the refit follows the
all-others-give-back policy). Mistral — the README's clamp clause
said "never exceeds the anchor's gesture-start height", which would
forbid PH10's legitimate 44→291 growth (the true rule: never pulls
BELOW the gesture start; growth caps at the above-aware maximum);
requirement 10's opening was position-phrased ("dragging the seam
above a palette resizes that palette" — the very trade reading the
requirement abolishes); and S3's squeeze step needed its re-expand
clause (the passenger check leaves a palette collapsed, which makes
both dividers inert).

Round 9 (Mistral CHANGES REQUIRED, DeepSeek APPROVED FOR TESTING
with two nits): Mistral caught that the round-9 dispatch claimed
requirement 10's opening was rephrased when the replacement had
silently failed to match — the opening now genuinely reads "dragging
a seam resizes the palette above it" (applied and verified by
grep), and the commit message's "the palettes above the seam are
never touched" is qualified with "while the chain fits" (both
reviewers asked for the same qualification). DeepSeek's nits: the
history had two consecutive "Round 8" paragraphs (the round-7 entry
was mislabeled — relabeled, and the forward reference dropped), and
the commit-message qualification (done). Round 10: both reviewers
APPROVED FOR TESTING with no findings on the same tree — the
checklist (S0-S8) is unlocked.

## Verification status

Verified before the testing ban, against the rewritten code as it stood
then: the project builds clean (Debug), and S1 passed — docking the
Toolbox into the right landing stripe left the window frame exactly
unchanged (836x711). The static-review fixes landed after that, so S1
will be re-run.

Runtime probes since, against the current tree: `NSButton()` is
flipped (which settled the chevron); the body's overflow was measured
at 212 pt inside a 117 pt clip, and re-measured after the zero-start
fix at body == clip == 117 with the buttons ending at 105, with zero
constraint-conflict lines after launch. Everything else remains
unverified; the checklist below is the full test suite for the phase,
and it runs only on the single build that includes the changes above.

Verified at runtime this phase through the debug self-test (two
launches, current tree, different restored window sizes — 682 and
442 pt of content height; the relationships, not the absolutes, are
the criteria): PH0 docks three palettes at their floating heights;
PH1 (collapse A, extend C to the floor) puts the chain bottom at
exactly the floor (column height minus half the handle); PH2
(uncollapse A) — C gives back exactly the 107 pt of growth, chain
bottom unchanged, fits; PH3 (window content height 100) — all three
squeezed bottom-up to their 44 pt minimums, overflow 35.5 accepted;
PH4 (window restored) — heights stay squeezed, chain inside; PH5
(tear out C, redock it) — C redocks at its carried floating height,
A/B keep theirs, chain inside; window frame identical before and
after in the runs; zero constraint-conflict lines across the whole
runs (4 adoptions, 4 collapse toggles, a tear-out — the title-pin
handover in both directions — 4 seam drags, and 6 window resizes).
The earlier user-session conflicts (title double-pin ×2,
column-zero ×1) have not reproduced since. The seam move
(requirement 10) and the bottom-growth policy (the user's confirmed
"all others give back") are verified in the same runs: the seam's
target height at 300 kept the middle palette at its 44 and capped
the last one bottom-up at the floor (exactly the overflow), the
seam moving back restored the capped size live, and on a 250 pt
window the bottom palette's uncollapse took exactly the missing
height from the top palette with the middle at its minimum — chain
at the floor, fits; and the middle-seam regression (round 6):
requesting 500 of a seam with a palette above it clamped the anchor
to 291 — the top palette untouched at 100, the below stack capped
at the floor; and the overflow-drag pin (round 7): a 300 pt anchor
in a 100 pt window kept its height through a seam drag that
requested 350 — no snap, the overflow persisting as the accepted
extreme, and the recovered window settled the chain back inside.

## The checklist

Global pass criteria, across the whole run: the unified log
(`/usr/bin/log stream --predicate 'process == "MultiTabbed"'`) shows zero
"Unable to simultaneously satisfy constraints" lines, and the host
window's frame is identical before and after every step that touches the
docking container (S1–S4, S7's docked phases, S8's close; in S8's resize
step the frame may change only by the user's own drag) — recorded
before/after each. Run in order; after each step, if anything fails,
stop and note it.

0. **S0 — baseline.** Implement the changes above; build into
   `build/DerivedData`. Quit any running instance
   (`osascript -e 'quit app "MultiTabbed"'`; assert `pgrep -x MultiTabbed`
   is empty), `open build/DerivedData/Build/Products/Debug/MultiTabbed.app`,
   assert the running binary's path is the DerivedData one
   (`ps -p <pid> -o comm=`). Three floating palettes visible, all content
   inside each panel's viewport, and ZERO "Unable to simultaneously
   satisfy constraints" lines in the log after launch, before S1 —
   this first assertion also runtime-verifies the zero-start body
   (the one change whose geometry is reasoned rather than
   pre-measured; if a conflict appears, sync the body width to the
   clip on first layout instead). Log stream live; record the window
   frame. Validate the S7 drivers here: relaunch once with
   `open … --args -DockingRightLandingWidth 120` and confirm the region
   took (launch arguments reach UserDefaults even sandboxed — no
   cleanup needed); confirm Dock ▸ Toggle Left Docking (Debug) flips
   the left region and its menu state follows; validate the lldb
   recipe (attach, read
   `(NSApp.delegate as! AppDelegate).utilityDocking.region(for: .left)`
   — the ivar is internal now). Validate the self-test driver here
   too: relaunch once with `open … --args -SelfTestDocking YES`
   (per-launch, nothing to clean up), read the `selftest` subsystem
   lines, and check the *relationships* — not the absolute numbers,
   which follow the restored window size: the extended palette gives
   back exactly the uncollapsed growth, the chain bottom stays
   inside, the short-window case squeezes everything to its minimum
   with the accepted overflow, the restored window keeps the squeezed
   heights, the torn-and-redocked palette carries its floating
   height, the seam move keeps the moved stack's sizes and caps them
   at the floor, a middle-seam drag leaves the palettes above the
   seam untouched, an overflow drag leaves the held palette's height
   unchanged (no snap), the bottom palette's uncollapse takes from
   the palettes above when the ones below are at their minimums, the
   window frame is identical before and after, and there
   are zero conflict lines. The run leaves the palettes docked at
   squeezed heights, so relaunch clean (no argument) before S1.
1. **S1 — frame stability on dock.** Dock the Toolbox by dragging into
   the right edge stripe. The window frame must not change; the palette
   appears at the top of the right column at its floating size; no
   constraint conflict in the log.
2. **S2 — stacking, chevrons, collapse, reordering.** Dock a second
   palette below the first. Each docked chevron sits between the close
   button and the title and reads `⌄` while expanded. Collapse both
   (glyph `›`, header-only); the frame must not change. With both
   collapsed, every divider is inert (each seam's palette above is
   collapsed, and so is the bottom handle's). Expand the upper
   palette only: the seam between them drags and carries the lower
   palette's 30 pt header along, while the bottom handle below the
   lower palette stays inert; collapse the upper one too and both
   dividers are inert again. Expand both; the stack restacks with
   no gaps. The refit (requirement 9): collapse the upper palette
   again, extend the lower one to the window's floor with the bottom
   handle, then expand the upper one — the lower gives the growth
   back and the bottom handle stays inside the viewport (only a lower
   palette already at its 44 pt minimum may keep its bottom outside).
   Then tear the top palette out and drop it back inside the
   column, below the lower one's midline: it docks below it; inside
   the column, above the midline: above it. (Once a palette is
   docked, the side's drop region is the column — a drop ~200 pt
   from the edge, in the old stripe zone, correctly refuses.)
3. **S3 — handles and scrolling.** Seam drag between the two
   palettes: the palette above resizes; the one below rides along at
   its size toward the bottom, capping only at the window's floor and
   restoring live when the seam moves back (requirement 10; the
   growth stops where the below minimums could not fit). With a
   third palette docked, drag the seam between the second and third
   palettes — the one with a palette above it — to its bottom: the
   top palette's height must not change; the growth clamps at the
   floor (the round-6 regression). A seam whose palette below is
   collapsed drags it along at its header height. Bottom handle
   (grows into free space only, never past the floor; inert while
   its palette is collapsed). Column divider (never below the
   widest palette's width; the content keeps its 200 pt strip when
   the window has room). Then squeeze the lower palette below its
   content height (re-expand any palette you collapsed for the
   passenger check first): extend it to the floor with the bottom
   handle, then drag the seam above it further down — the scroller appears
   and the content scrolls, nothing clips; collapse that palette: no
   conflict in the log; expand: the scroll view and its pins return.
4. **S4 — collapsed tear-out and redock.** Collapse a docked palette via
   its chevron, then drag it out mid-window: it comes back floating
   expanded, at least its natural height, with no chevron, and its
   buttons must click. Redock it: the chevron reappears (`⌄`).
5. **S5 — floating resize.** Bottom edge: drag down — the palette
   grows, the top edge stays fixed; drag up — it shrinks; 64 pt minimum.
   Side edges: horizontal resize, content width minimum.
6. **S6 — drop discipline.** First tear every docked palette out (drag
   each out mid-window; none may re-dock mid-drag) so no column shifts
   the boundaries. Drop mid-window: no dock. Drop inside the window but
   just past the stripe (effective width + ~20 pt from the edge, ±10 pt
   tolerance around the visual edge — with nothing docked, the
   effective width is the stripe): no dock. A plain click over a
   stripe: no dock. With two overlapping document windows: the front
   window's stripe wins and the drop docks into it. (Setup for the
   last case: the "+" button creates a tab of the same window, not a
   second window — park a tab with Collect Tab in Dock, restore it as
   a new window from the Tab Dock's context menu, and drag the two
   windows to overlap.)
7. **S7 — programmable regions.** Driven by launch arguments
   (`open … --args -Key Value`, relaunch per case — no cleanup
   needed): (a) `-DockingLeftEnabled NO` — the left stripe never
   highlights and never docks; the right side still docks; relaunch
   clean — left docks again. (b) `-DockingRightLandingWidth 120` — the
   right stripe narrows (a drop ~150 pt from the edge no longer docks,
   ~100 pt does, ±10 pt); the left side keeps 220 (per-side
   isolation). (c) `-DockingRightLandingWidth 5000` — the stripe caps
   at (window width − 40) / 2; a mid-window drop still does not dock.
   (d) With a palette docked on the left, use Dock ▸ Toggle Left
   Docking (Debug): the docked palette keeps working (chevron, seam,
   divider, tear-away) while new left drops are refused; toggle back —
   drops return. (e) Launch with no arguments: both sides dock at 220.
8. **S8 — window lifecycle (last; it destroys the docked state).**
   Resize the window with docked palettes, both wider and narrower than
   the columns' total (content follows; the frame changes only by the
   user's own drag; the narrower case squeezes the columns without a
   conflict in the log, and the stack refits: palettes give back
   height from the bottom up so the bottom handle stays inside the
   viewport — a window too short for even the minimums keeps its
   overflow, still without a conflict). Close the window: docked palettes tear away
   and hide; the Dock menu brings them back; the container's disposal
   leaves no conflict in the log. Relaunch: the window frame is
   restored (the known quirk applies once if the last saved frame
   predates the fix); the three palettes come back floating — docking
   state is not persisted — and the Dock menu toggles them.

Also worth a manual look: the close button's hover/press behavior when
the app is inactive, the chevron glyphs at real scale, scroll behavior
when a palette is shorter than its content, and state restoration
across relaunches.

## Checklist run — progress (2026-12-31, live)

The GUI checklist is running; S0 passed. Results so far:

- **S0 — baseline: PASSED.** Clean relaunch (quit, assert no stale
  process, `open`, assert the DerivedData binary path); three
  floating palettes visible with all content inside their viewports
  (screenshot-verified); zero "Unable to simultaneously satisfy
  constraints" lines after launch; the self-test driver validated
  (`--args -SelfTestDocking YES`: all 13 phases logged, the
  relationships hold, zero conflicts); the S7 driver relaunch
  (`-DockingRightLandingWidth 120`) done, its behavioral check runs
  in S7(b); baseline window frame recorded: (1140, 205, 620, 510).
  The debug-menu toggle is verified in S7(d)'s sequence.
- **S0 environment notes.** The lldb recipe validates only through a
  Terminal.app TTY (`osascript … do script "lldb …"`): nohup
  background attaches die silently, and pid-delivery clicks are
  policy-blocked; the region read it was for is covered behaviorally
  by S7(b). Synthetic input needs
  `de.christiantietze.MultiTabbed` in the computer-use connector's
  `COMPUTER_USE_ALLOWED_APPS` (the user added it to
  `~/.vibex/config.toml`); the running connector only picks that up
  after a vibe session restart (the app-server caches the connector
  environment at its own start). After the restart: `set_target` the
  session to `de.christiantietze.MultiTabbed`, then drive; the
  user-activity guard needs an idle window during each step (the
  user agreed to pause while steps run).
- **S1 — PASSED.** Dragged the Toolbox's title bar from its floating
  position into Window #1's right stripe: the palette docked at the
  top of the right column at its floating width (111 pt), the window
  frame was identical before and after — (1140, 205, 620, 510) — the
  chevron reads `⌬` between the close button and the title, and
  the log stayed clean (zero conflict lines).
- **S2 — PASSED.** Docked the Inspector below the Toolbox (a drop
  below the first palette's midline inserts below it); each docked
  chevron sits between the close button and the title and reads
  `⌬`; collapsing both gives `›` headers only with the frame
  unchanged; with both collapsed every divider is inert (attempted
  seam and bottom-handle drags moved nothing); expanding the upper
  palette only, the seam between them drags and carries the lower
  palette's 30 pt collapsed header along (the passenger move), while
  the bottom handle below the lower palette stays inert; collapsing
  the upper again returns both dividers to inert; expanding both
  restacks the stack with no gaps. The refit (requirement 9): with
  the upper collapsed and the lower extended to the window floor via
  the bottom handle, expanding the upper palette took the growth back
  from the extended lower palette and the bottom handle stayed inside
  the viewport; frame unchanged, zero conflicts. Reordering
  (requirement 8): tearing the top palette out and dropping it below
  the docked palette's midline docks it below; dropping it above the
  midline docks it above — verified in both directions (the stack
  visibly swapped between screenshots). Region refusal (requirement
  7): with a column docked, a drop ~200 pt from the edge — inside
  the window, past the column's inner edge — correctly refuses (the
  palette stayed floating where dropped). One aborted attempt during
  this step was traced to user mouse interference during a scripted
  drag (the release landed inside the region and re-docked the
  palette); the clean re-run refuses. Frame identical and zero
  conflict lines across every sub-step.
- **S3 — PASSED.** All three palettes docked on the right
  (Toolbox, Inspector, Snippets, in that order). Seam drag
  between the two top palettes: the palette above resized with
  the seam, the stack below rode along at its size, the
  bottom-most capped at the window's floor, the bottom handle
  stayed inside, and the sizes restored live when the seam moved
  back. Middle-seam regression (round 6): dragging the
  second/third seam down hard left the top palette's height
  untouched and clamped the anchor's growth short of the cursor,
  the bottom palette capped at its 44 pt minimum, the handle
  inside. A collapsed palette below a seam rode along as a
  passenger at its 30 pt header height. Bottom handle: extended
  the last palette to the floor, clamped fully inside (never
  past). The squeeze test: with the lower palette extended to
  the floor, the seam above it dragged further down squeezed it
  below its content height — the scroller appeared, the
  content scrolled through its full range under the wheel
  (verified by AX positions: the body moved its whole 24 pt
  scrollable range; earlier non-movement was measurement error
  — the 9 pt squeezed clip was too fine a target and the
  scroll was already at its end), nothing clipped outside the
  viewport; collapsing that palette logged zero conflicts and
  expanding it returned the scroll view and its pins (the clip
  back at its size). Column divider: widening to ~200 pt worked
  (the content kept well over its 200 pt strip); narrowing past
  the widest palette clamped at exactly its width (121 pt);
  dragging hard left clamped the column at 420 pt leaving
  exactly the 200 pt content strip; restored. Frame identical
  and zero conflict lines across every sub-step. Geometry facts
  learned for the remaining steps: the seam divider straddles
  the seam (its top is the palette's bottom minus 3.5), the
  column divider's 8 pt grab strip sits on the content side of
  the column's edge, and wheel events reach the scroll view only
  with the cursor inside the clip and the app frontmost (hid
  delivery).
- **S4 — PASSED.** Collapsed the docked Snippets via its chevron
  (its scroll view hid; the window kept two clips), then dragged its
  collapsed header out mid-window: the tear auto-expanded it back
  to its natural floating size (117×137) with no chevron on the
  floating header, and its Insert A button clicked (the counter
  ticked 4→5). Redocking it below the Inspector's midline put it
  back at the bottom of the stack with the chevron restored
  (`⌬`, between the close button and the title). Frame identical,
  zero conflict lines.
- **S5 — PASSED.** With the Snippets floating at its natural size
  (117×137): the bottom-edge strip (8 pt) dragged down grew the
  panel to 117×177 with the top edge fixed in place — the
  mirrored-resize fix verified live; dragging up shrank it and
  clamped at exactly the 64 pt minimum, the top still fixed. The
  right-edge strip dragged out widened it to 157×64 with the
  left edge fixed; dragging in clamped at exactly the content
  width (117). The height was restored to 137 afterwards. Zero
  conflict lines; the host window's frame untouched throughout.
- **S6 — PASSED.** Tore every docked palette out mid-window (an
  accidental drop inside the left stripe first docked the Toolbox
  and Inspector into the left column — an unplanned but valid
  verification that left-side docking works; they were torn out
  again with drops in the true middle band, x 1360–1540).
  Mid-window drop: no dock (verified repeatedly). Drop just past
  the stripe — 240 pt from the right edge, 20 pt past the 220 pt
  stripe boundary — correctly refused (the palette stayed
  floating where dropped). A plain click (press-release, no
  movement) on a floating palette sitting over the stripe did
  not dock it. Two overlapping document windows: the front
  window's stripe wins — with Window #3 (front, at (200,182))
  overlapping Window #2 (back, at (0,73)), a drop at (610,300)
  — inside both windows' right stripes — docked the Inspector
  into the front window's column (at the front window's right
  edge), verified by screenshot. Zero conflict lines; both
  window frames unchanged. One earlier attempt of this test
  refused a drop that sat inside both stripes — attributed to
  mouse interference during the scripted drag (the user was
  watching and had reported interference earlier); the clean
  re-run docks into the front window as required. Setup notes
  recorded: the Tab Dock's "Restore as New Window" auto-joins
  the restored window as a tab into the existing tab group
  (AppKit automatic tabbing — the user observed it "docks it as
  a tab"); the reliable route to a second window is dragging a
  tab out (and the AppKit-detached window still receives docks
  — it remained a dock target), and windows must be moved by
  their empty tab-bar strip (grabbing a tab detaches it; a
  window-drag dropped over another window's tab bar merges
  them).
- **S7 — PASSED.** All launch-argument cases ran with the quit,
  assert-no-stale-process, open, assert-binary-path discipline.
  (a) `-DockingLeftEnabled NO`: a drop deep inside the left stripe
  (x = 1250) stayed floating — the disabled side refuses; the
  right side still docked. (b) `-DockingRightLandingWidth 120`: a
  drop ~150 pt from the right edge (x = 1610) refused; ~100 pt
  (x = 1660) docked — the narrowed stripe; the left side kept its
  220 (a drop 200 pt from the left edge, x = 1340, docked) —
  per-side isolation. (c) `-DockingRightLandingWidth 5000`: the
  stripe capped at (width − 40) / 2 = 290; a mid-window drop
  (x = 1415, inside the 40 pt middle band) refused. (d) With the
  Snippets docked on the left, Dock ▸ Toggle Left Docking
  (Debug): the docked palette kept working — its chevron
  collapsed and expanded it, the bottom handle grew it, and it
  tore away cleanly — while a new left drop (the Inspector at
  x = 1250) was refused; toggling back, the same drop docked.
  (e) Clean relaunch (no arguments): drops at 200 pt from either
  edge (x = 1340 left, x = 1560 right) both docked — both sides
  at the default 220. Zero conflict lines across all cases. One
  tooling note: two scripted drags wedged mid-run (the shell
  command hit its 2-minute timeout; the app itself stayed
  responsive at 0% CPU) — posting a mouse-up and re-running the
  drag worked; the drop then docked as expected, so no app-side
  finding.
- **S8 — PASSED.** With the Snippets docked left and the
  Inspector docked right, the window resized wider (620→687)
  cleanly; narrower to its own minimum (344 wide — the columns,
  238 total, still fit; the content strip squeezed below its
  200 pt minimum, as designed when there is no room); and
  shorter to its minimum (200 tall — the docked palette's
  bottom kept its overflow past the viewport, the accepted
  extreme) — every step with zero constraint conflicts and
  the frame changing only by the user's own drag. Closing the
  window tore both docked palettes away and hid them (only the
  floating Toolbox remained), the container's disposal logged
  no conflict, and the Dock menu brought both hidden palettes
  back (floating, centered). Relaunch: the window frame
  restored from the last save (the known state-restoration
  quirk showed once — a resize persists the good frame), the
  three palettes came back floating (docking state is not
  persisted), and the Dock menu toggled the Toolbox off and
  back on. Zero conflict lines throughout.

## Checklist run — COMPLETE (2026-12-31/2026-01-01)

**Every step S0–S8 PASSED.** The global criteria held across
the whole run: zero "Unable to simultaneously satisfy
constraints" lines in the unified log, and the host window's
frame changed only by the user's own drags. The checklist is
complete; the phase's commit (the drafted message below) is
unlocked. Manual-look items left to the user: the close
button's hover/press behavior when the app is inactive, the
chevron glyphs at real scale, and scroll behavior when a
palette is shorter than its content (the last was
behaviorally verified in S3).

## Phase 2 — the live insertion gap ("make way" reordering)

The user's request: dragging a palette over a docked stack should
make the others give way at the landing slot, like native macOS tabs.
The drop-to-reorder machinery already existed (requirement 8's
midline insertion); the missing piece is the live preview.

The design, in brief: while a palette is dragged over a column, one
chain pin — the top pin of the palette at the landing index, or the
bottom handle's pin for the end slot — has its constant grown by the
dragged palette's slot height (its shaped height plus the seam
divider), pushing that view and everything below it down. Opening,
moving, and closing the gap is constraint-constant arithmetic only
(no structural rebuild), written from the drag loop's event context
exactly like the seam drags — invariants 1–4 hold; the gap may push
the column's bottom past the floor while open (a transient preview;
nothing demands a window-frame change). The gap closes on release,
on a stray fresh press (the previous release lost), and when the
drag leaves the column or switches to another window's; the drop
then docks at the same index the preview showed.

One design decision recorded for posterity: the insertion index is
computed against the **live** midlines while a gap is open — the open
gap sits right above the pushed-down palette, so a cursor over the
gap stays above that palette's live midline and the index (and the
gap) are stable. A resting-midline correction was implemented first
and reverted: it made the slot leapfrog the very palette the cursor
hovers.

Code: `DockingContainerView.showInsertionGap(at:in:gapHeight:)`,
`hideInsertionGap()`, `insertionPin(at:in:)` in
`UtilityDockingLayout.swift`; the drag-loop wiring and the
`gappedContainer` tracking in `UtilityDockingController.swift`
(`updateHighlight` now takes the precomputed drop target; the mouse-up
closes the gap before `dock`). Self-test PH13 added
(`-SelfTestDocking YES`), verified live: opening the gap at index 1
shifted the palettes at and below it down by exactly the slot height
(51 pt) with the palette above untouched; a probe just above the
pushed-down palette's live midline kept index 1; the end slot moved
no palette; closing restored the resting tops exactly; the window
frame identical before and after; zero conflict lines.

S9 (the manual step for this feature): with three palettes docked,
drag the middle one out and slowly across its own column — the stack
parts at the slot under the cursor and the gap tracks the cursor;
release to land it there; verify the new order, an unchanged window
frame, and zero conflict lines. Leaving the column mid-drag closes
the gap; dropping outside leaves the stack untouched.

- **S9 — PASSED (verified live).** With the Snippets, Inspector, and
  Toolbox docked on the right: tearing the middle Inspector out and
  dragging over the column's top slot opened a live gap there — the
  Snippets and Toolbox shifted down by the slot's height, verified
  by a mid-drag screenshot with the button held — and releasing
  landed the Inspector at the top (the order changed: Inspector,
  Snippets, Toolbox). Dragging the Snippets out, opening the gap,
  then moving off the column closed the gap (the stack back at its
  resting layout, verified mid-drag); releasing over the content
  left it floating and the stack untouched; re-docking it appended
  at the end. Zero conflict lines and an unchanged window frame
  throughout. The PH13 self-test relationships also verified live
  (see above).

## Code review findings (static, previous session) and fixes applied

- dock(): the height carry (`heightConstant = bounds.height`) ran after
  the detach on the re-dock path, where the palette's stale frame could
  overwrite the restored expanded height. Fixed: the carry now runs only
  when the palette was floating; a re-dock keeps its shaped height.
- Container disposal: when the last palette left a container, its
  structural constraints stayed active in the engine (active constraints
  outlive views that left the hierarchy), binding the restored content
  view to orphaned zero-size columns — statically the same collapse class
  as the diagnosed bug. Fixed: the container stores its structural pins
  and exposes `deactivateConstraints()`; `detachFromHost` calls it
  before swapping the content view back.
- A plain click (press-release, no movement) on a floating palette that
  happened to sit over a landing stripe docked it. Fixed: a drop now
  requires >10 pt of drag movement (the docked tear-away already had
  that threshold).
- Comment typo (`translatesAutoresizingMask`) corrected in insert().

Everything else was reviewed against the pre-rewrite code and carried
over verbatim: the close button, chevron, body view, panel-view
internals (grips, hitTest, resize loops, tracking areas, cursors), the
drag session, the divider drags, `showAllInitially`, `toggle(kind:)`,
and the window-close teardown. The untouched modules (tabbing, Tab
Dock, NotificationToken, AppDelegate wiring) did not change, and the
build proves the API surface is intact.

## Repository state

HEAD is `11d1af0` — the old implementation's last state, archived. The
working tree is UNCOMMITTED on top of it. Changed/added:

- Deleted: `MultiTabbed/UtilityDocking.swift`
- Added: the four `UtilityDocking*.swift` / `UtilityPaletteView.swift` files
- Modified: `MultiTabbed.xcodeproj/project.pbxproj`, `README.md`, this file
- This phase's changes: the mirrored-resize and scrollable-body fixes in
  `UtilityPaletteView.swift` (plus the chevron comment recording that
  `NSButton` is flipped — the glyph itself was always correct); the
  regions API with the column-exact drop regions in
  `UtilityDockingController.swift` (plus `DockSide: CaseIterable` in
  `UtilityDockingDocument.swift`); the invariant-1 caps, the resize
  re-clamp for non-empty sides, and the bottom-handle reserve in
  `UtilityDockingLayout.swift`; the defaults wiring, the internal ivar,
  and the Debug toggle with its menu state in `AppDelegate.swift`; the
  README passages above; and this round: the uncollapse refit
  (`fitColumn(for:excluding:)` with `side(of:)`, wired into `toggleCollapse`,
  `insert`, and `resizeSubviews`), the deactivate-first title-pin
  handover in `setDockedLayout` (both directions), the
  growColumn-before-rebuildChain order in `insert`, the
  DEBUG-only `runDockingSelfTest` driver (`SelfTestDocking` launch
  argument), and the `setCollapsed` refit-contract comment; and since
  round 5: the refit policy finalized as "all others give back"
  (`fitColumn(for:excluding:)`), requirement 10's seam move
  (`seamDragStartHeights(above:)` + `applySeamDrag(above:toHeight:
  restoring:)` with the above-aware clamp, wired into
  `PaletteDividerView.mouseDown`), the both-directions title-pin
  branch, the above-only divider inert rule, and the self-test's
  PH5–PH10 (tear-out/redock, seam move, bottom growth, middle-seam
  regression)

When the checklist passes, commit:

```sh
git add -A
git commit -m "Reimplement utility docking on a constraint-ownership protocol

Replace UtilityDocking.swift with four focused files. Root cause of the
window collapse on dock: AppKit left translatesAutoresizingMaskIntoConstraints on
the palette after panel contentView assignments, so adoption synthesized
stale required autoresizing constraints that forced a zero-size solve of
the host window. The rewrite makes adoption hygiene and the
one-owner-per-dimension priority ladder explicit invariants, stores and
deactivates the container's structural pins on disposal, and requires a
real drag before a drop docks a palette.

Docking regions are programmable: the application configures each side
(a DockingRegion: enabled flag and landing width); a drop docks only
inside the side's stripe or its docked column, never mid-window, and the
two stripes can never cover the window. Dropped palettes reorder the
stack: a drop above or below a docked palette's vertical midline
inserts above or below it.

Fixes found in review and use: the floating bottom-edge resize was
mirrored (dragging down now grows); docking an over-wide palette,
dragging a column past the window, or shrinking the window below the
columns can no longer force an unsatisfiable solve (columns cap at
what the window holds, re-clamped on every resize); the scrollable
body ran past the viewport through an autoresizing delta against the
zero-sized clip view (the document view now starts at zero width, so
the first delta lands it at the clip's width); the bottom handle stays fully inside the column; drop
targeting walks windows front to back; the column and seam dividers
re-derive their hover state when a drag ends, so the separator and
its grip return to normal once the cursor leaves.

A palette's growth no longer pushes the stack past the window: after
an uncollapse, an insertion, or a window resize, the other palettes
give the height back from the bottom up among themselves (the ones
below the growth first, then the ones above; the grown palette never
gives), each only down to its minimum, so the bottom handle stays
inside the viewport (overflow survives only when even the minimums
cannot fit). Dragging a seam now resizes the palette above it and
moves the stack below at their sizes, capping them bottom-up at the
window's floor and restoring live within the gesture — while the
chain fits, the palettes above the seam are never touched. Two
constraint conflicts logged at
dock are gone: the title's two leading pins now hand over
deactivate-first in both directions, and a column reaches its final
width before an adopted palette's chain pins activate. A DEBUG-only,
opt-in self-test (the SelfTestDocking launch argument) drives the
collapse, refit, and seam scenarios and logs the solved geometry.

Generated by Mistral Vibe.
Co-Authored-By: Mistral Vibe <vibe@mistral.ai>"
```

Do not push unless asked.

## Build and run

```sh
xcodebuild -project MultiTabbed.xcodeproj -scheme MultiTabbed \
  -configuration Debug -derivedDataPath build/DerivedData build
```

Launch with care: `open` goes through LaunchServices and activates an
already-running instance with the same bundle id instead of the specified
build — quit any running instance first, then `open`, then assert the
running binary's path (checklist S0). The app is sandboxed; direct binary
launches die silently within seconds.

## Known quirks to keep in mind

- macOS state restoration restores the window frame from the last save:
  if the last saved frame predates the fix, the first relaunch may show
  the shrunken frame once — resizing the window persists the good frame.
- With the Tab Dock visible, two windows can be titled "Window #1"; dock
  targets are chosen by frame + occlusion state, not by title.
- A palette docked with a height larger than its column's free space
  overflows the window's bottom edge until a later refit takes it
  back (a window resize asks every palette; any later growth asks
  all the others) — no layout conflict, nothing demands a frame
  change. See requirement 9.
- Debugging facts learned the hard way: the app is sandboxed, so direct
  binary launches die silently within seconds (launch via `open`);
  NSLog reaches the unified log (`log stream --predicate
  'process == "MultiTabbed"'`, use `/usr/bin/log` — zsh shadows `log`);
  the constraint engine names its conflicts there.
