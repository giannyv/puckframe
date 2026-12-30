import UIKit
import CoreImage

enum FilmLook: String, CaseIterable, Identifiable {
    case original = "Original"
    case clean = "Limpio"
    case dusk = "Atardecer"
    case cine = "Cine"
    case honey = "Miel"
    case siena = "Siena"
    case mono = "Mono"
    var id: String { rawValue }
}

enum FrameStyle: String, CaseIterable, Identifiable {
    case none = "Sin marco"
    case white = "Blanco"
    case black = "Negro"
    case paper = "Papel"
    case data = "Datos"
    var id: String { rawValue }
}

struct EditAdjustments: Equatable {
    var exposure: Double = 0        // EV, -1...1
    var contrast: Double = 1        // 0,7...1,3
    var saturation: Double = 1      // 0...1,6
    var temperature: Double = 0     // -1...1 (frío...cálido)
    var grain: Double = 0           // 0...1
    var vignette: Double = 0        // 0...1
}

/// Revelado con CoreImage. Un único CIContext reutilizado.
/// Preview reducida; render completo solo al exportar.
enum ImageProcessor {
    private static let context = CIContext(options: [.useSoftwareRenderer: false])

    static func render(image: UIImage,
                       look: FilmLook,
                       adjustments: EditAdjustments,
                       frame: FrameStyle,
                       displayZoom: Double,
                       date: Date,
                       maxDimension: CGFloat) -> UIImage {
        let source = image.normalizedOrientation().resized(maxDimension: maxDimension)
        guard let cg = source.cgImage else { return source }
        var ci = CIImage(cgImage: cg)
        let extent = ci.extent

        ci = applyLook(look, to: ci)

        if adjustments.exposure != 0,
           let filter = CIFilter(name: "CIExposureAdjust") {
            filter.setValue(ci, forKey: kCIInputImageKey)
            filter.setValue(Float(adjustments.exposure), forKey: kCIInputEVKey)
            if let output = filter.outputImage { ci = output }
        }
        if adjustments.temperature != 0,
           let filter = CIFilter(name: "CITemperatureAndTint") {
            filter.setValue(ci, forKey: kCIInputImageKey)
            // Neutro 6500K; desplazar hacia cálido/frío según el slider.
            let neutral = CIVector(x: 6500 - CGFloat(adjustments.temperature) * 1800, y: 0)
            filter.setValue(neutral, forKey: "inputNeutral")
            filter.setValue(CIVector(x: 6500, y: 0), forKey: "inputTargetNeutral")
            if let output = filter.outputImage { ci = output }
        }
        if let filter = CIFilter(name: "CIColorControls") {
            filter.setValue(ci, forKey: kCIInputImageKey)
            filter.setValue(Float(adjustments.saturation), forKey: kCIInputSaturationKey)
            filter.setValue(Float(adjustments.contrast), forKey: kCIInputContrastKey)
            filter.setValue(0, forKey: kCIInputBrightnessKey)
            if let output = filter.outputImage { ci = output }
        }
        if adjustments.vignette > 0.01,
           let filter = CIFilter(name: "CIVignette") {
            filter.setValue(ci, forKey: kCIInputImageKey)
            filter.setValue(Float(adjustments.vignette * 1.6), forKey: kCIInputIntensityKey)
            filter.setValue(Float(max(extent.width, extent.height) / 1.6), forKey: kCIInputRadiusKey)
            if let output = filter.outputImage { ci = output }
        }
        if adjustments.grain > 0.01 {
            ci = applyGrain(amount: adjustments.grain, to: ci, extent: extent)
        }

        guard let rendered = context.createCGImage(ci, from: extent) else { return source }
        let developed = UIImage(cgImage: rendered)
        return applyFrame(frame, to: developed, displayZoom: displayZoom, date: date)
    }

    // MARK: Looks

    private static func applyLook(_ look: FilmLook, to image: CIImage) -> CIImage {
        switch look {
        case .original:
            return image
        case .clean:
            return colorControls(image, saturation: 1.08, contrast: 1.05, brightness: 0.02)
        case .dusk:
            var ci = colorControls(image, saturation: 1.18, contrast: 1.08, brightness: -0.02)
            ci = temperature(ci, neutralKelvin: 5200)
            return sepia(ci, intensity: 0.18)
        case .cine:
            var ci = colorControls(image, saturation: 0.82, contrast: 1.14, brightness: -0.03)
            ci = temperature(ci, neutralKelvin: 7200)
            return ci
        case .honey:
            var ci = colorControls(image, saturation: 1.12, contrast: 1.02, brightness: 0.03)
            ci = temperature(ci, neutralKelvin: 5600)
            return sepia(ci, intensity: 0.28)
        case .siena:
            var ci = colorControls(image, saturation: 0.94, contrast: 1.06, brightness: 0.0)
            ci = temperature(ci, neutralKelvin: 5800)
            return sepia(ci, intensity: 0.42)
        case .mono:
            if let filter = CIFilter(name: "CIPhotoEffectNoir") {
                filter.setValue(image, forKey: kCIInputImageKey)
                if let output = filter.outputImage { return output }
            }
            return colorControls(image, saturation: 0, contrast: 1.1, brightness: 0)
        }
    }

