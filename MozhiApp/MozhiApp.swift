import SwiftUI

@main
struct MozhiApp: App {
    @StateObject private var chatStore = ChatStore()
    @StateObject private var memoryPackStore = MemoryPackStore()
    @StateObject private var theme = DayNightTheme()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(chatStore)
                .environmentObject(memoryPackStore)
                .environmentObject(theme)
                .preferredColorScheme(theme.colorScheme)
                .onAppear {
                    memoryPackStore.loadBundledPack()
                    chatStore.attach(memoryPack: memoryPackStore.pack)
                }
        }
    }
}
