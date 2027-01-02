# Tower Native for macOS

The preview opens a live worker in its runtime’s terminal. The sidebar, dock, window controls, splits,
browser controls, terminal, Changes and Files are native. Brief, Shown and compatible extension views use Tower’s web modules.
The existing `tower app` stays available independently.

![A pinned document next to its worker’s terminal, with running subtasks inside the worker card](sidebar.png)

## Try it

With Tower running, open `apps/native/out/Tower Native.app`. Start Tower with `tower up` in a terminal
if needed. Closing the app leaves workers running.

- The [vertical dock and header](dock.png) meet in a rounded corner. The sidebar toggle,
  **New Worker** and the waiting menu sit next to the window buttons. The task, callsign, floor
  and status line up with the workspace.
- Use **⌘K** to find a worker by name, task, activity, floor, branch, runtime or status. Each card
  shows the status and age above the current tool, request or reply. Click the command, a note or
  a plain badge to select the worker, including in **Pinned**. Links and buttons keep their own actions.
  Hover for more detail. Drag the sidebar edge to resize it, or double-click the edge to reset its width.
- **Waiting on you** lists and counts what the Tower page does, in its order: workers held by a screen, a question
  or a failure, extensions’ asks, stranded workers and messages to you. Under **Finished**, uncounted, are the
  answers you haven’t seen. A message written on a review opens that review. Click **×** to dismiss a wait or acknowledge a message, **✓** to mark an answer seen.
  This holds on every device, there is no undo, and the worker’s next wait appears by itself. What you dismiss
  or snooze on the page or phone leaves this list too. Opening a worker marks its answer seen everywhere.
  **⌥J** goes to the next wait, ask or unseen answer, each once a round.
- [**Resume** and **Let go**](worker-actions.png) appear over the status and age as soon as you
  point at another stranded worker’s card, even in a background window. Keyboard focus also
  reveals them. The [selected worker’s header](worker-actions-header.png) offers **Resume**,
  **Let go** and **Send home** even with the sidebar hidden. In narrow spaces the buttons show
  only their icons. Right-click the card or open **…** for all actions, views and files.
  **Resume** reopens a saved conversation. **Carry on** in the menu also asks an interrupted worker
  to continue where it left off.
- **Send home** stops a running worker and its running hires. **Let go** archives a stranded worker.
  If a stranded lead still has active hires, **Send home** stops those hires and **Let go** archives
  just the lead. Both actions [ask for confirmation](worker-confirmation.png). In Terminal,
  **⌥W** opens the confirmation by default.
  Check the names and who is mid-turn. **Return** confirms and **Esc** cancels. If the crew changes
  while the sheet is open, choose **Review** to see the new list before confirming.
- Floors follow the web page’s order. Hires and reviewers sit under their lead. Follow the arrow to
  a hire on a different floor, or expand **gone home** to read completed work. **⌥↑** and **⌥↓** step
  through workers on duty. The preview uses the default crew order by first start. A custom order
  saved in a separate browser stays in that browser.
- Choose **Terminal** (⌃⇧1), **Brief** (⌃⇧2), **Changes** (⌃⇧3) or **Files** (⌃⇧6) in the toolbar.
  Extensions appear beside them as space permits. The arrow lists the remaining worker views.
  Narrow windows use icons for the core views. The tabs follow the Tower page's layout of a
  worker's tabs (`card.panes` in the config): its order, and the tabs it hides.
- **⌘ + backslash** opens two views of one worker, initially [Terminal and Brief](preview.png) when available.
  Each pane has its own switcher. A dimmed choice is open on the other side. The accent line
  marks the focused pane. **⌃Tab** moves focus. View shortcuts and shared file tabs open beside
  Terminal, or in the focused pane when neither side shows Terminal. A shortcut to a visible
  view focuses it.
  Choosing another worker switches both panes together. Drag the divider to resize or double-click
  to split evenly. Your proportions survive trips to a renderer or a browser tab.
  Use **⌘⇧O** or **Open in New Window** to see a second worker.
