import OSLog
import SwiftUI

@main
struct MapsApp: App {
    private static let launch = Logger(subsystem: "com.mapsbaseline.Maps", category: "Launch")

    init() {
        Self.launch.notice("App entry")
    }

    var body: some Scene {
        WindowGroup {
            MapWindow()
                .environment(\.locale, Locale(identifier: "zh_CN"))
        }
    }

    // Keep the first view free of MapKit, Core Location and saved-place setup.
    // A window owns one session even when SwiftUI reconstructs its root view.
    private struct MapWindow: View {
        @State private var session: MapSession?

        var body: some View {
            Group {
                if let session {
                    RootView(session: session)
                        .onAppear { MapsApp.launch.notice("Map view appeared") }
                } else {
                    ProgressView("正在打开地图…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color(uiColor: .systemGroupedBackground))
                }
            }
            .task {
                guard session == nil else { return }
                await Task.yield()
                guard !Task.isCancelled, session == nil else { return }
                MapsApp.launch.notice("Starting map session")
                session = MapSession()
                MapsApp.launch.notice("Map session ready")
            }
        }
    }
}
