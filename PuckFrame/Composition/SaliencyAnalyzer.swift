import UIKit
import CoreGraphics

/// Escaneo de composición 100% en el dispositivo.
///
/// Reduce la imagen a ~160 px de ancho, calcula un mapa de energía por píxel
/// (gradiente de Sobel + saturación), construye la imagen integral y busca el
/// rectángulo del aspecto pedido que más energía concentra, con bonus por
/// acercar el centro a un punto de tercios y penalización por tocar bordes
/// y por área excesiva. Si la escena es casi uniforme devuelve `nil`.
enum SaliencyAnalyzer {

    static func analyze(image: UIImage, aspectRatio: CGFloat, currentDisplayZoom: Double) -> ScanResult? {
        guard let cg = image.normalizedOrientation().cgImage else { return nil }
        return analyze(cgImage: cg, aspectRatio: aspectRatio, currentDisplayZoom: currentDisplayZoom)
    }

    static func analyze(cgImage: CGImage, aspectRatio: CGFloat, currentDisplayZoom: Double) -> ScanResult? {
        let targetWidth = 160
        let srcW = cgImage.width
        let srcH = cgImage.height
        guard srcW > 16, srcH > 16 else { return nil }
        let scale = CGFloat(targetWidth) / CGFloat(srcW)
        let w = targetWidth
        let h = max(16, Int((CGFloat(srcH) * scale).rounded()))

        // --- Reducir y leer píxeles RGBA ---
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &pixels,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))

        // --- Mapa de energía: 0,65 * Sobel + 0,35 * saturación ---
        var gray = [Double](repeating: 0, count: w * h)
        var saturation = [Double](repeating: 0, count: w * h)
        for i in 0..<(w * h) {
            let r = Double(pixels[i * 4]) / 255.0
            let g = Double(pixels[i * 4 + 1]) / 255.0
            let b = Double(pixels[i * 4 + 2]) / 255.0
            gray[i] = 0.299 * r + 0.587 * g + 0.114 * b
            let mx = max(r, max(g, b))
            let mn = min(r, min(g, b))
            saturation[i] = mx > 0.001 ? (mx - mn) / mx : 0
        }

        var energy = [Double](repeating: 0, count: w * h)
        var totalEnergy = 0.0
        var maxEnergy = 0.0001
        for y in 1..<(h - 1) {
            for x in 1..<(w - 1) {
                let i = y * w + x
                let gx = -gray[i - w - 1] - 2 * gray[i - 1] - gray[i + w - 1]
                    + gray[i - w + 1] + 2 * gray[i + 1] + gray[i + w + 1]
                let gy = -gray[i - w - 1] - 2 * gray[i - w] - gray[i - w + 1]
                    + gray[i + w - 1] + 2 * gray[i + w] + gray[i + w + 1]
                let sobel = min(1.0, (abs(gx) + abs(gy)) / 4.0)
                // Sesgo central leve: el sujeto suele estar cerca del centro.
                let cx = Double(x) / Double(w) - 0.5
                let cy = Double(y) / Double(h) - 0.5
                let centerBias = 1.0 - 0.25 * min(1.0, (cx * cx + cy * cy) * 4.0)
                let e = (0.65 * sobel + 0.35 * saturation[i]) * centerBias
                energy[i] = e
                totalEnergy += e
                if e > maxEnergy { maxEnergy = e }
            }
        }

        // Escena casi uniforme: no hay sujeto claro que proponer.
        let meanEnergy = totalEnergy / Double(w * h)
        guard meanEnergy > 0.012, maxEnergy > 0.12 else { return nil }

        // --- Imagen integral ---
        let iw = w + 1
        var integral = [Double](repeating: 0, count: iw * (h + 1))
        for y in 0..<h {
            var rowSum = 0.0
            for x in 0..<w {
                rowSum += energy[y * w + x]
                integral[(y + 1) * iw + (x + 1)] = integral[y * iw + (x + 1)] + rowSum
            }
        }
        func rectEnergy(x: Int, y: Int, rw: Int, rh: Int) -> Double {
            let x2 = x + rw
            let y2 = y + rh
            return integral[y2 * iw + x2] - integral[y * iw + x2]
                - integral[y2 * iw + x] + integral[y * iw + x]
        }

        // --- Búsqueda de rectángulos del aspecto pedido ---
        let thirdsPoints: [(Double, Double)] = [
            (1.0 / 3.0, 1.0 / 3.0), (2.0 / 3.0, 1.0 / 3.0),
            (1.0 / 3.0, 2.0 / 3.0), (2.0 / 3.0, 2.0 / 3.0)
        ]
        var bestScore = -Double.greatestFiniteMagnitude
        var bestRect = CGRect(x: 0.2, y: 0.2, width: 0.6, height: 0.6)

        let widthFractions: [Double] = [0.35, 0.45, 0.55, 0.65, 0.75, 0.85]
        let step = 4
        for fraction in widthFractions {
            var rw = Int(Double(w) * fraction)
            var rh = Int(Double(rw) / Double(aspectRatio))
            if rh > h {
                rh = h
                rw = Int(Double(rh) * Double(aspectRatio))
            }
            if rw < 24 || rh < 24 || rw > w || rh > h { continue }
            let areaFraction = Double(rw * rh) / Double(w * h)
            var y = 0
            while y + rh <= h {
                var x = 0
                while x + rw <= w {
                    let inside = rectEnergy(x: x, y: y, rw: rw, rh: rh)
                    var score = inside / totalEnergy - 0.35 * areaFraction
                    // Bonus de tercios según la cercanía del centro.
                    let centerX = (Double(x) + Double(rw) / 2.0) / Double(w)
                    let centerY = (Double(y) + Double(rh) / 2.0) / Double(h)
                    var nearest = Double.greatestFiniteMagnitude
                    for p in thirdsPoints {
                        let d = hypot(centerX - p.0, centerY - p.1)
                        if d < nearest { nearest = d }
                    }
                    score += 0.12 * max(0.0, 1.0 - nearest / 0.5)
                    // Penalización por tocar bordes.
                    if x == 0 { score -= 0.03 }
                    if y == 0 { score -= 0.03 }
                    if x + rw >= w { score -= 0.03 }
                    if y + rh >= h { score -= 0.03 }
                    if score > bestScore {
                        bestScore = score
                        bestRect = CGRect(
                            x: Double(x) / Double(w),
                            y: Double(y) / Double(h),
                            width: Double(rw) / Double(w),
                            height: Double(rh) / Double(h)
                        )
                    }
                    x += step
                }
                y += step
            }
        }

        // Zoom sugerido: el que haría que el marco llenase el ancho visible.
        let suggested = min(6.0, max(0.5, currentDisplayZoom / max(0.1, Double(bestRect.width))))
        let advice = coachingText(for: bestRect, suggestedZoom: suggested, currentZoom: currentDisplayZoom)
        return ScanResult(normalizedRect: bestRect, suggestedDisplayZoom: suggested, advice: advice)
    }

    private static func coachingText(for rect: CGRect, suggestedZoom: Double, currentZoom: Double) -> String {
        let centerX = rect.midX
        let centerY = rect.midY
        var parts: [String] = []
        if centerX < 0.38 {
            parts.append("Sujeto a la izquierda: deja aire a la derecha")
        } else if centerX > 0.62 {
            parts.append("Sujeto a la derecha: deja aire a la izquierda")
        }
        if centerY < 0.35 {
            parts.append("inclina un poco hacia arriba")
        } else if centerY > 0.65 {
            parts.append("inclina un poco hacia abajo")
        }
        if suggestedZoom > currentZoom * 1.25 {
            parts.append("acércate o sube el zoom")
        } else if suggestedZoom < currentZoom * 0.8 {
            parts.append("aléjate un poco o baja el zoom")
        }
        if parts.isEmpty {
            return "Buena composición: dispara cuando el obturador se ilumine"
        }
        let joined = parts.joined(separator: ", ")
        return joined.prefix(1).uppercased() + joined.dropFirst()
    }
}
