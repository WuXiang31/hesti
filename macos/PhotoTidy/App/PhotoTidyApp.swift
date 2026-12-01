import SwiftUI

@main
struct PhotoTidyApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup("Photo Tidy") {
            ContentView()
                .environment(model)
                .frame(minWidth: 880, minHeight: 600)
        }
        .commands {
            CommandGroup(replacing: .undoRedo) {
                Button("Undo") { model.undo() }
                    .keyboardShortcut("z")
                    .disabled(!model.canUndo)
            }
            CommandGroup(after: .newItem) {
                Button("Scan for New Photos") { model.rescan() }
                    .keyboardShortcut("r")
            }
        }

        Settings {
            SettingsView()
                .environment(model)
        }
    }
}
