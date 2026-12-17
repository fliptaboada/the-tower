---
{
  "type": "decision",
  "name": "Window layouts: the whole window as a file of rows, columns and stacks, one per renderer",
  "summary": "A window layout is a JSON file in the tower-wide `layouts` collection, which the bundled layouts extension declares and ships three of: a tree of rows and columns (shared by weights), stacks (tabs) and panes, each a part of the renderer (the tower page's `sidebar` and `main`) or a view on a subject (`selected` following the viewer's worker). The extension's setting names one per renderer (`extensions.layouts.settings.page`); left out, the renderer keeps its own frame. The model, its check and its edits are shared (`window-layout.ts`, on `/lib/layout.js`); each renderer draws it with its own controls.",
  "in": "tower",
  "status": "accepted",
  "date": "2026-12-16",
  "reviewed": "2026-12-16",
  "refs": [
    "hub/src/shared/window-layout.ts#windowLayoutOf",
    "hub/src/shared/window-layout.ts#WinNode",
    "hub/src/shared/window-layout.ts#leavesOf",
    "hub/src/shared/window-layout.ts#winSplit",
    "hub/src/shared/window-layout.ts#winClose",
    "hub/src/shared/window-layout.ts#winPlace",
    "hub/src/lib/layout.ts",
    "hub/extensions/layouts/extension.json",
    "hub/extensions/layouts/client/picker.ts#picker",
    "hub/renderers/page/window.js#windowLayout",
    "hub/renderers/page/regions.js#panes",
    "hub/src/shared/extensions.ts#BUNDLED",
    "hub/docs/usage.md"
  ],
  "links": [
    { "to": "extensions", "verb": "is", "carries": "a bundled extension: a tower-wide collection, items, a setting, a tree view" },
    { "to": "collections", "verb": "keeps in", "carries": "each layout as a file of the layouts collection" },
    { "to": "tree-views", "verb": "uses", "carries": "the picker, drawn natively where a renderer draws trees" },
    { "to": "renderer-is-disposable", "verb": "keeps", "carries": "the arrangement as data every renderer draws" }
  ]
}
---
**Problem.** Every renderer drew a fixed frame: the tower page a sidebar and a main pane, Tower Native the same with
one split between two views of one worker. A layout arranged things *within* a region (order, hidden, budgets), never
the regions themselves. The user wants the open half of herdr: the whole window arranged by hand or by an agent, with
no workflow built in, so a board, a wall of workers or a terminal beside a shelf page are layouts anyone writes.

**Why a file, one per renderer.** A layout is intent the user keeps, so it is a collection item: plain JSON an agent
reads and edits in place (`tower kept layouts`, `tower own`), contributed defaults read-only, edits live because the
board carries each item's `modifiedAt`. Which one a renderer shows is the layouts extension's setting, so it travels
on the board, takes the settings forms of every renderer, and an agent sets it with `tower config`. Per-window choices
were left for later: `tower.store` is the browser's, shared by every tab, so a window's own choice would live in its
address or its native window state.

**How.**
- *The model.* [`WinNode`](ref:hub/src/shared/window-layout.ts#WinNode) is tagged plain data. A pane is a `part` of
  the renderer or a `view` on a subject key or `selected`. [`windowLayoutOf`](ref:hub/src/shared/window-layout.ts#windowLayoutOf)
  checks a file and fails at the first wrong node, naming its path; a part is placed once.
- *The edits.* [`winSplit`](ref:hub/src/shared/window-layout.ts#winSplit), [`winClose`](ref:hub/src/shared/window-layout.ts#winClose),
  `winResize`, `winSwap` and [`winPlace`](ref:hub/src/shared/window-layout.ts#winPlace) are pure over paths, with
  herdr's drop: the centre swaps, an edge places beside. Dragging by hand builds on them.
- *The page.* [`windowLayout`](ref:hub/renderers/page/window.js#windowLayout) reads the named item, draws rows,
  columns and stacks, moves its parts from their panels of the split into their panes and back, and mounts each view
  pane through [`panes`](ref:hub/renderers/page/regions.js#panes), picked at pane scale when the leaf names no view.
  A file that fails keeps the last good one drawn with the problem above it; with none drawn, the page's own frame and
  a note in the sidebar.
- *Picking.* [`picker`](ref:hub/extensions/layouts/client/picker.ts#picker) is a tree view listing the layouts, each
  press a config verb; `layouts/pick` opens it from the palette.

**Consequences.** Tower Native doesn't draw layouts yet; its setting is declared and unread. The Grid extension stays:
it fills itself from a floor, which a layout doesn't, and a layout can hold it as one pane. Moving a part between
panes reparents it, so a frame inside it reloads on a layout change.
