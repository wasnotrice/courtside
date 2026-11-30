# PWA limits on iOS and Android, and what Tauri fixes

Checked 2026-11-30, against Safari 27.2 / iOS 27.2 as current. The question: which
limits of a home-screen web app threaten Courtside, and is phase 3's Tauri app
([`games-plan.md`](../games-plan.md), "Phase 3") worth it for them?

## Summary

- **Storage in a home-screen app is safe from the 7-day deletion,** which counts days
  of use of the app itself. What can still delete it: the coach removing the icon,
  and eviction under low storage if WebKit didn't grant `persist()`. Courtside
  already asks for it at startup and shows the result on the Sync screen.
- **Courtside had no web app manifest** when this was written; it has one now
  (`web/static/manifest.webmanifest`, `display: standalone`, `id: "/"`). Without one,
  before iOS 26 "Add to Home Screen" made a bookmark that opens in Safari, where the
  7-day deletion applies. On iOS 26 and later it opens as a web app unless the user
  turns off "Open as Web App".
- **Keeping the screen awake works in home-screen apps from iOS 18.4.** It was broken
  there from 16.4 to 18.3. WebKit grants it only after a tap.
- **Nothing runs in the background on iOS:** no Background Sync, Background Fetch or
  Periodic Sync. Sync happens only while the app is open. That's fine for Courtside,
  which keeps the queue until the next foreground sync.
- **Bottom line:** on iOS 26 or later, with the app opened from the home screen and
  persistence granted, the PWA covers Courtside's three real risks: data loss,
  the screen sleeping and sync. Tauri doesn't make sync better. Its real gains are
  storage that doesn't depend on Safari's rules or a home-screen icon, a reliable
  native keep-awake, an App Store install instead of Share → Add to Home Screen, and
  opening the app from links. Tauri also brings a cost: signing, review, and
  storage under pressure that is still undocumented. Hold phase 3 until the
  pilot shows a real loss, or until onboarding beyond a few people is the problem.

## Storage eviction

