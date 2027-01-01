---
{
  "reviewed": "2026-12-31",
  "type": "decision",
  "name": "The tower as a Mac app",
  "summary": "tower app builds apps/macos (Swift, a WKWebView) from the checkout it runs in and opens it: a window of its own over the address of a tower started apart from it (`tower up` in a terminal), and who waits on you as a Dock badge, notifications and a menu bar list, read and worded by the shared modules. Opt-in: the browser stays the default, and the app holds no capability or process of its own.",
  "in": "tower",
  "status": "accepted",
  "date": "2026-10-09",
  "refs": [
    "hub/src/app.ts#openApp",
    "hub/src/app.ts#infoPlist",
    "hub/src/app.ts#renderIcon",
    "hub/apps/macos/icon.svg",
    "hub/src/cli.ts",
    "hub/apps/macos/Sources/Tower.swift#Tower",
    "hub/apps/macos/Sources/Tower.swift#defaultRenderer",
    "hub/apps/macos/Sources/App.swift#start",
    "hub/apps/macos/Sources/App.swift#TowerWebView",
    "hub/apps/macos/Sources/App.swift#AppDelegate",
    "hub/apps/macos/Sources/App.swift#webViewDidRequestPointerLock",
    "hub/apps/macos/Sources/Find.swift#FindBar",
    "hub/apps/macos/Sources/App.swift#TowerWindow",
    "hub/apps/macos/Sources/Attention.swift#Attention",
    "hub/src/shared/waits.ts#heededWaits",
    "hub/src/shared/waits.ts#transitions",
    "hub/apps/macos/Sources/Browser.swift#Browser",
    "hub/apps/macos/Sources/BrowserSocket.swift#BrowserSocket",
    "hub/apps/native/Sources/ChromeListing.swift#ChromeListing",
    "hub/apps/native/Sources/ChromePackage.swift#ChromePackage",
    "hub/apps/native/Sources/ChangesPane.swift#ChangesPane",
    "hub/apps/native/Sources/ChangesData.swift#ChangesReader",
    "hub/apps/native/Sources/ChangesDiffText.swift#ChangesDiffText",
    "hub/apps/native/core.ts#changesReader",
    "hub/apps/native/source.ts#diff",
    "hub/apps/native/Sources/SourcePaint.swift",
    "hub/apps/native/Sources/FilesTree.swift#FilesTree",
    "hub/apps/native/Sources/FilesQuickOpen.swift#FileIndex",
    "hub/apps/native/Sources/FilesArticle.swift#FilesArticle",
    "hub/apps/native/Sources/FilesPicture.swift#FilesPicture",
    "hub/apps/native/Sources/SourceEditors.swift#SourceEditors",
    "hub/apps/native/Sources/FilesPane.swift#FilesPane",
    "hub/apps/native/Sources/FilesModel.swift#WorkerFiles",
    "hub/apps/native/Sources/FilesDisk.swift#FilesDisk",
    "hub/apps/native/Sources/FilesGutter.swift#FilesGutter",
    "hub/scripts/build-native.ts",
    "hub/apps/native/Sources/Workspace.swift#Workspace",
    "hub/apps/native/Sources/Transport.swift#Tower",
    "hub/apps/native/Sources/Terminal.swift#TerminalSurface",
    "hub/apps/native/core.ts#boardReader",
    "hub/apps/native/core.ts#crewsOn",
    "hub/apps/native/Sources/Sidebar.swift#Sidebar",
    "hub/apps/native/Sources/WorkerMenu.swift#WorkerMenu",
    "hub/apps/native/core.ts#workerActions",
    "hub/apps/native/Sources/ViewerStore.swift#ViewerStore",
    "hub/apps/native/core.ts#terminalReader",
    "hub/src/shared/term-view.ts#termHandlers",
    "hub/src/shared/termkeys.ts#terminalBytes",
    "hub/apps/native/Sources/WebPane.swift#WebPane",
    "hub/apps/native/panel.html",
    "hub/apps/native/Sources/Terminal.swift#DroppedFile",
    "hub/apps/native/Sources/Sidebar.swift#SidebarCards",
    "hub/apps/native/Sources/WorkerLifecycle.swift#WorkerFloat",
    "hub/apps/native/Sources/WorkerLifecycle.swift#WorkerHeaderActions",
    "hub/apps/native/Sources/WorkerConfirmation.swift#WorkerConfirmationDialog",
    "hub/apps/native/core.ts#contributions",
    "hub/apps/native/Sources/Contributions.swift#ExtensionMenu",
    "hub/apps/native/Sources/Contributions.swift#HeaderContributions",
    "hub/apps/native/Sources/CommandHost.swift#CommandHost",
    "hub/apps/native/command.html",
    "hub/apps/native/Sources/ShellPane.swift#ShellPane",
    "hub/apps/native/core.ts#floorMenu",
    "hub/apps/native/Sources/FloorMenu.swift#FloorMenu",
    "hub/apps/native/core.ts#spawnSheet",
    "hub/apps/native/Sources/NewWorker.swift#NewWorker",
    "hub/apps/native/core.ts#sidebarPins",
    "hub/apps/native/Sources/PinnedSection.swift#PinnedSection",
    "hub/apps/native/Sources/Settings.swift#SettingsDialogs",
    "hub/apps/native/core.ts#menuWait",
    "hub/apps/native/core.ts#waitingRows",
    "hub/apps/native/Sources/Workspace.swift#markSeen",
    "hub/src/shared/waits.ts#waitsOnYouOf",
    "hub/src/shared/waits.ts#seenCall",
    "hub/apps/native/Sources/StatusItem.swift#StatusItem",
    "hub/apps/native/Sources/Panes.swift#WorkerPanes",
    "hub/apps/native/Sources/Panes.swift#WindowBar",
    "hub/apps/native/Sources/Panes.swift#WorkerHeader",
    "hub/apps/native/Sources/Shown.swift#ShownTabs",
    "hub/apps/native/Sources/Shown.swift#StripScroller",
    "hub/apps/native/Sources/Dock.swift#NativeDock",
    "hub/apps/native/Sources/Dock.swift#DockCorner",
    "hub/apps/native/Sources/BrowserPane.swift#BrowserBar",
    "hub/apps/native/Sources/BrowserPane.swift#BrowserHeader",
    "hub/apps/native/Sources/TabIcons.swift#TabIcons",
    "hub/apps/native/Sources/WebExtensions.swift#WebExtensions",
    "hub/apps/native/Sources/BrowserExtensionSettings.swift#BrowserExtensionSettings",
    "hub/apps/native/Sources/Prefs.swift#ViewerPrefs",
    "hub/apps/native/core.ts#prefsModel",
    "hub/apps/native/Sources/SettingsTabs.swift#SettingsTab",
    "hub/apps/native/core.ts#windowOf",
    "hub/apps/native/Sources/Theme.swift#ThemePalette"
  ]
}
---
**Problem.** The tower lives in a browser tab, one among many: no Dock icon or window of its own, and it is gone with
the browser. Keys a browser keeps for itself (⌘W, ⌘T) are one slip from closing it.

