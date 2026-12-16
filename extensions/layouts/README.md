# Layouts

Window layouts: the whole window as a file. A layout is a tree of rows, columns and stacks whose panes are a part of
the renderer, such as the tower page's sidebar, or a view on a subject: a worker, a floor, anything a view draws. Each
renderer shows the one its setting names, and redraws when the file or the setting changes.

## What it adds

- **The `layouts` collection**, tower-wide, with three layouts of its own:
  - `default.json`, the page's own window drawn as a layout;
  - `focus.json`, the main pane alone;
  - `beside.json`, the selected worker's Changes and Brief in a stack beside the main pane.
- **The setting** `extensions.layouts.settings.page`: the id of the layout the tower page shows. Left out, the page
  draws its own window, as without this extension. It is in Settings → Layout. Tower Native has its own setting,
  `native`, which it doesn't read yet.
- **Window layout** in the palette (`layouts/pick`): every layout with a **Use** button, and the page's own window. A
  tree view, so a native renderer draws it with its own controls.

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
- `part` is one of the renderer's parts. The tower page has `sidebar` and `main` (the main pane, with the shells under
  it). Each part is placed at most once; a part a layout leaves out isn't drawn.
- `view` is a view on `of`: a subject key (`card:<session id>`, `floor:<id>`), or `selected`, the worker the viewer
  selects. `view` names the view; left out, the page picks one for the subject at pane scale.

`windowLayoutOf` in `/lib/layout.js` checks a file and fails at the first wrong node, naming its path. The page then
keeps the last good layout drawn and says the problem above it; with none drawn yet, it draws its own window and says
the problem in the sidebar's notes. `winSplit`, `winClose`, `winResize`, `winSwap` and `winPlace` edit a tree over
paths, for a renderer that lets the viewer rearrange it.

## Writing one

Keep a new one with `tower keep layouts mine.json`, or copy a shipped one with `tower own <tag>` and edit it in place.
Every page showing it redraws on each save. A worker does the same when asked to arrange the window.
