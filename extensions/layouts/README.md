# Layouts

Window layouts: the whole window as a file. A layout is a tree of rows, columns and stacks whose panes are a part of
the renderer, such as the tower page's sidebar, or a view on a subject: a worker, a floor, anything a view draws. Each
renderer shows the one its setting names, and redraws when the file or the setting changes. Layouts are meant to be
written by a worker on request ("make my main view a trello board"): the `tower:customize` skill is the recipe.

## What it adds

- **The `layouts` collection**, tower-wide, with three layouts of its own:
  - `default.json`, the page's own window drawn as a layout;
  - `focus.json`, the main pane alone;
  - `beside.json`, the selected worker's Changes and Brief in a stack beside the main pane.
- **The settings** `extensions.layouts.settings.page` and `.native`: the id of the layout the tower page and Tower
  Native show. Left out, each draws its own window, as without this extension. `tower config` sets them.

## A layout's file

```json
{
  "title": "Beside the selected worker",
  "root": { "t": "row", "sizes": [1, 2, 2], "children": [
    { "t": "part", "id": "sidebar" },
    { "t": "part", "id": "main" },
    { "t": "stack", "children": [
      { "t": "view", "of": "selected", "view": "tower/changes" },
      { "t": "view", "of": "selected", "view": "tower/brief" }
    ] }
  ] }
}
```

- `row` and `column` split their room by `sizes`, one weight per child (even when left out).
- `stack` shows one pane under its tabs, `open` the one shown first.
- `part` is one of the renderer's parts. The tower page and Tower Native both have `sidebar` and `main` (the main
  pane, with the shells under it). Each part is placed at most once; a part a layout leaves out isn't drawn.
- `view` is a view on `of`: a subject key (`board`, `card:<session id>`, `floor:<id>`), or `selected`, the worker the viewer
  selects. `view` names the view; left out, the renderer picks one for the subject at pane scale. Tower Native draws a
  tree view on any subject, and a worker's other views in a web pane; a worker's terminal and files stay in its main
  pane, one of each per window.

`windowLayoutOf` in `/lib/layout.js` checks a file and fails at the first wrong node, naming its path. A renderer
then keeps the last good layout drawn and says the problem above it; with none drawn yet, it draws its own window and
says the problem (the page in the sidebar's notes, Tower Native above the window).

## Writing one

Keep a new one with `tower keep layouts mine.json`, or copy a shipped one with `tower own <tag>` and edit it in place.
Every window showing it redraws on each save. A worker does the same when asked to arrange the window.
