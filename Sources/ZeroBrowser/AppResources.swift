import Foundation

/// Finds the files in Resources/ both when run from `swift run` and from the
/// packaged ZeroBrowser.app.
///
/// SwiftPM's `Bundle.module` looks for `ZeroBrowser_ZeroBrowser.bundle` next to
/// the app bundle's root (which codesign rejects) or in the absolute `.build`
/// path of the machine that built it, and calls `fatalError` when neither
/// exists. So a packaged app on another Mac would crash at launch. The
/// packaging script copies the resources into `Contents/Resources`, which is
/// checked first; `Bundle.module` is only touched when that lookup fails.
enum AppResources {
    static func url(forResource name: String, withExtension ext: String) -> URL? {
        if let url = Bundle.main.url(forResource: name, withExtension: ext) { return url }
        return Bundle.module.url(forResource: name, withExtension: ext)
    }
}
