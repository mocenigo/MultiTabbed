# Four-side docking — design plan

Copyright 2026 Roberto Avanzi. All rights reserved. Distributed under the MIT License.

Status: APPROVED FOR TESTING (round 11) — eleven review rounds with
the same three reviewers ended when Mistral, DeepSeek, and GLM each
returned APPROVED FOR TESTING with no findings on the same revision
(rounds 2–10 folded 89 findings; every one is addressed in the text
or explicitly deferred to an open decision below). The
implementation may begin — in phases, per section 5 — and the
implementation is itself reviewed iteratively by the same three
reviewers before any automated UI tests run. Reviewers verified
every claim against the current source
(`MultiTabbed/UtilityDockingDocument.swift`,
`UtilityPaletteView.swift`, `UtilityDockingLayout.swift`,
`UtilityDockingController.swift`, `AppDelegate.swift`) and the README's
utility-docking section.

Implementation status: phases A (axis refactor), B (rows), and C
(carving order) are implemented, reviewer-approved, and verified —
their records live in `HANDOFF.md` (review rounds, self-test, and the
interactive checklists). Phase D (the rail) and E (README/API/
HANDOFF) remain.

## 1. Requirements

From the user, restated:

- **R1 — four sides.** A utility palette docks on a window's left,
  right, top, and bottom edges.
- **R2 — rows are side by side.** Palettes docked on a top or bottom
  edge sit side by side in a horizontal row — the 90° rotation of the
  column model (a column: one shared width, each palette owns its
  height; a row: one shared height, each palette owns its width).
- **R3 — the application picks the carving order.** When both
  orientations are docked, the application decides whether the sides
  are carved out first (rows live between the columns) or the top and
  bottom are carved first (columns live between the rows). A runtime
  policy.
- **R4 — every column behavior exists in a row**, rotated: regions,
  the side-is-its-band rule, the resize handle, seam dividers,
  reordering with the live gap, the uncollapse refit, seam move
  semantics, disabled sides that still host docked palettes, collapse.
- **R5 — the invariants hold.** Nothing may demand a change of the
  document window's frame; one owner per dimension via priority flips;
  adoption hygiene; structural mutations only from event contexts.

## 2. Baseline: what exists today (verified facts)

The numbered claims below were checked against the source in round 1;
the page exists so the design's rotation table can cite facts, not
recollections.

1. `DockSide` is `{left, right}`, `CaseIterable`
   (`UtilityDockingDocument.swift`).
