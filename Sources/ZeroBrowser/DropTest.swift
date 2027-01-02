import AppKit
import BrowserCore
import WebKit

/// `ZeroBrowser --drop-test out.png /abs/path/Tests/DropPages http://127.0.0.1:8822/`
/// (serve Tests/DropPages there). Drops files and links on the page as
/// Finder or another app would (a stand-in NSDraggingInfo handed to the
/// web view): a file dropped on the start page opens in that tab with
/// Open File…'s rules; a link dropped on a page opens there; on a page with
/// unsent input both open in a new tab and the input stays; a page's own
/// drop zone takes the file and nothing opens; a drag from a page, and a
/// kind Open File… doesn't open, open nothing. Prints PASS/FAIL per check,
/// exits 0 only if all pass.
final class DropTest {
    let controller: BrowserWindowController
    let output: URL
    let dir: URL
    let base: URL
    private var failures = 0

    init(controller: BrowserWindowController, output: URL, dir: URL, base: URL) {
        self.controller = controller
        self.output = output
        self.dir = dir
        self.base = base
    }

    private func check(_ ok: Bool, _ name: String) {
        print("drop-test: \(ok ? "PASS" : "FAIL") \(name)")
        if !ok { failures += 1 }
    }

    private var file: URL { dir.appendingPathComponent("dropped.html") }
    private func page(_ name: String) -> URL { base.appendingPathComponent(name) }

    /// A drag's information as AppKit hands it to the destination.
    final class FakeDrag: NSObject, NSDraggingInfo {
        let pasteboard: NSPasteboard
        let location: NSPoint
        let window: NSWindow?
        let source: Any?
        init(urls: [URL], at location: NSPoint, in window: NSWindow?, source: Any? = nil) {
            pasteboard = NSPasteboard(name: .drag) // WebKit reads drops only from the drag pasteboard
            pasteboard.clearContents()
            pasteboard.writeObjects(urls as [NSURL])
            self.location = location
            self.window = window
            self.source = source
        }
        var draggingDestinationWindow: NSWindow? { window }
        var draggingSourceOperationMask: NSDragOperation { [.copy, .link, .generic] }
        var draggingLocation: NSPoint { location }
        var draggedImageLocation: NSPoint { location }
        var draggedImage: NSImage? { nil }
        var draggingPasteboard: NSPasteboard { pasteboard }
        var draggingSource: Any? { source }
        var draggingSequenceNumber: Int { 4242 }
        func slideDraggedImage(to screenPoint: NSPoint) {}
        var draggingFormation: NSDraggingFormation = .default
        var animatesToDestination = false
        var numberOfValidItemsForDrop = 1
        func enumerateDraggingItems(options enumOpts: NSDraggingItemEnumerationOptions = [], for view: NSView?,
                                    classes classArray: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
                                    using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
        var springLoadingHighlight: NSSpringLoadingHighlight { .none }
        func resetSpringLoading() {}
    }

