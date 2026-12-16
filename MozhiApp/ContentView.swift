import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var theme: DayNightTheme
    @State private var showSettings = false
    @State private var showDrawPage = false

    var body: some View {
        NavigationStack {
            ChatView(showDrawPage: $showDrawPage)
                .navigationTitle("莫栀")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            showDrawPage = true
                        } label: {
                            Image(systemName: "paintbrush")
                        }
                        .accessibilityLabel("画图页")
                    }
                    ToolbarItem(placement: .topBarTrailing) {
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
        .background(theme.background.ignoresSafeArea())
    }
}
