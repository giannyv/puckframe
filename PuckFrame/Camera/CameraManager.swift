import AVFoundation
import UIKit
import Photos
import CoreImage

/// Gestiona la sesión de captura: dispositivo virtual triple (lentes reales
/// 0,5×/1×/2×/3× vía `videoZoomFactor`), foto a máxima calidad con recorte al
/// marco, último frame para el escaneo y controles manuales.
///
/// La sesión vive en una cola dedicada; las propiedades publicadas se
/// actualizan siempre en el hilo principal.
final class CameraManager: NSObject, ObservableObject {

    // MARK: Estado publicado
    @Published var authorization: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)
    @Published var isRunning = false
    @Published var isFrontCamera = false
    @Published var displayZoom: Double = 1.0
    @Published var hasTorch = false
    @Published var torchOn = false
    @Published var flashOn = false
    @Published var proRAWSupported = false
    @Published var proRAWOn = false
    @Published var evBias: Float = 0
    @Published var manualExposure = false
    @Published var iso: Float = 100
    @Published var shutterSeconds: Double = 1.0 / 120.0
    @Published var isCapturing = false
    @Published var errorMessage: String?

    /// Se llama en el hilo principal con la foto ya recortada al marco.
    var onPhotoCaptured: ((CapturedPhoto) -> Void)?

    let session = AVCaptureSession()
    weak var previewLayer: AVCaptureVideoPreviewLayer?

    private let sessionQueue = DispatchQueue(label: "com.gianny.puckframe.session")
    private let videoQueue = DispatchQueue(label: "com.gianny.puckframe.video")
    private let photoOutput = AVCapturePhotoOutput()
    private let videoOutput = AVCaptureVideoDataOutput()
    private var device: AVCaptureDevice?
    private var currentInput: AVCaptureDeviceInput?
    private var isConfigured = false
    private var rotationAngle: CGFloat = 90

    // Último frame para escanear (protegido con lock, se descarta el resto).
    private let frameLock = NSLock()
    private var lastFrameCIImage: CIImage?
    private var lastFrameTime: TimeInterval = 0
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    // Datos del recorte pendiente mientras se captura.
    private var pendingCropRect: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1)
    private var pendingCropUsesMetadataSpace = false
    private var pendingDisplayZoom: Double = 1.0

    override init() {
        super.init()
        videoOutput.alwaysDiscardsLateVideoFrames = true
        videoOutput.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 1280,
            kCVPixelBufferHeightKey as String: 720
        ]
        videoOutput.setSampleBufferDelegate(self, queue: videoQueue)
    }

    // MARK: - Permiso y ciclo de vida

    func requestAccessAndStart() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            authorization = .authorized
            start()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    self?.authorization = granted ? .authorized : .denied
                    if granted { self?.start() }
                }
            }
        default:
            authorization = AVCaptureDevice.authorizationStatus(for: .video)
        }
    }

    func start() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if !self.isConfigured {
                self.configureSession(position: .back)
            }
            if !self.session.isRunning {
                self.session.startRunning()
            }
            DispatchQueue.main.async { self.isRunning = true }
        }
    }

    func stop() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if self.session.isRunning {
                self.session.stopRunning()
            }
            DispatchQueue.main.async { self.isRunning = false }
        }
    }

    /// El análisis de frames solo consume cuando el modo Escanear está activo.
    func setFrameAnalysisEnabled(_ enabled: Bool) {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.videoOutput.connection(with: .video)?.isEnabled = enabled
        }
    }

    func updateRotationAngle(_ angle: CGFloat) {
        rotationAngle = angle
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.applyRotationAngle()
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, let layer = self.previewLayer,
                  let connection = layer.connection,
                  connection.isVideoRotationAngleSupported(angle) else { return }
            connection.videoRotationAngle = angle
        }
    }

    private func applyRotationAngle() {
        for output in [photoOutput, videoOutput] as [AVCaptureOutput] {
            if let connection = output.connection(with: .video),
               connection.isVideoRotationAngleSupported(rotationAngle) {
                connection.videoRotationAngle = rotationAngle
            }
        }
    }

    // MARK: - Configuración de sesión

    private func bestDevice(position: AVCaptureDevice.Position) -> AVCaptureDevice? {
        if position == .back {
            let discovery = AVCaptureDevice.DiscoverySession(
                deviceTypes: [.builtInTripleCamera, .builtInDualWideCamera, .builtInWideAngleCamera],
                mediaType: .video,
                position: .back
            )
            return discovery.devices.first
                ?? AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
        }
        return AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
    }

    private func configureSession(position: AVCaptureDevice.Position) {
        session.beginConfiguration()
        session.sessionPreset = .photo
        defer {
            session.commitConfiguration()
            isConfigured = true
        }
        guard let device = bestDevice(position: position) else {
            DispatchQueue.main.async { self.errorMessage = "No se encontró la cámara." }
            return
        }
        do {
            let input = try AVCaptureDeviceInput(device: device)
            if let currentInput {
                session.removeInput(currentInput)
            }
            guard session.canAddInput(input) else { return }
            session.addInput(input)
            currentInput = input
            self.device = device
        } catch {
            DispatchQueue.main.async {
                self.errorMessage = "No se pudo abrir la cámara: \(error.localizedDescription)"
            }
            return
        }
        if session.canAddOutput(photoOutput) {
            session.addOutput(photoOutput)
        }
        if session.canAddOutput(videoOutput) {
            session.addOutput(videoOutput)
        }
        photoOutput.maxPhotoQualityPrioritization = .quality
        if let maxDimensions = device.activeFormat.supportedMaxPhotoDimensions.max(by: {
            Int($0.width) * Int($0.height) < Int($1.width) * Int($1.height)
        }) {
            photoOutput.maxPhotoDimensions = maxDimensions
        }
        applyRotationAngle()
        // Arrancar en 1× real (en la triple, factor 2).
        setDisplayZoom(1.0, ramp: false)
        let torch = device.hasTorch && device.isTorchAvailable
        let raw = photoOutput.isAppleProRAWSupported
        DispatchQueue.main.async {
            self.isFrontCamera = position == .front
            self.hasTorch = torch
            self.proRAWSupported = raw
            if !raw { self.proRAWOn = false }
            self.iso = device.iso
        }
    }

    func switchCamera() {
        let target: AVCaptureDevice.Position = isFrontCamera ? .back : .front
        torchOn = false
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.configureSession(position: target)
            if !self.session.isRunning {
                self.session.startRunning()
            }
        }
    }

    // MARK: - Zoom y lentes reales

    /// Factor de zoom que corresponde a 1× de visualización.
    /// En la cámara triple, `switchOverVideoZoomFactors` es [2, 6]:
    /// factor 1 = 0,5×, 2 = 1×, 4 = 2×, 6 = 3×.
    private var baseFactorFor1x: Double {
        guard let device, !isFrontCamera else { return 1.0 }
        if let first = device.virtualDeviceSwitchOverVideoZoomFactors.first {
            return max(1.0, first.doubleValue)
        }
        return 1.0
    }

    var maxDisplayZoom: Double {
        guard let device else { return 6 }
        return min(15.0, Double(device.maxAvailableVideoZoomFactor) / baseFactorFor1x)
    }

    var minDisplayZoom: Double {
        guard let device else { return 0.5 }
        return Double(device.minAvailableVideoZoomFactor) / baseFactorFor1x
    }

    func setDisplayZoom(_ zoom: Double, ramp: Bool) {
        let clampedDisplay = min(max(zoom, minDisplayZoom), maxDisplayZoom)
        DispatchQueue.main.async { self.displayZoom = clampedDisplay }
        sessionQueue.async { [weak self] in
            guard let self, let device = self.device else { return }
            let targetFactor = CGFloat(clampedDisplay * self.baseFactorFor1x)
            let clampedFactor = min(max(targetFactor, device.minAvailableVideoZoomFactor),
                                    device.maxAvailableVideoZoomFactor)
            do {
                try device.lockForConfiguration()
                if ramp {
                    device.ramp(toVideoZoomFactor: clampedFactor, withRate: 4.0)
                } else {
                    device.videoZoomFactor = clampedFactor
                }
                device.unlockForConfiguration()
            } catch {
                // Si el dispositivo está ocupado, el zoom se queda como estaba.
            }
        }
    }

    // MARK: - Enfoque, exposición, torch

    func focus(atLayerPoint point: CGPoint) {
        guard let layer = previewLayer else { return }
        let devicePoint = layer.captureDevicePointConverted(fromLayerPoint: point)
        sessionQueue.async { [weak self] in
            guard let self, let device = self.device else { return }
            do {
                try device.lockForConfiguration()
                if device.isFocusPointOfInterestSupported {
                    device.focusPointOfInterest = devicePoint
                    if device.isFocusModeSupported(.continuousAutoFocus) {
                        device.focusMode = .continuousAutoFocus
                    }
                }
                if device.isExposurePointOfInterestSupported, !self.manualExposure {
                    device.exposurePointOfInterest = devicePoint
                    if device.isExposureModeSupported(.continuousAutoExposure) {
                        device.exposureMode = .continuousAutoExposure
                    }
                }
                device.unlockForConfiguration()
            } catch { }
        }
    }

    func setEVBias(_ value: Float) {
        evBias = value
        sessionQueue.async { [weak self] in
            guard let self, let device = self.device, !self.manualExposure else { return }
            let clamped = min(max(value, device.minExposureTargetBias), device.maxExposureTargetBias)
            do {
                try device.lockForConfiguration()
                device.setExposureTargetBias(clamped, completionHandler: nil)
                device.unlockForConfiguration()
            } catch { }
        }
    }

    func setManualExposure(enabled: Bool) {
        manualExposure = enabled
        if enabled {
            applyManualExposure()
        } else {
            sessionQueue.async { [weak self] in
                guard let self, let device = self.device else { return }
                do {
                    try device.lockForConfiguration()
                    if device.isExposureModeSupported(.continuousAutoExposure) {
                        device.exposureMode = .continuousAutoExposure
                    }
                    device.unlockForConfiguration()
                } catch { }
            }
        }
    }

    func applyManualExposure() {
        let isoValue = iso
        let shutter = shutterSeconds
        sessionQueue.async { [weak self] in
            guard let self, let device = self.device,
                  device.isExposureModeSupported(.custom) else { return }
            let format = device.activeFormat
            let clampedISO = min(max(isoValue, format.minISO), format.maxISO)
            let minSeconds = CMTimeGetSeconds(format.minExposureDuration)
            let maxSeconds = CMTimeGetSeconds(format.maxExposureDuration)
            let clampedShutter = min(max(shutter, minSeconds), maxSeconds)
            do {
                try device.lockForConfiguration()
                device.setExposureModeCustom(
                    duration: CMTime(seconds: clampedShutter, preferredTimescale: 1_000_000),
                    iso: clampedISO,
                    completionHandler: nil
                )
                device.unlockForConfiguration()
            } catch { }
        }
    }

    var isoRange: ClosedRange<Float> {
        guard let device else { return 50...3200 }
        return device.activeFormat.minISO...device.activeFormat.maxISO
    }

    func setTorch(on: Bool) {
        torchOn = on
        sessionQueue.async { [weak self] in
            guard let self, let device = self.device, device.hasTorch else { return }
            do {
                try device.lockForConfiguration()
                device.torchMode = on ? .on : .off
                device.unlockForConfiguration()
            } catch { }
        }
    }

    func setProRAW(on: Bool) {
        proRAWOn = on
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if self.photoOutput.isAppleProRAWSupported {
                self.photoOutput.isAppleProRAWEnabled = on
            }
        }
    }

    // MARK: - Último frame para escanear

    func lastFrameImage() -> UIImage? {
        frameLock.lock()
        let ciImage = lastFrameCIImage
        frameLock.unlock()
        guard let ciImage,
              let cg = ciContext.createCGImage(ciImage, from: ciImage.extent) else { return nil }
        return UIImage(cgImage: cg)
    }

    // MARK: - Captura

    /// Captura y recorta a la región del marco.
    /// `frameRect` y `previewSize` van en coordenadas de la capa de preview.
    func capturePhoto(frameRect: CGRect, previewSize: CGSize) {
        guard !isCapturing else { return }
        isCapturing = true
        pendingDisplayZoom = displayZoom

        // Mapeo con la capa de preview: rectángulo del marco y región visible
        // en coordenadas de metadatos; el cociente da la posición dentro de
        // la foto capturada sea cual sea el zoom aplicado.
        if let layer = previewLayer, previewSize.width > 0, previewSize.height > 0 {
            let visible = layer.metadataOutputRectConverted(
                fromLayerRect: CGRect(origin: .zero, size: previewSize))
            let frameMeta = layer.metadataOutputRectConverted(fromLayerRect: frameRect)
            if visible.width > 0.001, visible.height > 0.001 {
                pendingCropRect = CGRect(
                    x: (frameMeta.minX - visible.minX) / visible.width,
                    y: (frameMeta.minY - visible.minY) / visible.height,
                    width: frameMeta.width / visible.width,
                    height: frameMeta.height / visible.height
                )
                pendingCropUsesMetadataSpace = true
            } else {
                pendingCropRect = normalized(frameRect, in: previewSize)
                pendingCropUsesMetadataSpace = false
            }
        } else {
            pendingCropRect = normalized(frameRect, in: previewSize)
            pendingCropUsesMetadataSpace = false
        }

        sessionQueue.async { [weak self] in
            guard let self else { return }
            let settings: AVCapturePhotoSettings
            if self.proRAWOn, self.photoOutput.isAppleProRAWEnabled,
               let rawType = self.photoOutput.availableRawPhotoPixelFormatTypes.first {
                settings = AVCapturePhotoSettings(
                    rawPixelFormatType: rawType,
                    processedFormat: [AVVideoCodecKey: AVVideoCodecType.jpeg]
                )
            } else {
                settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
            }
            settings.photoQualityPrioritization = .quality
            if let device = self.device, device.hasFlash {
                settings.flashMode = self.flashOn ? .on : .off
            }
            self.photoOutput.capturePhoto(with: settings, delegate: self)
        }
    }

    private func normalized(_ rect: CGRect, in size: CGSize) -> CGRect {
        guard size.width > 0, size.height > 0 else {
            return CGRect(x: 0, y: 0, width: 1, height: 1)
        }
        return CGRect(x: rect.minX / size.width, y: rect.minY / size.height,
                      width: rect.width / size.width, height: rect.height / size.height)
    }

    /// Convierte el rectángulo en espacio de metadatos (sensor) a espacio de
    /// la imagen ya orientada según la orientación EXIF de la foto.
    private func uprightCropRect(fromMetadataRect rect: CGRect,
                                 orientation: UIImage.Orientation) -> CGRect {
        switch orientation {
        case .up, .upMirrored:
            return rect
        case .down, .downMirrored:
            return CGRect(x: 1 - (rect.minX + rect.width),
                          y: 1 - (rect.minY + rect.height),
                          width: rect.width, height: rect.height)
        case .right, .rightMirrored:
            return CGRect(x: 1 - (rect.minY + rect.height),
                          y: rect.minX,
                          width: rect.height, height: rect.width)
        case .left, .leftMirrored:
            return CGRect(x: rect.minY,
                          y: 1 - (rect.minX + rect.width),
                          width: rect.height, height: rect.width)
        @unknown default:
            return rect
        }
    }

    private func saveDNGToPhotos(_ data: Data) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else { return }
            PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                let options = PHAssetResourceCreationOptions()
                options.originalFilename = "PuckFrame-\(Int(Date().timeIntervalSince1970)).dng"
                request.addResource(with: .photo, data: data, options: options)
            } completionHandler: { _, _ in }
        }
    }
}

