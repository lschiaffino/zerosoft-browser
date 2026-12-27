import AppKit
import WebKit

/// `ZeroBrowser --selftest out.png [url]`: loads a page, opens the agent,
/// reads a snapshot, writes a screenshot of the window and quits. Used to
/// prove the build runs on machines where screen capture is unavailable.
final class SelfTest {
    let controller: BrowserWindowController
    let output: URL
    private var done = false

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
        controller.showAgent()
        controller.sidebar.run(instruction: nil) { [weak self] in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self?.capture() }
        }
    }

    /// Writes a PNG of the window (chrome + current web view) to `output`.
    /// Works where `screencapture` is not allowed.
    static func writeWindowPNG(of controller: BrowserWindowController, to output: URL, completion: @escaping (Error?) -> Void) {
        guard let content = controller.window?.contentView, let wv = controller.current?.liveWebView else {
            completion(NSError(domain: "zerosoft", code: 2, userInfo: [NSLocalizedDescriptionKey: "no window or web view"])); return
        }
        content.layoutSubtreeIfNeeded()
        guard let rep = content.bitmapImageRepForCachingDisplay(in: content.bounds) else {
            completion(NSError(domain: "zerosoft", code: 3, userInfo: [NSLocalizedDescriptionKey: "no bitmap rep"])); return
        }
        content.cacheDisplay(in: content.bounds, to: rep)
        let webRect = wv.convert(wv.bounds, to: content)
        wv.takeSnapshot(with: nil) { image, error in
            if let error { print("selftest: web snapshot error \(error)") }
            let size = content.bounds.size
            let final = NSImage(size: size)
            final.lockFocus()
            NSColor.windowBackgroundColor.setFill()
            NSRect(origin: .zero, size: size).fill()
            if let cg = rep.cgImage { NSImage(cgImage: cg, size: size).draw(in: NSRect(origin: .zero, size: size)) }
            image?.draw(in: webRect)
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
            if let s = self.controller.sidebar.lastSnapshot {
                print("selftest: snapshot title=\(s.title) elements=\(s.elements.count) hiddenDropped=\(s.hiddenTextDropped) blocker=\(ContentBlocker.shared.ruleList != nil) rules=\(ContentBlocker.shared.ruleCount) err=\(ContentBlocker.shared.lastError ?? "none")")
            }
            self.finish(0)
        }
    }

    private func finish(_ code: Int32) {
        DispatchQueue.main.async { exit(code) }
    }
}
