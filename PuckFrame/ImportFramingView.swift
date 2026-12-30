import SwiftUI

/// Encuadre sobre una foto importada: mismo marco amarillo y mismo escaneo
/// (local o API) que en cámara. Al confirmar pasa al editor ya recortada.
struct ImportFramingView: View {
    let image: UIImage
    let settings: ScanSettings
    /// `nil` = cancelar y volver a cámara.
    let onFinish: (CapturedPhoto?) -> Void

    @State private var aspect: AspectOption = AspectOption.all[0]
    @State private var frameRect = CGRect(x: 0.14, y: 0.18, width: 0.72, height: 0.64)
    @State private var containerSize: CGSize = .zero
    @State private var advice = "Pulsa Escanear o ajusta el marco a mano"
    @State private var isScanning = false

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .clipped()
                    .ignoresSafeArea()

                FrameOverlayView(
                    normalizedRect: $frameRect,
                    aspect: aspect,
                    containerSize: geometry.size,
                    showGrid: true,
                    isAligned: false
                )
                .ignoresSafeArea()

                VStack {
                    HStack(spacing: 10) {
                        Button {
                            onFinish(nil)
                        } label: {
                            Label("Cancelar", systemImage: "xmark")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14)
                                .frame(height: 38)
                                .background(.ultraThinMaterial, in: Capsule())
                        }
                        .accessibilityLabel("Cancelar y volver a la cámara")
                        Spacer()
                        Menu {
                            ForEach(AspectOption.all) { option in
                                Button {
                                    aspect = option
                                    refitFrame()
                                    Haptics.tap()
                                } label: {
                                    Label(option.label,
                                          systemImage: aspect == option ? "checkmark" : "rectangle.dashed")
                                }
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "aspectratio")
                                    .font(.system(size: 13, weight: .semibold))
                                Text(aspect.label)
                                    .font(.footnote.weight(.bold).monospacedDigit())
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .frame(height: 38)
                            .background(.ultraThinMaterial, in: Capsule())
                        }
                        .accessibilityLabel("Relación de aspecto, actual \(aspect.label)")
                    }

                    Spacer()

                    Text(advice)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.ultraThinMaterial, in: Capsule())
                        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: advice)

                    HStack(spacing: 12) {
                        Button {
                            scan()
                        } label: {
                            Label(isScanning ? "Escaneando…" : "Escanear foto",
                                  systemImage: "viewfinder")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.black)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 13)
                                .background(Color.yellow, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .disabled(isScanning)
                        .accessibilityLabel("Escanear la foto y proponer un encuadre")

                        Button {
                            confirm()
                        } label: {
                            Label("Usar este encuadre", systemImage: "checkmark")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 13)
                                .background(.ultraThinMaterial,
                                            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .accessibilityLabel("Recortar con este encuadre y pasar al editor")
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, max(geometry.safeAreaInsets.top, geometry.size.height > geometry.size.width ? 54 : 12))
                .padding(.bottom, max(geometry.safeAreaInsets.bottom, geometry.size.height > geometry.size.width ? 30 : 21))

                if isScanning {
                    ProgressView()
                        .tint(.white)
                        .scaleEffect(1.3)
                        .padding(18)
                        .background(.ultraThinMaterial,
                                    in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
            }
            .onAppear {
                containerSize = geometry.size
                frameRect = FrameOverlayView.defaultRect(aspect: aspect, containerSize: geometry.size)
            }
            .onChange(of: geometry.size) { _, newSize in
                containerSize = newSize
                frameRect = FrameOverlayView.fittedRect(
                    center: CGPoint(x: frameRect.midX, y: frameRect.midY),
                    widthFraction: frameRect.width,
                    aspect: aspect,
                    containerSize: newSize)
            }
        }
        .ignoresSafeArea()
    }

    private func refitFrame() {
        guard containerSize.width > 0 else { return }
        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
            frameRect = FrameOverlayView.fittedRect(
                center: CGPoint(x: frameRect.midX, y: frameRect.midY),
                widthFraction: frameRect.width,
                aspect: aspect,
                containerSize: containerSize)
        }
    }

    private func scan() {
        guard !isScanning else { return }
        isScanning = true
        let currentAspect = aspect
        let size = containerSize
        let source = image

        if settings.engine == .api {
            Task {
                do {
                    let result = try await AIScanClient.scan(
                        image: source, aspect: currentAspect,
                        currentDisplayZoom: 1, settings: settings)
                    await MainActor.run {
                        isScanning = false
                        apply(result, containerSize: size)
                    }
                } catch {
                    let local = await Task.detached(priority: .userInitiated) {
                        SaliencyAnalyzer.analyze(image: source, aspectRatio: currentAspect.ratio,
                                                 currentDisplayZoom: 1)
                    }.value
                    await MainActor.run {
                        isScanning = false
                        if let local {
                            apply(local, containerSize: size)
                            advice = "La API falló (\(error.localizedDescription)). Encuadre local: \(local.advice)"
                        } else {
                            advice = "La API falló (\(error.localizedDescription)) y no veo un sujeto claro en local"
                        }
                    }
                }
            }
        } else {
            DispatchQueue.global(qos: .userInitiated).async {
                let result = SaliencyAnalyzer.analyze(
                    image: source, aspectRatio: currentAspect.ratio, currentDisplayZoom: 1)
                DispatchQueue.main.async {
                    isScanning = false
                    if let result {
                        apply(result, containerSize: size)
                    } else {
                        advice = "No veo un sujeto claro en esta foto: ajusta el marco a mano"
                    }
                }
            }
        }
    }

    private func apply(_ result: ScanResult, containerSize: CGSize) {
        let containerRect = AspectFillMapper.imageRectToContainer(
            result.normalizedRect, imageSize: image.size, containerSize: containerSize)
        withAnimation(.spring(response: 0.55, dampingFraction: 0.82)) {
            frameRect = FrameOverlayView.fittedRect(
                center: CGPoint(x: containerRect.midX, y: containerRect.midY),
                widthFraction: containerRect.width,
                aspect: aspect,
                containerSize: containerSize)
        }
        advice = result.advice
        Haptics.tap()
    }

    private func confirm() {
        guard containerSize.width > 0 else { return }
        let imageRect = AspectFillMapper.containerRectToImage(
            frameRect, imageSize: image.size, containerSize: containerSize)
        let cropped = image.cropped(toNormalized: AspectFillMapper.clamped(imageRect))
        Haptics.shutter()
        onFinish(CapturedPhoto(image: cropped, displayZoom: 1, date: Date()))
    }
}