- The terminal's footer names the worker's branch and, in a worktree, the worktree. Click either to
  copy it. Brief confirmations, such as a copy or a resume, appear as a toast under the toolbar that
  fades after four seconds and stays while the pointer is on it.
- If the terminal has an unsent draft, [Brief shows a warning above Attach and Send](narrow.png)
  in a narrow pane. Return to the terminal to finish or clear the draft.
- **New Worker** opens the [new worker sheet](new-worker.png). Hover over a floor and click **+** to start there.
  It offers what the Tower page’s form does: the first prompt (drop files or **Attach…** to add their
  paths), a new worktree with its name, branch and base, an existing worktree or a main checkout, the
  callsign, runtime, command, model, effort and any extension’s fields. The line above **Start Worker**
  says how the worker starts, in the words of the page’s chips, and a taken callsign or bad worktree name is named before you press it.
  **⌘↩** starts; **Esc** cancels and hands a typed prompt to whatever keeps unsent words (drafts keeps
  it as a draft), saying what each did; when nothing could keep it the sheet stays open saying why, and a
  second **Esc** lets it go. **Drafts** beside the floor (or **Kept**, when several collections ask for the
  palette) lists their markdown and text items and opens one in the sheet, what you typed handed over
  first. The header names what it is on, and the worker starts from it: drafts then deletes a draft its
  worker took, and Esc keeps your edits in it, as on the Tower page.
- **⌘R** reloads the selected view. **⌘=**, **⌘−** and **⌘0** change or reset text size in
  Terminal, Changes and Files.

A second terminal on the same worker starts in **Watching**. Both windows share one grid. Dragging
the controlling window resizes the grid as you move. The other window scales to show it. Use
**Take Control**, click or type to fit the grid to that window. A closed session’s terminal is read-only.
The **…** menu includes **Open in Browser**.

Drag one or more local files from Finder onto a live terminal. The pane outlines the drop target.
Tower copies each file locally so the runtime can read it, even when macOS grants access only to
Tower. This also works for screenshot thumbnails. The terminal takes control and pastes the paths
of the copies in order. You decide when to press Return. Edits to a copy leave the original
unchanged. Drop regular files up to 20 MB each. Folders are refused.

## Floors, pins and the menu bar

Right-click a floor name or click its [**…** menu](floor-menu.png) to start a worker, open its archive, browse kept
items and shelf pages, or work in a repo or worktree. Pick a directory to start or reattach a shell,
open your editor, reveal it in Finder or copy its path. **Tidy** and **Resume Stranded Workers** show
a review first. If a plan changes, reopen the menu to see the new list.

With Pins enabled, click the [pin in a worker’s header](pin-button.png) to pin it to the sidebar. Click the
filled blue pin to unpin it. A small pin beside the callsign marks the worker in the floor list.
A shown file’s menu offers **Pin document**.

[**Pinned**](pins.png) stays above the floors as you scroll. A long list of pins scrolls separately.
Click the heading to collapse or expand the list. A new pin expands it and scrolls to the top.
Pinned workers keep the same status, extension lines, badges, buttons and menus as their floor
cards. Each card also shows its floor and the pin’s note and age. A worker that went home stays
a short row. Click a document to open its latest showing. **×** removes the pin and keeps the
worker or file available.

Running subagents appear inside their worker’s card. A separate hired worker has its own card.

The building in the Mac menu bar shows the same count and list as **Waiting on you**. Open it to jump to a
worker or an ask, or to dismiss one. Supported runtimes let you answer a single-choice question or review
a command in full and choose **Deny** or **Allow Once**. Tower checks the request against the
terminal before sending an answer. If the prompt has changed or the dialog can’t be identified,
[the card explains what happened](inbox-fallback.png). Click the worker’s name or **Open** to jump to its terminal.
Only requests reported to Tower appear here. Closing the last window leaves the menu available
until you quit.

![Two sandbox requests in the Mac menu bar](inbox.png)

## Settings and installed extensions

The buttons at the bottom of the sidebar stay in place as you scroll. Both are also in the app menu.
**Settings** has the Tower page's settings tabs, with the same sections and words:

- **Appearance**: the scheme, the faces of text, headings and code, the terminal's size and the
  text size. **Access**: motion, contrast and waits. Each section says where it acts in Tower Native.
