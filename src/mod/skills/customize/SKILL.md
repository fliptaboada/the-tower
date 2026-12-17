---
name: customize
allowed-tools: Bash(tower *), Bash(realpath *), Bash(mkdir *), Read, Write, Edit
description: Change what the tower's window shows or how it is arranged, when the user asks for it in their own words, such as "make my main view look like a trello board", "put the drafts beside the terminal", "hide the sidebar", "show each worker's context under its row" or "a dashboard of my floors". Covers writing a view as the user's own extension and arranging the window with a layout file, for the tower page and Tower Native alike. Not for changing the tower's own code, which is a change to its repository.
---

# Changing the tower's window

The user describes what they want to see; you make it so with data the tower already reads, and nothing else. Two
pieces cover every request:

- **A layout** arranges the window: rows, columns and tabs of panes, each a part of the window (the sidebar, the main
  pane) or a view on something (a worker, a floor, the whole board). It is a JSON file in the tower-wide `layouts`
  collection, and the layouts extension's setting names the one each renderer shows.
- **A view** draws something new: a board of workers by status, a summary of a floor. It is a small extension of the
  user's own, a folder with a manifest and one module, written as a *tree view* so that the tower page and Tower Native
  both draw it.

Never edit the tower's checkout for this: an update replaces it, and what the user asked for is theirs. Read
`tower x layouts` once before starting: it gives the layout format and the setting's keys.

## 1. Decide what the request needs

- **Arranging what exists** (move the sidebar, drop it, put a worker's Changes beside its terminal, tabs instead of
  splits): a layout only. Go to step 3.
- **Something new to look at** ("a trello board", "a dashboard"): a view, then a layout placing it. Step 2, then 3.
- **Something on every worker's row** in the sidebar: a view on `card` at `row` scale that asks for the `card.widget`
  region (`"optsInto": ["card.widget"]`); no layout needed.

When the request is vague ("make it nicer"), say in one line what you will build and go ahead; the user sees it at
once and can ask for changes.

## 2. Write the view

**Where.** The user's own extensions live beside the tower's config, in `<root>/extensions/<id>/`, where `<root>` is
the folder `tower whoami` names the config in. The id is short and lowercase (`board-view`), and is no bundled
extension's (`tower extensions` lists them).

**The manifest**, `extension.json`:

```json
{
  "id": "board-view",
  "version": "1.0",
  "title": "Board",
  "requires": { "tower": "2.96" },
  "client": "client",
  "views": {
    "board": {
      "module": "board.ts",
      "export": "mount",
      "tree": "render",
      "on": ["board"],
      "scales": ["pane"],
      "words": { "label": "Board", "hint": "every worker in a column by status" }
    }
  }
}
```

`on` is what the view draws: `board` (everything), `floor`, or `card` (one worker). `scales` must include `pane` for a
layout to place it. Its id in a layout is `<extension id>/<view key>`, here `board-view/board`.

**The module**, `client/board.ts` (a `.ts` module is served bundled; `.js` works too). A tree view returns plain data, never HTML, which is what lets Tower Native draw
it with its own controls:

```ts
import { cardsOf } from '/lib/board.js'
import { ATTENTION_NAME, statusWord } from '/lib/cards.js'
import { treeMount, type Render } from '/lib/view.js'

// A column per attention, the order a person reads them in: what needs them first.
const COLUMNS = ['needs', 'working', 'ready', 'quiet', 'broken'] as const

export const render: Render = (_subject, { board }) => ({
  // `align: 'start'` lines the columns up at the top; a row centres them otherwise.
  t: 'stack', axis: 'h', gap: 'l', align: 'start', children: COLUMNS.map((column) => ({
    t: 'stack', gap: 's', children: [
      { t: 'text', text: ATTENTION_NAME[column], style: 'heading' },
      // Each card a box that opens its worker when pressed.
      ...cardsOf(board).filter((c) => c.attention === column).map((c) => ({
        t: 'box', act: { t: 'display', subject: `card:${c.id}` },
        children: [{ t: 'text', text: c.callsign }, { t: 'text', text: statusWord(c), style: 'muted' }],
      })),
    ],
  })),
})
export const mount = treeMount(render)
```

The parts are `stack` (`axis` `v` or `h`, `gap` `s`, `m` or `l`, `align` `start`, `center` or `end`), `box` (a framed
panel, pressable with an `act`), `text` (`style` `body`, `heading`, `muted`, `mono`), `badge` (`tone`), `button`
(`act`), `field`, `toggle`, `progress` and `divider`. A press is data too: `{ t: 'set', key, value }` sets the view's
own state, `{ t: 'call', verb, input }` calls a verb of the tower's API (`tower api` lists them), and `{ t: 'display',
subject }` shows a subject by key as the renderer does, `card:<id>` opening that worker. A card (`cardsOf(board)`) carries `id`, `callsign`, `project`, `attention` (`needs`, `working`, `ready`, `quiet`, `broken`), `status`, `cwd`, `worktree` and `context`; the board's full shape is `tower api board`; `/lib/board.js` and `/lib/cards.js` read it as the tower page does
(`tower types` prints their JSDoc). Read `docs/extending/views.md` in the tower's checkout (`realpath $(which tower)`
is `<checkout>/src/mod/bin/tower`) for anything this leaves out, and `examples/extensions/glance` there for a working
tree view.

**Add it** to the config, which starts it: `tower config add extensions.board-view '{"path":"<root>/extensions/board-view"}'`.
Then `tower extensions` says whether it runs, and its problem if not. From then on each save in its folder restarts
it and every open window redraws it, with no reload: change, save, look.

## 3. Write the layout

Copy a shipped one to start from (`tower kept layouts` lists them; `tower own <tag>` copies one to edit in place), or
keep a new one with `tower keep layouts <file>.json`. A Trello board as the main view, the sidebar kept:

```json
{
  "title": "Board",
  "root": { "t": "row", "sizes": [1, 4], "children": [
    { "t": "part", "id": "sidebar" },
    { "t": "view", "of": "board", "view": "board-view/board" }
  ] }
}
```

Leaving out `{ "t": "part", "id": "main" }` drops the worker's own pane; keep it, in a column or a stack, when the user
still wants to open a worker in the same window.

**Show it** in the renderers the user means. Read what is set first, `tower config get extensions.layouts.settings`; then, in each renderer, both when they don't say: `tower config add
extensions.layouts.settings.page '"<item id>"'` and the same for `.native`, or `set … --was '"<old id>"'` where one is
set. The item id is the file name at the end of the path `tower kept layouts` prints, its timestamp included
(`20261216T213615Z-trello.json`), not the name you kept it under; a shipped one's is plain (`beside.json`). Every open window redraws
on each save of the file or the setting.

A layout file that fails its check leaves each window on the last good one, the problem said above it, naming the
node at fault: read it there or run the file through `tower read <tag>`, fix it, save.

## 4. Tell the user

Say what changed and where to look, in a line or two: which window, and how to undo it, which is removing the setting
(`tower config remove extensions.layouts.settings.page --was '"<id>"'`) to give the window its own frame back. Keep
the files: they cost nothing and the user may want them again.
