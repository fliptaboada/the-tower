---
{
  "type": "decision",
  "name": "Tree views: a view as a tree of parts every renderer draws with its own controls",
  "summary": "A view's module may export render(subject, { board, state, settings }), which returns a tree of tagged plain parts (stack, box, text, badge, button, field, toggle, progress, divider) whose presses are acts, data too: set the view's own state, call a verb, or display a subject by key. The manifest names it in views.<v>.tree. The tower page mounts treeMount(render), drawing the tree with the tower's components; a renderer that draws trees itself runs the module in a page at the tower's origin with hostTrees and is told each tree, as Tower Native does in a worker's tab with SwiftUI. Checking the tree (treeOf) fails at the part that isn't one, naming its path.",
  "in": "tower",
  "status": "accepted",
  "date": "2026-12-16",
  "reviewed": "2026-12-17",
  "refs": ["hub/src/shared/tree.ts#TreePart", "hub/src/shared/tree.ts#Act", "hub/src/shared/tree.ts#treeOf", "hub/src/shared/tree.ts#partAt", "hub/src/shared/tree-view.ts#treeRunner", "hub/src/shared/tree-view.ts#treeMount", "hub/src/shared/tree-view.ts#hostTrees", "hub/src/shared/tree-view.ts#partHtml", "hub/src/shared/extensions.ts#ExtensionViewEntry", "hub/src/shared/extensions.ts#ExtensionView", "hub/src/bridge/extensions.ts#registry", "hub/src/shared/adds.ts#startedUrl", "hub/src/shared/view-host.ts#viewHost", "hub/apps/native/core.ts#widgetOf", "hub/apps/native/Sources/Trees.swift#TreeRow", "hub/apps/native/Sources/Sidebar.swift", "hub/src/lib/view.ts", "hub/apps/native/core.ts", "hub/apps/native/Sources/Trees.swift#TreeHost", "hub/apps/native/Sources/Trees.swift#TreeView", "hub/apps/native/Sources/Panes.swift", "hub/examples/extensions/glance/client/glance.js", "hub/docs/extending/views.md"],
  "links": [
    { "to": "extensions", "verb": "extends", "carries": "views.<v>.tree, a render export beside the Mount" },
    { "to": "macos-app", "verb": "drawn by", "carries": "a worker tab's tree, with SwiftUI controls" },
    { "to": "renderer-is-disposable", "verb": "keeps", "carries": "a view's drawing out of any one renderer" }
  ]
}
---
**Problem.** A view is a Mount: code handed a DOM element. A renderer with no DOM, Tower Native's SwiftUI, could
show an extension's view only by embedding the tower page in a web view. It looked foreign there, and the extension
could not reach native's controls, theme or keys. The user wants Tower Native as customizable as the page. The
same want returns for any renderer to come, a GPUI one among them.

**Why.** What most extension views draw is a small vocabulary: words, a status, a meter, a button, a line to type in.
Said as data, every renderer can draw it its own way. The extension's code still runs in one place, a page at the
tower's origin that imports its module as the page would, so it keeps the whole library and the board. No renderer
needs a second JavaScript host, and only plain trees and plain events cross between renderer and runner.

**How.**
- *The contract.* `TreePart` and `Act` in [`tree.ts`](ref:hub/src/shared/tree.ts#TreePart) are tagged plain data. A part
  addressed by path (`0.2`, [`partAt`](ref:hub/src/shared/tree.ts#partAt)) is how a renderer names what was pressed.
  [`treeOf`](ref:hub/src/shared/tree.ts#treeOf) checks what render returned and fails at the first part that isn't
  one, naming its path and what belongs there. The vocabulary grows by addition: a stack's `align` and the `box`, a
  framed panel pressable when it has acts, came with the first board a worker wrote ([[window-layouts]]).
- *Display.* An act may `display` a subject by key, a card opening its worker. It is the renderer's to do: treeMount
  hands it to the kit's `display`; hostTrees tells the renderer, and native selects the worker
  ([`Workspace.display`](ref:hub/apps/native/Sources/Workspace.swift#display)) in the window in front.
- *The runner.* [`treeRunner`](ref:hub/src/shared/tree-view.ts#treeRunner) renders on each board and each change of
  the view's state, does the acts in order (a failed call stops the rest and shows above the tree), and keeps the
  state only while it runs: view state, never stored. It starts from a state it is handed and reads it back, so a
  view mounted again continues: treeMount answers `kept` with it and starts from `ctx.kept`, and hostTrees hands a
  view mounted over a running one (its module reloaded) that one's state.
- *The page.* [`treeMount`](ref:hub/src/shared/tree-view.ts#treeMount) is the Mount: it draws the tree as html with
  the tower's components and morphs it, so a field keeps its focus while typed in. The extension exports it as
  `export`, so the page and any view host need no change.
- *Native.* [`TreeHost`](ref:hub/apps/native/Sources/Trees.swift#TreeHost) keeps one hidden page at the tower's
  origin running [`hostTrees`](ref:hub/src/shared/tree-view.ts#hostTrees). The core gives a worker's tab its tree's
  source (`/x/<cap>/<module>` and the render export). [`TreeView`](ref:hub/apps/native/Sources/Trees.swift#TreeView)
  draws it with SwiftUI controls and the theme's tones.
- *Reloading.* A page imports a module once. The board says when each extension's running instance started
  (`startedAt`, from its start's [outcome](ref:hub/src/bridge/extensions.ts#registry)), and a restart, on a save in
  its folder or `tower extensions restart`, reads its folder again ([[extensions]]), so
  [the module's URL](ref:hub/src/shared/adds.ts#startedUrl) names it. Tower Native re-imports the module and redraws
  an open tab or row, with no app restart; [the view host](ref:hub/src/shared/view-host.ts#viewHost) of the tower page and
  every renderer built on it sees the new `startedAt` on the next board, imports the module again and mounts the
  open view afresh, handing it what it kept (`Mounted.kept`) as `ctx.kept`. A tree view keeps its state through both: it is
  what treeMount keeps, and native's remount takes over the running one's.
- *Rows.* A tree view that opts into `card.widget` draws under each worker's row in the sidebar. The page mounts it
  like any row view, and treeMount tightens its spacing at `row` scale. Native's core picks it as the page's region
  does ([`widgetOf`](ref:hub/apps/native/core.ts#widgetOf)), and
  [`TreeRow`](ref:hub/apps/native/Sources/Trees.swift#TreeRow) draws it small, with no scroll and nothing while it
  loads. Its text and gaps fall through to the card's select tap, and its controls take their own clicks.

**Consequences.** A view that needs more than the vocabulary stays a Mount, drawn in a web view where a renderer has
no DOM. Native draws only tree views in a row: a Mount offered there is left out.
