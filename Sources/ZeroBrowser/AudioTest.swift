import AppKit
import BrowserCore
import WebKit

/// `ZeroBrowser --audio-test out.png http://127.0.0.1:PORT/index.html`
/// (serve Tests/AudioPages). Plays a quiet tone made in the page and checks:
/// the tab and the address bar show a speaker only while sound plays; the
/// speaker mutes the tab and the page can't undo it; the mute stays across
/// navigation and sleep; the tab menu mutes a background tab; unmuting
/// clears it. Prints PASS/FAIL per check, exits 0 only if all pass.
final class AudioTest {
    let controller: BrowserWindowController
    let output: URL
    let page: URL
    private var failures = 0

    init(controller: BrowserWindowController, output: URL, page: URL) {
        self.controller = controller
        self.output = output
        self.page = page
    }

    private func check(_ ok: Bool, _ name: String) {
        print("audio-test: \(ok ? "PASS" : "FAIL") \(name)")
        if !ok { failures += 1 }
    }

    private func button(_ tab: Tab?) -> NSButton? {
        guard let tab, let i = controller.tabs.firstIndex(where: { $0 === tab }) else { return nil }
        let b = controller.tabButtons
        return b.indices.contains(i) ? b[i] : nil
    }

    /// Whether the tab's button shows a mark; nil (a FAIL either way) when
    /// the tab has no button.
    private func hasMark(_ tab: Tab?) -> Bool? { button(tab).map { $0.image != nil } }

    private func audioBit(_ tab: Tab?) -> Bool? {
        guard let wv = tab?.liveWebView, let s = PageAudio.mutedState(wv) else { return nil }
        return s & PageMuteBits.audio != 0
    }

