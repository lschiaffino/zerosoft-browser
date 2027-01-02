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
        DispatchQueue.main.asyncAfter(deadline: .now() + 90) { [weak self] in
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
                            shoot()
                        }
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
