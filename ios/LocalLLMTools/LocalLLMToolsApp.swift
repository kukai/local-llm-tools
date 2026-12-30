import SwiftUI

@main
struct LocalLLMToolsApp: App {
    @StateObject private var state = Shared.state
    @StateObject private var speaker = Shared.speaker
    @StateObject private var listener = Shared.listener
    @StateObject private var conversation = Shared.conversation
    @StateObject private var translator = Shared.translator
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            TabView(selection: $state.tab) {
                ConversationView()
                    .tabItem { Label("会話", systemImage: "bubble.left.and.text.bubble.right") }
                    .tag(AppTab.conversation)
                TextTabView()
                    .tabItem { Label("文章", systemImage: "doc.text") }
                    .tag(AppTab.text)
            }
            .sheet(isPresented: $state.showingSettings) { SettingsView() }
            .environmentObject(state)
            .environmentObject(speaker)
            .environmentObject(listener)
            .environmentObject(conversation)
            .environmentObject(translator)
        }
        // GPU を使う合成は前面でしかできないので、アプリ全体で前面かどうかを見る（どのタブを開いていても）
        .onChange(of: scenePhase, initial: true) { _, phase in
            speaker.appActive = (phase == .active)
        }
    }
}
