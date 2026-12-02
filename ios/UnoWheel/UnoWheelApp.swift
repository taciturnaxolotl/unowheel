import SwiftUI

@main
struct UnoWheelApp: App {
    @State private var connection = BoardConnection()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(connection)
                #if DEBUG
                .task {
                    if Launch.demo { await connection.loadDemo() }
                }
                #endif
                .onChange(of: scenePhase) { _, phase in
                    switch phase {
                    case .active: connection.appBecameActive()
                    case .background: connection.appEnteredBackground()
                    default: break
                    }
                }
        }
    }
}

struct RootView: View {
    @Environment(BoardConnection.self) private var connection

    var body: some View {
        NavigationStack {
            Group {
                // Once a board is known, its screen is home; the list only
                // shows on first run.
                #if DEBUG
                if CommandLine.arguments.contains("-widget-gallery") {
                    WidgetGallery()
                } else if connection.boardName != nil {
                    BoardView()
                } else {
                    ScannerView()
                }
                #else
                if connection.boardName != nil {
                    BoardView()
                } else {
                    ScannerView()
                }
                #endif
            }
        }
        .animation(.default, value: connection.boardName == nil)
    }
}

/// Launch switches for screenshots. Always off in release builds.
enum Launch {
    #if DEBUG
    static let demo = CommandLine.arguments.contains("-demo")
    #else
    static let demo = false
    #endif
}
