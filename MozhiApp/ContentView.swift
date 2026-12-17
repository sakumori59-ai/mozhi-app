import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var theme: DayNightTheme
    @EnvironmentObject private var speechOutput: SpeechOutputService
    @State private var showSettings = false
    @State private var showDrawPage = false
    @State private var showGifPage = false
    @State private var showBrowserPage = false
    @State private var showFiles = false
    @State private var browserInitialURL: String?

    var body: some View {
        NavigationStack {
            ChatView(showBrowserPage: $showBrowserPage,
                     browserInitialURL: $browserInitialURL)
                .navigationTitle("莫栀")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItemGroup(placement: .topBarLeading) {
                        Button {
                            showDrawPage = true
                        } label: {
                            Image(systemName: "paintbrush")
                        }
                        .accessibilityLabel("画图页")
                        Button {
                            showGifPage = true
                        } label: {
                            Text("GIF").font(.footnote.weight(.semibold))
                        }
                        .accessibilityLabel("GIF 页")
                        Button {
                            showFiles = true
                        } label: {
                            Image(systemName: "folder")
                        }
                        .accessibilityLabel("我的文件")
                    }
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button {
                            speechOutput.isEnabled.toggle()
                        } label: {
                            Image(systemName: speechOutput.isEnabled
                                  ? "speaker.wave.2.fill" : "speaker.slash")
                        }
                        .accessibilityLabel(speechOutput.isEnabled ? "关掉朗读" : "打开朗读")
                        Button {
                            showSettings = true
                        } label: {
                            Image(systemName: "gearshape")
                        }
                        .accessibilityLabel("设置")
                    }
                }
        }
        .sheet(isPresented: $showSettings) {
            SettingsView()
        }
        .sheet(isPresented: $showDrawPage) {
            DrawView()
        }
        .sheet(isPresented: $showGifPage) {
            GifView()
        }
        .sheet(isPresented: $showFiles) {
            FilesView()
        }
        .fullScreenCover(isPresented: $showBrowserPage) {
            BrowserView(initialURL: browserInitialURL)
        }
        .background(theme.background.ignoresSafeArea())
    }
}