- **Alerts**: notifications, sounds and tips are the Tower page's in a browser, so this tab holds
  only what extensions offer it.
- **Layout**: the sidebar and dock of this window, and how the brief draws prompts and answers.
- Every tab ends with the settings running extensions offer it, kept in the config.

The appearance and the brief's choice are yours, not the window's: Tower Native keeps them in the
same record as the Tower page and the renderers open in its windows (`tower.prefs` and the viewer's
store), so a change in one reaches the others at once. A separate browser keeps its own. Your code
face draws the terminal when this Mac has it, and Motion set to Reduce, or the system's while it is
System, stops native's animations. The scheme command flips light and dark as on the Tower page.

Tower Native draws the Tower page's theme too: the one picked in the config (`renderers.page.theme`),
or the one chosen on this screen in the Tower page's Theme dialog while an extension still offers it.
The sidebar, panels, accent, worker colours, code views, terminals and shells take the theme's colours
in both schemes and in more contrast, as its pages compute them. With no theme picked, Tower Native
draws the Tower page's Default colours, so the two look alike.

**Settings › Appearance › Theme** offers what the Tower page's Theme dialog does: pick Default or an offered
theme for this screen, go back to the tower's, or make the drawn one the tower's (the config's
`renderers.page.theme`). The choice reaches the Tower page and the renderers in Tower Native's windows too.

**Local Tower** shows the connection and the config file. **Reveal** locates it in Finder. **Edit**
opens it in your configured editor.

