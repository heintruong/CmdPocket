import Foundation

/// Finder cut/paste decisions (ARCHITECTURE §7 M3). The cut is just "the pasteboard Finder wrote for ⌘C":
/// any later copy bumps `changeCount`, so the state invalidates itself without observation.
public struct FinderCut: Equatable, Sendable {
    public let changeCount: Int
    /// Source paths of the cut items, as Finder put them on the pasteboard.
    public let paths: [String]
    public var count: Int { paths.count }

    /// After the posted ⌘C: a cut exists only if Finder wrote the pasteboard and it holds file URLs.
    public init?(before: Int, after: Int, paths: [String]) {
        guard after != before, !paths.isEmpty else { return nil }
        changeCount = after
        self.paths = paths
    }

    /// Still the pasteboard we recorded at cut time.
    public func isValid(changeCount now: Int) -> Bool { now == changeCount }

    /// Directories whose entries change when the items leave (watched while a paste is confirmed).
    public var parents: Set<String> { Set(paths.map { ($0 as NSString).deletingLastPathComponent }) }

    public enum Paste: Equatable, Sendable {
        case pending                                    // keep watching
        case moved(Int)                                 // every item left its source
        case partial(moved: Int, left: [String])        // settled with some items still at the source
        case unmoved                                    // settled, nothing moved (Dừng, error, timeout)
    }

    /// Where a posted ⌥⌘V stands. `final` = no more waiting (timeout or a newer paste): partial/unmoved settle;
    /// otherwise only "all gone" settles — Finder moves item by item and may sit in a collision dialog.
    public func paste(exists: (String) -> Bool, final: Bool) -> Paste {
        let left = paths.filter(exists)
        if left.isEmpty { return .moved(count) }
        if !final { return .pending }
        return left.count == count ? .unmoved : .partial(moved: count - left.count, left: left)
    }

    /// Focused element is a text editor (rename field, search field, path bar) → ⌘X/⌘V stay native.
    public static func isTextInput(role: String?, subrole: String?) -> Bool {
        subrole == "AXSearchField" || ["AXTextField", "AXTextArea", "AXComboBox"].contains(role ?? "")
    }
}
