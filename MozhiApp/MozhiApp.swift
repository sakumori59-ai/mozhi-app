import SwiftUI
import LocalAuthentication

extension Notification.Name {
    /// Posted when iuL shakes the phone
    /// （摇晃手机来报告问题）.
    static let mozhiShakeToReport =
        Notification.Name("mozhi.shakeToReport")
}

extension UIWindow {
    open override func motionEnded(_ motion: UIEvent.EventSubtype,
                                   with event: UIEvent?) {
        super.motionEnded(motion, with: event)
        if motion == .motionShake {
            NotificationCenter.default.post(
                name: .mozhiShakeToReport, object: nil)
        }
    }
}

/// 应用锁 gate (0.4.8): when 设置 → 应用锁 is
/// on, coming back to the app asks for Face ID
/// (device passcode as fallback) before her
/// chats show. Off by default; JustForMe keeps
/// its own lock either way.
struct AppLockGate: View {
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("settings.appLockFaceID") private var faceID = false
    @State private var locked = false
    @State private var authenticating = false

    var body: some View {
        Group {
            if faceID && locked {
                lockScreen
            } else {
                Color.clear
            }
        }
        .onAppear {
            if faceID { locked = true }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background, faceID {
                locked = true
            }
            if phase == .active, faceID, locked {
                authenticate()
            }
        }
        .onChange(of: faceID) { _, enabled in
            if !enabled { locked = false }
        }
    }

    private var lockScreen: some View {
        ZStack {
            Color(.systemBackground).ignoresSafeArea()
            VStack(spacing: 14) {
                MozhiAvatar(size: 72)
                Text("莫栀")
                    .font(.title3.weight(.semibold))
                Text("过了面容 ID 就能进。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Button("解锁") { authenticate() }
                    .buttonStyle(.borderedProminent)
                    .disabled(authenticating)
            }
            .padding(24)
        }
    }

    private func authenticate() {
        guard !authenticating else { return }
        authenticating = true
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(
            .deviceOwnerAuthentication, error: &error) else {
            // No passcode/biometrics on the device:
            // nothing to unlock against, let him in.
            locked = false
            authenticating = false
            return
        }
        context.evaluatePolicy(
            .deviceOwnerAuthentication,
            localizedReason: "打开莫栀") { success, _ in
            DispatchQueue.main.async {
                authenticating = false
                if success { locked = false }
            }
        }
    }
}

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
            ZStack {
                ContentView()
                AppLockGate()
            }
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
