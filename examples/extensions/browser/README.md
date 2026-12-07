# Browser (spike)

Tower.app's browser tabs, driven from the tower. The tabs live in the Mac app (`apps/macos/Sources/Browser.swift`):
WebKit windows in one native tab group, each on a profile's persistent data store, so logins last across launches, and
sending Safari's user agent. Links that leave the tower open there; ⌘T opens a tab, ⌘L the address, ⌘2 the browser.

The app serves `browser.sock` in the system root (`BrowserSocket.swift`); this extension turns each request into a verb
or read, so every renderer and worker reaches the same tabs:

```
tower x browser tabs
tower x browser open <url> [--profile <name>] [--background]
tower x browser text --id <tab>
tower x browser shot <tab> <file.png>
tower x browser focus <tab>
tower x browser close <tab>
```

Workers drive pages through it (`driver.ts`, run in the tab by the socket's `eval`, in a world of its own the page's
scripts can't see). A worker's `open` is held for it and drawn in its tab row, where the user watches it work:

```
tower x browser snapshot --id <tab>            what to act on, each with a ref: [e12] button "Sign in"
tower x browser click <tab> <ref>
tower x browser type <tab> <ref> [--submit] [--append] <<<'text'
tower x browser select <tab> <ref> <option>
tower x browser press <tab> <key> [--shift]
tower x browser scroll <tab> [--ref <ref>] [--pages <n>]
tower x browser navigate <tab> <url>   ·   go <tab> back|forward|reload|stop
tower x browser wait <tab> [--text <words>] [--ms <n>]
tower x browser eval <tab> <<'JS' … return x … JS
tower x browser console --id <tab>             what its pages said to the console and threw uncaught
```

The snapshot reaches into open shadow roots and frames of the page's origin; a frame of another origin is named,
not entered. Elements behind a modal dialog are marked `inert`. A navigation that fails is refused, saying why and
where the tab stayed.

Each action waits for a page it sets loading and says where the tab is now. A tab no box holds lays its page out at
1280×800 and keeps running off screen. WebKit gives an app no automation protocol, so clicks and keys are events made
in the page (`isTrusted` false) and a key's default is done by hand: a site that refuses scripted input needs the
user's hand. File uploads, downloads and frames of another origin aren't reached yet.

Turn it on with `extensions.browser.path` pointing at this folder. Without Tower.app open, each call is refused
`unavailable`.

Not yet: tab events in a stream, pinned tabs in a collection, profiles per floor, the tabs on the board.
