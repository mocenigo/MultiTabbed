# Four-side docking — design plan

Copyright 2026 Roberto Avanzi. All rights reserved. Distributed under the MIT License.

Status: DRAFT, round 0 — under iterative review by three reviewer agents
(Mistral, GLM, DeepSeek) until no further defects are found. Only then
is this implemented; the implementation is again reviewed iteratively;
only then do automated UI tests run. The reviewers review this plan
against the current source (`MultiTabbed/UtilityDockingDocument.swift`,
`UtilityPaletteView.swift`, `UtilityDockingLayout.swift`,
`UtilityDockingController.swift`, `AppDelegate.swift`) and must
verify every claim this plan makes about that code.

## 1. Requirements

From the user, restated:

- **R1 — four sides.** A utility palette docks not only on a window's
  left and right edges but also on its **top** and **bottom** edges.
- **R2 — rows are side by side.** Palettes docked on a top or bottom
  edge sit **side by side** in a horizontal row — the 90° rotation of
  today's vertical column model (a column: one shared width, each
  palette owns its height; a row: one shared height, each palette owns
  its width).
- **R3 — the application picks the carving order.** When both
  orientations are docked, the application decides whether the sides
  are carved out first and the top/bottom rows live between the
  columns, or the top/bottom are carved first and the columns live
  between the rows. This is a runtime-configurable policy.
- **R4 — every column behavior exists in a row.** Programmable
  regions, a side that is its docked column/row exactly, the resize
  handle ("the little handle"), seam dividers, stack reordering with a
  live insertion gap, the uncollapse refit ("all others give back"),
  seam move semantics, disabled sides that still host their docked
  palettes, collapse to the header — all rotate into rows.
- **R5 — the invariants hold unchanged.** Nothing in the docking
  graph may ever demand a change of the document window's frame; one
  owner per dimension with priority-flip transfers; adoption hygiene
  (`translatesAutoresizingMaskIntoConstraints = false` at every
  adoption site); structural mutations only from event contexts.

## 2. Baseline: what exists today

The four files named above implement two-sided docking:

- `DockSide` (`left`, `right`), `CaseIterable`
  (`UtilityDockingDocument.swift`).
- `UtilityPanelView`'s ownership ladder
  (`UtilityPaletteView.swift`): floating — the palette's width
  constraint is required and its height yields (250) to the panel
  window; docked — the height constraint owns at 999 and the width
  yields (250) to the column's pins. Collapse deactivates the scroll
  view's two vertical pins (the sanctioned exception) and writes the
  header extent into the height constant.
