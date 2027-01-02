# Performance log

Measured with `scripts/bench.sh` on the owner's Mac mini (Apple Silicon, 8 GB),
debug build, local bench pages (no network). Footprint = sum of
`phys_footprint` of the app and every WebKit helper it started (WebContent,
Networking, GPU). Median of 3 runs. `startupMs` = process start →
`applicationDidFinishLaunching` done; `firstLoadMs` = process start → first
tab finished loading. Other jobs were running on the machine (swap ~6 GB), so
compare trends, not single numbers.

Newest first. A change regresses if 1-tab or 5-tab footprint grows > 5% or
startup grows > 20% without a reason written here.

| Date | Change | 1 tab MB | 5 tabs MB | 5 tabs, 4 suspended MB | startupMs | firstLoadMs (1 tab) |
|---|---|---|---|---|---|---|
| 2027-01-02 | Undo while hiding items, and Hide Distracting Items in the page menu: work only while picking (a style read per pick, a small compile per undo) or when a page-background menu opens; nothing at launch or on the load path. Against #149 (93.5 / 218.1 MB, 280 ms), flat (+1%, within drift) | 94.7 | 220.0 | — | 287 | 578 |
| 2027-01-02 | View ▸ Hide Distracting Items: one more compiled rule list per web view only when something is hidden (a few rules; none by default), one store call at launch, one dictionary touch per commit. Against #148 (93.8 / 219.1 MB, 280 ms), flat | 93.5 | 218.1 | — | 280 | 771 |
| 2027-01-02 | Link bubble names a pinned tab's new tab: one KVC frame lookup and one host compare per hovered link; nothing at launch or on the load path. Against #146 (94.9 / 220.9 MB, 272 ms), flat | 93.8 | 219.1 | — | 280 | 518 |
| 2027-01-02 | Link status bubble in Reader: Reader's web view forwards WebKit's hover callback; nothing at launch or on the load path. Against #145 (94.3 / 220.2 MB, 279 ms), flat | 94.9 | 220.9 | — | 272 | 591 |
| 2027-01-02 | ⌃Return adds www. and .com to a bare name: one string check per ⌃Return in the bar; nothing at launch or on the load path. Against #144 (94.1 / 220.7 MB, 284 ms), flat | 94.3 | 220.2 | — | 279 | 537 |
| 2027-01-02 | Paste and Go / Go to titles name a lookalike site: one local Lookalike check when such a menu opens; nothing at launch or on the load path. Against #143 (93.9 / 219.1 MB, 280 ms), flat | 94.1 | 220.7 | — | 284 | 512 |
| 2027-01-02 | Search the selection (Search DuckDuckGo for “…” in place of the system's Search With Google): work only when a menu with selected text opens (one isolated-world read); nothing at launch or on the load path. Against #142 (93.8 / 220.2 MB, 269 ms), flat | 93.9 | 219.1 | — | 280 | 516 |
| 2027-01-02 | View ▸ Hide / Show Status Bar (⌘/): one menu item; one cached Bool checked per hover; nothing at launch or on the load path. Against #141 this session (95.1 / 219.5 MB, 270 ms), flat | 93.8 | 220.2 | — | 269 | 497 |
| 2027-01-02 | Return with ⌘/⇧/⌥ in the address bar opens a new tab or window (one flags read per Return key press in the bar; nothing at launch or on the load path). Against main (#140) measured this session: 94.3 / 219.3 MB, 274 ms, so flat | 95.1 | 219.5 | — | 270 | 516 |
| 2027-01-02 | Paste and Go / Paste and Search in the address bar menu (the address bar's own field editor; one clipboard read and clean only when its menu opens; nothing at launch or on the load path). A/B back to back against main (#139): main 93.7 / 219.6 MB, 281 ms; this 94.3 / 219.3 MB, 274 ms, so flat. A first branch run under load read 93.9 / 226.3 MB (5-tab runs spread 218.6–230.5) | 94.3 | 219.3 | — | 274 | 560 |
| 2027-01-02 | The status bubble shows a shortened address whole after a 1.5 s rest (one timer per new hovered link; nothing at launch or on the load path). A/B back to back against main (#138): main 93.7 / 220.6 MB, 278 ms; this 93.6 / 219.8 MB, 276 ms, so flat. A first branch run read 99.1 / 226.7 MB and 491 ms under machine load; the A/B right after showed it was drift | 93.6 | 219.8 | — | 276 | 550 |
| 2027-01-02 | Link text that names another site is warned in the status bubble (one trimmed label of at most 201 characters, a host parse and two registrable-domain cuts per new hovered link; nothing at launch or on the load path). Against main (#137) in the same session: 93.6 / 218.5 MB, so flat | 93.6 | 218.5 | — | 276 | 570 |
| 2027-01-02 | Link status bubble (the UI-delegate hover SPI `_webView:mouseDidMoveOverElement:withFlags:userInfo:`; a string build and one view layout per hover; nothing at launch or on the load path). A/B back to back against main (#136): main 93.6 / 218.5 MB, startup 280 ms; this 94.3 / 220.0 then 94.1 / 219.4 MB (5 runs), 289 ms, so flat (+0.4%). Unlike #135's autoplay delegate method, having this one costs nothing per tab | 94.1 | 219.4 | — | 289 | 524 |
| 2027-01-02 | Settings ▸ General ▸ Auto-Play default (one defaults read per main-frame navigation decision). Against main (#134) in the same session: 94.5 / 220.5 MB, so flat. Not merged this run: the Auto-Play button fed by WebKit's `_webView:handleAutoplayEvent:withFlags:` (PR #135, closed). Just implementing that delegate method read 230.8 MB at 5 tabs against 220.5 on main and 219.1 with the method disconnected, about +2 MB per tab on pages without media | 95.5 | 220.8 | — | 502 (5-tab runs: 325) | 1018 |
| 2027-01-02 | Auto-Play (one configuration flag per web view; one dictionary lookup and one SPI set per main-frame navigation decision; nothing at launch). A/B back to back against main (#133): main 93.6 / 220.0 MB, startup 343 ms (5-tab runs: 285); this 93.6 / 218.0 MB, 283 ms (5-tab runs: 280), so flat. The bench pages play no media, so this measures the code path, not stopped media | 93.6 | 218.0 | — | 283 | 575 |
| 2027-01-02 | Several files dropped on the tab bar each open (one pasteboard read and a filter per drop; nothing at launch or on the load path). Against #132: −4.2 / −4.6 MB, startup +29 ms (machine drift, within the 20% rule), so flat | 90.0 | 214.9 | — | 307 | 537 |
| 2027-01-02 | #anchor links in local files (one string compare per main-frame policy decision for a file: URL, one nil check per load start; nothing at launch or on the web load path). Against #131: +0.2 / +0.3 MB, startup +1 ms, so flat | 94.2 | 219.5 | — | 278 | 506 |
| 2027-01-02 | Drop a link or file on the tabs to open it in a new tab there (two views registered for drags; work only while something is dragged over the tabs). Against #130: −0.7 / +0.7 MB, startup −3 ms, so flat | 94.0 | 219.2 | — | 277 | 565 |
| 2027-01-02 | Drop a file or link on the page to open it (a WKWebView subclass that notes a drop; one nil check per main-frame policy decision; the unsent-input probe only after a drop). Against #129: +0.6 / −1.1 MB, startup +2 ms, so flat | 94.7 | 218.5 | — | 280 | 525 |
| 2027-01-02 | File ▸ Open File… (⌘O): one menu item; one extension check per main-frame policy decision; nothing at launch or on the web load path. Against #128: +0.7 / −0.4 MB, startup +4 ms, so flat | 94.1 | 219.6 | — | 278 | 554 |
| 2027-01-02 | The share menu gets its own link preview (title, globe icon) instead of the system fetching the page: one title clean per Share press, nothing at launch or on the load path. Against #125: −1.2 / +2.0 MB, startup +6 ms, so flat. Network: opening the share menu now sends 0 requests to the site (was 4: the page, two apple-touch-icons, favicon.ico) | 93.4 | 220.0 | — | 274 | 550 |
| 2027-01-01 | File ▸ Share… and the share button (one more toolbar button; a URL clean per toolbar sync, nothing on the page-load path). Against #124: +0.4 / −0.3 MB, startup −15 ms (within the spread), so flat | 94.6 | 218.0 | — | 268 | 496 |
| 2027-01-01 | File ▸ Save As… (⌘S), Web Archive or Page Source (one menu item; the page is read only when ⌘S is pressed; nothing on the page-load path). Against #123: +0.7 / −0.4 MB, startup +11 ms (within the run-to-run spread), so flat | 94.2 | 218.3 | — | 283 | 512 |
| 2027-01-01 | Allow This Time for camera, microphone and location (two empty sets per tab, reset per commit; one more set lookup per permission request; nothing on the page-load path). Against #122: −0.1 / −1.8 MB, startup +2 ms, so flat | 93.5 | 218.7 | — | 272 | 497 |
| 2027-01-01 | Back/Forward's user mark names its entry (one URL kept per Back/Forward press, one string compare in the next policy decision). Measured after the e2e suites; against #121 −0.8 / +2.7 MB, startup −8 ms, so flat | 93.6 | 220.5 | — | 270 | 535 |
| 2027-01-01 | The tab's permission question budget is refilled only by the user's own navigation (one Bool bound to each main-frame navigation, one compare per commit). Against main (#120) measured earlier this session: 94.4 → 94.4 / 219.2 → 217.8 MB, startup 381 → 278 ms (spread), so flat. A read of 98.6 / 228.4 right after the e2e suites was machine drift (main read 94.4 before them) | 94.4 | 217.8 | — | 278 | 564 |
| 2027-01-01 | Background camera/mic/location requests wait for their tab instead of being refused (a dictionary per tab, checked on tab switch and when a sheet ends; nothing on the load path). Measured after the e2e suites: against #119 +0.3 / +1.0 MB, startup −2 ms, so flat | 94.3 | 219.4 | — | 276 | 501 |
| 2027-01-01 | Location for pages (one UI-delegate SPI answered only when a page asks; nothing at launch or on the load path). Against #118: +0.8 / +0.4 MB, startup +7 ms, so flat | 94.0 | 218.4 | — | 278 | 502 |
| 2027-01-01 | Questions from a full-screen page leave full screen first (camera/mic, file chooser, print(), download; a few checks only when a page asks, nothing at launch or on the load path). Against #117: +0.2 / −0.4 MB, startup −11 ms, so flat | 93.2 | 218.0 | — | 271 | 549 |
| 2027-01-01 | Picture in Picture (one preference SPI set per web view; a native flag read per sleep check; the menu's scripts run only when chosen; nothing on the load path). First run right after building: 93.0 / 218.4 MB, startup 282 ms. After the e2e suites the machine was loaded, so A/B back to back against main (#116): main 97.8 / 220.7 MB, startup 503 ms, first load 962; this 94.9 / 219.1 MB, startup 419 ms, first load 841. Flat | 93.0 | 218.4 | — | 282 | 512 |
| 2027-01-01 | Allow Web Inspector (one defaults read and one `isInspectable` set per web view made; nothing on the load path; off by default) | 94.7 | 219.1 | — | 279 | 562 |
| 2027-01-01 | Full screen notice comes back at the top edge (a 0.25 s timer only while a page is full screen; none in the bench) | 94.6 | 220.3 | — | 303 | 561 |
| 2027-01-01 | Full screen video (`isElementFullscreenEnabled` on, one more KVO observation per web view, a notice panel only while a page is full screen; nothing on the load path). The machine was loaded: A/B against main (#113) in the same session: 96.9 / 230.5 MB, 452 ms startup, 876 ms first load. | 96.0 | 221.9 | — | 379 | 773 |
| 2027-01-01 | Group chip from the keyboard, VoiceOver's count of shown tabs (nothing at launch or per page; one pass over `hiddenTabs()` per announced move). The machine was swapping (single runs read 95–100 MB and 0.3–1.8 s startup). Back-to-back A/B against #112: main 94.5 / 225.4 MB, startup 628 ms; this branch 95.1 / 225.8 MB, 465 ms, so flat | 95.1 | 225.8 | n/a | 465 (5-tab runs: 314) | 935 |
| 2027-01-01 | New Tab in Group in the chip's menu (nothing at launch or on the load path). The machine was loaded (startup ~400+ ms for both): A/B against #111 in the same session read 95.7 / 223.3 MB, startup 467 ms; this branch 96.0 / 221.9 MB, 427 ms (second of two runs), so flat | 96.0 | 221.9 | n/a | 427 (5-tab runs: 392) | 843 |
| 2027-01-01 | Tabs a page opens join the opener's group (`TabGroups.groupForOpened`: two neighbour checks per new tab, nothing on the load path). Against #110: +0.1 / +1.4 MB, startup −3 ms, so flat | 95.0 | 220.3 | n/a | 273 (5-tab runs: 262) | 518 |
| 2027-01-01 | Search Tabs matches tab groups (one more folded string per tab, folded when the list opens; one more word check per grouped tab per keystroke). 1,000 tabs, each with a group (half of them 300-character matching names): 6.46 ms per keystroke in the parallel test run (`TabSearchGroupTests.fastWithGroupsOnEveryTab`, budget 25 ms). Without groups: 7.28 ms, against 7.20 before. Against #109: −0.2 / +0.2 MB, startup −6 ms (5-tab runs: +4 ms), so flat | 94.9 | 218.9 | n/a | 276 (5-tab runs: 281) | 506 |
| 2027-01-01 | Move Group to New Window and Merge All Windows keep groups (one dictionary of new group ids per merged window; nothing at launch, in the bench or per render). Against #108: −0.1 / −3.2 MB, startup +6 ms (5-tab runs: −6 ms), within noise, so flat | 95.1 | 218.7 | n/a | 282 (5-tab runs: 277) | 513 |
| 2027-01-01 | Tab groups survive reopen (a group reference and a batch id per closed tab, memory only; one placement pass when a closed tab comes back; nothing at launch or in the bench). Against #106: +0.1 / +1.5 MB, startup −33 ms (5-tab runs: −12 ms), within noise, so flat | 95.2 | 221.9 | n/a | 276 (5-tab runs: 283) | 502 |
| 2027-01-01 | Collapse a tab group from its chip (a flag per group; hidden tab buttons stay in the strip, hidden; one pass over the tabs per render and per ⌃Tab/close; nothing at launch or in the bench). The machine was loaded (first load ~2× the last rows), so A/B against main in the same session: main 95.5 / 219.8 MB, startup 296 ms; this 95.1 / 220.4 MB, startup 309 ms (5-tab runs: 295 vs 294). Flat | 95.1 | 220.4 | n/a | 309 (5-tab runs: 295) | 561 |
| 2026-12-31 | Tab groups (a dictionary per window and one optional id per tab; the rules run once per render over the tab list; a chip view per group, none at launch or in the bench). Against #104: +0.9 / +0.8 MB, startup −3 ms (5-tab runs: +9 ms), within noise, so flat | 80.6 | 206.1 | n/a | 264 (5-tab runs: 281) | 440 |
| 2026-12-31 | The vertical tab column's top and bottom fade where rows are hidden; a row brought into view keeps a 24 pt margin (the strip's fade, shared: a layer mask only while the column overflows, none with tabs at the top or with 1 or 5 rows). Against #103: +0.4 / +0.6 MB, startup +2 ms, so flat | 79.7 | 205.3 | n/a | 267 (5-tab runs: 272) | 446 |
| 2026-12-31 | Dragging a tab into another window scrolls that window's strip near its ends; the insertion bar stays drawn at a cut edge (work only during a drag over another window; nothing at launch or on the load path). Against #102: −0.4 / −0.4 MB, startup −2 ms, so flat | 79.3 | 204.7 | n/a | 265 (5-tab runs: 265) | 442 |
| 2026-12-31 | Tab strip ends fade where tabs are hidden (#102; row added in #103). A layer mask only while the strip overflows (none at 1 or 5 tabs, so nothing measured here changes); keyboard and VoiceOver reveal only on focus. Against #101: −0.8 / −1.8 MB, startup −26 ms (#101 was measured on a loaded machine), so flat | 79.7 | 205.1 | n/a | 267 (5-tab runs: 266) | 455 |
| 2026-12-31 | Tab strip scrolls past an 80 pt minimum tab width (one scroll view per window; the front tab is scrolled into view only when it changes or moves, with one layout of the tab row; nothing on the load path). A/B with main in the same session: main 80.6 / 207.1 MB, startup 461 (machine loaded); this 80.5 / 206.9 MB, startup 293 (5-tab runs: 285). An earlier run of this branch read 80.0 / 202.5, startup 327. Flat | 80.5 | 206.9 | n/a | 293 (5-tab runs: 285) | 528 |
| 2026-12-31 | Fix: the page's left edge with tabs at the top (one constraint set activated at window creation). **Corrects the four rows below (#95–#98):** in those builds a window opened with its tabs at the top laid the page out 0 pt wide, so the bench rendered nothing and read ~6 MB low ("a quieter machine" was wrong). Against #94, the last good row: −1.3 / −1.2 MB, startup −2 ms, so flat | 78.8 | 204.5 | n/a | 269 (5-tab runs: 269) | 483 |
| 2026-12-31 | Collapse Tab Column (⌃⌘S: off by default; one more defaults read per window, two buttons in the column's foot; collapsed rows are the same buttons with one letter; nothing on the load path). Against #97: −0.3 / −0.1 MB, startup +3 ms, so flat | 73.3 | 200.0 | n/a | 268 (5-tab runs: 265) | 439 |
| 2026-12-31 | Resizable tab column (one more 5 pt view per window and one defaults read at window creation; nothing on the load path). Against #96: −0.9 / 0.0 MB, startup +1 ms, so flat | 73.6 | 200.1 | n/a | 265 (5-tab runs: 274) | 439 |
| 2026-12-31 | Search Tabs tells VoiceOver its count (one count of the rows and one announcement 0.4 s after typing pauses; one rebuild per keystroke instead of two). Against #95: +0.5 / −0.4 MB, startup +2 ms, so flat | 74.5 | 200.1 | n/a | 264 (5-tab runs: 265) | 436 |
| 2026-12-31 | Show Tabs Vertically (off by default; the column is built once per window, hidden; nothing on the load path). Strip tabs now give way to the window (compression 400): before, 30 tabs pushed a window to 5,397 pt wide. Against #94: −6.1 / −5.2 MB, startup −9 ms (a quieter machine; nothing per tab changed), so flat | 74.0 | 200.5 | n/a | 262 (5-tab runs: 265) | 434 |
| 2026-12-31 | VoiceOver hears the History search's count (one count of the listed rows per search change, one announcement 0.4 s after typing pauses; the field's action skips a search already done). A first bench right after the e2e suites read startup 298 ms; a rerun read 271. Against #93: +0.5 / −0.6 MB, startup +2 ms, so flat | 80.1 | 205.7 | n/a | 271 (5-tab runs: 271) | 488 |
| 2026-12-31 | Recently Closed ▸ Reopen All Tabs (one more item when the submenu fills; the tabs it brings back are asleep except the front one). Against #92: 1-tab 81.0 then 79.6 on a rerun (spread), 5 tabs +1.0 MB, startup −19 ms, so flat | 79.6 | 206.3 | n/a | 269 (5-tab runs: 269) | 451 |
| 2026-12-31 | Show All History: ⌘-Return opens behind, Open in New Window (work only when pages are opened from the History window; nothing at launch or on the load path). Against #91: −0.5 / −0.4 MB, startup +17 ms (5-tab runs: 277; nothing on the startup path changed), so flat | 79.1 | 205.3 | n/a | 288 (5-tab runs: 277) | 493 |
| 2026-12-31 | Show All History (⌘Y): nothing until the window opens; then one sort of the kept pages per search keystroke and at most one live rebuild per 0.25 s (a history change now posts a notification; nothing else listens). ⌫ on N pages is one pass and one save. Against main in the same session (79.7 / 205.8 MB, startup 274): −0.1 / −0.1 MB, startup −3 ms, so flat | 79.6 | 205.7 | n/a | 271 (5-tab runs: 273) | 488 |
| 2026-12-31 | History ▸ Recently Closed (filled only when the submenu opens or AppKit asks, ≤ 15 items; nothing at launch or per load). Against main in the same session (79.7 / 205.8 MB, startup 274, first load 511): +0.1 / +0.7 MB, startup +9 ms, first load +25 ms (machine loaded by two other gauntlets), so flat | 79.8 | 206.5 | n/a | 283 (5-tab runs: 282) | 536 |
| 2026-12-31 | ⇧⌘T from Settings or About (menu validation only): flat | 80.1 | 205.5 | n/a | 264 (5-tab runs: 262) | 478 |
| 2026-12-31 | Search Tabs lists closed windows (their tabs ranked with the closed tabs, at most 10 windows; nothing at launch or on the load path): flat | 79.4 | 205.7 | n/a | 262 (5-tab runs: 264) | 477 |
| 2026-12-31 | Reopen Closed Window (a snapshot of the window's tabs when it closes, in memory; nothing at launch or on the load path). A/B against main in the same session: 79.9 / 206.5 MB, startup 265 (5-tab runs: 311): flat | 80.3 | 205.8 | n/a | 288 (5-tab runs: 289) | 535 |
| 2026-12-30 | Reader says when a long page goes past what it reads (one flag, one fixed note; nothing on the load path). The 4,500-paragraph test page opens in Reader within the 3 s budget and stops at hour 3,365. Against #85: +1.0 / −0.2 MB, startup +2 ms: flat | 79.7 | 205.7 | n/a | 269 (5-tab runs: 266) | 487 |
| 2026-12-30 | Reader tables keep empty cells and colspan. Nothing on the load path. When Reader opens, an empty visible cell is now one more block, and each cell gets one span read. Extraction of the test article, now with two tables: 7–13 ms. Against #84: −0.4 / +0.8 MB, startup −1 ms: flat | 78.7 | 205.9 | n/a | 267 (5-tab runs: 271) | 457 |
| 2026-12-30 | Close tabs from Search Tabs, live list. Nothing at launch or on the load path. Each tab strip redraw posts one notification, which nothing observes unless Search Tabs is up. While it is up, a change in a listed window rebuilds the list once per run-loop turn (one pass over the listed tabs, as when it opens). Against #83: −0.2 / −0.3 MB, startup −12 ms: flat | 79.1 | 205.1 | n/a | 268 (5-tab runs: 279) | 495 |
| 2026-12-30 | Switch to Tab in the address bar. Nothing at launch or on the load path. On the first keystroke of an edit, the tabs of this window's scope are folded once, then each keystroke ranks them, as in Search Tabs. A first bench run, right after the e2e suites and with a review agent running, read 216.1 MB at 5 tabs. A rerun read 205.4 MB, which is the known post-e2e drift (see the Reader rows). Load average 5.9 | 79.3 | 205.4 | n/a | 280 (5-tab runs: 304) | 484 |
| 2026-12-30 | Search Tabs (⇧⌘A). Nothing at launch or on the load path: the list view is made the first time ⇧⌘A is pressed. Titles and addresses are folded once when it opens, then each keystroke ranks them: 1,000 tabs in 4.4 ms alone, 7.9 ms during the parallel test run (`TabSearchTests.fastWithManyTabs`, budget 25 ms). One keystroke over 200 tabs with 100,000-character non-ASCII titles and paths takes 5.4 ms, because both are capped at 300 characters (`hostilePathsAndTitlesStayFast`). A first bench run read 328 ms at 1-tab startup; a rerun read 264, so that was noise | 78.7 | 205.5 | n/a | 264 (5-tab runs: 265) | 444 |
| 2026-12-30 | Reader tables. Nothing on the load path; when Reader opens, one pass over runs of cells (linear in the cells). Extraction of the test article (now with a table): 10 ms. Load average 3–4 | 79.6 | 205.3 | n/a | 268 (1-tab runs: 271) | 494 |
| 2026-12-30 | Reader appearance (Aa: theme and font). Nothing on the load path; no second copy of the article (the stored page swaps two root attributes, for the tab on screen only; a background tab gets them when shown); a change on screen is one isolated-world call. Load average 4.6 | 78.8 | 205.5 | n/a | 268 (1-tab runs: 275) | 509 |
| 2026-12-30 | Find in Reader (⌘F searches the article while Reader is up). Nothing on the load path; find.js runs in the reader view only while the bar is open over Reader, and that view already exists then. Load average 2–3 | 78.4 | 205.1 | n/a | 265 (1-tab runs: 280) | 527 |
| 2026-12-30 | Reader closes on a site's pushState to another address (one URL comparison per address change of a tab in Reader; nothing otherwise). Machine calmer than for #77 (load average 8 falling from 18): back at #76's level, so flat | 79.8 | 202.5 | n/a | 265 (5-tab runs: 273) | 754 |
| 2026-12-30 | Reader (⇧⌘R). On the load path: one isolated-world probe per finished main-frame load (Readability's isProbablyReaderable over `p, pre, article`, not timed separately); the reader web view is made the first time Reader opens and emptied when no tab of the window uses it. Machine busy (load average 11, another gauntlet's Chrome at 100% CPU): main (#76) measured in the same session at 80.1 / 214.1 MB, startup 348 ms, first load 1,015 ms; this 80.2 / 216.0 MB, startup 345 ms, first load 931 ms: flat (+0.1 / +0.9%). Extraction on the test article: 10–26 ms | 80.2 | 216.0 | n/a | 345 (5-tab runs: 305) | 931 |
| 2026-12-30 | Switch to new tabs right away (one defaults read per new-tab click; nothing on the load path). Against #75: +0.1 / +0.4 MB, startup −7 ms, first load −7 ms: flat | 79.7 | 202.7 | n/a | 270 (5-tab runs: 267) | 783 |
| 2026-12-30 | Image context menu: Open Image in New Tab / New Window (work only when an image's menu opens or an item is chosen; nothing on the load path). Against #74: 0.0 / −0.1 MB, startup +3 ms, first load −1 ms: flat | 79.6 | 202.3 | n/a | 277 (5-tab runs: 271) | 790 |
| 2026-12-30 | ⌥-click downloads the link (one modifier check per clicked link's decision). A/B with main in the same session: main 79.3 / 202.9 MB, startup 284 ms; this 79.6 / 202.4 MB, startup 274 ms (first 1-tab run cold: 699). Three earlier runs of this branch right after the e2e suites read 211–214 MB at 5 tabs; the same build later read 202.4, so that was machine load, not the change | 79.6 | 202.4 | n/a | 274 (5-tab runs: 261) | 791 |
| 2026-12-30 | Link context menu: New Tab / New Window / ⌥ New Private Window (work only when a link's menu opens or an item is chosen; nothing on the load path). Against #72: −0.2 / −0.2 MB, startup +2 ms, first load +9 ms: flat | 79.6 | 202.3 | n/a | 266 (5-tab runs: 272) | 754 |
| 2026-12-30 | ⌘-click / middle click into a new tab (one modifier check per clicked link's decision; nothing else on the load path). Against #71: −0.4 / −7.5 MB, startup −3 ms, first load −35 ms; against #70: +0.2 / −0.1 MB, so #71's 5-tab 210 MB was the machine's spread | 79.8 | 202.5 | n/a | 264 (5-tab runs: 265) | 745 |
| 2026-12-30 | Copy Link Without Tracking (one hit-test read and one query scan per right-click on a page; on the load path only a parent-domain lookup for `si` sites, when a query is cleaned). Against #70: +0.6 / +7.4 MB (5-tab runs 202.2, 210.0, 213.0: the spread of a busy machine; nothing per tab changed), startup +5 ms, first load +83 ms (first run cold: 1,544), so flat | 80.2 | 210.0 | n/a | 267 (5-tab runs: 280) | 780 |
| 2026-12-30 | Link tracking protection (one scan of the address's query per main-frame decision; a 1 s-capped isolated-world check only when a page's link carries a click ID). Against #69: +0.1 / −0.5 MB, startup −3 ms, first load −3 ms, so flat | 79.6 | 202.6 | n/a | 262 (5-tab runs: 276) | 697 |
| 2026-12-30 | International names in history, suggestions and bookmarks (one Punycode decode and one URL parse per entry with an `xn--` host, at load and record; nothing per keystroke). 10k-entry history: 12.8 ms per keystroke run alone (13.7 earlier in the session, full suite); 10k bookmarks 6.3 ms. Against #68: −0.3 / +0.7 MB, startup −6 ms, first load −93 ms (spread), so flat | 79.5 | 203.1 | n/a | 265 (5-tab runs: 266) | 700 |
| 2026-12-30 | Lookalike bar pushes the page down (one constraint swap while the bar shows; nothing otherwise). Against #67 in the same session: +0.2 / +0.6 MB, startup +5 ms, first load +36 ms (run-to-run spread), so flat | 79.8 | 202.4 | n/a | 271 (5-tab runs: 265) | 793 |
| 2026-12-30 | Lookalike-site bar (one host check against ~75 sites per main-frame commit and tab switch; nothing at launch). Against #66: +0.1 / +0.4 MB, startup −16 ms with 1 tab (5-tab runs 270), first load −44 ms (run-to-run spread), so flat | 79.6 | 201.8 | n/a | 266 (5-tab runs: 270) | 757 |
| 2026-12-29 | Blocker compile watchdog (one timer at launch, a set lookup per list answer). Against #65 in the same session: +0.1 / −0.6 MB, startup +18 ms with 1 tab (one slow run of 330; 5-tab runs flat at 264), first load +39 ms (run-to-run spread) | 79.5 | 201.4 | n/a | 282 (5-tab runs: 264) | 801 |
| 2026-12-29 | International domain names in Unicode when safe (Punycode decode and label checks run only for hosts with an `xn--` label, on each address-bar and tab-strip update; nothing on the load path). Against #64: +0.4 / 0.0 MB, startup +3 ms, first load +20 ms (run-to-run spread) | 79.4 | 202.0 | n/a | 264 (5-tab runs: 268) | 762 |
| 2026-12-29 | `user@` addresses: shown without user info, a sheet asks before one opens (one URLComponents parse per main-frame decision and per address-bar update, only when the URL has user info; nothing else on the load path) | 79.0 | 202.0 | n/a | 261 (5-tab runs: 263) | 742 |
| 2026-12-29 | Start page at once while the blocker compiles (web loads still wait; one dictionary-free check per navigation decision). A/B against main (#62) in the same session: 79.3 / 202.4 MB, startup 261 (5-tab runs: 261), first load 698, so flat (+0.2 / −0.1 MB, startup +15 ms, within run-to-run spread). A first bench right before ran under load average 20 (3.4 s startup) and was thrown away. What it fixes (e2e, fresh store as on a first launch with new lists): the start page was blank until the rules were in (11.4–13.5 s in those runs); now it is up 55–1,581 ms in (machine loaded) | 79.5 | 202.3 | n/a | 276 (5-tab runs: 271) | 751 |
| 2026-12-29 | Embedded-credentials rules (2 more rules in the 57-rule starter list, which is now parsed and re-serialized at launch) and hiding rules on the page's own load (converter v3: the hiding lists recompile once). Against #60: −0.2 / −1.6 MB, startup +15 ms (+6%, 5-tab runs 273), first load +18 ms; the first 1-tab run recompiled the hiding lists (2,735 ms first load) | 79.3 | 202.2 | n/a | 281 (5-tab runs: 273) | 781 |
| 2026-12-29 | EasyList element hiding, site-specific part (9,873 css-display-none rules, each only on its sites' pages, top frame only; one more compiled list). Machine very busy (another job's dev server at 150% CPU): main (#60) measured in the same session at 83.7 / 209.4 MB, so flat (+0.2 / +3.0 MB, +1.4% with 5 tabs); startup numbers of both runs were inflated by the load (1–6 s), not comparable, and nothing on the startup path changed (the lists load off it). The generic part (13,792 rules, into every page's style sheets) measured +10.2 MB with 1 tab and +30.3 MB with 5 against #60 earlier in the session (+13% / +15%), so it's off by default | 83.9 | 212.4 | n/a | n/a (load) | n/a (load) |
| 2026-12-29 | EasyList network filters in the built-in blocker (60,962 more rules in their own compiled list, mapped into each WebContent process like EasyPrivacy's; each list carries the other's exceptions). The list files are memory-mapped and hashed in place for the cache lookup: a first version read both files into the heap to hash them and the app process kept +18 MB (95.9 MB total; `scripts/bench.sh --detail` shows each process). Against #59: −1.4 / +0.1 MB, startup flat (1-tab median of 5), first load +64 ms (both files hashed before the cached lists are looked up). A first launch with a new list file compiles both lists before the first page: rules ready 6.4 s after launch in the e2e run (EasyList 3.6 s, EasyPrivacy 2.1 s) | 79.5 | 203.8 | n/a | 266 (5-tab runs: 307, machine busy) | 763 |
| 2026-12-29 | Tracker bench (`--tracker-bench`, a developer mode; two flags read at launch, nothing on the load path). Flat against #58 | 80.9 | 203.7 | n/a | 263 (5-tab runs: 268) | 699 |
| 2026-12-29 | EasyPrivacy in the built-in blocker (57,641 more rules, compiled once per list file and looked up afterwards; the compiled list is mapped into each WebContent process). Main measured in the same session at 79.6 / 202.3 MB, startup 270 (5-tab runs: 263), first load 764 (5 tabs: 2014): +1.8 / +1.3 MB, startup +35 ms with 1 tab and flat with 5 (under the 20% bar), first load +36 ms (the lookup the first page waits for). The first launch with a new list file converts and compiles it before the first page loads: first load 5314 ms in that run (compile 1.9 s, conversion ~1.5 s off the main thread) | 81.4 | 203.6 | n/a | 305 (5-tab runs: 266) | 800 |
| 2026-12-29 | View ▸ Reload Without Blocking (one menu item, one flag per tab, read in the main-frame decision). Machine busier than for #56: main (#56) measured in the same session at 83.8 / 213.5 MB, startup 338, first load 929, so flat | 84.6 | 214.8 | n/a | 338 (5-tab runs: 316) | 868 |
| 2026-12-29 | Turn off blocking per site, blocked count (one preferences flag per main-frame decision, one counter bump per blocked load). Machine busy with other jobs: main measured in the same session at 79.7 / 212.1 MB, startup 299, first load 801, so flat | 79.9 | 203.4 | n/a | 273 (5-tab runs: 277) | 776 |
| 2026-12-29 | Speaker for other tabs, Mute / Unmute Other Tabs (the address-bar speaker counts every tab's sound on each chrome sync: one KVC read per live tab) | 79.1 | 202.8 | n/a | 264 (5-tab runs: 260) | 702 |
| 2026-12-29 | Move Tab to Window ▸ and Merge All Windows (menus only; the submenu is built when the tab menu is shown) | 79.3 | 202.2 | n/a | 267 (5-tab runs: 264) | 697 |
| 2026-12-29 | Drag a tab into another window (a window lookup per drag event, only while a tab is dragged) | 79.1 | 203.2 | n/a | 262 (5-tab runs: 263) | 697 |
| 2026-12-29 | Tear a tab off the strip into its own window (runs only while a tab is dragged) | 79.3 | 202.4 | n/a | 262 (5-tab runs: 273) | 699 |
| 2026-12-29 | Move Tab to New Window (tab menu; code runs only when chosen; makeTab split into wire/delegates) | 79.6 | 202.5 | n/a | 265 (5-tab runs: 263) | 701 |
| 2026-12-29 | Reorder tabs by dragging and ⌃⇧PageUp/Down (code runs only while a tab is pressed; two menu items). 1 tab: rerun of 3 (first set 79.6 MB / 328 ms, one cold run of 912 ms in the rerun) | 78.9 | 203.1 | n/a | 275 (5-tab runs: 265) | 710 |
| 2026-12-29 | Pinned tabs keep their site (one check per main-frame link click; nothing on the load path otherwise) | 79.3 | 202.3 | n/a | 269 (5-tab runs: 252) | 743 |
| 2026-12-29 | Pinned tabs (a flag per tab; insert index clamped). First 1-tab run 281 ms startup, rerun of 5: 261 (noise) | 79.2 | 202.8 | n/a | 261 (5-tab runs: 262) | 696 |
| 2026-12-29 | Tab sound: speaker mark and per-tab mute (one KVO observer per web view; mute applied only when set) | 79.6 | 203.5 | n/a | 257 (5-tab runs: 263) | 690 |
| 2026-12-29 | window.print() from a page (nothing on the load path) | 79.6 | 203.3 | n/a | 268 | 764 |
| 2026-12-29 | Standard menu items (Stop, Reload From Origin, Close Window…): menu only | 78.9 | 202.5 | n/a | 257 | 693 |
| 2026-12-29 | Ask before sending a form again (one check per main-frame navigation; sheet only on a re-send) | 79.3 | 203.4 | n/a | 260 | 713 |
| 2026-12-29 | Tab right-click menu, ⌥⌘W (menu built when shown). First run 291 / 816 ms, rerun 258 / 692 (noise) | 79.3 | 203.2 | n/a | 258 | 692 |
| 2026-12-29 | Session file titles cleaned on write and read (≤20k scalars per title) | 79.3 | 202.9 | n/a | 258 | 691 |
| 2026-12-29 | Print backgrounds in Settings ▸ General (read only when printing) | 78.9 | 202.6 | n/a | 279 | 715 |
| 2026-12-28 | Clean page titles in tabs, window title, history, bookmarks (≤20k scalars read per title) | 79.4 | 201.7 | n/a | 273 | 716 |
| 2026-12-28 | Print (⌘P) and Export as PDF… (code runs only when chosen; two menu items) | 79.1 | 202.8 | n/a | 263 | 699 |
| 2026-12-28 | Manage Website Data… (sheet built on open; test modes create an in-memory store at launch). Swap ~9 GB, so main and the branch were run interleaved in the same session: main 421 / 280 ms, branch 330 / 302 ms (noise), 1 tab 79.5 / 79.0 MB vs main 79.7 / 79.2 | 79.6 | 202.7 | n/a | 320 (5-tab runs: 300) | 862 |
| 2026-12-28 | Remove history items: hourly expiry timer (bench mode keeps no history, so the new code doesn't run here; another project's Playwright job was running) (1 tab: median of 5) | 79.1 | 201.9 | n/a | 272 (5-tab runs: 280) | 766 |
| 2026-12-28 | Settings window (⌘,), built on first open (1 tab: median of 5) | 78.9 | 202.1 | n/a | 258 | 694 |
| 2026-12-28 | cookies and site data: clear per site, Clear History option (1 tab: median of 5; swap ~10 GB) | 79.0 | 202.6 | n/a | 260 | 704 |
| 2026-12-28 | bookmarks bar (hidden, the default) | 79.2 | 202.4 | n/a | 256 | 691 |
| 2026-12-28 | camera/microphone in-use indicator | 78.9 | 201.8 | n/a | 258 | 721 |
| 2026-12-28 | camera/microphone permission (#29) | 79.3 | 202.6 | n/a | 268 | 760 (busy machine) |
| 2026-12-28 | per-window downloads list (#27), median of 5 | 78.7 | 201.8 | n/a | 271 | 722 (busy machine) |
| 2026-12-28 | private-window site exceptions (#26), median of 5; main (#24) same session: 5 tabs 202.0, startup 268 | 78.4 | 201.9 | n/a | 262 | 696 (busy machine; main 5-tab firstLoad 2115 vs 2003 here) |
| 2026-12-28 | background hang probe (#23), median of 5 | 78.7 | 204.2 | n/a | 280 (5-tab runs: 260) | 461 |
| 2026-12-28 | page zoom (#22), median of 5 (main same session: 78.3 / 203.7 / 265 / 445) | 77.8 | 203.7 | n/a | 261 (5-tab runs: 263) | 481 |
| 2026-12-28 | bookmark suggestions (#21), median of 5 | 77.1 | 203.9 | n/a | 261 (5-tab runs: 266) | 492 |
| 2026-12-28 | bookmarks (#20), median of 5 | 77.6 | 203.4 | n/a | 264 (5-tab runs: 265) | 445 |
| 2026-12-27 | agent read gate (#19), median of 5 | 77.8 | 203.3 | n/a | 268 (5-tab runs: 264) | 458 |
| 2026-12-27 | unresponsive pages (#18), median of 5 (main same session: 77.1 / 202.8 / 265 / 475) | 77.0 | 203.1 | n/a | 261 (5-tab runs: 264) | 472 |
| 2026-12-27 | dialog answer pacing (#17), median of 5 | 78.1 | 202.2 | n/a | 251 (5-tab runs: 253) | 425 |
| 2026-12-27 | pop-up blocker (#16), median of 5 | 78.1 | 202.3 | n/a | 255 (5-tab runs: 257) | 466 |
| 2026-12-27 | crash recovery (#14) | 77.9 | 202.6 | n/a | 251 (5-tab runs: 255) | 424 |
| 2026-12-27 | page dialogs + file uploads (#12) | 76.9 | 203.5 | n/a | 251 (5-tab runs: 258) | 457 |
| 2026-12-27 | find on page (#11) | 83.5 | 209.1 | n/a | 245 (5-tab runs: 246) | 458 |
| 2026-12-27 | downloads (#10) | 83.0 | 209.2 | n/a | 270 (5-tab runs: 224) | 490 |
| 2026-12-27 | history + address bar suggestions (#9) | 81.3 | 209.0 | n/a | 247 | 464 |
| 2026-12-27 | address bar security indicator (#8) | 82.5 | 208.6 | n/a | 237 | 463 |
| 2026-12-27 | agent reader leaves no DOM trace (#7) | 82.7 | 207.8 | n/a | 286 (5-tab runs: 248) | 556 |
| 2026-12-27 | injection suite + snapshot hardening (#6) | 81.3 | 207.9 | n/a | 253 | 479 |
| 2026-12-27 | HTTPS-only mode (#5) | 82.6 | 208.5 | n/a | 244 | 488 |
| 2026-12-27 | session restore (#4) | 82.6 | 207.5 | n/a | 232 | 430 |
| 2026-12-27 | tab shortcuts + address bar (#3) | 81.0 | 206.7 | n/a | 240 | 454 |
| 2026-12-27 | tab suspension (#2) | 81.9 | 208.4 | **85.9** | 217 | 430 |
| 2026-12-27 | baseline: bench harness (#1) | 81.7 | 207.2 | n/a | 221 | 436 |

Tab suspension: a sleeping tab costs ≈ 1 MB ((85.9 − 81.9) / 4) instead of
≈ 31.6 MB live, so 5 tabs with 4 asleep use 59% less than 5 live tabs. Measured
with `scripts/bench.sh 3 5 --suspend` (same path as a macOS memory-pressure
warning). No change with all tabs live.

Session restore (#4): restored tabs come back asleep, only the selected one
loads. `BENCH_URL=http://127.0.0.1:8765/page.html scripts/bench.sh 3 1 8 --restore`
(small local page served by `python3 -m http.server`): 1 tab 62.9 MB, 8 restored
tabs **65.5 MB** (≈ 0.4 MB per restored tab, 1 WebContent process, 1 request
to the server). The same 8 URLs opened live: 165.1 MB, 11 processes (tab 0 is
the heavy bench page there, so it overstates live by ~20 MB; still ≥ 2.2×).
Chrome's "Continue where you left off" loads every restored tab.

History (#9): the bench runs with history off (test mode), so the table shows
no change. The history file is parsed off the main thread after launch.
Suggestions run on the main thread on every keystroke: with a full history
(10,000 pages) 21 ms per keystroke in a debug build, worst case over 6
queries (`HistoryTests.suggestionsAreFastWithFullHistory`; was 57 ms before
caching each entry's parsed URL and matching with `memmem`). Requests sent
while typing: 0 (no network code in that path; `--history-test` checks the
tab loads nothing while typing).

Pop-ups (#16): nothing runs on the page-load path (the gate runs only
when a page asks for a popup), so footprint and startup are flat.
firstLoadMs 466 is within the 424–490 spread of earlier runs. What it
saves: on the test page, 5 popups opened without a click (on load, timer,
script click, ad frame, sandboxed frame) would have been 5 live tabs,
≈ 31 MB each; now 0. A 40-popup tab bomb on an allowed site stops at 10
per 10 s per window.

Dialog pacing (#17): an endless `confirm()` loop in a background tab made
30,793 round trips through the browser's main thread in 2 s before (each
suppressed dialog answered at once); now 10 (`--dialog-test`).

Unresponsive pages (#18): two delegate callbacks, nothing on the page-load
path; footprint and startup flat against main in the same session. What it
fixes: a reload of a page stuck in `for (;;) {}` never finished before (the
tab stayed dead until closed); now Stop Page or ⌘R gets a working tab back
in about 3 s, and a closed frozen tab no longer leaves its process burning a
CPU core (`--hang-test`).

Bookmarks bar: nothing when hidden (the default) but one view with no
subviews built; when shown, one button per bookmark up to 50 (never the
whole 10,000-item list) rebuilt only when the bookmarks change, and a
width fit on resize. Footprint and startup flat (bench runs with it hidden).

Camera/microphone in-use indicator: two more KVO observations per live
web view (capture state, which changes only when a page starts, pauses or
stops a device) and one symbol image per capturing tab when the strip is
redrawn. Footprint and startup flat against #29 (−0.4 MB / −0.8 MB, within
run-to-run spread).

## Trackers on real sites (`--tracker-bench`)

`ZeroBrowser --tracker-bench out.json bench/tracker-sites.txt --blocking none|starter|all`:
20 public home pages, a private window, one sample per site per level, top
frame's requests only. "Other sites" is by site (a site's own CDN on another
domain counts). `none` (no rules) stands in for a browser without built-in
blocking; WebKit's tracking prevention is still on.

| Date | Level | Rules | Sites | Requests | To other sites | Blocked loads | Other sites (per page, summed) |
|---|---|---|---|---|---|---|---|
| 2026-12-29 | none | 0 | 19 | 3,108 | 2,027 | 0 | 349 |
| 2026-12-29 | starter | 57 | 19 | 2,367 | 1,351 (−33%) | 128 | 147 |
| 2026-12-29 | all (+ EasyPrivacy) | 57,700 | 19 | 2,227 | 1,256 (−38%) | 307 | 86 (−75%) |
| 2026-12-29 (later) | all (+ EasyList) | 116,261 | 20 | 2,094 | 1,066 | 353 | 67 |

Same 19 sites in every row of the first three (one returned an error page
in the `all` run). The EasyList run, on the 18 sites that loaded in it and in
the first `none` and `all` runs: to other sites 1,902 (none) → 1,072 (+
EasyPrivacy) → 927 (+ EasyList: −14% against EasyPrivacy alone, −51%
against none); other sites 345 → 81 → 58 (−83%). Sites change between runs
(a few hours apart), so compare the trend.

Camera and microphone (#29): nothing on the page-load path; one dictionary
lookup per getUserMedia request. The embedded Info.plist (a few hundred
bytes) makes WebKit expose `navigator.mediaDevices`. Footprint +0.8% / +0.4%
and startup flat against #27's numbers (not re-measured on main in this
session).

Private-window site exceptions (#26): one pointer per window and one
reference per download; nothing on the page-load path. Private windows (#24)
were not benched separately: the normal-window path is unchanged.

Bookmark suggestions (#21): matching runs on every keystroke, on the main
thread, over a cached search text per bookmark (UTF-8 `memmem`, as history
does, newest first with a running top 3): 11.2 ms per keystroke with 10,000
bookmarks in a debug build, average of 6 queries, most matching everything
(`BookmarkSuggestionsTests.fastWithManyBookmarks`, budget 50 ms; 41 ms before
caching the address form, matching bytes and the top-3 early exit). Nothing
is sent while typing.

Background hang probe (#23): one empty script per tab switch, in an
isolated world (nothing at launch: the first tab has no committed page
yet). Footprint and startup within the spread of earlier runs. What it
fixes: a tab that froze in the background showed a dead page with no bar
until you clicked, then about 3 s more; now the bar shows about 3 s after
the switch (3.1–3.4 s measured), with no input.

Page zoom (#22): one dictionary lookup and, only when the zoom differs,
one `pageZoom` set per commit. The zoom file (≤ 512 KB, ~100 bytes a site)
is read at launch so the first page opens at its zoom; test and bench
modes don't read it. Footprint flat against main in the same session;
startup and first load within the run-to-run spread (see table).

Bookmarks (#20): nothing on the page-load path. The star's lookup on each
page change is a dictionary hit (adding 10,000 bookmarks takes 0.04 s in
`BookmarksTests.testListIsCapped`; 7.5 s before the URL index). The file is
parsed off the main thread after launch. The bench runs in test mode, which
keeps bookmarks in memory only, so the table measures the code paths, not a
big file.

Per extra live tab: ≈ 31 MB (bench page with 400-row table, 200 cards and a
50k-object JS array).
