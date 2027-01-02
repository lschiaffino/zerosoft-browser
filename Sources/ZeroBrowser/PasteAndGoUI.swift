import AppKit
import BrowserCore

/// The address bar's own field editor: its right-click menu gets Paste and
/// Go / Paste and Search right after Paste, as in Safari and Chrome.
final class AddressFieldEditor: NSTextView {
    weak var controller: BrowserWindowController?

    /// The modifier keys of the Return being handled (Return or Enter
    /// pressed with ⌘, ⇧, ⌥…), nil outside such a key press. Read from the
    /// key event itself: `NSApp.currentEvent` isn't it on every path.
    private(set) var returnFlags: NSEvent.ModifierFlags?

    override func keyDown(with event: NSEvent) {
        let isReturn = event.keyCode == 36 || event.keyCode == 76
        returnFlags = isReturn ? event.modifierFlags : nil
        defer { returnFlags = nil }
        super.keyDown(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        // A copy: AppKit may hand back a menu it shares with other text
        // views, which must never keep this window's item (or a stale one).
        let menu = (super.menu(for: event)?.copy() as? NSMenu) ?? NSMenu()
        controller?.addPasteAndGo(to: menu)
        controller?.replaceSelectionSearch(in: menu, editor: self)
        return menu
    }
}

enum PasteAndGoMenu {
    static let identifier = NSUserInterfaceItemIdentifier("zs.pasteAndGo")

    /// Whether the clipboard can be read to name the destination while the
    /// menu opens, without a pasteboard privacy alert. A read that isn't a
    /// paste (building a menu) alerts when the user set this app to Ask, is
    /// silently empty when set to Deny, and Apple says the default becomes
    /// Ask in a release after macOS 26. There the item reads the clipboard
    /// only once it is chosen, which is a paste.
    static func canPeek(_ pb: NSPasteboard) -> Bool {
        if #available(macOS 15.4, *) {
            switch pb.accessBehavior {
            case .alwaysAllow: return true
            case .default:
                // Apple's developer preview turns the alerts on early.
                if UserDefaults.standard.bool(forKey: "EnablePasteboardPrivacyDeveloperPreview") { return false }
                return !ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: 27, minorVersion: 0, patchVersion: 0))
            default: return false
            }
        }
        return true
    }

    /// The pasteboard the menu reads: the general one, or a test's own.
    static var pasteboardForTest: NSPasteboard?
    /// Tests pin the privacy answer (nil: ask the system).
    static var canPeekForTest: Bool?
    static var pasteboard: NSPasteboard { pasteboardForTest ?? .general }

    /// The menu item for the pasteboard now, or nil for none.
    static func menuItem(target: AnyObject) -> NSMenuItem? {
        let pb = pasteboard
        let item: NSMenuItem
        if canPeekForTest ?? canPeek(pb) {
            guard let paste = PasteAndGo.item(for: text(pb)) else { return nil }
            item = NSMenuItem(title: paste.title, action: #selector(BrowserWindowController.pasteAndGo(_:)), keyEquivalent: "")
            item.representedObject = PasteBox(paste)
            item.toolTip = paste.toolTip
        } else {
            // Only the types are looked at (no alert); the text is read when chosen.
            guard pb.availableType(from: [.string, .URL]) != nil else { return nil }
            item = NSMenuItem(title: PasteAndGo.genericTitle, action: #selector(BrowserWindowController.pasteAndGo(_:)), keyEquivalent: "")
        }
        item.target = target
        item.identifier = identifier
        return item
    }

    /// Chosen: what the title named (read when the menu opened), or the
    /// clipboard now for the generic item.
    static func chosen(_ sender: Any?) -> PasteAndGo.Item? {
        if let box = (sender as? NSMenuItem)?.representedObject as? PasteBox { return box.item }
        return PasteAndGo.item(for: text(pasteboard))
    }

    /// The clipboard's text, or the address of a copied link that has no
    /// plain text with it.
    static func text(_ pb: NSPasteboard) -> String? {
        pb.string(forType: .string) ?? pb.string(forType: .URL)
    }
}

final class PasteBox: NSObject {
    let item: PasteAndGo.Item
    init(_ item: PasteAndGo.Item) { self.item = item }
}
