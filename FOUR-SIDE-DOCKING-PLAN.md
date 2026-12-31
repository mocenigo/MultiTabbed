# Four-side docking — design plan

Copyright 2026 Roberto Avanzi. All rights reserved. Distributed under the MIT License.

Status: ROUND 1 — revised after the first review round (three reviewers:
Mistral, DeepSeek, GLM; 44 findings, every one folded in or explicitly
deferred). The plan iterates with the same three reviewers until no
further defects are found; only then is it implemented, the
implementation is again reviewed iteratively, and only then do
automated UI tests run. Reviewers verify every claim against the
current source (`MultiTabbed/UtilityDockingDocument.swift`,
`UtilityPaletteView.swift`, `UtilityDockingLayout.swift`,
`UtilityDockingController.swift`, `AppDelegate.swift`) and the README's
utility-docking section.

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
   reads the **column's** `bounds.height` (`:224`). These coincide
   today only because the structural pins tie each column's top and
   bottom to the container's (`:461–466`).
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
    chevron centerY, title top 8, title leading after close/chevron)
    are required and always active.
12. `deactivateConstraints` covers structural pins + both chains + the
    two width constraints (`:523–526`). `isEmpty` tests both document
    arrays (`:497`); `hostWindowWillClose` iterates
    `leftDocuments + rightDocuments`.
13. The body scrolls vertically when squeezed; the 44 pt sliver floor
    (`minimumPaletteHeight`) is the vertical minimum — height can go
    below natural without clipping. Width cannot (no horizontal
    scroller); hence the column-width minimum is shaped-width-based.

## 3. Design

### D1 — The axis abstraction, and the budget rule

Every layout function is parameterized by an axis:

