import AppKit
import SwiftUI

@main
struct MascaScanApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel()

    var body: some Scene {
        // Una sola finestra: la scoperta e lo stato della scansione sono unici.
        Window("MascaScan", id: "principale") {
            ContentView(model: model)
                .frame(minWidth: 900, minHeight: 620)
                .task { model.start() }
        }
        .defaultSize(width: 1120, height: 780)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Nuovo documento") { model.clearPages() }
                    .keyboardShortcut("n")
                    .disabled(!model.canClear)
            }
            CommandGroup(replacing: .saveItem) {
                Button("Salva…") { model.save() }
                    .keyboardShortcut("s")
                    .disabled(!model.canSave)
                Button("Salva e invia per email…") { model.saveAndSend() }
                    .keyboardShortcut("e", modifiers: [.command, .shift])
                    .disabled(!model.canSave)
            }
            CommandMenu("Scansione") {
                Button("Scansiona") { model.scan() }
                    .keyboardShortcut("r")
                    .disabled(!model.canScan)
                Button("Annulla scansione") { model.cancelScan() }
                    .keyboardShortcut(".")
                    .disabled(!model.isScanning)
                Divider()
                Button("Elimina pagina selezionata") { model.deleteSelectedPage() }
                    .keyboardShortcut(.delete)
                    .disabled(model.selectedPageID == nil || model.isBusy)
                Divider()
                Button("Cerca di nuovo gli scanner") { model.searchAgain() }
            }
            CommandMenu("Diagnostica") {
                Toggle("Modalità diagnostica", isOn: Binding(
                    get: { model.isDiagnosticsOn },
                    set: { on in Task { await model.setDiagnostics(on) } }
                ))
                .keyboardShortcut("d", modifiers: [.command, .option])
                Button("Mostra il registro nel Finder") { model.revealDiagnosticLog() }
                    .disabled(!model.isDiagnosticsOn)
                Button("Apri la cartella dei registri") { model.openLogsFolder() }
            }
        }
    }
}

/// Chiusa la finestra, l'app termina: senza finestra non c'è altro da fare.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
