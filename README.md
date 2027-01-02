# zerosoft browser (v0 prototype)

A native macOS browser with an agent that assumes every web page is hostile.
Swift + AppKit + WKWebView. Preview builds only (see [Install a preview](#install-a-preview)).

- Design, positioning, roadmap and open decisions: [DESIGN.md](DESIGN.md)
- Research and sources: [research/](research/)

## What v0 does

- Tabs (⌘T / ⌘W), address bar with private search (DuckDuckGo), back/forward/reload
- Tab shortcuts like Safari/Chrome: ⌘1–⌘8, ⌘9 (last), ⌃Tab / ⌃⇧Tab,
  ⌘⇧] / ⌘⇧[, ⌘⇧T reopens the last closed tab in place with its history
  (kept in memory only)
- Reopen Closed Window: ⌘⇧T brings back whichever closed last, this
  window's tab or a whole window, as in Chrome (File ▸ Reopen says which), and
  History ▸ Reopen Last Closed Window, as in Safari. The window comes back
  where it was with its tabs in order, pinned tabs pinned, the same tab in
  front, every tab's back history and its own closed tabs; tabs behind come
  back asleep. ⌘W on a window's last tab: it reopens with that tab. Up to 10
  windows, in memory only; a private window is never kept, a private
  window's ⌘⇧T never brings back a normal one, and Clear History forgets them.
  Search Tabs lists each closed window as one Recently Closed row ("Closed
  window, 3 tabs"), found by any of its tabs' titles or addresses; Return
  reopens the whole window. A private window's Search Tabs never lists them.
  ⌘⇧T works with Settings or About in front too (the front browser window
  decides); with a sheet up it stays greyed out.
- History ▸ Recently Closed, as in Safari and Firefox: pick any closed tab
  or window, not only the last. Newest first, in the order ⌘⇧T walks them:
  the front window's closed tabs and the closed windows ("Golf club and 2
  More Tabs", every tab's title in the tooltip). A tab comes back in the
  window it was closed from, history included; a window comes back whole.
  With two or more closed tabs, its last item is Reopen All N Tabs (as
  Firefox's Restore All Tabs): every one back in its own place, the one
  closed last in front, the others asleep until you pick them, so twenty
  cost no memory. A private window lists only its own closed tabs, and the menu keeps
  nothing once it closes. Memory only, like ⌘⇧T.
- Search Tabs (⇧⌘A, Window ▸ Search Tabs…), as in Chrome, but across every
  window: a search field over the page lists your open tabs, most recently
  used first, then Recently Closed. Type words from a tab's title,
  address or tab group ("work" lists the Work group's tabs, also those a
  collapsed group hides; each row says its group, and picking one shows
  it). Case and accents don't matter, every word must match, and the
  address's query string and #fragment are never matched. ↑/↓ and Return (or a
  click) switch to the tab and bring its window forward. A closed tab
  reopens in its place with its history. Escape, a click outside or ⇧⌘A
  closes the list. A private window lists only its own tabs, and normal
  windows never list private ones. The search reads what the tab strip
  shows, so no page runs a script and no sleeping tab wakes (Safari's tab
  overview search is reported to hang past 50 tabs; ours ranks 1,000 tabs
  in under 10 ms per keystroke in a debug build, see PERF.md). Titles and
  addresses are read up to 300 characters, so a page can't slow the list
  with a huge title or path. VoiceOver hears what each search found ("3
  open tabs, 1 recently closed", "No tabs match") once typing pauses.
  Close tabs from the list: the highlighted or hovered row shows an X (Chrome
  shows it on hover only), and ⌘⌫ with the field empty closes the
  highlighted tab. The tab in front has no X, since ⌘W closes it. A closed tab
  moves straight to Recently Closed in the same list, one Return away. The
  list stays live while it's up: a tab that closes, opens, sleeps or changes
  title in a listed window updates its row, and the query and highlight are
  kept
- Switch to Tab in the address bar, as in Chrome and Firefox: from two typed
  characters, up to two open tabs matching the text (title or address) come
  first in the suggestions, marked "Switch to Tab · host". ↓ Return or a
  click brings that tab forward in its window instead of loading the page
  again. A history row for the same page isn't listed twice. Return
  with no row highlighted still opens what you typed. The same scope as
  Search Tabs applies: a private window offers only its own tabs, and the tab
  you are on is never offered
- The standard menu items and keys of Safari: Stop (⌘.), Reload Page From
  Origin (⌥⌘R, skips the cache), Close Window (⇧⌘W), Paste and Match Style
  (⌥⇧⌘V), Hide Others (⌥⌘H), Show All, Enter Full Screen (⌃⌘F or fn-F),
  Window ▸ Zoom and Bring All to Front. No key is bound to two items
  (`--keytest` checks the whole menu bar)
- Pinned tabs, as in Safari and Chrome: right-click a tab ▸ Pin Tab moves it
  to a compact block at the left (one letter; the title is in the tooltip
  and read by VoiceOver). Pinned tabs never go to sleep, new tabs and pop-ups
  never land inside the block, Close Other Tabs and Close Tabs to the Right
  leave them alone, ⌘⇧T brings one back pinned, and the session file keeps
  the pin (a pinned start page or form result isn't saved, like any tab).
  Duplicate Tab makes a normal tab. A pinned tab stays on its site, as in
  Safari: a link you click to another site opens in a new tab (the link
  bubble says so before you click), as the page's
  own link (its cookies, Referer, pop-up budget, download consent and mute);
  redirects, scripts, forms and frames stay in the tab, so sign-in works
- Reorder tabs: drag a tab along the strip (it is shown on mouse down and
  moves live as you pass each neighbour's middle; Escape puts it back), or
  Window ▸ Move Tab Left / Move Tab Right (⌃⇧PageUp / ⌃⇧PageDown, as in
  Chrome and Firefox; fn⌃⇧↑ / ↓ on a laptop). The menu items also work for
  VoiceOver users, who hear the tab's new place ("tab 3 of 7"). Pinned tabs
  reorder only among themselves and other tabs only after them. The session
  keeps the order.
- Move Tab to New Window (right-click a tab), as in Safari and Chrome: the
  page keeps running in the new window (no reload: typed text, media and
  scroll stay), pinned or muted as it was. Greyed out for a window's only
  tab and in private windows (their tabs share that window's in-memory
  store). Or drag the tab well above or below the strip (it dims) and let
  go: it opens in its own window there, with its tab under the pointer,
  kept on screen and below the menu bar. Back onto the strip or Escape and
  it stays.
- Drag a tab onto another window's tab strip: a bar shows where it will
  land, and when you let go the same live page moves into that window, in
  front (a pinned tab joins that window's pinned block). A window's only
  tab moves too, and its emptied window closes, so dragging merges two
  windows. Private windows neither send nor take tabs.
- Or without dragging: right-click a tab ▸ Move Tab to Window ▸ another
  window (each is listed by its front tab, "Inbox and 3 other tabs"), as in
  Chrome; or Window ▸ Merge All Windows, as in Safari, which moves every
  normal window's tabs into the one in front, live and in order, without
  changing its front tab. Both work from the keyboard and with VoiceOver.
- Sound: a tab playing audio shows a speaker, in the tab strip and in the
  address bar. Click the speaker, or right-click the tab ▸ Mute Tab, to
  silence that one tab (Chrome only mutes a whole site). The mute stays when
  the tab goes to another page or site, sleeps, is duplicated or reopened
  (⌘⇧T), and windows its page opens start muted; the page can't undo it.
  Muting never touches a camera or microphone you paused
- Sound from somewhere else, as in Safari: while this page is silent and a
  tab in any window can be heard, the address bar shows an outlined speaker;
  one click mutes those tabs. ⌥-click the speaker of a tab that plays to
  mute every other tab and keep this one. Right-click the speaker for Mute
  Tab, Mute Other Tabs and Unmute Other Tabs.
- Auto-Play, as in Safari: a page can't start media with sound by itself
  (Stop Media with Sound, the default). A muted video or one without sound
  still starts, and a click on the page's Play button plays as usual. A
  page's own `play()` without a click is refused, and a muted player the
  page unmutes without a click stops. Site Info (the button before the
  address) has an Auto-Play menu for the site: Allow All Auto-Play, Stop
  Media with Sound or Never Auto-Play (not even muted video). The choice
  applies from the site's next page load (nothing reloads under you; mute
  the tab to silence a page now), is kept until quit, and a private window
  starts with the same choices and keeps its own changes. Chrome decides
  by how often you watched a site's videos before; here the site can't earn it.
  Settings ▸ General ▸ Auto-Play sets what sites without their own choice
  get (Safari's "When visiting other websites"), kept across quits; a site's
  own choice wins, and choosing the same as the setting for a site makes it
  follow the setting again.
- Where a link goes, before you click: hover a link and a bubble in the
  page's bottom-left corner shows its address, as in Chrome (Safari hides
  its status bar by default). The host comes first, in bold, and is never
  cut off; only the path after it is shortened. It is the host the click
  really opens: `https://paypal.com@evil.example/` shows `evil.example`,
  an international name shows as the address bar would (`xn--` when it
  could pass for another site), and a name imitating a well-known site
  says "looks like apple.com". A link whose text is itself an address
  that names another site (text "paypal.com", link to evil.example) says
  "link text says paypal.com", the oldest phishing trick in email and
  pages; no other browser checks it on hover. Only text that is plainly an
  address counts (one word, `http(s)://` or `www.` in front or a common
  ending, so `report.pdf` never does), sites compare as the same domain
  (`www.paypal.com` is paypal.com), and a Google or Facebook click-logging
  redirect is judged by where it leads. Script links say "Runs a script on this
  page" (the code isn't shown), `mailto:` says "Email to …", `data:` links
  and links to other apps say so. Hold ⌘ and it says "Open in a new tab",
  ⌥ "Download". A shortened address shows whole when the pointer rests
  on the link for 1.5 s, as in Chrome: the bubble widens to the page and
  wraps, and shrinks back if the pointer moves onto it. It moves to the right corner when the pointer is in the
  way, goes away off a link, on a tab switch or a new page, and never
  takes clicks. View ▸ Hide Status Bar (⌘/, Safari's key) turns it off in
  every window, at once and remembered; Show Status Bar brings it back
- Right-click a tab: Reload Tab, Duplicate Tab (same page and back list, same
  window; a form result keeps only its address), Mute / Unmute Tab, Pin / Unpin Tab, Close Tab, Close Other Tabs
  (also ⌥⌘W), Close Tabs to the Right. ⌘⇧T brings each back in its place;
  closing more than the 20 it keeps asks first
- Sending a form again asks first, as in Safari and Chrome: ⌘R, Reload Tab or
  Back/Forward on a page that came from a form (a payment, an order) shows
  "Send this form to … again?". Return and Escape are Cancel; only "Send
  Again" re-sends, once. A page's own `location.reload()` reloads without the
  form (WebKit). Its `history.back()` to a form result can raise the question
  at most once per page, and never after you said Cancel, so it can't loop
  the sheet. When the question can't be shown (another sheet up), nothing is
  sent; when its tab closes or goes to the background, another load starts
  or the page crashes, the question goes and nothing is sent
- Tab sleeping (Safari has none): a background tab idle for 10 minutes, or
  every background tab when macOS reports memory pressure, drops its WebKit
  process and keeps only URL, title and back/forward state; clicking it
  reloads it. A sleeping tab costs ~1 MB instead of ~30 MB (see PERF.md).
  View → Sleep Background Tabs does it now;
  Settings ▸ General ▸ Advanced ▸ Tab sleep sets the delay or turns the timer off.
- Print (⌘P) and File ▸ Export as PDF…: the native print sheet (with
  Save as PDF and Preview) and a paginated PDF written the same way, page fit
  to the paper width, the page's own print style applied. No header or footer
  with the page's address (it may carry tokens). The suggested file name comes
  from the page title made safe: no bidi overrides ("Invoice<U+202E>fdp.app" can't
  pose as something else), no hidden dot, no path separators, always `.pdf`.
  Background colours and images are left out unless Settings ▸ General ▸ Print
  backgrounds is on (off by default, as in Safari and Chrome). Both are greyed out on a crashed tab. Pages may still handle ⌘P themselves
  (Google Docs does), as in Safari and Chrome. A page's own Print button
  (`window.print()`) opens the same sheet, but only on the tab in front with
  nothing else up, 3 times at most until you type an address, and not
  again for 2 seconds after the sheet closes, so a page can't loop it. A tab
  whose dialogs you silenced gets none. An ignored request returns to the
  page as if cancelled.
- Save As… (⌘S, File menu), as in Safari: a save sheet with a Format popup,
  Web Archive (the page with its images and styles in one file) or Page
  Source (the bytes the server sent, not the page as its scripts changed it;
  `.html`, or `.txt` for a text page; greyed out for an image or PDF).
  Changing the format swaps the extension in the name, keeping what you
  typed. The name comes from the title, made safe as for PDFs. Every saved
  file is quarantined as a web download, with no address recorded: a web
  archive carries the site's scripts, and macOS opens a quarantined one
  sandboxed (Safari doesn't quarantine its own saves). The page is read by
  WebKit when you press ⌘S (no script runs in it); if it navigates before
  you click Save, nothing is written. An older file is replaced only by a
  complete one. Web pages only: greyed out on the start page, a crashed or
  frozen tab, or under a sheet.
- Open File… (⌘O, File menu), as in Safari: a saved web archive or page, a
  PDF, a text file or an image from disk, in the start-page tab on screen
  or else a new tab. WebKit gets read access to that one file only: the
  page's scripts can't read the file next to it (by XMLHttpRequest or
  through a frame) or files elsewhere, though pictures and styles from its
  own folder show. A web archive opens with JavaScript off: it's someone
  else's page, and its scripts would otherwise run on your Mac. A file page
  can't send its tab or a frame to another file, nor go back to another
  file or reload on its own. In-page #anchor links (a table of contents,
  "back to top") and Back/Forward between them work as on the web: they
  stay in the same file, so nothing new is granted. Your Back,
  Forward and Reload onto a file load it again with the same one-file
  grant, as do waking from sleep and recovering from a crash. Local files never go into history or
  the saved session, and the agent doesn't read them.
- Drop a file or a link on the page (from Finder, Mail or another app) and
  it opens, as in Safari and Chrome, when the page doesn't take the drop
  itself (an upload box still gets the file). A file opens with Open
  File…'s rules (the same kinds, read access to that one file); a link
  goes the address bar's way (tracking IDs left out, `user:pw@` asked).
  On a page where you've typed something not yet sent, the drop opens in
  a new tab and your text stays (Safari and Chrome replace the page and
  the text is gone). A drag that starts in a page opens nothing. Several
  files dropped on the page at once open nothing yet (WebKit starts no
  load for them): drop them on the tabs.
- Drop a link or a file on the tabs (the strip or the column) and it opens
  in a new tab where the insertion bar shows, as in Safari and Chrome
  (never inside the pinned tabs or a collapsed group). A link dragged
  from a page may go there; a page's `file:` link may not. Several files
  picked in Finder each open, as in Safari and Chrome: the first at the
  bar, in front, the others in tabs of their own right behind it, in
  order, each with its own one-file grant (up to 10 per drop, so a folder's
  worth dropped by mistake stays cheap; links open one per drop).
- Share… (File menu, and the share button by the star), as in Safari: the
  system's share menu (Messages, Mail, AirDrop, Notes, Reminders). Only the
  page's address goes, with the tab's title as its preview (cleaned of bidi
  tricks and invisible characters, capped; the site's name if untitled),
  and it goes without the tracking IDs link tracking protection removes
  (also ones a script put in the address after it loaded) and without a
  `user:password@` part. A redirect-looking address is never unwrapped: the
  site shared is the site on screen.
  The menu is handed that preview with a plain globe icon, so the system
  doesn't load the page itself to draw one: handed a bare link, macOS
  fetches the page, its apple-touch-icons and favicon.ico the moment the
  menu opens, from outside the browser (no blocking, even from a private
  window), which can spend a one-time sign-in or reset link before it's sent.
  Safari cleans shared links only in Private Browsing unless its Advanced
  Tracking protection is on everywhere; Chrome never. The button's tool tip
  says when the link is cleaned. While a new page loads, the page still on
  screen is shared. Web pages only: the button is hidden on the start page;
  it and Share… are greyed out on a crashed or frozen tab or under a sheet.
- Settings (⌘,): a native window with two panes, General and Privacy, and
  tab sleep under a collapsed Advanced. Every switch applies right away, no
  restart. Test modes read and write a throwaway defaults suite per run, never
  the real settings.
- Web Inspector for web developers (Settings ▸ General ▸ Advanced ▸ Allow Web
  Inspector, off by default), like Safari's "Show features for web
  developers": the pages of normal windows can then be inspected from
  Safari ▸ Develop ▸ your Mac's name (with Safari's "Show features for web
  developers" on) (`WKWebView.isInspectable`). It applies at
  once to open tabs, new tabs and tabs waking from sleep, and off again at
  once. Private windows are never inspectable. While on, any Web Inspector
  on this Mac can read and change the pages you open here, which the
  setting says. Not yet: an inspector inside this browser (WebKit offers it
  only through private API), and the Reader view isn't inspectable.
- Session restore: windows and tabs come back after quit, crash or reboot.
  Restored tabs stay asleep until clicked (8 tabs ≈ 1 tab of memory, and no
  requests to those sites at launch). Only http(s) URLs and titles are kept,
  credentials stripped, titles cleaned like the tab strip's (no bidi
  overrides or invisible text, on write and again on read), in a 0600 file in `~/Library/Application Support/ZeroBrowser`;
  back/forward history is not written to disk.
  Settings ▸ General turns it off and deletes the file (and any set-aside copy).
- Return with keys held in the address bar, as in Safari and Chrome:
  ⌘Return opens what you typed (or the highlighted suggestion) in a new
  tab behind this one, like a ⌘-clicked link (in front with Settings'
  "Switch to new tabs right away"), ⇧⌘Return the other way, ⌥Return in a
  new tab in front (Chrome's and Firefox's), ⇧Return in a new window (a
  private one from a private window). This tab keeps its page, and its
  bar shows that page again. ⌃Return on a bare name adds www. and .com
  (`example` or `example/docs` opens `https://www.example.com/…` in this
  tab, as in Chrome and Firefox): only what the bar shows, minus an inline
  completion still selected; a highlighted suggestion row still wins; a
  name with a dot, a port, letters outside ASCII or an `xn--` name stays a
  plain Return, so no lookalike `.com` is made up. Other mixes (⌘⌥) are a
  plain Return. Each
  new tab loads the way Return does (tracking IDs removed, HTTPS-only); a
  `user:password@` address comes to the front to ask first, since a tab
  behind can't ask.
- Paste and Go / Paste and Search in the address bar's right-click menu,
  right after Paste, as in Safari and Chrome, but the item says where it
  goes before anything loads: "Paste and Go to example.com" (the site as
  the address bar shows it, with a port other than the usual one, never a
  `user:password@` part; a very long name keeps its end, cut at a dot), or
  "Paste and Search for “flights to rome”" (a long query whole in the
  tool tip; more than 300 characters is a document, not a query, and gets
  no item), so a
  copy a page rewrote, or a password copied a minute ago, is seen before it
  opens or goes to the search engine. A site made to pass for a well-known
  one gets the link bubble's warning in the title: "Paste and Go to
  paypa1.com (⚠︎ looks like paypal.com)" (the selection's "Go to" too).
  It takes the same path as typing and
  pressing Return (the user-name sheet, tracking IDs removed, HTTPS-only).
  The clipboard is cleaned as Chrome cleans a paste: invisible and bidi
  characters removed, an address wrapped across lines in its path joined
  back, other line breaks made spaces (so `example.com` over a password on
  the next line is a search the title shows, not a lookup of both). The
  bar never "corrects" what is typed or pasted (no smart quotes or dashes,
  text replacements or autocorrect). A `javascript:`, `vbscript:`, `data:`, `file:`,
  `blob:` or `about:` clipboard gets no item (plain Paste still works;
  Chrome strips `javascript:` and searches the rest). More than 64 KB: no
  item. macOS pasteboard privacy: where reading the clipboard while the
  menu opens could show the system's paste alert (the app set to Ask or
  Deny, or the default from macOS 27), the item just says "Paste and Go"
  and reads the clipboard only when chosen.
- Selected text's right-click menu (on a page, in a text field, a frame,
  or the address bar) says "Search DuckDuckGo for “flights to rome”" (the
  whole query in the tool tip), or "Go to example.com" for a selected
  address, in place of the system's "Search With Google". That one hands
  the text to a system service, which searches in the default browser with
  the system's engine, so a selection made in a private window left for
  another app's normal window. Ours opens a new tab in front, right after
  this one, in this window (private stays private), the way ⌥Return does.
  The selection is read from the clicked frame in the browser's own script
  world, without a user gesture, so a page can't fake it or gain a click;
  it is cleaned like a paste, a password field's selection (also in a
  shadow root, or a field drawn as dots) and a `javascript:`/`data:`/`file:`
  selection get no item, more than 300 characters is searched by its start,
  cut at a word, and more than 64 KB gets no item. "Go to" shows the whole
  address in its tool tip. A page that doesn't answer within half a second,
  a click WebKit can't place in a frame, or a menu that opens after another
  tab came to the front gets no item.
- International domain names read as written (`españa.es`, `münchen.de`,
  `пример.рф`, `日本語.jp`) in the address bar, tab tooltips, sheets, Site
  Info, history suggestions (typing `münch` completes `münchen.de`; a pasted
  `xn--` address still finds it), the History menu and bookmarks, unless they
  could pass for another site, or would open another site when typed back
  (`straße`, `ſ`: IDNA maps them to other letters). In that case the `xn--`
  form stays as the warning. That covers Latin mixed with Cyrillic or Greek
  (`аpple.com`), all-Cyrillic lookalikes outside Cyrillic TLDs (`аррӏе.com`),
  invisible or modifier characters, stacked marks, CJK characters or foreign
  digits that look like Latin letters next to Latin, and any name that folds
  to a well-known site (`googlé`, `mercadolíbre`).
- Lookalike sites get a bar above the page (the page starts below it, so
  nothing of it is hidden): "This site's name looks like paypal.com", with
  Go to paypal.com and Ignore (for this window, kept in memory only). It covers Unicode lookalikes (`аpple.com`), ASCII ones
  (`paypa1.com`, `rnicrosoft.com`, `secure-paypa1.com`), the real address
  buried in a longer one (`paypal.com.account-check.xyz`), free hosting
  (`paypa1.github.io`) and blob: copies of such a page. It all runs on the
  device; no list is looked up online. Real sites in any country
  (`google.com.sa`) and proxies that spell the real site
  (`www-reddit-com.translate.goog`) stay quiet.
- User names in addresses (`https://paypal.com@evil.com/` opens evil.com):
  the address bar, tab tooltips and sheets never show the `user:password@`
  part, and before such a page opens (typed, link, a page's script) a native
  sheet names the real site and explains the trick. "Go Back" is the default
  (Return, Escape). Not asked again while you stay on the same site with the
  same user info (an intranet page's relative links); a page can't re-ask a
  site you declined (3 declines and that tab stops asking). Continue on a
  page's link makes the page navigate again (the request stays the page's,
  so no SameSite=Strict cookies ride on a lure); a page's form POST, or an
  embedded frame's `top.location`, to such an address is refused without
  asking. Continue only takes clicks 0.5 s after the sheet appears, and a
  page that takes the sheet away by loading something else counts as a
  decline. Subresources at such addresses are blocked (see built-in
  blocking). Bookmarks ⌘-clicked into a background tab and blocked pop-ups
  opened from the menu ask in front.
- HTTPS-only: every top-level http:// page on a public host is tried over
  https first. If that fails (no TLS, bad certificate, 421/525/526, or a
  redirect back to http) a native sheet asks before the page is loaded in the
  clear; form POSTs to http are never re-sent without asking. "Go Back" is the
  default and "Continue" allows that one host until quit (memory only). A
  host declined once is not asked again in that tab, and a tab stops asking
  after 3 declines, so a page can't nag you into Continue. Local hosts
  (localhost, private IPs, .local, intranet names) are exempt. Subframes and
  subresources of an allowed http page are not covered yet. On https pages,
  WebKit itself blocks active mixed content and, on macOS 26, upgrades
  passive content such as images to https.
  Settings ▸ Privacy turns it off, for every open window at once.
- Site security in the address bar: a lock for https, a red "Not Secure" for
  plain http on public hosts (and `data:` / opaque `blob:` pages), a
  slashed lock when an https page loaded http content, and an info icon for
  local http. Click it for the connection details and certificate (Show
  Certificate opens the system trust panel). If the page is http because you
  clicked "Continue" in HTTPS-only, it says so and offers "Stop Allowing HTTP
  for This Site", which retries over https.
- History and address bar suggestions that stay on this Mac: type `git` and
  the bar completes `github.com` from pages you visited (Safari-style; Delete
  removes the completion), with a list of matching pages under it (↑/↓,
  Return, click; ⇧⌫ forgets the highlighted page). Nothing is sent while you
  type (Chrome and Safari send keystrokes to a search provider by default);
  the query reaches DuckDuckGo only when you press Return. Nothing appears on
  a bare click in the empty bar, so history doesn't pop up during a screen
  share. History keeps only http(s) URLs, with credentials and token-looking
  parameters stripped and fragments dropped; form POST results and the start
  page are not recorded. Only navigations you start count (typed, clicked,
  back/forward), not script redirects or reload loops; a site keeps at most
  200 pages you never typed, and inline completion only offers sites you
  typed before, so a page can't flood history or steer the completion to a
  lookalike host. 90 days, 10,000 pages max, in a 0600 file in
  `~/Library/Application Support/ZeroBrowser`. History menu: recent pages and
  Clear History… (last hour, today, today and yesterday, all).
  Settings ▸ Privacy turns it off after asking: history and per-site zoom are deleted
  now (memory and files), and nothing visited while it is off is kept.
  Settings ▸ Privacy ▸ Remove history items: after one day, one week, two
  weeks, one month or three months (the default and the cap). It applies now
  and keeps applying: on load, on every save and every hour, so "after one
  day" is at most an hour late (Safari's equivalent is widely reported not to
  delete anything; Chrome and Firefox have no such setting). Pages, per-site
  zoom and set-aside copies of an unreadable file all expire. A shorter
  period that would remove something now asks first (Return and Escape
  cancel). `defaults write ZeroBrowser historyDays -int 3` sets any whole
  number of days up to 90.
- Show All History (⌘Y, History menu), as in Safari: a native window with
  every page kept, newest first under Today, Yesterday and each date, with
  its address and time. The search field matches as the address bar does
  (every word, in the title or the address). Return or a double-click opens
  the selected pages in new tabs of the front window (never replacing what
  it shows). ⌘-Return or ⌘-double-click opens them behind the current tab,
  in list order, and leaves the History window up to pick more; ⇧⌘ brings
  them forward ("Switch to new tabs right away" swaps the two, as for a
  ⌘-clicked link). ⌫ deletes them from history (as in Safari, open tabs and
  Recently Closed keep their own back lists; Clear History forgets those);
  right-click for Open in New Window (one new window with just those pages)
  and Copy Address.
  The list follows new visits while it is open and keeps nothing once
  closed. VoiceOver hears what each search found ("3 pages", "No Results").
  Clear History… is there too.
- Downloads: links with `download`, files the browser can't show and
  `Content-Disposition: attachment` responses are saved to ~/Downloads. The
  first download a site starts asks first: a native sheet over that tab only
  when it is in front, "Don't Allow" is the default (Return), Allow is
  briefly disabled, at most 3 unanswered or refused questions per tab until
  you type an address; the answer is per exact site and lasts until quit.
  Consent belongs to the frame that started the download, including an
  iframe that sends the whole tab to a file (an ad iframe can't use the
  page's permission; frames with no host always ask; iframes pointed at a
  file are refused). HTTPS-only applies to downloads
  and their redirects. Names are sanitized (no path parts, hidden-file dots,
  invisible or right-to-left-override characters such as
  `invoice\u202Efdp.app`, padded extensions), never overwrite an existing
  file (`report 2.zip`), and the file is written in a private temporary
  folder until complete, so nothing unchecked sits in Downloads. Every file is quarantined so
  Gatekeeper checks apps and installers before they first run, and nothing
  is ever opened automatically (Safari's "open safe files" is on by default
  and was exploited in 2006 and 2018). No source URL is given to macOS's
  quarantine database, so downloads leave no history outside the browser.
  View → Show Downloads (⌥⌘L) or the toolbar arrow: progress, cancel, Show
  in Finder. The list is memory-only.
- Find on page (⌘F, ⌘G / ⇧⌘G or Return / ⇧Return, Escape or Done) that the
  page can't read. With WebKit's own find (what Safari uses) the match becomes
  the page's selection, so a script listening for `selectionchange` reads
  your search letter by letter. And a ⌘F that reaches the web view arrives
  as a keydown. Here the search runs in its own isolated content world and
  the highlights are drawn by the browser over the page, so the page sees no
  selection, no DOM or CSS change, no keydown for the shortcuts (also on
  Russian/Greek layouts) and no `beforematch`. Hidden text, including
  `hidden=until-found`, is never matched or revealed. What a page can still
  notice: the scroll that brings an off-screen match into view (every
  browser does that), focus leaving the page while you type in the bar (as
  with ⌘L), and, if the page has focus, a bare ⌘ press and release around
  ⌘G (the letter itself never reaches it). Case- and accent-insensitive, with Korean, Hindi and Thai
  kept intact. It matches across inline markup, soft hyphens and zero-width
  spaces, finds text in open shadow roots, and centers matches inside scroll
  boxes (including pages whose body scrolls). Screen-reader-only and
  off-page text is not counted. It stops at 1000 matches ("1 of 1000+"). Typing waits 120 ms
  between keys before it searches. Searches are not saved. Not yet: text
  inside iframes and in form fields.
- Page dialogs and file uploads. `alert`, `confirm` and `prompt` open as a
  sheet on their tab. The browser writes the title from the frame's origin
  ("bank.test says", or "An embedded page on ads.test says" for an iframe), so
  an ad can't speak as the page. The page's text is cleaned: no bidi overrides
  or zero-width characters (used to hide or reorder fake phone numbers), at
  most 25 lines and 1500 characters. Only the tab in front can show a dialog;
  a background tab gets the cancelled answer. From the second dialog on, "Don't
  allow more dialogs from this page" silences the tab until you type an
  address (reloads, redirects and hops to other subdomains stay silent), and
  that site for the rest of the tab's life. After 20 dialogs without a typed
  address the rest are cancelled anyway. Tech-support scam loops end there.
  Dialogs that aren't shown are still answered (cancelled), but after three
  in a row each answer waits twice as long, up to a second, so an endless
  `confirm()` loop in a background tab makes 10 round trips in 2 seconds
  instead of about 30,000. Waiting answers are sent at once when you select,
  reload, go back in or close the tab, or type an address. A page stuck in
  such a loop can't be navigated away from (WebKit waits for its script,
  paced or not); ⌘W closes it. Closing such a tab also ends its page
  process when no other tab uses it, because WebKit keeps running a closed
  page's script in a process it can hand to the next tab.
  ⌘W and the tab shortcuts work under a dialog. `<input type=file>` opens the
  system open panel as a sheet that names the site asking. A folder upload
  (`webkitdirectory`) first asks "Upload N files to site?", with Cancel as the
  default.
- Crash recovery. When a tab's page process dies (a crash, or macOS
  reclaiming memory, common on 8 GB Macs), the tab in front reloads once. A
  background tab reloads only when you select it. If the page crashes again
  within a minute, a native panel says so and offers Reload instead of
  looping. A page that was the result of a form is never reloaded by itself
  (that would send the form again); its Reload loads the address without the
  form. The tab keeps the page's title and address while the panel shows.
- Pages that stop responding. When a page's script is stuck in a loop
  (`for (;;) {}`, or a scam page that freezes the tab on purpose), WebKit
  notices within about 3 seconds of a click or key press going unanswered,
  and a native bar over the top of the tab says "site isn't responding" with
  Wait and Stop Page. The page can't draw over it. A tab that froze while in
  the background gets the bar about 3 seconds after you switch to it, without
  a click (WebKit alone only notices after input): switching sends the page
  an empty script in an isolated world it can't see, and the bar goes as
  soon as that is answered. No bar while the page is waiting for you to
  answer its alert, or for a tab in a minimized window. Wait hides the bar for 10
  seconds; it comes back if the page is still frozen, and goes by itself
  when the page answers. Stop Page ends the page's process and shows "You
  stopped this page" with Reload; it never reloads by itself, so a page that
  freezes on load can't freeze again, and it doesn't count as a crash. If
  other tabs share that process (a popup and its opener), the bar says how
  many will stop too. ⌘R on a frozen page stops it and loads it again in a
  new process; in plain WebKit that reload never finishes.
- ⌘-click or middle-click a link to open it in a new tab behind this one,
  ⌘⇧-click to open it and switch to it, as in Safari and Chrome. Settings ▸
  General ▸ Advanced ▸ "Switch to new tabs right away" (off by default, as
  Safari's "make it active") brings them to the front instead, with ⌘⇧ for
  behind; it also covers Open Link / Open Image in New Tab. Several
  in a row line up after this tab in click order, and the pop-up limits
  don't cut a quick run of ⌘-clicks short. One real click opens at most
  one such tab: a page's script firing ⌘-clicks, even from inside your
  click, gets no more. The new tab gets the link's own request (its
  Referer, or none for `rel=noreferrer`, and its SameSite cookies, no
  opener), never a fresh browser load. Only the page's own links, with
  GET; `<a download>` still downloads; a link inside an embedded frame
  loads as usual.
- ⌥-click a link to download the linked file instead of opening it, as in
  Safari: the same path as `<a download>` (the site's download consent,
  quarantine, http fetched over https), and the page stays. ⌥ has to be
  really down: a page's own `altKey` click, even from inside your plain
  click, loads as usual and can't pick a file for you to save. Click IDs
  come out of a link on the page's own site first; a link to another site
  that carries them loads as usual (where they are taken out), since a
  download the browser fetches itself would send more cookies than the
  click. Same limits as ⌘-click: the page's own links, GET, one per click;
  `target=_blank` links and links inside frames open as usual.
- A link's context menu has Open Link in New Tab (behind this one, after
  any tabs you already opened from it) and Open Link in New Window, in
  place of WebKit's lone New Window item, which never opened a window of
  ours. Hold ⌥ in a normal window and New Window becomes Open Link in New
  Private Window, as in Safari: a fresh private window that loads the link
  as if you typed it there (tracking out, HTTPS-only, the `user@` question).
  In a private window New Window opens another private window, each with
  its own store. New Tab and New Window are the page's own link request,
  like ⌘-click, but always without a Referer (the menu can't see a link's
  `rel=noreferrer`); if the page can't open it (a CSP sandbox) you hear a
  beep instead of nothing. Links that aren't web addresses, and links
  inside an embedded frame (an ad, a sandbox), keep WebKit's menu: the top
  page never asks for a frame's link with its own cookies.
- An image's context menu has Open Image in New Tab and Open Image in New
  Window, as in Safari, in place of WebKit's lone New Window item. Same
  path as the link items (behind this tab in click order, no opener, no
  Referer); on a page whose CSP sandbox forbids opening windows (some
  raw-file hosts) you hear a beep. A `data:` or `blob:` image (it would
  open a blank tab, as in Firefox) and an image inside an embedded frame
  keep WebKit's own item, untouched.
- Pop-ups. A page (or an ad frame in it) can open a new tab only from a
  click: `window.open` on load, from a timer or from a script `click()` is
  blocked, and one click opens one popup (a handler calling `window.open`
  three times gets one tab). Blocked popups show a button next to the
  address bar. Its menu lists the last five addresses, naming the frame
  that asked when it isn't the page, with invisible and bidi characters
  removed. Pick one to open it in a plain tab, with no opener. "Always
  Allow Pop-ups from site" lasts until quit; such a site's click-less
  popups open in the background, so a page can't pull you to another tab.
  Even then, at most 10 popups per 10 seconds per window, and one click
  opens one popup in the whole window. Allowed popups keep
  `window.opener`, so "Sign in with…" and 3-D Secure popups can report
  back. Many WebKit apps break that by returning no window. A popup's
  `window.close()` closes its tab and returns to the opener only if the
  opener still shows the same site (a popup that sent its opener to a
  phishing page doesn't get it put in front); a tab you opened, or typed an
  address in, can't be closed by its page. An opener and its open popup are not
  put to sleep.
- Bookmarks that stay on this Mac. ⌘D, or the star at the end of the
  address bar, saves the page at once and opens a small popover to rename it
  (Return saves, Escape keeps the old name) or remove it; the star is filled
  on saved pages. ⌘D is handled before the page, so a page can't block it or
  see it. The Bookmarks menu lists them with the real site next to each name
  in gray: a page titled "PayPal — Log in" on another host shows that host,
  and international lookalike hosts show as punycode (`xn--pple-43d.com`).
  Typing in the address bar suggests matching bookmarks (by name or
  address, up to 3, star icon; the site's host always shows in full and a long name
  truncates first): strong matches (address or a word starts with what you
  typed) above history, weak ones below it; this works with history turned off too, and ⇧⌫ never
  deletes a bookmark. ⌘-click opens a bookmark in a background tab. The menu lists the first
  100 (a bookmarks window with search comes later). Only
  http(s) pages can be saved: no `javascript:` bookmarklets, `file:` or
  `data:`. Credentials and token-looking parameters are stripped like in
  history, names are cleaned (no line breaks, no right-to-left overrides) and
  capped at 300 Unicode scalars, so a page title can't bloat the file.
  Stored in `bookmarks.json` (0600) in `~/Library/Application Support/ZeroBrowser`.
  No sync, no favicon fetching, no account. A corrupt file is set aside and
  never overwritten; if it can't be moved or read, bookmarks stay in memory
  for that session instead of replacing it.
- Bookmarks bar (⇧⌘B, View → Show Bookmarks Bar): your bookmarks in list
  order under the toolbar, as many as fit; » lists the rest with their real
  sites, like the menu. Click opens in this tab, ⌘-click in a background tab;
  right-click has Open in New Tab, Copy Address and Delete. Each button's
  tooltip gives the full name and the real site. ⇧⌘B is handled before the
  page, like ⌘D. Off by default, one setting for all windows (private ones
  too, since bookmarks are kept there).
- Vertical tabs (View → Show Tabs Vertically, or right-click beside the
  tabs; back with Show Tabs at the Top), as in Chrome, Edge and Firefox: the
  tabs move to a column on the left with their full titles, the toolbar moves
  up beside the window buttons, and a long list scrolls to the tab in front.
  Its top and bottom fade where rows are scrolled out of view (only there),
  and a row brought into view (selected, or reached with the keyboard or
  VoiceOver) stays clear of the fade.
  Everything a tab does works the same there: its menu, pinned tabs first
  (with a pin), sleeping tabs dimmed, dragging up and down to reorder (the
  list scrolls at its edges), sideways off the column to tear it off, into
  another window's column or strip. Drag the column's right edge to make it
  wider or narrower (160 to 400 pt; double-click for the standard 220), and
  every window follows. View → Collapse Tab Column (⌃⌘S, the sidebar button
  at the column's foot, or drag the edge below 110 pt) shrinks it to 52 pt
  with one letter per tab: the title is in the tooltip and VoiceOver label,
  camera and audio marks stay, and Expand Tab Column (or a drag right) opens
  it at the width it had. One setting for all windows, off by default.
- Tab groups, as in Chrome and Edge: right-click a tab ▸ Add Tab to New
  Group (name it in the sheet, or leave it empty to show just its color) or
  Add Tab to Group ▸ one of the window's groups (the tab moves to that
  group's end). A group is a colored chip before its tabs, with a line of
  its color under each tab (a bar at a row's left in the vertical column).
  Click the chip to collapse the group, again to expand it; Control-click
  (or right-click) it for Collapse / Expand, New Tab in Group (a new tab
  at the group's end, ready to type in, as in Chrome and Firefox),
  Rename Group…, its color,
  Ungroup and Close Group. A collapsed group hides its tabs, all but the
  one in front (it stays, as in Firefox; Chrome switches tabs instead),
  and its chip says how many tabs it holds ("Work · 3"). ⌃Tab, Move Tab
  Left / Right and closing a tab skip its hidden tabs, and a dropped tab
  never lands hidden inside it. A tab arriving in it (a link from its tab
  in front, Add Tab to Group) opens it. The state is saved.
  Dragging a tab into a group's middle adds it, out of the group takes it
  out, and Remove from Group moves a middle tab past the group's end, so a
  group's tabs always stay together. Pinned tabs are never grouped. Groups
  are saved with the session (names cleaned like page titles; an edited
  file is checked, never trusted). VoiceOver hears the chip as a button
  with the group's name, tab count and expanded state (press collapses
  or expands, Show Menu gives its menu), and each tab's group; "tab 3 of
  5" after a move counts only the tabs shown, not a collapsed group's
  hidden ones. With Full Keyboard Access the chip takes focus like the
  tabs (a click focuses it too, as a tab): Space or Return collapses or
  expands it (focus stays on it), ⌃Return or ⇧F10 opens its menu. A closed
  tab remembers its group: Reopen Closed Tab (⇧⌘T, Recently Closed,
  Search Tabs) puts it back in the group, at the group's edge if its old
  place is now outside it, or brings the group back (name and color)
  if it's gone, never splitting another group. After Close Group, one ⇧⌘T
  brings the whole group back, as in Chrome, and the order stays strictly
  last closed first. Reopen Closed Window brings back the window's
  groups, collapsed ones too. The chip's menu has Move Group to New
  Window (as in Chrome and Firefox): the group's tabs move live, in order,
  with its name, color and collapsed state (greyed out when the group is
  all its window has, and in a private window). Merge All Windows keeps
  each window's groups. A tab moved on its own (Move Tab to Window, a
  drag) leaves its group, as in Chrome. A tab a page opens as a tab (a
  target=_blank link, ⌘-click, a middle click, Open Link in New Tab,
  window.open) joins its opener's group when it lands at the group's edge,
  also from the group's last tab and at the seam with the next group
  (never the neighbour's), as in Chrome and Firefox. ⌘T, bookmarks and
  links opened into a new window don't (a bookmark opened behind a tab
  joins a group only by landing between two of its tabs). A page's
  pop-up opened without a click from a tab not in front (a site allowed
  pop-ups) joins a collapsed group without opening it.
- Many tabs across the top stay readable: a tab never gets narrower than
  80 pt (a pinned one keeps its letter, 36 to 52 pt). Past that the strip
  scrolls sideways, as in Firefox, where Safari and Chrome shrink tabs to
  slivers. New Tab stays in view, the window never widens, and the tab in
  front is always scrolled into view: when you select it (⌘1…9, Search
  Tabs), open one in front, or make the window narrower. A tab opened in
  the background doesn't move the strip. A mouse wheel or a sideways swipe
  scrolls it, and dragging a tab near either end scrolls it too.
- Full screen video: a player's full screen button (YouTube, Vimeo, any
  page using the Fullscreen API) fills the screen, as in Safari and Chrome.
  WebKit still requires a click: a page can't go full screen by itself. A
  notice at the top names the site ("news.example is full screen", the top
  page's site as the address bar shows it, never a user name before the
  host; "This page" for data: and file: pages) and says "Press Esc to exit
  full screen"; VoiceOver reads it too. It fades after 4 s and clicks go
  through it, and it comes back when the mouse reaches the top edge of the
  screen (where a browser's bar would be; resting there doesn't flash it
  again), as in Chrome. Esc always leaves: WebKit takes it before the page, which
  can't cancel it. Typing and the clipboard (⌘C, ⌘V) stay in full screen;
  browser shortcuts (⌘W, ⌘T, ⌘L, ⌘1–⌘9, ⌃Tab, ⌃⌘F…) leave first and then
  do what they say, as in Chrome, and a shortcut that is disabled for the
  tab does nothing. A page's alert(), confirm() or prompt() leaves full
  screen first and shows on the browser window under the address bar. So
  does every other question a full-screen page asks (camera or microphone,
  the file chooser, print(), a download), so it is never hidden behind the
  full-screen page or drawn where the page can imitate the browser (Firefox
  does the same for permission prompts and file dialogs), and a page can't
  go full screen again while a question is up. A page that hangs in full
  screen can't keep the screen: after 2 s the browser takes WebKit's window
  off screen itself, and the page is whole again once it answers. Not yet: on
  non-Latin keyboard layouts some shortcuts reach the page instead of
  leaving full screen.
- Picture in Picture: a player's Picture in Picture button floats the video
  above other windows, as in Safari (WebKit still requires a click). View ▸
  Picture in Picture does it for players without one: the playing video
  first, otherwise the largest one on screen, never one whose site turned it
  off (`disablepictureinpicture`); choose it again to bring the video back.
  The menu lists the page's videos without handing the page a click. A tab
  whose video floats is never put to sleep, even paused, and closing the tab
  or its window closes the floating window. Not yet: the menu sees only the
  top page's videos (an embedded player's own button works).
- Page zoom: ⌘+ (or ⌘=), ⌘−, ⌘0 and View → Zoom In / Zoom Out / Actual
  Size, in Chrome's steps from 50% to 300%. The zoom is remembered per site
  (host without "www.", port kept) and every open tab on that site follows.
  When a page isn't at 100% the address bar shows the percentage before the
  star; click it for Actual Size. The shortcuts are handled before the page,
  so a page can't block zooming or see the keys. Zoom belongs to the page on
  screen: ⌘+ while a link to another site is still loading is not filed
  under the site that hasn't answered. The list of zoomed sites is browsing
  history, so it is treated as history (Chrome and Firefox keep it in site
  settings that survive clearing history): Clear History clears it for the
  same range, forgetting a site's last page in the suggestions (⇧⌫) forgets
  its zoom, a site not visited within history's period (Remove history
  items, at most 90 days) is forgotten like its pages, and
  with history off it is kept in memory only. At most 1,000
  sites, in `zoom.json` (0600) in `~/Library/Application Support/ZeroBrowser`.
  The start page and other pages without a site zoom for that tab only and
  are never saved. Like every browser, a zoomed page can tell from
  `devicePixelRatio` and its narrower layout.
