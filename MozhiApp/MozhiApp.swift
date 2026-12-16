import SwiftUI

@main
struct MozhiApp: App {
    @StateObject private var chatStore = ChatStore()
    @StateObject private var memoryPackStore = MemoryPackStore()
    @StateObject private var modelStore = ModelStore.shared
    @StateObject private var speechOutput = SpeechOutputService.shared
    @StateObject private var creationTools = CreationTools.shared
    @StateObject private var theme = DayNightTheme()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(chatStore)
                .environmentObject(memoryPackStore)
                .environmentObject(modelStore)
                .environmentObject(speechOutput)
                .environmentObject(creationTools)
                .environmentObject(theme)
                .preferredColorScheme(theme.colorScheme)
                .onAppear {
                    memoryPackStore.loadBundledPack()
                    chatStore.attach(memoryPack: memoryPackStore.pack)
                }
                .onChange(of: memoryPackStore.pack) { _, newPack in
                    // Hot-swap: an imported/synced pack takes effect
                    // in the live conversation immediately.
                    chatStore.attach(memoryPack: newPack)
                }
        }
    }
}