- `DockingContainerView` (`UtilityDockingLayout.swift`): two
  `PaletteColumnView`s (flipped) pinned to the window-content
  container's left/right edges, the document content between them,
  `ColumnDividerView`s on the columns' inner edges, per-column width
  constraints (zero when empty), structural pins stored for
  deactivation on disposal, per-column chains rebuilt on membership
  change (`insert`/`remove` → `rebuildChain`), `fitColumn` (the refit:
  all others give back, bottom-up, down to per-palette minimums),
  `applySeamDrag` + `seamDragStartHeights` (the seam move), the
  insertion gap (one chain pin's constant, closed before any dock),
  `insertionIndex` (live midlines), `growColumn`/`setColumnWidth`
  (never past what the window holds; `resizeSubviewsWithOldSize:`
  re-clamps non-empty sides and refits).
- `UtilityDockingController` (`UtilityDockingController.swift`):
  `DockingRegion` (`isEnabled`, `landingWidth` 220), per-side regions
  with validation, `effectiveLandingWidths` (a docked side is its
  column exactly; stripes cap at `(width − 40) / 2`; the pair-aware
  yield rule), `dropTarget(mouse:)` (front-to-back window walk,
  occlusion check, per-side stripe test, insertion index), the drag
  loop (`beginDraggingUtility`: >10 pt threshold, tear-away, panel
  follows, highlight + gap update, dock on release), `dock` (refuses
  disabled sides; detach-or-carry-height; container install; mark
  docked before adoption; empty content view parked in the panel
  window), `tearAway` (deliberate size), `toggleCollapse` (refits),
  window-close teardown.
- `AppDelegate.swift`: per-side defaults wiring (`DockingLeftEnabled`
  etc.), the Dock menu, the Debug left toggle with
  `validateMenuItem` state, the DEBUG self-test (PH0–PH13 + width
  logs) driven by the `SelfTestDocking` launch argument.

## 3. Design

### D1 — The axis abstraction

Every layout function today is written in vertical terms. Rather
than duplicating each for rows, the container's machinery is
parameterized by an axis:

- left/right: *length* is vertical (heights, top-down stacking, the
  refit budget, `minimumPaletteHeight` 44); *thickness* is horizontal
  (the column's width).
- top/bottom: *length* is horizontal (widths, left-to-right stacking,
  the refit budget, per-palette width minimums); *thickness* is
  vertical (the row's height).

One internal axis descriptor (attribute pairs for the chain pins,
divider orientation, stacking direction) drives: `rebuildChain`,
`dividerPins`, `fitColumn`/`fitRow` ("bottom-up" becomes
"trailing-first"), `applySeamDrag`, `seamDragStartHeights`,
`insertionIndex` (mid-X instead of mid-Y), `insertionPin`, the gap,
`growColumn`/`growRow`, `setColumnWidth`/`setRowHeight`,
`resizeSubviewsWithOldSize:`, `updateColumnVisibility`. The palette's
ownership ladder rotates with the axis (§D6).

**Phase A delivers this refactor with no behavior change**; PH0–PH13
must reproduce exactly and S1–S4 re-run green before any row code
lands.

### D2 — Container structure and the carving order

`DockingContainerView` gains a `PaletteRowView` pair (flipped, like
the column view). The structural pins become policy-dependent; the
policy is the only difference between the two carvings:

```swift
enum DockingCarvingOrder {
    case sidesFirst      // default
    case topBottomFirst
}
```

- `.sidesFirst`: the columns pin their tops/bottoms to the container
  (full content height); the rows pin their leading/trailing edges to
  the columns' inner edges; the document content sits between the
  rows vertically and between the columns horizontally.
- `.topBottomFirst`: the rows pin their leading/trailing edges to the
  container (full content width); the columns pin their tops/bottoms
  to the rows' inner edges.

Row thicknesses are required constraints (height, zero when empty)
exactly like column widths. **Restructure** — a policy change at
runtime — deactivates the structural pins, rebuilds them per the new
policy, and lays out. Membership, chains, and dividers live inside the
columns/rows and are untouched, so a restructure is a constants-and-
pins event-context operation; invariant 4 holds. The restructure also
re-clamps and refits all sides (a shrunken available rect can squeeze
either orientation).

New constants: `minimumMainHeight = 120` (the content's vertical strip,
mirroring `minimumMainWidth = 200`); the row-height minimum on the
row divider's drag is the tallest member's natural height (content
never clips), mirroring the column-width minimum of the widest
palette's shaped width.

### D3 — The rows' machinery (the rotation)

- **Seam dividers** (vertical, between side-by-side palettes): a drag
  resizes the palette to the left; the stack to the right rides along
  at its gesture-start sizes, capping trailing-first at the window's
  right edge and restoring live; inert when the palette to its left
  is collapsed (the above-only rule rotates to left-only).
- **Trailing handle** past the last palette: grows it into free
  space, never past the window's right edge, reserving its own 7 pt
  extent; inert while its palette is collapsed.
- **Row divider** (the row's "little handle") on the row's inner
  edge — the bottom edge of a top row, the top edge of a bottom row:
  a horizontal divider; a vertical drag resizes the row's height,
  with the existing clamps (never below the tallest member's
  requirement, never past what the window holds, re-clamped on every
  window resize).
- **Refit** (R9 rotated): after a growth or a window resize, the
  other palettes give back width trailing-first, each down to its
  own minimum — in a row the minimum is the palette's `contentWidth`
  (content never clips; the 44 pt sliver floor is a column-only
  notion).
- **Insertion gap & reordering**: the gap opens horizontally at the
  landing index (the palette's slot width = its width constant + the
  divider's width); the live mid-X lines decide the index; a drop
  left/right of a palette's vertical midline inserts before/after it.

### D4 — Drop regions, corners, highlight

Per side: the stripe (default extent 220 along the edge,
programmable per side) when nothing is docked there; **the docked
row/column exactly** when one is. Caps per axis: each stripe caps at
`(extent − 40) / 2` of its own axis, so the two stripes on one axis
always leave a 40 pt mid-window band; the pair-aware yield rule
(a docked side keeps its region, the opposite stripe yields) applies
per axis independently.

**Corners** lie inside two stripes at once. Resolution, deterministic:
(1) a side with a docked column/row wins — its region is exact;
(2) otherwise the deepest penetration wins (the cursor's distance
past each candidate stripe's inner edge); (3) ties break in the
fixed order left, right, top, bottom. A disabled side falls through
to the next candidate.

`ZoneHighlightView` draws the region exactly (as fixed in commit
`6415b80`): a horizontal band for top/bottom — full width, the
region's height, flush with the window's edge and the content's
side boundaries.

### D5 — Application API and wiring

- `DockingRegion` keeps `{isEnabled, landingWidth}` — the name reads
  as the region's extent along the window edge; no churn.
- `UtilityDockingController` gains
  `var carvingOrder: DockingCarvingOrder` (default `.sidesFirst`);
  setting it restructures every live container and clears the
  highlight, exactly like `setRegion(_:for:)`.
- `dock(_:inWindow:side:at:)`, `toggle`, `tearAway` signatures are
  unchanged — they already take a `DockSide`.
- The `landingWidth` convenience (reads the left side, writes both
  sides) becomes left+right only; top/bottom are configured per side
  through `region(for:)`/`setRegion(_:for:)`.
- `AppDelegate` wiring: per-side defaults keys extend to
  `DockingTopEnabled` / `DockingTopLandingWidth` /
  `DockingBottomEnabled` / `DockingBottomLandingWidth`, plus
  `DockingCarvingOrder` (`sides` / `topBottom`), all read at launch
  through the existing argument-domain route.

### D6 — Collapse in rows (decision, with fallback)

The chevron today collapses a docked palette's *own* dimension to
its header. In a row the palette's own dimension is **width**, so the
honest mirror is: collapse squeezes the palette to a narrow rail —
close button above, chevron below, title hidden, the width constant
written to the header extent (≈ 30 pt) — and expand restores the
shaped width. `applyCollapse` rotates its pin toggles (the scroll
view's pins deactivate; the title hides), the refit and seam minimums
account for the rail as the palette's minimum, and the ownership
ladder for a docked-in-row palette is: height yields to the row's
pins (250), width owns at 999.

**Fallback** (if the rail is rejected in review): rows show no
chevron and never collapse; nothing else changes. The plan recommends
the mirror version; the fallback is a one-phase deferral, not a
redesign.

### D7 — Constants

| constant | value | role |
| --- | --- | --- |
| `minimumMainWidth` | 200 | content strip between columns (exists) |
| `minimumMainHeight` | 120 | content strip between rows (new) |
| `minimumMiddleClearance` | 40 | per-axis stripe band (exists, per axis) |
| `minimumPaletteHeight` | 44 | column sliver floor (exists) |
| row member minimum | `contentWidth` | row refit floor (new) |
| header extent | 30 | collapsed rail width in rows / header height in columns |

## 4. Invariants (rotated, not weakened)

1. Nothing demands a window-frame change. A row's chain hangs from
   its leading edge and is never pinned to the window's right edge;
   rows and columns cap at what the window holds and re-clamp on
   resize; empty sides take zero extent.
2. One owner per dimension; the priority ladder rotates per axis;
   the sanctioned exception (collapse deactivates the body's pins)
   rotates with it.
3. Adoption hygiene at every adoption site — the window-collapse
   class cannot return through rows.
4. Structural mutations (insert/remove/rebuild/restructure) only
   from event contexts, never from a layout pass.

## 5. Implementation phases and acceptance

- **A — axis refactor, no behavior change.** PH0–PH13 reproduce
  bit-for-bit; S1–S4 re-run green; zero conflict lines.
- **B — rows.** `PaletteRowView`, rotated dividers, chains, refit,
  seam, gap, insertion; top/bottom drop regions and highlight;
  corner resolution. Self-test gains PH14+ (dock a row, reorder, seam
  drag, refit, gap); the checklist gains top/bottom steps mirroring
  S2/S3/S6.
- **C — carving order.** The policy enum, restructure, app wiring,
  mixed-layout checklist steps under both policies.
- **D — collapse in rows** (the rail; or the fallback).
- **E — README, API reference, HANDOFF.**

Each phase ships behind the global criteria: zero "Unable to
simultaneously satisfy constraints" lines, the host window's frame
identical before and after every container-touching step, and the
self-test's relationships holding at any restored window size.

## 6. Open decisions (recommendations; the user settles)

1. Collapse in rows: the width-collapse rail (recommended) or no
   chevron in rows?
2. Corner resolution as stated (docked wins → deepest penetration →
   fixed order)?
3. Default carving order `.sidesFirst`?
4. `minimumMainHeight = 120`?
