import SwiftUI
import AVFoundation
import PhotosUI

struct ContentView: View {
    @StateObject private var camera = CameraManager()
    @StateObject private var settings = ScanSettings()
    @Environment(\.scenePhase) private var scenePhase

    @State private var aspect: AspectOption = AspectOption.all[0]
    @State private var mode: ScanMode = .scan
    @State private var frameRect = CGRect(x: 0.14, y: 0.18, width: 0.72, height: 0.64)
    @State private var containerSize: CGSize = .zero
    @State private var showGrid = true
    @State private var advice = "Apunta a la escena y pulsa Escanear"
    @State private var suggestedZoom: Double?
    @State private var isScanning = false
    @State private var showSettings = false
    @State private var showManualPanel = false
    @State private var focusIndicator: CGPoint?
    @State private var pinchStartZoom: Double?
    @State private var pickerItem: PhotosPickerItem?
    @State private var importedImage: UIImage?
    @State private var editorPhoto: CapturedPhoto?
    @State private var wasAligned = false

    private var isAligned: Bool {
        guard let suggestedZoom, suggestedZoom > 0 else { return false }
        return abs(log(camera.displayZoom / suggestedZoom)) < 0.09
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let editorPhoto {
                EditorView(photo: editorPhoto) {
                    self.editorPhoto = nil
                    camera.requestAccessAndStart()
                }
            } else if let importedImage {
                ImportFramingView(image: importedImage, settings: settings) { captured in
                    self.importedImage = nil
                    if let captured {
                        editorPhoto = captured
                    } else {
                        camera.requestAccessAndStart()
                    }
                }
            } else {
                cameraScreen
            }
        }
        .onAppear {
            camera.onPhotoCaptured = { photo in
                editorPhoto = photo
            }
            camera.requestAccessAndStart()
            camera.setFrameAnalysisEnabled(mode == .scan)
            updateOrientation()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background || phase == .inactive {
                camera.stop()
            } else if phase == .active, editorPhoto == nil, importedImage == nil {
                camera.requestAccessAndStart()
            }
        }
        .onReceive(NotificationCenter.default.publisher(
            for: UIDevice.orientationDidChangeNotification)) { _ in
            updateOrientation()
        }
        .sheet(isPresented: $showSettings) {
            SettingsView(settings: settings)
        }
        .onChange(of: pickerItem) { _, item in
            loadImported(item)
        }
        .onChange(of: isAligned) { _, aligned in
            if aligned, !wasAligned {
                Haptics.aligned()
            }
            wasAligned = aligned
        }
    }

    // MARK: Pantalla de cámara

    private var cameraScreen: some View {
        GeometryReader { geometry in
            ZStack {
                CameraPreviewView(manager: camera)
                    .ignoresSafeArea()

                if camera.authorization == .denied || camera.authorization == .restricted {
                    permissionDeniedView
                } else {
                    FrameOverlayView(
                        normalizedRect: $frameRect,
                        aspect: aspect,
                        containerSize: geometry.size,
                        showGrid: showGrid,
                        isAligned: isAligned
                    )
                    .ignoresSafeArea()

                    if let focusIndicator {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .stroke(Color.yellow, lineWidth: 1.5)
                            .frame(width: 74, height: 74)
                            .position(focusIndicator)
                            .allowsHitTesting(false)
                    }

                    VStack {
                        topBar
                        Spacer()
                        bottomCluster
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, max(geometry.safeAreaInsets.top, geometry.size.height > geometry.size.width ? 54 : 12))
                    .padding(.bottom, max(geometry.safeAreaInsets.bottom, geometry.size.height > geometry.size.width ? 30 : 21))
                }

                if isScanning {
                    VStack(spacing: 10) {
                        ProgressView()
                            .tint(.white)
                            .scaleEffect(1.3)
                        Text(settings.engine == .api ? "La IA está mirando la escena…" : "Escaneando…")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.white)
                    }
                    .padding(18)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
            }
            .contentShape(Rectangle())
            .simultaneousGesture(pinchGesture)
            .simultaneousGesture(
                SpatialTapGesture().onEnded { value in
                    camera.focus(atLayerPoint: value.location)
                    focusIndicator = value.location
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) {
                        focusIndicator = nil
                    }
                }
            )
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

    private var permissionDeniedView: some View {
        VStack(spacing: 14) {
            Image(systemName: "camera.fill")
                .font(.system(size: 44))
                .foregroundStyle(.yellow)
            Text("PuckFrame necesita tu cámara")
                .font(.title3.bold())
                .foregroundStyle(.white)
            Text("Sin permiso no puedo proponerte encuadres. Actívalo en Ajustes → PuckFrame → Cámara.")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.8))
                .multilineTextAlignment(.center)
            Button("Abrir Ajustes") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            .font(.subheadline.weight(.bold))
            .foregroundStyle(.black)
            .padding(.horizontal, 20)
            .padding(.vertical, 11)
            .background(Color.yellow, in: Capsule())
        }
        .padding(28)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .padding(.horizontal, 24)
    }

    // MARK: Barra superior

    private var topBar: some View {
        HStack(spacing: 10) {
            Menu {
                ForEach(AspectOption.all) { option in
                    Button {
                        aspect = option
                        refitFrame()
                        Haptics.tap()
                    } label: {
                        Label(option.label, systemImage: aspect == option ? "checkmark" : "rectangle.dashed")
                    }
                }
            } label: {
                pillLabel(text: aspect.label, systemImage: "aspectratio")
            }
            .accessibilityLabel("Relación de aspecto, actual \(aspect.label)")

            Button {
                showGrid.toggle()
                Haptics.tap()
            } label: {
                pillIcon(systemImage: "grid", active: showGrid)
            }
            .accessibilityLabel(showGrid ? "Ocultar rejilla de tercios" : "Mostrar rejilla de tercios")

            if camera.hasTorch {
                Button {
                    camera.setTorch(on: !camera.torchOn)
                    Haptics.tap()
                } label: {
                    pillIcon(systemImage: camera.torchOn ? "flashlight.on.fill" : "flashlight.off.fill",
                             active: camera.torchOn)
                }
                .accessibilityLabel(camera.torchOn ? "Apagar linterna" : "Encender linterna")
            }

            Button {
                camera.flashOn.toggle()
                Haptics.tap()
            } label: {
                pillIcon(systemImage: camera.flashOn ? "bolt.fill" : "bolt.slash.fill",
                         active: camera.flashOn)
            }
            .accessibilityLabel(camera.flashOn ? "Flash activado" : "Flash desactivado")

            if camera.proRAWSupported {
                Button {
                    camera.setProRAW(on: !camera.proRAWOn)
                    Haptics.tap()
                } label: {
                    pillLabel(text: "RAW", systemImage: nil, active: camera.proRAWOn)
                }
                .accessibilityLabel(camera.proRAWOn ? "ProRAW activado" : "ProRAW desactivado")
            }

            Spacer()

            Button {
                showSettings = true
            } label: {
                pillIcon(systemImage: "gearshape.fill", active: false)
            }
            .accessibilityLabel("Ajustes del motor de escaneo")
        }
    }

    private func pillIcon(systemImage: String, active: Bool) -> some View {
        Image(systemName: systemImage)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(active ? .yellow : .white)
            .frame(width: 38, height: 38)
            .background(.ultraThinMaterial, in: Circle())
    }

    private func pillLabel(text: String, systemImage: String?, active: Bool = false) -> some View {
        HStack(spacing: 5) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 13, weight: .semibold))
            }
            Text(text)
                .font(.footnote.weight(.bold).monospacedDigit())
        }
        .foregroundStyle(active ? .yellow : .white)
        .padding(.horizontal, 12)
        .frame(height: 38)
        .background(.ultraThinMaterial, in: Capsule())
    }

    // MARK: Cluster inferior

    private var bottomCluster: some View {
        VStack(spacing: 12) {
            Picker("Modo", selection: $mode) {
                ForEach(ScanMode.allCases) { scanMode in
                    Text(scanMode.rawValue).tag(scanMode)
                }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 300)
            .onChange(of: mode) { _, newMode in
                camera.setFrameAnalysisEnabled(newMode == .scan)
                if newMode == .manual {
                    suggestedZoom = nil
                    advice = "Mueve y ajusta el marco a tu gusto"
                } else {
                    advice = "Apunta a la escena y pulsa Escanear"
                }
                Haptics.tap()
            }

            Text(advice)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial, in: Capsule())
                .animation(.spring(response: 0.35, dampingFraction: 0.85), value: advice)

            if mode == .scan {
                Button {
                    scan()
                } label: {
                    Label(isScanning ? "Escaneando…" : "Escanear escena",
                          systemImage: "viewfinder")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 11)
                        .background(Color.yellow, in: Capsule())
                }
                .disabled(isScanning)
                .accessibilityLabel("Escanear la escena y proponer un encuadre")
            }

            if showManualPanel {
                manualPanel
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            lensChips

            HStack(alignment: .center) {
                VStack(spacing: 14) {
                    PhotosPicker(selection: $pickerItem, matching: .images) {
                        Image(systemName: "photo.on.rectangle")
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 46, height: 46)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    .accessibilityLabel("Importar una foto de la galería")

                    Button {
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                            showManualPanel.toggle()
                        }
                        Haptics.tap()
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(showManualPanel ? .yellow : .white)
                            .frame(width: 46, height: 46)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    .accessibilityLabel("Controles manuales de exposición")
                }

                Spacer()
                shutterButton
                Spacer()

                VStack(spacing: 14) {
                    Button {
                        camera.switchCamera()
                        suggestedZoom = nil
                        Haptics.tap()
                    } label: {
                        Image(systemName: "arrow.triangle.2.circlepath.camera")
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 46, height: 46)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    .accessibilityLabel(camera.isFrontCamera ? "Usar cámara trasera" : "Usar cámara frontal")

                    Text(zoomLabel(camera.displayZoom))
                        .font(.footnote.weight(.bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .frame(width: 46, height: 46)
                        .background(.ultraThinMaterial, in: Circle())
                        .accessibilityLabel("Zoom actual \(zoomLabel(camera.displayZoom))")
                }
            }
            .padding(.horizontal, 6)
        }
    }

    private var shutterButton: some View {
        Button {
            capture()
        } label: {
            ZStack {
                Circle()
                    .stroke(isAligned ? Color.green : Color.white, lineWidth: 4)
                    .frame(width: 76, height: 76)
                Circle()
                    .fill(isAligned ? Color.green : Color.white)
                    .frame(width: 62, height: 62)
                if camera.isCapturing {
                    ProgressView()
                        .tint(.black)
                }
            }
            .shadow(color: isAligned ? Color.green.opacity(0.65) : .clear, radius: 16)
            .scaleEffect(isAligned ? 1.06 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: isAligned)
        }
        .disabled(camera.isCapturing)
        .accessibilityLabel(isAligned ? "Disparar, encuadre alineado" : "Disparar")
    }

    private var lensChips: some View {
        HStack(spacing: 8) {
            if !camera.isFrontCamera {
                ForEach([0.5, 1.0, 2.0, 3.0], id: \.self) { lens in
                    let active = abs(log(camera.displayZoom / lens)) < 0.09
                    Button {
                        camera.setDisplayZoom(lens, ramp: true)
                        Haptics.tap()
                    } label: {
                        Text(zoomLabel(lens))
                            .font(.footnote.weight(.bold).monospacedDigit())
                            .foregroundStyle(active ? .black : .white)
                            .frame(width: 46, height: 34)
                            .background(active ? Color.yellow : Color.white.opacity(0.16),
                                        in: Capsule())
                    }
                    .accessibilityLabel("Lente \(zoomLabel(lens))")
                }
            }
            if let suggestedZoom {
                Text("Objetivo \(zoomLabel(suggestedZoom))")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(isAligned ? .green : .yellow)
                    .padding(.horizontal, 10)
                    .frame(height: 34)
                    .background(.ultraThinMaterial, in: Capsule())
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: camera.displayZoom)
    }

    private var manualPanel: some View {
        VStack(spacing: 10) {
            HStack {
                Text("Exposición")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                Spacer()
                Toggle("Manual", isOn: Binding(
                    get: { camera.manualExposure },
                    set: { camera.setManualExposure(enabled: $0) }
                ))
                .labelsHidden()
                .tint(.yellow)
                Text(camera.manualExposure ? "ISO/obturador" : "Automática")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.8))
            }
            if camera.manualExposure {
                HStack(spacing: 10) {
                    Text("ISO \(Int(camera.iso))")
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.white)
                        .frame(width: 74, alignment: .leading)
                    Slider(value: Binding(
                        get: { Double(camera.iso) },
                        set: { camera.iso = Float($0); camera.applyManualExposure() }
                    ), in: Double(camera.isoRange.lowerBound)...Double(camera.isoRange.upperBound))
                    .tint(.yellow)
                    .accessibilityLabel("ISO")
                }
                HStack(spacing: 10) {
                    Text(shutterLabel)
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.white)
                        .frame(width: 74, alignment: .leading)
                    Slider(value: Binding(
                        get: { log2(camera.shutterSeconds) },
                        set: { camera.shutterSeconds = pow(2, $0); camera.applyManualExposure() }
                    ), in: -11...(-2))
                    .tint(.yellow)
                    .accessibilityLabel("Velocidad de obturación")
                }
            } else {
                HStack(spacing: 10) {
                    Text("EV \(String(format: "%+.1f", camera.evBias))")
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.white)
                        .frame(width: 74, alignment: .leading)
                    Slider(value: Binding(
                        get: { Double(camera.evBias) },
                        set: { camera.setEVBias(Float($0)) }
                    ), in: -2...2, step: 0.1)
                    .tint(.yellow)
                    .accessibilityLabel("Compensación de exposición")
                }
            }
        }
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var shutterLabel: String {
        let seconds = camera.shutterSeconds
        if seconds >= 1 {
            return String(format: "%.1f s", seconds)
        }
        return "1/\(Int((1 / seconds).rounded()))"
    }

    private func zoomLabel(_ zoom: Double) -> String {
        if zoom < 1 {
            return String(format: "%.1f×", zoom).replacingOccurrences(of: ".", with: ",")
        }
        if zoom == zoom.rounded() {
            return String(format: "%.0f×", zoom)
        }
        return String(format: "%.1f×", zoom).replacingOccurrences(of: ".", with: ",")
    }

    // MARK: Gestos y acciones

    private var pinchGesture: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                if pinchStartZoom == nil {
                    pinchStartZoom = camera.displayZoom
                }
                guard let start = pinchStartZoom else { return }
                camera.setDisplayZoom(start * Double(value.magnification), ramp: false)
            }
            .onEnded { _ in
                pinchStartZoom = nil
            }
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

    private func capture() {
        guard containerSize.width > 0 else { return }
        let frameInPoints = CGRect(
            x: frameRect.minX * containerSize.width,
            y: frameRect.minY * containerSize.height,
            width: frameRect.width * containerSize.width,
            height: frameRect.height * containerSize.height
        )
        camera.capturePhoto(frameRect: frameInPoints, previewSize: containerSize)
    }

    private func scan() {
        guard !isScanning else { return }
        guard let frameImage = camera.lastFrameImage() else {
            advice = "Dame un segundo a que la cámara se estabilice y reinténtalo"
            return
        }
        isScanning = true
        let currentAspect = aspect
        let currentZoom = camera.displayZoom
        let size = containerSize

        if settings.engine == .api {
            Task {
                do {
                    let result = try await AIScanClient.scan(
                        image: frameImage, aspect: currentAspect,
                        currentDisplayZoom: currentZoom, settings: settings)
                    await MainActor.run {
                        isScanning = false
                        applyScanResult(result, imageSize: frameImage.size, containerSize: size)
                    }
                } catch {
                    // Fallback automático al motor local, avisando.
                    let local = await Task.detached(priority: .userInitiated) {
                        SaliencyAnalyzer.analyze(image: frameImage, aspectRatio: currentAspect.ratio,
                                                 currentDisplayZoom: currentZoom)
                    }.value
                    await MainActor.run {
                        isScanning = false
                        if let local {
                            applyScanResult(local, imageSize: frameImage.size, containerSize: size)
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
                    image: frameImage, aspectRatio: currentAspect.ratio,
                    currentDisplayZoom: currentZoom)
                DispatchQueue.main.async {
                    isScanning = false
                    if let result {
                        applyScanResult(result, imageSize: frameImage.size, containerSize: size)
                    } else {
                        suggestedZoom = nil
                        advice = "No veo un sujeto claro en esta escena: acércate a algo con contraste o usa Mi encuadre"
                    }
                }
            }
        }
    }

    private func applyScanResult(_ result: ScanResult, imageSize: CGSize, containerSize: CGSize) {
        let containerRect = AspectFillMapper.imageRectToContainer(
            result.normalizedRect, imageSize: imageSize, containerSize: containerSize)
        withAnimation(.spring(response: 0.55, dampingFraction: 0.82)) {
            frameRect = FrameOverlayView.fittedRect(
                center: CGPoint(x: containerRect.midX, y: containerRect.midY),
                widthFraction: containerRect.width,
                aspect: aspect,
                containerSize: containerSize)
        }
        suggestedZoom = result.suggestedDisplayZoom
        advice = result.advice
        Haptics.tap()
    }

    private func loadImported(_ item: PhotosPickerItem?) {
        guard let item else { return }
        Task {
            if let data = try? await item.loadTransferable(type: Data.self),
               let image = UIImage(data: data) {
                await MainActor.run {
                    camera.stop()
                    importedImage = image.normalizedOrientation()
                    pickerItem = nil
                }
            }
        }
    }

    private func updateOrientation() {
        let angle: CGFloat
        switch UIDevice.current.orientation {
        case .portrait: angle = 90
        case .portraitUpsideDown: angle = 270
        case .landscapeLeft: angle = 0
        case .landscapeRight: angle = 180
        default: return
        }
        camera.updateRotationAngle(angle)
    }
}
