import SwiftUI

@main
struct TDLPocketApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            ContentView().environmentObject(model)
                .tint(Color(red: 0.02, green: 0.47, blue: 0.55))
                .alert("提示", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
                    Button("好") { model.error = nil }
                } message: { Text(model.error ?? "") }
        }
    }
}
