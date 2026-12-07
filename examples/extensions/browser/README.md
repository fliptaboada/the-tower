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

Turn it on with `extensions.browser.path` pointing at this folder. Without Tower.app open, each call is refused
`unavailable`.

Not yet: tab events in a stream, pinned tabs in a collection, profiles per floor, the tabs on the board.
