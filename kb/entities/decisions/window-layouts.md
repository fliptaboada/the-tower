---
{
  "type": "decision",
  "name": "Window layouts: the whole window as a file of rows, columns and stacks, written by a worker on request",
  "summary": "A window layout is a JSON file in the tower-wide `layouts` collection, which the bundled layouts extension declares and ships three of: a tree of rows and columns (shared by weights), stacks (tabs) and panes, each a part of the window (`sidebar`, `main`) or a view on a subject (`selected` following the viewer's worker). The extension's settings name one per renderer (`extensions.layouts.settings.page`, `.native`); left out, the renderer keeps its own frame. Layouts are for a worker to write when the user asks in their own words, with a tree view of the user's own when the request needs something new: the `tower:customize` skill is that recipe. The tower page and Tower Native both draw them; nothing in either is for rearranging by hand.",
  "in": "tower",
  "status": "accepted",
  "date": "2026-12-16",
  "reviewed": "2026-12-17",
  "refs": [
    "hub/src/shared/window-layout.ts#windowLayoutOf",
    "hub/src/shared/window-layout.ts#WinNode",
    "hub/src/shared/window-layout.ts#leavesOf",
    "hub/src/lib/layout.ts",
    "hub/extensions/layouts/extension.json",
    "hub/renderers/page/window.js#windowLayout",
    "hub/renderers/page/regions.js#panes",
    "hub/apps/native/core.ts#drawnLayout",
    "hub/apps/native/core.ts#drawnLeaf",
    "hub/apps/native/Sources/WindowLayout.swift#LayoutFrame",
    "hub/apps/native/Sources/WindowLayout.swift#followWindowLayout",
    "hub/src/mod/skills/customize/SKILL.md",
    "hub/src/shared/extensions.ts#BUNDLED",
    "hub/docs/usage.md"
  ],
  "links": [
    { "to": "extensions", "verb": "is", "carries": "a bundled extension: a tower-wide collection, items, settings, guidance" },
    { "to": "collections", "verb": "keeps in", "carries": "each layout as a file of the layouts collection" },
    { "to": "tree-views", "verb": "places", "carries": "a tree view on any subject in a pane, drawn natively by Tower Native" },
    { "to": "macos-app", "verb": "is drawn by", "carries": "Tower Native's window in place of its own frame" },
    { "to": "agents-have-every-capability", "verb": "follows", "carries": "the window changed by a worker on request" },
    { "to": "renderer-is-disposable", "verb": "keeps", "carries": "the arrangement as data every renderer draws" }
  ]
}
---
**Problem.** Every renderer drew a fixed frame: the tower page a sidebar and a main pane, Tower Native the same with
one split between two views of one worker. A layout arranged things *within* a region (order, hidden, budgets), never
the regions themselves. The user wants what herdr gives: ask for "my main view as a trello board" and an agent makes
it so, with no workflow built in, so a board, a wall of workers or a terminal beside a shelf page are what anyone asks
for.

**Why a file a worker writes.** People ask; they don't drag panes around. So the arrangement is data a worker reads
and writes with the verbs it already holds, and nothing in a renderer is for editing it by hand: no splitters, no
drop targets, no picker. A layout is intent the user keeps, so it is a collection item: plain JSON edited in place
(`tower kept layouts`, `tower own`), contributed defaults read-only, live because the board carries each item's
`modifiedAt`. Which one a renderer shows is the layouts extension's setting, so it travels on the board and a worker
sets it with `tower config`. Per-window choices were left for later: `tower.store` is the browser's, shared by every
tab, so a window's own choice would live in its address or its native window state.

**How.**
- *The model.* [`WinNode`](ref:hub/src/shared/window-layout.ts#WinNode) is tagged plain data. A pane is a `part` of
  the window or a `view` on a subject key or `selected`. [`windowLayoutOf`](ref:hub/src/shared/window-layout.ts#windowLayoutOf)
  checks a file and fails at the first wrong node, naming its path, so the worker that wrote it can mend it; a part is
  placed once.
- *The page.* [`windowLayout`](ref:hub/renderers/page/window.js#windowLayout) reads the `page` item, draws rows,
  columns and stacks, moves its parts from their panels of the split into their panes and back, and mounts each view
  pane through [`panes`](ref:hub/renderers/page/regions.js#panes), picked at pane scale when the leaf names no view.
  A file that fails keeps the last good one drawn with the problem above it; with none drawn, the page's own frame and
  a note in the sidebar.
- *Tower Native.* The shared core resolves each pane on the board it holds ([`drawnLayout`](ref:hub/apps/native/core.ts#drawnLayout),
  [`drawnLeaf`](ref:hub/apps/native/core.ts#drawnLeaf)): a tree view on any subject, which native draws with its own
  controls; a worker's other views, in a web pane; a worker's terminal and files only in its main pane, one of each per
  window. [`followWindowLayout`](ref:hub/apps/native/Sources/WindowLayout.swift#followWindowLayout) reads the `native`
  item again on each save and [`LayoutFrame`](ref:hub/apps/native/Sources/WindowLayout.swift#LayoutFrame) draws it,
  the sidebar and the worker's column its parts; a file that fails keeps the last good one with the problem above.
- *The recipe.* [`tower:customize`](ref:hub/src/mod/skills/customize/SKILL.md) tells a worker how to turn a request
  into a view of the user's own (a tree view, so both renderers draw it) and a layout placing it, and how to undo it.

**Consequences.** The Grid extension stays: it fills itself from a floor, which a layout doesn't, and a layout can hold
it as one pane. Moving a part between panes reparents it on the page, so a frame inside it reloads on a layout change.
Tower Native's header lines its worker controls up with a sidebar the layout draws at the window's left edge, as it
does with its own; with none there, it starts them where it would with its own sidebar hidden. A pane's background
stays below the header.
