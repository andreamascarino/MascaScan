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
                    .frame(width: 320)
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
    }
}

struct BottomBar: View {
    @Bindable var model: AppModel

    var body: some View {
        HStack(spacing: 12) {
            if model.isScanning {
                if let progress = model.progress {
                    ProgressView(value: progress).frame(width: 140)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            Text(model.statusMessage)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer()
            if model.isScanning {
                Button("Annulla") { model.cancelScan() }
                    .keyboardShortcut(.cancelAction)
            }
            Button("Scansiona") { model.scan() }
                .disabled(!model.canScan)
                .keyboardShortcut("r")
            Button("Salva…") { model.save() }
                .buttonStyle(.borderedProminent)
                .disabled(!model.canSave)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}
