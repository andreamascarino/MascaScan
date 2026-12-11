import SwiftUI

@main
struct MascaScanApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup("MascaScan") {
            ContentView(model: model)
                .frame(minWidth: 860, minHeight: 600)
                .task { await model.start() }
        }
        .defaultSize(width: 1100, height: 760)
        .commands {
            CommandGroup(replacing: .saveItem) {
                Button("Salva…") { model.save() }
                    .keyboardShortcut("s")
                    .disabled(!model.canSave)
            }
        }
    }
}