2. The ownership ladder has two states (`UtilityPaletteView.swift`,
   `setDockedLayout`): floating — width required, height 250; docked —
   width 250 (the column's pins own it), height 999. `markDocked()` is
   side-blind and runs *before* adoption
   (`UtilityDockingController.swift` step 3).
3. The dock protocol's step 1 carries the *floating height* into
   `heightConstant` (first dock only); a re-dock keeps the shaped
   height. `currentWidth` is written only by the floating side grips
   and initialized to `contentWidth`; nothing writes it while docked.
   `tearAway` restores `width = max(contentWidth, currentWidth)` (the
   last floating width — never stale from docking) and
   `height = max(heightConstant, panelHeight)` (the owned, shaped
   height).
4. `fitColumn` and `applySeamDrag` read the budget from the
   **container's** `bounds.height`
   (`UtilityDockingLayout.swift:752, 821`); the bottom-handle clamp
   reads the **column's** `bounds.height` (`:184`). These coincide
   today only because the structural pins tie each column's top and
   bottom to the container's (`:462–467`).
5. `setColumnWidth`'s clamp precedence: the window-holds cap is outer —
   `available = min(max(total − minimumMainWidth, minimum), total)`,
   `clamped = min(max(width, minimum), available)`
   (`:672–674`); the minimum is
   `max(documents.map(\.currentWidth).max() ?? 0, 120)` (`:670`) — the
   widest member's *shaped* width with a 120 pt floor.
6. `growColumn` grows to `document.currentWidth`, capped at what the
   window holds (`:849–857`). `resizeSubviews(withOldSize:)` re-clamps
   non-empty sides and refits (`:508–514`).
7. `effectiveLandingWidths`: a docked side's region is its column
   **capped at the budget** (`min(columnWidth, budget)`, reachable —
   the README documents "the narrower side's region can sit inside its
   own column"); a stripe caps at `budget / 2` where
   `budget = window width − 40`; and the yield rule is **the side with
   the wider docked column keeps its region, the other side yields**
   (`if leftColumn >= rightColumn`, `:329–330`) — it also decides
   two docked columns, not just docked-vs-stripe. Disabled sides are
   excluded from `raws` entirely, so their docked extent does not
   constrain the opposite stripe (a known gap this plan must carry or
   fix, §D4).
8. `dropTarget`'s stripe test is one-dimensional against the window
   *frame*: `mouse.x < window.frame.minX + width` /
   `mouse.x > window.frame.maxX - width`
   (`UtilityDockingController.swift:286–287`) and returns the first
   side in declaration order. The window is titled: `window.frame` is
   ~28 pt taller than the content rect, so a naive
   `mouse.y > frame.maxY - height` top stripe would start inside the
   title bar.
9. The highlight is added to the window's *content* view with
   `frame = contentView.bounds`; it draws the region exactly
   (commit `6415b80`), full content height for left/right.
10. The insertion gap is one chain pin's constant; the layout may
    transiently overflow the column's bottom while open
    (`showInsertionGap`'s contract, `:604`). Today that overflow is
    outside the window and invisible (the window clips it); no side
    view masks its bounds.
11. `applyCollapse` toggles exactly two stored pins — the scroll
    view's vertical top/bottom pair (`:471–475`); the scroll view has
    a vertical scroller and no horizontal scroller
    (`UtilityPaletteView.swift:308–309`). The header pins
    (close leading 8, close centerY, chevron leading after close + 6,
    chevron centerY, title top 8) are required and always active;
    the **title-leading pair** (`titleLeadingAfterClose` /
    `titleLeadingAfterChevron`) is required but **mutually
    exclusive** — every dock/float handover deactivates one and
    activates the other (`:449–453`, "with both pins active the title
    would be pinned to two places at once"); whichever layout is in
    play is the active one.
12. `deactivateConstraints` covers structural pins + both chains + the
    two width constraints (`:523–526`). `isEmpty` tests both document
    arrays (`:497`); `hostWindowWillClose` iterates
    `leftDocuments + rightDocuments`.
13. The body scrolls vertically when squeezed; the 44 pt sliver floor
    (`minimumPaletteHeight`) is the vertical minimum — height can go
    below natural without clipping. Width cannot (no horizontal
    scroller); hence the column-width minimum is shaped-width-based.
14. The content view pins to the columns, not the container, on the
    horizontal axis: leading to the left column's trailing edge,
    trailing to the right column's leading edge; top and bottom to the
    container (`UtilityDockingLayout.swift:469–472`). The four-side
    design re-derives all four of these per policy (D2).
15. The panel view is layer-backed: `wantsLayer = true` with
    `layer?.cornerRadius = 10` (`UtilityPaletteView.swift:348–349`).
    D2's masking weighs this pattern and deliberately does not reuse
    it on the side views (`wantsLayer` there would layer-back their
    entire subtrees).

## 3. Design

### D1 — The axis abstraction, and the budget rule

Every layout function is parameterized by an axis:

- left/right: *length* vertical (heights, top-down stacking), *thickness*
  horizontal (the column's width).
- top/bottom: *length* horizontal (widths, left-to-right stacking),
  *thickness* vertical (the row's height).

**Budget rule (restated after round 2 — the round-1 form read solved
frames where only constants are valid).** Every length budget — `fit`'s
budget, the seam drag's cap and below-minimums, the trailing handle's
clamp, the insertion pin arithmetic — is measured against **the side
view's own extent along its length axis** (`column.bounds.height`
today for the handle, and for everything else after this change:
`sideView.bounds.length`), never the container's bounds — with one
context exception: **inside `resizeSubviewsWithOldSize:` no subview
frame may be read at all.** During a layout pass every subview frame
is stale (pre-solve; the container's own `bounds` are the only fresh
extent in scope), so the resize path derives its budgets arithmetically
over **constants**: `side length = the container's fresh extent − the
perpendicular thickness constants` of whatever bands the carving
places beside it `− the divider insets D2 assigns at the ends of the
length axis` — `hitWidth` at each end whose adjacent perpendicular
side is **non-empty** (the identical condition to D2's inset; the
membership arrays are exact inputs — a hidden divider protects
nothing and its end stays flush). Today's container reads
(fact 4) are valid only
because columns are container-tall; under either carving with
perpendicular bands docked, the side's own extent is strictly smaller,
and any container-based budget overflows the side's floor.

Symmetrically, every *thickness* cap (grow, divider drag, re-clamp) is
measured against the space the carving leaves for that side — as
constant arithmetic, never the side's own solved extent (clamping
against your own extent is not idempotent: a second pass would clamp
the clamp). The formula keeps fact 5's exact shape, with the container
extent in place of the window extent and the opposite side's
*constraint constant* in place of the right column's:

```swift
total = containerExtent − oppositeThicknessConstant
available = min(max(total − minimumMainWidth, minimum), total)
clamped = min(max(w, minimum), available)
```

The axis descriptor drives: `rebuildChain`, `dividerPins`,
`fit` (trailing-first give-back), `applySeamDrag` +
`seamDragStartHeights`, `insertionIndex` (mid-X), `insertionPin`, the
gap, `grow`, the thickness setter, `resizeSubviewsWithOldSize:`, and
`updateColumnVisibility`.

**Pass order inside the resize path (round 3, wording corrected in
round 4).** Each side's derived length budget consumes the
perpendicular bands' thickness constants — which the *same*
`resizeSubviewsWithOldSize:` pass re-clamps. Under the four-side
carving that makes the write order matter, so the resize path runs
in two sweeps: **all thickness re-clamps first, then all length
refits.** (This is a four-side provision, not a repair of a current
defect: today's length budgets read the container's height, which no
thickness write feeds, and today's refit inputs are palette constants
alone, so today's interleaved loop — `for side … { setColumnWidth;
fitColumn }`, `:508–514` — cannot go one-beat stale. The genuinely
freshness-sensitive cross-read today is thickness↔thickness inside
`setColumnWidth`, each side's clamp reading the *other* side's
constant from the previous iteration; the two-sweep order does not
change it, and it is known and accepted — the window-holds cap
re-runs on every resize.)

**The perpendicular refit rule (round 3, budget source pinned in
round 4 — all three reviewers).** A thickness change on one axis
shrinks the perpendicular bands' *length* extent through D2's pins —
under `.sidesFirst` a column's growth shortens the rows; under
`.topBottomFirst` a row's growth shortens the columns.
`resizeSubviewsWithOldSize:` fires only on a window-frame change, so
a dock's `grow`, an insert's grow, or a divider drag on one axis
leaves the perpendicular chains over-long with no refit trigger —
clipped by D2's masking, trailing palettes and handles unreachable,
exactly the state the refit exists to prevent. The rule: **every
event-context thickness write — a divider drag, a grow on dock or
insert, an emptying remove's zeroing write — runs an explicit forced
layout pass
(`layoutSubtreeIfNeeded` on the container) between the write and the
perpendicular refit, then refits the perpendicular sides' chains**
(trailing-first give-back, budgets per this section's event-context
rule — the forced pass makes the frames fresh). The zeroing write's
refit is a no-op by construction (emptying a side only ever *grows*
the perpendicular extents, and the refit is shrink-only) — it stays in
the trigger list anyway so the rule is exhaustive and the no-op outcome
is forced-pass-protected rather than assumed. Round 4 caught the
rule's own hazard: a constant write does not solve synchronously, so
a refit running "immediately after writing its own constant" would
read the perpendicular side's *pre-write* frame — the budget
under-counts, the give-back under-shrinks, the refit only ever
shrinks (`guard excess > 0`) so nothing recovers it, and mid-drag the
error runs one event behind. The forced pass is D8's discipline,
applied to the same hazard in the restructure; uniform with it, one
budget rule in event contexts. **The resize path is exempt**: its
re-clamps suppress the per-write refit (its sweep order supplies the
refit, with the constant-derived budgets of D1's resize exception),
and the restructure states the rule as its own step (D8).

**Phase A delivers this refactor with no behavior change.** With only
left/right dockable, side-view-own-extent budgets equal today's
container budgets (fact 4), so PH0–PH13 must reproduce and S0–S8
re-run green before any row code lands.

### D2 — Container structure, the carving order, and masking

`DockingContainerView` gains a `PaletteRowView` pair (flipped). The
policy:

```swift
enum DockingCarvingOrder {
    case sidesFirst      // default
    case topBottomFirst
}
```

The structural pins are policy-dependent **in full**, including the
dividers — the round-1 draft wrongly claimed chains and dividers are
untouched by a restructure:

- `.sidesFirst`:
  - columns: leading/trailing to the container's edges; **top/bottom
    to the container** (full content height, as today);
  - rows: **top row's top to the container's top; bottom row's bottom
    to the container's bottom**; each row's leading/trailing to the
    adjacent column's inner edge, **inset by the column pair's visual
    extent (the bore width) while that column is non-empty** — the
    zero-spacing attachment: the end palette's own border row lands
    exactly on the pair's outer hairline, so the border reinforces
    the line instead of thickening it, and the pane's body starts
    flush against the pair. The column's grab strip reaches over the
    palette's edge invisibly (round 5's transpose, refined: the inset
    tracks `dividerBoreWidth` — see D3a). **The inset is conditional on
    membership (round 6, all three reviewers)**: an empty column
    takes zero extent *and* hides its divider — a hidden view neither
    draws nor hit-tests, so there is no strip to clear and the band
    reaches the container's edge exactly (a first row dock hugs the
    window edge like a first column dock does today; the
    empty-sides-reduce-to-today property holds). The container
    therefore stores **two pin variants per end** (flush, inset) —
    in a named **end-variant pin store**, deactivated and activated
    together with the rest at disposal (below) — and hands over
    **deactivate-first** when the adjacent side's
    membership changes (invariant 2(a)'s class; exactly one variant
    active ever; insert and remove are event contexts). The handover
    runs *before* the triggering dock's thickness write, so the
    write's forced layout pass and the perpendicular refit budget the
    post-inset extent;
  - column dividers: on the columns' inner edges, **top/bottom to the
    container** (full height, as today);
  - row dividers: on the rows' inner edges (the top row's bottom, the
    bottom row's top), **leading/trailing reaching the adjacent
    column's inner edge** (the same conditional variants and handover
    as the band, but anchored to the column's edge, not the band's
    inset) — their pairs run into the columns' pairs, and the
    resulting crossing squares are owned by the row strips (the
    pinned subview order; see D3a's meeting rules);
  - content: leading/trailing to the columns' inner edges (as today);
    **top to the top row's bottom edge; bottom to the bottom row's
    top edge** (replacing today's container top/bottom pins — fact 14's
    horizontal pins carry over unchanged, the vertical pair re-derives
    per policy).
- `.topBottomFirst`: the exact transpose — rows span the container's
  full width; columns live between the rows' inner edges, **their
  top/bottom pins carrying the same conditional inset as the
  zero-spacing attachment** — the column band's end sits at the row
  band's edge plus `dividerBoreWidth`, so the end palette's border
  lands on the row pair's outer hairline (two variants per end,
  deactivate-first handover on the adjacent row's membership
  change); row dividers span the full width; column dividers live
  between the rows' inner edges, **reaching them flush (constant 0)
  so their double rules run into the row pairs' edges and every
  junction closes**; content top/bottom to the rows' inner edges,
  leading/trailing to the columns' inner edges.

Uniform rule behind both policies: **the policy's bullets above are
the complete pin assignment** — each side takes the extent the policy
gives it from the container or from a perpendicular neighbor; there is
no simpler formula to optimize against (round 3 corrected a summary
sentence that contradicted the bullets: under `.sidesFirst` the
columns pin *both* axes to the container). **Subview order (rounds
5–6): the dividers stay last** — today's order is `[mainContentView,
leftColumn, rightColumn, leftDivider, rightDivider]`
(`:454–457`), the dividers drawn above and hit-tested first — and the
rows (or, under `.topBottomFirst`, the columns) join **before** the
dividers, as the content does, so the strips remain grabbable
everywhere they cross a perpendicular band. **Among the four dividers
a fixed order is stated for determinism (column dividers, then row
dividers)** — the row strips' reach to the columns' edges creates one
crossing square per junction, and the row strips, added last, own
those squares: drawn above and hit-tested first. With empty sides at zero
extent this reduces to today's geometry exactly (fact 14's pins,
re-derived per axis, the ends flush where the adjacent side is
empty), so two-sided layouts are pixel-identical under
both policies (R3's safety property).

Row thicknesses are required constraints (height, zero when empty)
exactly like column widths, and `deactivateConstraints` covers **all**
of: structural pins, all four chains, all four divider sets, all four
thickness constraints, and **the end-variant pin store** (fact 12's
audit, extended in rounds 7–8) — the flush/inset variants' *toggle*
is membership-driven, which is why they live in their **own named
store** rather than the structural set, but their *contents* are
policy-assigned (D2's transpose decides which bands' ends carry
variants and what they anchor to: the rows' and row dividers' ends
under `.sidesFirst`, the columns' and column dividers' under
`.topBottomFirst`), so the restructure replaces the store together
with the structural pins (D8). At disposal, whichever variant is
active binds the orphaned bands *to each other* — a constraint the
engine keeps alive after both views left the hierarchy. It cannot
force a solve of the host window (the content view's own pins are
structural, fact 14, and already deactivated), but it is a leak
the container's deactivate-everything discipline exists to close, so
the enumeration names the store.

**Masking decision (the row-overflow-inside case).** Under
`.sidesFirst`, a row's transient gap overflow or extreme minimum
overflow spills toward the right column's inner edge — *inside* the
window, where nothing clips it today (fact 10). The side views
(`PaletteColumnView`, `PaletteRowView`) therefore mask twice, with
AppKit's view-level mechanisms:

- **drawing**: `clipsToBounds = true` — `NSView`'s own property
  (macOS 10.9+; round 4 withdrew round 3's claim that it is
  UIKit-only, and prefers it over a layer mask: setting `wantsLayer`
  on the side views would layer-back every view below them — the
  palettes, dividers, and body views included — a rendering change
  the plan does not want; the panel's own layer pattern (fact 15) is
  the panel's, not the container's);
- **events**: an explicit `hitTest` clamp that returns `nil` for
  points outside the view's own bounds — AppKit hit-testing is not
  bounded by `clipsToBounds`, so without the clamp an overflowing
  row member's buttons would still click through over a
  perpendicular column's content.

The checklist probes the click-through case explicitly. For columns
the drawing clip changes nothing visible (their overflow was already
outside the window); for rows both mechanisms prevent drawing and
hit-testing over a perpendicular band. The accepted extreme (overflow
persists when even minimums cannot fit) remains, now clipped at the
side's own edge.

### D3 — The rows' machinery (the rotation)

Everything below reads its budget per §D1's rule — the side view's
own extent in event contexts (drag loops, fits), the constant
arithmetic inside layout passes — and caps at the row's trailing
edge — the row view's own boundary, which under `.sidesFirst` is the
right column's inner edge and under `.topBottomFirst` the window's
right edge (the round-1 draft's "window's right edge" was
policy-blind):

- **Seam dividers** (vertical, between side-by-side palettes): a drag
  resizes the palette to the left; the stack to the right rides along
  at gesture-start sizes, capping trailing-first at the row's own
  extent and restoring live; inert when the palette to its left is
  collapsed (the above-only rule rotates to left-only); a collapsed
  palette to the right rides along at its rail width. The divider's
  drag arithmetic is **axis-dispatched**: today's `PaletteDividerView`
  (`UtilityDockingLayout.swift`'s seam branch) reads `-dy`, sets the
  vertical resize cursor, and draws a horizontal grip pill when
  `dividerHandlesVisible` is on (the D3a knob governs every seam and
  trailing pill; off, only the members' touching borders remain) —
  a row's seam reads `dx`, sets the horizontal
  resize cursor, and draws a vertical grip pill (the D5a audit lists
  all three).
- **Trailing handle** past the last palette: grows it into free space
  within the row's own extent, reserving its own 7 pt extent; inert
  while its palette is collapsed.
- **Row divider** (the row's "little handle") on the row's inner edge:
  a vertical drag resizes the row's height. Minimum: **the 44 pt
  sliver floor** (`minimumPaletteHeight`), not the natural height —
  the vertical dimension scrolls (fact 13), so the column model's
  no-clip justification does not transfer; the column's shaped-width
  minimum has no row analog because a row's *height* is shared, not
  per-palette. Clamp precedence mirrors fact 5 exactly (the
  window-holds cap outer, wins over the minimum); the vertical space
  the carving leaves is the available extent. Every thickness write —
  this divider's included — refits the perpendicular sides (D1's
  perpendicular refit rule): under `.topBottomFirst` growing the row
  shortens the columns, whose chains give height back so their handles
  stay reachable.
- **Refit** (the "all others give back" policy rotated): after a
  growth or a window resize, the other palettes give back width
  trailing-first, each down to its own minimum — in a row the
  per-palette width minimum is its `contentWidth` (no horizontal
  scroller, fact 13); the height is not per-palette, so the 44 pt
  floor belongs to the row divider, not the refit. When even the
  width minimums overflow, the chain keeps its widths (the accepted
  extreme, now clipped by D2's masking).
- **Row thickness on dock** (`growRow`, the mirror of fact 6): the
  row's height grows to fit the newcomer — `max(current row height,
  the newcomer's floating height)` — capped at the available extent;
  a later, taller member grows the row, exactly as a wider palette
  grows a column. The palette's floating height is the carried
  constant (§D5's table). The grow refits the perpendicular sides
  where the carving makes them shrink (D1's perpendicular refit
  rule): under `.topBottomFirst` growing the row shortens the
  columns, whose chains give height back so their bottom handles
  stay reachable; under `.sidesFirst` the columns are container-tall
  and only the content yields — but the *column* side's grows and
  divider drags shorten the rows, which refit by the same rule.
- **Insertion gap & reordering**: the slot's size is the palette's
  *length* dimension plus the divider (width constant + 7 in a row;
  height constant + 7 in a column — the round-1 draft's gapHeight was
  height-only); the live mid-X lines decide the index; a drop left or
  right of a palette's vertical midline inserts before/after it. The
  gap's transient overflow clips at the row's bounds (D2).
- **Tiny rows degrade, never conflict.** The scroll view's vertical
  top/bottom pair is created at priority **999**, not required (fact
  11's stored pair keeps its identity; only its priority changes).
  Below roughly 37 pt of palette height the required pair crossed the
  header's pins; at 999 the scroll view yields and simply scrolls
  instead. In columns and floating panels this is behavior-neutral:
  heights floor at 44 pt everywhere except collapse, which deactivates
  the pair outright, so the pair never actually yields there. In a
  squeezed row — the accepted extreme, where the row keeps height the
  window cannot fit — the palettes degrade to scrolling rather than
  logging a conflict. Phase B ships this change; PH re-runs cover it.

### D3a — The dividers' final look (the user-refined design, verified pixel-by-pixel)

This section describes the **doubleLine** style — the default; D3b
below specifies the singleLine style's arithmetic.

The band dividers carry **double rules**; the seams between stacked
members keep the **single line + handle**. The palettes' own borders
are load-bearing throughout: every hairline lands exactly on a
border row, reinforcing it instead of thickening it.

- **Band dividers** (`RowDividerView`/`ColumnDividerView`): the strip
  straddles its band's edge — `stripExtent = hitWidth + 1`, the 1 pt
  reach into the band putting the band-side hairline ON the palettes'
  own border row; the channel (the bore: `dividerBoreColor`, default
  the window background) and the outer hairline at `1 + boreWidth`
  sit on the content side. The end palette's border lands on the
  outer hairline (the zero-spacing band inset = `dividerBoreWidth`),
  so the pane's body starts flush against the pair; the grab strip
  reaches over the palette's edge invisibly — in drawing. The
  hit-test follows the drawing bounds, so the strip's grab covers
  the end palette's edge up to `hitWidth − dividerBoreWidth` deep;
  clicks there start a divider drag, the settled trade of the
  zero-spacing attachment.
- **Junctions close as pipe elbows**: at an inset end both hairlines
  stop at `1 + boreWidth` — the outer stops on the perpendicular
  pair's outer hairline, the band-side stays out of the perpendicular
  pipe's channel — while the bore fill runs the strip's full width
  and is the mouth that covers the perpendicular pair's outer
  hairline at the bore's rows. No line crosses another, the bores
  connect through the chamber, and the bands' own palettes' borders
  carry the border rows through the corner. The crossing squares are
  owned by the row strips (the pinned subview order).
- **The bore API**: `DockingContainerView.dividerBoreColor` /
  `dividerBoreWidth` (didSets redraw the dividers and move the
  perpendicular bands' inset ends — the pair's outer hairline moves
  with the width); `UtilityDockingController.setDividerBore(
  color:width:)` stores, applies to every installed container, and
  hands the knobs to fresh ones at install; the demo reads
  `-DockingDividerBoreColor` ("r,g,b" or hex RRGGBB) and
  `-DockingDividerBoreWidth`, and the View ▸ Double-Line Separation
  submenu presets the width (1/2/4/8 pt, radio-checked against the
  controller — see D3b's preset-submenu note).
- **Seams and the trailing handle** (`PaletteDividerView`): the
  members touch edge to edge — their own borders read as the single
  line between them — and a centered grip pill is the handle; the
  strip (7 pt, centered straddle) is the grab. The pill's drawing is
  the container's `dividerHandlesVisible` knob — the controller's
  `setDividerHandlesVisible(_:)` (stored, applied, inherited at
  install), the demo's View ▸ Show Divider Handles toggle, and the
  `-DockingDividerHandles NO` launch argument (the Rust port's
  established boolean convention: only the literal `NO` hides them);
  the strips stay grabbable
  either way. The chain's budgets reserve the handle's own extent
  (`dividerHeight`) past the last member.

### D3b — The single-line style and its spacing and line-width knobs (the second divider style)

The singleLine style replaces the double rule and the bore with
**one hairline** and insets the members by an application-global
spacing **s** (`dividerSpacing`, default 8); the hairline itself
carries an application-global width **w** (`dividerLineWidth`,
default 1 — the extent it occupies on the band's inner-edge rows; 0
is legal: no visible line, pure spacing, the strip's grab
unaffected). The resizing areas are
the style's own: the region between two docked members (the seam's
gap), the member's bottom/right line (the trailing handle's straddle),
and the region between the members and the separator line, also over
the line (the band divider's strip). The line is inside the band, so
the main content stays pinned at the band's inner edge exactly as in
the double style. With **T** a band's thickness (the window border to
the band's inner edge) and `hitWidth = 8` unchanged:

- **The line**: one hairline (separatorColor; secondaryLabelColor on
  hover) occupying **w rows** at the band's inner edge — a top
  band's LAST rows [T−w, T), a bottom band's FIRST rows, a left
  band's last columns, a right band's first columns.
- **The members**: inset s from the window's border on the outer
  side, s from the line on the inner side, and s from both band ends
  along the band. A member's thickness is **T − w − 2s**; the first
  sits at `band.leading + s`, members separate by exactly s (the
  chain pin's constant), the last member's trailing edge at
  `band.trailing − s`.
- **The band divider strip**: extent **s + w + 8**, spanning
  [inner edge − w − s, inner edge + 8) — the s gap between the member
  and the line, the line's w rows, and the unchanged 8 pt
  content-side over-reach (the strip's leading edge lands exactly on
  the member's inner edge, adjacent, no overlap). The line draws at
  local `hitWidth` from the strip's CONTENT-side edge with
  height/width w — equivalently local y = 8 for a top band's strip,
  local x = 8 for a right band's strip (non-flipped local
  coordinates), local y = s for a bottom band's strip, local x = s
  for a left band's strip — and runs the strip's full length (the gap
  is the strip-local [8+w, 8+w+s) band-side region). The drag and
  cursor machinery is unchanged.
- **Junction corners — the adjacency rule**: at an inset end (a
  perpendicular band present) the strip stops at the perpendicular
  band's inner edge — the same constant-0 end pin as the double
  style's — and the line it draws starts exactly there, **flush
  against the perpendicular band's full-length line**, which owns the
  crossing square alone: reaching INTO the perpendicular band would
  stack the two separator fills on the crossing square and render it
  a darker blend (the pixel-verified defect this rule replaces).
  Under `.sidesFirst` the column's vertical line runs the full
  height and the row's horizontal line stops at its edge; under
  `.topBottomFirst` the transpose. The w × w corner square is the
  perpendicular line's alone — the width knob does not change the
  rule. At flush ends the line runs to the window's edge (at the
  content top it plugs into the chrome's separator row — an overlap
  by construction, left as is). The band's own end inset becomes the
  perpendicular band's inner edge at constant 0 (the double style
  keeps perpendicular thickness + boreWidth — the end-variant
  constant is style-dependent). No hairline stops: there is no bore
  to protect.
- **The seam**: the seam view fills the s-gap exactly — extent s
  pinned between the previous member's trailing edge and the next
  member's leading edge — and draws NOTHING (the gap itself is the
  grab; the drag semantics — resize the member before it, the
  members after ride along — are unchanged). The double style keeps
  the 7 pt straddle + pill.
- **The trailing handle**: keeps the 7 pt straddle at the last
  member's end edge (the member's own edge line is the visual grab),
  draws nothing, and its grow cap is `band.trailing − s`.
- **The pills**: never drawn in the single style — the handles knob is
  inert there by construction (the pills never draw regardless of
  it).
- **The budgets and floors**: the available member extent is band
  extent − 2s (the end paddings) − (n−1)·s (the seams' gaps; the line
  width is not per-member); the double style keeps the edge-to-edge
  budgets (extent − 7). The thickness floors (`thicknessMinimum`,
  the pair rebalance floor) and the dock's growth shift by the
  single style's overhead **w + 2s** — a band carries the line's w
  rows and both paddings beyond its members' own extent, so a dock
  preserves the palette's size exactly;
  `constantDerivedSideLength` subtracts just the neighbor thickness
  (no bore term — the line is inside the band). The
  `carvedDividerHitWidth` reserves are unchanged (the 8 pt over-reach
  is mode-independent).
- **The style switch** preserves the members' THICKNESSES — the
  band grows by w + 2s: each side with members shifts its thickness
  by **+ (w + 2s)** going double → single and **− (w + 2s)** going
  back (w the current line width), floored at the side's effective
  minimum (the palette minimum + w + 2s). The LENGTH budgets absorb
  the paddings and the (n−1) seam gaps, so a tight side refits
  shorter members. THEN the structural pins rebuild (the strip
  extent, the band-side straddle, and the end-variant constants
  changed), every occupied side's chain rebuilds, one forced pass
  gives the refit fresh frames, the refits run, and the strips
  redraw. **A live spacing or line-width change relayouts the same
  way WITHOUT the thickness shift** — they are spacing knobs, and
  the members' thicknesses ride their bands' fixed extents
  (changing by 2Δs and Δw; the style switch's shift is the
  thickness-preserving exception). Empty sides
  stay at zero. The status bar, the drop badge, and the floating
  palettes are unaffected.
- **The API**: `DockingDividerStyle` (`.doubleLine` the default,
  `.singleLine`); `DockingContainerView.dividerStyle` /
  `dividerSpacing` / `dividerLineWidth` (the two numeric knobs clamp
  negatives to 0 and still relayout, mirroring the bore width
  clamp's shape; `dividerLineWidth` is inert in the double style —
  the pair's hairlines stay 1 pt);
  `UtilityDockingController.setDividerStyle(_:)` /
  `setDividerSpacing(_:)` / `setDividerLineWidth(_:)` — stored,
  handed to every installed container, inherited at install (the
  spacing-then-style-then-width order; the width is part of the
  single-mode relayout). The demo reads
  `-DockingDividerStyle Single|Double` (case-insensitive; anything
  else keeps the default), `-DockingDividerSpacing <number>`, and
  `-DockingDividerLineWidth <number>`, and the View ▸ Use
  Single-Line Dividers toggle (checkmark + validation, folded into
  `validateMenuItem`; the handles item stays and is simply inert in
  the single style). The View menu also presets the three numeric
  knobs as radio submenus after the toggle — **Double-Line
  Separation** (1/2/4/8 pt, through `setDividerBore(color:width:)`
  keeping the bore's color), **Single-Line Spacing** (4/8/12/16 pt),
  and **Single-Line Line Width** (1/2/3 pt) — each item carrying its
  value, validation marking exactly the item matching the
  controller's current value (the checkmark follows launch arguments
  and API writes), and the knobs freely settable while the other
  style is active — inert until their style applies, useful
  pre-configuration.

### D4 — Drop regions, corners, highlight, disabled sides

**Coordinate spaces.** Left/right stripes test against the window
frame's x-extent (as today, fact 8 — the title bar does not affect x).
Top/bottom stripes test against the **content rect's** y-extent: the
top stripe reaches down from the content's top edge, the bottom stripe
up from the content's bottom edge — the title bar is never a landing
zone, and the highlight (drawn in the content view) is flush with the
same edges it tests. `landingWidth` keeps its name but is specified
honestly: the stripe's **depth perpendicular to its edge** (220 by
default). The caps are per axis and use the same coordinate spaces:
each stripe caps at `(axis extent − 40) / 2` — the horizontal axis
uses the frame's width, the vertical axis the content rect's height.

**Docked sides.** A side with a docked band is its band **capped at
the axis budget** (fact 7 — the plan drops the uncapped "exactly"
wording; the README's cap note covers the extreme). The yield rule is
restated in its true, general form: **on each axis independently, the
side with the wider docked band keeps its region; the other side
yields** — deciding docked-vs-stripe and docked-vs-docked alike, on
the horizontal axis (left/right) and the vertical axis (top/bottom)
separately.

**Disabled sides that still host a band (fact 7's carried gap, now
fixed).** The budget arithmetic must include the docked extents of
disabled sides — a disabled side's docked column still occupies its
space, and the opposite stripe must not swallow it. The pinned rule:
on each axis independently, every **enabled** side's region extent is
capped at `axis budget − the disabled sides' docked extents on that
axis`, so an enabled stripe or band can never extend over a disabled
side's docked band. Disabled sides contribute their docked extent to
the axis budget but no stripe; `dropTarget` never returns a disabled
side; a cursor over a disabled side's docked band falls through to
the next candidate per the corner procedure below. The yield rule
(fact 7's wider-band rule) applies among **enabled** docked sides
only — a disabled band does not yield its region to anyone, and no
enabled region is sized against it as a competitor, only as occupied
space. Docked palettes on a disabled side keep working (chevrons,
seams, handles, tear-away) as today.

**Corner resolution** (a corner lies in up to two stripes and/or
docked bands), deterministic and complete:

1. Candidates are the sides whose region (stripe or docked band)
   contains the cursor, among enabled sides — plus disabled sides'
   docked bands, which are *occupied*, not candidates: a candidate
   region — stripe **or perpendicular docked band** — whose area
   overlaps a disabled side's docked band does not win there; the
   cursor over that overlap falls through to the next candidate.
2. If exactly one candidate remains, it wins.
3. If two remain (different axes — one axis cannot produce two
   candidates), the **nearest window edge wins**. The measure is the
   cursor's distance to the candidate's window edge — for a horizontal
   side, `cursor.x − frame.minX` from the left / `frame.maxX −
   cursor.x` from the right; for a vertical side, the same measure
   against the content rect's top/bottom edges — and the **smaller
   distance wins**: the cursor hugging the left edge inside the top
   stripe's reach is aiming at the left, exactly as the two-sided
   story's edge-hugging drag docks left. (Round 3 caught an inversion
   here: "deepest penetration" rebased onto the outer edge with
   *larger wins* picks the side whose edge is *farther* from the
   cursor — nearest the region's exit, the least aimed-at side — so
   the canonical drag-along-the-left-edge gesture inside the top
   stripe's reach resolved TOP. Depth-from-outer-edge and
   larger-wins contradict; nearest-edge is the rule the gesture
   demands.)
4. Ties (equal distance within 0.5 pt) break in the fixed order
   left, right, top, bottom.

`dropTarget`'s first-match loop (fact 8) is replaced by this
procedure; the winner carries the insertion index computed against the
winner's side.

**Highlight geometry.** The highlight draws the **winning side's
region as a full band along its edge** — full content height for
left/right (as today), full content width for top/bottom — flush with
the window's edge and the content's boundaries along the edge, with
the region's depth perpendicular. It does not truncate at
perpendicular docked bands: in a corner the drop may resolve to the
perpendicular docked side while the band is displayed (the visual is
approximate in the overlap), and the checklist verifies the *drop*
behavior at corners, not the band's corner pixels. The overlay gains
the four-way side switch (fact 9's ternary in `draw` becomes a
four-way match; the audit in D5a lists it).

### D5 — Application API, the constant plumbing, and the four-way audit

**Facts corrected from round 1:** `toggle(kind:)` takes a
`UtilityKind` and no side; `dock(_:inWindow:side:at:)` and
`tearAway(_:)` are the side-taking entry points; their *signatures*
stay unchanged (the side parameter already exists where needed).

**The three-state ladder.** `setDockedLayout(_ docked: Bool)` becomes
`setDockedLayout(_ layout: PanelLayout)` with
`enum PanelLayout { case floating, column, row }`, and the ladders:

| layout | width | height |
| --- | --- | --- |
| floating | required | 250 (the panel window owns it) |
| column | 250 (the column's pins own it) | 999 |
| row | 999 | 250 (the row's pins own it) |

`markDocked` gains the axis (`markDocked(in: side)`), still called
*before* adoption, so the palette already yields the correct dimension
when it enters the tree — the invariant the round-1 reviewers flagged
as the collapse-class hazard if guessed wrong.

**The constant plumbing, rotated (facts 3's mirror).** One rule added
in round 2 and corrected in round 3: **every width-shaping operation
in a row — seam drag, trailing-handle drag, the refit's give-back
writes — writes both `widthConstant` (the live, owned constant) *and*
`currentWidth`.** Today `currentWidth` is written only by the floating
side grips, and the column path *reads* it in two places
(`growColumn`, `:851`; `setColumnWidth`'s minimum, `:670`). Without
the sync, a palette seam-shaped in a row and then torn away would
restore its pre-dock floating width (`tearAway`'s
`max(contentWidth, currentWidth)` reading a stale value), and a
re-dock into a column would grow toward a width the row never shaped.
With it, `tearAway`'s existing read needs no new path and the column
dock sees the shaped width. The **refit's give-back writes join the
list** (round 3): the refit squeezes widths on every window resize,
and a squeeze that does not sync leaves `currentWidth` at its
pre-squeeze value — the same staleness class one paragraph up,
reached through the refit path. The sync is the exact row analog of
the column model, where fitColumn's squeezes persist into tear-away
through the live `heightConstant`.

**The rail is exempt from the sync (round 3; scope corrected in
round 4).** The exemption is scoped to the palette's *collapsed
state*, not to the two collapse operations: **`currentWidth` is only
ever written for expanded palettes** (floating grips, seam drags,
handle drags, refit give-backs). No write that touches a collapsed
palette — the rail's own collapse/expand, a seam drag's riding
restore (the below stack's sizes restore unconditionally, and a
collapsed rail rides along at its 30 pt `widthConstant`), a refit
give-back against a collapsed member — may write `currentWidth`,
which keeps the palette's *expanded* shaped width. Round 4 caught
the seam-restore hole: were the sync attached to the restore write,
a collapsed rail's `currentWidth` would become 30; expand would then
restore `widthConstant` from `expandedWidth` but not `currentWidth`,
and the shaped width would be lost permanently — `tearAway`'s
`max(contentWidth, currentWidth)` and `growColumn` reading the rail
width forever. The collapse-time contamination matters the same way:
a still-collapsed rail torn away or re-docked into a column would
carry 30 — the column's minimum would floor at `max(30, 120)` while
the palette's `contentWidth` is larger, `growColumn` could not
recover it, and the palette would squeeze below its content width
with no horizontal scroller — the one clipping the design forbids. A
rail always travels expanded (`beginDraggingUtility` un-collapses
before `tearAway`), so the carried width is the shaped one.

| transition | owned dimension (length) | yielding dimension (thickness) |
| --- | --- | --- |
| float → column | carry the floating height into `heightConstant` (as today) | `currentWidth` keeps the floating width |
| float → row | carry the floating height into `heightConstant`; the palette's width is `widthConstant` (owned in-row) | the stale `heightConstant` is refreshed by the carry |
| column → float | `heightConstant` = the shaped docked height (as today) | width restores `max(contentWidth, currentWidth)` (as today) |
| row → float | width restores `max(contentWidth, currentWidth)` — `currentWidth` is the synced row-shaped width, so the existing read is correct | height restores `max(heightConstant, panelHeight)` — `heightConstant` is the carried floating height, never written while row-docked (the refit and rail write widths in a row) |
| column → row (re-dock) | detach runs first (`markFloating`), so the palette carries its column height; the row dock then treats it as the float→row carry | per the two rows above |
| row → column (re-dock) | detach runs first (`markFloating`), so the palette carries its row-shaped width through the synced `currentWidth`; the column dock then treats it as the float→column carry, and `setColumnWidth`'s minimum and `growColumn` read the shaped width, never a stale floating width | per the two rows above |

`tearAway`'s deliberate-size promise gets its row counterpart in the
README: a palette torn from a row comes back at least at its natural
size, keeping the width it was seam-shaped to in the row.

**The four-way audit (D5a).** Every binary `side == .left ? … : …`
ternary compiles unchanged with four cases and silently misroutes —
the plan enumerates them; each becomes a four-way match or a
per-axis dispatch:

- `documents(for:)`, `column(for:)`, `widthConstraint(for:)`,
  `chain(for:)`, `dividers(for:)`, `setChain`, `setDividers`,
  `columnWidth(for:)` (`UtilityDockingLayout.swift:875–899, 660`);
- `insert`'s documents ternary (`:532`), `membership(of:)` (`:570`),
  `isEmpty` (`:497` — gains row arrays), `updateColumnVisibility`
  (`:861`);
- `ZoneHighlightView.draw`'s x ternary (`:74`);
- `ColumnDividerView`'s drag direction and draw line (`:347, :373`);
- **`PaletteDividerView`'s vertical-only arithmetic** — the seam
  branch's `-dy` drag delta, `resizeUpDown` cursor, and horizontal
  grip pill (drawn only when `dividerHandlesVisible` is on, per the
  D3a knob) carry no side test at all; in a row the seam reads `dx`,
  sets the horizontal cursor, and draws a vertical pill (D3's axis
  dispatch). The **trailing-handle branch** is vertical-only the same
  way: `above.panelView.frame.minY` (`:183`), `column.bounds.height`
  (`:184`), and `maxHeight = max(minimum, columnHeight − paletteTop −
  dividerHeight)` (`:224`) become minX/width reads in a row;
- **the opposite-side ternaries** — `setColumnWidth`'s and
  `growColumn`'s `side == .left ? .right : .left` (`:671`, `:856`)
  silently map `.top`/`.bottom` to **`.left`** (the else branch);
  each becomes a per-axis neighbor lookup (left↔right, top↔bottom);
- **the controller's drag-session flag** — D8's defer-and-apply reads
  it; the audit keeps it visible so the restructure's session check
  stays in the four-way review;
- `dropTarget`'s stripe test (`UtilityDockingController.swift:286`);
- `hostWindowWillClose`'s two-array iteration (`:502` — all four);
- `effectiveLandingWidths`'s left/right reads (`:312, :327–328` — both
  axes);
- `updateInsertionGap`'s `gapHeight` (height constant → the palette's
  length constant per axis);
- `toggleCollapse`'s `fitColumn` (axis-aware fit);
- the disable trap's message (`:421`);
- `applyDockingRegionDefaults`'s key name (`AppDelegate.swift:75` —
  top/bottom read their own keys);
- `detachFromHost`'s dispose path and `deactivateConstraints`
  (row chains, row dividers, row thickness constraints).

**Wiring.** Per-side defaults keys extend to
`DockingTopEnabled` / `DockingTopLandingWidth` /
`DockingBottomEnabled` / `DockingBottomLandingWidth`, read at launch
through the argument-domain route; `DockingCarvingOrder`
(`sides` / `topBottom`) likewise. The `landingWidth` convenience
becomes left+right only (documented; top/bottom are per-side).

### D6 — Collapse in rows: the rail (full spec; Phase D, independently shippable)

The mirror of collapse: the palette's *own* dimension in a row is
width, so collapse squeezes it to a rail — close button on top,
chevron below, title hidden, width = `headerExtent` (30 pt) — and
expand restores the shaped width.

Mechanics, specified against facts 11 and 13:

- The collapse state machine becomes axis-aware:
  `setCollapsed` writes **widthConstant** in a row (restoring from a
  stored `expandedWidth`), heightConstant in a column (as today, from
  `expandedHeight`).
- The scroll view **hides** in a rail, and **all its pins stay
  active** — the round-1 draft claimed the horizontal pair "cannot be
  satisfied at 30 pt" and deactivated it; that was wrong. The
  horizontal leading/trailing pair ties the scroll view to the
  *palette's own edges*: at rail width the clip view is 30 pt wide,
  the body inside simply has no visible viewport — every pin solves.
  No new deactivation exception arises in a row rail. (A column's
  collapse keeps today's sanctioned vertical-pair deactivation —
  reclassified in round 3: after the 999 change that pair would
  *degrade* at headerExtent rather than conflict, so the deactivation
  is not an unsatisfiability rescue but the **no-demand collapse
  contract** — a hidden scroll view carries no height demands by
  design. See invariant 2(b).)
- The header's required pins cannot fit a 30 pt rail (close 8 + 18 +
  6 + 18 + … ≈ 50). The rail swaps in a stored alternative header
  set — close: leading 6 / top 6; chevron: centered under close —
  handing over **deactivate-first** (the standard horizontal header
  pins drop before the rail set activates, the same discipline as
  the title-pin handover, so no solve ever sees both). Expand hands
  back the same way. This is a **single-owner handover**, not an
  unsatisfiability deactivation: invariant 2's (a) handover class, not
  its (b) deactivation class. Activation changes run at collapse —
  an event context.
- The rail's minimum in the refit and seam arithmetic is
  `headerExtent` (30), mirroring the column's collapsed header minimum.
- The seam's left-only inert rule, the trailing handle's inert rule,
  and the gap's slot width (rail width + divider) all read the
  palette's collapsed state, axis-blind as today.

**Fallback** (if the rail is rejected in a later round): rows show no
chevron and never collapse; `setDockedLayout(.row)` then hides the
chevron (axis-blind `isHidden = !docked` gains a row case). The plan
recommends the rail; Phase D ships it with its own acceptance
criteria, or the fallback lands there instead — decided before
implementation, not during.

### D7 — Constants

| constant | value | role |
| --- | --- | --- |
| `minimumMainWidth` | 200 | content strip between columns (exists) |
| `minimumMainHeight` | 120 | content strip between rows; clamped in the row thickness setter with fact 5's precedence |
| `minimumMiddleClearance` | 40 | per-axis stripe band (frame width; content height) |
| `minimumPaletteHeight` | 44 | column sliver floor **and row-height minimum** (the row divider's floor) |
| row member width minimum | `contentWidth` | row refit floor (no horizontal scroller) |
| `headerExtent` | 30 | collapsed header height / rail width |
| thickness floor | 120 | column width floor (exists); the row height floor is 44 — the asymmetry is deliberate (fact 13) |

### D8 — The restructure protocol

- **Defer-and-apply.** The `carvingOrder` setter **stores the policy
  immediately and defers the restructure while a drag session is
  live** — the restructure runs at the session's end. Round 3 pinned
  its nature: this is a **programmatic-safety property, not a user
  interaction** — a menu click cannot reach the setter mid-drag (the
  tracking loop dequeues only mouse events, and its `.leftMouseDown`
  case exists precisely because queued clicks arrive late and end the
  drag before redispatching), so the reachable mid-session callers
  are programmatic: an lldb setter call, or the self-test's
  session-flag seam. The round-2 "user should not lose the click"
  rationale is withdrawn. The controller's session flag is
  the deferral's trigger and is listed in the D5a audit. When the
  restructure runs, it **closes the insertion gap first** on every
  container (the gap pin survives a structural rebuild; an open gap
  against pre-restructure geometry is meaningless).
- Restructure is a controller operation run from event contexts only
  (launch wiring, a menu action, or a drag session's end — all event
  contexts; invariant 4 note from round 1).
- The restructure **re-clamps and refits all four sides, including
  the perpendicular ones.** Switching the carving changes every band's
  available space: a row that spanned between columns now spans the
  full width, a column that was container-tall now lives between
  rows. Each side's thickness is re-clamped against the new carving's
  arithmetic (D1's formula) and each side's chain is refit
  (trailing-first give-back) — a restructure that only re-pinned
  geometry without re-clamping would leave stale constants demanding
  space the new carving does not give, the exact conflict class the
  rewrite's invariant 1 exists to prevent. **The restructure also
  re-derives the end-variant store (round 8, all three reviewers):
  the old policy's variants are deactivated and the new policy's are
  activated per current membership — deactivate-first, before the
  forced layout pass.** The store's contents are policy-assigned
  (under `.sidesFirst` the rows' and row dividers' ends carry the
  variants; under `.topBottomFirst` the columns' and column
  dividers', and the rows span full width with none) — a restructure
  that re-pinned only the structural set would leave a stale row-end
  variant active against the new `row.leading = container.leading`
  pin: two required pins on one edge to different anchors, the
  double-pin required conflict invariant 2(a) forbids, surfacing at
  the restructure's own forced pass. **The deactivate-first
  discipline holds *across* both sets (round 9): all old-policy
  pins — structural and variant — are deactivated before any
  new-policy pin is activated** (the two sets swap edges that
  coincide — `row.leading` above — and this codebase's own precedent
  is that a synchronous solve can catch a transition mid-flight, the
  title-pin handover's rationale; `rebuildChain` already follows the
  all-old-down-before-new-up order today — `:686` deactivates the
  old chain, `:722` activates the new pins, and nothing between
  activates). **The refit's budget
  source is pinned (round 3): the restructure runs an explicit forced
  layout pass (`layoutSubtreeIfNeeded` on the container) between the
  re-pin/re-clamp and the refit** — the frames in scope mid-method
  are pre-restructure stale, and a refit reading them would measure
  the old carving, under-shrink, and overflow into D2's mask. After
  the forced pass every side extent is fresh, so the refit uses D1's
  event-context rule unchanged.
- A container created after a policy change inherits the current
  policy (`installContainerIfNeeded` passes it; round 1's draft let
  fresh containers default silently).
- **Runtime driver:** Dock ▸ "Toggle Carving Order (Debug)" with
  `validateMenuItem` state, mirroring the left-docking toggle — the
  mid-run restructure path ships exercised (round 1's draft had no
  driver). **Round 4 withdrew the key-equivalent driver** (all three
  reviewers): the tracking loop dequeues only mouse events, and menu
  key equivalents are performed from `sendEvent` on *dequeued* events
  — a key press during a drag stays queued and lands after the
  session ends, an immediate apply the deferral never engaged in;
  the step would pass vacuously. The mid-session drivers are the
  **lldb setter call** (the checklist's mid-drag step) and the
  **session-flag seam** (the self-test's PH20) — the same drivers the
  deferral was designed for; the item keeps the left-docking toggle's
  shape, empty key equivalent included. The deferral is scoped to the
  **palette drag session** by design; the divider-drag loops (seam,
  column, row) apply a programmatic policy change immediately — every
  write stays clamped through `setSideThickness`, so invariant 1
  holds, but the gesture continues from a stale snapshot (a visible
  jump). Recorded as a conscious scope decision at Phase C review:
  only the palette session needs the defer-and-apply contract (D8);
  plumbing the flag into the divider loops is churn against a
  programmatic-only scenario.

## 4. Invariants (rotated, not weakened; the audit list)

1. Nothing demands a window-frame change. Every budget and cap reads
   the side view's own extent or the carving's available space; the
   window-holds cap is always the outer clamp; empty sides take zero
   extent; a restructure changes constants and structural pins only.
2. One owner per dimension via the three-state ladder's priority
   flips. Sanctioned activation exceptions, the closed set restated
   after rounds 2, 3, and 6: (a) **handovers** — deactivate-first,
   both directions, so no solve sees two owners at once: the title-pin
   handover (a real double-pin hazard, the rewrite's own repair), the
   row rail's header swap (the standard header set hands to the rail
   set), and **the end-variant handover** — the flush/inset pin pair
   at each end of the rows and row dividers under `.sidesFirst`
   (columns and column dividers under `.topBottomFirst`), flipped on
   the adjacent side's membership change from `insert`/`remove`;
   "exactly one variant active ever" is load-bearing here above all —
   two active variants pin the band's one edge to the same anchor at
   two constants, a required 8 pt conflict, the window-frame-demand
   class invariant 1 forbids; (b) **the no-demand collapse contract**:
   a collapsed palette's hidden scroll view carries no dimension
   demands — the column's vertical-pair deactivation, kept *as the
   designed demand-free state* (after D3's 999 change the pair would
   degrade at headerExtent rather than conflict; the deactivation is
   the contract, not a rescue from unsatisfiability). The row rail
   needs no member of this class (its scroll pins all solve at rail
   width). All run from event contexts, each with its rationale
   recorded at the site. The scroll pair's creation priority (999,
   D3) is a ladder tweak, not an exception.
3. Adoption hygiene at every adoption site.
4. Structural mutations only from event contexts — insert, remove,
   restructure, collapse.
5. Side views mask their bounds twice — `clipsToBounds` for drawing
   (AppKit's own view-level property) and an explicit `hitTest`
   clamp for events (AppKit hit-testing is not bounded by it):
   transient gap overflow and extreme overflow clip at the side's own
   edge; nothing draws or hit-tests over a perpendicular band.

## 5. Implementation phases and acceptance

- **A — axis refactor, no behavior change.** Acceptance: PH0–PH13
  reproduce bit-for-bit (including the width logs); the full S0–S8
  checklist re-runs green; zero conflict lines; frame stability; and
  the **resize-path equality check** — in the self-test's resize
  phases, the constant-derived budgets (D1's arithmetic) equal the
  solved side extents the old container reads would have produced,
  logged side by side, so the refactor provably changed no geometry.
- **B — rows.** `PaletteRowView`, rotated dividers (the axis-
  dispatched seam and handle arithmetic), chains, refit, seam, gap,
  insertion; top/bottom drop regions and highlight; corner
  resolution; masking (clipsToBounds + hit-test clamp); the
  three-state ladder and the constant plumbing with the
  `currentWidth` sync (rail-exempt, refit included); the scroll
  pair's 999 priority; the perpendicular refit (D1's rule — under
  the phase's `.sidesFirst`-shaped pins, column grows and divider
  drags refit the rows). **Collapse is not in B**: the chevron stays
  hidden while docked in a row — through an **explicit row case in
  `setDockedLayout`** (the axis-blind `isHidden = !docked` the
  round-2 text cited *shows* the chevron: docked is true for `.row`;
  hiding needs the row case, as D6's fallback states) — until Phase
  D ships the rail. Hidden also makes it unclickable, so no collapse
  semantics can run in a Phase-B row. The round-1 draft had B's
  checklist mirror collapse, which contradicted the hidden chevron.
  Self-test gains PH14 (dock a row — **the first dock on a fresh
  container, both adjacent sides empty: the band hugs the window's
  edges exactly, no dead margins**; frame stability; row thickness
  growth — **then the end-variant handover pair**: dock a palette
  into a flanking column and the row's near end flips flush→inset
  *before* the thickness write, the forced pass solving both changes,
  and the perpendicular refit shrinks the row's members by the
  column's width + hitWidth; tear the column palette out and the end
  flips inset→flush — the emptying remove's zeroing write is itself a
  thickness write in D1's trigger list, so the forced pass runs and
  the shrink-only refit is a no-op, the row's extent only growing), PH15 (reorder + gap in a row; index stability over live
  mid-X), PH16 (seam drag + refit in a row), PH17 (corner probes:
  docked-vs-stripe, stripe-vs-stripe, **docked-vs-docked** — a left
  column and a bottom row docked, the drop in their overlap resolving
  by nearest edge — nearest-edge, tie order, disabled-side
  fallthrough), PH18 (cross-axis re-dock: column→row and row→column,
  verifying the plumbing table's carries — the shaped height into
  the row, the synced `currentWidth` into the column; a squeezed
  palette carries its squeezed width). Checklist gains the mirrors
  of S1 (row dock frame stability), S2/S3 (stacking, handles,
  scrolling in rows — no collapse steps), S6 (drop discipline for
  top/bottom), S7 (the new region keys), S8 (window narrowed with
  rows — refit; window close with row-docked palettes — teardown),
  the **cross-axis refit step**: with a row docked, widen a column
  by its divider — the row's palettes give width back
  (trailing-first) so the row fits between the columns and its
  trailing handle stays reachable; and the **masking hit-test
  probe**: with a row's accepted-extreme overflow reaching a
  column's band, a click in the overlap hits the column's content,
  never the clipped row member.
- **C — carving order.** The policy enum, restructure
  (defer-and-apply, gap-closing, forced layout pass, all-sides
  re-clamp + refit), inheritance on container install, the Debug
  menu driver, the launch wiring. Self-test
  gains PH20 (restructure with both orientations docked: window
  frame identical, all four bands' geometry solved, gap closed — with
  the gap's opening witnessed first, so the close cannot pass
  vacuously — and the gap held open through the deferral, forced
  layout pass, re-clamp + refit after — the deferral itself
  is exercised programmatically: set the policy with the session
  flag up, assert the restructure waits, end the session, assert it
  ran — the self-test cannot run modal drags, so it drives the flag
  seam directly; the arm is PH20 because Phase B's review rounds
  already spent PH19 on the pair rebalance). Checklist: toggle mid-run with mixed docked
  sides; toggle mid-drag — set the policy from lldb while a drag
  session is live, verify the restructure lands at the drag's end;
  launch under both policies; a fresh window after a toggle inherits
  the policy.
- **D — collapse in rows** (the rail, or the fallback if rejected):
  PH21 (rail collapse/expand in a row; refit accounting; seam/handle
  inert rules; the slot width; tear-away from a rail — the carried
  width is the shaped one, `currentWidth` never 30; the
  deactivate-first header swap in both directions) and its checklist
  mirror. With the rail, the chevron unhides for row-docked palettes.
  Carried from Phase C review: a transposed disabled-band probe —
  under `.topBottomFirst`, a row docked and a flanking column
  **disabled**, a cursor on the row's near end falls inside the
  column's claimed band and the drop is refused (the accepted
  transpose of Phase B's rule); walk it once so the one region rule
  whose transposition no arm asserts is on record.
- **E — README (the four-side story, the carving policy, corner rules,
  the tear-away promises per axis), API reference, HANDOFF.**

Each phase ships behind the global criteria: zero "Unable to
simultaneously satisfy constraints" lines, the host window's frame
identical before and after every container-touching step, and the
self-test's relationships holding at any restored window size.

## 6. Open decisions — SETTLED by the user (2027-01-01)

1. Collapse in rows: **the rail** (D6's full spec; Phase D ships it —
   a collapsed row palette becomes a 30 pt rail, expand restores the
   shaped width, the chevron unhides for row-docked palettes).
2. Corner resolution: **as specified in D4** — candidates → nearest
   window edge (smaller distance wins) → fixed order, disabled bands
   occupied-not-candidates.
3. Default carving order: **`.sidesFirst`**.
4. **`minimumMainHeight = 120`**, and the deliberate 44-vs-120 floor
   asymmetry (D7) stands.
