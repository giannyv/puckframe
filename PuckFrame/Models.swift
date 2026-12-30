import SwiftUI
import UIKit

/// Relación de aspecto del marco de composición.
struct AspectOption: Identifiable, Hashable {
    let id: String
    let label: String
    /// ancho / alto
    let ratio: CGFloat

    static let all: [AspectOption] = [
        AspectOption(id: "3:4", label: "3:4", ratio: 3.0 / 4.0),
        AspectOption(id: "4:5", label: "4:5", ratio: 4.0 / 5.0),
        AspectOption(id: "1:1", label: "1:1", ratio: 1.0),
        AspectOption(id: "9:16", label: "9:16", ratio: 9.0 / 16.0),
        AspectOption(id: "4:3", label: "4:3", ratio: 4.0 / 3.0),
        AspectOption(id: "16:9", label: "16:9", ratio: 16.0 / 9.0)
    ]
}

enum ScanMode: String, CaseIterable, Identifiable {
    case scan = "Escanear"
    case manual = "Mi encuadre"
    var id: String { rawValue }
}

/// Foto ya recortada al marco, lista para el editor.
struct CapturedPhoto: Identifiable {
    let id = UUID()
    let image: UIImage
    /// Zoom de visualización con el que se disparó (0,5 / 1 / 2 / 3…).
    let displayZoom: Double
    let date: Date
}

/// Resultado de un escaneo de composición.
struct ScanResult {
    /// Rectángulo normalizado (0-1) en el espacio de la imagen analizada.
    let normalizedRect: CGRect
    let suggestedDisplayZoom: Double
    let advice: String
}

/// Utilidades de mapeo entre un contenedor con aspect-fill y la imagen que lo llena.
enum AspectFillMapper {
    /// Región normalizada de la imagen visible dentro del contenedor (aspect-fill, centrada).
    static func visibleRect(imageSize: CGSize, containerSize: CGSize) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0,
              containerSize.width > 0, containerSize.height > 0 else {
            return CGRect(x: 0, y: 0, width: 1, height: 1)
        }
        let imageAspect = imageSize.width / imageSize.height
        let containerAspect = containerSize.width / containerSize.height
        if imageAspect > containerAspect {
            // La imagen es más ancha: se recortan los lados.
            let visibleWidth = containerAspect / imageAspect
            return CGRect(x: (1 - visibleWidth) / 2, y: 0, width: visibleWidth, height: 1)
        } else {
            let visibleHeight = imageAspect / containerAspect
            return CGRect(x: 0, y: (1 - visibleHeight) / 2, width: 1, height: visibleHeight)
        }
    }

    /// Rectángulo normalizado en imagen -> normalizado en contenedor.
    static func imageRectToContainer(_ rect: CGRect, imageSize: CGSize, containerSize: CGSize) -> CGRect {
        let v = visibleRect(imageSize: imageSize, containerSize: containerSize)
        return CGRect(
            x: (rect.minX - v.minX) / v.width,
            y: (rect.minY - v.minY) / v.height,
            width: rect.width / v.width,
            height: rect.height / v.height
        )
    }

    /// Rectángulo normalizado en contenedor -> normalizado en imagen.
    static func containerRectToImage(_ rect: CGRect, imageSize: CGSize, containerSize: CGSize) -> CGRect {
        let v = visibleRect(imageSize: imageSize, containerSize: containerSize)
        return CGRect(
            x: v.minX + rect.minX * v.width,
            y: v.minY + rect.minY * v.height,
            width: rect.width * v.width,
            height: rect.height * v.height
        )
    }

    /// Limita un rectángulo normalizado al interior del contenedor manteniendo su tamaño si cabe.
    static func clamped(_ rect: CGRect) -> CGRect {
        var r = rect
        r.size.width = min(max(r.width, 0.08), 1)
        r.size.height = min(max(r.height, 0.08), 1)
        r.origin.x = min(max(r.minX, 0), 1 - r.width)
        r.origin.y = min(max(r.minY, 0), 1 - r.height)
        return r
    }
}

extension UIImage {
    /// Devuelve la imagen con la orientación aplicada a los píxeles (`.up`).
    func normalizedOrientation() -> UIImage {
        if imageOrientation == .up { return self }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { _ in
            draw(in: CGRect(origin: .zero, size: size))
        }
    }

    /// Recorta con un rectángulo normalizado (0-1) sobre la imagen ya orientada.
    func cropped(toNormalized rect: CGRect) -> UIImage {
        let upright = normalizedOrientation()
        guard let cg = upright.cgImage else { return upright }
        let w = CGFloat(cg.width)
        let h = CGFloat(cg.height)
        let pixelRect = CGRect(
            x: rect.minX * w,
            y: rect.minY * h,
            width: rect.width * w,
            height: rect.height * h
        ).integral.intersection(CGRect(x: 0, y: 0, width: w, height: h))
        guard pixelRect.width > 8, pixelRect.height > 8,
              let cropped = cg.cropping(to: pixelRect) else { return upright }
        return UIImage(cgImage: cropped, scale: 1, orientation: .up)
    }

    /// Copia reducida para que el lado mayor no supere `maxDimension`.
    func resized(maxDimension: CGFloat) -> UIImage {
        let longest = max(size.width, size.height)
        guard longest > maxDimension, longest > 0 else { return self }
        let scale = maxDimension / longest
        let newSize = CGSize(width: size.width * scale, height: size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: newSize, format: format).image { _ in
            draw(in: CGRect(origin: .zero, size: newSize))
        }
    }
}

enum Haptics {
    static func tap() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
    static func aligned() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
    static func shutter() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }
}
