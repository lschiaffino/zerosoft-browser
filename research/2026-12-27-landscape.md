# Landscape research — 2026-12-27

Notes gathered with web search. Vendor numbers are marked as such; treat them as
directional, not proof.

## 1. Agentic browsers

### Perplexity Comet
- Aug 2025: Brave showed indirect prompt injection — a hidden instruction in a
  Reddit comment made Comet's "summarize" act for the attacker (read email,
  exfiltrate OTP). Root cause: page content passed to the model mixed with the
  user's request. Fix disputed; Brave said it stayed exploitable.
  https://brave.com/blog/comet-prompt-injection/ ·
  https://www.theregister.com/2025/08/20/perplexity_comet_browser_prompt_injection/
- Oct 2025: "unseeable" injections in screenshots (near-invisible text read by
  OCR/vision), and a navigation-based injection in Fellou. Brave: systemic
  problem for the whole category.
  https://brave.com/blog/unseeable-prompt-injections/
- Guardio/Brave audits: phishing and malicious-code exposure.
  https://www.tomshardware.com/tech-industry/cyber-security/perplexitys-ai-powered-comet-browser-leaves-users-vulnerable-to-phishing-scams-and-malicious-code-injection-brave-and-guardios-security-audits-call-out-paid-ai-browser
- Dec 2026: class-action style suit alleging browsing data kept flowing to
  Perplexity after the user turned the setting off.
  https://www.malwarebytes.com/ru/blog/privacy/2026/12/comet-users-say-their-private-searches-went-to-perplexity-anyway
- Reviewers: >4 GB RAM with a couple of tabs when using AI features; people go
  back to Brave. https://maketecheasier.com/perplexity-ai-comet-browser

### OpenAI ChatGPT Atlas
- Omnibox (URL + prompt in one box) abused for injection right after launch;
  hidden instructions in Google Docs / clipboard steer the agent.
  https://www.malwarebytes.com/pt/blog/news/2025/10/openais-atlas-browser-leaves-the-door-wide-open-to-prompt-injection
- OpenAI's CISO: prompt injection is a "frontier, unsolved security problem";
  Dec 2025 OpenAI said it is unlikely to ever be fully solved.
  https://fortune.com/2025/12/23/openai-ai-browser-prompt-injections-cybersecurity-hackers/
- Simon Willison: remaining risks "insurmountably high".
  https://fortune.com/2025/10/23/cybersecurity-vulnerabilities-openai-chatgpt-atlas-ai-browser-leak-user-data-malware-prompt-injection/
- Axios on privacy (memories, keychain opt-in).
  https://www.axios.com/2025/10/28/atlas-chatgpt-openai-web-browser-security-privacy

### The Browser Company: Arc → Dia (Atlassian, $610M, Sep 2025)
- Arc shut down 2026-12-22, accounts deactivated, data deleted in 30 days.
  Users angry, ask for Arc to be open-sourced.
  https://techcrunch.com/2026/10/22/arc-browser-sunsets-december-22-as-the-browser-company-doubles-down-on-dia/
- Dia: praised for design and speed; criticized as "a chat window with a
  browser", "sketchy" to trust as main browser, and for dropping Arc's power
  features (now re-adding vertical tabs, focus mode).
  https://dev.to/sidtalesara/arc-browser-is-dead-and-dia-isnt-the-answer-a-deeply-frustrated-honest-review-21e8 ·
  https://every.to/vibe-check/vibe-check-dia-update
- Lesson: users fear a beloved browser being killed by a pivot/acquisition →
  open source + local data is a trust argument.

### Brave Leo agentic browsing
- Best-in-class safeguards to copy: opt-in, agent runs in a **separate,
  isolated profile** (own cookies/logins/cache), visually distinct UI, cannot
  reach main profile, settings pages, non-HTTPS or Safe-Browsing-flagged sites,
  plus an "alignment check" model verifying each action matches user intent.
  Brave itself says risks cannot be fully eliminated.
  https://brave.com/blog/ai-browsing/ ·
  https://www.privacyguides.org/news/2025/12/12/brave-adds-experimental-agentic-ai-browsing-feature/

### Opera Neon, Edge Copilot Mode, Genspark, Fellou, Sigma
- Neon: subscription (~$20/mo), invite-only, agent tasks flaky in tests.
  https://www.engadget.com/ai/operas-new-fully-agentic-browser-can-surf-the-web-for-you-145035874.html ·
  https://www.thurrott.com/cloud/web-browsers/328065/opera-neon-first-impressions
- Edge Copilot Mode: opt-in, good at tab awareness/chat, weak at acting.
- Genspark: "autopilot" workflows; French comparison reports security flaws.
  https://www.journaldunet.com/intelligence-artificielle/1545063-comparaison-de-4-navigateurs-agentiques/