    /// Drags `urls` over the current tab's page and drops them, as AppKit
    /// would: entered, updated, then perform and conclude.
    private func drop(_ urls: [URL], fromPage: Bool = false, then: @escaping () -> Void) {
        guard let wv = controller.current?.liveWebView else { check(false, "a live web view to drop on"); return then() }
        let mid = wv.convert(NSPoint(x: wv.bounds.midX, y: wv.bounds.midY), to: nil)
        let info = FakeDrag(urls: urls, at: mid, in: wv.window, source: fromPage ? wv : nil)
        _ = wv.draggingEntered(info)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            _ = wv.draggingUpdated(info)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                _ = wv.performDragOperation(info)
                wv.concludeDragOperation(info)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: then)
            }
        }
    }

    /// Waits until the current tab's title is `title`, up to 10 s.
    private func waitTitle(_ title: String, _ tries: Int = 50, then: @escaping () -> Void) {
        if controller.current?.liveWebView?.title == title || tries == 0 {
            return DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: then)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [self] in waitTitle(title, tries - 1, then: then) }
    }

    private func load(_ url: URL, title: String, then: @escaping () -> Void) {
        controller.open(url, typed: true)
        waitTitle(title, then: then)
    }

    func run() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 120) { [weak self] in
            print("drop-test: FAIL timed out"); self?.failures += 1; self?.finish()
        }
        // Rules first: web loads wait for them.
        waitReady { [self] in step1() }
    }

    private func waitReady(_ then: @escaping () -> Void) {
        if ContentBlocker.shared.isReady { return then() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [self] in waitReady(then) }
    }

    /// A file dropped on the start page opens in that tab, with the one-file grant.
    private func step1() {
        check(controller.current?.showsStartPage == true, "starts on the start page")
        drop([file]) { [self] in
            waitTitle("Dropped file") { [self] in
                check(controller.tabs.count == 1, "the file opened in the start page's tab")
                check(controller.current?.liveWebView?.url?.standardizedFileURL == file.standardizedFileURL, "the tab shows the dropped file")
                check(controller.current?.liveWebView?.title == "Dropped file", "its page loaded")
                step2()
            }
        }
    }

    /// A link dropped on a page without input opens in that tab, as a visit.
    private func step2() {
        load(page("plain.html"), title: "Plain page") { [self] in
            let target = page("form.html")
            drop([target]) { [self] in
                waitTitle("Form page") { [self] in
                    check(controller.tabs.count == 1, "a link dropped on a page opens in that tab")
                    check(controller.current?.liveWebView?.url == target, "the tab shows the dropped link")
                    step3()
                }
            }
        }
    }

    /// On a page with unsent input, a dropped file and a dropped link open
    /// in new tabs; the input is still there.
    private func step3() {
        guard let formTab = controller.current, let wv = formTab.liveWebView else { check(false, "form tab"); return finish() }
        wv.evaluateJavaScript("document.getElementById('t').value = 'half written'; 1") { [self] _, _ in
            drop([file]) { [self] in
                check(controller.tabs.count == 2, "a file dropped on a page with unsent input opens in a new tab")
                check(controller.current !== formTab, "the new tab is in front")
                waitTitle("Dropped file") { [self] in
                    check(controller.current?.liveWebView?.url?.standardizedFileURL == file.standardizedFileURL, "the new tab shows the file")
                    wv.evaluateJavaScript("document.getElementById('t').value") { [self] value, _ in
                        check(value as? String == "half written", "the typed text is still in the first tab")
                        check(formTab.liveWebView?.url == page("form.html"), "the first tab stayed on its page")
                        controller.select(formTab)
                        drop([page("plain.html")]) { [self] in
                            check(controller.tabs.count == 3, "a link dropped there opens in a new tab too")
                            waitTitle("Plain page") { [self] in
                                check(controller.current?.liveWebView?.url == page("plain.html"), "the new tab shows the link")
                                check(formTab.liveWebView?.url == page("form.html"), "the form tab still on its page")
                                step4()
                            }
                        }
                    }
                }
            }
        }
    }

    /// A page's own drop zone takes the file: nothing opens. A drag that
    /// started in a page and an unsupported kind open nothing either.
    private func step4() {
        load(page("dropzone.html"), title: "Drop zone") { [self] in
            let count = controller.tabs.count
            drop([file]) { [self] in
                check(controller.tabs.count == count, "a page's drop zone: no new tab")
                check(controller.current?.liveWebView?.url == page("dropzone.html"), "a page's drop zone: the tab stays")
                check(controller.current?.liveWebView?.title == "Drop zone got:1", "the page's drop zone got the file")
                // The drop the page took is used up and past its second: the page's own load to the file stays refused.
                controller.current?.liveWebView?.evaluateJavaScript("location.href = '\(file.absoluteString)'; 1") { _, _ in }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [self] in
                check(controller.current?.liveWebView?.url == page("dropzone.html"), "after a drop the page took, its own load to the file stays refused")
                load(page("plain.html"), title: "Plain page") { [self] in
                    drop([file], fromPage: true) { [self] in
                        check(controller.tabs.count == count, "a drag from a page: no new tab")
                        check(controller.current?.liveWebView?.url == page("plain.html"), "a drag from a page: nothing opens")
                        drop([dir.appendingPathComponent("notes.zip")]) { [self] in
                            check(controller.tabs.count == count, "an unsupported file: no new tab")
                            check(controller.current?.liveWebView?.url == page("plain.html"), "an unsupported file: nothing opens")
                            step5()
                        }
                    }
                }
                }
            }
        }
    }

    /// A file dropped on a page with nothing typed opens in that tab; a
    /// link dropped on a pinned tab opens in a new one.
    private func step5() {
        let count = controller.tabs.count
        drop([file]) { [self] in
            waitTitle("Dropped file") { [self] in
                check(controller.tabs.count == count, "a file dropped on a page with nothing typed opens in that tab")
                check(controller.current?.liveWebView?.url?.standardizedFileURL == file.standardizedFileURL, "that tab shows the file")
                load(page("plain.html"), title: "Plain page") { [self] in
                    guard let pinned = controller.current else { check(false, "a tab to pin"); return finish() }
                    controller.setPinned(pinned, true)
                    drop([page("form.html")]) { [self] in
                        check(controller.tabs.count == count + 1, "a link dropped on a pinned tab opens in a new tab")
                        check(pinned.liveWebView?.url == page("plain.html"), "the pinned tab stays on its page")
                        waitTitle("Form page") { [self] in
                            check(controller.current !== pinned && controller.current?.liveWebView?.url == page("form.html"), "the new tab shows the link")
                            step6()
                        }
                    }
                }
            }
        }
    }

    /// Drags over the tab bar (`target`: the strip's scroller or the
    /// column's) at a window point, then drops; `mid` runs while it hovers.
    private func dropOnTabBar(_ urls: [URL], at p: NSPoint, on target: NSView, fromPage: Bool = false, shot: URL? = nil,
                              mid: @escaping (NSDragOperation) -> Void = { _ in }, then: @escaping () -> Void) {
        let info = FakeDrag(urls: urls, at: p, in: controller.window, source: fromPage ? controller.current?.liveWebView : nil)
        // AppKit's pick: the view under the point, or its first ancestor registered for drags.
        let routed = dragDestination(at: p)
        check(routed === target, "AppKit routes a drag at that point to the tab bar (\(routed.map { String(describing: type(of: $0)) } ?? "nil"))")
        _ = target.draggingEntered(info)
        let op = target.draggingUpdated(info)
        mid(op)
        let release = { [self] in
            let took = target.performDragOperation(info)
            if took { check(controller.dropMarker == nil, "the drop itself takes the insertion bar away") }
            target.draggingEnded(info)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: then)
        }
        // A picture of the insertion bar mid-drag (the proof screenshot).
        guard let shot else { return release() }
        SelfTest.writeWindowPNG(of: controller, to: shot) { _ in release() }
    }

    /// The view a drag at window point `p` goes to: the deepest view there
    /// (the frame view's hit test, as AppKit does under a transparent
    /// title bar) or its first ancestor registered for dragged types.
    private func dragDestination(at p: NSPoint) -> NSView? {
        guard let frameView = controller.window?.contentView?.superview else { return nil }
        var v = frameView.hitTest(frameView.convert(p, from: nil))
        while let cur = v, cur.registeredDraggedTypes.isEmpty { v = cur.superview }
        return v
    }

    /// A window point on the tab bar just past tab `i` (past the last one: the end).
    private func pointAfterTab(_ i: Int) -> NSPoint {
        let f = controller.tabFramesInWindow()
        let strip = controller.tabAreaInWindow
        if controller.tabAxis == .vertical {
            // Along the column is top to bottom (TabStripAxis: -y).
            return NSPoint(x: strip.midX, y: CGFloat(-(f[i].maxX + 1)))
        }
        return NSPoint(x: CGFloat(f[i].maxX + 1), y: strip.midY)
    }

    /// Links and files dropped on the tab bar open in a new tab where the
    /// insertion bar showed, never in the pinned block; a page's file
    /// dragged there opens nothing.
    private func step6() {
        let strip = controller.tabStripScroll
        let area = controller.tabAreaInWindow
        check(dragDestination(at: NSPoint(x: area.maxX - 4, y: area.midY)) === strip, "AppKit routes a drag past the last tab to the strip")
        let before = controller.tabs.count
        let shown = controller.dropMarkerShownForTest
        // Past tab 1 (tabs: pinned, form, file, plain, form, ...).
        let tab1 = controller.tabs[1], tab2 = controller.tabs[2]
        let barShot = output.deletingLastPathComponent().appendingPathComponent(output.deletingPathExtension().lastPathComponent + "-bar.png")
        dropOnTabBar([URL(string: "plain.html?bar=1", relativeTo: base)!.absoluteURL], at: pointAfterTab(1), on: strip, shot: barShot, mid: { [self] op in
            check(op == .copy, "a link over the tab bar: copy")
            check(controller.dropMarker != nil && controller.dropMarker?.isHidden == false && controller.dropMarkerShownForTest > shown,
                  "the insertion bar shows while a link is over the tabs")
        }) { [self] in
            check(controller.dropMarker == nil, "the insertion bar goes away after the drop")
            check(controller.tabs.count == before + 1, "a link dropped on the tab bar opens a new tab")
            check(controller.tabs.firstIndex { $0 === tab1 } == 1 && controller.tabs.firstIndex { $0 === tab2 } == 3, "at the insertion bar (between tabs 2 and 3)")
            check(controller.tabs.firstIndex { $0 === controller.current } == 2, "the new tab is in front")
            waitTitle("Plain page") { [self] in
                check(controller.current?.liveWebView?.url == URL(string: "plain.html?bar=1", relativeTo: base)?.absoluteURL, "it shows the link")
                // Before the pinned tab: lands right after the pinned block.
                let f = controller.tabFramesInWindow()
                let p0 = NSPoint(x: CGFloat(f[0].minX), y: controller.tabAreaInWindow.midY)
                let count = controller.tabs.count
                dropOnTabBar([file], at: p0, on: strip) { [self] in
                    check(controller.tabs.count == count + 1 && controller.tabs[0].isPinned && !controller.tabs[1].isPinned
                          && controller.tabs[1] === controller.current, "a file dropped before a pinned tab lands after the pinned block")
                    waitTitle("Dropped file") { [self] in
                        check(controller.current?.liveWebView?.url?.standardizedFileURL == file.standardizedFileURL, "the file opens there, with Open File…'s rules")
                        let count = controller.tabs.count
                        dropOnTabBar([file], at: pointAfterTab(1), on: strip, fromPage: true, mid: { [self] op in
                            check(op == [], "a page's file over the tab bar: refused")
                        }) { [self] in
                            check(controller.tabs.count == count, "a page's file dropped on the tab bar opens nothing")
                            dropOnTabBar([page("plain.html")], at: pointAfterTab(1), on: strip, fromPage: true, mid: { [self] op in
                                check(op == .copy, "a page's link over the tab bar: copy")
                            }) { [self] in
                                check(controller.tabs.count == count + 1, "a page's link dropped on the tab bar opens a new tab")
                                underSheet()
                            }
                        }
                    }
                }
            }
        }
    }

    /// Under a sheet the tab bar takes nothing.
    private func underSheet() {
        guard let window = controller.window else { check(false, "window"); return finish() }
        let alert = NSAlert()
        alert.messageText = "Drop test sheet"
        alert.beginSheetModal(for: window) { _ in }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [self] in
            let count = controller.tabs.count
            dropOnTabBar([page("form.html")], at: pointAfterTab(1), on: controller.tabStripScroll, mid: { [self] op in
                check(op == [] && controller.dropMarker == nil, "under a sheet: refused, no insertion bar")
            }) { [self] in
                check(controller.tabs.count == count, "under a sheet: nothing opens")
                if let sheet = window.attachedSheet { window.endSheet(sheet) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [self] in step7() }
            }
        }
    }

    /// The same in the column (View ▸ Show Tabs Vertically).
    private func step7() {
        VerticalTabsSetting.isOn = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [self] in
            check(controller.tabAxis == .vertical, "vertical tabs on")
            let count = controller.tabs.count
            let tab2 = controller.tabs[2]
            dropOnTabBar([URL(string: "form.html?column=1", relativeTo: base)!.absoluteURL], at: pointAfterTab(1), on: controller.tabColumnScroll, mid: { [self] op in
                check(op == .copy, "a link over the tab column: copy")
            }) { [self] in
                check(controller.tabs.count == count + 1 && controller.tabs.firstIndex { $0 === controller.current } == 2
                      && controller.tabs.firstIndex { $0 === tab2 } == 3, "a link dropped in the column opens a new tab at the bar")
                waitTitle("Form page") { [self] in
                    VerticalTabsSetting.isOn = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [self] in severalFiles() }
                }
            }
        }
    }

    /// The file at tab `i`, asleep or awake.
    private func fileAt(_ i: Int) -> String {
        guard controller.tabs.indices.contains(i) else { return "none" }
        let t = controller.tabs[i]
        return (t.liveWebView?.url ?? t.url)?.lastPathComponent ?? "nil"
    }

    /// Several files picked in Finder and dropped on the tab bar at once:
    /// the first opens at the insertion bar, in front, each other in a tab
    /// of its own right behind it, in order; repeats and kinds Open File…
    /// refuses are left out. On a page WebKit starts no load for several
    /// items, so nothing opens there (as before).
    private func severalFiles() {
        let second = dir.appendingPathComponent("second.html"), third = dir.appendingPathComponent("third.html")
        let zip = dir.appendingPathComponent("notes.zip")
        controller.addTab(url: nil)
        let count = controller.tabs.count, opened = controller.droppedFilesOpenedForTest
        guard let first = controller.current else { check(false, "a start page tab"); return finish() }
        drop([file, second]) { [self] in
            // The web view got the drop (noted, no load claimed it), and nothing opened.
            check((first.liveWebView as? BrowserWebView)?.lastDrop?.urls.count == 2, "the page's web view got the two files")
            check(controller.tabs.count == count && controller.current === first && first.showsStartPage,
                  "several files dropped on a page: WebKit starts no load, nothing opens (\(controller.tabs.count - count) more tabs)")
            // Tab 0 is pinned (step5): the insertion bar after it is index 1.
            let i = 1
            guard controller.tabs.count > 2, controller.tabs[0].isPinned, !controller.tabs[1].isPinned else { check(false, "a pinned tab first"); return finish() }
            dropOnTabBar([file, second, zip, third, second], at: pointAfterTab(i - 1), on: controller.tabStripScroll) { [self] in
                waitTitle("Dropped file") { [self] in
                    check(controller.tabs.count == count + 3 && fileAt(i) == "dropped.html" && controller.tabs.firstIndex { $0 === controller.current } == i,
                          "several files dropped on the tab bar: the first at the insertion bar, in front (\(controller.tabs.count - count) new tabs)")
                    check(fileAt(i + 1) == "second.html" && fileAt(i + 2) == "third.html" && controller.droppedFilesOpenedForTest == opened + 2,
                          "each other file in a tab of its own right behind it, in order, no repeat, no .zip (\(fileAt(i + 1)), \(fileAt(i + 2)))")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [self] in
                        let titles = [i + 1, i + 2].map { controller.tabs.indices.contains($0) ? controller.tabs[$0].liveWebView?.title ?? "" : "none" }
                        check(titles == ["Second file", "Third file"], "they load, with Open File…'s rules (\(titles))")
                        let shot = output.deletingLastPathComponent().appendingPathComponent(output.deletingPathExtension().lastPathComponent + "-many.png")
                        SelfTest.writeWindowPNG(of: controller, to: shot) { [self] _ in shoot() }
                    }
                }
            }
        }
    }

    private func shoot() {
        // The screenshot: the file dropped on the form page, in its new tab.
        if let t = controller.tabs.first(where: { $0.liveWebView?.url?.isFileURL == true }) { controller.select(t) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [self] in
            SelfTest.writeWindowPNG(of: controller, to: output) { [self] error in
                check(error == nil, "screenshot written")
                finish()
            }
        }
    }

    private func finish() {
        print("drop-test: \(failures == 0 ? "ALL PASS" : "\(failures) FAILED")")
        let code: Int32 = failures == 0 ? 0 : 1
        DispatchQueue.main.async { exit(code) }
    }
}
