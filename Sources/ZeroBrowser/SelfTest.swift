import AppKit
import BrowserCore
import WebKit

/// `ZeroBrowser --selftest out.png [url]`: loads a page, opens the agent,
/// reads a snapshot, writes a screenshot of the window and quits. Used to
/// prove the build runs on machines where screen capture is unavailable.
final class SelfTest {
    let controller: BrowserWindowController
    let output: URL
    /// `--site-info`: open the address bar's site info popover instead of the agent.
    var siteInfo = false
    private var done = false
    /// Layout problems seen (PageGeometry); any one fails the run.
    private var layoutFailures = 0

    init(controller: BrowserWindowController, output: URL) {
        self.controller = controller
        self.output = output
    }

    func run() {
        controller.onFinishLoad = { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self?.afterLoad() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in self?.capture() }
    }

    private func afterLoad() {
        guard !done else { return }
        print("selftest: page loaded")
        controller.onFinishLoad = nil
        // Before the agent opens: with it open the split view had a width
        // even when the page had no left edge (#95), which hid the bug.
        checkPageGeometry("agent closed")
        if siteInfo {
            controller.showSiteInfo(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in self?.capture() }
            return
        }
        controller.showAgent()
        controller.sidebar.run(instruction: nil) { [weak self] in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self?.capture() }
        }
    }

    /// Writes a PNG of the window (chrome + current web view) to `output`.
    /// Works where `screencapture` is not allowed.
    /// `webImage`: a page snapshot taken earlier, for pages that can't
    /// answer one now (a JavaScript dialog blocks the page until it closes).
    static func writeWindowPNG(of controller: BrowserWindowController, to output: URL, webImage: NSImage? = nil,
                               completion: @escaping (Error?) -> Void) {
        guard let content = controller.window?.contentView, let wv = controller.current?.liveWebView else {
            completion(NSError(domain: "zerosoft", code: 2, userInfo: [NSLocalizedDescriptionKey: "no window or web view"])); return
        }
        content.layoutSubtreeIfNeeded()
        guard let rep = content.bitmapImageRepForCachingDisplay(in: content.bounds) else {
            completion(NSError(domain: "zerosoft", code: 3, userInfo: [NSLocalizedDescriptionKey: "no bitmap rep"])); return
        }
        content.cacheDisplay(in: content.bounds, to: rep)
        let webRect = wv.convert(wv.bounds, to: content)
        let snapshot: (@escaping (NSImage?, Error?) -> Void) -> Void = { done in
            if let webImage { done(webImage, nil) } else { wv.takeSnapshot(with: nil, completionHandler: done) }
        }
        snapshot { image, error in
            if let error { print("selftest: web snapshot error \(error)") }
            let size = content.bounds.size
            let final = NSImage(size: size)
            final.lockFocus()
            NSColor.windowBackgroundColor.setFill()
            NSRect(origin: .zero, size: size).fill()
            if let cg = rep.cgImage { NSImage(cgImage: cg, size: size).draw(in: NSRect(origin: .zero, size: size)) }
            image?.draw(in: webRect)
            // Native views over the page (crash panel, "isn't responding" bar)
            // go back on top of the page image.
            if let container = wv.superview, let i = container.subviews.firstIndex(of: wv) {
                for v in container.subviews[(i + 1)...] where v !== controller.findOverlay && !v.isHidden {
                    guard let vrep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { continue }
                    v.cacheDisplay(in: v.bounds, to: vrep)
                    vrep.draw(in: v.convert(v.bounds, to: content))
                }
            }
            // The strip's faded ends (a layer mask cacheDisplay doesn't draw).
            let strip = controller.tabStripScroll
            if !strip.isHiddenOrHasHiddenAncestor, strip.window != nil { strip.paintFadeForCapture(at: strip.convert(strip.bounds, to: content)) }
            // And the column's faded top and bottom (rect in the unflipped content view).
            let column = controller.tabColumnScroll
            if !column.isHiddenOrHasHiddenAncestor, column.window != nil { column.paintFadeForCapture(at: column.convert(column.bounds, to: content)) }
            // Find highlights are a native overlay over the web view.
            let overlay = controller.findOverlay
            if overlay.superview != nil { overlay.paintForCapture(at: overlay.convert(overlay.bounds, to: content)) }
            // Search Tabs (⇧⌘A) sits over the page.
            // cacheDisplay draws no material (and nothing at all in dark mode
            // without the view's appearance), so fill under it as it looks.
            if let ts = controller.tabSearch, ts.isShown, let trep = ts.bitmapImageRepForCachingDisplay(in: ts.bounds) {
                let r = ts.convert(ts.bounds, to: content)
                ts.effectiveAppearance.performAsCurrentDrawingAppearance {
                    NSColor.windowBackgroundColor.setFill()
                    NSBezierPath(roundedRect: r, xRadius: 10, yRadius: 10).fill()
                    ts.cacheDisplay(in: ts.bounds, to: trep)
                    trep.draw(in: r)
                }
            }
            // A sheet (e.g. the HTTPS-only question) is its own window: draw it
            // where AppKit shows it, top center.
            if let sheet = controller.window?.attachedSheet?.contentView,
               let srep = sheet.bitmapImageRepForCachingDisplay(in: sheet.bounds) {
                sheet.cacheDisplay(in: sheet.bounds, to: srep)
                let s = sheet.bounds.size
                let r = NSRect(x: (size.width - s.width) / 2, y: size.height - s.height - 30, width: s.width, height: s.height)
                // Resolve colors in the sheet's appearance (dark sheets are
                // drawn over a dark background, as on screen).
                sheet.effectiveAppearance.performAsCurrentDrawingAppearance {
                    NSColor.windowBackgroundColor.setFill(); r.fill()
                    srep.draw(in: r)
                    NSColor.separatorColor.setStroke(); NSBezierPath(rect: r).stroke()
                }
            }
            // The site info popover is its own window too: drawn under its button.
            if let (pop, anchor) = controller.siteInfoForCapture ?? controller.downloadsForCapture ?? controller.bookmarkForCapture,
               let prep = pop.bitmapImageRepForCachingDisplay(in: pop.bounds) {
                pop.cacheDisplay(in: pop.bounds, to: prep)
                let a = anchor.convert(anchor.bounds, to: content)
                let s = pop.bounds.size
                let r = NSRect(x: max(8, min(a.midX - s.width / 2, size.width - s.width - 8)), y: a.minY - s.height - 8, width: s.width, height: s.height)
                // Popovers are vibrant: semantic colors don't resolve offscreen.
                let dark = (controller.window?.effectiveAppearance ?? NSApp.effectiveAppearance).bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                pop.effectiveAppearance.performAsCurrentDrawingAppearance {
                    NSColor(white: dark ? 0.17 : 1, alpha: 1).setFill()
                    let path = NSBezierPath(roundedRect: r, xRadius: 10, yRadius: 10)
                    path.fill()
                    prep.draw(in: r)
                    NSColor.separatorColor.setStroke(); path.stroke()
                }
            }
            // The address bar suggestions are a child window too.
            if let (list, screenFrame) = controller.suggestions.viewForCapture, let win = controller.window,
               let lrep = list.bitmapImageRepForCachingDisplay(in: list.bounds) {
                list.cacheDisplay(in: list.bounds, to: lrep)
                let r = win.convertFromScreen(screenFrame)
                let dark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                list.effectiveAppearance.performAsCurrentDrawingAppearance {
                    NSColor(white: dark ? 0.17 : 0.98, alpha: 1).setFill()
                    let path = NSBezierPath(roundedRect: r, xRadius: 8, yRadius: 8)
                    path.fill()
                    lrep.draw(in: r)
                    NSColor.separatorColor.setStroke(); path.stroke()
                }
            }
            final.unlockFocus()
            guard let tiff = final.tiffRepresentation, let bmp = NSBitmapImageRep(data: tiff),
                  let png = bmp.representation(using: .png, properties: [:]) else {
                completion(NSError(domain: "zerosoft", code: 4, userInfo: [NSLocalizedDescriptionKey: "PNG encoding failed"])); return
            }
            do { try png.write(to: output); completion(nil) } catch { completion(error) }
        }
    }

    private func capture() {
        guard !done, controller.current != nil else { return }
        done = true
        print("selftest: capturing")
        Self.writeWindowPNG(of: controller, to: output) { [weak self] error in
            guard let self else { return }
            if let error { print("selftest: capture failed \(error.localizedDescription)"); self.finish(1); return }
            print("selftest: wrote \(self.output.path)")
            self.checkPageGeometry(self.siteInfo ? "site info open" : self.controller.sidebar.view.isHidden ? "agent closed" : "agent open")
            if let s = self.controller.sidebar.lastSnapshot {
                print("selftest: snapshot title=\(s.title) elements=\(s.elements.count) hiddenDropped=\(s.hiddenTextDropped) blocker=\(ContentBlocker.shared.ruleList != nil) rules=\(ContentBlocker.shared.ruleCount) err=\(ContentBlocker.shared.lastError ?? "none")")
            }
            self.finish(self.layoutFailures == 0 ? 0 : 1)
        }
    }

    /// The page starts where it should (the window's left edge, or right of
    /// the tab column) and the web view fills it.
    private func checkPageGeometry(_ when: String) {
        // The live one only: `webView` would wake a sleeping tab (a new, unplaced view).
        guard let content = controller.window?.contentView, let wv = controller.current?.liveWebView else {
            print("selftest: layout (\(when)) not checked: no live page"); return
        }
        content.layoutSubtreeIfNeeded()
        let page = controller.webContainer.convert(controller.webContainer.bounds, to: nil)
        let wvFrame = wv.convert(wv.bounds, to: nil)
        let column = controller.tabAxis == .vertical ? controller.tabColumn.convert(controller.tabColumn.bounds, to: nil).maxX : 0
        if let problem = PageGeometry.problem(pageMinX: Double(page.minX), pageWidth: Double(page.width), expectedMinX: Double(column),
                                              contentWidth: Double(content.bounds.width), webViewMinX: Double(wvFrame.minX),
                                              webViewWidth: Double(wvFrame.width)) {
            print("selftest: FAIL layout (\(when)): \(problem)")
            layoutFailures += 1
        } else {
            print("selftest: PASS layout (\(when)): page at x = \(Int(page.minX)), \(Int(page.width)) pt wide")
        }
    }

    private func finish(_ code: Int32) {
        DispatchQueue.main.async { exit(code) }
    }
}

/// `ZeroBrowser --session-file f.json --session-shot out.png`: after restoring
/// the session in `f.json`, waits for the selected tab, prints which tabs are
/// live or asleep, writes a screenshot and quits through the normal path (so
/// the session is saved back to `f.json`).
enum SessionShot {
    static func run(controller: BrowserWindowController, output: URL) {
        var done = false
        let capture = { [weak controller] in
            guard !done, let controller else { return }
            done = true
            let states = controller.tabs.map { ($0 === controller.current ? "*" : "") + ($0.isSuspended ? "asleep" : "live") }
            print("session-shot: windows=\(SessionManager.shared.currentSnapshot().windows.count) tabs=\(controller.tabs.count) [\(states.joined(separator: " "))]")
            SelfTest.writeWindowPNG(of: controller, to: output) { error in
                print(error.map { "session-shot: capture failed \($0.localizedDescription)" } ?? "session-shot: wrote \(output.path)")
                NSApp.terminate(nil)
            }
        }
        controller.onFinishLoad = { _ in DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { capture() } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { capture() }
    }
}