- Fellou: shows a visual plan before running (good UX idea); navigation
  injection found by Brave.
- Sigma publishes its own RAM benchmarks (vendor).
  https://www.sigmabrowser.com/blog/browser-ram-benchmark-20-tabs

**Pattern across the category:** users like "do it for me" in demos, but
reviews converge on (a) injection/security fear, (b) data going to the vendor's
cloud, (c) RAM bloat (all Chromium), (d) subscription fatigue, (e) flaky actions.

## 2. Secure / light browsers

- **Orion (Kagi)**, WebKit, 1.0 for macOS Nov 2025. Claims 2–3x less memory
  than mainstream browsers (vendor), zero telemetry, built-in blocking, runs
  ~70% of Chrome/Firefox extensions via its own WebExtensions port.
  https://help.kagi.com/orion/why-orion/memory-usage.html ·
  https://blog.kagi.com/orion ·
  https://appleinsider.com/articles/25/11/26/hands-on-kagis-orion-browser-is-a-surprisingly-good-alternative-to-safari
- **Safari**: lowest memory in most Mac tests; best battery on Apple Silicon.
  2026 test, 50 tabs, M1: Chrome 9.2 GB vs Safari 4.7 GB.
  https://cleanmymac.com/blog/firefox-vs-chrome-ram-usage
- **Brave**: Chromium + built-in Shields (adblock in Rust). Own benchmark on an
  8 GB M2 Mac mini: Brave ~1.2 GB vs Chrome ~1.75 GB (vendor).
  https://brave.com/blog/brave-outperforms-other-browsers/
- **LibreWolf / Mullvad Browser**: Firefox hardened forks; anti-fingerprinting
  (resistFingerprinting / Tor uplift), no telemetry. Privacy at the cost of
  convenience (breakage, no sync).
- **Ladybird**: independent engine, alpha on 2026-11-23 for macOS/Linux; still
  crashes, many sites break. Beta planned 2027. Interesting long-term, not a
  base for a product today.
  https://ladybird.org/ · https://www.ghacks.net/2026/11/27/ladybird-browser-enters-alpha-bringing-a-fourth-independent-engine-to-the-web/

Why lighter than Chrome: WebKit on macOS shares system frameworks and the
OS-tuned memory compressor, uses fewer helper processes, and Apple tunes it for
battery (timers coalescing, App Nap, hardware decode). Content blocking removes
a large share of scripts per page, which is often the biggest single win.

## 3. Engine options (feasible on this machine)

| Option | RAM | Extensions | Security model | App Store | Effort | Notes |
|---|---|---|---|---|---|---|
| **Swift + WKWebView** | lowest on Mac | WKWebExtension API (macOS 15.4+) — Safari-style WebExtensions | WebKit multi-process, Apple patches via OS updates | yes | low-medium | What Orion does. Engine updates come with macOS, not with us. Some sites (Google OAuth edge cases) treat it as Safari — fine. |
| Chromium via CEF | high | no Chrome Web Store natively | Chromium sandbox; we must ship Chromium updates every ~4 weeks | hard | high | Binary ~200 MB, security patch treadmill. |
| Electron | high | partial | same as CEF + Node surface | hard | medium | Wrong tool for a browser. |
| Tauri (wry) | WKWebView on Mac | none | same as WKWebView | possible | medium | Adds Rust/JS layers without benefit for a browser. |
| Servo | unknown, not tuned | none | young | no | high | Embedding work aimed at single-webview apps; not production-ready. |
| Fork Chromium (Brave/Arc route) | high | full | full | hard | impossible here | Needs 100+ GB disk, 16+ GB RAM, large team. |

WKWebExtensionController: https://developer.apple.com/documentation/webkit/wkwebextensioncontroller
(used by the open-source Nook browser: https://deepwiki.com/nook-browser/Nook/5.6-browser-extensions-system)

## 4. Prompt-injection defenses worth building on

- Simon Willison, Dual LLM pattern: a privileged planner never sees untrusted
  text; a quarantined model reads pages and returns only typed values.
- **CaMeL** (Google DeepMind, 2025): extracts control flow from the trusted
  user query; untrusted data can never change which tools are called;
  capability/provenance tracking enforces policies. 67% of AgentDojo tasks with
  provable security. https://arxiv.org/abs/2503.18813 ·
  https://simonwillison.net/2025/Apr/11/camel/
- "Design Patterns for Securing LLM Agents against Prompt Injections" (2025):
  plan-then-execute, action-selector, context minimization.
  https://arxiv.org/pdf/2506.08837
- Brave: isolated agent profile + alignment checker + no access to sensitive
  surfaces.
