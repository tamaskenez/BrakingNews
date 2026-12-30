import SwiftUI

@main
struct BrakingNewsApp: App {
    @State private var model = MotionModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView(model: model)
                .preferredColorScheme(.dark)
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            switch phase {
            case .active:
                UIApplication.shared.isIdleTimerDisabled = true
                model.start()
            case .background:
                model.stop()
            default:
                break
            }
        }
    }
}
