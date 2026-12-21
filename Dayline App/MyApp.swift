import SwiftUI

@main struct MyApp: App {
    @State private var model: AppModel

    init() {
        NotificationService.shared.activate()
        let model = AppModel()
        model.resumeObservingIfNeeded()
        _model = State(initialValue: model)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .preferredColorScheme(.dark)
                .tint(Palette.textPrimary)
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        }
    }
}
