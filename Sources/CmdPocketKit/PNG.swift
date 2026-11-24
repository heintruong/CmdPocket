import Foundation
import zlib

/// Screenshot PNG writer (ARCHITECTURE §7 M4.7): ~4× faster than ImageIO on Retina sizes and leaves no ImageIO state
/// resident (PERF.md M4).
public enum PNG {
    /// PNG of an opaque BGRA (premultiplied-first, little-endian) bitmap: 8-bit RGB, Sub filter, zlib level 3, with
    /// the colour profile as iCCP. Row strips are deflated in parallel and joined by sync flushes into one zlib
    /// stream. Lossless (round trip verified byte-exact); 4640×2610 in ~31 ms vs ImageIO 128 ms, ~10% smaller.
    public static func encode(_ px: UnsafeRawPointer, width w: Int, height h: Int, bytesPerRow bpr: Int, icc: Data?) -> NSData? {
        let rowLen = 1 + w * 3
        let n = max(1, min(ProcessInfo.processInfo.activeProcessorCount, h / 64))
        let rowsPer = (h + n - 1) / n     // every strip is non-empty because rowsPer ≥ 64 ≥ n
        let bound = Int(compressBound(uLong(rowLen * rowsPer))) + 64
        guard let strips = VMBuffer(bound * n) else { return nil }
        var lens = [Int](repeating: -1, count: n), adlers = [uLong](repeating: 0, count: n)
        lens.withUnsafeMutableBufferPointer { lens in
            adlers.withUnsafeMutableBufferPointer { adlers in
                DispatchQueue.concurrentPerform(iterations: n) { s in
                    let y0 = s * rowsPer, y1 = min(h, y0 + rowsPer)
                    var z = z_stream()
                    z.zalloc = { _, items, size in VMBuffer.raw(Int(items) * Int(size)) }   // zlib's 270 KB state: VM too
                    z.zfree = { _, p in VMBuffer.free(p) }
                    guard deflateInit2_(&z, 3, Z_DEFLATED, -15, 8, Z_DEFAULT_STRATEGY, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK
                    else { return }
                    let row = UnsafeMutablePointer<UInt8>.allocate(capacity: rowLen)
                    defer { row.deallocate(); deflateEnd(&z) }
                    row[0] = 1   // Sub
                    z.next_out = (strips.ptr + s * bound).assumingMemoryBound(to: Bytef.self)
                    z.avail_out = uInt(bound)
                    var adler = adler32(0, nil, 0)
                    for y in y0..<y1 {
                        let src = (px + y * bpr).assumingMemoryBound(to: UInt8.self)
                        var i = 1
                        for x in 0..<w {
                            row[i] = src[x * 4 + 2]; row[i + 1] = src[x * 4 + 1]; row[i + 2] = src[x * 4]
                            i += 3
                        }
                        i = rowLen - 1
                        while i >= 4 { row[i] &-= row[i - 3]; i -= 1 }
                        adler = adler32(adler, row, uInt(rowLen))
                        z.next_in = row
                        z.avail_in = uInt(rowLen)
                        guard deflate(&z, y < y1 - 1 ? Z_NO_FLUSH : s == n - 1 ? Z_FINISH : Z_SYNC_FLUSH) >= Z_OK else { return }
                    }
                    lens[s] = bound - Int(z.avail_out)
                    adlers[s] = adler
                }
            }
        }
        guard !lens.contains(-1) else { return nil }
        var adler = adlers[0]
        for s in 1..<n {
            let rows: Int = min(h, (s + 1) * rowsPer) - s * rowsPer
            adler = adler32_combine(adler, adlers[s], rowLen * rows)
        }

        var iccp = Data()
        if let icc {
            var size = compressBound(uLong(icc.count))
            var z = Data(count: Int(size))
            let ok = z.withUnsafeMutableBytes { zb in
                icc.withUnsafeBytes { compress2(zb.bindMemory(to: Bytef.self).baseAddress, &size, $0.bindMemory(to: Bytef.self).baseAddress, uLong(icc.count), 9) }
            }
            if ok == Z_OK { iccp = Data("ICC Profile".utf8) + [0, 0] + z.prefix(Int(size)) }
        }
        let idatLen = 2 + lens.reduce(0, +) + 4
        guard let out = VMBuffer(8 + 25 + (iccp.isEmpty ? 0 : 12 + iccp.count) + 12 + idatLen + 12) else { return nil }
        var at = 0, crc: uLong = 0
        func put(_ p: UnsafeRawPointer, _ c: Int) {
            (out.ptr + at).copyMemory(from: p, byteCount: c)
            crc = crc32(crc, p.assumingMemoryBound(to: Bytef.self), uInt(c))
            at += c
        }
        func put(_ d: Data) { d.withUnsafeBytes { if let b = $0.baseAddress { put(b, d.count) } } }
        func u32(_ v: Int) { withUnsafeBytes(of: UInt32(v).bigEndian) { put($0.baseAddress!, 4) } }
        func begin(_ type: String, _ len: Int) { u32(len); crc = 0; put(Data(type.utf8)) }
        func end() { let c = crc; u32(Int(c)) }
        put(Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]))
        begin("IHDR", 13); u32(w); u32(h); put(Data([8, 2, 0, 0, 0])); end()   // 8-bit RGB
        if !iccp.isEmpty { begin("iCCP", iccp.count); put(iccp); end() }
        begin("IDAT", idatLen)
        put(Data([0x78, 0x5E]))
        for s in 0..<n { put(strips.ptr + s * bound, lens[s]) }
        u32(Int(adler))
        end()
        begin("IEND", 0); end()
        return NSData(bytesNoCopy: out.ptr, length: at, deallocator: { _, _ in withExtendedLifetime(out) {} })
    }
}

/// Anonymous VM, unmapped on deinit. Big transient buffers use it because freed malloc blocks of MB size stay in
/// the process footprint on current macOS, while munmap returns the pages at once.
public final class VMBuffer {
    public let ptr: UnsafeMutableRawPointer, size: Int

    public init?(_ size: Int) {
        guard let p = VMBuffer.map(size) else { return nil }
        ptr = p
        self.size = size
    }

    deinit { munmap(ptr, size) }

    static func map(_ size: Int) -> UnsafeMutableRawPointer? {
        let p = mmap(nil, size, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0)
        return p == MAP_FAILED ? nil : p
    }

    /// For zlib's allocator: the size sits in a 16-byte header so `free` can unmap.
    static func raw(_ size: Int) -> UnsafeMutableRawPointer? {
        guard let p = map(size + 16) else { return nil }
        p.storeBytes(of: size + 16, as: Int.self)
        return p + 16
    }

    static func free(_ p: UnsafeMutableRawPointer?) {
        guard let p = p.map({ $0 - 16 }) else { return }
        munmap(p, p.load(as: Int.self))
    }
}
