# Glance

A Glance tab on every worker: its callsign and where it stands, its branch, how full its context is, and a line to type
to it. It is the one to copy for a **tree view**, a view every renderer draws with its own controls.

## What it adds

**A Glance tab** beside a worker's Terminal and Brief. The tower page draws it with the tower's components. Tower
Native draws the same tab with its own controls (SwiftUI), in the app's theme. Type in the line and press Send or
Return: the text goes to the worker as a prompt, as if you had typed it in its terminal. **Show its session id**
shows the worker's session id underneath.

## How it works

`client/glance.js` exports `render(subject, { board, state, settings })`, which returns a tree of parts as plain data
(`TreePart` in `/lib/view.js`), and `mount = treeMount(render)`. The manifest names render in `views.glance.tree` and
the Mount in `export`. What a press does is data too: the Send button's act is a list, a `call` of the `submit` verb
followed by a `set` that clears the line. [docs/extending/views.md](../../../docs/extending/views.md) says the rest.

## Install

Add it to the config, its path this folder:

```sh
tower config add extensions.glance '{"path":"<this folder>"}'
```
