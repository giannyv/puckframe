import SwiftUI
import Photos
import UIKit

/// Editor de revelado: tira de looks tipo carrete, ajustes, marcos,
/// guardar en Fotos y compartir. La preview se renderiza reducida;
/// el render a máxima resolución solo ocurre al exportar.
struct EditorView: View {
    let photo: CapturedPhoto
    let onDone: () -> Void

    @State private var look: FilmLook = .original
    @State private var adjustments = EditAdjustments()
    @State private var frameStyle: FrameStyle = .none
    @State private var preview: UIImage?
    @State private var lookThumbnails: [FilmLook: UIImage] = [:]
    @State private var shareItem: ShareItem?
    @State private var statusMessage: String?
    @State private var isExporting = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 0) {
                topBar
                previewArea
                looksStrip
                controls
                actionBar
            }
            if let statusMessage {
                VStack {
                    Spacer()
                    Text(statusMessage)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(.bottom, 108)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .onAppear {
            renderPreview()
            renderThumbnails()
        }
        .onChange(of: look) { _, _ in renderPreview() }
        .onChange(of: frameStyle) { _, _ in renderPreview() }
        .onChange(of: adjustments) { _, _ in renderPreview() }
        .sheet(item: $shareItem) { item in
            ActivityView(items: [item.url])
        }
    }

    // MARK: Barras

    private var topBar: some View {
        HStack {
            Button {
                onDone()
            } label: {
                Label("Otra foto", systemImage: "chevron.left")
                    .font(.subheadline.weight(.semibold))
            }
            .accessibilityLabel("Volver a la cámara y hacer otra foto")
            Spacer()
            Text("Revelar")
                .font(.headline)
            Spacer()
            Button {
                look = .original
                adjustments = EditAdjustments()
                frameStyle = .none
                Haptics.tap()
            } label: {
                Image(systemName: "arrow.counterclockwise")
                    .font(.body.weight(.semibold))
            }
            .accessibilityLabel("Restablecer ajustes")
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var previewArea: some View {
        Group {
            if let preview {
                Image(uiImage: preview)
                    .resizable()
                    .scaledToFit()
            } else {
                ProgressView()
                    .tint(.white)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 12)
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: look)
    }

    private var looksStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(FilmLook.allCases) { filmLook in
                    Button {
                        look = filmLook
                        Haptics.tap()
                    } label: {
                        VStack(spacing: 5) {
                            Group {
                                if let thumb = lookThumbnails[filmLook] {
                                    Image(uiImage: thumb)
                                        .resizable()
                                        .scaledToFill()
                                } else {
                                    Color.white.opacity(0.12)
                                }
                            }
                            .frame(width: 58, height: 74)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(look == filmLook ? Color.yellow : Color.white.opacity(0.18),
                                            lineWidth: look == filmLook ? 2.5 : 1)
                            )
                            Text(filmLook.rawValue)
                                .font(.caption2.weight(look == filmLook ? .bold : .regular))
                                .foregroundStyle(look == filmLook ? .yellow : .white.opacity(0.75))
                        }
                    }
                    .accessibilityLabel("Look \(filmLook.rawValue)")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }

    private var controls: some View {
        VStack(spacing: 8) {
            sliderRow(icon: "sun.max", label: "Exposición",
                      value: $adjustments.exposure, range: -1...1)
            sliderRow(icon: "circle.lefthalf.filled", label: "Contraste",
                      value: $adjustments.contrast, range: 0.7...1.3)
            sliderRow(icon: "paintpalette", label: "Saturación",
                      value: $adjustments.saturation, range: 0...1.6)
            sliderRow(icon: "thermometer.medium", label: "Temperatura",
                      value: $adjustments.temperature, range: -1...1)
            HStack(spacing: 14) {
                sliderRow(icon: "sparkles", label: "Grano",
                          value: $adjustments.grain, range: 0...1)
                sliderRow(icon: "circle.dashed", label: "Viñeta",
                          value: $adjustments.vignette, range: 0...1)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(FrameStyle.allCases) { style in
                        Button {
                            frameStyle = style
                            Haptics.tap()
                        } label: {
                            Text(style.rawValue)
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(frameStyle == style ? .black : .white)
                                .padding(.horizontal, 13)
                                .padding(.vertical, 7)
                                .background(frameStyle == style ? Color.yellow : Color.white.opacity(0.14),
                                            in: Capsule())
                        }
                        .accessibilityLabel("Marco \(style.rawValue)")
                    }
                }
                .padding(.horizontal, 2)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }

    private func sliderRow(icon: String, label: String,
                           value: Binding<Double>,
                           range: ClosedRange<Double>) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.8))
                .frame(width: 20)
            Text(label)
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: 86, alignment: .leading)
            Slider(value: value, in: range)
                .tint(.yellow)
                .accessibilityLabel(label)
        }
    }

    private var actionBar: some View {
        HStack(spacing: 12) {
            Button {
                saveToPhotos()
            } label: {
                Label("Guardar en Fotos", systemImage: "square.and.arrow.down")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .disabled(isExporting)
            .accessibilityLabel("Guardar la foto editada en Fotos")

            Button {
                share()
            } label: {
                Label("Compartir", systemImage: "square.and.arrow.up")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(Color.yellow, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .disabled(isExporting)
            .accessibilityLabel("Compartir la foto editada")
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 14)
    }

    // MARK: Render y exportación

    private func renderPreview() {
        let image = photo.image
        let currentLook = look
        let currentAdjustments = adjustments
        let currentFrame = frameStyle
        let zoom = photo.displayZoom
        let date = photo.date
        DispatchQueue.global(qos: .userInitiated).async {
            let rendered = ImageProcessor.render(
                image: image, look: currentLook, adjustments: currentAdjustments,
                frame: currentFrame, displayZoom: zoom, date: date, maxDimension: 1100)
            DispatchQueue.main.async { preview = rendered }
        }
    }

    private func renderThumbnails() {
        let image = photo.image
        DispatchQueue.global(qos: .utility).async {
            var thumbs: [FilmLook: UIImage] = [:]
            for filmLook in FilmLook.allCases {
                thumbs[filmLook] = ImageProcessor.render(
                    image: image, look: filmLook, adjustments: EditAdjustments(),
                    frame: .none, displayZoom: photo.displayZoom, date: photo.date,
                    maxDimension: 220)
            }
            DispatchQueue.main.async { lookThumbnails = thumbs }
        }
    }

    private func exportFullResolution(completion: @escaping (UIImage) -> Void) {
        isExporting = true
        let image = photo.image
        let currentLook = look
        let currentAdjustments = adjustments
        let currentFrame = frameStyle
        DispatchQueue.global(qos: .userInitiated).async {
            let rendered = ImageProcessor.render(
                image: image, look: currentLook, adjustments: currentAdjustments,
                frame: currentFrame, displayZoom: photo.displayZoom, date: photo.date,
                maxDimension: 4096)
            DispatchQueue.main.async {
                isExporting = false
                completion(rendered)
            }
        }
    }

    private func saveToPhotos() {
        exportFullResolution { image in
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
                guard status == .authorized || status == .limited else {
                    showStatus("Sin permiso para guardar en Fotos")
                    return
                }
                PHPhotoLibrary.shared().performChanges {
                    PHAssetCreationRequest.creationRequestForAsset(from: image)
                } completionHandler: { success, _ in
                    showStatus(success ? "Guardada en Fotos" : "No se pudo guardar")
                    if success { Haptics.aligned() }
                }
            }
        }
    }

    private func share() {
        exportFullResolution { image in
            guard let data = image.jpegData(compressionQuality: 0.92) else {
                showStatus("No se pudo preparar la foto")
                return
            }
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("PuckFrame-\(Int(Date().timeIntervalSince1970)).jpg")
            do {
                try data.write(to: url)
                shareItem = ShareItem(url: url)
            } catch {
                showStatus("No se pudo preparar la foto")
            }
        }
    }

    private func showStatus(_ message: String) {
        DispatchQueue.main.async {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                statusMessage = message
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) {
                withAnimation { statusMessage = nil }
            }
        }
    }
}

struct ShareItem: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