**Extensions** shows installed versions, source and running status. Search by name, identifier,
version or status, or type `local` or `bundled`. Click an entry for its details in the Tower page.
**⌘[** returns to the workers.

An entry with a sliders icon has settings: click it for a native form of the ones its extension
offers the Tower page's settings dialog. A switch or menu saves at once; a field saves on Return or
when you leave it, and an empty field takes the setting out of the config. A value the extension's
schema refuses shows its reason under the field. **Details** opens the Tower page instead.

![Installed extensions filtered to local entries](installed.png)

## Keys

Shared shortcuts follow the config's `keys` in both the app and the page. To rebind the dock,
browser tabs, split, Quick Open or text size, use `renderers.page.settings.nativeKeys` and reopen the app.
[Keys](../../docs/config.md#keys) lists the defaults, precedence and how to move earlier overrides.
The menus follow the same bindings. The Tower page's keys win
where the two once differed: the worker tabs are **⌃⇧1** to **⌃⇧3**, the next wait is **⌥J**, and
Settings and New Worker have no chord until you give them one, such as `"settings": "Meta+Comma"`.

## Extension actions and badges

Installed extensions can contribute to a worker, floor or shown file. Right-click the item to
see what it offers. A worker’s **…** opens the same actions without changing the selection.
For example, **Name tab** runs Tab Line on the worker you clicked. Destructive actions ask
for confirmation. If the action changes while the menu is open, reopen it to get the new offer.

![Worker cards with sample pull requests, check results and a pinned Name tab command](extensions.png)

- Click a linked badge to open it in a browser tab. **⌘-click** opens the default browser.
  Hover for the extension’s explanation. The screenshot uses local sample PR data.
- Search for a PR number or a line of text an extension added. Short lines fit next to badges.
  **+N** lists what the row couldn’t show.
- Use **Pin to Header** in the worker menu for quick access across workers. Right-click a
  shortcut to unpin it. **Pin to Worker Rows** keeps an extension’s lines first on the cards.
  These choices follow your native windows on this Tower. As space runs out, the most urgent
  badges stay first and the **…** menu keeps every action available.
- A command that calls Tower’s `shell-here` opens a shell below the worker’s views. The down
  chevron hides it. Run the command again in that checkout to reconnect. Type `exit` to end the shell.

![The Tab Line extension’s form in a Mac sheet](extension-sheet.png)

Extension authors can use the existing `badges`, `lines`, `actions` and client commands.
SwiftUI draws the controls from Tower’s board. A client command loads in WebKit on demand
and can present its own form in a sheet. The sheet keeps the command’s keyboard focus.
For [a confirmation opened with `kit.confirm`](extension-confirm.png), **Return** accepts
and **Escape** cancels. A command can open a worker’s native pane or a shown file.
Other locations open in the full-window Tower page. **⌘[** returns to the workspace.

## Changes and Files

**⌘3** opens Changes. Choose all changes since the base, uncommitted changes or an individual
commit. The repository menu appears on floors with more than one repository. Filter by path,
collapse a folder or use the eye to hide files you’ve already read. In a narrow split, click the
path above the diff to choose another file.

![Native Changes showing a file and its diff](changes.png)

- Switch between unified and [side by side](changes-split.png). The two columns scroll together
  and keep matching lines aligned when text wraps. Click a blue gap to show or hide unchanged code.
- **⌘⌥↑** and **⌘⌥↓** step through files. **⌥↑** and **⌥↓** jump between hunks. **⌘F** finds
  text in the focused column. **⌘R** refreshes the comparison.
- **Viewed** marks this version of a file. **⌘Return** marks it and advances to the next unread file.
  A new edit reopens the file for review. Each comparison has its own marks. The native windows
  and their embedded web views share marks and the diff layout. A separate browser keeps its own.
- Click a current line number to jump into **Files**. **Open in Files** opens the copy on disk
  even when reviewing a past commit. For line comments and extension tools, choose
  **… → Use Web Changes for Reviews**. Turn it off in the window header to return to native Changes.

**⌘5** opens Files in the worker’s checkout. Drag the explorer edge to resize it, or double-click
to reset its width. Use the folder menu to switch repositories. Colored letters mark changed files
and a dot marks a folder containing them. **Show changes** goes back to that file’s diff.
You can also [keep Changes and Files side by side](source-split.png).

![Files with a folder open, multiple tabs and an unsaved edit](files.png)

- **⌘P** opens [Quick Open](quick-open.png) over any worker view. Type part of a name, an
  abbreviation or a path inside the current repository. Add a line number such as
  `src/shared/repos.ts:10`. Select with ↑ or ↓ and press Return. Escape leaves the view as it was.
  A shown file in the checkout also offers **Open in Files** in its context menu.
- **⌘⌥←** and **⌘⌥→** switch tabs. **⌘F** finds text, **⌃G** goes to a line, **⌘S** saves,
  **⌘R** reloads from disk and **⌘W** closes the file. **⇧⌘V** previews the current Markdown
  buffer, including unsaved edits. Images in Markdown appear as links. Double-click a raster
  image in its own tab to switch between fitting the pane and the preview’s actual size.
- Switching workers or repositories keeps edits, selections and undo histories in this window.
  Closing a file or window and quitting the app prompt for unsaved edits. If another process
  changes the file, the editor warns you and blocks a conflicting save. Copy your edits before
  reloading the disk version.

The editor opens up to 12 files per worker directory, each up to 2 MiB. Text must be UTF-8 with
consistent line endings. Raster previews show the first frame at up to 2,400 pixels on the long
edge. The explorer skips symbolic links and special files and lists up to 10,000 entries per folder.
Quick Open searches names on demand, up to 40,000 files or 6,000 folders. It skips Git internals,
common dependency folders and build caches. Paste an exact path to open an unlisted file.

Code coloring stops at 300,000 UTF-16 units or a line longer than 12,000 units. Text stays editable.
A native diff preview stops at 12,000 rows or one million units. To use another editor, choose
**Open in Editor** on the worker.

## Shown files and links

![A worker’s HTML file open beside its terminal](shown.png)

- A worker’s files and links appear as tabs above the workspace, newest first. In a split, the tabs
  move into the header. The half-filled rectangle shows which pane will open a file. Click a title to
  open it. **⌃⇧5** opens the latest one. The paperclip on any worker card jumps straight to
  that worker’s latest file. You can also click a file inside Brief.
- **⌥-click** a file tab or choose **Open Beside** from its context menu to start a split.
  With a split open, right-click a file to choose **Open on Left** or **Open on Right**.
  **⌘-click** a file tab to open the shown page in your default browser.
  The active tab has buttons for Finder (local files) and a browser tab. Right-click for
  **Open in New Window**, **Open in Editor** or **Copy Path**. Links offer **Copy Link**.
- **⌘W** closes the focused file tab in this window. **Shown** opens the overview.
  The arrow beside the count lists every file, including ones you closed.
- When the worker you’re viewing shows a file, it opens automatically. In a split with Terminal
  focused, the file opens on the other side and you can keep typing. Showing the same path again
  brings its tab back to the front, even if you closed it.
- Scroll over the tabs to move sideways. Files appear beside **Shown** and new browser tabs
  appear beside **+**, which stays in reach as you scroll. Opening a tab brings it into view.
  [Before and after in narrow and split layouts](shown-strip.png).

## Dock and browser

The Tower icon at the top of the dock returns to **Workers**. Pick a renderer below it to use the
full workspace. **⌃0** returns to the split, **⌃1** through **⌃9** go to the first nine dock items,
and **⌘⇧D** hides or shows the dock. Its grid menu lists **Other Renderers** hidden from the rail.
When the dock is hidden, **Show Dock** and **Renderers** appear below the floors.

![Lobby filling the workspace beside the native dock](renderer.png)

- Use **+** or **⌘T** to open a browser tab. **⌘L** selects its address. A search goes to DuckDuckGo.
- A link you click inside a worker opens as [that worker’s browser tab](worker-tabs.png): links in its
  terminal, Brief, shown pages and extension views, and new windows its own tabs open. The tab sits
  in the worker’s strip after its shown files, with a dashed outline, and opens where file tabs open.
  In a split beside Terminal, the keyboard stays in Terminal. Its bar has back, forward, reload and
  the address. **+** at the end of the strip opens a blank tab for that worker. An ordinary link inside
  a page still navigates that tab.
- **Move to Dock** on the tab’s bar, its strip menu, or dragging the tab onto the dock makes it a dock
  tab every worker can reach. The page, its history and anything typed stay as they were. The button’s
  menu offers **Move and Pin to Dock**. From a dock tab, the arrow button or **Move to CALLSIGN** in its
  dock menu returns it to the worker behind the dock. Links from renderers, the floor menu, extension
  commands and sidebar badges open as dock tabs. A worker’s tabs go to the dock if it leaves the board.
- **⌘-click** a link in the terminal, a worker view, a renderer or a browser tab to send it to your
  Mac’s default browser. You can also **⌘-click** a browser tab or pin in the dock. Tower keeps your
  current view in place.
- The outlined marks are browser tabs. Hover briefly for the current title, site and dock shortcut.
  A visited page supplies its own icon when WebKit can read it. An unopened pin shows initials.
  Use **⌃Tab** and **⌃⇧Tab** to cycle through open tabs.
  **⌘[** and **⌘]** navigate history. **⌘W** closes the active tab and returns to the renderer
  or worker behind it. The return button leaves the tab open.
- Pin or close a tab from the toolbar, its dock context menu or the new-tab page. A closed pin
  stays available and loads only when you choose it. The Safari button opens the current address
  in your default browser.

![The new tab list with page icons and a dock tooltip showing a title, site and shortcut](browser.png)

With the Dock extension running, the native dock follows its renderer order, hidden list, labels,
initials and six-digit hex colors. Pinning or unpinning updates the extension’s **tabs** setting,
shared with other windows and the web dock. A pin saves the URL and title in the local Tower config,
which workers can read. Keep private tokens out of pinned URLs. Without Dock, pins last for this window.

Open tabs belong to this window. The preview uses Tower.app’s WebKit tab implementation with its
own app data. Tower.app keeps its own open tabs and its browser automation socket.

### Browser extensions

On macOS 15.4 or later, use the puzzle piece on a browser tab or **Settings → Browser Extensions**.
**Settings → Extensions** manages Tower’s own extensions separately.

- **Chrome Web Store** opens the store in a tab. On an extension’s detail page, choose **Add to
  Tower** beside the address. Google may still suggest switching to Chrome. Use Tower’s toolbar
  above the page. Tower requests the package from Google only when you click that button.
- **Publisher downloads** open the same review when you click a CRX link on an HTTPS site and
  keep that tab in front. The file stays in Downloads. Ordinary ZIP downloads work as usual.
- **From File…** accepts a CRX, a ZIP or a folder with `manifest.json` at its root. Tower verifies
  the developer signature and extension ID of CRX3 packages up to 64 MB. A store install also
  requires the store signature and a match with the listing ID. Choose only sources you trust.

![Add to Tower beside the address on a Chrome Web Store listing](chrome-store.png)

Check the name, version, permissions and requested sites before choosing **Add to This Window**.
Site access starts off. Visit a matching site and open the puzzle piece to grant access or remove
the extension. Each grant covers the displayed protocol and host on every port, including other
local services on that host. An extension with `activeTab` can also get temporary access when
you run its action. Reload open pages with **⌘R** after changing access.

If an extension supplies a settings page, select **Options…** beside it in **Browser Extensions**.
The extension can open [the same page](browser-options.png) from its toolbar popup.

![Checking a signed extension and the APIs it needs](browser-extension.png)

Extensions load only for this window. Closing it clears the selection and grants. Worker panels,
command sheets and renderers use separate web views. The preview uses
[WebKit WebExtensions](https://developer.apple.com/documentation/webkit/wkwebextensioncontroller).
Compatible Chrome extensions can use content scripts, storage and toolbar popups. The review
flags unrecognized permissions. Extensions that rely on Chrome-only features such as offscreen
documents or a native messaging host may fail. There’s no automatic update or profile import.

![A local example extension adds the “5 min read” label to an article](browser-page.png)

## Build locally

Use a Mac with macOS 14 or later, a Swift 6.2 or newer toolchain and the checkout’s Node dependencies
(`npm ci`). Use current WebKit for Tower’s web views. From the repository root, run

```sh
node --import tsx scripts/build-native.ts
open 'apps/native/out/Tower Native.app'
```

Swift Package Manager fetches the locked dependencies on the first build. The build packages
[SwiftTerm](https://github.com/migueldeicaza/SwiftTerm), the shared Tower logic, panel and command hosts, license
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

Start a sandbox worker with **New Worker**, split its terminal, open a global renderer and return to the split.
Show a file from that worker, open it with **⌃⇧5** and close it with **⌘W**. Try a second worker and
verify both panes switch together. Open two local pages in different browser tabs, switch between
them, then return to the same split with **⌃0**. Drag the window narrower and wider in one motion.
Try each pane’s switcher. Dismiss a wait and confirm that it leaves the Tower page too and the worker stays on duty.
Use ⌘P in Terminal and press Escape, then try a path with a line number. Verify the editor’s
first column and gutter in both themes. Switch between diff layouts and resize a wrapped diff.
Mark a file viewed and check the same comparison in Web Changes. Open a changed line in Files,
edit it, switch workers and return. Cancel a window close and save the edit. Change the file on
disk and check that the editor refuses to overwrite it.
Drop two files, one with a space in its name, into the worker terminal and a shell. Check that
both paths appear in order and stay on the input line. Repeat in a second window in Watching mode.
With Pins enabled, pin and unpin another worker and a shown document from their menus.
Right-click a floor while a worker on another floor is selected. Compare the menu with its **…**.
Open a worker from the menu bar, minimize the window and open it again. Check the settings
buttons at the narrowest sidebar width with the dock hidden.
With Tab Line enabled, pin **Name tab** to the header, save a name with Return, then try
canceling another change with Escape. Search for the saved name and narrow the sidebar.
The sandbox uses stand-in runtimes. Its worker terminals are real PTYs.

## Preview limits

The app connects to an existing local Tower. Use the existing app or page for notifications,
advanced worktree management and the full settings UI. Web panels load on demand.
Each web panel host keeps visited web views and four recent shown files mounted until you switch workers,
reload or close the pane. A file closed or opened on the other side leaves that pane’s cache.
A worker view appears when the preview supplies the kit members it requires. Views that rely on
other page features can be used in the **page** renderer. A link to another Tower subject can open
in the browser. A split and selection belong to the window.