    func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        DispatchQueue.main.asyncAfter(deadline: .now() + 90) { [weak self] in
            print("audio-test: FAIL timed out"); self?.failures += 1; self?.finish()
        }
        check(PageAudio.isAvailable, "WebKit has the page audio calls")
        load(TestPages.fresh(page)) { [self] in quiet() }
    }

    private func quiet() {
        let tab = controller.current
        check(controller.audioButton.isHidden, "silent page: no speaker in the address bar")
        check(hasMark(tab) == false, "silent page: no speaker on the tab")
        check(tab.map { controller.tabMenu(for: $0).items.contains { $0.title == "Mute Tab" } } == true, "tab menu offers Mute Tab")
        play(tab) { [self] in playing(tab) }
    }

    /// Starts the tone (evaluateJavaScript counts as a user gesture) and
    /// waits for WebKit to report sound.
    private func play(_ tab: Tab?, then: @escaping () -> Void) {
        tab?.liveWebView?.callAsyncJavaScript("return await startTone()", in: nil, in: .page) { [self] r in
            check((try? r.get()) as? String == "playing", "the page plays its tone (\((try? r.get()) ?? "error"))")
            waitFor({ tab?.audio.isPlaying == true }, "WebKit reports the tone", then)
        }
    }

    private func playing(_ tab: Tab?) {
        check(tab?.audio.isPlaying == true, "WebKit reports the tab is playing audio")
        check(!controller.audioButton.isHidden, "playing: the speaker shows in the address bar")
        check(controller.audioButton.toolTip == "Playing audio. Click to mute; ⌥-click to mute other tabs.", "the speaker says what a click does (\(controller.audioButton.toolTip ?? "-"))")
        check(hasMark(tab) == true, "playing: the tab shows a speaker")
        check(button(tab)?.toolTip?.contains("Playing audio") == true, "the tab's tooltip says it")
        check(audioBit(tab) == false, "not muted yet")
        shoot(suffix: "-playing") { [self] in
            controller.audioButton.performClick(nil)
            after(0.5) { [self] in muted(tab) }
        }
    }

    private func muted(_ tab: Tab?) {
        check(tab?.isMuted == true, "a click on the speaker mutes the tab")
        check(audioBit(tab) == true, "WebKit has the page muted")
        check(!controller.audioButton.isHidden && controller.audioButton.toolTip == "Tab muted. Click to unmute.",
              "the speaker stays, crossed out (\(controller.audioButton.toolTip ?? "-"))")
        check(hasMark(tab) == true && button(tab)?.toolTip?.contains("Tab muted") == true, "the tab says it is muted")
        check(tab.map { controller.tabMenu(for: $0).items.contains { $0.title == "Unmute Tab" } } == true, "tab menu offers Unmute Tab")
        tab?.liveWebView?.evaluateJavaScript("[toneAudio.paused, tryToUnmute()]") { [self] v, _ in
            let a = v as? [Any]
            check((a?.first as? Bool) == false, "the page still plays (it isn't paused, only silenced)")
            after(0.5) { [self] in
                check(audioBit(tab) == true && tab?.isMuted == true, "the page unmuting its own audio element doesn't undo the mute")
                // WebKit keeps reporting a muted page as playing; the
                // crossed speaker shows either way (TabAudio: muted wins).
                check(tab?.audio.symbol == "speaker.slash.fill", "the muted tab shows the crossed speaker while the page plays")
                shoot(suffix: "-muted") { [self] in navigate(tab) }
            }
        }
    }

    /// To another site (localhost vs 127.0.0.1: WebKit swaps the page's
    /// process), then a window the muted page opens.
    private func navigate(_ tab: Tab?) {
        var c = URLComponents(url: page.deletingLastPathComponent().appendingPathComponent("other.html"), resolvingAgainstBaseURL: false)
        c?.host = "localhost"
        guard let other = c?.url else { check(false, "other site URL"); return finish() }
        load(other) { [self] in
            check(tab?.committedURL?.host == "localhost", "the tab is on another site")
            check(tab?.isMuted == true && audioBit(tab) == true, "the mute stays when the tab goes to another site")
            check(!controller.audioButton.isHidden, "a muted tab keeps its crossed speaker on a silent page")
            let before = controller.tabs.count
            tab?.liveWebView?.evaluateJavaScript("window.open('/other.html?popup=1'); 1") { [self] _, _ in
                waitFor({ self.controller.tabs.count > before }, "the page's window opens") { [self] in
                    let popup = controller.tabs.first { $0 !== tab }
                    check(popup?.isMuted == true && audioBit(popup) == true, "a window the muted page opens is muted too")
                    if let popup { controller.close(popup, remember: false) }
                    if let tab, controller.current !== tab { controller.select(tab) }
                    after(0.3) { [self] in background(tab) }
                }
            }
        }
    }

    /// A second tab plays; the first (muted, silent) sleeps and wakes muted;
    /// the tab menu mutes the background player.
    private func background(_ first: Tab?) {
        load(TestPages.fresh(page), newTab: true) { [self] in
            let second = controller.current
            check(second !== first && second?.isMuted == false, "a new tab isn't muted")
            play(second) { [self] in
                check(controller.audioButton.toolTip == "Playing audio. Click to mute; ⌥-click to mute other tabs.", "the new tab's speaker is its own")
                guard let first else { check(false, "first tab"); return finish() }
                first.suspend(canSleep: { true }) { [self] slept in
                    check(slept && first.isSuspended, "the muted silent tab goes to sleep")
                    controller.select(first)
                    after(1.0) { [self] in
                        check(!first.isSuspended && audioBit(first) == true, "it wakes up still muted")
                        check(hasMark(second) == true, "the background tab playing sound keeps its speaker")
                        let item = controller.tabMenu(for: second!).items.first { $0.title == "Mute Tab" }
                        if let item, let action = item.action { NSApp.sendAction(action, to: item.target, from: item) }
                        after(0.5) { [self] in
                            check(second?.isMuted == true && audioBit(second) == true, "Mute Tab in the menu mutes a background tab")
                            check(controller.current === first, "and doesn't switch to it")
                            guard let second else { return finish() }
                            controller.close(second)
                            controller.reopenClosedTab(nil)
                            let back = controller.current
                            check(back !== first && back?.isMuted == true, "a muted tab closed and reopened (⇧⌘T) is still muted")
                            after(1.0) { [self] in
                                check(audioBit(back) == true, "and WebKit has its page muted")
                                if let back { controller.close(back, remember: false) }
                                unmute(first)
                            }
                        }
                    }
                }
            }
        }
    }

    private func unmute(_ tab: Tab) {
        let item = controller.tabMenu(for: tab).items.first { $0.title == "Unmute Tab" }
        if let item, let action = item.action { NSApp.sendAction(action, to: item.target, from: item) }
        after(0.5) { [self] in
            check(!tab.isMuted && audioBit(tab) == false, "Unmute Tab unmutes")
            check(controller.audioButton.isHidden && hasMark(tab) == false, "unmuted and silent: no speaker")
            otherWindow(tab)
        }
    }

    // MARK: Other tabs (Safari's speaker for the rest)

    /// Another window plays while this page is silent: this window's
    /// speaker offers to mute it; one click does, and nothing else.
    private func otherWindow(_ first: Tab) {
        guard let app = NSApp.delegate as? AppDelegate else { return finish() }
        let w2 = BrowserWindowController(initialURL: TestPages.fresh(page))
        app.show(w2)
        waitFor({ w2.current?.liveWebView?.isLoading == false && w2.current?.url != nil }, "the other window's page loads") { [self] in
            let t2 = w2.current
            play(t2) { [self] in
                waitFor({ [self] in !controller.audioButton.isHidden }, "this window's speaker shows") { [self] in
                    check(controller.current === first && first.audio.showsMark == false, "this page is silent")
                    check(!controller.audioButton.isHidden && controller.audioButton.toolTip == "Other tabs are playing audio. Click to mute them."
                          && controller.audioButton.accessibilityLabel() == "Mute other tabs",
                          "another window plays: this window's speaker offers to mute it (\(controller.audioButton.toolTip ?? "-"))")
                    check(hasMark(first) == false, "this window's tab shows no speaker of its own")
                    shoot(suffix: "-others") { [self] in
                        controller.audioButton.performClick(nil)
                        after(0.5) { [self] in muted(others: t2, first: first, w2: w2) }
                    }
                }
            }
        }
    }


    private func muted(others t2: Tab?, first: Tab, w2: BrowserWindowController) {
        check(t2?.isMuted == true && audioBit(t2) == true && !first.isMuted && audioBit(first) == false,
              "one click mutes the other window's tab, not this one")
        check(controller.audioButton.isHidden, "nothing left to hear: this window's speaker goes")
        check(!w2.audioButton.isHidden && w2.audioButton.toolTip == "Tab muted. Click to unmute.", "the muted tab's own window shows it muted")
        // This page plays too (back on the tone page): the speaker's menu.
        load(TestPages.fresh(page)) { [self] in play(first) { [self] in menuAndOption(others: t2, first: first, w2: w2) } }
    }

    private func menuAndOption(others t2: Tab?, first: Tab, w2: BrowserWindowController) {
        do {
            let menu = controller.audioMenu()
            let items = menu.items.map { "\($0.title)\($0.isEnabled ? "" : " (off)")" }
            check(items == ["Mute Tab", "Mute Other Tabs (off)", "Unmute Other Tabs"],
                  "right-click: Mute Tab, Mute Other Tabs (nothing else heard), Unmute Other Tabs (\(items))")
            if let item = menu.items.first(where: { $0.title == "Unmute Other Tabs" }), let action = item.action {
                NSApp.sendAction(action, to: item.target, from: item)
            }
            after(0.5) { [self] in
                check(t2?.isMuted == false && audioBit(t2) == false && t2?.audio.isAudible == true, "Unmute Other Tabs brings the other window's sound back")
                check(controller.audioMenu().items.first { $0.title == "Mute Other Tabs" }?.isEnabled == true, "now Mute Other Tabs is on")
                controller.audioButtonClicked(option: true)
                after(0.5) { [self] in
                    check(t2?.isMuted == true && !first.isMuted && first.audio.isAudible, "⌥-click mutes the other tabs and keeps this one playing")
                    mergeHeard(t2, first: first)
                }
            }
        }
    }

    /// A tab you can hear moves in from its window (Merge All Windows):
    /// this window's speaker counts it, behind the silent front page.
    private func mergeHeard(_ t2: Tab?, first: Tab) {
        guard let t2 else { check(false, "the other window's tab"); return finish() }
        first.liveWebView?.evaluateJavaScript("stopTone()")
        t2.setMuted(false)
        waitFor({ !first.audio.isPlaying && t2.audio.isAudible }, "this page stops, the other plays unmuted") { [self] in
            controller.mergeAllWindows(nil)
            after(0.5) { [self] in
                check(controller.tabs.contains { $0 === t2 } && controller.current === first, "the playing tab came in behind this one")
                check(!controller.audioButton.isHidden && controller.audioButton.toolTip == "Other tabs are playing audio. Click to mute them.",
                      "the speaker counts the tab that moved in (\(controller.audioButton.toolTip ?? "hidden"))")
                // The playing tab in front leaves for a window of its own: the
                // silent tab now in front still hears it.
                controller.select(t2)
                let w3 = controller.moveToNewWindow(t2)
                after(0.5) { [self] in
                    check(w3?.current === t2 && controller.current === first, "the playing tab moved out to its own window")
                    check(!controller.audioButton.isHidden && controller.audioButton.toolTip == "Other tabs are playing audio. Click to mute them.",
                          "the window it left still hears it (\(controller.audioButton.toolTip ?? "hidden"))")
                    finish()
                }
            }
        }
    }

    private func finish() {
        print("audio-test: \(failures == 0 ? "ALL PASS" : "\(failures) FAILED")")
        for t in controller.tabs { t.liveWebView?.evaluateJavaScript("stopTone && stopTone()") }
        let code: Int32 = failures == 0 ? 0 : 1
        DispatchQueue.main.async { exit(code) }
    }

    // MARK: Helpers

    private func shoot(suffix: String, then: @escaping () -> Void) {
        let base = output.deletingPathExtension().path
        let url = URL(fileURLWithPath: base + suffix + ".png")
        SelfTest.writeWindowPNG(of: controller, to: url) { error in
            if let error { print("audio-test: screenshot failed \(error)") } else { print("audio-test: wrote \(url.path)") }
            then()
        }
    }

    private func waitFor(_ cond: @escaping () -> Bool, _ name: String, tries: Int = 40, _ then: @escaping () -> Void) {
        if cond() { return then() }
        if tries == 0 { check(false, "\(name) within 4 s"); return then() }
        after(0.1) { [self] in waitFor(cond, name, tries: tries - 1, then) }
    }

    private func load(_ url: URL, newTab: Bool = false, then: @escaping () -> Void) {
        var done = false
        controller.onFinishLoad = { [weak self] _ in
            guard !done else { return }
            done = true
            self?.controller.onFinishLoad = nil
            self?.after(0.3, then)
        }
        if newTab { _ = controller.addTab(url: url) } else { controller.open(url, typed: true) }
    }

    private func after(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }
}
