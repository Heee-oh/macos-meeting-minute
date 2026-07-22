import SwiftUI

@main
struct MeetingMinutesGUIApp: App {
    var body: some Scene {
        WindowGroup("회의록 자동화") {
            DashboardView()
                .frame(minWidth: 920, minHeight: 620)
        }
    }
}
