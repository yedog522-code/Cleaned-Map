import SwiftUI

@main
struct MapsApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(\.locale, Locale(identifier: "zh_CN"))
        }
    }
}