**Why.** The user spends the day in the tower, as in an app.

**How.**

- **A thin Swift shell** in `apps/macos/Sources`: one WKWebView on the tower's address. It loads the routes a tab
  loads, at the tower's own origin, so the server's checks on a `POST`'s origin pass unchanged. Whatever a renderer
  does in a tab it does in the window; the app adds only what a browser gives a page and a WKWebView doesn't:
  `alert`/`confirm`/`prompt` as sheets; a file input's picker as an open panel (`runOpenPanelWith`), without which WebKit shows none and the input reads as cancelled at once;
  a save panel for blob downloads requested by the main Tower page, so the window stays on the worker.
  WebKit requires a new destination, so an approved replacement downloads to a sibling file first and replaces
  the original only on success. Links that leave the tower opening in the app's own browser, or with ⌘ held in the
  default browser (a window opened with no address and given one after included; a terminal's link through the bridge's
  `outside`); pointer lock for Tower 3D's mouse-look
  ([`webViewDidRequestPointerLock`](ref:hub/apps/macos/Sources/App.swift#webViewDidRequestPointerLock)), granted
  through a private delegate method, the one way an embedder can, with the window accepting mouse-moved events, without
  which the locked page hears the mouse only while a button is held; the microphone for the tower's own pages
  (dictation), granted to a frame at the tower's origin in the window and to no other page, the camera never, with
  the `NSMicrophoneUsageDescription` macOS asks in the app's name with on first use; and find in the page
  ([`FindBar`](ref:hub/apps/macos/Sources/Find.swift#FindBar)). The bar runs over WebKit's own find, which searches the page and the frames inside it (shelf pages included). While
  its field has focus, the page's scripts and WebKit can't take it from the user typing
  ([`TowerWindow`](ref:hub/apps/macos/Sources/App.swift#TowerWindow)); a click into the page hands the page focus at
  the mouse-down, since WebKit asks for it only after the page has handled the click. WebKit says only whether there
  is a match, so the bar counts nothing, and text a renderer draws to a canvas is out of its reach. Frames inside the page (shelf pages at origins of their own) go where the page sends them.
- **A view of a running system, never its starter** ([`start`](ref:hub/apps/macos/Sources/App.swift#start)): the
  app reads the config's `port` ([`Tower`](ref:hub/apps/macos/Sources/Tower.swift#Tower)) and opens the tower once it
  answers. Until then the window says what starts it from a terminal (`tower up`, with `TOWER_CONFIG` when the config
  isn't the default) and asks again until it does; a load of the tower that fails waits the same way. The app
  starts nothing because macOS holds whatever starts a daemon responsible for its access to protected folders, and
  every Claude and shell under it, and takes an ad hoc signed build whose binary changed for a new app, which would
  ask again in its name after each rebuild. Started from a terminal, they stay the terminal's.
- **Keys** ([`TowerWebView`](ref:hub/apps/macos/Sources/App.swift#TowerWebView)): ⌘Q, ⌘W, ⌘H and ⌘M are the app's;
  every other key goes to the page first, so the keymap ([[keymap]]) works as in a tab, and a key the page doesn't
  take reaches the menus. A renderer takes every key it acts on (`preventDefault`). The View menu lists the renderers
  `GET /renderers` says are built ([[renderers-in-config]]).
- **Who waits on you, outside the window** ([`Attention`](ref:hub/apps/macos/Sources/Attention.swift#Attention)): a
  page of the app's own that never shows, loaded at the tower's origin, reads the board through `/tower.js` and words
  it with the library's `/lib/cards.js`, `/lib/board.js` and `/lib/viewer.js` as the tower page does
  ([[attention-list]]): the waits less those dismissed in any renderer
  ([`heededWaits`](ref:hub/src/shared/waits.ts#heededWaits) over `tower.store`, re-read when another page dismisses
  one), and the waits that began and ended since the last board
  ([`transitions`](ref:hub/src/shared/waits.ts#transitions)). The native side only draws them: the count on the Dock
  badge and in the menu bar, whose menu lists each wait in the order to go to them; a notification without sound (the
  page rings its own) per wait that begins, unless the user is at that worker's session in the window, and a Dock
  bounce while the app isn't active; a notification taken back when its wait ends. A click on either opens the session
  in the renderer `/` opens, at `#<id>`, the worker's short form: in place when the window already shows that renderer
  (`/` redirects to `/r/<name>/`, which [`defaultRenderer`](ref:hub/apps/macos/Sources/Tower.swift#defaultRenderer)
  names), so the page follows the hash with no reload; else it loads `/#<id>`. A renderer framing others, such as a
  dock, hands an address in no renderer's name to the one it opens on. Words and dismissals stay in the shared modules, so the app and every renderer agree. A web view in no
  window is suspended by WebKit, so this one runs with suspension off, and the window's page, once hidden, is
  throttled as a background tab is, not stopped. When the tower stops answering, the page starts over once it answers
  again, on the modules it serves then: a restarted tower may speak a new API version, which the old page's
  `/tower.js` would refuse.
- **A window, not a session.** Closing it hides it, so the page keeps its connection and state; quitting leaves the
  tower and every session running, as closing a tab does.
- **`tower app`** ([`openApp`](ref:hub/src/app.ts#openApp)) compiles the sources with `xcrun swiftc` when they are
  newer than the build, writes the config into the bundle's `Info.plist` ([`infoPlist`](ref:hub/src/app.ts#infoPlist)),
  so the app needs no setting, signs it ad hoc for this machine, and opens it. Its icon is `apps/macos/icon.svg`,
  rendered into the bundle ([`renderIcon`](ref:hub/src/app.ts#renderIcon)) full bleed where macOS masks an app icon
  into its own shape, and on Apple's rounded grid where it draws an icon as it is. One app per system: the default
  config's is `Tower.app`, another's is named after its system root, each with a bundle id hashed from the checkout
  and the config. All of it under the git-ignored `apps/macos/out/`.

**Alternatives considered.**

- *Safari's Add to Dock.* A Dock icon, a window and a badge for free, but it can't keep a menu bar item.
- *The waits read natively, from `/board` in Swift.* The words (`statusName`, `gistLine`) and the dismissals would be
  written twice, and drift from the tower page's.
- *The page's own `Notification`s, granted through WebKit's private delegate.* Private API, and only the open page
  would notify; the badge and the menu bar need the board apart from it anyway.
- *Electron or Tauri.* Chromium for a page WebKit already draws, or the same WKWebView behind Rust; and running the
  tower in the app's process would tie the tower to a window.
- *The app starting the system.* The daemons, and every session under them, would ask for protected folders in the
  app's name, again after each rebuild, and the app would control processes it is only one way to show.

**Impact.** Nothing changes for a user who doesn't run `tower app`: the browser stays the default, `tower doctor`
doesn't ask for Swift, and the core gains no dependency. In the window `Notification.permission` stays `default`, so
the tower page's own notifications stay off there and the app's are the only ones; the app asks macOS for permission
to notify when it launches. The microphone it asks for only when a tower page first records, and again after a rebuild
that changed the binary, which macOS takes for a new app.

**Separate native preview.** [Tower Native](ref:hub/scripts/build-native.ts) is another client of the same
[[renderer-api]]. It shares the icon with `tower app` and builds into its own bundle. Each window folds
`/board/changes` with [the shared board logic](ref:hub/apps/native/core.ts#boardReader) in JavaScriptCore.
The [sidebar](ref:hub/apps/native/Sources/Sidebar.swift#Sidebar) follows the page’s floor order and
uses the [[crews]] tree in first-start order, including links to hires on other floors. Cards show the
page’s status word and gist in two lines, with a shortcut to the latest showing. The [card menu](ref:hub/apps/native/Sources/WorkerMenu.swift#WorkerMenu)
and a stranded card's [float](ref:hub/apps/native/Sources/WorkerLifecycle.swift#WorkerFloat) act on that card even
when another worker is selected. As in Lobby, Resume and Let go appear immediately over the status and age
when an unselected resumable card is hovered in any window or gets keyboard focus.
The card keeps its height and its ⋯ menu. Cards carry no Send home button. The [selected worker’s header](ref:hub/apps/native/Sources/WorkerLifecycle.swift#WorkerHeaderActions)
offers Resume, Let go and Send home, with the sidebar hidden too, and the menus offer every action. Carry on stays in
the menus.
[Worker actions](ref:hub/apps/native/core.ts#workerActions) use the calls
offered by the board ([[board-verbs]]), including the running crew in the order it must go home.
Send home and Let go [ask for confirmation](ref:hub/apps/native/Sources/WorkerConfirmation.swift#WorkerConfirmationDialog)
and check the offer again before acting. On a stranded lead, Send home stops its running hires and Let go archives the lead.

Each worker has its own lazy row. Running subagent descriptions share the card with its
badges and lines. In both the floor list and Pinned, clicking the command, plain badges or extension
text selects the worker. Links and buttons handle their own clicks. The [floor menu](ref:hub/apps/native/Sources/FloorMenu.swift#FloorMenu) acts
on the clicked floor. Its [offers](ref:hub/apps/native/core.ts#floorMenu) include archive and
collection addresses, shelf entries, repo and worktree directories and the calls to review before
Tidy or resuming stranded workers. The [pinned list](ref:hub/apps/native/Sources/PinnedSection.swift#PinnedSection)
reads the [Pins projection](ref:hub/apps/native/core.ts#sidebarPins) from the board. It stays above
the floors and scrolls independently once it reaches its height limit. A pinned worker on the board is
drawn by the floors' own [card](ref:hub/apps/native/Sources/Sidebar.swift#SidebarCards), its `card.row`
contributions, actions and menu included, with the pin's note, age and unpin below it. Documents follow their latest
showing. The app opens archived items through the page. The worker header combines the Pins action
and badge into [one toggle](ref:hub/apps/native/Sources/Contributions.swift#HeaderContributions).
The floor list shows the badge as a pin beside the callsign, keeping the card the same height.
The [New Worker sheet](ref:hub/apps/native/Sources/NewWorker.swift#NewWorker) offers what the page’s
form does, read from [the shared form](ref:hub/apps/native/core.ts#spawnSheet) over the held board:
where it starts, the callsign, runtime, command, model, effort and extensions’ fields, a line of how it
starts in the words of the page's chips (`chipsOf`), the refusals (`callsignRefusal`, `nameRefusal`) and the exact
call it sends. Swift lays the sheet out and sends that call. It knows no
extension: [its sources](ref:hub/apps/native/core.ts#sheetSources) list the markdown and text items of the
collections that ask for the palette, open one through `spawnSource` as the page's form does, name it in
the spawn as `startedFrom`, and hand an unsent prompt to `spawn/unsent`, saying what each keeper did and
staying open once when none could; calls and reads are carried out by [the reader](ref:hub/apps/native/Sources/Workspace.swift#serve).
What becomes of a source a worker took is its keeper's: drafts deletes its draft from its own server
([[collection-trays]]).
[Settings](ref:hub/apps/native/Sources/Settings.swift#SettingsDialogs) has the Tower page's settings
dialog's tabs, then native's own pages (the local tower, browser extensions). [Each tab](ref:hub/apps/native/Sources/SettingsTabs.swift#SettingsTab)
draws the sections of `tower.prefs` the shared `PREF_GROUPS` puts on it, in `PREF_SECTIONS`' words, with a
line on where each acts in native, then the settings running extensions offer that tab; Layout adds the
window's sidebar and dock and the brief's choice (`BRIEF_CHOICES`, kept in the viewer's store), and Alerts
says the browser's notifications, sounds and tips have no native counterpart.
The appearance is the viewer's `tower.prefs`, not the window's: the store's page
reads and writes it through `/tower.js` in the storage the renderers in these windows share, so one
choice reaches them all ([`ViewerPrefs`](ref:hub/apps/native/Sources/Prefs.swift#ViewerPrefs)). Native
draws its scheme, the terminal's size and code face, and reduced motion from it; the settings' words,
choices and ranges come from the shared `PREF_SECTIONS` through [the core](ref:hub/apps/native/core.ts#prefsModel).
Native draws the Tower page's theme as the page does, the screen's choice while it is offered, else the
config's: the store's page loads it over the design's sheet in a frame and answers with every colour token
as computed in each scheme and the viewer's contrast ([[themes]]), and
[native's colour roles](ref:hub/apps/native/Sources/Theme.swift#ThemePalette) (the sidebar, panels, accent,
attention, code, terminals and shells) take the theme's tokens in the role the page gives them. With no theme
picked they take the page's Default, the design's own tokens (`?theme=`), so native and the page look alike; native's
own look is only what it draws until the store's page has read them. [Appearance](ref:hub/apps/native/Sources/SettingsTabs.swift#ThemeSection)
offers the Theme dialog's choices: Default or an offered theme on this screen, back to the tower's, or made the
tower's, through `tower.theme` with the store's page themed as the page (`data-tower-themes-of`). The config path and installed extension versions
and states come from the board. A running extension whose schema offers settings to the settings dialog
(`x-settings`) opens [a native form](ref:hub/apps/native/Sources/ExtensionSettings.swift#ExtensionSettingsForm)
of them, read from the board's offered settings and written by [the shared edit](ref:hub/apps/native/core.ts#settingEdit)
(`settingWrite`, `settingUnset`) against the config as read just before, so the config's own check refuses
a value its schema doesn't take. Any other extension's details open in the page.

What waits on the user ([[waiting-on-you]]) is [read by the core](ref:hub/apps/native/core.ts#waitingRows) from
[`waitsOnYouOf`](ref:hub/src/shared/waits.ts#waitsOnYouOf), so the list above the floors, the window's waiting menu and the
menu bar agree with the page on every device: what needs the user, counted by `needsCount`, then the workers that
finished, listed apart and uncounted. An ask or a message is a row of its own words, which opens the ask's view in the
page, or the subject the message was written at the home of (a checkout's review), else the message's author. Each row carries the exact call that takes it out of the way (`marks/dismiss`, or
`messaging/ack` for a message); nothing is kept in the viewer's store, and no verb takes a dismissal back. The
next-wait key steps through `attentionOrder` with `nextAttended`, as the page's does, its round kept per window.
[The worker in view](ref:hub/apps/native/Sources/Workspace.swift#markSeen) in the key window is marked seen through
[`seenCall`](ref:hub/src/shared/waits.ts#seenCall) as it is opened or answers. Snoozes are only heeded: native has no
menu to make or end one.
One WebKit [reader](ref:hub/apps/native/Sources/ViewerStore.swift#ViewerStore) for the app’s windows at that origin
keeps the viewer's own record ([[viewer-prefs]]) through `/tower.js`, without another board connection.
One [menu bar inbox](ref:hub/apps/native/Sources/StatusItem.swift#StatusItem) follows the front
window’s board and reads its own stream only while no workspace is open. It can restore a worker
in a minimized or new window. Its [inline replies](ref:hub/apps/native/core.ts#menuWait) cover a
single-choice question or a command shown in full, sent by call ID through `ask/answer`. A refused
dialog loses its reply controls for that wait. Other dialogs and sessions whose runtime is no
longer configured can still open in the terminal.

The native [contributions](ref:hub/apps/native/core.ts#contributions) for workers, floors and shown
files use the board’s additions and subject commands ([[extensions]]). The [menu](ref:hub/apps/native/Sources/Contributions.swift#ExtensionMenu)
acts on the clicked subject. Worker cards show ranked badges and lines, and the
[header](ref:hub/apps/native/Sources/Contributions.swift#HeaderContributions) fits a prefix of the
ranked badges and actions ([[region-overflow]]). The same store reader merges the page’s defaults
and configured card layout with the viewer’s `layout.native` pins. Pins apply to every occurrence
of the action, while choosing it checks the particular offer and arguments again.

The window sends extension verbs with the board’s call. A [command host](ref:hub/apps/native/Sources/CommandHost.swift#CommandHost)
loads [the client runner](ref:hub/apps/native/command.html) on demand at the local Tower origin.
It resolves the current subject menu before importing the command. A form opens in a sheet.
The host releases the page and its board stream when the command finishes and closes its UI.
A command can open a worker view, a showing or a location in the full-window tower page.
`shell-here` opens the [checkout’s shell](ref:hub/apps/native/Sources/ShellPane.swift#ShellPane)
below the worker, attached to the [[terms-daemon]] through the same terminal surface.
Hiding it closes the watch and leaves the [[shell-session]] running.

The [window toolbar](ref:hub/apps/native/Sources/Panes.swift#WindowBar) holds the fixed controls
beside the Mac’s window buttons. The [worker header](ref:hub/apps/native/Sources/Panes.swift#WorkerHeader)
fills the rest of the title bar in the window layout. Resizing keeps the same toolbar items.
The header and vertical dock share a background. A [rounded corner](ref:hub/apps/native/Sources/Dock.swift#DockCorner)
follows the workspace edge while the dock is visible, leaving the terminal grid and WebKit view sizes unchanged.
The [AppKit terminal](ref:hub/apps/native/Sources/Terminal.swift#TerminalSurface) presents the runtime’s
actual PTY over `/mux`. It executes the [same rules](ref:hub/src/shared/term-view.ts#termHandlers) for
watching, taking control and resizing as the [[web-tower]]. This matters when both clients show one worker.
The terminal accepts local file URLs only while connected to a live PTY. It reads each
[dropped file](ref:hub/apps/native/Sources/Terminal.swift#DroppedFile) while macOS grants the app
access, accepting regular files up to 20 MB each. The existing `upload` verb makes a local copy
the runtime can read. A drop takes control and pastes the copies’ paths in order without Return.
Bracketed worker pastes preserve literal paths, while
shells get quoted words. Contiguous input effects share an ordered write, flushed before a resize
or close, so a wheel gesture can send several mouse reports together.
Each [workspace](ref:hub/apps/native/Sources/Workspace.swift#Workspace) has one worker selection.
A [split](ref:hub/apps/native/Sources/Panes.swift#WorkerPanes) keeps its proportions as its two views
follow that selection. Terminal, Brief, Changes, Files and extension views share a switcher in the header
in a single pane, laid out by [the core](ref:hub/apps/native/core.ts#windowOf) as the page lays out
`card.panes` from the same merged layout: its `hidden` taken away, Terminal and Files included, and its
`order` arranging the core tabs and the extensions' apart, the core first, as the page's `scroll` form does. In a split, one switcher sits over each pane and only changes that pane. A
view open on the other side is dimmed. The shared file tabs move into the header and indicate
their destination. File tabs and keyboard shortcuts open beside Terminal or in the focused pane
if neither pane holds Terminal.
[Shown tabs](ref:hub/apps/native/Sources/Shown.swift#ShownTabs) use the board’s showing subjects,
newest first. New showings for the visible worker open where file tabs open and leave focus in
Terminal when it occupies the other pane. A new showing of the same target replaces its tab.
Closing a tab hides it in this window and leaves it in the worker’s overview.
The [scroller](ref:hub/apps/native/Sources/Shown.swift#StripScroller) measures the selected tab after
layout and scrolls just enough to reveal it. A wheel or swipe moves the strip sideways and
releases the selection until another tab opens or the strip resizes.

The native [Changes pane](ref:hub/apps/native/Sources/ChangesPane.swift#ChangesPane) uses the
[shared Changes machine](ref:hub/apps/native/core.ts#changesReader) for polls, turn ends and a
comparison that disappeared after a rebase. The [reader](ref:hub/apps/native/Sources/ChangesData.swift#ChangesReader)
shares one all-changes read with Files for a worker while either pane is mounted. Swift holds the
diff. Only comparison metadata goes back into the machine. A separate
[JavaScriptCore context](ref:hub/apps/native/Sources/SourcePaint.swift) runs the
[shared row pairing and word comparison](ref:hub/apps/native/source.ts#diff) from `/lib/changes.js`
and local language grammars off the UI thread. TextKit draws these ranges without editing the buffer or its undo history.
The [diff](ref:hub/apps/native/Sources/ChangesDiffText.swift#ChangesDiffText) aligns wrapped rows
in two columns or shows a unified diff. A current line number opens that line in
[Files](ref:hub/apps/native/Sources/FilesPane.swift#FilesPane). The viewer store shares the layout
and viewed file hashes per comparison with the embedded web Changes view, which supplies line
comments and extension tools. Other browsers keep their own marks.

The [explorer](ref:hub/apps/native/Sources/FilesTree.swift#FilesTree) reads folders as they open.
[Quick Open](ref:hub/apps/native/Sources/FilesQuickOpen.swift#FileIndex) indexes names on demand
and waits for a selection before leaving the current worker view. The
[ruler](ref:hub/apps/native/Sources/FilesGutter.swift#FilesGutter) draws visible line numbers
and marks the caret’s line separately from the editor text. The
[Markdown preview](ref:hub/apps/native/Sources/FilesArticle.swift#FilesArticle) renders the
current buffer. [Raster previews](ref:hub/apps/native/Sources/FilesPicture.swift#FilesPicture)
decode the checked bytes directly.
The [window](ref:hub/apps/native/Sources/SourceEditors.swift#SourceEditors) keeps a
[file browser and its open documents](ref:hub/apps/native/Sources/FilesModel.swift#WorkerFiles)
per visited worker directory. The board’s checkout identifies the worker’s directories across
repos. Local [file access](ref:hub/apps/native/Sources/FilesDisk.swift#FilesDisk) stays within
the selected root, refuses symlinks below it and checks for another writer’s edits before saving.
The visible document checks for changes on disk and offers an explicit reload.
Unsaved text stays in memory as the user moves between workers. Closing a window or quitting
asks about its unsaved documents, including those in hidden views.

Both panes stay mounted while a global renderer from `/renderers` fills the workspace. WebKit loads
that renderer or a [worker panel host](ref:hub/apps/native/panel.html) on demand. A pane reuses the
host for its current worker, keeping visited views and up to four recent files mounted. It releases
closed files and views opened on the other side. The host uses the page’s view selection for shown
subjects. An extension can supply global renderers, worker panels and file views through its manifest.

The [native dock](ref:hub/apps/native/Sources/Dock.swift#NativeDock) switches between Workers, global
renderers and open browser tabs. When Dock is installed, its settings supply renderer order, hidden
marks and pinned tabs. Pin and unpin use the checked [[config-writes]] routes. Without Dock, pins
last for the window. A [native toolbar](ref:hub/apps/native/Sources/BrowserPane.swift#BrowserBar)
controls each WebKit tab. Its [address and actions](ref:hub/apps/native/Sources/BrowserPane.swift#BrowserHeader)
share the title bar’s safe area so a live resize can shrink the address and keep the controls visible.
Both apps use the same [browser](ref:hub/apps/macos/Sources/Browser.swift#Browser)
code. Only Tower.app runs the [browser socket](ref:hub/apps/macos/Sources/BrowserSocket.swift#BrowserSocket)
that instruments tabs and keeps them running at full speed off screen for workers.
In the native preview, ⌘-click sends a web link to the Mac’s default browser and leaves the
current tab in place. The terminal uses SwiftTerm’s link policy. Web views use the click modifiers
WebKit supplies with the navigation, including for links inside frames and new windows.
When the runtime requests mouse reports, the terminal holds a primary press until a drag or
release. It drops the report if SwiftTerm opens a link, and a ⌘-click leaves the PTY size alone.
The dock shows a tab’s current title, site and shortcut on hover. Its [icons](ref:hub/apps/native/Sources/TabIcons.swift#TabIcons)
come from the open page in an isolated WebKit content world. A bounded window cache can supply a
previously visited pin. Unopened pins cause no requests.

On macOS 15.4 and later each native window has its own [WebExtension controller](ref:hub/apps/native/Sources/WebExtensions.swift#WebExtensions).
Only browser tabs receive it. The [browser settings](ref:hub/apps/native/Sources/BrowserExtensionSettings.swift#BrowserExtensionSettings)
review a folder, ZIP or signed CRX3 before loading it. On a [Chrome Web Store listing](ref:hub/apps/native/Sources/ChromeListing.swift#ChromeListing)
the toolbar offers to fetch the package for that ID. A user-initiated CRX download in the active tab
can open the same review. The [CRX reader](ref:hub/apps/native/Sources/ChromePackage.swift#ChromePackage)
verifies the payload and the developer key against the signed extension ID. A store request also
requires the store’s signature and the listing’s ID. WebKit receives the verified ZIP and uses the
extension ID for messaging. API permissions and explicit site grants last for the window.
A toolbar action can present a WebKit popup. The extension’s own options page opens in a sheet
from its manager or through `runtime.openOptionsPage`. Only the extension’s WebKit configuration
loads that page. Tower extensions continue to use their own manifests and the board.
