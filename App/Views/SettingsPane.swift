import MascaScanCore
import SwiftUI

/// Impostazioni a destra: scanner trovati con il protocollo usato, parametri di scansione, formato del file.
struct SettingsPane: View {
    @Bindable var model: AppModel

    private var caps: ScannerCapabilities? { model.capabilities }

    var body: some View {
        Form {
            Section {
                scannerList
            } header: {
                Text("Scanner")
            } footer: {
                if let entry = model.selectedEntry {
                    protocolFooter(for: entry)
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
                    ForEach(resolutions, id: \.self) { Text("\($0) DPI").tag($0) }
                }
                Picker("Formato carta", selection: $model.settings.paperSize) {
                    ForEach(paperSizes, id: \.self) { Text($0.displayName).tag($0) }
                }
            }
            .disabled(model.selectedEntry == nil)

            Section {
                Picker("Formato", selection: $model.settings.outputFormat) {
                    ForEach(OutputFormat.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                .pickerStyle(.segmented)
                LabeledContent("Qualità \(Int((model.settings.jpegQuality * 100).rounded()))%") {
                    Slider(value: $model.settings.jpegQuality, in: 0.3...1)
                }
                if model.settings.outputFormat == .pdf {
                    Toggle("Un solo PDF con tutte le pagine", isOn: $model.settings.multipagePDF)
                }
            } header: {
                Text("File")
            } footer: {
                if let description = model.saveDescription {
                    Text(description).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .disabled(model.isBusy)
    }

    @ViewBuilder private var scannerList: some View {
        if model.entries.isEmpty {
            if model.searchTimedOut {
                HStack {
                    Text("Nessuno scanner trovato").foregroundStyle(.secondary)
                    Spacer()
                    Button("Cerca di nuovo") { model.searchAgain() }
                }
            } else {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Ricerca in corso…").foregroundStyle(.secondary)
                }
            }
        } else {
            ForEach(model.entries) { entry in
                ScannerRow(entry: entry, isSelected: entry.id == model.selectedEntryID) {
                    model.chooseEntry(entry.id)
                }
            }
        }
    }

    private func protocolFooter(for entry: ScannerEntry) -> some View {
        let device = entry.preferred
        var text = "Protocollo: \(device.protocolKind.displayName) · \(AppModel.describe(device.endpoint))"
        let others = entry.availableProtocols.dropFirst().map(\.displayName)
        if !others.isEmpty { text += "\nRaggiungibile anche con: " + others.joined(separator: ", ") }
        return Text(text).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
    }

    /// Risoluzioni offerte; include sempre quella corrente, così il Picker non resta senza selezione.
    private var resolutions: [Int] {
        var values = caps?.resolutions ?? [100, 150, 200, 300, 600]
        if !values.contains(model.settings.resolution) { values.append(model.settings.resolution) }
        return values.sorted()
    }

    /// Formati carta offerti: sul piano quelli dichiarati dallo scanner, se li conosce.
    private var paperSizes: [PaperSize] {
        var values = PaperSize.allCases
        if model.settings.source == .flatbed, let limited = caps?.flatbedPaperSizes, !limited.isEmpty {
            values = limited
        }
        if !values.contains(model.settings.paperSize) { values.append(model.settings.paperSize) }
        return values
    }
}

/// Riga dell'elenco scanner: nome, protocollo e indirizzo.
private struct ScannerRow: View {
    let entry: ScannerEntry
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.displayName)
                    Text("\(entry.preferred.protocolKind.displayName) · \(AppModel.describe(entry.preferred.endpoint))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
