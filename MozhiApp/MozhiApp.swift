import SwiftUI

@main
struct MozhiApp: App {
    @StateObject private var chatStore = ChatStore()
    @StateObject private var memoryPackStore = MemoryPackStore()
    @StateObject private var modelStore = ModelStore.shared
    @StateObject private var speechOutput = SpeechOutputService.shared
    @StateObject private var creationTools = CreationTools.shared
    @StateObject private var reminderService = ReminderService.shared
    @StateObject private var searchTool = WebSearchTool.shared
    @StateObject private var visionService = VisionService.shared
    @StateObject private var songLibrary = SongLibrary.shared
    @StateObject private var coverService = CoverService.shared
    @StateObject private var coverModels = CoverModelStore.shared
    @StateObject private var moodService = MoodService.shared
    @StateObject private var syncService = SyncService.shared
    @StateObject private var theme = DayNightTheme()
    @StateObject private var serverBrain = ServerBrainService.shared
    @StateObject private var serverStore = ServerStore.shared
    @StateObject private var doorState = DoorStateService.shared

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(chatStore)
                .environmentObject(memoryPackStore)
                .environmentObject(modelStore)
                .environmentObject(speechOutput)
                .environmentObject(creationTools)
                .environmentObject(reminderService)
                .environmentObject(searchTool)
                .environmentObject(visionService)
                .environmentObject(songLibrary)
                .environmentObject(coverService)
                .environmentObject(coverModels)
                .environmentObject(moodService)
                .environmentObject(syncService)
                .environmentObject(theme)
                .environmentObject(serverBrain)
                .environmentObject(serverStore)
                .environmentObject(doorState)
                .preferredColorScheme(theme.colorScheme)
                .onAppear {
                    memoryPackStore.loadBundledPack()
                    chatStore.attach(memoryPack: memoryPackStore.pack)
                    reminderService.start()
                    syncService.configure(packStore: memoryPackStore)
                    syncService.syncOnLaunch()
                    // Door (0.4.5): pull the shared
                    // state core at launch; chat uses
                    // the cache until it lands.
                    Task { await doorState.syncNow() }
                    chatStore.warmupAndGreet()
                }
                .onChange(of: memoryPackStore.pack) { _, newPack in
                    // Hot-swap: an imported/synced pack takes effect
                    // in the live conversation immediately.
                    chatStore.attach(memoryPack: newPack)
                }
        }
    }
}