- **The 7-day cap.** Since iOS 13.4, Safari deletes "all of a website's
  script-writable storage after seven days of Safari use without user interaction on
  the site". That covers IndexedDB, service worker registrations and caches.
  Home-screen web apps "have their own counter of days of use", and WebKit does "not
  expect the first-party in such a web application to have its website data
  deleted" ([WebKit, 2020](https://webkit.org/blog/10218/full-third-party-cookie-blocking-and-more/)).
  "Interaction" means a click or tap ([MDN](https://developer.mozilla.org/en-US/docs/Web/API/Storage_API/Storage_quotas_and_eviction_criteria)).
  WebKit doesn't define it more exactly than that.
- **Quotas (Safari 17 / iOS 17 and later).** In a browser app, one origin can use up
  to 60% of the disk and all origins together up to 80%. Other apps that show web
  content get 15% and 20%. A home-screen web app gets the browser's quotas
  ([WebKit storage policy, 2023](https://webkit.org/blog/14403/updates-to-storage-policy/)).
- **Eviction.** Origins are deleted least-recently-used first, "when exceeding the
  overall quota, when the system is under storage pressure", or after no interaction
  "for some time". Origins with an open page, or in persistent mode, are skipped
  (same source).
- **`persist()` / `persisted()`.** These shipped in Safari 15.2
  ([MDN BCD](https://github.com/mdn/browser-compat-data/blob/main/api/StorageManager.json)).
  Safari doesn't prompt. It grants "based on heuristics like whether the website is
  opened as a Home Screen Web App" ([WebKit, 2023](https://webkit.org/blog/14403/updates-to-storage-policy/)).
  The heuristics aren't published. Courtside calls `persisted() || persist()` at
  startup (`web/src/lib/sync/index.svelte.ts`).
- **Low storage.** No web API warns before eviction. A write over quota fails with
  `QuotaExceededError`. Whether iOS evicts a non-persistent web app's data before it
  shows its own "storage almost full" alert is unconfirmed.
- **Android.** Chrome gives an origin up to 60% of the disk. Under storage pressure it
  evicts non-persistent origins least-recently-used first
  ([MDN](https://developer.mozilla.org/en-US/docs/Web/API/Storage_API/Storage_quotas_and_eviction_criteria)).
  Chrome grants `persist()` without a prompt to sites that are installed, bookmarked,
  have notification permission or get high engagement. Persisted data is deleted
  "only if the user chooses to remove it" ([web.dev](https://web.dev/articles/persistent-storage)).
  Chrome has no 7-day rule.

## Isolation and lifecycle

- **Home-screen apps don't share storage with Safari.** WebKit calls this "by design":
  they are "isolated entities without shared state with the browser"
  ([WebKit bug 181849](https://bugs.webkit.org/show_bug.cgi?id=181849)). Since iOS
  17.2, cookies are copied into the app when it's added, but "no other kind of
  local storage is copied over" ([Safari 17.2](https://webkit.org/blog/14787/webkit-features-in-safari-17-2/)).
  Courtside's token lives in IndexedDB, so each install signs in again.
- **Removing from the Home Screen deletes the app's data.** Re-adding it starts empty.
  This is anecdotal: developer reports and
  the pilot's own experience, with no Apple statement found.
- **Clearing Safari's website data, and iOS updates:** whether either touches
  home-screen app data is unconfirmed.
- **Manifest or start URL changes:** iOS 16.4 added the manifest `id` to tell
  installs apart ([Safari 16.4](https://webkit.org/blog/13966/webkit-features-in-safari-16-4/)).
  Whether iOS re-reads a changed manifest for an existing icon is unconfirmed;
  reports say it doesn't (anecdotal). Icons added before Courtside had a manifest
  keep working; whether iOS gives them its `id` is likewise unconfirmed.
- **Android:** an installed app shares Chrome's profile and storage. Clearing
  Chrome's site data clears the app too. Chrome rebuilds the WebAPK when the
  manifest changes ([web.dev](https://web.dev/articles/webapks)).

## Screen Wake Lock

- Safari 16.4 shipped it. Until iOS 18.4 it did "not work in standalone Home Screen
  Web Apps" ([MDN BCD](https://github.com/mdn/browser-compat-data/blob/main/api/WakeLock.json);
  [WebKit bug 254545](https://bugs.webkit.org/show_bug.cgi?id=254545)). It has worked
  there since iOS 18.4 ([Safari 18.4](https://webkit.org/blog/16574/webkit-features-in-safari-18-4/)).
  A December 2025 report of a regression in 26.1 was retracted (same bug).
- **It needs a tap.** WebKit grants it only with transient activation, or when the page
  was granted it before. Otherwise it rejects with "Permission was denied"
  ([WebKit source](https://github.com/WebKit/WebKit/blob/main/Source/WebCore/Modules/screen-wake-lock/WakeLock.cpp)).
  That matches the spike's refusal at launch. Courtside requests it when the entry and
  live screens mount and again on `visibilitychange`. The lock is released whenever
  the page is hidden.
- Chrome on Android has had it since Chrome 84 (MDN BCD above).

## Background

- **iOS has none of it.** Background Sync ([MDN BCD](https://github.com/mdn/browser-compat-data/blob/main/api/SyncManager.json)),
  Background Fetch ([MDN BCD](https://github.com/mdn/browser-compat-data/blob/main/api/BackgroundFetchManager.json))
  and Periodic Background Sync are all unsupported in Safari.
- **Android Chrome has all three.** Periodic Sync needs the app installed, some
  engagement, and a known network
  ([Chrome docs](https://developer.chrome.com/docs/capabilities/periodic-background-sync)).
- **Suspension.** When a home-screen app is backgrounded or the screen locks, iOS
  suspends it and the websocket, timers and in-flight fetches stop. How quickly
  this happens isn't documented; reports say within seconds (anecdotal). Courtside
  already resyncs on `visibilitychange` (`web/src/lib/sync/engine.ts`).

## Push notifications

Home-screen web apps on iOS 16.4 and later can receive pushes. This needs a manifest
with `display` set to `standalone` or `fullscreen`, a permission request made from a
tap, and the server allowing `*.push.apple.com`. No developer account is needed
([WebKit, 2023](https://webkit.org/blog/13878/web-push-for-web-apps-on-ios-and-ipados/)).
Every push must show a notification (`userVisibleOnly`): silent pushes get the
subscription revoked ([WebKit, 2022](https://webkit.org/blog/12945/meet-web-push/)).
Declarative Web Push came in iOS 18.4 ([Safari 18.4](https://webkit.org/blog/16574/webkit-features-in-safari-18-4/)).

## Install and onboarding

- **No install prompt on iOS.** The user goes through Share → Add to Home Screen.
- **iOS 26:** "every website added to the Home Screen opens as a web app" by default,
  even without a manifest. The user can turn off "Open as Web App"
  ([Safari 26.0](https://webkit.org/blog/17333/webkit-features-in-safari-26-0/)).
  Before that, a site needed a manifest `display` value or the meta tag
  ([WebKit, WWDC25](https://webkit.org/?p=16993)). Without either, the icon opened Safari.
- **EU:** iOS 17.4 betas removed home-screen web apps in the EU under the DMA. Apple
  reversed this on 2024-03-01 ([MacRumors](https://www.macrumors.com/2024/03/01/apple-walks-back-decision-to-disable-eu-web-apps/),
  a secondary source; Apple's own notice is no longer on its
  [DMA page](https://developer.apple.com/support/dma-and-apps-in-the-eu/)).
- **Detection:** `navigator.standalone` (Apple-only) or `display-mode`. MDN marks
  `display-mode: standalone` as partial on iOS: an app installed as `standalone`
  matches `fullscreen` ([MDN BCD](https://github.com/mdn/browser-compat-data/blob/main/css/at-rules/media.json),
  WebKit bug 264218). So check both.
- **Android:** Chrome's install criteria need a manifest with a name, 192 and 512 px
  icons, `start_url` and `display` ([web.dev](https://web.dev/articles/install-criteria)).
- Safari 27.0 through 27.2 changed none of the above (their release notes checked).

## Display

Courtside already sets `viewport-fit=cover` and pads with `env(safe-area-inset-*)`
(`web/src/app.html`, `web/src/app.css`). The status bar style
(`apple-mobile-web-app-status-bar-style`) isn't set, so iOS draws the default.
Safari 27.1 doesn't draw content behind the controls on iPhone Duo's outer display
([Safari 27.1](https://webkit.org/blog/18486/webkit-features-for-safari-27-1/)).

## Other gaps

- **Vibration:** unsupported on iOS. On Android it needs a tap
  ([MDN BCD](https://github.com/mdn/browser-compat-data/blob/main/api/Navigator.json)).
- **Keyboard:** iOS has no VirtualKeyboard API, so the app can't control how the
  keyboard covers the page (same source).
- **File export:** the Web Share API has been in Safari since 12.1 (same source).
- **Links from email:** on iOS they open in the browser, not the home-screen app
  (anecdotal; no Apple statement). That's why sign-in codes are typed. On Android,
  an installed WebAPK captures links in its scope ([web.dev](https://web.dev/articles/webapks)).

## What Tauri on iOS changes

- **Storage.** The app's origin is `tauri://localhost` and its data lives in the
  app's container. The 7-day deletion keys on "days of Safari use", and a Tauri app
  isn't Safari. Even so, ITP is on by default in every `WKWebView` app since iOS 14
  ([WebKit](https://webkit.org/blog/10882/app-bound-domains/)). Whether ITP's storage
  deletion ever applies to a custom-scheme origin is unconfirmed. In practice the
  user interacts with it at every use.
- **Uninstall:** deleting the app removes its container (standard iOS behavior). A
  stray icon tap can't delete it the way "Remove from Home Screen" can.
- **Storage pressure.** A non-browser WebKit app gets the smaller quotas (15% / 20%).
  The 2023 policy's eviction under pressure is stated for "WebKit apps" in general,
  and the spike found `persist()` returning false. So IndexedDB in Tauri can, on
  paper, be evicted. Apple documents neither where `WKWebView` stores IndexedDB
  ([Apple forums](https://developer.apple.com/forums/thread/705784)) nor whether
  iOS purges it. The plan's optional SQLite store in the app's own files removes
  the question.
- **Keep awake:** set `UIApplication.isIdleTimerDisabled` from a small plugin, or
  use the community `tauri-plugin-keep-screen-on`
  ([Tauri plugins](https://v2.tauri.app/plugin/)). This doesn't depend on a tap.
- **Not fixed:** background suspension (that needs native `BGTaskScheduler` work), sync
  while closed, and remote push. Tauri's notification plugin documents only local
  notifications ([Tauri](https://v2.tauri.app/plugin/notification/)), so remote
  push means native APNs work.
- **Gains:** an App Store install, universal links through the deep-link plugin (so
  codes could become links), and vibration through the haptics plugin.
- **Costs:** signing, App Review, and builds that the sandbox can't make.

## Table

| Limitation | iOS home-screen PWA | Android installed PWA | Tauri iOS | Severity for Courtside |
|---|---|---|---|---|
| 7-day storage deletion | Exempt when opened from the icon; applies in Safari, and to pre-iOS-26 bookmarks | None | Not Safari; ITP on, but applicability unconfirmed | High if a phone uses a Safari tab |
| Eviction under low storage | Unless persisted; grant is heuristic | Unless persisted; installed helps | Possible on paper; undocumented | Medium |
| Data deleted by user action | Removing the icon (anecdotal) | Clearing Chrome site data | Uninstalling the app | High: easy to do by accident on iOS |
| Screen wake lock | iOS 18.4+, needs a tap | Chrome 84+ | Native idle timer | High below 18.4, low after |
| Background sync | None | Background Sync, Periodic Sync | None without native work | Low: sync is foreground |
| Push | iOS 16.4+, needs manifest and a tap | Yes | Native APNs | Not needed now |
| Install | Share menu; web app by default on iOS 26+ | Install prompt (needs a manifest) | App Store | Medium: onboarding |
| Links into the app | Open in Safari | Captured in scope | Universal links | Low: codes are typed |
| Vibration | None | Yes | Haptics plugin | Low |

## Open questions / not confirmed

- Whether "Remove from Home Screen", clearing Safari's data, or an iOS update deletes
  home-screen app data. Only anecdotal sources were found. Test on a pilot phone.
- Whether WebKit grants `persist()` on the pilot phones. Check the Sync screen's
  Storage line on each one. Eric's phone (iOS 27 beta, home-screen app, 2026-11-30):
  granted ("Kept even when the device is low on space"). The coach's and scorer's
  phones aren't checked yet.
- Which iOS version the pilot phones run. Below iOS 26 without a manifest, the icon
  opens Safari. Below 18.4, wake lock fails. Eric's phone: iOS 27 beta.
- Whether WKWebView storage in a Tauri app can be evicted or purged under storage
  pressure, and whether ITP's deletion applies to `tauri://localhost`.
- Whether Wake Lock works in WKWebView after a tap (the spike only tried it at launch).
- How fast iOS suspends a backgrounded web app.
