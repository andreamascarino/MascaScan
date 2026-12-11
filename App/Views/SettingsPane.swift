import MascaScanCore
import SwiftUI

/// Impostazioni a destra: scanner trovati, parametri di scansione, formato del file.
struct SettingsPane: View {
    @Bindable var model: AppModel

    private var caps: ScannerCapabilities? { model.capabilities }

    var body: some View {
        Form {
            Section("Scanner") {
                if model.entries.isEmpty {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Ricerca in corso…").foregroundStyle(.secondary)
                    }
                } else {
                    Picker("Scanner", selection: $model.selectedEntryID) {
                        ForEach(model.entries) { entry in
                            VStack(alignment: .leading) {
                                Text(entry.displayName)
                                Text(entry.preferred.protocolKind.displayName)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .tag(Optional(entry.id))
                        }
                    }
                    .pickerStyle(.radioGroup)
                    .labelsHidden()
                }
            }

            Section("Scansione") {
                Picker("Sorgente", selection: $model.settings.source) {
                    ForEach(caps?.sources ?? ScanSource.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                Picker("Colore", selection: $model.settings.colorMode) {
                    ForEach(caps?.colorModes ?? ColorMode.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                Picker("Risoluzione", selection: $model.settings.resolution) {
                    ForEach(caps?.resolutions ?? [150, 300, 600], id: \.self) { Text("\($0) DPI").tag($0) }
                }
                Picker("Formato carta", selection: $model.settings.paperSize) {
                    ForEach(PaperSize.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
            }

            Section("File") {
                Picker("Formato", selection: $model.settings.outputFormat) {
                    ForEach(OutputFormat.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                .pickerStyle(.segmented)
                LabeledContent("Qualità") {
                    Slider(value: $model.settings.jpegQuality, in: 0.3...1)
                }
                if model.settings.outputFormat == .pdf {
                    Toggle("Un solo PDF con tutte le pagine", isOn: $model.settings.multipagePDF)
                }
            }
        }
        .formStyle(.grouped)
        .disabled(model.isScanning)
    }
}
