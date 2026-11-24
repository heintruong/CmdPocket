import AppKit
import SwiftUI

/// Status item + popover. The SwiftUI content exists only while the popover is shown (UI §2).
final class MenuBar: NSObject, NSPopoverDelegate {
    static let shared = MenuBar()

    private var item: NSStatusItem?
    private var popover: NSPopover?
    private var closedAt = Date.distantPast

    func install() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = "CmdPocket"  // stable name: the ⌘-dragged position survives relaunches and rebuilds
        item.button?.target = self
        item.button?.action = #selector(toggle)
        self.item = item
        updateIcon()
    }

    func updateIcon() {
        guard let button = item?.button else { return }
        let awake = AppModel.shared.keepingAwake
        let label = awake ? L("CmdPocket — đang giữ máy thức", "CmdPocket — keeping awake") : "CmdPocket"
        let image = NSImage(systemSymbolName: awake ? "command.circle.fill" : "command", accessibilityDescription: label)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .medium))
        image?.isTemplate = true
        button.image = image
        button.setAccessibilityLabel(label)
    }

    @objc private func toggle() {
        if popover != nil { return close() }
        // The transient popover already closed on this click's mouse-down; don't reopen it.
        if Date().timeIntervalSince(closedAt) < 0.25 { return }
        present()
    }

    /// Programmatic open (first launch, capture without Screen Recording).
    func show() {
        guard popover == nil, let button = item?.button else { return }
        // Right after launch the status window isn't in the menu bar yet (0 high at 0,0, then below the screen, then at the
        // left edge, then sliding in) and a popover shown then lands in a corner: show once it is placed (first-launch popover).
        if let w = button.window, !Self.placed(w) {
            guard waitingForPlacement.isEmpty else { return }
            waitingForPlacement = [NSWindow.didMoveNotification, NSWindow.didResizeNotification].map {
                NotificationCenter.default.addObserver(forName: $0, object: w, queue: .main) { [weak self] _ in
                    guard let self, Self.placed(w) else { return }
                    self.waitingForPlacement.forEach(NotificationCenter.default.removeObserver)
                    self.waitingForPlacement = []
                    self.present()
                }
            }
            return
        }
        present()
    }

    private func present() {
        guard popover == nil, let button = item?.button else { return }
        AppModel.shared.refreshPermissions()
        let host = NSHostingController(rootView: PopoverView(model: .shared))
        host.sizingOptions = .preferredContentSize
        let p = NSPopover()
        p.behavior = .transient
        p.animates = false
        p.delegate = self
        p.contentViewController = host
        popover = p
        NSApp.activate(ignoringOtherApps: true)
        p.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        // Status button not on screen yet (first launch) → no popover; don't keep a dead one that eats the next click.
        if !p.isShown { popover = nil }
    }

    private var waitingForPlacement: [NSObjectProtocol] = []
    private static func placed(_ w: NSWindow) -> Bool {
        // ponytail: "placed" = off the left edge (the Apple menu lives there) and top flush with a screen's top (±1 pt,
        // the slide-in ends at maxY = screen top + 1 on macOS 27). Heuristic from observed frames; revisit if macOS changes.
        w.frame.height > 0 && w.frame.minX > 0 && NSScreen.screens.contains {
            $0.frame.minX < w.frame.midX && w.frame.midX < $0.frame.maxX && abs($0.frame.maxY - w.frame.maxY) <= 1
        }
    }

    func close() { popover?.performClose(nil) }

    func popoverDidClose(_ notification: Notification) {
        popover?.contentViewController = nil  // release the SwiftUI tree
        popover = nil
        closedAt = Date()
        AppModel.shared.welcome = false
    }
}
