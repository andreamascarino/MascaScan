import MascaScanCore
import SwiftUI

struct ContentView: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                PreviewPane(model: model)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                SettingsPane(model: model)
                    .frame(width: 330)
            }
            Divider()
            BottomBar(model: model)
        }
        .alert(
            "Errore",
            isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } }),
            actions: { Button("OK") { model.errorMessage = nil } },
            message: { Text(model.errorMessage ?? "") }
        )
        .alert(
            "Email non pronta",
            isPresented: Binding(get: { model.mailProblem != nil }, set: { if !$0 { model.mailProblem = nil } }),
            actions: {
                Button("Mostra il file nel Finder") {
                    model.mailProblem = nil
                    model.revealLastSentFiles()
                }
                Button("OK", role: .cancel) { model.mailProblem = nil }
            },
            message: { Text(model.mailProblem ?? "") }
        )
    }
}

/// Barra in basso: stato, indicatore diagnostico, Scansiona, Annulla, Salva e Salva e invia.
struct BottomBar: View {
    @Bindable var model: AppModel

    var body: some View {
        HStack(spacing: 12) {
            if model.isBusy {
                if let progress = model.progress, model.isScanning {
                    ProgressView(value: progress).frame(width: 140)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            Text(model.statusMessage)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            if model.isDiagnosticsOn {
                Button {
                    model.revealDiagnosticLog()
                } label: {
                    Label("Diagnostica attiva", systemImage: "record.circle")
                        .foregroundStyle(.red)
                }
                .buttonStyle(.plain)
                .help("La modalità diagnostica registra lo scambio con lo scanner. Clic per vedere il file.")
            }
            if model.isDemo {
                Text("Modalità dimostrativa")
                    .font(.caption)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.yellow.opacity(0.3), in: Capsule())
            }
            Spacer()
            if model.isScanning {
                Button("Annulla") { model.cancelScan() }
                    .keyboardShortcut(.cancelAction)
            }
            Button("Scansiona") { model.scan() }
                .disabled(!model.canScan)
            Button("Salva…") { model.save() }
                .buttonStyle(.borderedProminent)
                .disabled(!model.canSave)
                .help("Salva la scansione in una cartella a scelta.")
            Button {
                model.saveAndSend()
            } label: {
                Label("Salva e invia…", systemImage: "envelope")
            }
            .disabled(!model.canSave)
            .help("Salva la scansione e apre una nuova email con il file già allegato.")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}
