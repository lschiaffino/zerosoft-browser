import AppKit

/// Confirmations where Return is the safe button (Cancel) and the
/// destructive one has no key. NSAlert gives Escape to a button titled
/// "Cancel" only through its key equivalent, which is now Return: this puts
/// Escape back while the sheet is up.
enum SheetKeys {
    /// Escape ends `alert`'s sheet on `window` with `cancel`. Returns the
    /// monitor: remove it in the sheet's completion handler.
    static func escapeCancels(_ alert: NSAlert, on window: NSWindow,
                              with cancel: NSApplication.ModalResponse = .alertSecondButtonReturn) -> Any? {
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak alert, weak window] e in
            guard e.keyCode == 53, let sheet = alert?.window, sheet.isVisible, window?.attachedSheet === sheet,
                  NSApp.keyWindow === sheet || e.window === sheet else { return e }
            window?.endSheet(sheet, returnCode: cancel)
            return nil
        }
    }

    static func remove(_ monitor: Any?) {
        if let monitor { NSEvent.removeMonitor(monitor) }
    }
}
