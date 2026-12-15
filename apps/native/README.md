# Tower Native for macOS

The preview opens a live worker in its runtime’s terminal. The sidebar, window controls, splits and
terminal are native. Brief, Changes, Shown and compatible extension views use Tower’s own web modules.
The existing `tower app` stays available independently.

![Native terminal and Brief side by side in a sandbox session](preview.png)

## Try it

With Tower running, open `apps/native/out/Tower Native.app`. Start Tower with `tower up` in a terminal
if needed. Closing the app leaves workers running.

- Use **⌘K** to find a worker by name, task, activity, floor, branch, runtime or status. Cards show
  the current tool, request or reply. **Waiting on you** folds above the floors, oldest wait first.
  Drag the sidebar edge to resize it, or double-click the edge to reset its width.
- Floors follow the web page’s order. Hires and reviewers sit under their lead. Follow the arrow to
  a hire on a different floor, or expand **gone home** to read completed work. **⌥↑** and **⌥↓** step
  through workers on duty. The preview uses the default crew order by first start. A custom order
  saved in a separate browser stays in that browser.
- Use **⌘1** for Terminal, **⌘2** for Brief or **⌘3** for Changes. The view menu also lists available worker views.
- **⌘ + backslash** opens two views of one worker, initially Terminal and Brief when available.
  Choosing another worker switches both panes together. Pick a view in either pane or use **⌃Tab**
  to switch focus. Choosing an open view focuses it. Drag the divider to resize.
  Use **⌘⇧O** or **Open in New Window** to see a second worker.
- **Renderers** opens a global renderer across the whole window. The title bar lets you switch renderers.
  Pick **Workers** or press **⌘[** to return to your split. Worker extensions stay in each pane’s view menu.
- **⌘⇧N** starts a worker in a floor’s hub using the chosen runtime. Use the Tower page for more launch options.
- **⌘R** reconnects the selected pane. **⌘=**, **⌘−** and **⌘0** change or reset terminal type size.

A second terminal on the same worker starts in **Watching**. Both windows share one grid. Dragging
the controlling window resizes the grid as you move. The other window scales to show it. Use
**Take Control**, click or type to fit the grid to that window. A closed session’s terminal is read-only.
The **…** menu includes **Open in Browser**.

![The Week using the whole window with a button back to Workers](renderer.png)

## Build locally

Use a Mac with macOS 14 or later, a Swift 6.2 or newer toolchain and the checkout’s Node dependencies
(`npm ci`). Use current WebKit for Tower’s web views. From the repository root, run

```sh
node --import tsx scripts/build-native.ts
open 'apps/native/out/Tower Native.app'
```

Swift Package Manager fetches the locked dependencies on the first build. The build packages
[SwiftTerm](https://github.com/migueldeicaza/SwiftTerm), the shared Tower logic, panel host, license
and app icon into a locally signed app under the ignored `out/` directory. Launch that bundle so the
resources are present. Rebuild after updating Tower’s shared modules.

The app reads the port from `~/.tower/config.json`. An explicit `--config` takes priority over
`TOWER_CONFIG`. For a different local system, use

```sh
open -n 'apps/native/out/Tower Native.app' --args --config /absolute/path/to/config.json
```

## Check it on the sandbox

```sh
npm run -s sandbox -- up
npm run -s sandbox -- run 'apps/native/out/Tower Native.app/Contents/MacOS/TowerNative'
# After quitting the preview
npm run -s sandbox -- down
```

Start a sandbox worker with **⌘⇧N**, split its terminal, open a global renderer and return to the split.
The sandbox uses stand-in runtimes. Its worker terminals are real PTYs.

## Preview limits

The app connects to an existing local Tower. It leaves notifications, the menu bar, management of
worktrees and the full settings UI to the existing app or page. A web panel loads on demand.
A worker view appears when the preview supplies the kit members it requires. Views that rely on
other page features can be used in the **page** renderer. A link to another Tower subject can open
in the browser. A split, selection and font size belong to the window.