    private static func colorControls(_ image: CIImage, saturation: Float,
                                      contrast: Float, brightness: Float) -> CIImage {
        guard let filter = CIFilter(name: "CIColorControls") else { return image }
        filter.setValue(image, forKey: kCIInputImageKey)
        filter.setValue(saturation, forKey: kCIInputSaturationKey)
        filter.setValue(contrast, forKey: kCIInputContrastKey)
        filter.setValue(brightness, forKey: kCIInputBrightnessKey)
        return filter.outputImage ?? image
    }

    private static func temperature(_ image: CIImage, neutralKelvin: CGFloat) -> CIImage {
        guard let filter = CIFilter(name: "CITemperatureAndTint") else { return image }
        filter.setValue(image, forKey: kCIInputImageKey)
        filter.setValue(CIVector(x: neutralKelvin, y: 0), forKey: "inputNeutral")
        filter.setValue(CIVector(x: 6500, y: 0), forKey: "inputTargetNeutral")
        return filter.outputImage ?? image
    }

    private static func sepia(_ image: CIImage, intensity: Float) -> CIImage {
        guard let filter = CIFilter(name: "CISepiaTone") else { return image }
        filter.setValue(image, forKey: kCIInputImageKey)
        filter.setValue(intensity, forKey: kCIInputIntensityKey)
        return filter.outputImage ?? image
    }

    private static func applyGrain(amount: Double, to image: CIImage, extent: CGRect) -> CIImage {
        guard let random = CIFilter(name: "CIRandomGenerator"),
              var noise = random.outputImage else { return image }
        noise = noise.cropped(to: extent)
        // Ruido a blanco y negro con alfa baja.
        if let mono = CIFilter(name: "CIColorControls") {
            mono.setValue(noise, forKey: kCIInputImageKey)
            mono.setValue(0, forKey: kCIInputSaturationKey)
            mono.setValue(1, forKey: kCIInputContrastKey)
            mono.setValue(0, forKey: kCIInputBrightnessKey)
            if let output = mono.outputImage { noise = output }
        }
        if let alpha = CIFilter(name: "CIColorMatrix") {
            alpha.setValue(noise, forKey: kCIInputImageKey)
            alpha.setValue(CIVector(x: 0, y: 0, z: 0, w: CGFloat(amount * 0.32)),
                           forKey: "inputAVector")
            if let output = alpha.outputImage { noise = output }
        }
        guard let composite = CIFilter(name: "CISourceOverCompositing") else { return image }
        composite.setValue(noise, forKey: kCIInputImageKey)
        composite.setValue(image, forKey: kCIInputBackgroundImageKey)
        return composite.outputImage?.cropped(to: extent) ?? image
    }

    // MARK: Marcos

    private static func applyFrame(_ frame: FrameStyle, to image: UIImage,
                                   displayZoom: Double, date: Date) -> UIImage {
        guard frame != .none else { return image }
        let w = image.size.width
        let h = image.size.height
        let side = max(w, h) * 0.045
        let bottomExtra: CGFloat = frame == .data ? max(w, h) * 0.11 : 0
        let canvasSize = CGSize(width: w + side * 2, height: h + side * 2 + bottomExtra)

        let background: UIColor
        switch frame {
        case .white, .data: background = .white
        case .black: background = .black
        case .paper: background = UIColor(red: 0.96, green: 0.94, blue: 0.89, alpha: 1)
        case .none: background = .clear
        }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: canvasSize, format: format).image { context in
            background.setFill()
            context.fill(CGRect(origin: .zero, size: canvasSize))
            image.draw(in: CGRect(x: side, y: side, width: w, height: h))
            if frame == .paper {
                UIColor.black.withAlphaComponent(0.18).setStroke()
                let border = UIBezierPath(rect: CGRect(x: side, y: side, width: w, height: h))
                border.lineWidth = max(1, w * 0.0015)
                border.stroke()
            }
            if frame == .data {
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: "es_ES")
                formatter.dateFormat = "d MMM yyyy · HH:mm"
                let zoomText = displayZoom == displayZoom.rounded()
                    ? String(format: "×%.0f", displayZoom)
                    : String(format: "×%.1f", displayZoom).replacingOccurrences(of: ".", with: ",")
                let text = "Shot on iPhone · PuckFrame · \(zoomText) · \(formatter.string(from: date))"
                let fontSize = max(18, w * 0.028)
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: UIFont.monospacedSystemFont(ofSize: fontSize, weight: .medium),
                    .foregroundColor: UIColor.black
                ]
                let textSize = (text as NSString).size(withAttributes: attributes)
                let origin = CGPoint(
                    x: (canvasSize.width - textSize.width) / 2,
                    y: side + h + (side + bottomExtra - textSize.height) / 2
                )
                (text as NSString).draw(at: origin, withAttributes: attributes)
            }
        }
    }
}
