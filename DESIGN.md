# zerosoft browser — design

Working name: **zerosoft browser** (see open decisions). Research and sources:
[research/2026-12-27-landscape.md](research/2026-12-27-landscape.md).

## 1. Positioning

Every AI browser so far (Comet, Atlas, Dia, Neon, Genspark, Fellou) is
Chromium, sends your browsing to a vendor cloud, and has been shown to obey
instructions hidden in web pages. Their own security leads say prompt
injection is unsolved. The privacy browsers (Orion, Brave, LibreWolf, Mullvad)
are safe but their agents are either missing or bolted on.

Our bet: **an agent you can leave on, because the browser assumes the page is
hostile.** Native, light, private by default, and the agent is fenced by
design, not by a better prompt.

### "Better than Chrome", measurably

Measured on this Mac mini (M-series, 8 GB) with a fixed script of 20 sites,
reported in `bench/` from v1 on. Targets:

| Metric | Chrome (baseline) | Target |
|---|---|---|
| RAM, 20 tabs, steady state (sum of physical footprint of all processes) | measure | ≤ 50% of Chrome |
| RAM per extra background tab after 10 min | measure | ≤ 40% of Chrome (tab suspension) |
| Cold start to first paint of start page | measure | < 300 ms |
| Battery: 1 h scripted browsing, energy impact (powermetrics) | measure | ≤ 70% of Chrome |
| Requests to third-party trackers on top 50 sites | measure | −90% (built-in blocking) |
| Telemetry requests from the browser itself | many | **0** |
| Data the agent sends off-device without explicit consent | n/a | **0 bytes** |
| Prompt-injection suite (our own + AgentDojo-style pages) | n/a | 0 unconfirmed side effects |

## 2. Engine: native Swift + WKWebView (recommended)

Reasons (detail in the research table):
- Lowest RAM and best battery on macOS — Safari/Orion consistently beat
  Chromium browsers on Mac.
- Engine security patches ship with macOS; we don't run a Chromium patch
  treadmill every 4 weeks with a tiny team.
- Builds on this machine in seconds (SwiftPM + Command Line Tools). Chromium
  or Firefox forks are impossible here (100+ GB disk, 16+ GB RAM).
- Extensions: `WKWebExtensionController` (macOS 15.4+) gives Safari-style
  WebExtensions; uBlock-class blocking we build in natively anyway.
- App Store possible (sandboxed), matching the zerosoft desktop plan.

Costs we accept: Mac first (iOS reuses most code; Windows/Linux would need a
different engine later — Ladybird is worth watching from its 2027 beta), and
some sites that sniff for Chrome.

Rejected: CEF/Electron (RAM, patch treadmill), Tauri (adds layers, same
engine), Servo (not production-ready for multi-tab browsing).

## 3. Agent architecture

Three hard rules, enforced in code (`Sources/AgentCore`), not in prompts:

1. **Trusted vs untrusted channels.** Only what the user types in the agent
   box (or clicks) is an *instruction*. Everything from a page — text, alt
   text, aria labels, titles, URLs, screenshots, PDFs, emails — is *data*,
   tagged `untrusted(origin)` and never concatenated into the instruction.
2. **Plan from the instruction, read with a quarantined model.** CaMeL /
   Dual-LLM style:
   - *Planner* (privileged) sees the user's instruction and a typed, minimal
     view of the page (element ids, roles, short labels capped and escaped)
     and emits a plan in a small DSL: `open(url)`, `click(el)`, `type(el,
     value)`, `extract(question) -> var`, `summarize(var)`.
   - *Reader* (quarantined, no tools) answers `extract` over untrusted text
     and returns typed values only (string/number/list), which flow as data.
     A reader output can never add steps to the plan.
   - Provenance: every value carries its origins; a policy check runs before
     each step (e.g. "a value from site A may not be typed into site B
     without confirmation").
3. **Consent gates.**
   - Acting on a site the user did not name in the instruction → confirm.
   - Any write action (submit, purchase, send, post, delete, download,
     permission prompt) → confirm, showing the exact effect.
   - Logged-in sessions: the agent works in an **isolated agent profile**
     (separate `WKWebsiteDataStore`, Brave's approach). Using the user's real
     session on a site requires explicit per-site consent, revocable, shown in
     the sidebar while active.
   - Never: settings pages, password manager, payment autofill, `file://`,
     non-HTTPS, blocklisted/phishing sites.
   - No data leaves the machine without consent: default model is local
     (Apple Foundation Models / MLX / Ollama); a cloud provider is opt-in per
     task and the sidebar shows what is being sent.

Page snapshot (v0 has it): a JS walker builds an accessibility-ish tree —
role, name, element id, href, input type — plus capped visible text. Hidden
and near-invisible text (`display:none`, zero opacity, tiny font, same color
as background, off-screen) is dropped or flagged, which kills the Brave
"unseeable" class. No screenshots go to the model by default.

UX: the plan is shown before it runs (Fellou's good idea), each step lights
up as it executes, one big Stop button, a log of every action per task.

## 4. Security & privacy model

- WebKit multi-process: each tab's content in its own WebContent process;
  the agent never runs JS in the page's world — we use an isolated
  `WKContentWorld`.
- Built-in content blocking with `WKContentRuleList` (compiled, runs in the
  engine, no extension overhead). v0 ships a starter list; v1 bundles
  EasyList/EasyPrivacy (network filters and element hiding), converted in
  the app once per list file, and updates signed lists.
- HTTPS-only by default with a one-click exception; third-party cookies off
  (WebKit ITP); fingerprinting surface reduced where WebKit allows.
- Zero telemetry. No account required. Crash reports opt-in, reviewed.
- Profiles = separate data stores; agent profile is one of them.
- Sandboxed app, hardened runtime, notarized.

## 5. Roadmap

**v0 (this repo, now):** Swift/AppKit shell: tabs, address bar with search,
back/forward/reload, built-in blocking, agent sidebar that reads a sanitized
snapshot of the current tab, AgentCore with the policy types and tests, mock
planner.

**v1 (6–8 weeks):** real planner + reader with a local model by default and
opt-in cloud; isolated agent profile; confirmations; EasyList conversion;
history, bookmarks, downloads, session restore, tab suspension; vertical tabs;
injection test suite; benchmarks vs Chrome in `bench/`; signed .app.

**v2:** WebExtensions via `WKWebExtensionController`; iOS/iPadOS app on the
same core; sync end-to-end encrypted; agent "routines" (scheduled, read-only
by default); integration with zerosoft apps (save to Notes, CRM, Track); App
Store submission.

## 6. Open decisions for the owner

1. **Name**: "zerosoft browser", "Zero", other?
2. **Engine**: confirm WKWebView (Mac-first) vs paying the Chromium cost for
   Windows/Chrome-extension reach.
3. **LLM provider**: local-first (Apple Foundation Models / Ollama) + which
   opt-in cloud (Claude, DeepSeek/OpenRouter like the zerosoft assistant)?
4. **Platforms**: Mac only for v1? iOS in v2? Windows ever?
5. **Business**: free + paid agent tier, or bundled with zerosoft plans?

### Decided by the owner

- **License: AGPL-3.0**, like zerosoft (`LICENSE`, 2026-12-27).
- **Public repository** on GitHub (2026-12-27). Releases, notarization, App
  Store uploads and published packages still need the owner each time.
