import CmdPocketKit
import CoreGraphics
import Foundation
import ImageIO
import Testing

/// Encodes a BGRA bitmap, decodes it with ImageIO and compares every pixel (lossless, all strip layouts).
private func roundTrip(_ w: Int, _ h: Int, icc: Bool = true) -> Bool {
    let bpr = w * 4 + 16   // padded rows, like a CGContext may have
    var px = [UInt8](repeating: 0, count: bpr * h)
    var seed: UInt32 = 7
    for y in 0..<h {
        for x in 0..<w {
            seed = seed &* 1_103_515_245 &+ 12345
            let o = y * bpr + x * 4
            px[o] = UInt8(truncatingIfNeeded: x &+ Int(seed >> 24))   // B: noise, so every filter byte matters
            px[o + 1] = UInt8(truncatingIfNeeded: y)                   // G
            px[o + 2] = UInt8(truncatingIfNeeded: x / 3)               // R
            px[o + 3] = 255
        }
    }
    let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
    guard let png = PNG.encode(px, width: w, height: h, bytesPerRow: bpr, icc: icc ? srgb.copyICCData() as Data? : nil),
          let src = CGImageSourceCreateWithData(png as CFData, nil),
          let img = CGImageSourceCreateImageAtIndex(src, 0, nil), img.width == w, img.height == h,
          let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: bpr, space: srgb,
                              bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    else { return false }
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
    let out = ctx.data!.assumingMemoryBound(to: UInt8.self)
    for y in 0..<h { for i in 0..<(w * 4) where out[y * bpr + i] != px[y * bpr + i] { return false } }
    return true
}

@Test func pngRoundTripsOneStrip() { #expect(roundTrip(37, 5)) }
@Test func pngRoundTripsOnePixel() { #expect(roundTrip(1, 1, icc: false)) }
@Test func pngRoundTripsParallelStrips() { #expect(roundTrip(301, 1000)) }   // h/64 → up to 15 strips, uneven last one
