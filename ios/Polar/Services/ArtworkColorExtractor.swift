import UIKit
import SwiftUI

/// Cache box wrapper for storing ArtworkPalette in NSCache.
private final class PaletteCacheBox: NSObject {
    let palette: ArtworkPalette
    init(palette: ArtworkPalette) {
        self.palette = palette
    }
}

/// Service that extracts tonally balanced 60-30-10 color palettes from episode artwork
/// with WCAG-compliant dynamic text contrast calculations.
public actor ArtworkColorExtractor {
    public static let shared = ArtworkColorExtractor()

    private let cache = NSCache<NSString, PaletteCacheBox>()

    private init() {
        cache.countLimit = 100
    }

    /// Retrieves a cached palette or asynchronously extracts a new one from the artwork URL.
    public func extractPalette(from urlString: String?) async -> ArtworkPalette {
        guard let urlString = urlString, !urlString.isEmpty else {
            return .default
        }

        let cacheKey = NSString(string: urlString)
        if let cached = cache.object(forKey: cacheKey) {
            return cached.palette
        }

        guard let url = URL(string: urlString) else {
            return .default
        }

        do {
            let image: UIImage?
            if url.isFileURL {
                image = UIImage(contentsOfFile: url.path)
            } else {
                let (data, _) = try await URLSession.shared.data(from: url)
                image = UIImage(data: data)
            }
            guard let image else {
                return .default
            }

            let palette = await Task.detached(priority: .userInitiated) {
                Self.processImage(image)
            }.value

            cache.setObject(PaletteCacheBox(palette: palette), forKey: cacheKey)
            return palette
        } catch {
            return .default
        }
    }

    /// Directly extracts a palette from an in-memory UIImage (useful for unit testing and offline images).
    public static func processImage(_ image: UIImage) -> ArtworkPalette {
        let targetSize = CGSize(width: 64, height: 64)
        guard let cgImage = downscale(image: image, to: targetSize) else {
            return .default
        }

        let width = cgImage.width
        let height = cgImage.height
        let bytesPerPixel = 4
        let bytesPerRow = width * bytesPerPixel
        var rawData = [UInt8](repeating: 0, count: width * height * bytesPerPixel)

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue

        guard let context = CGContext(
            data: &rawData,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return .default
        }

        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        struct PixelSample {
            let r: Double
            let g: Double
            let b: Double
            let h: Double
            let s: Double
            let v: Double
        }

        var samples: [PixelSample] = []
        samples.reserveCapacity(width * height)

        for y in 0..<height {
            for x in 0..<width {
                let offset = (y * bytesPerRow) + (x * bytesPerPixel)
                let a = Double(rawData[offset + 3]) / 255.0
                guard a > 0.5 else { continue }

                let r = Double(rawData[offset]) / 255.0
                let g = Double(rawData[offset + 1]) / 255.0
                let b = Double(rawData[offset + 2]) / 255.0

                let (h, s, v) = rgbToHsb(r: r, g: g, b: b)
                samples.append(PixelSample(r: r, g: g, b: b, h: h, s: s, v: v))
            }
        }

        guard !samples.isEmpty else {
            return .default
        }

        // Group into hue bins (18 bins of 20 degrees each)
        let binCount = 18
        var bins = [[PixelSample]](repeating: [], count: binCount)

        for sample in samples {
            let binIndex = min(binCount - 1, max(0, Int(sample.h * Double(binCount))))
            bins[binIndex].append(sample)
        }

        // Find the most frequent bin for dominant color
        var dominantBinIndex = 0
        var maxBinCount = 0
        for (i, bin) in bins.enumerated() {
            if bin.count > maxBinCount {
                maxBinCount = bin.count
                dominantBinIndex = i
            }
        }

        let dominantSamples = bins[dominantBinIndex]
        let avgDomR = dominantSamples.map(\.r).reduce(0, +) / Double(dominantSamples.count)
        let avgDomG = dominantSamples.map(\.g).reduce(0, +) / Double(dominantSamples.count)
        let avgDomB = dominantSamples.map(\.b).reduce(0, +) / Double(dominantSamples.count)
        let (domH, domS, domV) = rgbToHsb(r: avgDomR, g: avgDomG, b: avgDomB)

        // Find best accent (high saturation & moderate-to-high brightness)
        var bestAccentSample: PixelSample?
        var maxAccentScore: Double = -1

        for sample in samples {
            if sample.v >= 0.35 && sample.v <= 0.98 {
                let score = (sample.s * 1.5) + (sample.v * 0.8)
                if score > maxAccentScore {
                    maxAccentScore = score
                    bestAccentSample = sample
                }
            }
        }

        let accentRGB: (r: Double, g: Double, b: Double)
        let resolvedAccent: PolarAccent?
        if let bestAccent = bestAccentSample, bestAccent.s >= 0.25 {
            let calibrated = calibrateHelvetAccent(h: bestAccent.h, s: bestAccent.s, v: bestAccent.v)
            resolvedAccent = calibrated
            accentRGB = (calibrated.darkRGB.0, calibrated.darkRGB.1, calibrated.darkRGB.2)
        } else if domS >= 0.25 {
            let calibrated = calibrateHelvetAccent(h: domH, s: domS, v: domV)
            resolvedAccent = calibrated
            accentRGB = (calibrated.darkRGB.0, calibrated.darkRGB.1, calibrated.darkRGB.2)
        } else {
            // Monochrome or near-neutral artwork -> fall back cleanly to Polar Electric Cyan
            resolvedAccent = nil
            accentRGB = (34.0 / 255.0, 211.0 / 255.0, 238.0 / 255.0)
        }

        // Find 30% secondary / complementary color
        var bestSecondarySample: PixelSample?
        var maxSecondaryCount = 0

        for (i, bin) in bins.enumerated() {
            guard !bin.isEmpty else { continue }
            let binHue = Double(i) / Double(binCount)
            let hueDiff = min(abs(binHue - domH), 1.0 - abs(binHue - domH))
            if hueDiff >= 0.15 { // at least ~54 degrees difference
                if bin.count > maxSecondaryCount {
                    maxSecondaryCount = bin.count
                    let avgR = bin.map(\.r).reduce(0, +) / Double(bin.count)
                    let avgG = bin.map(\.g).reduce(0, +) / Double(bin.count)
                    let avgB = bin.map(\.b).reduce(0, +) / Double(bin.count)
                    let (h, s, v) = rgbToHsb(r: avgR, g: avgG, b: avgB)
                    bestSecondarySample = PixelSample(r: avgR, g: avgG, b: avgB, h: h, s: s, v: v)
                }
            }
        }

        let secondaryRGB: (r: Double, g: Double, b: Double)
        if let sec = bestSecondarySample {
            secondaryRGB = (sec.r, sec.g, sec.b)
        } else {
            // Algorithmic complementary (180 degree shift)
            let compH = (domH + 0.5).truncatingRemainder(dividingBy: 1.0)
            secondaryRGB = hsbToRgb(h: compH, s: max(0.35, min(0.65, domS)), b: max(0.20, min(0.40, domV)))
        }

        // Anchor background gradient tone (grounded dark shade of dominant)
        // Keep dominant and dark anchor within deep, atmospheric ranges so that
        // the player modal canvas is always deeply immersive and never washed out or bright.
        let domAnchorRGB = hsbToRgb(
            h: domH,
            s: min(0.70, max(0.20, domS)),
            b: min(0.28, max(0.10, domV * 0.35))
        )
        let darkAnchorRGB = hsbToRgb(
            h: domH,
            s: min(0.85, domS * 1.15),
            b: max(0.04, min(0.09, domV * 0.14))
        )

        // MARK: - WCAG 2.1 Contrast Calculations
        // Polar's player modal is an immersive dark canvas.
        // Typography is calibrated to crisp white and high-contrast silver (>= 12:1 ratio).
        let textPrimary = Color.white
        let textSecondary = Color(red: 226/255, green: 232/255, blue: 240/255) // #E2E8F0
        let textMuted = Color(red: 160/255, green: 174/255, blue: 192/255) // #A0AEC0
        let isBackgroundLight = false

        // Compute high-contrast control color on top of Accent
        let controlOnAccent: Color
        if let resolvedAccent {
            controlOnAccent = resolvedAccent.onFill
        } else {
            let accentLuminance = relativeLuminance(r: accentRGB.r, g: accentRGB.g, b: accentRGB.b)
            let accentBlackContrast = contrastRatio(l1: accentLuminance, l2: 0.0)
            let accentWhiteContrast = contrastRatio(l1: accentLuminance, l2: 1.0)
            controlOnAccent = accentBlackContrast >= accentWhiteContrast ? Color(red: 22/255, green: 22/255, blue: 20/255) : Color.white
        }

        return ArtworkPalette(
            dominant: Color(red: domAnchorRGB.r, green: domAnchorRGB.g, blue: domAnchorRGB.b),
            dominantDark: Color(red: darkAnchorRGB.r, green: darkAnchorRGB.g, blue: darkAnchorRGB.b),
            secondary: Color(red: secondaryRGB.r, green: secondaryRGB.g, blue: secondaryRGB.b),
            accent: Color(red: accentRGB.r, green: accentRGB.g, blue: accentRGB.b),
            resolvedAccent: resolvedAccent,
            textPrimary: textPrimary,
            textSecondary: textSecondary,
            textMuted: textMuted,
            controlOnAccent: controlOnAccent,
            isBackgroundLight: isBackgroundLight
        )
    }

    /// Calibrate a podcast artwork hue into a Helvet 2.0 adaptive `PolarAccent`
    /// with WCAG AA >= 4.5:1 text contrast on both Light (`#F5F4F1`) and Dark (`#19191B`) surfaces.
    public static func calibrateHelvetAccent(h: Double, s: Double, v: Double) -> PolarAccent {
        let clampedS = min(0.86, max(0.45, s))
        let lightSurfaceLum = relativeLuminance(r: 0.961, g: 0.957, b: 0.945) // #F5F4F1
        let darkSurfaceLum = relativeLuminance(r: 0.098, g: 0.098, b: 0.106)  // #19191B

        // Light mode ink/icon accent: darken brightness until >= 4.8:1 against #F5F4F1
        var lightB = min(0.68, max(0.32, v))
        var lightRGB = hsbToRgb(h: h, s: min(0.92, clampedS + 0.08), b: lightB)
        while contrastRatio(l1: relativeLuminance(r: lightRGB.r, g: lightRGB.g, b: lightRGB.b), l2: lightSurfaceLum) < 4.8 && lightB > 0.18 {
            lightB -= 0.04
            lightRGB = hsbToRgb(h: h, s: min(0.92, clampedS + 0.08), b: lightB)
        }

        // Dark mode ink/icon accent: lift brightness until >= 5.2:1 against #19191B
        var darkB = max(0.76, min(0.96, v))
        var darkS = min(0.76, max(0.45, clampedS))
        var darkRGB = hsbToRgb(h: h, s: darkS, b: darkB)
        while contrastRatio(l1: relativeLuminance(r: darkRGB.r, g: darkRGB.g, b: darkRGB.b), l2: darkSurfaceLum) < 5.2 && (darkB < 0.98 || darkS > 0.30) {
            if darkB < 0.98 {
                darkB = min(0.98, darkB + 0.05)
            } else {
                darkS = max(0.30, darkS - 0.06)
            }
            darkRGB = hsbToRgb(h: h, s: darkS, b: darkB)
        }

        // Solid pill CTA fill: crisp saturated tone matching Swiss precision accents
        let fillRGB = lightRGB
        let fillLum = relativeLuminance(r: fillRGB.r, g: fillRGB.g, b: fillRGB.b)
        let whiteContrast = contrastRatio(l1: fillLum, l2: 1.0)
        let darkInkLum = relativeLuminance(r: 0.086, g: 0.086, b: 0.078)
        let darkContrast = contrastRatio(l1: fillLum, l2: darkInkLum)
        let onFillIsDark = darkContrast > whiteContrast

        let hoverLightRGB = hsbToRgb(h: h, s: min(0.95, clampedS + 0.10), b: max(0.14, lightB - 0.07))
        let hoverDarkRGB = hsbToRgb(h: h, s: min(0.88, clampedS), b: min(0.92, lightB + 0.09))

        return PolarAccent(
            light: (lightRGB.r, lightRGB.g, lightRGB.b),
            dark: (darkRGB.r, darkRGB.g, darkRGB.b),
            fillLight: (fillRGB.r, fillRGB.g, fillRGB.b),
            fillDark: (fillRGB.r, fillRGB.g, fillRGB.b),
            hoverLight: (hoverLightRGB.r, hoverLightRGB.g, hoverLightRGB.b),
            hoverDark: (hoverDarkRGB.r, hoverDarkRGB.g, hoverDarkRGB.b),
            onFillIsDark: onFillIsDark
        )
    }

    // MARK: - Color Math Helpers

    public static func relativeLuminance(r: Double, g: Double, b: Double) -> Double {
        func linearize(_ c: Double) -> Double {
            c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return (0.2126 * linearize(r)) + (0.7152 * linearize(g)) + (0.0722 * linearize(b))
    }

    public static func contrastRatio(l1: Double, l2: Double) -> Double {
        let lighter = max(l1, l2)
        let darker = min(l1, l2)
        return (lighter + 0.05) / (darker + 0.05)
    }

    public static func rgbToHsb(r: Double, g: Double, b: Double) -> (h: Double, s: Double, b: Double) {
        let maxVal = max(r, max(g, b))
        let minVal = min(r, min(g, b))
        let delta = maxVal - minVal

        var h: Double = 0
        let s: Double = maxVal == 0 ? 0 : delta / maxVal
        let v: Double = maxVal

        if delta != 0 {
            if maxVal == r {
                h = ((g - b) / delta).truncatingRemainder(dividingBy: 6.0)
            } else if maxVal == g {
                h = ((b - r) / delta) + 2.0
            } else {
                h = ((r - g) / delta) + 4.0
            }
            h /= 6.0
            if h < 0 { h += 1.0 }
        }

        return (h, s, v)
    }

    public static func hsbToRgb(h: Double, s: Double, b: Double) -> (r: Double, g: Double, b: Double) {
        if s == 0 {
            return (b, b, b)
        }

        let hPrime = (h * 360.0) / 60.0
        let i = floor(hPrime)
        let f = hPrime - i
        let p = b * (1.0 - s)
        let q = b * (1.0 - s * f)
        let t = b * (1.0 - s * (1.0 - f))

        switch Int(i) % 6 {
        case 0: return (b, t, p)
        case 1: return (q, b, p)
        case 2: return (p, b, t)
        case 3: return (p, q, b)
        case 4: return (t, p, b)
        default: return (b, p, q)
        }
    }

    private static func downscale(image: UIImage, to size: CGSize) -> CGImage? {
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1.0
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let renderedImage = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        return renderedImage.cgImage
    }
}