// MARK: - AVCapturePhotoCaptureDelegate

extension CameraManager: AVCapturePhotoCaptureDelegate {
    func photoOutput(_ output: AVCapturePhotoOutput,
                     didFinishProcessingPhoto photo: AVCapturePhoto,
                     error: Error?) {
        let cropRect = pendingCropRect
        let usesMetadata = pendingCropUsesMetadataSpace
        let zoom = pendingDisplayZoom

        if let error {
            DispatchQueue.main.async {
                self.isCapturing = false
                self.errorMessage = "No se pudo capturar: \(error.localizedDescription)"
            }
            return
        }

        var image: UIImage?
        if let data = photo.fileDataRepresentation() {
            if photo.isRawPhoto {
                // ProRAW: guardamos el DNG original y revelamos para el editor.
                saveDNGToPhotos(data)
                if let ci = CIImage(data: data),
                   let cg = ciContext.createCGImage(ci, from: ci.extent) {
                    image = UIImage(cgImage: cg)
                }
            } else {
                image = UIImage(data: data)
            }
        }

        guard let captured = image else {
            DispatchQueue.main.async {
                self.isCapturing = false
                self.errorMessage = "La captura no devolvió imagen."
            }
            return
        }

        let uprightRect = usesMetadata
            ? uprightCropRect(fromMetadataRect: cropRect, orientation: captured.imageOrientation)
            : cropRect
        let cropped = captured.cropped(toNormalized: AspectFillMapper.clamped(uprightRect))
        let result = CapturedPhoto(image: cropped, displayZoom: zoom, date: Date())
        DispatchQueue.main.async {
            self.isCapturing = false
            Haptics.shutter()
            self.onPhotoCaptured?(result)
        }
    }
}

// MARK: - AVCaptureVideoDataOutputSampleBufferDelegate

extension CameraManager: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureVideoOutput,
                       didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        // Solo guardamos ~4 frames/s; el resto se descarta.
        let now = CACurrentMediaTime()
        frameLock.lock()
        let shouldStore = now - lastFrameTime > 0.25
        if shouldStore { lastFrameTime = now }
        frameLock.unlock()
        guard shouldStore,
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        frameLock.lock()
        lastFrameCIImage = ciImage
        frameLock.unlock()
    }
}
