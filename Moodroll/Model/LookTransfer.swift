import CoreGraphics
import CoreImage
import Foundation

/// Nudges a photo's colour and tone toward a board's look with plain Core Image filters.
/// It changes exposure, contrast, colour strength, warmth/tint and lifted blacks; it never repaints content.
enum LookTransfer {
    struct Adjustments: Equatable {
        var exposure: Double = 0     // EV
        var contrast: Double = 1
        var saturation: Double = 1
        var redBias: Double = 0
        var greenBias: Double = 0
        var blueBias: Double = 0
        var blackLift: Double = 0    // 0 ... 0.25 of full scale

        var isIdentity: Bool { self == Adjustments() }
    }

    /// What to change to move `tone` toward `target` by `strength` (0 ... 1).
    static func adjustments(from tone: Tone, to target: Tone, strength: Double) -> Adjustments {
        let s = min(1, max(0, strength))
        guard s > 0 else { return Adjustments() }
        func luminance(_ l: Double) -> Double { let f = (l + 16) / 116; return f * f * f }
        var a = Adjustments()
        a.exposure = clamp(log2(luminance(target.brightness) / max(luminance(tone.brightness), 0.002)) * s, -1.2, 1.2)
        a.contrast = clamp(1 + (target.contrast / max(tone.contrast, 1) - 1) * s * 0.7, 0.7, 1.35)
        a.saturation = clamp(1 + (target.saturation / max(tone.saturation, 1) - 1) * s, 0.35, 1.6)
        let dw = clamp(target.warmth - tone.warmth, -30, 30) * s
        let dt = clamp(target.tint - tone.tint, -20, 20) * s
        a.redBias = 0.0022 * dw + 0.0018 * dt
        a.greenBias = -0.0026 * dt
        a.blueBias = -0.0045 * dw + 0.0008 * dt
        a.blackLift = clamp((target.shadows - tone.shadows) / 100 * 0.9 * s, 0, 0.25)
        return a
    }

    static func apply(_ adjustments: Adjustments, to image: CGImage, context: CIContext = CIContext()) -> CGImage? {
        if adjustments.isIdentity { return image }
        var ci = CIImage(cgImage: image)
        if adjustments.exposure != 0 {
            ci = ci.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: adjustments.exposure])
        }
        ci = ci.applyingFilter("CIColorControls", parameters: [
            kCIInputSaturationKey: adjustments.saturation,
            kCIInputContrastKey: adjustments.contrast,
            kCIInputBrightnessKey: 0,
        ])
        if adjustments.redBias != 0 || adjustments.greenBias != 0 || adjustments.blueBias != 0 {
            ci = ci.applyingFilter("CIColorMatrix", parameters: [
                "inputBiasVector": CIVector(x: adjustments.redBias, y: adjustments.greenBias, z: adjustments.blueBias, w: 0),
            ])
        }
        if adjustments.blackLift > 0 {
            let lift = adjustments.blackLift
            ci = ci.applyingFilter("CIToneCurve", parameters: [
                "inputPoint0": CIVector(x: 0, y: lift),
                "inputPoint1": CIVector(x: 0.25, y: lift + (0.25 - lift) * 0.92),
                "inputPoint2": CIVector(x: 0.5, y: 0.5 + lift * 0.15),
                "inputPoint3": CIVector(x: 0.75, y: 0.75),
                "inputPoint4": CIVector(x: 1, y: 1),
            ])
        }
        ci = ci.cropped(to: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context.createCGImage(ci, from: ci.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
    }

    /// Grades `image` toward `profile` at `strength`, measuring the photo itself first.
    static func match(_ image: CGImage, to profile: AestheticProfile, strength: Double, context: CIContext = CIContext()) -> CGImage? {
        let tone = ImageAnalyzer.tone(of: ImageAnalyzer.labPixels(of: image))
        return apply(adjustments(from: tone, to: profile.tone, strength: strength), to: image, context: context)
    }

    private static func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double { min(hi, max(lo, v)) }
}
