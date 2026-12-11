import SwiftUI

@main
struct AciDruidApp: App {
    init() { Fonts.register() }

    var body: some Scene {
        WindowGroup {
            SequencerView()
                .preferredColorScheme(.light)
        }
    }
}