- left/right: *length* vertical (heights, top-down stacking), *thickness*
  horizontal (the column's width).
- top/bottom: *length* horizontal (widths, left-to-right stacking),
  *thickness* vertical (the row's height).

**Budget rule (the round-1 blocker, stated once):** every length
budget — `fit`'s budget, the seam drag's cap and below-minimums, the
trailing handle's clamp, the insertion pin arithmetic — is measured
against **the side view's own extent along its length axis**
(`column.bounds.height` today for the handle, and for everything else
after this change: `sideView.bounds.length`), never the container's
bounds. Today's container reads (fact 4) are valid only because
columns are container-tall; under either carving with perpendicular
bands docked, the side's own extent is strictly smaller, and any
container-based budget overflows the side's floor. Symmetrically, every
*thickness* cap (grow, divider drag, re-clamp) is measured against the
space the carving leaves for that side: `available = the side's own
thickness extent` clamped by the same precedence as fact 5 (the
window-holds cap is the outer clamp and wins over the minimum).

The axis descriptor drives: `rebuildChain`, `dividerPins`,
`fit` (trailing-first give-back), `applySeamDrag` +
`seamDragStartHeights`, `insertionIndex` (mid-X), `insertionPin`, the
gap, `grow`, the thickness setter, `resizeSubviewsWithOldSize:`, and
`updateColumnVisibility`.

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
    adjacent column's inner edge;
  - column dividers: on the columns' inner edges, **top/bottom to the
    container** (full height, as today);
  - row dividers: on the rows' inner edges (the top row's bottom, the
    bottom row's top), **leading/trailing to the adjacent column's
    inner edge** — never across a column;
  - content: leading/trailing to the columns' inner edges (as today);
    **top to the top row's bottom edge; bottom to the bottom row's
    top edge** (replacing today's container pins, fact 9's reduction
    below).
- `.topBottomFirst`: the exact transpose — rows span the container's
  full width; columns live between the rows' inner edges; row dividers
  span the full width; column dividers live between the rows' inner
  edges; content top/bottom to the rows' inner edges, leading/trailing
  to the columns' inner edges.

Uniform rule behind both policies: **the content view pins to the four
side views' inner edges, and each side's pins reach the container only
along its own axis**; the perpendicular extent comes from the
policy-assigned neighbor. With empty sides at zero extent this reduces
to today's geometry exactly, so two-sided layouts are pixel-identical
under both policies (R3's safety property).

Row thicknesses are required constraints (height, zero when empty)
exactly like column widths, and `deactivateConstraints` covers **all**
of: structural pins, all four chains, all four divider sets, and all
four thickness constraints (fact 12's audit).

**Masking decision (the row-overflow-inside case):** under
`.sidesFirst`, a row's transient gap overflow or extreme minimum
overflow spills toward the right column's inner edge — *inside* the
window, where nothing clips it today (fact 10). The side views
(`PaletteColumnView`, `PaletteRowView`) therefore set
`clipsToBounds`/`masksToBounds = true`: overflow clips at the side
view's own bounds. For columns this changes nothing visible (their
overflow was already outside the window); for rows it prevents drawing
and hit-testing over a perpendicular column. The accepted extreme
(overflow persists when even minimums cannot fit) remains, now clipped
at the side's own edge.

### D3 — The rows' machinery (the rotation)

Everything below reads its budget from the side view's own extent
(§D1) and caps at the row's trailing edge — the row view's own
boundary, which under `.sidesFirst` is the right column's inner edge
and under `.topBottomFirst` the window's right edge (the round-1
draft's "window's right edge" was policy-blind):

- **Seam dividers** (vertical, between side-by-side palettes): a drag
  resizes the palette to the left; the stack to the right rides along
  at gesture-start sizes, capping trailing-first at the row's own
  extent and restoring live; inert when the palette to its left is
  collapsed (the above-only rule rotates to left-only); a collapsed
  palette to the right rides along at its rail width.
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
  the carving leaves is the available extent.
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
  constant (§D5's table).
- **Insertion gap & reordering**: the slot's size is the palette's
  *length* dimension plus the divider (width constant + 7 in a row;
  height constant + 7 in a column — the round-1 draft's gapHeight was
  height-only); the live mid-X lines decide the index; a drop left or
  right of a palette's vertical midline inserts before/after it. The
  gap's transient overflow clips at the row's bounds (D2).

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
space, and the opposite stripe must not swallow it. Rule: disabled
sides contribute their docked extent to the axis budget but no stripe;
`dropTarget` never returns a disabled side; a cursor over a disabled
side's docked band falls through to the next candidate per the corner
procedure below. Docked palettes on a disabled side keep working
(chevrons, seams, handles, tear-away) as today.

**Corner resolution** (a corner lies in up to two stripes and/or
docked bands), deterministic and complete:

1. Candidates are the sides whose region (stripe or docked band)
   contains the cursor, among enabled sides — plus disabled sides'
   docked bands, which are *occupied*, not candidates: a candidate
   stripe whose area overlaps a disabled side's docked band does not
   win there.
2. If exactly one candidate remains, it wins.
3. If two remain (different axes — one axis cannot produce two
   candidates), the **deepest penetration** wins: the cursor's
   distance past the candidate's inner boundary (for a stripe, its
   inner edge; for a docked band, the band's inner edge), measured
   along the candidate's own depth axis.
4. Ties (equal penetration within 0.5 pt) break in the fixed order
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
the four-way side switch (fact 8's ternary in `draw` becomes a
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

**The constant plumbing, rotated (facts 3's mirror):**

| transition | owned dimension (length) | yielding dimension (thickness) |
| --- | --- | --- |
| float → column | carry the floating height into `heightConstant` (as today) | `currentWidth` keeps the floating width |
| float → row | carry the floating height into `heightConstant`; the palette's width is `widthConstant` (owned in-row) | the stale `heightConstant` is refreshed by the carry |
| column → float | `heightConstant` = the shaped docked height (as today) | width restores `max(contentWidth, currentWidth)` (as today) |
| row → float | width restores `max(widthConstant, contentWidth)` — the row-shaped width is the owned, live constant | height restores `max(heightConstant, panelHeight)` — `heightConstant` is the carried floating height, never written while row-docked (the refit and rail write widths in a row), so it is exactly the row analog of `currentWidth` |
| column → row (re-dock) | detach runs first (`markFloating`), so the palette carries its column height; the row dock then treats it as the float→row carry | per the two rows above |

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
- The scroll view's **vertical** pins (the today-sanctioned pair,
  fact 11) **stay active** in a rail — the rail is full row height,
  they are satisfiable; the round-1 draft's "the scroll view's pins
  deactivate" was wrong for rows. Instead the scroll view **hides**
  and its **horizontal** leading/trailing pins (today inline, not
  stored) become stored and deactivate — the rail's 30 pt cannot
  satisfy them. This is a **second sanctioned activation exception**;
  invariant 2's list gains it, with the same unsatisfiability
  rationale.
- The header's required pins cannot fit a 30 pt rail (close 8 + 18 +
  6 + 18 + … ≈ 50). The rail activates a stored alternative header
  set — close: leading 6 / top 6; chevron: centered under close — and
  deactivates the horizontal header pins (close leading, chevron
  leading, both centerY, the active title-leading pin). Expand
  restores the standard set. These toggles join the sanctioned
  exception above (activation changes at collapse, an event context).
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

- The setter `carvingOrder` **refuses while a drag session is live**
  (the controller tracks its session; a no-op refusal, like a disabled
  side's), and any restructure **closes the insertion gap first** on
  every container (the gap pin survives a structural rebuild; an open
  gap against pre-restructure geometry is meaningless).
- Restructure is a controller operation run from event contexts only
  (launch wiring or a menu action — both are event contexts; invariant
  4 note from round 1).
- A container created after a policy change inherits the current
  policy (`installContainerIfNeeded` passes it; round 1's draft let
  fresh containers default silently).
- **Runtime driver:** Dock ▸ "Toggle Carving Order (Debug)" with
  `validateMenuItem` state, mirroring the left-docking toggle — the
  mid-run restructure path ships exercised (round 1's draft had no
  driver).

## 4. Invariants (rotated, not weakened; the audit list)

1. Nothing demands a window-frame change. Every budget and cap reads
   the side view's own extent or the carving's available space; the
   window-holds cap is always the outer clamp; empty sides take zero
   extent; a restructure changes constants and structural pins only.
2. One owner per dimension via the three-state ladder's priority
   flips. Sanctioned activation exceptions, closed set: (a) collapse
   deactivates the body's unsatisfiable pins — the vertical pair in a
   column, the horizontal pair in a row rail; (b) the row rail's
   alternative header set toggles at collapse. Both run from event
   contexts with unsatisfiability rationales.
3. Adoption hygiene at every adoption site.
4. Structural mutations only from event contexts — insert, remove,
   restructure, collapse.
5. Side views mask their bounds: transient gap overflow and extreme
   overflow clip at the side's own edge; nothing draws or hit-tests
   over a perpendicular band.

## 5. Implementation phases and acceptance

- **A — axis refactor, no behavior change.** Acceptance: PH0–PH13
  reproduce bit-for-bit (including the width logs); the full S0–S8
  checklist re-runs green; zero conflict lines; frame stability.
- **B — rows.** `PaletteRowView`, rotated dividers, chains, refit,
  seam, gap, insertion; top/bottom drop regions and highlight; corner
  resolution; masking; the three-state ladder and the constant
  plumbing. Self-test gains PH14 (dock a row; frame stability; row
  thickness growth), PH15 (reorder + gap in a row; index stability
  over live mid-X), PH16 (seam drag + refit in a row), PH17 (corner
  probes: docked-vs-stripe, stripe-vs-stripe, penetration, tie order,
  disabled-side fallthrough). Checklist gains the mirrors of S1 (row
  dock frame stability), S2/S3 (stacking, collapse, handles,
  scrolling in rows), S6 (drop discipline for top/bottom), S7 (the
  new region keys), S8 (window narrowed with rows — refit; window
  close with row-docked palettes — teardown).
- **C — carving order.** The policy enum, restructure, inheritance on
  container install, the Debug menu driver, the launch wiring.
  Self-test gains PH18 (restructure with both orientations docked:
  window frame identical, all four bands' geometry solved, gap closed,
  refit after). Checklist: toggle mid-run with mixed docked sides;
  launch under both policies; a fresh window after a toggle inherits
  the policy.
- **D — collapse in rows** (the rail, or the fallback if rejected):
  PH19 (rail collapse/expand in a row; refit accounting; seam/handle
  inert rules; the slot width; tear-away from a rail) and its
  checklist mirror.
- **E — README (the four-side story, the carving policy, corner rules,
  the tear-away promises per axis), API reference, HANDOFF.**

Each phase ships behind the global criteria: zero "Unable to
simultaneously satisfy constraints" lines, the host window's frame
identical before and after every container-touching step, and the
self-test's relationships holding at any restored window size.

## 6. Open decisions (recommendations; the user settles)

1. Collapse in rows: the rail (recommended, fully specified in D6) or
   the no-chevron fallback?
2. Corner resolution as specified in D4 (candidates → penetration →
   fixed order, disabled bands occupied-not-candidates)?
3. Default carving order `.sidesFirst`?
4. `minimumMainHeight = 120`, and the deliberate 44-vs-120 floor
   asymmetry (D7)?
