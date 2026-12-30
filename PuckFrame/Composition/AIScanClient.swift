import UIKit
import Foundation

/// Cliente OpenAI-compatible para el escaneo de composición con IA.
/// Envía un JPEG reducido (máx. 768 px, calidad 0,7) y espera SOLO JSON
/// {x,y,w,h,zoom,consejo} con coordenadas normalizadas 0-1.
enum AIScanClient {

    enum ScanError: LocalizedError {
        case missingKey
        case badURL
        case http(Int)
        case badResponse
        case network(String)

        var errorDescription: String? {
            switch self {
            case .missingKey:
                return "No hay clave API guardada. Añádela en Ajustes."
            case .badURL:
                return "La URL base de la API no es válida."
            case .http(let code):
                return "La API respondió con error \(code)."
            case .badResponse:
                return "La API no devolvió un encuadre válido."
            case .network(let message):
                return "Sin conexión con la API: \(message)"
            }
        }
    }

    private struct Payload: Decodable {
        let x: Double
        let y: Double
        let w: Double
        let h: Double
        let zoom: Double?
        let consejo: String?
    }

    static func scan(image: UIImage,
                     aspect: AspectOption,
                     currentDisplayZoom: Double,
                     settings: ScanSettings) async throws -> ScanResult {
        guard let key = settings.apiKey, !key.isEmpty else { throw ScanError.missingKey }
        let base = settings.normalizedBaseURL
        guard let url = URL(string: base + "/chat/completions"), url.scheme != nil else {
            throw ScanError.badURL
        }
        let reduced = image.normalizedOrientation().resized(maxDimension: 768)
        guard let jpeg = reduced.jpegData(compressionQuality: 0.7) else {
            throw ScanError.badResponse
        }
        let base64 = jpeg.base64EncodedString()

        let prompt = """
        Eres un coach de composición fotográfica. Mira la imagen y elige el mejor \
        rectángulo de encuadre con relación de aspecto \(aspect.label) (ancho/alto = \
        \(String(format: "%.3f", Double(aspect.ratio)))). Responde SOLO con un objeto JSON, \
        sin texto alrededor, con este formato exacto: \
        {"x":0.0,"y":0.0,"w":0.0,"h":0.0,"zoom":1.0,"consejo":"..."} \
        donde x,y es la esquina superior izquierda y w,h el tamaño, todo normalizado \
        entre 0 y 1 respecto a la imagen. zoom es el zoom recomendado entre 0.5 y 6. \
        consejo es una frase breve en español de España para el fotógrafo.
        """

        let body: [String: Any] = [
            "model": settings.model,
            "max_tokens": 2000,
            "messages": [
                [
                    "role": "user",
                    "content": [
                        ["type": "text", "text": prompt],
                        ["type": "image_url",
                         "image_url": ["url": "data:image/jpeg;base64,\(base64)"]]
                    ]
                ]
            ]
        ]

        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw ScanError.network(error.localizedDescription)
        }
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw ScanError.http(http.statusCode)
        }

        guard let content = extractContent(from: data),
              let payload = extractPayload(from: content) else {
            throw ScanError.badResponse
        }

        // Validar y limitar valores a rangos seguros.
        let rect = AspectFillMapper.clamped(CGRect(
            x: min(max(payload.x, 0), 1),
            y: min(max(payload.y, 0), 1),
            width: min(max(payload.w, 0.08), 1),
            height: min(max(payload.h, 0.08), 1)
        ))
        let zoom = min(6.0, max(0.5, payload.zoom ?? (currentDisplayZoom / max(0.1, Double(rect.width)))))
        let advice = (payload.consejo?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap {
            $0.isEmpty ? nil : $0
        } ?? "Encuadre propuesto por la IA: dispara cuando el obturador se ilumine"
        return ScanResult(normalizedRect: rect, suggestedDisplayZoom: zoom, advice: advice)
    }

    /// Petición mínima para comprobar URL y clave sin exponerla.
    static func testConnection(settings: ScanSettings) async -> Result<String, ScanError> {
        guard let key = settings.apiKey, !key.isEmpty else { return .failure(.missingKey) }
        let base = settings.normalizedBaseURL
        guard let url = URL(string: base + "/models"), url.scheme != nil else {
            return .failure(.badURL)
        }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.httpMethod = "GET"
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse {
                if http.statusCode == 200 {
                    return .success("Conexión correcta con \(base)")
                }
                return .failure(.http(http.statusCode))
            }
            return .failure(.badResponse)
        } catch {
            return .failure(.network(error.localizedDescription))
        }
    }

    // MARK: - Parseo robusto

    private static func extractContent(from data: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = root["choices"] as? [[String: Any]],
              let first = choices.first,
              let message = first["message"] as? [String: Any] else { return nil }
        if let content = message["content"] as? String {
            return content
        }
        // Algunos proveedores devuelven content como lista de partes.
        if let parts = message["content"] as? [[String: Any]] {
            let texts = parts.compactMap { $0["text"] as? String }
            if !texts.isEmpty { return texts.joined(separator: "\n") }
        }
        return nil
    }

    private static func extractPayload(from content: String) -> Payload? {
        guard let start = content.firstIndex(of: "{"),
              let end = content.lastIndex(of: "}"), start < end else { return nil }
        let json = String(content[start...end])
        guard let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(Payload.self, from: data)
    }
}
