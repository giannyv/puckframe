import SwiftUI

/// Ajustes del motor de escaneo: local en el iPhone o API de IA opcional
/// (OpenAI-compatible). La clave se guarda solo en Keychain.
struct SettingsView: View {
    @ObservedObject var settings: ScanSettings
    @Environment(\.dismiss) private var dismiss

    @State private var keyField: String = ""
    @State private var testResult: String?
    @State private var testSucceeded = false
    @State private var isTesting = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Motor de escaneo", selection: $settings.engine) {
                        ForEach(ScanEngine.allCases) { engine in
                            Text(engine.rawValue).tag(engine)
                        }
                    }
                    .pickerStyle(.segmented)
                    Text(settings.engine == .local
                         ? "El análisis de composición se hace en tu iPhone. No sale ninguna foto del dispositivo."
                         : "Al escanear, una copia reducida de la escena (máx. 768 px) se envía al proveedor que elijas para que proponga el encuadre.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("Escaneo de composición")
                }

                if settings.engine == .api {
                    Section {
                        Picker("Proveedor", selection: presetBinding) {
                            ForEach(APIPreset.all) { preset in
                                Text(preset.name).tag(preset.id)
                            }
                        }
                        TextField("URL base (https://…/v1)", text: $settings.baseURL)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        TextField("Modelo", text: $settings.model)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    } header: {
                        Text("API compatible con OpenAI")
                    } footer: {
                        Text("Presets: NeuroThread, OpenAI y OpenRouter. En Personalizado puedes poner cualquier API compatible con el formato de OpenAI.")
                    }

                    Section {
                        if settings.hasAPIKey {
                            Label("Clave guardada en el llavero", systemImage: "key.fill")
                                .foregroundStyle(.green)
                        }
                        SecureField(settings.hasAPIKey ? "Nueva clave (sustituye la guardada)" : "Clave API",
                                    text: $keyField)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        HStack {
                            Button("Guardar clave") {
                                settings.saveAPIKey(keyField)
                                keyField = ""
                                testResult = nil
                                Haptics.tap()
                            }
                            .disabled(keyField.trimmingCharacters(in: .whitespaces).isEmpty)
                            Spacer()
                            if settings.hasAPIKey {
                                Button("Borrar clave", role: .destructive) {
                                    settings.deleteAPIKey()
                                    testResult = nil
                                }
                            }
                        }
                    } header: {
                        Text("Clave API")
                    } footer: {
                        Text("La clave se guarda solo en el llavero (Keychain) de tu iPhone. No va en la app, ni en copias de ajustes, ni se muestra en registros.")
                    }

                    Section {
                        Button {
                            testConnection()
                        } label: {
                            HStack {
                                Text("Probar conexión")
                                Spacer()
                                if isTesting {
                                    ProgressView()
                                }
                            }
                        }
                        .disabled(isTesting || !settings.hasAPIKey)
                        if let testResult {
                            Label(testResult,
                                  systemImage: testSucceeded ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundStyle(testSucceeded ? .green : .red)
                                .font(.footnote)
                        }
                    } footer: {
                        Text("Si la API falla o no hay clave, el escaneo usa automáticamente el motor local y te avisa.")
                    }
                }

                Section {
                    Label("En modo local no sale nada del iPhone. En modo API, solo sale la copia reducida de la escena al escanear, hacia el proveedor elegido, con tu clave.",
                          systemImage: "lock.shield")
                        .font(.footnote)
                } header: {
                    Text("Privacidad")
                }
            }
            .navigationTitle("Ajustes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Hecho") { dismiss() }
                }
            }
        }
    }

    private var presetBinding: Binding<String> {
        Binding(
            get: { settings.presetID },
            set: { newID in
                if let preset = APIPreset.all.first(where: { $0.id == newID }) {
                    settings.applyPreset(preset)
                }
            }
        )
    }

    private func testConnection() {
        isTesting = true
        testResult = nil
        Task {
            let result = await AIScanClient.testConnection(settings: settings)
            await MainActor.run {
                isTesting = false
                switch result {
                case .success(let message):
                    testSucceeded = true
                    testResult = message
                    Haptics.aligned()
                case .failure(let error):
                    testSucceeded = false
                    testResult = error.localizedDescription
                }
            }
        }
    }
}
