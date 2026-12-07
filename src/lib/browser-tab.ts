/** The library's `/lib/browser-tab.js` (spike): a tab of Tower.app's browser in a renderer's box, its toolbar in the tower's look. */
export {
  browserBridge,
  browserTabs,
  BROWSER_TAB_CSS,
  claimTab,
  mountBrowserTab,
  tabName,
} from '../shared/browser-tab.ts'
export type {
  BrowserBridge,
  BrowserNews,
  BrowserTabHandle,
  TabSource,
  WebTab,
} from '../shared/browser-tab.ts'
