import AppKit
import BrowserCore

/// Runs `SuspensionPolicy` for every window: a periodic idle check and an
/// immediate pass when macOS reports memory pressure. Everything stays local.
final class TabSuspender {
    static let shared = TabSuspender()

    /// Idle minutes before a background tab is suspended; 0 turns the timer
    /// off (memory pressure still suspends). `defaults write … tabSuspendMinutes`.
    static var policy: SuspensionPolicy {
        let d = UserDefaults.standard
        let minutes = d.object(forKey: "tabSuspendMinutes") as? Double ?? 10
        return SuspensionPolicy(idleTimeout: minutes > 0 ? minutes * 60 : nil)
    }

    var windows: () -> [BrowserWindowController] = { [] }
    private var timer: Timer?
    private var pressure: DispatchSourceMemoryPressure?

    func start() {
        let t = Timer(timeInterval: 60, repeats: true) { [weak self] _ in self?.run(.timer) }
        t.tolerance = 15
        RunLoop.main.add(t, forMode: .common)
        timer = t
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in self?.run(.memoryPressure) }
        source.activate()
        pressure = source
    }

    func run(_ trigger: SuspensionPolicy.Trigger) {
        for w in windows() { w.suspendBackgroundTabs(trigger, policy: Self.policy) }
    }
}
