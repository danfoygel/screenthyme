import AppKit

/// The front tab's address in a browser, by Apple Events (PLAN.md §20). The first ask per browser shows macOS's
/// Automation prompt; a refusal (-1743) is remembered by macOS until it's changed in System Settings › Privacy &
/// Security › Automation. Firefox has no scripting for it.
@MainActor
enum BrowserURL {
    /// Browsers whose front tab can be read, by bundle ID: Safari's dictionary, or Chrome's (and its relatives').
    static let browsers: [String: Dialect] = [
        "com.apple.Safari": .safari, "com.apple.SafariTechnologyPreview": .safari,
        "com.google.Chrome": .chrome, "com.microsoft.edgemac": .chrome, "com.brave.Browser": .chrome,
        "company.thebrowser.Browser": .chrome, "com.vivaldi.Vivaldi": .chrome,
    ]

    enum Dialect {
        case safari, chrome
    }

    struct Failure: Error, CustomStringConvertible {
        var code: Int
        var message: String
        var description: String { "\(code): \(message)" }
    }

    static func frontURL(bundleID: String) -> Result<String?, Failure>? {
        guard let dialect = browsers[bundleID] else { return nil }
        let tab = dialect == .safari ? "current tab" : "active tab"
        // Runs on the main actor every few seconds: a browser that's hung, or showing a dialog, mustn't hold up polling
        // for Apple Events' default two minutes.
        let source = """
        with timeout of 2 seconds
            tell application id "\(bundleID)"
                if (count of windows) = 0 then return ""
                return URL of \(tab) of front window
            end tell
        end timeout
        """
        var error: NSDictionary?
        let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let error {
            return .failure(Failure(code: error[NSAppleScript.errorNumber] as? Int ?? 0,
                                    message: error[NSAppleScript.errorMessage] as? String ?? "unknown"))
        }
        let url = result?.stringValue ?? ""
        return .success(url.isEmpty ? nil : url)
    }
}
