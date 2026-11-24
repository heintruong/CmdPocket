import AppKit
import AudioToolbox
import CmdPocketKit

/// ⌘C / ⌘S (ARCHITECTURE §7 M4.7): the overlay is already gone; render + PNG encode run off main, then the
/// pasteboard gets PNG data only. Nothing is kept afterwards.
///
/// Memory (PERF.md M4): on this macOS freed malloc blocks of MB size stay in the footprint, so every big buffer is
/// anonymous VM (`VMBuffer`) that munmap returns at once, and the PNG writer is Kit's own (zlib) instead of ImageIO
/// (+2 MB resident state, 4× slower on Retina sizes).
enum Export {
    struct Job: @unchecked Sendable {
        let image: CGImage
        let selection: CGRect
        let scale: CGFloat
        let retina: Bool
        let marks: [Mark]
        let save: Bool
        let t0: UInt64   // finishing event (ns, CLOCK_UPTIME_RAW)
    }

    static func run(_ j: Job) {
        DispatchQueue.global(qos: .userInitiated).async {
            let png = autoreleasepool { render(j) }
            let encoded = ms(j.t0)
            DispatchQueue.main.async {
                guard let png else {
                    Log.write("shot export_failed")
                    return Toast.show(symbol: "exclamationmark.triangle.fill", L("Không chụp được màn hình", "Couldn't capture the screen"))
                }
                let pb = NSPasteboard.general
                pb.clearContents()
                // NSData straight through ObjC: bridging to a Swift `Data` copies the PNG into a malloc block that
                // then stays in the footprint (+5 MB after a Retina full-screen copy).
                _ = pb.perform(#selector(NSPasteboard.setData(_:forType:)), with: png, with: NSPasteboard.PasteboardType.png.rawValue)
                let out = Capture.outputSize(j.selection, scale: j.scale, retina: j.retina)
                Log.write("shot copy_ms=\(ms(j.t0)) encoded_ms=\(encoded) out=\(Int(out.width))x\(Int(out.height)) bytes=\(png.length) marks=\(j.marks.count) sel=\(Int(j.selection.minX)),\(Int(j.selection.minY)),\(Int(j.selection.width)),\(Int(j.selection.height))")
                AudioServicesPlaySystemSound(tink)   // system sound server: ~1 MB less resident than NSSound
                if j.save { DispatchQueue.global(qos: .utility).async { save(png, t0: j.t0) } }
            }
        }
    }

    private static let tink: SystemSoundID = {
        var id: SystemSoundID = 0
        AudioServicesCreateSystemSoundID(URL(fileURLWithPath: "/System/Library/Sounds/Tink.aiff") as CFURL, &id)
        return id
    }()

    /// Crop (no copy) → bitmap in the capture's own format and colour space at the output size → annotations → PNG.
    static func render(_ j: Job) -> NSData? {
        let out = Capture.outputSize(j.selection, scale: j.scale, retina: j.retina)
        let w = Int(out.width), h = Int(out.height), bpr = w * 4
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let crop = j.image.cropping(to: Capture.pixelRect(j.selection, scale: j.scale)), let pixels = VMBuffer(bpr * h) else { return nil }
        func context(_ cs: CGColorSpace) -> CGContext? {
            CGContext(data: pixels.ptr, width: w, height: h, bitsPerComponent: 8, bytesPerRow: bpr, space: cs,
                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        }
        // A capture space a bitmap context can't use (e.g. not RGB) → sRGB; the draw converts.
        guard let ctx = context(j.image.colorSpace ?? srgb) ?? context(srgb), let cs = ctx.colorSpace else { return nil }
        // 1x on a 2x screen: bilinear at exactly 2:1 is a 2×2 box average (3 ms vs 17 ms for .high on a full screen).
        ctx.interpolationQuality = !j.retina && j.scale == 2 ? .low : .high
        ctx.draw(crop, in: CGRect(origin: .zero, size: out))
        if !j.marks.isEmpty {
            ctx.concatenate(Capture.exportTransform(j.selection, scale: j.scale, retina: j.retina))
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
            j.marks.forEach { $0.draw(in: ctx) }
            NSGraphicsContext.restoreGraphicsState()
        }
        return PNG.encode(pixels.ptr, width: w, height: h, bytesPerRow: bpr, icc: cs.copyICCData() as Data?)
    }

    static let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads/Screenshots")

    /// ~/Downloads/Screenshots/Screenshot_yyyy-MM-dd_HH.mm.ss.png (dir created on demand; " 2", " 3"… if taken).
    private static func save(_ png: NSData, t0: UInt64) {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd_HH.mm.ss"
        let name = "Screenshot_" + f.string(from: Date())
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var url = folder.appendingPathComponent(name + ".png")
            var n = 2
            while FileManager.default.fileExists(atPath: url.path) {
                url = folder.appendingPathComponent("\(name) \(n).png")
                n += 1
            }
            try png.write(to: url, options: .withoutOverwriting)
            Log.write("shot save_ms=\(ms(t0)) file=\(url.lastPathComponent)")
        } catch {
            Log.write("shot save_failed \(error.localizedDescription)")
            DispatchQueue.main.async {
                Toast.show(symbol: "exclamationmark.triangle.fill", L("Không lưu được ảnh — đã chép vào clipboard", "Couldn't save the image — copied to clipboard"))
            }
        }
    }

    private static func ms(_ t0: UInt64) -> String { String(format: "%.2f", Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) &- t0) / 1e6) }
}
