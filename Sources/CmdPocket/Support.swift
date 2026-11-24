import AppKit
import ApplicationServices

// MARK: Localisation (ARCHITECTURE §2)

let isVietnamese = Locale.preferredLanguages.first?.hasPrefix("vi") ?? false
@inline(__always) func L(_ vi: String, _ en: String) -> String { isVietnamese ? vi : en }

// MARK: Log (ARCHITECTURE §8): nothing evaluated when off, queue + file created on first write.

enum Log {
    static var on = true
    static let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/CmdPocket")

    /// Process start (wall clock), from the kernel so it includes dyld + Swift runtime time.
    static let processStart: TimeInterval = {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0 else { return Date().timeIntervalSince1970 }
        let t = info.kp_proc.p_un.__p_starttime
        return TimeInterval(t.tv_sec) + TimeInterval(t.tv_usec) / 1e6
    }()

    static func msSinceStart() -> Int { Int((Date().timeIntervalSince1970 - processStart) * 1000) }

    private static let queue = DispatchQueue(label: "cmdpocket.log", qos: .utility)
    private static var handle: FileHandle?

    static func write(_ s: @autoclosure () -> String) {
        guard on else { return }
        let line = "\(msSinceStart()) \(s())\n"
        queue.async {
            if handle == nil {
                let url = dir.appendingPathComponent("CmdPocket.log")
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
                if size > 5_000_000 || !FileManager.default.fileExists(atPath: url.path) {
                    FileManager.default.createFile(atPath: url.path, contents: nil)
                }
                handle = try? FileHandle(forWritingTo: url)
                _ = try? handle?.seekToEnd()
            }
            handle?.write(Data(line.utf8))
        }
    }
}

// MARK: Permissions (UI §3) — checked on demand, never polled.

enum Permissions {
    static var accessibility: Bool { AXIsProcessTrusted() }
    static var screenRecording: Bool { CGPreflightScreenCaptureAccess() }

    static func openAccessibility() { open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") }
    static func openScreenRecording() { open("x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") }
    static func open(_ url: String) { NSWorkspace.shared.open(URL(string: url)!) }
}

// MARK: Toast (UI §7): one panel, created on show, released 1.5 s later.

enum Toast {
    private static var panel: NSPanel?
    private static var generation = 0

    static func show(symbol: String, _ text: String) {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
        let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil)!)
        icon.symbolConfiguration = .init(pointSize: 15, weight: .regular)
        let stack = NSStackView(views: [icon, label])
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 10, left: 16, bottom: 10, right: 16)
        let fx = NSVisualEffectView()
        fx.material = .hudWindow
        fx.state = .active
        fx.wantsLayer = true
        fx.layer?.cornerRadius = 10
        fx.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: fx.leadingAnchor), stack.trailingAnchor.constraint(equalTo: fx.trailingAnchor),
            stack.topAnchor.constraint(equalTo: fx.topAnchor), stack.bottomAnchor.constraint(equalTo: fx.bottomAnchor),
        ])
        let size = stack.fittingSize

        let p = panel ?? NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.level = .statusBar
        p.ignoresMouseEvents = true
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.animationBehavior = .none
        p.isReleasedWhenClosed = false
        p.contentView = fx
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        let vf = screen?.visibleFrame ?? .zero
        p.setFrame(NSRect(x: vf.midX - size.width / 2, y: vf.minY + 72, width: size.width, height: size.height), display: true)
        p.orderFrontRegardless()
        panel = p

        generation += 1
        let g = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            guard g == generation else { return }
            panel?.orderOut(nil)
            panel = nil
        }
    }
}
