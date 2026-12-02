import AppKit
import ImageIO

/// Extracts a dark-friendly OpenCore palette from an arbitrary wallpaper so
/// the AI-generated icons can match a picture the user supplied. Pure image
/// sampling + tiny quantisation — no model, fully offline.
enum AIPaletteExtractor {

    struct Palette {
        var base: [String]   // 3 gradient stops, dark -> lighter
        var accent: String   // most vivid, lifted for UI highlights
        var glow: String     // secondary vivid hue for halo/decoration
        var meanLuma: Double // 0...1 of the source
    }

    private struct Sample {
        var r: Double, g: Double, b: Double
        var luma: Double { 0.2126 * r + 0.7152 * g + 0.0722 * b }
        var sat: Double {
            let mx = max(r, g, b), mn = min(r, g, b)
            return mx <= 0 ? 0 : (mx - mn) / mx
        }
        var hex: String {
            func h(_ v: Double) -> String {
                String(format: "%02X", max(0, min(255, Int((v * 255).rounded()))))
            }
            return "#\(h(r))\(h(g))\(h(b))"
        }
    }

    /// Downsample the image to a tiny CGImage via ImageIO (thread-safe, cheap)
    /// and read raw RGBA bytes. Returns nil when the file cannot be decoded.
    private static func samples(_ url: URL, maxPx: Int = 96) -> [Sample]? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPx,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
        else { return nil }
        let w = cg.width, h = cg.height
        guard w > 0, h > 0,
              let ctx = CGContext(data: nil, width: w, height: h,
                                  bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = ctx.data
        else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        let ptr = data.assumingMemoryBound(to: UInt8.self)
        var out: [Sample] = []
        out.reserveCapacity(w * h)
        for i in 0..<(w * h) {
            let o = i * 4
            let a = Double(ptr[o + 3]) / 255
            guard a > 0.2 else { continue }   // skip transparent pixels
            out.append(Sample(r: Double(ptr[o]) / 255,
                              g: Double(ptr[o + 1]) / 255,
                              b: Double(ptr[o + 2]) / 255))
        }
        return out.isEmpty ? nil : out
    }

    /// Quantise by 4-bit RGB buckets, keep the most populated buckets, then
    /// order them dark -> light for the 3-stop wallpaper gradient.
    private static func dominant(_ all: [Sample], count: Int) -> [Sample] {
        var buckets: [Int32: (sum: (Double, Double, Double), n: Int)] = [:]
        for s in all {
            let key = (Int32(s.r * 15) << 8) | (Int32(s.g * 15) << 4) | Int32(s.b * 15)
            var e = buckets[key] ?? ((0, 0, 0), 0)
            e.sum.0 += s.r; e.sum.1 += s.g; e.sum.2 += s.b; e.n += 1
            buckets[key] = e
        }
        // Prefer buckets that are visually useful: mid luminance, not grey mush.
        let ranked = buckets.map { key, e -> (s: Sample, score: Double) in
            let s = Sample(r: e.sum.0 / Double(e.n),
                           g: e.sum.1 / Double(e.n),
                           b: e.sum.2 / Double(e.n))
            let lumPenalty = 1 - abs(s.luma - 0.42) * 1.4
            let score = Double(e.n) * (0.35 + s.sat) * max(0.15, lumPenalty)
            return (s, score)
        }.sorted { $0.score > $1.score }
        return Array(ranked.prefix(count).map(\.s))
    }

    /// Pull a palette out of a wallpaper. All colours are nudged dark so white
    /// boot-picker labels stay readable; accent/glow are lifted just enough to
    /// tint icons and selection UI.
    static func extract(from url: URL) -> Palette? {
        guard let all = samples(url) else { return nil }
        let mean = all.reduce(0) { $0 + $1.luma } / Double(all.count)
        let dom = dominant(all, count: 6)
        guard !dom.isEmpty else { return nil }

        // Three gradient stops from the darkest/richest of the dominant set.
        let baseSources = Array(dom.prefix(3))
        let base = baseSources.map { darken($0, to: 0.10...0.26).hex }

        // Accent = the most vivid dominant colour, glow = next distinct hue.
        let vivid = dom.sorted { $0.sat > $1.sat }
        let accentSample = vivid.first ?? dom[0]
        let glowSample = vivid.dropFirst().first(where: { s in
            hueDistance(s, accentSample) > 0.08
        }) ?? (vivid.count > 1 ? vivid[1] : accentSample)
        let accent = lighten(accentSample, to: 0.55...0.72, floorSat: 0.45).hex
        let glow = lighten(glowSample, to: 0.45...0.62, floorSat: 0.35).hex
        return Palette(base: base, accent: accent, glow: glow, meanLuma: mean)
    }

    // MARK: colour shaping

    /// Scale RGB so luma lands inside [lo, hi], keeping hue/chroma.
    private static func shaped(_ s: Sample, lo: Double, hi: Double) -> Sample {
        let target = min(hi, max(lo, s.luma))
        let k = s.luma > 0.001 ? target / s.luma : 1
        return Sample(r: s.r * k, g: s.g * k, b: s.b * k)
    }

    private static func darken(_ s: Sample, to range: ClosedRange<Double>) -> Sample {
        shaped(s, lo: range.lowerBound, hi: range.upperBound)
    }

    private static func lighten(_ s: Sample, to range: ClosedRange<Double>,
                                floorSat: Double) -> Sample {
        var out = shaped(s, lo: range.lowerBound, hi: range.upperBound)
        if out.sat < floorSat {
            // Boost chroma around the dominant channel so neutral walls still
            // yield a usable accent instead of flat grey.
            let mx = max(out.r, out.g, out.b)
            let mn = min(out.r, out.g, out.b)
            let span = max(0.08, mx - mn)
            let want = span * (floorSat / max(out.sat, 0.01))
            out = Sample(r: out.r + (out.r == mx ? want : -want * 0.3),
                         g: out.g + (out.g == mx ? want : -want * 0.3),
                         b: out.b + (out.b == mx ? want : -want * 0.3))
        }
        return out
    }

    private static func hueDistance(_ a: Sample, _ b: Sample) -> Double {
        func hue(_ s: Sample) -> Double {
            let mx = max(s.r, s.g, s.b), mn = min(s.r, s.g, s.b), d = mx - mn
            if d < 0.001 { return 0 }
            var h: Double
            if mx == s.r { h = ((s.g - s.b) / d).truncatingRemainder(dividingBy: 6) }
            else if mx == s.g { h = (s.b - s.r) / d + 2 }
            else { h = (s.r - s.g) / d + 4 }
            h *= 60
            return h < 0 ? h + 360 : h
        }
        let d = abs(hue(a) - hue(b))
        return min(d, 360 - d) / 180
    }
}
