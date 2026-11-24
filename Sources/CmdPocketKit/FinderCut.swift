import Foundation

/// Finder cut/paste decisions (ARCHITECTURE §7 M3). The cut is just "the pasteboard Finder wrote for ⌘C":
/// any later copy bumps `changeCount`, so the state invalidates itself without observation.
public struct FinderCut: Equatable, Sendable {
    public let changeCount: Int
    public let count: Int

    /// After the posted ⌘C: a cut exists only if Finder wrote the pasteboard and it holds file URLs.
    public init?(before: Int, after: Int, fileCount: Int) {
        guard after != before, fileCount > 0 else { return nil }
        changeCount = after
        count = fileCount
    }

    /// Still the pasteboard we recorded at cut time.
    public func isValid(changeCount now: Int) -> Bool { now == changeCount }

    /// Focused element is a text editor (rename field, search field, path bar) → ⌘X/⌘V stay native.
    public static func isTextInput(role: String?, subrole: String?) -> Bool {
        subrole == "AXSearchField" || ["AXTextField", "AXTextArea", "AXComboBox"].contains(role ?? "")
    }
}
