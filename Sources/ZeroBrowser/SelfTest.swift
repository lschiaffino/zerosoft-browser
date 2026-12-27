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

    private func capture() {
        guard !done, let content = controller.window?.contentView, let wv = controller.current?.webView else { return }
        done = true
        print("selftest: capturing")
        content.layoutSubtreeIfNeeded()
        guard let rep = content.bitmapImageRepForCachingDisplay(in: content.bounds) else { print("selftest: no bitmap rep"); finish(1); return }
        content.cacheDisplay(in: content.bounds, to: rep)
        let webRect = wv.convert(wv.bounds, to: content)
        wv.takeSnapshot(with: nil) { [weak self] image, error in
            guard let self else { return }
            let size = content.bounds.size
            let final = NSImage(size: size)
            final.lockFocus()
            NSColor.windowBackgroundColor.setFill()
            NSRect(origin: .zero, size: size).fill()
            if let cg = rep.cgImage { NSImage(cgImage: cg, size: size).draw(in: NSRect(origin: .zero, size: size)) }
            image?.draw(in: webRect)
            final.unlockFocus()
            guard let tiff = final.tiffRepresentation, let bmp = NSBitmapImageRep(data: tiff),
                  let png = bmp.representation(using: .png, properties: [:]) else { print("selftest: PNG encoding failed (web snapshot error: \(String(describing: error)))"); self.finish(1); return }
            do { try png.write(to: self.output); print("selftest: wrote \(self.output.path)") } catch { print("selftest: write failed \(error)"); self.finish(1); return }
            if let s = self.controller.sidebar.lastSnapshot {
                print("selftest: snapshot title=\(s.title) elements=\(s.elements.count) hiddenDropped=\(s.hiddenTextDropped) blocker=\(ContentBlocker.shared.ruleList != nil) rules=\(ContentBlocker.shared.ruleCount) err=\(ContentBlocker.shared.lastError ?? "none")")
            }
            if let error { print("selftest: web snapshot error \(error)") }
            self.finish(0)
        }
    }

    private func finish(_ code: Int32) {
        DispatchQueue.main.async { exit(code) }
    }
}
