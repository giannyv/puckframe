import SwiftUI

/// Marco amarillo de composición: arrastrable, redimensionable desde la
/// esquina inferior derecha, con oscurecimiento exterior, esquinas tipo
/// bracket y rejilla de tercios opcional.
/// El rectángulo va normalizado (0-1) respecto al contenedor.
struct FrameOverlayView: View {
    @Binding var normalizedRect: CGRect
    let aspect: AspectOption
    let containerSize: CGSize
    let showGrid: Bool
    let isAligned: Bool

    @State private var dragStartRect: CGRect?
    @State private var resizeStartRect: CGRect?

    private var frameRect: CGRect {
        CGRect(
            x: normalizedRect.minX * containerSize.width,
            y: normalizedRect.minY * containerSize.height,
            width: normalizedRect.width * containerSize.width,
            height: normalizedRect.height * containerSize.height
        )
    }

    private var frameColor: Color {
        isAligned ? Color(red: 0.35, green: 0.95, blue: 0.45) : Color(red: 1, green: 0.84, blue: 0.04)
    }

    var body: some View {
        ZStack {
            dimmingLayer
                .allowsHitTesting(false)

            if showGrid {
                thirdsGrid
                    .allowsHitTesting(false)
            }

            brackets
                .allowsHitTesting(false)

            // Zona de arrastre interior
            Color.clear
                .contentShape(Rectangle())
                .frame(width: frameRect.width, height: frameRect.height)
                .position(x: frameRect.midX, y: frameRect.midY)
                .gesture(dragGesture)
                .accessibilityLabel("Marco de composición, arrastra para moverlo")

            sizeLabel
                .allowsHitTesting(false)

            resizeHandle
        }
        .frame(width: containerSize.width, height: containerSize.height)
    }

    // MARK: Capas

    private var dimmingLayer: some View {
        Path { path in
            path.addRect(CGRect(origin: .zero, size: containerSize))
            path.addRect(frameRect)
        }
        .fill(Color.black.opacity(0.45), style: FillStyle(eoFill: true))
    }

    private var thirdsGrid: some View {
        Path { path in
            for i in 1...2 {
                let x = frameRect.minX + frameRect.width * CGFloat(i) / 3
                path.move(to: CGPoint(x: x, y: frameRect.minY))
                path.addLine(to: CGPoint(x: x, y: frameRect.maxY))
                let y = frameRect.minY + frameRect.height * CGFloat(i) / 3
                path.move(to: CGPoint(x: frameRect.minX, y: y))
                path.addLine(to: CGPoint(x: frameRect.maxX, y: y))
            }
        }
        .stroke(Color.white.opacity(0.35), lineWidth: 0.75)
    }

    private var brackets: some View {
        let length = min(34, min(frameRect.width, frameRect.height) * 0.28)
        return Path { path in
            let corners: [(CGPoint, CGFloat, CGFloat)] = [
                (CGPoint(x: frameRect.minX, y: frameRect.minY), 1, 1),
                (CGPoint(x: frameRect.maxX, y: frameRect.minY), -1, 1),
                (CGPoint(x: frameRect.minX, y: frameRect.maxY), 1, -1),
                (CGPoint(x: frameRect.maxX, y: frameRect.maxY), -1, -1)
            ]
            for (corner, dx, dy) in corners {
                path.move(to: CGPoint(x: corner.x + dx * length, y: corner.y))
                path.addLine(to: corner)
                path.addLine(to: CGPoint(x: corner.x, y: corner.y + dy * length))
            }
        }
        .stroke(frameColor, style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
        .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
    }

    private var sizeLabel: some View {
        Text("\(Int((normalizedRect.width * 100).rounded()))%")
            .font(.caption2.weight(.semibold).monospacedDigit())
            .foregroundStyle(.black)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(frameColor, in: Capsule())
            .position(x: frameRect.midX, y: max(14, frameRect.minY - 16))
    }

    private var resizeHandle: some View {
        Circle()
            .fill(frameColor)
            .frame(width: 26, height: 26)
            .overlay(
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.black)
            )
            .shadow(color: .black.opacity(0.4), radius: 4, y: 2)
            .position(x: frameRect.maxX, y: frameRect.maxY)
            .gesture(resizeGesture)
            .accessibilityLabel("Redimensionar el marco")
    }

    // MARK: Gestos

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                if dragStartRect == nil { dragStartRect = normalizedRect }
                guard let start = dragStartRect,
                      containerSize.width > 0, containerSize.height > 0 else { return }
                var rect = start
                rect.origin.x += value.translation.width / containerSize.width
                rect.origin.y += value.translation.height / containerSize.height
                normalizedRect = AspectFillMapper.clamped(rect)
            }
            .onEnded { _ in dragStartRect = nil }
    }

    private var resizeGesture: some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                if resizeStartRect == nil { resizeStartRect = normalizedRect }
                guard let start = resizeStartRect,
                      containerSize.width > 0, containerSize.height > 0 else { return }
                let deltaWidth = value.translation.width / containerSize.width
                var newWidth = min(max(start.width + deltaWidth, 0.15), 1 - start.minX)
                var newHeight = normalizedHeight(forWidth: newWidth)
                if start.minY + newHeight > 1 {
                    newHeight = 1 - start.minY
                    newWidth = normalizedWidth(forHeight: newHeight)
                }
                normalizedRect = CGRect(x: start.minX, y: start.minY,
                                        width: newWidth, height: newHeight)
            }
            .onEnded { _ in resizeStartRect = nil }
    }

    private func normalizedHeight(forWidth width: CGFloat) -> CGFloat {
        // alto_px = ancho_px / aspecto  ->  alto_norm = ancho_norm * W / (aspecto * H)
        width * containerSize.width / (aspect.ratio * containerSize.height)
    }

    private func normalizedWidth(forHeight height: CGFloat) -> CGFloat {
        height * aspect.ratio * containerSize.height / containerSize.width
    }

    // MARK: Rectángulo por defecto

    /// Marco centrado que ocupa el 72% del ancho (o lo que quepa en alto).
    static func defaultRect(aspect: AspectOption, containerSize: CGSize) -> CGRect {
        guard containerSize.width > 0, containerSize.height > 0 else {
            return CGRect(x: 0.15, y: 0.2, width: 0.7, height: 0.6)
        }
        var width: CGFloat = 0.72
        var height = width * containerSize.width / (aspect.ratio * containerSize.height)
        if height > 0.78 {
            height = 0.78
            width = height * aspect.ratio * containerSize.height / containerSize.width
        }
        return CGRect(x: (1 - width) / 2, y: (1 - height) / 2, width: width, height: height)
    }

    /// Ajusta un rectángulo normalizado en imagen al aspecto pedido dentro
    /// del contenedor, conservando su centro (para resultados de escaneo).
    static func fittedRect(center: CGPoint, widthFraction: CGFloat,
                           aspect: AspectOption, containerSize: CGSize) -> CGRect {
        var width = min(max(widthFraction, 0.15), 1)
        var height = width * containerSize.width / (aspect.ratio * containerSize.height)
        if height > 1 {
            height = 1
            width = height * aspect.ratio * containerSize.height / containerSize.width
        }
        let rect = CGRect(x: center.x - width / 2, y: center.y - height / 2,
                          width: width, height: height)
        return AspectFillMapper.clamped(rect)
    }
}