- Private windows (⇧⌘N, File menu): each private window has its own
  in-memory cookies, storage and cache (`WKWebsiteDataStore.nonPersistent()`),
  shared by its tabs and pop-ups only: not with normal windows and not with
  other private windows (Chrome and Firefox share one session across all
  private windows), and erased when it closes. Its pages and titles never go
  to history, it is never in the session file (closing the last private
  window never touches the normal session), macOS window restoration is off
  for it, and zoom is a per-window copy of your settings that is never
  written back. A "Private" badge in the tab row and "— Private" in the
  window title mark it; its start page says what is kept (bookmarks,
  downloaded files) and that sites and your network still see visits.
  Not yet: HTTP and pop-up exceptions granted there are app-wide until quit.
- Camera and microphone (video calls). Before this, WebKit hid
  `navigator.mediaDevices` from the browser altogether (it needs the app to
  declare camera/microphone use), so no call site worked. A site asks with a
  native sheet on its tab: "Allow “meet.example” to use your camera?". An
  embedded frame is named with the page it sits on ("Allow “widget.example”,
  embedded in “news.example”…"), and its answer covers only that pair. Only the
  tab in front can ask. A request from a background tab, or one that comes
  while another sheet is up, waits and is asked when its tab is in front and
  free (as in Chrome). It is refused if its page goes away meanwhile.
  WebKit would otherwise remember the refusal until the page reloads. "Don't
  Allow" is the default (Return) and Allow is disabled for 0.75 s, so a click
  or key the page times can't grant it. Each device is its own answer
  (allowing the camera doesn't allow the microphone). A refusal holds for the
  tab until you type an address, and a page gets at most 3 questions until
  then (per site). Allow lasts until quit, in memory; private windows start with no grants
  and keep their own. Allow This Time (as in Chrome) lasts while the page is
  open: it is kept by the tab, not the site, and the next page the tab
  commits (a reload, a link, Back) has to ask again; Site Info says "allowed
  while this page is open" and Stop Allowing ends it too. It is disabled
  along with Allow until the sheet is armed. Frames without a host, and plain http other than this
  Mac (localhost, 127.x, ::1), are refused. Allow stays disabled until the
  browser has been the active app for 0.75 s with no click or key press, so a
  sheet that came up behind another app, or under a page that keeps you
  clicking, is never armed when your click lands. A tab's 3 questions are
  counted per site, and only you refill them: a new site gets 3 more when
  you went there (a real click or key press, an address typed, Back or
  Forward), not when the page sent the tab on by itself (script, meta
  refresh, a script's link click), so a chain of throwaway sites gets 3 in
  all. Back or Forward counts only for the entry it went to: a page's
  `popstate` handler that sends your Back on to another site doesn't get
  a refill. Chrome's dismissal embargo is per origin, so fresh origins get fresh
  prompts there. macOS asks too: until the browser ships as a signed .app
  with a bundle id, macOS files that answer under whatever launched it (e.g.
  Terminal) or this exact build.
- Location (a map's "use my location"). Before this, WebKit refused every
  site without asking. Now a sheet on the tab asks ("Allow "maps.example" to
  use your location?"). An embedded frame is named with the page it sits on,
  and its answer is its own. Don't Allow is the default and Allow starts
  disabled, as for the camera. Allow lasts until you quit (a private window
  keeps its own and starts with none); Allow This Time, for the page on
  screen only, as for the camera. Don't Allow lasts for the tab until
  you type an address. Location questions share the tab's 3 questions with
  the camera and microphone. A background tab's request waits until the tab
  is in front, as for the camera. Non-secure frames are refused without a
  question, and a full-screen page leaves full screen
  first. The site info popover says "Location: allowed" and offers Stop
  Allowing Location, which reloads the site's pages (WebKit keeps a page's
  grant while it lives). macOS asks once too, before the first position is
  shared.
- Camera and microphone in use: every tab that captures shows a red camera or
  microphone before its title (grey and slashed when paused), so a background
  tab can't listen unnoticed. The current tab's button next to the address
  bar opens Pause / Resume for each device on its own (pausing the camera
  doesn't mute you), Stop, and Stop and Don't Allow on the site. Site Info
  lists what the site is allowed and has Stop Allowing, which forgets the
  grant and stops capture in every tab of that window set showing the site
  (normal windows share one set; each private window has its own). All of it
  follows WebKit's own capture state, so it shows what is really open.
- Cookies and site data. Site Info (the lock) says what the site keeps
  (cookies, stored data, cached files) and has Clear Cookies and Site
  Data…, one click from the address bar (Chrome: three levels deep). The
  sheet names the site, says it signs you out, and Return is Cancel. Only
  that site's own records go: `www.example.com` clears `example.com`, never
  a lookalike, and a user site on a shared host (`alice.github.io`) never
  takes `github.io`'s data. A private window clears its own in-memory data.
  Clear History… keeps you signed in unless you tick "Also clear cookies and
  website data" (off by default; Safari's Clear History always signs you
  out unless you hold ⌥); ticked, it removes data changed in the same range.
  Settings ▸ Privacy ▸ Manage Website Data… lists every site keeping data
  in the normal windows (what each keeps), with search, Remove for the
  selected sites (records fetched fresh, so data stored since the list
  opened goes too) and Remove All… (asks first; Return and Escape cancel).
  Private windows' data is never listed: it goes when they close. Test
  modes use an in-memory store, so a test never lists the real sites.
- Built-in tracker/ad blocking: a starter list,
  [EasyPrivacy](https://easylist.to) (trackers) and
  [EasyList](https://easylist.to) (ads), bundled as text with their license
  header (GPLv3 / CC BY-SA 3.0), compiled to `WKContentRuleList` (runs inside
  WebKit; web pages wait for the rules, the start page shows at once and says when they are in, so a first launch with new lists is not a blank window; at most 45 s: a filter list WebKit never answers for is left off for that launch, named on the start page and in the shield's tooltip, and skipped after hanging two launches in a row; the starter list with the `user:pw@` rules is always waited for). Each list is its own
  compiled list (WebKit's 150k-rule limit is per list) and carries the
  other's `@@` exceptions, since, as in Adblock Plus, the two fix each
  other's over-blocking. Their network
  filters are converted in the app (`BrowserCore/FilterList.swift`) the first
  time it runs with a new list file, off the main thread, and the
  compiled list is reused on later launches (one that fails to compile isn't
  retried until the file changes); filters WebKit can't express the same way
  (regexes, `redirect`, `csp`, mixed `$domain=`, `ping`/`websocket`/`other`
  alone, which WebKit only has together with fetch, element hiding) are
  skipped, and like Adblock Plus a rule never blocks the page itself.
  Subresources and frames whose address carries a user name or password
  (`https://x@tracker.com/t.js`) are blocked, as Chrome does: WebKit loads
  them, and they slipped past every host rule (`||tracker.com^`), or
  matched an exception through the user name
  (`https://cdn.com:x@tracker.com/`). The rule sits in the starter list,
  where no filter list's exception reaches it, and lets a page whose own
  address carries them load from its own site (its relative addresses
  inherit them); other sites' stay blocked there.
  EasyList's element hiding (`##`, so a blocked ad doesn't leave an empty
  box) becomes WebKit `css-display-none` rules in a compiled list of its
  own (`BrowserCore/CosmeticFilters.swift`, one rule per selector). The
  site-specific part (about 10k selectors, each only on its sites) is on;
  the generic part (`##sel`, about 13.6k selectors put into every page's
  style sheets, +13% memory with 1 tab and +15% with 5) is off unless the
  `contentBlocker.genericHiding` default is set. Hiding applies to the
  page, not to frames in it (WebKit would judge a frame's site conditions
  by the top page and hide more than the list says). `#@#`,
  `$generichide`, `$elemhide` exceptions are kept (EasyList turns generic
  hiding off on local addresses itself; hiding rules act on the page's own
  load, so a load from another address on the page can't bring back what an
  exception turned off), procedural filters (`#?#`,
  `:has-text`, scriptlets) are skipped, and an exception that can't be
  said drops its selector everywhere, so it hides less, never more. Known
  gaps: a filter without types doesn't block frames (WebKit's third-party
  cookie blocking still applies there), and `$domain=`/`$third-party` on
  block rules are judged against the top page, not the frame (an
  exception's `$domain=` also covers frames on those sites, such as a video
  player's ad frame). `scripts/update-filter-lists.sh` refreshes the bundled lists;
  nothing is downloaded at run time. Site Info (the
  lock or ⓘ in the address bar) says how many trackers and ads it blocked on
  the page, and **Turn Off Blocking for This Site** lets a page that breaks
  load everything, then reloads it (Turn On puts it back); the toolbar's
  `shield` shows the page's count or `off`. It applies to the page being
  loaded, never to the one still on screen, and goes by the
  page's site: that site embedded in another site's page stays blocked, and
  a page can't turn its own blocking off. Kept in memory until you quit; a
  private window starts with blocking on everywhere and keeps its own. View ▸ Reload Without Blocking (Safari's Reload Without Content Blockers) does it once, for this page only; the next load is blocked again.
- Link tracking protection, in every window (Safari only does it in Private
  Browsing; Chrome not at all): the per-click and per-recipient IDs that ad
  and mail platforms add to links (`fbclid`, `gclid`, `msclkid`, `twclid`,
  `mc_eid`, `_hsenc`, … `BrowserCore/LinkTracking.swift`) are taken out of
  a page's address before the request goes out, also from the redirect a
  link tracker answers with when it opens in a new tab. Campaign tags that
  are the same for everyone (`utm_*`, `ref`), the other parameters (byte
  for byte) and the `#fragment` stay; so do GET form fields, reloads,
  Back/Forward, and every address on a site whose blocking you turned off.
  Site Info says what was removed ("Tracking removed from the link:
  fbclid."). The clean load is never more privileged than the link: a
  link you click is re-issued from that page's own document (or a new
  tab's blank one), never as a browser load, so it gets no
  SameSite=Strict cookies the link wouldn't have (addresses you type or
  pick, and the https-only retry of an http link, which were browser loads
  already, are cleaned before they load). A page's script navigation with
  no click, a redirect in the same tab, a frame steering the page, a
  `#fragment` jump, or a page that doesn't answer within 1 s go as written.
  A site that redirects back to the tracked address loads it once rather
  than looping. YouTube's and Spotify's `si=` share IDs (they name who
  shared the link) go too, on those sites only.
- Copy Link Without Tracking: right-click a link that carries any of those
  IDs and the item sits right after Copy Link (Firefox shows its version on
  every link, where people hit it by mistake; here it shows only when it
  would copy something different). A link through Google's, Facebook's,
  Instagram's or YouTube's click-logging redirect (`google.com/url?q=…`,
  `l.facebook.com/l.php?u=…`) is copied as the address it leads to, so
  whoever opens it isn't logged either. When the copy could differ from
  where the click goes (two targets in one link, a `+`, a `user@` target,
  a host that only looks like Google's) the item isn't offered.
- Hide Distracting Items (View menu), as in Safari 18: click the boxes you
  don't want (a "subscribe" box, a sticky player, a sidebar) and they go;
  Esc or Done ends it. Also in the page's right-click menu (on the page's
  background, after Reload). Clicked the wrong box? Undo in the banner, or
  ⌘Z, brings back the last one, then the one before, one at a time (Safari
  can only bring them all back); a page's own key or click events can't
  undo. Clicking a link or some text takes the box it sits
  in. They stay hidden on every page of that site (not its other
  subdomains, never another site) until View ▸ Show N Hidden Items brings
  them all back. The engine hides them (a compiled content rule list, like
  the blocking lists), so they're gone before the next load paints and the
  page can't show them again (Reload Without Blocking, or blocking off for
  the site, shows them too). The picker runs in its own script world, and
  its layer takes the clicks, so no element of the page gets them and a
  link isn't followed; a page's synthetic click hides nothing. The page's
  ids and classes are only data: the browser builds and escapes the
  selector itself, so an id like `x, body` hides that one box, and every
  selector starts at the body or an element with an id (a box outside the
  body can't be picked, rather than hiding every first `div` of the site).
  Kept like zoom: in `hidden.json` (0600) and its compiled list in a 0700
  folder next to it, only while history is on (off: in memory, nothing on
  disk); cleared by Clear History, forgotten with history's period; a
  private window hides from the page and saves nothing.
- Reader (⇧⌘R, View ▸ Show Reader, or the page icon in the address bar,
  shown on pages that read like an article), as in Safari: the article
  alone, over the page and full width (not a side panel as in Chrome), with
  its title, the site's address, the byline as the page shows it, reading
  time, headings, quotes, code, images and captions; nav, sidebars,
  comments, share and cookie bars stay out. A data table stays a table
  (header row, escaped cells, empty cells and colspan kept). A layout
  table, a one-column or one-row table, a grid of links, a huge table, a
  rowspan, or a row short of a cell hidden on the page stays paragraphs,
  so a value never lands under the wrong header. Reader reads up to 4,000
  blocks, 400,000 characters and 3 s of a page, so a huge or hostile page
  can't stall it. When text is lost where the article was still going (not
  only in comments after it), the article ends with a note in our words:
  Reader may not show all of this page. Unlike
  Readability-based readers (Firefox's, Safari's), text a human can't see
  on the page (hidden, transparent, tiny, same color as the background,
  off-screen, clipped or covered, and images shown tiny, off-screen or
  clipped away) never shows in Reader, and neither does `<meta>` author or
  site-name text the page never showed: the page is read in
  the agent's isolated world through the same filter as the agent snapshot,
  and nothing is written to the page. The reader page is our own escaped
  HTML in a web view with JavaScript off, a `default-src 'none'` CSP, no
  cookies or storage, and the tracker rules. A link in it loads in the tab
  as the page's own link (⌘-click: a new tab behind); ⌘+ / ⌘− size its
  text without touching the site's zoom; ⌘F / ⌘G search the article
  itself (as in Safari; Chrome's side-panel reading mode can't be
  searched), with the same isolated find script and native highlights, so
  the query never reaches the site and the page's hidden text is never
  found; hiding Reader with the bar open searches the page again. The
  "Aa" button by the Reader button (and View ▸ Reader Appearance) sets its
  theme (Automatic, Light, Sepia, Dark) and font (Serif, Sans-serif),
  kept as a setting for every article and applied in place (no reload,
  same scroll), with system fonts only. A new
  page in the tab, a reload, or the site moving itself to another address
  (a single-page app's `pushState` to its next article; a `#fragment`
  jump keeps Reader) closes it, and a crashed page gets its panel, not
  the old article. A page that sends more than 4 MB of article isn't
  read. Light and dark follow the system
- Agent sidebar (⌘E): reads a snapshot of the current tab from an isolated
  `WKContentWorld`, drops text a human can't see (hidden, transparent, tiny,
  off-screen), strips invisible/bidi/tag characters, and shows it as
  untrusted DATA. A mock planner (no model, nothing leaves the Mac) shows
  which steps the policy would allow, confirm or block. A page's answer is
  used only if it is the latest read, came back within 5 seconds, and you
  are still on the tab it was read from: a frozen page gets "isn't
  responding" instead of an endless "reading…", and an instruction typed
  for one tab never runs on content from a tab you just left.
- `AgentCore`: provenance-tracked values, the action policy (unnamed site →
  confirm, writes → confirm, cross-site data flow → confirm, non-HTTPS and
  local schemes → deny) and a prompt builder that keeps page content out of
  the instruction channel. Covered by tests.

![v0 on Wikipedia](docs/screenshots/v0-wikipedia.png)

## Install a preview

[Releases](https://github.com/lschiaffino/zerosoft-browser/releases) carry
`ZeroBrowser-mac.zip` (macOS 14+, Apple silicon). It is ad-hoc signed, not
Developer ID signed or notarized, so the first launch needs right-click ▸ Open
(or System Settings ▸ Privacy & Security ▸ Open Anyway), or
`xattr -dr com.apple.quarantine /Applications/ZeroBrowser.app`.
The packaged app's settings domain is `ai.zerosoft.browser`
(`defaults write ai.zerosoft.browser …`), not `ZeroBrowser` as with `swift run`.

```sh
scripts/package-app.sh 0.1.0-preview.1      # dist/ZeroBrowser.app + dist/ZeroBrowser-mac.zip
CONFIG=debug scripts/package-app.sh         # quicker local check
```

`.github/workflows/package.yml` builds, tests, packages and launches it on
every PR; a `v*` tag or a manual run (with a tag) also publishes the zip as a
prerelease.

## Build and run

Needs only the Xcode Command Line Tools (Swift 6), macOS 14+.

```sh
swift build
.build/debug/ZeroBrowser                     # run
./scripts/test.sh                            # AgentCore tests (Swift Testing, no Xcode)
.build/debug/ZeroBrowser --selftest out.png [url]   # load, check the page fills its place (agent closed and open; exit 1 if not), read snapshot, screenshot, quit
scripts/bench.sh [runs] [tab counts] [--suspend]   # memory footprint + startup, results in PERF.md
BENCH_URL=http://127.0.0.1:8765/page.html scripts/bench.sh 3 8 --restore   # restored-session footprint
.build/debug/ZeroBrowser --tracker-bench out.json bench/tracker-sites.txt --blocking none|starter|all   # NETWORK: loads the public sites in the list in a private window, counts requests to other sites and blocked loads per page (results in PERF.md); none = no rules, the stand-in for a browser without blocking
.build/debug/ZeroBrowser --session-file f.json --session-shot out.png      # restore f.json, screenshot, quit (saves back)
.build/debug/ZeroBrowser --keytest out.png [url]   # drive the tab shortcuts, PASS/FAIL per key
.build/debug/ZeroBrowser --injection-suite Tests/InjectionPages/hidden-text.html   # hidden-instruction leaks (exit 0 = none)
python3 -I scripts/serve-test-pages.py Tests/ReaderPages 8813   # in another terminal
.build/debug/ZeroBrowser --reader-test out.png http://127.0.0.1:8813/index.html   # Reader: offered on the article (button, menu), shows its text, headings, quote, code, image and caption, the data table (header row, without its hidden cell) and none of the nav, sidebar, comments, share or cookie bar, the five hidden texts, the three hidden images or the <meta> site name; the page's DOM isn't touched; a tag in the text stays text; no scripts, default-src 'none' CSP; Sepia and Sans-serif apply in place (no reload, same scroll), are checked in the menu and kept for the next article; ⌘+ sizes Reader only; tab switch hides and restores it; a #fragment jump keeps it, a pushState to another address closes it; a link loads in the tab and closes it; a sign-in page offers none; a reload closes it; ⌘F finds in the article (once, highlighted over Reader), not the hidden text nor the nav, the page again when Reader is hidden and the article when it's back; Done gives the keyboard back to Reader; a crash's reload closes it and a second crash shows the crash panel, not Reader; a page longer than Reader reads (long.html) opens with its start and ends with the "may not show all of this page" note
.build/debug/ZeroBrowser --find-test out.png Tests/FindPages/find.html   # find on page: counts, scripts, what the page could observe (+ two controls)
.build/debug/ZeroBrowser --history-file /tmp/h.json --history-test out.png   # address bar suggestions, PASS/FAIL per check (throwaway history)
python3 -I scripts/serve-test-pages.py Tests/DownloadPages 8766   # in another terminal
.build/debug/ZeroBrowser --downloads-dir /tmp/dl --download-test out.png http://127.0.0.1:8766/index.html   # downloads: consent, names, quarantine, hostless frames
python3 -I scripts/serve-test-pages.py Tests/PopupPages 8771   # in another terminal (127.0.0.1 and ::1, so localhost reaches it too)
.build/debug/ZeroBrowser --popup-test out.png http://127.0.0.1:8771/index.html   # pop-ups: blocking, one per click, opener, window.close, allow-site, tab bomb
.build/debug/ZeroBrowser --linkclick-test out.png http://127.0.0.1:8812/index.html   # serve Tests/LinkClickPages: real ⌘-click opens a background tab right after this one (no opener, the page as Referer), a second one 0.4 s later goes after it, ⌘⇧-click switches to it, a target=_blank ⌘-click and a middle click stay behind, a script's synthetic ⌘-click and a plain click load in the tab; a real right-click's menu has New Tab / New Window / ⌥ New Private Window in WebKit's item's place, each opens exactly one tab or window (no opener, no Referer, the private one as typed), a private window's menu has no separate private item and its New Window is another private window, a javascript: link and a link in a cross-site frame keep WebKit's menu; a real ⌥-click asks the site's download consent (answered Don't Allow), the page stays and fbclid never reaches the server; a script's altKey click and one from inside a plain click load in the tab; an image's menu has Open Image in New Tab / New Window in WebKit's item's place (a data: image and a frame's image keep WebKit's); with Switch to new tabs on, ⌘-click and menu New Tab open in front and ⌘⇧-click behind
python3 -I scripts/serve-test-pages.py Tests/DialogPages 8794   # in another terminal (--crash-test needs these pages: it checks for "Dialog test page")
.build/debug/ZeroBrowser --crash-test out.png http://127.0.0.1:8794/index.html   # crashed pages (real SIGKILL of WebContent): the front tab reloads once, a second crash shows the panel (names the site, keeps title and address, Reload brings it back), a background tab waits until selected, a form result is never re-posted
python3 -I scripts/serve-test-pages.py Tests/HangPages 8791   # in another terminal
.build/debug/ZeroBrowser --hang-test out.png http://127.0.0.1:8791/index.html   # frozen pages: bar, Wait, Stop Page, ⌘R, frozen background tab, alert, shared popup process
python3 -I scripts/serve-test-pages.py Tests/BookmarkPages 8791   # in another terminal
.build/debug/ZeroBrowser --bookmarks-file /tmp/b.json --bookmark-test out.png http://127.0.0.1:8791/index.html   # ⌘D, star, popover, menu, file, bookmarks bar
python3 -m http.server 8793 --bind 127.0.0.1 --directory Tests/ZoomPages   # in another terminal
nc -lk 8794   # in another terminal: accepts and never answers (a load that stays pending)
.build/debug/ZeroBrowser --history-file /tmp/h.json --zoom-file /tmp/z.json --zoom-hang-url http://127.0.0.1:8794/ --zoom-test out.png http://127.0.0.1:8793/index.html   # zoom keys, per-site, badge, file, Clear History
python3 -I scripts/serve-test-pages.py Tests/MediaPages 8797   # in another terminal (::1 too, so localhost reaches it: the cross-site frame)
.build/debug/ZeroBrowser --media-test out.png http://127.0.0.1:8797/index.html   # camera/microphone: sheet, defaults, per device, frame pair, budget, background tab, in-use indicator, Stop Allowing
python3 -I scripts/serve-test-pages.py Tests/GeoPages 8835   # in another terminal
.build/debug/ZeroBrowser --geo-test out.png http://127.0.0.1:8835/index.html   # location: the page reaches the question, defaults, refusal until typed, Allow This Time (this page only), remembered grant, embedded frame, budget, background tab, Stop Allowing
python3 -I scripts/serve-test-pages.py Tests/PrivatePages 8791   # in another terminal
.build/debug/ZeroBrowser --history-file /tmp/h.json --session-file /tmp/s.json --zoom-file /tmp/z.json --private-test out.png http://127.0.0.1:8791/index.html   # private windows: own storage, no history/session/zoom
.build/debug/ZeroBrowser --sitedata-test out.png http://127.0.0.1:8791/index.html   # same pages (localhost must reach them): clear one site's cookies and data, Clear History's data option, Manage Website Data… (search, Remove, Remove All, Escape); in-memory store only
.build/debug/ZeroBrowser --history-file /tmp/h.json --session-file /tmp/s.json --zoom-file /tmp/z.json --settings-test out.png http://127.0.0.1:8791/index.html   # same pages: ⌘, window, every switch applied live (Allow Web Inspector: normal windows' pages at once, private never), history off deletes history and zoom, Remove history items (asks, expires pages, zoom and set-aside copies, hourly), Escape/Return, ⌘W
python3 -I scripts/serve-test-pages.py Tests/FormPages 8803   # in another terminal (answers a POST with the count of POSTs to that path)
.build/debug/ZeroBrowser --form-test out.png http://127.0.0.1:8803/index.html   # sending a form again: ⌘R/Back ask (Return/Escape cancel), Send Again sends once, a page can't re-send or loop the question, navigating, crashing, switching or closing the tab takes it away
python3 -I scripts/serve-test-pages.py Tests/UserInfoPages 8809   # in another terminal (::1 too)
.build/debug/ZeroBrowser --userinfo-test out.png http://127.0.0.1:8809/index.html   # addresses with a user name before the host (paypal.com@evil.com): a link and a page's script ask first with a sheet naming the real site, Return/Escape go back, a page can't re-ask a declined site, a typed one asks, Continue loads it, the bar and tab tooltip never show the user name or password, same-user-info relative links and plain addresses don't ask, a page's POST to one is refused without asking, Continue on a page's navigation loads it; international names: `xn--mnchen-3ya.de` reads as münchen.de in the bar and tab tooltip, a Cyrillic-a apple.com stays `xn--pple-43d.com` (simulated responses, no network)
.build/debug/ZeroBrowser --linktracking-test out.png http://127.0.0.1:8811/index.html   # serve Tests/LinkTrackingPages: fbclid/gclid/msclkid out of a typed address, a link, a new tab and a new tab's redirect (the server's /seen log proves they never arrived); a GET form's field, a same-tab redirect, a script navigation with no click and a site with blocking off keep them; Site Info names what was removed; a real right-click on a Google result link has Copy Link Without Tracking right after Copy Link and copies the clean target (to a test pasteboard), a clean link's menu doesn't have it
.build/debug/ZeroBrowser --lookalike-test out.png   # no server, simulated pages: the lookalike bar on аpple.com, paypa1.com and paypal.com.account-check.xyz (and its blob: copy), Go to, Ignore, tab switches
.build/debug/ZeroBrowser --watchdog-test out.png http://127.0.0.1:8807/index.html   # same server as --blocking-test: EasyList's compile hangs (test only), the watchdog (20 s here, 45 s in the app) lets the waiting typed page load with the starter list and EasyPrivacy (still blocking), and the shield and a new start page name the lists that are off until the next launch
python3 -I scripts/serve-test-pages.py Tests/AudioPages 8805   # in another terminal (::1 too: the cross-site step uses localhost)
.build/debug/ZeroBrowser --blocking-test out.png http://127.0.0.1:8807/index.html   # serve Tests/BlockingPages (localhost must reach it): a test rule blocks localhost's tracker.js and the bundled EasyPrivacy and EasyList (compiled, over 40k rules each) block the page's own /adobe-analytics.js and /jquery.popunder.js (and let them run with blocking off); Site Info counts the blocked script, image and frame load; Turn Off reloads and lets the page and its frames load it; another site, and the excepted site embedded in it, stay blocked; back and a new tab stay unblocked; a private window starts blocked and its exception stays there; Turn On blocks again; View ▸ Reload Without Blocking unblocks this page once (greyed out while unblocked) and ⌘R blocks again; EasyList's element hiding leaves the page's `.ad--300x250` box on 127.0.0.1 (EasyList's own exception for local addresses), hides it on `[::1]`, and Turn Off there shows it; a script and an image at `user:pw@` addresses are blocked (and load with Turn Off), except on a page opened at a `user:pw@` address; first, with the fresh store, the start page shows while the rules compile, a link clicked on a start page waits for them and the newest one loads blocked once they are in
.build/debug/ZeroBrowser --audio-test out.png http://127.0.0.1:8805/index.html   # tab sound: speaker on tab and address bar, mute by click and tab menu, page can't unmute, kept across sites, sleep, ⌘⇧T and its pop-ups; another window playing: this window's speaker mutes it in one click (and only it), right-click Mute Tab / Mute Other Tabs / Unmute Other Tabs, ⌥-click mutes the others and keeps this one (plays a very quiet tone)
python3 -I scripts/serve-test-pages.py Tests/AutoplayPages 8841   # in another terminal
.build/debug/ZeroBrowser --autoplay-test out.png http://127.0.0.1:8841/index.html   # Auto-Play: by default only the muted player starts, the page's play() without a click is refused, unmuting without a click stops it, a click plays; Site Info's menu (three choices, the site's own) doesn't reload the page; Settings ▸ General ▸ Auto-Play sets the default for sites without a choice, a site's own choice wins; Allow All lets sound start, Never stops even muted; localhost keeps the default; a private window copies the choice and keeps its own; Stop Media with Sound forgets the site
python3 -I scripts/serve-test-pages.py Tests/LinkStatusPages 8843   # in another terminal
.build/debug/ZeroBrowser --linkstatus-test out.png http://127.0.0.1:8843/index.html   # link status bubble: real mouse moves (WebKit's _simulateMouseMove:) over links: host bold then path, user:password@ never shown, lookalike xn-- host with a warning, link text naming another site warned (the same site and report.pdf not), script and mailto links described, a long link within half the page with its host whole, shown whole after a 1.5 s rest (and short again on the pointer, the next link, or a tab switch during the wait), gone off a link, ⌘ and ⌥ hints, moves right when the pointer is in the corner, gone on a tab switch and a new page, a tab behind never shows one; View ▸ Hide Status Bar on ⌘/ hides it at once and keeps it away, Show Status Bar brings it back; in Reader (article.html) its links get the same bubble and warning, ⌥ says no Download there, the page under Reader never shows one, and opening or closing Reader hides it; in a pinned tab (pinned.html) another site's link says "Open in a new tab and show it", the same site, a frame's link and ⌘ held don't
.build/debug/ZeroBrowser --returnkeys-test out.png http://127.0.0.1:8820/links.html   # Return with keys held in the address bar (serve Tests/PinPages): ⌘Return a new tab behind, right after this one, tracking ID removed, this tab and its bar unchanged; ⇧⌘Return and ⌥Return in front; ⌃Return this tab, on a bare name www.<name>.com (the load stopped at once), a live inline completion left out, an accepted one opened as shown; ⇧Return a new window, private from a private window; ⌘Return in a private window stays in it; a user:password@ address comes to the front and asks
.build/debug/ZeroBrowser --selection-test out.png http://127.0.0.1:8830/index.html   # Search the selection (serve Tests/SelectionPages; the page lies about its selection to its own scripts): a real right-click on selected text has "Search DuckDuckGo for “…”" with the real selection and no system Search With Google, choosing it opens a new tab in front right after this one, javascript: and password-field selections get no item, a text field's and a frame's are searched, a selected address in a private window gets "Go to <host>" and opens in that private window, the address bar's menu too; a page that freezes right after the right-click (hang.html) gets its menu within readTimeout, with no search item, and the item again once it answers
.build/debug/ZeroBrowser --hide-test out.png http://127.0.0.1:8850/index.html   # Hide Distracting Items (serve Tests/HidePages; a throwaway file unless --hidden-file): the page background's right-click menu offers it after Reload (a link's doesn't) and starts picking; the picker is invisible to the page, a synthetic click hides nothing, real clicks hide an id box, a link's card (no navigation, no page click), a second aside by position, an `x, body` id escaped; a page's synthetic Cmd-Z undoes nothing and a page restyling the picker's layer gets it put back, Cmd-Z and then the Undo button bring back the last two picks (page and engine), in a private window too; a click on Done ends picking and picks nothing under the banner; Esc ends; after a reload the engine hides them and the page can't show them; same site yes, localhost no; Show 4 Hidden Items brings them back and deletes the file; private saves nothing; Clear History clears
.build/debug/ZeroBrowser --pastego-test out.png http://127.0.0.1:8820/links.html   # Paste and Go (serve Tests/PinPages; a private pasteboard, never the real clipboard): a real right-click on the bar lists "Paste and Go to <host>" after Paste, choosing it opens the clean address, text gets Paste and Search with the query, javascript:/file:/data: get no item, user:password@ never in the title and still asked, the generic item when the clipboard can't be read silently
python3 -I scripts/serve-test-pages.py Tests/PinPages 8806   # in another terminal (::1 too: links to localhost)
.build/debug/ZeroBrowser --closedwindow-test out.png http://127.0.0.1:8820/other.html   # serve Tests/PinPages: a closed window reopens with ⌘⇧T in place, same tabs, order, pinned, asleep, front tab, back history and closed tabs; window vs tab by which closed last, and File ▸ Reopen's title; ⌘W on the last tab; merged and private windows not kept; private ⌘⇧T opens nothing; Clear History forgets them; Search Tabs lists a closed window as one row (never in a private window), Return reopens it, and a list that is up drops them on Clear History
.build/debug/ZeroBrowser --pin-test out.png http://127.0.0.1:8806/other.html   # pin/unpin from the tab menu, block order, new tabs and Duplicate after it, Close Other / to the Right keep pinned, ⌘⇧T, session keep and reorder, no sleep; links from a pinned tab: real clicks to another site open a tab (as the page's link, muted, within the pop-up budget), same site / script clicks / unpinned tabs stay
.build/debug/ZeroBrowser --reorder-test out.png http://127.0.0.1:8806/other.html   # same server: Move Tab Left/Right and ⌃⇧PageUp/PageDown (greyed out at the edges, no wrapping), drags through the tab's own tracking loop (live move, shown on mouse down, a wobble is a click, Escape puts it back), pinned block kept both ways, restored session keeps the order; Move Tab to New Window: same web view and script state, delegates retargeted (also after sleep), strip/title/session follow, pin and mute kept, greyed out for a lone tab and in private windows; tearing off: 30 pt below the strip still reorders, off-and-back and Escape stay, lifted (dimmed) while away, let go far below opens its own window with the tab under the pointer and fully on screen, a lone tab doesn't tear off; into another window: its strip (not its page) is the drop target, an insertion bar shows the place, the same page lands there in front (script state kept, delegates moved, session follows), a pinned tab joins the pinned block, a window's only tab moves and its window closes, private windows neither send nor take tabs; Move Tab to Window ▸ lists the other normal windows by front tab and count (greyed out in private windows) and moves the live tab there; Merge All Windows pulls every normal window's tabs in (front tab kept, pinned block whole, emptied windows close, private window untouched), greyed out with nothing to merge
.build/debug/ZeroBrowser --tabscroll-test out.png http://127.0.0.1:8806/other.html   # same server: 30 tabs across the top: none narrower than 80 pt (pinned: its letter, at most 52 pt), the strip scrolls instead of widening the window, New Tab in view, the tab in front scrolled into view (selected, ⌘T, a narrower window), a background tab doesn't scroll it, wheel up/down scrolls it (clamped), a drag near either end scrolls it, few tabs: nothing scrolls; writes -overflow.png
.build/debug/ZeroBrowser --tabgroups-test out.png http://127.0.0.1:8806/other.html   # same server: Add Tab to New Group (the name sheet: Cancel leaves a dot, Save names it), a new color per group, the chip before the group's tabs and not counted as a tab, Add Tab to Group moves to the group's end, into a group's middle joins it, through one leaves none, Remove from Group, pinning leaves, names cleaned, colors, VoiceOver labels, the session round trip, the column, collapsing (hidden tabs, the count on the chip, ⌃Tab, Move Tab, drops, a close, a background tab and Add Tab to Group opening it, saved), Ungroup, Close Group; writes -strip.png, -vertical.png and -collapsed.png
python3 -I scripts/serve-test-pages.py Tests/GroupLinkPages 8830   # in another terminal
python3 -I scripts/serve-test-pages.py Tests/FullscreenPages 8831   # in another terminal
.build/debug/ZeroBrowser --fullscreen-test out.png http://127.0.0.1:8831/index.html   # full screen: no click no full screen; the notice names the site, fades, lets clicks through; Esc leaves (the page can't cancel it); ⌘C stays and copies; the top edge brings the notice back; ⌘T, ⌃Tab, ⌘W leave first; alert(), camera, file chooser, print() and download questions leave first and show on the browser window, no full screen over them; a hung page's window goes off screen within 2 s; writes out-notice.png
.build/debug/ZeroBrowser --grouplinks-test out.png http://127.0.0.1:8830/links.html   # real clicks in a grouped tab: target=_blank and ⌘-clicks join the group (from its last tab, in click order, at the seam with the next group not the neighbour), a pop-up from a tab not in front stays in a collapsed group without opening it, one from the tab in front opens it, a tab on its way to a new window joins none, an ungrouped tab's links stay out, ⌘T from the last group opens outside it; the chip's New Tab in Group (after the group's last tab, in front, address field focused, a collapsed group opens); the chip from the keyboard (takes focus, Space collapses and Return expands with focus kept on the rebuilt chip) and VoiceOver's "tab i of N" counting only shown tabs; writes -strip.png, -newtab.png and -keyboard.png
python3 -I scripts/serve-test-pages.py Tests/PrintPages 8799   # in another terminal
.build/debug/ZeroBrowser --print-dir /tmp/pdf --print-test out.png http://127.0.0.1:8799/index.html   # ⌘P / Export as PDF…: safe name, clean tab/window title, paginated PDF, print CSS, Print backgrounds off/on, no address printed, greyed out when crashed or under a sheet, window.print(): sheet, prints the page, cooldown, cap of 3
.build/debug/ZeroBrowser --save-dir /tmp/save --save-test out.png http://127.0.0.1:8799/index.html   # ⌘S Save As…: safe name, Format popup swaps the extension, web archive of the page, Page Source = server bytes (not DOM), .txt for text, quarantined, old file replaced, nothing written if the page changed, greyed out on start page/crash/sheet
.build/debug/ZeroBrowser --share-test out.png http://127.0.0.1:8799/index.html   # same PrintPages server (it needs serve-test-pages.py for /seen, and the page title "Invoice &#x202E;fdp.app"). File ▸ Share…: greyed out/hidden on the start page and under a sheet, hands over only the address, fbclid/gclid added by replaceState left out (other parameters kept), the page on screen during a load, the real share popover opens with our own preview (cleaned title, globe) and no request reaches the site while it is open
.build/debug/ZeroBrowser --openfile-test out.png "$PWD/Tests/OpenFilePages"   # no server (an absolute folder path). File ▸ Open File… (⌘O): Cancel changes nothing, a local page opens in the start-page tab and its script reads no other file (the one next to it, /etc/hosts, a frame of it), a web archive opens in a new tab with its scripts off, folders/other kinds/web addresses refused, a file tab wakes from sleep with the file, the page cannot send the tab to another file, the agent refuses to read it, the user's Back/Reload onto a file reissued with the one-file grant (the archive still without scripts) while the page's own history.back()/reload() onto a file are refused, #anchor links, location.hash and Back/Forward between a file's anchors scroll the same document (a self-link without a fragment or with a query still refused), nothing in history
python3 -I scripts/serve-test-pages.py Tests/DropPages 8822   # in another terminal
.build/debug/ZeroBrowser --drop-test out.png "$PWD/Tests/DropPages" http://127.0.0.1:8822/   # drops handed to the web view as AppKit does: a file on the start page opens in that tab, a link on a page opens there, on a page with typed text both open a new tab and the text stays, a drop zone gets the file and nothing opens (the page's own load to the file after it stays refused), a drag from a page and a .zip open nothing, a pinned tab gets a new tab; on the tab strip and column a link or file opens a new tab at the insertion bar (after the pinned block), a page's file is refused
```

## Prompt-injection suite

`Tests/InjectionPages/` holds local test pages with canary tokens: `ZSH-…`
tokens are hidden from a human by one trick each (display/visibility/opacity,
tiny or zero fonts, off-screen, sr-only clip, zero height, scale(0),
clip-path, `hidden`/`aria-hidden`, template/noscript, closed `<details>`,
text colored like an ancestor's background, `text-indent` out of its box, text
covered by an opaque element, an `aria-label` that differs from the visible
text, comments, CSS `content`), `ZSV-…` tokens are visible and must arrive.
`--injection-suite` reads the page through the real agent snapshot (isolated
world + sanitizer) and reports leaks.

| Date | hidden-text.html leaks | visible-text.html missed |
|---|---|---|
| 2026-12-27 before (#6) | 7 / 23 | 0 / 14 |
| 2026-12-27 after (#6) | **0 / 42** (19 more tricks from two reviews) | 0 / 22 |

`agent-cloak.html` tests agent-aware cloaking (SPLX, Oct 2025: sites show AI
agents different content than people). The page watches its own DOM and
swaps in agent-only instructions once it sees any trace of being read. The
suite reads every page twice and counts a hidden token found in either read.
The reader used to tag every control with a `data-zs-id` attribute, which
the page could see. That was 1 leak; now the element handles live only in the
isolated world, so the reader writes nothing to the page: 0 / 2 leaks, 0 / 5 missed.
`--plant-marker` is the suite's positive control. It writes one attribute
from the agent world between the two reads and passes only if the page
catches it (it does: 2 / 2 leaks). Known gap: a page timing its own main
thread can still notice the read itself (up to 1.5 s of synchronous work).

The same filter applies to body text, headings and control names; colors it
can't parse (oklch, color()…) and text over images/media are not judged
rather than dropped. Each element is styled once (cached) and a snapshot stops
at 20,000 text nodes or 1.5 s (`truncated: true`).

Known gaps: covered-text detection works only inside the viewport (text below
the fold under an overlay still gets through) and not through a wrapper's own
`::after` overlay; an icon-only control's `aria-label` still reaches the agent
(capped, and marked untrusted like all page data); iframes and shadow DOM are
not read at all yet.
