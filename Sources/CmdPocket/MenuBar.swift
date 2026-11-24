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
        show()
    }

    func show() {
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
    }

    func close() { popover?.performClose(nil) }

    func popoverDidClose(_ notification: Notification) {
        popover?.contentViewController = nil  // release the SwiftUI tree
        popover = nil
        closedAt = Date()
        AppModel.shared.welcome = false
    }
}
